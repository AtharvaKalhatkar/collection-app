import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../models/erp_billing_models.dart';
import '../models/order_model.dart';
import '../widgets/tally_voucher_widgets.dart';
import 'bill_ocr_service.dart';
import 'order_catalog_service.dart';

enum AiPurchaseMatchStatus { matched, confusing, unmatched }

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

  String get displayName =>
      variant != null && variant!.label.trim().isNotEmpty
          ? '${product.name} (${variant!.label.trim()})'
          : product.name;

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
  final int totalUnits;
  final double purchaseRate;
  final double mrp;
  final double gstPercent;
  final double lineTotal;
  final AiPurchaseMatchStatus status;
  final AiSkuMatchCandidate? bestMatch;
  final List<AiSkuMatchCandidate> candidates;

  const AiExtractedPurchaseItem({
    required this.id,
    required this.rawName,
    this.hsnCode = '',
    this.cases = 0,
    this.looseUnits = 0,
    this.totalUnits = 0,
    this.purchaseRate = 0.0,
    this.mrp = 0.0,
    this.gstPercent = 0.0,
    this.lineTotal = 0.0,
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
  final double printedGrandTotal;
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
    this.printedGrandTotal = 0.0,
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
  })? testExtractor;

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
    http.Client? httpClient,
  }) async {
    if (testExtractor != null) {
      return testExtractor!(
        bytes: bytes,
        fileName: fileName,
        mimeType: mimeType,
        preferredFirm: preferredFirm,
      );
    }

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

    final cleanB64 = base64Encode(bytes);
    final models = [
      'gemini-2.5-flash',
      'gemini-flash-latest',
      'gemini-3.5-flash-lite',
    ];

    final client = httpClient ?? http.Client();
    final ownsClient = httpClient == null;
    String? lastError;

    try {
      for (final model in models) {
        try {
          final url = Uri.parse(
            'https://generativelanguage.googleapis.com/v1beta/models/$model:generateContent?key=$cleanKey',
          );

          final promptText = '''You are an expert Indian FMCG / Wholesale Purchase Tax Invoice analyzer.
Extract the complete supplier invoice strictly into pure JSON with NO markdown code fences:
{
  "bill_number": "supplier invoice/bill number or null",
  "bill_date": "YYYY-MM-DD (or null if missing/illegible — NEVER guess today)",
  "supplier_name": "seller / supplier firm name from invoice header",
  "supplier_gstin": "15-char seller GSTIN if printed or empty string",
  "firm_hint": "Purva Enterprises or Manas Sales if clear from Buyer/Consignee section, else null",
  "grand_total": numeric total payable amount on invoice (e.g. 14280.00),
  "items": [
    {
      "raw_name": "exact line item name printed on bill including pack/grammage/MRP",
      "hsn_code": "HSN code string or empty",
      "cases": integer full cases/boxes if billed in cases else 0,
      "loose_units": integer loose pieces/units if billed in pcs/nos else 0,
      "total_units": integer total pieces (e.g. 24 if 1 box of 24, or billed qty),
      "purchase_rate": numeric taxable base rate BEFORE GST,
      "rate_is_per_case": true if purchase_rate is per Case/Box, false if per piece/unit,
      "mrp": numeric MRP if printed else 0,
      "gst_percent": numeric GST % (e.g. 5, 12, 18, 28, or 0),
      "line_total": numeric final amount of that row
    }
  ]
}
Include every product line from the invoice table (skip blank headers or tax-summary-only rows).''';

          final payload = {
            'contents': [
              {
                'parts': [
                  {'text': promptText},
                  {
                    'inline_data': {
                      'mime_type': mimeType,
                      'data': cleanB64,
                    },
                  },
                ],
              },
            ],
            'generationConfig': {
              'temperature': 0.1,
              'responseMimeType': 'application/json',
            },
          };

          final response = await client
              .post(
                url,
                headers: {'Content-Type': 'application/json'},
                body: jsonEncode(payload),
              )
              .timeout(const Duration(seconds: 28));

          if (response.statusCode != 200) {
            lastError = 'Gemini HTTP ${response.statusCode}';
            continue;
          }

          final body = jsonDecode(response.body) as Map<String, dynamic>;
          final candidates = body['candidates'] as List<dynamic>?;
          if (candidates == null || candidates.isEmpty) continue;
          final parts = candidates[0]['content']?['parts'] as List<dynamic>?;
          if (parts == null || parts.isEmpty) continue;
          final rawText = parts[0]['text']?.toString() ?? '';
          if (rawText.trim().isEmpty) continue;

          return parseAndMatchStructuredJson(
            rawJsonText: rawText,
            preferredFirm: preferredFirm,
          );
        } catch (e) {
          lastError = '$e';
        }
      }

      return PurchaseBillAiResult(
        success: false,
        errorMessage: lastError ??
            'Could not extract purchase items from uploaded file.',
      );
    } finally {
      if (ownsClient) client.close();
    }
  }

  /// Parses extracted invoice JSON and classifies every line item against the catalog into:
  /// - [AiPurchaseMatchStatus.matched] (clear single catalog match)
  /// - [AiPurchaseMatchStatus.confusing] (ambiguous/close matches — left for user review)
  /// - [AiPurchaseMatchStatus.unmatched] (no close catalog SKU — left for user map or create)
  static PurchaseBillAiResult parseAndMatchStructuredJson({
    required String rawJsonText,
    String? preferredFirm,
  }) {
    var clean = rawJsonText.trim();
    if (clean.startsWith('```json')) clean = clean.substring(7);
    if (clean.startsWith('```')) clean = clean.substring(3);
    if (clean.endsWith('```')) clean = clean.substring(0, clean.length - 3);
    clean = clean.trim();

    final decoded = jsonDecode(clean) as Map<String, dynamic>;
    final billNo = decoded['bill_number']?.toString().trim();
    final dateRaw = decoded['bill_date']?.toString().trim() ?? '';
    final parsedDate = dateRaw.isEmpty
        ? null
        : (DateTime.tryParse(dateRaw) ?? TallyDateParser.parse(dateRaw));
    final supplierName = decoded['supplier_name']?.toString().trim();
    final supplierGstin =
        decoded['supplier_gstin']?.toString().trim().toUpperCase();
    final firmHintRaw = decoded['firm_hint']?.toString().trim() ?? '';
    final firmHint = firmHintRaw.toLowerCase().contains('manas')
        ? OrderCatalogService.manas
        : (firmHintRaw.toLowerCase().contains('purva')
            ? OrderCatalogService.purva
            : preferredFirm);
    final grandTotal = _toDouble(decoded['grand_total']);

    final rawItems = (decoded['items'] as List<dynamic>?) ?? const [];
    final matchedItems = <AiExtractedPurchaseItem>[];

    for (int i = 0; i < rawItems.length; i++) {
      final map = rawItems[i];
      if (map is! Map) continue;
      final itemMap = Map<String, dynamic>.from(map);
      final rawName = itemMap['raw_name']?.toString().trim() ?? '';
      if (rawName.isEmpty) continue;
      final hsn = itemMap['hsn_code']?.toString().trim() ?? '';
      int cases = _toDouble(itemMap['cases']).round();
      int loose = _toDouble(itemMap['loose_units']).round();
      int totalUnits = _toDouble(itemMap['total_units']).round();
      double rate = _toDouble(itemMap['purchase_rate']);
      final rateIsPerCase = itemMap['rate_is_per_case'] == true;
      final mrp = _toDouble(itemMap['mrp']);
      final gst = _toDouble(itemMap['gst_percent']);
      final lineTotal = _toDouble(itemMap['line_total']);

      final matchRes = matchLineToCatalog(
        rawName: rawName,
        hsnCode: hsn,
        mrp: mrp,
        preferredFirm: firmHint,
      );

      final refUpc = matchRes.bestMatch?.resolvedProduct.unitsPerCase ?? 24;
      if (totalUnits <= 0) {
        totalUnits = (cases * refUpc) + loose;
        if (totalUnits <= 0 && cases == 0 && loose == 0) {
          loose = 1;
          totalUnits = 1;
        }
      } else if (cases == 0 && loose == 0) {
        if (matchRes.bestMatch != null && totalUnits >= refUpc && refUpc > 1) {
          cases = totalUnits ~/ refUpc;
          loose = totalUnits % refUpc;
        } else {
          loose = totalUnits;
        }
      }

      if (rateIsPerCase && cases > 0 && totalUnits > cases && rate > 0) {
        final effectivePerCaseUpc = totalUnits / cases;
        rate = double.parse((rate / effectivePerCaseUpc).toStringAsFixed(2));
      } else if (rate > 0 &&
          cases > 0 &&
          totalUnits > cases &&
          lineTotal > 0 &&
          (rate * cases - lineTotal).abs() <= lineTotal * 0.25 &&
          (rate * totalUnits - lineTotal).abs() > lineTotal * 0.45) {
        rate = double.parse((rate / (totalUnits / cases)).toStringAsFixed(2));
      }

      matchedItems.add(
        AiExtractedPurchaseItem(
          id: 'ai_item_${i}_${rawName.hashCode.abs()}',
          rawName: rawName,
          hsnCode: hsn,
          cases: cases,
          looseUnits: loose,
          totalUnits: totalUnits,
          purchaseRate: rate,
          mrp: mrp,
          gstPercent: gst,
          lineTotal: lineTotal,
          status: matchRes.status,
          bestMatch: matchRes.bestMatch,
          candidates: matchRes.candidates,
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
      supplierName:
          (supplierName != null && supplierName.isNotEmpty) ? supplierName : null,
      supplierGstin: (supplierGstin != null && supplierGstin.isNotEmpty)
          ? supplierGstin
          : null,
      firmHint: firmHint,
      printedGrandTotal: grandTotal,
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
  }) matchLineToCatalog({
    required String rawName,
    String hsnCode = '',
    double mrp = 0.0,
    String? preferredFirm,
  }) {
    final normRaw = _normalize(rawName);
    final rawTokens = _tokenize(rawName);
    final rawSizeTokens = _extractSizeTokens(rawName);

    final scored = <AiSkuMatchCandidate>[];
    for (final p in OrderCatalogService.allProducts) {
      final variants =
          p.hasVariants ? p.variants : <ProductPackVariant?>[null];
      for (final v in variants) {
        final effective = v != null ? p.resolveVariant(v) : p;
        final candidateName =
            v != null ? '${p.name} ${v.label}' : p.name;
        final normCand = _normalize(candidateName);

        double score = 0.0;
        final reasons = <String>[];
        final isExactMatch =
            normRaw == normCand || normRaw == _normalize(p.name);

        if (isExactMatch) {
          score = 0.99;
          reasons.add('Exact SKU match');
        } else {
          final candTokens = _tokenize(candidateName);
          if (rawTokens.isNotEmpty && candTokens.isNotEmpty) {
            final intersection = rawTokens.intersection(candTokens).length;
            final union = rawTokens.union(candTokens).length;
            final recall = intersection / rawTokens.length;
            final jaccard = union > 0 ? intersection / union : 0.0;
            score += (recall * 0.56) + (jaccard * 0.30);
            if (intersection > 0) {
              reasons.add('$intersection/${rawTokens.length} keywords');
            }
          }
          if (normCand.contains(normRaw) || normRaw.contains(normCand)) {
            score = math.max(score, 0.80);
            reasons.add('Name substring');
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
                    hsnCode.trim().substring(
                          0,
                          math.min(4, hsnCode.trim().length),
                        ),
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
    final topCandidates = scored.take(5).toList();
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

  /// Fuzzy-matches extracted seller name / GSTIN against saved [PurchasePartyModel] masters.
  static PurchasePartyModel? matchSupplierParty({
    String? supplierName,
    String? supplierGstin,
    required List<PurchasePartyModel> knownSuppliers,
  }) {
    final gst = (supplierGstin ?? '').trim().toUpperCase();
    if (gst.isNotEmpty) {
      for (final p in knownSuppliers) {
        if (p.gstin.trim().toUpperCase() == gst) return p;
      }
    }
    final raw = _normalize(supplierName ?? '');
    if (raw.isEmpty) return null;
    final tokens = _tokenize(raw);
    PurchasePartyModel? best;
    double bestScore = 0.0;
    for (final p in knownSuppliers) {
      final pNorm = _normalize(p.name);
      if (pNorm == raw || pNorm.contains(raw) || raw.contains(pNorm)) {
        return p;
      }
      final pTokens = _tokenize(p.name);
      if (tokens.isNotEmpty && pTokens.isNotEmpty) {
        final inter = tokens.intersection(pTokens).length;
        final sc = inter / math.max(tokens.length, pTokens.length);
        if (sc > bestScore && sc >= 0.5) {
          bestScore = sc;
          best = p;
        }
      }
    }
    return best;
  }

  static double _toDouble(dynamic val) {
    if (val is num) return val.toDouble();
    if (val is String) {
      return double.tryParse(val.replaceAll(',', '').trim()) ?? 0.0;
    }
    return 0.0;
  }

  static String _normalize(String s) => s
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9\s]'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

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
  };

  static Set<String> _tokenize(String s) => _normalize(s)
      .split(' ')
      .where((t) => t.length >= 2 && !_stopWords.contains(t))
      .toSet();

  static Set<String> _extractSizeTokens(String s) {
    final matches = RegExp(
      r'\b\d+(?:\.\d+)?\s*(?:g|gm|gms|kg|ml|ltr|l|pcs|x\d+)\b',
      caseSensitive: false,
    ).allMatches(s.toLowerCase());
    return matches.map((m) => m.group(0)!.replaceAll(' ', '')).toSet();
  }
}
