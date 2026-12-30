import 'dart:convert';

import 'package:daily_collection_app/models/collection_model.dart';
import 'package:daily_collection_app/models/erp_billing_models.dart';
import 'package:daily_collection_app/models/order_model.dart';
import 'package:daily_collection_app/models/pending_bill_model.dart';
import 'package:daily_collection_app/models/user_model.dart';
import 'package:daily_collection_app/providers/auth_provider.dart';
import 'package:daily_collection_app/providers/collection_provider.dart';
import 'package:daily_collection_app/screens/multi_bill_payment_screen.dart';
import 'package:daily_collection_app/screens/pending_bills_list_screen.dart';
import 'package:daily_collection_app/services/supabase_service.dart';
import 'package:daily_collection_app/utils/theme.dart';
import 'package:daily_collection_app/widgets/erp_order_billing_sheet_dialog.dart';
import 'package:daily_collection_app/widgets/erp_receipt_collection_panel.dart';
import 'package:daily_collection_app/widgets/split_payment_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _BillTombstoneCloudDb {
  final Map<String, SalesBillModel> salesBills = {};
  final Map<String, PurchaseBillModel> purchaseBills = {};
  final Map<String, PendingBillModel> pendingBills = {};
  final Map<String, CollectionModel> collections = {};
  final Set<String> deletedPendingBillTombstones = {};
  final Set<String> deletedSalesBillTombstones = {};
  final Set<String> deletedPurchaseBillTombstones = {};
}

class _FakeBillDeleteCloud extends SupabaseService {
  final _BillTombstoneCloudDb db;
  bool online;

  _FakeBillDeleteCloud(this.db, {this.online = true}) : super.forTesting();

  @override
  bool get isTestMode => true;

  @override
  bool get isInitialized => online;

  @override
  bool get isCloudOnline => online;

  @override
  Future<CloudFetchResult<String>>
  fetchDeletedPendingBillTombstonesWithStatus() async {
    if (!online) return const CloudFetchResult(success: false, items: []);
    return CloudFetchResult(
      success: true,
      items: db.deletedPendingBillTombstones.toList(),
    );
  }

  @override
  Future<bool> saveDeletedPendingBillTombstones(List<String> billIds) async {
    if (!online) return false;
    db.deletedPendingBillTombstones
      ..clear()
      ..addAll(billIds);
    return true;
  }

  @override
  Future<CloudFetchResult<String>>
  fetchDeletedSalesBillTombstonesWithStatus() async {
    if (!online) return const CloudFetchResult(success: false, items: []);
    return CloudFetchResult(
      success: true,
      items: db.deletedSalesBillTombstones.toList(),
    );
  }

  @override
  Future<bool> saveDeletedSalesBillTombstones(List<String> billIds) async {
    if (!online) return false;
    db.deletedSalesBillTombstones
      ..clear()
      ..addAll(billIds);
    return true;
  }

  @override
  Future<CloudFetchResult<String>>
  fetchDeletedPurchaseBillTombstonesWithStatus() async {
    if (!online) return const CloudFetchResult(success: false, items: []);
    return CloudFetchResult(
      success: true,
      items: db.deletedPurchaseBillTombstones.toList(),
    );
  }

  @override
  Future<bool> saveDeletedPurchaseBillTombstones(List<String> billIds) async {
    if (!online) return false;
    db.deletedPurchaseBillTombstones
      ..clear()
      ..addAll(billIds);
    return true;
  }

  @override
  Future<CloudFetchResult<PendingBillModel>>
  fetchPendingBillsIncremental({
    Map<String, PendingBillModel> cachedById = const {},
  }) async {
    if (!online) return const CloudFetchResult(success: false, items: []);
    return CloudFetchResult(success: true, items: db.pendingBills.values.toList());
  }

  @override
  Future<bool> savePendingBill(PendingBillModel bill) async {
    if (!online) return false;
    db.pendingBills[bill.id] = bill;
    return true;
  }

  @override
  Future<bool> savePendingBillsBulk(List<PendingBillModel> bills) async {
    if (!online) return false;
    for (final b in bills) {
      db.pendingBills[b.id] = b;
    }
    return true;
  }

  @override
  Future<bool> deletePendingBill(String id) async {
    if (!online) return false;
    db.pendingBills.remove(id);
    return true;
  }

  @override
  Future<bool> deletePendingBillsBulk(List<String> ids) async {
    if (!online) return false;
    for (final id in ids) {
      db.pendingBills.remove(id);
    }
    return true;
  }

  @override
  Future<CloudFetchResult<CollectionModel>>
  fetchCollectionsIncremental({
    Map<String, CollectionModel> cachedById = const {},
  }) async {
    if (!online) return const CloudFetchResult(success: false, items: []);
    return CloudFetchResult(success: true, items: db.collections.values.toList());
  }

  @override
  Future<bool> saveCollectionsBulk(List<CollectionModel> collections) async {
    if (!online) return false;
    for (final c in collections) {
      db.collections[c.id] = c;
    }
    return true;
  }

  @override
  Future<bool> deleteCollectionsBulk(List<String> ids) async {
    if (!online) return false;
    for (final id in ids) {
      db.collections.remove(id);
    }
    return true;
  }

  @override
  Future<CloudFetchResult<SalesBillModel>> fetchSalesBillsWithStatus() async {
    if (!online) return const CloudFetchResult(success: false, items: []);
    return CloudFetchResult(success: true, items: db.salesBills.values.toList());
  }

  @override
  Future<bool> saveSalesBillsBulk(List<SalesBillModel> bills) async {
    if (!online) return false;
    for (final b in bills) {
      db.salesBills[b.id] = b;
    }
    return true;
  }

  @override
  Future<bool> deleteSalesBillsBulk(List<String> ids) async {
    if (!online) return false;
    for (final id in ids) {
      db.salesBills.remove(id);
    }
    return true;
  }

  @override
  Future<CloudFetchResult<PurchaseBillModel>>
  fetchPurchaseBillsWithStatus() async {
    if (!online) return const CloudFetchResult(success: false, items: []);
    return CloudFetchResult(
      success: true,
      items: db.purchaseBills.values.toList(),
    );
  }

  @override
  Future<bool> savePurchaseBillsBulk(List<PurchaseBillModel> bills) async {
    if (!online) return false;
    for (final b in bills) {
      db.purchaseBills[b.id] = b;
    }
    return true;
  }

  @override
  Future<bool> deletePurchaseBillsBulk(List<String> ids) async {
    if (!online) return false;
    for (final id in ids) {
      db.purchaseBills.remove(id);
    }
    return true;
  }

  @override
  Future<CloudFetchResult<DeliveryDispatchModel>>
  fetchDeliveryDispatchesWithStatus() async =>
      const CloudFetchResult(success: true, items: []);

  @override
  Future<bool> deleteDeliveryDispatchesBulk(List<String> pendingBillIds) async =>
      online;
}

class _TestOfficeAuth extends AuthProvider {
  final UserModel user;
  _TestOfficeAuth(this.user);
  @override
  Future<void> initialize() async {}
  @override
  UserModel? get currentUser => user;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final officeUser = UserModel.getInitialUsers().firstWhere((u) => u.isOffice);
  final superAdmin = UserModel(
    id: 'super-admin-1',
    name: 'Super Admin',
    phone: '9000000000',
    password: 'test',
    role: UserRole.superAdmin,
  );
  final date = DateTime(2026, 12, 30);

  setUp(() {
    SupabaseService.forceTestOffline = true;
    SharedPreferences.setMockInitialValues({
      'app_sample_data_initialized_v1': true,
      'forced_clean_transactions_v5': true,
    });
  });

  tearDown(() {
    SupabaseService.forceTestOffline = null;
  });

  group('Bill deletion & cloud tombstones', () {
    test(
      'single-bill allocated receipt deletes with its bill; shared receipt detaches cleanly leaving sibling bill intact',
      () async {
        final provider = CollectionProvider(autoInitialize: false);
        await provider.initialize();
        provider.setCurrentUser(officeUser);
        addTearDown(provider.dispose);

        final route = await provider.addRoute(name: 'Chakan');
        final shop = await provider.addShop(
          name: 'Sun Mart',
          address: 'Main',
          mobileNumber: '9800000001',
          routeId: route.id,
          routeName: route.name,
        );

        final sb1 = await provider.createSalesBill(
          SalesBillModel(
            id: 'sb_53',
            billNumber: 'PE-2612-053',
            firm: 'Purva Enterprises',
            routeId: route.id,
            routeName: route.name,
            shopId: shop.id,
            shopName: shop.name,
            billDate: date,
            items: const [],
            subtotal: 480,
            totalGst: 0,
            roundOff: 0,
            grandTotal: 480,
            pendingBillId: 'pb_sb_53',
          ),
          deductStock: false,
        );
        final sb2 = await provider.createSalesBill(
          SalesBillModel(
            id: 'sb_54',
            billNumber: 'PE-2612-054',
            firm: 'Purva Enterprises',
            routeId: route.id,
            routeName: route.name,
            shopId: shop.id,
            shopName: shop.name,
            billDate: date,
            items: const [],
            subtotal: 202,
            totalGst: 0,
            roundOff: 0,
            grandTotal: 202,
            pendingBillId: 'pb_sb_54',
          ),
          deductStock: false,
        );
        await provider.addPendingBill(
          PendingBillModel(
            id: 'pb_single_alloc',
            businessName: 'Purva Enterprises',
            routeId: route.id,
            routeName: route.name,
            shopId: shop.id,
            shopName: shop.name,
            invoiceDate: date,
            deliveryDate: date,
            billNumber: 'PE-SINGLE-1',
            totalAmount: 150,
          ),
        );

        // Single-bill accounting receipt uses billAllocations of length 1.
        await provider.recordPaymentForBills(
          allocations: {'pb_single_alloc': 150},
          amount: 150,
          paymentMode: PaymentMode.upi,
          bankName: 'Union Bank',
          receivingFirm: 'Purva Enterprises',
          collectionDate: date,
          receiptId: 'rc_single',
        );
        expect(provider.hasSharedReceiptForPendingBill('pb_single_alloc'), isFalse);
        await provider.deletePendingBill('pb_single_alloc');
        expect(provider.getPendingBillById('pb_single_alloc'), isNull);
        expect(provider.collections.any((c) => c.id == 'rc_single'), isFalse);

        // Combined receipt covering two bills (PE-2612-053 + PE-2612-054).
        await provider.recordPaymentForBills(
          allocations: {sb1.pendingBillId: 480, sb2.pendingBillId: 202},
          amount: 682,
          paymentMode: PaymentMode.upi,
          bankName: 'Union Bank',
          receivingFirm: 'Purva Enterprises',
          collectionDate: date,
          receiptId: 'rc_shared',
        );

        expect(provider.hasSharedReceiptForSalesBill(sb1), isTrue);
        await expectLater(
          provider.deleteSalesBill(sb1.id, reverseStock: false),
          throwsStateError,
        );
        expect(provider.salesBills.any((b) => b.id == sb1.id), isTrue);

        // Detaching deletes PE-2612-053 and updates the shared receipt to ₹202 for PE-2612-054.
        final deleted1 = await provider.deleteSalesBill(
          sb1.id,
          reverseStock: false,
          detachSharedReceipts: true,
        );
        expect(deleted1, isTrue);
        expect(provider.salesBills.any((b) => b.id == sb1.id), isFalse);
        expect(provider.getPendingBillById(sb1.pendingBillId), isNull);
        expect(provider.salesBills.any((b) => b.id == sb2.id), isTrue);
        expect(provider.getPendingBillById(sb2.pendingBillId)!.isPaid, isTrue);

        final updatedShared = provider.collections.singleWhere(
          (c) => c.id == 'rc_shared',
        );
        expect(updatedShared.collectedAmount, 202);
        expect(updatedShared.billNumber, 'PE-2612-054');
        expect(updatedShared.billAllocations.length, 1);

        // Now deleting the second bill via deleteBillSummary removes the Linked SalesBill and deletes the last receipt!
        final summary2 = provider.getAllBillSummaries(forShopId: shop.id).single;
        expect(provider.hasSharedReceiptForBillSummary(summary2), isFalse);
        await provider.deleteBillSummary(summary2);
        expect(provider.salesBills.any((b) => b.id == sb2.id), isFalse);
        expect(provider.getPendingBillById(sb2.pendingBillId), isNull);
        expect(provider.collections, isEmpty);
      },
    );

    test(
      'Sales Bill and Purchase Bill tombstones prevent resurrection across synced devices',
      () async {
        final db = _BillTombstoneCloudDb();
        final sb = SalesBillModel(
          id: 'sb_tomb_1',
          billNumber: 'PE-TOMB-1',
          firm: 'Purva Enterprises',
          routeId: 'r1',
          routeName: 'Chakan',
          shopId: 's1',
          shopName: 'Sun Mart',
          billDate: date,
          items: const [],
          subtotal: 500,
          totalGst: 0,
          roundOff: 0,
          grandTotal: 500,
          pendingBillId: 'pb_sb_tomb_1',
        );
        final pb = PurchaseBillModel(
          id: 'pur_tomb_1',
          billNumber: 'PUR-101',
          firm: 'Purva Enterprises',
          supplierName: 'DR OETKER',
          purchaseDate: date,
          items: const [],
          subtotal: 1000,
          totalGst: 0,
          roundOff: 0,
          grandTotal: 1000,
        );
        db.salesBills[sb.id] = sb;
        db.purchaseBills[pb.id] = pb;

        final cloudA = _FakeBillDeleteCloud(db, online: true);
        final providerA = CollectionProvider(supabase: cloudA, autoInitialize: false);
        await providerA.initialize();
        await providerA.syncAllWithCloud(notify: false);
        addTearDown(providerA.dispose);
        expect(providerA.salesBills.map((b) => b.id), contains(sb.id));
        expect(providerA.purchaseBills.map((b) => b.id), contains(pb.id));

        // Simulate stale cloud resurrection (e.g., another device writes old rows back after A deleted).
        await providerA.deleteSalesBill(sb.id, reverseStock: false);
        await providerA.deletePurchaseBill(pb.id, reverseStock: false);
        expect(db.deletedSalesBillTombstones, contains(sb.id));
        expect(db.deletedPurchaseBillTombstones, contains(pb.id));

        db.salesBills[sb.id] = sb;
        db.purchaseBills[pb.id] = pb;
        await providerA.syncAllWithCloud(notify: false);
        expect(providerA.salesBills.any((b) => b.id == sb.id), isFalse);
        expect(providerA.purchaseBills.any((b) => b.id == pb.id), isFalse);
        expect(db.salesBills.containsKey(sb.id), isFalse);
        expect(db.purchaseBills.containsKey(pb.id), isFalse);
      },
    );

    testWidgets(
      'PendingBillsListScreen deletes bill covered by shared multi-bill receipt without silent error',
      (tester) async {
        tester.view.physicalSize = const Size(1200, 950);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        SharedPreferences.setMockInitialValues({
          'app_sample_data_initialized_v1': true,
          'forced_clean_transactions_v5': true,
          'app_users_cache_v1': jsonEncode([superAdmin.toJson()]),
          'current_logged_in_user_id_v1': superAdmin.id,
        });
        final provider = CollectionProvider(autoInitialize: false);
        await provider.initialize();
        provider.setCurrentUser(superAdmin);
        final auth = _TestOfficeAuth(superAdmin);
        addTearDown(provider.dispose);
        addTearDown(auth.dispose);

        final route = await provider.addRoute(name: 'Chakan');
        final shop = await provider.addShop(
          name: 'KE Mart',
          address: 'Main',
          mobileNumber: '9800000002',
          routeId: route.id,
          routeName: route.name,
        );
        final pb1 = PendingBillModel(
          id: 'pb_sb_ui_1',
          businessName: 'Purva Enterprises',
          routeId: route.id,
          routeName: route.name,
          shopId: shop.id,
          shopName: shop.name,
          invoiceDate: date,
          deliveryDate: date,
          billNumber: 'PE-UI-1',
          totalAmount: 160,
        );
        final pb2 = PendingBillModel(
          id: 'pb_sb_ui_2',
          businessName: 'Purva Enterprises',
          routeId: route.id,
          routeName: route.name,
          shopId: shop.id,
          shopName: shop.name,
          invoiceDate: date,
          deliveryDate: date,
          billNumber: 'PE-UI-2',
          totalAmount: 160,
        );

        await provider.addPendingBill(pb1);
        await provider.addPendingBill(pb2);
        await provider.recordPaymentForBills(
          allocations: {pb1.id: 160, pb2.id: 160},
          amount: 320,
          paymentMode: PaymentMode.cheque,
          chequeNumber: '087656',
          bankName: 'RSBL',
          receivingFirm: 'Purva Enterprises',
          chequeDate: date,
          collectionDate: date,
          receiptId: 'rc_ui_shared',
        );

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider<CollectionProvider>.value(value: provider),
              ChangeNotifierProvider<AuthProvider>.value(value: auth),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              home: const PendingBillsListScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Switch status filter dropdown to 'Paid Only' where PE-UI-1 lives.
        await tester.tap(find.text('Pending Only'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Paid Only').last);
        await tester.pumpAndSettle();
        expect(find.textContaining('PE-UI-1'), findsOneWidget);
        tester.takeException();

        final pe1Card = find
            .ancestor(
              of: find.textContaining('PE-UI-1'),
              matching: find.byType(Card),
            )
            .first;
        await tester.tap(
          find.descendant(
            of: pe1Card,
            matching: find.byIcon(Icons.more_vert),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Delete Bill'));
        await tester.pumpAndSettle();

        expect(
          find.textContaining('shares a combined receipt'),
          findsOneWidget,
        );
        await tester.tap(find.widgetWithText(ElevatedButton, 'Delete'));
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(provider.getPendingBillById('pb_sb_ui_1'), isNull);
        expect(provider.collections.single.collectedAmount, 160);
      },
    );
  });

  group('ERP Tally keyboard payment update without Cash Counter / QR / Cheque Photo', () {
    testWidgets(
      'Inline ERP SplitPaymentEntryForm hides QR, cheque camera and cash counter, and shows Purva & Manas UPI and Cheque banks',
      (tester) async {
        SplitPaymentResult? submitted;
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: SplitPaymentEntryForm(
                  billTotal: 500,
                  balanceDue: 500,
                  firmName: 'Purva Enterprises',
                  prefillFullCash: false,
                  erpMode: true,
                  showCashCounter: false,
                  showCashCounterOnCash: false,
                  onSubmit: (res) => submitted = res,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey('split_cash_counter')), findsNothing);

        // UPI defaults to Purva (Union Bank), hides Show QR, and switches to Manas (CC Bank / Current Bank).
        await tester.enterText(
          find.byKey(const ValueKey('split_upi_input')),
          '500',
        );
        await tester.pumpAndSettle();
        expect(find.text('Show QR'), findsNothing);
        expect(find.text('Union Bank'), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('split_erp_firm_Manas Sales')));
        await tester.pumpAndSettle();
        expect(find.text('CC Bank'), findsOneWidget);
        expect(find.text('Current Bank'), findsOneWidget);

        // Cheque hides Capture cheque photo and shows Purva Cheque Deposit Bank (RSBL / Union Bank).
        await tester.enterText(
          find.byKey(const ValueKey('split_upi_input')),
          '0',
        );
        await tester.enterText(
          find.byKey(const ValueKey('split_cheque_input')),
          '500',
        );
        await tester.pumpAndSettle();
        expect(find.text('Capture cheque photo'), findsNothing);
        await tester.tap(
          find.byKey(const ValueKey('split_erp_firm_Purva Enterprises')),
        );
        await tester.pumpAndSettle();
        expect(find.text('RSBL'), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('split_bank_chip_RSBL')));
        await tester.enterText(
          find.byKey(const ValueKey('split_cheque_no_input')),
          '112233',
        );
        await tester.enterText(
          find.byKey(const ValueKey('split_cheque_bank_input')),
          'HDFC Bank',
        );
        await tester.tap(find.byKey(const ValueKey('split_payment_submit_btn')));
        await tester.pumpAndSettle();

        expect(submitted, isNotNull);
        expect(submitted!.legs.single.bankName, 'RSBL');
        expect(submitted!.legs.single.chequeNumber, '112233');
        expect(submitted!.note, contains('Cheque issuing bank: HDFC Bank'));
      },
    );

    testWidgets(
      'MultiBillPaymentScreen in erpMode omits Cash counter, Show QR and Cheque photo',
      (tester) async {
        final provider = CollectionProvider(autoInitialize: false);
        await provider.initialize();
        provider.setCurrentUser(officeUser);
        addTearDown(provider.dispose);
        final route = await provider.addRoute(name: 'Chakan');
        final shop = await provider.addShop(
          name: 'Sun Mart',
          address: 'Main',
          mobileNumber: '9800000003',
          routeId: route.id,
          routeName: route.name,
        );
        await provider.addPendingBill(
          PendingBillModel(
            id: 'pb_m1',
            businessName: 'Purva Enterprises',
            routeId: route.id,
            routeName: route.name,
            shopId: shop.id,
            shopName: shop.name,
            invoiceDate: date,
            deliveryDate: date,
            billNumber: 'PE-M1',
            totalAmount: 300,
          ),
        );

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider<CollectionProvider>.value(value: provider),
            ],
            child: const MaterialApp(
              home: MultiBillPaymentScreen(erpMode: true),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Cash counter (optional)'), findsNothing);
        final upiMode = find.byKey(const ValueKey('multi_mode_upi'));
        await tester.scrollUntilVisible(
          upiMode,
          300,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        await tester.tap(upiMode);
        await tester.pumpAndSettle();
        expect(find.text('Show QR'), findsNothing);
        final chqMode = find.byKey(const ValueKey('multi_mode_cheque'));
        await tester.scrollUntilVisible(
          chqMode,
          300,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        await tester.tap(chqMode);
        await tester.pumpAndSettle();
        expect(find.text('Capture cheque photo'), findsNothing);
      },
    );

    testWidgets(
      'Tally F6 Keyboard Receipt Voucher supports keyboard entry for Manas UPI and Purva Cheque without QR, cheque photo, or cash counter',
      (tester) async {
        tester.view.physicalSize = const Size(1400, 950);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final provider = CollectionProvider(autoInitialize: false);
        await provider.initialize();
        provider.setCurrentUser(officeUser);
        final auth = _TestOfficeAuth(officeUser);
        addTearDown(provider.dispose);
        addTearDown(auth.dispose);

        final route = await provider.addRoute(name: 'Chakan');
        final shop = await provider.addShop(
          name: 'Sun Mart',
          address: 'Main',
          mobileNumber: '9800000004',
          routeId: route.id,
          routeName: route.name,
        );
        await provider.addPendingBill(
          PendingBillModel(
            id: 'pb_wiz_1',
            businessName: 'Purva Enterprises',
            routeId: route.id,
            routeName: route.name,
            shopId: shop.id,
            shopName: shop.name,
            invoiceDate: date,
            deliveryDate: date,
            billNumber: 'PE-WIZ-1',
            totalAmount: 1000,
          ),
        );

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider<CollectionProvider>.value(value: provider),
              ChangeNotifierProvider<AuthProvider>.value(value: auth),
            ],
            child: const MaterialApp(
              home: Scaffold(body: ErpReceiptCollectionPanel()),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // 1. Cross-firm Manas UPI CC Bank via pure keyboard steps!
        await tester.tap(find.byKey(const ValueKey('erp_receipt_new_btn')));
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey('split_cash_counter')), findsNothing);
        expect(find.text('Show QR'), findsNothing);
        expect(find.text('Capture cheque photo'), findsNothing);

        // Bill Search Enter -> Date Enter -> Amount Enter -> Mode ArrowDown(UPI) + Enter -> Firm ArrowDown(Manas) + Enter -> Bank(CC Bank) Enter -> UTR -> Enter -> Accept!
        await tester.enterText(
          find.byKey(const ValueKey('receipt_wizard_bill_search')),
          'PE-WIZ-1',
        );
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter); // Date focused
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter); // Amount focused
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('receipt_wizard_amount_field')),
          '400',
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.enter); // Mode focused
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown); // UPI
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter); // Firm focused
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown); // Manas Sales
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter); // Bank focused (CC Bank)
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter); // Ref focused
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('receipt_wizard_ref_field')),
          'UTR9988',
        );
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter); // Accept dialog
        await tester.pumpAndSettle();
        expect(find.text('Accept Receipt Voucher?'), findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();

        expect(provider.collections.length, 1);
        final upiReceipt = provider.collections.first;
        expect(upiReceipt.businessName, 'Manas Sales');
        expect(upiReceipt.paymentMode, PaymentMode.upi);
        expect(upiReceipt.bankName, 'CC Bank');
        expect(upiReceipt.referenceNumber, 'UTR9988');
        expect(upiReceipt.collectedAmount, 400);
        expect(upiReceipt.interFirmJournals, isNotEmpty);

        // 2. Remaining ₹600 via Purva Cheque (RSBL + Cheque No + Issuing Bank) via keyboard!
        await tester.tap(find.byKey(const ValueKey('erp_receipt_new_btn')));
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter); // Date
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter); // Amount (600)
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter); // Mode
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown); // UPI
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown); // Bank/NEFT
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown); // Cheque
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter); // Firm (Purva)
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter); // Deposit Bank (RSBL)
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter); // Cheque No
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('receipt_wizard_cheque_no_field')),
          '654321',
        );
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter); // Cheque Date
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter); // Party Bank
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('receipt_wizard_cheque_bank_field')),
          'SBI Chakan',
        );
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter); // Narration
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter); // Accept dialog
        await tester.pumpAndSettle();
        expect(find.text('Accept Receipt Voucher?'), findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();

        expect(provider.collections.length, 2);
        final chqReceipt = provider.collections.first;
        expect(chqReceipt.paymentMode, PaymentMode.cheque);
        expect(chqReceipt.bankName, 'RSBL');
        expect(chqReceipt.chequeNumber, '654321');
        expect(chqReceipt.remarks, contains('Cheque issuing bank: SBI Chakan'));
        expect(chqReceipt.collectedAmount, 600);
        expect(provider.getPendingBillById('pb_wiz_1')!.isPaid, isTrue);
      },
    );

    testWidgets(
      'SFA Auto Order Billing & Load Sheet shows Delete button in front of every product row and saves deletion',
      (tester) async {
        tester.view.physicalSize = const Size(1400, 950);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final provider = CollectionProvider(autoInitialize: false);
        await provider.initialize();
        provider.setCurrentUser(officeUser);
        final auth = _TestOfficeAuth(officeUser);
        addTearDown(provider.dispose);
        addTearDown(auth.dispose);

        final route = await provider.addRoute(name: 'Chakan');
        final shop = await provider.addShop(
          name: 'Trimurti Super Market',
          address: 'Main',
          mobileNumber: '9800000005',
          routeId: route.id,
          routeName: route.name,
        );
        final item1 = OrderItem(
          productId: 'prod_del_1',
          productName: 'T SOAP GLOW S&T 100gx4',
          company: 'Wipro',
          category: 'Soaps',
          packing: 'Rs.150',
          cases: 1,
          units: 0,
          pcsPerOuter: 10,
          rate: 100,
          quantity: 10,
        );
        final item2 = OrderItem(
          productId: 'prod_del_2',
          productName: 'FENA SOAP 210GM',
          company: 'Fena',
          category: 'Detergent',
          packing: 'Rs.10',
          cases: 1,
          units: 0,
          pcsPerOuter: 5,
          rate: 10,
          quantity: 5,
        );
        final order = SalesOrderModel(
          id: 'ord_del_line_1',
          orderNumber: 'ORD-261230-7747-P',
          firm: 'Purva Enterprises',
          routeId: route.id,
          routeName: route.name,
          shopId: shop.id,
          shopName: shop.name,
          shopMobile: shop.mobileNumber,
          salesmanName: 'Akash',
          orderDate: date,
          items: [item1, item2],
          totalAmount: 1050,
          totalQuantity: 15,
        );
        await provider.addSalesOrder(order);

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider<CollectionProvider>.value(value: provider),
              ChangeNotifierProvider<AuthProvider>.value(value: auth),
            ],
            child: MaterialApp(
              home: Scaffold(
                body: ErpOrderBillingSheetDialog(
                  firmName: 'Purva Enterprises',
                  orders: [order],
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final del1 = find.byKey(
          ValueKey('sfa_order_line_delete_${order.id}__${item1.cartKey}'),
        );
        expect(del1, findsOneWidget);
        await tester.tap(del1);
        await tester.pumpAndSettle();
        expect(del1, findsNothing);

        await tester.tap(find.byKey(const ValueKey('sfa_save_edits_btn')));
        await tester.pumpAndSettle();

        final savedOrder = provider.salesOrders.singleWhere(
          (o) => o.id == order.id,
        );
        expect(savedOrder.items.length, 1);
        expect(savedOrder.items.single.productId, 'prod_del_2');

        // Also switch to 2. Products tab and verify delete button exists there too!
        await tester.tap(find.byKey(const ValueKey('sfa_continue_products_btn')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(ValueKey('sfa_sku_delete_${item2.cartKey}')),
          findsOneWidget,
        );
      },
    );
  });
}
