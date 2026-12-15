import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import '../models/order_model.dart';
import '../utils/file_download/file_download.dart';
import '../utils/pdf_devanagari_renderer.dart';

class GodownBillingPdfService {
  static Future<({pw.Font regular, pw.Font bold, List<pw.Font> fallback})>
  _loadFontsSafe() async {
    final reg = pw.Font.helvetica();
    final bld = pw.Font.helveticaBold();
    try {
      final devanagariData = await rootBundle.load(
        'assets/fonts/NotoSansDevanagari.ttf',
      );
      return (regular: reg, bold: bld, fallback: [pw.Font.ttf(devanagariData)]);
    } catch (_) {
      return (regular: reg, bold: bld, fallback: const <pw.Font>[]);
    }
  }

  /// Generates a consolidated PDF for godown picking and billing staff.
  static Future<Uint8List> generateGodownBillingPdf({
    required List<SalesOrderModel> orders,
    required String salesmanName,
    String? firmFilter,
    DateTime? reportDate,
  }) async {
    final fonts = await _loadFontsSafe();

    final baseStyle = pw.TextStyle(
      font: fonts.regular,
      fontFallback: fonts.fallback,
      fontSize: 8.5,
      color: PdfColors.black,
    );
    final boldStyle = pw.TextStyle(
      font: fonts.bold,
      fontFallback: fonts.fallback,
      fontSize: 8.5,
      fontWeight: pw.FontWeight.bold,
      color: PdfColors.black,
    );
    final titleStyle = pw.TextStyle(
      font: fonts.bold,
      fontFallback: fonts.fallback,
      fontSize: 15,
      fontWeight: pw.FontWeight.bold,
      color: PdfColors.black,
    );
    final subTitleStyle = pw.TextStyle(
      font: fonts.bold,
      fontFallback: fonts.fallback,
      fontSize: 10,
      fontWeight: pw.FontWeight.bold,
      color: PdfColors.black,
    );
    final headerStyle = pw.TextStyle(
      font: fonts.bold,
      fontFallback: fonts.fallback,
      fontSize: 8.5,
      fontWeight: pw.FontWeight.bold,
      color: PdfColors.black,
    );

    final date = reportDate ?? DateTime.now();
    final dateStr = DateFormat('dd MMM yyyy, hh:mm a').format(date);
    final filterTag = (firmFilter == null || firmFilter == 'All')
        ? 'Purva Enterprises & Manas Sales'
        : firmFilter;

    final totalOrdersCount = orders.length;
    final grandTotalAmount = orders.fold<double>(
      0.0,
      (s, o) => s + o.totalAmount,
    );
    final totalUnitsCount = orders.fold<int>(
      0,
      (s, o) => s + o.items.fold<int>(0, (si, i) => si + i.quantity),
    );
    final distinctSkuCount = {
      for (final order in orders)
        for (final item in order.items) '${item.cartKey}_${item.unit}',
    }.length;

    // Group orders by route beat
    final Map<String, List<SalesOrderModel>> routeGroups = {};
    for (final order in orders) {
      final rName = order.routeName.isNotEmpty
          ? order.routeName
          : 'General Beat';
      routeGroups.putIfAbsent(rName, () => []).add(order);
    }

    final devanagariSpecs =
        <
          ({
            String text,
            double fontSize,
            FontWeight fontWeight,
            Color color,
            double maxWidthPt,
          })
        >[
          (
            text: 'ORDER DISPATCH SHEET (ऑर्डर डिस्पॅच यादी)',
            fontSize: 10,
            fontWeight: FontWeight.w700,
            color: Colors.black,
            maxWidthPt: 340,
          ),
          (
            text: 'ROUTE & SHOP ORDERS (रूटनिहाय ऑर्डर्स)',
            fontSize: 8.5,
            fontWeight: FontWeight.w700,
            color: Colors.black,
            maxWidthPt: 320,
          ),
          if (salesmanName.trim().isNotEmpty)
            (
              text: 'Booked By Salesman: $salesmanName',
              fontSize: 8.5,
              fontWeight: FontWeight.w700,
              color: Colors.black,
              maxWidthPt: 340,
            ),
        ];
    for (final rName in routeGroups.keys) {
      devanagariSpecs.add((
        text: 'ROUTE: $rName',
        fontSize: 10,
        fontWeight: FontWeight.w700,
        color: Colors.black,
        maxWidthPt: 320,
      ));
    }
    for (final order in orders) {
      devanagariSpecs.add((
        text: order.shopName,
        fontSize: 9.5,
        fontWeight: FontWeight.w700,
        color: Colors.black,
        maxWidthPt: 260,
      ));
      if (order.notes != null && order.notes!.trim().isNotEmpty) {
        devanagariSpecs.add((
          text: 'Note: ${order.notes}',
          fontSize: 7.5,
          fontWeight: FontWeight.w400,
          color: Colors.black,
          maxWidthPt: 480,
        ));
      }
    }
    final shapedImages = await PdfDevanagariTextRenderer.prerenderAll(
      devanagariSpecs,
    );

    final doc = pw.Document();

    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.symmetric(horizontal: 20, vertical: 24),
        build: (pw.Context context) {
          return [
            // Top Document Header (plain monochrome)
            pw.Container(
              padding: const pw.EdgeInsets.all(12),
              decoration: pw.BoxDecoration(
                color: PdfColors.white,
                borderRadius: const pw.BorderRadius.all(pw.Radius.circular(4)),
                border: pw.Border.all(color: PdfColors.black, width: 0.8),
              ),
              child: pw.Row(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                children: [
                  pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      pw.Text(filterTag.toUpperCase(), style: titleStyle),
                      pw.SizedBox(height: 3),
                      PdfDevanagariTextRenderer.buildPdfText(
                        'ORDER DISPATCH SHEET (ऑर्डर डिस्पॅच यादी)',
                        style: subTitleStyle,
                        shapedImages: shapedImages,
                        maxWidthPt: 340,
                      ),
                      pw.SizedBox(height: 4),
                      PdfDevanagariTextRenderer.buildPdfText(
                        'Booked By Salesman: $salesmanName',
                        style: boldStyle,
                        shapedImages: shapedImages,
                        maxWidthPt: 340,
                      ),
                    ],
                  ),
                  pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.end,
                    children: [
                      pw.Text('Date: $dateStr', style: baseStyle),
                      pw.SizedBox(height: 3),
                      pw.Text(
                        'Total Bookings: $totalOrdersCount Orders',
                        style: boldStyle,
                      ),
                      pw.Text(
                        'Total Value: ${grandTotalAmount.toStringAsFixed(0)}',
                        style: pw.TextStyle(
                          font: fonts.bold,
                          fontFallback: fonts.fallback,
                          fontSize: 10,
                          color: PdfColors.black,
                          fontWeight: pw.FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            pw.SizedBox(height: 12),

            // Summary Metrics Row
            pw.Row(
              children: [
                _metricBox(
                  title: 'TOTAL ORDERS',
                  value: '$totalOrdersCount',
                  fontBold: fonts.bold,
                  fontFallback: fonts.fallback,
                ),
                pw.SizedBox(width: 8),
                _metricBox(
                  title: 'TOTAL SKUs',
                  value: '$distinctSkuCount items',
                  fontBold: fonts.bold,
                  fontFallback: fonts.fallback,
                ),
                pw.SizedBox(width: 8),
                _metricBox(
                  title: 'TOTAL UNITS',
                  value: '$totalUnitsCount',
                  fontBold: fonts.bold,
                  fontFallback: fonts.fallback,
                ),
                pw.SizedBox(width: 8),
                _metricBox(
                  title: 'EST. VALUE',
                  value: grandTotalAmount.toStringAsFixed(0),
                  fontBold: fonts.bold,
                  fontFallback: fonts.fallback,
                ),
              ],
            ),
            pw.SizedBox(height: 14),

            // ROUTE & SHOP ORDERS BREAKDOWN (plain monochrome)
            pw.Container(
              padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 5),
              decoration: pw.BoxDecoration(
                color: PdfColors.white,
                border: pw.Border.all(color: PdfColors.black, width: 0.7),
              ),
              child: pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                children: [
                  PdfDevanagariTextRenderer.buildPdfText(
                    'ROUTE & SHOP ORDERS (रूटनिहाय ऑर्डर्स)',
                    style: headerStyle,
                    shapedImages: shapedImages,
                    maxWidthPt: 320,
                  ),
                  pw.Text(
                    'Organized by route beat for dispatch',
                    style: pw.TextStyle(
                      font: fonts.regular,
                      fontFallback: fonts.fallback,
                      fontSize: 7.5,
                      color: PdfColors.grey800,
                    ),
                  ),
                ],
              ),
            ),
            pw.SizedBox(height: 8),

            if (orders.isEmpty)
              pw.Padding(
                padding: const pw.EdgeInsets.all(12),
                child: pw.Center(
                  child: pw.Text('No orders booked yet.', style: baseStyle),
                ),
              )
            else
              ...routeGroups.entries.expand((rEntry) {
                final rName = rEntry.key;
                final rOrders = rEntry.value;
                final rUnits = rOrders.fold<int>(
                  0,
                  (s, o) => s + o.totalQuantity,
                );
                final rTotal = rOrders.fold<double>(
                  0.0,
                  (s, o) => s + o.totalAmount,
                );

                return [
                  // Route Group Header Banner (plain)
                  pw.Container(
                    margin: const pw.EdgeInsets.only(top: 6, bottom: 6),
                    padding: const pw.EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    decoration: pw.BoxDecoration(
                      color: PdfColors.white,
                      border: pw.Border.all(color: PdfColors.grey800, width: 0.6),
                    ),
                    child: pw.Row(
                      mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                      children: [
                        pw.Expanded(
                          child: PdfDevanagariTextRenderer.buildPdfText(
                            'ROUTE: $rName',
                            style: pw.TextStyle(
                              font: fonts.bold,
                              fontFallback: fonts.fallback,
                              fontSize: 10,
                              fontWeight: pw.FontWeight.bold,
                              color: PdfColors.black,
                            ),
                            shapedImages: shapedImages,
                            maxWidthPt: 320,
                          ),
                        ),
                        pw.Text(
                          '${rOrders.length} Orders • $rUnits units • ${rTotal.toStringAsFixed(0)}',
                          style: boldStyle,
                        ),
                      ],
                    ),
                  ),

                  // Orders under this route
                  ...rOrders.map((order) {
                    final timeStr = DateFormat('hh:mm a').format(order.orderDate);

                    return pw.Container(
                      margin: const pw.EdgeInsets.only(bottom: 8),
                      padding: const pw.EdgeInsets.all(8),
                      decoration: pw.BoxDecoration(
                        color: PdfColors.white,
                        border: pw.Border.all(color: PdfColors.black, width: 0.6),
                      ),
                      child: pw.Column(
                        crossAxisAlignment: pw.CrossAxisAlignment.start,
                        children: [
                          // Order Sub-header (shop name only, no order ID)
                          pw.Row(
                            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                            children: [
                              pw.Expanded(
                                child: PdfDevanagariTextRenderer.buildPdfText(
                                  order.shopName,
                                  style: pw.TextStyle(
                                    font: fonts.bold,
                                    fontFallback: fonts.fallback,
                                    fontSize: 9.5,
                                    fontWeight: pw.FontWeight.bold,
                                    color: PdfColors.black,
                                  ),
                                  shapedImages: shapedImages,
                                  maxWidthPt: 260,
                                ),
                              ),
                              pw.Column(
                                crossAxisAlignment: pw.CrossAxisAlignment.end,
                                children: [
                                  pw.Text(order.businessName, style: boldStyle),
                                  pw.Text(
                                    'Time: $timeStr',
                                    style: pw.TextStyle(
                                      font: fonts.regular,
                                      fontFallback: fonts.fallback,
                                      fontSize: 7.5,
                                      color: PdfColors.grey800,
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                          if (order.notes != null && order.notes!.isNotEmpty) ...[
                            pw.SizedBox(height: 3),
                            PdfDevanagariTextRenderer.buildPdfText(
                              'Note: ${order.notes}',
                              style: pw.TextStyle(
                                font: fonts.regular,
                                fontFallback: fonts.fallback,
                                fontSize: 7.5,
                                color: PdfColors.black,
                                fontStyle: pw.FontStyle.italic,
                              ),
                              shapedImages: shapedImages,
                              maxWidthPt: 480,
                            ),
                          ],
                          pw.SizedBox(height: 6),

                          // Plain black-and-white items table
                          pw.TableHelper.fromTextArray(
                            headers: const [
                              'Sr No',
                              'Item Description',
                              'Qty',
                              'Unit',
                              'Rate',
                              'Disc%',
                              'Total',
                            ],
                            border: pw.TableBorder.all(
                              color: PdfColors.black,
                              width: 0.5,
                            ),
                            headerDecoration: const pw.BoxDecoration(
                              color: PdfColors.white,
                            ),
                            headerStyle: pw.TextStyle(
                              font: fonts.bold,
                              fontFallback: fonts.fallback,
                              fontSize: 7.5,
                              color: PdfColors.black,
                              fontWeight: pw.FontWeight.bold,
                            ),
                            cellStyle: pw.TextStyle(
                              font: fonts.regular,
                              fontFallback: fonts.fallback,
                              fontSize: 7.5,
                              color: PdfColors.black,
                            ),
                            cellAlignment: pw.Alignment.centerLeft,
                            headerAlignment: pw.Alignment.centerLeft,
                            cellAlignments: const {
                              0: pw.Alignment.center,
                              1: pw.Alignment.centerLeft,
                              2: pw.Alignment.centerRight,
                              3: pw.Alignment.center,
                              4: pw.Alignment.centerRight,
                              5: pw.Alignment.centerRight,
                              6: pw.Alignment.centerRight,
                            },
                            columnWidths: const {
                              0: pw.FixedColumnWidth(34),
                              1: pw.FlexColumnWidth(1),
                              2: pw.FixedColumnWidth(36),
                              3: pw.FixedColumnWidth(36),
                              4: pw.FixedColumnWidth(44),
                              5: pw.FixedColumnWidth(38),
                              6: pw.FixedColumnWidth(50),
                            },
                            cellPadding: const pw.EdgeInsets.symmetric(
                              horizontal: 3,
                              vertical: 3,
                            ),
                            data: List.generate(order.items.length, (iIdx) {
                              final item = order.items[iIdx];
                              final discText = item.discountPercent > 0
                                  ? OrderItem.formatDiscountPercent(
                                      item.discountPercent,
                                    )
                                  : '-';
                              return [
                                '${iIdx + 1}',
                                item.displayName,
                                '${item.quantity}',
                                item.unit,
                                item.rate.toStringAsFixed(0),
                                discText,
                                item.subtotal.toStringAsFixed(0),
                              ];
                            }),
                          ),
                          pw.SizedBox(height: 4),

                          // Subtotal row
                          pw.Row(
                            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                            children: [
                              pw.Text(
                                'Total Items: ${order.items.length} (${order.totalQuantity} units)',
                                style: pw.TextStyle(
                                  font: fonts.regular,
                                  fontFallback: fonts.fallback,
                                  fontSize: 8,
                                  color: PdfColors.grey800,
                                ),
                              ),
                              pw.Text(
                                'Shop Total: ${order.totalAmount.toStringAsFixed(0)}',
                                style: pw.TextStyle(
                                  font: fonts.bold,
                                  fontFallback: fonts.fallback,
                                  fontSize: 9,
                                  fontWeight: pw.FontWeight.bold,
                                  color: PdfColors.black,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    );
                  }),
                ];
              }),

            pw.SizedBox(height: 12),
            pw.Align(
              alignment: pw.Alignment.centerRight,
              child: pw.Text(
                'Generated via Daily Collection Pro on ${DateFormat('dd-MM-yyyy hh:mm a').format(DateTime.now())}',
                style: pw.TextStyle(
                  font: fonts.regular,
                  fontFallback: fonts.fallback,
                  fontSize: 7.5,
                  color: PdfColors.grey700,
                ),
              ),
            ),
          ];
        },
      ),
    );

    return doc.save();
  }

  static pw.Widget _metricBox({
    required String title,
    required String value,
    required pw.Font fontBold,
    required List<pw.Font> fontFallback,
  }) {
    return pw.Expanded(
      child: pw.Container(
        padding: const pw.EdgeInsets.all(8),
        decoration: pw.BoxDecoration(
          color: PdfColors.white,
          borderRadius: const pw.BorderRadius.all(pw.Radius.circular(3)),
          border: pw.Border.all(color: PdfColors.grey700, width: 0.6),
        ),
        child: pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Text(
              title,
              style: pw.TextStyle(
                font: fontBold,
                fontFallback: fontFallback,
                fontSize: 7,
                color: PdfColors.grey800,
              ),
            ),
            pw.SizedBox(height: 2),
            pw.Text(
              value,
              style: pw.TextStyle(
                font: fontBold,
                fontFallback: fontFallback,
                fontSize: 10,
                color: PdfColors.black,
                fontWeight: pw.FontWeight.bold,
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Triggers PDF preview, print, or download across mobile, web, and desktop
  static Future<void> previewOrSharePdf(
    BuildContext context, {
    required List<SalesOrderModel> orders,
    required String salesmanName,
    String? firmFilter,
    DateTime? reportDate,
  }) async {
    try {
      final bytes = await generateGodownBillingPdf(
        orders: orders,
        salesmanName: salesmanName,
        firmFilter: firmFilter,
        reportDate: reportDate,
      );

      final dateTag = DateFormat('dd-MM-yyyy').format(reportDate ?? DateTime.now());
      final firmTag = (firmFilter == null || firmFilter == 'All') ? 'All_Firms' : firmFilter.replaceAll(' ', '_');
      final fileName = '${dateTag}_Orders_$firmTag.pdf';

      if (kIsWeb) {
        // Also provide instant download for web browsers
        await downloadFile(
          bytes: bytes,
          fileName: fileName,
          mimeType: 'application/pdf',
        );
      }

      await Printing.layoutPdf(
        onLayout: (PdfPageFormat format) async => bytes,
        name: fileName,
      );
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Error generating Godown Billing PDF: $e'),
            backgroundColor: Colors.red,
          ),
        );
      }
    }
  }
}
