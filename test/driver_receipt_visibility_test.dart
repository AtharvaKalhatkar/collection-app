import 'dart:convert';
import 'package:daily_collection_app/models/collection_model.dart';
import 'package:daily_collection_app/models/pending_bill_model.dart';
import 'package:daily_collection_app/models/user_model.dart';
import 'package:daily_collection_app/providers/auth_provider.dart';
import 'package:daily_collection_app/providers/collection_provider.dart';
import 'package:daily_collection_app/screens/driver_dashboard_screen.dart';
import 'package:daily_collection_app/services/supabase_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

final driver = UserModel(
  id: 'vijay',
  name: 'VIJAY',
  phone: '9123456780',
  role: UserRole.driver,
  password: 'test',
  assignedRouteIds: ['usual-route'],
);
final office = UserModel(
  id: 'office',
  name: 'Office',
  phone: 'office',
  role: UserRole.office,
  password: 'test',
);
CollectionModel receipt(
  String id, {
  String name = 'VIJAY',
  String collector = '',
  DateTime? date,
}) => CollectionModel(
  id: id,
  shopId: 'shop',
  shopName: 'Delivered shop',
  routeId: 'outside-route',
  routeName: 'Outside route',
  businessName: 'Manas Sales',
  billNumber: id,
  billAmount: 700,
  collectedAmount: 700,
  paymentMode: PaymentMode.cash,
  salesmanName: name,
  collectorId: collector,
  collectedAt: date ?? DateTime.now(),
);
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late CollectionProvider p;
  setUp(() async {
    SupabaseService.forceTestOffline = true;
    SharedPreferences.setMockInitialValues({
      'app_sample_data_initialized_v1': true,
      'forced_clean_transactions_v5': true,
      'app_users_cache_v1': jsonEncode([driver.toJson(), office.toJson()]),
      'current_logged_in_user_id_v1': driver.id,
    });
    p = CollectionProvider(autoInitialize: false);
    await p.initialize();
    p.setCurrentUser(driver);
  });
  tearDown(() {
    p.dispose();
    SupabaseService.forceTestOffline = null;
  });
  void staleFilters() {
    p.setSelectedDate(DateTime.now().subtract(const Duration(days: 2)));
    p.setFilterBusiness('Purva Enterprises');
    p.setFilterRouteId('usual-route');
    p.setSelectedStaffFilter('Other');
    p.setSearchQuery('unrelated bill');
  }

  Future<void> deliveredCash() async {
    final b = PendingBillModel(
      id: 'cash-bill',
      businessName: 'Manas Sales',
      shopId: 'shop',
      shopName: 'Delivered shop',
      routeId: 'outside-route',
      routeName: 'Outside route',
      billNumber: 'M-CASH-77',
      totalAmount: 700,
      invoiceDate: DateTime.now(),
      deliveryDate: DateTime.now(),
      status: 'awaiting_delivery',
    );
    p.setCurrentUser(office);
    await p.addPendingBill(b);
    await p.dispatchBillsToDriver(
      bills: [b],
      driver: driver,
      dispatchDate: DateTime.now(),
    );
    p.setCurrentUser(driver);
    await p.markDeliverySplitPaid(
      bill: b,
      splits: [
        (
          mode: PaymentMode.cash,
          amount: 700.0,
          bankName: null,
          chequeNumber: null,
          referenceNumber: null,
        ),
      ],
      collectionDate: DateTime.now(),
      collectorName: driver.plainName,
    );
  }

  test(
    'saved cash remains visible outside route and inherited filters, with durable collector identity',
    () async {
      await deliveredCash();
      staleFilters();
      expect(p.getFilteredCollections(), isEmpty);
      final c = p.getDriverCollections().single;
      expect(c.billNumber, 'M-CASH-77');
      expect(c.collectedAmount, 700);
      expect(c.collectorId, driver.id);
      expect(p.getPendingBillById('cash-bill')!.balanceDue, 0);
      expect(p.getDispatchForBill('cash-bill')!.isCompleted, isTrue);
      expect(p.getDriverCollections(query: 'CASH-77').length, 1);
      expect(p.getDriverCollections(query: 'missing'), isEmpty);
      final reloaded = CollectionProvider(autoInitialize: false);
      await reloaded.initialize();
      reloaded.setCurrentUser(driver);
      expect(reloaded.getDriverCollections().single.id, c.id);
      reloaded.dispose();
    },
  );
  test(
    'ID ownership isolates teammates; legacy exact names and phone work without fuzzy matches',
    () async {
      p.setCurrentUser(office);
      for (final c in [
        receipt('legacy'),
        receipt('phone', name: driver.phone),
        receipt('renamed', name: 'Old name', collector: driver.id),
        receipt('other-id', collector: 'another-driver'),
        receipt('similar-name', name: 'VIJAY KUMAR'),
        receipt('blank-name', name: ''),
        receipt(
          'yesterday',
          date: DateTime.now().subtract(const Duration(days: 1)),
        ),
      ]) {
        await p.addCollection(
          c,
          syncPendingBill: false,
          sendAutoWhatsApp: false,
        );
      }
      p.setCurrentUser(driver);
      staleFilters();
      expect(p.getDriverCollections().map((c) => c.id).toSet(), {
        'legacy',
        'phone',
        'renamed',
      });
    },
  );
  testWidgets(
    'My Collections shows saved cash, clears delivery search and supports its own search',
    (tester) async {
      await tester.runAsync(deliveredCash);
      staleFilters();
      final auth = AuthProvider();
      await tester.runAsync(auth.initialize);
      addTearDown(auth.dispose);
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: p),
            ChangeNotifierProvider.value(value: auth),
          ],
          child: const MaterialApp(home: DriverDashboardScreen()),
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byType(TextField).first,
        'unrelated delivery',
      );
      await tester.tap(find.text('My Collections'));
      await tester.pumpAndSettle();
      expect(find.text('No Collections Recorded Today'), findsNothing);
      expect(find.textContaining('Bill #M-CASH-77'), findsOneWidget);
      expect(find.text('Cash: ₹700'), findsOneWidget);
      await tester.enterText(find.byType(TextField).first, 'missing');
      await tester.pumpAndSettle();
      expect(find.text('No matching collections'), findsOneWidget);
      expect(find.text('Submit Report (₹700)'), findsOneWidget);
      await tester.enterText(find.byType(TextField).first, 'CASH-77');
      await tester.pumpAndSettle();
      expect(find.textContaining('Bill #M-CASH-77'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
