
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import '../models/purchase_order_model.dart';
import '../utils/currency_formatter.dart';
import '../utils/firm_details.dart';

class PurchaseOrderPdfService {
  static final _inAmountFmt = NumberFormat('#,##,##0.00', 'en_IN');

  static double _round2(double val) => (val * 100.0).round() / 100.0;

  static Future<
      ({pw.Font regular, pw.Font bold, List<pw.Font> fallback})>
      _loadFonts() async {
    final devanagari = await rootBundle.load(
      'assets/fonts/NotoSansDevanagari.ttf',
    );
    return (
      regular: pw.Font.helvetica(),
      bold: pw.Font.helveticaBold(),
      fallback: [pw.Font.ttf(devanagari)],
    );
  }

  static Future<Uint8List> generatePurchaseOrderPdfBytes(
    PurchaseOrderModel order,
  ) async {
    final fonts = await _loadFonts();
    final baseStyle = pw.TextStyle(
      font: fonts.regular,
      fontFallback: fonts.fallback,
      fontSize: 8.5,
    );
    final boldStyle = pw.TextStyle(
      font: fonts.bold,
      fontFallback: fonts.fallback,
      fontSize: 8.5,
      fontWeight: pw.FontWeight.bold,
    );
    final firm = FirmDetailsHelper.getInfo(order.firm);
    final gst = _round2(order.gstTotal);
    final cgst = gst > 0 ? _round2(gst / 2.0) : 0.0;
    final sgst = gst > 0 ? _round2(gst - cgst) : 0.0;
    final companies = order.companies.join(', ');

    final pdf = pw.Document();
    pdf.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(22),
        build: (_) => [
          pw.Center(
            child: pw.Column(
              children: [
                pw.Text(firm.firmName, style: boldStyle.copyWith(fontSize: 14)),
                if (firm.address.trim().isNotEmpty)
                  pw.Text(
                    firm.address.replaceAll('\n', ', '),
                    style: baseStyle.copyWith(fontSize: 7.5),
                    textAlign: pw.TextAlign.center,
                  ),
                if (firm.gstin.trim().isNotEmpty)
                  pw.Text('GSTIN: ${firm.gstin}', style: baseStyle),
              ],
            ),
          ),
          pw.SizedBox(height: 6),
          pw.Container(
            padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            color: PdfColors.grey300,
            child: pw.Center(
              child: pw.Text(
                'PURCHASE ORDER',
                style: boldStyle.copyWith(fontSize: 11),
              ),
            ),
          ),
          pw.SizedBox(height: 4),
          pw.Container(
            padding: const pw.EdgeInsets.all(7),
            decoration: pw.BoxDecoration(
              border: pw.Border.all(color: PdfColors.black, width: 0.7),
            ),
            child: pw.Row(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Expanded(
                  child: pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      pw.Text('To (Supplier / Company):', style: boldStyle),
                      pw.Text(
                        companies.isEmpty ? 'All Companies' : companies,
                        style: baseStyle,
                      ),
                      if ((order.notes ?? '').trim().isNotEmpty)
                        pw.Text('Remarks: ${order.notes!.trim()}', style: baseStyle),
                    ],
                  ),
                ),
                pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.end,
                  children: [
                    pw.Text('PO No: ${order.poNumber}', style: boldStyle),
                    pw.Text(
                      'Date: ${DateFormat('dd-MMM-yy').format(order.poDate)}',
                      style: baseStyle,
                    ),
                    if (order.expectedDate != null)
                      pw.Text(
                        'Expected: ${DateFormat('dd-MMM-yy').format(order.expectedDate!)}',
                        style: baseStyle,
                      ),
                    pw.Text(
                      'Status: ${order.isCancelled ? 'CANCELLED' : 'OPEN'}',
                      style: order.isCancelled
                          ? boldStyle.copyWith(color: PdfColors.red)
                          : baseStyle,
                    ),
                  ],
                ),
              ],
            ),
          ),
          pw.SizedBox(height: 8),
          pw.TableHelper.fromTextArray(
            headers: const [
              '#',
              'Description of Goods',
              'Company',
              'Live Stock',
              'Min (CS)',
              'Order Qty',
              'Rate',
              'GST%',
              'Amount',
            ],
            headerStyle: boldStyle,
            cellStyle: baseStyle,
            headerDecoration: const pw.BoxDecoration(color: PdfColors.grey300),
            cellAlignments: {
              0: pw.Alignment.center,
              3: pw.Alignment.center,
              4: pw.Alignment.center,
              5: pw.Alignment.center,
              6: pw.Alignment.centerRight,
              7: pw.Alignment.center,
              8: pw.Alignment.centerRight,
            },
            border: pw.TableBorder.all(color: PdfColors.black, width: 0.5),
            data: [
              for (int i = 0; i < order.items.length; i++)
                [
                  '${i + 1}',
                  order.items[i].productName,
                  order.items[i].company,
                  _stockLabel(order.items[i]),
                  '${order.items[i].minimumCases} CS',
                  '${order.items[i].orderCases} CS',
                  order.items[i].rate.toStringAsFixed(2),
                  order.items[i].gstPercent % 1 == 0
                      ? '${order.items[i].gstPercent.toInt()}%'
                      : '${order.items[i].gstPercent.toStringAsFixed(1)}%',
                  _inAmountFmt.format(order.items[i].taxableAmount),
                ],
            ],
          ),
          pw.SizedBox(height: 8),
          pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Expanded(
                child: pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Text(
                      'Auto-raised from minimum stock shortage. Goods will be received against this PO.',
                      style: baseStyle,
                    ),
                    pw.SizedBox(height: 10),
                    pw.Text(
                      'Amount in words: ${CurrencyFormatter.toIndianWords(order.grandTotal)}',
                      style: boldStyle,
                    ),
                  ],
                ),
              ),
              pw.SizedBox(width: 16),
              pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.end,
                children: [
                  pw.Text(
                    'Taxable Value: ₹ ${_inAmountFmt.format(order.taxableTotal)}',
                    style: baseStyle,
                  ),
                  if (gst > 0) ...[
                    pw.Text(
                      'Input CGST: ₹ ${_inAmountFmt.format(cgst)}',
                      style: baseStyle,
                    ),
                    pw.Text(
                      'Input SGST: ₹ ${_inAmountFmt.format(sgst)}',
                      style: baseStyle,
                    ),
                  ],
                  pw.Divider(color: PdfColors.black, height: 4),
                  pw.Text(
                    'PO Value: ₹ ${_inAmountFmt.format(order.grandTotal)}',
                    style: boldStyle.copyWith(fontSize: 10),
                  ),
                ],
              ),
            ],
          ),
          pw.SizedBox(height: 28),
          pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            children: [
              pw.Text('Prepared by', style: baseStyle),
              pw.Text('Authorised Signatory', style: baseStyle),
            ],
          ),
          pw.SizedBox(height: 6),
          pw.Center(
            child: pw.Text(
              'Created by ${order.createdBy} • Auto PO raised by Accounting & Billing ERP',
              style: baseStyle.copyWith(fontSize: 7, color: PdfColors.grey700),
            ),
          ),
        ],
      ),
    );
    return pdf.save();
  }

  static String _stockLabel(PurchaseOrderItem item) {
    final upc = item.safeUnitsPerCase;
    final total = item.liveStockUnits;
    final cases = total ~/ upc;
    final units = (total % upc).round();
    if (cases > 0 && units > 0) return '$cases CS + $units UT';
    if (cases > 0) return '$cases CS';
    return '$units UT';
  }

  static Future<void> printPurchaseOrder(
    BuildContext context,
    PurchaseOrderModel order,
  ) async {
    try {
      final bytes = await generatePurchaseOrderPdfBytes(order);
      final safeNo = order.poNumber.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
      await Printing.layoutPdf(
        onLayout: (_) async => bytes,
        name: 'PurchaseOrder_$safeNo.pdf',
      );
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error printing PO PDF: $e')),
        );
      }
    }
  }
}
