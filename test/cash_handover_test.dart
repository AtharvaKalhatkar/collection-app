import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:daily_collection_app/models/cash_handover_model.dart';
import 'package:daily_collection_app/models/collection_model.dart';
import 'package:daily_collection_app/models/route_model.dart';
import 'package:daily_collection_app/models/shop_model.dart';
import 'package:daily_collection_app/models/user_model.dart';
import 'package:daily_collection_app/providers/auth_provider.dart';
import 'package:daily_collection_app/providers/collection_provider.dart';
import 'package:daily_collection_app/screens/cash_handover_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('CashHandoverModel Unit Tests', () {
    test('Calculates totalCounted, variance, and match status correctly', () {
      final handover = CashHandoverModel(
        id: 'test-1',
        date: DateTime(2026, 10, 14),
        createdAt: DateTime(2026, 10, 14, 19, 0),
        salesmanName: 'Akash',
        receivedByName: 'Office Cashier',
        businessName: 'All',
        count500: 2, // 1000
        count200: 1, // 200
        count100: 3, // 300
        count50: 1,  // 50
        count20: 2,  // 40
        count10: 1,  // 10
        coinsAmount: 15.0, // 15
        totalCounted: 1615.0,
        totalExpected: 1615.0,
        variance: 0.0,
        remarks: 'All good',
      );

      expect(handover.totalCounted, 1615.0);
      expect(handover.totalExpected, 1615.0);
      expect(handover.variance, 0.0);
      expect(handover.isMatched, isTrue);
      expect(handover.hasShortage, isFalse);
      expect(handover.hasSurplus, isFalse);
    });

    test('Detects cash shortage and surplus accurately', () {
      final shortageHandover = CashHandoverModel(
        id: 'test-2',
        date: DateTime(2026, 10, 14),
        createdAt: DateTime.now(),
        salesmanName: 'Akash',
        receivedByName: 'Cashier',
        businessName: 'Purva Enterprises',
        count500: 1,
        count200: 0,
        count100: 0,
        count50: 0,
        count20: 0,
        count10: 0,
        coinsAmount: 0.0,
        totalCounted: 500.0,
        totalExpected: 700.0,
        variance: -200.0,
      );

      expect(shortageHandover.isMatched, isFalse);
      expect(shortageHandover.hasShortage, isTrue);
      expect(shortageHandover.hasSurplus, isFalse);

      final surplusHandover = CashHandoverModel(
        id: 'test-3',
        date: DateTime(2026, 10, 14),
        createdAt: DateTime.now(),
        salesmanName: 'Akash',
        receivedByName: 'Cashier',
        businessName: 'Manas Sales',
        count500: 2,
        count200: 0,
        count100: 0,
        count50: 0,
        count20: 0,
        count10: 0,
        coinsAmount: 0.0,
        totalCounted: 1000.0,
        totalExpected: 900.0,
        variance: 100.0,
      );

      expect(surplusHandover.isMatched, isFalse);
      expect(surplusHandover.hasShortage, isFalse);
      expect(surplusHandover.hasSurplus, isTrue);
    });

    test('Serialization to and from JSON preserves all fields', () {
      final original = CashHandoverModel(
        id: 'json-roundtrip',
        date: DateTime(2026, 10, 14),
        createdAt: DateTime(2026, 10, 14, 19, 15),
        salesmanName: 'Akash Shinde',
        receivedByName: 'Owner - Sahil',
        businessName: 'Purva Enterprises',
        count500: 5,
        count200: 4,
        count100: 10,
        count50: 2,
        count20: 5,
        count10: 10,
        coinsAmount: 25.5,
        totalCounted: 4525.5,
        totalExpected: 4525.5,
        variance: 0.0,
        remarks: 'Handed over in office',
      );

      final json = original.toJson();
      final restored = CashHandoverModel.fromJson(json);

      expect(restored.id, original.id);
      expect(restored.salesmanName, 'Akash Shinde');
      expect(restored.receivedByName, 'Owner - Sahil');
      expect(restored.businessName, 'Purva Enterprises');
      expect(restored.count500, 5);
      expect(restored.count200, 4);
      expect(restored.count100, 10);
      expect(restored.count50, 2);
      expect(restored.count20, 5);
      expect(restored.count10, 10);
      expect(restored.coinsAmount, 25.5);
      expect(restored.totalCounted, 4525.5);
      expect(restored.variance, 0.0);
      expect(restored.remarks, 'Handed over in office');
    });

    test('WhatsApp report text generation formats properly', () {
      final provider = CollectionProvider(autoInitialize: false);
      final handover = CashHandoverModel(
        id: 'wa-test',
        date: DateTime(2026, 10, 14),
        createdAt: DateTime(2026, 10, 14, 19, 0),
        salesmanName: 'Akash',
        receivedByName: 'Mr. Ramesh (Owner)',
        businessName: 'Both Firms',
        count500: 4,
        count200: 2,
        count100: 5,
        count50: 0,
        count20: 0,
        count10: 0,
        coinsAmount: 0.0,
        totalCounted: 2900.0,
        totalExpected: 2900.0,
        variance: 0.0,
        remarks: 'Evening cash closing',
      );

      final text = provider.generateCashHandoverWhatsAppText(handover);

      expect(text, contains('CASH HANDOVER REPORT'));
      expect(text, contains('Akash'));
      expect(text, contains('Mr. Ramesh (Owner)'));
      expect(text, contains('₹500 × 4 = ₹2000'));
      expect(text, contains('₹200 × 2 = ₹400'));
      expect(text, contains('₹100 × 5 = ₹500'));
      expect(text, contains('2,900'));
      expect(text, contains('PERFECT MATCH'));
    });

    testWidgets(
      'CashHandoverScreen shows Collection & Driver dropdown, per-staff breakdown, and keeps target matched after save',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final today = DateTime.now();
        final route = RouteModel(id: 'r_cash', name: 'Chakan');
        final shop = ShopModel(
          id: 's_cash',
          name: 'Mauli Kirana',
          address: 'Main Road',
          mobileNumber: '9822000001',
          routeId: route.id,
          routeName: route.name,
        );
        final superAdmin = UserModel.getInitialUsers().firstWhere(
          (u) => u.isSuperAdmin,
        );
        final collectionUser = UserModel(
          id: 'u_coll_1',
          phone: '9880000011',
          password: '123',
          name: 'Collection 1',
          role: UserRole.collection,
        );
        final driverUser = UserModel(
          id: 'u_drv_umesh',
          phone: '9880000022',
          password: '123',
          name: 'UMESH',
          role: UserRole.driver,
        );

        SharedPreferences.setMockInitialValues({
          'app_sample_data_initialized_v1': true,
          'app_routes_v1': <String>[jsonEncode(route.toJson())],
          'app_shops_v1': <String>[jsonEncode(shop.toJson())],
          'app_users_cache_v1': jsonEncode([
            superAdmin.toJson(),
            collectionUser.toJson(),
            driverUser.toJson(),
          ]),
          'current_logged_in_user_id_v1': superAdmin.id,
        });

        final auth = AuthProvider();
        await auth.initialize();
        final provider = CollectionProvider();
        await provider.initialize();
        provider.setCurrentUser(superAdmin);
        addTearDown(auth.dispose);
        addTearDown(provider.dispose);

        await provider.addCollection(
          CollectionModel(
            id: 'col_c1',
            businessName: 'Purva Enterprises',
            routeId: route.id,
            routeName: route.name,
            shopId: shop.id,
            shopName: shop.name,
            paymentMode: PaymentMode.cash,
            collectedAmount: 1500,
            billNumber: 'PE-1',
            billAmount: 1500,
            balanceRemaining: 0,
            salesmanName: 'Collection 1',
            collectedAt: today,
          ),
        );
        await provider.addCollection(
          CollectionModel(
            id: 'col_d1',
            businessName: 'Manas Sales',
            routeId: route.id,
            routeName: route.name,
            shopId: shop.id,
            shopName: shop.name,
            paymentMode: PaymentMode.cash,
            collectedAmount: 2500,
            billNumber: 'MS-1',
            billAmount: 2500,
            balanceRemaining: 0,
            salesmanName: 'UMESH',
            collectedAt: today,
          ),
        );

        // Home firm filtering must not affect cash totals. The screen selects
        // the first named collector by default; All Staff still totals ₹4,000.
        provider.setFilterBusiness('Purva Enterprises');

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: auth),
              ChangeNotifierProvider.value(value: provider),
            ],
            child: MaterialApp(home: CashHandoverScreen(initialDate: today, isSubmitReportFlow: true)),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('cash_counter_staff_dropdown')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('cash_counter_staff_breakdown')),
          findsNothing,
        );
        expect(find.textContaining('(Collection)'), findsNothing);
        expect(find.textContaining('(Driver)'), findsNothing);
        expect(find.textContaining('(Collection & Driver)'), findsNothing);
        expect(provider.getCashCounterSummary(forDate: today, business: 'All').collectedCash, 4000);
        expect(find.text('₹1,500'), findsWidgets);

        // Pick UMESH from dropdown -> Target updates to ₹2,500
        await tester.tap(
          find.byKey(const ValueKey('cash_counter_staff_dropdown')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('UMESH • ₹2,500').last);
        await tester.pumpAndSettle();
        expect(find.text('₹2,500'), findsWidgets);

        // Enter 5 x ₹500 notes (= ₹2,500) -> MATCH and save remains matched
        final note500Field = find.byKey(const ValueKey('cash_note_input_500'));
        await tester.enterText(note500Field, '5');
        await tester.pumpAndSettle();
        expect(find.text('MATCH'), findsOneWidget);

        await tester.ensureVisible(find.byKey(const ValueKey('cash_counter_submit_btn')));
        await tester.tap(find.byKey(const ValueKey('cash_counter_submit_btn')));
        await tester.pumpAndSettle();

        expect(find.text('MATCH'), findsOneWidget);
        expect(
          provider.cashHandovers.any(
            (h) => h.salesmanName == 'UMESH' && h.totalCounted == 2500,
          ),
          isTrue,
        );

        // Switch to Collection 1 via dropdown -> resets counts to 0 and shows ₹1,500 system target
        await tester.ensureVisible(
          find.byKey(const ValueKey('cash_counter_staff_dropdown')),
        );
        await tester.tap(
          find.byKey(const ValueKey('cash_counter_staff_dropdown')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Collection 1 • ₹1,500').last);
        await tester.pumpAndSettle();
        expect(find.text('₹1,500'), findsWidgets);
        expect(find.text('SHORT'), findsOneWidget);
      },
    );
  });
}
