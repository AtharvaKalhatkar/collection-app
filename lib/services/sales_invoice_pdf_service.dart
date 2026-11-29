import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import '../models/erp_billing_models.dart';
import '../models/pending_bill_model.dart';
import '../models/shop_model.dart';
import '../utils/file_download/file_download.dart';
import '../utils/firm_details.dart';

class SalesInvoicePdfService {
  static Future<({pw.Font regular, pw.Font bold})> _loadFontsSafe() async {
    try {
      final reg = await PdfGoogleFonts.notoSansDevanagariRegular();
      final bld = await PdfGoogleFonts.notoSansDevanagariBold();
      return (regular: reg, bold: bld);
    } catch (_) {
      return (regular: pw.Font.helvetica(), bold: pw.Font.helveticaBold());
    }
  }

  static Future<Uint8List> generateSalesInvoicePdfBytes(SalesBillModel bill) async {
    final fonts = await _loadFontsSafe();
    final baseStyle = pw.TextStyle(font: fonts.regular, fontSize: 8.5);
    final boldStyle = pw.TextStyle(
      font: fonts.bold,
      fontSize: 8.5,
      fontWeight: pw.FontWeight.bold,
    );
    final titleStyle = pw.TextStyle(
      font: fonts.bold,
      fontSize: 16,
      fontWeight: pw.FontWeight.bold,
      color: PdfColors.indigo900,
    );
    final headerStyle = pw.TextStyle(
      font: fonts.bold,
      fontSize: 8,
      fontWeight: pw.FontWeight.bold,
      color: PdfColors.white,
    );

    final firmInfo = FirmDetailsHelper.getInfo(bill.firm);
    final pdf = pw.Document();
    final dateStr = DateFormat('dd MMM yyyy').format(bill.billDate);

    pdf.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(24),
        build: (ctx) => [
          pw.Container(
            padding: const pw.EdgeInsets.only(bottom: 10),
            decoration: const pw.BoxDecoration(
              border: pw.Border(
                bottom: pw.BorderSide(color: PdfColors.indigo800, width: 1.5),
              ),
            ),
            child: pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Text(firmInfo.firmName, style: titleStyle),
                    pw.SizedBox(height: 2),
                    pw.Text('Authorized Distributor | Mob: ${firmInfo.mobileNumber}', style: baseStyle),
                    pw.Text(
                      'Bank: ${firmInfo.bankName} (${firmInfo.branch}) | A/c: ${firmInfo.accountNumber}',
                      style: baseStyle,
                    ),
                    pw.Text('IFSC: ${firmInfo.ifscCode} | UPI: ${firmInfo.upiId}', style: baseStyle),
                  ],
                ),
                pw.Container(
                  padding: const pw.EdgeInsets.all(8),
                  decoration: pw.BoxDecoration(
                    color: PdfColors.indigo50,
                    border: pw.Border.all(color: PdfColors.indigo300),
                    borderRadius: pw.BorderRadius.circular(4),
                  ),
                  child: pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.end,
                    children: [
                      pw.Text(
                        bill.totalGst > 0 ? 'TAX INVOICE' : 'SALES INVOICE',
                        style: pw.TextStyle(
                          font: fonts.bold,
                          fontSize: 11,
                          color: PdfColors.indigo900,
                        ),
                      ),
                      pw.SizedBox(height: 2),
                      pw.Text('Invoice No: ${bill.billNumber}', style: boldStyle),
                      pw.Text('Date: $dateStr', style: baseStyle),
                      if (bill.orderNumber != null && bill.orderNumber!.isNotEmpty)
                        pw.Text('Order Ref: ${bill.orderNumber}', style: baseStyle),
                    ],
                  ),
                ),
              ],
            ),
          ),
          pw.SizedBox(height: 10),
          pw.Container(
            width: double.infinity,
            padding: const pw.EdgeInsets.all(8),
            decoration: pw.BoxDecoration(
              color: PdfColors.grey100,
              border: pw.Border.all(color: PdfColors.grey300),
              borderRadius: pw.BorderRadius.circular(4),
            ),
            child: pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Expanded(
                  child: pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      pw.Text('Bill To: ${bill.shopName}', style: boldStyle),
                      if (bill.shopAddress.isNotEmpty)
                        pw.Text('Address: ${bill.shopAddress}', style: baseStyle),
                      if (bill.shopMobile.isNotEmpty)
                        pw.Text('Mobile: ${bill.shopMobile}', style: baseStyle),
                    ],
                  ),
                ),
                pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.end,
                  children: [
                    pw.Text('Route: ${bill.routeName}', style: boldStyle),
                    pw.Text('Salesman: ${bill.salesmanName}', style: baseStyle),
                  ],
                ),
              ],
            ),
          ),
          pw.SizedBox(height: 10),
          pw.TableHelper.fromTextArray(
            headers: const [
              '#',
              'Item / Pack',
              'CS / UT',
              'Total Qty',
              'MRP',
              'Rate',
              'Taxable',
              'GST%',
              'GST Amt',
              'Amount',
            ],
            headerStyle: headerStyle,
            headerDecoration: const pw.BoxDecoration(color: PdfColors.indigo900),
            cellStyle: baseStyle,
            cellPadding: const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 5),
            border: pw.TableBorder.all(color: PdfColors.grey300, width: 0.6),
            columnWidths: {
              0: const pw.FlexColumnWidth(0.5),
              1: const pw.FlexColumnWidth(2.8),
              2: const pw.FlexColumnWidth(1.1),
              3: const pw.FlexColumnWidth(1.0),
              4: const pw.FlexColumnWidth(0.9),
              5: const pw.FlexColumnWidth(0.9),
              6: const pw.FlexColumnWidth(1.1),
              7: const pw.FlexColumnWidth(0.8),
              8: const pw.FlexColumnWidth(1.0),
              9: const pw.FlexColumnWidth(1.2),
            },
            data: [
              for (int i = 0; i < bill.items.length; i++)
                [
                  '${i + 1}',
                  bill.items[i].displayName,
                  '${bill.items[i].cases}C ${bill.items[i].units}U',
                  '${bill.items[i].totalUnits} ${bill.items[i].unit}',
                  bill.items[i].mrp > 0 ? bill.items[i].mrp.toStringAsFixed(2) : '-',
                  bill.items[i].rate.toStringAsFixed(2),
                  bill.items[i].taxableAmount.toStringAsFixed(2),
                  '${bill.items[i].gstPercent.toStringAsFixed(0)}%',
                  bill.items[i].gstAmount.toStringAsFixed(2),
                  bill.items[i].lineTotal.toStringAsFixed(2),
                ],
            ],
          ),
          pw.SizedBox(height: 12),
          pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Expanded(
                flex: 3,
                child: pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Text(
                      'Total Qty: ${bill.totalCases} Cases + ${bill.totalLooseUnits} Loose (${bill.totalUnits} Units)',
                      style: boldStyle,
                    ),
                    if (bill.notes != null && bill.notes!.trim().isNotEmpty)
                      pw.Padding(
                        padding: const pw.EdgeInsets.only(top: 4),
                        child: pw.Text('Remarks: ${bill.notes}', style: baseStyle),
                      ),
                    pw.SizedBox(height: 16),
                    pw.Text('Receiver Signature: _______________________', style: baseStyle),
                  ],
                ),
              ),
              pw.SizedBox(width: 16),
              pw.Expanded(
                flex: 2,
                child: pw.Container(
                  padding: const pw.EdgeInsets.all(8),
                  decoration: pw.BoxDecoration(
                    border: pw.Border.all(color: PdfColors.indigo300),
                    borderRadius: pw.BorderRadius.circular(4),
                    color: PdfColors.indigo50,
                  ),
                  child: pw.Column(
                    children: [
                      _summaryRow('Taxable Subtotal:', bill.subtotal.toStringAsFixed(2), baseStyle),
                      _summaryRow('CGST:', (bill.totalGst / 2).toStringAsFixed(2), baseStyle),
                      _summaryRow('SGST:', (bill.totalGst / 2).toStringAsFixed(2), baseStyle),
                      if (bill.roundOff != 0)
                        _summaryRow('Round Off:', bill.roundOff.toStringAsFixed(2), baseStyle),
                      pw.Divider(color: PdfColors.indigo400, height: 8),
                      _summaryRow(
                        'GRAND TOTAL:',
                        'Rs. ${bill.grandTotal.toStringAsFixed(2)}',
                        pw.TextStyle(
                          font: fonts.bold,
                          fontSize: 10.5,
                          fontWeight: pw.FontWeight.bold,
                          color: PdfColors.indigo900,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
    return pdf.save();
  }

  static pw.Widget _summaryRow(String label, String val, pw.TextStyle style) =>
      pw.Padding(
        padding: const pw.EdgeInsets.symmetric(vertical: 1.5),
        child: pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          children: [pw.Text(label, style: style), pw.Text(val, style: style)],
        ),
      );

  static Future<void> printOrDownloadSalesInvoice(
    BuildContext context,
    SalesBillModel bill,
  ) async {
    try {
      final bytes = await generateSalesInvoicePdfBytes(bill);
      final safeNo = bill.billNumber.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
      final fileName = 'Invoice_$safeNo.pdf';
      if (kIsWeb) {
        await downloadFile(
          bytes: bytes,
          fileName: fileName,
          mimeType: 'application/pdf',
        );
      }
      await Printing.layoutPdf(onLayout: (_) async => bytes, name: fileName);
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error printing invoice PDF: $e')),
        );
      }
    }
  }

  static Future<Uint8List> generateDriverTripSheetPdfBytes({
    required String driverName,
    String vehicleNo = '',
    required DateTime dispatchDate,
    required List<PendingBillModel> bills,
    List<ShopModel> shops = const [],
  }) async {
    final fonts = await _loadFontsSafe();
    final baseStyle = pw.TextStyle(font: fonts.regular, fontSize: 8.5);
    final boldStyle = pw.TextStyle(font: fonts.bold, fontSize: 8.5);
    final headerStyle = pw.TextStyle(font: fonts.bold, fontSize: 8, color: PdfColors.white);
    final shopMap = {for (final s in shops) s.id: s};
    final totalDue = bills.fold<double>(0.0, (s, b) => s + b.balanceDue);

    final pdf = pw.Document();
    pdf.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(24),
        build: (_) => [
          pw.Text(
            'DELIVERY DISPATCH TRIP SHEET',
            style: pw.TextStyle(font: fonts.bold, fontSize: 15, color: PdfColors.indigo900),
          ),
          pw.SizedBox(height: 4),
          pw.Text(
            'Driver: $driverName${vehicleNo.isNotEmpty ? " | Vehicle: $vehicleNo" : ""} | Date: ${DateFormat('dd MMM yyyy').format(dispatchDate)} | Bills: ${bills.length}',
            style: boldStyle,
          ),
          pw.SizedBox(height: 10),
          pw.TableHelper.fromTextArray(
            headers: const ['#', 'Bill No', 'Firm', 'Outlet / Shop', 'Route', 'Phone', 'Due Amt', 'Paid / Pending'],
            headerStyle: headerStyle,
            headerDecoration: const pw.BoxDecoration(color: PdfColors.indigo900),
            cellStyle: baseStyle,
            border: pw.TableBorder.all(color: PdfColors.grey300, width: 0.6),
            data: [
              for (int i = 0; i < bills.length; i++)
                [
                  '${i + 1}',
                  bills[i].billNumber,
                  bills[i].businessName == 'Purva Enterprises' ? 'Purva' : 'Manas',
                  bills[i].shopName,
                  bills[i].routeName,
                  shopMap[bills[i].shopId]?.mobileNumber ?? '',
                  'Rs. ${bills[i].balanceDue.toStringAsFixed(0)}',
                  '[ ] Paid   [ ] Pending',
                ],
            ],
          ),
          pw.SizedBox(height: 10),
          pw.Align(
            alignment: pw.Alignment.centerRight,
            child: pw.Text(
              'Total Route Value: Rs. ${totalDue.toStringAsFixed(2)}',
              style: pw.TextStyle(font: fonts.bold, fontSize: 11, color: PdfColors.indigo900),
            ),
          ),
        ],
      ),
    );
    return pdf.save();
  }

  static Future<void> printOrDownloadDriverTripSheet(
    BuildContext context, {
    required String driverName,
    String vehicleNo = '',
    required DateTime dispatchDate,
    required List<PendingBillModel> bills,
    List<ShopModel> shops = const [],
  }) async {
    try {
      final bytes = await generateDriverTripSheetPdfBytes(
        driverName: driverName,
        vehicleNo: vehicleNo,
        dispatchDate: dispatchDate,
        bills: bills,
        shops: shops,
      );
      final fileName =
          'TripSheet_${DateFormat('ddMMyy').format(dispatchDate)}_${driverName.replaceAll(' ', '_')}.pdf';
      if (kIsWeb) {
        await downloadFile(bytes: bytes, fileName: fileName, mimeType: 'application/pdf');
      }
      await Printing.layoutPdf(onLayout: (_) async => bytes, name: fileName);
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error printing Trip Sheet: $e')),
        );
      }
    }
  }
}
