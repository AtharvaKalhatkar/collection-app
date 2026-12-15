import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import '../models/erp_billing_models.dart';
import '../models/order_model.dart';
import '../utils/file_download/file_download.dart';
import '../utils/firm_details.dart';
import '../utils/marathi_search_helper.dart';
import '../utils/pdf_devanagari_renderer.dart';

/// Generates Tally-style Load Sheet PDFs matching Purva & Manas print formats:
/// 1. `Loading Item Sheet`: Sl No | Item Name | Total Cartoon | Total Loose | Total Quantity
///    with multi-page `Carried Over ...` / `Brought Forward ...` and final `TOTAL`.
/// 2. `Loading Billing Sheet`: Sl No | Invoice No | Party Name | Amount | Amount Received
///    with route/date header and bottom `Total :` row.
class LoadSheetPdfService {
  static final _intFmt = NumberFormat('#,##,##0', 'en_IN');
  static final _amtFmt = NumberFormat('#,##,##0.00', 'en_IN');
  static const int _rowsPerPage = 32;

  static Future<({pw.Font regular, pw.Font bold, List<pw.Font> fallback})>
      _loadFonts() async {
    final reg = pw.Font.helvetica();
    final bld = pw.Font.helveticaBold();
    try {
      final devData = await rootBundle.load('assets/fonts/NotoSansDevanagari.ttf');
      return (regular: reg, bold: bld, fallback: [pw.Font.ttf(devData)]);
    } catch (_) {
      return (regular: reg, bold: bld, fallback: const <pw.Font>[]);
    }
  }

  /// Combines item quantities across either [orders] (pre-billing) or [bills]
  /// (post-billing) into Tally `Loading Item Sheet` rows sorted alphabetically.
  static List<LoadItemRow> aggregateItemRows({
    List<SalesOrderModel> orders = const [],
    List<SalesBillModel> bills = const [],
  }) {
    final map = <String, _MutableLoadItem>{};

    void accumulate({
      required String productId,
      required String productName,
      required String? variantLabel,
      required String packing,
      required int unitsPerCase,
      required int totalUnits,
    }) {
      if (totalUnits <= 0) return;
      final formattedName = ErpBillLineItem.formatTallyStockItemName(
        productId: productId,
        productName: productName,
        variantLabel: variantLabel,
        packing: packing,
        unitsPerCase: unitsPerCase,
      );
      final safeUpc = unitsPerCase > 0 ? unitsPerCase : 1;
      final label = (safeUpc > 1 && !formattedName.toLowerCase().contains('cartoon='))
          ? '$formattedName - (1 cartoon=$safeUpc)'
          : formattedName;
      final key = '${productId.trim().toLowerCase()}::${(variantLabel ?? '').trim().toLowerCase()}::$safeUpc';
      map.update(
        key,
        (existing) => existing..totalQty += totalUnits,
        ifAbsent: () => _MutableLoadItem(
          itemName: label,
          unitsPerCase: safeUpc,
          totalQty: totalUnits,
        ),
      );
    }

    for (final ord in orders) {
      if (ord.status.trim().toLowerCase() == 'cancelled') continue;
      for (final it in ord.items) {
        accumulate(
          productId: it.productId,
          productName: it.productName,
          variantLabel: it.variantLabel,
          packing: it.packing,
          unitsPerCase: it.unitsPerCase,
          totalUnits: it.totalUnits,
        );
      }
    }

    for (final bill in bills) {
      if (bill.status.trim().toLowerCase() == 'cancelled') continue;
      for (final it in bill.items) {
        accumulate(
          productId: it.productId,
          productName: it.productName,
          variantLabel: it.variantLabel,
          packing: it.packing,
          unitsPerCase: it.unitsPerCase,
          totalUnits: it.totalUnits,
        );
      }
    }

    final rows = map.values.map((m) {
      final cartons = m.unitsPerCase > 1 ? (m.totalQty ~/ m.unitsPerCase) : 0;
      final loose = m.unitsPerCase > 1 ? (m.totalQty % m.unitsPerCase) : m.totalQty;
      return LoadItemRow(
        itemName: m.itemName,
        totalCartoon: cartons,
        totalLoose: loose,
        totalQuantity: m.totalQty,
      );
    }).toList()
      ..sort(
        (a, b) => a.itemName.toLowerCase().compareTo(b.itemName.toLowerCase()),
      );
    return rows;
  }

  /// Extracts `Loading Billing Sheet` party rows sorted alphabetically by Party Name.
  static List<LoadBillingRow> buildBillingRows({
    List<SalesOrderModel> orders = const [],
    List<SalesBillModel> bills = const [],
  }) {
    final rows = <LoadBillingRow>[];
    if (bills.isNotEmpty) {
      for (final b in bills) {
        if (b.status.trim().toLowerCase() == 'cancelled') continue;
        rows.add(
          LoadBillingRow(
            invoiceNo: b.billNumber,
            partyName: b.shopName,
            amount: b.grandTotal,
          ),
        );
      }
    } else {
      for (final o in orders) {
        if (o.status.trim().toLowerCase() == 'cancelled') continue;
        rows.add(
          LoadBillingRow(
            invoiceNo: o.orderNumber,
            partyName: o.shopName,
            amount: o.totalAmount,
          ),
        );
      }
    }
    rows.sort(
      (a, b) => a.partyName.toLowerCase().compareTo(b.partyName.toLowerCase()),
    );
    return rows;
  }

  static Future<Uint8List> generateLoadSheetPdfBytes({
    required String firmName,
    List<SalesOrderModel> orders = const [],
    List<SalesBillModel> bills = const [],
    bool includeItemSheet = true,
    bool includeBillingSheet = true,
    DateTime? periodStart,
    DateTime? periodEnd,
    String? routeLabel,
  }) async {
    final fonts = await _loadFonts();
    final firmInfo = FirmDetailsHelper.getInfo(firmName);

    final dates = <DateTime>[
      for (final b in bills) b.billDate,
      for (final o in orders) o.orderDate,
    ]..sort();
    final start = periodStart ?? (dates.isNotEmpty ? dates.first : DateTime.now());
    final end = periodEnd ?? (dates.isNotEmpty ? dates.last : start);
    final periodFmt = DateFormat('d-MMM-yy');
    final periodText =
        start.year == end.year && start.month == end.month && start.day == end.day
            ? periodFmt.format(start)
            : '${periodFmt.format(start)} to ${periodFmt.format(end)}';

    final itemRows = includeItemSheet
        ? aggregateItemRows(orders: orders, bills: bills)
        : const <LoadItemRow>[];
    final billingRows = includeBillingSheet
        ? buildBillingRows(orders: orders, bills: bills)
        : const <LoadBillingRow>[];

    // Pre-render Devanagari snippets so Marathi item/party names print sharply
    final devanagariSpecs =
        <
          ({
            String text,
            double fontSize,
            FontWeight fontWeight,
            Color color,
            double maxWidthPt,
          })
        >[];
    for (final r in itemRows) {
      devanagariSpecs.add((
        text: r.itemName,
        fontSize: 7.6,
        fontWeight: FontWeight.w400,
        color: Colors.black,
        maxWidthPt: 270.0,
      ));
    }
    for (final r in billingRows) {
      devanagariSpecs.add((
        text: r.partyName,
        fontSize: 7.6,
        fontWeight: FontWeight.w400,
        color: Colors.black,
        maxWidthPt: 230.0,
      ));
    }
    if (routeLabel != null && routeLabel.trim().isNotEmpty) {
      devanagariSpecs.add((
        text: routeLabel.trim(),
        fontSize: 7.8,
        fontWeight: FontWeight.w700,
        color: Colors.black,
        maxWidthPt: 260.0,
      ));
    }
    final shapedImages = await PdfDevanagariTextRenderer.prerenderAll(
      devanagariSpecs,
    );

    final baseStyle = pw.TextStyle(
      font: fonts.regular,
      fontFallback: fonts.fallback,
      fontSize: 7.6,
      color: PdfColors.black,
    );
    final boldStyle = pw.TextStyle(
      font: fonts.bold,
      fontFallback: fonts.fallback,
      fontSize: 7.8,
      fontWeight: pw.FontWeight.bold,
      color: PdfColors.black,
    );
    final smallStyle = pw.TextStyle(
      font: fonts.regular,
      fontFallback: fonts.fallback,
      fontSize: 7.0,
      color: PdfColors.grey800,
    );

    final doc = pw.Document(
      title: 'Load Sheet - ${firmInfo.firmName}',
      author: firmInfo.firmName,
    );

    // 1. Loading Item Sheet pages (Photos 0 & 1)
    if (includeItemSheet && itemRows.isNotEmpty) {
      final totalPages = (itemRows.length / _rowsPerPage).ceil().clamp(1, 999);
      int runningCartoon = 0;
      int runningLoose = 0;
      int runningQty = 0;

      for (int pageIdx = 0; pageIdx < totalPages; pageIdx++) {
        final startIdx = pageIdx * _rowsPerPage;
        final endIdx = (startIdx + _rowsPerPage).clamp(0, itemRows.length);
        final slice = itemRows.sublist(startIdx, endIdx);
        final isFirstPage = pageIdx == 0;
        final isLastPage = pageIdx == totalPages - 1;

        final bfCartoon = runningCartoon;
        final bfLoose = runningLoose;
        final bfQty = runningQty;

        for (final r in slice) {
          runningCartoon += r.totalCartoon;
          runningLoose += r.totalLoose;
          runningQty += r.totalQuantity;
        }

        doc.addPage(
          pw.Page(
            pageFormat: PdfPageFormat.a4,
            margin: const pw.EdgeInsets.fromLTRB(22, 20, 22, 20),
            build: (_) => pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.stretch,
              children: [
                _buildSheetHeader(
                  firmInfo: firmInfo,
                  sheetTitle: 'Loading Item Sheet',
                  periodText: periodText,
                  pageNo: pageIdx + 1,
                  routeLabel: routeLabel,
                  baseStyle: baseStyle,
                  boldStyle: boldStyle,
                  smallStyle: smallStyle,
                  shapedImages: shapedImages,
                ),
                pw.SizedBox(height: 6),
                pw.Table(
                  border: pw.TableBorder.all(
                    color: PdfColors.black,
                    width: 0.5,
                  ),
                  columnWidths: const {
                    0: pw.FixedColumnWidth(26),
                    1: pw.FlexColumnWidth(4.8),
                    2: pw.FixedColumnWidth(52),
                    3: pw.FixedColumnWidth(50),
                    4: pw.FixedColumnWidth(68),
                  },
                  children: [
                    pw.TableRow(
                      decoration: const pw.BoxDecoration(
                        color: PdfColors.grey200,
                      ),
                      children: [
                        _hdrCell('Sl No', boldStyle, pw.TextAlign.center),
                        _hdrCell('Item Name', boldStyle, pw.TextAlign.left),
                        _hdrCell(
                          'Total\nCartoon',
                          boldStyle,
                          pw.TextAlign.right,
                        ),
                        _hdrCell(
                          'Total\nLoose',
                          boldStyle,
                          pw.TextAlign.right,
                        ),
                        _hdrCell(
                          'Total\nQuantity',
                          boldStyle,
                          pw.TextAlign.right,
                        ),
                      ],
                    ),
                    if (!isFirstPage)
                      pw.TableRow(
                        children: [
                          _cell('', smallStyle, pw.TextAlign.center),
                          _cell(
                            'Brought Forward ...',
                            boldStyle,
                            pw.TextAlign.right,
                          ),
                          _cell(
                            bfCartoon > 0 ? _intFmt.format(bfCartoon) : '',
                            boldStyle,
                            pw.TextAlign.right,
                          ),
                          _cell(
                            bfLoose > 0 ? _intFmt.format(bfLoose) : '',
                            boldStyle,
                            pw.TextAlign.right,
                          ),
                          _cell(
                            '${_intFmt.format(bfQty)} PCS',
                            boldStyle,
                            pw.TextAlign.right,
                          ),
                        ],
                      ),
                    for (int i = 0; i < slice.length; i++)
                      pw.TableRow(
                        children: [
                          _cell(
                            '${startIdx + i + 1}',
                            baseStyle,
                            pw.TextAlign.center,
                          ),
                          _textOrShapedCell(
                            slice[i].itemName,
                            baseStyle,
                            shapedImages,
                            maxWidthPt: 270.0,
                          ),
                          _cell(
                            slice[i].totalCartoon > 0
                                ? _intFmt.format(slice[i].totalCartoon)
                                : '',
                            baseStyle,
                            pw.TextAlign.right,
                          ),
                          _cell(
                            slice[i].totalLoose > 0
                                ? _intFmt.format(slice[i].totalLoose)
                                : '',
                            baseStyle,
                            pw.TextAlign.right,
                          ),
                          _cell(
                            '${_intFmt.format(slice[i].totalQuantity)} PCS',
                            boldStyle,
                            pw.TextAlign.right,
                          ),
                        ],
                      ),
                    if (!isLastPage)
                      pw.TableRow(
                        children: [
                          _cell('', smallStyle, pw.TextAlign.center),
                          _cell(
                            'Carried Over ...',
                            boldStyle,
                            pw.TextAlign.right,
                          ),
                          _cell(
                            runningCartoon > 0
                                ? _intFmt.format(runningCartoon)
                                : '',
                            boldStyle,
                            pw.TextAlign.right,
                          ),
                          _cell(
                            runningLoose > 0
                                ? _intFmt.format(runningLoose)
                                : '',
                            boldStyle,
                            pw.TextAlign.right,
                          ),
                          _cell(
                            '${_intFmt.format(runningQty)} PCS',
                            boldStyle,
                            pw.TextAlign.right,
                          ),
                        ],
                      )
                    else
                      pw.TableRow(
                        decoration: const pw.BoxDecoration(
                          color: PdfColors.grey100,
                        ),
                        children: [
                          _cell('', boldStyle, pw.TextAlign.center),
                          _cell('TOTAL', boldStyle, pw.TextAlign.right),
                          _cell(
                            runningCartoon > 0
                                ? _intFmt.format(runningCartoon)
                                : '',
                            boldStyle,
                            pw.TextAlign.right,
                          ),
                          _cell(
                            runningLoose > 0
                                ? _intFmt.format(runningLoose)
                                : '',
                            boldStyle,
                            pw.TextAlign.right,
                          ),
                          _cell(
                            '${_intFmt.format(runningQty)} PCS',
                            boldStyle,
                            pw.TextAlign.right,
                          ),
                        ],
                      ),
                  ],
                ),
                if (!isLastPage)
                  pw.Padding(
                    padding: const pw.EdgeInsets.only(top: 6),
                    child: pw.Align(
                      alignment: pw.Alignment.centerRight,
                      child: pw.Text(
                        'continued ...',
                        style: smallStyle.copyWith(fontStyle: pw.FontStyle.italic),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      }
    }

    // 2. Loading Billing Sheet pages (Photos 2 & 3)
    if (includeBillingSheet && billingRows.isNotEmpty) {
      final totalPages = (billingRows.length / _rowsPerPage).ceil().clamp(1, 999);
      double totalBillingAmt = billingRows.fold(0.0, (s, r) => s + r.amount);

      for (int pageIdx = 0; pageIdx < totalPages; pageIdx++) {
        final startIdx = pageIdx * _rowsPerPage;
        final endIdx = (startIdx + _rowsPerPage).clamp(0, billingRows.length);
        final slice = billingRows.sublist(startIdx, endIdx);
        final isLastPage = pageIdx == totalPages - 1;

        doc.addPage(
          pw.Page(
            pageFormat: PdfPageFormat.a4,
            margin: const pw.EdgeInsets.fromLTRB(22, 20, 22, 20),
            build: (_) => pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.stretch,
              children: [
                _buildSheetHeader(
                  firmInfo: firmInfo,
                  sheetTitle: 'Loading Billing Sheet',
                  periodText: periodText,
                  pageNo: pageIdx + 1,
                  routeLabel: routeLabel,
                  baseStyle: baseStyle,
                  boldStyle: boldStyle,
                  smallStyle: smallStyle,
                  shapedImages: shapedImages,
                ),
                pw.SizedBox(height: 6),
                pw.Table(
                  border: pw.TableBorder.all(
                    color: PdfColors.black,
                    width: 0.5,
                  ),
                  columnWidths: const {
                    0: pw.FixedColumnWidth(26),
                    1: pw.FixedColumnWidth(84),
                    2: pw.FlexColumnWidth(4.0),
                    3: pw.FixedColumnWidth(68),
                    4: pw.FixedColumnWidth(68),
                  },
                  children: [
                    pw.TableRow(
                      decoration: const pw.BoxDecoration(
                        color: PdfColors.grey200,
                      ),
                      children: [
                        _hdrCell('Sl No', boldStyle, pw.TextAlign.center),
                        _hdrCell('Invoice No', boldStyle, pw.TextAlign.left),
                        _hdrCell('Party Name', boldStyle, pw.TextAlign.left),
                        _hdrCell('Amount', boldStyle, pw.TextAlign.right),
                        _hdrCell(
                          'Amount\nReceived',
                          boldStyle,
                          pw.TextAlign.center,
                        ),
                      ],
                    ),
                    for (int i = 0; i < slice.length; i++)
                      pw.TableRow(
                        children: [
                          _cell(
                            '${startIdx + i + 1}',
                            baseStyle,
                            pw.TextAlign.center,
                          ),
                          _cell(
                            slice[i].invoiceNo,
                            baseStyle,
                            pw.TextAlign.left,
                          ),
                          _textOrShapedCell(
                            MarathiSearchHelper.hasDevanagari(slice[i].partyName)
                                ? slice[i].partyName
                                : slice[i].partyName.toUpperCase(),
                            baseStyle,
                            shapedImages,
                            maxWidthPt: 230.0,
                          ),
                          _cell(
                            _amtFmt.format(slice[i].amount),
                            boldStyle,
                            pw.TextAlign.right,
                          ),
                          _cell('', baseStyle, pw.TextAlign.center),
                        ],
                      ),
                    if (isLastPage)
                      pw.TableRow(
                        decoration: const pw.BoxDecoration(
                          color: PdfColors.grey100,
                        ),
                        children: [
                          _cell('', boldStyle, pw.TextAlign.center),
                          _cell('', boldStyle, pw.TextAlign.left),
                          _cell('Total  :', boldStyle, pw.TextAlign.right),
                          _cell(
                            _amtFmt.format(totalBillingAmt),
                            boldStyle.copyWith(fontSize: 8.6),
                            pw.TextAlign.right,
                          ),
                          _cell('', boldStyle, pw.TextAlign.center),
                        ],
                      ),
                  ],
                ),
              ],
            ),
          ),
        );
      }
    }

    return doc.save();
  }

  static pw.Widget _buildSheetHeader({
    required FirmBankInfo firmInfo,
    required String sheetTitle,
    required String periodText,
    required int pageNo,
    String? routeLabel,
    required pw.TextStyle baseStyle,
    required pw.TextStyle boldStyle,
    required pw.TextStyle smallStyle,
    required Map<String, ShapedPdfTextImage> shapedImages,
  }) {
    final addrSingleLine = firmInfo.address.replaceAll('\n', ', ').trim();
    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.stretch,
      children: [
        pw.Center(
          child: pw.Text(
            firmInfo.displayInvoiceTitle,
            style: boldStyle.copyWith(fontSize: 9.8),
            textAlign: pw.TextAlign.center,
          ),
        ),
        if (addrSingleLine.isNotEmpty)
          pw.Center(
            child: pw.Text(
              addrSingleLine,
              style: smallStyle,
              textAlign: pw.TextAlign.center,
            ),
          ),
        if (firmInfo.fssaiNumbers.isNotEmpty)
          pw.Center(
            child: pw.Text(
              firmInfo.fssaiNumbers.map((f) => 'FSSAI NO : $f').join('  |  '),
              style: smallStyle,
              textAlign: pw.TextAlign.center,
            ),
          ),
        if (firmInfo.email.isNotEmpty)
          pw.Center(
            child: pw.Text(
              'E-Mail : ${firmInfo.email}',
              style: smallStyle,
              textAlign: pw.TextAlign.center,
            ),
          ),
        pw.SizedBox(height: 4),
        pw.Stack(
          alignment: pw.Alignment.center,
          children: [
            pw.Center(
              child: pw.Column(
                children: [
                  pw.Text(
                    sheetTitle,
                    style: boldStyle.copyWith(fontSize: 9.2),
                  ),
                  pw.Text(periodText, style: baseStyle),
                  if (routeLabel != null && routeLabel.trim().isNotEmpty)
                    pw.Padding(
                      padding: const pw.EdgeInsets.only(top: 1),
                      child: PdfDevanagariTextRenderer.buildPdfText(
                        routeLabel.trim(),
                        style: boldStyle,
                        shapedImages: shapedImages,
                        maxWidthPt: 260.0,
                      ),
                    ),
                ],
              ),
            ),
            pw.Positioned(
              right: 0,
              bottom: 0,
              child: pw.Text('Page $pageNo', style: smallStyle),
            ),
          ],
        ),
      ],
    );
  }

  static pw.Widget _hdrCell(
    String text,
    pw.TextStyle style,
    pw.TextAlign align,
  ) =>
      pw.Padding(
        padding: const pw.EdgeInsets.symmetric(horizontal: 4, vertical: 3),
        child: pw.Text(text, style: style, textAlign: align),
      );

  static pw.Widget _cell(
    String text,
    pw.TextStyle style,
    pw.TextAlign align,
  ) =>
      pw.Padding(
        padding: const pw.EdgeInsets.symmetric(horizontal: 4, vertical: 2.5),
        child: pw.Text(text, style: style, textAlign: align),
      );

  static pw.Widget _textOrShapedCell(
    String text,
    pw.TextStyle style,
    Map<String, ShapedPdfTextImage> shapedImages, {
    double maxWidthPt = 195.0,
  }) =>
      pw.Padding(
        padding: const pw.EdgeInsets.symmetric(horizontal: 4, vertical: 2.5),
        child: PdfDevanagariTextRenderer.buildPdfText(
          text,
          style: style,
          shapedImages: shapedImages,
          maxWidthPt: maxWidthPt,
        ),
      );

  static Future<void> previewOrPrintLoadSheet(
    BuildContext context, {
    required String firmName,
    List<SalesOrderModel> orders = const [],
    List<SalesBillModel> bills = const [],
    bool includeItemSheet = true,
    bool includeBillingSheet = true,
    String? routeLabel,
  }) async {
    try {
      final bytes = await generateLoadSheetPdfBytes(
        firmName: firmName,
        orders: orders,
        bills: bills,
        includeItemSheet: includeItemSheet,
        includeBillingSheet: includeBillingSheet,
        routeLabel: routeLabel,
      );
      final dateTag = DateFormat('dd-MM-yyyy').format(DateTime.now());
      final firmTag = firmName.replaceAll(' ', '_');
      final fileName = '${dateTag}_Load_Sheet_$firmTag.pdf';

      if (kIsWeb) {
        await downloadFile(
          bytes: bytes,
          fileName: fileName,
          mimeType: 'application/pdf',
        );
      }

      final isHeadlessWidgetTest = WidgetsBinding.instance.runtimeType
          .toString()
          .contains('AutomatedTestWidgetsFlutterBinding');
      if (isHeadlessWidgetTest) {
        return;
      }

      await Printing.layoutPdf(
        onLayout: (PdfPageFormat format) async => bytes,
        name: fileName,
      );
    } catch (e) {
      debugPrint('LoadSheetPdfService preview/print notice: $e');
    }
  }
}

class LoadItemRow {
  final String itemName;
  final int totalCartoon;
  final int totalLoose;
  final int totalQuantity;

  const LoadItemRow({
    required this.itemName,
    required this.totalCartoon,
    required this.totalLoose,
    required this.totalQuantity,
  });
}

class LoadBillingRow {
  final String invoiceNo;
  final String partyName;
  final double amount;

  const LoadBillingRow({
    required this.invoiceNo,
    required this.partyName,
    required this.amount,
  });
}

class _MutableLoadItem {
  final String itemName;
  final int unitsPerCase;
  int totalQty;

  _MutableLoadItem({
    required this.itemName,
    required this.unitsPerCase,
    required this.totalQty,
  });
}
