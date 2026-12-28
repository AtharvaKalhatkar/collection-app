import 'dart:convert';

import 'package:daily_collection_app/models/collection_model.dart';
import 'package:daily_collection_app/models/payment_mode.dart';
import 'package:daily_collection_app/models/pending_bill_model.dart';
import 'package:daily_collection_app/models/route_model.dart';
import 'package:daily_collection_app/models/shop_model.dart';
import 'package:daily_collection_app/models/user_model.dart';
import 'package:daily_collection_app/providers/auth_provider.dart';
import 'package:daily_collection_app/providers/collection_provider.dart';
import 'package:daily_collection_app/screens/cash_handover_screen.dart';
import 'package:daily_collection_app/screens/collections_list_screen.dart';
import 'package:daily_collection_app/screens/make_collection_screen.dart';
import 'package:daily_collection_app/screens/record_collection_screen.dart';
import 'package:daily_collection_app/services/location_tracking_service.dart';
import 'package:daily_collection_app/widgets/erp_receipt_collection_panel.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('All logins cash counter & Admin/Billing note visibility', () {
    testWidgets(
      'MakeCollectionScreen opens cash counter on Cash, enforces notes, saves denominations, and shows notes in Super Admin Ledger/Details/Staff Reports',
      (tester) async {
        tester.view.physicalSize = const Size(412, 915);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final superAdmin = UserModel.getInitialUsers().firstWhere(
          (u) => u.isSuperAdmin,
        );
        final route = RouteModel(id: 'r_cc_1', name: 'Market Yard');
        final collectionStaff = UserModel(
          id: 'u_coll_notes',
          name: 'Ravi Collector',
          phone: '9000011111',
          password: 'pass',
          role: UserRole.collection,
          assignedRouteIds: [route.id],
        );
        final shop = ShopModel(
          id: 's_cc_1',
          name: 'Mahalaxmi Kirana',
          address: 'Main Road',
          mobileNumber: '9822001122',
          routeId: route.id,
          routeName: route.name,
        );
        final now = DateTime.now();
        final bill = PendingBillModel(
          id: 'pb_cc_1',
          businessName: 'Purva Enterprises',
          routeId: route.id,
          routeName: route.name,
          shopId: shop.id,
          shopName: shop.name,
          invoiceDate: now,
          deliveryDate: now,
          billNumber: 'PE-501',
          totalAmount: 1200,
        );

        SharedPreferences.setMockInitialValues({
          'app_sample_data_initialized_v1': true,
          'app_users_cache_v1': jsonEncode([
            superAdmin.toJson(),
            collectionStaff.toJson(),
          ]),
          'current_logged_in_user_id_v1': collectionStaff.id,
          'app_routes_v1': [jsonEncode(route.toJson())],
          'app_shops_v1': [jsonEncode(shop.toJson())],
          'app_pending_bills_v1': [jsonEncode(bill.toJson())],
          'app_collections_v1': const <String>[],
        });
        LocationTrackingService().setMockLivePosition(null, null);
        addTearDown(
          () => LocationTrackingService().setMockLivePosition(null, null),
        );

        final auth = AuthProvider();
        final provider = CollectionProvider();
        await auth.initialize();
        await provider.initialize();
        provider.setCurrentUser(collectionStaff);
        provider.updateProfile(
          name: collectionStaff.name,
          phone: collectionStaff.phone,
          role: collectionStaff.roleDisplayName,
        );
        addTearDown(auth.dispose);
        addTearDown(provider.dispose);

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: auth),
              ChangeNotifierProvider.value(value: provider),
            ],
            child: MaterialApp(
              key: const ValueKey('test_make_coll_app'),
              home: MakeCollectionScreen(
                initialBusiness: bill.businessName,
                initialRouteId: bill.routeId,
                initialPendingBillId: bill.id,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Cash is selected by default -> Cash counter is visible
        expect(
          find.byKey(const ValueKey('make_coll_cash_counter')),
          findsOneWidget,
        );

        // Attempting to save Cash without entering note counts is blocked
        final saveBtn = find.byKey(const ValueKey('make_coll_save_btn'));
        await tester.ensureVisible(saveBtn);
        await tester.pumpAndSettle();
        await tester.tap(saveBtn);
        await tester.pumpAndSettle();
        expect(provider.collections, isEmpty);
        expect(
          find.text('Enter cash note or coin counts before saving'),
          findsOneWidget,
        );
        await tester.pump(const Duration(seconds: 5));
        await tester.pumpAndSettle();

        // Enter 2x₹500 + 1x₹200 = ₹1,200
        final n500 = find.byKey(
          const ValueKey('make_coll_cash_denomination_count_500'),
        );
        final n200 = find.byKey(
          const ValueKey('make_coll_cash_denomination_count_200'),
        );
        await tester.ensureVisible(n500);
        await tester.pumpAndSettle();
        await tester.enterText(n500, '2');
        await tester.enterText(n200, '1');
        await tester.pumpAndSettle();

        expect(
          tester
              .widget<TextFormField>(
                find.byKey(const ValueKey('make_coll_amount_input')),
              )
              .controller
              ?.text,
          '1200',
        );

        await tester.ensureVisible(saveBtn);
        await tester.pumpAndSettle();
        await tester.tap(saveBtn);
        await tester.pumpAndSettle();

        if (find.text('Done / Skip').evaluate().isNotEmpty) {
          await tester.tap(find.text('Done / Skip'));
          await tester.pumpAndSettle();
        }

        expect(provider.collections.length, 1);
        final saved = provider.collections.first;
        expect(saved.paymentMode, PaymentMode.cash);
        expect(saved.collectedAmount, 1200);
        expect(saved.cashDenominations, {500: 2, 200: 1});

        // Super Admin views notes in Ledger (CollectionsListScreen), CollectionDetailsDialog, and Staff Reports (CashHandoverScreen)
        final loggedIn = await auth.login(
          superAdmin.phone,
          superAdmin.actualPassword,
        );
        expect(loggedIn, isTrue);
        provider.setCurrentUser(auth.currentUser);

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: auth),
              ChangeNotifierProvider.value(value: provider),
            ],
            child: const MaterialApp(
              key: ValueKey('test_admin_ledger_app'),
              home: CollectionsListScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.textContaining('Notes: ₹500×2, ₹200×1'), findsOneWidget);

        await tester.tap(find.byKey(ValueKey('ledger_card_${saved.id}')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('collection_cash_counter_details')),
          findsOneWidget,
        );
        expect(find.textContaining('2 × ₹500'), findsOneWidget);
        expect(find.textContaining('1 × ₹200'), findsOneWidget);

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: auth),
              ChangeNotifierProvider.value(value: provider),
            ],
            child: const MaterialApp(
              key: ValueKey('test_admin_handover_app'),
              home: CashHandoverScreen(initialBusiness: 'Purva Enterprises'),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final raviChip = find.byKey(
          const ValueKey('cash_counter_chip_Ravi Collector'),
        );
        expect(raviChip, findsOneWidget);
        await tester.tap(raviChip);
        await tester.pumpAndSettle();

        expect(
          tester
              .widget<TextField>(
                find.byKey(const ValueKey('cash_note_input_500')),
              )
              .controller
              ?.text,
          '2',
        );
        expect(
          tester
              .widget<TextField>(
                find.byKey(const ValueKey('cash_note_input_200')),
              )
              .controller
              ?.text,
          '1',
        );
      },
    );

    testWidgets(
      'RecordCollectionScreen shows cash counter on Cash and saves cashDenominations',
      (tester) async {
        tester.view.physicalSize = const Size(412, 915);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final route = RouteModel(id: 'r_rc_1', name: 'Station Road');
        final shop = ShopModel(
          id: 's_rc_1',
          name: 'Ganesh Stores',
          address: 'Station Road',
          mobileNumber: '9822003344',
          routeId: route.id,
          routeName: route.name,
        );

        SharedPreferences.setMockInitialValues({
          'app_sample_data_initialized_v1': true,
          'app_routes_v1': [jsonEncode(route.toJson())],
          'app_shops_v1': [jsonEncode(shop.toJson())],
          'app_collections_v1': const <String>[],
        });
        LocationTrackingService().setMockLivePosition(null, null);
        addTearDown(
          () => LocationTrackingService().setMockLivePosition(null, null),
        );

        final auth = AuthProvider();
        final provider = CollectionProvider();
        await auth.initialize();
        await provider.initialize();
        addTearDown(auth.dispose);
        addTearDown(provider.dispose);

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: auth),
              ChangeNotifierProvider.value(value: provider),
            ],
            child: MaterialApp(
              home: RecordCollectionScreen(
                initialShopId: shop.id,
                initialBillNumber: 'PE-777',
                initialBillTotal: 700,
                initialBalanceDue: 700,
                initialBusiness: 'Purva Enterprises',
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('record_coll_cash_counter')),
          findsOneWidget,
        );

        final n500 = find.byKey(
          const ValueKey('record_coll_cash_denomination_count_500'),
        );
        final n100 = find.byKey(
          const ValueKey('record_coll_cash_denomination_count_100'),
        );
        await tester.ensureVisible(n500);
        await tester.pumpAndSettle();
        await tester.enterText(n500, '1');
        await tester.enterText(n100, '2');
        await tester.pumpAndSettle();

        final submitBtn = find.text('Confirm & Save Entry');
        await tester.ensureVisible(submitBtn);
        await tester.pumpAndSettle();
        await tester.tap(submitBtn);
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pump(const Duration(milliseconds: 300));

        if (find.text('Done / Skip').evaluate().isNotEmpty) {
          await tester.tap(find.text('Done / Skip'));
          await tester.pump(const Duration(milliseconds: 300));
        }

        expect(provider.collections.length, 1);
        final saved = provider.collections.first;
        expect(saved.paymentMode, PaymentMode.cash);
        expect(saved.collectedAmount, 700);
        expect(saved.cashDenominations, {500: 1, 100: 2});
      },
    );

    testWidgets(
      'Billing ERP Receipt Collection opens cash counter on Cash, saves notes, and displays notes in Billing Register',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 820);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final officeUser = UserModel.getInitialUsers().firstWhere(
          (u) => u.isOffice,
        );
        final route = RouteModel(id: 'r_erp_cc', name: 'Pabal');
        final shop = ShopModel(
          id: 's_erp_cc',
          name: 'Kisan Mart',
          address: 'Pabal Chowk',
          mobileNumber: '9822112233',
          routeId: route.id,
          routeName: route.name,
        );
        final now = DateTime.now();
        final bill = PendingBillModel(
          id: 'pb_erp_cc',
          businessName: 'Purva Enterprises',
          routeId: route.id,
          routeName: route.name,
          shopId: shop.id,
          shopName: shop.name,
          invoiceDate: now,
          deliveryDate: now,
          billNumber: 'PE-901',
          totalAmount: 1000,
        );

        SharedPreferences.setMockInitialValues({
          'app_sample_data_initialized_v1': true,
          'app_users_cache_v1': jsonEncode([officeUser.toJson()]),
          'current_logged_in_user_id_v1': officeUser.id,
          'app_routes_v1': [jsonEncode(route.toJson())],
          'app_shops_v1': [jsonEncode(shop.toJson())],
          'app_pending_bills_v1': [jsonEncode(bill.toJson())],
          'app_collections_v1': const <String>[],
        });

        final auth = AuthProvider();
        final provider = CollectionProvider();
        await auth.initialize();
        await provider.initialize();
        provider.setCurrentUser(officeUser);
        addTearDown(auth.dispose);
        addTearDown(provider.dispose);

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: auth),
              ChangeNotifierProvider.value(value: provider),
            ],
            child: const MaterialApp(
              home: Scaffold(body: ErpReceiptCollectionPanel()),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Open F6 New Receipt Wizard -> Cash is selected by default
        await tester.tap(find.byKey(const ValueKey('erp_receipt_new_btn')));
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const ValueKey('receipt_wizard_bill_search')),
          'PE-901',
        );
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const ValueKey('receipt_wizard_accept_btn')),
        );
        await tester.pumpAndSettle();

        // Cash Counter bottom sheet opens for Cash receipt!
        expect(find.byKey(const ValueKey('split_cash_counter')), findsOneWidget);
        await tester.enterText(
          find.byKey(const ValueKey('cash_denomination_count_500')),
          '2',
        );
        await tester.pumpAndSettle();

        final modalSubmit = find
            .byKey(const ValueKey('split_payment_submit_btn'))
            .last;
        await tester.ensureVisible(modalSubmit);
        await tester.pumpAndSettle();
        await tester.tap(modalSubmit);
        await tester.pumpAndSettle();

        expect(find.text('Accept Receipt Voucher?'), findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();

        expect(provider.collections.length, 1);
        expect(provider.collections.first.cashDenominations, {500: 2});

        // Notes summary is immediately visible in Billing ERP Receipts Recorded list!
        expect(find.textContaining('Notes: ₹500×2'), findsOneWidget);
      },
    );

    testWidgets(
      'MakeCollectionScreen records ₹388 bill with ₹400 given and ₹12 return, displays return breakdown, and computes exact handover net',
      (tester) async {
        tester.view.physicalSize = const Size(412, 915);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final superAdmin = UserModel.getInitialUsers().firstWhere(
          (u) => u.isSuperAdmin,
        );
        final route = RouteModel(id: 'r_ret_1', name: 'Chakan');
        final staff = UserModel(
          id: 'u_ret_staff',
          name: 'Ravi Collector',
          phone: '9000011112',
          password: 'pass',
          role: UserRole.collection,
          assignedRouteIds: [route.id],
        );
        final shop = ShopModel(
          id: 's_ret_1',
          name: 'Laxmi Stores',
          address: 'Bazar Peth',
          mobileNumber: '9822001133',
          routeId: route.id,
          routeName: route.name,
        );
        final now = DateTime.now();
        final bill = PendingBillModel(
          id: 'pb_ret_388',
          businessName: 'Purva Enterprises',
          routeId: route.id,
          routeName: route.name,
          shopId: shop.id,
          shopName: shop.name,
          invoiceDate: now,
          deliveryDate: now,
          billNumber: 'PE-388',
          totalAmount: 388,
        );

        SharedPreferences.setMockInitialValues({
          'app_sample_data_initialized_v1': true,
          'app_users_cache_v1': jsonEncode([
            superAdmin.toJson(),
            staff.toJson(),
          ]),
          'current_logged_in_user_id_v1': staff.id,
          'app_routes_v1': [jsonEncode(route.toJson())],
          'app_shops_v1': [jsonEncode(shop.toJson())],
          'app_pending_bills_v1': [jsonEncode(bill.toJson())],
          'app_collections_v1': const <String>[],
        });
        LocationTrackingService().setMockLivePosition(null, null);
        addTearDown(
          () => LocationTrackingService().setMockLivePosition(null, null),
        );

        final auth = AuthProvider();
        final provider = CollectionProvider();
        await auth.initialize();
        await provider.initialize();
        provider.setCurrentUser(staff);
        provider.updateProfile(
          name: staff.name,
          phone: staff.phone,
          role: staff.roleDisplayName,
        );
        addTearDown(auth.dispose);
        addTearDown(provider.dispose);

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: auth),
              ChangeNotifierProvider.value(value: provider),
            ],
            child: MaterialApp(
              key: const ValueKey('test_ret_make_coll_app'),
              home: MakeCollectionScreen(
                initialBusiness: bill.businessName,
                initialRouteId: bill.routeId,
                initialPendingBillId: bill.id,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Enter ₹200 × 2 = ₹400 given by customer
        final n200 = find.byKey(
          const ValueKey('make_coll_cash_denomination_count_200'),
        );
        await tester.ensureVisible(n200);
        await tester.pumpAndSettle();
        await tester.enterText(n200, '2');
        await tester.pumpAndSettle();

        // Tap 1-tap "Give ₹12 Return" helper -> fills ₹10×1, ₹2×1 -> net ₹388
        final suggestBtn = find.byKey(
          const ValueKey('make_coll_cash_return_denomination_count_suggest_btn'),
        );
        await tester.ensureVisible(suggestBtn);
        await tester.pumpAndSettle();
        await tester.tap(suggestBtn);
        await tester.pumpAndSettle();

        expect(
          tester
              .widget<TextFormField>(
                find.byKey(const ValueKey('make_coll_amount_input')),
              )
              .controller
              ?.text,
          '388',
        );

        final saveBtn = find.byKey(const ValueKey('make_coll_save_btn'));
        await tester.ensureVisible(saveBtn);
        await tester.pumpAndSettle();
        await tester.tap(saveBtn);
        await tester.pumpAndSettle();

        if (find.text('Done / Skip').evaluate().isNotEmpty) {
          await tester.tap(find.text('Done / Skip'));
          await tester.pumpAndSettle();
        }

        expect(provider.collections.length, 1);
        final saved = provider.collections.single;
        expect(saved.collectedAmount, 388);
        expect(saved.cashDenominations, {200: 2});
        expect(saved.cashReturnedDenominations, {10: 1, 2: 1});
        expect(saved.cashReceivedTotal, 400);
        expect(saved.cashReturnedTotal, 12);
        expect(saved.cashCountedTotal, 388);
        expect(provider.getPendingBillById(bill.id)?.isPaid, isTrue);

        // Verify handover summary math nets out ₹12 return -> totalFromNotes = ₹388
        final noteSummary = provider.getCollectedCashDenominationsSummary(
          forDate: now,
          business: 'Purva Enterprises',
          forStaffName: staff.name,
        );
        expect(noteSummary.count200, 2);
        expect(noteSummary.totalReturned, 12);
        expect(noteSummary.totalFromNotes, 388);

        // View in CollectionsListScreen & CollectionDetailsDialog
        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: auth),
              ChangeNotifierProvider.value(value: provider),
            ],
            child: const MaterialApp(
              key: ValueKey('test_ret_admin_ledger_app'),
              home: CollectionsListScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.textContaining('In: ₹200×2 • Return: ₹10×1, ₹2×1'),
          findsOneWidget,
        );

        await tester.tap(find.byKey(ValueKey('ledger_card_${saved.id}')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('collection_cash_counter_details')),
          findsOneWidget,
        );
        expect(find.text('Cash given (received)'), findsOneWidget);
        expect(find.text('RETURN / CHANGE GIVEN (-)'), findsOneWidget);
        expect(find.text('-₹10'), findsOneWidget);
        expect(find.text('-₹2'), findsOneWidget);
        expect(find.text('Net cash received'), findsOneWidget);
      },
    );
  });
}
