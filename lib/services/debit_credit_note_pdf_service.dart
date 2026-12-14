import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import '../models/debit_credit_note.dart';
import '../models/erp_billing_models.dart';
import '../utils/currency_formatter.dart';
import '../utils/firm_details.dart';

/// Credit / Debit Note voucher print in the same Tally Prime bill format used
/// by the sales invoice (seller + party box, voucher metadata grid, item grid,
/// column-aligned totals, amount in words, declaration & signature).
class DebitCreditNotePdfService {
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

  static String _qtyText(ErpBillLineItem item) {
    final upc = item.safeUnitsPerCase;
    final total = item.totalUnits;
    final cv = upc > 0 ? total ~/ upc : item.cases;
    final rem = upc > 0 ? total % upc : item.units;
    if (cv > 0 && rem > 0) return '$cv cv + $rem';
    if (cv > 0) return '$cv cv';
    return '$total';
  }

  static String _gstText(double pct) => pct % 1 == 0
      ? '${pct.toInt()}%'
      : '${pct.toStringAsFixed(1)}%';

  static pw.Widget _metaPair(
    String leftLabel,
    String leftValue,
    String rightLabel,
    String rightValue,
    pw.TextStyle smallStyle,
    pw.TextStyle valueStyle,
  ) {
    return pw.Table(
      columnWidths: const {
        0: pw.FlexColumnWidth(34),
        1: pw.FlexColumnWidth(40),
        2: pw.FlexColumnWidth(33),
        3: pw.FlexColumnWidth(33),
      },
      border: const pw.TableBorder(
        top: pw.BorderSide(color: PdfColors.black, width: 0.4),
        verticalInside: pw.BorderSide(color: PdfColors.black, width: 0.4),
      ),
      children: [
        pw.TableRow(
          children: [
            pw.Container(
              padding: const pw.EdgeInsets.fromLTRB(3, 2, 3, 1),
              child: pw.Text(leftLabel, style: smallStyle),
            ),
            pw.Container(
              padding: const pw.EdgeInsets.fromLTRB(3, 2, 3, 1),
              child: pw.Text(leftValue, style: valueStyle),
            ),
            pw.Container(
              padding: const pw.EdgeInsets.fromLTRB(3, 2, 3, 1),
              child: pw.Text(rightLabel, style: smallStyle),
            ),
            pw.Container(
              padding: const pw.EdgeInsets.fromLTRB(3, 2, 3, 1),
              child: pw.Text(rightValue, style: valueStyle),
            ),
          ],
        ),
      ],
    );
  }

  static pw.Widget _cell(
    String text,
    pw.TextStyle style, {
    pw.TextAlign align = pw.TextAlign.left,
    pw.EdgeInsets padding = const pw.EdgeInsets.fromLTRB(3, 2, 3, 2),
  }) {
    return pw.Padding(
      padding: padding,
      child: pw.Text(text, style: style, textAlign: align),
    );
  }

  static Future<Uint8List> generateNotePdfBytes(
    DebitCreditNoteModel note,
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
    final smallStyle = pw.TextStyle(
      font: fonts.regular,
      fontFallback: fonts.fallback,
      fontSize: 7.3,
    );
    final smallBold = pw.TextStyle(
      font: fonts.bold,
      fontFallback: fonts.fallback,
      fontSize: 7.3,
      fontWeight: pw.FontWeight.bold,
    );
    final firm = FirmDetailsHelper.getInfo(note.firm);
    final isCredit = note.isCredit;
    final roundedGst = _round2(note.totalGst);
    final cgst = roundedGst > 0 ? _round2(roundedGst / 2.0) : 0.0;
    final sgst = roundedGst > 0 ? _round2(roundedGst - cgst) : 0.0;
    final exactAfterTax = _round2(note.subtotal) + cgst + sgst;
    final roundOff = _round2(note.grandTotal - exactAfterTax);
    final rupee = '₹ ';
    final title = isCredit ? 'Credit Note' : 'Debit Note';
    final copyTag = isCredit ? 'CREDIT NOTE' : 'DEBIT NOTE';
    final refType = (note.referenceBillNumber ?? '').trim().isEmpty
        ? 'New Ref'
        : 'Agst Ref';
    final dateStr = DateFormat('dd-MMM-yy').format(note.noteDate);
    final unitLabel = note.items.isNotEmpty
        ? note.items.first.unit.toUpperCase()
        : 'PCS';
    final words = CurrencyFormatter.toIndianWords(note.grandTotal);
    final narration = (note.notes ?? '').trim();

    final pdf = pw.Document();
    pdf.addPage(
      pw.Page(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(20),
        build: (_) {
          final billBlock = pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.stretch,
            children: [
              pw.Stack(
                alignment: pw.Alignment.center,
                children: [
                  pw.Center(
                    child: pw.Text(
                      title,
                      style: boldStyle.copyWith(
                        fontSize: boldStyle.fontSize! + 1.8,
                      ),
                    ),
                  ),
                  pw.Align(
                    alignment: pw.Alignment.centerRight,
                    child: pw.Container(
                      padding: const pw.EdgeInsets.symmetric(
                        horizontal: 4,
                        vertical: 1,
                      ),
                      decoration: pw.BoxDecoration(
                        border: pw.Border.all(
                          color: PdfColors.grey700,
                          width: 0.5,
                        ),
                      ),
                      child: pw.Text(copyTag, style: smallBold),
                    ),
                  ),
                  if (note.isCancelled)
                    pw.Align(
                      alignment: pw.Alignment.centerLeft,
                      child: pw.Container(
                        padding: const pw.EdgeInsets.symmetric(
                          horizontal: 4,
                          vertical: 1,
                        ),
                        decoration: pw.BoxDecoration(
                          border: pw.Border.all(
                            color: PdfColors.red700,
                            width: 0.7,
                          ),
                        ),
                        child: pw.Text(
                          'CANCELLED',
                          style: smallBold.copyWith(color: PdfColors.red700),
                        ),
                      ),
                    ),
                ],
              ),
              pw.SizedBox(height: 2),
              pw.Expanded(
                child: pw.Container(
                  decoration: pw.BoxDecoration(
                    border: pw.Border.all(color: PdfColors.black, width: 0.7),
                  ),
                  child: pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.stretch,
                    children: [
                      pw.Table(
                        columnWidths: const {
                          0: pw.FlexColumnWidth(52),
                          1: pw.FlexColumnWidth(48),
                        },
                        border: const pw.TableBorder(
                          verticalInside: pw.BorderSide(
                            color: PdfColors.black,
                            width: 0.6,
                          ),
                        ),
                        children: [
                          pw.TableRow(
                            children: [
                              pw.Column(
                                crossAxisAlignment:
                                    pw.CrossAxisAlignment.stretch,
                                children: [
                                  pw.Container(
                                    padding: const pw.EdgeInsets.fromLTRB(
                                      4,
                                      3,
                                      4,
                                      3,
                                    ),
                                    decoration: const pw.BoxDecoration(
                                      border: pw.Border(
                                        bottom: pw.BorderSide(
                                          color: PdfColors.black,
                                          width: 0.6,
                                        ),
                                      ),
                                    ),
                                    child: pw.Column(
                                      crossAxisAlignment:
                                          pw.CrossAxisAlignment.start,
                                      children: [
                                        pw.Text(
                                          firm.displayInvoiceTitle,
                                          style: boldStyle,
                                        ),
                                        if (firm.address.isNotEmpty)
                                          pw.Text(
                                            firm.address,
                                            style: smallStyle,
                                          ),
                                        for (final fssai in firm.fssaiNumbers)
                                          pw.Text(
                                            'FSSAI NO. $fssai',
                                            style: smallStyle,
                                          ),
                                        if (firm.gstin.isNotEmpty)
                                          pw.Text(
                                            'GSTIN/UIN: ${firm.gstin}',
                                            style: smallStyle,
                                          ),
                                        pw.Text(
                                          'State Name : ${firm.stateName}, Code : ${firm.stateCode}',
                                          style: smallStyle,
                                        ),
                                        if (firm.email.isNotEmpty)
                                          pw.Text(
                                            'E-Mail : ${firm.email}',
                                            style: smallStyle,
                                          ),
                                        if (firm.mobileNumber.isNotEmpty)
                                          pw.Text(
                                            'Mob: ${firm.mobileNumber}',
                                            style: smallBold,
                                          ),
                                      ],
                                    ),
                                  ),
                                  pw.Container(
                                    padding: const pw.EdgeInsets.fromLTRB(
                                      4,
                                      3,
                                      4,
                                      4,
                                    ),
                                    child: pw.Column(
                                      crossAxisAlignment:
                                          pw.CrossAxisAlignment.start,
                                      children: [
                                        pw.Text(
                                          'Party A/c Name',
                                          style: smallStyle,
                                        ),
                                        pw.Text(note.partyName, style: boldStyle),
                                        if (note.partyType.trim().isNotEmpty)
                                          pw.Text(
                                            'Party Type: ${note.partyType}',
                                            style: smallStyle,
                                          ),
                                        pw.Text(
                                          'State Name : Maharashtra, Code : 27',
                                          style: smallStyle,
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                              pw.Column(
                                crossAxisAlignment:
                                    pw.CrossAxisAlignment.stretch,
                                children: [
                                  _metaPair(
                                    'Voucher No.',
                                    note.noteNumber,
                                    'Dated',
                                    dateStr,
                                    smallStyle,
                                    boldStyle,
                                  ),
                                  _metaPair(
                                    'Original Invoice',
                                    note.referenceBillNumber ?? '',
                                    'Type of Ref',
                                    refType,
                                    smallStyle,
                                    baseStyle,
                                  ),
                                  _metaPair(
                                    'Reason for Return',
                                    note.returnReason ?? '',
                                    'Ledger',
                                    note.ledger ??
                                        (isCredit ? 'Sales' : 'Purchase'),
                                    smallStyle,
                                    baseStyle,
                                  ),
                                  _metaPair(
                                    'Firm',
                                    note.firm,
                                    'GSTIN/UIN',
                                    firm.gstin,
                                    smallStyle,
                                    baseStyle,
                                  ),
                                  pw.Padding(
                                    padding: const pw.EdgeInsets.fromLTRB(
                                      4,
                                      2,
                                      4,
                                      3,
                                    ),
                                    child: pw.Column(
                                      crossAxisAlignment:
                                          pw.CrossAxisAlignment.start,
                                      children: [
                                        pw.Text(
                                          'Narration',
                                          style: smallStyle,
                                        ),
                                        if (narration.isNotEmpty)
                                          pw.Text(narration, style: baseStyle),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ],
                      ),
                      pw.Expanded(
                        child: pw.Container(
                          decoration: const pw.BoxDecoration(
                            border: pw.Border(
                              top: pw.BorderSide(
                                color: PdfColors.black,
                                width: 0.6,
                              ),
                            ),
                          ),
                          child: pw.Stack(
                            children: [
                              pw.Positioned.fill(
                                child: pw.Column(
                                  crossAxisAlignment:
                                      pw.CrossAxisAlignment.stretch,
                                  children: [
                                    pw.Table(
                                      columnWidths: const {
                                        0: pw.FlexColumnWidth(4),
                                        1: pw.FlexColumnWidth(29),
                                        2: pw.FlexColumnWidth(8),
                                        3: pw.FlexColumnWidth(6),
                                        4: pw.FlexColumnWidth(10),
                                        5: pw.FlexColumnWidth(9),
                                        6: pw.FlexColumnWidth(6),
                                        7: pw.FlexColumnWidth(10),
                                        8: pw.FlexColumnWidth(8),
                                        9: pw.FlexColumnWidth(8),
                                        10: pw.FlexColumnWidth(12),
                                      },
                                      border: const pw.TableBorder(
                                        bottom: pw.BorderSide(
                                          color: PdfColors.black,
                                          width: 0.5,
                                        ),
                                        verticalInside: pw.BorderSide(
                                          color: PdfColors.black,
                                          width: 0.4,
                                        ),
                                      ),
                                      children: [
                                        pw.TableRow(
                                          decoration: const pw.BoxDecoration(
                                            border: pw.Border(
                                              bottom: pw.BorderSide(
                                                color: PdfColors.black,
                                                width: 0.6,
                                              ),
                                            ),
                                          ),
                                          children: [
                                            _cell(
                                              'Sl',
                                              smallBold,
                                              align: pw.TextAlign.center,
                                            ),
                                            _cell(
                                              'Description of Goods',
                                              smallBold,
                                              align: pw.TextAlign.center,
                                            ),
                                            _cell(
                                              'HSN',
                                              smallBold,
                                              align: pw.TextAlign.center,
                                            ),
                                            _cell(
                                              'GST%',
                                              smallBold,
                                              align: pw.TextAlign.center,
                                            ),
                                            _cell(
                                              'Qty',
                                              smallBold,
                                              align: pw.TextAlign.center,
                                            ),
                                            _cell(
                                              'Rate',
                                              smallBold,
                                              align: pw.TextAlign.center,
                                            ),
                                            _cell(
                                              'Disc%',
                                              smallBold,
                                              align: pw.TextAlign.center,
                                            ),
                                            _cell(
                                              'Taxable',
                                              smallBold,
                                              align: pw.TextAlign.center,
                                            ),
                                            _cell(
                                              'CGST',
                                              smallBold,
                                              align: pw.TextAlign.center,
                                            ),
                                            _cell(
                                              'SGST',
                                              smallBold,
                                              align: pw.TextAlign.center,
                                            ),
                                            _cell(
                                              'Total Amt',
                                              smallBold,
                                              align: pw.TextAlign.center,
                                            ),
                                          ],
                                        ),
                                        for (int i = 0; i < note.items.length; i++)
                                          _itemRow(i, note.items[i], smallStyle),
                                      ],
                                    ),
                                    pw.Spacer(),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      pw.Table(
                        columnWidths: const {
                          0: pw.FlexColumnWidth(4),
                          1: pw.FlexColumnWidth(29),
                          2: pw.FlexColumnWidth(8),
                          3: pw.FlexColumnWidth(6),
                          4: pw.FlexColumnWidth(10),
                          5: pw.FlexColumnWidth(9),
                          6: pw.FlexColumnWidth(6),
                          7: pw.FlexColumnWidth(10),
                          8: pw.FlexColumnWidth(8),
                          9: pw.FlexColumnWidth(8),
                          10: pw.FlexColumnWidth(12),
                        },
                        border: const pw.TableBorder(
                          top: pw.BorderSide(
                            color: PdfColors.black,
                            width: 0.6,
                          ),
                          bottom: pw.BorderSide(
                            color: PdfColors.black,
                            width: 0.6,
                          ),
                          verticalInside: pw.BorderSide(
                            color: PdfColors.black,
                            width: 0.4,
                          ),
                        ),
                        children: [
                          pw.TableRow(
                            children: [
                              _cell('', smallBold),
                              _cell('Total', smallBold),
                              _cell('', smallBold),
                              _cell('', smallBold),
                              _cell(
                                '${note.totalUnits} $unitLabel',
                                smallBold,
                                align: pw.TextAlign.center,
                              ),
                              _cell('', smallBold),
                              _cell('', smallBold),
                              _cell(
                                _inAmountFmt.format(note.subtotal),
                                smallBold,
                                align: pw.TextAlign.right,
                              ),
                              _cell(
                                _inAmountFmt.format(cgst),
                                smallBold,
                                align: pw.TextAlign.right,
                              ),
                              _cell(
                                _inAmountFmt.format(sgst),
                                smallBold,
                                align: pw.TextAlign.right,
                              ),
                              _cell(
                                '$rupee${_inAmountFmt.format(note.grandTotal)}',
                                smallBold,
                                align: pw.TextAlign.right,
                              ),
                            ],
                          ),
                        ],
                      ),
                      if (roundOff.abs() > 0.005)
                        pw.Padding(
                          padding: const pw.EdgeInsets.fromLTRB(4, 2, 4, 0),
                          child: pw.Row(
                            mainAxisAlignment: pw.MainAxisAlignment.end,
                            children: [
                              pw.Text(
                                roundOff < 0 ? 'Less : ' : 'Add : ',
                                style: smallStyle,
                              ),
                              pw.Text(
                                roundOff < 0
                                    ? '(-)${roundOff.abs().toStringAsFixed(2)}'
                                    : roundOff.toStringAsFixed(2),
                                style: smallBold,
                              ),
                            ],
                          ),
                        ),
                      pw.Padding(
                        padding: const pw.EdgeInsets.fromLTRB(4, 3, 4, 2),
                        child: pw.Row(
                          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                          children: [
                            pw.Text(
                              'Amount Chargeable (in words)',
                              style: smallStyle,
                            ),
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
                        child: pw.Text(words, style: boldStyle),
                      ),
                      if (note.isCancelled)
                        pw.Padding(
                          padding: const pw.EdgeInsets.fromLTRB(4, 0, 4, 3),
                          child: pw.Text(
                            'This voucher is cancelled. Stock effect has been reversed.',
                            style: smallBold.copyWith(color: PdfColors.red700),
                          ),
                        ),
                      pw.Table(
                        columnWidths: const {
                          0: pw.FlexColumnWidth(52),
                          1: pw.FlexColumnWidth(48),
                        },
                        children: [
                          pw.TableRow(
                            verticalAlignment:
                                pw.TableCellVerticalAlignment.bottom,
                            children: [
                              pw.Padding(
                                padding: const pw.EdgeInsets.fromLTRB(
                                  4,
                                  2,
                                  4,
                                  3,
                                ),
                                child: pw.Column(
                                  crossAxisAlignment:
                                      pw.CrossAxisAlignment.start,
                                  mainAxisSize: pw.MainAxisSize.min,
                                  children: [
                                    pw.Text(
                                      'Declaration',
                                      style: smallStyle.copyWith(
                                        decoration:
                                            pw.TextDecoration.underline,
                                      ),
                                    ),
                                    pw.Text(
                                      isCredit
                                          ? 'Goods returned by the party and received back into stock. Credit note issued against the original invoice.'
                                          : 'Goods returned to the supplier against the original purchase bill. Debit note raised for the returned stock.',
                                      style: smallStyle,
                                    ),
                                  ],
                                ),
                              ),
                              pw.Container(
                                padding: const pw.EdgeInsets.fromLTRB(
                                  4,
                                  3,
                                  4,
                                  3,
                                ),
                                decoration: const pw.BoxDecoration(
                                  border: pw.Border(
                                    top: pw.BorderSide(
                                      color: PdfColors.black,
                                      width: 0.6,
                                    ),
                                    left: pw.BorderSide(
                                      color: PdfColors.black,
                                      width: 0.6,
                                    ),
                                  ),
                                ),
                                child: pw.Column(
                                  crossAxisAlignment:
                                      pw.CrossAxisAlignment.end,
                                  mainAxisSize: pw.MainAxisSize.min,
                                  children: [
                                    pw.Text(
                                      'for ${firm.displayInvoiceTitle}',
                                      style: smallBold,
                                    ),
                                    pw.SizedBox(height: 14),
                                    pw.Text(
                                      'Authorised Signatory',
                                      style: smallStyle,
                                    ),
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
                child: pw.Text(
                  'Created by ${note.createdBy} • Generated by Accounting & Billing ERP',
                  style: smallStyle.copyWith(
                    fontSize: 6.5,
                    color: PdfColors.grey700,
                  ),
                ),
              ),
            ],
          );
          if (!note.isCancelled) return billBlock;
          return pw.Stack(
            children: [
              pw.Positioned.fill(child: billBlock),
              pw.Center(
                child: pw.Transform.rotate(
                  angle: -0.35,
                  child: pw.Opacity(
                    opacity: 0.10,
                    child: pw.Text(
                      'CANCELLED',
                      style: pw.TextStyle(
                        font: fonts.bold,
                        fontSize: 90,
                        color: PdfColors.red,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
    return pdf.save();
  }

  static pw.TableRow _itemRow(
    int index,
    ErpBillLineItem item,
    pw.TextStyle style,
  ) {
    final rowGst = _round2(item.gstAmount);
    final rowCgst = rowGst > 0 ? _round2(rowGst / 2.0) : 0.0;
    final rowSgst = rowGst > 0 ? _round2(rowGst - rowCgst) : 0.0;
    final rowTotal = _round2(item.taxableAmount + rowCgst + rowSgst);
    return pw.TableRow(
      children: [
        _cell('${index + 1}', style, align: pw.TextAlign.center),
        _cell(
          item.isSchemeFree
              ? '${item.tallyBillDisplayName} (FREE)'
              : item.tallyBillDisplayName,
          style,
        ),
        _cell(item.hsnCode, style, align: pw.TextAlign.center),
        _cell(_gstText(item.gstPercent), style, align: pw.TextAlign.center),
        _cell(_qtyText(item), style, align: pw.TextAlign.center),
        _cell(item.rate.toStringAsFixed(2), style, align: pw.TextAlign.right),
        _cell(
          item.discountPercent > 0
              ? item.discountPercent.toStringAsFixed(1)
              : '',
          style,
          align: pw.TextAlign.center,
        ),
        _cell(
          _inAmountFmt.format(item.taxableAmount),
          style,
          align: pw.TextAlign.right,
        ),
        _cell(_inAmountFmt.format(rowCgst), style, align: pw.TextAlign.right),
        _cell(_inAmountFmt.format(rowSgst), style, align: pw.TextAlign.right),
        _cell(_inAmountFmt.format(rowTotal), style, align: pw.TextAlign.right),
      ],
    );
  }

  static Future<void> printNote(
    BuildContext context,
    DebitCreditNoteModel note,
  ) async {
    try {
      final bytes = await generateNotePdfBytes(note);
      final prefix = note.isCredit ? 'CreditNote' : 'DebitNote';
      final safeNo = note.noteNumber.replaceAll(
        RegExp(r'[^a-zA-Z0-9_-]'),
        '_',
      );
      await Printing.layoutPdf(
        onLayout: (_) async => bytes,
        name: '${prefix}_$safeNo.pdf',
      );
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error printing note PDF: $e')),
        );
      }
    }
  }
}
