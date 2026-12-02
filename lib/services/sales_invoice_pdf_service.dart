import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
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

class SalesInvoicePdfService {
  static Future<({pw.Font regular, pw.Font bold, bool isUnicode})>
      _loadFontsSafe() async {
    try {
      final reg = await PdfGoogleFonts.notoSansDevanagariRegular();
      final bld = await PdfGoogleFonts.notoSansDevanagariBold();
      return (regular: reg, bold: bld, isUnicode: true);
    } catch (_) {
      return (
        regular: pw.Font.helvetica(),
        bold: pw.Font.helveticaBold(),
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
    final fonts = await _loadFontsSafe();
    final baseStyle = pw.TextStyle(font: fonts.regular, fontSize: 6.4);
    final boldStyle = pw.TextStyle(
      font: fonts.bold,
      fontSize: 6.4,
      fontWeight: pw.FontWeight.bold,
    );
    final smallStyle = pw.TextStyle(font: fonts.regular, fontSize: 5.8);
    final smallBold = pw.TextStyle(
      font: fonts.bold,
      fontSize: 5.8,
      fontWeight: pw.FontWeight.bold,
    );

    final firmInfo = FirmDetailsHelper.getInfo(bill.firm);
    final pdf = pw.Document();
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
              baseStyle: pw.TextStyle(font: fonts.regular, fontSize: 8.2),
              boldStyle: pw.TextStyle(
                font: fonts.bold,
                fontSize: 8.2,
                fontWeight: pw.FontWeight.bold,
              ),
              smallStyle: pw.TextStyle(font: fonts.regular, fontSize: 7.4),
              smallBold: pw.TextStyle(
                font: fonts.bold,
                fontSize: 7.4,
                fontWeight: pw.FontWeight.bold,
              ),
              rupeePrefix: rupee,
            ),
          ),
        );
      }
    }

    return pdf.save();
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
    // Symmetric CGST & SGST ledger calculation matching Tally Prime (e.g. 102.77 + 102.77)
    final double cgstAmt = bill.totalGst > 0
        ? _round2(bill.totalGst / 2.0)
        : 0.0;
    final double sgstAmt = cgstAmt;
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
                style: boldStyle.copyWith(fontSize: boldStyle.fontSize! + 1.5),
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
                pw.Row(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    // Left 52%: Seller + Buyer (Bill To)
                    pw.Expanded(
                      flex: 52,
                      child: pw.Container(
                        decoration: const pw.BoxDecoration(
                          border: pw.Border(
                            right: pw.BorderSide(color: PdfColors.black, width: 0.6),
                          ),
                        ),
                        child: pw.Column(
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
                                  pw.Text(bill.shopName.toUpperCase(), style: boldStyle),
                                  if (bill.shopAddress.trim().isNotEmpty)
                                    pw.Text(bill.shopAddress.trim().toUpperCase(), style: smallStyle),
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
                      ),
                    ),
                    // Right 48%: Tally 2x6 Invoice Metadata Grid
                    pw.Expanded(
                      flex: 48,
                      child: pw.Column(
                        crossAxisAlignment: pw.CrossAxisAlignment.stretch,
                        children: [
                          _metaPair('Invoice No.', bill.billNumber, 'Dated', dateStr, smallStyle, boldStyle),
                          _metaPair('Delivery Note', '', 'Mode/Terms of Payment', 'Credit / Cash', smallStyle, baseStyle),
                          _metaPair('Reference No. & Date.', bill.orderNumber ?? '', 'Other References', bill.routeName, smallStyle, baseStyle),
                          _metaPair("Buyer's Order No.", bill.orderNumber ?? '', 'Dated', bill.orderNumber != null ? dateStr : '', smallStyle, baseStyle),
                          _metaPair('Dispatch Doc No.', '', 'Delivery Note Date', dateStr, smallStyle, baseStyle),
                          _metaPair('Dispatched through', bill.salesmanName, 'Destination', bill.routeName, smallStyle, baseStyle),
                          pw.Padding(
                            padding: const pw.EdgeInsets.fromLTRB(4, 2, 4, 3),
                            child: pw.Column(
                              crossAxisAlignment: pw.CrossAxisAlignment.start,
                              children: [
                                pw.Text('Terms of Delivery', style: smallStyle),
                                if (bill.notes != null && bill.notes!.trim().isNotEmpty)
                                  pw.Text(bill.notes!.trim(), style: baseStyle),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),

                // 2. Tally 9-Column Items Grid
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
                        // Table Header Row
                        _buildItemsHeaderRow(smallStyle),
                        // Item Rows + Accounting Summary Rows
                        pw.Expanded(
                          child: pw.Column(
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
                              if (showTotals) ...[
                                // Subtotal rule under Amount
                                _buildSubtotalAndTaxRow(
                                  label: '',
                                  leftLabel: '',
                                  val: _inAmountFmt.format(taxableSub),
                                  showTopBorder: true,
                                  smallStyle: smallStyle,
                                  style: boldStyle,
                                ),
                                if (bill.totalGst > 0) ...[
                                  _buildSubtotalAndTaxRow(
                                    label: 'CGST',
                                    leftLabel: '',
                                    val: _inAmountFmt.format(cgstAmt),
                                    smallStyle: smallStyle,
                                    style: boldStyle,
                                  ),
                                  _buildSubtotalAndTaxRow(
                                    label: 'SGST',
                                    leftLabel: '',
                                    val: _inAmountFmt.format(sgstAmt),
                                    smallStyle: smallStyle,
                                    style: boldStyle,
                                  ),
                                ],
                                if (roundOff.abs() > 0.001)
                                  _buildSubtotalAndTaxRow(
                                    label: 'ROUNDING OFF',
                                    leftLabel: roundOff < 0 ? 'Less :' : 'Add :',
                                    val: roundOffText,
                                    smallStyle: smallStyle,
                                    style: boldStyle,
                                  ),
                              ],
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),

                // 3. Total Row
                _buildTotalFooterRow(
                  totalUnits: bill.totalUnits,
                  unitLabel: primaryUnit,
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
                      pw.Text('E. & O.E', style: pw.TextStyle(font: smallStyle.font, fontSize: smallStyle.fontSize, fontStyle: pw.FontStyle.italic)),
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
                pw.Row(
                  crossAxisAlignment: pw.CrossAxisAlignment.end,
                  children: [
                    pw.Expanded(
                      flex: 52,
                      child: pw.Padding(
                        padding: const pw.EdgeInsets.fromLTRB(4, 2, 4, 3),
                        child: pw.Column(
                          crossAxisAlignment: pw.CrossAxisAlignment.start,
                          children: [
                            pw.Text(
                              'Declaration',
                              style: smallStyle.copyWith(decoration: pw.TextDecoration.underline),
                            ),
                            pw.Text(
                              'We declare that this invoice shows the actual price of the goods described and that all particulars are true and correct.',
                              style: smallStyle,
                            ),
                          ],
                        ),
                      ),
                    ),
                    pw.Expanded(
                      flex: 48,
                      child: pw.Container(
                        padding: const pw.EdgeInsets.fromLTRB(4, 3, 4, 3),
                        decoration: const pw.BoxDecoration(
                          border: pw.Border(
                            top: pw.BorderSide(color: PdfColors.black, width: 0.6),
                            left: pw.BorderSide(color: PdfColors.black, width: 0.6),
                          ),
                        ),
                        child: pw.Column(
                          crossAxisAlignment: pw.CrossAxisAlignment.end,
                          children: [
                            pw.Text('for ${firmInfo.displayInvoiceTitle}', style: smallBold),
                            pw.SizedBox(height: 14),
                            pw.Text('Authorised Signatory', style: smallStyle),
                          ],
                        ),
                      ),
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

  // Exact flex weights for Tally 9 columns (sum = 100):
  // Sl(5) | Desc(36) | HSN(9) | GST%(6) | Qty(12) | Rate(9) | per(5) | Disc(6) | Amount(12)
  static const _colFlex = [5, 36, 9, 6, 12, 9, 5, 6, 12];

  static pw.Widget _gridCell(
    String text, {
    required int flex,
    required pw.TextStyle style,
    pw.TextAlign align = pw.TextAlign.left,
    bool rightBorder = true,
    bool topBorder = false,
    pw.EdgeInsets padding = const pw.EdgeInsets.symmetric(horizontal: 2, vertical: 2),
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
        child: pw.Text(text, textAlign: align, style: style),
      ),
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
          _gridCell('Sl\nNo.', flex: _colFlex[0], style: headerStyle, align: pw.TextAlign.center),
          _gridCell('Description of Goods', flex: _colFlex[1], style: headerStyle, align: pw.TextAlign.center),
          _gridCell('HSN/SAC', flex: _colFlex[2], style: headerStyle, align: pw.TextAlign.center),
          _gridCell('GST\nRate', flex: _colFlex[3], style: headerStyle, align: pw.TextAlign.center),
          _gridCell('Quantity', flex: _colFlex[4], style: headerStyle, align: pw.TextAlign.center),
          _gridCell('Rate', flex: _colFlex[5], style: headerStyle, align: pw.TextAlign.center),
          _gridCell('per', flex: _colFlex[6], style: headerStyle, align: pw.TextAlign.center),
          _gridCell('Disc. %', flex: _colFlex[7], style: headerStyle, align: pw.TextAlign.center),
          _gridCell('Amount', flex: _colFlex[8], style: headerStyle, align: pw.TextAlign.center, rightBorder: false),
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
    return pw.Row(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        _gridCell('$slNo', flex: _colFlex[0], style: smallStyle, align: pw.TextAlign.center),
        _gridCell(item.displayName, flex: _colFlex[1], style: boldStyle),
        _gridCell(item.hsnCode, flex: _colFlex[2], style: smallStyle, align: pw.TextAlign.center),
        _gridCell(
          '${item.gstPercent.toStringAsFixed(0)} %',
          flex: _colFlex[3],
          style: smallStyle,
          align: pw.TextAlign.center,
        ),
        _gridCell(
          '${item.totalUnits} $unit',
          flex: _colFlex[4],
          style: boldStyle,
          align: pw.TextAlign.right,
        ),
        _gridCell(
          item.rate.toStringAsFixed(2),
          flex: _colFlex[5],
          style: smallStyle,
          align: pw.TextAlign.right,
        ),
        _gridCell(unit, flex: _colFlex[6], style: smallStyle, align: pw.TextAlign.center),
        _gridCell(
          item.discountPercent > 0 ? '${item.discountPercent.toStringAsFixed(1)}%' : '',
          flex: _colFlex[7],
          style: smallStyle,
          align: pw.TextAlign.right,
        ),
        _gridCell(
          _inAmountFmt.format(item.taxableAmount),
          flex: _colFlex[8],
          style: boldStyle,
          align: pw.TextAlign.right,
          rightBorder: false,
        ),
      ],
    );
  }

  static pw.Widget _buildSubtotalAndTaxRow({
    required String label,
    required String leftLabel,
    required String val,
    bool showTopBorder = false,
    required pw.TextStyle smallStyle,
    required pw.TextStyle style,
  }) {
    return pw.Row(
      children: [
        _gridCell('', flex: _colFlex[0], style: smallStyle),
        pw.Expanded(
          flex: _colFlex[1],
          child: pw.Container(
            padding: const pw.EdgeInsets.symmetric(horizontal: 3, vertical: 1),
            decoration: const pw.BoxDecoration(
              border: pw.Border(right: pw.BorderSide(color: PdfColors.black, width: 0.5)),
            ),
            child: pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Text(leftLabel, style: smallStyle),
                pw.Text(
                  label,
                  style: label == 'ROUNDING OFF' || label == 'CGST' || label == 'SGST'
                      ? style.copyWith(fontStyle: pw.FontStyle.italic)
                      : style,
                ),
              ],
            ),
          ),
        ),
        _gridCell('', flex: _colFlex[2], style: smallStyle),
        _gridCell('', flex: _colFlex[3], style: smallStyle),
        _gridCell('', flex: _colFlex[4], style: smallStyle),
        _gridCell('', flex: _colFlex[5], style: smallStyle),
        _gridCell('', flex: _colFlex[6], style: smallStyle),
        _gridCell('', flex: _colFlex[7], style: smallStyle),
        _gridCell(
          val,
          flex: _colFlex[8],
          style: style,
          align: pw.TextAlign.right,
          rightBorder: false,
          topBorder: showTopBorder,
        ),
      ],
    );
  }

  static pw.Widget _buildTotalFooterRow({
    required int totalUnits,
    required String unitLabel,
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
          _gridCell('Total', flex: _colFlex[1], style: smallStyle, align: pw.TextAlign.right),
          _gridCell('', flex: _colFlex[2], style: smallStyle),
          _gridCell('', flex: _colFlex[3], style: smallStyle),
          _gridCell('$totalUnits $unitLabel', flex: _colFlex[4], style: boldStyle, align: pw.TextAlign.right),
          _gridCell('', flex: _colFlex[5], style: smallStyle),
          _gridCell('', flex: _colFlex[6], style: smallStyle),
          _gridCell('', flex: _colFlex[7], style: smallStyle),
          _gridCell(grandText, flex: _colFlex[8], style: boldStyle, align: pw.TextAlign.right, rightBorder: false),
        ],
      ),
    );
  }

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
