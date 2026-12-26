import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:daily_collection_app/models/order_model.dart';
import 'package:daily_collection_app/models/shop_model.dart';
import 'package:daily_collection_app/models/user_model.dart';
import 'package:daily_collection_app/providers/auth_provider.dart';
import 'package:daily_collection_app/providers/collection_provider.dart';
import 'package:daily_collection_app/screens/office_billing_hub_screen.dart';
import 'package:daily_collection_app/services/inventory_sync_service.dart';
import 'package:daily_collection_app/services/order_catalog_service.dart';
import 'package:daily_collection_app/services/storage_service.dart';
import 'package:daily_collection_app/services/supabase_service.dart';
import 'package:daily_collection_app/widgets/add_product_dialog.dart';
import 'package:daily_collection_app/widgets/erp_order_billing_sheet_dialog.dart';

class _TestCloudDb {
  final Map<String, CatalogProduct> products = {};
  final Map<String, SalesOrderModel> orders = {};
  final Map<String, ShopModel> shops = {};
  final Set<String> hiddenProductIds = {};
}

class _FakeSyncSupabase extends SupabaseService {
  final _TestCloudDb db;
  bool online;

  _FakeSyncSupabase(this.db, {this.online = true}) : super.forTesting();

  @override
  bool get isInitialized => online;

  @override
  bool get isTestMode => true;

  @override
  Future<void> init() async {}

  @override
  Future<CloudFetchResult<CatalogProduct>>
  fetchCustomProductsWithStatus() async => online
      ? CloudFetchResult(success: true, items: db.products.values.toList())
      : const CloudFetchResult(success: false, items: []);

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
  Future<bool> deleteCustomProductsBulk(List<String> productIds) async {
    if (!online) return false;
    for (final id in productIds) {
      db.products.remove(id);
    }
    return true;
  }

  @override
  Future<CloudFetchResult<String>> fetchHiddenProductIdsWithStatus() async =>
      online
      ? CloudFetchResult(success: true, items: db.hiddenProductIds.toList())
      : const CloudFetchResult(success: false, items: []);

  @override
  Future<bool> saveHiddenProductIds(List<String> ids) async {
    if (!online) return false;
    db.hiddenProductIds
      ..clear()
      ..addAll(ids);
    return true;
  }

  @override
  Future<CloudFetchResult<SalesOrderModel>>
  fetchSalesOrdersWithStatus() async => online
      ? CloudFetchResult(success: true, items: db.orders.values.toList())
      : const CloudFetchResult(success: false, items: []);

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
  Future<CloudFetchResult<ShopModel>> fetchShopsWithStatus() async => online
      ? CloudFetchResult(success: true, items: db.shops.values.toList())
      : const CloudFetchResult(success: false, items: []);
}

Map<String, Object> _basePrefs() => {
  'app_sample_data_initialized_v1': true,
  'catalog_purva_stksum_v3': true,
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(_basePrefs());
    StorageService.businessTransactionActive = false;
    OrderCatalogService.setCustomProducts([]);
    OrderCatalogService.setHiddenProductIds([]);
  });

  group('Taxability Exempt & Booked-Order Rate Sync Tests', () {
    test(
      'InventorySyncService.merge preserves taxabilityType Exempt even on stale stock sequence',
      () {
        final remote = <String, dynamic>{
          'id': 'cp_durex_1',
          'name': 'DUREX AIR THIN 3UX27X6 Rs.99 CL162',
          'stock': 80.0,
          'gstPercent': 0.0,
          'taxabilityType': 'Taxable',
          '_inventoryMutation': {
            'device': 'dev_other',
            'sequence': 5,
            'totals': {'stock': -20.0},
            'initial': {'stock': 100.0},
          },
        };
        final incoming = <String, dynamic>{
          'id': 'cp_durex_1',
          'name': 'DUREX AIR THIN 3UX27X6 Rs.99 CL162',
          'stock': 100.0,
          'gstPercent': 0.0,
          'taxabilityType': 'Exempt',
          '_inventoryMutation': {
            'device': 'dev_local',
            'sequence': 2,
            'totals': {'stock': 0.0},
            'initial': {'stock': 100.0},
          },
        };

        final merged = InventorySyncService.merge(remote, incoming);
        expect(merged['stock'], 80.0);
        expect(merged['taxabilityType'], 'Exempt');
        expect(merged['gstPercent'], 0.0);
      },
    );

    test(
      'OrderCatalogService.applyPurvaTaxDefaults keeps Exempt and Nil Rated Purva items at 0% GST',
      () {
        final exemptPurva = const CatalogProduct(
          id: 'purva_wipro_led_bulbs_wipro_garnet_led_bulb',
          name: 'WIPRO GARNET 9W LED',
          category: 'LED Bulbs',
          company: 'Wipro',
          firm: 'Purva Enterprises',
          rate: 55.0,
          gstPercent: 0.0,
          gstApplicable: true,
          taxabilityType: 'Exempt',
        );
        final res = OrderCatalogService.applyPurvaTaxDefaults(exemptPurva);
        expect(res.taxabilityType, 'Exempt');
        expect(res.gstPercent, 0.0);
      },
    );

    testWidgets(
      'AddProductDialog saves Taxability Type Exempt on 0% GST item across restart and cloud pull',
      (tester) async {
        final cloudDb = _TestCloudDb();
        final durex = const CatalogProduct(
          id: 'cp_manas_durex_extra_dots',
          name: 'DUREX EXTRA DOTS CONDOM 3UNX27X6 Rs.99 CL162 NEW',
          category: 'Condoms',
          company: 'Reckitt',
          firm: 'Manas Sales',
          rate: 78.5,
          purchaseRate: 70.0,
          mrp: 99.0,
          gstPercent: 0.0,
          hsnCode: '40141010',
          unitsPerCase: 162,
          stock: 25.0,
          taxabilityType: 'Taxable',
        );
        cloudDb.products[durex.id] = durex;

        final supabase = _FakeSyncSupabase(cloudDb, online: true);
        final provider = CollectionProvider(
          supabase: supabase,
          autoInitialize: false,
        );
        await provider.initialize();
        addTearDown(provider.dispose);
        await provider.addCustomProduct(durex);

        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          ChangeNotifierProvider<CollectionProvider>.value(
            value: provider,
            child: MaterialApp(
              home: Scaffold(
                body: AddProductDialog(
                  existingProduct: OrderCatalogService.findProductById(
                    durex.id,
                  ),
                  enableSchemeAndStock: true,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const ValueKey('add_prod_taxability_selector')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Exempt').last);
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const ValueKey('add_prod_save_btn')));
        await tester.pumpAndSettle();

        expect(cloudDb.products[durex.id]?.taxabilityType, 'Exempt');
        expect(cloudDb.products[durex.id]?.gstPercent, 0.0);

        // Simulate full app refresh (new CollectionProvider loading local storage + early cloud sync)
        OrderCatalogService.setCustomProducts([]);
        final refreshed = CollectionProvider(
          supabase: _FakeSyncSupabase(cloudDb, online: true),
          autoInitialize: false,
        );
        await refreshed.initialize();
        addTearDown(refreshed.dispose);

        expect(
          OrderCatalogService.findProductById(durex.id)?.taxabilityType,
          'Exempt',
        );

        await refreshed.syncAllWithCloud(
          scopes: {CollectionProvider.syncScopeProducts},
        );
        final afterPull = OrderCatalogService.findProductById(durex.id)!;
        expect(afterPull.taxabilityType, 'Exempt');
        expect(afterPull.gstPercent, 0.0);
      },
    );

    test(
      'Option 1: Catalog rate change re-prices Booked orders (incl schemePerCase) while protecting Billed, Cancelled, free gifts, and customRateLock items',
      () async {
        final cloudDb = _TestCloudDb();
        final prod = const CatalogProduct(
          id: 'cp_purva_soap_test',
          name: 'TEST SOAP 100G',
          category: 'Soaps',
          company: 'Fena',
          firm: 'Purva Enterprises',
          mrp: 100.0,
          rate: 80.0,
          purchaseRate: 70.0,
          gstPercent: 18.0,
          unitsPerCase: 10,
          stock: 100.0,
        );
        final giftProd = const CatalogProduct(
          id: 'cp_purva_gift_test',
          name: 'FREE GIFT POUCH',
          category: 'Gifts',
          company: 'Fena',
          firm: 'Purva Enterprises',
          rate: 15.0,
          gstPercent: 0.0,
          unitsPerCase: 10,
          stock: 50.0,
        );
        cloudDb.products[prod.id] = prod;
        cloudDb.products[giftProd.id] = giftProd;

        final provider = CollectionProvider(
          supabase: _FakeSyncSupabase(cloudDb, online: true),
          autoInitialize: false,
        );
        await provider.initialize();
        addTearDown(provider.dispose);
        await provider.addCustomProduct(prod);
        await provider.addCustomProduct(giftProd);

        final today = DateTime.now();
        final unlockedItem = OrderItem(
          productId: prod.id,
          productName: prod.name,
          company: prod.company,
          category: prod.category,
          packing: 'Pcs',
          rate: 80.0,
          gstPercent: 18.0,
          schemePerCase: 118.0,
          discountPercent: OrderItem.discountPercentForCaseScheme(
            schemePerCase: 118.0,
            rate: 80.0,
            gstPercent: 18.0,
            unitsPerCase: 10,
          ),
          quantity: 10,
          cases: 1,
          units: 0,
          unitsPerCase: 10,
        );
        final freeGiftItem = OrderItem(
          productId: giftProd.id,
          productName: giftProd.name,
          company: giftProd.company,
          category: giftProd.category,
          packing: 'Pcs',
          rate: 0.0,
          gstPercent: 0.0,
          quantity: 2,
          units: 2,
          unitsPerCase: 10,
          isFreeGift: true,
        );
        final lockedItem = OrderItem(
          productId: prod.id,
          productName: prod.name,
          company: prod.company,
          category: prod.category,
          packing: 'Pcs',
          rate: 75.0,
          gstPercent: 18.0,
          quantity: 5,
          units: 5,
          unitsPerCase: 10,
          customRateLock: true,
        );

        await provider.addSalesOrder(
          SalesOrderModel(
            id: 'ord_booked_1',
            orderNumber: 'ORD-1001',
            firm: 'Purva Enterprises',
            routeId: 'r1',
            routeName: 'R1',
            shopId: 's1',
            shopName: 'Shop 1',
            shopMobile: '9999999999',
            salesmanName: 'Akash',
            orderDate: today,
            items: [unlockedItem, freeGiftItem],
            totalAmount: unlockedItem.subtotal,
            totalQuantity: 12,
            status: 'Booked',
          ),
        );
        await provider.addSalesOrder(
          SalesOrderModel(
            id: 'ord_booked_locked',
            orderNumber: 'ORD-1002',
            firm: 'Purva Enterprises',
            routeId: 'r1',
            routeName: 'R1',
            shopId: 's2',
            shopName: 'Shop 2',
            shopMobile: '9999999998',
            salesmanName: 'Akash',
            orderDate: today,
            items: [lockedItem],
            totalAmount: lockedItem.subtotal,
            totalQuantity: 5,
            status: 'Booked',
          ),
        );
        await provider.addSalesOrder(
          SalesOrderModel(
            id: 'ord_billed_1',
            orderNumber: 'ORD-1003',
            firm: 'Purva Enterprises',
            routeId: 'r1',
            routeName: 'R1',
            shopId: 's3',
            shopName: 'Shop 3',
            shopMobile: '9999999997',
            salesmanName: 'Akash',
            orderDate: today,
            items: [unlockedItem.copyWith()],
            totalAmount: unlockedItem.subtotal,
            totalQuantity: 10,
            status: 'Billed',
          ),
        );
        await provider.addSalesOrder(
          SalesOrderModel(
            id: 'ord_cancelled_1',
            orderNumber: 'ORD-1004',
            firm: 'Purva Enterprises',
            routeId: 'r1',
            routeName: 'R1',
            shopId: 's4',
            shopName: 'Shop 4',
            shopMobile: '9999999996',
            salesmanName: 'Akash',
            orderDate: today,
            items: [unlockedItem.copyWith()],
            totalAmount: unlockedItem.subtotal,
            totalQuantity: 10,
            status: 'Cancelled',
          ),
        );

        // Increase catalog rate 80 -> 100 via addCustomProduct
        await provider.addCustomProduct(prod.copyWith(rate: 100.0));
        // Allow _afterBusinessCommit cloud push microtasks to finish
        await pumpEventQueue();

        final booked1 = provider.salesOrders.firstWhere(
          (o) => o.id == 'ord_booked_1',
        );
        final expectedDisc100 = OrderItem.discountPercentForCaseScheme(
          schemePerCase: 118.0,
          rate: 100.0,
          gstPercent: 18.0,
          unitsPerCase: 10,
        );
        expect(booked1.items[0].rate, closeTo(100.0, 0.001));
        expect(
          booked1.items[0].discountPercent,
          closeTo(expectedDisc100, 0.001),
        );
        expect(booked1.items[1].rate, 0.0); // free gift protected
        expect(booked1.totalAmount, closeTo(booked1.items[0].subtotal, 0.02));
        expect(cloudDb.orders['ord_booked_1']?.items[0].rate, 100.0);

        final bookedLocked = provider.salesOrders.firstWhere(
          (o) => o.id == 'ord_booked_locked',
        );
        expect(bookedLocked.items[0].rate, 75.0);
        expect(bookedLocked.items[0].customRateLock, true);

        final billed = provider.salesOrders.firstWhere(
          (o) => o.id == 'ord_billed_1',
        );
        expect(billed.items[0].rate, 80.0);

        final cancelled = provider.salesOrders.firstWhere(
          (o) => o.id == 'ord_cancelled_1',
        );
        expect(cancelled.items[0].rate, 80.0);

        // Next update via adjustProductVariantStock (100 -> 115) & cloud pull (115 -> 125)
        await provider.adjustProductVariantStock(
          productId: prod.id,
          newStockUnits: 120.0,
          saleRate: 115.0,
        );
        expect(
          provider.salesOrders
              .firstWhere((o) => o.id == 'ord_booked_1')
              .items[0]
              .rate,
          115.0,
        );

        // Flush local stock adjustment to cloud first, then simulate remote device updating rate -> 125
        await provider.syncAllWithCloud(
          scopes: {CollectionProvider.syncScopeProducts},
        );
        cloudDb.products[prod.id] = prod.copyWith(rate: 125.0);
        await provider.syncAllWithCloud(
          scopes: {
            CollectionProvider.syncScopeProducts,
            CollectionProvider.syncScopeOrders,
          },
        );
        expect(
          provider.salesOrders
              .firstWhere((o) => o.id == 'ord_booked_1')
              .items[0]
              .rate,
          125.0,
        );
        expect(
          provider.salesOrders
              .firstWhere((o) => o.id == 'ord_booked_locked')
              .items[0]
              .rate,
          75.0,
        );
      },
    );

    testWidgets(
      'Order -> Bill shows Sync Rates pill for stale offline orders and syncs on tap',
      (tester) async {
        final officeUser = UserModel(
          id: 'user_office_test',
          phone: '9000000000',
          name: 'Office Tester',
          role: UserRole.office,
          password: 'pass',
        );
        SharedPreferences.setMockInitialValues({
          ..._basePrefs(),
          'app_users_cache_v1': jsonEncode([officeUser.toJson()]),
          'current_logged_in_user_id_v1': officeUser.id,
        });

        final cloudDb = _TestCloudDb();
        final prod = const CatalogProduct(
          id: 'cp_purva_stale_sync_sku',
          name: 'STALE RATE ITEM 100G',
          category: 'General',
          company: 'Wipro',
          firm: 'Purva Enterprises',
          mrp: 60.0,
          rate: 52.0,
          purchaseRate: 45.0,
          gstPercent: 5.0,
          unitsPerCase: 12,
          stock: 100.0,
        );
        cloudDb.products[prod.id] = prod;

        final auth = AuthProvider();
        await auth.initialize();
        final provider = CollectionProvider(
          supabase: _FakeSyncSupabase(cloudDb, online: true),
          autoInitialize: false,
        );
        await provider.initialize();
        provider.setCurrentUser(officeUser);
        addTearDown(provider.dispose);
        await provider.addCustomProduct(prod);

        await provider.addSalesOrder(
          SalesOrderModel(
            id: 'ord_stale_offline_1',
            orderNumber: 'ORD-STALE-1',
            firm: 'Purva Enterprises',
            routeId: 'r1',
            routeName: 'R1',
            shopId: 's1',
            shopName: 'Stale Shop',
            shopMobile: '9999999991',
            salesmanName: 'Akash',
            orderDate: DateTime.now(),
            items: [
              OrderItem(
                productId: prod.id,
                productName: prod.name,
                company: prod.company,
                category: prod.category,
                packing: 'Pcs',
                rate: 48.0, // stale offline salesman rate vs live 52.0
                gstPercent: 5.0,
                quantity: 12,
                cases: 1,
                units: 0,
                unitsPerCase: 12,
              ),
            ],
            totalAmount: 604.8,
            totalQuantity: 12,
            status: 'Booked',
          ),
        );

        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider<CollectionProvider>.value(value: provider),
              ChangeNotifierProvider<AuthProvider>.value(value: auth),
            ],
            child: const MaterialApp(
              home: OfficeBillingHubScreen(initialTab: 0),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final syncBtnFinder = find.byKey(
          const ValueKey('order_to_bill_sync_rates_btn'),
        );
        expect(syncBtnFinder, findsOneWidget);
        expect(find.text('Sync Rates (1)'), findsOneWidget);

        await tester.tap(syncBtnFinder);
        await tester.pumpAndSettle();

        expect(
          provider.salesOrders
              .firstWhere((o) => o.id == 'ord_stale_offline_1')
              .items[0]
              .rate,
          52.0,
        );
        expect(syncBtnFinder, findsNothing);
      },
    );

    testWidgets(
      'ErpOrderBillingSheetDialog uses live rate on open and sets customRateLock when user edits rate manually',
      (tester) async {
        final prod = const CatalogProduct(
          id: 'cp_purva_load_sheet_live',
          name: 'LOAD SHEET LIVE RATE SKU',
          category: 'Soaps',
          company: 'Fena',
          firm: 'Purva Enterprises',
          mrp: 50.0,
          rate: 44.0,
          purchaseRate: 38.0,
          gstPercent: 5.0,
          unitsPerCase: 10,
          stock: 100.0,
        );
        final provider = CollectionProvider();
        await provider.initialize();
        addTearDown(provider.dispose);
        await provider.addCustomProduct(prod);

        final ord = SalesOrderModel(
          id: 'ord_ls_rate_1',
          orderNumber: 'ORD-LS-1',
          firm: 'Purva Enterprises',
          routeId: 'r1',
          routeName: 'R1',
          shopId: 's1',
          shopName: 'LS Shop',
          shopMobile: '9999999992',
          salesmanName: 'Akash',
          orderDate: DateTime.now(),
          items: [
            OrderItem(
              productId: prod.id,
              productName: prod.name,
              company: prod.company,
              category: prod.category,
              packing: 'Pcs',
              rate: 40.0,
              gstPercent: 5.0,
              quantity: 10,
              cases: 1,
              units: 0,
              unitsPerCase: 10,
            ),
          ],
          totalAmount: 420.0,
          totalQuantity: 10,
          status: 'Booked',
        );
        await provider.addSalesOrder(ord);
        final savedOrd = provider.salesOrders.firstWhere(
          (o) => o.id == 'ord_ls_rate_1',
        );

        final auth = AuthProvider();
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider<CollectionProvider>.value(value: provider),
              ChangeNotifierProvider<AuthProvider>.value(value: auth),
            ],
            child: MaterialApp(
              home: Scaffold(
                body: ErpOrderBillingSheetDialog(
                  firmName: 'Purva Enterprises',
                  orders: [savedOrd],
                  initialStep: 1,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Rate field should initialize to live catalog rate 44 (not stale 40)
        final editableRates = find.widgetWithText(TextField, '44');
        expect(editableRates, findsWidgets);

        // User overrides rate inside Load Sheet from 44 -> 43
        await tester.enterText(editableRates.first, '43');
        await tester.pump();

        await tester.tap(find.text('Save'));
        await tester.pumpAndSettle();

        final adjusted = provider.salesOrders.firstWhere(
          (o) => o.id == 'ord_ls_rate_1',
        );
        expect(adjusted.items.single.rate, 43.0);
        expect(adjusted.items.single.customRateLock, true);
        expect(
          jsonDecode(jsonEncode(adjusted.items.single.toJson()))['customRateLock'],
          true,
        );
      },
    );
  });
}
