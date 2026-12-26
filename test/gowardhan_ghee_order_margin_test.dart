import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:daily_collection_app/models/order_model.dart';
import 'package:daily_collection_app/models/shop_model.dart';
import 'package:daily_collection_app/providers/auth_provider.dart';
import 'package:daily_collection_app/providers/collection_provider.dart';
import 'package:daily_collection_app/screens/outlet_order_booking_screen.dart';
import 'package:daily_collection_app/services/order_catalog_service.dart';
import 'package:daily_collection_app/utils/gowardhan_ghee_helper.dart';
import 'package:daily_collection_app/utils/pack_hierarchy_helper.dart';
import 'package:daily_collection_app/widgets/add_product_dialog.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  Future<void> openProduct(WidgetTester tester) async {
    await tester.tap(
      find
          .byWidgetPredicate(
            (w) =>
                w.key is ValueKey<String> &&
                (w.key! as ValueKey<String>).value.startsWith(
                  'order_compact_product_',
                ),
          )
          .first,
    );
    await tester.pumpAndSettle();
  }

  Future<void> closeProduct(WidgetTester tester) async {
    await tester.ensureVisible(
      find.byKey(const ValueKey('order_detail_close')),
    );
    await tester.tap(find.byKey(const ValueKey('order_detail_close')));
    await tester.pumpAndSettle();
  }

  const ghee100Id = 'manas_gowardhan_gow_pure_cow_ghee_100ml_rs_110_cl100_new';
  const ghee500Id = 'manas_gowardhan_gow_pure_cow_ghee_500ml_rs_480_cl36';
  const keshKingId = 'purva_imami_hair_oil_shampoo_kesh_king_onion_shampoo';
  const keshKingCartKey =
      'purva_imami_hair_oil_shampoo_kesh_king_onion_shampoo__₹2 • 3.6 ml';

  group('GowardhanGheeHelper math, presets & reverse calculation', () {
    test(
      'identifies only Gowardhan Ghee products and excludes Dabur/Cheese',
      () {
        expect(
          GowardhanGheeHelper.isGowardhanGhee(
            productName: 'GOW PURE COW GHEE 100ML Rs.110 CL100 NEW',
            company: 'Gowardhan',
            productId: ghee100Id,
          ),
          isTrue,
        );
        expect(
          GowardhanGheeHelper.isGowardhanGhee(
            productName: 'DABUR GHEE PET200ML RS.219CL.60',
            company: 'Dabur',
            productId: 'manas_dabur_dabur_ghee_pet200ml_rs_219_cl_60',
          ),
          isFalse,
        );
        expect(
          GowardhanGheeHelper.isGowardhanGhee(
            productName: 'GO CHEESE SLICE 100G Rs.99 CL72',
            company: 'Gowardhan',
            productId: 'manas_gowardhan_go_cheese_slice_100g_rs_99_cl72',
          ),
          isFalse,
        );
        expect(
          GowardhanGheeHelper.isGowardhanGhee(
            productName: 'GOW PANEER BLOCK 200GM Rs.115 CL24',
            company: 'Gowardhan',
            productId: 'manas_gowardhan_gow_paneer_block_200gm_rs_115_cl24',
          ),
          isFalse,
        );
      },
    );

    test('converts pack sizes to bottles-per-KG and CS/UT accurately', () {
      expect(
        GowardhanGheeHelper.unitsPerKg(
          productName: 'GOW PURE COW GHEE 100ML Rs.110 CL100 NEW',
        ),
        10.0,
      );
      expect(
        GowardhanGheeHelper.unitsPerKg(
          productName: 'GOW PURE COW GHEE 200ML Rs.210 CL60',
        ),
        5.0,
      );
      expect(
        GowardhanGheeHelper.unitsPerKg(
          productName: 'GOW PURE COW GHEE 500ML Rs.480 CL36',
        ),
        2.0,
      );
      expect(
        GowardhanGheeHelper.unitsPerKg(
          productName: 'GOW PURE COW GHEE 1000ML Rs.925 CL18',
        ),
        1.0,
      );
      expect(
        GowardhanGheeHelper.unitsPerKg(
          productName: 'GOW PURE COW GHEE 20ML Rs.20 CL384',
        ),
        50.0,
      );

      final conv1Kg100Ml = GowardhanGheeHelper.unitsFromKg(
        kg: 1.0,
        unitsPerKg: 10.0,
        unitsPerCase: 100,
      );
      expect(conv1Kg100Ml.totalUnits, 10);
      expect(conv1Kg100Ml.cases, 0);
      expect(conv1Kg100Ml.units, 10);

      final conv10Kg100Ml = GowardhanGheeHelper.unitsFromKg(
        kg: 10.0,
        unitsPerKg: 10.0,
        unitsPerCase: 100,
      );
      expect(conv10Kg100Ml.totalUnits, 100);
      expect(conv10Kg100Ml.cases, 1);
      expect(conv10Kg100Ml.units, 0);

      final convHalfKg500Ml = GowardhanGheeHelper.unitsFromKg(
        kg: 0.5,
        unitsPerKg: 2.0,
        unitsPerCase: 36,
      );
      expect(convHalfKg500Ml.totalUnits, 1);
      expect(convHalfKg500Ml.units, 1);
    });

    test(
      'matches handwritten Gowardhan ₹/KG margins (90, 95, 100, 110) across 1L/500ML/200ML/100ML',
      () {
        expect(GowardhanGheeHelper.standardMarginsPerKg, [
          90.0,
          95.0,
          100.0,
          110.0,
        ]);

        // ₹100/kg column from handwritten sheet:
        // 925 (1L) -> ₹825/btl, Disc ~3.68% (paper 3.7)
        final r100_1L = GowardhanGheeHelper.reverseFromMarginPerKg(
          mrp: 925.0,
          catalogRate: 815.70,
          gstPercent: 5.0,
          unitsPerKg: 1.0,
          marginPerKg: 100.0,
        );
        expect(r100_1L.rate, 815.70);
        expect(r100_1L.netBottleWithGst, 825.0);
        expect(r100_1L.netPerKgWithGst, 825.0);
        expect(r100_1L.discountPercent, closeTo(3.68, 0.02));

        // 480 (500ML) -> ₹430/btl, ₹860/kg, Disc ~3.25% (paper 3.2)
        final r100_500 = GowardhanGheeHelper.reverseFromMarginPerKg(
          mrp: 480.0,
          catalogRate: 423.28,
          gstPercent: 5.0,
          unitsPerKg: 2.0,
          marginPerKg: 100.0,
        );
        expect(r100_500.rate, 423.28);
        expect(r100_500.netBottleWithGst, 430.0);
        expect(r100_500.netPerKgWithGst, 860.0);
        expect(r100_500.discountPercent, closeTo(3.25, 0.02));

        // 210 (200ML) -> ₹190/btl, ₹950/kg, Disc ~2.29% (paper 2.3)
        final r100_200 = GowardhanGheeHelper.reverseFromMarginPerKg(
          mrp: 210.0,
          catalogRate: 185.19,
          gstPercent: 5.0,
          unitsPerKg: 5.0,
          marginPerKg: 100.0,
        );
        expect(r100_200.netBottleWithGst, 190.0);
        expect(r100_200.discountPercent, closeTo(2.29, 0.02));

        // 110 (100ML) -> ₹100/btl, ₹1000/kg, Disc ~1.82% (paper 1.8)
        final r100_100 = GowardhanGheeHelper.reverseFromMarginPerKg(
          mrp: 110.0,
          catalogRate: 97.00,
          gstPercent: 5.0,
          unitsPerKg: 10.0,
          marginPerKg: 100.0,
        );
        expect(r100_100.netBottleWithGst, 100.0);
        expect(r100_100.netPerKgWithGst, 1000.0);
        expect(r100_100.discountPercent, closeTo(1.82, 0.02));

        // ₹110/kg column: 925 -> 4.84% (paper 4.80), 480 -> 4.37% (paper 4.35), 210 -> 3.32%, 110 -> 2.80%
        expect(
          GowardhanGheeHelper.reverseFromMarginPerKg(
            mrp: 925.0,
            catalogRate: 815.70,
            gstPercent: 5.0,
            unitsPerKg: 1.0,
            marginPerKg: 110.0,
          ).discountPercent,
          closeTo(4.84, 0.02),
        );
        expect(
          GowardhanGheeHelper.reverseFromMarginPerKg(
            mrp: 480.0,
            catalogRate: 423.28,
            gstPercent: 5.0,
            unitsPerKg: 2.0,
            marginPerKg: 110.0,
          ).discountPercent,
          closeTo(4.37, 0.02),
        );
        expect(
          GowardhanGheeHelper.reverseFromMarginPerKg(
            mrp: 210.0,
            catalogRate: 185.19,
            gstPercent: 5.0,
            unitsPerKg: 5.0,
            marginPerKg: 110.0,
          ).discountPercent,
          closeTo(3.32, 0.02),
        );
        expect(
          GowardhanGheeHelper.reverseFromMarginPerKg(
            mrp: 110.0,
            catalogRate: 97.00,
            gstPercent: 5.0,
            unitsPerKg: 10.0,
            marginPerKg: 110.0,
          ).discountPercent,
          closeTo(2.80, 0.02),
        );

        // ₹95/kg & ₹90/kg spot checks matching handwritten sheet
        expect(
          GowardhanGheeHelper.reverseFromMarginPerKg(
            mrp: 925.0,
            catalogRate: 815.70,
            gstPercent: 5.0,
            unitsPerKg: 1.0,
            marginPerKg: 95.0,
          ).discountPercent,
          closeTo(3.09, 0.02),
        );
        expect(
          GowardhanGheeHelper.reverseFromMarginPerKg(
            mrp: 480.0,
            catalogRate: 423.28,
            gstPercent: 5.0,
            unitsPerKg: 2.0,
            marginPerKg: 95.0,
          ).discountPercent,
          closeTo(2.70, 0.02),
        );
        expect(
          GowardhanGheeHelper.reverseFromMarginPerKg(
            mrp: 210.0,
            catalogRate: 185.19,
            gstPercent: 5.0,
            unitsPerKg: 5.0,
            marginPerKg: 95.0,
          ).discountPercent,
          closeTo(1.77, 0.02),
        );
        expect(
          GowardhanGheeHelper.reverseFromMarginPerKg(
            mrp: 110.0,
            catalogRate: 97.00,
            gstPercent: 5.0,
            unitsPerKg: 10.0,
            marginPerKg: 95.0,
          ).discountPercent,
          closeTo(1.33, 0.02),
        );
        expect(
          GowardhanGheeHelper.reverseFromMarginPerKg(
            mrp: 480.0,
            catalogRate: 423.28,
            gstPercent: 5.0,
            unitsPerKg: 2.0,
            marginPerKg: 90.0,
          ).discountPercent,
          closeTo(2.14, 0.02),
        );
        expect(
          GowardhanGheeHelper.reverseFromMarginPerKg(
            mrp: 210.0,
            catalogRate: 185.19,
            gstPercent: 5.0,
            unitsPerKg: 5.0,
            marginPerKg: 90.0,
          ).discountPercent,
          closeTo(1.26, 0.02),
        );

        // Smaller custom margin where target > catalog sale -> adjusts rate directly with 0% discount
        final r50_100 = GowardhanGheeHelper.reverseFromMarginPerKg(
          mrp: 110.0,
          catalogRate: 97.00,
          gstPercent: 5.0,
          unitsPerKg: 10.0,
          marginPerKg: 50.0,
        );
        expect(r50_100.discountPercent, 0.0);
        expect(r50_100.netBottleWithGst, 105.0);
        expect(r50_100.rate, 100.0);
      },
    );

    test(
      'OrderItem gheeMarginPerKg and discountPercent persist through JSON and ERP bill conversion',
      () async {
        SharedPreferences.setMockInitialValues({
          'forced_clean_transactions_v5': true,
        });
        final provider = CollectionProvider();
        await provider.initialize();
        addTearDown(provider.dispose);

        final route = await provider.addRoute(name: 'Chakan');
        final shop = await provider.addShop(
          name: 'Kisan Dairy',
          routeId: route.id,
          routeName: route.name,
          mobileNumber: '9876543210',
          address: 'Chakan',
        );

        final rev = GowardhanGheeHelper.reverseFromMarginPerKg(
          mrp: 110.0,
          catalogRate: 97.00,
          gstPercent: 5.0,
          unitsPerKg: 10.0,
          marginPerKg: 100.0,
        );
        final item = OrderItem(
          productId: ghee100Id,
          productName: 'GOW PURE COW GHEE 100ML Rs.110 CL100 NEW',
          company: 'Gowardhan',
          category: 'Dairy',
          packing: '₹110',
          rate: rev.rate,
          gstPercent: 5.0,
          discountPercent: rev.discountPercent,
          gheeMarginPerKg: 100.0,
          quantity: 10,
          cases: 0,
          units: 10,
          unitsPerCase: 100,
          weightKg: 10.0,
        );

        final parsed = OrderItem.fromJson(item.toJson());
        expect(parsed.gheeMarginPerKg, 100.0);
        expect(parsed.rate, 97.0);
        expect(parsed.discountPercent, closeTo(1.82, 0.02));
        expect(parsed.orderedKg, 1.0);
        expect(parsed.subtotal, closeTo(1000.0, 0.25));

        final order = SalesOrderModel(
          id: 'ord_ghee_1',
          orderNumber: 'ORD-GHEE-1',
          firm: OrderCatalogService.manas,
          routeId: route.id,
          routeName: route.name,
          shopId: shop.id,
          shopName: shop.name,
          shopMobile: shop.mobileNumber,
          salesmanName: 'order1',
          orderDate: DateTime(2026, 12, 17),
          items: [parsed],
          totalAmount: parsed.subtotal,
          totalQuantity: parsed.totalUnits,
        );
        await provider.addSalesOrder(order);

        final billItems = provider.buildBillItemsFromOrder(order);
        expect(billItems, hasLength(1));
        expect(billItems.first.rate, 97.0);
        expect(billItems.first.discountPercent, closeTo(1.82, 0.02));
        expect(billItems.first.totalUnits, 10);

        final salesBill = await provider.convertOrderToBill(
          order: order,
          items: billItems,
        );
        expect(salesBill.grandTotal, closeTo(1000.0, 0.25));
      },
    );
  });

  group('PackHierarchyHelper & Patti/Outer multi-tier packaging', () {
    test('calculates Outer/Patti/CS/UT conversions & decompositions', () {
      expect(
        PackHierarchyHelper.effectivePcsPerOuter(
          pcsPerPatti: 16,
          pattiPerOuter: 5,
        ),
        80,
      );
      expect(
        PackHierarchyHelper.effectivePcsPerOuter(
          pcsPerPatti: 0,
          pattiPerOuter: 0,
          pcsPerOuter: 48,
        ),
        48,
      );

      final tot = PackHierarchyHelper.totalUnitsFromTiers(
        cases: 0,
        outers: 1,
        pattis: 2,
        units: 0,
        unitsPerCase: 960,
        pcsPerPatti: 16,
        pattiPerOuter: 5,
      );
      expect(tot, 112);

      final decomp = PackHierarchyHelper.decomposeTotalUnits(
        totalUnits: 1059,
        unitsPerCase: 960,
        pcsPerPatti: 16,
        pattiPerOuter: 5,
      );
      expect(decomp.cases, 1);
      expect(decomp.outers, 1);
      expect(decomp.pattis, 1);
      expect(decomp.units, 3);

      expect(
        PackHierarchyHelper.formatBreakdown(
          totalUnits: 112,
          unitsPerCase: 960,
          pcsPerPatti: 16,
          pattiPerOuter: 5,
        ),
        '1 Ot 2 Pt',
      );
    });

    test(
      'persists Patti & Outer config in catalog and formats OrderItem breakdown + bill units',
      () async {
        OrderCatalogService.setCustomProducts(const []);
        addTearDown(() => OrderCatalogService.setCustomProducts(const []));

        SharedPreferences.setMockInitialValues({
          'forced_clean_transactions_v5': true,
        });
        final provider = CollectionProvider();
        await provider.initialize();
        addTearDown(provider.dispose);

        await provider.adjustProductVariantStock(
          productId: keshKingId,
          newStockUnits: 1920,
          pcsPerPatti: 16,
          pattiPerOuter: 5,
          pcsPerOuter: 80,
        );

        final updatedProd = OrderCatalogService.findProductById(keshKingId)!;
        expect(updatedProd.pcsPerPatti, 16);
        expect(updatedProd.pattiPerOuter, 5);
        expect(updatedProd.effectivePcsPerOuter, 80);

        final item = OrderItem(
          productId: keshKingId,
          productName: 'Kesh King Onion Shampoo (₹2 • 3.6 ml)',
          company: 'Emami',
          category: 'Personal Care',
          packing: '₹2 • 3.6 ml',
          rate: 1.73,
          gstPercent: 5.0,
          quantity: 112,
          cases: 0,
          units: 112,
          unitsPerCase: 960,
          pcsPerPatti: 16,
          pattiPerOuter: 5,
          pcsPerOuter: 80,
          variantLabel: '₹2 • 3.6 ml',
        );
        expect(item.tierBreakdownLabel, '1 Ot 2 Pt');

        final route = await provider.addRoute(name: 'Manchar');
        final shop = await provider.addShop(
          name: 'Mahalaxmi Stores',
          routeId: route.id,
          routeName: route.name,
          mobileNumber: '9822001122',
          address: 'Main Market',
        );
        final order = SalesOrderModel(
          id: 'ord_sachet_1',
          orderNumber: 'ORD-SAC-1',
          firm: OrderCatalogService.purva,
          routeId: route.id,
          routeName: route.name,
          shopId: shop.id,
          shopName: shop.name,
          shopMobile: shop.mobileNumber,
          salesmanName: 'order1',
          orderDate: DateTime(2026, 12, 17),
          items: [item],
          totalAmount: item.subtotal,
          totalQuantity: 112,
        );
        final shareText = order.toPlainShareText();
        expect(shareText, contains('1 Ot 2 Pt'));
        expect(shareText, contains('112 UT'));

        final billItems = provider.buildBillItemsFromOrder(order);
        expect(billItems.first.totalUnits, 112);
      },
    );
  });

  group('OutletOrderBookingScreen Gowardhan ₹/KG & Multi-Tier UI', () {
    testWidgets(
      'supports Gowardhan standard margin chips (90/95/100/110), custom margin & KG sync',
      (tester) async {
        OrderCatalogService.setCustomProducts(const []);
        addTearDown(() => OrderCatalogService.setCustomProducts(const []));

        SharedPreferences.setMockInitialValues({
          'forced_clean_transactions_v5': true,
        });

        final auth = AuthProvider();
        await auth.initialize();
        await auth.login('order1', 'pass123');
        final provider = CollectionProvider();
        await provider.initialize();
        addTearDown(provider.dispose);

        final shop = ShopModel(
          id: 'shop_ghee_test',
          name: 'Ambika Kirana',
          routeId: 'route_1',
          routeName: 'Chakan',
          mobileNumber: '9876543210',
          address: 'Main Road',
          latitude: 18.76,
          longitude: 73.86,
        );

        tester.view.physicalSize = const Size(412, 915);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: auth),
              ChangeNotifierProvider.value(value: provider),
            ],
            child: MaterialApp(
              home: OutletOrderBookingScreen(
                shop: shop,
                selectedDate: DateTime(2026, 12, 17, 10, 0),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Manas'));
        await tester.pumpAndSettle();

        // Non-ghee item must NOT show Margin (₹/kg) or KG
        await tester.enterText(
          find.byKey(const ValueKey('order_catalog_search_input')),
          'BOURNVILLE 70',
        );
        await tester.pumpAndSettle();
        expect(find.text('Margin (₹/kg)'), findsNothing);

        // Search Gowardhan Pure Cow Ghee 100ML
        await tester.enterText(
          find.byKey(const ValueKey('order_catalog_search_input')),
          'GOW PURE COW GHEE 100ML',
        );
        await tester.pumpAndSettle();

        await openProduct(tester);
        final kgInput = find.byKey(const ValueKey('modal_kg_input_$ghee100Id'));
        final marginInput = find.byKey(
          const ValueKey('modal_margin_input_$ghee100Id'),
        );
        final utInput = find.byKey(const ValueKey('modal_ut_input_$ghee100Id'));

        expect(kgInput, findsOneWidget);
        expect(marginInput, findsOneWidget);
        expect(find.text('KG (10 UT/kg)'), findsOneWidget);
        expect(find.text('₹90'), findsOneWidget);
        expect(find.text('₹95'), findsOneWidget);
        expect(find.text('₹100'), findsOneWidget);
        expect(find.text('₹110'), findsOneWidget);

        // Tap ₹100 preset chip and verify reverse calc on 100ML (MRP ₹110 -> Net ₹100/btl, ₹1000/KG, Disc 1.82%)
        await tester.tap(
          find.byKey(const ValueKey('modal_ghee_margin_chip_100_$ghee100Id')),
        );
        await tester.pumpAndSettle();
        expect(tester.widget<TextField>(marginInput).controller!.text, '100');
        expect(
          find.textContaining('Net ₹100.00/btl (₹1000/KG)'),
          findsOneWidget,
        );
        expect(
          find.textContaining('Margin ₹100/kg • Disc 1.82%'),
          findsOneWidget,
        );

        // Type KG = 1 -> auto-populates UT = 10 bottles
        await tester.enterText(kgInput, '1');
        await tester.pumpAndSettle();
        expect(tester.widget<TextField>(utInput).controller!.text, '10');

        // Also test 500ML reverse sync from UT -> KG
        await closeProduct(tester);
        await tester.enterText(
          find.byKey(const ValueKey('order_catalog_search_input')),
          'GOW PURE COW GHEE 500ML',
        );
        await tester.pumpAndSettle();
        await openProduct(tester);
        final ut500 = find.byKey(const ValueKey('modal_ut_input_$ghee500Id'));
        final kg500 = find.byKey(const ValueKey('modal_kg_input_$ghee500Id'));
        expect(find.text('KG (2 UT/kg)'), findsOneWidget);
        await tester.enterText(ut500, '4');
        await tester.pumpAndSettle();
        expect(tester.widget<TextField>(kg500).controller!.text, '2');

        // Go to Submit Order tab and verify persisted order
        await closeProduct(tester);
        await tester.tap(find.text('Submit Order'));
        await tester.pumpAndSettle();

        expect(find.text('₹100/kg'), findsOneWidget);
        expect(find.text('1.82%'), findsOneWidget);
        expect(find.text('1.00'), findsOneWidget);

        await tester.tap(find.widgetWithText(ElevatedButton, 'Submit Order'));
        await tester.pumpAndSettle();

        expect(provider.salesOrders, hasLength(1));
        final savedGhee100 = provider.salesOrders.first.items.firstWhere(
          (it) => it.productId == ghee100Id,
        );
        expect(savedGhee100.totalUnits, 10);
        expect(savedGhee100.orderedKg, 1.0);
        expect(savedGhee100.gheeMarginPerKg, 100.0);
        expect(savedGhee100.discountPercent, closeTo(1.82, 0.02));
        expect(savedGhee100.rate, 97.0);
        expect(savedGhee100.subtotal, closeTo(1000.0, 0.25));
      },
    );

    testWidgets(
      'accepts Outer and Patti inputs on configured ₹2 shampoo and submits total pieces',
      (tester) async {
        OrderCatalogService.setCustomProducts(const []);
        addTearDown(() => OrderCatalogService.setCustomProducts(const []));

        SharedPreferences.setMockInitialValues({
          'forced_clean_transactions_v5': true,
        });

        final auth = AuthProvider();
        await auth.initialize();
        await auth.login('order1', 'pass123');
        final provider = CollectionProvider();
        await provider.initialize();
        addTearDown(provider.dispose);

        await provider.adjustProductVariantStock(
          productId: keshKingId,
          newStockUnits: 1920,
          pcsPerPatti: 16,
          pattiPerOuter: 5,
          pcsPerOuter: 80,
        );

        final shop = ShopModel(
          id: 'shop_sachet_test',
          name: 'Ganesh Provision',
          routeId: 'route_1',
          routeName: 'Chakan',
          mobileNumber: '9876543210',
          address: 'Bazaar Peth',
          latitude: 18.76,
          longitude: 73.86,
        );

        tester.view.physicalSize = const Size(412, 915);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: auth),
              ChangeNotifierProvider.value(value: provider),
            ],
            child: MaterialApp(
              home: OutletOrderBookingScreen(
                shop: shop,
                selectedDate: DateTime(2026, 12, 17, 10, 0),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const ValueKey('order_catalog_search_input')),
          'Kesh King Onion',
        );
        await tester.pumpAndSettle();

        await openProduct(tester);
        expect(find.textContaining('1 Pt=16 PCS'), findsOneWidget);
        expect(find.textContaining('1 Ot=80 PCS'), findsOneWidget);

        // Select Outer (80 PCS) in dropdown, enter 1, tap +, then enter 2 Patti (16 PCS) = 112 Pcs
        final tierQty = find.byKey(
          const ValueKey('modal_tier_qty_input_$keshKingCartKey'),
        );
        final ptDropdown = find.byKey(
          const ValueKey('modal_tier_unit_dropdown_${keshKingCartKey}_PT'),
        );
        expect(tierQty, findsOneWidget);
        expect(ptDropdown, findsOneWidget);

        await tester.tap(ptDropdown);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Outer (80 PCS)').last);
        await tester.pumpAndSettle();

        await tester.enterText(tierQty, '1');
        await tester.pumpAndSettle();
        expect(find.textContaining('= 80'), findsOneWidget);

        await tester.tap(
          find.byKey(const ValueKey('modal_tier_add_btn_$keshKingCartKey')),
        );
        await tester.pumpAndSettle();

        await tester.enterText(tierQty, '2');
        await tester.pumpAndSettle();
        expect(find.textContaining('= 112'), findsOneWidget);

        // Normal product without Patti/Outer does NOT show Order Unit dropdown
        await closeProduct(tester);
        await tester.enterText(
          find.byKey(const ValueKey('order_catalog_search_input')),
          'BOROPLUS ANTISEPTIC',
        );
        await tester.pumpAndSettle();
        expect(find.text('Order Unit'), findsNothing);

        await tester.tap(find.text('Submit Order'));
        await tester.pumpAndSettle();

        expect(
          find.textContaining('Pack: 1 Ot 2 Pt (= 112 Pcs)'),
          findsOneWidget,
        );

        await tester.tap(find.widgetWithText(ElevatedButton, 'Submit Order'));
        await tester.pumpAndSettle();

        expect(provider.salesOrders, hasLength(1));
        final savedItem = provider.salesOrders.first.items.single;
        expect(savedItem.totalUnits, 112);
        expect(savedItem.cases, 0);
        expect(savedItem.units, 112);
        expect(savedItem.pcsPerPatti, 16);
        expect(savedItem.pattiPerOuter, 5);
        expect(savedItem.pcsPerOuter, 80);
        expect(savedItem.tierBreakdownLabel, '1 Ot 2 Pt');
      },
    );

    test(
      'isolates Patti & Outer strictly to the edited variant (Navratna Rs.1 does not leak to 100ML/180ML/270ML)',
      () async {
        OrderCatalogService.setCustomProducts(const []);
        addTearDown(() => OrderCatalogService.setCustomProducts(const []));

        SharedPreferences.setMockInitialValues({
          'forced_clean_transactions_v5': true,
        });
        final provider = CollectionProvider();
        await provider.initialize();
        addTearDown(provider.dispose);

        const navratnaId =
            'purva_imami_hair_oil_shampoo_navratna_cool_hair_oil';
        await provider.adjustProductVariantStock(
          productId: navratnaId,
          variantLabel: '₹1 • 2.7 ml New',
          newStockUnits: 100,
          pcsPerPatti: 24,
          pattiPerOuter: 8,
          pcsPerOuter: 0,
        );

        final updated = OrderCatalogService.findProductById(navratnaId)!;
        expect(updated.pcsPerPatti, 0);
        expect(updated.pattiPerOuter, 0);
        expect(updated.pcsPerOuter, 0);

        final v1 = updated.resolveVariant(
          updated.variantByLabel('₹1 • 2.7 ml New'),
        );
        expect(v1.pcsPerPatti, 24);
        expect(v1.pattiPerOuter, 8);
        expect(v1.effectivePcsPerOuter, 192);

        for (final otherLabel in [
          '₹47 • 45 ml',
          '₹89 • 100 ml New',
          '₹155 • 180 ml',
          '₹230 • 270 ml',
        ]) {
          final sibling = updated.resolveVariant(
            updated.variantByLabel(otherLabel),
          );
          expect(sibling.pcsPerPatti, 0, reason: otherLabel);
          expect(sibling.pattiPerOuter, 0, reason: otherLabel);
          expect(sibling.hasMultiTierPacking, isFalse, reason: otherLabel);
        }

        // Legacy polluted cloud JSON where parent also carried 24/8 must still
        // isolate sibling variants because variants.length > 1.
        final pollutedLegacy = updated.copyWith(
          pcsPerPatti: 24,
          pattiPerOuter: 8,
          pcsPerOuter: 192,
        );
        final legacy180 = pollutedLegacy.resolveVariant(
          pollutedLegacy.variantByLabel('₹155 • 180 ml'),
        );
        expect(legacy180.pcsPerPatti, 0);
        expect(legacy180.pattiPerOuter, 0);
        expect(legacy180.hasMultiTierPacking, isFalse);
      },
    );

    testWidgets(
      'AddProductDialog with focusedVariantLabel edits & detaches ONLY that one SKU and deletes only one variant',
      (tester) async {
        OrderCatalogService.setCustomProducts(const []);
        addTearDown(() => OrderCatalogService.setCustomProducts(const []));

        SharedPreferences.setMockInitialValues({
          'forced_clean_transactions_v5': true,
        });
        final provider = CollectionProvider();
        await provider.initialize();
        addTearDown(provider.dispose);

        const navratnaId =
            'purva_imami_hair_oil_shampoo_navratna_cool_hair_oil';
        await provider.adjustProductVariantStock(
          productId: navratnaId,
          variantLabel: '₹1 • 2.7 ml New',
          newStockUnits: 100,
          pcsPerPatti: 24,
          pattiPerOuter: 8,
        );

        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          ChangeNotifierProvider<CollectionProvider>.value(
            value: provider,
            child: MaterialApp(
              home: Scaffold(
                body: Builder(
                  builder: (ctx) => Center(
                    child: ElevatedButton(
                      onPressed: () {
                        final cur = OrderCatalogService.findProductById(
                          navratnaId,
                        )!;
                        showDialog<void>(
                          context: ctx,
                          builder: (_) => AddProductDialog(
                            existingProduct: cur,
                            focusedVariantLabel: '₹155 • 180 ml',
                            enableSchemeAndStock: true,
                          ),
                        );
                      },
                      child: const Text('OpenEdit'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('OpenEdit'));
        await tester.pumpAndSettle();

        // Pack Variant dropdown must NOT appear when opening one single row!
        expect(
          find.byKey(const ValueKey('add_prod_variant_selector')),
          findsNothing,
        );
        final nameCtrl = tester
            .widget<TextFormField>(
              find.byKey(const ValueKey('add_prod_name_field')),
            )
            .controller!;
        expect(nameCtrl.text, 'NAVRATNA OIL 180ML Rs.155CL60');
        // Unconfigured SKU does NOT show Patti/Outer fields unless user clicks + Add Alt. Unit
        expect(
          find.byKey(const ValueKey('add_prod_patti_pcs_field')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('add_prod_outer_units_field')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('add_prod_enable_patti_btn')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('add_prod_enable_outer_btn')),
          findsOneWidget,
        );

        // Edit Sale Rate only -> stays isolated on ₹155 • 180 ml, does not alter ₹1
        await tester.enterText(
          find.byKey(const ValueKey('add_prod_sale_rate')),
          '131.25',
        );
        await tester.tap(find.byKey(const ValueKey('add_prod_save_btn')));
        await tester.pumpAndSettle();

        final afterRateEdit = OrderCatalogService.findProductById(navratnaId)!;
        expect(
          afterRateEdit.variantByLabel('₹155 • 180 ml')!.rate,
          equals(131.25),
        );
        expect(afterRateEdit.name, 'Navratna Cool Hair Oil');
        expect(
          afterRateEdit.variantByLabel('₹1 • 2.7 ml New')!.pcsPerPatti,
          24,
        );

        // Renaming focused SKU separates it into its own standalone CatalogProduct
        await tester.tap(find.text('OpenEdit'));
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const ValueKey('add_prod_name_field')),
          'NAVRATNA 180ML SPECIAL PACK',
        );
        await tester.tap(find.byKey(const ValueKey('add_prod_save_btn')));
        await tester.pumpAndSettle();

        final parentAfterDetach = OrderCatalogService.findProductById(
          navratnaId,
        )!;
        expect(
          parentAfterDetach.variants.any((v) => v.label == '₹155 • 180 ml'),
          isFalse,
        );
        expect(
          parentAfterDetach.variants.any((v) => v.label == '₹1 • 2.7 ml New'),
          isTrue,
        );
        final detached = OrderCatalogService.allProducts.firstWhere(
          (p) => p.name == 'NAVRATNA 180ML SPECIAL PACK',
        );
        expect(detached.variants, isEmpty);
        expect(detached.rate, equals(131.25));

        // deleteProductOrVariant removes ONLY the selected sibling variant
        await provider.deleteProductOrVariant(
          product: parentAfterDetach,
          variant: parentAfterDetach.variantByLabel('₹89 • 100 ml New'),
        );
        final afterSingleDelete = OrderCatalogService.findProductById(
          navratnaId,
        )!;
        expect(
          afterSingleDelete.variants.any((v) => v.label == '₹89 • 100 ml New'),
          isFalse,
        );
        expect(
          afterSingleDelete.variants.any((v) => v.label == '₹1 • 2.7 ml New'),
          isTrue,
        );
      },
    );

    test(
      'PackHierarchyHelper & CatalogProduct/OrderItem JSON support Jar packing cleanly alongside Patti and Outer',
      () {
        final tot = PackHierarchyHelper.totalUnitsFromTiers(
          cases: 1,
          outers: 1,
          jars: 1,
          pattis: 2,
          units: 5,
          unitsPerCase: 500,
          pcsPerOuter: 200,
          pcsPerJar: 50,
          pcsPerPatti: 10,
        );
        expect(tot, 775); // 500 + 200 + 50 + 20 + 5

        final decomp = PackHierarchyHelper.decomposeTotalUnits(
          totalUnits: 775,
          unitsPerCase: 500,
          pcsPerOuter: 200,
          pcsPerJar: 50,
          pcsPerPatti: 10,
        );
        expect(decomp.cases, 1);
        expect(decomp.outers, 1);
        expect(decomp.jars, 1);
        expect(decomp.pattis, 2);
        expect(decomp.units, 5);

        expect(
          PackHierarchyHelper.formatBreakdown(
            totalUnits: 775,
            unitsPerCase: 500,
            pcsPerOuter: 200,
            pcsPerJar: 50,
            pcsPerPatti: 10,
          ),
          '1 CS 1 Ot 1 Jr 2 Pt 5 UT',
        );

        final prod = CatalogProduct(
          id: 'jar_test_prod',
          name: 'Test Candy Jar',
          category: 'Food',
          company: 'Purva',
          rate: 2.0,
          unitsPerCase: 500,
          pcsPerJar: 50,
          pcsPerPatti: 10,
        );
        expect(prod.hasMultiTierPacking, isTrue);
        final roundtripProd = CatalogProduct.fromJson(prod.toJson());
        expect(roundtripProd.pcsPerJar, 50);
        expect(roundtripProd.pcsPerPatti, 10);

        final orderItem = OrderItem(
          productId: prod.id,
          productName: prod.name,
          company: prod.company,
          category: prod.category,
          packing: '₹5 • Candy',
          rate: 2.0,
          quantity: 120,
          unitsPerCase: 500,
          pcsPerJar: 50,
          pcsPerPatti: 10,
          cases: 0,
          units: 120,
        );
        expect(orderItem.tierBreakdownLabel, '2 Jr 2 Pt');
        final roundtripItem = OrderItem.fromJson(orderItem.toJson());
        expect(roundtripItem.pcsPerJar, 50);
        expect(roundtripItem.tierBreakdownLabel, '2 Jr 2 Pt');
      },
    );

    testWidgets(
      'AddProductDialog exposes + Jar chip alongside + Patti and + Outer, saves pcsPerJar, and Order Booking calculates Jar qty cleanly',
      (WidgetTester tester) async {
        OrderCatalogService.setCustomProducts(const []);
        addTearDown(() => OrderCatalogService.setCustomProducts(const []));

        SharedPreferences.setMockInitialValues({
          'forced_clean_transactions_v5': true,
        });
        final provider = CollectionProvider();
        await provider.initialize();
        addTearDown(provider.dispose);

        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final target = OrderCatalogService.findProductById(keshKingId)!;
        await tester.pumpWidget(
          ChangeNotifierProvider<CollectionProvider>.value(
            value: provider,
            child: MaterialApp(
              home: Scaffold(
                body: Builder(
                  builder: (ctx) => Center(
                    child: ElevatedButton(
                      onPressed: () {
                        showDialog<void>(
                          context: ctx,
                          builder: (_) => AddProductDialog(
                            existingProduct: target,
                            enableSchemeAndStock: true,
                          ),
                        );
                      },
                      child: const Text('OpenAltUnitDialog'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('OpenAltUnitDialog'));
        await tester.pumpAndSettle();

        // All 3 chips (+ Patti, + Outer, + Jar) appear under Add Alt. Unit
        expect(
          find.byKey(const ValueKey('add_prod_enable_patti_btn')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('add_prod_enable_outer_btn')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('add_prod_enable_jar_btn')),
          findsOneWidget,
        );

        await tester.tap(find.byKey(const ValueKey('add_prod_enable_jar_btn')));
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const ValueKey('add_prod_jar_units_field')),
          '50',
        );
        await tester.tap(find.byKey(const ValueKey('add_prod_save_btn')));
        await tester.pumpAndSettle();

        final savedProd = OrderCatalogService.findProductById(keshKingId)!;
        expect(savedProd.pcsPerJar, 50);

        // Verify Jar (50 PCS) badge and Order Unit option work in OutletOrderBookingScreen
        final route = await provider.addRoute(name: 'Jar Route');
        final shop = await provider.addShop(
          name: 'Jar Test Shop',
          routeId: route.id,
          routeName: route.name,
          mobileNumber: '9881000055',
          address: 'Bazar Peth',
        );
        final auth = AuthProvider();
        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: auth),
              ChangeNotifierProvider.value(value: provider),
            ],
            child: MaterialApp(
              home: OutletOrderBookingScreen(
                shop: shop,
                selectedDate: DateTime(2026, 12, 19, 12, 0),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const ValueKey('order_catalog_search_input')),
          'Kesh King Onion',
        );
        await tester.pumpAndSettle();

        expect(find.textContaining('1 Jr=50 PCS'), findsOneWidget);
        expect(find.text('Jar (50 PCS)'), findsOneWidget);

        await tester.enterText(
          find.byKey(const ValueKey('order_tier_qty_input_$keshKingCartKey')),
          '3',
        );
        await tester.pumpAndSettle();

        expect(find.textContaining('= 150'), findsOneWidget);
        await tester.tap(find.text('Submit Order'));
        await tester.pumpAndSettle();
        expect(find.textContaining('Pack: 3 Jr (= 150 Pcs)'), findsOneWidget);
      },
    );
  });
}
