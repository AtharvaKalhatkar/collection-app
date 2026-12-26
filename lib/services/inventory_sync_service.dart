import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';
import '../models/order_model.dart';

/// Per-install cumulative movements make retries and out-of-order uploads
/// idempotent. The server row is updated with compare-and-swap, not an upsert.
class InventorySyncService {
  static const journalKey = 'inventory_movement_counters_v1';
  static const deviceKey = 'inventory_device_id_v1';
  static const removedVariantsKey = 'inventory_removed_variants_v1';
  static const removedVariantsMetaKey = '_removedVariantLabels';

  static Future<void> markVariantsRemoved(
    String productId,
    Iterable<String> variantLabels,
  ) async {
    final cleanLabels = variantLabels
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    if (productId.trim().isEmpty || cleanLabels.isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(removedVariantsKey) ?? '{}';
    final map = Map<String, dynamic>.from(jsonDecode(raw) as Map);
    final existing = <String>{
      for (final item in (map[productId] as List? ?? const []))
        item.toString().trim(),
    };
    existing.addAll(cleanLabels);
    map[productId] = existing.toList();
    await prefs.setString(removedVariantsKey, jsonEncode(map));
  }

  static Future<Set<String>> pendingRemovedVariants(String productId) async {
    if (productId.trim().isEmpty) return const {};
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(removedVariantsKey);
    if (raw == null || raw.isEmpty) return const {};
    try {
      final map = Map<String, dynamic>.from(jsonDecode(raw) as Map);
      return {
        for (final item in (map[productId] as List? ?? const []))
          if (item.toString().trim().isNotEmpty) item.toString().trim(),
      };
    } catch (_) {
      return const {};
    }
  }

  static Future<void> clearRemovedVariants(String productId) async {
    if (productId.trim().isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(removedVariantsKey);
    if (raw == null || raw.isEmpty) return;
    try {
      final map = Map<String, dynamic>.from(jsonDecode(raw) as Map);
      if (map.remove(productId) != null) {
        await prefs.setString(removedVariantsKey, jsonEncode(map));
      }
    } catch (_) {}
  }

  static Map<String, double> quantities(Map<String, dynamic> product) => {
    'stock': (product['stock'] as num?)?.toDouble() ?? 0,
    for (final v in (product['variants'] as List? ?? const []))
      'variant:${v['label']}': (v['stock'] as num?)?.toDouble() ?? 0,
    for (final b in (product['batches'] as List? ?? const []))
      'batch:${b['id']}': (b['stock'] as num?)?.toDouble() ?? 0,
  };

  static Future<CatalogProduct> record(
    CatalogProduct? before,
    CatalogProduct after,
  ) async {
    final old = quantities(before?.toJson() ?? {});
    final next = quantities(after.toJson());
    final keys = {...old.keys, ...next.keys};
    if (keys.every((k) => ((next[k] ?? 0) - (old[k] ?? 0)).abs() < 0.000001)) {
      return after;
    }
    final prefs = await SharedPreferences.getInstance();
    var device = prefs.getString(deviceKey);
    if (device == null) {
      device = const Uuid().v4();
      if (!await prefs.setString(deviceKey, device)) {
        throw StateError('Could not save inventory device identity.');
      }
    }
    final journal = Map<String, dynamic>.from(
      jsonDecode(prefs.getString(journalKey) ?? '{}') as Map,
    );
    final previous = Map<String, dynamic>.from(journal[after.id] as Map? ?? {});
    final totals = Map<String, dynamic>.from(previous['totals'] as Map? ?? {});
    for (final k in keys) {
      totals[k] =
          ((totals[k] as num?)?.toDouble() ?? 0) +
          (next[k] ?? 0) -
          (old[k] ?? 0);
    }
    final mutation = <String, dynamic>{
      'device': device,
      'sequence': ((previous['sequence'] as num?)?.toInt() ?? 0) + 1,
      'totals': totals,
      'initial': previous['initial'] ?? old,
    };
    journal[after.id] = mutation;
    if (!await prefs.setString(journalKey, jsonEncode(journal))) {
      throw StateError('Could not save inventory movement.');
    }
    return after.copyWith(inventoryMutation: mutation);
  }

  static Map<String, dynamic> merge(
    Map<String, dynamic>? remote,
    Map<String, dynamic> incoming,
  ) {
    final removedVariants = <String>{
      for (final item in (incoming[removedVariantsMetaKey] as List? ?? const []))
        if (item.toString().trim().isNotEmpty)
          item.toString().trim().toLowerCase(),
    };
    final result = Map<String, dynamic>.from(incoming)
      ..remove('_inventoryMutation')
      ..remove(removedVariantsMetaKey);
    final mutation = incoming['_inventoryMutation'] as Map?;
    final writers = Map<String, dynamic>.from(
      remote?['_inventoryWriters'] as Map? ?? {},
    );
    final remoteQty = quantities(remote ?? {});
    Map<String, dynamic> totals = {};
    Map<String, dynamic> previousTotals = {};
    if (mutation != null) {
      final device = mutation['device'] as String;
      final previous = writers[device] as Map? ?? {};
      if (remote != null &&
          ((previous['sequence'] as num?)?.toInt() ?? 0) >
              (mutation['sequence'] as num).toInt()) {
        // Stale stock snapshot: keep remote stock quantities without discarding
        // incoming catalog metadata updates (taxabilityType, GST%, rate, name, etc.).
        final preserved = Map<String, dynamic>.from(result);
        preserved['stock'] = remote['stock'] ?? result['stock'];
        preserved['_inventoryWriters'] = writers;
        for (final field in ['variants', 'batches']) {
          final identity = field == 'variants' ? 'label' : 'id';
          final remoteStockByKey = <String, dynamic>{
            for (final row in (remote[field] as List? ?? const []))
              if (row is Map && row[identity] != null)
                row[identity].toString(): row['stock'],
          };
          if (preserved[field] is List) {
            preserved[field] = [
              for (final row in (preserved[field] as List))
                if (row is Map)
                  {
                    ...Map<String, dynamic>.from(row),
                    if (remoteStockByKey.containsKey(row[identity]?.toString()))
                      'stock': remoteStockByKey[row[identity]?.toString()],
                  },
            ];
          } else if (remote[field] != null && removedVariants.isEmpty) {
            preserved[field] = remote[field];
          }
        }
        return preserved;
      }
      totals = Map<String, dynamic>.from(mutation['totals'] as Map);
      previousTotals = Map<String, dynamic>.from(
        previous['totals'] as Map? ?? {},
      );
      if (remote == null) {
        remoteQty.addAll(
          (mutation['initial'] as Map).map(
            (k, v) => MapEntry(k.toString(), (v as num).toDouble()),
          ),
        );
      }
      writers[device] = {'sequence': mutation['sequence'], 'totals': totals};
    }
    double stockFor(String key, num? fallback) {
      if (remote == null && mutation == null) return fallback?.toDouble() ?? 0;
      final value =
          (remoteQty[key] ?? 0) +
          ((totals[key] as num?)?.toDouble() ?? 0) -
          ((previousTotals[key] as num?)?.toDouble() ?? 0);
      if (value < -0.000001) {
        if (removedVariants.isNotEmpty) return 0;
        throw StateError(
          'Stock conflict for ${incoming['name']}: another device used the available stock.',
        );
      }
      return value < 0 ? 0 : value;
    }

    result['stock'] = stockFor('stock', incoming['stock'] as num?);
    for (final field in ['variants', 'batches']) {
      final identity = field == 'variants' ? 'label' : 'id';
      final prefix = field == 'variants' ? 'variant' : 'batch';
      final rows = <String, Map<String, dynamic>>{};
      for (final row in (remote?[field] as List? ?? const [])) {
        final rowMap = Map<String, dynamic>.from(row as Map);
        if (field == 'variants' &&
            removedVariants.contains(
              rowMap['label'].toString().trim().toLowerCase(),
            )) {
          continue;
        }
        if (field == 'batches' &&
            removedVariants.contains(
              (rowMap['variantLabel'] ?? '').toString().trim().toLowerCase(),
            )) {
          continue;
        }
        rows[rowMap[identity].toString()] = rowMap;
      }
      for (final row in (incoming[field] as List? ?? const [])) {
        final rowMap = Map<String, dynamic>.from(row as Map);
        rows[rowMap[identity].toString()] = rowMap;
      }
      if (rows.isNotEmpty) {
        result[field] = rows.values
            .map(
              (row) => {
                ...row,
                'stock': stockFor(
                  '$prefix:${row[identity]}',
                  row['stock'] as num?,
                ),
              },
            )
            .toList();
      } else if (removedVariants.isNotEmpty && field == 'variants') {
        result.remove('variants');
      }
    }
    result['_inventoryWriters'] = writers;
    return result;
  }

  static Future<Map<String, dynamic>> push({
    required Map<String, dynamic> incoming,
    required Future<String?> Function() read,
    required Future<bool> Function(String? expected, String replacement)
    compareAndSwap,
  }) async {
    for (var attempt = 0; attempt < 8; attempt++) {
      final raw = await read();
      final remote = raw == null
          ? null
          : Map<String, dynamic>.from(jsonDecode(raw) as Map);
      final merged = merge(remote, incoming);
      final next = jsonEncode(merged);
      if (raw == next || await compareAndSwap(raw, next)) return merged;
    }
    throw StateError(
      'Inventory is changing on another device. Sync will retry.',
    );
  }
}
