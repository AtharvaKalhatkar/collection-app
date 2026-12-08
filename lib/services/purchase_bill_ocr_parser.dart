import 'dart:math' as math;

import '../models/erp_billing_models.dart';
import '../widgets/tally_voucher_widgets.dart';
import 'bill_text_parser.dart';
import 'order_catalog_service.dart';
import 'purchase_bill_ai_service.dart';

/// Deterministic, column-aware Purchase Bill OCR parser.
///
/// Parses Y-aligned tabular OCR output (from native PDF.js text extraction or
/// Tesseract OCR image scanning) into structured invoice metadata and line items
/// verified mathematically against quantities, rates, discounts, and HSN/GST slabs.
class PurchaseBillOcrParser {
  PurchaseBillOcrParser._();

  static final RegExp _gstinRe = RegExp(
    r'\b([0-3]\d[A-Z]{5}\d{4}[A-Z][1-9A-Z]Z[0-9A-Z])\b',
  );
  static final RegExp _hsnRe = RegExp(r'^\d{4}(\d{2}(\d{2})?)?$');
  static final RegExp _boxDashQtyRe = RegExp(
    r'^(\d{1,3})\s*-\s*(\d{1,4})\s*(?:box|bx|cs|case)?$',
    caseSensitive: false,
  );
  static final RegExp _boxDashInlineRe = RegExp(
    r'\b(\d{1,3})\s*-\s*(\d{1,4})\s*(?:box|bx|cs|case)\b',
    caseSensitive: false,
  );
  static final RegExp _qtyUnitInlineRe = RegExp(
    r'\b(\d+(?:\.\d{1,2})?)\s*(cs|case|cases|box|bx|ctn|pcs|pc|nos|ut|doz|dozen|pkt|btl|jar|kg|ltr|tray)\b',
    caseSensitive: false,
  );
  static final RegExp _freeInlineRe = RegExp(
    r'(?:\+|free|fr|bonus)\s*[:\-]?\s*(\d{1,4})|\b(\d{1,4})\s*(?:free|fr)\b',
    caseSensitive: false,
  );
  static final RegExp _packHintRe = RegExp(
    r'(?:1\s*[x×\*]\s*|cl\s*|pack\s*|\()(\d{1,4})(?:\s*(?:pcs|pc|ut|s))?\)?',
    caseSensitive: false,
  );
  static final RegExp _pctTokenRe = RegExp(r'^(\d{1,2}(?:\.\d{1,2})?)\s*%$');
  static final RegExp _numTokenRe = RegExp(
    r'^(?:₹|rs\.?)?\s*(\d{1,3}(?:,\d{2,3})*(?:\.\d{1,4})?|\d+(?:\.\d{1,4})?)$',
    caseSensitive: false,
  );
  static final RegExp _explicitInvRe = RegExp(
    r'(?:tax\s*invoice\s*(?:no|num|#)|invoice\s*(?:no|num|number)|inv\.?\s*(?:no|num|#)|bill\s*(?:no|num|#)|voucher\s*(?:no|num|#)|memo\s*(?:no|#))[\s.:#\-]*([A-Za-z0-9][A-Za-z0-9\-_/]{1,22})',
    caseSensitive: false,
  );
  static final RegExp _dateExplicitRe = RegExp(
    r'(?:date|dated|dt|inv\.?\s*date|bill\s*date)[\s.:#\-]*([0-3]?\d[\/\-.\s](?:[0-1]?\d|jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*[\/\-.\s](?:20\d{2}|\d{2}))',
    caseSensitive: false,
  );
  static final RegExp _standaloneDateRe = RegExp(
    r'\b([0-3]?\d[\/\-](?:[0-1]?\d|jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*[\/\-](?:20\d{2}|\d{2}))\b',
    caseSensitive: false,
  );

  static PurchaseBillAiResult parse({
    required String rawOcrText,
    String? preferredFirm,
    AiCompanyBillFormat formatProfile = AiCompanyBillFormat.autoDetect,
    String customFormatHint = '',
    List<PurchasePartyModel> knownSuppliers = const [],
  }) {
    final cleanText = rawOcrText.trim();
    if (cleanText.isEmpty) {
      return const PurchaseBillAiResult(
        success: false,
        errorMessage: 'OCR returned empty text from bill image/PDF.',
      );
    }

    final pages = cleanText.split('=== PAGE BREAK ===');
    final firstPageLines = _splitLines(pages.first);
    final lastPageLines = _splitLines(pages.last);
    final allLines = _splitLines(cleanText.replaceAll('=== PAGE BREAK ===', '\n'));

    final headerEnd = math.min(
      firstPageLines.length,
      math.max(12, (firstPageLines.length * 0.45).ceil()),
    );
    final headerLines = firstPageLines.take(headerEnd).toList();
    final headerJoined = headerLines.join('\n');

    final footerCount = math.min(
      lastPageLines.length,
      math.max(12, (lastPageLines.length * 0.45).ceil()),
    );
    final footerStart = math.max(0, lastPageLines.length - footerCount);
    final footerLines = lastPageLines.skip(footerStart).toList();
    final footerJoined = footerLines.join('\n');

    final firmHint = _detectBuyerFirmHint(
      headerLines: headerLines,
      preferredFirm: preferredFirm,
      formatProfile: formatProfile,
    );
    final gstins = _extractSellerAndBuyerGstins(headerLines);
    final supplierGstin = gstins.sellerGstin;
    final billNo = _extractBillNumber(headerLines, headerJoined, supplierGstin);
    final parsedDate = _extractBillDate(headerLines, headerJoined);
    final supplierName = _extractSupplierName(
      headerLines: headerLines,
      supplierGstin: supplierGstin,
      knownSuppliers: knownSuppliers,
    );

    final grandTotal = _extractGrandTotal(footerLines, footerJoined);
    final hsnGstMap = _extractHsnGstMap(footerLines);

    final parsedItems = _parseTableItems(
      allLines: allLines,
      formatProfile: formatProfile,
      customFormatHint: customFormatHint,
      firmHint: firmHint,
      hsnGstMap: hsnGstMap,
    );

    return PurchaseBillAiResult(
      success: parsedItems.isNotEmpty,
      errorMessage: parsedItems.isEmpty
          ? 'OCR read printed text but could not isolate product lines cleanly. Inspect raw OCR text or switch to Manual / Excel.'
          : null,
      billNumber: (billNo != null && billNo.isNotEmpty) ? billNo : null,
      billDate: parsedDate,
      supplierName: (supplierName != null && supplierName.isNotEmpty)
          ? supplierName
          : null,
      supplierGstin: (supplierGstin != null && supplierGstin.isNotEmpty)
          ? supplierGstin
          : null,
      firmHint: firmHint,
      detectedFormat: 'OCR Precision (${formatProfile.label})',
      extractionNotes: parsedItems.isNotEmpty
          ? 'Exact OCR extracted ${parsedItems.length} item(s) locally without AI guessing.'
          : 'No tabular line items matched.',
      printedGrandTotal: grandTotal,
      items: parsedItems,
      rawResponseText: cleanText,
    );
  }

  static List<String> _splitLines(String text) => text
      .split('\n')
      .map((l) => l.trim())
      .where((l) => l.isNotEmpty)
      .toList();

  static String? _detectBuyerFirmHint({
    required List<String> headerLines,
    String? preferredFirm,
    required AiCompanyBillFormat formatProfile,
  }) {
    for (final line in headerLines) {
      final low = line.toLowerCase();
      final isBuyerCtx = low.contains('buyer') ||
          low.contains('consignee') ||
          low.contains('bill to') ||
          low.contains('ship to') ||
          low.contains('m/s') ||
          low.contains('to:');
      if (isBuyerCtx && low.contains('manas')) {
        return OrderCatalogService.manas;
      }
      if (isBuyerCtx && low.contains('purva')) {
        return OrderCatalogService.purva;
      }
    }
    return preferredFirm ?? formatProfile.firmHint;
  }

  static ({String? sellerGstin, String? buyerGstin})
      _extractSellerAndBuyerGstins(List<String> headerLines) {
    String? seller;
    String? buyer;
    for (final line in headerLines) {
      final matches = _gstinRe.allMatches(line.toUpperCase());
      if (matches.isEmpty) continue;
      final low = line.toLowerCase();
      final looksBuyer = low.contains('purva') ||
          low.contains('manas') ||
          low.contains('buyer') ||
          low.contains('consignee') ||
          low.contains('bill to');
      for (final m in matches) {
        final code = m.group(1)!;
        if (looksBuyer) {
          buyer ??= code;
        } else {
          seller ??= code;
        }
      }
    }
    return (sellerGstin: seller, buyerGstin: buyer);
  }

  static String? _extractBillNumber(
    List<String> headerLines,
    String headerJoined,
    String? sellerGstin,
  ) {
    for (final line in headerLines) {
      final m = _explicitInvRe.firstMatch(line);
      if (m != null) {
        final cand = (m.group(1) ?? '').trim();
        if (_isPlausibleBillNo(cand, sellerGstin)) return cand;
      }
    }
    final fallback = BillTextParser.parse(headerJoined).billNumber;
    if (fallback != null && _isPlausibleBillNo(fallback, sellerGstin)) {
      return fallback;
    }
    return null;
  }

  static bool _isPlausibleBillNo(String val, String? sellerGstin) {
    if (val.length < 2 || val.length > 24) return false;
    if (!RegExp(r'\d').hasMatch(val)) return false;
    if (sellerGstin != null && val.toUpperCase() == sellerGstin) return false;
    if (RegExp(r'^\d{10,}$').hasMatch(val)) return false;
    final low = val.toLowerCase();
    if (low == 'dated' || low == 'date' || low == 'gstin' || low == 'india') {
      return false;
    }
    return true;
  }

  static DateTime? _extractBillDate(
    List<String> headerLines,
    String headerJoined,
  ) {
    for (final line in headerLines) {
      final m = _dateExplicitRe.firstMatch(line);
      if (m != null) {
        final raw = (m.group(1) ?? '').trim();
        final dt = TallyDateParser.parse(raw);
        if (dt != null) return dt;
      }
    }
    for (final line in headerLines) {
      final m = _standaloneDateRe.firstMatch(line);
      if (m != null) {
        final raw = (m.group(1) ?? '').trim();
        final dt = TallyDateParser.parse(raw);
        if (dt != null) return dt;
      }
    }
    return BillTextParser.parse(headerJoined).billDate;
  }

  static String? _extractSupplierName({
    required List<String> headerLines,
    required String? supplierGstin,
    required List<PurchasePartyModel> knownSuppliers,
  }) {
    if (supplierGstin != null && knownSuppliers.isNotEmpty) {
      final byGst = PurchaseBillAiService.matchSupplierParty(
        supplierGstin: supplierGstin,
        knownSuppliers: knownSuppliers,
      );
      if (byGst != null) return byGst.name;
    }

    for (final line in headerLines.take(12)) {
      final low = line.toLowerCase();
      if (low.contains('purva') || low.contains('manas')) continue;
      if (low.contains('tax invoice') ||
          low.contains('invoice no') ||
          low.contains('buyer') ||
          low.contains('consignee')) {
        continue;
      }
      final cleaned = line
          .split('|')
          .first
          .replaceAll(RegExp(r'(?:gstin|ph|mob|tel).*', caseSensitive: false), '')
          .trim();
      if (cleaned.length < 4) continue;
      if (knownSuppliers.isNotEmpty) {
        final hit = PurchaseBillAiService.matchSupplierParty(
          supplierName: cleaned,
          knownSuppliers: knownSuppliers,
        );
        if (hit != null) return hit.name;
      }
      if (RegExp(
        r'\b(?:pvt|ltd|limited|llp|enterprises|distributors|agencies|agency|traders|foods|india|care|marketing)\b',
        caseSensitive: false,
      ).hasMatch(cleaned)) {
        return cleaned;
      }
    }

    // Fallback to top seller heading above first GSTIN
    for (final line in headerLines.take(6)) {
      final low = line.toLowerCase();
      if (low.contains('tax invoice') ||
          low.contains('original for') ||
          low.contains('purva') ||
          low.contains('manas') ||
          low.contains('gstin')) {
        continue;
      }
      final cell = line.split('|').first.trim();
      if (cell.length >= 4 && RegExp(r'[A-Za-z]{3,}').hasMatch(cell)) {
        return cell;
      }
    }
    return null;
  }

  static double _extractGrandTotal(
    List<String> footerLines,
    String footerJoined,
  ) {
    final parsed = BillTextParser.parse(footerJoined, footerText: footerJoined);
    if (parsed.amount != null && parsed.amount! > 0) {
      return parsed.amount!;
    }
    final re = RegExp(
      r'(?:grand\s*total|net\s*payable|invoice\s*total|bill\s*amount|total)[^\d]{0,18}(\d{1,3}(?:,\d{2,3})*(?:\.\d{1,2})?)',
      caseSensitive: false,
    );
    double best = 0.0;
    for (final line in footerLines.reversed) {
      final m = re.firstMatch(line);
      if (m != null) {
        final v = _parseMoney(m.group(1)!) ?? 0.0;
        if (v > best) best = v;
      }
    }
    return best;
  }

  static Map<String, double> _extractHsnGstMap(List<String> footerLines) {
    final map = <String, double>{};
    for (final line in footerLines) {
      final cells = _splitCells(line);
      String? hsn;
      final pcts = <double>[];
      for (final c in cells) {
        final tok = c.trim();
        if (hsn == null && _hsnRe.hasMatch(tok)) {
          final v = int.tryParse(tok) ?? 0;
          if (v >= 1000) hsn = tok;
        }
        final pctM = _pctTokenRe.firstMatch(tok);
        if (pctM != null) {
          final p = double.tryParse(pctM.group(1)!) ?? 0.0;
          if (p > 0 && p <= 28) pcts.add(p);
        }
      }
      if (hsn != null && pcts.isNotEmpty) {
        final slab = _normalizeGstSlabs(pcts);
        if (slab > 0) map[hsn] = slab;
      }
    }
    return map;
  }

  static double _normalizeGstSlabs(List<double> pcts) {
    if (pcts.isEmpty) return 0.0;
    // Detect identical CGST + SGST half-slabs (e.g. 9% + 9%, 2.5% + 2.5%)
    for (int i = 0; i < pcts.length; i++) {
      for (int j = i + 1; j < pcts.length; j++) {
        if ((pcts[i] - pcts[j]).abs() < 0.05 &&
            (pcts[i] == 2.5 || pcts[i] == 6.0 || pcts[i] == 9.0 || pcts[i] == 14.0)) {
          return pcts[i] * 2.0;
        }
      }
    }
    for (final p in pcts) {
      if (p == 5.0 || p == 12.0 || p == 18.0 || p == 28.0) return p;
    }
    return 0.0;
  }

  static List<AiExtractedPurchaseItem> _parseTableItems({
    required List<String> allLines,
    required AiCompanyBillFormat formatProfile,
    required String customFormatHint,
    required String? firmHint,
    required Map<String, double> hsnGstMap,
  }) {
    final results = <_RawOcrRow>[];
    _ColumnLayout? colLayout;
    final lowerHint = customFormatHint.toLowerCase();
    final hintPerCase = lowerHint.contains('per case') ||
        lowerHint.contains('case rate') ||
        lowerHint.contains('/cs') ||
        formatProfile == AiCompanyBillFormat.fena;

    for (final line in allLines) {
      final low = line.toLowerCase();

      // Detect table header row to capture exact column positions
      final looksHeader = (low.contains('description') ||
              low.contains('particulars') ||
              low.contains('item name') ||
              low.contains('product')) &&
          (low.contains('qty') ||
              low.contains('rate') ||
              low.contains('amount') ||
              low.contains('hsn') ||
              low.contains('disc'));
      if (looksHeader) {
        colLayout = _detectColumnLayout(line);
        continue;
      }

      if (_shouldSkipNoiseLine(line, low)) continue;

      // Stacked Free/Actual box qty line (e.g. Dabur "2-0 Box" immediately after "1-0 Box")
      if (results.isNotEmpty) {
        final stacked = _tryParseStackedQtyLine(line);
        if (stacked != null) {
          final prev = results.last;
          final refUpc = stacked.cases > 0 ? 0 : prev.packUnitsHint;
          final prevPaidTotal = prev.cases > 0 && refUpc > 0
              ? (prev.cases * refUpc + prev.looseUnits)
              : 0;
          if (stacked.cases > prev.cases) {
            // Delay total expansion through buildNormalizedItem by recording extra cases as packed free ratio or marker
            prev.stackedActualCases = stacked.cases;
            prev.stackedActualLoose = stacked.looseUnits;
          } else if (prevPaidTotal == 0 && stacked.looseUnits > prev.looseUnits) {
            prev.freeUnits += (stacked.looseUnits - prev.looseUnits);
          }
          continue;
        }
      }

      final parsed = _parseProductLine(
        line: line,
        colLayout: colLayout,
        hintPerCase: hintPerCase,
        formatProfile: formatProfile,
        hsnGstMap: hsnGstMap,
      );
      if (parsed != null) {
        results.add(parsed);
      }
    }

    final normalized = <AiExtractedPurchaseItem>[];
    for (int i = 0; i < results.length; i++) {
      final r = results[i];
      final prelimMatch = PurchaseBillAiService.matchLineToCatalog(
        rawName: r.rawName,
        brandHint: formatProfile.companyKey ?? '',
        hsnCode: r.hsnCode,
        mrp: r.mrp,
        preferredFirm: firmHint,
      );
      final upc = prelimMatch.bestMatch?.resolvedProduct.unitsPerCase ??
          (r.packUnitsHint > 0 ? r.packUnitsHint : 24);

      int totalUnits = r.totalUnits;
      int freeUnits = r.freeUnits;
      if (r.stackedActualCases > 0 || r.stackedActualLoose > 0) {
        final paidUnits = (r.cases * upc) + r.looseUnits;
        final actualUnits = (r.stackedActualCases * upc) + r.stackedActualLoose;
        if (actualUnits > paidUnits) {
          freeUnits += actualUnits - paidUnits;
          totalUnits = actualUnits;
        }
      }

      final gstFallback = r.gstPercent > 0
          ? r.gstPercent
          : (hsnGstMap[r.hsnCode] ?? 0.0);

      // Re-verify per-case vs per-unit against known SKU unitsPerCase & taxableAmount!
      String finalBasis = r.rateBasis;
      final paidUnitCount = r.billedUnitType == 'doz'
          ? (r.cases > 0 ? r.cases : r.looseUnits) * 12
          : (r.cases * upc) + r.looseUnits;
      if (r.rawRate > 0 && r.cases > 0 && r.taxableAmount > 0) {
        final netFactor = r.discountPercent > 0 && r.discountPercent < 100
            ? (1.0 - r.discountPercent / 100.0)
            : 1.0;
        final asCaseDiff =
            ((r.rawRate * r.cases * netFactor) - r.taxableAmount).abs();
        final asUnitDiff =
            ((r.rawRate * math.max(1, paidUnitCount) * netFactor) -
                    r.taxableAmount)
                .abs();
        if (asCaseDiff < asUnitDiff * 0.5 &&
            asCaseDiff <= r.taxableAmount * 0.12) {
          finalBasis = 'per_case';
        } else if (asUnitDiff <= r.taxableAmount * 0.12) {
          finalBasis = 'per_unit';
        }
      }

      normalized.add(
        PurchaseBillAiService.buildNormalizedItem(
          index: i,
          rawName: r.rawName,
          brandHint: formatProfile.companyKey ?? '',
          hsnCode: r.hsnCode,
          cases: r.cases,
          looseUnits: r.looseUnits,
          freeUnits: freeUnits,
          totalUnits: totalUnits,
          packUnitsHint: r.packUnitsHint,
          billedUnitType: r.billedUnitType,
          rawRate: r.rawRate,
          rateBasis: finalBasis,
          discountPercent: r.discountPercent,
          taxableAmount: r.taxableAmount,
          cgstPercent: r.cgstPercent,
          sgstPercent: r.sgstPercent,
          gstPercent: gstFallback,
          mrp: r.mrp,
          lineTotal: r.lineTotal,
          preferredFirm: firmHint,
        ),
      );
    }
    return normalized;
  }

  static bool _shouldSkipNoiseLine(String line, String low) {
    const noisePhrases = [
      'grand total',
      'sub total',
      'subtotal',
      'total payable',
      'net payable',
      'net amount',
      'taxable value',
      'round off',
      'rounding off',
      'brought forward',
      'carried forward',
      'bank details',
      'bank name',
      'a/c no',
      'ifsc',
      'terms & conditions',
      'terms and conditions',
      'authorised signatory',
      'subject to',
      'e. & o.e',
      'hsn/sac summary',
      'tax summary',
      'hsn summary',
      'gstin',
      'fssai',
      'pan no',
      'invoice no',
      'inv no',
      'bill no',
      'buyer',
      'consignee',
      'billed to',
      'ship to',
      'state name',
      'rupees ',
      'amount chargeable',
      'declaration',
      'computer generated',
    ];
    for (final p in noisePhrases) {
      if (low.contains(p)) return true;
    }
    if (low.startsWith('total ') ||
        low.startsWith('total:') ||
        low.startsWith('cgst ') ||
        low.startsWith('sgst ') ||
        low.startsWith('igst ')) {
      return true;
    }
    if (!RegExp(r'[A-Za-z]{3,}').hasMatch(line)) return true;
    return false;
  }

  static ({int cases, int looseUnits})? _tryParseStackedQtyLine(String line) {
    final cleaned = line.replaceAll('|', ' ').trim();
    final m = _boxDashQtyRe.firstMatch(cleaned);
    if (m != null) {
      return (
        cases: int.tryParse(m.group(1)!) ?? 0,
        looseUnits: int.tryParse(m.group(2)!) ?? 0,
      );
    }
    return null;
  }

  static List<String> _splitCells(String line) {
    if (line.contains('|')) {
      final trimmed = line
          .replaceFirst(RegExp(r'^\|+'), '')
          .replaceFirst(RegExp(r'\|+$'), '');
      return trimmed.split('|').map((c) => c.trim()).toList();
    }
    final multiSpace = line
        .split(RegExp(r'\s{2,}'))
        .map((c) => c.trim())
        .where((c) => c.isNotEmpty)
        .toList();
    if (multiSpace.length >= 3) return multiSpace;
    return line
        .split(RegExp(r'\s+'))
        .map((c) => c.trim())
        .where((c) => c.isNotEmpty)
        .toList();
  }

  static _ColumnLayout? _detectColumnLayout(String headerLine) {
    final cells = _splitCells(headerLine);
    if (cells.length < 3) return null;
    int? hsnIdx;
    int? qtyIdx;
    int? freeIdx;
    int? mrpIdx;
    int? rateIdx;
    int? discIdx;
    int? cgstIdx;
    int? sgstIdx;
    int? gstIdx;
    int? taxableIdx;
    int? totalIdx;

    for (int i = 0; i < cells.length; i++) {
      final c = cells[i].toLowerCase();
      if (c.contains('hsn')) {
        hsnIdx ??= i;
      } else if (c.contains('free') || c.contains('bonus')) {
        freeIdx ??= i;
      } else if (c.contains('qty') || c.contains('quantity')) {
        qtyIdx ??= i;
      } else if (c.contains('mrp')) {
        mrpIdx ??= i;
      } else if (c.contains('disc') || c.contains('sch')) {
        discIdx ??= i;
      } else if (c.contains('cgst')) {
        cgstIdx ??= i;
      } else if (c.contains('sgst')) {
        sgstIdx ??= i;
      } else if (c.contains('gst') || c.contains('tax%')) {
        gstIdx ??= i;
      } else if (c.contains('rate') || c.contains('ptr') || c.contains('pts')) {
        rateIdx ??= i;
      } else if (c.contains('taxable')) {
        taxableIdx ??= i;
      } else if (c.contains('amount') || c.contains('total') || c.contains('value')) {
        totalIdx = i;
      }
    }

    return _ColumnLayout(
      totalColumns: cells.length,
      hsnIdx: hsnIdx,
      qtyIdx: qtyIdx,
      freeIdx: freeIdx,
      mrpIdx: mrpIdx,
      rateIdx: rateIdx,
      discIdx: discIdx,
      cgstIdx: cgstIdx,
      sgstIdx: sgstIdx,
      gstIdx: gstIdx,
      taxableIdx: taxableIdx,
      totalIdx: totalIdx,
    );
  }

  static _RawOcrRow? _parseProductLine({
    required String line,
    required _ColumnLayout? colLayout,
    required bool hintPerCase,
    required AiCompanyBillFormat formatProfile,
    required Map<String, double> hsnGstMap,
  }) {
    final isPipe = line.contains('|');
    final cells = _splitCells(line);
    if (cells.isEmpty) return null;

    // Require at least 2 numeric/qty tokens or a pricing column so random text lines aren't picked up.
    final rightTailMatch = RegExp(r'\d').allMatches(line).length;
    if (rightTailMatch < 2) return null;

    // 1. Identify product description prefix cells vs numeric column tail
    int firstColIdx = cells.length;
    final descParts = <String>[];
    for (int i = 0; i < cells.length; i++) {
      final tok = cells[i];
      if (i == 0 && RegExp(r'^\d{1,3}[\.\)]?$').hasMatch(tok)) {
        // Leading serial number ("1", "2.") -> skip cleanly
        continue;
      }
      final looksStructuredCol = _boxDashQtyRe.hasMatch(tok) ||
          (descParts.isNotEmpty &&
              (_hsnRe.hasMatch(tok) ||
                  _pctTokenRe.hasMatch(tok) ||
                  _numTokenRe.hasMatch(tok) ||
                  RegExp(
                    r'^\d+(?:\.\d{1,2})?\s*(?:cs|case|box|bx|pcs|pc|nos|ut|doz|free)$',
                    caseSensitive: false,
                  ).hasMatch(tok)));
      if (looksStructuredCol && descParts.isNotEmpty) {
        firstColIdx = i;
        break;
      }
      descParts.add(tok);
    }

    var rawName = descParts.join(' ').trim();
    rawName = rawName.replaceFirst(RegExp(r'^\d{1,3}[\.\)]\s*'), '').trim();
    if (rawName.length < 3 || !RegExp(r'[A-Za-z]{3,}').hasMatch(rawName)) {
      return null;
    }

    // Reject bottom HSN tax-summary lines masquerading with keywords like "Total Tax"
    if (RegExp(r'^(?:hsn|sac|cgst|sgst|igst|tax)\b', caseSensitive: false)
        .hasMatch(rawName)) {
      return null;
    }

    final tailCells =
        firstColIdx < cells.length ? cells.sublist(firstColIdx) : <String>[];
    if (tailCells.isEmpty) return null;

    int packHint = 0;
    final packM = _packHintRe.firstMatch(rawName);
    if (packM != null) {
      final pVal = int.tryParse(packM.group(1)!) ?? 0;
      if (pVal >= 4 && pVal <= 1000) packHint = pVal;
    }

    String hsn = '';
    int cases = 0;
    int loose = 0;
    int free = 0;
    String billedUnit = '';
    double mrp = 0.0;
    double cgst = 0.0;
    double sgst = 0.0;
    double gst = 0.0;
    double discPct = 0.0;

    final List<double> untaggedNums = [];
    final List<double> untaggedPcts = [];

    // Use mapped header column indices when exact pipe table columns align!
    final canUseHeaderCols = isPipe &&
        colLayout != null &&
        (cells.length - colLayout.totalColumns).abs() <= 1;
    final colOffset = canUseHeaderCols ? (cells.length - colLayout.totalColumns) : 0;

    int? mappedIdx(int? idx) =>
        (canUseHeaderCols && idx != null) ? (idx + colOffset) : null;

    for (int relIdx = 0; relIdx < tailCells.length; relIdx++) {
      final absIdx = firstColIdx + relIdx;
      final tok = tailCells[relIdx].trim();
      if (tok.isEmpty) continue;
      final lowTok = tok.toLowerCase();

      // Explicit MRP tag
      final mrpTagM = RegExp(
        r'mrp[\s.:₹]*(\d+(?:\.\d{1,2})?)',
        caseSensitive: false,
      ).firstMatch(tok);
      if (mrpTagM != null) {
        mrp = double.tryParse(mrpTagM.group(1)!) ?? mrp;
        continue;
      }

      // Check mapped header columns first when reliable
      if (canUseHeaderCols) {
        if (absIdx == mappedIdx(colLayout.hsnIdx) && _hsnRe.hasMatch(tok)) {
          hsn = tok;
          continue;
        }
        if (absIdx == mappedIdx(colLayout.freeIdx)) {
          final fv = _parseMoney(tok)?.round() ?? 0;
          if (fv >= 0) free = fv;
          continue;
        }
        if (absIdx == mappedIdx(colLayout.mrpIdx)) {
          final mv = _parseMoney(tok) ?? 0.0;
          if (mv > 0) mrp = mv;
          continue;
        }
        if (absIdx == mappedIdx(colLayout.discIdx)) {
          final dv = _parsePctOrNum(tok) ?? 0.0;
          if (dv >= 0 && dv < 100) discPct = dv;
          continue;
        }
        if (absIdx == mappedIdx(colLayout.cgstIdx)) {
          cgst = _parsePctOrNum(tok) ?? cgst;
          continue;
        }
        if (absIdx == mappedIdx(colLayout.sgstIdx)) {
          sgst = _parsePctOrNum(tok) ?? sgst;
          continue;
        }
        if (absIdx == mappedIdx(colLayout.gstIdx)) {
          gst = _parsePctOrNum(tok) ?? gst;
          continue;
        }
      }

      // Hyphenated Box Qty ("3-18 Box", "0-104", "1-0")
      final dashM = _boxDashQtyRe.firstMatch(tok) ?? _boxDashInlineRe.firstMatch(tok);
      if (dashM != null) {
        cases = int.tryParse(dashM.group(1)!) ?? 0;
        loose = int.tryParse(dashM.group(2)!) ?? 0;
        billedUnit = 'cs';
        continue;
      }

      // Free qty pattern ("+2 Free", "2 Free")
      final freeM = _freeInlineRe.firstMatch(tok);
      if (freeM != null && (lowTok.contains('free') || lowTok.contains('fr') || lowTok.startsWith('+'))) {
        final fv = int.tryParse(freeM.group(1) ?? freeM.group(2) ?? '0') ?? 0;
        if (fv > 0) free += fv;
        continue;
      }

      // Unit qty ("5 CS", "24 Pcs", "2 Doz")
      final unitM = _qtyUnitInlineRe.firstMatch(tok);
      if (unitM != null) {
        final qVal = double.tryParse(unitM.group(1)!)?.round() ?? 0;
        final uStr = unitM.group(2)!.toLowerCase();
        if (uStr == 'cs' ||
            uStr == 'case' ||
            uStr == 'cases' ||
            uStr == 'box' ||
            uStr == 'bx' ||
            uStr == 'ctn' ||
            uStr == 'tray') {
          cases = qVal;
          billedUnit = 'cs';
        } else if (uStr == 'doz' || uStr == 'dozen') {
          loose = qVal;
          billedUnit = 'doz';
        } else {
          loose = qVal;
          billedUnit = 'pc';
        }
        continue;
      }

      // HSN 4/6/8 digits (only before pricing numbers or confirmed by HSN summary)
      if (hsn.isEmpty &&
          _hsnRe.hasMatch(tok) &&
          untaggedNums.isEmpty &&
          ((int.tryParse(tok) ?? 0) >= 1000)) {
        hsn = tok;
        continue;
      }

      // Explicit percentage ("18%", "9%", "18.20%")
      final pctM = _pctTokenRe.firstMatch(tok);
      if (pctM != null) {
        final p = double.tryParse(pctM.group(1)!) ?? 0.0;
        untaggedPcts.add(p);
        continue;
      }

      // Numeric value
      final val = _parseMoney(tok);
      if (val != null) {
        untaggedNums.add(val);
      }
    }

    // Separate GST% vs Disc% from untaggedPcts
    if (gst <= 0 && cgst <= 0 && sgst <= 0 && untaggedPcts.isNotEmpty) {
      final slab = _normalizeGstSlabs(untaggedPcts);
      if (slab > 0) {
        gst = slab;
        // Any remaining distinct non-GST% in untaggedPcts is Discount%!
        for (final p in untaggedPcts) {
          final isSlabPart = p == slab ||
              ((slab == 5 || slab == 12 || slab == 18 || slab == 28) &&
                  (p * 2 - slab).abs() < 0.05);
          if (!isSlabPart && discPct <= 0 && p > 0 && p < 80) {
            discPct = p;
          }
        }
      } else if (discPct <= 0 && untaggedPcts.length == 1) {
        discPct = untaggedPcts.first;
      }
    } else if (untaggedPcts.isNotEmpty && discPct <= 0) {
      for (final p in untaggedPcts) {
        if (p != gst && p != cgst && p != sgst && p > 0 && p < 80) {
          discPct = p;
          break;
        }
      }
    }

    if (gst <= 0 && (cgst > 0 || sgst > 0)) {
      gst = cgst + sgst;
    }

    // Read mapped rate / taxable / total if reliable, else infer from untaggedNums
    double rate = 0.0;
    double taxable = 0.0;
    double lineTotal = 0.0;

    if (canUseHeaderCols) {
      if (mappedIdx(colLayout.rateIdx) != null &&
          mappedIdx(colLayout.rateIdx)! < cells.length) {
        rate = _parseMoney(cells[mappedIdx(colLayout.rateIdx)!]) ?? 0.0;
      }
      if (mappedIdx(colLayout.taxableIdx) != null &&
          mappedIdx(colLayout.taxableIdx)! < cells.length) {
        taxable = _parseMoney(cells[mappedIdx(colLayout.taxableIdx)!]) ?? 0.0;
      }
      if (mappedIdx(colLayout.totalIdx) != null &&
          mappedIdx(colLayout.totalIdx)! < cells.length) {
        lineTotal = _parseMoney(cells[mappedIdx(colLayout.totalIdx)!]) ?? 0.0;
      }
      if (mappedIdx(colLayout.qtyIdx) != null &&
          cases == 0 &&
          loose == 0 &&
          mappedIdx(colLayout.qtyIdx)! < cells.length) {
        final qTok = cells[mappedIdx(colLayout.qtyIdx)!];
        final qv = _parseMoney(qTok)?.round() ?? 0;
        if (qv > 0) {
          loose = qv;
          if (hintPerCase && qv <= 50) {
            cases = qv;
            loose = 0;
            billedUnit = 'cs';
          }
        }
      }
    }

    // Heuristic positional fallback across untaggedNums (Qty? Rate Taxable Total)
    if (untaggedNums.isNotEmpty) {
      final nums = List<double>.from(untaggedNums);
      if (cases == 0 && loose == 0 && nums.length >= 3) {
        final qCand = nums.first;
        if (qCand > 0 && (qCand - qCand.roundToDouble()).abs() < 0.01) {
          final qi = qCand.round();
          if (hintPerCase && qi <= 50) {
            cases = qi;
            billedUnit = 'cs';
          } else {
            loose = qi;
            billedUnit = 'pc';
          }
          nums.removeAt(0);
        }
      }

      if (lineTotal <= 0 && nums.isNotEmpty) {
        lineTotal = nums.last;
      }
      if (taxable <= 0 && nums.length >= 2) {
        final prev = nums[nums.length - 2];
        // Check if prev is taxable value (<= lineTotal and diff matches ~5..28% GST)
        if (prev > 0 && lineTotal > 0 && prev <= lineTotal) {
          final diffRatio = (lineTotal - prev) / prev;
          if (diffRatio <= 0.31) {
            taxable = prev;
            if (gst <= 0 && diffRatio > 0.02) {
              gst = _closestStandardGstSlab(diffRatio * 100.0);
            }
          }
        }
      }
      if (rate <= 0 && nums.isNotEmpty) {
        // First pricing number in tail (not equal to final lineTotal when >=2 nums)
        if (nums.length >= 2) {
          rate = nums.first;
        } else if (cases > 0 || loose > 0) {
          final qty = math.max(1, cases > 0 ? cases : loose);
          rate = double.parse((nums.first / qty).toStringAsFixed(2));
        }
      }
    }

    if (cases == 0 && loose == 0 && free == 0 && rate <= 0 && taxable <= 0 && lineTotal <= 0) {
      return null;
    }

    if (gst <= 0 && hsn.isNotEmpty && hsnGstMap.containsKey(hsn)) {
      gst = hsnGstMap[hsn]!;
    }

    final qtyPaidFallback = cases > 0 ? cases : math.max(1, loose);
    if (taxable <= 0 && lineTotal > 0 && gst > 0) {
      taxable = double.parse((lineTotal / (1.0 + gst / 100.0)).toStringAsFixed(2));
    } else if (taxable <= 0 && lineTotal > 0) {
      taxable = lineTotal;
    }

    // If Disc% wasn't tagged with '%' yet and rawRate * qty > taxable meaningfully, check middle small decimal
    if (discPct <= 0 && rate > 0 && taxable > 0 && untaggedNums.length >= 3) {
      for (int idx = 1; idx < untaggedNums.length - 1; idx++) {
        final cand = untaggedNums[idx];
        if (cand > 0 && cand <= 60.0) {
          final expectedA = rate * qtyPaidFallback * (1.0 - cand / 100.0);
          final expectedB =
              rate * math.max(1, cases * (packHint > 0 ? packHint : 24) + loose) *
                  (1.0 - cand / 100.0);
          if ((expectedA - taxable).abs() <= taxable * 0.08 ||
              (expectedB - taxable).abs() <= taxable * 0.08) {
            discPct = cand;
            break;
          }
        }
      }
    }

    final basis = (billedUnit == 'doz')
        ? 'per_dozen'
        : ((hintPerCase ||
                (cases > 0 &&
                    taxable > 0 &&
                    (rate * cases - taxable).abs() <= taxable * 0.25))
            ? 'per_case'
            : 'per_unit');

    return _RawOcrRow(
      rawName: rawName,
      hsnCode: hsn,
      cases: cases,
      looseUnits: loose,
      freeUnits: free,
      totalUnits: 0,
      packUnitsHint: packHint,
      billedUnitType: billedUnit,
      rawRate: rate,
      rateBasis: basis,
      discountPercent: discPct,
      taxableAmount: taxable,
      cgstPercent: cgst,
      sgstPercent: sgst,
      gstPercent: gst,
      mrp: mrp,
      lineTotal: lineTotal > 0 ? lineTotal : taxable,
    );
  }

  static double _closestStandardGstSlab(double pct) {
    const slabs = [0.0, 5.0, 12.0, 18.0, 28.0];
    double best = 0.0;
    double bestDist = 999.0;
    for (final s in slabs) {
      final d = (pct - s).abs();
      if (d < bestDist && d <= 2.0) {
        bestDist = d;
        best = s;
      }
    }
    return best;
  }

  static double? _parseMoney(String raw) {
    final m = _numTokenRe.firstMatch(raw.trim());
    if (m == null) return null;
    return double.tryParse(m.group(1)!.replaceAll(',', ''));
  }

  static double? _parsePctOrNum(String raw) {
    final clean = raw.replaceAll('%', '').trim();
    return _parseMoney(clean);
  }
}

class _ColumnLayout {
  final int totalColumns;
  final int? hsnIdx;
  final int? qtyIdx;
  final int? freeIdx;
  final int? mrpIdx;
  final int? rateIdx;
  final int? discIdx;
  final int? cgstIdx;
  final int? sgstIdx;
  final int? gstIdx;
  final int? taxableIdx;
  final int? totalIdx;

  const _ColumnLayout({
    required this.totalColumns,
    this.hsnIdx,
    this.qtyIdx,
    this.freeIdx,
    this.mrpIdx,
    this.rateIdx,
    this.discIdx,
    this.cgstIdx,
    this.sgstIdx,
    this.gstIdx,
    this.taxableIdx,
    this.totalIdx,
  });
}

class _RawOcrRow {
  final String rawName;
  final String hsnCode;
  final int cases;
  final int looseUnits;
  int freeUnits;
  final int totalUnits;
  final int packUnitsHint;
  final String billedUnitType;
  final double rawRate;
  final String rateBasis;
  final double discountPercent;
  final double taxableAmount;
  final double cgstPercent;
  final double sgstPercent;
  final double gstPercent;
  final double mrp;
  final double lineTotal;
  int stackedActualCases = 0;
  int stackedActualLoose = 0;

  _RawOcrRow({
    required this.rawName,
    required this.hsnCode,
    required this.cases,
    required this.looseUnits,
    required this.freeUnits,
    required this.totalUnits,
    required this.packUnitsHint,
    required this.billedUnitType,
    required this.rawRate,
    required this.rateBasis,
    required this.discountPercent,
    required this.taxableAmount,
    required this.cgstPercent,
    required this.sgstPercent,
    required this.gstPercent,
    required this.mrp,
    required this.lineTotal,
  });
}
