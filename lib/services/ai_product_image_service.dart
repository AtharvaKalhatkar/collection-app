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
  final bool missingApiKey;

  const AiImageGenResult({
    required this.success,
    this.pngBytes,
    this.base64Png,
    this.modelUsed,
    this.errorMessage,
    this.missingApiKey = false,
  });
}

/// Generates high-resolution studio product photos via Gemini AI and strips
/// outer background pixels into a clean transparent PNG cutout (`no bg`).
class AiProductImageService {
  /// Optional deterministic hook for automated widget/unit tests.
  static Future<AiImageGenResult> Function({
    required String productName,
    String company,
    String category,
  })? testGenerator;

  static const List<String> _generateContentModels = [
    'gemini-2.5-flash-image',
    'gemini-3.1-flash-lite-image',
    'gemini-3.1-flash-image',
    'gemini-nano-banana-2.1',
  ];

  static const List<String> _interactionsModels = [
    'gemini-nano-banana-2.1',
    'gemini-3.1-flash-lite-image',
    'gemini-3.1-flash-image',
  ];

  static String _buildStudioPrompt({
    required String productName,
    String company = '',
    String category = '',
  }) {
    final compText = company.trim().isNotEmpty ? ' by ${company.trim()}' : '';
    final catText = category.trim().isNotEmpty ? ' (${category.trim()})' : '';
    return 'High-resolution commercial e-commerce studio packshot photo of Indian FMCG retail product: '
        '"${productName.trim()}"$compText$catText. '
        'Single centered standalone product package facing straight forward with crisp label details, '
        'isolated cleanly on a uniform flat pure solid #FFFFFF white background, '
        'zero cast shadows on the background, zero props, zero hands, zero background gradient, no watermark.';
  }

  static Future<AiImageGenResult> generateTransparentCutout({
    required String productName,
    String company = '',
    String category = '',
    Duration timeout = const Duration(seconds: 28),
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

    String? apiKey = await BillOcrService.getApiKey();
    if (apiKey == null || apiKey.trim().isEmpty) {
      apiKey = await BillOcrService.syncFromCloud();
    }
    if (apiKey == null || apiKey.trim().isEmpty) {
      return const AiImageGenResult(
        success: false,
        missingApiKey: true,
        errorMessage: 'Gemini API key is not configured yet.',
      );
    }

    final prompt = _buildStudioPrompt(
      productName: cleanName,
      company: company,
      category: category,
    );

    String? lastError;

    // 1. Classic Gemini generateContent endpoint (proven CORS-compatible on Web)
    for (final model in _generateContentModels) {
      try {
        final uri = Uri.parse(
          'https://generativelanguage.googleapis.com/v1beta/models/$model:generateContent?key=${apiKey.trim()}',
        );
        final res = await http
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
                  'responseModalities': ['IMAGE'],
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
              return AiImageGenResult(
                success: true,
                pngBytes: cutout,
                base64Png: base64Encode(cutout),
                modelUsed: model,
              );
            }
          }
        } else {
          lastError = 'HTTP ${res.statusCode} ($model)';
        }
      } catch (e) {
        lastError = e.toString();
        debugPrint('AI image gen ($model) fallback: $e');
      }
    }

    // 2. Modern Gemini Interactions endpoint for Nano Banana 2.1 / 3.1 image models
    for (final model in _interactionsModels) {
      try {
        final uri = Uri.parse(
          'https://generativelanguage.googleapis.com/v1beta/interactions?key=${apiKey.trim()}',
        );
        final res = await http
            .post(
              uri,
              headers: const {'Content-Type': 'application/json'},
              body: jsonEncode({
                'model': model,
                'input': prompt,
                'response_modalities': ['image'],
                'response_format': {
                  'type': 'image',
                  'mime_type': 'image/png',
                  'aspect_ratio': '1:1',
                },
              }),
            )
            .timeout(timeout);

        if (res.statusCode == 200) {
          final decoded = jsonDecode(res.body) as Map<String, dynamic>;
          final b64 = _extractImageBase64FromInteractions(decoded);
          if (b64 != null && b64.isNotEmpty) {
            final cutout = _processToNoBgPng(b64);
            if (cutout != null) {
              return AiImageGenResult(
                success: true,
                pngBytes: cutout,
                base64Png: base64Encode(cutout),
                modelUsed: model,
              );
            }
          }
        } else {
          lastError = 'HTTP ${res.statusCode} ($model)';
        }
      } catch (e) {
        lastError = e.toString();
        debugPrint('AI interactions image gen ($model) fallback: $e');
      }
    }

    return AiImageGenResult(
      success: false,
      errorMessage: lastError ?? 'Could not generate AI image right now.',
    );
  }

  static Uint8List? _processToNoBgPng(String rawBase64) {
    final decoded = ImageCompressHelper.safeBase64Decode(rawBase64);
    if (decoded == null || decoded.isEmpty) return null;
    return ImageCompressHelper.removeBackgroundToTransparentPng(decoded);
  }

  static String? _extractImageBase64FromGenerateContent(Map<String, dynamic> body) {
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
