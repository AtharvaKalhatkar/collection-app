import 'dart:convert';

import 'package:daily_collection_app/models/collection_model.dart';
import 'package:daily_collection_app/models/location_timeline_entry.dart';
import 'package:daily_collection_app/models/order_model.dart';
import 'package:daily_collection_app/models/pending_bill_model.dart';
import 'package:daily_collection_app/models/route_model.dart';
import 'package:daily_collection_app/models/shop_model.dart';
import 'package:daily_collection_app/models/user_model.dart';
import 'package:daily_collection_app/providers/auth_provider.dart';
import 'package:daily_collection_app/providers/collection_provider.dart';
import 'package:daily_collection_app/screens/add_pending_bill_screen.dart';
import 'package:daily_collection_app/screens/admin_products_screen.dart';
import 'package:daily_collection_app/screens/all_orders_screen.dart';
import 'package:daily_collection_app/screens/cash_handover_screen.dart';
import 'package:daily_collection_app/screens/collections_list_screen.dart';
import 'package:daily_collection_app/screens/driver_dashboard_screen.dart';
import 'package:daily_collection_app/screens/live_staff_locations_screen.dart';
import 'package:daily_collection_app/screens/main_navigation_shell.dart';
import 'package:daily_collection_app/screens/make_collection_screen.dart';
import 'package:daily_collection_app/screens/order_dashboard_screen.dart';
import 'package:daily_collection_app/screens/orders_screen.dart';
import 'package:daily_collection_app/screens/outlet_order_booking_screen.dart';
import 'package:daily_collection_app/screens/pending_bills_list_screen.dart';
import 'package:daily_collection_app/screens/profile_screen.dart';
import 'package:daily_collection_app/screens/record_collection_screen.dart';
import 'package:daily_collection_app/screens/routes_shops_screen.dart';
import 'package:daily_collection_app/screens/statement_screen.dart';
import 'package:daily_collection_app/screens/vehicle_collection_screen.dart';
import 'package:daily_collection_app/utils/theme.dart';
import 'package:daily_collection_app/widgets/payment_receipt_dialog.dart';
import 'package:daily_collection_app/widgets/split_payment_sheet.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<({AuthProvider auth, CollectionProvider collection, ShopModel shop, UserModel admin, UserModel salesman})>
      seedTestState({bool asSuperAdmin = true}) async {
    final admin = UserModel(
      id: 'u_admin',
      phone: '9921977636',
      name: 'Super Admin',
      role: UserRole.superAdmin,
      password: 'p',
    );
    final salesman = UserModel(
      id: 'u_akash',
      phone: '9000000001',
      name: 'Akash Shinde',
      role: UserRole.salesman,
      password: 'p',
      assignedRouteIds: const ['r1'],
      latitude: 18.7560,
      longitude: 73.8550,
      locationUpdatedAt: DateTime.now(),
      locationLandmark: 'Pune - Nashik Hwy, Chakan',
    );
    final route = RouteModel(id: 'r1', name: 'Chakan Industrial Beat');
    final shop = ShopModel(
      id: 's1',
      name: 'Tushar Provision Stores',
      routeId: 'r1',
      routeName: 'Chakan Industrial Beat',
      mobileNumber: '9822001122, 9822003344',
      address: 'Manik Chowk, Chakan MIDC',
      latitude: 18.7565,
      longitude: 73.8555,
    );
    final prod = CatalogProduct(
      id: 'prod_1',
      name: 'Santoor White Soap 100g Family Pack',
      company: 'Wipro',
      category: 'Personal Care',
      subcategory: 'Soaps',
      firm: 'Purva Enterprises',
      packing: '100g',
      unitsPerCase: 24,
      defaultUnit: 'Pcs',
      rate: 32.5,
      scheme: '10+1 Free',
      stock: 48,
    );
    final tl = LocationTimelineEntry(
      id: 'tl_1',
      userId: salesman.id,
      staffName: salesman.name,
      staffRole: 'salesman',
      timestamp: DateTime.now().subtract(const Duration(minutes: 20)),
      latitude: 18.7560,
      longitude: 73.8550,
      landmark: 'Manik Chowk, Chakan',
      eventType: 'orderBooked',
      details: 'Order #ORD-10 (2 CS)',
      shopName: shop.name,
      routeName: route.name,
    );

    SharedPreferences.setMockInitialValues({
      'app_sample_data_initialized_v1': true,
      'app_users_cache_v1': jsonEncode([admin.toJson(), salesman.toJson()]),
      'current_logged_in_user_id_v1': asSuperAdmin ? admin.id : salesman.id,
      'app_routes_v1': [jsonEncode(route.toJson())],
      'app_shops_v1': [jsonEncode(shop.toJson())],
      'app_custom_products_v1': [jsonEncode(prod.toJson())],
      'app_location_timeline_v1': [jsonEncode(tl.toJson())],
    });

    final auth = AuthProvider();
    final collection = CollectionProvider();
    await auth.initialize();
    await collection.initialize();
    return (auth: auth, collection: collection, shop: shop, admin: admin, salesman: salesman);
  }

  Future<List<FlutterErrorDetails>> runCapturingErrors(
    WidgetTester tester,
    Future<void> Function() action,
  ) async {
    final errors = <FlutterErrorDetails>[];
    final previous = FlutterError.onError;
    FlutterError.onError = (details) {
      errors.add(details);
    };
    try {
      await action();
    } finally {
      FlutterError.onError = previous;
    }
    return errors;
  }

  Widget wrapApp({
    required AuthProvider auth,
    required CollectionProvider collection,
    required Widget home,
    EdgeInsets padding = EdgeInsets.zero,
    double textScale = 1.0,
  }) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: auth),
        ChangeNotifierProvider.value(value: collection),
      ],
      child: Builder(
        builder: (context) => MaterialApp(
          theme: AppTheme.lightTheme,
          builder: (ctx, child) {
            final mq = MediaQuery.of(ctx);
            return MediaQuery(
              data: mq.copyWith(
                padding: padding,
                viewPadding: padding,
                textScaler: TextScaler.linear(textScale),
              ),
              child: child ?? const SizedBox.shrink(),
            );
          },
          home: home,
        ),
      ),
    );
  }

  group('Responsive Multi-Device & Anti-Overlap Audit Tests', () {
    testWidgets('MainNavigationShell adapts across 320px phone, 360px phone, 780x360 landscape, and 1280px desktop without overflow',
        (tester) async {
      final state = await seedTestState();

      final viewports = <({String name, Size size, EdgeInsets padding, double scale, bool expectRail})>[
        (
          name: 'Small Phone 320x568',
          size: const Size(320, 568),
          padding: const EdgeInsets.only(top: 24, bottom: 16),
          scale: 1.15,
          expectRail: false,
        ),
        (
          name: 'Android Phone 360x780',
          size: const Size(360, 780),
          padding: const EdgeInsets.only(top: 28, bottom: 24),
          scale: 1.15,
          expectRail: false,
        ),
        (
          name: 'Landscape Phone 780x360',
          size: const Size(780, 360),
          padding: EdgeInsets.zero,
          scale: 1.0,
          expectRail: false,
        ),
        (
          name: 'Desktop 1280x800',
          size: const Size(1280, 800),
          padding: EdgeInsets.zero,
          scale: 1.0,
          expectRail: true,
        ),
      ];

      for (final vp in viewports) {
        tester.view.physicalSize = vp.size;
        tester.view.devicePixelRatio = 1.0;

        final errors = await runCapturingErrors(tester, () async {
          await tester.pumpWidget(
            wrapApp(
              auth: state.auth,
              collection: state.collection,
              home: const MainNavigationShell(),
              padding: vp.padding,
              textScale: vp.scale,
            ),
          );
          await tester.pumpAndSettle();
        });

        expect(errors, isEmpty, reason: 'Layout error at ${vp.name}: ${errors.map((e) => e.exceptionAsString()).join('\n')}');
        if (vp.expectRail) {
          expect(find.byType(NavigationRail), findsOneWidget, reason: '${vp.name} should show NavigationRail');
          expect(find.byType(NavigationBar), findsNothing, reason: '${vp.name} should hide mobile bottom NavigationBar');
        } else {
          expect(find.byType(NavigationBar), findsOneWidget, reason: '${vp.name} should show bottom NavigationBar');
        }
      }

      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    testWidgets('OutletOrderBookingScreen removes overlapping FAB and avoids card/bottom-bar collisions on 360px & 320px phones',
        (tester) async {
      final state = await seedTestState(asSuperAdmin: false);
      tester.view.physicalSize = const Size(360, 740);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final errors = await runCapturingErrors(tester, () async {
        await tester.pumpWidget(
          wrapApp(
            auth: state.auth,
            collection: state.collection,
            home: OutletOrderBookingScreen(
              shop: state.shop,
              selectedDate: DateTime(2026, 11, 27),
            ),
            padding: const EdgeInsets.only(top: 28, bottom: 20),
            textScale: 1.15,
          ),
        );
        await tester.pumpAndSettle();
      });

      expect(errors, isEmpty, reason: 'Overflow/layout error on OutletOrderBookingScreen: $errors');
      // Detached green square FAB over product cards must NOT exist anymore
      expect(find.byType(FloatingActionButton), findsNothing);
      // Integrated Cart/Review CTA lives inside bottom bar cleanly
      expect(find.byIcon(Icons.shopping_cart_outlined), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('order_company_header_Wipro')));
      await tester.pumpAndSettle();

      final cardFinder = find.text('Santoor White Soap 100g Family Pack');
      final cartBtnFinder = find.byIcon(Icons.shopping_cart_outlined);
      expect(cardFinder, findsOneWidget);
      final cardRect = tester.getRect(cardFinder);
      final cartRect = tester.getRect(cartBtnFinder);
      expect(cardRect.overlaps(cartRect), isFalse, reason: 'Product card and Cart CTA must never overlap');

      // Tap card -> enter quantity in modal CS box and switch to Submit Order tab at narrow 320px width
      await tester.tap(cardFinder);
      await tester.pumpAndSettle();
      final modalCsField = find
          .byWidgetPredicate(
            (w) =>
                w.key is ValueKey<String> &&
                (w.key as ValueKey<String>).value.startsWith('modal_cs_input_'),
          )
          .first;
      await tester.ensureVisible(modalCsField);
      await tester.enterText(modalCsField, '2');
      await tester.pumpAndSettle();
      final doneBtn = find.byKey(const ValueKey('order_detail_done'));
      await tester.ensureVisible(doneBtn);
      await tester.tap(doneBtn);
      await tester.pumpAndSettle();
      tester.view.physicalSize = const Size(320, 620);
      final submitErrors = await runCapturingErrors(tester, () async {
        await tester.tap(find.text('Review (1)'));
        await tester.pumpAndSettle();
      });
      expect(submitErrors, isEmpty, reason: 'Submit Order tab overflowed at 320px: $submitErrors');
      expect(find.widgetWithText(ElevatedButton, 'Submit Order'), findsOneWidget);
    });

    testWidgets('OrderDashboardScreen & RoutesShopsScreen collapse crowded AppBar actions cleanly on 360px phone',
        (tester) async {
      final state = await seedTestState();
      tester.view.physicalSize = const Size(360, 760);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      // OrderDashboardScreen
      final orderErrors = await runCapturingErrors(tester, () async {
        await tester.pumpWidget(
          wrapApp(
            auth: state.auth,
            collection: state.collection,
            home: const OrderDashboardScreen(),
            padding: const EdgeInsets.only(top: 24, bottom: 20),
          ),
        );
        await tester.pumpAndSettle();
      });
      expect(orderErrors, isEmpty);
      expect(find.text('RETAILER'), findsOneWidget);
      expect(find.byTooltip('More Options'), findsOneWidget);

      // RoutesShopsScreen
      final routesErrors = await runCapturingErrors(tester, () async {
        await tester.pumpWidget(
          wrapApp(
            auth: state.auth,
            collection: state.collection,
            home: const RoutesShopsScreen(),
            padding: const EdgeInsets.only(top: 24, bottom: 20),
          ),
        );
        await tester.pumpAndSettle();
      });
      expect(routesErrors, isEmpty);
      expect(find.text('Routes & Outlets'), findsOneWidget);
      expect(find.byTooltip('Route Options'), findsOneWidget);

      // AdminProductsScreen
      final adminProdErrors = await runCapturingErrors(tester, () async {
        await tester.pumpWidget(
          wrapApp(
            auth: state.auth,
            collection: state.collection,
            home: const AdminProductsScreen(),
            padding: const EdgeInsets.only(top: 24, bottom: 20),
          ),
        );
        await tester.pumpAndSettle();
      });
      expect(adminProdErrors, isEmpty);
    });

    testWidgets('LiveStaffLocationsScreen prevents map FAB / selected card overlap across portrait & short landscape phones',
        (tester) async {
      final state = await seedTestState();
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      // 1. Ultra-narrow 320px portrait timeline stacks date+staff cleanly without overflow
      tester.view.physicalSize = const Size(320, 600);
      final narrowErrors = await runCapturingErrors(tester, () async {
        await tester.pumpWidget(
          wrapApp(
            auth: state.auth,
            collection: state.collection,
            home: const LiveStaffLocationsScreen(initialStaffName: 'Akash Shinde'),
            padding: const EdgeInsets.only(top: 24, bottom: 20),
            textScale: 1.15,
          ),
        );
        await tester.pumpAndSettle();
      });
      expect(narrowErrors, isEmpty, reason: 'Narrow timeline error: $narrowErrors');
      expect(find.text('All Staff'), findsNothing);

      // 2. Landscape phone (780x360) Live Map with selected staff card -> zero overlap between search, FABs, and card
      tester.view.physicalSize = const Size(780, 360);
      final mapErrors = await runCapturingErrors(tester, () async {
        await tester.pumpWidget(
          wrapApp(
            auth: state.auth,
            collection: state.collection,
            home: const LiveStaffLocationsScreen(
              key: ValueKey('landscape_map_audit'),
              initialTabIndex: 1,
              initialStaffName: 'Akash Shinde',
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 250));

        // Tap quick staff chip to open bottom staff card
        final chip = find.byKey(const ValueKey('map_staff_chip_u_akash'));
        expect(chip, findsOneWidget);
        await tester.tap(chip);
        await tester.pump(const Duration(milliseconds: 250));
      });
      expect(mapErrors, isEmpty, reason: 'Landscape map overlay error: $mapErrors');

      final searchRect = tester.getRect(find.byType(TextField).first);
      final fitStaffRect = tester.getRect(find.byTooltip('Fit All Live Staff'));
      final timelineBtnRect = tester.getRect(find.widgetWithText(ElevatedButton, 'Timeline'));
      expect(searchRect.overlaps(fitStaffRect), isFalse, reason: 'Map search bar must not overlap zoom/fit buttons');
      expect(fitStaffRect.overlaps(timelineBtnRect), isFalse, reason: 'Map buttons must sit above selected staff card');
    });

    testWidgets('Google Maps only (no Apple Map) supports smooth 2-finger pinch zoom and trackpad scale zoom across mobile map regions',
        (tester) async {
      final state = await seedTestState();
      tester.view.physicalSize = const Size(400, 820);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      // 1. LiveStaffLocationsScreen Live Map
      await tester.pumpWidget(
        wrapApp(
          auth: state.auth,
          collection: state.collection,
          home: const LiveStaffLocationsScreen(
            initialTabIndex: 1,
            initialStaffName: 'Akash Shinde',
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 250));

      expect(find.text('Map'), findsOneWidget);
      expect(find.text('Sat'), findsOneWidget);
      expect(find.text('Apple'), findsNothing);
      expect(find.text('Apple Maps'), findsNothing);

      final liveMapWidget = tester.widget<FlutterMap>(find.byType(FlutterMap));
      final liveCtrl = liveMapWidget.mapController!;
      final startLiveZoom = liveCtrl.camera.zoom;

      // Two-finger pinch-out on lower-left open map region (previously blocked by Scrollable hit-shield)
      final p1 = TestPointer(1, PointerDeviceKind.touch);
      final p2 = TestPointer(2, PointerDeviceKind.touch);
      await tester.sendEventToBinding(p1.down(const Offset(110, 560)));
      await tester.sendEventToBinding(p2.down(const Offset(160, 560)));
      await tester.pump();
      await tester.sendEventToBinding(p1.move(const Offset(70, 560)));
      await tester.sendEventToBinding(p2.move(const Offset(240, 560)));
      await tester.pump();
      await tester.sendEventToBinding(p1.move(const Offset(40, 560)));
      await tester.sendEventToBinding(p2.move(const Offset(290, 560)));
      await tester.pump();
      await tester.sendEventToBinding(p1.up());
      await tester.sendEventToBinding(p2.up());
      await tester.pump();

      expect(liveCtrl.camera.zoom, greaterThan(startLiveZoom + 0.3));

      // Browser trackpad PointerScaleEvent pinch-to-zoom also zooms smoothly
      final afterPinchZoom = liveCtrl.camera.zoom;
      await tester.sendEventToBinding(
        const PointerScaleEvent(
          position: Offset(180, 400),
          scale: 1.5,
        ),
      );
      await tester.pump();
      expect(liveCtrl.camera.zoom, greaterThan(afterPinchZoom + 0.3));
    });

    testWidgets(
        'Cash Counter, Vehicle, Profile, Driver, Collection, Statement, Split Payment & Orders fit 360px/320px phones without overflow',
        (tester) async {
      final state = await seedTestState();
      final today = DateTime.now();
      final bill = PendingBillModel(
        id: 'pb_audit_1',
        businessName: 'Purva Enterprises',
        routeId: 'r1',
        routeName: state.shop.routeName,
        shopId: state.shop.id,
        shopName: 'Shri Mahalaxmi Super Market & General Stores Chakan',
        invoiceDate: today,
        deliveryDate: today,
        billNumber: 'PE-2612-9001',
        totalAmount: 145680.50,
        collectedAmount: 45000.00,
        status: 'partial',
      );
      await state.collection.addPendingBill(bill);
      await state.collection.addCollection(
        CollectionModel(
          id: 'col_audit_1',
          businessName: 'Purva Enterprises',
          shopId: state.shop.id,
          shopName: bill.shopName,
          routeId: 'r1',
          routeName: state.shop.routeName,
          billNumber: bill.billNumber,
          billAmount: bill.totalAmount,
          collectedAmount: 45000.00,
          balanceRemaining: 100680.50,
          paymentMode: PaymentMode.cheque,
          bankName: 'HDFC Corporate Banking Ltd',
          salesmanName: 'Akash Shinde',
          collectedAt: today,
        ),
      );
      await state.collection.saveBookingOrdersByFirm(
        SalesOrderModel(
          id: 'ord_audit_1',
          orderNumber: 'ORD-261218-9901',
          firm: 'Purva Enterprises',
          routeId: 'r1',
          routeName: state.shop.routeName,
          shopId: state.shop.id,
          shopName: bill.shopName,
          shopMobile: state.shop.mobileNumber,
          salesmanName: 'Akash Shinde',
          orderDate: today,
          totalAmount: 12540.00,
          totalQuantity: 48,
          items: [
            OrderItem(
              productId: 'prod_1',
              productName: 'Santoor White Soap 100g Family Pack',
              company: 'Wipro',
              category: 'Personal Care',
              subcategory: 'Soaps',
              packing: '100g',
              rate: 32.5,
              quantity: 48,
              unit: 'Pcs',
              cases: 2,
              units: 0,
              unitsPerCase: 24,
            ),
          ],
        ),
      );

      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      // 1. CashHandoverScreen minimal layout & fit at 320px width
      tester.view.physicalSize = const Size(320, 680);
      final cashErrors = await runCapturingErrors(tester, () async {
        await tester.pumpWidget(
          wrapApp(
            auth: state.auth,
            collection: state.collection,
            home: CashHandoverScreen(initialDate: today),
            padding: const EdgeInsets.only(top: 24, bottom: 20),
            textScale: 1.15,
          ),
        );
        await tester.pumpAndSettle();
      });
      expect(cashErrors, isEmpty, reason: 'CashHandoverScreen overflowed: $cashErrors');
      expect(find.text('CASH COUNT'), findsOneWidget);
      expect(find.text('Cash Notes'), findsOneWidget);
      expect(find.textContaining('Count physical notes in hand'), findsNothing);
      expect(find.textContaining('Variance / Difference'), findsNothing);
      expect(find.text('Cash Denomination Counter'), findsNothing);

      // 2. All key mobile screens at 360x760 with textScale 1.15
      tester.view.physicalSize = const Size(360, 760);
      final screens = <({String name, Widget widget})>[
        (name: 'VehicleCollectionScreen', widget: const VehicleCollectionScreen()),
        (name: 'ProfileScreen', widget: const ProfileScreen()),
        (name: 'DriverDashboardScreen', widget: const DriverDashboardScreen()),
        (name: 'PendingBillsListScreen', widget: const PendingBillsListScreen()),
        (
          name: 'MakeCollectionScreen',
          widget: MakeCollectionScreen(initialPendingBillId: bill.id),
        ),
        (
          name: 'RecordCollectionScreen',
          widget: RecordCollectionScreen(
            initialShopId: state.shop.id,
            initialBillNumber: bill.billNumber,
            initialBillTotal: bill.totalAmount,
            initialBalanceDue: bill.balanceDue,
            initialBusiness: bill.businessName,
          ),
        ),
        (name: 'CollectionsListScreen', widget: const CollectionsListScreen()),
        (name: 'StatementScreen', widget: const StatementScreen()),
        (name: 'AddPendingBillScreen', widget: const AddPendingBillScreen()),
        (name: 'OrdersScreen', widget: const OrdersScreen()),
        (name: 'AllOrdersScreen', widget: const AllOrdersScreen()),
        (
          name: 'SplitPaymentEntryForm',
          widget: Scaffold(
            body: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: SplitPaymentEntryForm(
                billTotal: bill.totalAmount,
                balanceDue: bill.balanceDue,
                firmName: bill.businessName,
                allowZeroCredit: true,
                showCashCounter: true,
                onSubmit: (_) async {},
              ),
            ),
          ),
        ),
      ];

      for (final entry in screens) {
        final screenErrors = await runCapturingErrors(tester, () async {
          await tester.pumpWidget(
            KeyedSubtree(
              key: ValueKey('audit_${entry.name}'),
              child: wrapApp(
                auth: state.auth,
                collection: state.collection,
                home: entry.widget,
                padding: const EdgeInsets.only(top: 24, bottom: 20),
                textScale: 1.15,
              ),
            ),
          );
          await tester.pumpAndSettle();
        });
        expect(
          screenErrors,
          isEmpty,
          reason: '${entry.name} threw layout/overflow error at 360px (1.15x scale): ${screenErrors.map((e) => e.exceptionAsString()).join('\n')}',
        );
      }
    });

    testWidgets(
        'Mobile 360x760 w/ Android nav bar: AllOrdersScreen scrolls filter header out of view (EN hides Marathi route) & PaymentReceiptDialog Done clears bottom inset',
        (tester) async {
      tester.view.physicalSize = const Size(360, 760);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      const mobilePadding = EdgeInsets.only(top: 24, bottom: 48);

      final admin = UserModel(
        id: 'u_admin',
        phone: '9921977636',
        name: 'Super Admin',
        role: UserRole.superAdmin,
        password: 'p',
      );
      final salesman = UserModel(
        id: 'u_akash',
        phone: '9000000001',
        name: 'Akash Shinde',
        role: UserRole.salesman,
        password: 'p',
      );
      final route = RouteModel(id: 'r_mr', name: 'पाबळ रोड');
      final shop = ShopModel(
        id: 's_mr',
        name: 'श्री महावीर ट्रेडर्स',
        routeId: route.id,
        routeName: route.name,
        mobileNumber: '9822001122',
        address: 'Main Road',
      );
      final now = DateTime.now();
      final orders = [
        for (int i = 1; i <= 5; i++)
          SalesOrderModel(
            id: 'ord_scroll_$i',
            orderNumber: 'ORD-S$i',
            firm: 'Purva Enterprises',
            routeId: route.id,
            routeName: route.name,
            shopId: shop.id,
            shopName: shop.name,
            shopMobile: shop.mobileNumber,
            salesmanName: 'Akash Shinde',
            orderDate: now.subtract(Duration(minutes: i * 5)),
            items: [
              OrderItem(
                productId: 'p1',
                productName: 'Santoor Soap',
                company: 'Wipro',
                category: 'Personal Care',
                packing: '100g',
                rate: 32.5,
                quantity: 2,
                cases: 1,
                units: 0,
              ),
            ],
            totalAmount: 1000.0 * i,
            totalQuantity: 2,
            status: 'Booked',
          ),
      ];

      SharedPreferences.setMockInitialValues({
        'app_sample_data_initialized_v1': true,
        'app_users_cache_v1': jsonEncode([admin.toJson(), salesman.toJson()]),
        'current_logged_in_user_id_v1': admin.id,
        'app_routes_v1': [jsonEncode(route.toJson())],
        'app_shops_v1': [jsonEncode(shop.toJson())],
        'app_sales_orders_v1': orders.map((o) => jsonEncode(o.toJson())).toList(),
      });

      final auth = AuthProvider();
      final collection = CollectionProvider();
      await auth.initialize();
      await collection.initialize();
      await collection.setPreferEnglishOutlets(true);
      addTearDown(collection.dispose);
      addTearDown(auth.dispose);

      final scrollErrors = await runCapturingErrors(tester, () async {
        await tester.pumpWidget(
          wrapApp(
            auth: auth,
            collection: collection,
            home: const AllOrdersScreen(),
            padding: mobilePadding,
          ),
        );
        await tester.pumpAndSettle();
      });
      expect(scrollErrors, isEmpty);

      // English mode is active: raw Devanagari route 'पाबळ रोड' should not leak on order cards
      expect(find.textContaining('पाबळ'), findsNothing);

      final firmsChipFinder = find.text('All Firms');
      expect(firmsChipFinder, findsOneWidget);
      final beforeTop = tester.getTopLeft(firmsChipFinder).dy;

      // Drag upward inside CustomScrollView to scroll filter header up & free full height for order cards
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -340));
      await tester.pumpAndSettle();

      if (firmsChipFinder.evaluate().isNotEmpty) {
        final afterTop = tester.getTopLeft(firmsChipFinder).dy;
        expect(afterTop, lessThan(beforeTop));
      }

      // Now verify PaymentReceiptDialog Done / Skip button sits cleanly above the 48px Android nav bar
      final dialogErrors = await runCapturingErrors(tester, () async {
        await tester.pumpWidget(
          wrapApp(
            auth: auth,
            collection: collection,
            padding: mobilePadding,
            textScale: 1.15,
            home: Scaffold(
              body: Builder(
                builder: (ctx) => Center(
                  child: ElevatedButton(
                    key: const Key('open_receipt_test_btn'),
                    onPressed: () {
                      PaymentReceiptDialog.show(
                        ctx,
                        customerName: 'Shree Sai Medical',
                        customerMobile: '9822001234',
                        firmName: 'Purva Enterprises',
                        billNo: 'P',
                        billTotal: 402,
                        amountCollected: 200,
                        balanceRemaining: 202,
                        paymentMode: PaymentMode.upi,
                        salesmanName: 'Akash Shinde',
                        collectionDate: now,
                      );
                    },
                    child: const Text('Show Receipt'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('open_receipt_test_btn')));
        await tester.pumpAndSettle();
      });
      expect(
        dialogErrors,
        isEmpty,
        reason: 'PaymentReceiptDialog threw layout error: ${dialogErrors.map((e) => e.exceptionAsString()).join('\n')}',
      );

      final doneBtnFinder = find.byKey(
        const ValueKey('payment_receipt_done_btn'),
      );
      expect(doneBtnFinder, findsOneWidget);
      final doneBottom = tester.getBottomRight(doneBtnFinder).dy;
      expect(doneBottom, lessThanOrEqualTo(760.0 - 48.0));

      await tester.tap(doneBtnFinder);
      await tester.pumpAndSettle();
      expect(doneBtnFinder, findsNothing);
    });
  });
}
