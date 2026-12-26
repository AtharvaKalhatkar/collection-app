import 'dart:async';
import 'dart:convert';

import 'package:daily_collection_app/models/erp_billing_models.dart';
import 'package:daily_collection_app/models/route_model.dart';
import 'package:daily_collection_app/models/shop_model.dart';
import 'package:daily_collection_app/models/user_model.dart';
import 'package:daily_collection_app/providers/auth_provider.dart';
import 'package:daily_collection_app/providers/collection_provider.dart';
import 'package:daily_collection_app/screens/add_shop_screen.dart';
import 'package:daily_collection_app/screens/order_dashboard_screen.dart';
import 'package:daily_collection_app/services/gst_ocr_service.dart';
import 'package:daily_collection_app/services/name_transliteration_service.dart';
import 'package:daily_collection_app/services/store_photo_ocr_service.dart';
import 'package:daily_collection_app/services/supabase_service.dart';
import 'package:daily_collection_app/utils/marathi_search_helper.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SupabaseService.forceTestOffline = true;
    GstOcrService.testExtractor = null;
    StorePhotoOcrService.testExtractor = null;
    NameTransliterationService.testAiConverter = null;
    SharedPreferences.setMockInitialValues({
      'app_sample_data_initialized_v1': true,
    });
  });

  tearDown(() {
    GstOcrService.testExtractor = null;
    StorePhotoOcrService.testExtractor = null;
    NameTransliterationService.testAiConverter = null;
  });

  group('GST OCR Extraction & Parsing', () {
    test('extracts clean GSTIN, PAN, and state from text', () {
      final parsed = GstOcrService.parseGstinAndPanFromText(
        'Certificate of Registration\nRegistration Number : 27AABCU9603R1ZM\nLegal Name: Sai Kirana',
      );
      expect(parsed.gstin, '27AABCU9603R1ZM');
      expect(parsed.panNo, 'AABCU9603R');
      expect(parsed.state, 'Maharashtra');
    });

    test('handles spaced/hyphenated GSTIN and repairs OCR lookalikes', () {
      final spaced = GstOcrService.parseGstinAndPanFromText(
        'GSTIN/UIN: 27 - AABCU - 9603R - 1Z - M',
      );
      expect(spaced.gstin, '27AABCU9603R1ZM');
      expect(spaced.panNo, 'AABCU9603R');

      final noisy = GstOcrService.parseGstinAndPanFromText(
        'GST NO: 27AABCU96O3R12M',
      );
      expect(noisy.gstin, '27AABCU9603R1ZM');
      expect(noisy.panNo, 'AABCU9603R');
      expect(noisy.state, 'Maharashtra');
    });

    test('falls back to standalone PAN when GSTIN is absent', () {
      final panMatch = GstOcrService.parseGstinAndPanFromText(
        'Permanent Account Number: BDSPJ7659L',
      );
      expect(panMatch.gstin, isNull);
      expect(panMatch.panNo, 'BDSPJ7659L');
    });
  });

  group('Store Photo OCR Extraction', () {
    test(
      'picks store name from signboard OCR text and ignores phone/sponsor lines',
      () {
        expect(
          StorePhotoOcrService.pickStoreNameFromText(
            'Coca Cola\nSHREE GANESH KIRANA STORES\nMob: 9822012345\nGSTIN: 27AABCU9603R1ZM',
          ),
          'Shree Ganesh Kirana Stores',
        );
        expect(
          StorePhotoOcrService.pickStoreNameFromText(
            'साईकृपा सुपर मार्केट\n9850070556',
          ),
          'साईकृपा सुपर मार्केट',
        );
      },
    );
  });

  group('Bidirectional English <-> Marathi Name Transliteration', () {
    test('converts English outlet names into accurate Marathi Devanagari', () {
      expect(
        MarathiSearchHelper.toMarathiTransliteration(
          'Shree Sai Kirana & General Stores',
        ),
        'श्री साई किराणा अँड जनरल स्टोअर्स',
      );
      expect(
        MarathiSearchHelper.toMarathiTransliteration('Saikrupa Super Market'),
        'साईकृपा सुपर मार्केट',
      );
      expect(
        MarathiSearchHelper.toMarathiTransliteration(
          'New Mahalaxmi Provision Stores',
        ),
        'न्यू महालक्ष्मी प्रोव्हिजन स्टोअर्स',
      );
      expect(
        MarathiSearchHelper.toMarathiTransliteration('Balaji Traders'),
        'बालाजी ट्रेडर्स',
      );
      expect(
        MarathiSearchHelper.toMarathiTransliteration('G R Mart'),
        'जी आर मार्ट',
      );
      expect(
        MarathiSearchHelper.toMarathiTransliteration('Kalhatkar Agro Agencies'),
        'कल्हाटकर ॲग्रो एजन्सीज',
      );
    });

    test('converts Marathi outlet names into clean readable English', () {
      expect(
        MarathiSearchHelper.toEnglishDisplay(
          'श्री साई किराणा अँड जनरल स्टोअर्स',
        ),
        'Shree Sai Kirana & General Stores',
      );
      expect(
        MarathiSearchHelper.toEnglishDisplay('साईकृपा सुपर मार्केट'),
        'Saikrupa Super Market',
      );
      expect(
        MarathiSearchHelper.toEnglishDisplay('बालाजी ट्रेडर्स'),
        'Balaji Traders',
      );
    });
  });

  group('ShopModel GST Serialization', () {
    test('round-trips GST & PAN in toJson while keeping toSupabaseJson strict', () {
      final shop = ShopModel(
        id: 'shop_1',
        name: 'श्री साई किराणा',
        routeId: 'r1',
        routeName: 'Chakan',
        mobileNumber: '9822012345',
        address: 'Main Bazaar',
        isGstRegistered: true,
        gstin: '27aabcu9603r1zm',
        panNo: '',
        storePhoto:
            'https://purva-photos.kalhatkaratharva01.workers.dev/shops/shop_1.jpg',
      );

      final localJson = shop.toJson();
      expect(localJson['isGstRegistered'], isTrue);
      expect(localJson['gstin'], '27AABCU9603R1ZM');
      expect(
        localJson['storePhoto'],
        'https://purva-photos.kalhatkaratharva01.workers.dev/shops/shop_1.jpg',
      );

      final restored = ShopModel.fromJson(localJson);
      expect(restored.isGstRegistered, isTrue);
      expect(restored.gstin, '27AABCU9603R1ZM');
      expect(restored.panNo, 'AABCU9603R');
      expect(
        restored.storePhoto,
        'https://purva-photos.kalhatkaratharva01.workers.dev/shops/shop_1.jpg',
      );

      final supaJson = shop.toSupabaseJson();
      expect(supaJson.containsKey('isGstRegistered'), isFalse);
      expect(supaJson.containsKey('gstin'), isFalse);
      expect(supaJson.containsKey('panNo'), isFalse);
      expect(supaJson.containsKey('storePhoto'), isFalse);
      expect(supaJson.keys, hasLength(11));
    });
  });

  group('AddShopScreen GST + Photo OCR + Bidirectional Names', () {
    for (final failExtraction in [true, false]) {
      testWidgets(
        failExtraction
            ? 'failed store extraction preserves photo and allows manual save'
            : 'late store extraction preserves manual name corrections',
        (tester) async {
          tester.view.physicalSize = const Size(390, 844);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          final route = RouteModel(id: 'photo_route', name: 'Chakan');
          SharedPreferences.setMockInitialValues({
            'app_sample_data_initialized_v1': true,
            'app_routes_v1': [jsonEncode(route.toJson())],
            'app_shops_v1': <String>[],
          });
          final provider = CollectionProvider(autoInitialize: false);
          await provider.initialize();
          addTearDown(provider.dispose);
          final extraction = Completer<StorePhotoOcrResult>();
          StorePhotoOcrService.testExtractor = (_) => extraction.future;
          const photo =
              'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=';
          await tester.pumpWidget(
            ChangeNotifierProvider.value(
              value: provider,
              child: MaterialApp(
                home: AddShopScreen(
                  initialRouteId: route.id,
                  testStorePhotoCapturer: () async => photo,
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          final gallery = find.byKey(const ValueKey('shop_store_gallery_btn'));
          await tester.ensureVisible(gallery);
          await tester.tap(gallery);
          await tester.pump();
          expect(
            tester
                .widget<ElevatedButton>(
                  find.byKey(const ValueKey('shop_save_btn')),
                )
                .onPressed,
            isNull,
          );
          final name = find.byKey(const ValueKey('shop_marathi_name_field'));
          await tester.ensureVisible(name);
          await tester.enterText(name, 'My Corrected Store');
          if (failExtraction) {
            extraction.completeError(StateError('offline'));
          } else {
            extraction.complete(
              const StorePhotoOcrResult(
                success: true,
                storeNameEnglish: 'Wrong Store',
                storeNameMarathi: 'चुकीचे नाव',
              ),
            );
          }
          await tester.pumpAndSettle();
          expect(
            tester.widget<TextFormField>(name).controller!.text,
            'My Corrected Store',
          );
          expect(
            tester
                .widget<ElevatedButton>(
                  find.byKey(const ValueKey('shop_save_btn')),
                )
                .onPressed,
            isNotNull,
          );
          for (final entry in {
            'shop_mobile_field': '9822055555',
            'shop_address_field': 'Main Road',
          }.entries) {
            final field = find.byKey(ValueKey(entry.key));
            await tester.ensureVisible(field);
            await tester.enterText(field, entry.value);
          }
          await tester.tap(find.byKey(const ValueKey('shop_save_btn')));
          await tester.pumpAndSettle();
          expect(provider.allShops.single.name, 'My Corrected Store');
          expect(provider.allShops.single.storePhoto, photo);
          expect(tester.takeException(), isNull);
        },
      );
    }

    testWidgets(
      'hides GST fields for Unregistered, reveals & extracts GST+PAN via photo for Registered, auto-converts EN<->MR, and persists across reload',
      (tester) async {
        final route = RouteModel(id: 'r_chakan', name: 'चाकण');
        SharedPreferences.setMockInitialValues({
          'app_sample_data_initialized_v1': true,
          'app_routes_v1': [jsonEncode(route.toJson())],
          'app_shops_v1': <String>[],
        });

        final provider = CollectionProvider(autoInitialize: false);
        await provider.initialize();
        addTearDown(provider.dispose);

        GstOcrService.testExtractor = (_) async => const GstOcrResult(
          success: true,
          gstin: '27AABCU9603R1ZM',
          panNo: 'AABCU9603R',
          state: 'Maharashtra',
        );

        await tester.pumpWidget(
          ChangeNotifierProvider.value(
            value: provider,
            child: MaterialApp(
              home: AddShopScreen(
                initialRouteId: route.id,
                testPhotoCapturer: () async =>
                    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // 1. Default is Unregistered: GST No, Photo button, and PAN must be hidden
        expect(
          find.byKey(const ValueKey('shop_gst_unregistered_option')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('shop_gst_registered_option')),
          findsOneWidget,
        );
        expect(find.byKey(const ValueKey('shop_gstin_field')), findsNothing);
        expect(find.byKey(const ValueKey('shop_gst_photo_btn')), findsNothing);
        expect(find.byKey(const ValueKey('shop_pan_field')), findsNothing);

        // 2. Typing English name automatically fills correct Marathi above
        await tester.enterText(
          find.byKey(const ValueKey('shop_english_name_field')),
          'Shree Sai Kirana Stores',
        );
        await tester.pump();
        final marathiField = tester.widget<TextFormField>(
          find.byKey(const ValueKey('shop_marathi_name_field')),
        );
        expect(marathiField.controller!.text, 'श्री साई किराणा स्टोअर्स');

        // 3. Clearing English and typing Marathi automatically fills English below
        await tester.enterText(
          find.byKey(const ValueKey('shop_english_name_field')),
          '',
        );
        await tester.pump();
        await tester.enterText(
          find.byKey(const ValueKey('shop_marathi_name_field')),
          'बालाजी ट्रेडर्स',
        );
        await tester.pump();
        final englishField = tester.widget<TextFormField>(
          find.byKey(const ValueKey('shop_english_name_field')),
        );
        expect(englishField.controller!.text, 'Balaji Traders');

        // Switch back to English-typed name to verify end-to-end save with Marathi auto-fill
        await tester.enterText(
          find.byKey(const ValueKey('shop_marathi_name_field')),
          '',
        );
        await tester.pump();
        await tester.enterText(
          find.byKey(const ValueKey('shop_english_name_field')),
          'Saikrupa Super Market',
        );
        await tester.pump();
        expect(marathiField.controller!.text, 'साईकृपा सुपर मार्केट');

        await tester.enterText(
          find.byKey(const ValueKey('shop_mobile_field')),
          '9822012345',
        );
        await tester.enterText(
          find.byKey(const ValueKey('shop_address_field')),
          'Main Bazaar, Chakan',
        );

        // 4. Tap Registered -> GST Photo, GSTIN, and PAN appear
        await tester.ensureVisible(
          find.byKey(const ValueKey('shop_gst_registered_option')),
        );
        await tester.tap(
          find.byKey(const ValueKey('shop_gst_registered_option')),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('shop_gst_photo_btn')),
          findsOneWidget,
        );
        expect(find.byKey(const ValueKey('shop_gstin_field')), findsOneWidget);
        expect(find.byKey(const ValueKey('shop_pan_field')), findsOneWidget);

        // 5. Click GST Photo -> extracts GSTIN and PAN automatically
        await tester.ensureVisible(
          find.byKey(const ValueKey('shop_gst_photo_btn')),
        );
        await tester.tap(find.byKey(const ValueKey('shop_gst_photo_btn')));
        await tester.pumpAndSettle();

        final gstinField = tester.widget<TextFormField>(
          find.byKey(const ValueKey('shop_gstin_field')),
        );
        final panField = tester.widget<TextFormField>(
          find.byKey(const ValueKey('shop_pan_field')),
        );
        expect(gstinField.controller!.text, '27AABCU9603R1ZM');
        expect(panField.controller!.text, 'AABCU9603R');
        expect(find.textContaining('State: Maharashtra'), findsOneWidget);

        // 6. Save Outlet -> stores GST, PAN, Marathi name, and English alias
        await tester.tap(find.byKey(const ValueKey('shop_save_btn')));
        await tester.pumpAndSettle();

        expect(provider.allShops, hasLength(1));
        final saved = provider.allShops.first;
        expect(saved.name, 'साईकृपा सुपर मार्केट');
        expect(saved.isGstRegistered, isTrue);
        expect(saved.gstin, '27AABCU9603R1ZM');
        expect(saved.panNo, 'AABCU9603R');
        expect(
          provider.englishNameOverrideFor(saved.name),
          'Saikrupa Super Market',
        );

        // 7. Verify persistence across fresh provider reload
        final reloaded = CollectionProvider(autoInitialize: false);
        await reloaded.initialize();
        addTearDown(reloaded.dispose);
        expect(reloaded.allShops, hasLength(1));
        expect(reloaded.allShops.first.isGstRegistered, isTrue);
        expect(reloaded.allShops.first.gstin, '27AABCU9603R1ZM');
        expect(reloaded.allShops.first.panNo, 'AABCU9603R');

        // 8. Verify Sales Bill buyerGstin automatically uses outlet's GSTIN
        final bill = await reloaded.createSalesBill(
          SalesBillModel(
            id: 'sb_gst_check_1',
            billNumber: 'PE-001',
            firm: 'Purva Enterprises',
            routeId: route.id,
            routeName: route.name,
            shopId: saved.id,
            shopName: saved.name,
            billDate: DateTime(2026, 12, 24),
            items: const [
              ErpBillLineItem(
                productId: 'sku_1',
                productName: 'Test Item',
                unit: 'Pcs',
                unitsPerCase: 1,
                cases: 1,
                rate: 100,
                gstPercent: 5,
              ),
            ],
            subtotal: 100,
            totalGst: 5,
            grandTotal: 105,
            pendingBillId: 'pb_gst_check_1',
          ),
          deductStock: false,
        );
        expect(bill.buyerGstin, '27AABCU9603R1ZM');
      },
    );

    testWidgets(
      'Order Login Add Outlet button opens AddShopScreen with GST Registered/Unregistered toggle',
      (tester) async {
        final route = RouteModel(id: 'r_1', name: 'Chakan');
        final orderUser = UserModel(
          id: 'u_order_1',
          name: 'Order Staff',
          phone: 'order1',
          password: '123',
          role: UserRole.order,
          assignedRouteIds: [route.id],
          routeExpiresAt: UserModel.computeNext10PmExpiry(),
        );
        SharedPreferences.setMockInitialValues({
          'app_sample_data_initialized_v1': true,
          'app_routes_v1': [jsonEncode(route.toJson())],
          'app_shops_v1': <String>[],
        });

        final auth = AuthProvider();
        await auth.initialize();
        await auth.saveUser(orderUser);
        await auth.login(orderUser.phone, orderUser.password);
        final provider = CollectionProvider(autoInitialize: false);
        await provider.initialize();
        addTearDown(auth.dispose);
        addTearDown(provider.dispose);
        provider.setCurrentUser(orderUser);

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: auth),
              ChangeNotifierProvider.value(value: provider),
            ],
            child: const MaterialApp(home: OrderDashboardScreen()),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byIcon(Icons.add_business_outlined));
        await tester.pumpAndSettle();

        expect(find.text('Add Outlet'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('shop_gst_unregistered_option')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('shop_gst_registered_option')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'editing a Registered outlet to Unregistered clears GSTIN and PAN on save, and Registered requires valid GSTIN',
      (tester) async {
        final route = RouteModel(id: 'r_edit', name: 'आळंदी');
        final existing = ShopModel(
          id: 'shop_edit_1',
          name: 'बालाजी ट्रेडर्स',
          routeId: route.id,
          routeName: route.name,
          mobileNumber: '9822099999',
          address: 'Alandi Road',
          isGstRegistered: true,
          gstin: '27AABCU9603R1ZM',
          panNo: 'AABCU9603R',
        );
        SharedPreferences.setMockInitialValues({
          'app_sample_data_initialized_v1': true,
          'app_routes_v1': [jsonEncode(route.toJson())],
          'app_shops_v1': [jsonEncode(existing.toJson())],
        });

        final provider = CollectionProvider(autoInitialize: false);
        await provider.initialize();
        addTearDown(provider.dispose);

        await tester.pumpWidget(
          ChangeNotifierProvider.value(
            value: provider,
            child: MaterialApp(home: AddShopScreen(existingShop: existing)),
          ),
        );
        await tester.pumpAndSettle();

        // Pre-populated as Registered with GSTIN & PAN and auto-derived English
        expect(find.byKey(const ValueKey('shop_gstin_field')), findsOneWidget);
        expect(find.byKey(const ValueKey('shop_pan_field')), findsOneWidget);
        final gstCtrl = tester
            .widget<TextFormField>(
              find.byKey(const ValueKey('shop_gstin_field')),
            )
            .controller!;
        expect(gstCtrl.text, '27AABCU9603R1ZM');

        // Enter invalid GSTIN and attempt save -> validation blocks save
        await tester.enterText(
          find.byKey(const ValueKey('shop_gstin_field')),
          'INVALID123',
        );
        await tester.tap(find.byKey(const ValueKey('shop_save_btn')));
        await tester.pumpAndSettle();
        expect(
          find.textContaining('Enter valid 15-char GSTIN'),
          findsOneWidget,
        );

        // Switch to Unregistered -> GST & PAN fields disappear and saving clears GST
        await tester.ensureVisible(
          find.byKey(const ValueKey('shop_gst_unregistered_option')),
        );
        await tester.tap(
          find.byKey(const ValueKey('shop_gst_unregistered_option')),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('shop_gstin_field')), findsNothing);
        expect(find.byKey(const ValueKey('shop_pan_field')), findsNothing);

        await tester.tap(find.byKey(const ValueKey('shop_save_btn')));
        await tester.pumpAndSettle();

        final updated = provider.getShopById(existing.id)!;
        expect(updated.isGstRegistered, isFalse);
        expect(updated.gstin, isEmpty);
        expect(updated.panNo, isEmpty);
      },
    );

    testWidgets(
      'AI transliteration refinement updates target only when not manually overridden',
      (tester) async {
        final route = RouteModel(id: 'r_ai', name: 'चाकण');
        SharedPreferences.setMockInitialValues({
          'app_sample_data_initialized_v1': true,
          'app_routes_v1': [jsonEncode(route.toJson())],
          'app_shops_v1': <String>[],
        });

        final provider = CollectionProvider(autoInitialize: false);
        await provider.initialize();
        addTearDown(provider.dispose);

        NameTransliterationService.testAiConverter =
            ({required String text, required bool toMarathi}) async {
              if (toMarathi && text == 'Paradise Corner') {
                return 'पॅराडाईज कॉर्नर';
              }
              return null;
            };

        await tester.pumpWidget(
          ChangeNotifierProvider.value(
            value: provider,
            child: MaterialApp(home: AddShopScreen(initialRouteId: route.id)),
          ),
        );
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const ValueKey('shop_english_name_field')),
          'Paradise Corner',
        );
        await tester.pump(const Duration(milliseconds: 650));
        await tester.pumpAndSettle();

        final marathiCtrl = tester
            .widget<TextFormField>(
              find.byKey(const ValueKey('shop_marathi_name_field')),
            )
            .controller!;
        expect(marathiCtrl.text, 'पॅराडाईज कॉर्नर');
      },
    );

    testWidgets(
      'clicking Store Photo extracts store name in both Marathi and English and saves outlet',
      (tester) async {
        final route = RouteModel(id: 'r_store_photo', name: 'चाकण');
        SharedPreferences.setMockInitialValues({
          'app_sample_data_initialized_v1': true,
          'app_routes_v1': [jsonEncode(route.toJson())],
          'app_shops_v1': <String>[],
        });

        final provider = CollectionProvider(autoInitialize: false);
        await provider.initialize();
        addTearDown(provider.dispose);

        StorePhotoOcrService.testExtractor = (_) async =>
            const StorePhotoOcrResult(
              success: true,
              storeNameEnglish: 'Mahalaxmi Super Market',
              storeNameMarathi: 'महालक्ष्मी सुपर मार्केट',
            );

        await tester.pumpWidget(
          ChangeNotifierProvider.value(
            value: provider,
            child: MaterialApp(
              home: Builder(
                builder: (ctx) => Scaffold(
                  body: ElevatedButton(
                    onPressed: () {
                      Navigator.of(ctx).push(
                        MaterialPageRoute(
                          builder: (_) => AddShopScreen(
                            initialRouteId: route.id,
                            testStorePhotoCapturer: () async =>
                                'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
                          ),
                        ),
                      );
                    },
                    child: const Text('Open Add Outlet'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Open Add Outlet'));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('shop_store_photo_btn')),
          findsOneWidget,
        );
        await tester.ensureVisible(
          find.byKey(const ValueKey('shop_store_photo_btn')),
        );
        await tester.tap(find.byKey(const ValueKey('shop_store_photo_btn')));
        await tester.pumpAndSettle();

        final marathiField = tester.widget<TextFormField>(
          find.byKey(const ValueKey('shop_marathi_name_field')),
        );
        final englishField = tester.widget<TextFormField>(
          find.byKey(const ValueKey('shop_english_name_field')),
        );
        expect(marathiField.controller!.text, 'महालक्ष्मी सुपर मार्केट');
        expect(englishField.controller!.text, 'Mahalaxmi Super Market');

        await tester.enterText(
          find.byKey(const ValueKey('shop_mobile_field')),
          '9822055555',
        );
        await tester.enterText(
          find.byKey(const ValueKey('shop_address_field')),
          'Talegaon Chowk, Chakan',
        );
        await tester.tap(find.byKey(const ValueKey('shop_save_btn')));
        await tester.pumpAndSettle();

        expect(provider.allShops, hasLength(1));
        final savedShop = provider.allShops.first;
        expect(savedShop.name, 'महालक्ष्मी सुपर मार्केट');
        expect(savedShop.hasStorePhoto, isTrue);
        expect(savedShop.storePhoto, isNotEmpty);
        expect(
          provider.englishNameOverrideFor('महालक्ष्मी सुपर मार्केट'),
          'Mahalaxmi Super Market',
        );

        // Reload provider and confirm storePhoto persists across sessions
        final reloaded = CollectionProvider(autoInitialize: false);
        await reloaded.initialize();
        addTearDown(reloaded.dispose);
        expect(reloaded.allShops.first.hasStorePhoto, isTrue);
        expect(reloaded.allShops.first.storePhoto, savedShop.storePhoto);

        // Reopen Edit Outlet and confirm saved store photo is displayed
        await tester.pumpWidget(
          ChangeNotifierProvider.value(
            value: reloaded,
            child: MaterialApp(
              home: AddShopScreen(existingShop: reloaded.allShops.first),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.textContaining('Saved store photo'), findsOneWidget);
      },
    );

    testWidgets(
      'Order Login Outlet Info displays saved store photo and opens FullScreenImageViewer on tap',
      (tester) async {
        final route = RouteModel(id: 'r_view', name: 'चाकण');
        const sampleB64 =
            'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=';
        final shop = ShopModel(
          id: 's_photo_1',
          name: 'साईकृपा किराणा',
          routeId: route.id,
          routeName: route.name,
          mobileNumber: '9822012345',
          address: 'Main Road',
          storePhoto: sampleB64,
        );
        final orderUser = UserModel(
          id: 'u_order_view',
          name: 'Order Staff',
          phone: 'order1',
          password: '123',
          role: UserRole.order,
          assignedRouteIds: [route.id],
          routeExpiresAt: UserModel.computeNext10PmExpiry(),
        );
        SharedPreferences.setMockInitialValues({
          'app_sample_data_initialized_v1': true,
          'app_routes_v1': [jsonEncode(route.toJson())],
          'app_shops_v1': [jsonEncode(shop.toJson())],
        });

        final auth = AuthProvider();
        await auth.initialize();
        await auth.saveUser(orderUser);
        await auth.login(orderUser.phone, orderUser.password);
        final provider = CollectionProvider(autoInitialize: false);
        await provider.initialize();
        addTearDown(auth.dispose);
        addTearDown(provider.dispose);
        provider.setCurrentUser(orderUser);

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: auth),
              ChangeNotifierProvider.value(value: provider),
            ],
            child: const MaterialApp(home: OrderDashboardScreen()),
          ),
        );
        await tester.pumpAndSettle();

        // Open Outlet Info (i)
        await tester.tap(find.byIcon(Icons.info_outline_rounded));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('outlet_info_store_photo')),
          findsOneWidget,
        );
        await tester.tap(find.byKey(const ValueKey('outlet_info_store_photo')));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('viewer_rotate_left_btn')),
          findsOneWidget,
        );
        expect(find.text('साईकृपा किराणा'), findsOneWidget);
      },
    );

    test(
      'offloads store photo to cloud URL via SupabaseService.uploadShopPhoto when available',
      () async {
        final route = RouteModel(id: 'r_r2', name: 'Chakan');
        SharedPreferences.setMockInitialValues({
          'app_sample_data_initialized_v1': true,
          'app_routes_v1': [jsonEncode(route.toJson())],
          'app_shops_v1': <String>[],
        });

        final supabase = SupabaseService.forTesting();
        supabase.testPhotoUploader = (id, bytes) async =>
            'https://purva-photos.kalhatkaratharva01.workers.dev/shops/$id.jpg';
        final provider = CollectionProvider(
          supabase: supabase,
          autoInitialize: false,
        );
        await provider.initialize();
        addTearDown(provider.dispose);

        const sampleB64 =
            'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=';
        final saved = await provider.addShop(
          name: 'साईकृपा स्टोअर्स',
          routeId: route.id,
          routeName: route.name,
          mobileNumber: '9822012345',
          address: 'Chakan',
          storePhoto: sampleB64,
        );

        expect(
          saved.storePhoto,
          startsWith(
            'https://purva-photos.kalhatkaratharva01.workers.dev/shops/shop_',
          ),
        );
      },
    );
  });
}
