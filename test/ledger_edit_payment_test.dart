import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:daily_collection_app/models/collection_model.dart';
import 'package:daily_collection_app/models/pending_bill_model.dart';
import 'package:daily_collection_app/models/route_model.dart';
import 'package:daily_collection_app/models/shop_model.dart';
import 'package:daily_collection_app/models/user_model.dart';
import 'package:daily_collection_app/providers/auth_provider.dart';
import 'package:daily_collection_app/providers/collection_provider.dart';
import 'package:daily_collection_app/screens/collections_list_screen.dart';
import 'package:daily_collection_app/services/location_tracking_service.dart';
import 'package:daily_collection_app/services/supabase_service.dart';

class _CloudState {
  final Map<String, PendingBillModel> bills = {};
  final Map<String, CollectionModel> collections = {};
  final List<String> deletedCollectionIds = [];
}

class _FakeLedgerCloud extends SupabaseService {
  final _CloudState state;
  bool online;

  _FakeLedgerCloud(this.state, {this.online = true}) : super.forTesting();

  @override
  bool get isInitialized => online;

  @override
  bool get isTestMode => true;

  @override
  Future<void> init() async {}

  @override
  Future<CloudFetchResult<PendingBillModel>>
  fetchPendingBillsWithStatus() async => online
      ? CloudFetchResult(success: true, items: state.bills.values.toList())
      : const CloudFetchResult(success: false, items: []);

  @override
  Future<bool> savePendingBill(PendingBillModel bill) async {
    if (!online) return false;
    state.bills[bill.id] = bill;
    return true;
  }

  @override
  Future<bool> savePendingBillsBulk(List<PendingBillModel> bills) async {
    if (!online) return false;
    for (final b in bills) {
      state.bills[b.id] = b;
    }
    return true;
  }

  @override
  Future<CloudFetchResult<CollectionModel>>
  fetchCollectionsWithStatus() async => online
      ? CloudFetchResult(
          success: true,
          items: state.collections.values.toList(),
        )
      : const CloudFetchResult(success: false, items: []);

  @override
  Future<bool> saveCollection(CollectionModel collection) async {
    if (!online) return false;
    state.collections[collection.id] = collection;
    return true;
  }

  @override
  Future<bool> saveCollectionsBulk(List<CollectionModel> collections) async {
    if (!online) return false;
    for (final c in collections) {
      state.collections[c.id] = c;
    }
    return true;
  }

  @override
  Future<bool> deleteCollection(String id) async {
    if (!online) return false;
    state.collections.remove(id);
    state.deletedCollectionIds.add(id);
    return true;
  }

  @override
  Future<bool> deleteCollectionsBulk(List<String> ids) async {
    if (!online) return false;
    for (final id in ids) {
      state.collections.remove(id);
      state.deletedCollectionIds.add(id);
    }
    return true;
  }
}

UserModel _user(UserRole role, {String id = 'u1', String name = 'User'}) =>
    UserModel(
      id: id,
      phone: role == UserRole.superAdmin ? '9000000001' : '9000000002',
      name: name,
      role: role,
      password: '123',
    );

Future<({CollectionProvider provider, AuthProvider auth, String shopId})>
_seedOfflineLedgerState({
  required List<UserModel> users,
  required UserModel activeUser,
  required PendingBillModel bill,
  List<CollectionModel> collections = const [],
}) async {
  SupabaseService.forceTestOffline = true;
  LocationTrackingService().setMockLivePosition(null, null);

  final route = RouteModel(id: bill.routeId, name: bill.routeName);
  final shop = ShopModel(
    id: bill.shopId,
    name: bill.shopName,
    routeId: bill.routeId,
    routeName: bill.routeName,
    mobileNumber: '9888888888',
    address: 'Chakan Market',
  );

  SharedPreferences.setMockInitialValues({
    'app_sample_data_initialized_v1': true,
    'forced_clean_transactions_v5': true,
    'app_users_cache_v1': jsonEncode([for (final u in users) u.toJson()]),
    'current_logged_in_user_id_v1': activeUser.id,
    'app_routes_v1': [jsonEncode(route.toJson())],
    'app_shops_v1': [jsonEncode(shop.toJson())],
    'app_pending_bills_v1': [jsonEncode(bill.toJson())],
    'app_collections_v1': [for (final c in collections) jsonEncode(c.toJson())],
  });

  final auth = AuthProvider();
  final provider = CollectionProvider(autoInitialize: false);
  await auth.initialize();
  await provider.initialize();
  provider.setCurrentUser(activeUser);
  return (provider: provider, auth: auth, shopId: shop.id);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Ledger Payment Edit Permissions & End-to-End Flow', () {
    test(
      'editInvoicePayment enforces Super Admin/Akash permission, replaces cloud receipts, resets to 0 & reverts DeliveryDispatch',
      () async {
        SupabaseService.forceTestOffline = false;
        SharedPreferences.setMockInitialValues({
          'app_sample_data_initialized_v1': true,
          'forced_clean_transactions_v5': true,
        });
        final cloudState = _CloudState();
        final provider = CollectionProvider(
          supabase: _FakeLedgerCloud(cloudState, online: true),
          autoInitialize: false,
        );
        await provider.initialize();
        addTearDown(provider.dispose);

        await provider.addRoute(name: 'Chakan', priority: 1);
        final routeId = provider.routes.first.id;
        final shop = await provider.addShop(
          name: 'Manoj Trading Company',
          routeId: routeId,
          routeName: 'Chakan',
          mobileNumber: '9888888888',
          address: 'Chakan Market',
        );

        final pb = PendingBillModel(
          id: 'pb_m100',
          businessName: 'Manas Sales',
          routeId: routeId,
          routeName: 'Chakan',
          shopId: shop.id,
          shopName: shop.name,
          invoiceDate: DateTime(2026, 12, 17),
          deliveryDate: DateTime(2026, 12, 17),
          billNumber: 'M100',
          totalAmount: 1500.0,
          status: 'pending',
        );
        await provider.addPendingBill(pb);
        final driver = _user(UserRole.driver, id: 'drv_1', name: 'Umesh');
        await provider.dispatchBillsToDriver(bills: [pb], driver: driver);
        await provider.recordCollectionForPendingBill(
          pendingBill: provider.getPendingBillById('pb_m100')!,
          collectedAmount: 1500.0,
          paymentMode: PaymentMode.cash,
          collectionDate: DateTime(2026, 12, 17),
        );
        final firstCollId = provider.collections.single.id;
        expect(provider.getDispatchForBill('pb_m100')?.status, 'delivered_paid');

        // Unauthorized logins (Office / Collection / Driver / other Salesman) are rejected
        final officeUser = _user(
          UserRole.office,
          id: 'u_office',
          name: 'Office Staff',
        );
        provider.setCurrentUser(officeUser);
        final summary = provider
            .getAllBillSummaries()
            .firstWhere((b) => b.billNumber == 'M100');
        await expectLater(
          () => provider.editInvoicePayment(
            bill: summary,
            splits: [
              (
                mode: PaymentMode.upi,
                amount: 1000.0,
                bankName: 'CC Bank',
                chequeNumber: null,
                referenceNumber: null,
              ),
            ],
            collectionDate: DateTime(2026, 12, 17),
          ),
          throwsStateError,
        );

        // Akash resets mistakenly PAID bill down to 0 -> reverts PendingBill & Dispatch + deletes cloud collection
        final akashUser = UserModel(
          id: 'user_sales_akash',
          phone: '9309862465',
          name: 'Akash - Sales & Collection',
          role: UserRole.salesman,
          password: '123',
        );
        provider.setCurrentUser(akashUser);

        await provider.editInvoicePayment(
          bill: summary,
          splits: const [],
          discountAmount: 0.0,
          collectionDate: DateTime(2026, 12, 17),
        );

        final reverted = provider.getPendingBillById('pb_m100')!;
        expect(reverted.status, 'pending');
        expect(reverted.collectedAmount, 0.0);
        expect(reverted.discountAdjustment, 0.0);
        expect(reverted.balanceDue, 1500.0);
        expect(
          provider.getDispatchForBill('pb_m100')?.status,
          'delivered_pending',
        );
        expect(provider.collections, isEmpty);
        expect(cloudState.deletedCollectionIds, contains(firstCollId));
        expect(cloudState.bills['pb_m100']?.status, 'pending');
      },
    );

    testWidgets(
      'Edit button on Ledger -> Invoices is shown ONLY for Super Admin and Akash',
      (tester) async {
        final superAdmin = _user(
          UserRole.superAdmin,
          id: 'u_super',
          name: 'Super Admin',
        );
        final akashUser = UserModel(
          id: 'user_sales_akash',
          phone: '9309862465',
          name: 'Akash - Sales & Collection',
          role: UserRole.salesman,
          password: '123',
        );
        final officeUser = _user(
          UserRole.office,
          id: 'u_office',
          name: 'Office Staff',
        );
        final driverUser = _user(
          UserRole.driver,
          id: 'u_driver',
          name: 'Umesh Driver',
        );
        final collectionUser = _user(
          UserRole.collection,
          id: 'u_coll',
          name: 'Ravi Collector',
        );
        final otherSalesUser = _user(
          UserRole.salesman,
          id: 'u_ramesh',
          name: 'Ramesh',
        );

        expect(superAdmin.canEditRecordedPayments, isTrue);
        expect(akashUser.canEditRecordedPayments, isTrue);
        expect(officeUser.canEditRecordedPayments, isFalse);
        expect(driverUser.canEditRecordedPayments, isFalse);
        expect(collectionUser.canEditRecordedPayments, isFalse);
        expect(otherSalesUser.canEditRecordedPayments, isFalse);

        final pb = PendingBillModel(
          id: 'pb_p6923',
          businessName: 'Purva Enterprises',
          routeId: 'route_1',
          routeName: 'Chakan',
          shopId: 'shop_manoj',
          shopName: 'Manoj Trading Company',
          invoiceDate: DateTime(2026, 12, 19),
          deliveryDate: DateTime(2026, 12, 19),
          billNumber: 'P6923',
          totalAmount: 3036.0,
          collectedAmount: 3036.0,
          status: 'paid',
        );
        final coll = CollectionModel(
          id: 'coll_p6923',
          businessName: 'Purva Enterprises',
          shopId: 'shop_manoj',
          shopName: 'Manoj Trading Company',
          routeId: 'route_1',
          routeName: 'Chakan',
          billNumber: 'P6923',
          billAmount: 3036.0,
          collectedAmount: 3036.0,
          paymentMode: PaymentMode.cash,
          collectedAt: DateTime(2026, 12, 19),
          billDate: DateTime(2026, 12, 19),
        );

        final allUsers = [
          superAdmin,
          akashUser,
          officeUser,
          driverUser,
          collectionUser,
          otherSalesUser,
        ];
        final seeded = await _seedOfflineLedgerState(
          users: allUsers,
          activeUser: superAdmin,
          bill: pb,
          collections: [coll],
        );
        addTearDown(seeded.provider.dispose);
        addTearDown(seeded.auth.dispose);

        tester.view.physicalSize = const Size(412, 915);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        Future<void> pumpAs(UserModel user) async {
          await seeded.auth.login(user.phone, user.password);
          seeded.provider.setCurrentUser(user);
          await tester.pumpWidget(
            MultiProvider(
              providers: [
                ChangeNotifierProvider<AuthProvider>.value(value: seeded.auth),
                ChangeNotifierProvider<CollectionProvider>.value(
                  value: seeded.provider,
                ),
              ],
              child: MaterialApp(
                key: ValueKey('ledger_app_${user.id}'),
                home: const CollectionsListScreen(initialTabIndex: 1),
              ),
            ),
          );
          await tester.pumpAndSettle();
        }

        final editBtnFinder = find.byKey(
          const ValueKey('invoice_edit_payment_btn_shop_manoj_P6923'),
        );

        await pumpAs(superAdmin);
        expect(editBtnFinder, findsOneWidget);

        await pumpAs(akashUser);
        expect(editBtnFinder, findsOneWidget);

        for (final restricted in [
          officeUser,
          driverUser,
          collectionUser,
          otherSalesUser,
        ]) {
          await pumpAs(restricted);
          expect(editBtnFinder, findsNothing);
        }
      },
    );

    testWidgets(
      'Super Admin edits PAID bill on Ledger -> Invoices into Cash + UPI + Dis leaving Pending balance',
      (tester) async {
        final superAdmin = _user(
          UserRole.superAdmin,
          id: 'u_super',
          name: 'Super Admin',
        );
        final pb = PendingBillModel(
          id: 'pb_p6923',
          businessName: 'Purva Enterprises',
          routeId: 'route_1',
          routeName: 'Chakan',
          shopId: 'shop_manoj',
          shopName: 'Manoj Trading Company',
          invoiceDate: DateTime(2026, 12, 19),
          deliveryDate: DateTime(2026, 12, 19),
          billNumber: 'P6923',
          totalAmount: 3036.0,
          collectedAmount: 3036.0,
          status: 'paid',
        );
        final coll = CollectionModel(
          id: 'coll_p6923',
          businessName: 'Purva Enterprises',
          shopId: 'shop_manoj',
          shopName: 'Manoj Trading Company',
          routeId: 'route_1',
          routeName: 'Chakan',
          billNumber: 'P6923',
          billAmount: 3036.0,
          collectedAmount: 3036.0,
          paymentMode: PaymentMode.cash,
          cashDenominations: const {500: 6, 20: 1, 10: 1, 5: 1, 1: 1},
          collectedAt: DateTime(2026, 12, 19),
          billDate: DateTime(2026, 12, 19),
        );

        final seeded = await _seedOfflineLedgerState(
          users: [superAdmin],
          activeUser: superAdmin,
          bill: pb,
          collections: [coll],
        );
        addTearDown(seeded.provider.dispose);
        addTearDown(seeded.auth.dispose);

        tester.view.physicalSize = const Size(412, 915);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider<AuthProvider>.value(value: seeded.auth),
              ChangeNotifierProvider<CollectionProvider>.value(
                value: seeded.provider,
              ),
            ],
            child: const MaterialApp(
              home: CollectionsListScreen(initialTabIndex: 1),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('PAID'), findsOneWidget);

        await tester.tap(
          find.byKey(
            const ValueKey('invoice_edit_payment_btn_shop_manoj_P6923'),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Edit Payment'), findsOneWidget);

        await tester.enterText(
          find.byKey(const ValueKey('split_cash_input')),
          '2000',
        );
        await tester.pump();

        await tester.tap(find.byKey(const ValueKey('split_mode_upi')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('split_upi_input')),
          '500',
        );
        await tester.pumpAndSettle();

        final disFinder = find.byKey(const ValueKey('payment_adj_dis_input'));
        await tester.ensureVisible(disFinder);
        await tester.enterText(disFinder, '36');
        await tester.pumpAndSettle();

        final saveFinder = find.byKey(
          const ValueKey('split_payment_submit_btn'),
        );
        await tester.ensureVisible(saveFinder);
        await tester.tap(saveFinder);
        await tester.pumpAndSettle();

        final updatedPb = seeded.provider.getPendingBillById('pb_p6923')!;
        expect(updatedPb.status, 'partial');
        expect(updatedPb.collectedAmount, closeTo(2500.0, 0.01));
        expect(updatedPb.discountAdjustment, closeTo(36.0, 0.01));
        expect(updatedPb.balanceDue, closeTo(500.0, 0.01));

        expect(seeded.provider.collections.length, 2);
        expect(
          seeded.provider.collections
              .where((c) => c.paymentMode == PaymentMode.cash)
              .single
              .collectedAmount,
          2000.0,
        );
        expect(
          seeded.provider.collections
              .where((c) => c.paymentMode == PaymentMode.upi)
              .single
              .collectedAmount,
          500.0,
        );
        expect(find.text('PENDING'), findsOneWidget);
        expect(find.textContaining('Collect (₹500)'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'CollectionDetailsDialog on Daily tab also edits cleanly on narrow mobile without overflow',
      (tester) async {
        final superAdmin = _user(
          UserRole.superAdmin,
          id: 'u_super',
          name: 'Super Admin',
        );
        final today = DateTime.now();
        final pb = PendingBillModel(
          id: 'pb_daily_1',
          businessName: 'Purva Enterprises',
          routeId: 'route_1',
          routeName: 'Chakan',
          shopId: 'shop_manoj',
          shopName: 'Manoj Trading Company',
          invoiceDate: today,
          deliveryDate: today,
          billNumber: 'P9001',
          totalAmount: 1000.0,
          collectedAmount: 600.0,
          status: 'partial',
        );
        final coll = CollectionModel(
          id: 'coll_daily_1',
          businessName: 'Purva Enterprises',
          shopId: 'shop_manoj',
          shopName: 'Manoj Trading Company',
          routeId: 'route_1',
          routeName: 'Chakan',
          billNumber: 'P9001',
          billAmount: 1000.0,
          collectedAmount: 600.0,
          paymentMode: PaymentMode.cash,
          collectedAt: today,
          billDate: today,
        );

        final seeded = await _seedOfflineLedgerState(
          users: [superAdmin],
          activeUser: superAdmin,
          bill: pb,
          collections: [coll],
        );
        addTearDown(seeded.provider.dispose);
        addTearDown(seeded.auth.dispose);

        tester.view.physicalSize = const Size(360, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider<AuthProvider>.value(value: seeded.auth),
              ChangeNotifierProvider<CollectionProvider>.value(
                value: seeded.provider,
              ),
            ],
            child: const MaterialApp(
              home: CollectionsListScreen(initialTabIndex: 0),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const ValueKey('ledger_card_coll_daily_1')));
        await tester.pumpAndSettle();

        final editBtn = find.byKey(
          const ValueKey('collection_details_edit_btn_coll_daily_1'),
        );
        expect(editBtn, findsOneWidget);
        await tester.ensureVisible(editBtn);
        await tester.tap(editBtn);
        await tester.pumpAndSettle();

        expect(find.text('Edit Payment'), findsOneWidget);
        await tester.enterText(
          find.byKey(const ValueKey('split_cash_input')),
          '1000',
        );
        await tester.pumpAndSettle();

        final saveFinder = find.byKey(
          const ValueKey('split_payment_submit_btn'),
        );
        await tester.ensureVisible(saveFinder);
        await tester.tap(saveFinder);
        await tester.pumpAndSettle();

        final updatedPb = seeded.provider.getPendingBillById('pb_daily_1')!;
        expect(updatedPb.isPaid, isTrue);
        expect(updatedPb.collectedAmount, 1000.0);
        expect(seeded.provider.collections.single.collectedAmount, 1000.0);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
