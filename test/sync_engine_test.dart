import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:daily_collection_app/models/cash_handover_model.dart';
import 'package:daily_collection_app/models/collection_model.dart';
import 'package:daily_collection_app/models/erp_billing_models.dart';
import 'package:daily_collection_app/models/order_model.dart';
import 'package:daily_collection_app/models/pending_bill_model.dart';
import 'package:daily_collection_app/models/route_model.dart';
import 'package:daily_collection_app/models/shop_model.dart';
import 'package:daily_collection_app/models/user_model.dart';
import 'package:daily_collection_app/models/vehicle_collection_model.dart';
import 'package:daily_collection_app/providers/auth_provider.dart';
import 'package:daily_collection_app/providers/collection_provider.dart';
import 'package:daily_collection_app/services/auth_service.dart';
import 'package:daily_collection_app/services/order_catalog_service.dart';
import 'package:daily_collection_app/services/storage_service.dart';
import 'package:daily_collection_app/services/supabase_service.dart';

/// Shared in-memory cloud state representing Supabase across multiple devices.
class InMemoryCloudDatabase {
  final Map<String, RouteModel> routes = {};
  final Map<String, ShopModel> shops = {};
  final Map<String, PendingBillModel> bills = {};
  final Map<String, CollectionModel> collections = {};
  final Map<String, SalesOrderModel> orders = {};
  final Map<String, SalesBillModel> salesBills = {};
  final Map<String, DeliveryDispatchModel> dispatches = {};
  final Map<String, CatalogProduct> products = {};
  final Map<String, CashHandoverModel> handovers = {};
  final Map<String, VehicleCollectionModel> vehicleCollections = {};
  final Map<String, List<String>> routeOrders = {};
  List<String> managedVehicles = [];
  List<String> managedEmployees = [];
  List<String> deletedPendingBillTombstones = [];
  DateTime? txResetEpoch;
}

/// Device-specific cloud connector backed by [InMemoryCloudDatabase], with a
/// per-device [online] flag to simulate offline work and subsequent reconnects.
class FakeSupabaseService extends SupabaseService {
  final InMemoryCloudDatabase db;
  bool online;
  final Map<String, int> fetchCounts = {};

  FakeSupabaseService(this.db, {this.online = true}) : super.forTesting();

  CloudFetchResult<T> _countAndReturn<T>(String key, List<T> items) {
    fetchCounts[key] = (fetchCounts[key] ?? 0) + 1;
    return online
        ? CloudFetchResult(success: true, items: items)
        : const CloudFetchResult(success: false, items: []);
  }

  @override
  bool get isInitialized => online;

  @override
  bool get isTestMode => true;

  @override
  Future<void> init() async {}

  @override
  Future<CloudFetchResult<RouteModel>> fetchRoutesWithStatus() async =>
      _countAndReturn('routes', db.routes.values.toList());

  @override
  Future<bool> saveRoute(RouteModel route) async {
    if (!online) return false;
    db.routes[route.id] = route;
    return true;
  }

  @override
  Future<bool> saveRoutesBulk(List<RouteModel> routes) async {
    if (!online) return false;
    for (final r in routes) {
      db.routes[r.id] = r;
    }
    return true;
  }

  @override
  Future<bool> deleteRoute(String id) async {
    if (!online) return false;
    db.routes.remove(id);
    return true;
  }

  @override
  Future<bool> deleteRoutesBulk(List<String> ids) async {
    if (!online) return false;
    for (final id in ids) {
      db.routes.remove(id);
    }
    return true;
  }

  @override
  Future<CloudFetchResult<MapEntry<String, List<String>>>>
      fetchAllRouteOutletOrdersWithStatus() async => online
          ? CloudFetchResult(
              success: true,
              items: db.routeOrders.entries
                  .map((e) => MapEntry(e.key, List<String>.from(e.value)))
                  .toList(),
            )
          : const CloudFetchResult(success: false, items: []);

  @override
  Future<bool> saveRouteOutletOrder(String routeId, List<String> shopIds) async {
    if (!online) return false;
    db.routeOrders[routeId] = List<String>.from(shopIds);
    return true;
  }

  @override
  Future<CloudFetchResult<ShopModel>> fetchShopsWithStatus() async =>
      _countAndReturn('shops', db.shops.values.toList());

  @override
  Future<bool> saveShop(ShopModel shop) async {
    if (!online) return false;
    db.shops[shop.id] = shop;
    return true;
  }

  @override
  Future<bool> saveShopsBulk(List<ShopModel> shops) async {
    if (!online) return false;
    for (final s in shops) {
      db.shops[s.id] = s;
    }
    return true;
  }

  @override
  Future<bool> deleteShop(String id) async {
    if (!online) return false;
    db.shops.remove(id);
    return true;
  }

  @override
  Future<bool> deleteShopsBulk(List<String> ids) async {
    if (!online) return false;
    for (final id in ids) {
      db.shops.remove(id);
    }
    return true;
  }

  @override
  Future<CloudFetchResult<PendingBillModel>>
      fetchPendingBillsWithStatus() async =>
          _countAndReturn('pending_bills', db.bills.values.toList());

  @override
  Future<bool> savePendingBill(PendingBillModel bill) async {
    if (!online) return false;
    db.bills[bill.id] = bill;
    return true;
  }

  @override
  Future<bool> savePendingBillsBulk(List<PendingBillModel> bills) async {
    if (!online) return false;
    for (final b in bills) {
      db.bills[b.id] = b;
    }
    return true;
  }

  @override
  Future<bool> deletePendingBill(String id) async {
    if (!online) return false;
    db.bills.remove(id);
    return true;
  }

  @override
  Future<bool> deletePendingBillsBulk(List<String> ids) async {
    if (!online) return false;
    for (final id in ids) {
      db.bills.remove(id);
    }
    return true;
  }

  @override
  Future<CloudFetchResult<CollectionModel>>
      fetchCollectionsWithStatus() async =>
          _countAndReturn('collections', db.collections.values.toList());

  @override
  Future<bool> saveCollection(CollectionModel collection) async {
    if (!online) return false;
    db.collections[collection.id] = collection;
    return true;
  }

  @override
  Future<bool> saveCollectionsBulk(List<CollectionModel> collections) async {
    if (!online) return false;
    for (final c in collections) {
      db.collections[c.id] = c;
    }
    return true;
  }

  @override
  Future<bool> deleteCollection(String id) async {
    if (!online) return false;
    db.collections.remove(id);
    return true;
  }

  @override
  Future<bool> deleteCollectionsBulk(List<String> ids) async {
    if (!online) return false;
    for (final id in ids) {
      db.collections.remove(id);
    }
    return true;
  }

  @override
  Future<CloudFetchResult<String>>
      fetchDeletedPendingBillTombstonesWithStatus() async => online
          ? CloudFetchResult(
              success: true,
              items: List<String>.from(db.deletedPendingBillTombstones),
            )
          : const CloudFetchResult(success: false, items: []);

  @override
  Future<bool> saveDeletedPendingBillTombstones(List<String> billIds) async {
    if (!online) return false;
    db.deletedPendingBillTombstones = List<String>.from(billIds);
    return true;
  }

  @override
  Future<CloudFetchResult<DateTime?>>
      fetchTransactionResetEpochWithStatus() async => online
          ? CloudFetchResult(
              success: true,
              items: db.txResetEpoch == null ? const [] : [db.txResetEpoch],
            )
          : const CloudFetchResult(success: false, items: []);

  @override
  Future<bool> saveTransactionResetEpoch(DateTime epoch) async {
    if (!online) return false;
    db.txResetEpoch = epoch.toUtc();
    return true;
  }

  @override
  Future<bool> clearAllBillsAndCollections() async {
    if (!online) return false;
    db.collections.clear();
    db.bills.clear();
    return true;
  }

  @override
  Future<bool> clearAllTransactions({DateTime? resetEpoch}) async {
    if (!online) return false;
    db.collections.clear();
    db.bills.clear();
    db.orders.clear();
    db.salesBills.clear();
    db.dispatches.clear();
    db.handovers.clear();
    db.vehicleCollections.clear();
    db.deletedPendingBillTombstones.clear();
    db.txResetEpoch = (resetEpoch ?? DateTime.now()).toUtc();
    return true;
  }

  @override
  Future<CloudFetchResult<SalesBillModel>> fetchSalesBillsWithStatus() async =>
      _countAndReturn('sales_bills', db.salesBills.values.toList());

  @override
  Future<bool> saveSalesBillsBulk(List<SalesBillModel> bills) async {
    if (!online) return false;
    for (final b in bills) {
      db.salesBills[b.id] = b;
    }
    return true;
  }

  @override
  Future<bool> deleteSalesBillsBulk(List<String> ids) async {
    if (!online) return false;
    for (final id in ids) {
      db.salesBills.remove(id);
    }
    return true;
  }

  @override
  Future<CloudFetchResult<DeliveryDispatchModel>>
      fetchDeliveryDispatchesWithStatus() async =>
          _countAndReturn('dispatches', db.dispatches.values.toList());

  @override
  Future<bool> saveDeliveryDispatchesBulk(
    List<DeliveryDispatchModel> list,
  ) async {
    if (!online) return false;
    for (final d in list) {
      db.dispatches[d.pendingBillId] = d;
    }
    return true;
  }

  @override
  Future<bool> deleteDeliveryDispatchesBulk(List<String> pendingBillIds) async {
    if (!online) return false;
    for (final id in pendingBillIds) {
      db.dispatches.remove(id);
    }
    return true;
  }

  @override
  Future<CloudFetchResult<SalesOrderModel>>
      fetchSalesOrdersWithStatus() async =>
          _countAndReturn('orders', db.orders.values.toList());

  @override
  Future<bool> saveSalesOrder(SalesOrderModel order) async {
    if (!online) return false;
    db.orders[order.id] = order;
    return true;
  }

  @override
  Future<bool> saveSalesOrdersBulk(List<SalesOrderModel> orders) async {
    if (!online) return false;
    for (final o in orders) {
      db.orders[o.id] = o;
    }
    return true;
  }

  @override
  Future<bool> deleteSalesOrder(String orderId) async {
    if (!online) return false;
    db.orders.remove(orderId);
    return true;
  }

  @override
  Future<bool> deleteSalesOrdersBulk(List<String> orderIds) async {
    if (!online) return false;
    for (final id in orderIds) {
      db.orders.remove(id);
    }
    return true;
  }

  @override
  Future<CloudFetchResult<CatalogProduct>>
      fetchCustomProductsWithStatus() async =>
          _countAndReturn('products', db.products.values.toList());

  @override
  Future<bool> saveCustomProduct(CatalogProduct product) async {
    if (!online) return false;
    db.products[product.id] = product;
    return true;
  }

  @override
  Future<bool> saveCustomProductsBulk(List<CatalogProduct> products) async {
    if (!online) return false;
    for (final p in products) {
      db.products[p.id] = p;
    }
    return true;
  }

  @override
  Future<bool> deleteCustomProduct(String productId) async {
    if (!online) return false;
    db.products.remove(productId);
    return true;
  }

  @override
  Future<bool> deleteCustomProductsBulk(List<String> productIds) async {
    if (!online) return false;
    for (final id in productIds) {
      db.products.remove(id);
    }
    return true;
  }

  @override
  Future<CloudFetchResult<CashHandoverModel>>
      fetchCashHandoversWithStatus() async =>
          _countAndReturn('handovers', db.handovers.values.toList());

  @override
  Future<bool> saveCashHandover(CashHandoverModel h) async {
    if (!online) return false;
    db.handovers[h.id] = h;
    return true;
  }

  @override
  Future<bool> saveCashHandoversBulk(List<CashHandoverModel> list) async {
    if (!online) return false;
    for (final h in list) {
      db.handovers[h.id] = h;
    }
    return true;
  }

  @override
  Future<bool> deleteCashHandover(String id) async {
    if (!online) return false;
    db.handovers.remove(id);
    return true;
  }

  @override
  Future<bool> deleteCashHandoversBulk(List<String> ids) async {
    if (!online) return false;
    for (final id in ids) {
      db.handovers.remove(id);
    }
    return true;
  }

  @override
  Future<CloudFetchResult<VehicleCollectionModel>>
      fetchVehicleCollectionsWithStatus() async => _countAndReturn(
          'vehicle_collections', db.vehicleCollections.values.toList());

  @override
  Future<bool> saveVehicleCollection(VehicleCollectionModel vc) async {
    if (!online) return false;
    db.vehicleCollections[vc.id] = vc;
    return true;
  }

  @override
  Future<bool> saveVehicleCollectionsBulk(
      List<VehicleCollectionModel> list) async {
    if (!online) return false;
    for (final vc in list) {
      db.vehicleCollections[vc.id] = vc;
    }
    return true;
  }

  @override
  Future<bool> deleteVehicleCollection(String id) async {
    if (!online) return false;
    db.vehicleCollections.remove(id);
    return true;
  }

  @override
  Future<bool> deleteVehicleCollectionsBulk(List<String> ids) async {
    if (!online) return false;
    for (final id in ids) {
      db.vehicleCollections.remove(id);
    }
    return true;
  }

  @override
  Future<CloudFetchResult<String>> fetchManagedVehiclesWithStatus() async =>
      _countAndReturn('vehicles', List<String>.from(db.managedVehicles));

  @override
  Future<bool> saveManagedVehicles(List<String> vehicles) async {
    if (!online) return false;
    db.managedVehicles = List<String>.from(vehicles);
    return true;
  }

  @override
  Future<CloudFetchResult<String>> fetchManagedEmployeesWithStatus() async =>
      online
          ? CloudFetchResult(
              success: true, items: List<String>.from(db.managedEmployees))
          : const CloudFetchResult(success: false, items: []);

  @override
  Future<bool> saveManagedEmployees(List<String> employees) async {
    if (!online) return false;
    db.managedEmployees = List<String>.from(employees);
    return true;
  }

  @override
  Stream<List<RouteModel>>? streamRoutes() => null;

  @override
  Stream<List<ShopModel>>? streamShops() => null;

  @override
  Stream<List<CollectionModel>>? streamCollections() => null;

  @override
  Stream<List<PendingBillModel>>? streamPendingBills() => null;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    OrderCatalogService.setCustomProducts([]);
  });

  group('Production Sync Engine Tests', () {
    test(
        'Offline route, shop, and outlet-order mutations flush cleanly on reconnect without overwrite',
        () async {
      final cloudDb = InMemoryCloudDatabase();
      final offlineBackend = FakeSupabaseService(cloudDb, online: false);
      final providerA =
          CollectionProvider(supabase: offlineBackend, autoInitialize: false);
      await providerA.initialize();

      // Offline create route, shop, another shop, and custom sequence
      final route = await providerA.addRoute(name: 'Chakan Beat', priority: 1);
      final shop1 = await providerA.addShop(
        name: 'Ganesh Super Market',
        routeId: route.id,
        routeName: route.name,
        mobileNumber: '9876543210',
        address: 'Main Chowk',
      );
      final shop2 = await providerA.addShop(
        name: 'Kaveri Kirana',
        routeId: route.id,
        routeName: route.name,
        mobileNumber: '9123456789',
        address: 'Station Road',
      );
      await providerA.reorderShopsForRoute(route.id, [shop2.id, shop1.id]);

      expect(cloudDb.routes.isEmpty, isTrue);
      expect(cloudDb.shops.isEmpty, isTrue);

      // Simulate another route already in cloud before reconnect
      cloudDb.routes['r-remote'] = RouteModel(
        id: 'r-remote',
        name: 'Bhosari Beat',
        priority: 2,
      );

      // Reconnect & sync
      offlineBackend.online = true;
      final ok = await providerA.syncAllWithCloud(syncShopsAndRoutes: true);
      expect(ok, isTrue);

      // Both offline and remote routes/shops & route outlet order exist in cloud & local!
      expect(cloudDb.routes.containsKey(route.id), isTrue);
      expect(cloudDb.routes.containsKey('r-remote'), isTrue);
      expect(cloudDb.shops.length, 2);
      expect(cloudDb.routeOrders[route.id], [shop2.id, shop1.id]);

      // Fresh Device B pulls routes, shops, and exact custom outlet sequence
      SharedPreferences.setMockInitialValues({});
      final backendB = FakeSupabaseService(cloudDb, online: true);
      final providerB =
          CollectionProvider(supabase: backendB, autoInitialize: false);
      await providerB.initialize();
      await providerB.syncAllWithCloud(syncShopsAndRoutes: true);

      expect(providerB.routes.length, 2);
      final deviceBShops = providerB.getShopsForRoute(route.id);
      expect(deviceBShops.map((s) => s.id).toList(), [shop2.id, shop1.id]);
    });

    test(
        'Offline deletes keep tombstones until cloud confirms and do NOT resurrect on other devices',
        () async {
      final cloudDb = InMemoryCloudDatabase();
      final backendA = FakeSupabaseService(cloudDb, online: true);
      final providerA =
          CollectionProvider(supabase: backendA, autoInitialize: false);
      await providerA.initialize();

      final pb = PendingBillModel(
        id: 'pb-101',
        businessName: 'Purva Enterprises',
        shopId: 's-1',
        shopName: 'Sahyadri Mart',
        routeId: 'r-1',
        routeName: 'Alandi',
        billNumber: 'PE-101',
        invoiceDate: DateTime(2026, 11, 20),
        deliveryDate: DateTime(2026, 11, 20),
        totalAmount: 10000,
        collectedAmount: 5000,
        status: 'partial',
      );
      await providerA.addPendingBill(pb);
      final coll = CollectionModel(
        id: 'col-101',
        businessName: 'Purva Enterprises',
        shopId: 's-1',
        shopName: 'Sahyadri Mart',
        routeId: 'r-1',
        routeName: 'Alandi',
        billNumber: 'PE-101',
        billAmount: 10000,
        collectedAmount: 5000,
        balanceRemaining: 5000,
        paymentMode: PaymentMode.cash,
        salesmanName: 'Akash',
        collectedAt: DateTime(2026, 11, 20),
      );
      await providerA.addCollection(coll);

      expect(cloudDb.bills.containsKey('pb-101'), isTrue);
      expect(cloudDb.collections.containsKey('col-101'), isTrue);

      // Go offline on Device A and delete the collection
      backendA.online = false;
      await providerA.deleteCollection('col-101');

      // Locally bill reverted to pending (0 collected); cloud still has old collection
      expect(providerA.collections, isEmpty);
      expect(providerA.allPendingBills.first.collectedAmount, 0);
      expect(cloudDb.collections.containsKey('col-101'), isTrue);

      // Even if restarted offline, collection must stay deleted and bill stays reverted
      final providerARestart =
          CollectionProvider(supabase: backendA, autoInitialize: false);
      await providerARestart.initialize();
      expect(providerARestart.collections, isEmpty);
      expect(providerARestart.allPendingBills.first.collectedAmount, 0);

      // Now go online and sync -> delete + bill revert push cleanly without resurrection!
      backendA.online = true;
      await providerARestart.syncAllWithCloud();
      expect(cloudDb.collections.containsKey('col-101'), isFalse);
      expect(cloudDb.bills['pb-101']!.collectedAmount, 0);
      expect(cloudDb.bills['pb-101']!.status, 'pending');

      // Now delete the pending bill offline -> reconnect -> verify cloud deletes it cleanly
      backendA.online = false;
      await providerARestart.deletePendingBill('pb-101');
      expect(providerARestart.allPendingBills, isEmpty);
      expect(cloudDb.bills.containsKey('pb-101'), isTrue);

      backendA.online = true;
      await providerARestart.syncAllWithCloud();
      expect(cloudDb.bills.containsKey('pb-101'), isFalse);
    });

    test(
        'Cloud collection deletion updates synced Device A bill downward without old resurrection bug',
        () async {
      final cloudDb = InMemoryCloudDatabase();
      final backendA = FakeSupabaseService(cloudDb, online: true);
      final providerA =
          CollectionProvider(supabase: backendA, autoInitialize: false);
      await providerA.initialize();

      await providerA.addPendingBill(PendingBillModel(
        id: 'pb-200',
        businessName: 'Manas Sales',
        shopId: 's-2',
        shopName: 'Laxmi Store',
        routeId: 'r-2',
        routeName: 'Moshy',
        billNumber: 'MS-200',
        invoiceDate: DateTime(2026, 11, 21),
        deliveryDate: DateTime(2026, 11, 21),
        totalAmount: 12000,
        collectedAmount: 12000,
        status: 'paid',
      ));

      // Device B / Super Admin deletes payment and sets bill back to unpaid in cloud
      cloudDb.bills['pb-200'] = cloudDb.bills['pb-200']!
          .copyWith(collectedAmount: 0, status: 'pending');

      await providerA.syncAllWithCloud();
      expect(providerA.allPendingBills.first.collectedAmount, 0);
      expect(providerA.allPendingBills.first.status, 'pending');
      expect(cloudDb.bills['pb-200']!.collectedAmount, 0);
    });

    test(
        'CashHandovers, VehicleCollections, Managed Vehicles/Employees, Orders & Custom Products sync bidirectionally',
        () async {
      final cloudDb = InMemoryCloudDatabase();
      final backendA = FakeSupabaseService(cloudDb, online: false);
      final providerA =
          CollectionProvider(supabase: backendA, autoInitialize: false);
      await providerA.initialize();

      final handover = CashHandoverModel(
        id: 'ch-1',
        date: DateTime(2026, 11, 24),
        createdAt: DateTime(2026, 11, 24, 18, 0),
        salesmanName: 'Akash',
        receivedByName: 'Owner',
        businessName: 'Purva Enterprises',
        count500: 4,
        count200: 0,
        count100: 0,
        count50: 0,
        count20: 0,
        count10: 0,
        coinsAmount: 0,
        totalCounted: 2000,
        totalExpected: 2000,
        variance: 0,
      );
      await providerA.saveCashHandover(handover);

      final vc = VehicleCollectionModel(
        id: 'vc-1',
        date: DateTime(2026, 11, 24),
        vehicleNo: 'MH 14 XX 9999',
        bills: [VehicleBillEntry(billNumber: 'B1', amount: 5000, shopName: 'S1')],
        employeeName: 'Driver 1',
      );
      await providerA.saveVehicleCollection(vc);
      await providerA.addVehicle('MH 12 ZZ 1111');
      await providerA.addEmployee('Ramesh');

      final order = SalesOrderModel(
        id: 'ord-1',
        orderNumber: 'ORD-101',
        firm: 'Purva Enterprises',
        routeId: 'r-1',
        routeName: 'Chakan',
        shopId: 's-1',
        shopName: 'ATA Kirana',
        shopMobile: '9999999999',
        salesmanName: 'Akash',
        orderDate: DateTime(2026, 11, 24),
        items: [],
        totalAmount: 1500,
        totalQuantity: 3,
      );
      await providerA.addSalesOrder(order);

      final customProd = CatalogProduct(
        id: 'cp-test-1',
        firm: 'Purva Enterprises',
        company: 'Wipro',
        category: 'Soaps',
        name: 'Santoor Promo Pack',
        packing: '100g',
        rate: 45,
      );
      await providerA.addCustomProduct(customProd);

      // Reconnect & sync Device A -> Cloud
      backendA.online = true;
      await providerA.syncAllWithCloud();

      expect(cloudDb.handovers.containsKey('ch-1'), isTrue);
      expect(cloudDb.vehicleCollections.containsKey('vc-1'), isTrue);
      expect(cloudDb.managedVehicles.contains('MH 12 ZZ 1111'), isTrue);
      expect(cloudDb.managedEmployees.contains('Ramesh'), isTrue);
      expect(cloudDb.orders.containsKey('ord-1'), isTrue);
      expect(cloudDb.products.containsKey('cp-test-1'), isTrue);

      // Simulate Order status update & custom product delete in Cloud
      cloudDb.orders['ord-1'] = order.copyWith(
        status: 'Delivered',
        updatedAt: DateTime.now().add(const Duration(seconds: 5)),
      );

      // Device B syncs everything cleanly
      SharedPreferences.setMockInitialValues({});
      final backendB = FakeSupabaseService(cloudDb, online: true);
      final providerB =
          CollectionProvider(supabase: backendB, autoInitialize: false);
      await providerB.initialize();
      await providerB.syncAllWithCloud();

      expect(providerB.cashHandovers.length, 1);
      expect(providerB.cashHandovers.first.totalCounted, 2000);
      expect(providerB.vehicleCollections.length, 1);
      expect(providerB.vehicleCollections.first.vehicleNo, 'MH 14 XX 9999');
      expect(providerB.vehicles.contains('MH 12 ZZ 1111'), isTrue);
      expect(providerB.employees.contains('Ramesh'), isTrue);
      expect(providerB.salesOrders.first.status, 'Delivered');
      expect(providerB.customProducts.any((p) => p.id == 'cp-test-1'), isTrue);

      // Delete order & handover & custom product on Device A -> verify removed on Device B
      await providerA.syncAllWithCloud();
      expect(providerA.salesOrders.first.status, 'Delivered');

      await providerA.deleteSalesOrder('ord-1');
      await providerA.deleteCashHandover('ch-1');
      await providerA.deleteVehicleCollection('vc-1');
      await providerA.deleteCustomProduct('cp-test-1');

      await providerB.syncAllWithCloud();
      expect(providerB.salesOrders, isEmpty);
      expect(providerB.cashHandovers, isEmpty);
      expect(providerB.vehicleCollections, isEmpty);
      expect(providerB.customProducts, isEmpty);

      // Suppress unused import lint if StorageService isn't referenced directly
      expect(StorageService.keyPendingTimelineIds, isNotEmpty);
    });

    test(
        'AuthProvider.updateCurrentLocation preserves latest assignedRouteIds & applySyncedUsers syncs routes live',
        () async {
      final initialUser = UserModel(
        id: 'user_akash',
        phone: '8605131764',
        name: 'Akash',
        role: UserRole.salesman,
        password: 'pass123',
        assignedRouteIds: ['r1'],
      );
      final updatedOnAdmin = initialUser.copyWith(
        assignedRouteIds: ['r1', 'r2', 'r3'],
      );

      // Store updated route assignment in local Auth cache simulating Super Admin save
      final authService = AuthService();
      await authService.saveUsersLocally([updatedOnAdmin]);
      await authService.saveSession(initialUser.id);

      final authProvider = AuthProvider();
      await authProvider.initialize();
      expect(authProvider.currentUser?.assignedRouteIds, ['r1', 'r2', 'r3']);

      // Simulate stale route list before GPS ping vs fresh admin edit
      final adminReassigned = updatedOnAdmin.copyWith(
        assignedRouteIds: ['r9', 'r10'],
      );
      await authService.saveUsersLocally([adminReassigned]);

      await authProvider.updateCurrentLocation(18.75, 73.85, landmark: 'Chakan');
      expect(authProvider.currentUser?.assignedRouteIds, ['r9', 'r10']);
      expect(authProvider.currentUser?.latitude, 18.75);

      // Now sync arrives with an updated route list and preserves recent local GPS
      final remoteUsers = [
        adminReassigned.copyWith(assignedRouteIds: ['r99']),
      ];
      await authProvider.applySyncedUsers(remoteUsers);
      expect(authProvider.currentUser?.assignedRouteIds, ['r99']);
      expect(authProvider.currentUser?.latitude, 18.75);

      // Deactivating user signs them out cleanly
      await authProvider.applySyncedUsers([
        adminReassigned.copyWith(isActive: false),
      ]);
      expect(authProvider.isAuthenticated, isFalse);
    });

    test(
        'SupabaseService.classifyRealtimeSignal ignores location heartbeats & isolates app_users table prefixes',
        () {
      expect(
        SupabaseService.classifyRealtimeSignal(
          'app_users',
          newRecord: {'id': 'tl_user_1_17967', 'role': 'timeline'},
        ),
        isNull,
      );
      expect(
        SupabaseService.classifyRealtimeSignal(
          'app_users',
          newRecord: {'id': 'att_rec_123', 'role': 'attendance'},
        ),
        isNull,
      );
      expect(
        SupabaseService.classifyRealtimeSignal(
          'app_users',
          newRecord: {'id': 'user_akash', 'role': 'order', 'latitude': 18.7},
        ),
        equals('app_users:staff'),
      );
      expect(
        SupabaseService.classifyRealtimeSignal(
          'app_users',
          newRecord: {'id': 'so_ORD-1', 'role': 'sales_order'},
        ),
        equals('app_users:orders'),
      );
      expect(
        SupabaseService.classifyRealtimeSignal(
          'app_users',
          oldRecord: {'id': 'sbill_SB-9'},
        ),
        equals('app_users:sales_bills'),
      );
      expect(
        SupabaseService.classifyRealtimeSignal(
          'app_users',
          newRecord: {'id': 'pbill_PB-2', 'role': 'purchase_bill'},
        ),
        equals('app_users:purchase_bills'),
      );
      expect(
        SupabaseService.classifyRealtimeSignal(
          'app_users',
          newRecord: {'id': 'cp_101', 'role': 'custom_product'},
        ),
        equals('app_users:products'),
      );
      expect(
        SupabaseService.classifyRealtimeSignal(
          'app_users',
          newRecord: {'id': 'route_order_r1', 'role': 'route_order'},
        ),
        equals('routes'),
      );
      expect(
        SupabaseService.classifyRealtimeSignal(
          'app_users',
          newRecord: {'id': 'cnote_1', 'role': 'credit_note'},
        ),
        equals('app_users:notes'),
      );
      expect(
        SupabaseService.classifyRealtimeSignal('collections'),
        equals('collections'),
      );
    });

    test(
        'Egress-safe selective sync & cooldown skip unchanged heavy tables and repeated screen syncs',
        () async {
      final db = InMemoryCloudDatabase();
      final r1 = RouteModel(id: 'r_egress', name: 'Chakan');
      final s1 = ShopModel(
        id: 's_egress',
        name: 'Shree Mart',
        address: 'Main',
        mobileNumber: '9800000001',
        routeId: r1.id,
        routeName: r1.name,
      );
      const p1 = CatalogProduct(
        id: 'cp_egress_1',
        name: 'Dermicool 50g',
        company: 'Dabur',
        category: 'Powder',
        subcategory: 'Cooling',
        packing: '50g',
        mrp: 50,
        rate: 34.5,
      );
      db.routes[r1.id] = r1;
      db.shops[s1.id] = s1;
      db.products[p1.id] = p1;

      SharedPreferences.setMockInitialValues({});
      final backend = FakeSupabaseService(db, online: true);
      final provider =
          CollectionProvider(supabase: backend, autoInitialize: false);
      await provider.initialize();

      // 1. Initial initialize() prefetches routes/shops ONCE and background-syncs products ONCE
      await provider.syncLightweightOperationalIfStale(
        minAge: const Duration(seconds: 60),
      );
      expect(backend.fetchCounts['routes'], equals(1));
      expect(backend.fetchCounts['shops'], equals(1));
      expect(backend.fetchCounts['products'], equals(1));

      backend.fetchCounts.clear();

      // 2. Screen open within cooldown makes ZERO cloud fetches
      await provider.syncLightweightOperationalIfStale(
        minAge: const Duration(seconds: 60),
      );
      expect(backend.fetchCounts, isEmpty);

      // 3. Stale operational sync pulls collections/orders/bills but SKIPS routes, shops, products & configs
      await provider.syncLightweightOperationalIfStale(minAge: Duration.zero);
      expect(backend.fetchCounts['collections'], equals(1));
      expect(backend.fetchCounts['pending_bills'], equals(1));
      expect(backend.fetchCounts['orders'], equals(1));
      expect(backend.fetchCounts['products'], isNull);
      expect(backend.fetchCounts['routes'], isNull);
      expect(backend.fetchCounts['shops'], isNull);
      expect(backend.fetchCounts['vehicles'], isNull);

      backend.fetchCounts.clear();

      // 4. Narrow Realtime signal for orders ONLY fetches orders (0 unrelated table egress)
      await provider.syncAllWithCloud(
        notify: false,
        syncShopsAndRoutes: false,
        scopes: const {CollectionProvider.syncScopeOrders},
      );
      expect(backend.fetchCounts['orders'], equals(1));
      expect(backend.fetchCounts['collections'], isNull);
      expect(backend.fetchCounts['pending_bills'], isNull);
      expect(backend.fetchCounts['products'], isNull);
      expect(backend.fetchCounts['routes'], isNull);
      expect(backend.fetchCounts['shops'], isNull);
    });

    test(
        'Deleted pending bill (even with dispatch) never resurrects after refresh or across devices',
        () async {
      final db = InMemoryCloudDatabase();
      final route = RouteModel(id: 'r_del', name: 'Pabal Road');
      final shop = ShopModel(
        id: 's_del',
        name: 'Aditya Dairy',
        address: 'Main',
        mobileNumber: '9800000002',
        routeId: route.id,
        routeName: route.name,
      );
      final bill = PendingBillModel(
        id: 'pb_del_1',
        businessName: 'Purva Enterprises',
        routeId: route.id,
        routeName: route.name,
        shopId: shop.id,
        shopName: shop.name,
        invoiceDate: DateTime.utc(2026, 12, 11),
        deliveryDate: DateTime.utc(2026, 12, 11),
        billNumber: 'PE-2612-010',
        totalAmount: 90,
        status: 'pending',
        createdAt: DateTime.utc(2026, 12, 11),
      );
      final dispatch = DeliveryDispatchModel(
        pendingBillId: bill.id,
        salesBillId: 'sb_del_1',
        billNumber: bill.billNumber,
        businessName: bill.businessName,
        shopId: shop.id,
        shopName: shop.name,
        routeId: route.id,
        routeName: route.name,
        billDate: bill.invoiceDate,
        dispatchDate: bill.deliveryDate,
        driverId: 'drv_1',
        driverName: 'Driver',
        vehicleNo: 'MH-14',
        status: 'assigned',
        assignedBy: 'Office',
        assignedAt: DateTime.utc(2026, 12, 11),
      );
      db.routes[route.id] = route;
      db.shops[shop.id] = shop;
      db.bills[bill.id] = bill;
      db.dispatches[bill.id] = dispatch;

      // Device A loads, goes offline/has dirty state on Device B, then Device A deletes
      SharedPreferences.setMockInitialValues({});
      final providerA = CollectionProvider(
        supabase: FakeSupabaseService(db, online: true),
        autoInitialize: false,
      );
      await providerA.initialize();
      await providerA.syncAllWithCloud(notify: false);
      expect(providerA.allPendingBills.map((b) => b.id), contains(bill.id));

      // Device B also caches and dirties the bill offline before Device A deletes it
      SharedPreferences.setMockInitialValues({});
      final backendB = FakeSupabaseService(db, online: true);
      final providerB = CollectionProvider(
        supabase: backendB,
        autoInitialize: false,
      );
      await providerB.initialize();
      await providerB.syncAllWithCloud(notify: false);
      backendB.online = false;
      await providerB.updatePendingBill(bill.copyWith(totalAmount: 95));

      // Device A deletes the pending bill cleanly (must also clear dispatch without re-saving bill)
      await providerA.deletePendingBill(bill.id);
      expect(providerA.allPendingBills.any((b) => b.id == bill.id), isFalse);
      expect(db.bills.containsKey(bill.id), isFalse);
      expect(db.deletedPendingBillTombstones, contains(bill.id));

      // Simulate browser refresh on Device A
      final snapshotAfterDelete = await StorageService().loadPendingBills();
      expect(snapshotAfterDelete.any((b) => b.id == bill.id), isFalse);

      // Device B comes back online and syncs: tombstone prevents Device B from resurrecting it
      backendB.online = true;
      await providerB.syncAllWithCloud(notify: false);
      expect(providerB.allPendingBills.any((b) => b.id == bill.id), isFalse);
      expect(db.bills.containsKey(bill.id), isFalse);

      // Device A refreshes again: bill stays permanently deleted
      await providerA.syncAllWithCloud(notify: false);
      expect(providerA.allPendingBills.any((b) => b.id == bill.id), isFalse);
    });

    test(
        'resetTransactions clears all bills/orders/salesBills across devices while keeping masters',
        () async {
      final db = InMemoryCloudDatabase();
      final route = RouteModel(id: 'r_keep', name: 'Chakan');
      final shop = ShopModel(
        id: 's_keep',
        name: 'Shree Mart',
        address: 'Main',
        mobileNumber: '9800000003',
        routeId: route.id,
        routeName: route.name,
      );
      const product = CatalogProduct(
        id: 'cp_keep_1',
        name: 'Santoor 100g',
        company: 'Wipro',
        category: 'Soap',
        subcategory: 'Bath',
        packing: '100g',
        mrp: 40,
        rate: 32,
        stock: 50,
      );
      final oldCreated = DateTime.now().toUtc().subtract(
        const Duration(days: 2),
      );
      final oldBill = PendingBillModel(
        id: 'pb_old_1',
        businessName: 'Purva Enterprises',
        routeId: route.id,
        routeName: route.name,
        shopId: shop.id,
        shopName: shop.name,
        invoiceDate: oldCreated,
        deliveryDate: oldCreated,
        billNumber: 'PE-2612-001',
        totalAmount: 1560,
        status: 'pending',
        createdAt: oldCreated,
      );
      final oldSalesBill = SalesBillModel(
        id: 'sb_old_1',
        billNumber: 'PE-2612-001',
        firm: 'Purva Enterprises',
        routeId: route.id,
        routeName: route.name,
        shopId: shop.id,
        shopName: shop.name,
        billDate: oldCreated,
        items: const [],
        subtotal: 1560,
        totalGst: 0,
        roundOff: 0,
        grandTotal: 1560,
        pendingBillId: oldBill.id,
        createdAt: oldCreated,
      );
      final oldOrder = SalesOrderModel(
        id: 'ord_old_1',
        orderNumber: 'ORD-1',
        firm: 'Purva Enterprises',
        routeId: route.id,
        routeName: route.name,
        shopId: shop.id,
        shopName: shop.name,
        shopMobile: shop.mobileNumber,
        salesmanName: 'Akash',
        orderDate: oldCreated,
        items: const [],
        totalAmount: 500,
        totalQuantity: 10,
      );
      db.routes[route.id] = route;
      db.shops[shop.id] = shop;
      db.products[product.id] = product;
      db.bills[oldBill.id] = oldBill;
      db.salesBills[oldSalesBill.id] = oldSalesBill;
      db.orders[oldOrder.id] = oldOrder;

      // Device B holds stale dirty transactions offline before reset happens
      SharedPreferences.setMockInitialValues({});
      final backendB = FakeSupabaseService(db, online: true);
      final providerB = CollectionProvider(
        supabase: backendB,
        autoInitialize: false,
      );
      await providerB.initialize();
      await providerB.syncAllWithCloud(notify: false);
      backendB.online = false;
      await providerB.updatePendingBill(oldBill.copyWith(totalAmount: 1600));

      // Device A resets all transactions
      SharedPreferences.setMockInitialValues({});
      final providerA = CollectionProvider(
        supabase: FakeSupabaseService(db, online: true),
        autoInitialize: false,
      );
      await providerA.initialize();
      await providerA.syncAllWithCloud(notify: false);
      await providerA.resetTransactions();

      expect(providerA.allPendingBills, isEmpty);
      expect(providerA.salesBills, isEmpty);
      expect(providerA.salesOrders, isEmpty);
      expect(db.bills, isEmpty);
      expect(db.salesBills, isEmpty);
      expect(db.orders, isEmpty);
      expect(db.txResetEpoch, isNotNull);

      // Device B reconnects: cloud reset epoch must wipe stale local cache WITHOUT re-uploading oldBill!
      backendB.online = true;
      await providerB.syncAllWithCloud(notify: false);
      expect(providerB.allPendingBills, isEmpty);
      expect(providerB.salesBills, isEmpty);
      expect(providerB.salesOrders, isEmpty);
      expect(db.bills, isEmpty);

      // All master data & stock must remain completely untouched
      expect(providerB.routes.length, equals(1));
      expect(providerB.allShops.length, equals(1));
      expect(db.products[product.id]?.stock, equals(50));
    });

    test(
        'Cloud sync preserves real UUID outlets named ATA Kirana / Om Traders and keeps distinct same-name stores with different address or phone',
        () async {
      final db = InMemoryCloudDatabase();
      final route = RouteModel(id: 'r1', name: 'Chakan');
      db.routes[route.id] = route;

      // Real UUID outlets that were previously wrongly classified by dummyNames
      db.shops['8af5a7b7-5181-4d35-a2f9-5980ebee738d'] = ShopModel(
        id: '8af5a7b7-5181-4d35-a2f9-5980ebee738d',
        name: 'ATA Kirana',
        address: 'Chakan',
        mobileNumber: '9822000001',
        routeId: route.id,
        routeName: route.name,
      );
      db.shops['uuid-om-traders'] = ShopModel(
        id: 'uuid-om-traders',
        name: 'Om Traders',
        address: 'Market Yard',
        mobileNumber: '9822000002',
        routeId: route.id,
        routeName: route.name,
      );
      // Distinct branches sharing the same name & routeId but different address & mobile
      db.shops['uuid-chaudhari-1'] = ShopModel(
        id: 'uuid-chaudhari-1',
        name: 'NEW CHAUDHARI TRADERS',
        address: 'Waghjainagar',
        mobileNumber: '7023563311',
        routeId: route.id,
        routeName: route.name,
      );
      db.shops['uuid-chaudhari-2'] = ShopModel(
        id: 'uuid-chaudhari-2',
        name: 'NEW CHAUDHARI TRADERS',
        address: 'Kharabwadi',
        mobileNumber: '7028781705',
        routeId: route.id,
        routeName: route.name,
      );
      // True duplicate (same name, routeId, address, mobile) -> deduplicated to 1
      db.shops['uuid-ambe-1'] = ShopModel(
        id: 'uuid-ambe-1',
        name: 'Mam Ambe Traders',
        address: 'Kadus',
        mobileNumber: '8248763286',
        routeId: route.id,
        routeName: route.name,
      );
      db.shops['uuid-ambe-2'] = ShopModel(
        id: 'uuid-ambe-2',
        name: 'Mam Ambe Traders',
        address: ' Kadus ',
        mobileNumber: '+91 82487 63286',
        routeId: route.id,
        routeName: route.name,
      );
      // Legacy sample seed ID must still be purged from cloud
      db.shops['shop-legacy-seed'] = ShopModel(
        id: 'shop-legacy-seed',
        name: 'Legacy Sample',
        address: '',
        mobileNumber: '',
        routeId: route.id,
        routeName: route.name,
      );

      SharedPreferences.setMockInitialValues({});
      final provider = CollectionProvider(
        supabase: FakeSupabaseService(db, online: true),
        autoInitialize: false,
      );
      await provider.initialize();
      await provider.syncAllWithCloud(
        notify: false,
        syncShopsAndRoutes: true,
      );

      expect(
        db.shops.containsKey('8af5a7b7-5181-4d35-a2f9-5980ebee738d'),
        isTrue,
      );
      expect(db.shops.containsKey('uuid-om-traders'), isTrue);
      expect(db.shops.containsKey('shop-legacy-seed'), isFalse);

      final ids = provider.allShops.map((s) => s.id).toSet();
      expect(ids, contains('8af5a7b7-5181-4d35-a2f9-5980ebee738d'));
      expect(ids, contains('uuid-om-traders'));
      expect(ids, containsAll(['uuid-chaudhari-1', 'uuid-chaudhari-2']));
      expect(
        provider.allShops.where((s) => s.name == 'Mam Ambe Traders').length,
        equals(1),
      );
      expect(provider.allShops.length, equals(5));
    });
  });
}
