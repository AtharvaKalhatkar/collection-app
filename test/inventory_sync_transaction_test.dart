import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:daily_collection_app/services/inventory_sync_service.dart';
import 'package:daily_collection_app/services/storage_service.dart';

Map<String, dynamic> movement(String device, int sequence, double delta) => {
  'id': 'p',
  'name': 'Product',
  'stock': 100 + delta,
  '_inventoryMutation': {
    'device': device,
    'sequence': sequence,
    'totals': {'stock': delta},
    'initial': {'stock': 100},
  },
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    StorageService.businessTransactionActive = false;
  });

  test('two devices preserve both sales and retries do not deduct twice', () {
    final start = <String, dynamic>{'id': 'p', 'name': 'Product', 'stock': 100};
    final a = InventorySyncService.merge(start, movement('a', 1, -10));
    final b = InventorySyncService.merge(a, movement('b', 1, -20));
    expect(b['stock'], 70);
    expect(InventorySyncService.merge(b, movement('a', 1, -10))['stock'], 70);
    final next = InventorySyncService.merge(b, movement('a', 2, -15));
    expect(next['stock'], 65);
    expect(
      InventorySyncService.merge(next, movement('a', 1, -10))['stock'],
      65,
    );
  });

  test(
    'compare-and-swap retries against the actual winning stock value',
    () async {
      var raw = jsonEncode({'id': 'p', 'name': 'Product', 'stock': 100});
      var raced = false;
      await InventorySyncService.push(
        incoming: movement('a', 1, -10),
        read: () async => raw,
        compareAndSwap: (expected, replacement) async {
          if (!raced) {
            raced = true;
            raw = jsonEncode(
              InventorySyncService.merge(
                Map<String, dynamic>.from(jsonDecode(raw)),
                movement('b', 1, -20),
              ),
            );
          }
          if (expected != raw) return false;
          raw = replacement;
          return true;
        },
      );
      expect(jsonDecode(raw)['stock'], 70);
    },
  );

  test(
    'insufficient shared stock is a conflict, not a silently lost deduction',
    () {
      expect(
        () => InventorySyncService.merge({
          'id': 'p',
          'name': 'Product',
          'stock': 3,
        }, movement('a', 1, -10)),
        throwsStateError,
      );
    },
  );

  test('metadata-only save preserves newer server stock', () {
    final result = InventorySyncService.merge(
      {'id': 'p', 'name': 'Old', 'stock': 70},
      {'id': 'p', 'name': 'Renamed', 'stock': 100},
    );
    expect(result['stock'], 70);
    expect(result['name'], 'Renamed');
  });

  test('crash before commit rolls back bill and stock together', () async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('bill', 'old');
    await prefs.setInt('stock', 100);
    final storage = StorageService();
    await storage.beginBusinessTransaction({'bill', 'stock', 'new_key'});
    await prefs.setString('bill', 'new');
    await prefs.setString('new_key', 'partial');
    await StorageService().recoverBusinessTransaction();
    expect(prefs.getString('bill'), 'old');
    expect(prefs.getInt('stock'), 100);
    expect(prefs.containsKey('new_key'), isFalse);
    expect(prefs.containsKey(StorageService.businessJournalKey), isFalse);
  });

  test(
    'committed journal finishes interrupted stock and bill writes',
    () async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('bill', 'new');
      await prefs.setInt('stock', 100);
      await prefs.setString(
        StorageService.businessJournalKey,
        jsonEncode({'bill': 'new', 'stock': 90}),
      );
      await StorageService().recoverBusinessTransaction();
      expect(prefs.getString('bill'), 'new');
      expect(prefs.getInt('stock'), 90);
    },
  );

  test(
    'removedVariantsMetaKey strips deleted variant on merge without resurrecting it from remote',
    () {
      final remote = <String, dynamic>{
        'id': 'purva_wipro_led_bulbs_wipro_safelite_night_lamp',
        'name': 'Wipro SafeLite & Night Lamp',
        'stock': 200,
        'variants': [
          {'label': '₹25 • 100 W SAFELITE', 'stock': 100, 'scheme': '25 + 2'},
          {'label': '₹100 • WARM WHITE', 'stock': 100, 'scheme': ''},
        ],
      };
      final incoming = <String, dynamic>{
        'id': 'purva_wipro_led_bulbs_wipro_safelite_night_lamp',
        'name': 'Wipro SafeLite & Night Lamp',
        'stock': 100,
        'variants': [
          {'label': '₹25 • 100 W SAFELITE', 'stock': 100, 'scheme': '25 + 2'},
        ],
        InventorySyncService.removedVariantsMetaKey: ['₹100 • WARM WHITE'],
      };
      final merged = InventorySyncService.merge(remote, incoming);
      expect(merged.containsKey(InventorySyncService.removedVariantsMetaKey), isFalse);
      final mergedVariants = (merged['variants'] as List)
          .cast<Map<String, dynamic>>();
      expect(mergedVariants.length, 1);
      expect(mergedVariants.first['label'], '₹25 • 100 W SAFELITE');
    },
  );
}
