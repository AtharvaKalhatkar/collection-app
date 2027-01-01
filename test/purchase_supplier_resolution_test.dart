import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:daily_collection_app/models/erp_billing_models.dart';
import 'package:daily_collection_app/providers/collection_provider.dart';
import 'package:daily_collection_app/services/purchase_supplier_resolver.dart';
import 'package:daily_collection_app/services/erp_accounting_report_service.dart';
import 'package:daily_collection_app/services/supabase_service.dart';

PurchaseBillModel purchase(
  String id, {
  String name = 'Supplier',
  String firm = 'Manas Sales',
  String gst = '',
}) => PurchaseBillModel(
  id: id,
  billNumber: id,
  firm: firm,
  supplierName: name,
  supplierGst: gst,
  purchaseDate: DateTime(2027, 1, 1),
  items: [],
  subtotal: 100,
  totalGst: 18,
  grandTotal: 118,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late CollectionProvider provider;
  setUp(() async {
    SupabaseService.forceTestOffline = true;
    SharedPreferences.setMockInitialValues({
      'app_sample_data_initialized_v1': true,
      'forced_clean_transactions_v5': true,
    });
    provider = CollectionProvider(autoInitialize: false);
    await provider.initialize();
  });
  tearDown(() {
    provider.dispose();
    SupabaseService.forceTestOffline = null;
  });

  test(
    'new supplier creates one master and creditor; GST alias posts same ledger',
    () async {
      await provider.savePurchaseBill(purchase('one', gst: '27AAAAA1111A1Z1'));
      final master = provider.purchaseParties.single;
      expect(provider.tallyLedgers.single.linkedPurchasePartyId, master.id);
      final saved = await provider.savePurchaseBill(
        purchase('two', name: 'Scanned alias', gst: '27AAAAA1111A1Z1'),
      );
      expect(saved.supplierName, 'Supplier');
      expect(provider.purchaseParties, hasLength(1));
      expect(provider.tallyLedgers, hasLength(1));
      final books = ErpAccountingReportService.build(
        sales: [],
        purchases: provider.purchaseBills,
        receipts: [],
        pending: [],
        masters: provider.tallyLedgers,
        shops: [],
      );
      expect(
        books
            .balances('Manas Sales')
            .singleWhere((b) => b.name == 'Supplier')
            .closingPaise,
        -23600,
      );
      expect(books.balances('Purva Enterprises'), isEmpty);
      final reloaded = CollectionProvider(autoInitialize: false);
      await reloaded.initialize();
      expect(reloaded.purchaseParties.single.id, master.id);
      expect(reloaded.purchaseBills, hasLength(2));
      reloaded.dispose();
    },
  );
  test(
    'same vendor in both firms remains separate and existing opening is retained',
    () async {
      await provider.addTallyLedger(
        TallyLedgerModel(
          id: 'old',
          name: 'Supplier',
          firm: 'Manas Sales',
          groupName: TallyLedgerGroups.sundryCreditors,
          openingBalance: 500,
          address: 'Address',
        ),
      );
      await provider.savePurchaseBill(purchase('m'));
      await provider.savePurchaseBill(purchase('p', firm: 'Purva Enterprises'));
      expect(provider.purchaseParties, hasLength(2));
      expect(
        provider.tallyLedgers.singleWhere((l) => l.id == 'old').openingBalance,
        500,
      );
      expect(
        provider.tallyLedgers.singleWhere((l) => l.id == 'old').address,
        'Address',
      );
    },
  );
  test(
    'GST conflict blocks posting; batch failure rolls back new masters and bills',
    () async {
      await provider.addPurchaseParty(
        name: 'Existing',
        firm: 'Manas Sales',
        gstin: 'GST-A',
      );
      await expectLater(
        provider.importPurchaseVouchersBatch(
          bills: [
            purchase('new', name: 'New Vendor'),
            purchase('conflict', name: 'Existing', gst: 'GST-B'),
          ],
        ),
        throwsStateError,
      );
      expect(provider.purchaseBills, isEmpty);
      expect(provider.purchaseParties.map((p) => p.name), ['Existing']);
      expect(provider.tallyLedgers, isEmpty);
      final prefs = await SharedPreferences.getInstance();
      expect(
        prefs.getStringList('app_purchase_parties_v1')!.join(),
        isNot(contains('New Vendor')),
      );
    },
  );
  test(
    'similar names never fuzzy match; conflicting and ambiguous identities need review',
    () {
      final parties = [
        PurchasePartyModel(id: 'a', name: 'ABC Traders', gstin: 'A'),
      ];
      expect(
        PurchaseSupplierResolver.resolve(
          name: 'ABC',
          gstin: '',
          parties: parties,
        ),
        isNull,
      );
      expect(
        () => PurchaseSupplierResolver.resolve(
          name: 'ABC Traders',
          gstin: 'B',
          parties: parties,
        ),
        throwsStateError,
      );
      expect(
        () => PurchaseSupplierResolver.resolve(
          name: 'New',
          gstin: 'A',
          parties: [
            ...parties,
            PurchasePartyModel(id: 'b', name: 'Other', gstin: 'A'),
          ],
        ),
        throwsStateError,
      );
    },
  );
}
