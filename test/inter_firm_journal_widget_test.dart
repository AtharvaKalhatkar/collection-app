import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:daily_collection_app/models/collection_model.dart';
import 'package:daily_collection_app/models/pending_bill_model.dart';
import 'package:daily_collection_app/models/shop_model.dart';
import 'package:daily_collection_app/providers/collection_provider.dart';
import 'package:daily_collection_app/services/supabase_service.dart';
import 'package:daily_collection_app/widgets/erp_inter_firm_journal_dialog.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late CollectionProvider p;
  setUp(() async {
    SupabaseService.forceTestOffline = true;
    SharedPreferences.setMockInitialValues({
      'app_sample_data_initialized_v1': true,
      'forced_clean_transactions_v5': true,
    });
    p = CollectionProvider(autoInitialize: false);
    await p.initialize();
    await p.addShopsBulk([
      ShopModel(
        id: 'v',
        name: 'V Mart',
        routeId: 'r',
        routeName: 'Route',
        mobileNumber: '',
        address: '',
      ),
    ]);
    for (final e in {'P': 2000.0, 'M': 4000.0}.entries) {
      await p.addPendingBill(
        PendingBillModel(
          id: e.key,
          businessName: e.key == 'P' ? 'Purva Enterprises' : 'Manas Sales',
          shopId: 'v',
          shopName: 'V Mart',
          routeId: 'r',
          routeName: 'Route',
          billNumber: e.key,
          totalAmount: e.value,
          invoiceDate: DateTime(2026, 1, 1),
          deliveryDate: DateTime(2026, 1, 1),
        ),
      );
    }
  });
  tearDown(() => p.dispose());

  Future<void> open(
    WidgetTester t, {
    int tab = 1,
    Size size = const Size(1200, 1000),
  }) async {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await t.pumpWidget(
      ChangeNotifierProvider.value(
        value: p,
        child: MaterialApp(
          home: Scaffold(body: ErpInterFirmJournalDialog(initialTab: tab)),
        ),
      ),
    );
    await t.pumpAndSettle();
  }

  Future<void> choose(WidgetTester t, String key, String text) async {
    final field = find.byKey(ValueKey(key));
    await t.ensureVisible(field);
    await t.tap(field);
    await t.pumpAndSettle();
    await t.tap(find.textContaining(text).last);
    await t.pumpAndSettle();
  }

  Future<void> save(WidgetTester t) async {
    await t.runAsync(() async {
      await t.tap(find.byKey(const ValueKey('jv-save')));
      for (var i = 0; i < 200; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
        if (!SupabaseService.localTransactionActive) break;
      }
    });
    await t.pumpAndSettle();
  }

  testWidgets(
    'F6 full receipt then F7 against reference saves one collection and shows ledger',
    (t) async {
      await open(t, tab: 0);
      await choose(t, 'Party A/c-null', 'V Mart');
      await t.enterText(find.byKey(const ValueKey('jv-receipt-total')), '6000');
      await t.ensureVisible(find.byKey(const ValueKey('jv-bill-P')));
      await t.tap(find.byKey(const ValueKey('jv-bill-P')));
      await t.pumpAndSettle();
      expect(find.textContaining('On Account: ₹4,000'), findsOneWidget);
      await save(t);
      expect(p.collections.single.advanceCredited, 4000);
      expect(find.text('F7 · Journal Voucher'), findsOneWidget);
      await t.ensureVisible(find.byKey(const ValueKey('jv-bill-M')));
      await t.tap(find.byKey(const ValueKey('jv-bill-M')));
      await t.pumpAndSettle();
      await t.enterText(find.byKey(const ValueKey('jv-amount-M')), '2500');
      await save(t);
      expect(p.collections.length, 1);
      expect(p.collections.single.collectedAmount, 6000);
      expect(p.collections.single.interFirmJournals.single.amount, 2500);
      expect(p.getPendingBillById('M')!.balanceDue, 1500);
      expect(find.text('Receipt / Journal Register & Ledger'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets('invalid JV remains open with error and no mutation', (t) async {
    await t.runAsync(
      () => p.recordAccountingReceipt(
        receiptId: 'rc',
        firm: 'Purva Enterprises',
        shopId: 'v',
        amount: 5000,
        mode: PaymentMode.upi,
        bankLedger: 'Union Bank',
        date: DateTime(2026, 1, 2),
        allocations: {'P': 2000},
      ),
    );
    await open(t);
    await choose(t, 'Original receipt / On Account-null', 'V Mart');
    await t.tap(find.byKey(const ValueKey('jv-bill-M')));
    await t.pumpAndSettle();
    await save(t);
    expect(find.byKey(const ValueKey('jv-error')), findsOneWidget);
    expect(p.collections.single.interFirmJournals, isEmpty);
    expect(p.getPendingBillById('M')!.balanceDue, 4000);
  });

  testWidgets(
    'mobile journal empty state and receipt form fit without overflow',
    (t) async {
      await open(t, size: const Size(412, 915));
      expect(
        find.textContaining('No unused On Account receipt'),
        findsOneWidget,
      );
      expect(t.takeException(), isNull);
      await t.tap(find.text('F6 Receipt'));
      await t.pumpAndSettle();
      await choose(t, 'Party A/c-null', 'V Mart');
      await t.ensureVisible(find.byKey(const ValueKey('jv-bill-P')));
      await t.tap(find.byKey(const ValueKey('jv-bill-P')));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
    },
  );
}
