import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../models/erp_billing_models.dart';
import 'bill_ocr_service.dart';
import 'ocr/ocr_stub_bridge.dart'
    if (dart.library.html) 'ocr/ocr_web_bridge.dart';

class GstOcrResult {
  final bool success;
  final String? gstin;
  final String? panNo;
  final String? state;
  final String? tradeName;
  final String rawText;
  final bool usedCloudAi;
  final String? errorMessage;

  const GstOcrResult({
    required this.success,
    this.gstin,
    this.panNo,
    this.state,
    this.tradeName,
    this.rawText = '',
    this.usedCloudAi = false,
    this.errorMessage,
  });

  bool get hasAnyField =>
      (gstin?.trim().isNotEmpty ?? false) ||
      (panNo?.trim().isNotEmpty ?? false);
}

/// Extracts Indian GSTIN (15-char) and PAN (10-char) from photos of GST
/// certificates, shop boards, visiting cards, or GST invoices.
class GstOcrService {
  GstOcrService._();

  @visibleForTesting
  static Future<GstOcrResult> Function(String base64Image)? testExtractor;

  static Future<GstOcrResult> extract(
    String base64Image, {
    http.Client? httpClient,
  }) async {
    final clean = base64Image.contains(',')
        ? base64Image.split('base64,').last
        : base64Image;
    if (clean.trim().isEmpty) {
      return const GstOcrResult(
        success: false,
        errorMessage: 'GST photo is empty.',
      );
    }

    if (testExtractor != null) {
      return testExtractor!(clean);
    }

    String? apiKey;
    try {
      apiKey = await BillOcrService.getApiKey();
      if (apiKey == null || apiKey.trim().isEmpty) {
        apiKey = await BillOcrService.syncFromCloud();
      }
    } catch (_) {}

    if (apiKey != null && apiKey.trim().isNotEmpty) {
      final cloud = await _extractWithGemini(
        clean,
        apiKey.trim(),
        httpClient: httpClient,
      );
      if (cloud != null && cloud.hasAnyField) {
        return cloud;
      }
    }

    try {
      final ocr = await OcrBridge.extractTextFromBase64(clean);
      if (ocr != null && !ocr.isEmpty) {
        final parsed = parseGstinAndPanFromText(ocr.fullText);
        if (parsed.gstin != null || parsed.panNo != null) {
          return GstOcrResult(
            success: true,
            gstin: parsed.gstin,
            panNo: parsed.panNo,
            state: parsed.state,
            rawText: ocr.fullText,
          );
        }
        return GstOcrResult(
          success: false,
          rawText: ocr.fullText,
          errorMessage:
              'Could not locate a valid 15-character GSTIN in the photo. Please enter GST No manually or try a clearer photo.',
        );
      }
    } catch (e) {
      debugPrint('GST OCR browser fallback failed: $e');
    }

    return const GstOcrResult(
      success: false,
      errorMessage:
          'Could not read the GST number from the photo. Please try a clearer image or enter it manually.',
    );
  }

  static Future<GstOcrResult?> _extractWithGemini(
    String base64Image,
    String apiKey, {
    http.Client? httpClient,
  }) async {
    const models = [
      'gemini-2.5-flash-lite',
      'gemini-3.5-flash-lite',
      'gemini-3.6-flash',
      'gemini-flash-latest',
    ];
    final client = httpClient ?? http.Client();
    final ownsClient = httpClient == null;
    try {
      for (final model in models) {
        try {
          final response = await client
              .post(
                Uri.parse(
                  'https://generativelanguage.googleapis.com/v1beta/models/$model:generateContent?key=$apiKey',
                ),
                headers: {'Content-Type': 'application/json'},
                body: jsonEncode({
                  'contents': [
                    {
                      'parts': [
                        {
                          'text':
                              '''Read this Indian GST registration certificate (Form GST REG-06), shop board, visiting card, or invoice photo and extract the GSTIN & PAN in strict JSON ONLY:
{"gstin": "15-char GSTIN or null", "pan_no": "10-char PAN or null", "trade_name": "shop/business trade name or null"}
Rules:
- Indian GSTIN is strictly 15 alphanumeric characters: 2 digits state code + 10-char PAN (5 letters, 4 digits, 1 letter) + 1 entity char + Z + 1 check char.
- Look for Registration Number, GSTIN, GSTIN/UIN, GST No, GST Number.
- If multiple GSTINs appear on a bill, return the Buyer / Customer / Shop GSTIN.
- Derive 10-char PAN from characters 3..12 of GSTIN if PAN is not shown separately.
- Never guess characters that are unreadable.''',
                        },
                        {
                          'inline_data': {
                            'mime_type': 'image/jpeg',
                            'data': base64Image,
                          },
                        },
                      ],
                    },
                  ],
                  'generationConfig': {
                    'temperature': 0.0,
                    'responseMimeType': 'application/json',
                  },
                }),
              )
              .timeout(const Duration(seconds: 12));
          if (response.statusCode != 200) continue;
          final body = jsonDecode(response.body) as Map<String, dynamic>;
          final candidates = body['candidates'] as List<dynamic>?;
          final text = candidates?.isNotEmpty == true
              ? ((candidates!.first['content']?['parts'] as List<dynamic>?)
                        ?.first['text']
                    as String?)
              : null;
          if (text == null || text.trim().isEmpty) continue;
          var jsonText = text.trim();
          if (jsonText.startsWith('```')) {
            jsonText = jsonText
                .replaceFirst(RegExp(r'^```(?:json)?'), '')
                .replaceFirst(RegExp(r'```$'), '')
                .trim();
          }
          final parsedJson = jsonDecode(jsonText) as Map<String, dynamic>;
          final rawGstin = _cleanJsonField(parsedJson['gstin']) ?? '';
          final rawPan = _cleanJsonField(parsedJson['pan_no']) ?? '';
          final tradeName = _cleanJsonField(parsedJson['trade_name']);

          final normalized = parseGstinAndPanFromText(
            '$rawGstin\n$rawPan',
          );
          final resolvedGstin = normalized.gstin ??
              (rawGstin.replaceAll(RegExp(r'[^A-Za-z0-9]'), '').toUpperCase().length == 15
                  ? rawGstin.replaceAll(RegExp(r'[^A-Za-z0-9]'), '').toUpperCase()
                  : null);
          String? resolvedPan = normalized.panNo;
          if (resolvedPan == null &&
              resolvedGstin != null &&
              resolvedGstin.length >= 12) {
            resolvedPan = resolvedGstin.substring(2, 12);
          } else if (resolvedPan == null &&
              RegExp(r'^[A-Z]{5}[0-9]{4}[A-Z]$').hasMatch(rawPan.toUpperCase())) {
            resolvedPan = rawPan.toUpperCase();
          }
          if (resolvedGstin == null && resolvedPan == null) continue;

          final gstMeta = resolvedGstin != null
              ? TallyGstUtils.parseGstin(resolvedGstin)
              : (valid: false, state: null, pan: null);
          return GstOcrResult(
            success: true,
            gstin: resolvedGstin,
            panNo: resolvedPan ?? gstMeta.pan,
            state: normalized.state ?? gstMeta.state,
            tradeName: tradeName,
            rawText: jsonText,
            usedCloudAi: true,
          );
        } catch (e) {
          debugPrint('GST Gemini attempt failed ($model): $e');
        }
      }
    } finally {
      if (ownsClient) client.close();
    }
    return null;
  }

  static String? _cleanJsonField(dynamic val) {
    final s = val?.toString().trim();
    if (s == null || s.isEmpty || s.toLowerCase() == 'null') return null;
    return s;
  }

  static String? _repairGstinCandidate(String raw15) {
    if (raw15.length != 15) return null;
    final chars = raw15.toUpperCase().split('');

    String toDigit(String c) {
      switch (c) {
        case 'O':
        case 'D':
        case 'Q':
          return '0';
        case 'I':
        case 'L':
        case '|':
          return '1';
        case 'Z':
          return '2';
        case 'S':
          return '5';
        case 'G':
          return '6';
        case 'T':
          return '7';
        case 'B':
          return '8';
        default:
          return c;
      }
    }

    String toLetter(String c) {
      switch (c) {
        case '0':
          return 'O';
        case '1':
          return 'I';
        case '2':
          return 'Z';
        case '5':
          return 'S';
        case '6':
          return 'G';
        case '8':
          return 'B';
        default:
          return c;
      }
    }

    for (final idx in const [0, 1, 7, 8, 9, 10]) {
      chars[idx] = toDigit(chars[idx]);
    }
    for (final idx in const [2, 3, 4, 5, 6, 11]) {
      chars[idx] = toLetter(chars[idx]);
    }
    if (chars[13] == '2') {
      chars[13] = 'Z';
    }
    final candidate = chars.join();
    final parsed = TallyGstUtils.parseGstin(candidate);
    if (parsed.valid && parsed.state != null) {
      return candidate;
    }
    return null;
  }

  @visibleForTesting
  static ({String? gstin, String? panNo, String? state})
  parseGstinAndPanFromText(String rawText) {
    final upper = rawText.toUpperCase();
    // 1. Direct clean GSTIN match (ignoring internal spaces/hyphens inside lines).
    for (final line in upper.split('\n')) {
      final compactLine = line.replaceAll(RegExp(r'[\s\-:_]+'), '');
      final direct = RegExp(
        r'([0-9]{2}[A-Z]{5}[0-9]{4}[A-Z][1-9A-Z]Z[0-9A-Z])',
      ).firstMatch(compactLine);
      if (direct != null) {
        final candidate = direct.group(1)!;
        final parsed = TallyGstUtils.parseGstin(candidate);
        if (parsed.valid && parsed.state != null) {
          return (gstin: candidate, panNo: parsed.pan, state: parsed.state);
        }
      }
    }

    // 2. Position-aware OCR repair over 15-char alphanumeric tokens / sliding windows.
    for (final line in upper.split('\n')) {
      final compactLine = line.replaceAll(RegExp(r'[^A-Z0-9]'), '');
      if (compactLine.length < 15) continue;
      for (int i = 0; i <= compactLine.length - 15; i++) {
        final slice = compactLine.substring(i, i + 15);
        final repaired = _repairGstinCandidate(slice);
        if (repaired != null) {
          final parsed = TallyGstUtils.parseGstin(repaired);
          return (gstin: repaired, panNo: parsed.pan, state: parsed.state);
        }
      }
    }

    // 3. Fallback: standalone 10-char PAN (5 letters + 4 digits + 1 letter).
    final panMatch = RegExp(r'\b([A-Z]{5}[0-9]{4}[A-Z])\b').firstMatch(upper);
    return (gstin: null, panNo: panMatch?.group(1), state: null);
  }
}
