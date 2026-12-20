import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as img;
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:daily_collection_app/models/collection_model.dart';
import 'package:daily_collection_app/models/pending_bill_model.dart';
import 'package:daily_collection_app/providers/auth_provider.dart';
import 'package:daily_collection_app/providers/collection_provider.dart';
import 'package:daily_collection_app/screens/collections_list_screen.dart';
import 'package:daily_collection_app/screens/make_collection_screen.dart';
import 'package:daily_collection_app/services/location_tracking_service.dart';
import 'package:daily_collection_app/services/r2_storage_service.dart';
import 'package:daily_collection_app/services/supabase_service.dart';
import 'package:daily_collection_app/utils/shop_proximity_helper.dart';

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

    test(
      'recordCollectionForPendingBill deletes R2 photo only after final full payment, not partial payment',
      () async {
        SharedPreferences.setMockInitialValues({
          'forced_clean_transactions_v5': true,
        });
        final deletedKeys = <String>[];
        final uploadedKeys = <String>[];
        final mockR2 = R2StorageService(
          httpClient: MockClient((req) async {
            final key = req.url.path.substring(1);
            if (req.method == 'PUT') {
              uploadedKeys.add(key);
              return http.Response(
                jsonEncode({
                  'ok': true,
                  'key': key,
                  'url': '${R2StorageService.workerBaseUrl}/$key?v=1',
                }),
                200,
              );
            }
            if (req.method == 'DELETE') {
              deletedKeys.add(key);
              return http.Response(jsonEncode({'ok': true}), 200);
            }
            return http.Response('ok', 200);
          }),
        );

        final svc = SupabaseService();
        svc.testR2Storage = mockR2;
        addTearDown(() => svc.testR2Storage = null);

        final provider = CollectionProvider();
        await provider.initialize();
        final route = await provider.addRoute(name: 'Chakan');
        final shop = await provider.addShop(
          name: 'Laxmi Kirana',
          routeId: route.id,
          routeName: route.name,
          mobileNumber: '9881000010',
          address: 'Main Road',
        );

        final photo1 = base64Encode(_sampleJpgBytes(24, 24));
        final bill = PendingBillModel(
          id: 'pb_settle_r2',
          businessName: 'Purva Enterprises',
          routeId: route.id,
          routeName: route.name,
          shopId: shop.id,
          shopName: shop.name,
          invoiceDate: DateTime(2026, 12, 19),
          deliveryDate: DateTime(2026, 12, 19),
          billNumber: 'PE9001',
          totalAmount: 1000,
          photosBase64: [photo1],
        );
        final saved = await provider.addPendingBill(bill);
        expect(uploadedKeys.length, equals(1));
        expect(R2StorageService.isR2Url(saved.allPhotos.first), isTrue);

        // 1. Partial collection (₹400 of ₹1000) keeps R2 photo intact!
        await provider.recordCollectionForPendingBill(
          pendingBill: saved,
          collectedAmount: 400,
          paymentMode: PaymentMode.cash,
          collectionDate: DateTime(2026, 12, 19),
        );
        expect(deletedKeys, isEmpty);
        final afterPartial = provider.getPendingBillById(saved.id)!;
        expect(afterPartial.status, equals('partial'));
        expect(afterPartial.hasPhoto, isTrue);

        // 2. Final collection (₹600 remaining) settles bill AND deletes R2 photo!
        await provider.recordCollectionForPendingBill(
          pendingBill: afterPartial,
          collectedAmount: 600,
          paymentMode: PaymentMode.upi,
          collectionDate: DateTime(2026, 12, 19),
        );
        final afterFull = provider.getPendingBillById(saved.id)!;
        expect(afterFull.isPaid, isTrue);
        expect(afterFull.hasPhoto, isFalse);
        expect(deletedKeys, equals([uploadedKeys.first]));
        expect(
          provider.collections.every((c) => !c.hasPhoto),
          isTrue,
          reason: 'Settled bill collections must purge photos too',
        );
      },
    );
  });

  group('Collection 50m proximity sorting & light green UI', () {
    testWidgets(
      'MakeCollectionScreen and CollectionsListScreen float <=50m outlets to top in slight green',
      (WidgetTester tester) async {
        SharedPreferences.setMockInitialValues({
          'forced_clean_transactions_v5': true,
        });
        LocationTrackingService().setMockLivePosition(null, null);
        addTearDown(() => LocationTrackingService().setMockLivePosition(null, null));

        final provider = CollectionProvider();
        await provider.initialize();
        final r1 = await provider.addRoute(name: 'Beat A');
        final r2 = await provider.addRoute(name: 'Beat B');

        final farShop = await provider.addShop(
          name: 'Far Horizon Store',
          routeId: r1.id,
          routeName: r1.name,
          mobileNumber: '9881000011',
          address: 'Far Road',
          latitude: 18.8500,
          longitude: 73.8800,
        );
        final nearShop = await provider.addShop(
          name: 'Near Chowk Mart',
          routeId: r2.id,
          routeName: r2.name,
          mobileNumber: '9881000012',
          address: 'Market Chowk',
          latitude: 18.86535,
          longitude: 73.89800,
        );

        final today = DateTime.now();
        final now = DateTime(today.year, today.month, today.day, 10, 0);
        await provider.addPendingBill(
          PendingBillModel(
            id: 'pb_far_col',
            businessName: 'Purva Enterprises',
            routeId: r1.id,
            routeName: r1.name,
            shopId: farShop.id,
            shopName: farShop.name,
            invoiceDate: now,
            deliveryDate: now,
            billNumber: 'INV-FAR',
            totalAmount: 2000,
          ),
        );
        await provider.addPendingBill(
          PendingBillModel(
            id: 'pb_near_col',
            businessName: 'Manas Sales',
            routeId: r2.id,
            routeName: r2.name,
            shopId: nearShop.id,
            shopName: nearShop.name,
            invoiceDate: now,
            deliveryDate: now,
            billNumber: 'INV-NEAR',
            totalAmount: 3500,
          ),
        );
        await provider.addCollection(
          CollectionModel(
            id: 'col_far',
            businessName: 'Purva Enterprises',
            shopId: farShop.id,
            shopName: farShop.name,
            routeId: r1.id,
            routeName: r1.name,
            billNumber: 'INV-FAR',
            billAmount: 2000,
            collectedAmount: 500,
            balanceRemaining: 1500,
            paymentMode: PaymentMode.cash,
            salesmanName: 'Akash',
            collectedAt: now,
            billDate: now,
          ),
          syncPendingBill: false,
        );
        await provider.addCollection(
          CollectionModel(
            id: 'col_near',
            businessName: 'Manas Sales',
            shopId: nearShop.id,
            shopName: nearShop.name,
            routeId: r2.id,
            routeName: r2.name,
            billNumber: 'INV-NEAR',
            billAmount: 3500,
            collectedAmount: 1000,
            balanceRemaining: 2500,
            paymentMode: PaymentMode.cash,
            salesmanName: 'Akash',
            collectedAt: now.subtract(const Duration(minutes: 10)),
            billDate: now,
          ),
          syncPendingBill: false,
        );

        // GPS inside 50m of nearShop (18.86545, 73.89805 is ~12m away)
        LocationTrackingService().setMockLivePosition(18.86545, 73.89805);

        final auth = AuthProvider();
        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider<AuthProvider>.value(value: auth),
              ChangeNotifierProvider<CollectionProvider>.value(value: provider),
            ],
            child: const MaterialApp(home: MakeCollectionScreen()),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.textContaining('NEARBY OUTLETS WITHIN 50 M'), findsOneWidget);
        expect(find.text('Near Chowk Mart'), findsOneWidget);

        // Now verify CollectionsListScreen (Ledger + Invoices tabs) floats <=50m outlet on top in light green
        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider<AuthProvider>.value(value: auth),
              ChangeNotifierProvider<CollectionProvider>.value(value: provider),
            ],
            child: const MaterialApp(home: CollectionsListScreen()),
          ),
        );
        await tester.pumpAndSettle();

        final nearCard = tester.widget<Card>(
          find.byKey(const ValueKey('ledger_card_col_near')),
        );
        final farCard = tester.widget<Card>(
          find.byKey(const ValueKey('ledger_card_col_far')),
        );
        expect(nearCard.color, equals(ShopProximityHelper.nearbyFillColor));
        expect(farCard.color, isNull);
        expect(
          tester.getTopLeft(find.byKey(const ValueKey('ledger_card_col_near'))).dy,
          lessThan(
            tester
                .getTopLeft(find.byKey(const ValueKey('ledger_card_col_far')))
                .dy,
          ),
        );
      },
    );
  });

  group('MakeCollectionScreen partial payment & live remaining due', () {
    testWidgets(
      'Entering 200 on a 402 bill updates live due to 202 and saves 200 (not 402)',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(412, 915);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        SharedPreferences.setMockInitialValues({
          'forced_clean_transactions_v5': true,
        });
        LocationTrackingService().setMockLivePosition(null, null);
        addTearDown(
          () => LocationTrackingService().setMockLivePosition(null, null),
        );

        final provider = CollectionProvider();
        await provider.initialize();
        addTearDown(provider.dispose);
        final route = await provider.addRoute(name: 'Pabal Road');
        final shop = await provider.addShop(
          name: 'श्री साई मेडिकल',
          routeId: route.id,
          routeName: route.name,
          mobileNumber: '9822001234',
          address: 'Main Chowk',
        );
        final now = DateTime(2026, 12, 11);
        final bill = PendingBillModel(
          id: 'pb_sai_402',
          businessName: 'Purva Enterprises',
          routeId: route.id,
          routeName: route.name,
          shopId: shop.id,
          shopName: shop.name,
          invoiceDate: now,
          deliveryDate: DateTime(2026, 12, 14),
          billNumber: 'P',
          totalAmount: 402,
        );
        await provider.addPendingBill(bill);

        final auth = AuthProvider();
        await auth.initialize();
        addTearDown(auth.dispose);

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider<AuthProvider>.value(value: auth),
              ChangeNotifierProvider<CollectionProvider>.value(value: provider),
            ],
            child: MaterialApp(
              home: MakeCollectionScreen(
                initialBusiness: bill.businessName,
                initialRouteId: bill.routeId,
                initialPendingBillId: bill.id,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Prefilled with 402, remaining due starts at ₹0
        final amountField = find.byKey(
          const ValueKey('make_coll_amount_input'),
        );
        expect(
          tester.widget<TextFormField>(amountField).controller?.text,
          '402',
        );
        expect(
          tester
              .widget<Text>(
                find.byKey(const ValueKey('make_coll_remaining_due_text')),
              )
              .data,
          '₹0',
        );

        // Clear and enter 200, then select UPI mode -> live Remaining Due becomes ₹202
        final clearBtnFinder = find.byKey(
          const ValueKey('make_coll_clear_amount_btn'),
        );
        await tester.ensureVisible(clearBtnFinder);
        await tester.pumpAndSettle();
        await tester.tap(clearBtnFinder);
        await tester.pumpAndSettle();
        await tester.ensureVisible(amountField);
        await tester.pumpAndSettle();
        await tester.enterText(amountField, '200');
        await tester.pumpAndSettle();

        final upiFinder = find.text('UPI');
        await tester.ensureVisible(upiFinder);
        await tester.pumpAndSettle();
        await tester.tap(upiFinder);
        await tester.pumpAndSettle();

        expect(
          tester.widget<TextFormField>(amountField).controller?.text,
          '200',
        );
        expect(find.textContaining('Partial Payment (UPI)'), findsOneWidget);
        expect(
          tester
              .widget<Text>(
                find.byKey(const ValueKey('make_coll_remaining_due_text')),
              )
              .data,
          '₹202',
        );
        expect(find.text('Save Collection (₹200)'), findsOneWidget);

        // Save directly via primary button (scroll into view if bank card expanded)
        final saveBtn = find.byKey(const ValueKey('make_coll_save_btn'));
        await tester.ensureVisible(saveBtn);
        await tester.pumpAndSettle();
        await tester.tap(saveBtn);
        await tester.pumpAndSettle();

        // Close confirmation receipt sheet if open
        if (find.text('Done / Skip').evaluate().isNotEmpty) {
          await tester.tap(find.text('Done / Skip'));
          await tester.pumpAndSettle();
        }

        // Verify saved collection and remaining pending balance
        expect(provider.collections.length, equals(1));
        final savedCol = provider.collections.first;
        expect(savedCol.billNumber, equals('P'));
        expect(savedCol.billAmount, equals(402.0));
        expect(savedCol.collectedAmount, equals(200.0));
        expect(savedCol.balanceRemaining, equals(202.0));
        expect(savedCol.paymentMode, equals(PaymentMode.upi));

        final updatedBill = provider.getPendingBillById(bill.id)!;
        expect(updatedBill.collectedAmount, equals(200.0));
        expect(updatedBill.balanceDue, equals(202.0));
        expect(updatedBill.status, equals('partial'));
        expect(updatedBill.isPaid, isFalse);
      },
    );

    testWidgets(
      'Split Payment carries entered partial amount (200) and selected mode (UPI) from MakeCollectionScreen',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(412, 915);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        SharedPreferences.setMockInitialValues({
          'forced_clean_transactions_v5': true,
        });
        LocationTrackingService().setMockLivePosition(null, null);
        addTearDown(
          () => LocationTrackingService().setMockLivePosition(null, null),
        );

        final provider = CollectionProvider();
        await provider.initialize();
        addTearDown(provider.dispose);
        final route = await provider.addRoute(name: 'Pabal Road');
        final shop = await provider.addShop(
          name: 'Shree Sai Medical',
          routeId: route.id,
          routeName: route.name,
          mobileNumber: '9822001234',
          address: 'Main Chowk',
        );
        final now = DateTime(2026, 12, 11);
        final bill = PendingBillModel(
          id: 'pb_sai_split_402',
          businessName: 'Purva Enterprises',
          routeId: route.id,
          routeName: route.name,
          shopId: shop.id,
          shopName: shop.name,
          invoiceDate: now,
          deliveryDate: DateTime(2026, 12, 14),
          billNumber: 'P',
          totalAmount: 402,
        );
        await provider.addPendingBill(bill);

        final auth = AuthProvider();
        await auth.initialize();
        addTearDown(auth.dispose);

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider<AuthProvider>.value(value: auth),
              ChangeNotifierProvider<CollectionProvider>.value(value: provider),
            ],
            child: MaterialApp(
              home: MakeCollectionScreen(
                initialBusiness: bill.businessName,
                initialRouteId: bill.routeId,
                initialPendingBillId: bill.id,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final amountField = find.byKey(
          const ValueKey('make_coll_amount_input'),
        );
        await tester.enterText(amountField, '200');
        await tester.pumpAndSettle();

        final upiFinder = find.text('UPI');
        await tester.ensureVisible(upiFinder);
        await tester.pumpAndSettle();
        await tester.tap(upiFinder);
        await tester.pumpAndSettle();

        final splitBtn = find.byKey(const ValueKey('make_coll_split_btn'));
        await tester.ensureVisible(splitBtn);
        await tester.pumpAndSettle();
        await tester.tap(splitBtn);
        await tester.pumpAndSettle();

        final splitUpiField = find.byKey(const ValueKey('split_upi_input'));
        expect(splitUpiField, findsOneWidget);
        expect(
          tester.widget<TextField>(splitUpiField).controller?.text,
          '200',
        );
        final splitCashField = find.byKey(const ValueKey('split_cash_input'));
        expect(
          tester.widget<TextField>(splitCashField).controller?.text,
          isEmpty,
        );

        final submitSplitBtn = find.byKey(
          const ValueKey('split_payment_submit_btn'),
        );
        await tester.ensureVisible(submitSplitBtn);
        await tester.pumpAndSettle();
        await tester.tap(submitSplitBtn);
        await tester.pumpAndSettle();

        if (find.text('Done / Skip').evaluate().isNotEmpty) {
          await tester.tap(find.text('Done / Skip'));
          await tester.pumpAndSettle();
        }

        expect(provider.collections.length, equals(1));
        final savedCol = provider.collections.first;
        expect(savedCol.collectedAmount, equals(200.0));
        expect(savedCol.balanceRemaining, equals(202.0));
        expect(savedCol.paymentMode, equals(PaymentMode.upi));

        final updatedBill = provider.getPendingBillById(bill.id)!;
        expect(updatedBill.collectedAmount, equals(200.0));
        expect(updatedBill.balanceDue, equals(202.0));
        expect(updatedBill.status, equals('partial'));
      },
    );
  });
}
