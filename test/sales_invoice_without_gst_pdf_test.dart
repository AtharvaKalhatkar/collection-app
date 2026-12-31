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
    salesmanName: 'Akash Sales',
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
        expect(text, contains('Akash Sales'));
        expect(text, isNot(contains('7620995547')));
        expect(
          text.indexOf('Mahalaxmi Sales Corporation'),
          lessThan(text.indexOf('GSTIN/UIN: 27AABCU9603R1ZM')),
        );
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

      // 16 items fit on 1 page dynamically without spilling early at 14!
      final fit16Items = List<ErpBillLineItem>.generate(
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
      final singleFitBill =
          _buildSampleBill(
            billingType: BillingType.withoutGst,
            items: fit16Items,
          ).copyWith(
            subtotal: 320.0,
            totalGst: 57.6,
            roundOff: 0.4,
            grandTotal: 378.0,
          );
      final singleFitBytes =
          await SalesInvoicePdfService.generateSalesInvoicePdfBytes(
            singleFitBill,
          );
      final singleFitText = await _extractPdfText(singleFitBytes);
      final singleFitPages = singleFitText
          .split('\f')
          .where((p) => p.trim().isNotEmpty)
          .toList();
      expect(singleFitPages.length, 1);
      expect(singleFitPages.single, contains('CUSTOMER COPY'));
      expect(singleFitPages.single, contains('OFFICE COPY'));
      expect('PRODUCT ITEM 16'.allMatches(singleFitText).length, 2);
      expect(singleFitText, contains('PRODUCT ITEM 16'));
      expect(singleFitText, contains('INR Three Hundred Seventy Eight Only'));
      expect(singleFitText, isNot(contains('Continued on next page')));
      expect(singleFitText, isNot(contains('Tax Invoice')));
      expect(singleFitText, isNot(contains('CGST')));
      expect(singleFitText, isNot(contains('Without GST')));

      // Truly long bill (70 items) spans multiple pages cleanly without GST columns
      final manyItems = List<ErpBillLineItem>.generate(
        70,
        (i) => ErpBillLineItem(
          productId: 'sku_m_$i',
          productName: 'LONG PRODUCT ITEM DESCRIPTION LINE ${i + 1} PACK',
          company: 'Fena',
          hsnCode: '34011190',
          unit: 'PCS',
          unitsPerCase: 10,
          units: 2,
          rate: 10.0,
          gstPercent: 18.0,
        ),
      );
      final multiPageBill =
          _buildSampleBill(
            billingType: BillingType.withoutGst,
            items: manyItems,
          ).copyWith(
            subtotal: 1400.0,
            totalGst: 252.0,
            roundOff: 0.0,
            grandTotal: 1652.0,
          );
      final multiBytes =
          await SalesInvoicePdfService.generateSalesInvoicePdfBytes(
            multiPageBill,
          );
      final multiText = await _extractPdfText(multiBytes);
      expect(multiText, contains('Continued on'));
      for (int i = 1; i <= 70; i++) {
        expect(
          'LONG PRODUCT ITEM DESCRIPTION LINE $i PACK'
              .allMatches(multiText)
              .length,
          2,
        );
      }
      expect(multiText, contains('LONG PRODUCT ITEM DESCRIPTION LINE 70 PACK'));
      expect(
        multiText,
        contains('INR One Thousand Six Hundred Fifty Two Only'),
      );
      expect(multiText, isNot(contains('Tax Invoice')));
      expect(multiText, isNot(contains('CGST')));
      expect(multiText, isNot(contains('Without GST')));
    },
  );

  test(
    'defaults to 2-Up Landscape, packs >14 items per page, continues remaining items on Page 2 for 28 items, and hides Prev Due on bill',
    () async {
      final items28 = List<ErpBillLineItem>.generate(
        28,
        (i) => ErpBillLineItem(
          productId: 'p28_$i',
          productName:
              'AIRWICK AEROSOL MLAV ${i + 1} 245ML Rs.${120 + i} CL12',
          company: 'Reckitt',
          hsnCode: '33074900',
          unit: 'PCS',
          unitsPerCase: 12,
          cases: 0,
          units: 6,
          rate: 110.16,
          gstPercent: 18.0,
        ),
      );
      final bill28 = _buildSampleBill(
        billingType: BillingType.withGst,
        buyerGstin: '27ACEFM1953C1ZG',
        items: items28,
      ).copyWith(
        billNumber: 'M262707753',
        firm: OrderCatalogService.manas,
        subtotal: 18506.88,
        totalGst: 3331.24,
        roundOff: -0.12,
        grandTotal: 21838.0,
      );

      final pdfBytes =
          await SalesInvoicePdfService.generateSalesInvoicePdfBytes(
            bill28,
            previousDues: const [
              (billNumber: 'M262707129', balanceDue: 7472.0),
            ],
          );
      final text = await _extractPdfText(pdfBytes);
      final pages =
          text.split('\f').where((p) => p.trim().isNotEmpty).toList();

      // Default must be 2-Up Landscape and never print Prev Due on invoice
      expect(pages.first, contains('CUSTOMER COPY'));
      expect(pages.last, contains('OFFICE COPY'));
      expect(pages.first, isNot(contains('OFFICE COPY')));
      expect(text, isNot(contains('Prev Due')));
      expect(text, isNot(contains('7,472')));

      // Page 1 must pack way more than 14 items (not capped at 14!)
      expect(pages.first, contains('AIRWICK AEROSOL MLAV 18'));

      // Every single item 1..28 must appear cleanly (continuing on Page 2 if >1 page)
      for (int i = 1; i <= 28; i++) {
        expect(text, contains('AIRWICK AEROSOL MLAV $i '));
      }
      if (pages.length > 1) {
        expect(pages.length, 2);
        expect(pages.first, contains('AIRWICK AEROSOL MLAV 28'));
        expect(pages.first, contains('21,838.00'));
        expect(pages.last, contains('AIRWICK AEROSOL MLAV 28'));
        expect(pages.last, isNot(contains('Continued on next page')));
        expect(pages.last, contains('21,838.00'));
      }
    },
  );

  test(
    'Single (1 Copy · 2-Up Landscape) continues serially from Left half to Right half on 1 sheet for 39 items while default remains Double (2 Copies)',
    () async {
      const sampleNames = <String>[
        'DETTOL IN FOAMING HWASH ALOE COCO 250ML Rs.109 CL24',
        'DETTOL IN FOAMING HWASH STRAWBERRY 250ML Rs.109 CL24',
        'DETTOL IN FOAMING HWASH ALOE COCO 700ML Rs.179 CL16',
        'DETTOL INSTANT HAND SANITISER 47 ML Rs.35 CL96',
        'LYSOL IN DFC FLORAL 200ML Rs.49 CL64',
        'DETTOL PLSTR JAR 24X110+62FR Rs.310 CL24',
        'HARPIC ITC STFISH CITRUS 50G Rs.99 CL96',
        'HRP BCL ULTRA CITRUS 500ML Rs.149 CL24',
        'COL TRG ULT 125ML Rs.42 CL72',
        'MORTEIN DUAL 2N1 INSECT KILLER 200ML Rs.99 CL48',
        'MORTEIN SMART 45ML LIQUID+MACHIN Rs.100 CL72',
        'CHERRY HANDYSHINE BLACK Rs.95 CL96',
        'VEET CREAM PURE NORMAL 30G Rs.115 CL144',
        'OREO GOLDEN VANILLA 108.55G Rs.30 CL60 New',
      ];
      final items39 = List<ErpBillLineItem>.generate(
        39,
        (i) => ErpBillLineItem(
          productId: 'p39_$i',
          productName: 'SKU${i + 1} ${sampleNames[i % sampleNames.length]}',
          company: 'Reckitt',
          hsnCode: i % 2 == 0 ? '34013090' : '38089199',
          unit: 'PCS',
          unitsPerCase: 24,
          cases: 0,
          units: 6,
          rate: 83.97,
          discountPercent: i % 4 == 0 ? 3.0 : 0.0,
          gstPercent: i % 3 == 0 ? 5.0 : 18.0,
        ),
      );
      final bill39 = _buildSampleBill(
        billingType: BillingType.withGst,
        buyerGstin: '27CPMPB4712H1Z0',
        items: items39,
      ).copyWith(
        billNumber: 'M262707754',
        shopName: 'Sun Mart',
        firm: OrderCatalogService.manas,
        subtotal: 19240.0,
        totalGst: 2980.0,
        roundOff: 0.0,
        grandTotal: 22220.0,
      );

      // Single Copy (2-Up Landscape): Page 1 Left = 1..26 (Continued on right), Page 1 Right = 27..39 (Grand Total) on ONE sheet
      final singlePdf = await SalesInvoicePdfService.generateSalesInvoicePdfBytes(
        bill39,
        twoUpLandscape: true,
        singleCopy: true,
      );
      final singleText = await _extractPdfText(singlePdf);
      final singlePages =
          singleText.split('\f').where((p) => p.trim().isNotEmpty).toList();
      expect(singlePages.length, 1);
      expect(singleText, contains('CUSTOMER COPY'));
      expect(singleText, contains('1/2'));
      expect(singleText, contains('2/2'));
      expect(singleText, isNot(contains('OFFICE COPY')));
      expect(singleText, contains('Continued on right ->'));
      expect(singleText, contains('22,220.00'));
      for (int i = 1; i <= 39; i++) {
        expect(singleText, contains('SKU$i '));
      }

      // 43 items also fit serially across Left + Right on 1 single 2-Up Landscape sheet
      final items43 = List<ErpBillLineItem>.generate(
        43,
        (i) => ErpBillLineItem(
          productId: 'p43_$i',
          productName: 'SKU${i + 1} ${sampleNames[i % sampleNames.length]}',
          company: 'Reckitt',
          hsnCode: i % 2 == 0 ? '34013090' : '38089199',
          unit: 'PCS',
          unitsPerCase: 24,
          cases: 0,
          units: 6,
          rate: 83.97,
          discountPercent: 0.0,
          gstPercent: 18.0,
        ),
      );
      final single43Pdf =
          await SalesInvoicePdfService.generateSalesInvoicePdfBytes(
            bill39.copyWith(items: items43),
            twoUpLandscape: true,
            singleCopy: true,
          );
      final single43Text = await _extractPdfText(single43Pdf);
      final single43Pages =
          single43Text.split('\f').where((p) => p.trim().isNotEmpty).toList();
      expect(single43Pages.length, 1);
      for (int i = 1; i <= 43; i++) {
        expect(single43Text, contains('SKU$i '));
      }

      // Small single-copy bill only prints Left half (no duplicate OFFICE COPY)
      final smallBill = bill39.copyWith(items: items39.take(5).toList());
      final smallSinglePdf =
          await SalesInvoicePdfService.generateSalesInvoicePdfBytes(
            smallBill,
            twoUpLandscape: true,
            singleCopy: true,
          );
      final smallSingleText = await _extractPdfText(smallSinglePdf);
      expect(smallSingleText, contains('CUSTOMER COPY'));
      expect(smallSingleText, isNot(contains('OFFICE COPY')));
      expect('SKU1 '.allMatches(smallSingleText).length, 1);

      // Short bills share one sheet: customer left, office right.
      for (final count in [1, 5]) {
        final shortPdf =
            await SalesInvoicePdfService.generateSalesInvoicePdfBytes(
              smallBill.copyWith(items: items39.take(count).toList()),
            );
        final shortText = await _extractPdfText(shortPdf);
        final shortPages = shortText
            .split('\f')
            .where((p) => p.trim().isNotEmpty)
            .toList();
        expect(shortPages.length, 1);
        expect(shortPages.single, contains('CUSTOMER COPY'));
        expect(shortPages.single, contains('OFFICE COPY'));
        for (var i = 1; i <= count; i++) {
          expect('SKU$i '.allMatches(shortText).length, 2);
        }
        if (Platform.environment['INVOICE_SHORT_PDF_PROOF']
            case final String proofPath) {
          await File(proofPath).writeAsBytes(shortPdf);
        }
      }

      // Default mode remains Double (2-Up Landscape: CUSTOMER COPY + OFFICE COPY on 2 pages)
      final defaultPdf =
          await SalesInvoicePdfService.generateSalesInvoicePdfBytes(bill39);
      if (Platform.environment['INVOICE_PDF_PROOF'] case final String proofPath) {
        await File(proofPath).writeAsBytes(defaultPdf);
      }
      final defaultText = await _extractPdfText(defaultPdf);
      final defaultPages =
          defaultText.split('\f').where((p) => p.trim().isNotEmpty).toList();
      expect(defaultPages.first, contains('CUSTOMER COPY'));
      expect(defaultPages.last, contains('OFFICE COPY'));
      expect(defaultPages.first, isNot(contains('OFFICE COPY')));
      expect(defaultPages.last, isNot(contains('CUSTOMER COPY')));
      expect(defaultPages.length, 2);
      for (int i = 1; i <= 39; i++) {
        for (final page in defaultPages) {
          expect(page, contains('SKU$i '));
        }
      }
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
      expect(
        find.textContaining('Invoice Preview • #PE-2612-027'),
        findsOneWidget,
      );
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
      final doubleChip = tester.widget<ChoiceChip>(
        find.widgetWithText(ChoiceChip, 'Customer + Office (2 copies)'),
      );
      expect(doubleChip.selected, isTrue);
      final singleChipFinder = find.widgetWithText(
        ChoiceChip,
        'Customer only (1 copy)',
      );
      expect(singleChipFinder, findsOneWidget);
      await tester.tap(singleChipFinder);
      await tester.pumpAndSettle();
      expect(tester.widget<ChoiceChip>(singleChipFinder).selected, isTrue);
      expect(
        tester
            .widget<ChoiceChip>(
              find.widgetWithText(ChoiceChip, 'Customer + Office (2 copies)'),
            )
            .selected,
        isFalse,
      );
      expect(find.textContaining('Prev Due:'), findsNothing);
      expect(find.textContaining('CGST:'), findsWidgets);
      expect(find.textContaining('Without GST'), findsNothing);
      expect(find.textContaining('With GST'), findsNothing);
    },
  );
}
