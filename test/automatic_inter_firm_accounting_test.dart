import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:daily_collection_app/models/collection_model.dart';
import 'package:daily_collection_app/models/pending_bill_model.dart';
import 'package:daily_collection_app/models/erp_billing_models.dart';
import 'package:daily_collection_app/providers/collection_provider.dart';
import 'package:daily_collection_app/services/receipt_accounting_service.dart';
import 'package:daily_collection_app/services/erp_accounting_report_service.dart';
import 'package:daily_collection_app/services/supabase_service.dart';
import 'package:daily_collection_app/services/tally_integration_service.dart';

const purva = 'Purva Enterprises', manas = 'Manas Sales';
final paymentDate = DateTime(2026, 12, 24);
PendingBillModel bill(
  String id,
  String firm,
  double amount, {
  BillingType type = BillingType.withGst,
  String shop = 'v',
}) => PendingBillModel(
  id: id,
  businessName: firm,
  shopId: shop,
  shopName: 'V Mart',
  routeId: 'r',
  routeName: 'Route',
  billNumber: id,
  totalAmount: amount,
  invoiceDate: DateTime(2026, 12, 1),
  deliveryDate: DateTime(2026, 12, 1),
  billingType: type,
);
SalesBillModel sale(PendingBillModel b) => SalesBillModel(
  id: 'sale-${b.id}',
  billNumber: b.billNumber,
  firm: b.businessName,
  routeId: b.routeId,
  routeName: b.routeName,
  shopId: b.shopId,
  shopName: b.shopName,
  billDate: b.invoiceDate,
  items: const [],
  subtotal: b.totalAmount,
  totalGst: 0,
  grandTotal: b.totalAmount,
  pendingBillId: b.id,
  billingType: b.billingType,
);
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
    await p.addPendingBill(bill('P', purva, 2000));
    await p.addPendingBill(bill('M', manas, 4000));
  });
  tearDown(() => p.dispose());
  Future<CollectionModel> save({
    String firm = purva,
    PaymentMode mode = PaymentMode.upi,
    double total = 6000,
    Map<String, double> allocations = const {'P': 2000, 'M': 4000},
    Map<String, double> discounts = const {},
    double advance = 0,
    String id = 'auto',
    String? bank,
  }) => p.recordPaymentForBills(
    receivingFirm: firm,
    receiptId: id,
    amount: total,
    allocations: allocations,
    billDiscounts: discounts,
    advanceCredited: advance,
    paymentMode: mode,
    collectionDate: paymentDate,
    bankName: bank ?? (firm == purva ? 'Union Bank' : 'CC Bank'),
    chequeNumber: '123456',
    chequeDate: paymentDate,
  );
  ErpAccountingBooks books() => ErpAccountingReportService.build(
    sales: p.allPendingBills.map(sale).toList(),
    purchases: [],
    receipts: p.collections,
    pending: p.allPendingBills,
    masters: [],
    shops: [],
  );
  test(
    'combined cash is counted once with separate firm cash books and no JV',
    () async {
      Future<CollectionModel> collect() => p.recordPaymentForBills(
        receiptId: 'pooled-cash',
        amount: 5000,
        allocations: {'P': 2000, 'M': 3000},
        billDiscounts: {'M': 100},
        paymentMode: PaymentMode.cash,
        collectionDate: paymentDate,
        cashDenominations: {500: 10},
      );
      final c = await collect();
      expect(c.isConsolidatedCash, isTrue);
      expect(c.isAccountingReceipt, isFalse);
      expect(c.interFirmJournals, isEmpty);
      expect(c.billAllocations.every((a) => a.journalId == null), isTrue);
      expect(c.cashCountedTotal, 5000);
      expect(c.forBusiness(purva)!.receivedAmount, 2000);
      expect(c.forBusiness(manas)!.receivedAmount, 3000);
      expect(c.forBusiness(manas)!.cashDenominations, isNull);
      expect(p.getPendingBillById('M')!.balanceDue, 900);
      expect(books().issues, isEmpty);
      for (final f in [purva, manas]) {
        final balances = books().balances(f);
        expect(
          balances.singleWhere((b) => b.name == 'Cash').closingPaise,
          f == purva ? 200000 : 300000,
        );
        expect(
          balances.singleWhere((b) => b.name == 'V Mart').closingPaise,
          f == purva ? 0 : 90000,
        );
        expect(balances.fold<int>(0, (s, b) => s + b.closingPaise), 0);
        final xml = TallyIntegrationService.generateReceiptsXml(
          collections: [c],
          companyName: f,
        );
        expect(xml, contains('Cash'));
        expect(xml, isNot(contains('Inter-firm Current A/c')));
        expect(xml, isNot(contains('VCHTYPE="Journal"')));
      }
      for (final json in [c.toJson(), c.toSupabaseJson()]) {
        final restored = CollectionModel.fromJson(json);
        expect(restored.isConsolidatedCash, isTrue);
        expect(restored.cashCountedTotal, 5000);
        final vouchers = ReceiptAccountingService.vouchers(restored);
        expect(vouchers.length, 2);
        expect(
          vouchers.every((v) => v.isBalanced && v.type == 'Receipt'),
          isTrue,
        );
        expect(vouchers.map((v) => v.firm).toSet(), {purva, manas});
      }
      await collect();
      expect(p.collections.length, 1);
      await p.deleteCollection(c.id);
      expect(p.getPendingBillById('P')!.balanceDue, 2000);
      expect(p.getPendingBillById('M')!.balanceDue, 4000);
    },
  );
  test(
    'mixed firm cash excess cannot silently credit an arbitrary firm',
    () async {
      await expectLater(
        p.recordPaymentForBills(
          receiptId: 'pooled-advance',
          amount: 6100,
          advanceCredited: 100,
          allocations: {'P': 2000, 'M': 4000},
          paymentMode: PaymentMode.cash,
          collectionDate: paymentDate,
        ),
        throwsArgumentError,
      );
      expect(p.collections, isEmpty);
      expect(p.getPendingBillById('M')!.balanceDue, 4000);
    },
  );
  for (final firm in [purva, manas]) {
    for (final mode in PaymentMode.values) {
      test(
        '$firm ${mode.name}: one receipt, separate balanced books, no duplicate cash',
        () async {
          final c = await save(firm: firm, mode: mode);
          expect(c.businessName, firm);
          expect(c.receivedAmount, 6000);
          expect(c.isAccountingReceipt, true);
          expect(
            c.interFirmJournals.single.amount,
            firm == purva ? 4000 : 2000,
          );
          expect(p.allPendingBills.every((b) => b.balanceDue == 0), true);
          final v = ReceiptAccountingService.vouchers(c);
          expect(v.length, 2);
          expect(v.every((v) => v.isBalanced), true);
          expect(v.where((v) => v.type == 'Receipt').single.firm, firm);
          final b = books();
          expect(b.issues, isEmpty);
          for (final f in [purva, manas]) {
            final rows = b.balances(f);
            expect(rows.fold<int>(0, (s, r) => s + r.closingPaise), 0);
            expect(rows.singleWhere((r) => r.name == 'V Mart').closingPaise, 0);
          }
          final roundtrip = CollectionModel.fromJson(c.toSupabaseJson());
          expect(
            ReceiptAccountingService.vouchers(roundtrip).map((v) => v.debit),
            v.map((v) => v.debit),
          );
          final retry = await save(firm: firm, mode: mode);
          expect(retry.id, c.id);
          expect(p.collections.length, 1);
        },
      );
    }
  }
  test(
    'partial payments, discounts, excess advance and GST partitions stay in their own firm',
    () async {
      final c = await save(
        total: 5010,
        allocations: {'P': 1990, 'M': 3000},
        discounts: {'P': 10, 'M': 100},
        advance: 20,
      );
      expect(c.advanceCredited, 20);
      expect(p.getPendingBillById('P')!.balanceDue, 0);
      expect(p.getPendingBillById('M')!.balanceDue, 900);
      final v = ReceiptAccountingService.vouchers(c);
      expect(v.every((v) => v.isBalanced), true);
      expect(
        v.first.entries
            .singleWhere((e) => e.ledger == 'Discount Allowed')
            .amount,
        10,
      );
      expect(
        v.last.entries
            .singleWhere((e) => e.ledger == 'Discount Allowed')
            .amount,
        100,
      );
      expect(
        books()
            .balances(purva)
            .singleWhere((b) => b.name == 'V Mart')
            .closingPaise,
        -2000,
      );
      expect(
        books()
            .balances(manas)
            .singleWhere((b) => b.name == 'V Mart')
            .closingPaise,
        90000,
      );
      await p.deleteCollection(c.id);
      expect(p.getPendingBillById('P')!.balanceDue, 2000);
      expect(p.getPendingBillById('M')!.balanceDue, 4000);
      expect(books().vouchers.where((v) => v.type == 'Journal'), isEmpty);
    },
  );
  test(
    'cheque suspense, bounce and deletion reverse both firms exactly once',
    () async {
      final c = await save(
        mode: PaymentMode.cheque,
        total: 5900,
        allocations: {'P': 2000, 'M': 3900},
        discounts: {'M': 100},
      );
      expect(
        ReceiptAccountingService.vouchers(c).first.entries.first.ledger,
        'Cheques Awaiting Clearance',
      );
      await p.updateAllocatedChequeStatus(c.id, bounced: true);
      expect(p.getPendingBillById('P')!.balanceDue, 2000);
      expect(p.getPendingBillById('M')!.balanceDue, 4000);
      expect(ReceiptAccountingService.vouchers(p.collections.single), isEmpty);
      await p.deleteCollection(c.id);
      expect(p.getPendingBillById('M')!.balanceDue, 4000);
    },
  );
  test(
    'cheque clearance moves asset to actual receiving bank without duplicating payment',
    () async {
      final c = await save(mode: PaymentMode.cheque);
      await p.updateAllocatedChequeStatus(c.id, bounced: false);
      final vouchers = ReceiptAccountingService.vouchers(p.collections.single);
      expect(vouchers.first.entries.first.ledger, 'Cheques Awaiting Clearance');
      expect(vouchers.last.type, 'Contra');
      expect(vouchers.last.entries.first.ledger, 'Union Bank');
      expect(vouchers.last.date, p.collections.single.chequeClearedAt);
      expect(
        CollectionModel.fromJson(
          p.collections.single.toSupabaseJson(),
        ).chequeClearedAt,
        p.collections.single.chequeClearedAt,
      );
      expect(vouchers.length, 3);
      expect(p.collections.length, 1);
      expect(p.allPendingBills.every((b) => b.balanceDue == 0), true);
    },
  );
  test(
    'wrong bank, invalid date, other outlet and over-allocation have no partial writes',
    () async {
      await expectLater(save(bank: 'CC Bank'), throwsArgumentError);
      await expectLater(
        save(total: 7000, allocations: {'P': 2000, 'M': 5000}),
        throwsStateError,
      );
      await p.addPendingBill(bill('other', manas, 4000, shop: 'other'));
      await expectLater(
        save(allocations: {'P': 2000, 'other': 4000}),
        throwsArgumentError,
      );
      await expectLater(
        p.recordPaymentForBills(
          receivingFirm: purva,
          receiptId: 'early',
          amount: 6000,
          allocations: {'P': 2000, 'M': 4000},
          paymentMode: PaymentMode.cash,
          collectionDate: DateTime(2026, 11, 1),
        ),
        throwsArgumentError,
      );
      expect(p.collections, isEmpty);
      expect(p.getPendingBillById('P')!.balanceDue, 2000);
    },
  );
  test('same-company multiple bills need no inter-firm entry', () async {
    final c = await save(total: 2000, allocations: {'P': 2000});
    expect(c.interFirmJournals, isEmpty);
    expect(ReceiptAccountingService.vouchers(c).length, 1);
  });
  test(
    'other-company only bill and mixed registration categories retain distinct references',
    () async {
      await p.addPendingBill(
        bill('MN', manas, 1000, type: BillingType.withoutGst),
      );
      final c = await save(total: 5000, allocations: {'M': 4000, 'MN': 1000});
      final target = ReceiptAccountingService.vouchers(c).last;
      expect(target.entries.where((e) => !e.isDebit).map((e) => e.ledger), [
        'V Mart',
        'V Mart [Without GST]',
      ]);
      expect(
        target.entries
            .where((e) => !e.isDebit)
            .map((e) => e.references.single.name),
        ['M', 'MN'],
      );
      expect(target.isBalanced, true);
    },
  );
  test(
    'report date boundaries carry earlier entries into opening, and firms never mix',
    () async {
      await save();
      final b = books();
      final before = b.balances(purva, to: DateTime(2026, 12, 23));
      expect(
        before.singleWhere((r) => r.name == 'V Mart').closingPaise,
        200000,
      );
      final period = b.balances(purva, from: paymentDate, to: paymentDate);
      expect(
        period.singleWhere((r) => r.name == 'V Mart').openingPaise,
        200000,
      );
      expect(period.singleWhere((r) => r.name == 'V Mart').closingPaise, 0);
      expect(b.period(manas).where((v) => v.type == 'Receipt'), isEmpty);
    },
  );
  test(
    'imported bills are opening receivables rather than invented item sales',
    () async {
      final b = ErpAccountingReportService.build(
        sales: [],
        purchases: [],
        receipts: [],
        pending: p.allPendingBills,
        masters: [],
        shops: [],
      );
      expect(b.vouchers.every((v) => v.type == 'Imported Receivable'), true);
      expect(
        b.balances(purva).singleWhere((r) => r.name == 'V Mart').closingPaise,
        200000,
      );
      expect(
        b.balances(manas).singleWhere((r) => r.name == 'V Mart').closingPaise,
        400000,
      );
    },
  );
  test(
    'sales invoice linked pending bill is counted once and cancelled invoice excluded',
    () async {
      final b = books();
      expect(b.vouchers.where((v) => v.type == 'Imported Receivable'), isEmpty);
      expect(b.vouchers.length, 2);
    },
  );
  test(
    'legacy mixed cash receipt is flagged instead of guessing receiving company',
    () async {
      await p.recordPaymentForBills(
        receiptId: 'old',
        amount: 6000,
        allocations: {'P': 2000, 'M': 4000},
        paymentMode: PaymentMode.cash,
        collectionDate: paymentDate,
      );
      final oldJson = p.collections.single.toJson()
        ..remove('isConsolidatedCash');
      final historical = CollectionModel.fromJson(oldJson);
      expect(historical.isConsolidatedCash, isFalse);
      final oldBooks = ErpAccountingReportService.build(
        sales: p.allPendingBills.map(sale).toList(),
        purchases: [],
        receipts: [historical],
        pending: p.allPendingBills,
        masters: [],
        shops: [],
      );
      expect(oldBooks.issues.single, contains('no receiving firm'));
    },
  );
  test(
    'legacy mixed bank receipt is reported once under its known bank owner',
    () async {
      await p.recordPaymentForBills(
        receiptId: 'old',
        amount: 6000,
        allocations: {'P': 2000, 'M': 4000},
        paymentMode: PaymentMode.upi,
        bankName: 'Union Bank',
        collectionDate: paymentDate,
      );
      final b = books();
      expect(b.issues, isEmpty);
      expect(b.vouchers.where((v) => v.type == 'Receipt').single.firm, purva);
      expect(
        b.balances(manas).singleWhere((r) => r.name == 'V Mart').closingPaise,
        0,
      );
    },
  );
}
