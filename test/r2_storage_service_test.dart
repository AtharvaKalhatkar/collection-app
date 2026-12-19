import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as img;

import 'package:daily_collection_app/models/pending_bill_model.dart';
import 'package:daily_collection_app/services/r2_storage_service.dart';
import 'package:daily_collection_app/services/supabase_service.dart';

Uint8List _sampleJpgBytes(int w, int h) {
  final image = img.Image(width: w, height: h);
  img.fill(image, color: img.ColorRgb8(24, 118, 210));
  return Uint8List.fromList(img.encodeJpg(image, quality: 85));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('R2StorageService', () {
    test('detects R2 URLs and extracts clean object keys safely', () {
      const r2Url =
          '${R2StorageService.workerBaseUrl}/pending_bills/pb_1_0_179765.jpg?v=179765';
      const supaUrl =
          'https://ytetqikoinacavzsxgop.supabase.co/storage/v1/object/public/product-images/pending_bills/pb_1_0.jpg';

      expect(R2StorageService.isR2Url(r2Url), isTrue);
      expect(
        R2StorageService.extractKeyFromUrl(r2Url),
        equals('pending_bills/pb_1_0_179765.jpg'),
      );

      expect(R2StorageService.isR2Url(supaUrl), isFalse);
      expect(R2StorageService.extractKeyFromUrl(supaUrl), isNull);
      expect(R2StorageService.isR2Url('asset:assets/images/x.jpg'), isFalse);
      expect(R2StorageService.isR2Url(''), isFalse);
    });

    test('checkReady validates health JSON and caches readiness', () async {
      int hits = 0;
      final client = MockClient((req) async {
        hits++;
        expect(req.url.path, equals('/health'));
        return http.Response(jsonEncode({'ok': true, 'bucket': true}), 200);
      });
      final r2 = R2StorageService(httpClient: client);

      expect(await r2.checkReady(), isTrue);
      expect(await r2.checkReady(), isTrue);
      expect(hits, equals(1));

      expect(await r2.checkReady(forceRefresh: true), isTrue);
      expect(hits, equals(2));
    });

    test('checkReady returns false when bucket binding is missing or errors', () async {
      final notBound = R2StorageService(
        httpClient: MockClient(
          (_) async =>
              http.Response(jsonEncode({'ok': true, 'bucket': false}), 200),
        ),
      );
      expect(await notBound.checkReady(), isFalse);

      final errClient = R2StorageService(
        httpClient: MockClient((_) async => throw Exception('offline')),
      );
      expect(await errClient.checkReady(), isFalse);
    });

    test('uploadBytes sends PUT with x-purva-key and parses returned URL', () async {
      final captured = <http.Request>[];
      final r2 = R2StorageService(
        httpClient: MockClient((req) async {
          captured.add(req);
          expect(req.method, equals('PUT'));
          expect(req.url.path, equals('/pending_bills/bill_1_0.jpg'));
          expect(
            req.headers['x-purva-key'],
            equals(R2StorageService.uploadSecret),
          );
          expect(req.headers['content-type'], equals('image/jpeg'));
          expect(req.bodyBytes, isNotEmpty);
          return http.Response(
            jsonEncode({
              'ok': true,
              'key': 'pending_bills/bill_1_0.jpg',
              'url':
                  '${R2StorageService.workerBaseUrl}/pending_bills/bill_1_0.jpg?v=999',
            }),
            200,
          );
        }),
      );

      final bytes = _sampleJpgBytes(24, 24);
      final url = await r2.uploadBytes(
        key: 'pending_bills/bill_1_0.jpg',
        bytes: bytes,
      );
      expect(
        url,
        equals(
          '${R2StorageService.workerBaseUrl}/pending_bills/bill_1_0.jpg?v=999',
        ),
      );
      expect(captured.length, equals(1));
    });

    test('uploadBytes returns null safely on HTTP failure or empty bytes', () async {
      final unauthorized = R2StorageService(
        httpClient: MockClient((_) async => http.Response('Unauthorized', 401)),
      );
      expect(
        await unauthorized.uploadBytes(
          key: 'products/p1.jpg',
          bytes: _sampleJpgBytes(12, 12),
        ),
        isNull,
      );
      expect(
        await unauthorized.uploadBytes(
          key: 'products/p1.jpg',
          bytes: Uint8List(0),
        ),
        isNull,
      );
    });

    test('deleteByUrl extracts key and sends DELETE with secret', () async {
      final deletedPaths = <String>[];
      final r2 = R2StorageService(
        httpClient: MockClient((req) async {
          expect(req.method, equals('DELETE'));
          expect(
            req.headers['x-purva-key'],
            equals(R2StorageService.uploadSecret),
          );
          deletedPaths.add(req.url.path);
          return http.Response(jsonEncode({'ok': true}), 200);
        }),
      );

      expect(
        await r2.deleteByUrl(
          '${R2StorageService.workerBaseUrl}/products/p_1.jpg?v=123',
        ),
        isTrue,
      );
      expect(
        await r2.deleteByUrl(
          'https://ytetqikoinacavzsxgop.supabase.co/storage/v1/object/public/product-images/products/p_1.jpg',
        ),
        isFalse,
      );
      expect(deletedPaths, equals(['/products/p_1.jpg']));
    });
  });

  group('SupabaseService with Cloudflare R2 primary storage', () {
    test(
      'offloadPendingBillPhotos keeps older Supabase URLs, uploads new base64 to R2 with non-colliding keys, and preserves base64 on offline failure',
      () async {
        final uploadedKeys = <String>[];
        bool failNext = false;
        final mockR2 = R2StorageService(
          httpClient: MockClient((req) async {
            if (req.method == 'GET' && req.url.path == '/health') {
              return http.Response(
                jsonEncode({'ok': true, 'bucket': true}),
                200,
              );
            }
            if (failNext) {
              return http.Response('Network failure', 503);
            }
            final key = req.url.path.substring(1);
            uploadedKeys.add(key);
            return http.Response(
              jsonEncode({
                'ok': true,
                'key': key,
                'url': '${R2StorageService.workerBaseUrl}/$key?v=101',
              }),
              200,
            );
          }),
        );

        final svc = SupabaseService();
        svc.testR2Storage = mockR2;
        addTearDown(() => svc.testR2Storage = null);

        expect(await svc.checkProductImagesBucketReady(), isTrue);

        const existingSupabaseUrl =
            'https://ytetqikoinacavzsxgop.supabase.co/storage/v1/object/public/product-images/pending_bills/pb_old_0.jpg';
        final inlineB64 = base64Encode(_sampleJpgBytes(28, 28));

        final bill = PendingBillModel(
          id: 'pb_mix_1',
          businessName: 'Purva Enterprises',
          routeId: 'r1',
          routeName: 'Chakan',
          shopId: 's1',
          shopName: 'Demo Store',
          invoiceDate: DateTime(2026, 12, 19),
          deliveryDate: DateTime(2026, 12, 19),
          billNumber: 'P1001',
          totalAmount: 1500,
          photosBase64: [existingSupabaseUrl, inlineB64],
        );

        final prepared = await svc.offloadPendingBillPhotos(bill);
        expect(prepared.allPhotos.length, equals(2));
        expect(prepared.allPhotos[0], equals(existingSupabaseUrl));
        expect(
          R2StorageService.isR2Url(prepared.allPhotos[1]),
          isTrue,
          reason: 'New photo should be uploaded to Cloudflare R2',
        );
        expect(uploadedKeys.length, equals(1));
        expect(uploadedKeys.first, startsWith('pending_bills/pb_mix_1_1_'));
        expect(uploadedKeys.first, endsWith('.jpg'));

        // Offline / error fallback preserves inline base64 safely (zero loss)
        failNext = true;
        final offlineBill = PendingBillModel(
          id: 'pb_off_1',
          businessName: 'Purva Enterprises',
          routeId: 'r1',
          routeName: 'Chakan',
          shopId: 's1',
          shopName: 'Demo Store',
          invoiceDate: DateTime(2026, 12, 19),
          deliveryDate: DateTime(2026, 12, 19),
          billNumber: 'P1002',
          totalAmount: 500,
          photosBase64: [inlineB64],
        );
        final keptOffline = await svc.offloadPendingBillPhotos(offlineBill);
        expect(keptOffline.allPhotos, equals([inlineB64]));
      },
    );

    test(
      'uploadReceiptPhoto, uploadProductPhoto, and deleteProductPhoto route cleanly through R2',
      () async {
        final ops = <String>[];
        final mockR2 = R2StorageService(
          httpClient: MockClient((req) async {
            final key = req.url.path.substring(1);
            ops.add('${req.method}:$key');
            if (req.method == 'PUT') {
              return http.Response(
                jsonEncode({
                  'ok': true,
                  'key': key,
                  'url': '${R2StorageService.workerBaseUrl}/$key?v=55',
                }),
                200,
              );
            }
            return http.Response(jsonEncode({'ok': true}), 200);
          }),
        );

        final svc = SupabaseService();
        svc.testR2Storage = mockR2;
        addTearDown(() => svc.testR2Storage = null);

        final receiptUrl = await svc.uploadReceiptPhoto(
          collectionId: 'col_99',
          imageBytes: _sampleJpgBytes(20, 20),
        );
        expect(R2StorageService.isR2Url(receiptUrl), isTrue);
        expect(
          R2StorageService.extractKeyFromUrl(receiptUrl),
          startsWith('receipts/col_99_'),
        );

        final prodUrl = await svc.uploadProductPhoto(
          productId: 'prod_55',
          imageBytes: _sampleJpgBytes(20, 20),
        );
        expect(R2StorageService.isR2Url(prodUrl), isTrue);
        expect(
          R2StorageService.extractKeyFromUrl(prodUrl),
          equals('products/prod_55.jpg'),
        );

        await svc.deleteProductPhoto('prod_55');
        expect(
          ops,
          containsAll(['DELETE:products/prod_55.jpg', 'DELETE:products/prod_55.png']),
        );
      },
    );
  });
}
