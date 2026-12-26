import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../utils/marathi_search_helper.dart';
import '../utils/image_compress_helper.dart';
import 'bill_ocr_service.dart';
import 'ocr/ocr_stub_bridge.dart'
    if (dart.library.html) 'ocr/ocr_web_bridge.dart';

class StorePhotoOcrResult {
  final bool success;
  final String? storeNameEnglish;
  final String? storeNameMarathi;
  final String rawText;
  final bool usedCloudAi;
  final String? errorMessage;

  const StorePhotoOcrResult({
    required this.success,
    this.storeNameEnglish,
    this.storeNameMarathi,
    this.rawText = '',
    this.usedCloudAi = false,
    this.errorMessage,
  });

  bool get hasAnyName =>
      (storeNameEnglish?.trim().isNotEmpty ?? false) ||
      (storeNameMarathi?.trim().isNotEmpty ?? false);
}

/// Extracts an outlet's store name from a shop signboard / storefront photo
/// using Gemini Vision with browser OCR fallback.
class StorePhotoOcrService {
  StorePhotoOcrService._();

  @visibleForTesting
  static Future<StorePhotoOcrResult> Function(String base64Image)?
  testExtractor;

  static const Set<String> _shopKeywords = {
    'kirana',
    'store',
    'stores',
    'super',
    'market',
    'supermarket',
    'mart',
    'mall',
    'traders',
    'trader',
    'trading',
    'provision',
    'provisions',
    'general',
    'enterprises',
    'enterprise',
    'agency',
    'agencies',
    'medical',
    'medicals',
    'pharmacy',
    'dairy',
    'bakery',
    'bakers',
    'sweets',
    'shopee',
    'shop',
    'bazar',
    'bazaar',
    'hotel',
    'agro',
    'corner',
    'center',
    'centre',
    'collection',
    'variety',
    'hardware',
    'electrical',
    'किराणा',
    'स्टोअर',
    'स्टोअर्स',
    'सुपर',
    'मार्केट',
    'ट्रेडर्स',
    'प्रोव्हिजन',
    'जनरल',
    'एंटरप्रायजेस',
    'मार्ट',
    'मेडिकल',
    'डेअरी',
    'बेकरी',
    'स्वीट्स',
    'शॉपी',
    'बाजार',
    'हॉटेल',
  };

  static const Set<String> _sponsorNoiseWords = {
    'coca',
    'cola',
    'pepsi',
    'sprite',
    'fanta',
    'thums',
    'maaza',
    'amul',
    'parle',
    'britannia',
    'cadbury',
    'dabur',
    'wipro',
    'santoor',
    'surf',
    'rin',
    'colgate',
    'hul',
  };

  static Future<StorePhotoOcrResult> extract(
    String base64Image, {
    http.Client? httpClient,
  }) async {
    final clean = base64Image.contains(',')
        ? base64Image.split('base64,').last
        : base64Image;
    if (clean.trim().isEmpty) {
      return const StorePhotoOcrResult(
        success: false,
        errorMessage: 'Store photo is empty.',
      );
    }

    if (testExtractor != null) {
      return testExtractor!(clean);
    }

    String? apiKey;
    try {
      apiKey = await BillOcrService.getApiKey().timeout(
        const Duration(seconds: 5),
      );
    } catch (_) {}

    if (apiKey != null && apiKey.trim().isNotEmpty) {
      final cloud = await _extractWithGemini(
        clean,
        apiKey.trim(),
        httpClient: httpClient,
      );
      if (cloud != null && cloud.hasAnyName) {
        return cloud;
      }
    }

    try {
      final ocr = await OcrBridge.extractTextFromBase64(clean);
      if (ocr != null && !ocr.isEmpty) {
        final candidate = pickStoreNameFromText(ocr.fullText);
        if (candidate != null && candidate.isNotEmpty) {
          return _buildBilingualResult(
            rawCandidate: candidate,
            rawText: ocr.fullText,
            usedCloudAi: false,
          );
        }
        return StorePhotoOcrResult(
          success: false,
          rawText: ocr.fullText,
          errorMessage:
              'Could not clearly detect a store name from the photo. Please try a clearer front photo of the signboard.',
        );
      }
    } catch (e) {
      debugPrint('Store photo OCR fallback failed: $e');
    }

    return const StorePhotoOcrResult(
      success: false,
      errorMessage:
          'Could not read the store name from the photo. Please try a clearer image or enter the name manually.',
    );
  }

  static Future<StorePhotoOcrResult?> _extractWithGemini(
    String base64Image,
    String apiKey, {
    http.Client? httpClient,
  }) async {
    const models = ['gemini-3.5-flash-lite', 'gemini-flash-lite-latest'];
    final bytes = ImageCompressHelper.safeBase64Decode(base64Image);
    final mimeType = bytes != null && ImageCompressHelper.isPngBytes(bytes)
        ? 'image/png'
        : 'image/jpeg';
    final client = httpClient ?? http.Client();
    final ownsClient = httpClient == null;
    try {
      for (final model in models) {
        try {
          final response = await client
              .post(
                Uri.parse(
                  'https://generativelanguage.googleapis.com/v1beta/models/$model:generateContent',
                ),
                headers: {
                  'Content-Type': 'application/json',
                  'x-goog-api-key': apiKey,
                },
                body: jsonEncode({
                  'contents': [
                    {
                      'parts': [
                        {
                          'text':
                              '''Read this retail shop / storefront / signboard photo and extract the MAIN outlet / store name in strict JSON ONLY:
{"store_name_english": "Title Case English store name or null", "store_name_marathi": "Devanagari Marathi store name or null"}
Rules:
- Extract the main shop / store / business name prominently displayed on the signboard (e.g. "Shree Sai Kirana Stores" / "श्री साई किराणा स्टोअर्स").
- Ignore small product brand ad logos (such as Coca-Cola, Pepsi, Amul, Parle, Dabur, Wipro, Santoor) unless part of the shop's own name.
- Ignore phone numbers, addresses, slogans, and GST numbers.
- If the signboard is in English only, fill "store_name_english" and provide its accurate natural Marathi Devanagari spelling in "store_name_marathi".
- If the signboard is in Marathi only, fill "store_name_marathi" and provide its clean Title Case English spelling in "store_name_english".
- Return null for both if no store name is readable.''',
                        },
                        {
                          'inline_data': {
                            'mime_type': mimeType,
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
          var en = _cleanName(parsedJson['store_name_english']);
          var mr = _cleanName(parsedJson['store_name_marathi']);
          if (en == null && mr == null) continue;

          if (en != null && MarathiSearchHelper.hasDevanagari(en)) {
            mr ??= en;
            en = MarathiSearchHelper.toEnglishDisplay(en);
          }
          if (mr != null && !MarathiSearchHelper.hasDevanagari(mr)) {
            en ??= mr;
            mr = MarathiSearchHelper.toMarathiTransliteration(mr);
          }
          mr ??= MarathiSearchHelper.toMarathiTransliteration(en!);
          en ??= MarathiSearchHelper.toEnglishDisplay(mr);

          return StorePhotoOcrResult(
            success: true,
            storeNameEnglish: _titleCaseIfAllUpperOrLower(en),
            storeNameMarathi: mr,
            rawText: jsonText,
            usedCloudAi: true,
          );
        } catch (error) {
          debugPrint(
            'Store photo extraction unavailable (${error.runtimeType}); using OCR fallback.',
          );
        }
      }
    } finally {
      if (ownsClient) client.close();
    }
    return null;
  }

  static StorePhotoOcrResult _buildBilingualResult({
    required String rawCandidate,
    required String rawText,
    required bool usedCloudAi,
  }) {
    final clean = rawCandidate.trim();
    if (MarathiSearchHelper.hasDevanagari(clean)) {
      return StorePhotoOcrResult(
        success: true,
        storeNameMarathi: clean,
        storeNameEnglish: _titleCaseIfAllUpperOrLower(
          MarathiSearchHelper.toEnglishDisplay(clean),
        ),
        rawText: rawText,
        usedCloudAi: usedCloudAi,
      );
    }
    final english = _titleCaseIfAllUpperOrLower(clean);
    return StorePhotoOcrResult(
      success: true,
      storeNameEnglish: english,
      storeNameMarathi: MarathiSearchHelper.toMarathiTransliteration(english),
      rawText: rawText,
      usedCloudAi: usedCloudAi,
    );
  }

  static String? _cleanName(dynamic val) {
    final s = val
        ?.toString()
        .replaceAll(RegExp(r'^["\x27`]+|["\x27`]+$'), '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (s == null || s.isEmpty || s.toLowerCase() == 'null') return null;
    return s;
  }

  static String _titleCaseIfAllUpperOrLower(String text) {
    final t = text.trim();
    if (t.isEmpty || MarathiSearchHelper.hasDevanagari(t)) return t;
    final hasLower = RegExp(r'[a-z]').hasMatch(t);
    final hasUpper = RegExp(r'[A-Z]').hasMatch(t);
    if (hasLower && hasUpper) return t;
    return t
        .split(RegExp(r'\s+'))
        .map((w) {
          if (w.isEmpty) return w;
          if (w == '&') return w;
          return w[0].toUpperCase() + w.substring(1).toLowerCase();
        })
        .join(' ');
  }

  @visibleForTesting
  static String? pickStoreNameFromText(String rawText) {
    final lines = rawText
        .split('\n')
        .map((l) => l.replaceAll(RegExp(r'\s+'), ' ').trim())
        .where((l) => l.length >= 3)
        .toList();
    if (lines.isEmpty) return null;

    String? bestLine;
    double bestScore = -1;

    for (int i = 0; i < lines.length; i++) {
      final line = lines[i];
      // Skip phone numbers, GSTIN/PAN lines, URLs, or mostly numeric lines.
      if (RegExp(r'\d{6,}').hasMatch(line)) continue;
      if (RegExp(
        r'\b(gstin|gst\s*no|pan\s*no|mob|mobile|ph|tel|email|www|http)\b',
        caseSensitive: false,
      ).hasMatch(line)) {
        continue;
      }
      final letters = RegExp(r'[A-Za-z\u0900-\u097F]').allMatches(line).length;
      if (letters < 3 || letters * 2 < line.length) continue;

      final words = line
          .toLowerCase()
          .split(RegExp(r'[^a-z\u0900-\u097F]+'))
          .where((w) => w.isNotEmpty)
          .toList();
      if (words.isEmpty) continue;

      // Ignore sponsor-only ad lines unless paired with shop keywords.
      final hasShopKeyword = words.any(_shopKeywords.contains);
      if (words.every(_sponsorNoiseWords.contains) && !hasShopKeyword) {
        continue;
      }

      double score = 0;
      if (hasShopKeyword) score += 10;
      if (words.length >= 2 && words.length <= 6) score += 4;
      if (i <= 2) score += 2.5;
      score += (letters.clamp(0, 32)) / 16.0;

      if (score > bestScore) {
        bestScore = score;
        bestLine = line;
      }
    }

    if (bestLine == null) return null;
    return _titleCaseIfAllUpperOrLower(bestLine);
  }
}
