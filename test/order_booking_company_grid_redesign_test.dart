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
import 'package:daily_collection_app/services/supabase_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late CollectionProvider provider;
  late AuthProvider auth;
  late ShopModel shop;

  setUp(() async {
    SupabaseService.forceTestOffline = true;
    OrderCatalogService.setCustomProducts([]);
    OrderCatalogService.setHiddenProductIds([]);
    OrderCatalogService.setReservedOrderStock([]);
    SharedPreferences.setMockInitialValues({
      'app_sample_data_initialized_v1': true,
    });
    provider = CollectionProvider(autoInitialize: false);
    await provider.initialize();
    auth = AuthProvider();
    await auth.initialize();
    shop = ShopModel(
      id: 'redesign_shop_1',
      name: 'Rahul Provision Stores',
      routeId: 'r_chakan',
      routeName: 'Chakan',
      mobileNumber: '9876543210',
      address: 'Chakan',
    );
  });

  tearDown(() {
    provider.dispose();
    auth.dispose();
    OrderCatalogService.setCustomProducts([]);
    OrderCatalogService.setHiddenProductIds([]);
    OrderCatalogService.setReservedOrderStock([]);
  });

  Widget buildBookingApp() {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: provider),
        ChangeNotifierProvider.value(value: auth),
      ],
      child: MaterialApp(
        home: OutletOrderBookingScreen(
          shop: shop,
          selectedDate: DateTime(2026, 12, 29),
        ),
      ),
    );
  }

  testWidgets(
    'shows all 9 companies stacked vertically without Purva/Manas pills or All Companies dropdown',
    (tester) async {
      tester.view.physicalSize = const Size(390, 960);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(buildBookingApp());
      await tester.pumpAndSettle();

      // Search stays, Purva/Manas toggle & All Companies dropdown removed
      expect(
        find.byKey(const ValueKey('order_catalog_search_input')),
        findsOneWidget,
      );
      expect(find.text('All Companies'), findsNothing);
      expect(find.text('Purva'), findsNothing);
      expect(find.text('Manas'), findsNothing);

      // All 9 companies appear vertically one below another
      const expectedCompanies = [
        'Wipro',
        'Fena',
        'Emami',
        'Funfoods',
        'Cadbury',
        'Dabur',
        'Gowardhan',
        'Reckitt',
        'Maha Tea',
      ];
      final listScrollable = find.byWidgetPredicate(
        (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
      );
      double prevDy = -1;
      for (final company in expectedCompanies) {
        final headerFinder = find.byKey(
          ValueKey('order_company_header_$company'),
        );
        await tester.scrollUntilVisible(
          headerFinder,
          120,
          scrollable: listScrollable.first,
        );
        expect(headerFinder, findsOneWidget);
        final dy = tester.getTopLeft(headerFinder).dy;
        expect(
          dy,
          greaterThan(prevDy),
          reason: '$company should sit below previous company',
        );
        prevDy = dy;
      }
    },
  );

  testWidgets(
    'tapping Fena expands its groups 2-per-row above Emami and multi-pack Santoor Org shows all packs',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final overflowErrors = <FlutterErrorDetails>[];
      final oldOnError = FlutterError.onError;
      FlutterError.onError = (details) {
        overflowErrors.add(details);
      };
      try {
        await tester.pumpWidget(buildBookingApp());
        await tester.pumpAndSettle();

        final listScrollable = find.byWidgetPredicate(
          (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
        );

        // Expand Fena
        final fenaHeader = find.byKey(
          const ValueKey('order_company_header_Fena'),
        );
        await tester.tap(fenaHeader);
        await tester.pumpAndSettle();

        final fenaGroups = OrderCatalogService.groupProductsForOrderBooking(
          OrderCatalogService.getProducts(company: 'Fena'),
        );
        expect(fenaGroups.length, greaterThanOrEqualTo(2));

        final g0 = find.byKey(
          ValueKey('order_compact_product_${fenaGroups[0].groupKey}'),
        );
        final g1 = find.byKey(
          ValueKey('order_compact_product_${fenaGroups[1].groupKey}'),
        );
        expect(g0, findsOneWidget);
        expect(g1, findsOneWidget);

        // Verify 2 groups sit side-by-side in the same row below Fena
        final fenaBottom = tester.getBottomLeft(fenaHeader).dy;
        final g0TopLeft = tester.getTopLeft(g0);
        final g1TopLeft = tester.getTopLeft(g1);
        expect(g0TopLeft.dy, greaterThan(fenaBottom));
        expect((g0TopLeft.dy - g1TopLeft.dy).abs(), lessThan(2.0));
        expect(g1TopLeft.dx, greaterThan(g0TopLeft.dx));

        // Verify Emami header appears cleanly below Fena's last product row
        final emamiHeader = find.byKey(
          const ValueKey('order_company_header_Emami'),
        );
        await tester.scrollUntilVisible(
          emamiHeader,
          150,
          scrollable: listScrollable.first,
        );
        expect(emamiHeader, findsOneWidget);
        final lastFenaFinder = find.byKey(
          ValueKey('order_compact_product_${fenaGroups.last.groupKey}'),
        );
        if (lastFenaFinder.evaluate().isNotEmpty) {
          expect(
            tester.getTopLeft(emamiHeader).dy,
            greaterThan(tester.getBottomLeft(lastFenaFinder).dy),
          );
        }

        // Collapse Fena, scroll back to top and open Wipro -> multi-pack Santoor Org
        await tester.drag(listScrollable.first, const Offset(0, 800));
        await tester.pumpAndSettle();
        await tester.tap(fenaHeader);
        await tester.pumpAndSettle();
        expect(g0, findsNothing);

        final wiproHeader = find.byKey(
          const ValueKey('order_company_header_Wipro'),
        );
        await tester.tap(wiproHeader);
        await tester.pumpAndSettle();

        final wiproGroups = OrderCatalogService.groupProductsForOrderBooking(
          OrderCatalogService.getProducts(company: 'Wipro'),
        );
        final multiGroup = wiproGroups.firstWhere(
          (g) => g.skus.length > 1 || g.primarySku.hasMultiVariants,
        );
        final multiCard = find.byKey(
          ValueKey('order_compact_product_${multiGroup.groupKey}'),
        );
        await tester.scrollUntilVisible(
          multiCard,
          150,
          scrollable: listScrollable.first,
        );
        await tester.tap(multiCard);
        await tester.pumpAndSettle();

        final expectedPackCount = multiGroup.skus.length > 1
            ? multiGroup.skus.length
            : multiGroup.primarySku.variants.length;
        // Multi-pack group opens directly into the complete pack list with NO dropdown
        expect(find.byKey(const ValueKey('modal_pack_dropdown')), findsNothing);
        expect(
          find.textContaining('$expectedPackCount packs — tap item to enter qty'),
          findsOneWidget,
        );
        final String secondPackValue;
        final String secondPackCartKey;
        if (multiGroup.skus.length > 1) {
          final secondSku = multiGroup.skus[1];
          final v = secondSku.hasVariants
              ? ProductPackVariant.sortMrpWise(secondSku.variants).first
              : null;
          secondPackValue = secondSku.hasMultiVariants && v != null
              ? '${secondSku.id}\u0001${v.label}'
              : secondSku.id;
          secondPackCartKey = OrderItem.cartKeyFor(secondSku.id, v?.label);
        } else {
          final secondVariant = ProductPackVariant.sortMrpWise(
            multiGroup.primarySku.variants,
          )[1];
          secondPackValue = secondVariant.label;
          secondPackCartKey = OrderItem.cartKeyFor(
            multiGroup.primarySku.id,
            secondVariant.label,
          );
        }
        final secondPackRow = find.byKey(
          ValueKey('modal_pack_item_$secondPackValue'),
        );
        await tester.scrollUntilVisible(
          secondPackRow,
          120,
          scrollable: find
              .descendant(
                of: find.byKey(const ValueKey('order_product_detail')),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        expect(secondPackRow, findsOneWidget);
        await tester.tap(secondPackRow);
        await tester.pumpAndSettle();

        // In entry mode: boxes appear and STILL no dropdown
        expect(find.byKey(const ValueKey('modal_pack_dropdown')), findsNothing);
        final utField = find.byKey(
          ValueKey('modal_ut_input_$secondPackCartKey'),
        );
        await tester.ensureVisible(utField);
        await tester.enterText(utField, '3');
        await tester.pumpAndSettle();

        // Tapping Done returns directly to the complete pack list with qty shown in front of name
        final doneEntryBtn = find.byKey(const ValueKey('order_detail_done'));
        await tester.ensureVisible(doneEntryBtn);
        await tester.tap(doneEntryBtn);
        await tester.pumpAndSettle();

        final qtyBadge = find.byKey(
          ValueKey('modal_pack_qty_$secondPackValue'),
        );
        await tester.scrollUntilVisible(
          qtyBadge,
          120,
          scrollable: find
              .descendant(
                of: find.byKey(const ValueKey('order_product_detail')),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        expect(qtyBadge, findsOneWidget);
        expect(
          find.descendant(of: qtyBadge, matching: find.text('3 UT')),
          findsOneWidget,
        );

        // Tapping Done on the list closes back to the Wipro 2-col grid
        final doneListBtn = find.byKey(const ValueKey('order_detail_done'));
        await tester.tap(doneListBtn);
        await tester.pumpAndSettle();

        expect(
          find.byKey(ValueKey('order_compact_quantity_${multiGroup.groupKey}')),
          findsOneWidget,
        );
        expect(find.text('✓ 3 UT'), findsOneWidget);
      } finally {
        FlutterError.onError = oldOnError;
      }
      expect(overflowErrors, isEmpty);
    },
  );

  testWidgets(
    'searching works across Purva & Manas companies seamlessly and splits saved order by firm',
    (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final overflowErrors = <FlutterErrorDetails>[];
      final oldOnError = FlutterError.onError;
      FlutterError.onError = (details) {
        overflowErrors.add(details);
      };
      try {
        await tester.pumpWidget(buildBookingApp());
        await tester.pumpAndSettle();

        Future<void> bookFirstPackQty(String qty) async {
          final packRows = find.byWidgetPredicate(
            (w) =>
                w.key is ValueKey<String> &&
                (w.key! as ValueKey<String>).value.startsWith(
                  'modal_pack_item_',
                ),
          );
          final bool wasList = packRows.evaluate().isNotEmpty;
          if (wasList) {
            await tester.ensureVisible(packRows.first);
            await tester.tap(packRows.first);
            await tester.pumpAndSettle();
          }
          final utFinder = find
              .byWidgetPredicate(
                (w) =>
                    w.key is ValueKey<String> &&
                    (w.key! as ValueKey<String>).value.startsWith(
                      'modal_ut_input_',
                    ),
              )
              .first;
          await tester.ensureVisible(utFinder);
          await tester.enterText(utFinder, qty);
          await tester.pumpAndSettle();
          final doneBtn = find.byKey(const ValueKey('order_detail_done'));
          await tester.ensureVisible(doneBtn);
          await tester.tap(doneBtn);
          await tester.pumpAndSettle();
          if (wasList) {
            await tester.tap(find.byKey(const ValueKey('order_detail_done')));
            await tester.pumpAndSettle();
          }
        }

        // Search Fena (Purva) & add 2 units
        final searchField = find.byKey(
          const ValueKey('order_catalog_search_input'),
        );
        await tester.enterText(searchField, 'Fena');
        await tester.pumpAndSettle();
        final fenaGroups = OrderCatalogService.groupProductsForOrderBooking(
          OrderCatalogService.getProducts(company: 'Fena', query: 'Fena'),
        );
        final fenaCard = find.byKey(
          ValueKey('order_compact_product_${fenaGroups.first.groupKey}'),
        );
        expect(fenaCard, findsOneWidget);
        await tester.tap(fenaCard);
        await tester.pumpAndSettle();
        await bookFirstPackQty('2');

        // Search Cadbury (Manas) without switching firm pills & add 1 unit
        await tester.enterText(searchField, 'Cadbury');
        await tester.pumpAndSettle();
        final cadburyHeader = find.byKey(
          const ValueKey('order_company_header_Cadbury'),
        );
        expect(cadburyHeader, findsOneWidget);
        final cadburyGroups = OrderCatalogService.groupProductsForOrderBooking(
          OrderCatalogService.getProducts(company: 'Cadbury', query: 'Cadbury'),
        );
        final cadburyCard = find.byKey(
          ValueKey('order_compact_product_${cadburyGroups.first.groupKey}'),
        );
        await tester.ensureVisible(cadburyCard);
        await tester.tap(cadburyCard);
        await tester.pumpAndSettle();
        await bookFirstPackQty('1');

        // Navigate to Submit Order tab and submit
        await tester.tap(find.text('Submit Order'));
        await tester.pumpAndSettle();
        final submitBtn = find.widgetWithText(ElevatedButton, 'Submit Order');
        await tester.ensureVisible(submitBtn);
        await tester.tap(submitBtn);
        await tester.pumpAndSettle();

        final savedOrders = provider.salesOrders
            .where((o) => o.shopId == shop.id)
            .toList();
        expect(savedOrders.length, 2);
        expect(
          savedOrders.map((o) => o.firm).toSet(),
          {OrderCatalogService.purva, OrderCatalogService.manas},
        );
      } finally {
        FlutterError.onError = oldOnError;
      }
      expect(overflowErrors, isEmpty);
    },
  );

  testWidgets(
    'displays user-given custom orderGroup names on 2-column group cards instead of raw SKU names',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.runAsync(() async {
        await provider.addCustomProduct(
          const CatalogProduct(
            id: 'custom_tang_1',
            name: 'TANG LEMON SCHT 18G Rs.5 CL 360',
            category: 'Food & Beverages',
            subcategory: 'Beverages',
            company: 'Cadbury',
            firm: OrderCatalogService.manas,
            packing: 'Rs.5',
            mrp: 5,
            rate: 4.54,
            gstPercent: 5,
            unitsPerCase: 360,
            stock: 10,
            orderGroup: 'TANG FAMILY',
          ),
        );
        await provider.addCustomProduct(
          const CatalogProduct(
            id: 'custom_tang_2',
            name: 'TANG ORANGE SCHT 18G Rs.5 CL 360',
            category: 'Food & Beverages',
            subcategory: 'Beverages',
            company: 'Cadbury',
            firm: OrderCatalogService.manas,
            packing: 'Rs.5',
            mrp: 5,
            rate: 4.54,
            gstPercent: 5,
            unitsPerCase: 360,
            stock: 20,
            orderGroup: 'TANG FAMILY',
          ),
        );
      });

      await tester.pumpWidget(buildBookingApp());
      await tester.pumpAndSettle();

      final listScrollable = find.byWidgetPredicate(
        (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
      );
      final cadburyHeader = find.byKey(
        const ValueKey('order_company_header_Cadbury'),
      );
      await tester.scrollUntilVisible(
        cadburyHeader,
        120,
        scrollable: listScrollable.first,
      );
      await tester.tap(cadburyHeader);
      await tester.pumpAndSettle();

      // Custom user-given group name appears directly on the 2-column card
      final tangCardFinder = find.byKey(
        const ValueKey('order_compact_product_grp::manas sales::cadbury::TANG FAMILY'),
      );
      await tester.scrollUntilVisible(
        tangCardFinder,
        120,
        scrollable: listScrollable.first,
      );
      expect(tangCardFinder, findsOneWidget);
      expect(find.text('TANG FAMILY'), findsOneWidget);
      expect(
        find.descendant(
          of: tangCardFinder,
          matching: find.text('TANG LEMON SCHT 18G Rs.5 CL 360'),
        ),
        findsNothing,
      );

      // Tapping the group opens its complete pack list showing individual SKUs
      await tester.tap(tangCardFinder);
      await tester.pumpAndSettle();
      final detailSheet = find.byKey(const ValueKey('order_product_detail'));
      expect(
        find.descendant(
          of: detailSheet,
          matching: find.text('TANG LEMON SCHT 18G Rs.5 CL 360'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: detailSheet,
          matching: find.text('TANG ORANGE SCHT 18G Rs.5 CL 360'),
        ),
        findsOneWidget,
      );
    },
  );

  test(
    'hot-selling groups rise to top across companies while inner packs & variants sort serially by Rs and ml',
    () {
      // 1. Inside a custom Reckitt Dettol Soap group: Rs 5 -> Rs 10 -> Rs 20 -> Rs 35 -> Rs 182
      final dettol20 = CatalogProduct(
        id: 'det_20',
        name: 'DETTOL SOAP ORIGINAL 60G RS.20 CL240',
        category: 'Personal Care',
        company: 'Reckitt',
        firm: OrderCatalogService.manas,
        mrp: 20,
        rate: 16,
        stock: 50,
        unitsPerCase: 240,
        orderGroup: 'ORG SOAP',
      );
      final dettol182 = dettol20.copyWith(
        id: 'det_182',
        name: 'DETTOL SOAP ORIGINAL 100GX5 Rs.182 CL36',
        mrp: 182,
        rate: 145,
        unitsPerCase: 36,
      );
      final dettol5 = dettol20.copyWith(
        id: 'det_5',
        name: 'DETTOL SOAP ORIGINAL 25G RS.5 CL576',
        mrp: 5,
        rate: 4,
        unitsPerCase: 576,
      );
      final dettol35 = dettol20.copyWith(
        id: 'det_35',
        name: 'DETTOL SOAP ORIGINAL 75G RS.35 CL180',
        mrp: 35,
        rate: 28,
        unitsPerCase: 180,
      );
      final dettol10 = dettol20.copyWith(
        id: 'det_10',
        name: 'DETTOL SOAP ORIGINAL 45G RS.10 CL400',
        mrp: 10,
        rate: 8,
        unitsPerCase: 400,
      );

      // Low-priority groups inserted BEFORE ORG SOAP in input list!
      final flushmatic = dettol20.copyWith(
        id: 'fl_1',
        name: 'HARPIC ITC STFISH CITRUS 50G Rs.99 CL96',
        mrp: 99,
        stock: 30,
        orderGroup: 'FLUSHMATIC',
      );
      final dettolOther = dettol20.copyWith(
        id: 'do_1',
        name: 'DETTOL KITCHEN LEMON GEL 500 ML RS.99 CL24',
        mrp: 99,
        stock: 51,
        orderGroup: 'DETTOL OTHER',
      );

      final reckittGroups = OrderCatalogService.groupProductsForOrderBooking([
        flushmatic,
        dettolOther,
        dettol182,
        dettol20,
        dettol5,
        dettol35,
        dettol10,
      ]);

      // Group membership intact (3 groups) and hot-selling ORG SOAP sits #1!
      expect(reckittGroups.map((g) => g.title).toList(), [
        'ORG SOAP',
        'DETTOL OTHER',
        'FLUSHMATIC',
      ]);
      // Inside ORG SOAP, serial MRP order: 5 -> 10 -> 20 -> 35 -> 182
      expect(
        reckittGroups.first.skus.map((s) => s.mrp).toList(),
        [5.0, 10.0, 20.0, 35.0, 182.0],
      );

      // 2. Equal/zero MRP items inside a group sort serially by ml/Ltr: 100ml -> 200ml -> 300ml -> 1LTR
      final ml300 = CatalogProduct(
        id: 'ml_300',
        name: 'TEST LIQUID 300ML',
        category: 'Home Care',
        company: 'Reckitt',
        firm: OrderCatalogService.manas,
        mrp: 99,
        rate: 80,
        orderGroup: 'LIQUID PACKS',
      );
      final ml100 = ml300.copyWith(id: 'ml_100', name: 'TEST LIQUID 100ML');
      final ml1L = ml300.copyWith(id: 'ml_1000', name: 'TEST LIQUID 1LTR');
      final ml200 = ml300.copyWith(id: 'ml_200', name: 'TEST LIQUID 200ML');
      final mlGroup = OrderCatalogService.groupProductsForOrderBooking([
        ml1L,
        ml300,
        ml100,
        ml200,
      ]).first;
      expect(mlGroup.skus.map((s) => s.id).toList(), [
        'ml_100',
        'ml_200',
        'ml_300',
        'ml_1000',
      ]);

      // 3. Variants sort serially by MRP then ml when MRP ties
      final sortedVariants = ProductPackVariant.sortMrpWise(const [
        ProductPackVariant(label: '300 ml', unitsPerCase: 12, rate: 70, mrp: 0),
        ProductPackVariant(label: '₹35 • 200 ml', unitsPerCase: 24, rate: 30, mrp: 35),
        ProductPackVariant(label: '₹5 • 50 ml', unitsPerCase: 96, rate: 4, mrp: 5),
        ProductPackVariant(label: '100 ml', unitsPerCase: 48, rate: 25, mrp: 0),
        ProductPackVariant(label: '₹20 • 150 ml', unitsPerCase: 36, rate: 16, mrp: 20),
        ProductPackVariant(label: '₹10 • 75 ml', unitsPerCase: 72, rate: 8, mrp: 10),
      ]);
      expect(sortedVariants.map((v) => v.label).toList(), [
        '₹5 • 50 ml',
        '₹10 • 75 ml',
        '₹20 • 150 ml',
        '₹35 • 200 ml',
        '100 ml',
        '300 ml',
      ]);
    },
  );

  testWidgets(
    'OutletOrderBookingScreen puts live hot-selling groups first in Reckitt and opens packs in serial order',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.runAsync(() async {
        // Assign custom catalog groups for Reckitt items & add a cold vs hot item
        final customOrg10 = const CatalogProduct(
          id: 'hot_dettol_10',
          name: 'DETTOL SOAP ORIGINAL 45G RS.10 CL400',
          category: 'Personal Care',
          company: 'Reckitt',
          firm: OrderCatalogService.manas,
          packing: 'Rs.10',
          mrp: 10,
          rate: 8.5,
          stock: 100,
          unitsPerCase: 400,
          orderGroup: 'ORG SOAP',
        );
        final customOrg35 = customOrg10.copyWith(
          id: 'hot_dettol_35',
          name: 'DETTOL SOAP ORIGINAL 75G RS.35 CL180',
          packing: 'Rs.35',
          mrp: 35,
          rate: 29,
          unitsPerCase: 180,
        );
        final coldOther = customOrg10.copyWith(
          id: 'cold_dettol_other',
          name: 'DETTOL WIPES ORG 40S RS.149 CL24',
          packing: 'Rs.149',
          mrp: 149,
          rate: 120,
          unitsPerCase: 24,
          orderGroup: 'DETTOL OTHER',
        );
        await provider.addCustomProduct(coldOther);
        await provider.addCustomProduct(customOrg35);
        await provider.addCustomProduct(customOrg10);

        await provider.addSalesOrder(
          SalesOrderModel(
            id: 'ord_hot_dettol_1',
            orderNumber: 'ORD-HOT-1',
            firm: OrderCatalogService.manas,
            routeId: shop.routeId,
            routeName: shop.routeName,
            shopId: shop.id,
            shopName: shop.name,
            shopMobile: shop.mobileNumber,
            salesmanName: 'Test Salesman',
            orderDate: DateTime(2026, 12, 29),
            items: [
              OrderItem(
                productId: customOrg10.id,
                productName: customOrg10.name,
                company: customOrg10.company,
                category: customOrg10.category,
                packing: customOrg10.packing,
                rate: customOrg10.rate,
                gstPercent: customOrg10.gstPercent,
                quantity: 400,
                cases: 1,
                units: 0,
                unitsPerCase: customOrg10.unitsPerCase,
              ),
            ],
            totalAmount: customOrg10.rate * 400,
            totalQuantity: 400,
          ),
        );
      });

      await tester.pumpWidget(buildBookingApp());
      await tester.pumpAndSettle();

      final listScrollable = find.byWidgetPredicate(
        (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
      );
      final reckittHeader = find.byKey(
        const ValueKey('order_company_header_Reckitt'),
      );
      await tester.scrollUntilVisible(
        reckittHeader,
        140,
        scrollable: listScrollable.first,
      );
      await tester.tap(reckittHeader);
      await tester.pumpAndSettle();

      final orgCard = find.byKey(
        const ValueKey('order_compact_product_grp::manas sales::reckitt::ORG SOAP'),
      );
      final otherCard = find.byKey(
        const ValueKey('order_compact_product_grp::manas sales::reckitt::DETTOL OTHER'),
      );
      await tester.scrollUntilVisible(
        orgCard,
        100,
        scrollable: listScrollable.first,
      );
      expect(orgCard, findsOneWidget);
      if (otherCard.evaluate().isNotEmpty) {
        expect(
          tester.getTopLeft(orgCard).dy,
          lessThanOrEqualTo(tester.getTopLeft(otherCard).dy),
        );
      }

      // Open ORG SOAP -> Rs 10 row appears above Rs 35 row
      await tester.tap(orgCard);
      await tester.pumpAndSettle();
      final r10 = find.byKey(const ValueKey('modal_pack_item_hot_dettol_10'));
      final r35 = find.byKey(const ValueKey('modal_pack_item_hot_dettol_35'));
      expect(r10, findsOneWidget);
      expect(r35, findsOneWidget);
      expect(tester.getTopLeft(r10).dy, lessThan(tester.getTopLeft(r35).dy));
    },
  );

  test(
    'Reckitt groups keep exact hierarchy (Org -> Cool -> Skincare -> Lem Fresh soaps -> Hand Wash -> Antiseptic -> Kitchen Cleaner -> Harpic -> others) even with higher orders elsewhere',
    () {
      CatalogProduct item(String id, String name, String group, {double stock = 50}) =>
          CatalogProduct(
            id: id,
            name: name,
            category: 'Home & Hygiene',
            company: 'Reckitt',
            firm: OrderCatalogService.manas,
            mrp: 100,
            rate: 80,
            stock: stock,
            unitsPerCase: 24,
            orderGroup: group,
          );

      final skus = [
        item('durex_1', 'DUREX AIR CONDOM 3UNX27X6 Rs.99', 'DUREX 3PCS'),
        item('body_1', 'DETTOL BODYWASH SKIN CARE 250ML Rs.129', 'BODY WASH'),
        item(
          'hrp_jas',
          'HRP PWR JASMINE 1000ML FRAG Rs.249',
          'HARPIC JASMINE',
          stock: 0,
        ),
        item('hrp_red', 'HRP BCL FLORAL 500ML Rs.120', 'RED HARPIC FLORAL'),
        item('hrp_org', 'HRP PWR ORG 500ML Rs.110', 'HARPIC ORG'),
        item('kitchen', 'DETTOL KITCHEN LEMON GEL 500 ML RS.99', 'DETTOL OTHER'),
        item('anti', 'DETTOL ANTISEPTIC LIQUID 250ML Rs.167', 'ANTI LIQUID'),
        item('hw_foam', 'DETTOL IN FOAMING HWASH ORIGINAL 250ML RS.109', 'FOAMING HW ORG'),
        item('hw_skin', 'DETTOL LHW SKINCARE 200ML RS.79', 'SKINCARE HANDWASH'),
        item('hw_org', 'DETTOL LHW ORIGINAL 175ML Rs.50', 'DETTOL HANDWASH ORIGINAL'),
        item('soap_lem', 'DETTOL SOAP LIME FRESH 100GX4 Rs.156', 'LEM FRESH'),
        item('soap_skin', 'DETTOL SOAP SKIN CARE 100GM Rs.42', 'SKIN CARE SOAP'),
        item('soap_cool', 'DETTOL SOAP COOL 100GM Rs.40', 'COOL/NEEM/LEM SOAP'),
        item('soap_org', 'DETTOL SOAP ORIGINAL 100GM Rs.40', 'ORG SOAP'),
      ];

      // Even if DUREX or RED HARPIC had many prior orders, Reckitt's explicit
      // category order stays intact without touching any group's membership.
      final groups = OrderCatalogService.groupProductsForOrderBooking(
        skus,
        orderCountsByProductId: const {
          'durex_1': 50,
          'hrp_red': 25,
          'kitchen': 12,
          'anti': 8,
          'hw_skin': 6,
          'soap_org': 1,
        },
      );

      expect(groups.map((g) => g.title).toList(), [
        'ORG SOAP',
        'COOL/NEEM/LEM SOAP',
        'SKIN CARE SOAP',
        'LEM FRESH',
        'DETTOL HANDWASH ORIGINAL',
        'SKINCARE HANDWASH',
        'FOAMING HW ORG',
        'ANTI LIQUID',
        'DETTOL OTHER',
        'HARPIC ORG',
        'RED HARPIC FLORAL',
        'HARPIC JASMINE',
        'DUREX 3PCS',
        'BODY WASH',
      ]);
    },
  );

  testWidgets(
    'opening any other company automatically closes the previously open company',
    (tester) async {
      tester.view.physicalSize = const Size(1100, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(buildBookingApp());
      await tester.pumpAndSettle();

      final listScrollable = find.byWidgetPredicate(
        (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
      );

      final emamiGroups = OrderCatalogService.groupProductsForOrderBooking(
        OrderCatalogService.getProducts(company: 'Emami'),
      );
      final cadburyGroups = OrderCatalogService.groupProductsForOrderBooking(
        OrderCatalogService.getProducts(company: 'Cadbury'),
      );
      String csKeyFor(OrderProductGroup g) {
        final sku = g.primarySku;
        final v = sku.hasVariants
            ? ProductPackVariant.sortMrpWise(sku.variants).first.label
            : null;
        return 'order_cs_input_${OrderItem.cartKeyFor(sku.id, v)}';
      }

      final emamiCard = find.byKey(ValueKey(csKeyFor(emamiGroups.first)));
      final cadburyCard = find.byKey(ValueKey(csKeyFor(cadburyGroups.first)));

      // 1. Open Emami -> Emami cards appear
      final emamiHeader = find.byKey(
        const ValueKey('order_company_header_Emami'),
      );
      await tester.tap(emamiHeader);
      await tester.pumpAndSettle();
      expect(emamiCard, findsOneWidget);
      expect(cadburyCard, findsNothing);

      // 2. Scroll to Cadbury below Emami and tap Cadbury -> Emami closes automatically!
      final cadburyHeader = find.byKey(
        const ValueKey('order_company_header_Cadbury'),
      );
      await tester.scrollUntilVisible(
        cadburyHeader,
        150,
        scrollable: listScrollable.first,
      );
      await tester.ensureVisible(cadburyHeader);
      await tester.pumpAndSettle();
      await tester.tap(cadburyHeader);
      await tester.pumpAndSettle();

      expect(emamiCard, findsNothing);
      expect(cadburyHeader, findsOneWidget);
      expect(cadburyCard, findsOneWidget);

      // 3. Open Fena (above Cadbury) -> Cadbury closes automatically!
      final fenaHeader = find.byKey(
        const ValueKey('order_company_header_Fena'),
      );
      await tester.scrollUntilVisible(
        fenaHeader,
        -150,
        scrollable: listScrollable.first,
      );
      await tester.tap(fenaHeader);
      await tester.pumpAndSettle();

      final fenaGroups = OrderCatalogService.groupProductsForOrderBooking(
        OrderCatalogService.getProducts(company: 'Fena'),
      );
      final fenaCard = find.byKey(ValueKey(csKeyFor(fenaGroups.first)));
      expect(fenaCard, findsOneWidget);
      expect(cadburyCard, findsNothing);

      // 4. Tapping an already open company collapses it cleanly
      await tester.tap(fenaHeader);
      await tester.pumpAndSettle();
      expect(fenaCard, findsNothing);
    },
  );
}
