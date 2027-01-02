import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:daily_collection_app/models/user_model.dart';
import 'package:daily_collection_app/models/collection_model.dart';
import 'package:daily_collection_app/models/pending_bill_model.dart';
import 'package:daily_collection_app/models/route_model.dart';
import 'package:daily_collection_app/models/shop_model.dart';
import 'package:daily_collection_app/providers/auth_provider.dart';
import 'package:daily_collection_app/providers/collection_provider.dart';
import 'package:daily_collection_app/screens/cash_handover_screen.dart';
import 'package:daily_collection_app/screens/driver_dashboard_screen.dart';
import 'package:daily_collection_app/screens/home_dashboard_screen.dart';
import 'package:daily_collection_app/utils/firm_details.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });
  group('UserModel Driver & Route Encoding Tests', () {
    test('normalizes alphanumeric username like user1 without stripping letters', () {
      expect(UserModel.normalizePhone('user1'), 'user1');
      expect(UserModel.normalizePhone('USER1'), 'user1');
      expect(UserModel.normalizePhone('driver_1'), 'driver_1');
      // Standard mobile numbers
      expect(UserModel.normalizePhone('+91 99219 77636'), '9921977636');
      expect(UserModel.normalizePhone('08605131764'), '8605131764');
    });

    test('parses Driver role and route assignment correctly from json', () {
      final json = {
        'id': 'user_driver_user1',
        'phone': 'user1',
        'name': 'Driver (user1)',
        'role': 'driver',
        'password': 'pass123:::routes=route_pune,route_satara',
        'isActive': true,
      };

      final user = UserModel.fromJson(json);
      expect(user.isDriver, isTrue);
      expect(user.role, UserRole.driver);
      expect(user.actualPassword, 'pass123');
      expect(user.assignedRouteIds, ['route_pune', 'route_satara']);
    });

    test('serializes assignedRouteIds into password for database compatibility', () {
      final user = UserModel(
        id: 'user_driver_user1',
        phone: 'user1',
        name: 'Driver (user1)',
        role: UserRole.driver,
        password: 'pass123',
        assignedRouteIds: ['route_pune', 'route_mumbai'],
      );

      final json = user.toJson();
      expect(json['role'], 'driver');
      expect(json['phone'], 'user1');
      expect(json['password'], 'pass123:::routes=route_pune,route_mumbai');
      expect(user.actualPassword, 'pass123');
    });
  });

  group('Multi-Salesman Isolation & Scoping Tests', () {
    late CollectionProvider provider;
    final testDate = DateTime(2026, 10, 22, 10, 0);

    setUp(() async {
      provider = CollectionProvider();
      await provider.initialize();
      provider.setSelectedDate(testDate);
    });

    test('Akash and Atharva only see their own collections and totals', () async {
      final akashCollection = CollectionModel(
        id: 'c1',
        businessName: 'Purva Enterprises',
        shopId: 's1',
        shopName: 'Ganesh Kirana',
        routeId: 'r1',
        routeName: 'Pune Road',
        billNumber: '101',
        billAmount: 5000,
        collectedAmount: 5000,
        paymentMode: PaymentMode.cash,
        salesmanName: 'Akash',
        collectedAt: testDate,
      );

      final atharvaCollection = CollectionModel(
        id: 'c2',
        businessName: 'Purva Enterprises',
        shopId: 's2',
        shopName: 'Sai Super Market',
        routeId: 'r1',
        routeName: 'Pune Road',
        billNumber: '102',
        billAmount: 3000,
        collectedAmount: 3000,
        paymentMode: PaymentMode.upi,
        salesmanName: 'Atharva',
        collectedAt: testDate,
      );

      await provider.addCollection(akashCollection);
      await provider.addCollection(atharvaCollection);

      // 1. Akash logged in
      final akashUser = UserModel(
        id: 'user_sales_akash',
        phone: '9309862465',
        name: 'Akash',
        role: UserRole.salesman,
        password: 'pass123',
      );
      provider.setCurrentUser(akashUser);

      final akashFiltered = provider.getFilteredCollections();
      expect(akashFiltered.length, 1);
      expect(akashFiltered.first.salesmanName, 'Akash');
      expect(provider.totalCollection, 5000.0);
      expect(provider.totalCash, 5000.0);
      expect(provider.totalUpi, 0.0);

      // 2. Atharva logged in
      final atharvaUser = UserModel(
        id: 'user_sales_atharva',
        phone: '8390768833',
        name: 'Atharva',
        role: UserRole.salesman,
        password: 'pass123',
      );
      provider.setCurrentUser(atharvaUser);

      final atharvaFiltered = provider.getFilteredCollections();
      expect(atharvaFiltered.length, 1);
      expect(atharvaFiltered.first.salesmanName, 'Atharva');
      expect(provider.totalCollection, 3000.0);
      expect(provider.totalCash, 0.0);
      expect(provider.totalUpi, 3000.0);

      // 3. Super Admin logged in (sees grand total + can filter individual staff)
      final adminUser = UserModel(
        id: 'user_super_admin',
        phone: '9921977636',
        name: 'Super Admin',
        role: UserRole.superAdmin,
        password: 'pass123',
      );
      provider.setCurrentUser(adminUser);
      provider.setSelectedStaffFilter(null); // All

      expect(provider.getFilteredCollections().length, 2);
      expect(provider.totalCollection, 8000.0);

      // Super admin filters by Akash
      provider.setSelectedStaffFilter('Akash');
      expect(provider.getFilteredCollections().length, 1);
      expect(provider.totalCollection, 5000.0);

      // Staff breakdown summaries
      final akashSummary = provider.getStaffSummary('Akash');
      expect(akashSummary.totalAmount, 5000.0);
      expect(akashSummary.cashAmount, 5000.0);

      final atharvaSummary = provider.getStaffSummary('Atharva');
      expect(atharvaSummary.totalAmount, 3000.0);
      expect(atharvaSummary.upiAmount, 3000.0);
    });
  });

  group('Driver Route Scoping Tests', () {
    late CollectionProvider provider;

    setUp(() async {
      provider = CollectionProvider();
      await provider.initialize();
    });

    test('driver is restricted only to pending bills and outlets of assigned routes', () async {
      // Create test routes
      final r1 = await provider.addRoute(name: 'Route 1 - Pune');
      final r2 = await provider.addRoute(name: 'Route 2 - Satara');

      // Create test shops
      final s1 = await provider.addShop(
        name: 'Shop on Route 1',
        routeId: r1.id,
        routeName: r1.name,
        mobileNumber: '9822000001',
        address: 'Pune Highway',
      );
      final s2 = await provider.addShop(
        name: 'Shop on Route 2',
        routeId: r2.id,
        routeName: r2.name,
        mobileNumber: '9822000002',
        address: 'Satara Bypass',
      );

      // Add pending bills
      final b1 = PendingBillModel(
        id: 'bill_r1',
        businessName: 'Purva Enterprises',
        shopId: s1.id,
        shopName: s1.name,
        routeId: r1.id,
        routeName: r1.name,
        billNumber: 'B-101',
        totalAmount: 4000,
        collectedAmount: 0,
        status: 'pending',
        invoiceDate: DateTime.now(),
        deliveryDate: DateTime.now(),
        createdAt: DateTime.now(),
      );
      final b2 = PendingBillModel(
        id: 'bill_r2',
        businessName: 'Purva Enterprises',
        shopId: s2.id,
        shopName: s2.name,
        routeId: r2.id,
        routeName: r2.name,
        billNumber: 'B-102',
        totalAmount: 6000,
        collectedAmount: 0,
        status: 'pending',
        invoiceDate: DateTime.now(),
        deliveryDate: DateTime.now(),
        createdAt: DateTime.now(),
      );
      await provider.addPendingBill(b1);
      await provider.addPendingBill(b2);

      // 1. Akash (Salesman with bypassRouteScoping) sees ALL routes, shops & bills without manual route assignment
      final akashSalesman = UserModel(
        id: 'user_sales_akash',
        phone: '9309862465',
        name: 'Akash',
        role: UserRole.salesman,
        password: 'pass123',
      );
      expect(akashSalesman.isAkashUser, isTrue);
      expect(akashSalesman.bypassRouteScoping, isTrue);
      expect(akashSalesman.canAssignRoutes, isTrue);
      provider.setCurrentUser(akashSalesman);
      expect(provider.routes.length, 2);
      expect(provider.pendingBills.length, 2);
      expect(provider.shops.length, 2);

      // 1b. Non-Akash salesman remains strictly empty until Super Admin / Akash assigns routes
      final unassignedOtherSalesman = UserModel(
        id: 'user_sales_atharva',
        phone: '8765432109',
        name: 'Atharva',
        role: UserRole.salesman,
        password: 'pass123',
      );
      expect(unassignedOtherSalesman.bypassRouteScoping, isFalse);
      provider.setCurrentUser(unassignedOtherSalesman);
      expect(provider.routes, isEmpty);
      expect(provider.pendingBills, isEmpty);
      expect(provider.shops, isEmpty);

      // 1c. Assigned non-Akash salesman sees only assigned routes, shops & pending bills
      final assignedOtherSalesman = unassignedOtherSalesman.copyWith(
        assignedRouteIds: [r1.id],
      );
      provider.setCurrentUser(assignedOtherSalesman);
      expect(provider.routes.length, 1);
      expect(provider.pendingBills.length, 1);
      expect(provider.shops.length, 1);

      // 2. Driver assigned ONLY to Route 1
      final driver = UserModel(
        id: 'user_driver_user1',
        phone: 'user1',
        name: 'Driver (user1)',
        role: UserRole.driver,
        password: 'pass123',
        assignedRouteIds: [r1.id],
      );
      provider.setCurrentUser(driver);

      expect(provider.routes.length, 1);
      expect(provider.routes.first.id, r1.id);

      expect(provider.shops.length, 1);
      expect(provider.shops.first.id, s1.id);

      expect(provider.pendingBills.length, 1);
      expect(provider.pendingBills.first.id, b1.id);
    });
  });

  group('Bank Details & Payment Options Tests', () {
    test('FirmDetailsHelper provides correct NEFT / Bank details and formatted share text', () {
      final purva = FirmDetailsHelper.getInfo('Purva Enterprises');
      expect(purva.firmName, 'PURVA ENTERPRISES');
      expect(purva.bankName, 'Union Bank of India');
      expect(purva.branch, 'Chakan');
      expect(purva.accountNumber, '115925080000004');
      expect(purva.accountType, 'C C');
      expect(purva.ifscCode, 'UBIN0570575');
      expect(purva.formattedShareText.contains('115925080000004'), isTrue);
      expect(purva.formattedShareText.contains('UBIN0570575'), isTrue);
      expect(purva.formattedShareText.contains('8459671694@okbizaxis'), isTrue);

      final manasAccounts = FirmDetailsHelper.getAccountsForFirm('Manas Sales');
      expect(manasAccounts.length, 2);

      final manasCurrent = FirmDetailsHelper.getInfo('Manas Sales', bankHint: 'Current Bank');
      expect(manasCurrent.firmName, 'MANAS SALES');
      expect(manasCurrent.bankName, 'Central Bank of India');
      expect(manasCurrent.branch, 'Rajgurunagar');
      expect(manasCurrent.accountNumber, '3881437263');
      expect(manasCurrent.accountType, 'Current A/c');
      expect(manasCurrent.ifscCode, 'CBIN0284624');
      expect(manasCurrent.upiId, '9309862465@okbizaxis');

      final manas = FirmDetailsHelper.getInfo('Manas Sales');
      expect(manas.firmName, 'MANAS SALES');
      expect(manas.bankName, 'Central Bank of India');
      expect(manas.branch, 'Rajgurunagar');
      expect(manas.accountNumber, '5251719817');
      expect(manas.accountType, 'CC A/c');
      expect(manas.ifscCode, 'CBIN0284624');
      expect(manas.formattedShareText.contains('5251719817'), isTrue);
      expect(manas.formattedShareText.contains('CBIN0284624'), isTrue);
      expect(manas.formattedShareText.contains('20261103000188-qrp@cbin'), isTrue);
    });
  });

  group('Driver & Collection Submit Report + Super Admin Review Tests', () {
    testWidgets(
      'Driver submits Submit Report with note denominations and Super Admin selects driver to inspect full report & Collection login also sees Submit Report',
      (tester) async {
        final now = DateTime.now();
        final r1 = RouteModel(id: 'r_pabal', name: 'Pabal Road');
        final s1 = ShopModel(
          id: 's_sid',
          name: 'Siddheshwar Medical',
          address: 'Main Road',
          mobileNumber: '9822001122',
          routeId: r1.id,
          routeName: r1.name,
        );
        final umeshDriver = UserModel(
          id: 'u_umesh',
          phone: '9922001122',
          name: 'Umesh',
          role: UserRole.driver,
          password: 'pass',
          assignedRouteIds: [r1.id],
        );
        final collectionStaff = UserModel(
          id: 'u_col1',
          phone: '9822112233',
          name: 'Collection 1',
          role: UserRole.collection,
          password: 'pass',
          assignedRouteIds: [r1.id],
        );
        final superAdmin = UserModel.getInitialUsers().firstWhere(
          (u) => u.isSuperAdmin,
        );

        final cCash = CollectionModel(
          id: 'col_umesh_1',
          businessName: 'Manas Sales',
          shopId: s1.id,
          shopName: s1.name,
          routeId: r1.id,
          routeName: r1.name,
          billNumber: 'M-101',
          billAmount: 1200,
          collectedAmount: 1200,
          paymentMode: PaymentMode.cash,
          cashDenominations: const {500: 2, 200: 1},
          collectedAt: now,
          salesmanName: 'Umesh',
        );
        final cUpi = CollectionModel(
          id: 'col_umesh_2',
          businessName: 'Manas Sales',
          shopId: s1.id,
          shopName: s1.name,
          routeId: r1.id,
          routeName: r1.name,
          billNumber: 'M-102',
          billAmount: 500,
          collectedAmount: 500,
          paymentMode: PaymentMode.upi,
          collectedAt: now,
          salesmanName: 'Umesh',
        );
        final billForUmesh = PendingBillModel(
          id: 'pb_umesh_1',
          businessName: 'Manas Sales',
          shopId: s1.id,
          shopName: s1.name,
          routeId: r1.id,
          routeName: r1.name,
          billNumber: 'M-103',
          totalAmount: 1000,
          collectedAmount: 0,
          status: 'pending',
          invoiceDate: now,
          deliveryDate: now,
          createdAt: now,
        );

        SharedPreferences.setMockInitialValues({
          'app_sample_data_initialized_v1': true,
          'app_users_cache_v1': jsonEncode([
            superAdmin.toJson(),
            umeshDriver.toJson(),
            collectionStaff.toJson(),
          ]),
          'current_logged_in_user_id_v1': umeshDriver.id,
          'app_routes_v1': [jsonEncode(r1.toJson())],
          'app_shops_v1': [jsonEncode(s1.toJson())],
          'app_collections_v1': [
            jsonEncode(cCash.toJson()),
            jsonEncode(cUpi.toJson()),
          ],
          'app_pending_bills_v1': [jsonEncode(billForUmesh.toJson())],
        });

        final auth = AuthProvider();
        final provider = CollectionProvider();
        await auth.initialize();
        await provider.initialize();
        provider.setCurrentUser(umeshDriver);
        addTearDown(provider.dispose);

        tester.view.physicalSize = const Size(430, 930);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        // 1. Umesh (Driver) opens My Collections -> taps Submit Report -> enters 500x2 + 200x1 = ₹1,200
        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: auth),
              ChangeNotifierProvider.value(value: provider),
            ],
            child: const MaterialApp(
              key: ValueKey('app_driver_step'),
              home: DriverDashboardScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('My Collections'));
        await tester.pumpAndSettle();

        final driverSubmitBtn = find.byKey(
          const ValueKey('driver_submit_report_btn'),
        );
        expect(driverSubmitBtn, findsOneWidget);
        await tester.tap(driverSubmitBtn);
        await tester.pumpAndSettle();

        expect(find.text('Submit Report'), findsWidgets);
        expect(find.text('Sign-off'), findsNothing);
        // Total Collection shows ₹1,700 (₹1,200 Cash + ₹500 UPI)
        expect(find.textContaining('Umesh •'), findsWidgets);
        expect(
          tester.widget<Text>(
            find.byKey(const ValueKey('report_total_collected_value')),
          ).data,
          equals('₹1,700'),
        );

        // Receipt note denominations are automatically pre-filled!
        expect(
          tester.widget<TextField>(
            find.byKey(const ValueKey('cash_note_input_500')),
          ).controller?.text,
          equals('2'),
        );
        expect(
          tester.widget<TextField>(
            find.byKey(const ValueKey('cash_note_input_200')),
          ).controller?.text,
          equals('1'),
        );
        expect(find.text('MATCH'), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('cash_counter_submit_btn')));
        await tester.pumpAndSettle();
        // Driver submission requires 2 explicit confirmations.
        expect(find.byKey(const ValueKey('cash_handover_confirm_1')), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('cash_handover_confirm_1_next')));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('cash_handover_confirm_2')), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('cash_handover_confirm_2_submit')));
        await tester.pumpAndSettle();

        final savedReport = provider.getLatestReportForStaff(
          DateTime.now(),
          staffName: 'Umesh',
        );
        expect(savedReport, isNotNull);
        expect(savedReport!.count500, equals(2));
        expect(savedReport.count200, equals(1));
        expect(savedReport.totalCounted, equals(1200));
        expect(savedReport.isMatched, isTrue);

        // 2. Super Admin opens Staff Reports -> sees All Staff option (total cash & combined notes), no Save Report/Sign-off; taps Umesh & Cash bills!
        final adminLoggedIn = await auth.login(
          superAdmin.phone,
          superAdmin.actualPassword,
        );
        expect(adminLoggedIn, isTrue);
        provider.setCurrentUser(auth.currentUser);

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: auth),
              ChangeNotifierProvider.value(value: provider),
            ],
            child: const MaterialApp(
              key: ValueKey('app_admin_step'),
              home: CashHandoverScreen(initialBusiness: 'Manas Sales'),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Staff Reports'), findsOneWidget);
        final allChip = find.byKey(const ValueKey('cash_counter_chip_All'));
        expect(allChip, findsOneWidget);
        expect(find.text('Sign-off'), findsNothing);
        expect(find.byKey(const ValueKey('cash_counter_submit_btn')), findsNothing);

        // Selecting All Staff shows combined total collected cash & combined notes breakdown
        await tester.tap(allChip);
        await tester.pumpAndSettle();
        expect(
          tester.widget<Text>(
            find.byKey(const ValueKey('report_total_collected_value')),
          ).data,
          equals('₹1,700'),
        );
        expect(
          tester.widget<Text>(
            find.byKey(const ValueKey('cash_note_input_500')),
          ).data,
          equals('2'),
        );
        expect(
          tester.widget<Text>(
            find.byKey(const ValueKey('cash_note_input_200')),
          ).data,
          equals('1'),
        );

        final umeshChip = find.byKey(const ValueKey('cash_counter_chip_Umesh'));
        expect(umeshChip, findsOneWidget);
        await tester.tap(umeshChip);
        await tester.pumpAndSettle();

        expect(find.textContaining('Umesh •'), findsWidgets);
        expect(
          tester.widget<Text>(
            find.byKey(const ValueKey('report_total_collected_value')),
          ).data,
          equals('₹1,700'),
        );
        expect(
          tester.widget<TextField>(
            find.byKey(const ValueKey('cash_note_input_500')),
          ).controller?.text,
          equals('2'),
        );
        expect(
          tester.widget<TextField>(
            find.byKey(const ValueKey('cash_note_input_200')),
          ).controller?.text,
          equals('1'),
        );
        expect(find.textContaining('SUBMITTED'), findsOneWidget);

        // Tapping Cash badge shows Umesh's cash payment bills & notes!
        await tester.tap(find.byKey(const ValueKey('report_cash_mode_badge')));
        await tester.pumpAndSettle();
        expect(find.text('Siddheshwar Medical'), findsOneWidget);
        expect(find.textContaining('Bill #M-101'), findsOneWidget);
        Navigator.pop(tester.element(find.text('Siddheshwar Medical')));
        await tester.pumpAndSettle();

        // 3. Collection login also sees Submit Report CTA cleanly on Home Dashboard
        final colLoggedIn = await auth.login(
          collectionStaff.phone,
          collectionStaff.actualPassword,
        );
        expect(colLoggedIn, isTrue);
        provider.setCurrentUser(auth.currentUser);

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: auth),
              ChangeNotifierProvider.value(value: provider),
            ],
            child: MaterialApp(
              key: const ValueKey('app_collection_step'),
              home: HomeDashboardScreen(
                onNavigateToRoutes: () {},
                onNavigateToCollections: () {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(auth.currentUser?.isCollection, isTrue);

        final colSubmitBtn = find.byKey(
          const ValueKey('collection_submit_report_btn'),
        );
        await tester.scrollUntilVisible(
          colSubmitBtn,
          150,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        expect(colSubmitBtn, findsOneWidget);
      },
    );
  });
}
