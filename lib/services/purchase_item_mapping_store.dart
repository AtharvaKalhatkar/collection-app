import 'dart:async';
import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/order_model.dart';
import 'order_catalog_service.dart';
import 'supabase_service.dart';

/// Persistent store mapping raw supplier / Excel / AI-scanned Purchase Bill
/// item names to our internal catalog [CatalogProduct] + optional [ProductPackVariant].
///
/// Shared across AI Bill Scan, Purchase Excel Import, Manual Purchase search,
/// and Purchase Orders so selections made once are remembered locally and in cloud
/// even when supplier names differ completely from system SKU names.
class PurchaseItemMappingStore {
  PurchaseItemMappingStore._();

  static const String _prefsKey = 'app_purchase_ai_item_mappings_v1';
  static final Map<String, Map<String, dynamic>> _choices = {};
  static bool _loaded = false;
  static Future<void>? _inFlightLoad;

  static String normalizeName(String s) {
    final out = s
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9.\s]'), ' ')
        .replaceAllMapped(
          RegExp(r'\b(\d+(?:\.\d+)?)\s*(gms|gm|g|ml|kg|ltr|l|pcs|pc)\b'),
          (m) {
            final u = m.group(2)!;
            final normU = (u == 'gms' || u == 'gm')
                ? 'g'
                : (u == 'ltr' ? 'l' : (u == 'pc' ? 'pcs' : u));
            return '${m.group(1)}$normU';
          },
        );
    return out
        .replaceAll('.', ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  static String _scopedKey(String rawName, {String? firm}) {
    final normRaw = normalizeName(rawName);
    if (normRaw.isEmpty) return '';
    final firmKey = (firm ?? '').trim().toLowerCase();
    return '$firmKey|$normRaw';
  }

  static bool _mergeEntry(String key, Map<String, dynamic> incoming) {
    final pid = (incoming['productId'] as String? ?? '').trim();
    if (key.trim().isEmpty || pid.isEmpty) return false;
    final existing = _choices[key];
    final incTs = (incoming['updatedAtMs'] as num?)?.toInt() ?? 0;
    final curTs = (existing?['updatedAtMs'] as num?)?.toInt() ?? -1;
    if (existing == null || incTs >= curTs) {
      _choices[key] = incoming;
      return true;
    }
    return false;
  }

  static Future<void> load({bool includeCloud = true}) {
    final pending = _inFlightLoad;
    if (pending != null) return pending;

    final future = () async {
      try {
        final prefs = await SharedPreferences.getInstance();
        final raw = prefs.getString(_prefsKey);
        if (SupabaseService().isTestMode && (raw == null || raw.isEmpty)) {
          _choices.clear();
        }
        if (raw != null && raw.trim().isNotEmpty) {
          final decoded = jsonDecode(raw);
          if (decoded is Map) {
            for (final entry in decoded.entries) {
              if (entry.key is String && entry.value is Map) {
                _mergeEntry(
                  entry.key as String,
                  Map<String, dynamic>.from(entry.value as Map),
                );
              }
            }
          }
        }
        _loaded = true;
      } catch (_) {
        _loaded = true;
      }

      if (includeCloud && !SupabaseService().isTestMode) {
        try {
          final res = await SupabaseService()
              .fetchPurchaseAiItemMappingsWithStatus();
          if (res.success && res.items.isNotEmpty) {
            bool changed = false;
            for (final entry in res.items.first.entries) {
              if (entry.value is Map) {
                if (_mergeEntry(
                  entry.key,
                  Map<String, dynamic>.from(entry.value as Map),
                )) {
                  changed = true;
                }
              }
            }
            if (changed) {
              final prefs = await SharedPreferences.getInstance();
              await prefs.setString(_prefsKey, jsonEncode(_choices));
            }
          }
        } catch (_) {}
      }
    }().whenComplete(() {
      _inFlightLoad = null;
    });

    _inFlightLoad = future;
    return future;
  }

  static Future<void> save({
    required String rawName,
    String? firm,
    required CatalogProduct product,
    ProductPackVariant? variant,
  }) async {
    final normRaw = normalizeName(rawName);
    if (normRaw.isEmpty) return;
    if (!_loaded) {
      await load(includeCloud: false);
    }

    final effVar = variant ?? (product.hasVariants ? product.variants.first : null);
    final payload = <String, dynamic>{
      'rawName': rawName.trim(),
      'firm': (firm ?? product.firm).trim(),
      'productId': product.id,
      'variantLabel': effVar?.label,
      'updatedAtMs': DateTime.now().millisecondsSinceEpoch,
    };

    final scopedKey = _scopedKey(rawName, firm: firm ?? product.firm);
    final globalKey = _scopedKey(rawName);
    if (scopedKey.isNotEmpty) {
      _choices[scopedKey] = Map<String, dynamic>.from(payload);
    }
    if (globalKey.isNotEmpty) {
      _choices[globalKey] = Map<String, dynamic>.from(payload);
    }

    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefsKey, jsonEncode(_choices));
    } catch (_) {}

    if (!SupabaseService().isTestMode) {
      unawaited(
        SupabaseService().savePurchaseAiItemMappings(
          Map<String, dynamic>.from(_choices),
        ),
      );
    }
  }

  static ({CatalogProduct product, ProductPackVariant? variant})? lookup({
    required String rawName,
    String? firm,
  }) {
    final normRaw = normalizeName(rawName);
    if (normRaw.isEmpty || _choices.isEmpty) return null;

    Map<String, dynamic>? entry;
    if (firm != null && firm.trim().isNotEmpty) {
      entry = _choices[_scopedKey(rawName, firm: firm)];
    }
    entry ??= _choices[_scopedKey(rawName)];
    if (entry == null) return null;

    final productId = (entry['productId'] as String? ?? '').trim();
    if (productId.isEmpty) return null;
    CatalogProduct? matchedProd;
    for (final p in OrderCatalogService.allProducts) {
      if (p.id == productId) {
        matchedProd = p;
        break;
      }
    }
    if (matchedProd == null) return null;

    final wantedVar = (entry['variantLabel'] as String? ?? '').trim();
    ProductPackVariant? matchedVar;
    if (matchedProd.hasVariants) {
      if (wantedVar.isNotEmpty) {
        for (final v in matchedProd.variants) {
          if (v.label.trim().toLowerCase() == wantedVar.toLowerCase()) {
            matchedVar = v;
            break;
          }
        }
      }
      matchedVar ??= matchedProd.variants.first;
    }
    return (product: matchedProd, variant: matchedVar);
  }

  /// Returns all saved supplier bill item descriptions associated with [productId]
  /// (and optional [variantLabel]) so autocomplete bars can search by saved bill aliases.
  static List<String> aliasesForProduct(
    String productId, {
    String? variantLabel,
    String? firm,
  }) {
    if (_choices.isEmpty || productId.trim().isEmpty) return const [];
    final wantedVar = (variantLabel ?? '').trim().toLowerCase();
    final firmLower = (firm ?? '').trim().toLowerCase();
    final seen = <String>{};
    final out = <String>[];
    for (final entry in _choices.values) {
      if ((entry['productId'] as String? ?? '').trim() != productId) continue;
      final entryVar = (entry['variantLabel'] as String? ?? '').trim().toLowerCase();
      if (wantedVar.isNotEmpty && entryVar.isNotEmpty && entryVar != wantedVar) {
        continue;
      }
      final entryFirm = (entry['firm'] as String? ?? '').trim().toLowerCase();
      if (firmLower.isNotEmpty &&
          entryFirm.isNotEmpty &&
          entryFirm != firmLower) {
        continue;
      }
      final raw = (entry['rawName'] as String? ?? '').trim();
      if (raw.isEmpty) continue;
      final norm = raw.toLowerCase();
      if (seen.add(norm)) out.add(raw);
    }
    return out;
  }

  /// Returns concise `"bill name" => System SKU` lines for AI Vision prompt context.
  static List<String> promptAliasHints({String? firm, int limit = 35}) {
    if (_choices.isEmpty) return const [];
    final firmLower = (firm ?? '').trim().toLowerCase();
    final byId = <String, CatalogProduct>{
      for (final p in OrderCatalogService.allProducts) p.id: p,
    };
    final seenRaw = <String>{};
    final lines = <String>[];
    for (final entry in _choices.values) {
      final entryFirm = (entry['firm'] as String? ?? '').trim().toLowerCase();
      if (firmLower.isNotEmpty &&
          entryFirm.isNotEmpty &&
          entryFirm != firmLower) {
        continue;
      }
      final raw = (entry['rawName'] as String? ?? '').trim();
      final pid = (entry['productId'] as String? ?? '').trim();
      final prod = byId[pid];
      if (raw.isEmpty || prod == null) continue;
      if (!seenRaw.add(raw.toLowerCase())) continue;
      final vLabel = (entry['variantLabel'] as String? ?? '').trim();
      final sysName = vLabel.isNotEmpty ? '${prod.name} ($vLabel)' : prod.name;
      lines.add('"$raw" => $sysName');
      if (lines.length >= limit) break;
    }
    return lines;
  }

  static Future<void> clearForTest() async {
    _choices.clear();
    _loaded = false;
    _inFlightLoad = null;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_prefsKey);
    } catch (_) {}
  }
}
