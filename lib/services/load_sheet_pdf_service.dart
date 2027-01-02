import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import '../models/erp_billing_models.dart';
import '../models/erp_settings_model.dart';
import '../models/order_model.dart';
import '../services/order_catalog_service.dart';
import '../utils/file_download/file_download.dart';
import '../utils/firm_details.dart';
import '../utils/image_share_helper.dart';
import '../utils/marathi_search_helper.dart';
import '../utils/pdf_devanagari_renderer.dart';

/// Generates Tally-style Load Sheet PDFs matching Purva & Manas print formats:
/// - Supports Landscape A4 with 2 side-by-side columns and larger readable text
///   by default (all configurable in ERP > Settings > Load Sheet).
/// - When Items fit cleanly in 1 column (no 2nd column/page of items needed),
///   places the Outlet/Billing Sheet right inside the empty 2nd column.
class LoadSheetPdfService {
  static final _intFmt = NumberFormat('#,##,##0', 'en_IN');
  static final _amtFmt = NumberFormat('#,##,##0.00', 'en_IN');

  /// Active company Load Sheet settings synchronized from [CollectionProvider].
  static ErpLoadSheetSettings settings = const ErpLoadSheetSettings();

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
    bool showCartoonFormula = true,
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
      final label = (showCartoonFormula &&
              safeUpc > 1 &&
              !formattedName.toLowerCase().contains('cartoon='))
          ? '$formattedName - (1 cartoon=$safeUpc)'
          : formattedName;
      final key =
          '${productId.trim().toLowerCase()}::${(variantLabel ?? '').trim().toLowerCase()}::$safeUpc';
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
      final missingCombos =
          OrderCatalogService.expandMissingComboChildrenForOrder(ord);
      final effectiveItems = missingCombos.isEmpty
          ? ord.items
          : <OrderItem>[...ord.items, ...missingCombos];
      for (final it in effectiveItems) {
        accumulate(
          productId: it.productId,
          productName: it.productName,
          variantLabel: it.variantLabel,
          packing: it.packing,
          unitsPerCase: it.unitsPerCase,
          totalUnits: it.totalUnits,
        );
        if (!it.isFreeGift && it.totalUnits > 0) {
          final prod = OrderCatalogService.findProductById(it.productId);
          final prodVar = prod?.variantByLabel(it.variantLabel);
          final res = prod?.resolveVariant(prodVar);
          final scheme = res?.scheme ?? '';
          final freeUnits = FreeQuantityScheme.freeUnitsFor(
            scheme,
            it.totalUnits,
          );
          if (freeUnits > 0 && res != null) {
            final isCross = FreeQuantityScheme.isCrossProductScheme(
              paidProductId: it.productId,
              paidVariantLabel: it.variantLabel,
              freeProductId: res.freeProductId,
              freeVariantLabel: res.freeVariantLabel,
            );
            if (!isCross) {
              accumulate(
                productId: it.productId,
                productName: it.productName,
                variantLabel: it.variantLabel,
                packing: it.packing,
                unitsPerCase: it.unitsPerCase,
                totalUnits: freeUnits,
              );
            } else {
              final freeProd = res.freeProductId != null
                  ? OrderCatalogService.findProductById(res.freeProductId!)
                  : null;
              final freeVar = freeProd?.variantByLabel(res.freeVariantLabel);
              final freeRes = freeProd?.resolveVariant(freeVar);
              accumulate(
                productId: freeProd?.id ?? res.freeProductId!,
                productName: freeProd?.name ??
                    ((res.freeProductName ?? '').trim().isNotEmpty
                        ? res.freeProductName!.trim()
                        : 'Free Scheme Item'),
                variantLabel: freeVar?.label ?? res.freeVariantLabel,
                packing:
                    freeRes?.packing ?? res.freeVariantLabel ?? 'Standard Pack',
                unitsPerCase: freeRes?.unitsPerCase ?? 1,
                totalUnits: freeUnits,
              );
            }
          }
        }
      }
    }

    for (final bill in bills) {
      if (bill.status.trim().toLowerCase() == 'cancelled') continue;
      final alreadyHasExpandedFree = bill.items.any((x) => x.isSchemeFree);
      final expandedItems = alreadyHasExpandedFree
          ? bill.items
          : bill.items
                .expand(FreeQuantityScheme.expandLineItem)
                .toList(growable: false);
      for (final it in expandedItems) {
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
      final loose = m.unitsPerCase > 1
          ? (m.totalQty % m.unitsPerCase)
          : m.totalQty;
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
    ErpLoadSheetSettings? settingsOverride,
  }) async {
    final cfg = settingsOverride ?? settings;
    final fonts = await _loadFonts();
    final firmInfo = FirmDetailsHelper.getInfo(firmName);

    final dates = <DateTime>[
      for (final b in bills) b.billDate,
      for (final o in orders) o.orderDate,
    ]..sort();
    final start =
        periodStart ?? (dates.isNotEmpty ? dates.first : DateTime.now());
    final end = periodEnd ?? (dates.isNotEmpty ? dates.last : start);
    final periodFmt = DateFormat('d-MMM-yy');
    final periodText =
        start.year == end.year && start.month == end.month && start.day == end.day
        ? periodFmt.format(start)
        : '${periodFmt.format(start)} to ${periodFmt.format(end)}';

    final itemRows = includeItemSheet
        ? aggregateItemRows(
            orders: orders,
            bills: bills,
            showCartoonFormula: cfg.showCartoonFormula,
          )
        : const <LoadItemRow>[];
    final billingRows = includeBillingSheet
        ? buildBillingRows(orders: orders, bills: bills)
        : const <LoadBillingRow>[];

    final pageFormat = cfg.landscape ? PdfPageFormat.a4.landscape : PdfPageFormat.a4;
    final isTwoCol = cfg.columnsPerPage >= 2;
    const hMargin = 16.0;
    const vMargin = 14.0;
    const colGap = 12.0;
    final colWidthPt =
        (pageFormat.width - (hMargin * 2) - (isTwoCol ? colGap : 0.0)) /
        (isTwoCol ? 2.0 : 1.0);
    final itemNameMaxW = (colWidthPt - (isTwoCol ? 188.0 : 210.0)).clamp(
      140.0,
      540.0,
    );
    final partyNameMaxW = (colWidthPt - (isTwoCol ? 244.0 : 240.0)).clamp(
      130.0,
      520.0,
    );

    final bodyFontSize = cfg.fontSize.clamp(7.5, 13.0).toDouble();
    final hdrFontSize = (bodyFontSize + 0.4).clamp(8.0, 13.5).toDouble();
    final smallFontSize = (bodyFontSize - 1.2).clamp(6.8, 11.5).toDouble();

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
        fontSize: bodyFontSize,
        fontWeight: FontWeight.w400,
        color: Colors.black,
        maxWidthPt: itemNameMaxW,
      ));
    }
    for (final r in billingRows) {
      devanagariSpecs.add((
        text: r.partyName,
        fontSize: bodyFontSize,
        fontWeight: FontWeight.w400,
        color: Colors.black,
        maxWidthPt: partyNameMaxW,
      ));
    }
    if (routeLabel != null && routeLabel.trim().isNotEmpty) {
      devanagariSpecs.add((
        text: routeLabel.trim(),
        fontSize: hdrFontSize,
        fontWeight: FontWeight.w700,
        color: Colors.black,
        maxWidthPt: 360.0,
      ));
    }
    final shapedImages = await PdfDevanagariTextRenderer.prerenderAll(
      devanagariSpecs,
    );

    final baseStyle = pw.TextStyle(
      font: fonts.regular,
      fontFallback: fonts.fallback,
      fontSize: bodyFontSize,
      color: PdfColors.black,
    );
    final boldStyle = pw.TextStyle(
      font: fonts.bold,
      fontFallback: fonts.fallback,
      fontSize: hdrFontSize,
      fontWeight: pw.FontWeight.bold,
      color: PdfColors.black,
    );
    final smallStyle = pw.TextStyle(
      font: fonts.regular,
      fontFallback: fonts.fallback,
      fontSize: smallFontSize,
      color: PdfColors.grey800,
    );

    final rowsPerCol = cfg.rowsPerColumn.clamp(10, 48);

    // Estimate available row height per page/column so full Portrait A4 height
    // (~645 pt of rows = ~32-36 single-line items) is utilized without overflowing.
    final lineHeightPt = bodyFontSize * 1.18;
    const cellVerticalChromePt = 6.2; // 2.5 top + 2.5 bottom + border
    final headerBlockReservePt = 104.0 + (hdrFontSize * 2.4 + 8.0);
    const totalsAndFooterReservePt = 52.0;
    final maxColRowsHeightPt =
        (pageFormat.height -
                (vMargin * 2) -
                headerBlockReservePt -
                totalsAndFooterReservePt)
            .clamp(220.0, 720.0);

    double estimateRowHeight(String text, double innerMaxWidthPt) {
      final safeW = innerMaxWidthPt.clamp(90.0, 520.0);
      final estLines = ((text.length * bodyFontSize * 0.54) / safeW)
          .ceil()
          .clamp(1, 4);
      return (estLines * lineHeightPt) + cellVerticalChromePt;
    }

    // Slice items into full-height chunks with Carried Over / Brought Forward totals
    final itemCols = <_ItemColChunk>[];
    if (includeItemSheet && itemRows.isNotEmpty) {
      final rawSlices = <({int startIdx, List<LoadItemRow> rows})>[];
      int cursor = 0;
      while (cursor < itemRows.length) {
        final startIdx = cursor;
        double usedH = 0.0;
        final chunkRows = <LoadItemRow>[];
        while (cursor < itemRows.length && chunkRows.length < rowsPerCol) {
          final h = estimateRowHeight(itemRows[cursor].itemName, itemNameMaxW - 8);
          if (chunkRows.isNotEmpty && (usedH + h) > maxColRowsHeightPt) {
            break;
          }
          chunkRows.add(itemRows[cursor]);
          usedH += h;
          cursor++;
        }
        rawSlices.add((startIdx: startIdx, rows: chunkRows));
      }

      int runningCartoon = 0;
      int runningLoose = 0;
      int runningQty = 0;
      for (int c = 0; c < rawSlices.length; c++) {
        final sl = rawSlices[c];
        final bfCtn = runningCartoon;
        final bfLoose = runningLoose;
        final bfQty = runningQty;
        for (final r in sl.rows) {
          runningCartoon += r.totalCartoon;
          runningLoose += r.totalLoose;
          runningQty += r.totalQuantity;
        }
        itemCols.add(
          _ItemColChunk(
            startIdx: sl.startIdx,
            rows: sl.rows,
            isFirst: c == 0,
            isLast: c == rawSlices.length - 1,
            bfCartoon: bfCtn,
            bfLoose: bfLoose,
            bfQty: bfQty,
            coCartoon: runningCartoon,
            coLoose: runningLoose,
            coQty: runningQty,
          ),
        );
      }
    }

    // Slice billing / outlet rows into full-height chunks
    final billingCols = <_BillingColChunk>[];
    if (includeBillingSheet && billingRows.isNotEmpty) {
      final totalBillingAmt = billingRows.fold<double>(
        0.0,
        (s, r) => s + r.amount,
      );
      final rawSlices = <({int startIdx, List<LoadBillingRow> rows})>[];
      int cursor = 0;
      while (cursor < billingRows.length) {
        final startIdx = cursor;
        double usedH = 0.0;
        final chunkRows = <LoadBillingRow>[];
        while (cursor < billingRows.length && chunkRows.length < rowsPerCol) {
          final h = estimateRowHeight(
            billingRows[cursor].partyName,
            partyNameMaxW - 8,
          );
          if (chunkRows.isNotEmpty && (usedH + h) > maxColRowsHeightPt) {
            break;
          }
          chunkRows.add(billingRows[cursor]);
          usedH += h;
          cursor++;
        }
        rawSlices.add((startIdx: startIdx, rows: chunkRows));
      }
      for (int c = 0; c < rawSlices.length; c++) {
        billingCols.add(
          _BillingColChunk(
            startIdx: rawSlices[c].startIdx,
            rows: rawSlices[c].rows,
            isLast: c == rawSlices.length - 1,
            grandTotal: totalBillingAmt,
          ),
        );
      }
    }

    final doc = pw.Document(
      title: 'Load Sheet - ${firmInfo.firmName}',
      author: firmInfo.firmName,
    );

    // Pair panels onto landscape/portrait pages
    final pages = <({
      String headerTitle,
      _PanelSpec left,
      _PanelSpec? right,
    })>[];

    if (!isTwoCol) {
      for (final ic in itemCols) {
        pages.add((
          headerTitle: 'Loading Item Sheet',
          left: _PanelSpec.items(ic),
          right: null,
        ));
      }
      for (final bc in billingCols) {
        pages.add((
          headerTitle: 'Loading Billing Sheet',
          left: _PanelSpec.billing(bc),
          right: null,
        ));
      }
    } else {
      final pendingBills = List<_BillingColChunk>.from(billingCols);
      for (int i = 0; i < itemCols.length; i += 2) {
        final leftItem = itemCols[i];
        _PanelSpec? rightPanel;
        var title = 'Loading Item Sheet';
        if (i + 1 < itemCols.length) {
          rightPanel = _PanelSpec.items(itemCols[i + 1]);
        } else if (cfg.combineOutletsInSecondColumn &&
            pendingBills.isNotEmpty) {
          rightPanel = _PanelSpec.billing(pendingBills.removeAt(0));
          title = 'Loading Item & Billing Sheet';
        }
        pages.add((
          headerTitle: title,
          left: _PanelSpec.items(leftItem),
          right: rightPanel,
        ));
      }

      for (int j = 0; j < pendingBills.length; j += 2) {
        final leftBill = pendingBills[j];
        final rightBill = (j + 1 < pendingBills.length)
            ? _PanelSpec.billing(pendingBills[j + 1])
            : null;
        pages.add((
          headerTitle: 'Loading Billing Sheet',
          left: _PanelSpec.billing(leftBill),
          right: rightBill,
        ));
      }
    }

    for (int pIdx = 0; pIdx < pages.length; pIdx++) {
      final pageSpec = pages[pIdx];
      doc.addPage(
        pw.Page(
          pageFormat: pageFormat,
          margin: const pw.EdgeInsets.fromLTRB(
            hMargin,
            vMargin,
            hMargin,
            vMargin,
          ),
          build: (_) {
            pw.Widget buildPanel(_PanelSpec spec) {
              if (spec.itemChunk != null) {
                return _buildItemTable(
                  chunk: spec.itemChunk!,
                  isTwoCol: isTwoCol,
                  itemNameMaxW: itemNameMaxW,
                  baseStyle: baseStyle,
                  boldStyle: boldStyle,
                  smallStyle: smallStyle,
                  shapedImages: shapedImages,
                  showSectionHeading: pageSpec.right != null &&
                      pageSpec.right!.billingChunk != null,
                );
              }
              return _buildBillingTable(
                chunk: spec.billingChunk!,
                isTwoCol: isTwoCol,
                partyNameMaxW: partyNameMaxW,
                baseStyle: baseStyle,
                boldStyle: boldStyle,
                shapedImages: shapedImages,
                showSectionHeading: pageSpec.left.itemChunk != null,
              );
            }

            return pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.stretch,
              children: [
                _buildSheetHeader(
                  firmInfo: firmInfo,
                  sheetTitle: pageSpec.headerTitle,
                  periodText: periodText,
                  pageNo: pIdx + 1,
                  totalPages: pages.length,
                  routeLabel: routeLabel,
                  baseStyle: baseStyle,
                  boldStyle: boldStyle,
                  smallStyle: smallStyle,
                  shapedImages: shapedImages,
                ),
                pw.SizedBox(height: 6),
                if (!isTwoCol)
                  buildPanel(pageSpec.left)
                else
                  pw.Row(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      pw.Expanded(child: buildPanel(pageSpec.left)),
                      pw.SizedBox(width: colGap),
                      pw.Expanded(
                        child: pageSpec.right != null
                            ? buildPanel(pageSpec.right!)
                            : pw.SizedBox(),
                      ),
                    ],
                  ),
              ],
            );
          },
        ),
      );
    }

    return doc.save();
  }

  static pw.Widget _buildItemTable({
    required _ItemColChunk chunk,
    required bool isTwoCol,
    required double itemNameMaxW,
    required pw.TextStyle baseStyle,
    required pw.TextStyle boldStyle,
    required pw.TextStyle smallStyle,
    required Map<String, ShapedPdfTextImage> shapedImages,
    bool showSectionHeading = false,
  }) {
    final slW = isTwoCol ? 24.0 : 30.0;
    final ctnW = isTwoCol ? 38.0 : 56.0;
    final looseW = isTwoCol ? 38.0 : 54.0;
    final qtyW = isTwoCol ? 80.0 : 76.0;

    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.stretch,
      children: [
        if (showSectionHeading)
          pw.Padding(
            padding: const pw.EdgeInsets.only(bottom: 3),
            child: pw.Text(
              'LOADING ITEMS SUMMARY',
              style: boldStyle.copyWith(fontSize: boldStyle.fontSize! + 0.3),
            ),
          ),
        pw.Table(
          border: pw.TableBorder.all(color: PdfColors.black, width: 0.5),
          columnWidths: {
            0: pw.FixedColumnWidth(slW),
            1: const pw.FlexColumnWidth(1.0),
            2: pw.FixedColumnWidth(ctnW),
            3: pw.FixedColumnWidth(looseW),
            4: pw.FixedColumnWidth(qtyW),
          },
          children: [
            pw.TableRow(
              decoration: const pw.BoxDecoration(color: PdfColors.grey200),
              children: [
                _hdrCell(isTwoCol ? 'Sl' : 'Sl No', boldStyle, pw.TextAlign.center),
                _hdrCell('Item Name', boldStyle, pw.TextAlign.left),
                _hdrCell(
                  isTwoCol ? 'Ctn' : 'Total\nCartoon',
                  boldStyle,
                  pw.TextAlign.right,
                ),
                _hdrCell(
                  isTwoCol ? 'Lse' : 'Total\nLoose',
                  boldStyle,
                  pw.TextAlign.right,
                ),
                _hdrCell(
                  isTwoCol ? 'Total Qty' : 'Total\nQuantity',
                  boldStyle,
                  pw.TextAlign.right,
                ),
              ],
            ),
            if (!chunk.isFirst)
              pw.TableRow(
                children: [
                  _cell('', smallStyle, pw.TextAlign.center),
                  _cell('Brought Forward ...', boldStyle, pw.TextAlign.right),
                  _cell(
                    chunk.bfCartoon > 0 ? _intFmt.format(chunk.bfCartoon) : '',
                    boldStyle,
                    pw.TextAlign.right,
                  ),
                  _cell(
                    chunk.bfLoose > 0 ? _intFmt.format(chunk.bfLoose) : '',
                    boldStyle,
                    pw.TextAlign.right,
                  ),
                  _cell(
                    '${_intFmt.format(chunk.bfQty)} PCS',
                    boldStyle,
                    pw.TextAlign.right,
                  ),
                ],
              ),
            for (int i = 0; i < chunk.rows.length; i++)
              pw.TableRow(
                children: [
                  _cell(
                    '${chunk.startIdx + i + 1}',
                    baseStyle,
                    pw.TextAlign.center,
                  ),
                  _textOrShapedCell(
                    chunk.rows[i].itemName,
                    baseStyle,
                    shapedImages,
                    maxWidthPt: itemNameMaxW,
                  ),
                  _cell(
                    chunk.rows[i].totalCartoon > 0
                        ? _intFmt.format(chunk.rows[i].totalCartoon)
                        : '',
                    baseStyle,
                    pw.TextAlign.right,
                  ),
                  _cell(
                    chunk.rows[i].totalLoose > 0
                        ? _intFmt.format(chunk.rows[i].totalLoose)
                        : '',
                    baseStyle,
                    pw.TextAlign.right,
                  ),
                  _cell(
                    '${_intFmt.format(chunk.rows[i].totalQuantity)} PCS',
                    boldStyle,
                    pw.TextAlign.right,
                  ),
                ],
              ),
            if (!chunk.isLast)
              pw.TableRow(
                children: [
                  _cell('', smallStyle, pw.TextAlign.center),
                  _cell('Carried Over ...', boldStyle, pw.TextAlign.right),
                  _cell(
                    chunk.coCartoon > 0 ? _intFmt.format(chunk.coCartoon) : '',
                    boldStyle,
                    pw.TextAlign.right,
                  ),
                  _cell(
                    chunk.coLoose > 0 ? _intFmt.format(chunk.coLoose) : '',
                    boldStyle,
                    pw.TextAlign.right,
                  ),
                  _cell(
                    '${_intFmt.format(chunk.coQty)} PCS',
                    boldStyle,
                    pw.TextAlign.right,
                  ),
                ],
              )
            else
              pw.TableRow(
                decoration: const pw.BoxDecoration(color: PdfColors.grey100),
                children: [
                  _cell('', boldStyle, pw.TextAlign.center),
                  _cell('TOTAL', boldStyle, pw.TextAlign.right),
                  _cell(
                    chunk.coCartoon > 0 ? _intFmt.format(chunk.coCartoon) : '',
                    boldStyle,
                    pw.TextAlign.right,
                  ),
                  _cell(
                    chunk.coLoose > 0 ? _intFmt.format(chunk.coLoose) : '',
                    boldStyle,
                    pw.TextAlign.right,
                  ),
                  _cell(
                    '${_intFmt.format(chunk.coQty)} PCS',
                    boldStyle,
                    pw.TextAlign.right,
                  ),
                ],
              ),
          ],
        ),
        if (!chunk.isLast)
          pw.Padding(
            padding: const pw.EdgeInsets.only(top: 5),
            child: pw.Align(
              alignment: pw.Alignment.centerRight,
              child: pw.Text(
                isTwoCol ? 'continued in next column ...' : 'continued ...',
                style: smallStyle.copyWith(fontStyle: pw.FontStyle.italic),
              ),
            ),
          ),
      ],
    );
  }

  static pw.Widget _buildBillingTable({
    required _BillingColChunk chunk,
    required bool isTwoCol,
    required double partyNameMaxW,
    required pw.TextStyle baseStyle,
    required pw.TextStyle boldStyle,
    required Map<String, ShapedPdfTextImage> shapedImages,
    bool showSectionHeading = false,
  }) {
    final slW = isTwoCol ? 22.0 : 30.0;
    final invW = isTwoCol ? 78.0 : 96.0;
    final amtW = isTwoCol ? 88.0 : 78.0;
    final recW = isTwoCol ? 48.0 : 72.0;

    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.stretch,
      children: [
        if (showSectionHeading)
          pw.Padding(
            padding: const pw.EdgeInsets.only(bottom: 3),
            child: pw.Text(
              'OUTLET / BILLING SHEET',
              style: boldStyle.copyWith(fontSize: boldStyle.fontSize! + 0.3),
            ),
          ),
        pw.Table(
          border: pw.TableBorder.all(color: PdfColors.black, width: 0.5),
          columnWidths: {
            0: pw.FixedColumnWidth(slW),
            1: pw.FixedColumnWidth(invW),
            2: const pw.FlexColumnWidth(1.0),
            3: pw.FixedColumnWidth(amtW),
            4: pw.FixedColumnWidth(recW),
          },
          children: [
            pw.TableRow(
              decoration: const pw.BoxDecoration(color: PdfColors.grey200),
              children: [
                _hdrCell(isTwoCol ? 'Sl' : 'Sl No', boldStyle, pw.TextAlign.center),
                _hdrCell(
                  isTwoCol ? 'Bill No' : 'Invoice No',
                  boldStyle,
                  pw.TextAlign.left,
                ),
                _hdrCell(
                  isTwoCol ? 'Outlet / Party Name' : 'Party Name',
                  boldStyle,
                  pw.TextAlign.left,
                ),
                _hdrCell('Amount', boldStyle, pw.TextAlign.right),
                _hdrCell(
                  isTwoCol ? 'Recd' : 'Amount\nReceived',
                  boldStyle,
                  pw.TextAlign.center,
                ),
              ],
            ),
            for (int i = 0; i < chunk.rows.length; i++)
              pw.TableRow(
                children: [
                  _cell(
                    '${chunk.startIdx + i + 1}',
                    baseStyle,
                    pw.TextAlign.center,
                  ),
                  _cell(chunk.rows[i].invoiceNo, baseStyle, pw.TextAlign.left),
                  _textOrShapedCell(
                    MarathiSearchHelper.hasDevanagari(chunk.rows[i].partyName)
                        ? chunk.rows[i].partyName
                        : chunk.rows[i].partyName.toUpperCase(),
                    baseStyle,
                    shapedImages,
                    maxWidthPt: partyNameMaxW,
                  ),
                  _cell(
                    _amtFmt.format(chunk.rows[i].amount),
                    boldStyle,
                    pw.TextAlign.right,
                  ),
                  _cell('', baseStyle, pw.TextAlign.center),
                ],
              ),
            if (chunk.isLast)
              pw.TableRow(
                decoration: const pw.BoxDecoration(color: PdfColors.grey100),
                children: [
                  _cell('', boldStyle, pw.TextAlign.center),
                  _cell('', boldStyle, pw.TextAlign.left),
                  _cell('Total  :', boldStyle, pw.TextAlign.right),
                  _cell(
                    _amtFmt.format(chunk.grandTotal),
                    boldStyle.copyWith(fontSize: boldStyle.fontSize! + 0.8),
                    pw.TextAlign.right,
                  ),
                  _cell('', boldStyle, pw.TextAlign.center),
                ],
              ),
          ],
        ),
      ],
    );
  }

  static pw.Widget _buildSheetHeader({
    required FirmBankInfo firmInfo,
    required String sheetTitle,
    required String periodText,
    required int pageNo,
    required int totalPages,
    String? routeLabel,
    required pw.TextStyle baseStyle,
    required pw.TextStyle boldStyle,
    required pw.TextStyle smallStyle,
    required Map<String, ShapedPdfTextImage> shapedImages,
  }) {
    final addrSingleLine = firmInfo.address.replaceAll('\n', ', ').trim();
    final firmTitleSize = (boldStyle.fontSize! + 2.0).clamp(9.8, 15.0).toDouble();
    final sheetTitleSize = (boldStyle.fontSize! + 1.4).clamp(9.2, 14.5).toDouble();

    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.stretch,
      children: [
        pw.Center(
          child: pw.Text(
            firmInfo.displayInvoiceTitle,
            style: boldStyle.copyWith(fontSize: firmTitleSize),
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
                    style: boldStyle.copyWith(fontSize: sheetTitleSize),
                  ),
                  pw.Text(periodText, style: baseStyle),
                  if (routeLabel != null && routeLabel.trim().isNotEmpty)
                    pw.Padding(
                      padding: const pw.EdgeInsets.only(top: 1),
                      child: PdfDevanagariTextRenderer.buildPdfText(
                        routeLabel.trim(),
                        style: boldStyle,
                        shapedImages: shapedImages,
                        maxWidthPt: 280.0,
                      ),
                    ),
                ],
              ),
            ),
            pw.Positioned(
              right: 0,
              bottom: 0,
              child: pw.Text(
                'Page $pageNo of $totalPages',
                style: smallStyle,
              ),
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
        padding: const pw.EdgeInsets.symmetric(horizontal: 4, vertical: 3.5),
        child: pw.Text(text, style: style, textAlign: align),
      );

  static pw.Widget _cell(
    String text,
    pw.TextStyle style,
    pw.TextAlign align,
  ) =>
      pw.Padding(
        padding: const pw.EdgeInsets.symmetric(horizontal: 4, vertical: 3.0),
        child: pw.Text(text, style: style, textAlign: align),
      );

  static pw.Widget _textOrShapedCell(
    String text,
    pw.TextStyle style,
    Map<String, ShapedPdfTextImage> shapedImages, {
    double maxWidthPt = 195.0,
  }) =>
      pw.Padding(
        padding: const pw.EdgeInsets.symmetric(horizontal: 4, vertical: 3.0),
        child: PdfDevanagariTextRenderer.buildPdfText(
          text,
          style: style,
          shapedImages: shapedImages,
          maxWidthPt: maxWidthPt,
        ),
      );

  /// Builds a clean, descriptive PDF filename in `<Firm> <Route> <Date>.pdf`
  /// format (e.g. `Purva Chakan 21-12-2026.pdf`).
  static String buildLoadSheetFileName({
    required String firmName,
    List<SalesOrderModel> orders = const [],
    String? routeLabel,
    DateTime? reportDate,
  }) {
    final lowerFirm = firmName.trim().toLowerCase();
    final firmShort = lowerFirm.contains('purva')
        ? 'Purva'
        : (lowerFirm.contains('manas') ? 'Manas' : firmName.trim());

    String rawRoute = (routeLabel ?? '').trim();
    if (rawRoute.isEmpty && orders.isNotEmpty) {
      rawRoute = orders
          .map((o) => MarathiSearchHelper.toEnglishDisplay(o.routeName).trim())
          .where((r) => r.isNotEmpty)
          .toSet()
          .join(', ');
    } else if (rawRoute.isNotEmpty) {
      rawRoute = MarathiSearchHelper.toEnglishDisplay(rawRoute).trim();
    }
    final cleanRoute = rawRoute
        .replaceAll(RegExp(r'[\\/:*?"<>|]+'), '-')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();

    final dateTag = DateFormat('dd-MM-yyyy').format(reportDate ?? DateTime.now());
    final parts = <String>[
      if (firmShort.isNotEmpty) firmShort,
      if (cleanRoute.isNotEmpty) cleanRoute,
      dateTag,
    ];
    return '${parts.join(' ')}.pdf';
  }

  static Future<void> previewOrPrintLoadSheet(
    BuildContext context, {
    required String firmName,
    List<SalesOrderModel> orders = const [],
    List<SalesBillModel> bills = const [],
    bool includeItemSheet = true,
    bool includeBillingSheet = true,
    String? routeLabel,
    DateTime? reportDate,
    ErpLoadSheetSettings? settingsOverride,
  }) async {
    try {
      final bytes = await generateLoadSheetPdfBytes(
        firmName: firmName,
        orders: orders,
        bills: bills,
        includeItemSheet: includeItemSheet,
        includeBillingSheet: includeBillingSheet,
        periodStart: reportDate,
        periodEnd: reportDate,
        routeLabel: routeLabel,
        settingsOverride: settingsOverride,
      );
      final fileName = buildLoadSheetFileName(
        firmName: firmName,
        orders: orders,
        routeLabel: routeLabel,
        reportDate: reportDate,
      );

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

      final printSettings = settingsOverride ?? settings;
      await Printing.layoutPdf(
        format: printSettings.landscape ? PdfPageFormat.a4.landscape : PdfPageFormat.a4,
        onLayout: (PdfPageFormat format) async => bytes,
        name: fileName,
      );
    } catch (e) {
      debugPrint('LoadSheetPdfService preview/print notice: $e');
    }
  }

  /// Generates the Load Sheet PDF and shares it as `<Firm> <Route> <Date>.pdf`
  /// via native/Web Share Sheet (WhatsApp, Gmail, etc.) or downloads with WhatsApp
  /// fallback on desktop browsers.
  static Future<void> shareLoadSheetPdf(
    BuildContext context, {
    required String firmName,
    List<SalesOrderModel> orders = const [],
    List<SalesBillModel> bills = const [],
    bool includeItemSheet = true,
    bool includeBillingSheet = true,
    String? routeLabel,
    DateTime? reportDate,
    ErpLoadSheetSettings? settingsOverride,
  }) async {
    try {
      final bytes = await generateLoadSheetPdfBytes(
        firmName: firmName,
        orders: orders,
        bills: bills,
        includeItemSheet: includeItemSheet,
        includeBillingSheet: includeBillingSheet,
        periodStart: reportDate,
        periodEnd: reportDate,
        routeLabel: routeLabel,
        settingsOverride: settingsOverride,
      );
      final fileName = buildLoadSheetFileName(
        firmName: firmName,
        orders: orders,
        routeLabel: routeLabel,
        reportDate: reportDate,
      );

      final isHeadlessWidgetTest = WidgetsBinding.instance.runtimeType
          .toString()
          .contains('AutomatedTestWidgetsFlutterBinding');
      if (isHeadlessWidgetTest) {
        return;
      }

      await ImageShareHelper.shareOrDownloadPdf(
        bytes,
        filename: fileName,
        title: fileName.replaceFirst(RegExp(r'\.pdf$', caseSensitive: false), ''),
      );
    } catch (e) {
      debugPrint('LoadSheetPdfService share notice: $e');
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

class _ItemColChunk {
  final int startIdx;
  final List<LoadItemRow> rows;
  final bool isFirst;
  final bool isLast;
  final int bfCartoon;
  final int bfLoose;
  final int bfQty;
  final int coCartoon;
  final int coLoose;
  final int coQty;

  const _ItemColChunk({
    required this.startIdx,
    required this.rows,
    required this.isFirst,
    required this.isLast,
    required this.bfCartoon,
    required this.bfLoose,
    required this.bfQty,
    required this.coCartoon,
    required this.coLoose,
    required this.coQty,
  });
}

class _BillingColChunk {
  final int startIdx;
  final List<LoadBillingRow> rows;
  final bool isLast;
  final double grandTotal;

  const _BillingColChunk({
    required this.startIdx,
    required this.rows,
    required this.isLast,
    required this.grandTotal,
  });
}

class _PanelSpec {
  final _ItemColChunk? itemChunk;
  final _BillingColChunk? billingChunk;

  const _PanelSpec._({this.itemChunk, this.billingChunk});

  factory _PanelSpec.items(_ItemColChunk c) => _PanelSpec._(itemChunk: c);
  factory _PanelSpec.billing(_BillingColChunk c) =>
      _PanelSpec._(billingChunk: c);
}
