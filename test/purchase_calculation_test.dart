import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:excel/excel.dart' as xl;
import 'package:xml/xml.dart';
import 'package:daily_collection_app/models/erp_billing_models.dart';
import 'package:daily_collection_app/models/order_model.dart';
import 'package:daily_collection_app/providers/collection_provider.dart';
import 'package:daily_collection_app/services/erp_accounting_report_service.dart';
import 'package:daily_collection_app/services/order_catalog_service.dart';
import 'package:daily_collection_app/services/purchase_bill_ai_service.dart';
import 'package:daily_collection_app/services/supabase_service.dart';
import 'package:daily_collection_app/services/tally_integration_service.dart';
import 'package:daily_collection_app/services/tally_master_sync_service.dart';
import 'tally_master_sync_test.dart' show MasterTally;

const product = CatalogProduct(
  id: 'purchase_test',
  name: 'Purchase Test Soap',
  category: 'Soap',
  company: 'Fena',
  firm: 'Purva Enterprises',
  rate: 999,
  purchaseRate: 888,
  unitsPerCase: 12,
  gstPercent: 18,
);
PurchaseBillModel discountedBill() => PurchaseBillModel(
  id: 'discount-one',
  billNumber: 'SUP-1',
  firm: 'Purva Enterprises',
  supplierName: 'Supplier',
  purchaseDate: DateTime(2027, 1, 1),
  items: const [
    ErpBillLineItem(
      productId: 'purchase_test',
      productName: 'Purchase Test Soap',
      unitsPerCase: 12,
      units: 10,
      rate: 100,
      discountPercent: 10,
      gstPercent: 18,
    ),
  ],
  subtotal: 900,
  totalGst: 162,
  additionalDiscount: 12.25,
  roundOff: 0.25,
  grandTotal: 1050,
);
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    SharedPreferences.setMockInitialValues({
      'app_sample_data_initialized_v1': true,
      'forced_clean_transactions_v5': true,
    });
    OrderCatalogService.setCustomProducts([product]);
  });
  tearDown(() {
    OrderCatalogService.setCustomProducts([]);
    SupabaseService.forceTestOffline = null;
  });
  test(
    'rupee row discount becomes percentage, printed taxable is not discounted twice',
    () {
      for (final taxable in [0.0, 900.0]) {
        final row = PurchaseBillAiService.buildNormalizedItem(
          index: 0,
          rawName: 'Purchase Test Soap',
          totalUnits: 10,
          rawRate: 100,
          discountAmount: 100,
          taxableAmount: taxable,
          gstPercent: 18,
        );
        expect(row.discountPercent, closeTo(10, 1e-9));
        expect(row.grossUnitRate, 100);
        expect(row.purchaseRate, 90);
        expect(row.totalUnits, 10);
      }
    },
  );
  test('inclusive rate and rupee discount remove GST only once', () {
    final row = PurchaseBillAiService.buildNormalizedItem(
      index: 0,
      rawName: 'Unknown xzy',
      totalUnits: 10,
      rawRate: 118,
      rateIncludesGst: true,
      discountAmount: 100,
      gstPercent: 18,
    );
    expect(row.grossUnitRate, closeTo(100, 1e-9));
    expect(row.discountPercent, closeTo(10, 1e-9));
    expect(row.purchaseRate, closeTo(90, 1e-9));
  });
  test(
    'mapping and remapping case rate uses original bill and never catalogue price',
    () {
      final raw = PurchaseBillAiService.buildNormalizedItem(
        index: 0,
        rawName: 'Unrecognizable supplier code QWZX',
        cases: 2,
        rawRate: 1200,
        rateBasis: 'per_case',
        discountAmount: 240,
        gstPercent: 18,
      );
      final mapped = PurchaseBillAiService.remapItem(raw, product, null);
      expect(mapped.totalUnits, 24);
      expect(mapped.grossUnitRate, 100);
      expect(mapped.discountPercent, 10);
      expect(mapped.purchaseRate, 90);
      final different = product.copyWith(unitsPerCase: 24, rate: 12345);
      final remapped = PurchaseBillAiService.remapItem(raw, different, null);
      expect(remapped.totalUnits, 48);
      expect(remapped.purchaseRate, 45);
      expect(remapped.purchaseRate * remapped.totalUnits, 2160);
    },
  );
  test(
    'case size derived from paid pieces excludes loose and free quantities',
    () {
      final raw = PurchaseBillAiService.buildNormalizedItem(
        index: 0,
        rawName: 'Unknown Fena row',
        cases: 2,
        looseUnits: 3,
        totalUnits: 153,
        freeUnits: 6,
        rawRate: 720,
        rateBasis: 'per_case',
        discountPercent: 10,
        gstPercent: 18,
      );
      final r = PurchaseBillAiService.remapItem(raw, product, null);
      expect(r.totalUnits, 153);
      expect(r.purchaseRate * 153, closeTo(1323, 0.00001));
    },
  );
  test(
    'printed pack and physical quantities survive selecting a different stock pack',
    () {
      final raw = PurchaseBillAiService.buildNormalizedItem(
        index: 0,
        rawName: 'Unknown',
        cases: 2,
        packUnitsHint: 72,
        totalUnits: 150,
        freeUnits: 6,
        rawRate: 512.64,
        rateBasis: 'per_case',
        discountPercent: 2,
        taxableAmount: 1004.77,
        cgstPercent: 9,
        sgstPercent: 9,
        lineTotal: 1185.63,
      );
      final r = PurchaseBillAiService.remapItem(raw, product, null);
      expect(r.totalUnits, 150);
      expect(r.freeUnits, 6);
      expect(r.discountPercent, 2);
      expect(r.purchaseRate * 150, closeTo(1004.77, 0.00001));
      expect(r.gstPercent, 18);
    },
  );
  test('Fena source columns and sequential discounts remain auditable', () {
    final r = PurchaseBillAiService.parseAndMatchStructuredJson(
      rawJsonText: jsonEncode({
        'bill_number': 'FENA-1',
        'additional_discount': 5,
        'items': [
          {
            'raw_name': 'Purchase Test Soap',
            'cases': 2,
            'purchase_rate': 1200,
            'rate_basis': 'per_case',
            'discount_percent': 11.8,
            'taxable_amount': 2116.8,
            'cgst_percent': 9,
            'sgst_percent': 9,
            'source_columns': {
              'TD %': '10',
              'Sch %': '2',
              'Rate/CV': '1200',
              'MRP': '150',
            },
          },
        ],
      }),
      preferredFirm: 'Purva Enterprises',
    );
    final item = r.items.single;
    expect(item.discountPercent, 11.8);
    expect(item.purchaseRate * item.totalUnits, closeTo(2116.8, 0.00001));
    expect(r.additionalDiscount, 5);
    expect(item.normalizationData['sourceColumns']['Sch %'], '2');
    final changed = PurchaseBillAiService.remapItem(
      item,
      product.copyWith(unitsPerCase: 24),
      null,
    );
    expect(changed.purchaseRate * changed.totalUnits, closeTo(2116.8, 0.00001));
  });
  test(
    'explicit nil tax and entirely free quantity never acquire catalogue GST/cost',
    () {
      final r = PurchaseBillAiService.parseAndMatchStructuredJson(
        rawJsonText: jsonEncode({
          'items': [
            {
              'raw_name': 'Purchase Test Soap',
              'total_units': 12,
              'free_units': 12,
              'purchase_rate': 100,
              'gst_percent': 0,
            },
          ],
        }),
      );
      expect(r.items.single.gstPercent, 0);
      expect(r.items.single.purchaseRate, 0);
      expect(
        PurchaseBillAiService.remapItem(
          r.items.single,
          product,
          null,
        ).gstPercent,
        0,
      );
    },
  );
  test('additional discount JSON, copy and legacy default', () {
    final b = discountedBill();
    expect(PurchaseBillModel.fromJson(b.toJson()).additionalDiscount, 12.25);
    expect(b.copyWith(notes: 'Edit').additionalDiscount, 12.25);
    final old = b.toJson()..remove('additionalDiscount');
    expect(PurchaseBillModel.fromJson(old).additionalDiscount, 0);
  });
  test(
    'XML posts separate discount credit with exact balanced purchase amounts',
    () {
      final xml = XmlDocument.parse(
        TallyIntegrationService.generatePurchaseBillsXml(
          bills: [discountedBill()],
          companyName: 'PURVA ENTERPRISES',
        ),
      );
      final voucher = xml.findAllElements('VOUCHER').single;
      final ledgers = voucher.findElements('LEDGERENTRIES.LIST').toList();
      double amount(XmlElement e) =>
          double.parse(e.findElements('AMOUNT').single.innerText);
      expect(
        amount(
          ledgers.singleWhere(
            (e) =>
                e.findElements('LEDGERNAME').single.innerText ==
                'Discount Received',
          ),
        ),
        12.25,
      );
      expect(
        amount(
          ledgers.singleWhere(
            (e) =>
                e.findElements('LEDGERNAME').single.innerText == 'ROUNDING OFF',
          ),
        ),
        -0.25,
      );
      expect(
        ledgers.fold<double>(0, (s, e) => s + amount(e)) +
            voucher
                .findElements('ALLINVENTORYENTRIES.LIST')
                .fold<double>(0, (s, e) => s + amount(e)),
        closeTo(0, 0.000001),
      );
    },
  );
  test(
    'Excel accounting and purchase register retain discount as separate entry',
    () {
      final excel = xl.Excel.decodeBytes(
        TallyIntegrationService.buildAccountingVoucherExcelBytes(
          purchaseBills: [discountedBill()],
        ),
      );
      final rows = excel.tables.values.first.rows.skip(1).toList();
      final d = rows.singleWhere(
        (r) => r[5]?.value.toString() == 'Discount Received',
      );
      expect(d[6]?.value.toString(), '12.25');
      expect(d[7]?.value.toString(), 'Cr');
      var balance = 0.0;
      for (final r in rows) {
        final value = double.tryParse(r[6]?.value.toString() ?? '') ?? 0;
        balance += r[7]?.value.toString() == 'Dr' ? value : -value;
      }
      expect(balance, closeTo(0, 0.0001));
      final register = xl.Excel.decodeBytes(
        TallyIntegrationService.buildSalesAndPurchaseRegisterExcelBytes(
          purchaseBills: [discountedBill()],
        ),
      );
      expect(
        register.tables.values.first.rows.any(
          (r) => r.any((c) => c?.value.toString() == 'Additional Discount'),
        ),
        true,
      );
    },
  );
  test(
    'stock, supplier balance and discount persist after save/edit, invalid discount has no effects',
    () async {
      SupabaseService.forceTestOffline = true;
      final provider = CollectionProvider(autoInitialize: false);
      await provider.initialize();
      addTearDown(provider.dispose);
      await provider.addCustomProduct(product);
      final saved = await provider.savePurchaseBill(discountedBill());
      expect(saved.additionalDiscount, 12.25);
      expect(OrderCatalogService.getLiveStock(product.id), 10);
      expect(OrderCatalogService.findProductById(product.id)!.purchaseRate, 100);
      await provider.savePurchaseBill(
        saved.copyWith(additionalDiscount: 22.25, grandTotal: 1040),
      );
      expect(OrderCatalogService.getLiveStock(product.id), 10);
      final books = ErpAccountingReportService.build(
        sales: [],
        purchases: provider.purchaseBills,
        receipts: [],
        pending: [],
        masters: provider.tallyLedgers,
        shops: [],
      );
      expect(books.issues, isEmpty);
      expect(books.vouchers.every((v) => v.isBalanced), true);
      expect(
        books
            .balances('Purva Enterprises')
            .singleWhere((b) => b.name == 'Supplier')
            .closingPaise,
        -104000,
      );
      expect(
        books
            .balances('Purva Enterprises')
            .singleWhere((b) => b.name == 'Discount Received')
            .closingPaise,
        -2225,
      );
      await expectLater(
        provider.savePurchaseBill(
          saved.copyWith(id: 'invalid', additionalDiscount: 2000),
        ),
        throwsArgumentError,
      );
      expect(provider.purchaseBills, hasLength(1));
      final reload = CollectionProvider(autoInitialize: false);
      await reload.initialize();
      expect(reload.purchaseBills.single.additionalDiscount, 22.25);
      reload.dispose();
    },
  );
  test(
    'missing discount ledger is created once and verified under indirect incomes',
    () async {
      final fake = MasterTally();
      fake.entries['Ledger']!.add(
        '<LEDGER NAME="Supplier"><PARENT>Sundry Creditors</PARENT></LEDGER>',
      );
      final service = TallyMasterSyncService(transport: fake.call);
      var plan = await service.planPurchase(
        bills: [discountedBill().copyWith(items: [])],
        firm: 'Purva Enterprises',
        company: 'PURVA ENTERPRISES',
        snapshot: await service.load('PURVA ENTERPRISES'),
      );
      expect(plan.missingCount, 1);
      await service.createAndVerify(plan);
      expect(fake.writes, hasLength(1));
      expect(fake.writes.single, contains('<PARENT>Indirect Incomes</PARENT>'));
      plan = await service.planPurchase(
        bills: [discountedBill().copyWith(items: [])],
        firm: 'Purva Enterprises',
        company: 'PURVA ENTERPRISES',
        snapshot: await service.load('PURVA ENTERPRISES'),
      );
      expect(plan.missingCount, 0);
      await service.createAndVerify(plan);
      expect(fake.writes, hasLength(1));
    },
  );
}
