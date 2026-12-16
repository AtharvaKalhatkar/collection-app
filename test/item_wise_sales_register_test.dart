import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:daily_collection_app/models/erp_billing_models.dart';
import 'package:daily_collection_app/models/route_model.dart';
import 'package:daily_collection_app/models/shop_model.dart';
import 'package:daily_collection_app/models/user_model.dart';
import 'package:daily_collection_app/providers/auth_provider.dart';
import 'package:daily_collection_app/providers/collection_provider.dart';
import 'package:daily_collection_app/screens/office_billing_hub_screen.dart';
import 'package:daily_collection_app/services/order_catalog_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<void> switchErpFirm(WidgetTester tester, String firm) async {
    await tester.tap(find.byKey(const ValueKey('erp_active_firm_dropdown')));
    await tester.pumpAndSettle();
    await tester.tap(find.text(firm).last);
    await tester.pumpAndSettle();
  }

  tearDown(() {
    OrderCatalogService.setCustomProducts(const []);
    OrderCatalogService.setReservedOrderStock(const []);
  });

  testWidgets('Billing login opens directly to Sales Register', (tester) async {
    final office = UserModel.getInitialUsers().firstWhere((u) => u.isOffice);
    SharedPreferences.setMockInitialValues({
      'app_sample_data_initialized_v1': true,
      'app_users_cache_v1': jsonEncode([office.toJson()]),
      'current_logged_in_user_id_v1': office.id,
    });

    final auth = AuthProvider();
    final provider = CollectionProvider();
    await auth.initialize();
    await provider.initialize();
    addTearDown(auth.dispose);
    addTearDown(provider.dispose);

    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: auth),
          ChangeNotifierProvider.value(value: provider),
        ],
        child: const MaterialApp(
          home: OfficeBillingHubScreen(isEmbedded: true),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('List of All Sales Vouchers'), findsOneWidget);
    expect(find.text('Order → Bill'), findsNothing);
  });

  testWidgets(
    'Item-wise Sales Register aggregates stock items per firm and drills down to vouchers',
    (tester) async {
      final office = UserModel.getInitialUsers().firstWhere((u) => u.isOffice);
      final route = RouteModel(id: 'r_iw', name: 'Route IW');
      final shop = ShopModel(
        id: 's_iw',
        name: 'Item Wise Store',
        address: 'Main Market',
        mobileNumber: '9888888888',
        routeId: route.id,
        routeName: route.name,
      );

      final manasBill1 = SalesBillModel(
        id: 'sb_iw_m1',
        billNumber: 'MS-2612-001',
        firm: OrderCatalogService.manas,
        routeId: route.id,
        routeName: route.name,
        shopId: shop.id,
        shopName: shop.name,
        shopMobile: shop.mobileNumber,
        billDate: DateTime.now(),
        subtotal: 2400,
        totalGst: 432,
        grandTotal: 2832,
        pendingBillId: 'pb_iw_m1',
        items: const [
          ErpBillLineItem(
            productId: 'manas_dabur_amla_hair_oil_180ml_rs_105_cl48',
            productName: 'AMLA HAIR OIL 180ML Rs.105 CL48',
            packing: '₹105',
            unit: 'Pcs',
            unitsPerCase: 48,
            cases: 1,
            units: 0,
            mrp: 105,
            rate: 50,
            gstPercent: 18,
          ),
        ],
      );

      final manasBill2 = SalesBillModel(
        id: 'sb_iw_m2',
        billNumber: 'MS-2612-002',
        firm: OrderCatalogService.manas,
        routeId: route.id,
        routeName: route.name,
        shopId: shop.id,
        shopName: shop.name,
        shopMobile: shop.mobileNumber,
        billDate: DateTime.now(),
        subtotal: 5400,
        totalGst: 972,
        grandTotal: 6372,
        pendingBillId: 'pb_iw_m2',
        items: const [
          ErpBillLineItem(
            productId: 'manas_dabur_amla_hair_oil_180ml_rs_105_cl48',
            productName: 'AMLA HAIR OIL 180ML Rs.105 CL48',
            packing: '₹105',
            unit: 'Pcs',
            unitsPerCase: 48,
            cases: 2,
            units: 12,
            mrp: 105,
            rate: 50,
            gstPercent: 18,
          ),
        ],
      );

      final purvaBill = SalesBillModel(
        id: 'sb_iw_p1',
        billNumber: 'PU-2612-001',
        firm: OrderCatalogService.purva,
        routeId: route.id,
        routeName: route.name,
        shopId: shop.id,
        shopName: shop.name,
        shopMobile: shop.mobileNumber,
        billDate: DateTime.now(),
        subtotal: 1440,
        totalGst: 72,
        grandTotal: 1512,
        pendingBillId: 'pb_iw_p1',
        items: const [
          ErpBillLineItem(
            productId: 'purva_fena_fena_detergent_powder',
            productName: 'Fena Detergent Powder',
            variantLabel: '₹10 • 1KG (24/CS)',
            packing: '₹10 • 1KG (24/CS)',
            unit: 'Pcs',
            unitsPerCase: 24,
            cases: 1,
            units: 0,
            mrp: 20,
            rate: 60,
            gstPercent: 5,
          ),
        ],
      );

      SharedPreferences.setMockInitialValues({
        'app_sample_data_initialized_v1': true,
        'app_users_cache_v1': jsonEncode([office.toJson()]),
        'current_logged_in_user_id_v1': office.id,
        'app_routes_v1': [jsonEncode(route.toJson())],
        'app_shops_v1': [jsonEncode(shop.toJson())],
        'app_sales_bills_v1': [
          jsonEncode(manasBill1.toJson()),
          jsonEncode(manasBill2.toJson()),
          jsonEncode(purvaBill.toJson()),
        ],
      });

      final auth = AuthProvider();
      final provider = CollectionProvider();
      await auth.initialize();
      await provider.initialize();
      addTearDown(provider.dispose);
      provider.setCurrentUser(office);
      await provider.adjustProductVariantStock(
        productId: 'manas_dabur_amla_hair_oil_180ml_rs_105_cl48',
        newStockUnits: 96, // 2 CS
      );

      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: auth),
            ChangeNotifierProvider.value(value: provider),
          ],
          child: const MaterialApp(home: OfficeBillingHubScreen()),
        ),
      );
      await tester.pumpAndSettle();
      await switchErpFirm(tester, OrderCatalogService.manas);

      await tester.tap(find.text('Item-wise Sales'));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('item_wise_sales_register')),
        findsOneWidget,
      );
      expect(find.text('Item-wise Sales Register'), findsOneWidget);
      expect(find.text('Cur Stock'), findsOneWidget);
      expect(find.text('2 CS'), findsOneWidget);
      expect(find.textContaining('1 Items • 2 Vch'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('item_wise_sale_row_0')));
      await tester.pumpAndSettle();

      expect(find.textContaining('VOUCHER BREAKUP'), findsOneWidget);
      expect(find.text('Cur Stock 2 CS'), findsOneWidget);
      expect(find.textContaining('MS-2612-001'), findsOneWidget);
      expect(find.textContaining('MS-2612-002'), findsOneWidget);
      expect(find.textContaining('2 Vouchers'), findsWidgets);

      await tester.tap(find.byIcon(Icons.close_rounded).last);
      await tester.pumpAndSettle();

      await switchErpFirm(tester, OrderCatalogService.purva);
      expect(find.textContaining('1 Items • 1 Vch'), findsOneWidget);
    },
  );
}
