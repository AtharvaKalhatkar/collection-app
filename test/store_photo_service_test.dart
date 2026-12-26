import 'dart:convert';
import 'dart:typed_data';

import 'package:daily_collection_app/models/shop_model.dart';
import 'package:daily_collection_app/providers/collection_provider.dart';
import 'package:daily_collection_app/services/r2_storage_service.dart';
import 'package:daily_collection_app/services/store_photo_ocr_service.dart';
import 'package:daily_collection_app/services/supabase_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

const photo =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=';

class _ShopCloud extends SupabaseService {
  _ShopCloud() : super.forTesting();

  @override
  Future<bool> saveShop(ShopModel shop) async => true;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    SupabaseService.forceTestOffline = true;
    SharedPreferences.setMockInitialValues({
      'app_sample_data_initialized_v1': true,
      'gemini_api_key_v1': 'test-key',
    });
  });

  test(
    'store OCR sends the photo with its MIME type and parses bilingual names',
    () async {
      final client = MockClient((request) async {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        final data = body['contents'][0]['parts'][1]['inline_data'];
        expect(data['mime_type'], 'image/png');
        expect(data['data'], photo);
        return http.Response(
          jsonEncode({
            'candidates': [
              {
                'content': {
                  'parts': [
                    {
                      'text': jsonEncode({
                        'store_name_english': 'SAI KIRANA STORES',
                        'store_name_marathi': 'साई किराणा स्टोअर्स',
                      }),
                    },
                  ],
                },
              },
            ],
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      });
      final result = await StorePhotoOcrService.extract(
        photo,
        httpClient: client,
      );
      expect(result.success, isTrue);
      expect(result.storeNameEnglish, 'Sai Kirana Stores');
      expect(result.storeNameMarathi, 'साई किराणा स्टोअर्स');
      client.close();
    },
  );

  test('unreadable or failed OCR returns a manual-entry result', () async {
    for (final response in [
      http.Response('Unavailable', 503),
      http.Response('{"candidates":[]}', 200),
      http.Response('invalid JSON', 200),
    ]) {
      final client = MockClient((_) async => response);
      final result = await StorePhotoOcrService.extract(
        photo,
        httpClient: client,
      );
      expect(result.hasAnyName, isFalse);
      expect(result.errorMessage, isNotEmpty);
      client.close();
    }
  });

  test(
    'shop photo upload preserves PNG type and uses the shops folder',
    () async {
      final client = MockClient((request) async {
        if (request.method == 'GET') {
          return http.Response('{"ok":true,"bucket":true}', 200);
        }
        expect(request.method, 'PUT');
        expect(request.url.path, startsWith('/shops/store_1_'));
        expect(request.url.path, endsWith('.png'));
        expect(request.headers['content-type'], 'image/png');
        expect(request.bodyBytes, base64Decode(photo));
        return http.Response(jsonEncode({'url': request.url.toString()}), 200);
      });
      final cloud = SupabaseService.forTesting()
        ..testR2Storage = R2StorageService(httpClient: client);
      final url = await cloud.uploadShopPhoto(
        shopId: 'store_1',
        imageBytes: Uint8List.fromList(base64Decode(photo)),
      );
      expect(url, contains('/shops/store_1_'));
      client.close();
    },
  );

  test(
    'failed photo upload stays queued even when the outlet row saves',
    () async {
      final cloud = _ShopCloud()..testPhotoUploader = (_, _) async => null;
      final provider = CollectionProvider(
        supabase: cloud,
        autoInitialize: false,
      );
      await provider.initialize();
      addTearDown(provider.dispose);
      final shop = await provider.addShop(
        name: 'Sai Stores',
        routeId: 'r1',
        routeName: 'Route',
        mobileNumber: '',
        address: '',
        storePhoto: photo,
      );
      expect(shop.storePhoto, photo);
      final prefs = await SharedPreferences.getInstance();
      final dirtyKeys = prefs.getKeys().where(
        (k) => k.contains('dirty') && k.contains('shop'),
      );
      expect(dirtyKeys, isNotEmpty);
      expect(
        dirtyKeys.any(
          (k) => prefs.getStringList(k)?.contains(shop.id) ?? false,
        ),
        isTrue,
      );
    },
  );
}
