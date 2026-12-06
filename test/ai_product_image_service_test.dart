import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as img;
import 'package:daily_collection_app/services/ai_product_image_service.dart';
import 'package:daily_collection_app/utils/image_compress_helper.dart';

void main() {
  tearDown(() {
    AiProductImageService.testGenerator = null;
    AiProductImageService.testHttpClient = null;
    AiProductImageService.testApiKeyOverride = null;
  });

  group('ImageCompressHelper.renderTransparentPackshotPng', () {
    test('renders genuine transparent outer PNG pixels across product shapes', () {
      const cases = [
        ('Cadbury Dairy Milk Rs 20', 'Cadbury', 'Chocolates'),
        ('Dabur Amla Hair Oil 100 ml', 'Dabur', 'Hair Care'),
        ('Santoor White Soap 100g', 'Wipro', 'Personal Care'),
        ('Dettol Detergent Powder Pouch', 'Dettol', 'Home Care'),
        ('Dabur Honey Jar 250g', 'Dabur', 'Health'),
        ('Parle Biscuit Carton Box', 'Parle', 'Biscuits'),
      ];

      for (final (name, company, category) in cases) {
        final pngBytes = ImageCompressHelper.renderTransparentPackshotPng(
          productName: name,
          company: company,
          category: category,
        );
        expect(ImageCompressHelper.isPngBytes(pngBytes), isTrue);

        final decoded = img.decodePng(pngBytes);
        expect(decoded, isNotNull);
        expect(decoded!.numChannels, 4);
        expect(decoded.width, 280);
        expect(decoded.height, 280);
        // Corners must remain fully transparent (no background)
        expect(decoded.getPixel(0, 0).a, 0, reason: 'top-left corner for $name');
        expect(decoded.getPixel(279, 279).a, 0, reason: 'bottom-right corner for $name');
        // Center product packaging body must be fully opaque
        expect(decoded.getPixel(140, 140).a, 255, reason: 'center pixel for $name');
      }
    });
  });

  group('AiProductImageService REST & Studio Cutout Pipeline', () {
    test('sends IMAGE+TEXT responseModalities on generateContent and strips white background', () async {
      // Build a synthetic 64x64 studio photo with pure white border and colored center box
      final rawStudio = img.Image(width: 64, height: 64, numChannels: 3);
      img.fillRect(rawStudio, x1: 0, y1: 0, x2: 63, y2: 63, color: img.ColorRgb8(255, 255, 255));
      img.fillRect(rawStudio, x1: 18, y1: 18, x2: 46, y2: 46, color: img.ColorRgb8(74, 20, 140));
      final rawB64 = base64Encode(Uint8List.fromList(img.encodePng(rawStudio)));

      Map<String, dynamic>? capturedRequest;
      AiProductImageService.testApiKeyOverride = 'test-paid-key';
      AiProductImageService.testHttpClient = MockClient((req) async {
        capturedRequest = jsonDecode(req.body) as Map<String, dynamic>;
        return http.Response(
          jsonEncode({
            'candidates': [
              {
                'content': {
                  'parts': [
                    {
                      'inlineData': {
                        'mimeType': 'image/png',
                        'data': rawB64,
                      },
                    },
                  ],
                },
              },
            ],
          }),
          200,
        );
      });

      final res = await AiProductImageService.generateTransparentCutout(
        productName: 'Cadbury Dairy Milk Rs 20',
        company: 'Cadbury',
        category: 'Chocolates',
      );

      expect(capturedRequest, isNotNull);
      final genCfg = capturedRequest!['generationConfig'] as Map<String, dynamic>;
      expect(genCfg['responseModalities'], ['IMAGE', 'TEXT']);
      expect(res.success, isTrue);
      expect(res.isPhotorealistic, isTrue);
      expect(res.pngBytes, isNotNull);

      final cutout = img.decodePng(res.pngBytes!);
      expect(cutout, isNotNull);
      expect(cutout!.getPixel(0, 0).a, 0);
      expect(cutout.getPixel(32, 32).a, 255);
    });

    test('falls back cleanly on Free-Tier image 400 to Gemini Flash JSON + transparent cutout PNG', () async {
      final calledUrls = <String>[];
      Map<String, dynamic>? interactionsPayload;

      AiProductImageService.testApiKeyOverride = 'test-free-tier-key';
      AiProductImageService.testHttpClient = MockClient((req) async {
        final url = req.url.toString();
        calledUrls.add(url);
        if (url.contains('/v1beta/interactions')) {
          interactionsPayload = jsonDecode(req.body) as Map<String, dynamic>;
          return http.Response(
            jsonEncode({
              'error': {'code': 400, 'message': 'Model requires paid tier'},
            }),
            400,
          );
        }
        if (url.contains('gemini-3.5-flash-lite:generateContent')) {
          return http.Response(
            jsonEncode({
              'candidates': [
                {
                  'content': {
                    'parts': [
                      {
                        'text': jsonEncode({
                          'shape': 'chocolate',
                          'primaryHex': '#4A148C',
                          'secondaryHex': '#F5C542',
                          'priceTag': 'RS 20',
                        }),
                      },
                    ],
                  },
                },
              ],
            }),
            200,
          );
        }
        return http.Response(
          jsonEncode({
            'error': {'code': 400, 'message': 'Image generation is not available on free tier'},
          }),
          400,
        );
      });

      final res = await AiProductImageService.generateTransparentCutout(
        productName: 'cadbury dairy milk rs 20',
        company: 'Cadbury',
        category: 'PC',
      );

      // Must NOT fail with HTTP 400 banner — must produce a crisp transparent cutout
      expect(res.success, isTrue);
      expect(res.errorMessage, isNull);
      expect(res.modelUsed, 'gemini-3.5-flash-lite+studio-cutout');
      expect(res.pngBytes, isNotNull);
      expect(interactionsPayload?.containsKey('response_modalities'), isFalse);
      expect(calledUrls.any((u) => u.contains('gemini-3.5-flash-lite:generateContent')), isTrue);

      final decoded = img.decodePng(res.pngBytes!);
      expect(decoded, isNotNull);
      expect(decoded!.getPixel(0, 0).a, 0);
      expect(decoded.getPixel(140, 140).a, 255);
    });
  });
}
