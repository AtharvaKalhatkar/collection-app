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
        // Modal shows All Packs in Group chips + modal_pack_dropdown for switching packs
        expect(
          find.textContaining('All Packs in Group ($expectedPackCount)'),
          findsOneWidget,
        );
        expect(find.byKey(const ValueKey('modal_pack_dropdown')), findsOneWidget);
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
        final secondSkuChip = find.byKey(
          ValueKey('modal_pack_chip_$secondPackValue'),
        );
        expect(secondSkuChip, findsOneWidget);
        await tester.ensureVisible(secondSkuChip);
        await tester.tap(secondSkuChip);
        await tester.pumpAndSettle();

        final utField = find.byKey(
          ValueKey('modal_ut_input_$secondPackCartKey'),
        );
        await tester.enterText(utField, '3');
        await tester.pumpAndSettle();

        final doneBtn = find.byKey(const ValueKey('order_detail_done'));
        await tester.ensureVisible(doneBtn);
        await tester.tap(doneBtn);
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

        // Search Fena (Purva) & add 1 unit
        final searchField = find.byKey(
          const ValueKey('order_catalog_search_input'),
        );
        await tester.enterText(searchField, 'Fena');
        await tester.pumpAndSettle();
        final fenaProduct = OrderCatalogService.getProducts(
          company: 'Fena',
          query: 'Fena',
        ).first;
        final fenaGroup = OrderCatalogService.groupProductsForOrderBooking([
          fenaProduct,
        ]).first;
        final fenaCard = find.byKey(
          ValueKey('order_compact_product_${fenaGroup.groupKey}'),
        );
        expect(fenaCard, findsOneWidget);
        await tester.tap(fenaCard);
        await tester.pumpAndSettle();
        final fenaVariant = fenaProduct.hasVariants
            ? ProductPackVariant.sortMrpWise(fenaProduct.variants).first
            : null;
        await tester.enterText(
          find.byKey(
            ValueKey(
              'modal_ut_input_${OrderItem.cartKeyFor(fenaProduct.id, fenaVariant?.label)}',
            ),
          ),
          '2',
        );
        await tester.pumpAndSettle();
        final doneFenaBtn = find.byKey(const ValueKey('order_detail_done'));
        await tester.ensureVisible(doneFenaBtn);
        await tester.tap(doneFenaBtn);
        await tester.pumpAndSettle();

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
        final activeCadburySku = cadburyGroups.first.primarySku;
        final activeVariant = activeCadburySku.hasVariants
            ? ProductPackVariant.sortMrpWise(activeCadburySku.variants).first
            : null;
        final cadburyUtKey =
            'modal_ut_input_${OrderItem.cartKeyFor(activeCadburySku.id, activeVariant?.label)}';
        final cadburyUtFinder = find.byKey(ValueKey(cadburyUtKey));
        await tester.ensureVisible(cadburyUtFinder);
        await tester.enterText(cadburyUtFinder, '1');
        await tester.pumpAndSettle();
        final doneCadburyBtn = find.byKey(const ValueKey('order_detail_done'));
        await tester.ensureVisible(doneCadburyBtn);
        await tester.tap(doneCadburyBtn);
        await tester.pumpAndSettle();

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
}
