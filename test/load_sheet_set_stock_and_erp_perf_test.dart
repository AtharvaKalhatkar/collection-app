import 'dart:convert';

import 'package:daily_collection_app/models/order_model.dart';
import 'package:daily_collection_app/models/route_model.dart';
import 'package:daily_collection_app/models/shop_model.dart';
import 'package:daily_collection_app/models/user_model.dart';
import 'package:daily_collection_app/providers/auth_provider.dart';
import 'package:daily_collection_app/providers/collection_provider.dart';
import 'package:daily_collection_app/screens/office_billing_hub_screen.dart';
import 'package:daily_collection_app/services/order_catalog_service.dart';
import 'package:daily_collection_app/services/storage_service.dart';
import 'package:daily_collection_app/services/supabase_service.dart';
import 'package:daily_collection_app/widgets/erp_order_billing_sheet_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late CollectionProvider provider;
  late AuthProvider authProvider;
  late RouteModel route;
  late ShopModel shop;

  Future<void> initProviders({
    List<CatalogProduct> customProducts = const [],
    List<String> hiddenProductIds = const [],
  }) async {
    SupabaseService.forceTestOffline = true;
    final office = UserModel.getInitialUsers().firstWhere((u) => u.isOffice);
    route = RouteModel(id: 'r_ls_test', name: 'Load Sheet Route');
    shop = ShopModel(
      id: 's_ls_test',
      name: 'Santosh Kirana',
      address: 'Main Bazaar',
      mobileNumber: '9822001122',
      routeId: route.id,
      routeName: route.name,
    );
    SharedPreferences.setMockInitialValues({
      'app_sample_data_initialized_v1': true,
      'catalog_purva_stksum_v3': true,
      'catalog_purva_rate_sync_v5': true,
      'catalog_purva_hsn_fix_v4': true,
      'catalog_purva_tax_backfill_v1': true,
      'catalog_clean_purva_manas_v2': true,
      'purva_real_catalog_reset_v1': true,
      'manas_stksum_reset_dec26_v1': true,
      'app_routes_v1': [jsonEncode(route.toJson())],
      'app_shops_v1': [jsonEncode(shop.toJson())],
      'app_users_cache_v1': jsonEncode([office.toJson()]),
      'current_logged_in_user_id_v1': office.id,
      'hidden_product_ids_v1': hiddenProductIds,
    });
    OrderCatalogService.setCustomProducts(customProducts);
    OrderCatalogService.setHiddenProductIds(hiddenProductIds);
    OrderCatalogService.setCompanySchemePercents(const {});
    OrderCatalogService.setProductSchemeRules(const []);
    OrderCatalogService.setComboRules(const []);
    OrderCatalogService.setLegacyOrderStockMap(const {});

    final supabase = SupabaseService.forTesting();
    final storage = StorageService();
    provider = CollectionProvider(storage: storage, supabase: supabase);
    await provider.initialize();
    authProvider = AuthProvider();
    await authProvider.initialize();
    for (final p in customProducts) {
      await provider.addCustomProduct(p);
    }
  }

  Widget wrapWidget(Widget child, {Size size = const Size(1440, 900)}) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider<AuthProvider>.value(value: authProvider),
        ChangeNotifierProvider<CollectionProvider>.value(value: provider),
      ],
      child: MaterialApp(
        key: UniqueKey(),
        home: MediaQuery(
          data: MediaQueryData(size: size),
          child: Scaffold(body: child),
        ),
      ),
    );
  }

  testWidgets(
    'Load Sheet Set button handles migrated IDs, renamed variants, pruned variants safely, and removed/order-only SKUs without breaking billing',
    (tester) async {
      const liveNavratna = CatalogProduct(
        id: 'cust-1797664789498',
        name: 'NAVRATNA OIL 2.7ML RS.1 CL3840 New',
        category: 'Hair Oil',
        company: 'Emami',
        firm: OrderCatalogService.purva,
        hsnCode: '30049011',
        gstPercent: 5.0,
        mrp: 1.0,
        rate: 0.86,
        unitsPerCase: 3840,
        stock: 50.0,
      );
      const liveNip = CatalogProduct(
        id: 'purva_fena_dishwash_nip_dishwash_bar',
        name: 'Nip Dishwash Bar',
        category: 'Dishwash',
        company: 'Fena',
        firm: OrderCatalogService.purva,
        hsnCode: '34054000',
        gstPercent: 18.0,
        rate: 3.55,
        variants: [
          ProductPackVariant(
            label: '₹5 • 70 g (10.50 kg)',
            unitsPerCase: 150,
            mrp: 5.0,
            rate: 3.55,
            gstPercent: 18.0,
            stock: 400.0,
          ),
          ProductPackVariant(
            label: '₹30 • 100x4 GREEN New',
            unitsPerCase: 30,
            mrp: 30.0,
            rate: 25.0,
            gstPercent: 18.0,
            stock: 10.0,
          ),
        ],
      );
      const liveFenaPowder = CatalogProduct(
        id: 'purva_fena_detergents_wash_fena_detergent_powder',
        name: 'Fena Detergent Powder',
        category: 'Detergents',
        company: 'Fena',
        firm: OrderCatalogService.purva,
        hsnCode: '34029011',
        gstPercent: 18.0,
        rate: 34.15,
        variants: [
          ProductPackVariant(
            label: '₹46 • 500 g',
            unitsPerCase: 30,
            mrp: 46.0,
            rate: 34.15,
            gstPercent: 18.0,
            stock: 743.0,
          ),
          ProductPackVariant(
            label: '₹90 • 1 kg (25 kg)',
            unitsPerCase: 25,
            mrp: 90.0,
            rate: 67.8,
            gstPercent: 18.0,
            stock: 925.0,
          ),
        ],
      );

      await initProviders(
        customProducts: const [liveNavratna, liveNip, liveFenaPowder],
        hiddenProductIds: const [
          'purva_wipro_soaps_santoor_sandal_turmeric_soap',
        ],
      );
      addTearDown(() {
        provider.dispose();
        authProvider.dispose();
      });

      final navratnaOldItem = OrderItem(
        productId: 'cust-1797664778070', // retired ID before Excel cleanup
        productName: 'NAVRATNA OIL 2.7ML Rs.1 CL3840',
        company: 'Emami',
        category: 'Hair Oil',
        packing: 'RS.1 CL3840',
        unitsPerCase: 3840,
        quantity: 120,
        units: 120,
        rate: 0.86,
        gstPercent: 5.0,
      );
      final deletedSoapItem = OrderItem(
        productId: 'purva_deleted_b1g1_soap',
        productName: 'T SOAP ORG 100GX4 B1G1 AGR Rs.150 CL36 New',
        company: 'Wipro',
        category: 'Soaps',
        packing: 'RS.150 CL36',
        unitsPerCase: 36,
        quantity: 90,
        units: 90,
        rate: 128.70,
        gstPercent: 5.0,
      );
      final nipRenamedVarItem = OrderItem(
        productId: liveNip.id,
        productName: 'Nip Dishwash Bar',
        variantLabel: '₹30 • 100x4 GREEN', // old label without 'New'
        company: 'Fena',
        category: 'Dishwash',
        packing: '₹30 • 100x4 GREEN',
        unitsPerCase: 30,
        quantity: 20,
        units: 20,
        rate: 25.0,
        gstPercent: 18.0,
      );
      final fenaPrunedVarItem = OrderItem(
        productId: liveFenaPowder.id,
        productName: 'Fena Detergent Powder',
        variantLabel: '₹10 • 110 g (8.80 kg)', // pruned from live variants!
        company: 'Fena',
        category: 'Detergents',
        packing: '₹10 • 110 g (8.80 kg)',
        unitsPerCase: 72,
        quantity: 72,
        units: 72,
        rate: 7.49,
        gstPercent: 18.0,
      );

      final order = SalesOrderModel(
        id: 'ord_loadsheet_fix_test',
        orderNumber: 'ORD-261224-9001-P',
        firm: OrderCatalogService.purva,
        routeId: route.id,
        routeName: route.name,
        shopId: shop.id,
        shopName: shop.name,
        shopMobile: shop.mobileNumber,
        salesmanName: 'Akash',
        salesmanPhone: '9999900000',
        orderDate: DateTime(2026, 12, 24),
        items: [
          navratnaOldItem,
          deletedSoapItem,
          nipRenamedVarItem,
          fenaPrunedVarItem,
        ],
        totalAmount: 15000.0,
        totalQuantity: 302,
      );
      await provider.addSalesOrder(order);

      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        wrapWidget(
          ErpOrderBillingSheetDialog(
            firmName: OrderCatalogService.purva,
            orders: [order],
            initialStep: 1,
            stockAllocationMode: true,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 1. Migrated Navratna resolves HSN 30049011 and starts at stock 50 (< 120 -> short)
      expect(find.text('30049011'), findsOneWidget);
      // 2. Pruned Fena 110g must NOT borrow 500g's 743 stock! Starts at 0.
      expect(find.text('743'), findsNothing);
      // 4 shortage SKUs: Navratna (50<120), Deleted Soap (0<90), Nip 100x4 (10<20), Fena 110g (0<72)
      expect(
        find.text('4 Shortage SKU(s) — Adjust Qty or Split below'),
        findsOneWidget,
      );

      final revBeforeSet = provider.stateRevision;

      // Press Set on migrated Navratna -> updates liveNavratna to 1110!
      await tester.enterText(
        find.byKey(
          ValueKey('sfa_sku_stock_input_${navratnaOldItem.baseCartKey}'),
        ),
        '1110',
      );
      await tester.tap(
        find.byKey(
          ValueKey('sfa_sku_set_btn_${navratnaOldItem.baseCartKey}'),
        ),
      );
      await tester.pumpAndSettle();
      expect(provider.stateRevision, greaterThan(revBeforeSet));
      expect(
        OrderCatalogService.getLiveStock(
          liveNavratna.id,
          includeOrderReservations: false,
        ),
        1110.0,
      );

      // Press Set on Nip renamed variant -> updates '₹30 • 100x4 GREEN New' to 50,
      // and leaves variant 0 ('₹5 • 70 g') untouched at 400!
      await tester.enterText(
        find.byKey(
          ValueKey('sfa_sku_stock_input_${nipRenamedVarItem.baseCartKey}'),
        ),
        '50',
      );
      await tester.tap(
        find.byKey(
          ValueKey('sfa_sku_set_btn_${nipRenamedVarItem.baseCartKey}'),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        OrderCatalogService.getLiveStock(
          liveNip.id,
          variantLabel: '₹30 • 100x4 GREEN New',
          includeOrderReservations: false,
        ),
        50.0,
      );
      expect(
        OrderCatalogService.getLiveStock(
          liveNip.id,
          variantLabel: '₹5 • 70 g (10.50 kg)',
          includeOrderReservations: false,
        ),
        400.0,
      );

      // Press Set on discontinued/deleted Soap -> sets allocation stock to 110 cleanly
      // WITHOUT resurrecting it back into Purva catalog!
      await tester.enterText(
        find.byKey(
          ValueKey('sfa_sku_stock_input_${deletedSoapItem.baseCartKey}'),
        ),
        '110',
      );
      await tester.tap(
        find.byKey(
          ValueKey('sfa_sku_set_btn_${deletedSoapItem.baseCartKey}'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('110'), findsWidgets);
      expect(
        OrderCatalogService.findProductById('purva_deleted_b1g1_soap'),
        isNull,
      );

      // Press Set on pruned Fena 110g -> sets allocation stock to 90 cleanly
      // WITHOUT overwriting '₹46 • 500 g' (stays at 743)!
      await tester.enterText(
        find.byKey(
          ValueKey('sfa_sku_stock_input_${fenaPrunedVarItem.baseCartKey}'),
        ),
        '90',
      );
      await tester.tap(
        find.byKey(
          ValueKey('sfa_sku_set_btn_${fenaPrunedVarItem.baseCartKey}'),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        OrderCatalogService.getLiveStock(
          liveFenaPowder.id,
          variantLabel: '₹46 • 500 g',
          includeOrderReservations: false,
        ),
        743.0,
      );

      // Zero shortages remain -> 'Convert All (1) to Bills' now succeeds cleanly!
      expect(find.textContaining('Shortage SKU(s)'), findsNothing);
      await tester.tap(
        find.byKey(const ValueKey('sfa_continue_to_billing_btn')),
      );
      await tester.pumpAndSettle();

      expect(provider.salesBills.length, 1);
      final bill = provider.salesBills.single;
      expect(bill.items.length, 4);
      // Catalog stock deducted accurately on live Navratna (1110 - 120 = 990) and Nip (50 - 20 = 30)
      expect(
        OrderCatalogService.getLiveStock(
          liveNavratna.id,
          includeOrderReservations: false,
        ),
        990.0,
      );
      expect(
        OrderCatalogService.getLiveStock(
          liveNip.id,
          variantLabel: '₹30 • 100x4 GREEN New',
          includeOrderReservations: false,
        ),
        30.0,
      );
      // 500g variant untouched
      expect(
        OrderCatalogService.getLiveStock(
          liveFenaPowder.id,
          variantLabel: '₹46 • 500 g',
          includeOrderReservations: false,
        ),
        743.0,
      );
    },
  );

  testWidgets(
    'OfficeBillingHubScreen switches tabs cleanly with KeepAlive gating & updates stock after Stock tab visits',
    (tester) async {
      const testProd = CatalogProduct(
        id: 'purva_perf_test_sku',
        name: 'PERF TEST SOAP',
        category: 'Soaps',
        company: 'Wipro',
        firm: OrderCatalogService.purva,
        hsnCode: '34011190',
        gstPercent: 5.0,
        mrp: 40.0,
        rate: 34.0,
        unitsPerCase: 36,
        stock: 25.0,
      );
      await initProviders(customProducts: const [testProd]);
      addTearDown(() {
        provider.dispose();
        authProvider.dispose();
      });

      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<AuthProvider>.value(value: authProvider),
            ChangeNotifierProvider<CollectionProvider>.value(value: provider),
          ],
          child: const MaterialApp(home: OfficeBillingHubScreen()),
        ),
      );
      await tester.pumpAndSettle();

      // Switch to Stock & Catalog tab
      final stockTab = find.text('Stock & Catalog');
      await tester.ensureVisible(stockTab);
      await tester.tap(stockTab);
      await tester.pumpAndSettle();
      expect(find.text('Stock Summary'), findsOneWidget);

      // Switch back to Sales Billing tab -> adjust stock externally -> switch back to Stock & Catalog -> sees updated 88!
      final salesTab = find.textContaining('Sales Billing');
      await tester.ensureVisible(salesTab);
      await tester.tap(salesTab);
      await tester.pumpAndSettle();
      await provider.adjustProductVariantStock(
        productId: testProd.id,
        newStockUnits: 88.0,
      );
      await tester.pumpAndSettle();

      await tester.ensureVisible(stockTab);
      await tester.tap(stockTab);
      await tester.pumpAndSettle();
      expect(find.textContaining('Cls Stk: 88'), findsOneWidget);
    },
  );

  testWidgets(
    'Load Sheet Set stock for deleted & pruned SKUs persists across close/reopen, restart, ERP Remove Zeros, billing, and cancellation',
    (tester) async {
      const liveFenaPowder = CatalogProduct(
        id: 'purva_fena_detergents_wash_fena_detergent_powder',
        name: 'FENA DETERGENT POWDER',
        category: 'Detergents',
        company: 'Fena',
        firm: OrderCatalogService.purva,
        hsnCode: '34029011',
        gstPercent: 18.0,
        rate: 38.0,
        variants: [
          ProductPackVariant(
            label: '₹46 • 500 g',
            mrp: 46.0,
            rate: 38.0,
            unitsPerCase: 16,
            stock: 500.0,
          ),
        ],
      );
      await initProviders(
        customProducts: const [liveFenaPowder],
        hiddenProductIds: const [
          'purva_wipro_soaps_santoor_sandal_turmeric_soap',
        ],
      );
      addTearDown(() {
        provider.dispose();
        authProvider.dispose();
      });

      final deletedSoapItem = OrderItem(
        productId: 'purva_wipro_soaps_santoor_deleted_b1g1',
        productName: 'T SOAP ORG 100GX4 B1G1 AGR RS.150 CL36 New',
        company: 'Wipro',
        category: 'Soaps',
        packing: 'RS.150 CL36',
        unitsPerCase: 36,
        quantity: 90,
        units: 90,
        rate: 128.70,
        gstPercent: 5.0,
      );
      final prunedFenaItem = OrderItem(
        productId: liveFenaPowder.id,
        productName: liveFenaPowder.name,
        variantLabel: '₹10 • 110 g (8.80 kg)',
        company: 'Fena',
        category: 'Detergents',
        packing: '₹10 • 110 g (8.80 kg)',
        unitsPerCase: 72,
        quantity: 72,
        units: 72,
        rate: 7.49,
        gstPercent: 18.0,
      );

      final order = SalesOrderModel(
        id: 'ord_persist_legacy_stock',
        orderNumber: 'ORD-PERSIST-001',
        firm: OrderCatalogService.purva,
        routeId: route.id,
        routeName: route.name,
        shopId: shop.id,
        shopName: shop.name,
        shopMobile: shop.mobileNumber,
        salesmanName: 'Akash',
        salesmanPhone: '9999900000',
        items: [deletedSoapItem, prunedFenaItem],
        totalAmount: 90 * 128.70 + 72 * 7.49,
        totalQuantity: 162,
        status: 'Booked',
        orderDate: DateTime(2026, 12, 24),
      );
      await provider.addSalesOrder(order);

      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      // 1. Open OfficeBillingHubScreen: both items are at stock 0 -> Remove Zeros (2) shows
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<AuthProvider>.value(value: authProvider),
            ChangeNotifierProvider<CollectionProvider>.value(value: provider),
          ],
          child: const MaterialApp(home: OfficeBillingHubScreen()),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('Remove Zeros'), findsOneWidget);

      // 2. Open Generate Load Sheet dialog & press Set on BOTH unlisted SKUs
      await tester.tap(find.text('Generate Load Sheet'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('sfa_continue_products_btn')),
      );
      await tester.pumpAndSettle();
      expect(
        find.text('2 Shortage SKU(s) — Adjust Qty or Split below'),
        findsOneWidget,
      );

      await tester.enterText(
        find.byKey(
          ValueKey('sfa_sku_stock_input_${prunedFenaItem.baseCartKey}'),
        ),
        '110',
      );
      await tester.tap(
        find.byKey(
          ValueKey('sfa_sku_set_btn_${prunedFenaItem.baseCartKey}'),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(
          ValueKey('sfa_sku_stock_input_${deletedSoapItem.baseCartKey}'),
        ),
        '150',
      );
      await tester.tap(
        find.byKey(
          ValueKey('sfa_sku_set_btn_${deletedSoapItem.baseCartKey}'),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('Shortage SKU(s)'), findsNothing);

      // 3. Exit dialog -> List of Orders to Bill must NOT show Remove Zeros anymore!
      await tester.tap(find.text('Exit'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Remove Zeros'), findsNothing);

      // 4. Simulate full app reload / page refresh with a brand-new CollectionProvider reading storage!
      OrderCatalogService.setLegacyOrderStockMap(const {});
      final reloadedProvider = CollectionProvider(
        storage: StorageService(),
        supabase: SupabaseService.forTesting(),
      );
      addTearDown(() => reloadedProvider.dispose());
      await reloadedProvider.initialize();
      expect(
        OrderCatalogService.getLegacyOrderStock(
          prunedFenaItem.productId,
          variantLabel: prunedFenaItem.variantLabel,
        ),
        110.0,
      );
      expect(
        OrderCatalogService.getLegacyOrderStock(
          deletedSoapItem.productId,
          variantLabel: deletedSoapItem.variantLabel,
        ),
        150.0,
      );
      // Discontinued item must STILL not pollute salesman catalog
      expect(
        OrderCatalogService.findProductById(deletedSoapItem.productId),
        isNull,
      );

      // 5. Reopen Load Sheet under the reloaded provider -> NO shortages! LiveStk persists!
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<AuthProvider>.value(value: authProvider),
            ChangeNotifierProvider<CollectionProvider>.value(
              value: reloadedProvider,
            ),
          ],
          child: const MaterialApp(home: OfficeBillingHubScreen()),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('Remove Zeros'), findsNothing);

      await tester.tap(find.text('Generate Load Sheet'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('sfa_continue_products_btn')),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('Shortage SKU(s)'), findsNothing);
      expect(find.text('110'), findsWidgets);
      expect(find.text('150'), findsWidgets);

      // 6. Continue to Billing -> deducts legacy stock (110-72=38, 150-90=60),
      // then cancelling the bill restores both cleanly back to 110 and 150!
      await tester.tap(
        find.byKey(const ValueKey('sfa_continue_to_billing_btn')),
      );
      await tester.pumpAndSettle();
      expect(reloadedProvider.salesBills.length, 1);
      expect(
        OrderCatalogService.getLegacyOrderStock(
          prunedFenaItem.productId,
          variantLabel: prunedFenaItem.variantLabel,
        ),
        38.0,
      );
      expect(
        OrderCatalogService.getLegacyOrderStock(
          deletedSoapItem.productId,
          variantLabel: deletedSoapItem.variantLabel,
        ),
        60.0,
      );

      await reloadedProvider.cancelSalesBill(
        reloadedProvider.salesBills.single.id,
      );
      expect(
        OrderCatalogService.getLegacyOrderStock(
          prunedFenaItem.productId,
          variantLabel: prunedFenaItem.variantLabel,
        ),
        110.0,
      );
      expect(
        OrderCatalogService.getLegacyOrderStock(
          deletedSoapItem.productId,
          variantLabel: deletedSoapItem.variantLabel,
        ),
        150.0,
      );
    },
  );
}
