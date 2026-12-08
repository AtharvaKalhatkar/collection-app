import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import '../models/erp_billing_models.dart';
import '../models/pending_bill_model.dart';
import '../models/shop_model.dart';
import '../utils/currency_formatter.dart';
import '../utils/file_download/file_download.dart';
import '../utils/firm_details.dart';
import '../utils/marathi_search_helper.dart';

class SalesInvoicePdfService {
  static String _toEnglish(String raw) {
    final converted = MarathiSearchHelper.toEnglishDisplay(raw).trim();
    return converted;
  }

  static Future<
      ({
        pw.Font regular,
        pw.Font bold,
        List<pw.Font> fallback,
        bool isUnicode,
      })> _loadFontsSafe() async {
    final reg = pw.Font.helvetica();
    final bld = pw.Font.helveticaBold();
    try {
      final notoReg = await PdfGoogleFonts.notoSansRegular();
      final notoBld = await PdfGoogleFonts.notoSansBold();
      return (
        regular: reg,
        bold: bld,
        fallback: [notoReg, notoBld],
        isUnicode: true,
      );
    } catch (_) {
      return (
        regular: reg,
        bold: bld,
        fallback: const <pw.Font>[],
        isUnicode: false,
      );
    }
  }

  static final _inAmountFmt = NumberFormat('#,##,##0.00', 'en_IN');

  static double _round2(double val) => (val * 100.0).round() / 100.0;

  static Future<Uint8List> generateSalesInvoicePdfBytes(
    SalesBillModel bill, {
    bool twoUpLandscape = true,
  }) async {
    return generateCombinedSalesInvoicesPdfBytes(
      [bill],
      twoUpLandscape: twoUpLandscape,
    );
  }

  static Future<Uint8List> generateCombinedSalesInvoicesPdfBytes(
    List<SalesBillModel> bills, {
    bool twoUpLandscape = true,
  }) async {
    final fonts = await _loadFontsSafe();
    final pdf = pw.Document();
    for (final bill in bills) {
      _appendSalesBillPages(
        pdf,
        bill,
        fonts: fonts,
        twoUpLandscape: twoUpLandscape,
      );
    }
    return pdf.save();
  }

  static void _appendSalesBillPages(
    pw.Document pdf,
    SalesBillModel bill, {
    required ({
      pw.Font regular,
      pw.Font bold,
      List<pw.Font> fallback,
      bool isUnicode,
    }) fonts,
    required bool twoUpLandscape,
  }) {
    final baseStyle = pw.TextStyle(
      font: fonts.regular,
      fontFallback: fonts.fallback,
      fontSize: 5.5,
    );
    final boldStyle = pw.TextStyle(
      font: fonts.bold,
      fontFallback: fonts.fallback,
      fontSize: 5.5,
      fontWeight: pw.FontWeight.bold,
    );
    final smallStyle = pw.TextStyle(
      font: fonts.regular,
      fontFallback: fonts.fallback,
      fontSize: 5.0,
    );
    final smallBold = pw.TextStyle(
      font: fonts.bold,
      fontFallback: fonts.fallback,
      fontSize: 5.0,
      fontWeight: pw.FontWeight.bold,
    );

    final firmInfo = FirmDetailsHelper.getInfo(bill.firm);
    final rupee = fonts.isUnicode ? '₹ ' : 'Rs. ';

    const int chunkSize = 14;
    final items = bill.items;
    final List<({List<ErpBillLineItem> slice, int startIdx, bool isLast})> pages =
        [];
    if (items.isEmpty) {
      pages.add((slice: const [], startIdx: 0, isLast: true));
    } else {
      for (int offset = 0; offset < items.length; offset += chunkSize) {
        final end = (offset + chunkSize) > items.length
            ? items.length
            : (offset + chunkSize);
        pages.add((
          slice: items.sublist(offset, end),
          startIdx: offset,
          isLast: end >= items.length,
        ));
      }
    }

    for (final pageChunk in pages) {
      if (twoUpLandscape) {
        pdf.addPage(
          pw.Page(
            pageFormat: PdfPageFormat.a4.landscape,
            margin: const pw.EdgeInsets.symmetric(horizontal: 12, vertical: 12),
            build: (_) => pw.Row(
              crossAxisAlignment: pw.CrossAxisAlignment.stretch,
              children: [
                pw.Expanded(
                  child: _buildTallyInvoiceCopy(
                    bill: bill,
                    firmInfo: firmInfo,
                    copyTag: 'CUSTOMER COPY',
                    itemsSlice: pageChunk.slice,
                    startIndex: pageChunk.startIdx,
                    showTotals: pageChunk.isLast,
                    baseStyle: baseStyle,
                    boldStyle: boldStyle,
                    smallStyle: smallStyle,
                    smallBold: smallBold,
                    rupeePrefix: rupee,
                  ),
                ),
                _buildCenterCutLine(smallStyle),
                pw.Expanded(
                  child: _buildTallyInvoiceCopy(
                    bill: bill,
                    firmInfo: firmInfo,
                    copyTag: 'OFFICE COPY',
                    itemsSlice: pageChunk.slice,
                    startIndex: pageChunk.startIdx,
                    showTotals: pageChunk.isLast,
                    baseStyle: baseStyle,
                    boldStyle: boldStyle,
                    smallStyle: smallStyle,
                    smallBold: smallBold,
                    rupeePrefix: rupee,
                  ),
                ),
              ],
            ),
          ),
        );
      } else {
        pdf.addPage(
          pw.Page(
            pageFormat: PdfPageFormat.a4,
            margin: const pw.EdgeInsets.all(20),
            build: (_) => _buildTallyInvoiceCopy(
              bill: bill,
              firmInfo: firmInfo,
              copyTag: 'TAX INVOICE',
              itemsSlice: pageChunk.slice,
              startIndex: pageChunk.startIdx,
              showTotals: pageChunk.isLast,
              baseStyle: pw.TextStyle(
                font: fonts.regular,
                fontFallback: fonts.fallback,
                fontSize: 8.2,
              ),
              boldStyle: pw.TextStyle(
                font: fonts.bold,
                fontFallback: fonts.fallback,
                fontSize: 8.2,
                fontWeight: pw.FontWeight.bold,
              ),
              smallStyle: pw.TextStyle(
                font: fonts.regular,
                fontFallback: fonts.fallback,
                fontSize: 7.4,
              ),
              smallBold: pw.TextStyle(
                font: fonts.bold,
                fontFallback: fonts.fallback,
                fontSize: 7.4,
                fontWeight: pw.FontWeight.bold,
              ),
              rupeePrefix: rupee,
            ),
          ),
        );
      }
    }
  }

  static pw.Widget _buildCenterCutLine(pw.TextStyle smallStyle) {
    return pw.Container(
      width: 14,
      margin: const pw.EdgeInsets.symmetric(horizontal: 2),
      child: pw.Column(
        children: [
          pw.Text('CUT', style: smallStyle.copyWith(fontSize: 4.5, color: PdfColors.grey600)),
          pw.SizedBox(height: 2),
          pw.Expanded(
            child: pw.Column(
              mainAxisAlignment: pw.MainAxisAlignment.spaceEvenly,
              children: List.generate(
                36,
                (_) => pw.Container(width: 0.6, height: 6, color: PdfColors.grey500),
              ),
            ),
          ),
        ],
      ),
    );
  }

  static pw.Widget _buildTallyInvoiceCopy({
    required SalesBillModel bill,
    required FirmBankInfo firmInfo,
    required String copyTag,
    required List<ErpBillLineItem> itemsSlice,
    required int startIndex,
    required bool showTotals,
    required pw.TextStyle baseStyle,
    required pw.TextStyle boldStyle,
    required pw.TextStyle smallStyle,
    required pw.TextStyle smallBold,
    required String rupeePrefix,
  }) {
    final dateStr = DateFormat('dd-MMM-yy').format(bill.billDate);
    final taxableSub = _round2(bill.subtotal);
    // Symmetric intra-state CGST + SGST calculation with odd-paise split
    final double roundedGst = _round2(bill.totalGst);
    final double cgstAmt = roundedGst > 0 ? _round2(roundedGst / 2.0) : 0.0;
    final double sgstAmt = roundedGst > 0 ? _round2(roundedGst - cgstAmt) : 0.0;
    final double exactAfterTax = taxableSub + cgstAmt + sgstAmt;
    final double grand = bill.grandTotal;
    final double roundOff = _round2(grand - exactAfterTax);
    final String roundOffText = roundOff < 0
        ? '(-)${roundOff.abs().toStringAsFixed(2)}'
        : roundOff.toStringAsFixed(2);
    final String primaryUnit = bill.items.isNotEmpty
        ? bill.items.first.unit.toUpperCase()
        : 'PCS';
    final String words = CurrencyFormatter.toIndianWords(grand);

    // Always render outlet name, address, route & staff in English on printed Tax Invoices
    final String buyerNameEn = _toEnglish(bill.shopName).toUpperCase();
    final String buyerAddrEn = _toEnglish(bill.shopAddress).toUpperCase();
    final String routeEn = _toEnglish(bill.routeName);
    final String salesmanEn = _toEnglish(bill.salesmanName);

    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.stretch,
      children: [
        // Top Header: Tax Invoice + Copy Badge
        pw.Stack(
          alignment: pw.Alignment.center,
          children: [
            pw.Center(
              child: pw.Text(
                'Tax Invoice',
                style: boldStyle.copyWith(fontSize: boldStyle.fontSize! + 1.8),
              ),
            ),
            pw.Align(
              alignment: pw.Alignment.centerRight,
              child: pw.Container(
                padding: const pw.EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                decoration: pw.BoxDecoration(
                  border: pw.Border.all(color: PdfColors.grey700, width: 0.5),
                ),
                child: pw.Text(
                  copyTag,
                  style: smallBold.copyWith(fontSize: smallBold.fontSize! - 0.5),
                ),
              ),
            ),
          ],
        ),
        pw.SizedBox(height: 2),

        // Outer Tally Border Frame
        pw.Expanded(
          child: pw.Container(
            decoration: pw.BoxDecoration(
              border: pw.Border.all(color: PdfColors.black, width: 0.7),
            ),
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.stretch,
              children: [
                // 1. Upper Info Block: Seller + Buyer (Left) | Voucher Grid (Right)
                pw.Table(
                  columnWidths: const {
                    0: pw.FlexColumnWidth(52),
                    1: pw.FlexColumnWidth(48),
                  },
                  border: const pw.TableBorder(
                    verticalInside: pw.BorderSide(color: PdfColors.black, width: 0.6),
                  ),
                  children: [
                    pw.TableRow(
                      children: [
                        // Left 52%: Seller + Buyer (Bill To)
                        pw.Column(
                          crossAxisAlignment: pw.CrossAxisAlignment.stretch,
                          children: [
                            // Seller Cell
                            pw.Container(
                              padding: const pw.EdgeInsets.fromLTRB(4, 3, 4, 3),
                              decoration: const pw.BoxDecoration(
                                border: pw.Border(
                                  bottom: pw.BorderSide(color: PdfColors.black, width: 0.6),
                                ),
                              ),
                              child: pw.Column(
                                crossAxisAlignment: pw.CrossAxisAlignment.start,
                                children: [
                                  pw.Text(firmInfo.displayInvoiceTitle, style: boldStyle),
                                  if (firmInfo.address.isNotEmpty)
                                    pw.Text(firmInfo.address, style: smallStyle),
                                  for (final fssai in firmInfo.fssaiNumbers)
                                    pw.Text('FSSAI NO. $fssai', style: smallStyle),
                                  if (firmInfo.gstin.isNotEmpty)
                                    pw.Text('GSTIN/UIN: ${firmInfo.gstin}', style: smallStyle),
                                  pw.Text(
                                    'State Name : ${firmInfo.stateName}, Code : ${firmInfo.stateCode}',
                                    style: smallStyle,
                                  ),
                                  if (firmInfo.email.isNotEmpty)
                                    pw.Text('E-Mail : ${firmInfo.email}', style: smallStyle)
                                  else
                                    pw.Text('Mob : ${firmInfo.mobileNumber}', style: smallStyle),
                                ],
                              ),
                            ),
                            // Buyer Cell
                            pw.Container(
                              padding: const pw.EdgeInsets.fromLTRB(4, 3, 4, 4),
                              child: pw.Column(
                                crossAxisAlignment: pw.CrossAxisAlignment.start,
                                children: [
                                  pw.Text('Buyer (Bill to)', style: smallStyle),
                                  pw.Text(buyerNameEn, style: boldStyle),
                                  if (buyerAddrEn.isNotEmpty)
                                    pw.Text(buyerAddrEn, style: smallStyle),
                                  if (bill.shopMobile.trim().isNotEmpty)
                                    pw.Text('Mob: ${bill.shopMobile.trim()}', style: smallStyle),
                                  pw.Text(
                                    'State Name : Maharashtra, Code : 27',
                                    style: smallStyle,
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        // Right 48%: Tally 2x6 Invoice Metadata Grid
                        pw.Column(
                          crossAxisAlignment: pw.CrossAxisAlignment.stretch,
                          children: [
                            _metaPair('Invoice No.', bill.billNumber, 'Dated', dateStr, smallStyle, boldStyle),
                            _metaPair('Delivery Note', '', 'Mode/Terms of Payment', 'Credit / Cash', smallStyle, baseStyle),
                            _metaPair('Reference No. & Date.', bill.orderNumber ?? '', 'Other References', routeEn, smallStyle, baseStyle),
                            _metaPair("Buyer's Order No.", bill.orderNumber ?? '', 'Dated', bill.orderNumber != null ? dateStr : '', smallStyle, baseStyle),
                            _metaPair('Dispatch Doc No.', '', 'Delivery Note Date', dateStr, smallStyle, baseStyle),
                            _metaPair('Dispatched through', salesmanEn, 'Destination', routeEn, smallStyle, baseStyle),
                            pw.Padding(
                              padding: const pw.EdgeInsets.fromLTRB(4, 2, 4, 3),
                              child: pw.Column(
                                crossAxisAlignment: pw.CrossAxisAlignment.start,
                                children: [
                                  pw.Text('Terms of Delivery', style: smallStyle),
                                  if (bill.notes != null && bill.notes!.trim().isNotEmpty)
                                    pw.Text(_toEnglish(bill.notes!.trim()), style: baseStyle),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ],
                ),

                // 2. Tally 9-Column Items Grid with continuous full-height column dividers
                pw.Expanded(
                  child: pw.Container(
                    decoration: const pw.BoxDecoration(
                      border: pw.Border(
                        top: pw.BorderSide(color: PdfColors.black, width: 0.6),
                      ),
                    ),
                    child: pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.stretch,
                      children: [
                        _buildItemsHeaderRow(smallStyle),
                        pw.Expanded(
                          child: pw.Stack(
                            children: [
                              pw.Positioned.fill(
                                child: _buildVerticalGridLines(),
                              ),
                              pw.Column(
                                crossAxisAlignment: pw.CrossAxisAlignment.stretch,
                                children: [
                                  for (int i = 0; i < itemsSlice.length; i++)
                                    _buildItemRow(
                                      slNo: startIndex + i + 1,
                                      item: itemsSlice[i],
                                      smallStyle: smallStyle,
                                      boldStyle: boldStyle,
                                    ),
                                  pw.Spacer(),
                                  if (showTotals && roundOff.abs() > 0.001) ...[
                                    _buildRoundOffBottomRow(
                                      leftLabel: roundOff < 0 ? 'Less :' : 'Add :',
                                      val: roundOffText,
                                      smallStyle: smallStyle,
                                      style: boldStyle,
                                    ),
                                    pw.SizedBox(height: 2),
                                  ],
                                ],
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),

                // 3. Column-Aligned Totals Row (Qty | Taxable | CGST | SGST | Grand Total)
                _buildTotalFooterRow(
                  totalUnits: bill.totalUnits,
                  unitLabel: primaryUnit,
                  taxableText: showTotals ? _inAmountFmt.format(taxableSub) : '',
                  cgstText: showTotals ? _inAmountFmt.format(cgstAmt) : '',
                  sgstText: showTotals ? _inAmountFmt.format(sgstAmt) : '',
                  grandText: showTotals
                      ? '$rupeePrefix${_inAmountFmt.format(grand)}'
                      : 'Contd...',
                  smallStyle: smallStyle,
                  boldStyle: boldStyle,
                ),

                // 4. Amount in Words + Declaration + Authorised Signatory
                pw.Padding(
                  padding: const pw.EdgeInsets.fromLTRB(4, 2, 4, 2),
                  child: pw.Row(
                    mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                    children: [
                      pw.Text('Amount Chargeable (in words)', style: smallStyle),
                      pw.Text(
                        'E. & O.E',
                        style: pw.TextStyle(
                          font: smallStyle.font,
                          fontFallback: smallStyle.fontFallback,
                          fontSize: smallStyle.fontSize,
                          fontStyle: pw.FontStyle.italic,
                        ),
                      ),
                    ],
                  ),
                ),
                pw.Padding(
                  padding: const pw.EdgeInsets.fromLTRB(4, 0, 4, 3),
                  child: pw.Text(
                    showTotals ? words : 'Continued on next page',
                    style: boldStyle,
                  ),
                ),
                pw.Table(
                  columnWidths: const {
                    0: pw.FlexColumnWidth(52),
                    1: pw.FlexColumnWidth(48),
                  },
                  children: [
                    pw.TableRow(
                      verticalAlignment: pw.TableCellVerticalAlignment.bottom,
                      children: [
                        pw.Padding(
                          padding: const pw.EdgeInsets.fromLTRB(4, 2, 4, 3),
                          child: pw.Column(
                            crossAxisAlignment: pw.CrossAxisAlignment.start,
                            mainAxisSize: pw.MainAxisSize.min,
                            children: [
                              pw.Text(
                                'Declaration',
                                style: smallStyle.copyWith(
                                  decoration: pw.TextDecoration.underline,
                                ),
                              ),
                              pw.Text(
                                'We declare that this invoice shows the actual price of the goods described and that all particulars are true and correct.',
                                style: smallStyle,
                              ),
                            ],
                          ),
                        ),
                        pw.Container(
                          padding: const pw.EdgeInsets.fromLTRB(4, 3, 4, 3),
                          decoration: const pw.BoxDecoration(
                            border: pw.Border(
                              top: pw.BorderSide(color: PdfColors.black, width: 0.6),
                              left: pw.BorderSide(color: PdfColors.black, width: 0.6),
                            ),
                          ),
                          child: pw.Column(
                            crossAxisAlignment: pw.CrossAxisAlignment.end,
                            mainAxisSize: pw.MainAxisSize.min,
                            children: [
                              pw.Text('for ${firmInfo.displayInvoiceTitle}', style: smallBold),
                              pw.SizedBox(height: 14),
                              pw.Text('Authorised Signatory', style: smallStyle),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        pw.SizedBox(height: 2),
        pw.Center(
          child: pw.Text('This is a Computer Generated Invoice', style: smallStyle),
        ),
      ],
    );
  }

  static pw.Widget _metaPair(
    String l1,
    String v1,
    String l2,
    String v2,
    pw.TextStyle labelStyle,
    pw.TextStyle valStyle,
  ) {
    return pw.Container(
      decoration: const pw.BoxDecoration(
        border: pw.Border(bottom: pw.BorderSide(color: PdfColors.black, width: 0.5)),
      ),
      child: pw.Row(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Expanded(
            child: pw.Container(
              padding: const pw.EdgeInsets.fromLTRB(3, 1.5, 3, 2),
              decoration: const pw.BoxDecoration(
                border: pw.Border(right: pw.BorderSide(color: PdfColors.black, width: 0.5)),
              ),
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Text(l1, style: labelStyle),
                  pw.Text(v1.isEmpty ? ' ' : v1, style: valStyle, maxLines: 1),
                ],
              ),
            ),
          ),
          pw.Expanded(
            child: pw.Padding(
              padding: const pw.EdgeInsets.fromLTRB(3, 1.5, 3, 2),
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Text(l2, style: labelStyle),
                  pw.Text(v2.isEmpty ? ' ' : v2, style: valStyle, maxLines: 1),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  // Exact flex weights for 11 GST itemized columns (sum = 100):
  // Sl(3) | Desc(27) | HSN(7) | GST%(5) | Qty(8) | Rate(7) | Disc(5) | Taxable(10) | CGST(8) | SGST(8) | Total(12)
  static const _colFlex = [3, 27, 7, 5, 8, 7, 5, 10, 8, 8, 12];

  static String _formatDiscPercent(double pct) {
    if (pct <= 0) return '';
    final rounded2 = (pct * 100).round() / 100.0;
    if ((rounded2 - rounded2.roundToDouble()).abs() < 0.005) {
      return '${rounded2.round()}%';
    }
    if ((rounded2 * 10 - (rounded2 * 10).roundToDouble()).abs() < 0.01) {
      return '${rounded2.toStringAsFixed(1)}%';
    }
    return '${rounded2.toStringAsFixed(2)}%';
  }

  static pw.Widget _qtyCellWithCases({
    required String qtyText,
    required String? cvText,
    required int flex,
    required pw.TextStyle boldStyle,
    required pw.TextStyle smallStyle,
  }) {
    return pw.Expanded(
      flex: flex,
      child: pw.Container(
        padding: const pw.EdgeInsets.symmetric(horizontal: 1.5, vertical: 1.5),
        child: cvText == null
            ? pw.Text(
                qtyText,
                textAlign: pw.TextAlign.right,
                style: boldStyle,
                maxLines: 1,
              )
            : pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.end,
                mainAxisSize: pw.MainAxisSize.min,
                children: [
                  pw.Text(
                    qtyText,
                    textAlign: pw.TextAlign.right,
                    style: boldStyle,
                    maxLines: 1,
                  ),
                  pw.Text(
                    cvText,
                    textAlign: pw.TextAlign.right,
                    style: smallStyle.copyWith(fontSize: 6.5),
                    maxLines: 1,
                  ),
                ],
              ),
      ),
    );
  }

  static pw.Widget _gridCell(
    String text, {
    required int flex,
    required pw.TextStyle style,
    pw.TextAlign align = pw.TextAlign.left,
    bool rightBorder = true,
    bool topBorder = false,
    int? maxLines,
    pw.EdgeInsets padding = const pw.EdgeInsets.symmetric(horizontal: 1.5, vertical: 1.5),
  }) {
    return pw.Expanded(
      flex: flex,
      child: pw.Container(
        padding: padding,
        decoration: pw.BoxDecoration(
          border: pw.Border(
            right: rightBorder
                ? const pw.BorderSide(color: PdfColors.black, width: 0.5)
                : pw.BorderSide.none,
            top: topBorder
                ? const pw.BorderSide(color: PdfColors.black, width: 0.5)
                : pw.BorderSide.none,
          ),
        ),
        child: pw.Text(
          text,
          textAlign: align,
          style: style,
          maxLines: maxLines,
        ),
      ),
    );
  }

  /// Continuous full-height vertical column borders spanning the entire items box.
  static pw.Widget _buildVerticalGridLines() {
    return pw.Row(
      crossAxisAlignment: pw.CrossAxisAlignment.stretch,
      children: [
        for (int i = 0; i < _colFlex.length; i++)
          pw.Expanded(
            flex: _colFlex[i],
            child: pw.Container(
              decoration: i < _colFlex.length - 1
                  ? const pw.BoxDecoration(
                      border: pw.Border(
                        right: pw.BorderSide(color: PdfColors.black, width: 0.5),
                      ),
                    )
                  : null,
            ),
          ),
      ],
    );
  }

  static pw.Widget _buildItemsHeaderRow(pw.TextStyle headerStyle) {
    return pw.Container(
      decoration: const pw.BoxDecoration(
        border: pw.Border(bottom: pw.BorderSide(color: PdfColors.black, width: 0.6)),
      ),
      child: pw.Row(
        crossAxisAlignment: pw.CrossAxisAlignment.center,
        children: [
          _gridCell('Sl', flex: _colFlex[0], style: headerStyle, align: pw.TextAlign.center),
          _gridCell('Description of Goods', flex: _colFlex[1], style: headerStyle, align: pw.TextAlign.center),
          _gridCell('HSN', flex: _colFlex[2], style: headerStyle, align: pw.TextAlign.center),
          _gridCell('GST%', flex: _colFlex[3], style: headerStyle, align: pw.TextAlign.center),
          _gridCell('Qty', flex: _colFlex[4], style: headerStyle, align: pw.TextAlign.center),
          _gridCell('Rate', flex: _colFlex[5], style: headerStyle, align: pw.TextAlign.center),
          _gridCell('Disc%', flex: _colFlex[6], style: headerStyle, align: pw.TextAlign.center),
          _gridCell('Taxable', flex: _colFlex[7], style: headerStyle, align: pw.TextAlign.center),
          _gridCell('CGST', flex: _colFlex[8], style: headerStyle, align: pw.TextAlign.center),
          _gridCell('SGST', flex: _colFlex[9], style: headerStyle, align: pw.TextAlign.center),
          _gridCell('Total Amt', flex: _colFlex[10], style: headerStyle, align: pw.TextAlign.center, rightBorder: false),
        ],
      ),
    );
  }

  static pw.Widget _buildItemRow({
    required int slNo,
    required ErpBillLineItem item,
    required pw.TextStyle smallStyle,
    required pw.TextStyle boldStyle,
  }) {
    final unit = item.unit.toUpperCase();
    final upc = item.safeUnitsPerCase;
    final cvCount = upc > 0 ? item.totalUnits ~/ upc : item.cases;
    final remUnits = upc > 0 ? item.totalUnits % upc : item.units;
    final String? cvSubLabel = cvCount > 0
        ? (remUnits > 0 ? '($cvCount cv + $remUnits)' : '($cvCount cv)')
        : null;
    final gstText = item.gstPercent % 1 == 0
        ? '${item.gstPercent.toInt()}%'
        : '${item.gstPercent.toStringAsFixed(1)}%';
    final rowGstRounded = _round2(item.gstAmount);
    final rowCgst = rowGstRounded > 0 ? _round2(rowGstRounded / 2.0) : 0.0;
    final rowSgst = rowGstRounded > 0 ? _round2(rowGstRounded - rowCgst) : 0.0;
    final rowTotal = _round2(item.taxableAmount + rowCgst + rowSgst);
    return pw.Row(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        _gridCell('$slNo', flex: _colFlex[0], style: smallStyle, align: pw.TextAlign.center, rightBorder: false, maxLines: 1),
        _gridCell(_toEnglish(item.tallyBillDisplayNameWithBatch), flex: _colFlex[1], style: boldStyle, rightBorder: false),
        _gridCell(item.hsnCode, flex: _colFlex[2], style: smallStyle, align: pw.TextAlign.center, rightBorder: false, maxLines: 1),
        _gridCell(gstText, flex: _colFlex[3], style: smallStyle, align: pw.TextAlign.center, rightBorder: false, maxLines: 1),
        _qtyCellWithCases(
          qtyText: '${item.totalUnits} $unit',
          cvText: cvSubLabel,
          flex: _colFlex[4],
          boldStyle: boldStyle,
          smallStyle: smallStyle,
        ),
        _gridCell(item.rate.toStringAsFixed(2), flex: _colFlex[5], style: smallStyle, align: pw.TextAlign.right, rightBorder: false, maxLines: 1),
        _gridCell(
          item.discountPercent > 0 ? _formatDiscPercent(item.discountPercent) : '',
          flex: _colFlex[6],
          style: smallStyle,
          align: pw.TextAlign.right,
          rightBorder: false,
          maxLines: 1,
        ),
        _gridCell(
          _inAmountFmt.format(item.taxableAmount),
          flex: _colFlex[7],
          style: smallStyle,
          align: pw.TextAlign.right,
          rightBorder: false,
          maxLines: 1,
        ),
        _gridCell(
          _inAmountFmt.format(rowCgst),
          flex: _colFlex[8],
          style: smallStyle,
          align: pw.TextAlign.right,
          rightBorder: false,
          maxLines: 1,
        ),
        _gridCell(
          _inAmountFmt.format(rowSgst),
          flex: _colFlex[9],
          style: smallStyle,
          align: pw.TextAlign.right,
          rightBorder: false,
          maxLines: 1,
        ),
        _gridCell(
          _inAmountFmt.format(rowTotal),
          flex: _colFlex[10],
          style: boldStyle,
          align: pw.TextAlign.right,
          rightBorder: false,
          maxLines: 1,
        ),
      ],
    );
  }

  /// Places Round Off only in the bottom summary strip before column Totals.
  static pw.Widget _buildRoundOffBottomRow({
    required String leftLabel,
    required String val,
    required pw.TextStyle smallStyle,
    required pw.TextStyle style,
  }) {
    const tightPad = pw.EdgeInsets.symmetric(horizontal: 1.5, vertical: 1);
    return pw.Row(
      crossAxisAlignment: pw.CrossAxisAlignment.center,
      children: [
        _gridCell('', flex: _colFlex[0], style: smallStyle, rightBorder: false, padding: tightPad),
        pw.Expanded(
          flex: _colFlex[1],
          child: pw.Padding(
            padding: const pw.EdgeInsets.symmetric(horizontal: 2, vertical: 1),
            child: pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Text(leftLabel, style: smallStyle),
                pw.Text(
                  'ROUNDING OFF',
                  style: style.copyWith(fontStyle: pw.FontStyle.italic),
                ),
              ],
            ),
          ),
        ),
        for (int i = 2; i < 10; i++)
          _gridCell('', flex: _colFlex[i], style: smallStyle, rightBorder: false, padding: tightPad),
        _gridCell(
          val,
          flex: _colFlex[10],
          style: style,
          align: pw.TextAlign.right,
          rightBorder: false,
          topBorder: true,
          maxLines: 1,
          padding: tightPad,
        ),
      ],
    );
  }

  static pw.Widget _buildTotalFooterRow({
    required int totalUnits,
    required String unitLabel,
    required String taxableText,
    required String cgstText,
    required String sgstText,
    required String grandText,
    required pw.TextStyle smallStyle,
    required pw.TextStyle boldStyle,
  }) {
    return pw.Container(
      decoration: const pw.BoxDecoration(
        border: pw.Border(
          top: pw.BorderSide(color: PdfColors.black, width: 0.6),
          bottom: pw.BorderSide(color: PdfColors.black, width: 0.6),
        ),
      ),
      child: pw.Row(
        children: [
          _gridCell('', flex: _colFlex[0], style: smallStyle),
          _gridCell('Total', flex: _colFlex[1], style: boldStyle, align: pw.TextAlign.right),
          _gridCell('', flex: _colFlex[2], style: smallStyle),
          _gridCell('', flex: _colFlex[3], style: smallStyle),
          _gridCell('$totalUnits $unitLabel', flex: _colFlex[4], style: boldStyle, align: pw.TextAlign.right, maxLines: 1),
          _gridCell('', flex: _colFlex[5], style: smallStyle),
          _gridCell('', flex: _colFlex[6], style: smallStyle),
          _gridCell(taxableText, flex: _colFlex[7], style: boldStyle, align: pw.TextAlign.right, maxLines: 1),
          _gridCell(cgstText, flex: _colFlex[8], style: boldStyle, align: pw.TextAlign.right, maxLines: 1),
          _gridCell(sgstText, flex: _colFlex[9], style: boldStyle, align: pw.TextAlign.right, maxLines: 1),
          _gridCell(grandText, flex: _colFlex[10], style: boldStyle, align: pw.TextAlign.right, rightBorder: false, maxLines: 1),
        ],
      ),
    );
  }

  static bool get _isTestBinding {
    try {
      return WidgetsBinding.instance.runtimeType
          .toString()
          .contains('TestWidgetsFlutterBinding');
    } catch (_) {
      return false;
    }
  }

  static String _safePdfName(String prefix, String number) =>
      '${prefix}_${number.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_')}.pdf';

  static Future<void> printSalesInvoice(
    BuildContext context,
    SalesBillModel bill, {
    bool twoUpLandscape = true,
  }) async {
    try {
      final bytes = await generateSalesInvoicePdfBytes(
        bill,
        twoUpLandscape: twoUpLandscape,
      );
      final fileName = _safePdfName('Invoice', bill.billNumber);
      await Printing.layoutPdf(onLayout: (_) async => bytes, name: fileName);
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error printing invoice PDF: $e')),
        );
      }
    }
  }

  static Future<void> downloadSalesInvoicePdf(
    BuildContext context,
    SalesBillModel bill, {
    bool twoUpLandscape = true,
  }) async {
    try {
      final bytes = await generateSalesInvoicePdfBytes(
        bill,
        twoUpLandscape: twoUpLandscape,
      );
      final fileName = _safePdfName('Invoice', bill.billNumber);
      await downloadFile(
        bytes: bytes,
        fileName: fileName,
        mimeType: 'application/pdf',
      );
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Downloaded $fileName')),
        );
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error downloading invoice PDF: $e')),
        );
      }
    }
  }

  static Future<void> printOrDownloadSalesInvoice(
    BuildContext context,
    SalesBillModel bill,
  ) async {
    try {
      final bytes = await generateSalesInvoicePdfBytes(bill);
      final fileName = _safePdfName('Invoice', bill.billNumber);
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

  static Future<void> showSalesInvoicePreviewDialog(
    BuildContext context,
    SalesBillModel bill,
  ) async {
    bool twoUp = true;
    final shopEn = _toEnglish(bill.shopName);
    await showDialog<void>(
      context: context,
      builder: (dlgCtx) => StatefulBuilder(
        builder: (ctx, setDlgState) => CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.escape): () =>
                Navigator.pop(dlgCtx),
            const SingleActivator(LogicalKeyboardKey.keyP, control: true): () =>
                printSalesInvoice(ctx, bill, twoUpLandscape: twoUp),
            const SingleActivator(LogicalKeyboardKey.keyP, meta: true): () =>
                printSalesInvoice(ctx, bill, twoUpLandscape: twoUp),
            const SingleActivator(LogicalKeyboardKey.keyP): () =>
                printSalesInvoice(ctx, bill, twoUpLandscape: twoUp),
          },
          child: Focus(
            autofocus: true,
            child: Dialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 20),
          clipBehavior: Clip.antiAlias,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 980, maxHeight: 700),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(
                  color: const Color(0xFF0F172A),
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  child: Wrap(
                    spacing: 10,
                    runSpacing: 8,
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.receipt_long_rounded, color: Color(0xFFFACC15), size: 19),
                          const SizedBox(width: 8),
                          Text(
                            'Tax Invoice Preview • #${bill.billNumber} • $shopEn',
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w800,
                              fontSize: 13.5,
                            ),
                          ),
                        ],
                      ),
                      Wrap(
                        spacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          ChoiceChip(
                            label: const Text('2-Up Landscape', style: TextStyle(fontSize: 11.5)),
                            selected: twoUp,
                            onSelected: (_) => setDlgState(() => twoUp = true),
                          ),
                          ChoiceChip(
                            label: const Text('1-Up A4', style: TextStyle(fontSize: 11.5)),
                            selected: !twoUp,
                            onSelected: (_) => setDlgState(() => twoUp = false),
                          ),
                          FilledButton.icon(
                            key: const ValueKey('preview_dialog_print_btn'),
                            onPressed: () => printSalesInvoice(
                              ctx,
                              bill,
                              twoUpLandscape: twoUp,
                            ),
                            icon: const Icon(Icons.print_outlined, size: 16),
                            label: const Text('Print'),
                            style: FilledButton.styleFrom(
                              backgroundColor: const Color(0xFF0F766E),
                              visualDensity: VisualDensity.compact,
                            ),
                          ),
                          OutlinedButton.icon(
                            key: const ValueKey('preview_dialog_download_btn'),
                            onPressed: () => downloadSalesInvoicePdf(
                              ctx,
                              bill,
                              twoUpLandscape: twoUp,
                            ),
                            icon: const Icon(Icons.download_outlined, size: 16),
                            label: const Text('Download PDF'),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: Colors.white,
                              side: const BorderSide(color: Color(0xFF64748B)),
                              visualDensity: VisualDensity.compact,
                            ),
                          ),
                          IconButton(
                            icon: const Icon(Icons.close, color: Colors.white, size: 20),
                            onPressed: () => Navigator.pop(dlgCtx),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: _isTestBinding
                      ? _buildWidgetTestInvoicePreview(bill, shopEn)
                      : PdfPreview(
                          key: ValueKey('sales_pdf_preview_${bill.id}_$twoUp'),
                          build: (_) => generateSalesInvoicePdfBytes(
                            bill,
                            twoUpLandscape: twoUp,
                          ),
                          pdfFileName: _safePdfName('Invoice', bill.billNumber),
                          useActions: false,
                          canChangeOrientation: false,
                          canChangePageFormat: false,
                          canDebug: false,
                          initialPageFormat: twoUp
                              ? PdfPageFormat.a4.landscape
                              : PdfPageFormat.a4,
                        ),
                ),
              ],
            ),
          ),
        ),
          ),
        ),
      ),
    );
  }

  static Widget _buildWidgetTestInvoicePreview(
    SalesBillModel bill,
    String shopEn,
  ) {
    final firmInfo = FirmDetailsHelper.getInfo(bill.firm);
    final cgst = bill.totalGst > 0 ? _round2(bill.totalGst / 2.0) : 0.0;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '${firmInfo.displayInvoiceTitle} • Buyer (Bill to): ${shopEn.toUpperCase()}',
            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5),
          ),
          const SizedBox(height: 6),
          Text(
            'Invoice #${bill.billNumber} • Dated ${DateFormat('dd-MMM-yy').format(bill.billDate)} • Route: ${_toEnglish(bill.routeName)}',
            style: const TextStyle(fontSize: 12, color: Color(0xFF475569)),
          ),
          const Divider(height: 16),
          for (final it in bill.items)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(
                children: [
                  Expanded(flex: 3, child: Text(it.tallyBillDisplayNameWithBatch)),
                  Expanded(
                    flex: 4,
                    child: Text(
                      '${it.totalUnits} ${it.unit.toUpperCase()} × ${it.rate.toStringAsFixed(2)} | Tax: ${it.taxableAmount.toStringAsFixed(2)} | CGST: ${(it.gstAmount / 2).toStringAsFixed(2)} | SGST: ${(it.gstAmount / 2).toStringAsFixed(2)} | Total: ${CurrencyFormatter.format(it.lineTotal)}',
                      textAlign: TextAlign.right,
                    ),
                  ),
                ],
              ),
            ),
          const Divider(height: 16),
          Text('Taxable: ${CurrencyFormatter.format(bill.subtotal)} | CGST: ${cgst.toStringAsFixed(2)} | SGST: ${cgst.toStringAsFixed(2)} | Round Off: ${bill.roundOff.toStringAsFixed(2)}'),
          Text(
            'Total: ${CurrencyFormatter.format(bill.grandTotal)} (${CurrencyFormatter.toIndianWords(bill.grandTotal)})',
            style: const TextStyle(fontWeight: FontWeight.w800),
          ),
        ],
      ),
    );
  }

  static Future<Uint8List> generatePurchaseVoucherPdfBytes(
    PurchaseBillModel bill,
  ) async {
    final fonts = await _loadFontsSafe();
    final baseStyle = pw.TextStyle(
      font: fonts.regular,
      fontFallback: fonts.fallback,
      fontSize: 8.0,
    );
    final boldStyle = pw.TextStyle(
      font: fonts.bold,
      fontFallback: fonts.fallback,
      fontSize: 8.0,
      fontWeight: pw.FontWeight.bold,
    );
    final firmInfo = FirmDetailsHelper.getInfo(bill.firm);
    final roundedGst = _round2(bill.totalGst);
    final cgst = roundedGst > 0 ? _round2(roundedGst / 2.0) : 0.0;
    final sgst = roundedGst > 0 ? _round2(roundedGst - cgst) : 0.0;
    final rupee = fonts.isUnicode ? '₹ ' : 'Rs. ';

    final pdf = pw.Document();
    pdf.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(22),
        build: (_) => [
          pw.Center(
            child: pw.Text(
              'PURCHASE VOUCHER',
              style: boldStyle.copyWith(fontSize: 12),
            ),
          ),
          pw.SizedBox(height: 4),
          pw.Container(
            padding: const pw.EdgeInsets.all(8),
            decoration: pw.BoxDecoration(
              border: pw.Border.all(color: PdfColors.black, width: 0.7),
            ),
            child: pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Text('Receiver: ${firmInfo.displayInvoiceTitle}', style: boldStyle),
                    pw.Text('Supplier: ${_toEnglish(bill.supplierName).toUpperCase()}', style: boldStyle),
                    if (bill.supplierGst.trim().isNotEmpty)
                      pw.Text('Supplier GSTIN: ${bill.supplierGst.trim()}', style: baseStyle),
                  ],
                ),
                pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.end,
                  children: [
                    pw.Text('Voucher No: ${bill.billNumber}', style: boldStyle),
                    pw.Text('Date: ${DateFormat('dd-MMM-yy').format(bill.purchaseDate)}', style: baseStyle),
                    pw.Text('Firm: ${bill.firm}', style: baseStyle),
                  ],
                ),
              ],
            ),
          ),
          pw.SizedBox(height: 8),
          pw.TableHelper.fromTextArray(
            headers: const ['#', 'Description of Goods', 'GST%', 'Qty', 'Pur Rate', 'Disc%', 'Amount'],
            headerStyle: boldStyle,
            cellStyle: baseStyle,
            border: pw.TableBorder.all(color: PdfColors.black, width: 0.5),
            data: [
              for (int i = 0; i < bill.items.length; i++)
                [
                  '${i + 1}',
                  _toEnglish(bill.items[i].tallyBillDisplayName),
                  bill.items[i].gstPercent % 1 == 0
                      ? '${bill.items[i].gstPercent.toInt()}%'
                      : '${bill.items[i].gstPercent.toStringAsFixed(1)}%',
                  '${bill.items[i].totalUnits} ${bill.items[i].unit.toUpperCase()}',
                  bill.items[i].rate.toStringAsFixed(2),
                  bill.items[i].discountPercent > 0
                      ? _formatDiscPercent(bill.items[i].discountPercent)
                      : '',
                  _inAmountFmt.format(bill.items[i].taxableAmount),
                ],
            ],
          ),
          pw.SizedBox(height: 8),
          pw.Align(
            alignment: pw.Alignment.centerRight,
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.end,
              children: [
                pw.Text('Taxable Value: $rupee${_inAmountFmt.format(bill.subtotal)}', style: baseStyle),
                if (bill.totalGst > 0) ...[
                  pw.Text('Input CGST: $rupee${_inAmountFmt.format(cgst)}', style: baseStyle),
                  pw.Text('Input SGST: $rupee${_inAmountFmt.format(sgst)}', style: baseStyle),
                ],
                if (bill.roundOff.abs() > 0.005)
                  pw.Text(
                    'Round Off: $rupee${bill.roundOff < 0 ? "(-)${bill.roundOff.abs().toStringAsFixed(2)}" : bill.roundOff.toStringAsFixed(2)}',
                    style: baseStyle,
                  ),
                pw.Text('Total: $rupee${_inAmountFmt.format(bill.grandTotal)}', style: boldStyle.copyWith(fontSize: 10)),
                pw.SizedBox(height: 3),
                pw.Text(CurrencyFormatter.toIndianWords(bill.grandTotal), style: boldStyle),
              ],
            ),
          ),
        ],
      ),
    );
    return pdf.save();
  }

  static Future<void> printPurchaseVoucher(
    BuildContext context,
    PurchaseBillModel bill,
  ) async {
    try {
      final bytes = await generatePurchaseVoucherPdfBytes(bill);
      final fileName = _safePdfName('Purchase', bill.billNumber);
      await Printing.layoutPdf(onLayout: (_) async => bytes, name: fileName);
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error printing purchase voucher: $e')),
        );
      }
    }
  }

  static Future<void> downloadBatchSalesInvoices(
    BuildContext context,
    List<SalesBillModel> bills, {
    bool twoUpLandscape = true,
  }) async {
    if (bills.isEmpty) return;
    try {
      final bytes = await generateCombinedSalesInvoicesPdfBytes(
        bills,
        twoUpLandscape: twoUpLandscape,
      );
      final fileName = 'Sales_Bills_${bills.length}.pdf';
      await downloadFile(
        bytes: bytes,
        fileName: fileName,
        mimeType: 'application/pdf',
      );
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Downloaded ${bills.length} bill(s) as $fileName')),
        );
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error downloading bills: $e')),
        );
      }
    }
  }

  static Future<void> printBatchSalesInvoices(
    BuildContext context,
    List<SalesBillModel> bills, {
    bool twoUpLandscape = true,
  }) async {
    if (bills.isEmpty) return;
    try {
      final bytes = await generateCombinedSalesInvoicesPdfBytes(
        bills,
        twoUpLandscape: twoUpLandscape,
      );
      final fileName = 'Sales_Bills_${bills.length}.pdf';
      await Printing.layoutPdf(onLayout: (_) async => bytes, name: fileName);
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error printing bills: $e')),
        );
      }
    }
  }

  static Future<Uint8List> generateCombinedPurchaseVouchersPdfBytes(
    List<PurchaseBillModel> bills,
  ) async {
    final fonts = await _loadFontsSafe();
    final baseStyle = pw.TextStyle(
      font: fonts.regular,
      fontFallback: fonts.fallback,
      fontSize: 8.0,
    );
    final boldStyle = pw.TextStyle(
      font: fonts.bold,
      fontFallback: fonts.fallback,
      fontSize: 8.0,
      fontWeight: pw.FontWeight.bold,
    );
    final rupee = fonts.isUnicode ? '₹ ' : 'Rs. ';
    final pdf = pw.Document();
    for (final bill in bills) {
      final firmInfo = FirmDetailsHelper.getInfo(bill.firm);
      final roundedGst = _round2(bill.totalGst);
      final cgst = roundedGst > 0 ? _round2(roundedGst / 2.0) : 0.0;
      final sgst = roundedGst > 0 ? _round2(roundedGst - cgst) : 0.0;
      pdf.addPage(
        pw.MultiPage(
          pageFormat: PdfPageFormat.a4,
          margin: const pw.EdgeInsets.all(22),
          build: (_) => [
            pw.Center(
              child: pw.Text(
                'PURCHASE VOUCHER',
                style: boldStyle.copyWith(fontSize: 12),
              ),
            ),
            pw.SizedBox(height: 4),
            pw.Container(
              padding: const pw.EdgeInsets.all(8),
              decoration: pw.BoxDecoration(
                border: pw.Border.all(color: PdfColors.black, width: 0.7),
              ),
              child: pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      pw.Text('Receiver: ${firmInfo.displayInvoiceTitle}', style: boldStyle),
                      pw.Text('Supplier: ${_toEnglish(bill.supplierName).toUpperCase()}', style: boldStyle),
                      if (bill.supplierGst.trim().isNotEmpty)
                        pw.Text('Supplier GSTIN: ${bill.supplierGst.trim()}', style: baseStyle),
                    ],
                  ),
                  pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.end,
                    children: [
                      pw.Text('Voucher No: ${bill.billNumber}', style: boldStyle),
                      pw.Text('Date: ${DateFormat('dd-MMM-yy').format(bill.purchaseDate)}', style: baseStyle),
                      pw.Text('Firm: ${bill.firm}', style: baseStyle),
                    ],
                  ),
                ],
              ),
            ),
            pw.SizedBox(height: 8),
            pw.TableHelper.fromTextArray(
              headers: const ['#', 'Description of Goods', 'GST%', 'Qty', 'Pur Rate', 'Disc%', 'Amount'],
              headerStyle: boldStyle,
              cellStyle: baseStyle,
              border: pw.TableBorder.all(color: PdfColors.black, width: 0.5),
              data: [
                for (int i = 0; i < bill.items.length; i++)
                  [
                    '${i + 1}',
                    _toEnglish(bill.items[i].tallyBillDisplayName),
                    bill.items[i].gstPercent % 1 == 0
                        ? '${bill.items[i].gstPercent.toInt()}%'
                        : '${bill.items[i].gstPercent.toStringAsFixed(1)}%',
                    '${bill.items[i].totalUnits} ${bill.items[i].unit.toUpperCase()}',
                    bill.items[i].rate.toStringAsFixed(2),
                    bill.items[i].discountPercent > 0
                        ? _formatDiscPercent(bill.items[i].discountPercent)
                        : '',
                    _inAmountFmt.format(bill.items[i].taxableAmount),
                  ],
              ],
            ),
            pw.SizedBox(height: 8),
            pw.Align(
              alignment: pw.Alignment.centerRight,
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.end,
                children: [
                  pw.Text('Taxable Value: $rupee${_inAmountFmt.format(bill.subtotal)}', style: baseStyle),
                  if (bill.totalGst > 0) ...[
                    pw.Text('Input CGST: $rupee${_inAmountFmt.format(cgst)}', style: baseStyle),
                    pw.Text('Input SGST: $rupee${_inAmountFmt.format(sgst)}', style: baseStyle),
                  ],
                  if (bill.roundOff.abs() > 0.005)
                    pw.Text(
                      'Round Off: $rupee${bill.roundOff < 0 ? "(-)${bill.roundOff.abs().toStringAsFixed(2)}" : bill.roundOff.toStringAsFixed(2)}',
                      style: baseStyle,
                    ),
                  pw.Text('Total: $rupee${_inAmountFmt.format(bill.grandTotal)}', style: boldStyle.copyWith(fontSize: 10)),
                  pw.SizedBox(height: 3),
                  pw.Text(CurrencyFormatter.toIndianWords(bill.grandTotal), style: boldStyle),
                ],
              ),
            ),
          ],
        ),
      );
    }
    return pdf.save();
  }

  static Future<void> downloadBatchPurchaseVouchers(
    BuildContext context,
    List<PurchaseBillModel> bills,
  ) async {
    if (bills.isEmpty) return;
    try {
      final bytes = await generateCombinedPurchaseVouchersPdfBytes(bills);
      final fileName = 'Purchase_Bills_${bills.length}.pdf';
      await downloadFile(
        bytes: bytes,
        fileName: fileName,
        mimeType: 'application/pdf',
      );
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Downloaded ${bills.length} purchase bill(s)')),
        );
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error downloading purchase bills: $e')),
        );
      }
    }
  }

  static Future<void> printBatchPurchaseVouchers(
    BuildContext context,
    List<PurchaseBillModel> bills,
  ) async {
    if (bills.isEmpty) return;
    try {
      final bytes = await generateCombinedPurchaseVouchersPdfBytes(bills);
      final fileName = 'Purchase_Bills_${bills.length}.pdf';
      await Printing.layoutPdf(onLayout: (_) async => bytes, name: fileName);
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error printing purchase bills: $e')),
        );
      }
    }
  }

  static Future<void> showPurchaseVoucherPreviewDialog(
    BuildContext context,
    PurchaseBillModel bill,
  ) async {
    await showDialog<void>(
      context: context,
      builder: (dlgCtx) => CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): () =>
              Navigator.pop(dlgCtx),
          const SingleActivator(LogicalKeyboardKey.keyP, control: true): () =>
              printPurchaseVoucher(dlgCtx, bill),
          const SingleActivator(LogicalKeyboardKey.keyP, meta: true): () =>
              printPurchaseVoucher(dlgCtx, bill),
          const SingleActivator(LogicalKeyboardKey.keyP): () =>
              printPurchaseVoucher(dlgCtx, bill),
        },
        child: Focus(
          autofocus: true,
          child: Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 20),
        clipBehavior: Clip.antiAlias,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 860, maxHeight: 680),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                color: const Color(0xFF1E3A8A),
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                child: Row(
                  children: [
                    const Icon(Icons.inventory_rounded, color: Color(0xFFFACC15), size: 19),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Purchase Voucher Preview • #${bill.billNumber} • ${bill.supplierName}',
                        style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 13.5),
                      ),
                    ),
                    FilledButton.icon(
                      onPressed: () => printPurchaseVoucher(dlgCtx, bill),
                      icon: const Icon(Icons.print_outlined, size: 16),
                      label: const Text('Print'),
                      style: FilledButton.styleFrom(
                        backgroundColor: const Color(0xFF0F766E),
                        visualDensity: VisualDensity.compact,
                      ),
                    ),
                    const SizedBox(width: 8),
                    IconButton(
                      icon: const Icon(Icons.close, color: Colors.white, size: 20),
                      onPressed: () => Navigator.pop(dlgCtx),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: _isTestBinding
                    ? Padding(
                        padding: const EdgeInsets.all(16),
                        child: ListView(
                          children: [
                            Text(
                              'Supplier: ${bill.supplierName} • #${bill.billNumber} • ${CurrencyFormatter.format(bill.grandTotal)}',
                              style: const TextStyle(fontWeight: FontWeight.w800),
                            ),
                            const Divider(height: 14),
                            for (final it in bill.items)
                              Padding(
                                padding: const EdgeInsets.symmetric(vertical: 2),
                                child: Text(
                                  '${it.tallyBillDisplayNameWithBatch} • ${it.totalUnits} ${it.unit} × ₹${it.rate.toStringAsFixed(2)} = ${CurrencyFormatter.format(it.lineTotal)}',
                                ),
                              ),
                          ],
                        ),
                      )
                    : PdfPreview(
                        key: ValueKey('pur_pdf_preview_${bill.id}'),
                        build: (_) => generatePurchaseVoucherPdfBytes(bill),
                        pdfFileName: _safePdfName('Purchase', bill.billNumber),
                        useActions: false,
                        canChangeOrientation: false,
                        canChangePageFormat: false,
                        canDebug: false,
                      ),
              ),
            ],
          ),
        ),
      ),
      ),
      ),
    );
  }

  static Future<Uint8List> generateDriverTripSheetPdfBytes({
    required String driverName,
    String vehicleNo = '',
    required DateTime dispatchDate,
    required List<PendingBillModel> bills,
    List<ShopModel> shops = const [],
  }) async {
    final fonts = await _loadFontsSafe();
    final baseStyle = pw.TextStyle(font: fonts.regular, fontFallback: fonts.fallback, fontSize: 8.5);
    final boldStyle = pw.TextStyle(font: fonts.bold, fontFallback: fonts.fallback, fontSize: 8.5);
    final headerStyle = pw.TextStyle(font: fonts.bold, fontFallback: fonts.fallback, fontSize: 8, color: PdfColors.white);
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
            style: pw.TextStyle(font: fonts.bold, fontFallback: fonts.fallback, fontSize: 15, color: PdfColors.indigo900),
          ),
          pw.SizedBox(height: 4),
          pw.Text(
            'Driver: ${_toEnglish(driverName)}${vehicleNo.isNotEmpty ? " | Vehicle: $vehicleNo" : ""} | Date: ${DateFormat('dd MMM yyyy').format(dispatchDate)} | Bills: ${bills.length}',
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
                  _toEnglish(bills[i].shopName),
                  _toEnglish(bills[i].routeName),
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
