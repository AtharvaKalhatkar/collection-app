import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../utils/marathi_search_helper.dart';
import 'bill_ocr_service.dart';

/// Bidirectional English <-> Marathi shop name transliteration service.
///
/// Combines instant deterministic conversion via [MarathiSearchHelper] with
/// optional Gemini AI refinement when an API key and network are available.
class NameTransliterationService {
  NameTransliterationService._();

  @visibleForTesting
  static Future<String?> Function({
    required String text,
    required bool toMarathi,
  })? testAiConverter;

  static String toMarathiInstant(String englishText) =>
      MarathiSearchHelper.toMarathiTransliteration(englishText);

  static String toEnglishInstant(String marathiText) =>
      MarathiSearchHelper.toEnglishDisplay(marathiText);

  /// Optional Gemini refinement for uncommon words or nuanced Maharashtra shop
  /// spellings. Returns null when offline, unconfigured, or unchanged.
  static Future<String?> refineWithAi({
    required String text,
    required bool toMarathi,
    http.Client? httpClient,
  }) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return null;

    if (testAiConverter != null) {
      return testAiConverter!(text: trimmed, toMarathi: toMarathi);
    }

    String? apiKey;
    try {
      apiKey = await BillOcrService.getApiKey();
    } catch (_) {}
    if (apiKey == null || apiKey.trim().isEmpty) return null;

    final prompt = toMarathi
        ? 'Convert this Indian retail shop/outlet name from English to accurate, natural Marathi (Devanagari script) as written on shop boards in Maharashtra. Transliterate proper names accurately and use standard Marathi business spellings (e.g. Kirana -> किराणा, Stores -> स्टोअर्स, Super Market -> सुपर मार्केट, Provision -> प्रोव्हिजन, Enterprises -> एंटरप्रायजेस, Traders -> ट्रेडर्स, & -> अँड). Return ONLY the Marathi text with no quotes or explanation:\n$trimmed'
        : 'Convert this Marathi (Devanagari) retail shop/outlet name into clean, accurate Title Case English spelling as written on Indian bills/Tally (e.g. किराणा -> Kirana, स्टोअर्स -> Stores, प्रोव्हिजन -> Provision, साईकृपा -> Saikrupa, अँड -> &). Return ONLY the English text with no quotes or explanation:\n$trimmed';

    const models = [
      'gemini-2.5-flash-lite',
      'gemini-3.5-flash-lite',
      'gemini-flash-lite-latest',
    ];
    final client = httpClient ?? http.Client();
    final ownsClient = httpClient == null;

    try {
      for (final model in models) {
        try {
          final response = await client
              .post(
                Uri.parse(
                  'https://generativelanguage.googleapis.com/v1beta/models/$model:generateContent?key=${apiKey.trim()}',
                ),
                headers: {'Content-Type': 'application/json'},
                body: jsonEncode({
                  'contents': [
                    {
                      'parts': [
                        {'text': prompt},
                      ],
                    },
                  ],
                  'generationConfig': {
                    'temperature': 0.0,
                    'maxOutputTokens': 120,
                  },
                }),
              )
              .timeout(const Duration(seconds: 6));
          if (response.statusCode != 200) continue;
          final data = jsonDecode(response.body) as Map<String, dynamic>;
          final candidates = data['candidates'] as List<dynamic>?;
          final out = candidates?.isNotEmpty == true
              ? ((candidates!.first['content']?['parts'] as List<dynamic>?)
                        ?.first['text']
                    as String?)
              : null;
          if (out == null || out.trim().isEmpty) continue;
          final cleaned = out
              .trim()
              .replaceAll(RegExp(r'^["\x27`]+|["\x27`]+$'), '')
              .replaceAll(RegExp(r'\s+'), ' ')
              .trim();
          if (cleaned.isEmpty) continue;
          if (toMarathi && !MarathiSearchHelper.hasDevanagari(cleaned)) {
            continue;
          }
          if (!toMarathi && MarathiSearchHelper.hasDevanagari(cleaned)) {
            continue;
          }
          return cleaned;
        } catch (_) {}
      }
    } finally {
      if (ownsClient) client.close();
    }
    return null;
  }
}
