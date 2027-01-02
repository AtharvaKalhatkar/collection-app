import 'purchase_supplier_resolver.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:image/image.dart' as img;

import '../data/tally_stock_names_data.dart';
import '../models/erp_billing_models.dart';
import '../models/order_model.dart';
import '../utils/rate_precision.dart';
import '../widgets/tally_voucher_widgets.dart';
import 'bill_ocr_service.dart';
import 'order_catalog_service.dart';
import 'purchase_bill_ocr_parser.dart';
import 'purchase_item_mapping_store.dart';
import 'ocr/ocr_stub_bridge.dart'
    if (dart.library.html) 'ocr/ocr_web_bridge.dart';

enum AiPurchaseMatchStatus { matched, confusing, unmatched }

/// Pre-configured company / distributor invoice format profiles for AI extraction.
///
/// Even when left on [autoDetect], the AI uses this registry as a rulebook to
/// translate diverse vendor bill layouts (case vs pc vs doz billing, PTR vs case rate,
/// scheme/CD discounts, free bonus columns, CGST+SGST half-slabs, MRP-inclusive prices)
/// into our ERP system's normalized `CS / UT + Net Unit Excl-GST Rate + MRP + Sale Rate + GST%`.
enum AiCompanyBillFormat {
  autoDetect(
    label: 'Auto-Detect Company Format (Smart)',
    companyKey: null,
    firmHint: null,
    rules:
        'Automatically detect the supplier/brand format from the bill header, logo, GSTIN, and column layout.',
  ),
  wipro(
    label: 'Wipro / Santoor (Purva)',
    companyKey: 'Wipro',
    firmHint: OrderCatalogService.purva,
    rules:
        'Wipro/Santoor tax invoices often print Cases/C/S & Loose Pcs, Basic Rate/PTR per Case OR per Pc, Sch%/CD discounts, and separate CGST% + SGST% columns (sum them!). Short names like SNTR/SANT = Santoor.',
  ),
  fena(
    label: 'Fena / Nip (Purva)',
    companyKey: 'Fena',
    firmHint: OrderCatalogService.purva,
    rules:
        'Fena/Nip invoices often bill in Cartons/CS/Boxes (e.g. 72/CS or 15/CS) with Rate per Case, Trade/Scheme Disc % or ₹, and Free/Bonus qty column. Short names: FNA/DTG/PWDR = Fena Detergent Powder, NIP DW = Nip Dishwash.',
  ),
  emami(
    label: 'Emami / Zandu / Kesh King (Purva)',
    companyKey: 'Emami',
    firmHint: OrderCatalogService.purva,
    rules:
        'Emami/Zandu invoices use Shipper/Case & Pcs, PTR/Basic Rate, multiple discount columns (Sch%, CD%, Spl%), Free Qty, HSN 3004/3304/3305, and CGST+SGST.',
  ),
  funfoods(
    label: 'Funfoods / Dr. Oetker (Purva)',
    companyKey: 'Funfoods',
    firmHint: OrderCatalogService.purva,
    rules:
        'Funfoods invoices show Tray/Case & Units, Rate/Pc or Rate/Case, Net Taxable value, GST 12%/18%/5%.',
  ),
  dabur(
    label: 'Dabur India / Distributor Box+Disc% (Manas)',
    companyKey: 'Dabur',
    firmHint: OrderCatalogService.manas,
    rules:
        'Dabur distributor bills (e.g. Box+Disc% invoices) often show hyphenated "<Cases>-<Pcs> Box" qty (e.g. 3-18 Box = 3 Cases + 18 Pcs, 0-104 Box = 0 CS + 104 Pcs) and stacked Actual vs Billed qty (1-0 Box above 2-0 Box = 1 paid Box + 1 Free Box = 2 Boxes total). Extract the "Disc.%" column into discount_percent and read EACH row\'s exact GST Rate% (5% vs 18%) from its row column / bottom HSN summary.',
  ),
  gowardhan(
    label: 'Gowardhan / Parag Milk (Manas)',
    companyKey: 'Gowardhan',
    firmHint: OrderCatalogService.manas,
    rules:
        'Gowardhan/Parag invoices bill Ghee/Cheese/Paneer/Butter in Litres/Kg/Jars/Pouches/Crates/Boxes with Rate/Pc or Rate/Crate and GST 0%, 5%, or 12%.',
  ),
  cadbury(
    label: 'Cadbury / Mondelez (Manas)',
    companyKey: 'Cadbury',
    firmHint: OrderCatalogService.manas,
    rules:
        'Cadbury/Mondelez invoices often bill Display Boxes/Outers/Pcs or Dozens with Box Rate/PTR, Free qty, MRP, and 18% GST.',
  ),
  reckitt(
    label: 'Reckitt (Dettol / Harpic / Lizol) (Manas)',
    companyKey: 'Reckitt',
    firmHint: OrderCatalogService.manas,
    rules:
        'Reckitt invoices show Pack/Case & Units, Net PTS/PTR before GST, Scheme %, HSN 3401/3808, and CGST+SGST.',
  ),
  mahaTea(
    label: 'Maha Tea / Local Wholesaler (Manas)',
    companyKey: 'Maha Tea',
    firmHint: OrderCatalogService.manas,
    rules:
        'Wholesale/Local bills may print GST-Inclusive Rates, Dozen/Box rates, or omit line GST% (check bottom tax summary).',
  );

  final String label;
  final String? companyKey;
  final String? firmHint;
  final String rules;

  const AiCompanyBillFormat({
    required this.label,
    required this.companyKey,
    required this.firmHint,
    required this.rules,
  });
}

class AiSkuMatchCandidate {
  final CatalogProduct product;
  final ProductPackVariant? variant;
  final double score;
  final String reason;

  const AiSkuMatchCandidate({
    required this.product,
    this.variant,
    required this.score,
    required this.reason,
  });

  String get displayName => product.tallyDisplayName(variant);

  String get itemKey => OrderItem.cartKeyFor(product.id, variant?.label);

  CatalogProduct get resolvedProduct =>
      variant != null ? product.resolveVariant(variant) : product;
}

class AiExtractedPurchaseItem {
  final String id;
  final String rawName;
  final String hsnCode;
  final int cases;
  final int looseUnits;
  final int freeUnits;
  final int totalUnits;
  final double purchaseRate;
  final double grossUnitRate;
  final Map<String, dynamic> normalizationData;
  final String rateBasis;
  final double discountPercent;
  final double taxableAmount;
  final double mrp;
  final double suggestedSaleRate;
  final double gstPercent;
  final double lineTotal;
  final String conversionNote;
  final AiPurchaseMatchStatus status;
  final AiSkuMatchCandidate? bestMatch;
  final List<AiSkuMatchCandidate> candidates;

  const AiExtractedPurchaseItem({
    required this.id,
    required this.rawName,
    this.hsnCode = '',
    this.cases = 0,
    this.looseUnits = 0,
    this.freeUnits = 0,
    this.totalUnits = 0,
    this.purchaseRate = 0.0,
    this.grossUnitRate = 0.0,
    this.normalizationData = const {},
    this.rateBasis = 'per_unit',
    this.discountPercent = 0.0,
    this.taxableAmount = 0.0,
    this.mrp = 0.0,
    this.suggestedSaleRate = 0.0,
    this.gstPercent = 0.0,
    this.lineTotal = 0.0,
    this.conversionNote = '',
    required this.status,
    this.bestMatch,
    this.candidates = const [],
  });
}

class PurchaseBillAiResult {
  final bool success;
  final bool missingApiKey;
  final String? errorMessage;
  final String? billNumber;
  final DateTime? billDate;
  final String? supplierName;
  final String? supplierGstin;
  final String? firmHint;
  final String detectedFormat;
  final String extractionNotes;
  final double printedGrandTotal;
  final double additionalDiscount;
  final List<AiExtractedPurchaseItem> items;
  final String rawResponseText;

  const PurchaseBillAiResult({
    required this.success,
    this.missingApiKey = false,
    this.errorMessage,
    this.billNumber,
    this.billDate,
    this.supplierName,
    this.supplierGstin,
    this.firmHint,
    this.detectedFormat = '',
    this.extractionNotes = '',
    this.printedGrandTotal = 0.0,
    this.additionalDiscount = 0.0,
    this.items = const [],
    this.rawResponseText = '',
  });

  int get matchedCount =>
      items.where((i) => i.status == AiPurchaseMatchStatus.matched).length;
  int get confusingCount =>
      items.where((i) => i.status == AiPurchaseMatchStatus.confusing).length;
  int get unmatchedCount =>
      items.where((i) => i.status == AiPurchaseMatchStatus.unmatched).length;
}

typedef AiBillInputFile = ({Uint8List bytes, String fileName, String mimeType});

/// Gemini AI Vision / PDF extractor + deterministic catalog matcher for Supplier Purchase Bills.
///
/// Automatically extracts Invoice No, Invoice Date (when present), Supplier Name/GSTIN,
/// and all line items, then auto-links clear catalog matches while isolating confusing
/// or ambiguous SKUs for explicit user review before voucher posting.
class PurchaseBillAiService {
  PurchaseBillAiService._();

  @visibleForTesting
  static Future<PurchaseBillAiResult> Function({
    required Uint8List bytes,
    required String fileName,
    required String mimeType,
    String? preferredFirm,
  })?
  testExtractor;

  @visibleForTesting
  static Future<PurchaseBillAiResult> Function({
    required List<AiBillInputFile> files,
    String? preferredFirm,
  })?
  testMultiExtractor;

  static Future<void> loadSavedItemChoices({bool includeCloud = true}) =>
      PurchaseItemMappingStore.load(includeCloud: includeCloud);

  static Future<void> saveItemChoice({
    required String rawName,
    String? firm,
    required CatalogProduct product,
    ProductPackVariant? variant,
  }) => PurchaseItemMappingStore.save(
    rawName: rawName,
    firm: firm,
    product: product,
    variant: variant,
  );

  static ({CatalogProduct product, ProductPackVariant? variant})?
  lookupSavedItemChoice({required String rawName, String? firm}) =>
      PurchaseItemMappingStore.lookup(rawName: rawName, firm: firm);

  @visibleForTesting
  static Future<void> clearSavedItemChoicesForTest() =>
      PurchaseItemMappingStore.clearForTest();

  static String mimeTypeForExtension(String ext) {
    switch (ext.trim().toLowerCase()) {
      case 'pdf':
        return 'application/pdf';
      case 'png':
        return 'image/png';
      case 'webp':
        return 'image/webp';
      case 'jpg':
      case 'jpeg':
      default:
        return 'image/jpeg';
    }
  }

  static Future<PurchaseBillAiResult> extractAndMatchPurchaseBill({
    required Uint8List bytes,
    required String fileName,
    required String mimeType,
    String? preferredFirm,
    AiCompanyBillFormat formatProfile = AiCompanyBillFormat.autoDetect,
    String customFormatHint = '',
    void Function(double progress, String message)? onProgress,
    http.Client? httpClient,
  }) => extractAndMatchPurchaseBillFiles(
    files: [(bytes: bytes, fileName: fileName, mimeType: mimeType)],
    preferredFirm: preferredFirm,
    formatProfile: formatProfile,
    customFormatHint: customFormatHint,
    onProgress: onProgress,
    httpClient: httpClient,
  );

  static Map<String, dynamic> _generationConfigForModel(
    String model, {
    bool includeThinkingConfig = true,
  }) {
    final config = <String, dynamic>{
      'temperature': 0.1,
      'maxOutputTokens': 16384,
      'responseMimeType': 'application/json',
    };
    if (!includeThinkingConfig) return config;
    if (model.startsWith('gemini-2.5-')) {
      // Turn off dynamic reasoning tokens on 2.5 models so dense tables don't stall 30s+
      config['thinkingConfig'] = const {'thinkingBudget': 0};
    } else if (model == 'gemini-3.8-flash') {
      config['thinkingConfig'] = const {'thinkingLevel': 'low'};
    } else if (model.startsWith('gemini-3')) {
      // Supported on gemini-3.6-flash, gemini-3.5-flash-lite, gemini-3-flash-preview
      config['thinkingConfig'] = const {'thinkingLevel': 'minimal'};
    }
    return config;
  }

  /// Bounds large photos while retaining fine print in dense purchase columns.
  static AiBillInputFile _optimizeFileForVision(AiBillInputFile file) {
    final lowerMime = file.mimeType.toLowerCase();
    if (!lowerMime.startsWith('image/') || file.bytes.length <= 400 * 1024) {
      return file;
    }
    try {
      final decoded = img.decodeImage(file.bytes);
      if (decoded == null) return file;
      var working = img.bakeOrientation(decoded);
      const maxEdge = 2560;
      if (working.width > maxEdge || working.height > maxEdge) {
        working = working.width >= working.height
            ? img.copyResize(working, width: maxEdge)
            : img.copyResize(working, height: maxEdge);
      }
      final compressed = Uint8List.fromList(
        img.encodeJpg(working, quality: 90),
      );
      if (compressed.isNotEmpty && compressed.length < file.bytes.length) {
        return (
          bytes: compressed,
          fileName: file.fileName,
          mimeType: 'image/jpeg',
        );
      }
    } catch (e) {
      debugPrint('Purchase bill image resize skipped (${file.fileName}): $e');
    }
    return file;
  }

  static Future<PurchaseBillAiResult> extractAndMatchPurchaseBillFiles({
    required List<AiBillInputFile> files,
    String? preferredFirm,
    AiCompanyBillFormat formatProfile = AiCompanyBillFormat.autoDetect,
    String customFormatHint = '',
    void Function(double progress, String message)? onProgress,
    http.Client? httpClient,
  }) async {
    if (files.isEmpty) {
      return const PurchaseBillAiResult(
        success: false,
        errorMessage: 'Select at least 1 bill photo or PDF.',
      );
    }
    await loadSavedItemChoices();
    if (testMultiExtractor != null) {
      onProgress?.call(0.5, 'Scanning attached pages with AI...');
      final res = await testMultiExtractor!(
        files: files,
        preferredFirm: preferredFirm ?? formatProfile.firmHint,
      );
      onProgress?.call(1.0, 'Done');
      return res;
    }
    if (testExtractor != null) {
      onProgress?.call(0.5, 'Scanning bill with AI...');
      final res = await testExtractor!(
        bytes: files.first.bytes,
        fileName: files.first.fileName,
        mimeType: files.first.mimeType,
        preferredFirm: preferredFirm ?? formatProfile.firmHint,
      );
      onProgress?.call(1.0, 'Done');
      return res;
    }

    onProgress?.call(0.06, 'Checking Gemini AI Key...');
    String? apiKey = await BillOcrService.getApiKey();
    if (apiKey == null || apiKey.trim().isEmpty) {
      apiKey = await BillOcrService.syncFromCloud();
    }
    final cleanKey = apiKey?.trim() ?? '';
    if (cleanKey.isEmpty) {
      return const PurchaseBillAiResult(
        success: false,
        missingApiKey: true,
        errorMessage:
            'Configure Gemini AI Key first so AI can read Purchase Bill photos & PDFs.',
      );
    }

    onProgress?.call(0.14, 'Optimizing bill photo for fast Vision AI...');
    // Compress oversized phone/WhatsApp images once & pre-encode outside the model loop.
    final preparedFiles = <AiBillInputFile>[];
    for (final f in files) {
      preparedFiles.add(_optimizeFileForVision(f));
    }

    final catalogHint = _buildCompactCatalogPromptContext(
      firm: preferredFirm ?? formatProfile.firmHint,
      companyKey: formatProfile.companyKey,
    );
    final customHintBlock = customFormatHint.trim().isNotEmpty
        ? '\nUSER BILL INSTRUCTION OVERRIDE: ${customFormatHint.trim()}'
        : '';
    final multiPageRule = preparedFiles.length > 1
        ? '\n6. MULTI-PAGE BILL (${preparedFiles.length} files attached in page order): Extract and combine EVERY product row across all attached photos/pages into ONE unified "items" list. Read seller/bill header from Page 1 and final "grand_total" from the last page; skip carried-forward/brought-forward page subtotals.'
        : '';

    final promptText =
        '''You are an expert Indian FMCG & Wholesale Distributor ERP Purchase Bill Parser for "Purva Enterprises" (Wipro, Fena, Emami, Funfoods) and "Manas Sales" (Cadbury, Dabur, Gowardhan, Reckitt, Maha Tea).

Companies send bills in VERY different formats (Case-based vs Piece-based vs Dozen/Kg/Ltr, Rate/Case vs Rate/Pc vs Rate Incl-GST, Free/Scheme columns, Trade/Cash Discount % or ₹, separate CGST+SGST vs bottom GST summary). Your job is to understand THAT specific bill's layout and normalize every row into EXACTLY what our ERP needs:

SELECTED FORMAT PROFILE: ${formatProfile.label}
FORMAT RULES: ${formatProfile.rules}$customHintBlock

OUR ERP REQUIREMENTS (CRITICAL):
1. "purchase_rate" is the printed purchase rate BEFORE row discount. Keep its original per-case/per-piece/per-dozen basis. If it includes GST, KEEP the printed number and set rate_includes_gst=true: the ERP removes GST once. Never substitute catalogue selling price or MRP for a missing purchase rate.
2. Row discount amounts MUST be in rupees BEFORE GST. If only a rupee discount is printed, extract discount_amount; do not put that rupee number into discount_percent. If several discounts apply in sequence, report their effective combined percent, not their sum. Never include invoice-level cash/additional discounts in row discount_amount.
2b. If a Net Rate / Effective Rate column is used as purchase_rate, set rate_includes_discount=true. Never subtract discounts again from this net rate. Read final line_total including GST and taxable_amount when printed; do not manufacture either from catalog prices.
2a. With one discount, report the exact Disc.% column. With multiple trade/scheme/cash row discounts, retain each original column in source_columns and report the equivalent combined percent (e.g. 10% then 2% = 11.8%, not 12%). Extract net row taxable_amount AFTER all row discounts and BEFORE tax. discount_amount must be the combined row discount, never just one component when several columns apply.
2b. FENA/NIP and dense multi-column bills: first map each header to its column. Keep paid Qty, Free/Actual Qty, Packing, MRP, Rate, TD/Sch/CD percentages and rupees, Taxable, CGST/SGST and Total distinct. Read wrapped rows together; never shift values across adjacent columns, duplicate a continued row, or count tax-summary/footer rows as items. Copy each row's original header/value pairs into source_columns. Unreadable or absent fields must be null, not invented. Cross-check rate × paid quantity minus row discounts against taxable, and taxable + GST against line total; flag unexplained differences in extraction_notes. Do not use catalogue values to make totals fit.
3. Read EACH row's exact GST Rate% (e.g. 5% vs 18% — never guess 18% when row says 5%!). Combine CGST% + SGST% into "gst_percent" (e.g. CGST 9% + SGST 9% => gst_percent: 18, never 9!). If row GST% is blank, check the HSN/Tax Summary table at the bottom of the bill.
4. Parse hyphenated "<Cases>-<Pcs>" qty carefully ("3-18 Box" means cases: 3, loose_units: 18, NOT 318; "0-104 Box" means cases: 0, loose_units: 104). When two quantities are stacked per row for Billed vs Actual (e.g. "1-0 Box" billed and "2-0 Box" actual below it), capture the extra units in "free_units" and total actual physical pieces in "total_units". If a FREE / 0.00 rate row appears for a scheme, set rate=0 and mark it cleanly.
5. Map abbreviated company descriptions using our SKU Catalog Reference below and put the matching catalog name in "catalog_match_hint".$multiPageRule

CATALOG REFERENCE (Name | Company | Pack/CS | MRP | HSN | GST%):
$catalogHint

Extract STRICTLY into pure JSON with NO markdown code fences:
{
  "detected_company_format": "short description of the invoice company & layout detected (e.g. Dabur Distributor — PCS + Free + Trade Disc)",
  "additional_discount": numeric separately printed final bill discount deducted AFTER tax, else 0 (never infer it from a total mismatch),
  "extraction_notes": "1-sentence summary of how qty, case/unit rate, discounts & GST were normalized",
  "bill_number": "supplier invoice/bill number or null",
  "bill_date": "YYYY-MM-DD (or null if missing/illegible — NEVER guess today)",
  "supplier_name": "seller / supplier firm name from invoice header",
  "supplier_gstin": "15-char seller GSTIN if printed or empty string",
  "firm_hint": "Purva Enterprises or Manas Sales only if clearly printed as Buyer/Consignee; NEVER infer from products or seller; otherwise null",
  "grand_total": numeric final payable invoice total (e.g. 14280.00),
  "items": [
    {
      "raw_name": "exact item description printed on the bill",
      "source_columns": {"printed column heading": "original cell text, including unit or %"},
      "catalog_match_hint": "closest matching SKU name from Catalog Reference above or empty",
      "brand_hint": "company/brand name (e.g. Wipro, Fena, Dabur, Emami, Gowardhan, Funfoods, Cadbury, Reckitt, Maha Tea)",
      "hsn_code": "HSN code string or empty",
      "cases": integer full Cases/Boxes/Shippers/Crates if billed in cases else 0,
      "loose_units": integer extra loose PCS beyond full cases (set 0 when total_units is evenly divisible by cases!),
      "free_units": integer FREE/Bonus pieces received free on this row (0 if none),
      "billed_unit_type": "cs | pc | doz | box | kg | ltr | tray",
      "pack_units_hint": integer pcs-per-case if printed (e.g. 60 for CL60 or 24 for 1x24) else 0,
      "total_units": integer TOTAL physical units (paid + free pcs),
      "purchase_rate": numeric printed rate before GST (keep raw number if per_case and set rate_basis),
      "rate_basis": "per_unit | per_case | per_dozen",
      "rate_includes_gst": false,
      "rate_includes_discount": true only if purchase_rate is a printed NET rate after row discounts, otherwise false,
      "discount_percent": numeric total trade/scheme discount % on row else 0,
      "discount_amount": numeric discount ₹ on row else 0,
      "taxable_amount": numeric net taxable value BEFORE GST after discounts else 0,
      "cgst_percent": numeric CGST % else 0,
      "sgst_percent": numeric SGST % else 0,
      "igst_percent": numeric IGST % else 0,
      "gst_percent": numeric TOTAL GST % (CGST+SGST or IGST),
      "mrp": numeric single-piece MRP else 0,
      "suggested_sale_rate": numeric landing/selling rate if printed else 0,
      "line_total": numeric final row total payable amount
    }
  ]
}
Include every product line from the bill table (skip column headers, subtotals, or HSN tax-summary-only rows).''';

    final encodedMediaParts = <Map<String, dynamic>>[
      for (final f in preparedFiles)
        {
          'inline_data': {
            'mime_type': f.mimeType,
            'data': base64Encode(f.bytes),
          },
        },
    ];

    final models = const [
      'gemini-2.5-flash',
      'gemini-3.6-flash',
      'gemini-2.5-flash-lite',
      'gemini-3.5-flash-lite',
      'gemini-flash-latest',
    ];

    final client = httpClient ?? http.Client();
    final ownsClient = httpClient == null;
    final perCallTimeout = Duration(
      seconds: preparedFiles.length > 1 ? 35 : 22,
    );
    final totalBudget = Duration(seconds: preparedFiles.length > 1 ? 95 : 65);
    final stopwatch = Stopwatch()..start();
    String? lastError;
    var sawOverload = false;
    var invalidApiKey = false;
    double liveProgress = 0.24;
    String liveStageLabel = 'Reading bill with AI...';
    Timer? progressTicker;

    if (httpClient == null && onProgress != null) {
      onProgress(liveProgress, liveStageLabel);
      progressTicker = Timer.periodic(const Duration(milliseconds: 550), (_) {
        if (liveProgress < 0.88) {
          liveProgress = math.min(0.88, liveProgress + 0.03);
          onProgress(liveProgress, liveStageLabel);
        }
      });
    }

    try {
      for (var mIdx = 0; mIdx < models.length; mIdx++) {
        if (stopwatch.elapsed >= totalBudget) {
          lastError ??= 'AI request timed out after ${totalBudget.inSeconds}s';
          break;
        }
        final model = models[mIdx];
        final maxAttempts = mIdx == 0 ? 2 : 1;
        var allowThinkingCfg = true;

        for (var attempt = 0; attempt < maxAttempts; attempt++) {
          if (stopwatch.elapsed >= totalBudget) break;
          try {
            liveStageLabel = mIdx == 0 && attempt == 0
                ? 'Reading invoice with Vision AI ($model)...'
                : 'Switching to fast AI model ($model)...';
            liveProgress = math
                .max(liveProgress, 0.24 + mIdx * 0.08)
                .clamp(0.24, 0.88);
            onProgress?.call(liveProgress, liveStageLabel);

            final url = Uri.parse(
              'https://generativelanguage.googleapis.com/v1beta/models/$model:generateContent?key=$cleanKey',
            );
            final payload = {
              'contents': [
                {
                  'parts': [
                    {'text': promptText},
                    ...encodedMediaParts,
                  ],
                },
              ],
              'generationConfig': _generationConfigForModel(
                model,
                includeThinkingConfig: allowThinkingCfg,
              ),
            };

            final response = await client
                .post(
                  url,
                  headers: {'Content-Type': 'application/json'},
                  body: jsonEncode(payload),
                )
                .timeout(perCallTimeout);

            if (response.statusCode != 200) {
              lastError = 'Gemini HTTP ${response.statusCode}';
              final bodyLower = response.body.toLowerCase();
              if (response.statusCode == 400 || response.statusCode == 403) {
                if (bodyLower.contains('api key') ||
                    bodyLower.contains('api_key_invalid')) {
                  invalidApiKey = true;
                  break;
                }
                // Self-heal if model rejected thinkingConfig: retry cleanly without thinkingConfig
                if (allowThinkingCfg &&
                    (bodyLower.contains('thinking') ||
                        bodyLower.contains('unknown name'))) {
                  allowThinkingCfg = false;
                  if (attempt + 1 < maxAttempts) continue;
                  // Run one extra config-free try even on backup model
                  final cleanPayload = {
                    'contents': payload['contents'],
                    'generationConfig': _generationConfigForModel(
                      model,
                      includeThinkingConfig: false,
                    ),
                  };
                  final retryResp = await client
                      .post(
                        url,
                        headers: {'Content-Type': 'application/json'},
                        body: jsonEncode(cleanPayload),
                      )
                      .timeout(perCallTimeout);
                  if (retryResp.statusCode == 200) {
                    final rBody =
                        jsonDecode(retryResp.body) as Map<String, dynamic>;
                    final rText = _extractResponseText(rBody);
                    if (rText.isNotEmpty) {
                      onProgress?.call(
                        0.94,
                        'Matching items & verifying GST...',
                      );
                      final parsed = parseAndMatchStructuredJson(
                        rawJsonText: rText,
                        preferredFirm: preferredFirm ?? formatProfile.firmHint,
                        formatProfile: formatProfile,
                      );
                      onProgress?.call(1.0, 'Done');
                      return parsed;
                    }
                  }
                }
              }
              final isTransientOverload =
                  response.statusCode == 503 || response.statusCode == 429;
              if (isTransientOverload) {
                sawOverload = true;
                if (attempt + 1 < maxAttempts) {
                  if (httpClient == null) {
                    await Future<void>.delayed(
                      const Duration(milliseconds: 150),
                    );
                  }
                  continue;
                }
              }
              break;
            }

            final body = jsonDecode(response.body) as Map<String, dynamic>;
            final rawText = _extractResponseText(body);
            if (rawText.trim().isEmpty) {
              lastError = 'AI returned an empty response on $model.';
              break;
            }

            onProgress?.call(
              0.94,
              'Matching catalog SKUs & verifying GST math...',
            );
            final parsed = parseAndMatchStructuredJson(
              rawJsonText: rawText,
              preferredFirm: preferredFirm ?? formatProfile.firmHint,
              formatProfile: formatProfile,
            );
            if (parsed.success) {
              onProgress?.call(1.0, 'Done');
              return parsed;
            }
            lastError =
                parsed.errorMessage ?? 'Could not parse bill lines ($model).';
            break;
          } catch (e) {
            lastError = '$e';
            break;
          }
        }
        if (invalidApiKey) break;
      }

      if (invalidApiKey) {
        return const PurchaseBillAiResult(
          success: false,
          missingApiKey: true,
          errorMessage:
              'Gemini AI Key appears invalid or expired. Tap AI Key to verify or update it.',
        );
      }

      return PurchaseBillAiResult(
        success: false,
        errorMessage: sawOverload
            ? 'Gemini AI servers are temporarily busy ($lastError). Tried backup models — please wait a few seconds and tap Upload / Retry.'
            : (lastError ??
                  'Could not extract purchase items from uploaded file.'),
      );
    } finally {
      progressTicker?.cancel();
      if (ownsClient) client.close();
    }
  }

  static String _extractResponseText(Map<String, dynamic> body) {
    final candidates = body['candidates'] as List<dynamic>?;
    if (candidates == null || candidates.isEmpty) return '';
    final parts = candidates[0]['content']?['parts'] as List<dynamic>?;
    if (parts == null || parts.isEmpty) return '';
    // Prefer non-thought text part cleanly (Gemini 2.5/3 may include a thought block before JSON)
    for (final p in parts) {
      if (p is Map && p['thought'] != true) {
        final t = p['text']?.toString().trim() ?? '';
        if (t.isNotEmpty) return t;
      }
    }
    return parts.first['text']?.toString().trim() ?? '';
  }

  /// Pure local / deterministic OCR scanner for Purchase Bill photos & PDFs.
  /// Never calls Cloud AI — uses PDF.js native text extraction (digital PDFs)
  /// or high-resolution Tesseract row-aligned OCR (photos & scanned PDFs),
  /// then parses tables & cross-checks arithmetic + SKU catalog deterministically.
  static Future<PurchaseBillAiResult> scanPurchaseBillWithOcr({
    required List<AiBillInputFile> files,
    String? preferredFirm,
    AiCompanyBillFormat formatProfile = AiCompanyBillFormat.autoDetect,
    String customFormatHint = '',
    List<PurchasePartyModel> knownSuppliers = const [],
    void Function(double progress, String message)? onProgress,
  }) async {
    if (files.isEmpty) {
      return const PurchaseBillAiResult(
        success: false,
        errorMessage: 'Select at least 1 bill photo or PDF.',
      );
    }
    await loadSavedItemChoices();
    if (testMultiExtractor != null) {
      onProgress?.call(0.5, 'Scanning attached pages...');
      final res = await testMultiExtractor!(
        files: files,
        preferredFirm: preferredFirm ?? formatProfile.firmHint,
      );
      onProgress?.call(1.0, 'Done');
      return res;
    }
    if (testExtractor != null) {
      onProgress?.call(0.5, 'Scanning bill...');
      final res = await testExtractor!(
        bytes: files.first.bytes,
        fileName: files.first.fileName,
        mimeType: files.first.mimeType,
        preferredFirm: preferredFirm ?? formatProfile.firmHint,
      );
      onProgress?.call(1.0, 'Done');
      return res;
    }

    final pageTexts = <String>[];
    for (int i = 0; i < files.length; i++) {
      final f = files[i];
      final baseStart = i / files.length;
      final pagePrefix = files.length > 1
          ? 'Page ${i + 1}/${files.length} • '
          : '';
      onProgress?.call(
        (baseStart * 0.94).clamp(0.02, 0.94),
        '${pagePrefix}Starting OCR on ${f.fileName}...',
      );
      final extracted = await OcrBridge.extractPurchaseBillText(
        bytes: f.bytes,
        mimeType: f.mimeType,
        onProgress: (p, status) {
          final combined = ((i + p) / files.length) * 0.94;
          onProgress?.call(combined.clamp(0.02, 0.94), '$pagePrefix$status');
        },
      );
      if (extracted != null && extracted.fullText.trim().isNotEmpty) {
        pageTexts.add(extracted.fullText.trim());
      }
    }

    if (pageTexts.isEmpty) {
      return const PurchaseBillAiResult(
        success: false,
        errorMessage:
            'Could not read printed text from the selected photo/PDF. Ensure the bill is sharp and upright (or use digital PDF / CSV Import).',
      );
    }

    onProgress?.call(
      0.96,
      'Parsing invoice table rows & matching catalog SKUs...',
    );
    final combinedText = pageTexts.join('\n=== PAGE BREAK ===\n');
    final parsed = PurchaseBillOcrParser.parse(
      rawOcrText: combinedText,
      preferredFirm: preferredFirm,
      formatProfile: formatProfile,
      customFormatHint: customFormatHint,
      knownSuppliers: knownSuppliers,
    );
    onProgress?.call(1.0, 'Completed');
    return parsed;
  }

  /// Normalizes one extracted purchase row (from OCR or structured JSON) against
  /// the SKU catalog into ERP CS/UT, Net Excl-GST rate, Disc%, and GST%.
  /// Re-read case/rate conversion with the selected SKU, retaining bill prices.
  static AiExtractedPurchaseItem remapItem(
    AiExtractedPurchaseItem item,
    CatalogProduct product,
    ProductPackVariant? variant,
  ) {
    final d = item.normalizationData;
    if (d.isEmpty) return item;
    final effective = product.resolveVariant(variant);
    return buildNormalizedItem(
      index: 0,
      rawName: item.rawName,
      hsnCode: item.hsnCode,
      cases: _toDouble(d['cases']).round(),
      looseUnits: _toDouble(d['looseUnits']).round(),
      freeUnits: _toDouble(d['freeUnits']).round(),
      totalUnits: _toDouble(d['totalUnits']).round(),
      packUnitsHint: _toDouble(d['packUnitsHint']).round(),
      billedUnitType: d['billedUnitType'] as String? ?? '',
      rawRate: _toDouble(d['rawRate']),
      rateBasis: d['rateBasis'] as String? ?? 'per_unit',
      rateIncludesGst: d['rateIncludesGst'] == true,
      rateIncludesDiscount: d['rateIncludesDiscount'] == true,
      discountPercent: _toDouble(d['discountPercent']),
      discountAmount: _toDouble(d['discountAmount']),
      taxableAmount: _toDouble(d['taxableAmount']),
      gstPercent: _toDouble(d['gstPercent']),
      cgstPercent: _toDouble(d['cgstPercent']),
      sgstPercent: _toDouble(d['sgstPercent']),
      igstPercent: _toDouble(d['igstPercent']),
      gstSpecified: d['gstSpecified'] == true,
      mrp: item.mrp,
      suggestedSaleRate: item.suggestedSaleRate,
      lineTotal: item.lineTotal,
      preferredFirm: product.firm,
      unitsPerCaseOverride: effective.unitsPerCase,
      sourceColumns: Map<String, dynamic>.from(
        d['sourceColumns'] as Map? ?? const {},
      ),
    );
  }

  static AiExtractedPurchaseItem buildNormalizedItem({
    required int index,
    required String rawName,
    String catalogHint = '',
    String brandHint = '',
    String hsnCode = '',
    int cases = 0,
    int looseUnits = 0,
    int freeUnits = 0,
    int totalUnits = 0,
    int packUnitsHint = 0,
    String billedUnitType = '',
    double rawRate = 0.0,
    String rateBasis = 'per_unit',
    bool rateIncludesGst = false,
    bool rateIncludesDiscount = false,
    double discountPercent = 0.0,
    double discountAmount = 0.0,
    double taxableAmount = 0.0,
    double cgstPercent = 0.0,
    double sgstPercent = 0.0,
    double igstPercent = 0.0,
    double gstPercent = 0.0,
    bool gstSpecified = false,
    double mrp = 0.0,
    double suggestedSaleRate = 0.0,
    double lineTotal = 0.0,
    String? preferredFirm,
    int? unitsPerCaseOverride,
    Map<String, dynamic> sourceColumns = const {},
  }) {
    final originalInputs = <String, dynamic>{
      'sourceColumns': sourceColumns,
      'cases': cases,
      'looseUnits': looseUnits,
      'freeUnits': freeUnits,
      'totalUnits': totalUnits,
      'packUnitsHint': packUnitsHint,
      'billedUnitType': billedUnitType,
      'rawRate': rawRate,
      'rateBasis': rateBasis,
      'rateIncludesGst': rateIncludesGst,
      'rateIncludesDiscount': rateIncludesDiscount,
      'discountPercent': discountPercent,
      'discountAmount': discountAmount,
      'taxableAmount': taxableAmount,
      'gstSpecified': gstSpecified,
      'gstPercent': gstPercent,
      'cgstPercent': cgstPercent,
      'sgstPercent': sgstPercent,
      'igstPercent': igstPercent,
    };
    final rateBasisRaw = rateBasis.trim().toLowerCase();
    final bool rateIsPerCase =
        rateBasisRaw == 'per_case' ||
        rateBasisRaw == 'case' ||
        rateBasisRaw == 'box' ||
        rateBasisRaw == 'cs';
    final bool rateIsPerDozen =
        rateBasisRaw == 'per_dozen' || rateBasisRaw == 'doz';

    final matchRes = matchLineToCatalog(
      rawName: rawName,
      catalogHint: catalogHint,
      brandHint: brandHint,
      hsnCode: hsnCode,
      mrp: mrp,
      preferredFirm: preferredFirm,
    );

    final matchedUpc = matchRes.bestMatch?.resolvedProduct.unitsPerCase ?? 0;
    // Paid physical quantity identifies the supplier's carton size even when
    // the newly selected catalogue SKU uses a different carton size.
    final packedPaidUnits = totalUnits - freeUnits - looseUnits;
    final inferredBillUpc =
        cases > 0 && packedPaidUnits > 0 && packedPaidUnits % cases == 0
        ? packedPaidUnits ~/ cases
        : 0;
    final refUpc = packUnitsHint > 0
        ? packUnitsHint
        : inferredBillUpc > 0
        ? inferredBillUpc
        : (unitsPerCaseOverride != null && unitsPerCaseOverride > 0)
        ? unitsPerCaseOverride
        : matchedUpc > 0
        ? matchedUpc
        : 24;

    double gst = gstPercent;
    if (gst <= 0) {
      if (cgstPercent > 0 || sgstPercent > 0) {
        gst = cgstPercent + sgstPercent;
      } else if (igstPercent > 0) {
        gst = igstPercent;
      }
    }
    if ((gst == 2.5 || gst == 6.0 || gst == 9.0 || gst == 14.0) &&
        taxableAmount > 0 &&
        lineTotal > taxableAmount) {
      final actualTaxPct =
          ((lineTotal - taxableAmount) / taxableAmount) * 100.0;
      if ((actualTaxPct - (gst * 2.0)).abs() <= 2.0) {
        gst = gst * 2.0;
      }
    }
    if (gst <= 0 &&
        !gstSpecified &&
        matchRes.bestMatch != null &&
        matchRes.bestMatch!.resolvedProduct.gstPercent > 0) {
      gst = matchRes.bestMatch!.resolvedProduct.gstPercent;
    }

    int paidUnits;
    int effCases = cases;
    int effLoose = looseUnits;
    int effTotal = totalUnits;
    final cleanUnitType = billedUnitType.trim().toLowerCase();

    if (effTotal > 0) {
      paidUnits = math.max(0, effTotal - math.max(0, freeUnits));
    } else if (cleanUnitType == 'doz' && (effCases > 0 || effLoose > 0)) {
      final dozQty = effCases > 0 ? effCases : effLoose;
      paidUnits = dozQty * 12;
      effTotal = paidUnits + math.max(0, freeUnits);
      effCases = 0;
      effLoose = 0;
    } else {
      paidUnits = (effCases * refUpc) + effLoose;
      if (paidUnits <= 0 && freeUnits <= 0 && effCases == 0 && effLoose == 0) {
        effLoose = 1;
        paidUnits = 1;
      }
      effTotal = paidUnits + math.max(0, freeUnits);
    }

    final int paidCasesBeforeFree = effCases;
    final bool csLooseMismatch =
        effTotal > 0 && ((effCases * refUpc) + effLoose) != effTotal;
    if (csLooseMismatch ||
        freeUnits > 0 ||
        cleanUnitType == 'doz' ||
        (effCases == 0 &&
            effTotal >= refUpc &&
            refUpc > 1 &&
            matchRes.bestMatch != null)) {
      effCases = refUpc > 1 ? (effTotal ~/ refUpc) : 0;
      effLoose = refUpc > 1 ? (effTotal % refUpc) : effTotal;
    } else if (effCases == 0 && effLoose == 0) {
      effLoose = effTotal;
    }

    String detectedRateBasis = rateIsPerCase
        ? 'per_case'
        : (rateIsPerDozen ? 'per_dozen' : 'per_unit');
    var baseRate = rawRate;
    final rateWarnings = <String>[];
    final mrpVal = mrp > 0
        ? mrp
        : (matchRes.bestMatch?.resolvedProduct.mrp ?? 0.0);
    if (rateIsPerCase) {
      baseRate /= refUpc;
    } else if (rateIsPerDozen || cleanUnitType == 'doz') {
      baseRate /= 12;
      detectedRateBasis = 'per_dozen';
    } else if (paidCasesBeforeFree > 0 &&
        paidUnits > paidCasesBeforeFree &&
        lineTotal > 0 &&
        (rawRate * paidCasesBeforeFree - lineTotal).abs() <= lineTotal * .25 &&
        (rawRate * paidUnits - lineTotal).abs() > lineTotal * .45) {
      baseRate /= paidUnits / paidCasesBeforeFree;
      detectedRateBasis = 'per_case';
    } else if (mrpVal > 0 &&
        baseRate > mrpVal * 1.5 &&
        refUpc > 1 &&
        (baseRate / refUpc) <= mrpVal * 1.25 &&
        (lineTotal <= 0 ||
            (rawRate * (paidUnits / refUpc) - lineTotal).abs() <=
                lineTotal * 0.30)) {
      baseRate /= refUpc;
      detectedRateBasis = 'per_case';
      rateWarnings.add(
        'Parsed rate ₹${rawRate.toStringAsFixed(2)} exceeded MRP ₹${mrpVal.toStringAsFixed(2)}; divided by $refUpc pcs/case.',
      );
    } else if (mrpVal > 0 && baseRate > mrpVal * 1.25) {
      rateWarnings.add(
        'Rate ₹${baseRate.toStringAsFixed(2)} exceeds MRP ₹${mrpVal.toStringAsFixed(2)} — verify Case vs Piece rate.',
      );
    }
    final taxFactor = 1 + gst / 100;
    if (rateIncludesGst) baseRate /= taxFactor;
    var gross = math.max(0.0, baseRate * paidUnits);
    var disc = discountPercent.clamp(0.0, 100.0).toDouble();
    var net = 0.0;
    final printedNet = taxableAmount > 0
        ? taxableAmount
        : (lineTotal > 0 ? lineTotal / taxFactor : 0.0);
    if (printedNet > 0 || rateIncludesDiscount) {
      // Printed taxable value is already AFTER row discount. Never deduct twice.
      net = printedNet > 0 ? printedNet : gross;
      if (discountAmount > 0) {
        gross = net + discountAmount;
        disc = discountAmount / gross * 100;
      } else if (disc > 0 && disc < 100) {
        gross = net / (1 - disc / 100);
      } else if (gross > net && disc < 100) {
        disc = (gross - net) / gross * 100;
      } else {
        gross = net;
        disc = 0;
      }
    } else {
      // The extraction contract expresses row discount amounts before GST.
      final amountOff = discountAmount;
      if (amountOff > 0 && gross > 0) {
        disc = (amountOff / gross * 100).clamp(0.0, 100.0);
      }
      net = gross * (1 - disc / 100);
    }
    discountPercent = disc;
    final grossUnitRate = effTotal > 0 ? gross / effTotal : 0.0;
    final unitRate = effTotal > 0 ? net / effTotal : 0.0;

    final billParts = <String>[];
    if (effCases > 0 || cleanUnitType == 'cs') {
      billParts.add('${effCases}CS${effLoose > 0 ? "+$effLoose" : ""}');
    } else if (cleanUnitType == 'doz') {
      billParts.add('${(paidUnits / 12).toStringAsFixed(0)} Doz');
    } else {
      billParts.add('$paidUnits UT');
    }
    if (freeUnits > 0) billParts.add('+$freeUnits Free');
    if (rawRate > 0) {
      final basisTag = detectedRateBasis == 'per_case'
          ? '/CS'
          : (detectedRateBasis == 'per_dozen' ? '/Doz' : '/UT');
      billParts.add('@ ₹${RatePrecision.format(rawRate)}$basisTag');
    }
    if (discountPercent > 0) {
      billParts.add(
        '-${discountPercent.toStringAsFixed(discountPercent == discountPercent.roundToDouble() ? 0 : 2)}%',
      );
    }
    if (rateIncludesGst) billParts.add('Incl.GST');
    final conversionNote =
        'Bill: ${billParts.join(' ')} → ERP: $effCases CS + $effLoose UT @ ₹${RatePrecision.format(grossUnitRate)}/UT before discount; net cost ₹${RatePrecision.format(unitRate)}/UT (GST ${gst.toInt()}%)';

    return AiExtractedPurchaseItem(
      id: 'ocr_item_${index}_${rawName.hashCode.abs()}',
      rawName: rawName,
      hsnCode: hsnCode,
      cases: effCases,
      looseUnits: effLoose,
      freeUnits: freeUnits,
      totalUnits: effTotal,
      purchaseRate: unitRate,
      grossUnitRate: grossUnitRate,
      normalizationData: Map.unmodifiable(originalInputs),
      rateBasis: detectedRateBasis,
      discountPercent: discountPercent,
      taxableAmount: taxableAmount > 0
          ? taxableAmount
          : double.parse((unitRate * effTotal).toStringAsFixed(2)),
      mrp: mrp,
      suggestedSaleRate: suggestedSaleRate,
      gstPercent: gst,
      lineTotal: lineTotal,
      conversionNote: conversionNote,
      status: matchRes.status,
      bestMatch: matchRes.bestMatch,
      candidates: matchRes.candidates,
    );
  }

  /// Decodes model JSON tolerating prose wrappers, top-level arrays, trailing commas,
  /// or truncated long multi-page outputs so extracted rows are never lost.
  static Map<String, dynamic> _decodeStructuredJsonSafely(String rawJsonText) {
    var clean = rawJsonText.trim();
    if (clean.startsWith('```json')) clean = clean.substring(7);
    if (clean.startsWith('```')) clean = clean.substring(3);
    if (clean.endsWith('```')) clean = clean.substring(0, clean.length - 3);
    clean = clean.trim();

    dynamic tryDecode(String src) {
      try {
        return jsonDecode(src);
      } catch (_) {
        // Strip trailing commas before } or ]
        final noTrailing = src.replaceAllMapped(
          RegExp(r',\s*([\]}])'),
          (m) => m.group(1)!,
        );
        return jsonDecode(noTrailing);
      }
    }

    dynamic decodedAny;
    try {
      decodedAny = tryDecode(clean);
    } catch (_) {
      final firstBrace = clean.indexOf('{');
      final lastBrace = clean.lastIndexOf('}');
      if (firstBrace != -1 && lastBrace > firstBrace) {
        try {
          decodedAny = tryDecode(clean.substring(firstBrace, lastBrace + 1));
        } catch (_) {}
      }
      // Recover partial items array if output was truncated mid-stream
      if (decodedAny == null && firstBrace != -1) {
        final slice = clean.substring(firstBrace);
        final itemsKey = slice.indexOf('"items"');
        if (itemsKey != -1) {
          final arrStart = slice.indexOf('[', itemsKey);
          final lastObjEnd = slice.lastIndexOf('}');
          if (arrStart != -1 && lastObjEnd > arrStart) {
            final repaired = '${slice.substring(0, lastObjEnd + 1)}]}';
            try {
              decodedAny = tryDecode(repaired);
            } catch (_) {}
          }
        }
      }
      // Fallback recover list of objects if array was top-level
      if (decodedAny == null) {
        final firstArr = clean.indexOf('[');
        final lastObj = clean.lastIndexOf('}');
        if (firstArr != -1 && lastObj > firstArr) {
          try {
            decodedAny = tryDecode(
              '${clean.substring(firstArr, lastObj + 1)}]',
            );
          } catch (_) {}
        }
      }
    }

    if (decodedAny is Map<String, dynamic>) return decodedAny;
    if (decodedAny is Map) return Map<String, dynamic>.from(decodedAny);
    if (decodedAny is List) return {'items': decodedAny};
    return <String, dynamic>{};
  }

  /// Parses extracted invoice JSON and classifies every line item against the catalog into:
  /// - [AiPurchaseMatchStatus.matched] (clear single catalog match)
  /// - [AiPurchaseMatchStatus.confusing] (ambiguous/close matches — left for user review)
  /// - [AiPurchaseMatchStatus.unmatched] (no close catalog SKU — left for user map or create)
  static PurchaseBillAiResult parseAndMatchStructuredJson({
    required String rawJsonText,
    String? preferredFirm,
    AiCompanyBillFormat formatProfile = AiCompanyBillFormat.autoDetect,
  }) {
    final clean = rawJsonText.trim();
    final decoded = _decodeStructuredJsonSafely(clean);
    final billNo = decoded['bill_number']?.toString().trim();
    final dateRaw = decoded['bill_date']?.toString().trim() ?? '';
    final parsedDate = dateRaw.isEmpty
        ? null
        : (DateTime.tryParse(dateRaw) ?? TallyDateParser.parse(dateRaw));
    final supplierName = decoded['supplier_name']?.toString().trim();
    final supplierGstin = decoded['supplier_gstin']
        ?.toString()
        .trim()
        .toUpperCase();
    final firmHintRaw = decoded['firm_hint']?.toString().trim() ?? '';
    final detectedFormat =
        decoded['detected_company_format']?.toString().trim() ?? '';
    final extractionNotes =
        decoded['extraction_notes']?.toString().trim() ?? '';
    final firmHint = firmHintRaw.toLowerCase().contains('manas')
        ? OrderCatalogService.manas
        : (firmHintRaw.toLowerCase().contains('purva')
              ? OrderCatalogService.purva
              : null);
    final grandTotal = _toDouble(decoded['grand_total']);

    final rawItems = (decoded['items'] as List<dynamic>?) ?? const [];
    final matchedItems = <AiExtractedPurchaseItem>[];

    for (int i = 0; i < rawItems.length; i++) {
      final map = rawItems[i];
      if (map is! Map) continue;
      final itemMap = Map<String, dynamic>.from(map);
      final rawName = itemMap['raw_name']?.toString().trim() ?? '';
      if (rawName.isEmpty) continue;
      final catalogMatchHint =
          itemMap['catalog_match_hint']?.toString().trim() ?? '';
      final brandHint =
          (itemMap['brand_hint']?.toString().trim().isNotEmpty == true)
          ? itemMap['brand_hint']!.toString().trim()
          : (formatProfile.companyKey ?? '');
      final rateBasisRaw =
          (itemMap['rate_basis']?.toString().trim().toLowerCase() ?? '');
      final normalizedBasis = itemMap['rate_is_per_case'] == true
          ? 'per_case'
          : (rateBasisRaw.isEmpty ? 'per_unit' : rateBasisRaw);

      matchedItems.add(
        buildNormalizedItem(
          index: i,
          rawName: rawName,
          sourceColumns: Map<String, dynamic>.from(
            itemMap['source_columns'] as Map? ?? const {},
          ),
          catalogHint: catalogMatchHint,
          brandHint: brandHint,
          hsnCode: itemMap['hsn_code']?.toString().trim() ?? '',
          cases: _toDouble(itemMap['cases']).round(),
          looseUnits: _toDouble(itemMap['loose_units']).round(),
          freeUnits: _toDouble(itemMap['free_units']).round(),
          totalUnits: _toDouble(itemMap['total_units']).round(),
          packUnitsHint: _toDouble(itemMap['pack_units_hint']).round(),
          billedUnitType:
              (itemMap['billed_unit_type']?.toString().trim().toLowerCase() ??
              ''),
          rawRate: _toDouble(itemMap['purchase_rate']),
          rateBasis: normalizedBasis,
          rateIncludesGst: itemMap['rate_includes_gst'] == true,
          rateIncludesDiscount:
              itemMap['rate_includes_discount'] == true ||
              itemMap['rate_includes_discount']?.toString().toLowerCase() ==
                  'true',
          discountPercent: _toDouble(itemMap['discount_percent']),
          discountAmount: _toDouble(itemMap['discount_amount']),
          taxableAmount: _toDouble(itemMap['taxable_amount']),
          cgstPercent: _toDouble(itemMap['cgst_percent']),
          sgstPercent: _toDouble(itemMap['sgst_percent']),
          igstPercent: _toDouble(itemMap['igst_percent']),
          gstPercent: _toDouble(itemMap['gst_percent']),
          gstSpecified:
              itemMap['gst_percent'] != null ||
              itemMap['cgst_percent'] != null ||
              itemMap['igst_percent'] != null,
          mrp: _toDouble(itemMap['mrp']),
          suggestedSaleRate: _toDouble(itemMap['suggested_sale_rate']),
          lineTotal: _toDouble(itemMap['line_total']),
          preferredFirm: firmHint,
        ),
      );
    }

    return PurchaseBillAiResult(
      success: matchedItems.isNotEmpty,
      errorMessage: matchedItems.isEmpty
          ? 'No product rows were detected in the uploaded bill.'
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
      detectedFormat: detectedFormat.isNotEmpty
          ? detectedFormat
          : formatProfile.label,
      extractionNotes: extractionNotes,
      printedGrandTotal: grandTotal,
      additionalDiscount: _toDouble(decoded['additional_discount']),
      items: matchedItems,
      rawResponseText: clean,
    );
  }

  /// Matches one extracted purchase row against all catalog products (+ variants)
  /// and strictly splits clear hits from confusing / ambiguous items.
  static ({
    AiPurchaseMatchStatus status,
    AiSkuMatchCandidate? bestMatch,
    List<AiSkuMatchCandidate> candidates,
  })
  matchLineToCatalog({
    required String rawName,
    String catalogHint = '',
    String brandHint = '',
    String hsnCode = '',
    double mrp = 0.0,
    String? preferredFirm,
  }) {
    final effectiveQuery = catalogHint.isNotEmpty
        ? '$rawName $catalogHint'
        : rawName;
    final normRaw = _normalize(_expandFmcgShorts(rawName));
    final normHint = catalogHint.isNotEmpty
        ? _normalize(_expandFmcgShorts(catalogHint))
        : '';
    final rawTokens = _tokenize(_expandFmcgShorts(effectiveQuery));
    final rawSizeTokens = _extractSizeTokens(rawName);
    // Invoice lines lead with the brand ("Santoor Soap ..."); when the caller
    // supplies no brand hint, the first significant raw token is it.
    final brandLower = brandHint.trim().isNotEmpty
        ? brandHint.trim().toLowerCase()
        : (rawTokens.isEmpty ? '' : rawTokens.first);

    final scored = <AiSkuMatchCandidate>[];
    for (final p in OrderCatalogService.allProducts) {
      final variants = p.hasVariants ? p.variants : <ProductPackVariant?>[null];
      for (final v in variants) {
        final effective = v != null ? p.resolveVariant(v) : p;
        final candidateName = v != null
            ? '${p.name} ${v.label}'
            : '${p.name} ${effective.packing}'.trim();
        final normCand = _normalize(_expandFmcgShorts(candidateName));
        final tallyExact =
            tallyExactStockItemNames['${p.id}|${(v?.label ?? '').trim()}'] ??
            (v == null ? tallyExactStockItemNames['${p.id}|'] : null) ??
            '';
        final normTallyCand = tallyExact.isNotEmpty
            ? _normalize(_expandFmcgShorts(tallyExact))
            : '';

        double score = 0.0;
        final reasons = <String>[];
        final isExactMatch =
            normRaw == normCand ||
            normRaw == _normalize(_expandFmcgShorts(p.name)) ||
            (normTallyCand.isNotEmpty && normRaw == normTallyCand) ||
            (normHint.isNotEmpty &&
                (normHint == normCand ||
                    normHint == _normalize(_expandFmcgShorts(p.name)) ||
                    (normTallyCand.isNotEmpty && normHint == normTallyCand)));

        if (isExactMatch) {
          score = 0.99;
          reasons.add('Exact SKU match');
        } else {
          final candTokens = _tokenize(_expandFmcgShorts(candidateName));
          final brandTokens = _tokenize(_expandFmcgShorts(p.company));
          final candCoreTokens = candTokens.difference(brandTokens);
          final effectiveCandTokens = candCoreTokens.isNotEmpty
              ? candCoreTokens
              : candTokens;
          if (rawTokens.isNotEmpty && effectiveCandTokens.isNotEmpty) {
            final intersection = rawTokens
                .intersection(effectiveCandTokens)
                .length;
            final union = rawTokens.union(effectiveCandTokens).length;
            final recall = intersection / rawTokens.length;
            final candCoverage = intersection / effectiveCandTokens.length;
            final jaccard = union > 0 ? intersection / union : 0.0;
            final blendedRecall = candCoverage >= 0.85
                ? math.max(recall, candCoverage * 0.85)
                : recall;
            score += (blendedRecall * 0.56) + (jaccard * 0.30);
            if (intersection > 0) {
              reasons.add(
                '$intersection/${effectiveCandTokens.length} keywords',
              );
            }
          }
          if (normCand.contains(normRaw) || normRaw.contains(normCand)) {
            score = math.max(score, 0.80);
            reasons.add('Name substring');
          }
          if (normTallyCand.isNotEmpty) {
            final hasTallyMarker = RegExp(
              r'\b(?:cl\s*\d+|rs\.?\s*\d+)\b',
              caseSensitive: false,
            ).hasMatch(rawName);
            if (normRaw.length >= 6 &&
                (normTallyCand.contains(normRaw) ||
                    normRaw.contains(normTallyCand))) {
              score = math.max(score, 0.85);
              reasons.add('SKU match');
            } else {
              final tallyTokens = _tokenize(_expandFmcgShorts(tallyExact));
              if (rawTokens.isNotEmpty && tallyTokens.isNotEmpty) {
                final tInter = rawTokens.intersection(tallyTokens).length;
                final tUnion = rawTokens.union(tallyTokens).length;
                final tRecall = tInter / rawTokens.length;
                final tCov = tInter / tallyTokens.length;
                final tJaccard = tUnion > 0 ? tInter / tUnion : 0.0;
                if ((hasTallyMarker && tInter >= 2) ||
                    (tInter >= 3 && tRecall >= 0.75)) {
                  final tScore =
                      (math.max(tRecall, tCov * 0.85) * 0.56) +
                      (tJaccard * 0.30);
                  if (tScore > score) {
                    score = tScore;
                    reasons.add(
                      '$tInter/${tallyTokens.length} keyword matches',
                    );
                  }
                }
              }
            }
          }

          // Company / brand hint agreement boost. A brand word shared between
          // the invoice line and the catalog name (e.g. "Santoor" in
          // "Santoor Soap Classic") is the same evidence as a company hit.
          if (brandLower.isNotEmpty) {
            final companyAgrees =
                p.company.toLowerCase().contains(brandLower) ||
                brandLower.contains(p.company.toLowerCase());
            final nameAgrees = effectiveCandTokens.any(
              (t) => t.toLowerCase() == brandLower,
            );
            if (companyAgrees || nameAgrees) {
              score += 0.08;
              reasons.add(companyAgrees ? p.company : 'Brand word match');
            }
          }

          // Pack/size agreement or conflict penalty prevents wrong-size auto-picks
          final candSizeTokens = _extractSizeTokens(candidateName);
          if (rawSizeTokens.isNotEmpty && candSizeTokens.isNotEmpty) {
            if (rawSizeTokens.intersection(candSizeTokens).isNotEmpty) {
              score += 0.12;
              reasons.add('Same pack size');
            } else {
              score -= 0.24;
              reasons.add('Pack size differs');
            }
          }

          // MRP agreement / mismatch adjustment
          if (mrp > 0 && effective.mrp > 0) {
            if ((mrp - effective.mrp).abs() <= 1.0) {
              score += 0.08;
              reasons.add('MRP ₹${mrp.toStringAsFixed(0)}');
            } else {
              score -= 0.16;
              reasons.add('MRP differs');
            }
          }

          // HSN agreement boost
          if (hsnCode.trim().isNotEmpty &&
              effective.hsnCode.trim().isNotEmpty &&
              effective.hsnCode.trim().startsWith(
                hsnCode.trim().substring(0, math.min(4, hsnCode.trim().length)),
              )) {
            score += 0.05;
            reasons.add('HSN match');
          }
          score = score.clamp(0.0, 0.93);
        }

        // Light preference toward active firm when scores are otherwise identical
        if (preferredFirm != null && p.firm == preferredFirm && score > 0.3) {
          score = (score + 0.01).clamp(0.0, 1.0);
        }

        score = score.clamp(0.0, 1.0);
        if (score >= 0.30) {
          scored.add(
            AiSkuMatchCandidate(
              product: p,
              variant: v,
              score: score,
              reason: reasons.isEmpty ? 'Partial match' : reasons.join(' • '),
            ),
          );
        }
      }
    }

    scored.sort((a, b) => b.score.compareTo(a.score));
    final seenNames = <String>{};
    final uniqueScored = <AiSkuMatchCandidate>[];
    for (final cand in scored) {
      final key = cand.displayName.trim().toLowerCase();
      if (seenNames.add(key)) {
        uniqueScored.add(cand);
      }
    }

    final savedPick = lookupSavedItemChoice(
      rawName: rawName,
      firm: preferredFirm,
    );
    if (savedPick != null) {
      final savedCand = AiSkuMatchCandidate(
        product: savedPick.product,
        variant: savedPick.variant,
        score: 1.0,
        reason: 'Saved choice',
      );
      final savedKey = savedCand.displayName.trim().toLowerCase();
      final merged = <AiSkuMatchCandidate>[
        savedCand,
        ...uniqueScored.where(
          (c) => c.displayName.trim().toLowerCase() != savedKey,
        ),
      ].take(5).toList();
      return (
        status: AiPurchaseMatchStatus.matched,
        bestMatch: savedCand,
        candidates: merged,
      );
    }

    final topCandidates = uniqueScored.take(5).toList();
    if (topCandidates.isEmpty) {
      return (
        status: AiPurchaseMatchStatus.unmatched,
        bestMatch: null,
        candidates: const [],
      );
    }

    final top1 = topCandidates[0];
    final top2 = topCandidates.length > 1 ? topCandidates[1] : null;
    final clearExactMatch =
        top1.score >= 0.96 && (top2 == null || top2.score < 0.95);
    final clearGap = top2 == null || (top1.score - top2.score) >= 0.12;

    if (clearExactMatch || (top1.score >= 0.76 && clearGap)) {
      return (
        status: AiPurchaseMatchStatus.matched,
        bestMatch: top1,
        candidates: topCandidates,
      );
    }
    if (top1.score >= 0.42) {
      return (
        status: AiPurchaseMatchStatus.confusing,
        bestMatch: clearGap ? top1 : null,
        candidates: topCandidates,
      );
    }
    return (
      status: AiPurchaseMatchStatus.unmatched,
      bestMatch: null,
      candidates: topCandidates,
    );
  }

  /// Auto-select only a unique exact GST/name match in the selected firm.
  static PurchasePartyModel? matchSupplierParty({
    String? supplierName,
    String? supplierGstin,
    required List<PurchasePartyModel> knownSuppliers,
  }) {
    return PurchaseSupplierResolver.resolve(
      name: supplierName ?? '',
      gstin: supplierGstin ?? '',
      parties: knownSuppliers,
    );
  }

  static String _buildCompactCatalogPromptContext({
    String? firm,
    String? companyKey,
  }) {
    final products = OrderCatalogService.allProducts.where((p) {
      if (companyKey != null && companyKey.isNotEmpty) {
        return p.company.toLowerCase() == companyKey.toLowerCase();
      }
      if (firm != null && firm.isNotEmpty) {
        return p.firm.toLowerCase() == firm.toLowerCase();
      }
      return true;
    }).toList();

    final lines = <String>[];
    for (final p in products.take(80)) {
      if (p.hasVariants) {
        for (final v in p.variants.take(3)) {
          final eff = p.resolveVariant(v);
          lines.add(
            '${p.name} (${v.label}) | ${p.company} | ${eff.unitsPerCase}/CS | MRP ${eff.mrp.toStringAsFixed(0)} | GST ${eff.gstPercent.toInt()}%',
          );
        }
      } else {
        lines.add(
          '${p.name} | ${p.company} | ${p.unitsPerCase}/CS | MRP ${p.mrp.toStringAsFixed(0)} | GST ${p.gstPercent.toInt()}%',
        );
      }
      if (lines.length >= 90) break;
    }
    final aliasHints = PurchaseItemMappingStore.promptAliasHints(firm: firm);
    if (aliasHints.isNotEmpty) {
      lines.add('');
      lines.add('SAVED BILL-NAME ALIASES (Vendor Bill Name => System SKU):');
      lines.addAll(aliasHints);
    }
    return lines.join('\n');
  }

  static const Map<String, String> _fmcgAbbreviations = {
    'sntr': 'santoor',
    'sant': 'santoor',
    'fna': 'fena',
    'dbr': 'dabur',
    'emmi': 'emami',
    'gwr': 'gowardhan',
    'gwrdhn': 'gowardhan',
    'prg': 'parag',
    'ff': 'funfoods',
    'cdb': 'cadbury',
    'rckt': 'reckitt',
    'dtl': 'dettol',
    'hrpc': 'harpic',
    'pwdr': 'powder',
    'pwd': 'powder',
    'dtg': 'detergent',
    'det': 'detergent',
    'dw': 'dishwash',
    'chwnprsh': 'chyawanprash',
    'chyw': 'chyawanprash',
    'aml': 'amla',
    'ksr': 'kesar',
    'znd': 'zandu',
    'blm': 'balm',
    'btl': 'bottle',
    'pkt': 'packet',
    'pckt': 'packet',
  };

  static String _expandFmcgShorts(String input) {
    final words = _normalize(input).split(' ');
    return words.map((w) => _fmcgAbbreviations[w] ?? w).join(' ');
  }

  static double _toDouble(dynamic val) {
    if (val is num) return val.toDouble();
    if (val is String) {
      return double.tryParse(val.replaceAll(',', '').trim()) ?? 0.0;
    }
    return 0.0;
  }

  static String _normalize(String s) {
    var out = s
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9.\s]'), ' ')
        .replaceAllMapped(
          RegExp(r'\b(\d+(?:\.\d+)?)\s*(gms|gm|g|ml|kg|ltr|l|pcs|pc)\b'),
          (m) {
            final u = m.group(2)!;
            final normU = (u == 'gms' || u == 'gm')
                ? 'g'
                : (u == 'ltr' ? 'l' : (u == 'pc' ? 'pcs' : u));
            return '${m.group(1)}$normU';
          },
        );
    return out.replaceAll('.', ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  static const Set<String> _stopWords = {
    'rs',
    'mrp',
    'cl',
    'pcs',
    'pc',
    'ut',
    'cs',
    'box',
    'pack',
    'pkt',
    'new',
    'with',
    'free',
    'ean',
    'upc',
    'sku',
    'code',
    'for',
    'and',
  };

  static Set<String> _tokenize(String s) => _normalize(s)
      .split(' ')
      .where(
        (t) =>
            t.length >= 2 &&
            !_stopWords.contains(t) &&
            !RegExp(r'^\d{7,}$').hasMatch(t),
      )
      .toSet();

  static Set<String> _extractSizeTokens(String s) {
    final matches = RegExp(
      r'\b\d+(?:\.\d+)?\s*(?:g|gm|gms|kg|ml|ltr|l|pcs|x\d+)\b',
      caseSensitive: false,
    ).allMatches(s.toLowerCase());
    return matches.map((m) => m.group(0)!.replaceAll(' ', '')).toSet();
  }
}
