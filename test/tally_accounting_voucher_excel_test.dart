import 'package:daily_collection_app/models/collection_model.dart';
import 'package:daily_collection_app/models/erp_billing_models.dart';
import 'package:daily_collection_app/services/tally_integration_service.dart';
import 'package:excel/excel.dart' as xl;
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'Accounting Voucher Excel matches Tally sample template with English ledger names',
    () {
      final salesBill = SalesBillModel(
        id: 'sb_1',
        billNumber: 'PE-2612-001',
        firm: 'Purva Enterprises',
        routeId: 'r1',
        routeName: 'चाकण',
        shopId: 's1',
        shopName: 'हरी ओम ट्रेडर्स',
        shopAddress: 'चाकण मेन रोड',
        billDate: DateTime(2026, 12, 12),
        items: const [
          ErpBillLineItem(
            productId: 'p1',
            productName: 'Dabur Amla Hair Oil',
            variantLabel: '₹10 • 30ML (432/CS)',
            unit: 'Pcs',
            unitsPerCase: 24,
            cases: 2,
            units: 10,
            rate: 100.0,
            discountPercent: 10.0,
            gstPercent: 18.0,
          ),
        ],
        subtotal: 5220.0,
        totalGst: 939.6,
        roundOff: 0.4,
        grandTotal: 6160.0,
        pendingBillId: 'pb_1',
      );

      final purchaseBill = PurchaseBillModel(
        id: 'pb_1',
        billNumber: 'PUR-001',
        firm: 'Purva Enterprises',
        supplierName: 'Dabur India Ltd',
        purchaseDate: DateTime(2026, 11, 29),
        items: const [
          ErpBillLineItem(
            productId: 'p2',
            productName: 'Dabur Amla Hair Oil',
            variantLabel: '₹10 • 30ML (432/CS)',
            unit: 'Pcs',
            unitsPerCase: 24,
            cases: 2,
            rate: 80.0,
            gstPercent: 18.0,
          ),
        ],
        subtotal: 3840.0,
        totalGst: 691.2,
        roundOff: -0.2,
        grandTotal: 4531.0,
      );

      final collection = CollectionModel(
        id: 'coll_1',
        businessName: 'Purva Enterprises',
        shopId: 's1',
        shopName: 'हरी ओम ट्रेडर्स',
        routeId: 'r1',
        routeName: 'चाकण',
        billNumber: 'PE-2612-001',
        billAmount: 6160.0,
        collectedAmount: 1000.0,
        paymentMode: PaymentMode.cash,
        collectedAt: DateTime(2026, 12, 12),
      );

      final bytes = TallyIntegrationService.buildAccountingVoucherExcelBytes(
        salesBills: [salesBill],
        purchaseBills: [purchaseBill],
        collections: [collection],
      );
      final decoded = xl.Excel.decodeBytes(bytes);
      final sheet = decoded['Accounting Voucher'];
      expect(sheet, isNotNull);
      final rows = sheet!.rows;

      String cell(int r, int c) => rows[r][c]?.value.toString() ?? '';
      double numCell(int r, int c) => double.parse(cell(r, c));
      final devanagari = RegExp(r'[\u0900-\u097F]');

      // Header row: exact Tally sample template (incl. trailing space).
      expect(rows[0].length, greaterThanOrEqualTo(14));
      expect(cell(0, 0), equals('Voucher Date'));
      expect(cell(0, 1), equals('Voucher Type Name'));
      expect(cell(0, 2), equals('Voucher Number'));
      expect(cell(0, 3), equals('Buyer/Supplier - Address'));
      expect(cell(0, 4), equals('Buyer/Supplier - Pincode'));
      expect(cell(0, 5), equals('Ledger Name'));
      expect(cell(0, 6), equals('Ledger Amount'));
      expect(cell(0, 7), equals('Ledger Amount Dr/Cr'));
      expect(cell(0, 8), equals('Item Name'));
      expect(cell(0, 9), equals('Billed Quantity'));
      expect(cell(0, 10), equals('Item Rate'));
      expect(cell(0, 11), equals('Item Rate per'));
      expect(cell(0, 12), equals('Item Amount'));
      expect(cell(0, 13), equals('Change Mode '));

      // Sales voucher: party (Dr) -> item (Cr) -> Output CGST/SGST -> Round Off
      expect(cell(1, 0), equals('12-Dec-2026'));
      expect(cell(1, 1), equals('Sales'));
      expect(cell(1, 2), equals('PE-2612-001'));
      expect(cell(1, 5), isNot(contains(devanagari)));
      expect(cell(1, 5), isNotEmpty);
      expect(cell(1, 3), isNot(contains(devanagari)));
      expect(numCell(1, 6), equals(6160.0));
      expect(cell(1, 7), equals('Dr'));
      expect(cell(1, 13), equals('Create'));

      expect(cell(2, 5), equals('SALES'));
      expect(numCell(2, 6), equals(5220.0));
      expect(cell(2, 7), equals('Cr'));
      expect(cell(2, 8), isNotEmpty);
      expect(cell(2, 9), equals('58 Pcs'));
      expect(numCell(2, 10), equals(90.0)); // effective rate after 10% discount
      expect(cell(2, 11), equals('Pcs'));
      expect(numCell(2, 12), equals(5220.0));

      expect(cell(3, 5), equals('CGST'));
      expect(numCell(3, 6), equals(469.8));
      expect(cell(3, 7), equals('Cr'));
      expect(cell(4, 5), equals('SGST'));
      expect(numCell(4, 6), equals(469.8));
      expect(cell(5, 5), equals('ROUNDING OFF'));
      expect(numCell(5, 6), equals(0.4));
      expect(cell(5, 7), equals('Cr'));

      // Purchase voucher: party (Cr) -> item (Dr) -> Input CGST/SGST -> Round Off
      expect(cell(6, 1), equals('Purchase'));
      expect(cell(6, 2), equals('PUR-001'));
      expect(cell(6, 5), equals('Dabur India Ltd'));
      expect(numCell(6, 6), equals(4531.0));
      expect(cell(6, 7), equals('Cr'));
      expect(cell(7, 5), equals('PURCHASE'));
      expect(numCell(7, 6), equals(3840.0));
      expect(cell(7, 7), equals('Dr'));
      expect(cell(7, 8), isNotEmpty);
      expect(cell(7, 9), equals('48 Pcs'));
      expect(cell(8, 5), equals('CGST'));
      expect(cell(8, 7), equals('Dr'));
      expect(cell(9, 5), equals('SGST'));
      expect(cell(10, 5), equals('ROUNDING OFF'));
      expect(numCell(10, 6), equals(0.2));
      expect(cell(10, 7), equals('Cr'));

      // Receipt voucher: Cash (Dr) -> party (Cr), no Marathi ledger names.
      expect(cell(11, 1), equals('Receipt'));
      expect(cell(11, 5), equals('Cash'));
      expect(numCell(11, 6), equals(1000.0));
      expect(cell(11, 7), equals('Dr'));
      expect(cell(12, 5), isNot(contains(devanagari)));
      expect(numCell(12, 6), equals(1000.0));
      expect(cell(12, 7), equals('Cr'));

      expect(rows.length, equals(13));
    },
  );
}
