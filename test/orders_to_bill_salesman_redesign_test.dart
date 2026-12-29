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
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<({AuthProvider auth, CollectionProvider provider})> setupErp(
    WidgetTester tester,
    List<SalesOrderModel> orders,
  ) async {
    SupabaseService.forceTestOffline = true;
    final office = UserModel.getInitialUsers().firstWhere((u) => u.isOffice);
    final route = RouteModel(id: 'r_salesman_flt', name: 'Kharabwadi Mahalunge');
    final shopA = ShopModel(
      id: 's_balaji',
      name: 'Shree Balaji Traders',
      address: 'Kharabwadi',
      mobileNumber: '9822001001',
      routeId: route.id,
      routeName: route.name,
    );
    final shopB = ShopModel(
      id: 's_ambika',
      name: 'Ambika Super Market',
      address: 'Chakan',
      mobileNumber: '9822001002',
      routeId: route.id,
      routeName: route.name,
    );

    SharedPreferences.setMockInitialValues({
      'app_sample_data_initialized_v1': true,
      'catalog_purva_stksum_v3': true,
      'catalog_purva_rate_sync_v5': true,
      'app_routes_v1': <String>[jsonEncode(route.toJson())],
      'app_shops_v1': <String>[
        jsonEncode(shopA.toJson()),
        jsonEncode(shopB.toJson()),
      ],
    });

    final auth = AuthProvider();
    await auth.initialize();
    await auth.login(office.phone, office.password);

    final provider = CollectionProvider(
      storage: StorageService(),
      supabase: SupabaseService.forTesting(),
    );
    addTearDown(provider.dispose);
    await provider.initialize();
    for (final o in orders) {
      await provider.addSalesOrder(o);
    }
    return (auth: auth, provider: provider);
  }

  SalesOrderModel makeOrder({
    required String id,
    required String orderNumber,
    required String shopId,
    required String shopName,
    required String salesmanName,
    required DateTime orderDate,
    double totalAmount = 1200,
    bool isNoOrder = false,
  }) {
    return SalesOrderModel(
      id: id,
      orderNumber: orderNumber,
      firm: OrderCatalogService.purva,
      routeId: 'r_salesman_flt',
      routeName: 'Kharabwadi Mahalunge',
      shopId: shopId,
      shopName: shopName,
      shopMobile: '9822001001',
      salesmanName: salesmanName,
      orderDate: orderDate,
      items: isNoOrder
          ? const []
          : [
              OrderItem(
                productId: 'p_fena_test',
                productName: 'Fena Soap Rs.10 CL60',
                company: 'Fena',
                category: 'Soaps',
                packing: 'Rs.10',
                rate: 600,
                quantity: 2,
                cases: 2,
                units: 0,
                unitsPerCase: 60,
              ),
            ],
      totalAmount: isNoOrder ? 0 : totalAmount,
      totalQuantity: isNoOrder ? 0 : 2,
      noOrderReason: isNoOrder ? 'Shop Closed' : null,
      status: isNoOrder ? 'No Order' : 'Booked',
    );
  }

  testWidgets(
    'Salesman dropdown lists today salesmen + All, filters list & bottom Load Sheet dock sits cleanly',
    (tester) async {
      final today = DateTime.now();
      final yesterday = today.subtract(const Duration(days: 1));
      final orders = [
        makeOrder(
          id: 'ord_t_1',
          orderNumber: 'ORD-261229-7712',
          shopId: 's_balaji',
          shopName: 'Shree Balaji Traders',
          salesmanName: 'GANESH',
          orderDate: today,
          totalAmount: 9485,
        ),
        makeOrder(
          id: 'ord_t_2',
          orderNumber: 'ORD-261229-7713',
          shopId: 's_ambika',
          shopName: 'Ambika Super Market',
          salesmanName: 'SACHIN',
          orderDate: today,
          totalAmount: 2400,
        ),
        makeOrder(
          id: 'ord_y_1',
          orderNumber: 'ORD-261228-0001',
          shopId: 's_ambika',
          shopName: 'Ambika Super Market',
          salesmanName: 'OLD SALESMAN',
          orderDate: yesterday,
          totalAmount: 500,
        ),
        makeOrder(
          id: 'ord_no_1',
          orderNumber: 'NO-ORD-01',
          shopId: 's_ambika',
          shopName: 'Ambika Super Market',
          salesmanName: 'NO ORDER MAN',
          orderDate: today,
          isNoOrder: true,
        ),
      ];

      final setup = await setupErp(tester, orders);

      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<AuthProvider>.value(value: setup.auth),
            ChangeNotifierProvider<CollectionProvider>.value(
              value: setup.provider,
            ),
          ],
          child: const MaterialApp(home: OfficeBillingHubScreen()),
        ),
      );
      await tester.pumpAndSettle();

      final salesmanDropdown = find.byKey(
        const ValueKey('order_to_bill_salesman_dropdown'),
      );
      expect(salesmanDropdown, findsOneWidget);
      expect(find.textContaining('ORD-261229-7712'), findsOneWidget);
      expect(find.textContaining('ORD-261229-7713'), findsOneWidget);
      expect(find.textContaining('ORD-261228-0001'), findsOneWidget);

      // Open Salesman dropdown: only All, GANESH, SACHIN appear (not OLD SALESMAN / NO ORDER MAN).
      await tester.tap(salesmanDropdown);
      await tester.pumpAndSettle();
      expect(find.text('All').last, findsOneWidget);
      expect(find.text('GANESH').last, findsOneWidget);
      expect(find.text('SACHIN').last, findsOneWidget);
      expect(find.text('OLD SALESMAN'), findsNothing);
      expect(find.text('NO ORDER MAN'), findsNothing);

      // Select GANESH -> shows only GANESH's order
      await tester.tap(find.text('GANESH').last);
      await tester.pumpAndSettle();
      expect(find.textContaining('ORD-261229-7712'), findsOneWidget);
      expect(find.textContaining('ORD-261229-7713'), findsNothing);
      expect(find.textContaining('ORD-261228-0001'), findsNothing);
      expect(find.text('1 Orders'), findsOneWidget);

      // Switch back to All -> shows all 3 booked orders
      await tester.tap(salesmanDropdown);
      await tester.pumpAndSettle();
      await tester.tap(find.text('All').last);
      await tester.pumpAndSettle();
      expect(find.text('3 Orders'), findsOneWidget);

      // Bottom dock keys are still present and below filters
      expect(
        find.byKey(const ValueKey('order_to_bill_load_sheet_btn')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('order_to_bill_stock_allocation_btn')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('order_to_bill_convert_selected_btn')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('order_to_bill_quick_bill_ord_t_1')),
        findsOneWidget,
      );

      // Search box narrows visible orders
      await tester.enterText(
        find.byKey(const ValueKey('order_to_bill_search_field')),
        '7713',
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('ORD-261229-7713'), findsOneWidget);
      expect(find.textContaining('ORD-261229-7712'), findsNothing);
    },
  );

  testWidgets(
    'Redesigned Orders to Bill fits narrow 360x800 mobile viewport without overflow',
    (tester) async {
      final today = DateTime.now();
      final setup = await setupErp(tester, [
        makeOrder(
          id: 'ord_mob_1',
          orderNumber: 'ORD-261229-8801',
          shopId: 's_balaji',
          shopName: 'Shree Balaji Traders',
          salesmanName: 'GANESH',
          orderDate: today,
          totalAmount: 9485,
        ),
      ]);

      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<AuthProvider>.value(value: setup.auth),
            ChangeNotifierProvider<CollectionProvider>.value(
              value: setup.provider,
            ),
          ],
          child: const MaterialApp(home: OfficeBillingHubScreen()),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('order_to_bill_salesman_dropdown')),
        findsOneWidget,
      );
      expect(find.text('Generate Load Sheet'), findsOneWidget);
      expect(find.textContaining('ORD-261229-8801'), findsOneWidget);
    },
  );
}
