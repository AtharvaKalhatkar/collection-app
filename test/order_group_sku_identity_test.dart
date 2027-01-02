import 'dart:convert';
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

const whiteId = 'purva_wipro_soaps_santoor_white_almond_soft_soap';
const flatId = 'test_white_40';
const pack = '₹130 • 100 g B4G1';
const whiteName = 'Santoor White Almond Soft Soap';
const whiteDisplayName = 'T SOAP WHITE 100G B4G1 RS130 CL30';
const flatName = 'T SOAP WHITE 42gx4 Rs40 CL90 New';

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
      id: 'test_outlet',
      name: 'Test Outlet',
      routeId: 'r1',
      routeName: 'Route',
      mobileNumber: '',
      address: '',
    );
    final base = OrderCatalogService.findProductById(whiteId)!;
    await provider.addCustomProduct(
      base.copyWith(
        name: whiteName,
        packing: pack,
        mrp: 150,
        rate: 116.8,
        stock: 238,
        unitsPerCase: 30,
        orderGroup: 'WHITE SOAP',
        variants: [
          const ProductPackVariant(
            label: pack,
            mrp: 150,
            rate: 116.8,
            gstPercent: 5,
            stock: 238,
            unitsPerCase: 30,
          ),
        ],
      ),
    );
    await provider.addCustomProduct(
      CatalogProduct(
        id: flatId,
        name: flatName,
        category: 'Personal Care',
        subcategory: 'Soaps',
        company: 'Wipro',
        firm: OrderCatalogService.purva,
        packing: '₹40 • 42gx4 New',
        mrp: 40,
        rate: 34.03,
        gstPercent: 5,
        unitsPerCase: 90,
        stock: 94,
        orderGroup: 'WHITE SOAP',
      ),
    );
  });
  tearDown(() {
    provider.dispose();
    auth.dispose();
    OrderCatalogService.setCustomProducts([]);
    OrderCatalogService.setHiddenProductIds([]);
  });

  test(
    'new single-pack order names survive JSON without old family default',
    () {
      final line = OrderItem(
        productId: whiteId,
        productName: whiteName,
        company: 'Wipro',
        category: 'Personal Care',
        subcategory: 'Soaps',
        packing: pack,
        variantLabel: pack,
        rate: 116.8,
        gstPercent: 5,
        quantity: 6,
        unit: 'Pcs',
        cases: 0,
        units: 6,
        unitsPerCase: 30,
      );
      expect(line.displayName, whiteDisplayName);
      expect(
        OrderItem.fromJson(jsonDecode(jsonEncode(line.toJson()))).displayName,
        whiteDisplayName,
      );
      expect(line.total, closeTo(735.84, 0.01));
    },
  );

  testWidgets(
    'grouped flat and single-variant soaps keep names, quantities and prices separate',
    (tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: provider),
            ChangeNotifierProvider.value(value: auth),
          ],
          child: MaterialApp(
            home: OutletOrderBookingScreen(
              shop: shop,
              selectedDate: DateTime(2026, 12, 24),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.search_rounded).first);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, 'WHITE SOAP');
      await tester.pumpAndSettle();
      await tester.tap(find.text(flatName));
      await tester.pumpAndSettle();

      Future<void> select(String currentId, String name) async {
        final backBtn = find.byKey(const ValueKey('modal_back_to_pack_list'));
        if (backBtn.evaluate().isNotEmpty) {
          await tester.ensureVisible(backBtn);
          await tester.tap(backBtn);
          await tester.pumpAndSettle();
        }
        expect(find.text(whiteDisplayName), findsWidgets);
        expect(find.text(flatName), findsWidgets);
        await tester.tap(find.text(name).last);
        await tester.pumpAndSettle();
      }

      await select(flatId, whiteDisplayName);
      final whiteKey = OrderItem.cartKeyFor(whiteId, pack);
      final whiteInput = find.byKey(ValueKey('modal_ut_input_$whiteKey'));
      await tester.ensureVisible(whiteInput);
      await tester.enterText(whiteInput, '6');
      await tester.pumpAndSettle();
      expect(find.text('Sale Rate 122.64'), findsOneWidget);
      await select(whiteId, flatName);
      final flatInput = find.byKey(const ValueKey('modal_ut_input_$flatId'));
      await tester.ensureVisible(flatInput);
      await tester.enterText(flatInput, '2');
      await tester.pumpAndSettle();
      expect(find.text('Sale Rate 35.73'), findsOneWidget);
      await select(flatId, whiteDisplayName);
      expect(tester.widget<TextField>(whiteInput).controller!.text, '6');
      await select(whiteId, flatName);
      expect(tester.widget<TextField>(flatInput).controller!.text, '2');
      await tester.ensureVisible(
        find.byKey(const ValueKey('order_detail_done')),
      );
      await tester.tap(find.byKey(const ValueKey('order_detail_done')));
      await tester.pumpAndSettle();
      if (find.byKey(const ValueKey('order_detail_done')).evaluate().isNotEmpty) {
        await tester.tap(find.byKey(const ValueKey('order_detail_done')));
        await tester.pumpAndSettle();
      }
      await tester.tap(find.byTooltip('Review & Submit Order'));
      await tester.pumpAndSettle();
      expect(find.text(whiteDisplayName), findsOneWidget);
      expect(find.text('T SOAP WHITE 42GX4 RS40 CL90 New'), findsOneWidget);
      expect(find.text('Sale Rate'), findsNWidgets(2));
      expect(tester.takeException(), isNull);
    },
  );
}
