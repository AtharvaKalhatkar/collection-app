import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../utils/image_compress_helper.dart';
import 'bill_ocr_service.dart';

class AiImageGenResult {
  final bool success;
  final Uint8List? pngBytes;
  final String? base64Png;
  final String? modelUsed;
  final String? errorMessage;
  final String? statusNote;
  final bool missingApiKey;
  final bool isPhotorealistic;

  const AiImageGenResult({
    required this.success,
    this.pngBytes,
    this.base64Png,
    this.modelUsed,
    this.errorMessage,
    this.statusNote,
    this.missingApiKey = false,
    this.isPhotorealistic = false,
  });
}

/// Generates transparent-background (`no bg`) product cutouts via:
/// 1. Paid Gemini Nano Banana image models (`generateContent` & `interactions`)
///    piped through corner-sampled flood-fill background removal.
/// 2. Best-effort guarded public AI packshot cutout (respecting rate cooldown).
/// 3. Free-Tier Gemini Flash AI design classification + studio RGBA packshot PNG
///    cutout renderer (guaranteed clean `alpha == 0` PNG even on Free-Tier keys).
class AiProductImageService {
  /// Optional deterministic hook for automated widget/unit tests.
  static Future<AiImageGenResult> Function({
    required String productName,
    String company,
    String category,
  })? testGenerator;

  /// Optional HTTP client override for unit-testing exact REST payloads.
  @visibleForTesting
  static http.Client? testHttpClient;

  /// Optional API key override for deterministic tests without SharedPreferences.
  @visibleForTesting
  static String? testApiKeyOverride;

  static DateTime? _lastPollinationsAttempt;
  static const Duration _pollinationsCooldown = Duration(seconds: 50);

  static const List<String> _generateContentImageModels = [
    'gemini-2.5-flash-image',
    'gemini-3.1-flash-image',
    'gemini-nano-banana-2.1',
  ];

  static const List<String> _interactionsImageModels = [
    'gemini-3.1-flash-image',
    'gemini-2.5-flash-image',
    'gemini-nano-banana-2.1',
  ];

  static const List<String> _freeTierTextModels = [
    'gemini-3.5-flash-lite',
    'gemini-flash-lite-latest',
    'gemini-flash-latest',
  ];

  static String _buildStudioPrompt({
    required String productName,
    String company = '',
    String category = '',
  }) {
    final compText = company.trim().isNotEmpty ? ' by ${company.trim()}' : '';
    final catText = category.trim().isNotEmpty ? ' (${category.trim()})' : '';
    return 'Commercial e-commerce studio packshot photo of Indian FMCG retail product: '
        '"${productName.trim()}"$compText$catText. '
        'Single centered standalone product package facing straight forward with crisp label details, '
        'isolated cleanly on a uniform flat pure solid #FFFFFF white background, '
        'zero cast shadows on the background, zero props, zero hands, zero background gradient, no watermark.';
  }

  static Future<AiImageGenResult> generateTransparentCutout({
    required String productName,
    String company = '',
    String category = '',
    bool preferExternalPhoto = false,
    Duration timeout = const Duration(seconds: 24),
  }) async {
    final cleanName = productName.trim();
    if (cleanName.isEmpty) {
      return const AiImageGenResult(
        success: false,
        errorMessage: 'Enter a product name first.',
      );
    }

    if (testGenerator != null) {
      return testGenerator!(
        productName: cleanName,
        company: company.trim(),
        category: category.trim(),
      );
    }

    final cleanCompany = company.trim();
    final cleanCategory = category.trim();
    final client = testHttpClient ?? http.Client();
    final ownsClient = testHttpClient == null;

    try {
      String? apiKey = testApiKeyOverride ?? await BillOcrService.getApiKey();
      if ((apiKey == null || apiKey.trim().isEmpty) &&
          testApiKeyOverride == null) {
        apiKey = await BillOcrService.syncFromCloud();
      }
      final trimmedKey = apiKey?.trim() ?? '';
      String? lastApiNote;

      // Tier 1: Gemini Nano Banana native image models (Paid-Tier Gemini keys)
      if (trimmedKey.isNotEmpty) {
        final prompt = _buildStudioPrompt(
          productName: cleanName,
          company: cleanCompany,
          category: cleanCategory,
        );

        final gcResult = await _tryGeminiImageGenerateContent(
          client: client,
          apiKey: trimmedKey,
          prompt: prompt,
          timeout: timeout,
        );
        if (gcResult.result != null) return gcResult.result!;
        lastApiNote = gcResult.errorNote;

        final intResult = await _tryGeminiImageInteractions(
          client: client,
          apiKey: trimmedKey,
          prompt: prompt,
          timeout: timeout,
        );
        if (intResult.result != null) return intResult.result!;
        lastApiNote ??= intResult.errorNote;
      }

      // Tier 2: Guarded single-shot live AI packshot cutout on explicit request
      if (preferExternalPhoto) {
        final extResult = await _tryPollinationsPhotoCutout(
          client: client,
          productName: cleanName,
          company: cleanCompany,
          category: cleanCategory,
        );
        if (extResult != null) return extResult;
      }

      // Tier 3: Free-Tier Gemini Flash AI packaging design + Transparent PNG
      _PackshotDesign? aiDesign;
      if (trimmedKey.isNotEmpty) {
        aiDesign = await _tryGeminiFlashDesignSpec(
          client: client,
          apiKey: trimmedKey,
          productName: cleanName,
          company: cleanCompany,
          category: cleanCategory,
        );
      }

      final pngBytes = ImageCompressHelper.renderTransparentPackshotPng(
        productName: cleanName,
        company: cleanCompany,
        category: cleanCategory,
        shape: aiDesign?.shape,
        primaryHex: aiDesign?.primaryHex,
        secondaryHex: aiDesign?.secondaryHex,
        priceTag: aiDesign?.priceTag,
      );

      final isFreeTierNotice = lastApiNote != null &&
          (lastApiNote.toLowerCase().contains('free tier') ||
              lastApiNote.toLowerCase().contains('paid') ||
              lastApiNote.toLowerCase().contains('billing') ||
              lastApiNote.toLowerCase().contains('quota'));

      final note = trimmedKey.isEmpty
          ? 'Studio cutout PNG (no bg) generated.'
          : (aiDesign != null
                ? 'AI-styled studio cutout PNG (no bg) ready.'
                : (isFreeTierNotice
                      ? 'Studio cutout PNG (no bg) ready (live photo models require paid Gemini billing).'
                      : 'Studio cutout PNG (no bg) generated.'));

      return AiImageGenResult(
        success: true,
        pngBytes: pngBytes,
        base64Png: base64Encode(pngBytes),
        modelUsed: aiDesign != null
            ? '${aiDesign.modelUsed}+studio-cutout'
            : 'studio-packshot-cutout',
        statusNote: note,
        missingApiKey: trimmedKey.isEmpty,
        isPhotorealistic: false,
      );
    } finally {
      if (ownsClient) {
        client.close();
      }
    }
  }

  static Future<({AiImageGenResult? result, String? errorNote})>
  _tryGeminiImageGenerateContent({
    required http.Client client,
    required String apiKey,
    required String prompt,
    required Duration timeout,
  }) async {
    String? lastNote;
    for (final model in _generateContentImageModels) {
      try {
        final uri = Uri.parse(
          'https://generativelanguage.googleapis.com/v1beta/models/$model:generateContent?key=$apiKey',
        );
        final res = await client
            .post(
              uri,
              headers: const {'Content-Type': 'application/json'},
              body: jsonEncode({
                'contents': [
                  {
                    'parts': [
                      {'text': prompt},
                    ],
                  },
                ],
                'generationConfig': {
                  // Gemini image models return both IMAGE and TEXT parts.
                  'responseModalities': ['IMAGE', 'TEXT'],
                },
              }),
            )
            .timeout(timeout);

        if (res.statusCode == 200) {
          final decoded = jsonDecode(res.body) as Map<String, dynamic>;
          final b64 = _extractImageBase64FromGenerateContent(decoded);
          if (b64 != null && b64.isNotEmpty) {
            final cutout = _processToNoBgPng(b64);
            if (cutout != null) {
              return (
                result: AiImageGenResult(
                  success: true,
                  pngBytes: cutout,
                  base64Png: base64Encode(cutout),
                  modelUsed: model,
                  statusNote: 'AI studio photo cutout generated (no bg).',
                  isPhotorealistic: true,
                ),
                errorNote: null,
              );
            }
          }
        } else {
          lastNote = _extractApiErrorMessage(res.body, res.statusCode, model);
        }
      } catch (e) {
        lastNote = e.toString();
        debugPrint('AI image gen ($model) fallback: $e');
      }
    }
    return (result: null, errorNote: lastNote);
  }

  static Future<({AiImageGenResult? result, String? errorNote})>
  _tryGeminiImageInteractions({
    required http.Client client,
    required String apiKey,
    required String prompt,
    required Duration timeout,
  }) async {
    String? lastNote;
    for (final model in _interactionsImageModels) {
      try {
        final uri = Uri.parse(
          'https://generativelanguage.googleapis.com/v1beta/interactions?key=$apiKey',
        );
        final res = await client
            .post(
              uri,
              headers: const {'Content-Type': 'application/json'},
              body: jsonEncode({
                'model': model,
                'input': prompt,
              }),
            )
            .timeout(timeout);

        if (res.statusCode == 200) {
          final decoded = jsonDecode(res.body) as Map<String, dynamic>;
          final b64 = _extractImageBase64FromInteractions(decoded);
          if (b64 != null && b64.isNotEmpty) {
            final cutout = _processToNoBgPng(b64);
            if (cutout != null) {
              return (
                result: AiImageGenResult(
                  success: true,
                  pngBytes: cutout,
                  base64Png: base64Encode(cutout),
                  modelUsed: model,
                  statusNote: 'AI studio photo cutout generated (no bg).',
                  isPhotorealistic: true,
                ),
                errorNote: null,
              );
            }
          }
        } else {
          lastNote = _extractApiErrorMessage(res.body, res.statusCode, model);
        }
      } catch (e) {
        lastNote = e.toString();
        debugPrint('AI interactions image gen ($model) fallback: $e');
      }
    }
    return (result: null, errorNote: lastNote);
  }

  static Future<AiImageGenResult?> _tryPollinationsPhotoCutout({
    required http.Client client,
    required String productName,
    required String company,
    required String category,
  }) async {
    final now = DateTime.now();
    if (_lastPollinationsAttempt != null &&
        now.difference(_lastPollinationsAttempt!) < _pollinationsCooldown) {
      return null;
    }
    _lastPollinationsAttempt = now;

    try {
      final comp = company.isNotEmpty ? ' $company' : '';
      final cat = category.isNotEmpty ? ' $category' : '';
      final promptText = Uri.encodeComponent(
        'commercial studio packshot photo $productName$comp$cat centered isolated pure solid white background no props',
      );
      final uri = Uri.parse(
        'https://image.pollinations.ai/prompt/$promptText?width=512&height=512&nologo=true',
      );
      final res = await client.get(uri).timeout(const Duration(seconds: 12));
      final mime = (res.headers['content-type'] ?? '').toLowerCase();
      if (res.statusCode == 200 &&
          mime.startsWith('image/') &&
          res.bodyBytes.lengthInBytes >= 1024) {
        final cutout = ImageCompressHelper.removeBackgroundToTransparentPng(
          res.bodyBytes,
        );
        return AiImageGenResult(
          success: true,
          pngBytes: cutout,
          base64Png: base64Encode(cutout),
          modelUsed: 'pollinations-packshot',
          statusNote: 'AI studio photo cutout generated (no bg).',
          isPhotorealistic: true,
        );
      }
    } catch (e) {
      debugPrint('Pollinations packshot fallback skipped: $e');
    }
    return null;
  }

  static Future<_PackshotDesign?> _tryGeminiFlashDesignSpec({
    required http.Client client,
    required String apiKey,
    required String productName,
    required String company,
    required String category,
  }) async {
    final prompt =
        'Classify Indian retail FMCG packaging design for: '
        'name="$productName", company="$company", category="$category". '
        'Reply strictly in JSON with keys: '
        '"shape" (one of chocolate, bottle, soap, jar, pouch, box), '
        '"primaryHex" ("#RRGGBB" authentic brand color), '
        '"secondaryHex" ("#RRGGBB" contrasting label accent), '
        '"priceTag" (e.g. "RS 20" if price is in name else "").';

    for (final model in _freeTierTextModels) {
      try {
        final uri = Uri.parse(
          'https://generativelanguage.googleapis.com/v1beta/models/$model:generateContent?key=$apiKey',
        );
        final res = await client
            .post(
              uri,
              headers: const {'Content-Type': 'application/json'},
              body: jsonEncode({
                'contents': [
                  {
                    'parts': [
                      {'text': prompt},
                    ],
                  },
                ],
                'generationConfig': {
                  'temperature': 0.1,
                  'responseMimeType': 'application/json',
                },
              }),
            )
            .timeout(const Duration(seconds: 8));

        if (res.statusCode != 200) continue;
        final decoded = jsonDecode(res.body) as Map<String, dynamic>;
        final candidates = decoded['candidates'] as List<dynamic>? ?? const [];
        if (candidates.isEmpty) continue;
        final parts =
            ((candidates.first as Map)['content'] as Map?)?['parts']
                as List<dynamic>? ??
            const [];
        if (parts.isEmpty) continue;
        final text = (parts.first as Map)['text']?.toString().trim() ?? '';
        if (text.isEmpty) continue;
        final parsed = jsonDecode(text) as Map<String, dynamic>;
        return _PackshotDesign(
          shape: parsed['shape']?.toString(),
          primaryHex: parsed['primaryHex']?.toString(),
          secondaryHex: parsed['secondaryHex']?.toString(),
          priceTag: parsed['priceTag']?.toString(),
          modelUsed: model,
        );
      } catch (_) {
        // Ignore single model transient parse/HTTP failure and continue.
      }
    }
    return null;
  }

  static String _extractApiErrorMessage(
    String rawBody,
    int statusCode,
    String model,
  ) {
    try {
      final decoded = jsonDecode(rawBody);
      if (decoded is Map && decoded['error'] is Map) {
        final msg = (decoded['error'] as Map)['message']?.toString() ?? '';
        if (msg.isNotEmpty) return msg;
      }
    } catch (_) {}
    return 'HTTP $statusCode ($model)';
  }

  static Uint8List? _processToNoBgPng(String rawBase64) {
    final decoded = ImageCompressHelper.safeBase64Decode(rawBase64);
    if (decoded == null || decoded.isEmpty) return null;
    return ImageCompressHelper.removeBackgroundToTransparentPng(decoded);
  }

  static String? _extractImageBase64FromGenerateContent(
    Map<String, dynamic> body,
  ) {
    final candidates = body['candidates'] as List<dynamic>? ?? const [];
    for (final c in candidates) {
      if (c is! Map) continue;
      final content = c['content'];
      if (content is! Map) continue;
      final parts = content['parts'] as List<dynamic>? ?? const [];
      for (final p in parts) {
        if (p is! Map) continue;
        final inline = p['inlineData'] ?? p['inline_data'];
        if (inline is Map) {
          final data = inline['data']?.toString() ?? '';
          if (data.isNotEmpty) return data;
        }
      }
    }
    return null;
  }

  static String? _extractImageBase64FromInteractions(Map<String, dynamic> body) {
    final outImg = body['output_image'];
    if (outImg is Map && (outImg['data']?.toString() ?? '').isNotEmpty) {
      return outImg['data'].toString();
    }
    final steps = body['steps'] as List<dynamic>? ?? const [];
    for (final step in steps) {
      if (step is! Map) continue;
      final blocks = step['content'] as List<dynamic>? ?? const [];
      for (final blk in blocks) {
        if (blk is! Map) continue;
        if (blk['type'] == 'image' && (blk['data']?.toString() ?? '').isNotEmpty) {
          return blk['data'].toString();
        }
      }
    }
    final outputs = body['outputs'] as List<dynamic>? ?? const [];
    for (final out in outputs) {
      if (out is! Map) continue;
      if (out['type'] == 'image' && (out['data']?.toString() ?? '').isNotEmpty) {
        return out['data'].toString();
      }
    }
    return null;
  }
}

class _PackshotDesign {
  final String? shape;
  final String? primaryHex;
  final String? secondaryHex;
  final String? priceTag;
  final String modelUsed;

  const _PackshotDesign({
    this.shape,
    this.primaryHex,
    this.secondaryHex,
    this.priceTag,
    required this.modelUsed,
  });
}
