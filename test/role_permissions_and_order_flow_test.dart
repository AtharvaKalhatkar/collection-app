import 'dart:convert';
import 'package:excel/excel.dart' as xl;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:daily_collection_app/main.dart';
import 'package:daily_collection_app/models/erp_billing_models.dart';
import 'package:daily_collection_app/models/order_model.dart';
import 'package:daily_collection_app/models/payment_mode.dart';
import 'package:daily_collection_app/models/pending_bill_model.dart';
import 'package:daily_collection_app/models/route_model.dart';
import 'package:daily_collection_app/models/shop_model.dart';
import 'package:daily_collection_app/models/user_model.dart';
import 'package:daily_collection_app/providers/auth_provider.dart';
import 'package:daily_collection_app/providers/collection_provider.dart';
import 'package:daily_collection_app/screens/admin_products_screen.dart';
import 'package:daily_collection_app/screens/all_orders_screen.dart';
import 'package:daily_collection_app/screens/driver_dashboard_screen.dart';
import 'package:daily_collection_app/screens/main_navigation_shell.dart';
import 'package:daily_collection_app/screens/office_billing_hub_screen.dart';
import 'package:daily_collection_app/screens/order_dashboard_screen.dart';
import 'package:daily_collection_app/screens/outlet_order_booking_screen.dart';
import 'package:daily_collection_app/screens/pending_bills_list_screen.dart';
import 'package:daily_collection_app/screens/routes_shops_screen.dart';
import 'package:daily_collection_app/services/location_tracking_service.dart';
import 'package:daily_collection_app/services/order_catalog_service.dart';
import 'package:daily_collection_app/services/storage_service.dart';
import 'package:daily_collection_app/services/supabase_service.dart';
import 'package:daily_collection_app/services/tally_integration_service.dart';
import 'package:daily_collection_app/utils/image_compress_helper.dart';
import 'package:daily_collection_app/utils/shop_proximity_helper.dart';
import 'package:daily_collection_app/widgets/add_product_dialog.dart';
import 'package:daily_collection_app/widgets/assign_routes_dialog.dart';
import 'package:daily_collection_app/widgets/fullscreen_image_viewer.dart';
import 'package:daily_collection_app/widgets/payment_qr_dialog.dart';
import 'package:daily_collection_app/widgets/split_payment_sheet.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Role Permissions Matrix (All 6 Staff Roles)', () {
    test('enforces exact Order, Assign Routes, and Tally permissions per role', () {
      final superAdmin = UserModel(
        id: '1',
        phone: '9921977636',
        name: 'Super Admin',
        role: UserRole.superAdmin,
        password: 'p',
      );
      final salesAndColl = UserModel(
        id: '2',
        phone: '8390768833',
        name: 'Atharva',
        role: UserRole.salesman,
        password: 'p',
      );
      final collectionOnly = UserModel(
        id: '3',
        phone: '9000000003',
        name: 'Collector 1',
        role: UserRole.collection,
        password: 'p',
      );
      final salesOrder = UserModel(
        id: '4',
        phone: 'order1',
        name: 'Order 1',
        role: UserRole.order,
        password: 'p',
      );
      final office = UserModel(
        id: '5',
        phone: '7620995547',
        name: 'Office Staff 1',
        role: UserRole.office,
        password: 'p',
      );
      final driver = UserModel(
        id: '6',
        phone: 'user1',
        name: 'Driver',
        role: UserRole.driver,
        password: 'p',
      );

      // Orders visible: Super Admin, Office, Sales & Coll (Akash/Atharva), Sales (order)
      // Orders hidden: Collection-only, Driver
      expect(superAdmin.canAccessOrders, isTrue);
      expect(salesAndColl.canAccessOrders, isTrue);
      expect(office.canAccessOrders, isTrue);
      expect(salesOrder.canAccessOrders, isTrue);
      expect(collectionOnly.canAccessOrders, isFalse);
      expect(driver.canAccessOrders, isFalse);

      final akash = UserModel(
        id: 'user_sales_akash',
        phone: '9309862465',
        name: 'Akash',
        role: UserRole.salesman,
        password: 'p',
      );

      // Assign Routes: Super Admin, Office/Billing, and the designated Akash account
      expect(superAdmin.canAssignRoutes, isTrue);
      expect(salesAndColl.canAssignRoutes, isFalse);
      expect(collectionOnly.canAssignRoutes, isFalse);
      expect(akash.canAssignRoutes, isTrue);
      expect(salesOrder.canAssignRoutes, isFalse);
      expect(office.canAssignRoutes, isTrue);
      expect(driver.canAssignRoutes, isFalse);

      // Tally Hub: ONLY Super Admin & Office
      expect(superAdmin.canAccessTally, isTrue);
      expect(office.canAccessTally, isTrue);
      expect(salesAndColl.canAccessTally, isFalse);
      expect(collectionOnly.canAccessTally, isFalse);
      expect(salesOrder.canAccessTally, isFalse);
      expect(driver.canAccessTally, isFalse);
    });

    test(
      'serializes and parses UserRole.collection and per-login routes cleanly',
      () {
        final collector = UserModel(
          id: 'user_col_1',
          phone: '9111122222',
          name: 'Ramesh',
          role: UserRole.collection,
          password: 'secret',
          assignedRouteIds: const ['r_chakan', 'r_khed'],
        );
        final restored = UserModel.fromJson(collector.toJson());
        expect(restored.role, UserRole.collection);
        expect(restored.isCollection, isTrue);
        expect(restored.canAccessOrders, isFalse);
        expect(restored.canAssignRoutes, isFalse);
        expect(restored.assignedRouteIds, const ['r_chakan', 'r_khed']);
      },
    );
  });

  group('4-Tab Navigation & Role Feature Gating Widgets', () {
    testWidgets(
      'Sales & Coll (Akash) shows 4 tabs, Book Orders, All Booked Orders, and Assign Routes',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        tester.view.physicalSize = const Size(430, 932);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(const DailyCollectionApp());
        await tester.pumpAndSettle();

        await tester.tap(find.text('Akash').first);
        await tester.pump();
        await tester.tap(find.text('Log In to Dashboard'));
        await tester.pumpAndSettle();

        expect(find.byType(NavigationDestination), findsNWidgets(4));
        expect(find.text('Book Orders'), findsOneWidget);
        expect(find.text('All Booked Orders'), findsOneWidget);
        expect(find.text('Assign Routes'), findsOneWidget);
        expect(find.text('Accounting Hub'), findsNothing);
      },
    );

    testWidgets(
      'Collection-only login hides route assignment and Order options',
      (tester) async {
        final colUser = UserModel(
          id: 'user_col_test',
          phone: '9888877777',
          name: 'Suresh',
          role: UserRole.collection,
          password: 'pass123',
        );
        SharedPreferences.setMockInitialValues({
          'app_users_cache_v1': jsonEncode([
            ...UserModel.getInitialUsers().map((u) => u.toJson()),
            colUser.toJson(),
          ]),
          'current_logged_in_user_id_v1': colUser.id,
        });

        tester.view.physicalSize = const Size(430, 932);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(const DailyCollectionApp());
        await tester.pumpAndSettle();

        expect(find.text('Suresh'), findsWidgets);
        expect(find.text('Assign Routes'), findsNothing);
        expect(find.text('No collection route assigned'), findsOneWidget);
        expect(find.textContaining('₹'), findsNothing);
        expect(find.text('Outlets with collection due'), findsNothing);
        expect(find.text('Book Orders'), findsNothing);
        expect(find.text('All Booked Orders'), findsNothing);
        expect(find.text('Accounting Hub'), findsNothing);

        await tester.tap(find.text('Outlets').last);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('collection_view_outlets_btn')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('collection_view_maps_btn')),
          findsOneWidget,
        );
        await tester.tap(find.byKey(const ValueKey('collection_view_maps_btn')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('collection_maps_tab_view')),
          findsOneWidget,
        );
        expect(
          find.text('No assigned-route outlets have pending collection.'),
          findsOneWidget,
        );

        tester.view.physicalSize = const Size(1200, 1000);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Profile').last);
        await tester.pumpAndSettle();
        expect(find.textContaining('Manage Employees'), findsNothing);
        expect(find.text('AI Bill Scanner (Cloud Key)'), findsNothing);
      },
    );

    testWidgets(
      'Office Staff login shows Orders, Accounting Hub and Assign Routes',
      (tester) async {
        final officeUser = UserModel.getInitialUsers().firstWhere(
          (u) => u.isOffice,
        );
        SharedPreferences.setMockInitialValues({
          'current_logged_in_user_id_v1': officeUser.id,
        });

        tester.view.physicalSize = const Size(430, 932);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(const DailyCollectionApp());
        await tester.pumpAndSettle();

        expect(find.text('Book Orders'), findsOneWidget);
        expect(find.text('All Booked Orders'), findsOneWidget);
        expect(find.text('Accounting Hub'), findsOneWidget);
        expect(find.text('Assign Routes'), findsOneWidget);
      },
    );
  });

  group('Assign Routes & Order Edit Integrity Tests', () {
    testWidgets(
      'AssignRoutesDialog switches between users cleanly and saves distinct routes',
      (tester) async {
        final r1 = RouteModel(id: 'r1', name: 'Chakan');
        final r2 = RouteModel(id: 'r2', name: 'Bhosari');
        final akash = UserModel(
          id: 'u_akash',
          phone: '9309862465',
          name: 'Akash',
          role: UserRole.salesman,
          password: 'pass123',
          assignedRouteIds: const ['r1'],
        );
        final atharva = UserModel(
          id: 'u_atharva',
          phone: '8390768833',
          name: 'Atharva',
          role: UserRole.salesman,
          password: 'pass123',
          assignedRouteIds: const ['r2'],
        );
        final admin = UserModel(
          id: 'u_admin',
          phone: '9921977636',
          name: 'Super Admin',
          role: UserRole.superAdmin,
          password: 'pass123',
        );

        SharedPreferences.setMockInitialValues({
          'app_sample_data_initialized_v1': true,
          'app_users_cache_v1': jsonEncode([
            admin.toJson(),
            akash.toJson(),
            atharva.toJson(),
          ]),
          'current_logged_in_user_id_v1': admin.id,
          'app_routes_v1': [jsonEncode(r1.toJson()), jsonEncode(r2.toJson())],
          'app_shops_v1': <String>[],
        });

        final auth = AuthProvider();
        final collection = CollectionProvider();
        await auth.initialize();
        await collection.initialize();

        tester.view.physicalSize = const Size(480, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: auth),
              ChangeNotifierProvider.value(value: collection),
            ],
            child: MaterialApp(
              home: Scaffold(body: AssignRoutesDialog(initialUser: akash)),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Switch selected staff dropdown to Atharva
        await tester.tap(find.byType(DropdownButtonFormField<String>));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Atharva (Sales & Collection)').last);
        await tester.pumpAndSettle();

        // Now assign Chakan (r1) also to Atharva and save
        await tester.tap(find.text('Chakan'));
        await tester.pump();
        await tester.tap(find.text('Save Routes'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));

        final savedAtharva = auth.users.firstWhere((u) => u.id == atharva.id);
        final savedAkash = auth.users.firstWhere((u) => u.id == akash.id);
        expect(savedAtharva.assignedRouteIds, containsAll(['r1', 'r2']));
        expect(savedAkash.assignedRouteIds, ['r1']);
      },
    );

    testWidgets(
      'Editing an existing Billed SalesOrderModel preserves status instead of resetting to Booked',
      (tester) async {
        final shop = ShopModel(
          id: 's1',
          name: 'Om Sai Super Market',
          routeId: 'r1',
          routeName: 'Chakan',
          mobileNumber: '9999999999',
          address: 'Main Road',
        );
        final billedOrder = SalesOrderModel(
          id: 'ord_existing_1',
          orderNumber: 'ORD-261125-1001',
          firm: 'Manas Sales',
          routeId: 'r1',
          routeName: 'Chakan',
          shopId: 's1',
          shopName: 'Om Sai Super Market',
          shopMobile: '9999999999',
          salesmanName: 'Akash',
          orderDate: DateTime(2026, 11, 25),
          items: [
            OrderItem(
              productId: 'p1',
              productName: 'Test Item',
              company: 'Test Co',
              category: 'Cat',
              packing: '100g',
              rate: 50,
              quantity: 24,
              cases: 1,
              units: 0,
              unitsPerCase: 24,
            ),
          ],
          totalAmount: 1200,
          totalQuantity: 24,
          status: 'Billed',
        );

        SharedPreferences.setMockInitialValues({
          'app_sample_data_initialized_v1': true,
          'app_sales_orders_v1': [jsonEncode(billedOrder.toJson())],
        });

        final auth = AuthProvider();
        final collection = CollectionProvider();
        await auth.initialize();
        await collection.initialize();

        tester.view.physicalSize = const Size(480, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: auth),
              ChangeNotifierProvider.value(value: collection),
            ],
            child: MaterialApp(
              home: OutletOrderBookingScreen(
                shop: shop,
                selectedDate: DateTime(2026, 11, 25),
                existingOrder: billedOrder,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Switch to Submit Order tab and submit edit
        await tester.tap(find.text('Submit Order'));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(ElevatedButton, 'Submit Order'));
        await tester.pump();
        await tester.pump(const Duration(seconds: 2));

        final saved = collection.salesOrders.firstWhere(
          (o) => o.id == 'ord_existing_1',
        );
        expect(saved.status, 'Billed');
        expect(saved.firm, 'Manas Sales');
      },
    );

    testWidgets(
      'Unassigned Driver sees 0 routes, 0 shops, 0 bills, and ZERO bottom nav count badges',
      (tester) async {
        final r1 = RouteModel(id: 'r_chakan', name: 'Chakan');
        final s1 = ShopModel(
          id: 's1',
          name: 'G R Mart',
          routeId: 'r_chakan',
          routeName: 'Chakan',
          mobileNumber: '9850070556',
          address: 'Main Road',
        );
        final b1 = PendingBillModel(
          id: 'b1',
          businessName: 'Purva Enterprises',
          shopId: 's1',
          shopName: 'G R Mart',
          routeId: 'r_chakan',
          routeName: 'Chakan',
          billNumber: 'INV-1',
          totalAmount: 1000,
          collectedAmount: 0,
          status: 'pending',
          invoiceDate: DateTime.now(),
          deliveryDate: DateTime.now(),
          createdAt: DateTime.now(),
        );
        final driver = UserModel(
          id: 'user_driver_user1',
          phone: 'user1',
          name: 'Driver',
          role: UserRole.driver,
          password: 'user123',
          assignedRouteIds: const [],
        );

        SharedPreferences.setMockInitialValues({
          'app_sample_data_initialized_v1': true,
          'app_users_cache_v1': jsonEncode([driver.toJson()]),
          'current_logged_in_user_id_v1': driver.id,
          'app_routes_v1': [jsonEncode(r1.toJson())],
          'app_shops_v1': [jsonEncode(s1.toJson())],
          'app_pending_bills_v1': [jsonEncode(b1.toJson())],
        });

        final auth = AuthProvider();
        final collection = CollectionProvider();
        await auth.initialize();
        await collection.initialize();
        collection.setCurrentUser(auth.currentUser);

        // Provider scoping: unassigned Driver must get 0 routes, 0 shops, 0 bills
        expect(collection.routes, isEmpty);
        expect(collection.shops, isEmpty);
        expect(collection.pendingBills, isEmpty);

        tester.view.physicalSize = const Size(430, 932);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: auth),
              ChangeNotifierProvider.value(value: collection),
            ],
            child: const MaterialApp(home: DriverDashboardScreen()),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('No Delivery Route Assigned Today'), findsOneWidget);
        final visibleBadges = find.byWidgetPredicate(
          (w) => w is Badge && w.isLabelVisible,
        );
        expect(visibleBadges, findsNothing);
      },
    );

    test(
      'deleteSalesOrder persists durable tombstones so stale caches cannot resurrect deleted orders',
      () async {
        final ord1 = SalesOrderModel(
          id: 'ord-1795324988775',
          orderNumber: 'ORD-261122-7802',
          firm: 'Purva Enterprises',
          routeId: 'r1',
          routeName: 'Kharabwadi',
          shopId: 's1',
          shopName: 'G R Mart',
          shopMobile: '9850070556',
          salesmanName: 'Akash',
          orderDate: DateTime(2026, 11, 22, 10, 52),
          items: [
            OrderItem(
              productId: 'p1',
              productName: 'Santoor handwash 150gm',
              company: 'Wipro',
              category: 'HC',
              packing: '150gm',
              rate: 27.5,
              quantity: 1,
              cases: 0,
              units: 1,
              unitsPerCase: 24,
              weightKg: 5.07,
            ),
          ],
          totalAmount: 27.5,
          totalQuantity: 1,
        );
        final ord2 = ord1.copyWith(
          id: 'ord-keep-2',
          orderNumber: 'ORD-2',
          shopName: 'Keep Store',
        );

        // Check accurate loose-unit weight math
        expect(ord1.totalWeightKg, closeTo(5.07 / 24, 0.01));

        SharedPreferences.setMockInitialValues({
          'app_sample_data_initialized_v1': true,
          'app_sales_orders_v1': [
            jsonEncode(ord1.toJson()),
            jsonEncode(ord2.toJson()),
          ],
        });

        final provider = CollectionProvider();
        await provider.initialize();
        expect(provider.salesOrders.length, 2);

        await provider.deleteSalesOrder(ord1.id);
        expect(provider.salesOrders.map((o) => o.id), ['ord-keep-2']);

        // Simulate stale local list still containing ord1 while cloud tombstone was stored
        final prefs = await SharedPreferences.getInstance();
        await prefs.setStringList('app_sales_orders_v1', [
          jsonEncode(ord1.toJson()),
          jsonEncode(ord2.toJson()),
        ]);

        final reloaded = CollectionProvider();
        await reloaded.initialize();
        expect(reloaded.salesOrders.map((o) => o.id), ['ord-keep-2']);
      },
    );

    testWidgets(
      'AllOrdersScreen supports All Dates toggle and Status filter chips',
      (tester) async {
        final today = DateTime.now();
        final oldOrder = SalesOrderModel(
          id: 'ord_old',
          orderNumber: 'ORD-OLD',
          firm: 'Purva Enterprises',
          routeId: 'r1',
          routeName: 'Chakan',
          shopId: 's1',
          shopName: 'G R Mart',
          shopMobile: '9999999999',
          salesmanName: 'Akash',
          orderDate: DateTime(2026, 11, 22, 10, 0),
          items: [
            OrderItem(
              productId: 'p1',
              productName: 'Item 1',
              company: 'Wipro',
              category: 'HC',
              packing: '150gm',
              rate: 50,
              quantity: 2,
              cases: 0,
              units: 2,
            ),
          ],
          totalAmount: 100,
          totalQuantity: 2,
          status: 'Booked',
        );
        final todayBilled = oldOrder.copyWith(
          id: 'ord_today',
          orderNumber: 'ORD-TODAY',
          shopName: 'Modern Mart',
          orderDate: today,
          status: 'Billed',
        );

        final admin = UserModel(
          id: 'u_admin',
          phone: '9921977636',
          name: 'Super Admin',
          role: UserRole.superAdmin,
          password: 'p',
        );
        final salesman = UserModel(
          id: 'u_akash',
          phone: '8888888888',
          name: 'Akash',
          role: UserRole.salesman,
          password: 'p',
        );

        SharedPreferences.setMockInitialValues({
          'app_sample_data_initialized_v1': true,
          'app_users_cache_v1': jsonEncode([admin.toJson(), salesman.toJson()]),
          'current_logged_in_user_id_v1': admin.id,
          'app_sales_orders_v1': [
            jsonEncode(oldOrder.toJson()),
            jsonEncode(todayBilled.toJson()),
          ],
        });

        final auth = AuthProvider();
        final collection = CollectionProvider();
        await auth.initialize();
        await collection.initialize();

        tester.view.physicalSize = const Size(430, 932);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: auth),
              ChangeNotifierProvider.value(value: collection),
            ],
            child: const MaterialApp(home: AllOrdersScreen()),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('All Staff'), findsNothing);
        expect(find.textContaining('Akash'), findsWidgets);

        // Initially today only: shows Modern Mart, not G R Mart
        expect(find.text('Modern Mart'), findsOneWidget);
        expect(find.text('G R Mart'), findsNothing);

        // Tap "All Dates": reveals both orders
        await tester.tap(find.text('All Dates'));
        await tester.pumpAndSettle();
        expect(find.text('Modern Mart'), findsOneWidget);
        expect(find.text('G R Mart'), findsOneWidget);

        // Filter by status chip 'Booked': keeps G R Mart only
        await tester.tap(find.widgetWithText(ChoiceChip, 'Booked'));
        await tester.pumpAndSettle();
        expect(find.text('G R Mart'), findsOneWidget);
        expect(find.text('Modern Mart'), findsNothing);
      },
    );

    testWidgets(
      'PaymentQrDialog displays respected account numbers under Purva, Manas CC A/c, and Manas Current A/c without QR 1/QR 2 tags',
      (tester) async {
        tester.view.physicalSize = const Size(500, 1000);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          const MaterialApp(home: Scaffold(body: PaymentQrDialog())),
        );
        await tester.pumpAndSettle();

        // Purva QR shows 115925080000004 & Union Bank of India Chakan
        expect(find.textContaining('115925080000004'), findsAtLeastNWidgets(1));
        expect(find.textContaining('UBIN0570575'), findsOneWidget);

        // Switch to Manas Sales -> CC A/c (5251719817)
        await tester.tap(find.text('MANAS SALES'));
        await tester.pumpAndSettle();
        expect(find.text('CC A/c • A/c: 5251719817'), findsOneWidget);
        expect(find.text('A/c No: 5251719817'), findsOneWidget);
        expect(find.textContaining('3881437263'), findsNothing);
        expect(find.textContaining('CBIN0284624'), findsOneWidget);

        // Switch to Manas Current A/c -> 3881437263
        await tester.tap(find.text('Current A/c'));
        await tester.pumpAndSettle();
        expect(find.text('Current A/c • A/c: 3881437263'), findsOneWidget);
        expect(find.text('A/c No: 3881437263'), findsOneWidget);
        expect(find.textContaining('5251719817'), findsNothing);
        expect(find.textContaining('CBIN0284624'), findsOneWidget);

        // Opening directly with Current hint jumps to Current A/c (3881437263)
        await tester.pumpWidget(
          const MaterialApp(
            home: Scaffold(
              body: PaymentQrDialog(
                initialFirm: 'Manas Sales',
                initialBankHint: 'Current Bank',
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Current A/c • A/c: 3881437263'), findsOneWidget);
        expect(find.text('A/c No: 3881437263'), findsOneWidget);
      },
    );

    testWidgets(
      'Overview dashboard places Pending Bills forward (left) of Collection',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        tester.view.physicalSize = const Size(800, 1400);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(const DailyCollectionApp());
        await tester.pumpAndSettle();

        await tester.tap(find.textContaining('Akash'));
        await tester.pump();
        await tester.tap(find.text('Log In to Dashboard'));
        await tester.pumpAndSettle();

        final pendingLeft = tester
            .getTopLeft(find.text('Pending Bills').first)
            .dx;
        final collectionLeft = tester
            .getTopLeft(find.text('Collection').first)
            .dx;
        expect(pendingLeft, lessThan(collectionLeft));
      },
    );

    testWidgets(
      'AddProductDialog uses Company/Category/Subcategory selectors, Packaging Unit, Units/Case, Photo without MRP/Rate/Weight',
      (tester) async {
        SharedPreferences.setMockInitialValues({
          'app_sample_data_initialized_v1': true,
        });
        OrderCatalogService.setCustomProducts([]);
        final collection = CollectionProvider();
        await collection.initialize();

        tester.view.physicalSize = const Size(600, 1200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          ChangeNotifierProvider.value(
            value: collection,
            child: const MaterialApp(home: Scaffold(body: AddProductDialog())),
          ),
        );
        await tester.pumpAndSettle();

        // No MRP, Sale Rate, Opening Balance, or Weight fields in catalog quick-entry mode
        expect(find.textContaining('MRP (₹)'), findsNothing);
        expect(find.textContaining('Sale Rate (₹)'), findsNothing);
        expect(find.textContaining('Opening Balance'), findsNothing);
        expect(find.textContaining('Weight (Kg/Case)'), findsNothing);

        // Stock Item selectors & manual Photo buttons exist (Gallery + URL, no Camera or AI Cutout)
        expect(find.text('Stock Item Creation'), findsOneWidget);
        expect(find.text('Under'), findsOneWidget);
        expect(find.text('Category'), findsOneWidget);
        expect(find.text('Subcategory'), findsOneWidget);
        expect(find.text('Units'), findsOneWidget);
        expect(find.text('Alternate units'), findsOneWidget);
        expect(find.text('Camera'), findsNothing);
        expect(find.text('AI Cutout (No BG)'), findsNothing);
        expect(find.text('AI Key'), findsNothing);
        expect(find.text('Gallery'), findsOneWidget);
        expect(find.text('URL'), findsOneWidget);

        // Enter non-catalog product name -> auto-generates graphic & saves cleanly without MRP/Rate
        await tester.enterText(
          find.byKey(const ValueKey('add_prod_name_field')),
          'Local Biscuit MRP 10',
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('add_prod_save_btn')));
        await tester.pumpAndSettle();

        final saved = collection.customProducts
            .where((p) => p.name == 'Local Biscuit MRP 10')
            .toList();
        expect(saved.length, 1);
        expect(saved.first.photoUrl, startsWith('auto:'));
        expect(saved.first.rate, 0.0);
        expect(saved.first.mrp, 0.0);
        expect(saved.first.weightKg, 0.0);
        expect(saved.first.unitsPerCase, 24);
      },
    );

    testWidgets(
      'Redesigned OrderDashboardScreen and OutletOrderBookingScreen support Outlet Info, direct CS/UT entry, and tabular Submit Order',
      (tester) async {
        final route = RouteModel(id: 'r_raj', name: 'Rajgurunagar-1');
        final shop = ShopModel(
          id: 'shop_shakti',
          name: 'Shiv Shakti Traders',
          address: 'Rajgurunagar',
          routeId: route.id,
          routeName: route.name,
          mobileNumber: '9822001122',
          ownerName: 'Mahesh',
        );
        const product = CatalogProduct(
          id: 'prod_nip',
          name: 'NIPMB-115GX4(11.04KG)Rs.30 -GREEN',
          category: 'HC',
          subcategory: 'NSB',
          company: 'Wipro',
          firm: 'Purva Enterprises',
          defaultUnit: 'Pcs',
          unitsPerCase: 24,
          rate: 0.0,
        );
        final salesman = UserModel(
          id: 'u_order',
          phone: '8888888888',
          name: 'Order Man',
          role: UserRole.order,
          password: 'p',
          assignedRouteIds: [route.id],
        );

        SharedPreferences.setMockInitialValues({
          'app_sample_data_initialized_v1': true,
          'app_users_cache_v1': jsonEncode([salesman.toJson()]),
          'current_logged_in_user_id_v1': salesman.id,
          'app_routes_v1': [jsonEncode(route.toJson())],
          'app_shops_v1': [jsonEncode(shop.toJson())],
          'app_custom_products_v1': [jsonEncode(product.toJson())],
        });

        final auth = AuthProvider();
        final collection = CollectionProvider();
        await auth.initialize();
        await collection.initialize();

        tester.view.physicalSize = const Size(412, 915);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: auth),
              ChangeNotifierProvider.value(value: collection),
            ],
            child: const MaterialApp(home: OrderDashboardScreen()),
          ),
        );
        await tester.pumpAndSettle();

        // Retailer dashboard renders header, Today strip, tabs, and Outlet card
        expect(find.text('RETAILER'), findsOneWidget);
        expect(find.text('Today'), findsOneWidget);
        expect(find.text('Pending (1)'), findsOneWidget);
        expect(find.text('SHIV SHAKTI TRADERS'), findsOneWidget);
        expect(find.textContaining('Last Visited:'), findsOneWidget);

        await tester.tap(find.byTooltip('Edit Store Information'));
        await tester.pumpAndSettle();
        expect(find.text('Edit Outlet'), findsOneWidget);
        expect(find.byTooltip('Delete Store'), findsNothing);
        await tester.tap(find.byTooltip('Back'));
        await tester.pumpAndSettle();

        // Tap Info (i) icon -> opens Outlet Info screen
        await tester.tap(find.byIcon(Icons.info_outline_rounded));
        await tester.pumpAndSettle();
        expect(find.text('Outlet Info'), findsOneWidget);
        expect(find.text('Navigate'), findsOneWidget);
        expect(find.text('Update GPS'), findsOneWidget);

        // Tap Book Order -> opens OutletOrderBookingScreen with Company filter (no Category/Subcategory) & direct CS/UT inputs
        await tester.tap(find.text('Book Order'));
        await tester.pumpAndSettle();
        expect(find.text('All Companies'), findsOneWidget);
        expect(find.text('Category'), findsNothing);
        expect(find.text('Subcategory'), findsNothing);
        expect(find.text('NIPMB-115GX4(11.04KG)Rs.30 -GREEN'), findsOneWidget);

        // Enter 2 in direct CS TextField inside the product list
        final csField = find
            .descendant(
              of: find.byType(ListView),
              matching: find.byType(TextField),
            )
            .first;
        await tester.enterText(csField, '2');
        await tester.pumpAndSettle();

        // Go to Submit Order via non-overlapping Cart/Review CTA in bottom bar
        expect(find.byType(FloatingActionButton), findsNothing);
        expect(
          find.descendant(
            of: find.byTooltip('Review & Submit Order'),
            matching: find.byIcon(Icons.shopping_cart_outlined),
          ),
          findsOneWidget,
        );
        await tester.tap(find.byTooltip('Review & Submit Order'));
        await tester.pumpAndSettle();

        // Tabular Submit Order summary shows Lines, Case/Bags, Unit, and TOTAL ORDER
        expect(find.text('Lines'), findsOneWidget);
        expect(find.text('Case/Bags'), findsOneWidget);
        expect(find.text('TOTAL ORDER:'), findsOneWidget);
        expect(find.text('2 CS, 0 UT'), findsOneWidget);

        // Go back to Order tab and open product detail sheet -> Delete is NOT shown during order booking
        await tester.tap(find.text('Order').first);
        await tester.pumpAndSettle();
        await tester.tap(find.text('NIPMB-115GX4(11.04KG)Rs.30 -GREEN'));
        await tester.pumpAndSettle();
        expect(find.text('Delete'), findsNothing);
        expect(find.text('Done'), findsOneWidget);
      },
    );

    testWidgets(
      'Double-tapping Save Product and adding matching SKU do not create duplicate custom products',
      (tester) async {
        SharedPreferences.setMockInitialValues({
          'app_sample_data_initialized_v1': true,
        });
        OrderCatalogService.setCustomProducts([]);
        final collection = CollectionProvider();
        await collection.initialize();

        tester.view.physicalSize = const Size(600, 1200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          ChangeNotifierProvider.value(
            value: collection,
            child: const MaterialApp(home: Scaffold(body: AddProductDialog())),
          ),
        );
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const ValueKey('add_prod_name_field')),
          'Santoor Soap 100g',
        );
        // Rapid multi-tap Accept before frame settles
        await tester.tap(find.byKey(const ValueKey('add_prod_save_btn')));
        await tester.tap(
          find.byKey(const ValueKey('add_prod_save_btn')),
          warnIfMissed: false,
        );
        await tester.pumpAndSettle();

        final firstMatches = collection.customProducts
            .where((p) => p.name == 'Santoor Soap 100g')
            .toList();
        expect(firstMatches.length, 1);
        final firstSaved = firstMatches.first;

        // Re-adding an identical SKU with a different ID replaces instead of duplicating
        await collection.addCustomProduct(
          CatalogProduct(
            id: 'cust-duplicate-test',
            name: '  santoor soap 100g ',
            category: firstSaved.category.toLowerCase(),
            subcategory: firstSaved.subcategory.toLowerCase(),
            company: ' ${firstSaved.company.toLowerCase()} ',
            firm: firstSaved.firm,
            defaultUnit: firstSaved.defaultUnit,
            unitsPerCase: firstSaved.unitsPerCase,
            rate: 0.0,
          ),
        );
        expect(
          collection.customProducts
              .where((p) => p.name.toLowerCase().contains('santoor soap 100g'))
              .length,
          1,
        );
      },
    );

    test(
      'Tally Stock XML & Excel import updates existing SKU stock and optionally adds unmatched SKUs',
      () async {
        const existing = CatalogProduct(
          id: 'cust-santoor',
          name: 'Santoor Soap 100g',
          category: 'HC',
          subcategory: 'General',
          company: 'Wipro',
          firm: 'Purva Enterprises',
          defaultUnit: 'Pcs',
          unitsPerCase: 24,
          rate: 0.0,
          stock: 10.0,
          scheme: '5% Off',
        );
        SharedPreferences.setMockInitialValues({
          'app_sample_data_initialized_v1': true,
          'app_custom_products_v1': [jsonEncode(existing.toJson())],
        });
        final collection = CollectionProvider();
        await collection.initialize();

        const tallyXml = '''
<ENVELOPE>
  <BODY>
    <DATA>
      <TALLYMESSAGE>
        <STOCKITEM NAME="Santoor Soap 100g">
          <BASEUNITS>Pcs</BASEUNITS>
          <CLOSINGBALANCE>144.00 Pcs</CLOSINGBALANCE>
          <PARENT>Wipro</PARENT>
        </STOCKITEM>
        <STOCKITEM NAME="Fena Powder 1kg">
          <BASEUNITS>Pcs</BASEUNITS>
          <CLOSINGBALANCE>60 Pcs</CLOSINGBALANCE>
          <PARENT>Fena</PARENT>
        </STOCKITEM>
      </TALLYMESSAGE>
    </DATA>
  </BODY>
</ENVELOPE>''';

        final xmlRes = TallyIntegrationService.parseStockSummaryFromTallyXml(
          xmlContent: tallyXml,
          defaultFirm: 'Purva Enterprises',
        );
        expect(xmlRes.success, isTrue);
        expect(xmlRes.items.length, 2);
        expect(xmlRes.items.first.closingQty, 144.0);

        final applyRes = await collection.importTallyStock(
          xmlRes.items,
          defaultFirm: 'Purva Enterprises',
          createUnmatched: true,
        );
        expect(applyRes.updatedCount, 1);
        expect(applyRes.addedCount, 1);

        final updatedSantoor = collection.customProducts.firstWhere(
          (p) => p.id == 'cust-santoor',
        );
        expect(updatedSantoor.stock, 144.0);
        expect(updatedSantoor.scheme, '5% Off');

        // Excel parsing overrides Fena Powder closing qty & sets scheme
        final wb = xl.Excel.createExcel();
        final sheet = wb['Sheet1'];
        sheet.appendRow([
          xl.TextCellValue('Particulars'),
          xl.TextCellValue('Closing Stock'),
          xl.TextCellValue('Unit'),
          xl.TextCellValue('Scheme'),
        ]);
        sheet.appendRow([
          xl.TextCellValue('Fena Powder 1kg'),
          xl.IntCellValue(96),
          xl.TextCellValue('Pcs'),
          xl.TextCellValue('10+1 Free'),
        ]);
        final excelBytes = wb.save()!;
        final xlRes = TallyIntegrationService.parseStockSummaryFromExcel(
          bytes: excelBytes,
          defaultFirm: 'Purva Enterprises',
        );
        expect(xlRes.success, isTrue);
        expect(xlRes.items.first.closingQty, 96.0);
        expect(xlRes.items.first.scheme, '10+1 Free');

        await collection.importTallyStock(
          xlRes.items,
          defaultFirm: 'Purva Enterprises',
        );
        final fena = collection.customProducts.firstWhere(
          (p) => p.name == 'Fena Powder 1kg',
        );
        expect(fena.stock, 96.0);
        expect(fena.scheme, '10+1 Free');
      },
    );

    testWidgets(
      'Super Admin Products, Stock & Schemes screen manages schemes, edits, deletes, and blocks non-admin',
      (tester) async {
        final admin = UserModel(
          id: 'u_admin',
          phone: '9921977636',
          name: 'Super Admin',
          role: UserRole.superAdmin,
          password: 'p',
        );
        final office = UserModel(
          id: 'u_off',
          phone: '9922001122',
          name: 'Office Staff',
          role: UserRole.office,
          password: 'p',
        );
        const prod = CatalogProduct(
          id: 'prod-1',
          name: 'Santoor White 100g',
          category: 'HC',
          subcategory: 'General',
          company: 'Wipro',
          firm: 'Purva Enterprises',
          defaultUnit: 'Pcs',
          unitsPerCase: 24,
          rate: 0.0,
          stock: 80.0,
          scheme: '',
        );

        SharedPreferences.setMockInitialValues({
          'app_sample_data_initialized_v1': true,
          'app_users_cache_v1': jsonEncode([office.toJson(), admin.toJson()]),
          'current_logged_in_user_id_v1': office.id,
          'app_custom_products_v1': [jsonEncode(prod.toJson())],
        });

        final auth = AuthProvider();
        final collection = CollectionProvider();
        await auth.initialize();
        await collection.initialize();

        tester.view.physicalSize = const Size(480, 960);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        // Non-Super Admin is blocked from AdminProductsScreen
        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: auth),
              ChangeNotifierProvider.value(value: collection),
            ],
            child: const MaterialApp(home: AdminProductsScreen()),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Super Admin Access Only'), findsOneWidget);

        // Switch to Super Admin login
        await auth.login('9921977636', 'p');
        await tester.pumpAndSettle();

        expect(find.text('Products, Stock & Schemes'), findsOneWidget);
        expect(find.text('Santoor White 100g'), findsOneWidget);
        expect(find.text('Stock: 80 Pcs'), findsOneWidget);

        // Quick-change scheme via preset chip
        await tester.tap(find.text('Add Scheme'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('10+1 Free'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Save Scheme'));
        await tester.pumpAndSettle();
        expect(collection.customProducts.first.scheme, '10+1 Free');
        expect(find.text('Scheme: 10+1 Free'), findsOneWidget);

        // Edit product via Edit button -> opens Tally Stock Item Alteration
        await tester.tap(find.text('Edit'));
        await tester.pumpAndSettle();
        expect(find.text('Stock Item Alteration (Secondary)'), findsOneWidget);
        await tester.enterText(
          find.byKey(const ValueKey('add_prod_name_field')),
          'Santoor White 100g Updated',
        );
        await tester.ensureVisible(
          find.byKey(const ValueKey('add_prod_save_btn')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('add_prod_save_btn')));
        await tester.pumpAndSettle();
        expect(
          collection.customProducts.first.name,
          'Santoor White 100g Updated',
        );
        expect(find.text('Santoor White 100g Updated'), findsOneWidget);

        // Delete product via Delete icon
        await tester.tap(find.byTooltip('Delete Product'));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(ElevatedButton, 'Delete'));
        await tester.pumpAndSettle();
        expect(collection.customProducts, isEmpty);
      },
    );

    testWidgets(
      'Order login hides Assign Routes and All Booked Orders and exposes smooth Route Map zoom controls',
      (tester) async {
        final route = RouteModel(id: 'r_chakan', name: 'Chakan');
        final shop = ShopModel(
          id: 's_omkar',
          name: 'Omkar Provision',
          address: 'Chakan MIDC',
          mobileNumber: '9822001122',
          routeId: route.id,
          routeName: route.name,
          latitude: 18.7565,
          longitude: 73.8555,
        );
        final orderUser = UserModel(
          id: 'u_order_2',
          phone: 'order2',
          name: 'order2',
          role: UserRole.order,
          password: 'p',
          assignedRouteIds: [route.id],
        );

        SharedPreferences.setMockInitialValues({
          'app_sample_data_initialized_v1': true,
          'app_users_cache_v1': jsonEncode([orderUser.toJson()]),
          'current_logged_in_user_id_v1': orderUser.id,
          'app_routes_v1': [jsonEncode(route.toJson())],
          'app_shops_v1': [jsonEncode(shop.toJson())],
        });

        final auth = AuthProvider();
        final collection = CollectionProvider();
        await auth.initialize();
        await collection.initialize();

        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: auth),
              ChangeNotifierProvider.value(value: collection),
            ],
            child: const MaterialApp(home: OrderDashboardScreen()),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('RETAILER'), findsOneWidget);
        expect(find.byTooltip('Assign Routes'), findsNothing);
        expect(find.byTooltip('All Booked Orders'), findsNothing);
        expect(find.byTooltip('More Options'), findsNothing);
        expect(find.text('Assign Routes'), findsNothing);
        expect(find.text('All Booked Orders'), findsNothing);
        expect(find.byTooltip('Sign Out'), findsOneWidget);

        // Open Transactions tab -> All Booked Orders Master is hidden for Order login
        await tester.tap(find.textContaining('Transactions'));
        await tester.pumpAndSettle();
        expect(
          find.text('All Booked Orders Master (Staff & Tally)'),
          findsNothing,
        );

        // Open Route Map tab -> smooth Zoom In / Zoom Out buttons and Google Map/Sat pill are present (no Apple Map)
        await tester.tap(find.text('Route Map'));
        await tester.pump(const Duration(milliseconds: 250));
        expect(find.byTooltip('Zoom In'), findsOneWidget);
        expect(find.byTooltip('Zoom Out'), findsOneWidget);
        expect(find.text('Map'), findsOneWidget);
        expect(find.text('Sat'), findsOneWidget);
        expect(find.text('Apple'), findsNothing);
      },
    );

    testWidgets(
      'Order booking hides category/1CS subtitle, displays Margin badge, converts 24 Pcs to 1 CS, and Super Admin edits Margin',
      (tester) async {
        final route = RouteModel(id: 'r_chakan', name: 'Chakan');
        final shop = ShopModel(
          id: 's_omkar',
          name: 'Omkar Provision',
          address: 'Chakan MIDC',
          mobileNumber: '9822001122',
          routeId: route.id,
          routeName: route.name,
        );
        const product = CatalogProduct(
          id: 'prod_santoor',
          name: 'Santoor White Soap',
          category: 'HC',
          subcategory: 'General',
          company: 'Wipro',
          firm: 'Purva Enterprises',
          defaultUnit: 'Pcs',
          unitsPerCase: 24,
          rate: 0.0,
          scheme: '12+1 Free',
          margin: '14%',
        );
        final admin = UserModel(
          id: 'u_admin',
          phone: '9921977636',
          name: 'Super Admin',
          role: UserRole.superAdmin,
          password: 'p',
        );

        SharedPreferences.setMockInitialValues({
          'app_sample_data_initialized_v1': true,
          'app_users_cache_v1': jsonEncode([admin.toJson()]),
          'current_logged_in_user_id_v1': admin.id,
          'app_routes_v1': [jsonEncode(route.toJson())],
          'app_shops_v1': [jsonEncode(shop.toJson())],
          'app_custom_products_v1': [jsonEncode(product.toJson())],
        });

        final auth = AuthProvider();
        final collection = CollectionProvider();
        await auth.initialize();
        await collection.initialize();

        tester.view.physicalSize = const Size(412, 915);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        // 1. AdminProductsScreen allows changing Margin
        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: auth),
              ChangeNotifierProvider.value(value: collection),
            ],
            child: const MaterialApp(home: AdminProductsScreen()),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Margin: 14%'), findsOneWidget);
        await tester.tap(find.text('Margin: 14%'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('18%'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Save Margin'));
        await tester.pumpAndSettle();
        expect(collection.customProducts.first.margin, '18%');

        // 2. OutletOrderBookingScreen hides "HC (General) • 1 CS = 24 Pcs", hides Margin, shows Scheme badge, and converts 24 UT -> 1 CS
        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: auth),
              ChangeNotifierProvider.value(value: collection),
            ],
            child: MaterialApp(
              home: OutletOrderBookingScreen(
                shop: shop,
                selectedDate: DateTime.now(),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.textContaining('HC (General)'), findsNothing);
        expect(find.textContaining('1 CS = 24 Pcs'), findsNothing);
        expect(find.textContaining('Margin:'), findsNothing);
        expect(find.text('Scheme: 12+1 Free'), findsOneWidget);

        // Enter 24 in the UT box (2nd TextField inside product list) -> automatically converts to 1 CS, 0 UT!
        final utField = find
            .descendant(
              of: find.byType(ListView),
              matching: find.byType(TextField),
            )
            .at(1);
        await tester.enterText(utField, '24');
        await tester.pumpAndSettle();

        await tester.tap(find.byTooltip('Review & Submit Order'));
        await tester.pumpAndSettle();
        expect(find.text('1 CS, 0 UT'), findsOneWidget);
      },
    );

    testWidgets(
      'Unassigned Order login shows empty routes and assigned routes auto-expire at 10:00 PM',
      (tester) async {
        final route = RouteModel(id: 'r_chakan', name: 'Chakan');
        final shop = ShopModel(
          id: 's_omkar',
          name: 'Omkar Provision',
          address: 'Chakan MIDC',
          mobileNumber: '9822001122',
          routeId: route.id,
          routeName: route.name,
        );
        final todayDay = DateTime(2026, 11, 29, 10, 0);
        final assignedOrderUser = UserModel(
          id: 'u_order_exp',
          phone: 'order1',
          name: 'Order 1',
          role: UserRole.order,
          password: 'p',
          assignedRouteIds: [route.id],
          routeExpiresAt: UserModel.computeNext10PmExpiry(todayDay),
        );

        SharedPreferences.setMockInitialValues({
          'app_sample_data_initialized_v1': true,
          'app_users_cache_v1': jsonEncode([assignedOrderUser.toJson()]),
          'current_logged_in_user_id_v1': assignedOrderUser.id,
          'app_routes_v1': [jsonEncode(route.toJson())],
          'app_shops_v1': [jsonEncode(shop.toJson())],
        });

        final auth = AuthProvider();
        final collection = CollectionProvider();
        await auth.initialize();
        await collection.initialize();
        collection.setCurrentUser(auth.currentUser);

        // Before 10:00 PM: user has the assigned route & shop
        expect(
          assignedOrderUser.isRoutesExpiredAt(DateTime(2026, 11, 29, 21, 59)),
          isFalse,
        );
        expect(
          assignedOrderUser.isRoutesExpiredAt(DateTime(2026, 11, 29, 22, 0)),
          isTrue,
        );

        // Simulate 10:00 PM auto-deassignment
        await auth.expireDueRoutesIfNeeded(
          now: DateTime(2026, 11, 29, 22, 0, 1),
        );
        collection.setCurrentUser(auth.currentUser);
        expect(auth.currentUser?.assignedRouteIds, isEmpty);
        expect(collection.routes, isEmpty);
        expect(collection.shops, isEmpty);

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: auth),
              ChangeNotifierProvider.value(value: collection),
            ],
            child: const MaterialApp(home: OrderDashboardScreen()),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('NO ROUTE ASSIGNED'), findsOneWidget);
        expect(find.text('No Route Assigned Today'), findsOneWidget);
        expect(find.text('OMKAR PROVISION'), findsNothing);
      },
    );

    testWidgets(
      '700+ products offload photos to cloud URLs, strip redundant base64, persist safely, and migrate cleanly from Admin',
      (tester) async {
        // Generate a real 1200x1200 PNG (>45 KB or multi-pixel image) to test compression & upload
        final largeImg = img.Image(width: 1200, height: 1200);
        for (int y = 0; y < 1200; y += 20) {
          img.drawLine(
            largeImg,
            x1: 0,
            y1: y,
            x2: 1199,
            y2: y,
            color: img.ColorRgb8(y % 255, 120, 200),
          );
        }
        final largePng = Uint8List.fromList(img.encodePng(largeImg));
        final compressedJpg = ImageCompressHelper.compressProductPhotoBytes(
          largePng,
        );
        expect(compressedJpg.lengthInBytes, lessThan(80000));

        final admin = UserModel(
          id: 'u_admin',
          phone: '9921977636',
          name: 'Super Admin',
          role: UserRole.superAdmin,
          password: 'p',
        );
        final legacyInlineProd = CatalogProduct(
          id: 'prod_legacy_inline',
          name: 'Legacy Inline Oil 1L',
          category: 'FC',
          subcategory: 'Oil',
          company: 'Wipro',
          firm: 'Purva Enterprises',
          rate: 0.0,
          photoBase64: base64Encode(largePng),
          stock: 25,
          scheme: '10+1 Free',
          margin: '8%',
        );

        SharedPreferences.setMockInitialValues({
          'app_sample_data_initialized_v1': true,
          'app_users_cache_v1': jsonEncode([admin.toJson()]),
          'current_logged_in_user_id_v1': admin.id,
          'app_custom_products_v1': [jsonEncode(legacyInlineProd.toJson())],
        });

        final supa = SupabaseService();
        supa.testBucketReady = true;
        final uploadedIds = <String>[];
        final deletedIds = <String>[];
        supa.testPhotoUploader = (id, bytes) async {
          uploadedIds.add(id);
          expect(bytes.lengthInBytes, lessThan(80000));
          return 'https://ytetqikoinacavzsxgop.supabase.co/storage/v1/object/public/product-images/products/$id.jpg';
        };
        supa.testPhotoDeleter = (id) => deletedIds.add(id);
        addTearDown(() {
          supa.testBucketReady = null;
          supa.testPhotoUploader = null;
          supa.testPhotoDeleter = null;
        });

        final auth = AuthProvider();
        final collection = CollectionProvider();
        await auth.initialize();
        await collection.initialize();
        collection.setCurrentUser(auth.currentUser);

        // Adding a product with photoBase64 automatically uploads to cloud URL and clears inline base64
        await collection.addCustomProduct(
          CatalogProduct(
            id: 'prod_new_cloud',
            name: 'Santoor Fresh 100g',
            category: 'PC',
            subcategory: 'Soap',
            company: 'Wipro',
            firm: 'Purva Enterprises',
            rate: 0.0,
            photoBase64: base64Encode(largePng),
          ),
        );
        expect(uploadedIds, contains('prod_new_cloud'));
        final added = collection.customProducts.firstWhere(
          (p) => p.id == 'prod_new_cloud',
        );
        expect(
          added.photoUrl,
          contains('/product-images/products/prod_new_cloud.jpg'),
        );
        expect(added.photoBase64, isNull);

        // AdminProductsScreen shows Cloud Photo Storage strip & migrates inline photos to cloud
        tester.view.physicalSize = const Size(400, 820);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: auth),
              ChangeNotifierProvider.value(value: collection),
            ],
            child: const MaterialApp(home: AdminProductsScreen()),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.textContaining('1 Cloud'), findsOneWidget);
        expect(find.textContaining('1 Inline'), findsOneWidget);

        await tester.tap(find.text('Move to Cloud'));
        await tester.pumpAndSettle();
        expect(find.text('700+ Product Photo Cloud Storage'), findsOneWidget);

        await tester.tap(find.text('Move 1 Photo(s) to Cloud'));
        await tester.pumpAndSettle();
        expect(
          find.textContaining('Moved 1 photo(s) to Cloud Storage!'),
          findsOneWidget,
        );

        final migrated = collection.customProducts.firstWhere(
          (p) => p.id == 'prod_legacy_inline',
        );
        expect(
          migrated.photoUrl,
          contains('/product-images/products/prod_legacy_inline.jpg'),
        );
        expect(migrated.photoBase64, isNull);

        // StorageService safely saves & reloads 750+ lightweight cloud-linked products
        final bulk750 = List.generate(
          750,
          (i) => CatalogProduct(
            id: 'sku_$i',
            name: 'Distributor SKU #$i',
            category: 'HC',
            subcategory: 'General',
            company: 'Wipro',
            firm: 'Purva Enterprises',
            rate: 0.0,
            photoUrl:
                'https://ytetqikoinacavzsxgop.supabase.co/storage/v1/object/public/product-images/products/sku_$i.jpg',
            stock: (i % 50).toDouble(),
            scheme: i % 3 == 0 ? '10+1 Free' : '',
            margin: '12%',
          ),
        );
        final storage = StorageService();
        await storage.saveCustomProducts(bulk750);
        final reloaded = await storage.loadCustomProducts();
        expect(reloaded.length, 750);
        expect(reloaded.last.photoUrl, contains('sku_749.jpg'));
        expect(reloaded.last.margin, '12%');
      },
    );

    testWidgets(
      'OutletOrderBookingScreen books distinct flat Dabur Amla Tally packs into the cart with correct CS math',
      (tester) async {
        final route = RouteModel(id: 'r_chakan', name: 'Chakan');
        final shop = ShopModel(
          id: 's_omkar',
          name: 'Omkar Provision',
          address: 'Chakan MIDC',
          mobileNumber: '9822001122',
          routeId: route.id,
          routeName: route.name,
        );
        final admin = UserModel(
          id: 'u_admin',
          phone: '9921977636',
          name: 'Super Admin',
          role: UserRole.superAdmin,
          password: 'p',
        );

        SharedPreferences.setMockInitialValues({
          'app_sample_data_initialized_v1': true,
          'app_users_cache_v1': jsonEncode([admin.toJson()]),
          'current_logged_in_user_id_v1': admin.id,
          'app_routes_v1': [jsonEncode(route.toJson())],
          'app_shops_v1': [jsonEncode(shop.toJson())],
        });

        final auth = AuthProvider();
        final collection = CollectionProvider();
        await auth.initialize();
        await collection.initialize();

        tester.view.physicalSize = const Size(412, 915);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: auth),
              ChangeNotifierProvider.value(value: collection),
            ],
            child: MaterialApp(
              home: OutletOrderBookingScreen(
                shop: shop,
                selectedDate: DateTime(2026, 11, 29),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Switch firm to Manas -> Company Dabur (no Category/Subcategory dropdowns)
        await tester.tap(find.text('Manas'));
        await tester.pumpAndSettle();

        expect(find.text('All Category'), findsNothing);
        expect(find.text('All Subcategory'), findsNothing);

        await tester.tap(find.text('All Companies'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Dabur').last);
        await tester.pumpAndSettle();

        // Narrow the list to the Amla packs with the in-screen search.
        await tester.tap(find.byIcon(Icons.search_rounded).first);
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField).first, 'AMLA HAIR OIL');
        await tester.pumpAndSettle();

        // Grouped like Purva: single Amla card starts on the lowest MRP (Rs.10) with pack dropdown, no Margin.
        expect(find.text('AMLA HAIR OIL 30ML CP Rs.10 CL432'), findsWidgets);
        expect(find.textContaining('Margin:'), findsNothing);

        // Select the ₹20 45ML pack from the dropdown and book 1 CS.
        await tester.tap(find.text('AMLA HAIR OIL 30ML CP Rs.10 CL432').last);
        await tester.pumpAndSettle();
        await tester.tap(find.text('AMLA HAIR OIL 45ML Rs.20 CL240 NEW').last);
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(
            const ValueKey(
              'order_cs_input_manas_dabur_amla_hair_oil_45ml_rs_20_cl240_new',
            ),
          ),
          '1',
        );
        await tester.pumpAndSettle();

        // Switch dropdown to the ₹105 180ML pack and book 2 CS.
        await tester.tap(find.text('AMLA HAIR OIL 45ML Rs.20 CL240 NEW').last);
        await tester.pumpAndSettle();
        await tester.tap(find.text('AMLA HAIR OIL 180ML Rs.105 CL48').last);
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(
            const ValueKey(
              'order_cs_input_manas_dabur_amla_hair_oil_180ml_rs_105_cl48',
            ),
          ),
          '2',
        );
        await tester.pumpAndSettle();

        // Review Submit tab: both packs exist as separate cart lines, 3 CS total.
        await tester.tap(find.byTooltip('Review & Submit Order'));
        await tester.pumpAndSettle();
        expect(find.text('AMLA HAIR OIL 45ML Rs.20 CL240 NEW'), findsOneWidget);
        expect(find.text('AMLA HAIR OIL 180ML Rs.105 CL48'), findsOneWidget);
        expect(find.text('Sale Rate'), findsNWidgets(2));
        expect(find.text('Case/Bags'), findsOneWidget);
        expect(find.text('3'), findsOneWidget);
        expect(find.text('TOTAL AMOUNT:'), findsOneWidget);
      },
    );

    testWidgets(
      'FullScreenImageViewer renders bundled asset and HTTP URL sources safely without throwing',
      (tester) async {
        await tester.pumpWidget(
          const MaterialApp(
            home: FullScreenImageViewer(
              imagesBase64: [
                'asset:assets/images/dabur/dabur_amla_hair_oil.jpg',
                'https://ytetqikoinacavzsxgop.supabase.co/storage/v1/object/public/product-images/receipts/sample.jpg',
              ],
              title: 'Receipt Preview',
            ),
          ),
        );
        await tester.pump();
        expect(find.text('Receipt Preview (1/2)'), findsOneWidget);
        expect(find.byType(InteractiveViewer), findsWidgets);
        expect(find.byType(Image), findsWidgets);
      },
    );

    testWidgets(
      'Overview All Booked Orders row does not show order count number badge',
      (tester) async {
        final akash = UserModel.getInitialUsers().firstWhere(
          (u) => u.name == 'Akash',
        );
        final orders = List.generate(
          5,
          (i) => SalesOrderModel(
            id: 'ord-hide-count-$i',
            orderNumber: 'ORD-261210-100$i',
            firm: 'Purva Enterprises',
            routeId: 'route-chakan',
            routeName: 'Chakan',
            shopId: 'shop-1',
            shopName: 'Test Store',
            shopMobile: '9822012345',
            salesmanName: 'Akash',
            orderDate: DateTime(2026, 12, 10),
            items: const [],
            totalAmount: 500.0,
            totalQuantity: 5,
          ),
        );
        SharedPreferences.setMockInitialValues({
          'app_sample_data_initialized_v1': true,
          'app_users_cache_v1': jsonEncode([akash.toJson()]),
          'app_sales_orders_v1':
              orders.map((o) => jsonEncode(o.toJson())).toList(),
        });
        tester.view.physicalSize = const Size(430, 932);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(const DailyCollectionApp());
        await tester.pumpAndSettle();

        await tester.tap(find.text('Akash').first);
        await tester.pump();
        await tester.tap(find.text('Log In to Dashboard'));
        await tester.pumpAndSettle();

        expect(find.text('All Booked Orders'), findsOneWidget);
        expect(find.text('5'), findsNothing);
      },
    );

    testWidgets(
      'SplitPaymentEntryForm shows Cheque Bank Name & Date only when Cheque amount > 0 and persists them',
      (tester) async {
        SplitPaymentResult? submitted;
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: SplitPaymentEntryForm(
                  billTotal: 4049,
                  balanceDue: 4049,
                  firmName: 'Purva Enterprises',
                  prefillFullCash: false,
                  onSubmit: (res) => submitted = res,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Initially Cheque amount is empty -> no Cheque fields rendered
        expect(find.byKey(const ValueKey('split_cheque_no_input')), findsNothing);
        expect(
          find.byKey(const ValueKey('split_cheque_bank_input')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('split_cheque_date_btn')),
          findsNothing,
        );

        // Entering Cash/UPI only still keeps Cheque fields hidden
        await tester.enterText(
          find.byKey(const ValueKey('split_cash_input')),
          '100',
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('split_cheque_bank_input')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('split_cheque_date_btn')),
          findsNothing,
        );

        // Entering Cheque amount > 0 reveals Cheque No, Bank Name, and Date
        await tester.enterText(
          find.byKey(const ValueKey('split_cheque_input')),
          '250',
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('split_cheque_no_input')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('split_cheque_bank_input')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('split_cheque_date_btn')),
          findsOneWidget,
        );

        // Clearing Cheque amount hides them again
        await tester.enterText(
          find.byKey(const ValueKey('split_cheque_input')),
          '0',
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('split_cheque_bank_input')),
          findsNothing,
        );

        // Enter Cheque amount again, fill Cheque No, Bank Name, pick Cheque Date, and submit
        await tester.enterText(
          find.byKey(const ValueKey('split_cheque_input')),
          '250',
        );
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('split_cheque_no_input')),
          '789012',
        );
        await tester.enterText(
          find.byKey(const ValueKey('split_cheque_bank_input')),
          'HDFC Bank',
        );
        await tester.tap(find.byKey(const ValueKey('split_cheque_date_btn')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('OK'));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const ValueKey('split_payment_submit_btn')));
        await tester.pumpAndSettle();

        expect(submitted, isNotNull);
        final chqLeg = submitted!.legs.firstWhere(
          (l) => l.mode == PaymentMode.cheque,
        );
        expect(chqLeg.amount, equals(250.0));
        expect(chqLeg.chequeNumber, equals('789012'));
        expect(chqLeg.bankName, equals('HDFC Bank'));
        expect(submitted!.chequeDate, isNotNull);

        SharedPreferences.setMockInitialValues({
          'app_sample_data_initialized_v1': true,
        });
        final provider = CollectionProvider();
        await provider.initialize();
        addTearDown(provider.dispose);

        final bill = PendingBillModel(
          id: 'bill-chq-test-1',
          businessName: 'Purva Enterprises',
          routeId: 'r1',
          routeName: 'Chakan',
          shopId: 's1',
          shopName: 'Ramdev Super Market',
          billNumber: 'PE-2612-003',
          totalAmount: 4049,
          invoiceDate: DateTime(2026, 12, 7),
          deliveryDate: DateTime(2026, 12, 7),
        );
        await provider.recordSplitCollectionForPendingBill(
          pendingBill: bill,
          splits: submitted!.legs,
          collectionDate: DateTime(2026, 12, 10),
          chequeDate: submitted!.chequeDate,
          remarks: submitted!.note,
        );
        final savedChq = provider.collections.firstWhere(
          (c) => c.paymentMode == PaymentMode.cheque,
        );
        expect(savedChq.bankName, equals('HDFC Bank'));
        expect(savedChq.chequeNumber, equals('789012'));
        expect(savedChq.remarks, startsWith('Cheque Date: '));
      },
    );

    test(
      'Cross-product scheme expands to target free item, operational sync includes products, and Purva sync preserves edited GST & rates',
      () async {
        // 1. Cross-product scheme expansion: Buy 25 Bulbs -> Get 2 Santoor Soap FREE
        final freeSoap = OrderCatalogService.getProducts(
          firm: OrderCatalogService.purva,
        ).firstWhere((p) => p.company == 'Wipro');
        final bulbPaid = ErpBillLineItem(
          productId: 'purva_wipro_led_bulbs_wipro_garnet_led_bulb',
          productName: 'Wipro Garnet LED Bulb',
          variantLabel: '₹250 • 10W LED BULB (SOAP OFFER)',
          unitsPerCase: 60,
          cases: 0,
          units: 25,
          rate: 80.5,
          gstPercent: 18.0,
          schemeOffer: '25+2 Free',
          freeProductId: freeSoap.id,
          freeVariantLabel: freeSoap.variants.first.label,
          freeProductName: freeSoap.name,
        );
        expect(
          FreeQuantityScheme.maxPaidUnitsForStock(
            bulbPaid.schemeOffer,
            25.0,
            sameItemFree: false,
          ),
          equals(25),
        );
        final expanded = FreeQuantityScheme.expandLineItem(bulbPaid);
        expect(expanded.length, equals(2));
        expect(expanded.first.totalUnits, equals(25));
        expect(expanded.first.isSchemeFree, isFalse);
        expect(expanded.last.productId, equals(freeSoap.id));
        expect(expanded.last.totalUnits, equals(2));
        expect(expanded.last.rate, equals(0.0));
        expect(expanded.last.gstPercent, equals(0.0));
        expect(expanded.last.isSchemeFree, isTrue);

        // 2. Operational sync scopes include products so Phone / Order login always pulls rate & GST updates
        expect(
          CollectionProvider.operationalSyncScopes,
          contains(CollectionProvider.syncScopeProducts),
        );

        // 3. Cached edited Purva GST/Rate survives catalog cleanup when V3 flag already completed
        final baseBoro = OrderCatalogService.findProductById(
          'purva_imami_skin_antiseptic_care_boroplus_antiseptic_cream',
        )!;
        final editedBoro = baseBoro.copyWith(
          rate: 99.0,
          gstPercent: 12.0,
          variants: [
            for (final v in baseBoro.variants)
              v.copyWith(rate: 99.0, gstPercent: 12.0),
          ],
        );
        SharedPreferences.setMockInitialValues({
          'app_sample_data_initialized_v1': true,
          'catalog_purva_stksum_v3': true,
          'app_custom_products_v1': [jsonEncode(editedBoro.toJson())],
        });
        final provider = CollectionProvider();
        await provider.initialize();
        addTearDown(provider.dispose);

        final loaded = OrderCatalogService.findProductById(baseBoro.id)!;
        expect(loaded.variants.first.rate, equals(99.0));
        expect(loaded.variants.first.gstPercent, equals(12.0));
      },
    );

    testWidgets(
      'AddProductDialog edits non-first pack variant rate and propagates GST change across all variants',
      (tester) async {
        SharedPreferences.setMockInitialValues({
          'app_sample_data_initialized_v1': true,
          'catalog_purva_stksum_v3': true,
        });
        final provider = CollectionProvider();
        await provider.initialize();
        addTearDown(provider.dispose);

        final baseBulb = OrderCatalogService.findProductById(
          'purva_wipro_led_bulbs_wipro_garnet_led_bulb',
        )!;
        expect(baseBulb.variants.length, greaterThan(1));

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
                  existingProduct: baseBulb,
                  enableSchemeAndStock: true,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Switch Pack Variant dropdown to 2nd pack variant (idx: 1) and change its Sale Rate
        await tester.tap(
          find.byKey(const ValueKey('add_prod_variant_selector')),
        );
        await tester.pumpAndSettle();
        final secondLabel =
            '${baseBulb.variants[1].label} (${baseBulb.variants[1].unitsPerCase}/CS)';
        await tester.tap(find.text(secondLabel).last);
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const ValueKey('add_prod_sale_rate')),
          '155.50',
        );
        await tester.pump();

        // Change GST Rate from 18% -> 12%
        await tester.tap(find.byKey(const ValueKey('add_prod_gst_selector')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('12 %').last);
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const ValueKey('add_prod_save_btn')));
        await tester.pumpAndSettle();

        final updated = OrderCatalogService.findProductById(baseBulb.id)!;
        expect(updated.variants[1].rate, equals(155.5));
        for (final v in updated.variants) {
          expect(v.gstPercent, equals(12.0));
        }
      },
    );

    test(
      'ShopProximityHelper floats <=75m stores to top and restores original order outside 75m',
      () {
        expect(ShopProximityHelper.radiusMeters, equals(75.0));
        final farShop = ShopModel(
          id: 's_far',
          name: 'Far Store',
          routeId: 'r1',
          routeName: 'Route 1',
          mobileNumber: '9000000001',
          address: 'A',
          latitude: 18.8550,
          longitude: 73.8880,
        );
        final unmappedShop = ShopModel(
          id: 's_none',
          name: 'Unmapped Store',
          routeId: 'r1',
          routeName: 'Route 1',
          mobileNumber: '9000000002',
          address: 'B',
        );
        // ~40m north of nearPos (18.8650, 73.8980 -> +0.00036 lat ~ 40m)
        final nearShop = ShopModel(
          id: 's_near',
          name: 'Near Store',
          routeId: 'r1',
          routeName: 'Route 1',
          mobileNumber: '9000000003',
          address: 'C',
          locationUrl: 'https://maps.google.com/?q=18.86536,73.89800',
        );

        final original = [farShop, unmappedShop, nearShop];

        // Inside 75m of nearShop (~40m away) -> nearShop floats to top; others keep exact order
        final whenNear = ShopProximityHelper.sortByProximity(
          original,
          shopFor: (s) => s,
          currentPosition: (latitude: 18.86500, longitude: 73.89800),
        );
        expect(
          whenNear.map((s) => s.id).toList(),
          equals(['s_near', 's_far', 's_none']),
        );

        // At ~60m away (18.86482 lat) -> STILL inside 75m radius, so nearShop stays at top!
        final when60m = ShopProximityHelper.sortByProximity(
          original,
          shopFor: (s) => s,
          currentPosition: (latitude: 18.86482, longitude: 73.89800),
        );
        expect(
          when60m.map((s) => s.id).toList(),
          equals(['s_near', 's_far', 's_none']),
        );

        // Outside 75m (~106m away: 18.86440 lat) -> exact original sequence restored
        final whenOutside75m = ShopProximityHelper.sortByProximity(
          original,
          shopFor: (s) => s,
          currentPosition: (latitude: 18.86440, longitude: 73.89800),
        );
        expect(
          whenOutside75m.map((s) => s.id).toList(),
          equals(['s_far', 's_none', 's_near']),
        );

        // Verify Google Maps !3dLAT!4dLNG exact pin priority and %2C encoding
        final pinShop = ShopModel(
          id: 's_pin',
          name: 'Pin Store',
          routeId: 'r1',
          routeName: 'Route 1',
          mobileNumber: '9000000004',
          address: 'D',
          locationUrl:
              'https://www.google.com/maps/place/Test/@18.8000,73.8000,17z/data=!3m1!4b1!8m2!3d18.86536!4d73.89800',
        );
        final resolvedPin = ShopProximityHelper.resolveShopCoordinates(pinShop);
        expect(resolvedPin, isNotNull);
        expect(resolvedPin!.latitude, closeTo(18.86536, 0.00001));
        expect(resolvedPin.longitude, closeTo(73.89800, 0.00001));

        final encodedShop = ShopModel(
          id: 's_enc',
          name: 'Encoded Store',
          routeId: 'r1',
          routeName: 'Route 1',
          mobileNumber: '9000000005',
          address: 'E',
          locationUrl: 'https://maps.google.com/?q=18.86536%2C73.89800',
        );
        final resolvedEnc = ShopProximityHelper.resolveShopCoordinates(
          encodedShop,
        );
        expect(resolvedEnc, isNotNull);
        expect(resolvedEnc!.latitude, closeTo(18.86536, 0.00001));
      },
    );

    testWidgets(
      'DriverDashboardScreen and OrderDashboardScreen float <=75m store in light green, restore outside 75m, and show compact Red/Green connection dot',
      (WidgetTester tester) async {
        LocationTrackingService().setMockLivePosition(null, null);
        addTearDown(() => LocationTrackingService().setMockLivePosition(null, null));
        addTearDown(() => SupabaseService().setMockCloudOnline(false));

        final route = RouteModel(id: 'r_geo', name: 'Geo Route', priority: 1);
        final shopFar = ShopModel(
          id: 'shop_geo_far',
          name: 'Far Alpha Mart',
          routeId: 'r_geo',
          routeName: 'Geo Route',
          mobileNumber: '9881000001',
          address: 'North End',
          latitude: 18.8550,
          longitude: 73.8880,
        );
        final shopNear = ShopModel(
          id: 'shop_geo_near',
          name: 'Near Beta Kirana',
          routeId: 'r_geo',
          routeName: 'Geo Route',
          mobileNumber: '9881000002',
          address: 'Market Chowk',
          latitude: 18.86535,
          longitude: 73.89800,
        );

        final driver = UserModel(
          id: 'drv_geo',
          phone: '9881000099',
          password: '123',
          name: 'Driver Geo',
          role: UserRole.driver,
          assignedRouteIds: ['r_geo'],
        );
        final orderUser = UserModel(
          id: 'ord_geo',
          phone: '9881000088',
          password: '123',
          name: 'Order Geo',
          role: UserRole.order,
          assignedRouteIds: ['r_geo'],
        );

        final now = DateTime.now();
        final billFar = PendingBillModel(
          id: 'pb_geo_far',
          businessName: 'Purva Enterprises',
          routeId: 'r_geo',
          routeName: 'Geo Route',
          shopId: shopFar.id,
          shopName: shopFar.name,
          invoiceDate: now,
          deliveryDate: now,
          billNumber: 'PE-GEO-1',
          totalAmount: 1500,
          createdAt: now,
        );
        final billNear = PendingBillModel(
          id: 'pb_geo_near',
          businessName: 'Purva Enterprises',
          routeId: 'r_geo',
          routeName: 'Geo Route',
          shopId: shopNear.id,
          shopName: shopNear.name,
          invoiceDate: now,
          deliveryDate: now,
          billNumber: 'PE-GEO-2',
          totalAmount: 2400,
          createdAt: now.subtract(const Duration(minutes: 5)),
        );

        SharedPreferences.setMockInitialValues({
          'app_sample_data_initialized_v1': true,
          'app_routes_v1': <String>[jsonEncode(route.toJson())],
          'app_shops_v1': <String>[
            jsonEncode(shopFar.toJson()),
            jsonEncode(shopNear.toJson()),
          ],
          'app_pending_bills_v1': <String>[
            jsonEncode(billFar.toJson()),
            jsonEncode(billNear.toJson()),
          ],
          'app_users_cache_v1': jsonEncode([
            driver.toJson(),
            orderUser.toJson(),
          ]),
          'current_logged_in_user_id_v1': driver.id,
        });

        final auth = AuthProvider();
        await auth.initialize();
        final provider = CollectionProvider();
        await provider.initialize();
        provider.setCurrentUser(driver);
        await provider.dispatchBillsToDriver(
          bills: [billFar, billNear],
          driver: driver,
          dispatchDate: now,
        );
        addTearDown(auth.dispose);
        addTearDown(provider.dispose);

        tester.view.physicalSize = const Size(430, 932);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: auth),
              ChangeNotifierProvider.value(value: provider),
            ],
            child: const MaterialApp(home: DriverDashboardScreen()),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('cloud_connectivity_status_pill')),
          findsOneWidget,
        );
        expect(find.text('Disconnected'), findsOneWidget);
        expect(find.textContaining('Location off •'), findsNothing);

        // Connected turns indicator green
        SupabaseService().setMockCloudOnline(true);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('connectivity_dot_green')),
          findsOneWidget,
        );
        expect(find.text('Connected'), findsOneWidget);
        SupabaseService().setMockCloudOnline(false);
        await tester.pumpAndSettle();

        // Without GPS near shopNear -> billFar is above billNear
        expect(
          tester.getTopLeft(find.byKey(const ValueKey('driver_bill_card_pb_geo_far'))).dy,
          lessThan(
            tester.getTopLeft(find.byKey(const ValueKey('driver_bill_card_pb_geo_near'))).dy,
          ),
        );

        // Enter within 75m of shopNear (~61m away: 18.86480) -> billNear floats to top & turns light green
        LocationTrackingService().setMockLivePosition(18.86480, 73.89800);
        await tester.pumpAndSettle();

        expect(
          tester.getTopLeft(find.byKey(const ValueKey('driver_bill_card_pb_geo_near'))).dy,
          lessThan(
            tester.getTopLeft(find.byKey(const ValueKey('driver_bill_card_pb_geo_far'))).dy,
          ),
        );
        expect(find.textContaining('NEARBY •'), findsOneWidget);
        final nearCard = tester.widget<Card>(
          find.ancestor(
            of: find.byKey(const ValueKey('driver_bill_card_pb_geo_near')),
            matching: find.byType(Card),
          ).first,
        );
        expect(nearCard.color, equals(ShopProximityHelper.nearbyFillColor));

        // Leave 75m radius (~106m away: 18.86440) -> reverts back below billFar
        LocationTrackingService().setMockLivePosition(18.86440, 73.89800);
        await tester.pumpAndSettle();
        expect(
          tester.getTopLeft(find.byKey(const ValueKey('driver_bill_card_pb_geo_far'))).dy,
          lessThan(
            tester.getTopLeft(find.byKey(const ValueKey('driver_bill_card_pb_geo_near'))).dy,
          ),
        );
        expect(find.textContaining('NEARBY •'), findsNothing);

        // Also verify OrderDashboardScreen floats shopNear within 75m
        provider.setCurrentUser(orderUser);
        await auth.login(orderUser.phone, '123');
        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: auth),
              ChangeNotifierProvider.value(value: provider),
            ],
            child: const MaterialApp(home: OrderDashboardScreen()),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('cloud_connectivity_status_pill')),
          findsOneWidget,
        );
        expect(find.textContaining('Location off •'), findsNothing);

        expect(
          tester.getTopLeft(find.byKey(const ValueKey('order_shop_card_shop_geo_far'))).dy,
          lessThan(
            tester.getTopLeft(find.byKey(const ValueKey('order_shop_card_shop_geo_near'))).dy,
          ),
        );

        LocationTrackingService().setMockLivePosition(18.86500, 73.89800);
        await tester.pumpAndSettle();

        expect(
          tester.getTopLeft(find.byKey(const ValueKey('order_shop_card_shop_geo_near'))).dy,
          lessThan(
            tester.getTopLeft(find.byKey(const ValueKey('order_shop_card_shop_geo_far'))).dy,
          ),
        );
        final orderNearBox = tester.widget<Container>(
          find.byKey(const ValueKey('order_shop_card_shop_geo_near')),
        );
        expect(
          (orderNearBox.decoration as BoxDecoration).color,
          equals(ShopProximityHelper.nearbyFillColor),
        );
      },
    );

    testWidgets(
      'Super Admin & Office logins get 75m green nearby outlets across RoutesShopsScreen and OrderDashboardScreen without writing timeline logs',
      (WidgetTester tester) async {
        LocationTrackingService().setMockLivePosition(null, null);
        LocationTrackingService().setDebugLocationFetcherForTest(null);
        addTearDown(() {
          LocationTrackingService().setMockLivePosition(null, null);
          LocationTrackingService().setDebugLocationFetcherForTest(null);
        });

        final route = RouteModel(id: 'r_adm', name: 'Admin Beat', priority: 1);
        final farShop = ShopModel(
          id: 's_adm_far',
          name: 'Far Admin Store',
          routeId: 'r_adm',
          routeName: 'Admin Beat',
          mobileNumber: '9881111001',
          address: 'Far Road',
          latitude: 18.8550,
          longitude: 73.8880,
        );
        final nearShop = ShopModel(
          id: 's_adm_near',
          name: 'Near Admin Store',
          routeId: 'r_adm',
          routeName: 'Admin Beat',
          mobileNumber: '9881111002',
          address: 'Market Chowk',
          latitude: 18.86535,
          longitude: 73.89800,
        );

        final superAdmin = UserModel(
          id: 'admin_geo_1',
          phone: '9921977636',
          password: '123',
          name: 'Super Admin',
          role: UserRole.superAdmin,
          isActive: true,
        );
        final officeUser = UserModel(
          id: 'office_geo_1',
          phone: '9881111999',
          password: '123',
          name: 'Office Staff',
          role: UserRole.office,
          isActive: true,
        );

        SharedPreferences.setMockInitialValues({
          'app_sample_data_initialized_v1': true,
          'app_routes_v1': <String>[jsonEncode(route.toJson())],
          'app_shops_v1': <String>[
            jsonEncode(farShop.toJson()),
            jsonEncode(nearShop.toJson()),
          ],
          'app_users_cache_v1': jsonEncode([
            superAdmin.toJson(),
            officeUser.toJson(),
          ]),
          'current_logged_in_user_id_v1': superAdmin.id,
        });

        final auth = AuthProvider();
        await auth.initialize();
        final provider = CollectionProvider();
        await provider.initialize();
        addTearDown(auth.dispose);
        addTearDown(provider.dispose);

        // 1) Verify captureImmediate and stale ensureFreshPosition work for Super Admin & Office
        //    without recording field timeline entries or polluting desk coordinates.
        var fetchCount = 0;
        LocationTrackingService().setDebugLocationFetcherForTest(
          ({bool promptIfDenied = false}) async {
            fetchCount++;
            return fetchCount == 1
                ? (latitude: 18.86480, longitude: 73.89800) // ~61m away (inside 75m!)
                : (latitude: 18.86535, longitude: 73.89800); // exact pin
          },
        );

        await auth.login(superAdmin.phone, '123');
        provider.setCurrentUser(auth.currentUser);
        expect(
          LocationTrackingService.shouldRecordFieldTimelineForRole(auth.currentUser),
          isFalse,
        );
        final capturedAdmin = await LocationTrackingService().captureImmediate(
          auth: auth,
          collectionProvider: provider,
        );
        expect(capturedAdmin, isTrue);
        expect(LocationTrackingService().livePositionNotifier.value, isNotNull);
        expect(
          LocationTrackingService().livePositionNotifier.value!.latitude,
          closeTo(18.86480, 0.00001),
        );
        expect(auth.currentUser?.latitude, isNull);

        // Simulate 30s stale fix -> ensureFreshPosition must fetch the updated GPS coordinate
        LocationTrackingService().setDebugLocationFetcherForTest(
          ({bool promptIfDenied = false}) async {
            fetchCount++;
            return (latitude: 18.86535, longitude: 73.89800);
          },
          lastLiveFixAt: DateTime.now().subtract(const Duration(seconds: 30)),
        );
        final refreshed = await LocationTrackingService().ensureFreshPosition();
        expect(refreshed?.latitude, closeTo(18.86535, 0.00001));
        expect(fetchCount, equals(2));

        tester.view.physicalSize = const Size(430, 932);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        // 2) Verify RoutesShopsScreen floats <=75m outlet to top in green for Super Admin
        LocationTrackingService().setMockLivePosition(18.86480, 73.89800);
        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: auth),
              ChangeNotifierProvider.value(value: provider),
            ],
            child: const MaterialApp(home: RoutesShopsScreen()),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          tester.getTopLeft(find.byKey(const ValueKey('routes_outlet_card_s_adm_near'))).dy,
          lessThan(
            tester.getTopLeft(find.byKey(const ValueKey('routes_outlet_card_s_adm_far'))).dy,
          ),
        );
        final adminNearCard = tester.widget<Card>(
          find.byKey(const ValueKey('routes_outlet_card_s_adm_near')),
        );
        expect(adminNearCard.color, equals(ShopProximityHelper.nearbyFillColor));

        // 3) Verify OrderDashboardScreen also floats <=75m outlet in green for Super Admin
        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: auth),
              ChangeNotifierProvider.value(value: provider),
            ],
            child: const MaterialApp(home: OrderDashboardScreen()),
          ),
        );
        await tester.pumpAndSettle();
        final adminOrderCard = tester.widget<Container>(
          find.byKey(const ValueKey('order_shop_card_s_adm_near')),
        );
        expect(
          (adminOrderCard.decoration as BoxDecoration).color,
          equals(ShopProximityHelper.nearbyFillColor),
        );

        // 4) Verify Office login also sees <=75m green outlet on top & captureImmediate returns true
        await auth.login(officeUser.phone, '123');
        provider.setCurrentUser(auth.currentUser);
        LocationTrackingService().setMockLivePosition(null, null);
        LocationTrackingService().setDebugLocationFetcherForTest(
          ({bool promptIfDenied = false}) async =>
              (latitude: 18.86480, longitude: 73.89800),
        );
        final capturedOffice = await LocationTrackingService().captureImmediate(
          auth: auth,
          collectionProvider: provider,
        );
        expect(capturedOffice, isTrue);
        expect(auth.currentUser?.latitude, isNull);

        LocationTrackingService().setMockLivePosition(18.86480, 73.89800);
        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: auth),
              ChangeNotifierProvider.value(value: provider),
            ],
            child: const MaterialApp(home: RoutesShopsScreen()),
          ),
        );
        await tester.pumpAndSettle();

        final officeNearCard = tester.widget<Card>(
          find.byKey(const ValueKey('routes_outlet_card_s_adm_near')),
        );
        expect(officeNearCard.color, equals(ShopProximityHelper.nearbyFillColor));
      },
    );

    testWidgets(
      'PendingBillsListScreen floats nearby bill in light green and shows red dot on Manas when nearby outlet also owes Manas',
      (WidgetTester tester) async {
        LocationTrackingService().setMockLivePosition(null, null);
        addTearDown(() => LocationTrackingService().setMockLivePosition(null, null));
        addTearDown(() => SupabaseService().setMockCloudOnline(false));

        final route = RouteModel(id: 'r_col', name: 'Chakan', priority: 1);
        final shopOnlyPurva = ShopModel(
          id: 's_p_only',
          name: 'Alpha Purva Store',
          routeId: 'r_col',
          routeName: 'Chakan',
          mobileNumber: '9881000011',
          address: 'Far Road',
          latitude: 18.7565,
          longitude: 73.8550,
        );
        final shopDualFirm = ShopModel(
          id: 's_dual_near',
          name: 'Trimurti Dual Store',
          routeId: 'r_col',
          routeName: 'Chakan',
          mobileNumber: '9881000012',
          address: 'Near Chowk',
          latitude: 18.86530,
          longitude: 73.89800,
        );
        final collector = UserModel(
          id: 'col_geo',
          phone: '9881000077',
          password: '123',
          name: 'Collection 1',
          role: UserRole.collection,
          assignedRouteIds: ['r_col'],
        );

        final now = DateTime.now();
        final purvaBillFar = PendingBillModel(
          id: 'pb_p_far',
          businessName: 'Purva Enterprises',
          routeId: 'r_col',
          routeName: 'Chakan',
          shopId: shopOnlyPurva.id,
          shopName: shopOnlyPurva.name,
          invoiceDate: now,
          deliveryDate: now,
          billNumber: 'PE-COL-1',
          totalAmount: 1800,
          createdAt: now,
        );
        final purvaBillNear = PendingBillModel(
          id: 'pb_p_near',
          businessName: 'Purva Enterprises',
          routeId: 'r_col',
          routeName: 'Chakan',
          shopId: shopDualFirm.id,
          shopName: shopDualFirm.name,
          invoiceDate: now,
          deliveryDate: now,
          billNumber: 'PE-COL-2',
          totalAmount: 3200,
          createdAt: now.subtract(const Duration(minutes: 10)),
        );
        final manasBillNear = PendingBillModel(
          id: 'pb_m_near',
          businessName: 'Manas Sales',
          routeId: 'r_col',
          routeName: 'Chakan',
          shopId: shopDualFirm.id,
          shopName: shopDualFirm.name,
          invoiceDate: now,
          deliveryDate: now,
          billNumber: 'MS-COL-1',
          totalAmount: 950,
          createdAt: now,
        );

        SharedPreferences.setMockInitialValues({
          'app_sample_data_initialized_v1': true,
          'app_routes_v1': <String>[jsonEncode(route.toJson())],
          'app_shops_v1': <String>[
            jsonEncode(shopOnlyPurva.toJson()),
            jsonEncode(shopDualFirm.toJson()),
          ],
          'app_pending_bills_v1': <String>[
            jsonEncode(purvaBillFar.toJson()),
            jsonEncode(purvaBillNear.toJson()),
            jsonEncode(manasBillNear.toJson()),
          ],
          'app_users_cache_v1': jsonEncode([collector.toJson()]),
          'current_logged_in_user_id_v1': collector.id,
        });

        final auth = AuthProvider();
        await auth.initialize();
        final provider = CollectionProvider();
        await provider.initialize();
        provider.setCurrentUser(collector);
        addTearDown(auth.dispose);
        addTearDown(provider.dispose);

        tester.view.physicalSize = const Size(430, 932);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: auth),
              ChangeNotifierProvider.value(value: provider),
            ],
            child: const MaterialApp(home: PendingBillsListScreen()),
          ),
        );
        await tester.pumpAndSettle();

        // Walk within 100m of Trimurti Dual Store (~33m) while viewing Purva
        LocationTrackingService().setMockLivePosition(18.86500, 73.89800);
        await tester.pumpAndSettle();

        expect(
          tester.getTopLeft(find.byKey(const ValueKey('pending_bill_card_pb_p_near'))).dy,
          lessThan(
            tester.getTopLeft(find.byKey(const ValueKey('pending_bill_card_pb_p_far'))).dy,
          ),
        );
        final purvaNearCard = tester.widget<Card>(
          find.byKey(const ValueKey('pending_bill_card_pb_p_near')),
        );
        expect(purvaNearCard.color, equals(ShopProximityHelper.nearbyFillColor));
        expect(
          find.byKey(const ValueKey('pending_bills_manas_red_dot')),
          findsOneWidget,
        );
        expect(find.textContaining('Manas Due: ₹950'), findsOneWidget);

        // Walk within 100m of Alpha Purva Store ONLY -> no Manas bill at Alpha -> red dot disappears!
        LocationTrackingService().setMockLivePosition(18.75660, 73.85500);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('pending_bills_manas_red_dot')),
          findsNothing,
        );
        expect(
          tester.getTopLeft(find.byKey(const ValueKey('pending_bill_card_pb_p_far'))).dy,
          lessThan(
            tester.getTopLeft(find.byKey(const ValueKey('pending_bill_card_pb_p_near'))).dy,
          ),
        );
      },
    );

    testWidgets(
      'Canceling an order removes the outlet from OrderDashboardScreen Completed and moves it back to Pending',
      (tester) async {
        final route = RouteModel(id: 'r_chakan_cancel', name: 'CHAKAN');
        final tushar = ShopModel(
          id: 's_tushar_cancel',
          name: 'Tushar Provision Stores',
          address: 'Market yard Chakan',
          mobileNumber: '9822001101',
          routeId: route.id,
          routeName: route.name,
        );
        final javed = ShopModel(
          id: 's_javed_cancel',
          name: 'Javed Kirana Stores',
          address: 'Chakan Road',
          mobileNumber: '9822001102',
          routeId: route.id,
          routeName: route.name,
        );

        final today = DateTime.now();
        final tusharOrder = SalesOrderModel(
          id: 'ord_tushar_1',
          orderNumber: 'ORD-261215-6126',
          firm: OrderCatalogService.purva,
          routeId: route.id,
          routeName: route.name,
          shopId: tushar.id,
          shopName: tushar.name,
          shopMobile: tushar.mobileNumber,
          salesmanName: 'Akash',
          orderDate: today,
          items: [
            OrderItem(
              productId: 'p_fena_test',
              productName: 'Fena Soap Test',
              company: 'Fena',
              category: 'Home Care',
              packing: 'Rs.10',
              rate: 4.0,
              quantity: 1,
              cases: 0,
              units: 1,
              unitsPerCase: 60,
            ),
          ],
          totalAmount: 4.0,
          totalQuantity: 1,
        );
        final javedOrder = SalesOrderModel(
          id: 'ord_javed_1',
          orderNumber: 'ORD-261215-6127',
          firm: OrderCatalogService.purva,
          routeId: route.id,
          routeName: route.name,
          shopId: javed.id,
          shopName: javed.name,
          shopMobile: javed.mobileNumber,
          salesmanName: 'Akash',
          orderDate: today,
          items: [
            OrderItem(
              productId: 'p_nip_test',
              productName: 'Nip Soap Test',
              company: 'Fena',
              category: 'Home Care',
              packing: 'Rs.92',
              rate: 92.0,
              quantity: 1,
              cases: 0,
              units: 1,
              unitsPerCase: 24,
            ),
          ],
          totalAmount: 92.0,
          totalQuantity: 1,
        );

        SharedPreferences.setMockInitialValues({
          'app_sample_data_initialized_v1': true,
          'app_routes_v1': <String>[jsonEncode(route.toJson())],
          'app_shops_v1': <String>[
            jsonEncode(tushar.toJson()),
            jsonEncode(javed.toJson()),
          ],
        });
        final auth = AuthProvider();
        await auth.initialize();
        await auth.login('9822217901', '1234'); // Super Admin

        final provider = CollectionProvider();
        await provider.initialize();
        addTearDown(provider.dispose);
        await provider.addSalesOrder(tusharOrder);
        await provider.addSalesOrder(javedOrder);

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: auth),
              ChangeNotifierProvider.value(value: provider),
            ],
            child: const MaterialApp(home: OrderDashboardScreen()),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Pending (0)'), findsOneWidget);
        expect(find.text('Completed (2)'), findsOneWidget);
        expect(find.text('Transactions (2)'), findsOneWidget);

        // Open Completed tab and cancel Tushar's order via sheet -> confirmation dialog
        await tester.tap(find.text('Completed (2)'));
        await tester.pumpAndSettle();
        expect(find.text('TUSHAR PROVISION STORES'), findsOneWidget);

        await tester.tap(find.text('TUSHAR PROVISION STORES'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Cancel Order'));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(ElevatedButton, 'Cancel Order'));
        await tester.pumpAndSettle();

        // Tushar immediately leaves Completed and returns to Pending; audit order remains Cancelled
        expect(find.text('Pending (1)'), findsOneWidget);
        expect(find.text('Completed (1)'), findsOneWidget);
        expect(find.text('Transactions (1)'), findsOneWidget);
        expect(find.text('TUSHAR PROVISION STORES'), findsNothing);
        expect(find.text('JAVED KIRANA STORES'), findsOneWidget);
        expect(
          provider.salesOrders.firstWhere((o) => o.id == tusharOrder.id).status,
          equals('Cancelled'),
        );

        await tester.tap(find.text('Pending (1)'));
        await tester.pumpAndSettle();
        expect(find.text('TUSHAR PROVISION STORES'), findsOneWidget);
        expect(find.text('Last Visited: Not visited'), findsOneWidget);
      },
    );

    testWidgets(
      'Windows desktop app restricts LoginScreen to ERP accounts and opens Tally ERP directly for Office & Super Admin',
      (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.windows;
        try {
          tester.view.physicalSize = const Size(1440, 900);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);

          // 1. Login screen on Windows filters Quick Sign-In to ERP-only accounts
          SharedPreferences.setMockInitialValues({});
          await tester.pumpWidget(const DailyCollectionApp());
          await tester.pumpAndSettle();

          expect(
            find.text('Accounting & Billing ERP (Windows Desktop)'),
            findsOneWidget,
          );
          expect(find.text('Open Billing ERP'), findsOneWidget);
          expect(find.text('Quick Staff Sign-In'), findsNothing);
          expect(find.text('Super Admin'), findsNothing);
          expect(find.text('Default staff password: pass123'), findsNothing);
          final logo = find.byKey(const ValueKey('login_brand_logo'));
          for (final size in [const Size(360, 800), const Size(600, 818)]) {
            tester.view.physicalSize = size;
            await tester.pumpAndSettle();
            expect(find.text('Welcome back'), findsOneWidget);
            expect(find.text('Quick Staff Sign-In'), findsNothing);
            expect(tester.takeException(), isNull);
            await tester.ensureVisible(find.text('Open Billing ERP'));
          }
          tester.view.physicalSize = const Size(1440, 900);
          await tester.pumpAndSettle();
          await tester.ensureVisible(logo);
          for (var tap = 0; tap < 4; tap++) {
            await tester.tap(logo);
            await tester.pump();
          }
          expect(find.text('Quick Staff Sign-In'), findsNothing);
          await tester.tap(logo);
          await tester.pumpAndSettle();
          expect(find.text('Quick Staff Sign-In'), findsOneWidget);
          expect(find.text('Default staff password: pass123'), findsOneWidget);
          expect(find.textContaining('Office • Laptop ERP'), findsWidgets);
          expect(find.text('Super Admin'), findsWidgets);
          expect(find.text('Delivery Driver'), findsNothing);
          expect(find.text('Collection'), findsNothing);
          expect(find.text('Order 1'), findsNothing);

          await tester.ensureVisible(find.byTooltip('Hide quick sign-in'));
          await tester.tap(find.byTooltip('Hide quick sign-in'));
          await tester.pumpAndSettle();
          expect(find.text('Quick Staff Sign-In'), findsNothing);
          expect(find.text('Super Admin'), findsNothing);
          expect(find.text('Default staff password: pass123'), findsNothing);

          // 2. Office Staff login opens straight into OfficeBillingHubScreen (Tally ERP)
          final officeUser = UserModel.getInitialUsers().firstWhere(
            (u) => u.isOffice,
          );
          SharedPreferences.setMockInitialValues({
            'current_logged_in_user_id_v1': officeUser.id,
          });
          await tester.pumpWidget(
            const DailyCollectionApp(key: ValueKey('win_office')),
          );
          await tester.pumpAndSettle();

          expect(find.byType(OfficeBillingHubScreen), findsOneWidget);
          expect(find.text('Accounting & Billing ERP'), findsOneWidget);
          expect(
            find.byKey(const ValueKey('erp_sign_out_btn')),
            findsOneWidget,
          );
          expect(find.byType(NavigationDestination), findsNothing);

          // 3. Super Admin login opens straight into OfficeBillingHubScreen (Tally ERP), not mobile shell
          final adminUser = UserModel.getInitialUsers().firstWhere(
            (u) => u.isSuperAdmin,
          );
          SharedPreferences.setMockInitialValues({
            'current_logged_in_user_id_v1': adminUser.id,
          });
          await tester.pumpWidget(
            const DailyCollectionApp(key: ValueKey('win_admin')),
          );
          await tester.pumpAndSettle();

          expect(find.byType(OfficeBillingHubScreen), findsOneWidget);
          expect(find.byType(NavigationDestination), findsNothing);

          // 4. Field-only user sees ERP-only notice instead of mobile shell
          final fieldUser = UserModel.getInitialUsers().firstWhere(
            (u) => u.isSalesman,
          );
          SharedPreferences.setMockInitialValues({
            'current_logged_in_user_id_v1': fieldUser.id,
          });
          await tester.pumpWidget(
            const DailyCollectionApp(key: ValueKey('win_field')),
          );
          await tester.pumpAndSettle();

          expect(find.text('Windows Desktop ERP Only'), findsOneWidget);
          expect(
            find.byKey(const ValueKey('erp_non_billing_sign_out_btn')),
            findsOneWidget,
          );
          expect(find.byType(MainNavigationShell), findsNothing);
        } finally {
          debugDefaultTargetPlatformOverride = null;
        }
      },
    );

    testWidgets(
      'No-Order 5 reasons, auto On-Location GPS check, and SuperAdmin AllOrdersScreen visibility',
      (tester) async {
        LocationTrackingService().setMockLivePosition(null, null);
        addTearDown(() => LocationTrackingService().setMockLivePosition(null, null));
        addTearDown(() => SupabaseService().setMockCloudOnline(false));

        final route = RouteModel(id: 'r_noord', name: 'CHAKAN', priority: 1);
        final store = ShopModel(
          id: 's_noord_1',
          name: 'Sadanand Traders',
          routeId: route.id,
          routeName: route.name,
          mobileNumber: '9881112233',
          address: 'Market Yard',
          latitude: 18.75650,
          longitude: 73.85500,
        );
        final urlOnlyStore = ShopModel(
          id: 's_url_map',
          name: 'Url Map Store',
          routeId: route.id,
          routeName: route.name,
          mobileNumber: '9881112244',
          address: 'Main Road',
          locationUrl: 'https://maps.google.com/?q=18.75800,73.85600',
        );
        final adminUser = UserModel.getInitialUsers().firstWhere(
          (u) => u.isSuperAdmin,
        );
        final orderUser = UserModel(
          id: 'usr_ord_noord',
          phone: '9881112255',
          password: '123',
          name: 'Ramesh Order',
          role: UserRole.order,
          assignedRouteIds: [route.id],
        );

        SharedPreferences.setMockInitialValues({
          'app_sample_data_initialized_v1': true,
          'app_routes_v1': <String>[jsonEncode(route.toJson())],
          'app_shops_v1': <String>[
            jsonEncode(store.toJson()),
            jsonEncode(urlOnlyStore.toJson()),
          ],
          'app_users_cache_v1': jsonEncode([
            adminUser.toJson(),
            orderUser.toJson(),
          ]),
          'current_logged_in_user_id_v1': orderUser.id,
        });

        final auth = AuthProvider();
        await auth.initialize();
        final provider = CollectionProvider();
        await provider.initialize();
        provider.setCurrentUser(orderUser);
        addTearDown(auth.dispose);
        addTearDown(provider.dispose);

        // Outside 50m (~500m away) -> auto On-Location switch must be OFF
        LocationTrackingService().setMockLivePosition(18.76100, 73.85500);

        tester.view.physicalSize = const Size(430, 932);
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
                shop: store,
                selectedDate: DateTime.now(),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Tap No Order / Cart -> shows Summary with auto On-Location OFF (not at store)
        await tester.tap(find.text('No Order / Cart'));
        await tester.pumpAndSettle();

        final onLocSwitchOff = tester.widget<Switch>(
          find.byKey(const ValueKey('on_location_auto_switch')),
        );
        expect(onLocSwitchOff.value, isFalse);
        expect(find.textContaining('Not at store'), findsOneWidget);

        // Move inside 50m (~22m away) -> switch automatically turns ON
        LocationTrackingService().setMockLivePosition(18.75670, 73.85500);
        await tester.pumpAndSettle();
        final onLocSwitchOn = tester.widget<Switch>(
          find.byKey(const ValueKey('on_location_auto_switch')),
        );
        expect(onLocSwitchOn.value, isTrue);

        // Open Reason for Not Ordering -> strictly 5 exact reasons
        await tester.tap(find.byKey(const ValueKey('select_no_order_reason_btn')));
        await tester.pumpAndSettle();
        expect(SalesOrderModel.kNoOrderReasons, hasLength(5));
        for (final r in SalesOrderModel.kNoOrderReasons) {
          expect(find.text(r), findsOneWidget);
        }
        expect(find.text('I was Unable to sell'), findsNothing);
        expect(find.text('CDG sale'), findsNothing);

        // Choose 'Outlet closed' & save No Order
        await tester.tap(find.text('Outlet closed'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('no_order_submit_btn')));
        await tester.pumpAndSettle();

        expect(provider.salesOrders.length, equals(1));
        final savedNoOrder = provider.salesOrders.first;
        expect(savedNoOrder.isNoOrder, isTrue);
        expect(savedNoOrder.status, equals('No Order'));
        expect(savedNoOrder.noOrderReason, equals('Outlet closed'));
        expect(savedNoOrder.visitedOnLocation, isTrue);

        // Billing ERP ignores 'No Order' visits
        provider.setCurrentUser(adminUser);
        await auth.login(adminUser.phone, 'admin123');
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
        expect(find.textContaining('NOORD-'), findsNothing);

        // SuperAdmin AllOrdersScreen shows salesman filter with No Order reason & GPS verification
        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: auth),
              ChangeNotifierProvider.value(value: provider),
            ],
            child: MaterialApp(
              home: AllOrdersScreen(initialStaffName: orderUser.plainName),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Sadanand Traders'), findsWidgets);
        expect(find.text('No Order'), findsWidgets);
        expect(find.text('Reason: Outlet closed'), findsOneWidget);
        expect(find.textContaining('On Location'), findsOneWidget);

        // OrderDashboardScreen Route Map does NOT crash on URL-only shops
        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: auth),
              ChangeNotifierProvider.value(value: provider),
            ],
            child: const MaterialApp(home: OrderDashboardScreen()),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Route Map'));
        await tester.pumpAndSettle();
        expect(find.text('Url Map Store'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'ERP List of Orders to Bill cancels booked order and notifies Salesman OrderDashboardScreen',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final route = RouteModel(id: 'r_erp_cancel', name: 'CHAKAN');
        final shop = ShopModel(
          id: 's_erp_cancel',
          name: 'Javed Kirana',
          address: 'Chakan',
          mobileNumber: '9822001199',
          routeId: route.id,
          routeName: route.name,
        );
        final today = DateTime.now();
        final salesmanUser = UserModel.getInitialUsers().firstWhere(
          (u) => u.isOrder || u.isSalesman,
        );
        final officeUser = UserModel.getInitialUsers().firstWhere(
          (u) => u.isOffice,
        );

        final bookedOrder = SalesOrderModel(
          id: 'ord_erp_cancel_1',
          orderNumber: 'ORD-261218-9001',
          firm: OrderCatalogService.purva,
          routeId: route.id,
          routeName: route.name,
          shopId: shop.id,
          shopName: shop.name,
          shopMobile: shop.mobileNumber,
          salesmanName: salesmanUser.plainName,
          orderDate: today,
          items: [
            OrderItem(
              productId: 'p_fena_erp_cancel',
              productName: 'Fena Soap',
              company: 'Fena',
              category: 'Home Care',
              packing: 'Rs.10',
              rate: 10.0,
              quantity: 5,
              cases: 0,
              units: 5,
              unitsPerCase: 60,
            ),
          ],
          totalAmount: 50.0,
          totalQuantity: 5,
        );

        SharedPreferences.setMockInitialValues({
          'app_sample_data_initialized_v1': true,
          'app_routes_v1': <String>[jsonEncode(route.toJson())],
          'app_shops_v1': <String>[jsonEncode(shop.toJson())],
        });
        final auth = AuthProvider();
        await auth.initialize();
        await auth.login(officeUser.phone, officeUser.password);

        final provider = CollectionProvider();
        await provider.initialize();
        addTearDown(provider.dispose);
        await provider.addSalesOrder(bookedOrder);

        // 1. Office Staff cancels the order directly from ERP -> Order -> Bill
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

        final cancelTag = find.byKey(
          ValueKey('order_to_bill_cancel_${bookedOrder.id}'),
        );
        expect(cancelTag, findsOneWidget);
        await tester.tap(cancelTag);
        await tester.pumpAndSettle();

        expect(
          find.text('Cancel Order #${bookedOrder.orderNumber}?'),
          findsOneWidget,
        );
        await tester.tap(find.widgetWithText(ElevatedButton, 'Cancel Order'));
        await tester.pumpAndSettle();

        final updated = provider.salesOrders.firstWhere(
          (o) => o.id == bookedOrder.id,
        );
        expect(updated.status, equals('Cancelled'));
        expect(updated.notes, contains('Cancelled by'));

        // Cancelled filter chip shows the cancelled order in ERP List of Orders to Bill
        await tester.tap(find.text('Cancelled'));
        await tester.pumpAndSettle();
        expect(
          find.text('${shop.name} • #${bookedOrder.orderNumber}'),
          findsOneWidget,
        );

        // 2. Salesman opens OrderDashboardScreen and sees Cancelled status on both Retailers and Transactions tabs
        final assignedSalesman = salesmanUser.copyWith(
          assignedRouteIds: [route.id],
        );
        await auth.saveUser(assignedSalesman);
        await auth.login(assignedSalesman.phone, assignedSalesman.password);
        provider.setCurrentUser(auth.currentUser);
        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: auth),
              ChangeNotifierProvider.value(value: provider),
            ],
            child: const MaterialApp(home: OrderDashboardScreen()),
          ),
        );
        await tester.pumpAndSettle();

        // Pending outlet banner tells salesman the order was cancelled & can be re-booked
        expect(
          find.byKey(ValueKey('shop_cancelled_order_banner_${shop.id}')),
          findsOneWidget,
        );
        expect(
          find.text('Order #${bookedOrder.orderNumber} Cancelled'),
          findsOneWidget,
        );

        // Transactions / Orders tab displays the cancelled card and Cancelled filter chip
        await tester.tap(find.text('Transactions (0)'));
        await tester.pumpAndSettle();
        expect(
          find.byKey(ValueKey('salesman_txn_order_${bookedOrder.id}')),
          findsOneWidget,
        );
        expect(find.textContaining('Cancelled by'), findsOneWidget);

        await tester.tap(
          find.descendant(
            of: find.byType(SingleChildScrollView),
            matching: find.text('Cancelled'),
          ).last,
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(ValueKey('salesman_txn_order_${bookedOrder.id}')),
          findsOneWidget,
        );
      },
    );
  });
}
