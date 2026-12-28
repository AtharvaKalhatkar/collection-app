import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:daily_collection_app/models/order_model.dart';
import 'package:daily_collection_app/providers/collection_provider.dart';
import 'package:daily_collection_app/services/inventory_sync_service.dart';
import 'package:daily_collection_app/services/order_catalog_service.dart';
import 'package:daily_collection_app/services/storage_service.dart';
import 'package:daily_collection_app/services/supabase_service.dart';

import 'sync_engine_test.dart' show FakeSupabaseService, InMemoryCloudDatabase;

// Mirror the real service's transaction guard, which the general sync fake
// deliberately omits. A network upload must see the committed stock journal.
class GuardedProductCloud extends FakeSupabaseService {
  GuardedProductCloud(super.db);
  bool failProducts = false;
  bool enableTimers = false;
  int blockedWrites = 0;
  int uploads = 0;
  int attempts = 0;

  @override
  bool get isTestMode => !enableTimers;

  @override
  Future<bool> saveCustomProduct(CatalogProduct product) async {
    attempts++;
    if (SupabaseService.localTransactionActive) {
      blockedWrites++;
      return false;
    }
    if (failProducts || !online) return false;
    final prefs = await SharedPreferences.getInstance();
    expect(StorageService.businessTransactionActive, isFalse);
    expect(prefs.getString(StorageService.businessJournalKey), isNull);
    final stored = await StorageService().loadCustomProducts();
    final committed = stored.singleWhere((p) => p.id == product.id);
    expect(committed.stock, product.stock);
    expect(committed.inventoryMutation, product.inventoryMutation);
    final saved = InventorySyncService.merge(
      db.products[product.id]?.toJson(),
      product.toJson(),
    );
    db.products[product.id] = CatalogProduct.fromJson(saved);
    uploads++;
    return true;
  }

  @override
  Future<bool> saveCustomProductsBulk(List<CatalogProduct> products) async {
    var success = true;
    for (final product in products) {
      if (!await saveCustomProduct(product)) success = false;
    }
    return success;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late InMemoryCloudDatabase db;
  late GuardedProductCloud cloud;
  late CollectionProvider provider;
  final product = CatalogProduct(
    id: 'save-sync-product',
    name: 'Save sync product',
    firm: 'Manas Sales',
    company: 'Dabur',
    category: 'Soap',
    rate: 10,
    stock: 100,
  );

  setUp(() async {
    SharedPreferences.setMockInitialValues({
      'app_sample_data_initialized_v1': true,
      'forced_clean_transactions_v5': true,
    });
    OrderCatalogService.setCustomProducts([]);
    db = InMemoryCloudDatabase();
    cloud = GuardedProductCloud(db);
    provider = CollectionProvider(supabase: cloud, autoInitialize: false);
    await provider.initialize();
  });
  tearDown(() {
    provider.dispose();
    OrderCatalogService.setCustomProducts([]);
  });

  test(
    'online product save uploads committed stock and reports success',
    () async {
      expect(await provider.addCustomProduct(product), isTrue);
      expect(cloud.blockedWrites, 0);
      expect(cloud.uploads, 1);
      expect(db.products[product.id]?.stock, 100);
      final prefs = await SharedPreferences.getInstance();
      expect(
        prefs.getStringList('dirty_product_ids_v1'),
        isNot(contains(product.id)),
      );
      final journal = jsonDecode(
        prefs.getString(InventorySyncService.journalKey)!,
      );
      expect(journal[product.id]['totals']['stock'], 100);
    },
  );

  test(
    'failed upload remains durable and retries without duplicating stock',
    () async {
      cloud.failProducts = true;
      expect(await provider.addCustomProduct(product), isFalse);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getStringList('dirty_product_ids_v1'), contains(product.id));
      expect(
        (await StorageService().loadCustomProducts()).single.name,
        product.name,
      );
      expect(db.products, isEmpty);
      cloud.failProducts = false;
      await provider.syncAllWithCloud(
        notify: false,
        syncShopsAndRoutes: false,
        scopes: {},
      );
      expect(db.products[product.id]?.stock, 100);
      expect(
        prefs.getStringList('dirty_product_ids_v1'),
        isNot(contains(product.id)),
      );
      await provider.syncAllWithCloud(
        notify: false,
        syncShopsAndRoutes: false,
        scopes: {},
      );
      expect(cloud.uploads, 1);
      expect(db.products[product.id]?.stock, 100);
    },
  );

  test('uninitialized offline backend never reports a cloud save', () async {
    cloud.online = false;
    expect(await provider.addCustomProduct(product), isFalse);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getStringList('dirty_product_ids_v1'), contains(product.id));
    cloud.online = true;
    await provider.syncAllWithCloud(
      notify: false,
      syncShopsAndRoutes: false,
      scopes: {},
    );
    expect(db.products[product.id]?.name, product.name);
  });

  test(
    'transient product failure retries automatically and stops after success',
    () async {
      var notifiedSynced = false;
      provider.addListener(() {
        if (cloud.uploads > 0 && !provider.hasPendingCloudWrites) {
          notifiedSynced = true;
        }
      });
      cloud.failProducts = true;
      expect(await provider.addCustomProduct(product), isFalse);
      cloud.enableTimers = true;
      await provider.syncAllWithCloud(
        notify: false,
        syncShopsAndRoutes: false,
        scopes: {},
      );
      cloud.failProducts = false;
      await Future<void>.delayed(const Duration(seconds: 6));
      expect(db.products[product.id]?.stock, 100);
      expect(cloud.uploads, 1);
      expect(notifiedSynced, isTrue);
      final completedAttempts = cloud.attempts;
      await Future<void>.delayed(const Duration(seconds: 1));
      expect(cloud.attempts, completedAttempts);
      expect(provider.hasPendingCloudWrites, isFalse);
    },
  );
}
