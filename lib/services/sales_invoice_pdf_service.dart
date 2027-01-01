import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:provider/provider.dart';

import '../models/erp_billing_models.dart';
import '../models/erp_settings_model.dart';
import '../models/pending_bill_model.dart';
import '../models/shop_model.dart';
import '../providers/auth_provider.dart';
import '../providers/collection_provider.dart';
import '../utils/currency_formatter.dart';
import '../utils/file_download/file_download.dart';
import '../utils/firm_details.dart';
import '../utils/marathi_search_helper.dart';
import '../utils/pdf_devanagari_renderer.dart';
import '../utils/rate_precision.dart';

class SalesInvoicePdfService {
  /// Bill wording and block visibility from ERP > Settings. The provider sets
  /// this whenever the configuration is loaded or saved.
  static ErpPrintSettings printSettings = const ErpPrintSettings();

  /// Optional provider hook returning prior unpaid due bills per sales bill ID.
  static Map<String, List<({String billNumber, double balanceDue})>> Function(
    List<SalesBillModel> bills,
  )?
  previousDuesResolver;

  static String formatPreviousDueLine(
    List<({String billNumber, double balanceDue})> previousDues, {
    bool useRupeeSymbol = true,
  }) {
    if (previousDues.isEmpty) return '';
    final prefix = useRupeeSymbol ? '₹' : 'Rs.';
    final wholeFmt = NumberFormat('#,##,##0', 'en_IN');
    final decFmt = NumberFormat('#,##,##0.##', 'en_IN');
    const maxBills = 4;
    final itemsText = previousDues
        .take(maxBills)
        .map((d) {
          final rounded = (d.balanceDue * 100).round() / 100.0;
          final amt = (rounded - rounded.roundToDouble()).abs() < 0.01
              ? wholeFmt.format(rounded.round())
              : decFmt.format(rounded);
          return 'due $prefix$amt #${d.billNumber}';
        })
        .join(', ');
    final extra = previousDues.length - maxBills;
    return extra > 0
        ? 'Prev Due: $itemsText (+$extra more)'
        : 'Prev Due: $itemsText';
  }

  static String _toEnglish(String raw) {
    return MarathiSearchHelper.toEnglishDisplay(raw).trim();
  }

  static String _toEnglishName(String raw) =>
      MarathiSearchHelper.toEnglishDisplay(raw).trim();

  static List<String> _bilingualNameLines(String raw) {
    final localName = raw.trim();
    if (localName.isEmpty) return const [];

    final englishName = _toEnglishName(localName);
    if (englishName.isEmpty ||
        englishName.toLowerCase() == localName.toLowerCase()) {
      return [localName];
    }
    return [localName, englishName.toUpperCase()];
  }

  static String _bilingualNameDisplay(String raw) =>
      _bilingualNameLines(raw).join(' • ');

  static Future<
    ({pw.Font regular, pw.Font bold, List<pw.Font> fallback, bool isUnicode})
  >
  _loadFontsSafe() async {
    final reg = pw.Font.helvetica();
    final bld = pw.Font.helveticaBold();
    final devanagariData = await rootBundle.load(
      'assets/fonts/NotoSansDevanagari.ttf',
    );
    return (
      regular: reg,
      bold: bld,
      fallback: [pw.Font.ttf(devanagariData)],
      isUnicode: true,
    );
  }

  static final _inAmountFmt = NumberFormat('#,##,##0.00', 'en_IN');

  static double _round2(double val) => (val * 100.0).round() / 100.0;

  static String _formatInvoicePhone(String raw) {
    final digits = raw.replaceAll(RegExp(r'\D'), '');
    return digits.length >= 10
        ? digits.substring(digits.length - 10)
        : raw.trim();
  }

  static Future<Uint8List> generateSalesInvoicePdfBytes(
    SalesBillModel bill, {
    bool twoUpLandscape = true,
    bool singleCopy = false,
    List<({String billNumber, double balanceDue})>? previousDues,
  }) async {
    return generateCombinedSalesInvoicesPdfBytes(
      [bill],
      twoUpLandscape: twoUpLandscape,
      singleCopy: singleCopy,
      previousDuesByBillId: previousDues == null
          ? null
          : {bill.id: previousDues},
    );
  }

  static Future<Uint8List> generateCombinedSalesInvoicesPdfBytes(
    List<SalesBillModel> bills, {
    bool twoUpLandscape = true,
    bool singleCopy = false,
    Map<String, List<({String billNumber, double balanceDue})>>?
    previousDuesByBillId,
  }) async {
    final resolvedPreviousDues =
        previousDuesByBillId ??
        (previousDuesResolver != null
            ? previousDuesResolver!(bills)
            : const <String, List<({String billNumber, double balanceDue})>>{});
    final fonts = await _loadFontsSafe();
    final double buyerMaxW = twoUpLandscape ? 195.0 : 275.0;
    final double primaryFontSize = twoUpLandscape ? 6.4 : 9.5;
    final double secondaryFontSize = twoUpLandscape ? 5.9 : 8.5;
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
    for (final bill in bills) {
      final buyerNameLines = _bilingualNameLines(bill.shopName);
      if (buyerNameLines.isNotEmpty) {
        devanagariSpecs.add((
          text: buyerNameLines.first,
          fontSize: primaryFontSize,
          fontWeight: FontWeight.w700,
          color: Colors.black,
          maxWidthPt: buyerMaxW,
        ));
      }
      if (buyerNameLines.length > 1) {
        devanagariSpecs.add((
          text: buyerNameLines.last,
          fontSize: secondaryFontSize,
          fontWeight: FontWeight.w700,
          color: Colors.black,
          maxWidthPt: buyerMaxW,
        ));
      }
      final buyerAddrEn = _toEnglish(bill.shopAddress).toUpperCase();
      if (buyerAddrEn.isNotEmpty) {
        devanagariSpecs.add((
          text: buyerAddrEn,
          fontSize: secondaryFontSize,
          fontWeight: FontWeight.w400,
          color: Colors.black,
          maxWidthPt: buyerMaxW,
        ));
      }
    }
    final shapedImages = await PdfDevanagariTextRenderer.prerenderAll(
      devanagariSpecs,
    );

    final pdf = pw.Document();
    for (final bill in bills) {
      for (final copyLabel
          in singleCopy
              ? const ['CUSTOMER COPY']
              : const ['CUSTOMER COPY', 'OFFICE COPY']) {
        final pairedCopies = _appendSalesBillPages(
          pdf,
          bill,
          fonts: fonts,
          twoUpLandscape: twoUpLandscape,
          singleCopy: true,
          pairShortCopies: !singleCopy,
          copyLabel: copyLabel,
          shapedImages: shapedImages,
          previousDues: resolvedPreviousDues[bill.id] ?? const [],
        );
        if (pairedCopies) break;
      }
    }
    return pdf.save();
  }

  static bool _appendSalesBillPages(
    pw.Document pdf,
    SalesBillModel bill, {
    required ({
      pw.Font regular,
      pw.Font bold,
      List<pw.Font> fallback,
      bool isUnicode,
    })
    fonts,
    required bool twoUpLandscape,
    bool singleCopy = false,
    bool pairShortCopies = false,
    String copyLabel = 'CUSTOMER COPY',
    Map<String, ShapedPdfTextImage> shapedImages = const {},
    List<({String billNumber, double balanceDue})> previousDues = const [],
  }) {
    if (bill.status == 'Cancelled' || bill.status == 'Reserved') {
      bill = bill.copyWith(
        items: const [],
        subtotal: 0,
        totalGst: 0,
        roundOff: 0,
        grandTotal: 0,
      );
      copyLabel = '${bill.status.toUpperCase()} · $copyLabel';
    }
    final firmInfo = FirmDetailsHelper.getInfo(bill.firm);
    final rupee = fonts.isUnicode ? '₹ ' : 'Rs. ';
    final double usableHeight = twoUpLandscape
        ? (PdfPageFormat.a4.landscape.height - 24.0)
        : (PdfPageFormat.a4.height - 40.0);
    final double copyWidth = twoUpLandscape
        ? ((PdfPageFormat.a4.landscape.width - 24.0 - 18.0) / 2.0)
        : (PdfPageFormat.a4.width - 40.0);

    ({
      pw.TextStyle baseStyle,
      pw.TextStyle boldStyle,
      pw.TextStyle smallStyle,
      pw.TextStyle smallBold,
      pw.TextStyle headerBaseStyle,
      pw.TextStyle headerBoldStyle,
      pw.TextStyle headerSmallStyle,
      pw.TextStyle headerSmallBold,
    })
    stylesFor(
      double contentSize,
      double detailSize, {
      double? headerContentSize,
      double? headerDetailSize,
    }) {
      final headerContent = headerContentSize ?? (twoUpLandscape ? 6.4 : 9.5);
      final headerDetail = headerDetailSize ?? (twoUpLandscape ? 5.9 : 8.5);
      return (
        baseStyle: pw.TextStyle(
          font: fonts.regular,
          fontFallback: fonts.fallback,
          fontSize: contentSize,
        ),
        boldStyle: pw.TextStyle(
          font: fonts.bold,
          fontFallback: fonts.fallback,
          fontSize: contentSize,
          fontWeight: pw.FontWeight.bold,
        ),
        smallStyle: pw.TextStyle(
          font: fonts.regular,
          fontFallback: fonts.fallback,
          fontSize: detailSize,
        ),
        smallBold: pw.TextStyle(
          font: fonts.bold,
          fontFallback: fonts.fallback,
          fontSize: detailSize,
          fontWeight: pw.FontWeight.bold,
        ),
        headerBaseStyle: pw.TextStyle(
          font: fonts.regular,
          fontFallback: fonts.fallback,
          fontSize: headerContent,
        ),
        headerBoldStyle: pw.TextStyle(
          font: fonts.bold,
          fontFallback: fonts.fallback,
          fontSize: headerContent,
          fontWeight: pw.FontWeight.bold,
        ),
        headerSmallStyle: pw.TextStyle(
          font: fonts.regular,
          fontFallback: fonts.fallback,
          fontSize: headerDetail,
        ),
        headerSmallBold: pw.TextStyle(
          font: fonts.bold,
          fontFallback: fonts.fallback,
          fontSize: headerDetail,
          fontWeight: pw.FontWeight.bold,
        ),
      );
    }

    final items = bill.items;
    final bool hideGst = bill.billingType == BillingType.withoutGst;
    final copyTag = twoUpLandscape
        ? 'CUSTOMER COPY'
        : (hideGst ? 'INVOICE' : 'TAX INVOICE');
    final double buyerMaxWidthPt = twoUpLandscape ? 195.0 : 275.0;

    ({
      double contentSize,
      double detailSize,
      double? headerContentSize,
      double? headerDetailSize,
      double rowVertPad,
      bool compactChrome,
      List<int> columnFlex,
      List<({List<ErpBillLineItem> slice, int startIdx, bool isLast})> pages,
    })
    planPages({
      required double contentSize,
      required double detailSize,
      double? headerContentSize,
      double? headerDetailSize,
      required double rowVertPad,
      required bool compactChrome,
    }) {
      final st = stylesFor(
        contentSize,
        detailSize,
        headerContentSize: headerContentSize,
        headerDetailSize: headerDetailSize,
      );
      final prepared = _prepareBillInvoiceData(
        bill: bill,
        rupeePrefix: rupee,
        previousDues: previousDues,
        itemsForFlex: items,
        startIndex: 0,
        showTotals: true,
        compactColumns: compactChrome,
      );

      if (items.isEmpty) {
        return (
          contentSize: contentSize,
          detailSize: detailSize,
          headerContentSize: headerContentSize,
          headerDetailSize: headerDetailSize,
          rowVertPad: rowVertPad,
          compactChrome: compactChrome,
          columnFlex: prepared.columnFlex,
          pages: [
            (slice: const <ErpBillLineItem>[], startIdx: 0, isLast: true),
          ],
        );
      }

      final scratch = pw.Document();
      final scratchFormat = twoUpLandscape
          ? PdfPageFormat.a4.landscape
          : PdfPageFormat.a4;
      final scratchPage = PdfPage(scratch.document, pageFormat: scratchFormat);
      final measureCtx = pw.Context(
        document: scratch.document,
        page: scratchPage,
        canvas: scratchPage.getGraphics(),
      ).inheritFrom(pw.ThemeData.base());

      double measureHeight(pw.Widget w) {
        w.layout(
          measureCtx,
          pw.BoxConstraints(minWidth: copyWidth, maxWidth: copyWidth),
        );
        return w.box!.height;
      }

      final titleH = measureHeight(
        _buildTallyTitleWidget(
          hideGst: hideGst,
          copyTag: copyTag,
          boldStyle: st.headerBoldStyle,
          smallBold: st.headerSmallBold,
        ),
      );
      final upperH = measureHeight(
        _buildTallyUpperInfoWidget(
          bill: bill,
          firmInfo: firmInfo,
          prepared: prepared,
          baseStyle: st.headerBaseStyle,
          boldStyle: st.headerBoldStyle,
          smallStyle: st.headerSmallStyle,
          smallBold: st.headerSmallBold,
          shapedImages: shapedImages,
          buyerMaxWidthPt: buyerMaxWidthPt,
          compactChrome: compactChrome,
          forMeasurement: true,
        ),
      );
      final itemsHeaderH = measureHeight(
        _buildItemsHeaderRow(
          st.smallStyle,
          prepared.columnFlex,
          hideGst: hideGst,
        ),
      );

      final preparedCont = _prepareBillInvoiceData(
        bill: bill,
        rupeePrefix: rupee,
        previousDues: previousDues,
        itemsForFlex: items,
        startIndex: 0,
        showTotals: false,
        compactColumns: compactChrome,
      );
      final footerContH = measureHeight(
        _buildTallyBottomBlock(
          bill: bill,
          firmInfo: firmInfo,
          prepared: preparedCont,
          showTotals: false,
          smallStyle: st.smallStyle,
          boldStyle: st.boldStyle,
          smallBold: st.smallBold,
          columnFlex: prepared.columnFlex,
          compactChrome: compactChrome,
        ),
      );
      final footerFinalH = measureHeight(
        _buildTallyBottomBlock(
          bill: bill,
          firmInfo: firmInfo,
          prepared: prepared,
          showTotals: true,
          smallStyle: st.smallStyle,
          boldStyle: st.boldStyle,
          smallBold: st.smallBold,
          columnFlex: prepared.columnFlex,
          compactChrome: compactChrome,
        ),
      );
      final double roundOffExtraH = prepared.roundOff.abs() > 0.001
          ? measureHeight(
              _buildRoundOffBottomRow(
                leftLabel: prepared.roundOff < 0 ? 'Less :' : 'Add :',
                val: prepared.roundOffText,
                smallStyle: st.smallStyle,
                style: st.boldStyle,
                columnFlex: prepared.columnFlex,
              ),
            ) +
            2.0
          : 0.0;

      // Frame borders (2pt) + vertical gaps (4pt) + safety slack (6pt) ensure
      // dynamic chunks never clip or overflow on any item combination.
      const double frameOverhead = 12.0;
      final double availCont =
          (usableHeight - titleH - upperH - itemsHeaderH - footerContH - frameOverhead)
              .clamp(60.0, usableHeight);
      final double availFinal =
          (usableHeight -
                  titleH -
                  upperH -
                  itemsHeaderH -
                  footerFinalH -
                  roundOffExtraH -
                  frameOverhead)
              .clamp(60.0, usableHeight);

      final rowPadding = pw.EdgeInsets.symmetric(
        horizontal: 1.5,
        vertical: rowVertPad,
      );
      final rowHeights = <double>[
        for (int i = 0; i < items.length; i++)
          measureHeight(
            _buildItemRow(
              slNo: i + 1,
              item: items[i],
              smallStyle: st.smallStyle,
              boldStyle: st.boldStyle,
              columnFlex: prepared.columnFlex,
              hideGst: hideGst,
              rowPadding: rowPadding,
            ),
          ),
      ];

      final plannedPages =
          <({List<ErpBillLineItem> slice, int startIdx, bool isLast})>[];
      int offset = 0;
      while (offset < items.length) {
        double remSum = 0.0;
        for (int i = offset; i < items.length; i++) {
          remSum += rowHeights[i];
        }
        if (remSum <= availFinal) {
          plannedPages.add((
            slice: items.sublist(offset),
            startIdx: offset,
            isLast: true,
          ));
          break;
        }

        double used = 0.0;
        int end = offset;
        while (end < items.length) {
          final h = rowHeights[end];
          if (end > offset && used + h > availCont) break;
          used += h;
          end++;
        }
        if (end >= items.length && remSum > availFinal && end - 1 > offset) {
          end--;
        }
        plannedPages.add((
          slice: items.sublist(offset, end),
          startIdx: offset,
          isLast: end >= items.length,
        ));
        offset = end;
      }

      return (
        contentSize: contentSize,
        detailSize: detailSize,
        headerContentSize: headerContentSize,
        headerDetailSize: headerDetailSize,
        rowVertPad: rowVertPad,
        compactChrome: compactChrome,
        columnFlex: prepared.columnFlex,
        pages: plannedPages,
      );
    }

    var plan = planPages(
      contentSize: twoUpLandscape ? 6.4 : 9.5,
      detailSize: twoUpLandscape ? 5.9 : 8.5,
      rowVertPad: 1.5,
      compactChrome: false,
    );
    if (twoUpLandscape) {
      if (items.length > 14 && plan.pages.length > 1) {
        final compactPlan = planPages(
          contentSize: 6.1,
          detailSize: 5.7,
          rowVertPad: 0.95,
          compactChrome: true,
        );
        if (compactPlan.pages.length <= plan.pages.length) {
          plan = compactPlan;
        }
      }
      // When Single Copy uses 2-Up Landscape (Left = first chunk, Right = serial
      // continuation on the SAME sheet), fit up to ~54 items onto 1 sheet if 2
      // slots barely overflowed onto a 3rd slot.
      if (singleCopy && plan.pages.length > 2) {
        final singleSheetPlan = planPages(
          contentSize: 5.7,
          detailSize: 5.3,
          headerContentSize: 5.9,
          headerDetailSize: 5.4,
          rowVertPad: 0.7,
          compactChrome: true,
        );
        if (singleSheetPlan.pages.length < plan.pages.length) {
          plan = singleSheetPlan;
        }
      }
    } else if (plan.pages.length > 1) {
      const a4SinglePagePresets = <
          ({
            double content,
            double detail,
            double hContent,
            double hDetail,
            double pad,
          })>[
        (content: 8.8, detail: 8.0, hContent: 8.6, hDetail: 7.8, pad: 1.0),
        (content: 8.1, detail: 7.4, hContent: 8.0, hDetail: 7.2, pad: 0.75),
        (content: 7.5, detail: 6.9, hContent: 7.4, hDetail: 6.7, pad: 0.55),
        (content: 6.9, detail: 6.3, hContent: 6.9, hDetail: 6.2, pad: 0.4),
        (content: 6.3, detail: 5.8, hContent: 6.4, hDetail: 5.8, pad: 0.3),
      ];
      for (final preset in a4SinglePagePresets) {
        final candidate = planPages(
          contentSize: preset.content,
          detailSize: preset.detail,
          headerContentSize: preset.hContent,
          headerDetailSize: preset.hDetail,
          rowVertPad: preset.pad,
          compactChrome: true,
        );
        if (candidate.pages.length < plan.pages.length) {
          plan = candidate;
        }
        if (plan.pages.length == 1) break;
      }
    }

    final st = stylesFor(
      plan.contentSize,
      plan.detailSize,
      headerContentSize: plan.headerContentSize,
      headerDetailSize: plan.headerDetailSize,
    );
    final rowPadding = pw.EdgeInsets.symmetric(
      horizontal: 1.5,
      vertical: plan.rowVertPad,
    );

    final pairedCopies =
        twoUpLandscape && pairShortCopies && plan.pages.length == 1;
    if (twoUpLandscape && singleCopy && !pairedCopies) {
      for (int i = 0; i < plan.pages.length; i += 2) {
        final leftChunk = plan.pages[i];
        final rightChunk = (i + 1 < plan.pages.length)
            ? plan.pages[i + 1]
            : null;
        final String leftTag = plan.pages.length == 1
            ? copyLabel
            : '$copyLabel · ${i + 1}/${plan.pages.length}';
        final String rightTag = '$copyLabel · ${i + 2}/${plan.pages.length}';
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
                    copyTag: leftTag,
                    itemsSlice: leftChunk.slice,
                    startIndex: leftChunk.startIdx,
                    showTotals: leftChunk.isLast,
                    continuationText: rightChunk != null
                        ? 'Continued on right ->'
                        : 'Continued on next page',
                    baseStyle: st.baseStyle,
                    boldStyle: st.boldStyle,
                    smallStyle: st.smallStyle,
                    smallBold: st.smallBold,
                    headerBaseStyle: st.headerBaseStyle,
                    headerBoldStyle: st.headerBoldStyle,
                    headerSmallStyle: st.headerSmallStyle,
                    headerSmallBold: st.headerSmallBold,
                    rupeePrefix: rupee,
                    shapedImages: shapedImages,
                    buyerMaxWidthPt: 195.0,
                    previousDues: previousDues,
                    columnFlexOverride: plan.columnFlex,
                    rowPadding: rowPadding,
                    compactChrome: plan.compactChrome,
                  ),
                ),
                _buildCenterCutLine(
                  st.headerSmallStyle,
                  label: rightChunk != null ? 'CONT' : 'CUT',
                ),
                pw.Expanded(
                  child: rightChunk == null
                      ? pw.SizedBox()
                      : _buildTallyInvoiceCopy(
                          bill: bill,
                          firmInfo: firmInfo,
                          copyTag: rightTag,
                          itemsSlice: rightChunk.slice,
                          startIndex: rightChunk.startIdx,
                          showTotals: rightChunk.isLast,
                          continuationText: 'Continued on next page',
                          baseStyle: st.baseStyle,
                          boldStyle: st.boldStyle,
                          smallStyle: st.smallStyle,
                          smallBold: st.smallBold,
                          headerBaseStyle: st.headerBaseStyle,
                          headerBoldStyle: st.headerBoldStyle,
                          headerSmallStyle: st.headerSmallStyle,
                          headerSmallBold: st.headerSmallBold,
                          rupeePrefix: rupee,
                          shapedImages: shapedImages,
                          buyerMaxWidthPt: 195.0,
                          previousDues: previousDues,
                          columnFlexOverride: plan.columnFlex,
                          rowPadding: rowPadding,
                          compactChrome: plan.compactChrome,
                        ),
                ),
              ],
            ),
          ),
        );
      }
      return false;
    }

    for (final pageChunk in plan.pages) {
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
                    copyTag: copyLabel,
                    itemsSlice: pageChunk.slice,
                    startIndex: pageChunk.startIdx,
                    showTotals: pageChunk.isLast,
                    baseStyle: st.baseStyle,
                    boldStyle: st.boldStyle,
                    smallStyle: st.smallStyle,
                    smallBold: st.smallBold,
                    headerBaseStyle: st.headerBaseStyle,
                    headerBoldStyle: st.headerBoldStyle,
                    headerSmallStyle: st.headerSmallStyle,
                    headerSmallBold: st.headerSmallBold,
                    rupeePrefix: rupee,
                    shapedImages: shapedImages,
                    buyerMaxWidthPt: 195.0,
                    previousDues: previousDues,
                    columnFlexOverride: plan.columnFlex,
                    rowPadding: rowPadding,
                    compactChrome: plan.compactChrome,
                  ),
                ),
                _buildCenterCutLine(st.headerSmallStyle),
                pw.Expanded(
                  child: _buildTallyInvoiceCopy(
                    bill: bill,
                    firmInfo: firmInfo,
                    copyTag: copyLabel.replaceAll(
                      'CUSTOMER COPY',
                      'OFFICE COPY',
                    ),
                    itemsSlice: pageChunk.slice,
                    startIndex: pageChunk.startIdx,
                    showTotals: pageChunk.isLast,
                    baseStyle: st.baseStyle,
                    boldStyle: st.boldStyle,
                    smallStyle: st.smallStyle,
                    smallBold: st.smallBold,
                    headerBaseStyle: st.headerBaseStyle,
                    headerBoldStyle: st.headerBoldStyle,
                    headerSmallStyle: st.headerSmallStyle,
                    headerSmallBold: st.headerSmallBold,
                    rupeePrefix: rupee,
                    shapedImages: shapedImages,
                    buyerMaxWidthPt: 195.0,
                    previousDues: previousDues,
                    columnFlexOverride: plan.columnFlex,
                    rowPadding: rowPadding,
                    compactChrome: plan.compactChrome,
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
              copyTag: copyLabel,
              itemsSlice: pageChunk.slice,
              startIndex: pageChunk.startIdx,
              showTotals: pageChunk.isLast,
              baseStyle: st.baseStyle,
              boldStyle: st.boldStyle,
              smallStyle: st.smallStyle,
              smallBold: st.smallBold,
              headerBaseStyle: st.headerBaseStyle,
              headerBoldStyle: st.headerBoldStyle,
              headerSmallStyle: st.headerSmallStyle,
              headerSmallBold: st.headerSmallBold,
              rupeePrefix: rupee,
              shapedImages: shapedImages,
              buyerMaxWidthPt: 275.0,
              previousDues: previousDues,
              columnFlexOverride: plan.columnFlex,
              rowPadding: rowPadding,
              compactChrome: plan.compactChrome,
            ),
          ),
        );
      }
    }
    return pairedCopies;
  }

  static pw.Widget _buildCenterCutLine(
    pw.TextStyle smallStyle, {
    String label = 'CUT',
  }) {
    return pw.Container(
      width: 14,
      margin: const pw.EdgeInsets.symmetric(horizontal: 2),
      child: pw.Column(
        children: [
          pw.Text(
            label,
            style: smallStyle.copyWith(fontSize: 4.5, color: PdfColors.grey600),
          ),
          pw.SizedBox(height: 2),
          pw.Expanded(
            child: pw.Column(
              mainAxisAlignment: pw.MainAxisAlignment.spaceEvenly,
              children: List.generate(
                36,
                (_) => pw.Container(
                  width: 0.6,
                  height: 6,
                  color: PdfColors.grey500,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  static double _effectiveInvoiceUnitRate(
    ErpBillLineItem item, {
    required bool hideGst,
  }) {
    if (!hideGst || item.isSchemeFree || item.rate <= 0) return item.rate;
    final rawIncl =
        item.rate * (1.0 + item.gstPercent.clamp(0.0, 40.0) / 100.0);
    final rounded2 = _round2(rawIncl);
    if (rawIncl >= 1.0 && (rawIncl - rounded2).abs() < 0.003) {
      return rounded2;
    }
    return RatePrecision.round(rawIncl);
  }

  static ({
    bool hideGst,
    String prevDueLine,
    String dateStr,
    double roundOff,
    String roundOffText,
    String primaryUnit,
    String words,
    List<String> buyerNameLines,
    String buyerAddrEn,
    String routeEn,
    String salesmanEn,
    String salesmanPhone,
    String taxableText,
    String cgstText,
    String sgstText,
    String grandText,
    List<int> columnFlex,
  })
  _prepareBillInvoiceData({
    required SalesBillModel bill,
    required String rupeePrefix,
    required List<({String billNumber, double balanceDue})> previousDues,
    required List<ErpBillLineItem> itemsForFlex,
    required int startIndex,
    required bool showTotals,
    required bool compactColumns,
  }) {
    final bool hideGst = bill.billingType == BillingType.withoutGst;
    final prevDueLine = formatPreviousDueLine(previousDues);
    final dateStr = DateFormat('dd-MMM-yy').format(bill.billDate);
    final taxableSub = _round2(bill.subtotal);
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
    final buyerNameLines = _bilingualNameLines(bill.shopName);
    final String buyerAddrEn = _toEnglish(bill.shopAddress).toUpperCase();
    final String routeEn = _toEnglishName(bill.routeName);
    final name = bill.salesmanName.trim();
    final String salesmanEn =
        name.isEmpty ||
            RegExp(
              r'^(billing(?:\s*\d+)?|office staff|super admin)$',
              caseSensitive: false,
            ).hasMatch(name)
        ? '-'
        : _toEnglish(name);
    final String salesmanPhone = _formatInvoicePhone(bill.salesmanPhone);
    final taxableText = showTotals ? _inAmountFmt.format(taxableSub) : '';
    final cgstText = showTotals ? _inAmountFmt.format(cgstAmt) : '';
    final sgstText = showTotals ? _inAmountFmt.format(sgstAmt) : '';
    final grandText = showTotals
        ? '$rupeePrefix${_inAmountFmt.format(grand)}'
        : 'Contd...';
    final columnFlex = _columnFlexForItems(
      items: itemsForFlex,
      startIndex: startIndex,
      totalUnits: bill.totalUnits,
      unitLabel: primaryUnit,
      totalTexts: hideGst
          ? [grandText]
          : [taxableText, cgstText, sgstText, grandText],
      roundOffText: showTotals ? roundOffText : '',
      hideGst: hideGst,
      compact: compactColumns,
    );
    return (
      hideGst: hideGst,
      prevDueLine: prevDueLine,
      dateStr: dateStr,
      roundOff: roundOff,
      roundOffText: roundOffText,
      primaryUnit: primaryUnit,
      words: words,
      buyerNameLines: buyerNameLines,
      buyerAddrEn: buyerAddrEn,
      routeEn: routeEn,
      salesmanEn: salesmanEn,
      salesmanPhone: salesmanPhone,
      taxableText: taxableText,
      cgstText: cgstText,
      sgstText: sgstText,
      grandText: grandText,
      columnFlex: columnFlex,
    );
  }

  static pw.Widget _buildTallyTitleWidget({
    required bool hideGst,
    required String copyTag,
    required pw.TextStyle boldStyle,
    required pw.TextStyle smallBold,
  }) {
    return pw.Stack(
      alignment: pw.Alignment.center,
      children: [
        pw.Center(
          child: pw.Text(
            hideGst ? 'Invoice' : 'Tax Invoice',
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
    );
  }

  static pw.Widget _buildMeasuredDevanagariText(
    String text, {
    required pw.TextStyle style,
    required Map<String, ShapedPdfTextImage> shapedImages,
    required double maxWidthPt,
    required bool forMeasurement,
  }) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return pw.SizedBox.shrink();
    if (!forMeasurement) {
      return PdfDevanagariTextRenderer.buildPdfText(
        trimmed,
        style: style,
        shapedImages: shapedImages,
        maxWidthPt: maxWidthPt,
      );
    }
    final fontSize = style.fontSize ?? 5.5;
    final weight = style.fontWeight == pw.FontWeight.bold
        ? FontWeight.w700
        : FontWeight.w400;
    final key = PdfDevanagariTextRenderer.cacheKey(
      trimmed,
      fontSize: fontSize,
      fontWeight: weight,
      maxWidthPt: maxWidthPt,
    );
    final shaped = shapedImages[key];
    if (shaped != null) {
      return pw.SizedBox(width: shaped.widthPt, height: shaped.heightPt);
    }
    return pw.Text(trimmed, style: style);
  }

  static pw.Widget _buildTallyUpperInfoWidget({
    required SalesBillModel bill,
    required FirmBankInfo firmInfo,
    required dynamic prepared,
    required pw.TextStyle baseStyle,
    required pw.TextStyle boldStyle,
    required pw.TextStyle smallStyle,
    required pw.TextStyle smallBold,
    required Map<String, ShapedPdfTextImage> shapedImages,
    required double buyerMaxWidthPt,
    required bool compactChrome,
    bool forMeasurement = false,
  }) {
    final bool hideGst = prepared.hideGst as bool;
    final String dateStr = prepared.dateStr as String;
    final List<String> buyerNameLines =
        prepared.buyerNameLines as List<String>;
    final String buyerAddrEn = prepared.buyerAddrEn as String;
    final String routeEn = prepared.routeEn as String;
    final String salesmanEn = prepared.salesmanEn as String;
    final String salesmanPhone = prepared.salesmanPhone as String;
    final double cellVertPad = compactChrome ? 1.8 : 3.0;
    final double metaVertTop = compactChrome ? 0.9 : 1.5;
    final double metaVertBottom = compactChrome ? 1.1 : 2.0;

    return pw.Table(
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
            pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.stretch,
              children: [
                pw.Container(
                  padding: pw.EdgeInsets.fromLTRB(
                    4,
                    cellVertPad,
                    4,
                    cellVertPad,
                  ),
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
                      if (!hideGst && firmInfo.gstin.isNotEmpty)
                        pw.Text(
                          'GSTIN/UIN: ${firmInfo.gstin}',
                          style: smallStyle,
                        ),
                      pw.Text(
                        hideGst
                            ? 'State Name : ${firmInfo.stateName}'
                            : 'State Name : ${firmInfo.stateName}, Code : ${firmInfo.stateCode}',
                        style: smallStyle,
                      ),
                      if (firmInfo.email.isNotEmpty)
                        pw.Text(
                          'E-Mail : ${firmInfo.email}',
                          style: smallStyle,
                        ),
                      if (firmInfo.mobileNumber.isNotEmpty)
                        pw.Text(
                          'Mob: ${_formatInvoicePhone(firmInfo.mobileNumber)}',
                          style: smallBold,
                        ),
                    ],
                  ),
                ),
                pw.Container(
                  padding: pw.EdgeInsets.fromLTRB(
                    4,
                    cellVertPad,
                    4,
                    compactChrome ? 2.0 : 4.0,
                  ),
                  child: pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      pw.Text('Buyer (Bill to)', style: smallStyle),
                      if (buyerNameLines.isNotEmpty)
                        _buildMeasuredDevanagariText(
                          buyerNameLines.first,
                          style: boldStyle,
                          shapedImages: shapedImages,
                          maxWidthPt: buyerMaxWidthPt,
                          forMeasurement: forMeasurement,
                        ),
                      if (buyerNameLines.length > 1)
                        _buildMeasuredDevanagariText(
                          buyerNameLines.last,
                          style: smallBold,
                          shapedImages: shapedImages,
                          maxWidthPt: buyerMaxWidthPt,
                          forMeasurement: forMeasurement,
                        ),
                      if (!hideGst)
                        pw.Text(
                          'GSTIN/UIN: ${bill.billingType.buyerGstDisplay(bill.buyerGstin)}',
                          style: smallStyle,
                        ),
                      if (buyerAddrEn.isNotEmpty)
                        _buildMeasuredDevanagariText(
                          buyerAddrEn,
                          style: smallStyle,
                          shapedImages: shapedImages,
                          maxWidthPt: buyerMaxWidthPt,
                          forMeasurement: forMeasurement,
                        ),
                      if (bill.shopMobile.trim().isNotEmpty)
                        pw.Text(
                          'Mob: ${bill.shopMobile.trim()}',
                          style: smallStyle,
                        ),
                      pw.Text(
                        hideGst
                            ? 'State Name : Maharashtra'
                            : 'State Name : Maharashtra, Code : 27',
                        style: smallStyle,
                      ),
                    ],
                  ),
                ),
              ],
            ),
            pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.stretch,
              children: [
                _metaPair(
                  'Invoice No.',
                  bill.billNumber,
                  'Dated',
                  dateStr,
                  smallStyle,
                  boldStyle,
                  topPad: metaVertTop,
                  bottomPad: metaVertBottom,
                ),
                _metaPair(
                  'Delivery Note',
                  '',
                  'Mode/Terms of Payment',
                  'Credit / Cash',
                  smallStyle,
                  baseStyle,
                  topPad: metaVertTop,
                  bottomPad: metaVertBottom,
                ),
                _metaPair(
                  'Reference No. & Date.',
                  bill.orderNumber ?? '',
                  'Other References',
                  routeEn,
                  smallStyle,
                  baseStyle,
                  topPad: metaVertTop,
                  bottomPad: metaVertBottom,
                ),
                _metaPair(
                  "Buyer's Order No.",
                  bill.orderNumber ?? '',
                  'Dated',
                  bill.orderNumber != null ? dateStr : '',
                  smallStyle,
                  baseStyle,
                  topPad: metaVertTop,
                  bottomPad: metaVertBottom,
                ),
                _metaPair(
                  'Dispatch Doc No.',
                  '',
                  'Delivery Note Date',
                  dateStr,
                  smallStyle,
                  baseStyle,
                  topPad: metaVertTop,
                  bottomPad: metaVertBottom,
                ),
                _metaPair(
                  'Salesman',
                  salesmanEn,
                  'Destination',
                  routeEn,
                  smallStyle,
                  boldStyle,
                  v1Subtext: salesmanEn != '-' && salesmanPhone.isNotEmpty
                      ? 'Mob: $salesmanPhone' : null,
                  topPad: metaVertTop,
                  bottomPad: metaVertBottom,
                ),
                if (printSettings.showTerms)
                  pw.Padding(
                    padding: pw.EdgeInsets.fromLTRB(
                      4,
                      compactChrome ? 1.0 : 2.0,
                      4,
                      compactChrome ? 1.5 : 3.0,
                    ),
                    child: pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.start,
                      children: [
                        pw.Text('Terms of Delivery', style: smallStyle),
                        if (bill.notes != null && bill.notes!.trim().isNotEmpty)
                          pw.Text(
                            _toEnglish(bill.notes!.trim()),
                            style: baseStyle,
                          )
                        else if (printSettings.defaultTerms.trim().isNotEmpty)
                          pw.Text(
                            _toEnglish(printSettings.defaultTerms.trim()),
                            style: baseStyle,
                          ),
                      ],
                    ),
                  ),
              ],
            ),
          ],
        ),
      ],
    );
  }

  static pw.Widget _buildTallyBottomBlock({
    required SalesBillModel bill,
    required FirmBankInfo firmInfo,
    required dynamic prepared,
    required bool showTotals,
    required pw.TextStyle smallStyle,
    required pw.TextStyle boldStyle,
    required pw.TextStyle smallBold,
    required List<int> columnFlex,
    required bool compactChrome,
  }) {
    final bool hideGst = prepared.hideGst as bool;
    final String primaryUnit = prepared.primaryUnit as String;
    final String taxableText = prepared.taxableText as String;
    final String cgstText = prepared.cgstText as String;
    final String sgstText = prepared.sgstText as String;
    final String grandText = prepared.grandText as String;
    final String words = prepared.words as String;
    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.stretch,
      mainAxisSize: pw.MainAxisSize.min,
      children: [
        _buildTotalFooterRow(
          totalUnits: bill.totalUnits,
          unitLabel: primaryUnit,
          taxableText: taxableText,
          cgstText: cgstText,
          sgstText: sgstText,
          grandText: grandText,
          smallStyle: smallStyle,
          boldStyle: boldStyle,
          columnFlex: columnFlex,
          hideGst: hideGst,
        ),
        pw.Padding(
          padding: pw.EdgeInsets.fromLTRB(
            4,
            compactChrome ? 1.0 : 2.0,
            4,
            compactChrome ? 1.0 : 2.0,
          ),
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
          padding: pw.EdgeInsets.fromLTRB(4, 0, 4, compactChrome ? 1.5 : 3.0),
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
                  padding: pw.EdgeInsets.fromLTRB(
                    4,
                    compactChrome ? 1.0 : 2.0,
                    4,
                    compactChrome ? 1.5 : 3.0,
                  ),
                  child: pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    mainAxisSize: pw.MainAxisSize.min,
                    children: [
                      if (printSettings.showDeclaration) ...[
                        pw.Text(
                          'Declaration',
                          style: smallStyle.copyWith(
                            decoration: pw.TextDecoration.underline,
                          ),
                        ),
                        pw.Text(
                          printSettings.declarationText.trim().isEmpty
                              ? const ErpPrintSettings().declarationText
                              : printSettings.declarationText.trim(),
                          style: smallStyle,
                        ),
                      ],
                    ],
                  ),
                ),
                pw.Container(
                  padding: pw.EdgeInsets.fromLTRB(
                    4,
                    compactChrome ? 1.5 : 3.0,
                    4,
                    compactChrome ? 1.5 : 3.0,
                  ),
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
                      pw.Text(
                        'for ${firmInfo.displayInvoiceTitle}',
                        style: smallBold,
                      ),
                      if (printSettings.showSignature) ...[
                        pw.SizedBox(height: compactChrome ? 9.0 : 14.0),
                        pw.Text(
                          printSettings.signatureLabel.trim().isEmpty
                              ? const ErpPrintSettings().signatureLabel
                              : printSettings.signatureLabel.trim(),
                          style: smallStyle,
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ],
        ),
        if (printSettings.showFooter)
          pw.Padding(
            padding: const pw.EdgeInsets.only(top: 2),
            child: pw.Center(
              child: pw.Text(
                printSettings.footerText.trim().isEmpty
                    ? const ErpPrintSettings().footerText
                    : printSettings.footerText.trim(),
                style: smallStyle,
              ),
            ),
          ),
      ],
    );
  }

  static pw.Widget _buildTallyInvoiceCopy({
    required SalesBillModel bill,
    required FirmBankInfo firmInfo,
    required String copyTag,
    required List<ErpBillLineItem> itemsSlice,
    required int startIndex,
    required bool showTotals,
    String continuationText = 'Continued on next page',
    required pw.TextStyle baseStyle,
    required pw.TextStyle boldStyle,
    required pw.TextStyle smallStyle,
    required pw.TextStyle smallBold,
    required String rupeePrefix,
    pw.TextStyle? headerBaseStyle,
    pw.TextStyle? headerBoldStyle,
    pw.TextStyle? headerSmallStyle,
    pw.TextStyle? headerSmallBold,
    Map<String, ShapedPdfTextImage> shapedImages = const {},
    double buyerMaxWidthPt = 195.0,
    List<({String billNumber, double balanceDue})> previousDues = const [],
    List<int>? columnFlexOverride,
    pw.EdgeInsets rowPadding = const pw.EdgeInsets.symmetric(
      horizontal: 1.5,
      vertical: 1.5,
    ),
    bool compactChrome = false,
  }) {
    final prepared = _prepareBillInvoiceData(
      bill: bill,
      rupeePrefix: rupeePrefix,
      previousDues: previousDues,
      itemsForFlex: itemsSlice,
      startIndex: startIndex,
      showTotals: showTotals,
      compactColumns: compactChrome,
    );
    final bool hideGst = prepared.hideGst;
    final double roundOff = prepared.roundOff;
    final String roundOffText = prepared.roundOffText;
    final columnFlex = columnFlexOverride ?? prepared.columnFlex;
    final hBase = headerBaseStyle ?? baseStyle;
    final hBold = headerBoldStyle ?? boldStyle;
    final hSmall = headerSmallStyle ?? smallStyle;
    final hSmallBold = headerSmallBold ?? smallBold;

    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.stretch,
      children: [
        _buildTallyTitleWidget(
          hideGst: hideGst,
          copyTag: copyTag,
          boldStyle: hBold,
          smallBold: hSmallBold,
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
                _buildTallyUpperInfoWidget(
                  bill: bill,
                  firmInfo: firmInfo,
                  prepared: prepared,
                  baseStyle: hBase,
                  boldStyle: hBold,
                  smallStyle: hSmall,
                  smallBold: hSmallBold,
                  shapedImages: shapedImages,
                  buyerMaxWidthPt: buyerMaxWidthPt,
                  compactChrome: compactChrome,
                ),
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
                        _buildItemsHeaderRow(
                          smallStyle,
                          columnFlex,
                          hideGst: hideGst,
                        ),
                        pw.Expanded(
                          child: pw.Stack(
                            children: [
                              pw.Positioned.fill(
                                child: _buildVerticalGridLines(columnFlex),
                              ),
                              pw.Column(
                                crossAxisAlignment:
                                    pw.CrossAxisAlignment.stretch,
                                children: [
                                  for (int i = 0; i < itemsSlice.length; i++)
                                    _buildItemRow(
                                      slNo: startIndex + i + 1,
                                      item: itemsSlice[i],
                                      smallStyle: smallStyle,
                                      boldStyle: boldStyle,
                                      columnFlex: columnFlex,
                                      hideGst: hideGst,
                                      rowPadding: rowPadding,
                                    ),
                                  pw.Spacer(),
                                  if (showTotals && roundOff.abs() > 0.001) ...[
                                    _buildRoundOffBottomRow(
                                      leftLabel: roundOff < 0
                                          ? 'Less :'
                                          : 'Add :',
                                      val: roundOffText,
                                      smallStyle: smallStyle,
                                      style: boldStyle,
                                      columnFlex: columnFlex,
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
                _buildTotalFooterRow(
                  totalUnits: bill.totalUnits,
                  unitLabel: prepared.primaryUnit,
                  taxableText: prepared.taxableText,
                  cgstText: prepared.cgstText,
                  sgstText: prepared.sgstText,
                  grandText: prepared.grandText,
                  smallStyle: smallStyle,
                  boldStyle: boldStyle,
                  columnFlex: columnFlex,
                  hideGst: hideGst,
                ),
                pw.Padding(
                  padding: pw.EdgeInsets.fromLTRB(
                    4,
                    compactChrome ? 1.0 : 2.0,
                    4,
                    compactChrome ? 1.0 : 2.0,
                  ),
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
                  padding: pw.EdgeInsets.fromLTRB(
                    4,
                    0,
                    4,
                    compactChrome ? 1.5 : 3.0,
                  ),
                  child: pw.Text(
                    showTotals ? prepared.words : continuationText,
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
                          padding: pw.EdgeInsets.fromLTRB(
                            4,
                            compactChrome ? 1.0 : 2.0,
                            4,
                            compactChrome ? 1.5 : 3.0,
                          ),
                          child: pw.Column(
                            crossAxisAlignment: pw.CrossAxisAlignment.start,
                            mainAxisSize: pw.MainAxisSize.min,
                            children: [
                              if (printSettings.showDeclaration) ...[
                                pw.Text(
                                  'Declaration',
                                  style: smallStyle.copyWith(
                                    decoration: pw.TextDecoration.underline,
                                  ),
                                ),
                                pw.Text(
                                  printSettings.declarationText.trim().isEmpty
                                      ? const ErpPrintSettings().declarationText
                                      : printSettings.declarationText.trim(),
                                  style: smallStyle,
                                ),
                              ],
                            ],
                          ),
                        ),
                        pw.Container(
                          padding: pw.EdgeInsets.fromLTRB(
                            4,
                            compactChrome ? 1.5 : 3.0,
                            4,
                            compactChrome ? 1.5 : 3.0,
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
                            crossAxisAlignment: pw.CrossAxisAlignment.end,
                            mainAxisSize: pw.MainAxisSize.min,
                            children: [
                              pw.Text(
                                'for ${firmInfo.displayInvoiceTitle}',
                                style: smallBold,
                              ),
                              if (printSettings.showSignature) ...[
                                pw.SizedBox(height: compactChrome ? 9.0 : 14.0),
                                pw.Text(
                                  printSettings.signatureLabel.trim().isEmpty
                                      ? const ErpPrintSettings().signatureLabel
                                      : printSettings.signatureLabel.trim(),
                                  style: smallStyle,
                                ),
                              ],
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
        if (printSettings.showFooter)
          pw.Center(
            child: pw.Text(
              printSettings.footerText.trim().isEmpty
                  ? const ErpPrintSettings().footerText
                  : printSettings.footerText.trim(),
              style: smallStyle,
            ),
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
    pw.TextStyle valStyle, {
    String? v1Subtext,
    double topPad = 1.5,
    double bottomPad = 2.0,
  }) {
    return pw.Container(
      decoration: const pw.BoxDecoration(
        border: pw.Border(
          bottom: pw.BorderSide(color: PdfColors.black, width: 0.5),
        ),
      ),
      child: pw.Row(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Expanded(
            child: pw.Container(
              padding: pw.EdgeInsets.fromLTRB(3, topPad, 3, bottomPad),
              decoration: const pw.BoxDecoration(
                border: pw.Border(
                  right: pw.BorderSide(color: PdfColors.black, width: 0.5),
                ),
              ),
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Text(l1, style: labelStyle),
                  pw.Text(v1.isEmpty ? ' ' : v1, style: valStyle, maxLines: 1),
                  if (v1Subtext != null && v1Subtext.isNotEmpty)
                    pw.Text(v1Subtext, style: labelStyle, maxLines: 1),
                ],
              ),
            ),
          ),
          pw.Expanded(
            child: pw.Padding(
              padding: pw.EdgeInsets.fromLTRB(3, topPad, 3, bottomPad),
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

  static List<int> _columnFlexForItems({
    required List<ErpBillLineItem> items,
    required int startIndex,
    required int totalUnits,
    required String unitLabel,
    required List<String> totalTexts,
    required String roundOffText,
    bool hideGst = false,
    bool compact = false,
  }) {
    if (hideGst) {
      final widest = [
        'Sl'.length,
        'Description of Goods'.length,
        'Qty'.length,
        'Rate'.length,
        'Disc%'.length,
        'Total Amt'.length,
      ];

      void record(int column, String value) {
        final length = value.trim().length;
        if (length > widest[column]) widest[column] = length;
      }

      for (var i = 0; i < items.length; i++) {
        final item = items[i];
        record(0, '${startIndex + i + 1}');
        record(1, _toEnglish(item.tallyBillDisplayNameWithBatch));
        record(2, '${item.totalUnits} ${item.unit.toUpperCase()}');
        final unitsPerCase = item.safeUnitsPerCase;
        final caseCount = unitsPerCase > 0
            ? item.totalUnits ~/ unitsPerCase
            : item.cases;
        final remainingUnits = unitsPerCase > 0
            ? item.totalUnits % unitsPerCase
            : item.units;
        if (caseCount > 0) {
          record(
            2,
            remainingUnits > 0
                ? '($caseCount cv + $remainingUnits)'
                : '($caseCount cv)',
          );
        }
        record(
          3,
          RatePrecision.format(_effectiveInvoiceUnitRate(item, hideGst: true)),
        );
        record(
          4,
          item.discountPercent > 0
              ? _formatDiscPercent(item.discountPercent)
              : '',
        );
        final rowGst = _round2(item.gstAmount);
        final rowCgst = rowGst > 0 ? _round2(rowGst / 2.0) : 0.0;
        final rowSgst = rowGst > 0 ? _round2(rowGst - rowCgst) : 0.0;
        record(5, _inAmountFmt.format(item.taxableAmount + rowCgst + rowSgst));
      }

      record(2, '$totalUnits $unitLabel');
      if (totalTexts.isNotEmpty) {
        record(5, totalTexts.first);
      }
      record(5, roundOffText);

      const minWidths = [3, 24, 10, 8, 5, 14];
      const maxWidths = [7, 46, 16, 13, 9, 24];
      return List<int>.generate(widest.length, (index) {
        final extraPad = (index == 2 || index == 5) ? 4 : 2;
        final paddedWidth = widest[index] + extraPad;
        if (paddedWidth < minWidths[index]) return minWidths[index];
        if (paddedWidth > maxWidths[index]) return maxWidths[index];
        return paddedWidth;
      });
    }

    final widest = [
      'Sl'.length,
      'Description of Goods'.length,
      'HSN'.length,
      'GST%'.length,
      'Qty'.length,
      'Rate'.length,
      'Disc%'.length,
      'Taxable'.length,
      'CGST'.length,
      'SGST'.length,
      'Total Amt'.length,
    ];

    void record(int column, String value) {
      final length = value.trim().length;
      if (length > widest[column]) widest[column] = length;
    }

    for (var i = 0; i < items.length; i++) {
      final item = items[i];
      record(0, '${startIndex + i + 1}');
      record(1, _toEnglish(item.tallyBillDisplayNameWithBatch));
      record(2, item.hsnCode);
      record(
        3,
        item.gstPercent % 1 == 0
            ? '${item.gstPercent.toInt()}%'
            : '${item.gstPercent.toStringAsFixed(1)}%',
      );
      record(4, '${item.totalUnits} ${item.unit.toUpperCase()}');
      final unitsPerCase = item.safeUnitsPerCase;
      final caseCount = unitsPerCase > 0
          ? item.totalUnits ~/ unitsPerCase
          : item.cases;
      final remainingUnits = unitsPerCase > 0
          ? item.totalUnits % unitsPerCase
          : item.units;
      if (caseCount > 0) {
        record(
          4,
          remainingUnits > 0
              ? '($caseCount cv + $remainingUnits)'
              : '($caseCount cv)',
        );
      }
      record(5, RatePrecision.format(item.rate));
      record(
        6,
        item.discountPercent > 0
            ? _formatDiscPercent(item.discountPercent)
            : '',
      );
      record(7, _inAmountFmt.format(item.taxableAmount));

      final rowGst = _round2(item.gstAmount);
      final rowCgst = rowGst > 0 ? _round2(rowGst / 2.0) : 0.0;
      final rowSgst = rowGst > 0 ? _round2(rowGst - rowCgst) : 0.0;
      record(8, _inAmountFmt.format(rowCgst));
      record(9, _inAmountFmt.format(rowSgst));
      record(10, _inAmountFmt.format(item.taxableAmount + rowCgst + rowSgst));
    }

    record(4, '$totalUnits $unitLabel');
    for (var i = 0; i < totalTexts.length && i < 4; i++) {
      record(7 + i, totalTexts[i]);
    }
    record(10, roundOffText);

    final minWidths = compact
        ? const [3, 22, 5, 5, 8, 7, 4, 10, 8, 8, 12]
        : const [3, 18, 5, 5, 9, 7, 5, 11, 9, 9, 14];
    final maxWidths = compact
        ? const [6, 46, 10, 6, 15, 12, 8, 18, 16, 16, 22]
        : const [7, 38, 11, 7, 16, 13, 9, 20, 18, 18, 24];
    return List<int>.generate(widest.length, (index) {
      final int extraPad;
      if (compact) {
        extraPad = (index == 6 && widest[6] <= 'Disc%'.length)
            ? 0
            : (index >= 7 ? 2 : 1);
      } else {
        extraPad = (index == 4 || index >= 7) ? 4 : 2;
      }
      final paddedWidth = widest[index] + extraPad;
      if (paddedWidth < minWidths[index]) return minWidths[index];
      if (paddedWidth > maxWidths[index]) return maxWidths[index];
      return paddedWidth;
    });
  }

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
    pw.EdgeInsets padding = const pw.EdgeInsets.symmetric(
      horizontal: 1.5,
      vertical: 1.5,
    ),
  }) {
    return pw.Expanded(
      flex: flex,
      child: pw.Container(
        padding: padding,
        alignment: pw.Alignment.centerRight,
        child: cvText == null
            ? pw.FittedBox(
                fit: pw.BoxFit.scaleDown,
                alignment: pw.Alignment.centerRight,
                child: pw.Text(
                  qtyText.trim().isEmpty ? ' ' : qtyText,
                  textAlign: pw.TextAlign.right,
                  style: boldStyle,
                ),
              )
            : pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.end,
                mainAxisSize: pw.MainAxisSize.min,
                children: [
                  pw.FittedBox(
                    fit: pw.BoxFit.scaleDown,
                    alignment: pw.Alignment.centerRight,
                    child: pw.Text(
                      qtyText.trim().isEmpty ? ' ' : qtyText,
                      textAlign: pw.TextAlign.right,
                      style: boldStyle,
                    ),
                  ),
                  pw.FittedBox(
                    fit: pw.BoxFit.scaleDown,
                    alignment: pw.Alignment.centerRight,
                    child: pw.Text(
                      cvText,
                      textAlign: pw.TextAlign.right,
                      style: smallStyle,
                    ),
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
    pw.EdgeInsets padding = const pw.EdgeInsets.symmetric(
      horizontal: 1.5,
      vertical: 1.5,
    ),
  }) {
    final pw.Alignment boxAlign = align == pw.TextAlign.right
        ? pw.Alignment.centerRight
        : (align == pw.TextAlign.center
              ? pw.Alignment.center
              : pw.Alignment.centerLeft);
    final bool useScaleDown = maxLines == 1 && text.trim().isNotEmpty;

    return pw.Expanded(
      flex: flex,
      child: pw.Container(
        padding: padding,
        alignment: useScaleDown ? boxAlign : null,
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
        child: useScaleDown
            ? pw.FittedBox(
                fit: pw.BoxFit.scaleDown,
                alignment: boxAlign,
                child: pw.Text(text, textAlign: align, style: style),
              )
            : pw.Text(text, textAlign: align, style: style, maxLines: maxLines),
      ),
    );
  }

  /// Continuous full-height vertical column borders spanning the entire items box.
  static pw.Widget _buildVerticalGridLines(List<int> columnFlex) {
    return pw.Row(
      crossAxisAlignment: pw.CrossAxisAlignment.stretch,
      children: [
        for (int i = 0; i < columnFlex.length; i++)
          pw.Expanded(
            flex: columnFlex[i],
            child: pw.Container(
              decoration: i < columnFlex.length - 1
                  ? const pw.BoxDecoration(
                      border: pw.Border(
                        right: pw.BorderSide(
                          color: PdfColors.black,
                          width: 0.5,
                        ),
                      ),
                    )
                  : null,
            ),
          ),
      ],
    );
  }

  static pw.Widget _buildItemsHeaderRow(
    pw.TextStyle headerStyle,
    List<int> columnFlex, {
    bool hideGst = false,
  }) {
    if (hideGst) {
      return pw.Container(
        decoration: const pw.BoxDecoration(
          border: pw.Border(
            bottom: pw.BorderSide(color: PdfColors.black, width: 0.6),
          ),
        ),
        child: pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.center,
          children: [
            _gridCell(
              'Sl',
              flex: columnFlex[0],
              style: headerStyle,
              align: pw.TextAlign.center,
            ),
            _gridCell(
              'Description of Goods',
              flex: columnFlex[1],
              style: headerStyle,
              align: pw.TextAlign.center,
            ),
            _gridCell(
              'Qty',
              flex: columnFlex[2],
              style: headerStyle,
              align: pw.TextAlign.center,
            ),
            _gridCell(
              'Rate',
              flex: columnFlex[3],
              style: headerStyle,
              align: pw.TextAlign.center,
            ),
            _gridCell(
              'Disc%',
              flex: columnFlex[4],
              style: headerStyle,
              align: pw.TextAlign.center,
            ),
            _gridCell(
              'Total Amt',
              flex: columnFlex[5],
              style: headerStyle,
              align: pw.TextAlign.center,
              rightBorder: false,
            ),
          ],
        ),
      );
    }
    return pw.Container(
      decoration: const pw.BoxDecoration(
        border: pw.Border(
          bottom: pw.BorderSide(color: PdfColors.black, width: 0.6),
        ),
      ),
      child: pw.Row(
        crossAxisAlignment: pw.CrossAxisAlignment.center,
        children: [
          _gridCell(
            'Sl',
            flex: columnFlex[0],
            style: headerStyle,
            align: pw.TextAlign.center,
          ),
          _gridCell(
            'Description of Goods',
            flex: columnFlex[1],
            style: headerStyle,
            align: pw.TextAlign.center,
          ),
          _gridCell(
            'HSN',
            flex: columnFlex[2],
            style: headerStyle,
            align: pw.TextAlign.center,
          ),
          _gridCell(
            'GST%',
            flex: columnFlex[3],
            style: headerStyle,
            align: pw.TextAlign.center,
          ),
          _gridCell(
            'Qty',
            flex: columnFlex[4],
            style: headerStyle,
            align: pw.TextAlign.center,
          ),
          _gridCell(
            'Rate',
            flex: columnFlex[5],
            style: headerStyle,
            align: pw.TextAlign.center,
          ),
          _gridCell(
            'Disc%',
            flex: columnFlex[6],
            style: headerStyle,
            align: pw.TextAlign.center,
          ),
          _gridCell(
            'Taxable',
            flex: columnFlex[7],
            style: headerStyle,
            align: pw.TextAlign.center,
          ),
          _gridCell(
            'CGST',
            flex: columnFlex[8],
            style: headerStyle,
            align: pw.TextAlign.center,
          ),
          _gridCell(
            'SGST',
            flex: columnFlex[9],
            style: headerStyle,
            align: pw.TextAlign.center,
          ),
          _gridCell(
            'Total Amt',
            flex: columnFlex[10],
            style: headerStyle,
            align: pw.TextAlign.center,
            rightBorder: false,
          ),
        ],
      ),
    );
  }

  static pw.Widget _buildItemRow({
    required int slNo,
    required ErpBillLineItem item,
    required pw.TextStyle smallStyle,
    required pw.TextStyle boldStyle,
    required List<int> columnFlex,
    bool hideGst = false,
    pw.EdgeInsets rowPadding = const pw.EdgeInsets.symmetric(
      horizontal: 1.5,
      vertical: 1.5,
    ),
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
    if (hideGst) {
      final effRate = _effectiveInvoiceUnitRate(item, hideGst: true);
      return pw.Row(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          _gridCell(
            '$slNo',
            flex: columnFlex[0],
            style: smallStyle,
            align: pw.TextAlign.center,
            rightBorder: false,
            maxLines: 1,
            padding: rowPadding,
          ),
          _gridCell(
            _toEnglish(item.tallyBillDisplayNameWithBatch),
            flex: columnFlex[1],
            style: boldStyle,
            rightBorder: false,
            padding: rowPadding,
          ),
          _qtyCellWithCases(
            qtyText: '${item.totalUnits} $unit',
            cvText: cvSubLabel,
            flex: columnFlex[2],
            boldStyle: boldStyle,
            smallStyle: smallStyle,
            padding: rowPadding,
          ),
          _gridCell(
            RatePrecision.format(effRate),
            flex: columnFlex[3],
            style: smallStyle,
            align: pw.TextAlign.right,
            rightBorder: false,
            maxLines: 1,
            padding: rowPadding,
          ),
          _gridCell(
            item.discountPercent > 0
                ? _formatDiscPercent(item.discountPercent)
                : '',
            flex: columnFlex[4],
            style: smallStyle,
            align: pw.TextAlign.right,
            rightBorder: false,
            maxLines: 1,
            padding: rowPadding,
          ),
          _gridCell(
            _inAmountFmt.format(rowTotal),
            flex: columnFlex[5],
            style: boldStyle,
            align: pw.TextAlign.right,
            rightBorder: false,
            maxLines: 1,
            padding: rowPadding,
          ),
        ],
      );
    }
    return pw.Row(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        _gridCell(
          '$slNo',
          flex: columnFlex[0],
          style: smallStyle,
          align: pw.TextAlign.center,
          rightBorder: false,
          maxLines: 1,
          padding: rowPadding,
        ),
        _gridCell(
          _toEnglish(item.tallyBillDisplayNameWithBatch),
          flex: columnFlex[1],
          style: boldStyle,
          rightBorder: false,
          padding: rowPadding,
        ),
        _gridCell(
          item.hsnCode,
          flex: columnFlex[2],
          style: smallStyle,
          align: pw.TextAlign.center,
          rightBorder: false,
          maxLines: 1,
          padding: rowPadding,
        ),
        _gridCell(
          gstText,
          flex: columnFlex[3],
          style: smallStyle,
          align: pw.TextAlign.center,
          rightBorder: false,
          maxLines: 1,
          padding: rowPadding,
        ),
        _qtyCellWithCases(
          qtyText: '${item.totalUnits} $unit',
          cvText: cvSubLabel,
          flex: columnFlex[4],
          boldStyle: boldStyle,
          smallStyle: smallStyle,
          padding: rowPadding,
        ),
        _gridCell(
          RatePrecision.format(item.rate),
          flex: columnFlex[5],
          style: smallStyle,
          align: pw.TextAlign.right,
          rightBorder: false,
          maxLines: 1,
          padding: rowPadding,
        ),
        _gridCell(
          item.discountPercent > 0
              ? _formatDiscPercent(item.discountPercent)
              : '',
          flex: columnFlex[6],
          style: smallStyle,
          align: pw.TextAlign.right,
          rightBorder: false,
          maxLines: 1,
          padding: rowPadding,
        ),
        _gridCell(
          _inAmountFmt.format(item.taxableAmount),
          flex: columnFlex[7],
          style: smallStyle,
          align: pw.TextAlign.right,
          rightBorder: false,
          maxLines: 1,
          padding: rowPadding,
        ),
        _gridCell(
          _inAmountFmt.format(rowCgst),
          flex: columnFlex[8],
          style: smallStyle,
          align: pw.TextAlign.right,
          rightBorder: false,
          maxLines: 1,
          padding: rowPadding,
        ),
        _gridCell(
          _inAmountFmt.format(rowSgst),
          flex: columnFlex[9],
          style: smallStyle,
          align: pw.TextAlign.right,
          rightBorder: false,
          maxLines: 1,
          padding: rowPadding,
        ),
        _gridCell(
          _inAmountFmt.format(rowTotal),
          flex: columnFlex[10],
          style: boldStyle,
          align: pw.TextAlign.right,
          rightBorder: false,
          maxLines: 1,
          padding: rowPadding,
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
    required List<int> columnFlex,
  }) {
    const tightPad = pw.EdgeInsets.symmetric(horizontal: 1.5, vertical: 1);
    return pw.Row(
      crossAxisAlignment: pw.CrossAxisAlignment.center,
      children: [
        _gridCell(
          '',
          flex: columnFlex[0],
          style: smallStyle,
          rightBorder: false,
          padding: tightPad,
        ),
        pw.Expanded(
          flex: columnFlex[1],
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
        for (int i = 2; i < columnFlex.length - 1; i++)
          _gridCell(
            '',
            flex: columnFlex[i],
            style: smallStyle,
            rightBorder: false,
            padding: tightPad,
          ),
        _gridCell(
          val,
          flex: columnFlex.last,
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
    required List<int> columnFlex,
    bool hideGst = false,
  }) {
    if (hideGst) {
      return pw.Container(
        decoration: const pw.BoxDecoration(
          border: pw.Border(
            top: pw.BorderSide(color: PdfColors.black, width: 0.6),
            bottom: pw.BorderSide(color: PdfColors.black, width: 0.6),
          ),
        ),
        child: pw.Row(
          children: [
            _gridCell('', flex: columnFlex[0], style: smallStyle),
            _gridCell(
              'Total',
              flex: columnFlex[1],
              style: boldStyle,
              align: pw.TextAlign.right,
            ),
            _gridCell(
              '$totalUnits $unitLabel',
              flex: columnFlex[2],
              style: boldStyle,
              align: pw.TextAlign.right,
              maxLines: 1,
            ),
            _gridCell('', flex: columnFlex[3], style: smallStyle),
            _gridCell('', flex: columnFlex[4], style: smallStyle),
            _gridCell(
              grandText,
              flex: columnFlex[5],
              style: boldStyle,
              align: pw.TextAlign.right,
              rightBorder: false,
              maxLines: 1,
            ),
          ],
        ),
      );
    }
    return pw.Container(
      decoration: const pw.BoxDecoration(
        border: pw.Border(
          top: pw.BorderSide(color: PdfColors.black, width: 0.6),
          bottom: pw.BorderSide(color: PdfColors.black, width: 0.6),
        ),
      ),
      child: pw.Row(
        children: [
          _gridCell('', flex: columnFlex[0], style: smallStyle),
          _gridCell(
            'Total',
            flex: columnFlex[1],
            style: boldStyle,
            align: pw.TextAlign.right,
          ),
          _gridCell('', flex: columnFlex[2], style: smallStyle),
          _gridCell('', flex: columnFlex[3], style: smallStyle),
          _gridCell(
            '$totalUnits $unitLabel',
            flex: columnFlex[4],
            style: boldStyle,
            align: pw.TextAlign.right,
            maxLines: 1,
          ),
          _gridCell('', flex: columnFlex[5], style: smallStyle),
          _gridCell('', flex: columnFlex[6], style: smallStyle),
          _gridCell(
            taxableText,
            flex: columnFlex[7],
            style: boldStyle,
            align: pw.TextAlign.right,
            maxLines: 1,
          ),
          _gridCell(
            cgstText,
            flex: columnFlex[8],
            style: boldStyle,
            align: pw.TextAlign.right,
            maxLines: 1,
          ),
          _gridCell(
            sgstText,
            flex: columnFlex[9],
            style: boldStyle,
            align: pw.TextAlign.right,
            maxLines: 1,
          ),
          _gridCell(
            grandText,
            flex: columnFlex[10],
            style: boldStyle,
            align: pw.TextAlign.right,
            rightBorder: false,
            maxLines: 1,
          ),
        ],
      ),
    );
  }

  static bool get _isTestBinding {
    try {
      return WidgetsBinding.instance.runtimeType.toString().contains(
        'TestWidgetsFlutterBinding',
      );
    } catch (_) {
      return false;
    }
  }

  static String _safePdfName(String prefix, String number) =>
      '${prefix}_${number.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_')}.pdf';

  static SalesBillModel _resolveSalesmanPhone(
    BuildContext context,
    SalesBillModel bill,
  ) {
    if (bill.salesmanPhone.trim().isNotEmpty) return bill;
    final auth = Provider.of<AuthProvider?>(context, listen: false);
    if (auth == null) return bill;
    final salesmanName = bill.salesmanName.trim().toLowerCase();
    if (salesmanName.isEmpty) return bill;
    for (final user in auth.users) {
      if (user.plainName.trim().toLowerCase() == salesmanName ||
          user.name.trim().toLowerCase() == salesmanName) {
        return bill.copyWith(salesmanPhone: user.phone);
      }
    }
    final currentUser = auth.currentUser;
    if (currentUser != null &&
        (currentUser.plainName.trim().toLowerCase() == salesmanName ||
            currentUser.name.trim().toLowerCase() == salesmanName)) {
      return bill.copyWith(salesmanPhone: currentUser.phone);
    }
    return bill;
  }

  static Map<String, List<({String billNumber, double balanceDue})>>
  _resolvePreviousDuesMap(BuildContext context, List<SalesBillModel> bills) {
    try {
      final provider = Provider.of<CollectionProvider?>(context, listen: false);
      if (provider != null) {
        return {
          for (final bill in bills)
            bill.id: provider.getPreviousDueBillsForSalesBill(bill),
        };
      }
    } catch (_) {}
    if (previousDuesResolver != null) {
      return previousDuesResolver!(bills);
    }
    return const {};
  }

  static Future<void> printSalesInvoice(
    BuildContext context,
    SalesBillModel bill, {
    bool twoUpLandscape = true,
    bool singleCopy = false,
  }) async {
    try {
      final invoice = _resolveSalesmanPhone(context, bill);
      final prevMap = _resolvePreviousDuesMap(context, [invoice]);
      final bytes = await generateSalesInvoicePdfBytes(
        invoice,
        twoUpLandscape: twoUpLandscape,
        singleCopy: singleCopy,
        previousDues: prevMap[invoice.id],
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
    bool singleCopy = false,
  }) async {
    try {
      final invoice = _resolveSalesmanPhone(context, bill);
      final prevMap = _resolvePreviousDuesMap(context, [invoice]);
      final bytes = await generateSalesInvoicePdfBytes(
        invoice,
        twoUpLandscape: twoUpLandscape,
        singleCopy: singleCopy,
        previousDues: prevMap[invoice.id],
      );
      final fileName = _safePdfName('Invoice', bill.billNumber);
      await downloadFile(
        bytes: bytes,
        fileName: fileName,
        mimeType: 'application/pdf',
      );
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Downloaded $fileName')));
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
      final invoice = _resolveSalesmanPhone(context, bill);
      final prevMap = _resolvePreviousDuesMap(context, [invoice]);
      final bytes = await generateSalesInvoicePdfBytes(
        invoice,
        previousDues: prevMap[invoice.id],
      );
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
    bool singleCopy = false;
    final shopDisplay = _bilingualNameDisplay(bill.shopName);
    await showDialog<void>(
      context: context,
      builder: (dlgCtx) => StatefulBuilder(
        builder: (ctx, setDlgState) => CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.escape): () =>
                Navigator.pop(dlgCtx),
            const SingleActivator(LogicalKeyboardKey.keyP, control: true): () =>
                printSalesInvoice(ctx, bill, singleCopy: singleCopy),
            const SingleActivator(LogicalKeyboardKey.keyP, meta: true): () =>
                printSalesInvoice(ctx, bill, singleCopy: singleCopy),
            const SingleActivator(LogicalKeyboardKey.keyP): () =>
                printSalesInvoice(ctx, bill, singleCopy: singleCopy),
          },
          child: Focus(
            autofocus: true,
            child: Dialog(
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
              insetPadding: const EdgeInsets.symmetric(
                horizontal: 20,
                vertical: 20,
              ),
              clipBehavior: Clip.antiAlias,
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  maxWidth: 980,
                  maxHeight: 700,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Container(
                      color: const Color(0xFF0F172A),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                      child: Wrap(
                        spacing: 10,
                        runSpacing: 8,
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(
                                Icons.receipt_long_rounded,
                                color: Color(0xFFFACC15),
                                size: 19,
                              ),
                              const SizedBox(width: 8),
                              Flexible(
                                child: Text(
                                  '${bill.billingType == BillingType.withoutGst ? 'Invoice Preview' : 'Tax Invoice Preview'} • #${bill.billNumber} • $shopDisplay',
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.w800,
                                    fontSize: 13.5,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          Wrap(
                            spacing: 8,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              ChoiceChip(
                                label: const Text(
                                  'Customer + Office (2 copies)',
                                  style: TextStyle(fontSize: 11.5),
                                ),
                                selected: !singleCopy,
                                onSelected: (_) =>
                                    setDlgState(() => singleCopy = false),
                              ),
                              ChoiceChip(
                                label: const Text(
                                  'Customer only (1 copy)',
                                  style: TextStyle(fontSize: 11.5),
                                ),
                                selected: singleCopy,
                                onSelected: (_) =>
                                    setDlgState(() => singleCopy = true),
                              ),
                              FilledButton.icon(
                                key: const ValueKey('preview_dialog_print_btn'),
                                onPressed: () => printSalesInvoice(
                                  ctx,
                                  bill,
                                  singleCopy: singleCopy,
                                ),
                                icon: const Icon(
                                  Icons.print_outlined,
                                  size: 16,
                                ),
                                label: const Text('Print'),
                                style: FilledButton.styleFrom(
                                  backgroundColor: const Color(0xFF0F766E),
                                  visualDensity: VisualDensity.compact,
                                ),
                              ),
                              OutlinedButton.icon(
                                key: const ValueKey(
                                  'preview_dialog_download_btn',
                                ),
                                onPressed: () => downloadSalesInvoicePdf(
                                  ctx,
                                  bill,
                                  singleCopy: singleCopy,
                                ),
                                icon: const Icon(
                                  Icons.download_outlined,
                                  size: 16,
                                ),
                                label: const Text('Download PDF'),
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: Colors.white,
                                  side: const BorderSide(
                                    color: Color(0xFF64748B),
                                  ),
                                  visualDensity: VisualDensity.compact,
                                ),
                              ),
                              IconButton(
                                icon: const Icon(
                                  Icons.close,
                                  color: Colors.white,
                                  size: 20,
                                ),
                                onPressed: () => Navigator.pop(dlgCtx),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    Expanded(
                      child: _isTestBinding
                          ? _buildWidgetTestInvoicePreview(
                              bill,
                              shopDisplay,
                              previousDues:
                                  _resolvePreviousDuesMap(context, [
                                    bill,
                                  ])[bill.id] ??
                                  const [],
                            )
                          : PdfPreview(
                              key: ValueKey(
                                'sales_pdf_preview_${bill.id}_$singleCopy',
                              ),
                              build: (_) {
                                final invoice = _resolveSalesmanPhone(
                                  context,
                                  bill,
                                );
                                final prevMap = _resolvePreviousDuesMap(
                                  context,
                                  [invoice],
                                );
                                return generateSalesInvoicePdfBytes(
                                  invoice,
                                  twoUpLandscape: true,
                                  singleCopy: singleCopy,
                                  previousDues: prevMap[invoice.id],
                                );
                              },
                              pdfFileName: _safePdfName(
                                'Invoice',
                                bill.billNumber,
                              ),
                              useActions: false,
                              canChangeOrientation: false,
                              canChangePageFormat: false,
                              canDebug: false,
                              initialPageFormat: PdfPageFormat.a4.landscape,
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
    String shopDisplay, {
    List<({String billNumber, double balanceDue})> previousDues = const [],
  }) {
    final firmInfo = FirmDetailsHelper.getInfo(bill.firm);
    final hideGst = bill.billingType == BillingType.withoutGst;
    final cgst = bill.totalGst > 0 ? _round2(bill.totalGst / 2.0) : 0.0;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '${firmInfo.displayInvoiceTitle} • Buyer (Bill to): $shopDisplay',
            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5),
          ),
          const SizedBox(height: 6),
          Text(
            'Invoice #${bill.billNumber} • Dated ${DateFormat('dd-MMM-yy').format(bill.billDate)} • Route: ${_toEnglishName(bill.routeName)}',
            style: const TextStyle(fontSize: 12, color: Color(0xFF475569)),
          ),
          const Divider(height: 16),
          for (final it in bill.items)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(
                children: [
                  Expanded(
                    flex: 3,
                    child: Text(it.tallyBillDisplayNameWithBatch),
                  ),
                  Expanded(
                    flex: 4,
                    child: Text(
                      hideGst
                          ? '${it.totalUnits} ${it.unit.toUpperCase()} × ${RatePrecision.format(_effectiveInvoiceUnitRate(it, hideGst: true))} | Total: ${CurrencyFormatter.format(it.lineTotal)}'
                          : '${it.totalUnits} ${it.unit.toUpperCase()} × ${RatePrecision.format(it.rate)} | Tax: ${it.taxableAmount.toStringAsFixed(2)} | CGST: ${(it.gstAmount / 2).toStringAsFixed(2)} | SGST: ${(it.gstAmount / 2).toStringAsFixed(2)} | Total: ${CurrencyFormatter.format(it.lineTotal)}',
                      textAlign: TextAlign.right,
                    ),
                  ),
                ],
              ),
            ),
          const Divider(height: 16),
          if (!hideGst)
            Text(
              'Taxable: ${CurrencyFormatter.format(bill.subtotal)} | CGST: ${cgst.toStringAsFixed(2)} | SGST: ${cgst.toStringAsFixed(2)} | Round Off: ${bill.roundOff.toStringAsFixed(2)}',
            )
          else if (bill.roundOff.abs() > 0.005)
            Text('Round Off: ${bill.roundOff.toStringAsFixed(2)}'),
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
                    pw.Text(
                      'Receiver: ${firmInfo.displayInvoiceTitle}',
                      style: boldStyle,
                    ),
                    pw.Text(
                      'Supplier: ${_toEnglish(bill.supplierName).toUpperCase()}',
                      style: boldStyle,
                    ),
                    if (bill.supplierGst.trim().isNotEmpty)
                      pw.Text(
                        'Supplier GSTIN: ${bill.supplierGst.trim()}',
                        style: baseStyle,
                      ),
                  ],
                ),
                pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.end,
                  children: [
                    pw.Text('Voucher No: ${bill.billNumber}', style: boldStyle),
                    pw.Text(
                      'Date: ${DateFormat('dd-MMM-yy').format(bill.purchaseDate)}',
                      style: baseStyle,
                    ),
                    pw.Text('Firm: ${bill.firm}', style: baseStyle),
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
              'GST%',
              'Qty',
              'Pur Rate',
              'Disc%',
              'Amount',
            ],
            headerStyle: boldStyle,
            cellStyle: baseStyle,
            border: pw.TableBorder.all(color: PdfColors.black, width: 0.5),
            data: [
              for (int i = 0; i < bill.items.length; i++)
                [
                  '${i + 1}',
                  _toEnglish(
                    bill.items[i].isSchemeFree
                        ? bill.items[i].tallyBillDisplayNameWithBatch
                        : bill.items[i].tallyBillDisplayName,
                  ),
                  bill.items[i].gstPercent % 1 == 0
                      ? '${bill.items[i].gstPercent.toInt()}%'
                      : '${bill.items[i].gstPercent.toStringAsFixed(1)}%',
                  '${bill.items[i].totalUnits} ${bill.items[i].unit.toUpperCase()}',
                  RatePrecision.format(bill.items[i].rate),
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
                pw.Text(
                  'Taxable Value: $rupee${_inAmountFmt.format(bill.subtotal)}',
                  style: baseStyle,
                ),
                if (bill.totalGst > 0) ...[
                  pw.Text(
                    'Input CGST: $rupee${_inAmountFmt.format(cgst)}',
                    style: baseStyle,
                  ),
                  pw.Text(
                    'Input SGST: $rupee${_inAmountFmt.format(sgst)}',
                    style: baseStyle,
                  ),
                ],
                if (bill.additionalDiscount > 0)
                  pw.Text(
                    'Less: Additional discount: $rupee${bill.additionalDiscount.toStringAsFixed(2)}',
                    style: baseStyle,
                  ),
                if (bill.roundOff.abs() > 0.005)
                  pw.Text(
                    'Round Off: $rupee${bill.roundOff < 0 ? "(-)${bill.roundOff.abs().toStringAsFixed(2)}" : bill.roundOff.toStringAsFixed(2)}',
                    style: baseStyle,
                  ),
                pw.Text(
                  'Total: $rupee${_inAmountFmt.format(bill.grandTotal)}',
                  style: boldStyle.copyWith(fontSize: 10),
                ),
                pw.SizedBox(height: 3),
                pw.Text(
                  CurrencyFormatter.toIndianWords(bill.grandTotal),
                  style: boldStyle,
                ),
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
    bool singleCopy = false,
  }) async {
    if (bills.isEmpty) return;
    try {
      final resolvedBills = bills
          .map((bill) => _resolveSalesmanPhone(context, bill))
          .toList(growable: false);
      final bytes = await generateCombinedSalesInvoicesPdfBytes(
        resolvedBills,
        twoUpLandscape: twoUpLandscape,
        singleCopy: singleCopy,
        previousDuesByBillId: _resolvePreviousDuesMap(context, resolvedBills),
      );
      final fileName = 'Sales_Bills_${bills.length}.pdf';
      await downloadFile(
        bytes: bytes,
        fileName: fileName,
        mimeType: 'application/pdf',
      );
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Downloaded ${bills.length} bill(s) as $fileName'),
          ),
        );
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Error downloading bills: $e')));
      }
    }
  }

  static Future<void> printBatchSalesInvoices(
    BuildContext context,
    List<SalesBillModel> bills, {
    bool twoUpLandscape = true,
    bool singleCopy = false,
  }) async {
    if (bills.isEmpty) return;
    try {
      final resolvedBills = bills
          .map((bill) => _resolveSalesmanPhone(context, bill))
          .toList(growable: false);
      final bytes = await generateCombinedSalesInvoicesPdfBytes(
        resolvedBills,
        twoUpLandscape: twoUpLandscape,
        singleCopy: singleCopy,
        previousDuesByBillId: _resolvePreviousDuesMap(context, resolvedBills),
      );
      final fileName = 'Sales_Bills_${bills.length}.pdf';
      await Printing.layoutPdf(onLayout: (_) async => bytes, name: fileName);
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Error printing bills: $e')));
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
                      pw.Text(
                        'Receiver: ${firmInfo.displayInvoiceTitle}',
                        style: boldStyle,
                      ),
                      pw.Text(
                        'Supplier: ${_toEnglish(bill.supplierName).toUpperCase()}',
                        style: boldStyle,
                      ),
                      if (bill.supplierGst.trim().isNotEmpty)
                        pw.Text(
                          'Supplier GSTIN: ${bill.supplierGst.trim()}',
                          style: baseStyle,
                        ),
                    ],
                  ),
                  pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.end,
                    children: [
                      pw.Text(
                        'Voucher No: ${bill.billNumber}',
                        style: boldStyle,
                      ),
                      pw.Text(
                        'Date: ${DateFormat('dd-MMM-yy').format(bill.purchaseDate)}',
                        style: baseStyle,
                      ),
                      pw.Text('Firm: ${bill.firm}', style: baseStyle),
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
                'GST%',
                'Qty',
                'Pur Rate',
                'Disc%',
                'Amount',
              ],
              headerStyle: boldStyle,
              cellStyle: baseStyle,
              border: pw.TableBorder.all(color: PdfColors.black, width: 0.5),
              data: [
                for (int i = 0; i < bill.items.length; i++)
                  [
                    '${i + 1}',
                    _toEnglish(
                      bill.items[i].isSchemeFree
                          ? bill.items[i].tallyBillDisplayNameWithBatch
                          : bill.items[i].tallyBillDisplayName,
                    ),
                    bill.items[i].gstPercent % 1 == 0
                        ? '${bill.items[i].gstPercent.toInt()}%'
                        : '${bill.items[i].gstPercent.toStringAsFixed(1)}%',
                    '${bill.items[i].totalUnits} ${bill.items[i].unit.toUpperCase()}',
                    RatePrecision.format(bill.items[i].rate),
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
                  pw.Text(
                    'Taxable Value: $rupee${_inAmountFmt.format(bill.subtotal)}',
                    style: baseStyle,
                  ),
                  if (bill.totalGst > 0) ...[
                    pw.Text(
                      'Input CGST: $rupee${_inAmountFmt.format(cgst)}',
                      style: baseStyle,
                    ),
                    pw.Text(
                      'Input SGST: $rupee${_inAmountFmt.format(sgst)}',
                      style: baseStyle,
                    ),
                  ],
                  if (bill.additionalDiscount > 0)
                  pw.Text(
                    'Less: Additional discount: $rupee${bill.additionalDiscount.toStringAsFixed(2)}',
                    style: baseStyle,
                  ),
                if (bill.roundOff.abs() > 0.005)
                    pw.Text(
                      'Round Off: $rupee${bill.roundOff < 0 ? "(-)${bill.roundOff.abs().toStringAsFixed(2)}" : bill.roundOff.toStringAsFixed(2)}',
                      style: baseStyle,
                    ),
                  pw.Text(
                    'Total: $rupee${_inAmountFmt.format(bill.grandTotal)}',
                    style: boldStyle.copyWith(fontSize: 10),
                  ),
                  pw.SizedBox(height: 3),
                  pw.Text(
                    CurrencyFormatter.toIndianWords(bill.grandTotal),
                    style: boldStyle,
                  ),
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
          SnackBar(
            content: Text('Downloaded ${bills.length} purchase bill(s)'),
          ),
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
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
            ),
            insetPadding: const EdgeInsets.symmetric(
              horizontal: 20,
              vertical: 20,
            ),
            clipBehavior: Clip.antiAlias,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 860, maxHeight: 680),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(
                    color: const Color(0xFF1E3A8A),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
                    ),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.inventory_rounded,
                          color: Color(0xFFFACC15),
                          size: 19,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Purchase Voucher Preview • #${bill.billNumber} • ${bill.supplierName}',
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w800,
                              fontSize: 13.5,
                            ),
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
                          icon: const Icon(
                            Icons.close,
                            color: Colors.white,
                            size: 20,
                          ),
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
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                                const Divider(height: 14),
                                for (final it in bill.items)
                                  Padding(
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 2,
                                    ),
                                    child: Text(
                                      '${it.tallyBillDisplayNameWithBatch} • ${it.totalUnits} ${it.unit} × ₹${RatePrecision.format(it.rate)} = ${CurrencyFormatter.format(it.lineTotal)}',
                                    ),
                                  ),
                              ],
                            ),
                          )
                        : PdfPreview(
                            key: ValueKey('pur_pdf_preview_${bill.id}'),
                            build: (_) => generatePurchaseVoucherPdfBytes(bill),
                            pdfFileName: _safePdfName(
                              'Purchase',
                              bill.billNumber,
                            ),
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
    final baseStyle = pw.TextStyle(
      font: fonts.regular,
      fontFallback: fonts.fallback,
      fontSize: 8.5,
    );
    final boldStyle = pw.TextStyle(
      font: fonts.bold,
      fontFallback: fonts.fallback,
      fontSize: 8.5,
    );
    final headerStyle = pw.TextStyle(
      font: fonts.bold,
      fontFallback: fonts.fallback,
      fontSize: 8,
      color: PdfColors.white,
    );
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
            style: pw.TextStyle(
              font: fonts.bold,
              fontFallback: fonts.fallback,
              fontSize: 15,
              color: PdfColors.indigo900,
            ),
          ),
          pw.SizedBox(height: 4),
          pw.Text(
            'Driver: ${_toEnglish(driverName)}${vehicleNo.isNotEmpty ? " | Vehicle: $vehicleNo" : ""} | Date: ${DateFormat('dd MMM yyyy').format(dispatchDate)} | Bills: ${bills.length}',
            style: boldStyle,
          ),
          pw.SizedBox(height: 10),
          pw.TableHelper.fromTextArray(
            headers: const [
              '#',
              'Bill No',
              'Firm',
              'Outlet / Shop',
              'Route',
              'Phone',
              'Due Amt',
              'Paid / Pending',
            ],
            headerStyle: headerStyle,
            headerDecoration: const pw.BoxDecoration(
              color: PdfColors.indigo900,
            ),
            cellStyle: baseStyle,
            border: pw.TableBorder.all(color: PdfColors.grey300, width: 0.6),
            data: [
              for (int i = 0; i < bills.length; i++)
                [
                  '${i + 1}',
                  bills[i].billNumber,
                  bills[i].businessName == 'Purva Enterprises'
                      ? 'Purva'
                      : 'Manas',
                  _toEnglishName(bills[i].shopName),
                  _toEnglishName(bills[i].routeName),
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
              style: pw.TextStyle(
                font: fonts.bold,
                fontSize: 11,
                color: PdfColors.indigo900,
              ),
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
          SnackBar(content: Text('Error printing Trip Sheet: $e')),
        );
      }
    }
  }
}
