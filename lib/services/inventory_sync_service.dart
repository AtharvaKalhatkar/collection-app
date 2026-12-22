import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';
import '../models/order_model.dart';

/// Per-install cumulative movements make retries and out-of-order uploads
/// idempotent. The server row is updated with compare-and-swap, not an upsert.
class InventorySyncService {
  static const journalKey = 'inventory_movement_counters_v1';
  static const deviceKey = 'inventory_device_id_v1';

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
    final result = Map<String, dynamic>.from(incoming)
      ..remove('_inventoryMutation');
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
        // This exact snapshot (or a newer one) already reached the server.
        return Map<String, dynamic>.from(remote);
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
      final rows = <String, Map<String, dynamic>>{
        for (final row in (remote?[field] as List? ?? const []))
          row[identity].toString(): Map<String, dynamic>.from(row as Map),
        for (final row in (incoming[field] as List? ?? const []))
          row[identity].toString(): Map<String, dynamic>.from(row as Map),
      };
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
