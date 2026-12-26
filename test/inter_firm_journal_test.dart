import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xml/xml.dart';
import 'package:daily_collection_app/models/collection_model.dart';
import 'package:daily_collection_app/models/pending_bill_model.dart';
import 'package:daily_collection_app/models/shop_model.dart';
import 'package:daily_collection_app/models/user_model.dart';
import 'package:daily_collection_app/providers/collection_provider.dart';
import 'package:daily_collection_app/services/receipt_accounting_service.dart';
import 'package:daily_collection_app/services/supabase_service.dart';
import 'package:daily_collection_app/services/tally_integration_service.dart';

const purva = 'Purva Enterprises', manas = 'Manas Sales';
final receiptDate = DateTime(2026, 12, 22),
    journalDate = DateTime(2026, 12, 24);
PendingBillModel makeBill(
  String id,
  String firm,
  double amount, {
  String shop = 'vmart',
  BillingType type = BillingType.withGst,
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
        id: 'vmart',
        name: 'V Mart',
        routeId: 'r',
        routeName: 'Route',
        mobileNumber: '',
        address: '',
      ),
    ]);
    await p.addPendingBill(makeBill('P2000', purva, 2000));
    await p.addPendingBill(makeBill('M4000', manas, 4000));
  });
  tearDown(() => p.dispose());

  Future<CollectionModel> receipt({
    PaymentMode mode = PaymentMode.upi,
    double total = 6000,
    Map<String, double> allocations = const {'P2000': 2000},
    BillingType type = BillingType.withGst,
  }) => p.recordAccountingReceipt(
    receiptId: 'receipt-6000',
    firm: purva,
    shopId: 'vmart',
    amount: total,
    mode: mode,
    bankLedger: mode == PaymentMode.cash ? 'Cash' : 'Union Bank',
    date: receiptDate,
    allocations: allocations,
    billingType: type,
    reference: 'UTR-6000',
    chequeNumber: '123456',
    chequeDate: receiptDate,
  );
  Future<CollectionModel> journal({
    String id = 'journal-4000',
    double amount = 4000,
    String target = manas,
    String bill = 'M4000',
    DateTime? date,
  }) => p.postInterFirmJournal(
    receiptId: 'receipt-6000',
    journalId: id,
    targetFirm: target,
    date: date ?? journalDate,
    allocations: {bill: amount},
    narration: 'V Mart paid both bills to Purva UPI',
  );

  test(
    '6000 bank receipt then paired JV 4000 settles both invoices exactly once',
    () async {
      final r = await receipt();
      expect(r.advanceCredited, 4000);
      expect(p.getPendingBillById('P2000')!.balanceDue, 0);
      expect(p.getPendingBillById('M4000')!.balanceDue, 4000);
      final saved = await journal();
      expect(p.collections.length, 1);
      expect(saved.receivedAmount, 6000);
      expect(saved.advanceCredited, 0);
      expect(p.getPendingBillById('M4000')!.balanceDue, 0);
      expect(p.getAvailableAdvanceForShop('vmart', firm: purva), 0);
      expect(saved.billEntries.map((c) => c.collectedAmount), [2000, 4000]);
      expect(saved.billEntries.last.collectedAt, journalDate);
      expect(saved.forBusiness(purva)!.collectedAmount, 6000);
      expect(
        saved.forBusiness(manas),
        isNull,
      ); // no fictitious Manas bank receipt
      final v = ReceiptAccountingService.vouchers(saved);
      expect(v.length, 3);
      expect(v.every((v) => v.isBalanced), true);
      expect(v.first.entries.first.ledger, 'Union Bank');
      expect(v.first.entries.first.amount, 6000);
      expect(v[1].entries.map((e) => '${e.isDebit}:${e.amount}'), [
        'true:4000.0',
        'false:4000.0',
      ]);
      expect(
        v[1].entries.last.ledger,
        ReceiptAccountingService.interFirmLedger(manas),
      );
      expect(v[2].firm, manas);
      expect(
        v[2].entries.first.ledger,
        ReceiptAccountingService.interFirmLedger(purva),
      );
      expect(v[2].entries.last.references.single.name, 'M4000');
      expect(v[2].entries.last.references.single.type, 'Agst Ref');
    },
  );

  test(
    'partial JV leaves correct outstanding and unused source balance',
    () async {
      await receipt();
      final r = await journal(amount: 2500);
      expect(r.advanceCredited, 1500);
      expect(p.getPendingBillById('M4000')!.balanceDue, 1500);
      await journal(id: 'jv-second', amount: 1500);
      expect(p.collections.single.interFirmJournals.length, 2);
      expect(p.getPendingBillById('M4000')!.balanceDue, 0);
      expect(
        ReceiptAccountingService.vouchers(
          p.collections.single,
        ).every((v) => v.isBalanced),
        true,
      );
      expect(
        p
            .getAllBillSummaries(forShopId: 'vmart')
            .fold<double>(0, (s, b) => s + b.totalCollected),
        6000,
      );
    },
  );

  test('concurrent repeated Save cannot duplicate paired journals', () async {
    await receipt();
    await Future.wait([journal(), journal()]);
    expect(p.collections.single.interFirmJournals.length, 1);
    expect(p.getPendingBillById('M4000')!.collectedAmount, 4000);
  });

  test(
    'reject bad money, over-allocation, same firm, wrong outlet and old date atomically',
    () async {
      await p.addPendingBill(makeBill('other', manas, 4000, shop: 'other'));
      await receipt();
      for (final value in [
        0.0,
        -1.0,
        double.nan,
        double.infinity,
        4000.001,
        4001.0,
      ]) {
        await expectLater(journal(amount: value), throwsA(anything));
      }
      await expectLater(journal(target: purva), throwsArgumentError);
      await expectLater(journal(bill: 'other'), throwsStateError);
      await expectLater(journal(bill: 'missing'), throwsStateError);
      await expectLater(
        journal(date: DateTime(2026, 12, 21)),
        throwsArgumentError,
      );
      expect(p.collections.single.interFirmJournals, isEmpty);
      expect(p.collections.single.advanceCredited, 4000);
      expect(p.getPendingBillById('M4000')!.balanceDue, 4000);
    },
  );

  test(
    'receipt with no local bill is pure On Account and can fund other firm',
    () async {
      final r = await receipt(total: 4000, allocations: {});
      expect(r.billEntries, isEmpty);
      expect(r.advanceCredited, 4000);
      final saved = await journal();
      expect(saved.billEntries.single.businessName, manas);
      expect(p.getPendingBillById('P2000')!.balanceDue, 2000);
      expect(
        ReceiptAccountingService.vouchers(saved).every((v) => v.isBalanced),
        true,
      );
    },
  );

  test('cannot consume advance already used by another bill', () async {
    await receipt();
    await p.addPendingBill(makeBill('P-next', purva, 3000));
    expect(p.getAvailableAdvanceForShop('vmart', firm: purva), 1000);
    await expectLater(journal(), throwsStateError);
    await journal(amount: 1000);
    expect(p.getPendingBillById('P-next')!.balanceDue, 0);
    expect(p.getPendingBillById('M4000')!.balanceDue, 3000);
  });

  test('cheque must clear before JV; bounced cheque cannot fund JV', () async {
    await receipt(mode: PaymentMode.cheque);
    await expectLater(journal(), throwsStateError);
    await p.updateAllocatedChequeStatus('receipt-6000', bounced: true);
    await expectLater(journal(), throwsStateError);
    expect(p.getPendingBillById('P2000')!.balanceDue, 2000);
  });

  test('pure On Account cheque clearance enables JV', () async {
    await receipt(mode: PaymentMode.cheque, allocations: {}, total: 4000);
    await p.updateAllocatedChequeStatus('receipt-6000', bounced: false);
    await journal();
    expect(p.getPendingBillById('M4000')!.balanceDue, 0);
  });

  test(
    'local reload and legacy cloud metadata preserve all journal identities',
    () async {
      await receipt();
      final r = await journal();
      for (final json in [r.toJson(), r.toSupabaseJson()]) {
        final restored = CollectionModel.fromJson(json);
        expect(
          restored.interFirmJournals.single.toJson(),
          r.interFirmJournals.single.toJson(),
        );
        expect(restored.billAllocations.last.journalId, 'journal-4000');
        expect(restored.copyWith(remarks: 'note').interFirmJournals.length, 1);
        expect(ReceiptAccountingService.vouchers(restored).length, 3);
      }
      expect(r.toSupabaseJson().containsKey('interFirmJournals'), false);
      final loaded = CollectionProvider(autoInitialize: false);
      await loaded.initialize();
      expect(loaded.collections.single.interFirmJournals.length, 1);
      expect(loaded.getPendingBillById('M4000')!.balanceDue, 0);
      loaded.dispose();
    },
  );

  test(
    'delete original receipt reverses own and both journal allocations',
    () async {
      await receipt();
      await journal(amount: 2500);
      await journal(id: 'second', amount: 1500);
      await p.deleteCollection('receipt-6000');
      expect(p.collections, isEmpty);
      expect(p.getPendingBillById('P2000')!.balanceDue, 2000);
      expect(p.getPendingBillById('M4000')!.balanceDue, 4000);
    },
  );

  test(
    'Tally XML scopes company, balances signed Dr/Cr and uses bill references',
    () async {
      await receipt();
      final r = await journal();
      for (final firm in [purva, manas]) {
        final doc = XmlDocument.parse(
          TallyIntegrationService.generateReceiptsXml(
            collections: [r],
            companyName: firm,
          ),
        );
        expect(doc.findAllElements('SVCURRENTCOMPANY').single.innerText, firm);
        final vs = doc.findAllElements('VOUCHER').toList();
        expect(vs.length, firm == purva ? 2 : 1);
        for (final v in vs) {
          final sum = v
              .findElements('ALLLEDGERENTRIES.LIST')
              .fold<double>(
                0,
                (s, e) => s + double.parse(e.getElement('AMOUNT')!.innerText),
              );
          expect(sum, 0);
        }
        if (firm == manas) {
          expect(vs.single.getAttribute('VCHTYPE'), 'Journal');
          expect(
            doc.findAllElements('LEDGERNAME').map((e) => e.innerText),
            isNot(contains('Union Bank')),
          );
          expect(
            doc
                .findAllElements('BILLALLOCATIONS.LIST')
                .any(
                  (e) =>
                      e.getElement('NAME')?.innerText == 'M4000' &&
                      e.getElement('BILLTYPE')?.innerText == 'Agst Ref',
                ),
            true,
          );
        }
      }
      final onlyJV = XmlDocument.parse(
        TallyIntegrationService.generateReceiptsXml(
          collections: [r],
          companyName: purva,
          fromDate: journalDate,
          toDate: journalDate,
        ),
      );
      expect(
        onlyJV.findAllElements('VOUCHER').single.getAttribute('VCHTYPE'),
        'Journal',
      );
      expect(
        () => TallyIntegrationService.generateReceiptsXml(
          collections: [r],
          companyName: 'All',
        ),
        throwsArgumentError,
      );
    },
  );

  test(
    'GST and unregistered bill allocations retain independent party ledgers',
    () async {
      await p.addPendingBill(
        makeBill('M-noGST', manas, 1000, type: BillingType.withoutGst),
      );
      await receipt(total: 7000);
      final saved = await p.postInterFirmJournal(
        receiptId: 'receipt-6000',
        journalId: 'mixed',
        targetFirm: manas,
        date: journalDate,
        allocations: {'M4000': 4000, 'M-noGST': 1000},
        narration: 'Two types',
      );
      final entries = ReceiptAccountingService.vouchers(saved).last.entries;
      expect(
        entries.map((e) => e.ledger),
        containsAll(['V Mart', 'V Mart [Without GST]']),
      );
      expect(entries.last.references.single.name, 'M-noGST');
    },
  );

  test(
    'legacy single-bill receipt advance can be journaled without changing cash',
    () async {
      await p.recordCollectionForPendingBill(
        pendingBill: p.getPendingBillById('P2000')!,
        collectedAmount: 6000,
        advanceCredited: 4000,
        paymentMode: PaymentMode.upi,
        collectionDate: receiptDate,
      );
      final saved = await p.postInterFirmJournal(
        receiptId: p.collections.single.id,
        journalId: 'legacy-jv',
        targetFirm: manas,
        date: journalDate,
        allocations: {'M4000': 4000},
        narration: 'Legacy receipt',
      );
      expect(saved.receivedAmount, 6000);
      expect(saved.billAllocations.map((a) => a.amount), [2000, 4000]);
      expect(
        ReceiptAccountingService.vouchers(saved).every((v) => v.isBalanced),
        true,
      );
    },
  );

  test(
    'wrong receiving bank and non-office journal posting are rejected',
    () async {
      await expectLater(
        p.recordAccountingReceipt(
          receiptId: 'wrong-bank',
          firm: purva,
          shopId: 'vmart',
          amount: 6000,
          mode: PaymentMode.upi,
          bankLedger: 'CC Bank',
          date: receiptDate,
          allocations: {'P2000': 2000},
        ),
        throwsArgumentError,
      );
      expect(p.collections, isEmpty);
      await receipt();
      p.setCurrentUser(
        UserModel(
          id: 'field',
          phone: '',
          name: 'Field',
          role: UserRole.order,
          password: 'test',
        ),
      );
      await expectLater(journal(), throwsStateError);
      p.setCurrentUser(null);
      expect(p.collections.single.interFirmJournals, isEmpty);
    },
  );

  test(
    'receipt in Manas can settle Purva bill with opposite inter-firm balances',
    () async {
      await p.recordAccountingReceipt(
        receiptId: 'manas-receipt',
        firm: manas,
        shopId: 'vmart',
        amount: 6000,
        mode: PaymentMode.upi,
        bankLedger: 'CC Bank',
        date: receiptDate,
        allocations: {'M4000': 4000},
      );
      final saved = await p.postInterFirmJournal(
        receiptId: 'manas-receipt',
        journalId: 'reverse-direction',
        targetFirm: purva,
        date: journalDate,
        allocations: {'P2000': 2000},
        narration: 'Received in Manas',
      );
      final vouchers = ReceiptAccountingService.vouchers(saved);
      expect(vouchers.first.firm, manas);
      expect(vouchers.first.entries.first.ledger, 'CC Bank');
      expect(
        vouchers[1].entries.last.ledger,
        ReceiptAccountingService.interFirmLedger(purva),
      );
      expect(vouchers.last.firm, purva);
      expect(p.getPendingBillById('P2000')!.balanceDue, 0);
    },
  );

  test(
    'simple Excel template rejects journals rather than dropping bill references',
    () async {
      await receipt();
      final saved = await journal();
      expect(
        () => TallyIntegrationService.buildAccountingVoucherExcelBytes(
          collections: [saved],
          receiptCompanyName: purva,
        ),
        throwsArgumentError,
      );
    },
  );
}
