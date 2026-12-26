import 'dart:io';
import 'dart:typed_data';

import 'package:daily_collection_app/models/erp_billing_models.dart';
import 'package:daily_collection_app/services/order_catalog_service.dart';
import 'package:daily_collection_app/services/sales_invoice_pdf_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Future<String> _extractPdfText(Uint8List bytes) async {
  final tmpDir = await Directory.systemTemp.createTemp('pdf_gst_test_');
  try {
    final pdfFile = File('${tmpDir.path}/invoice.pdf');
    await pdfFile.writeAsBytes(bytes, flush: true);
    final res = await Process.run('pdftotext', ['-layout', pdfFile.path, '-']);
    expect(res.exitCode, 0, reason: 'pdftotext failed: ${res.stderr}');
    return res.stdout.toString();
  } finally {
    await tmpDir.delete(recursive: true);
  }
}

SalesBillModel _buildSampleBill({
  required BillingType billingType,
  String buyerGstin = '',
  List<ErpBillLineItem>? items,
}) {
  final lineItems =
      items ??
      const [
        ErpBillLineItem(
          productId: 'fena_soap_210',
          productName: 'FENA SOAP 210GM (12.60kg) RS.10 CL60',
          company: 'Fena',
          hsnCode: '34011190',
          unit: 'PCS',
          unitsPerCase: 60,
          cases: 0,
          units: 1,
          mrp: 10.0,
          rate: 7.49,
          gstPercent: 18.0,
        ),
      ];
  return SalesBillModel(
    id: 'sb_gst_vis_${billingType.name}',
    billNumber: 'PE-2612-027',
    firm: OrderCatalogService.purva,
    billingType: billingType,
    buyerGstin: buyerGstin,
    routeId: 'r1',
    routeName: 'Ambethan Vasuli Phata',
    shopId: 's1',
    shopName: 'Mahalaxmi Sales Corporation',
    shopMobile: '9924944480',
    shopAddress: 'AMBETHAN ROAD',
    salesmanName: 'Billing 2',
    salesmanPhone: '7620995547',
    billDate: DateTime(2026, 12, 24),
    items: lineItems,
    subtotal: 7.49,
    totalGst: 1.35,
    roundOff: 0.16,
    grandTotal: 9.0,
    pendingBillId: 'pb_gst_vis_${billingType.name}',
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'With GST invoice PDF shows tax columns & GSTIN but NEVER prints "With GST" or "Without GST"',
    () async {
      final bill = _buildSampleBill(
        billingType: BillingType.withGst,
        buyerGstin: '27AABCU9603R1ZM',
      );
      for (final twoUp in [false, true]) {
        final bytes = await SalesInvoicePdfService.generateSalesInvoicePdfBytes(
          bill,
          twoUpLandscape: twoUp,
        );
        final text = await _extractPdfText(bytes);
        expect(text, contains('Tax Invoice'));
        expect(text, contains('GSTIN/UIN: 27AABCU9603R1ZM'));
        expect(text, contains('HSN'));
        expect(text, contains('18%'));
        expect(text, contains('Taxable'));
        expect(text, contains('CGST'));
        expect(text, contains('SGST'));
        expect(text, contains('7.49'));
        expect(text, isNot(contains('With GST')));
        expect(text, isNot(contains('Without GST')));
      }
    },
  );

  test(
    'Without GST invoice PDF omits ALL GST labels, GSTIN, HSN, GST%, Taxable, CGST, SGST across 1-Up, 2-Up, and multi-page',
    () async {
      final singleItemBill = _buildSampleBill(
        billingType: BillingType.withoutGst,
        buyerGstin: '27AABCU9603R1ZM',
      );
      for (final twoUp in [false, true]) {
        final bytes = await SalesInvoicePdfService.generateSalesInvoicePdfBytes(
          singleItemBill,
          twoUpLandscape: twoUp,
        );
        final text = await _extractPdfText(bytes);

        expect(text, contains('Invoice'));
        expect(text, contains('FENA SOAP 210GM'));
        expect(text, contains('8.84'));
        expect(text, contains('9.00'));
        expect(text, contains('INR Nine Only'));

        expect(text, isNot(contains('With GST')));
        expect(text, isNot(contains('Without GST')));
        expect(text, isNot(contains('Tax Invoice')));
        expect(text, isNot(contains('TAX INVOICE')));
        expect(text, isNot(contains('GSTIN')));
        expect(text, isNot(contains('Unregistered')));
        expect(text, isNot(contains('HSN')));
        expect(text, isNot(contains('GST')));
        expect(text, isNot(contains('Taxable')));
        expect(text, isNot(contains('CGST')));
        expect(text, isNot(contains('SGST')));
        expect(text, isNot(contains('Code :')));
        expect(text, isNot(contains('34011190')));
        expect(text, isNot(contains('18%')));
      }

      // Multi-page > 14 items must render cleanly without column-count mismatch
      final manyItems = List<ErpBillLineItem>.generate(
        16,
        (i) => ErpBillLineItem(
          productId: 'sku_$i',
          productName: 'PRODUCT ITEM ${i + 1}',
          company: 'Fena',
          hsnCode: '34011190',
          unit: 'PCS',
          unitsPerCase: 10,
          units: 2,
          rate: 10.0,
          gstPercent: 18.0,
        ),
      );
      final multiPageBill = _buildSampleBill(
        billingType: BillingType.withoutGst,
        items: manyItems,
      ).copyWith(subtotal: 320.0, totalGst: 57.6, roundOff: 0.4, grandTotal: 378.0);
      final multiBytes =
          await SalesInvoicePdfService.generateSalesInvoicePdfBytes(
            multiPageBill,
          );
      final multiText = await _extractPdfText(multiBytes);
      expect(multiText, contains('Continued on next page'));
      expect(multiText, contains('INR Three Hundred Seventy Eight Only'));
      expect(multiText, isNot(contains('Tax Invoice')));
      expect(multiText, isNot(contains('CGST')));
      expect(multiText, isNot(contains('Without GST')));
    },
  );

  testWidgets(
    'showSalesInvoicePreviewDialog hides GST wording & tax breakdown when Without GST is selected',
    (tester) async {
      final withoutGstBill = _buildSampleBill(
        billingType: BillingType.withoutGst,
      );
      final withGstBill = _buildSampleBill(billingType: BillingType.withGst);

      Future<void> openPreview(SalesBillModel bill) async {
        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (ctx) => Scaffold(
                body: Center(
                  child: ElevatedButton(
                    onPressed: () =>
                        SalesInvoicePdfService.showSalesInvoicePreviewDialog(
                          ctx,
                          bill,
                        ),
                    child: const Text('Open'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();
      }

      await openPreview(withoutGstBill);
      expect(find.textContaining('Invoice Preview • #PE-2612-027'), findsOneWidget);
      expect(find.textContaining('Tax Invoice Preview'), findsNothing);
      expect(find.textContaining('8.84'), findsOneWidget);
      expect(find.textContaining('CGST'), findsNothing);
      expect(find.textContaining('SGST'), findsNothing);
      expect(find.textContaining('Taxable'), findsNothing);
      expect(find.textContaining('Without GST'), findsNothing);
      expect(find.textContaining('With GST'), findsNothing);
      await tester.tap(find.byIcon(Icons.close));
      await tester.pumpAndSettle();

      await openPreview(withGstBill);
      expect(
        find.textContaining('Tax Invoice Preview • #PE-2612-027'),
        findsOneWidget,
      );
      expect(find.textContaining('CGST:'), findsWidgets);
      expect(find.textContaining('Without GST'), findsNothing);
      expect(find.textContaining('With GST'), findsNothing);
    },
  );
}
