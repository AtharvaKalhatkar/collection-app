import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:daily_collection_app/models/collection_model.dart';
import 'package:daily_collection_app/models/pending_bill_model.dart';
import 'package:daily_collection_app/models/user_model.dart';
import 'package:daily_collection_app/providers/auth_provider.dart';
import 'package:daily_collection_app/providers/collection_provider.dart';
import 'package:daily_collection_app/screens/add_pending_bill_screen.dart';
import 'package:daily_collection_app/screens/driver_dashboard_screen.dart';
import 'package:daily_collection_app/screens/pending_bills_list_screen.dart';
import 'package:daily_collection_app/services/bill_ocr_service.dart';
import 'package:daily_collection_app/services/supabase_service.dart';
import 'package:daily_collection_app/widgets/fullscreen_image_viewer.dart';
import 'package:daily_collection_app/widgets/pending_bill_photo_attach_sheet.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<(CollectionProvider, String, String)> createProviderWithShop() async {
    SharedPreferences.setMockInitialValues({
      'forced_clean_transactions_v5': true,
    });
    final provider = CollectionProvider();
    await provider.initialize();
    final route = await provider.addRoute(name: 'Chakan');
    final shop = await provider.addShop(
      name: 'Samruddhi Mart',
      routeId: route.id,
      routeName: route.name,
      mobileNumber: '9876543210',
      address: 'Chakan',
    );
    return (provider, route.id, shop.id);
  }

  Future<void> pumpAddBillScreen(
    WidgetTester tester, {
    required CollectionProvider provider,
    required String routeId,
    required String shopId,
  }) async {
    await tester.pumpWidget(
      ChangeNotifierProvider<CollectionProvider>.value(
        value: provider,
        child: MaterialApp(
          home: AddPendingBillScreen(
            initialRouteId: routeId,
            initialShopId: shopId,
            initialInvoiceDate: DateTime(2026, 12, 17),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('Chitti amount sits above Total Bill Amount and adds live into Total', (
    tester,
  ) async {
    final (provider, routeId, shopId) = await createProviderWithShop();
    await pumpAddBillScreen(
      tester,
      provider: provider,
      routeId: routeId,
      shopId: shopId,
    );

    final billField = find.byKey(const Key('add_bill_amount_field'));
    final chittiField = find.byKey(const Key('add_bill_chitti_field'));
    final totalDisplay = find.byKey(const Key('add_bill_total_display'));

    expect(billField, findsOneWidget);
    expect(chittiField, findsOneWidget);
    expect(totalDisplay, findsOneWidget);

    // Chitti field is positioned strictly above the Total Bill Amount card.
    expect(
      tester.getTopLeft(chittiField).dy,
      lessThan(tester.getTopLeft(totalDisplay).dy),
    );

    await tester.ensureVisible(chittiField);
    await tester.enterText(billField, '1200');
    await tester.pump();
    expect(
      find.descendant(of: totalDisplay, matching: find.text('₹1,200')),
      findsOneWidget,
    );

    await tester.enterText(chittiField, '350.50');
    await tester.pump();
    expect(
      find.descendant(of: totalDisplay, matching: find.text('₹1,550.50')),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: totalDisplay,
        matching: find.text('Bill ₹1,200 + Chitti ₹350.50'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('Saving bill with Bill + Chitti persists combined totalAmount', (
    tester,
  ) async {
    final (provider, routeId, shopId) = await createProviderWithShop();
    await pumpAddBillScreen(
      tester,
      provider: provider,
      routeId: routeId,
      shopId: shopId,
    );

    final billNoField = find.widgetWithText(TextFormField, 'e.g. PE-5042');
    await tester.ensureVisible(billNoField);
    await tester.enterText(billNoField, 'PE-901');
    await tester.pump();

    final deliveryDateBtn = find.text('Delivery Date *');
    await tester.ensureVisible(deliveryDateBtn);
    await tester.tap(deliveryDateBtn);
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.byKey(const Key('add_bill_amount_field')));
    await tester.enterText(find.byKey(const Key('add_bill_amount_field')), '2000');
    await tester.enterText(find.byKey(const Key('add_bill_chitti_field')), '450');
    await tester.pump();

    final saveBtn = find.text('Save Pending Bill');
    await tester.ensureVisible(saveBtn);
    await tester.tap(saveBtn);
    await tester.pumpAndSettle();

    final saved = provider.allPendingBills.where((b) => b.billNumber == 'PE-901').toList();
    expect(saved, hasLength(1));
    expect(saved.first.totalAmount, 2450.0);
  });

  testWidgets('Saving Chitti-only rough bill with empty Bill Amount succeeds', (
    tester,
  ) async {
    final (provider, routeId, shopId) = await createProviderWithShop();
    await pumpAddBillScreen(
      tester,
      provider: provider,
      routeId: routeId,
      shopId: shopId,
    );

    final billNoField = find.widgetWithText(TextFormField, 'e.g. PE-5042');
    await tester.ensureVisible(billNoField);
    await tester.enterText(billNoField, 'CH-102');
    await tester.pump();

    final deliveryDateBtn = find.text('Delivery Date *');
    await tester.ensureVisible(deliveryDateBtn);
    await tester.tap(deliveryDateBtn);
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.byKey(const Key('add_bill_chitti_field')));
    await tester.enterText(find.byKey(const Key('add_bill_chitti_field')), '375');
    await tester.pump();

    final saveBtn = find.text('Save Pending Bill');
    await tester.ensureVisible(saveBtn);
    await tester.tap(saveBtn);
    await tester.pumpAndSettle();

    final saved = provider.allPendingBills.where((b) => b.billNumber == 'CH-102').toList();
    expect(saved, hasLength(1));
    expect(saved.first.totalAmount, 375.0);
  });

  testWidgets('Rejects negative or invalid Chitti amount on validation', (
    tester,
  ) async {
    final (provider, routeId, shopId) = await createProviderWithShop();
    await pumpAddBillScreen(
      tester,
      provider: provider,
      routeId: routeId,
      shopId: shopId,
    );

    await tester.ensureVisible(find.byKey(const Key('add_bill_chitti_field')));
    await tester.enterText(find.byKey(const Key('add_bill_amount_field')), '500');
    await tester.enterText(find.byKey(const Key('add_bill_chitti_field')), '-50');
    await tester.pump();

    final saveBtn = find.text('Save Pending Bill');
    await tester.ensureVisible(saveBtn);
    await tester.tap(saveBtn);
    await tester.pump();

    expect(find.text('Please enter a valid chitti amount'), findsOneWidget);
    expect(provider.allPendingBills, isEmpty);
  });

  String samplePngBase64(int width, int height) {
    final image = img.Image(width: width, height: height);
    img.fill(image, color: img.ColorRgb8(240, 240, 240));
    return base64Encode(Uint8List.fromList(img.encodePng(image)));
  }

  testWidgets(
    'Stacked camera-only Upload Bill & Upload Chitti buttons remove file pickers, run AI only on first Bill photo, and save multiple Bill & Chitti photos',
    (tester) async {
      final (provider, routeId, shopId) = await createProviderWithShop();
      final chitti1 = samplePngBase64(30, 20);
      final bill1 = samplePngBase64(20, 30);
      final bill2 = samplePngBase64(24, 30);
      final chitti2 = samplePngBase64(30, 24);
      int ocrCalls = 0;
      String? lastOcrImage;
      int camStep = 0;

      await tester.pumpWidget(
        ChangeNotifierProvider<CollectionProvider>.value(
          value: provider,
          child: MaterialApp(
            home: AddPendingBillScreen(
              initialRouteId: routeId,
              initialShopId: shopId,
              initialInvoiceDate: DateTime(2026, 12, 18),
              cameraPickerOverride: () async {
                camStep++;
                return switch (camStep) {
                  1 => [chitti1],
                  2 => [bill1],
                  3 => [bill2],
                  _ => [chitti2],
                };
              },
              ocrExtractorOverride: (b64, shops) async {
                ocrCalls++;
                lastOcrImage = b64;
                return BillOcrResult(
                  success: true,
                  rawOcrText: 'Bill PE-881 Amt 2400',
                  billNumber: 'PE-881',
                  billDate: DateTime(2026, 12, 18),
                  amount: 2400.0,
                );
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // No file-upload buttons anywhere; Upload Bill sits above Upload Chitti.
      expect(find.text('Upload File'), findsNothing);
      expect(find.text('+ Chitti File'), findsNothing);
      expect(find.byKey(const Key('add_chitti_file_btn')), findsNothing);
      final uploadBillBtn = find.byKey(const Key('upload_bill_photo_btn'));
      final uploadChittiBtn = find.byKey(const Key('upload_chitti_photo_btn'));
      expect(uploadBillBtn, findsOneWidget);
      expect(uploadChittiBtn, findsOneWidget);
      expect(
        tester.getTopLeft(uploadBillBtn).dy,
        lessThan(tester.getTopLeft(uploadChittiBtn).dy),
      );

      // 1. Upload Chitti BEFORE any bill photo -> NO AI extraction
      await tester.tap(uploadChittiBtn);
      await tester.pumpAndSettle();
      expect(ocrCalls, equals(0));
      expect(find.text('Chitti (1)'), findsOneWidget);
      expect(find.byKey(const Key('chitti_attached_notice')), findsOneWidget);

      // 2. Upload FIRST Bill photo -> triggers AI extraction ONCE on bill1
      await tester.tap(uploadBillBtn);
      await tester.pumpAndSettle();
      expect(ocrCalls, equals(1));
      expect(lastOcrImage, equals(bill1));
      expect(find.text('Bill (1)'), findsOneWidget);
      expect(find.widgetWithText(TextFormField, 'PE-881'), findsOneWidget);
      // Let the extraction success SnackBar auto-dismiss before tapping lower button
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();

      // 3. Upload SECOND Bill photo -> NO AI extraction
      await tester.tap(uploadBillBtn);
      await tester.pumpAndSettle();
      expect(ocrCalls, equals(1));
      expect(find.text('Bill (2)'), findsOneWidget);

      // 4. Upload SECOND Chitti photo -> NO AI extraction, still no file buttons
      await tester.ensureVisible(uploadChittiBtn);
      await tester.tap(uploadChittiBtn);
      await tester.pumpAndSettle();
      expect(ocrCalls, equals(1));
      expect(find.text('Chitti (2)'), findsOneWidget);
      expect(find.text('+ Chitti File'), findsNothing);
      expect(find.text('Upload File'), findsNothing);
      expect(find.widgetWithText(TextFormField, 'PE-881'), findsOneWidget);

      // 5. Save bill -> all 4 Bill & Chitti photos preserved
      final deliveryDateBtn = find.text('Delivery Date *');
      await tester.ensureVisible(deliveryDateBtn);
      await tester.tap(deliveryDateBtn);
      await tester.pumpAndSettle();
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();

      final saveBtn = find.text('Save Pending Bill');
      await tester.ensureVisible(saveBtn);
      await tester.tap(saveBtn);
      await tester.pumpAndSettle();

      final saved = provider.allPendingBills
          .where((b) => b.billNumber == 'PE-881')
          .toList();
      expect(saved, hasLength(1));
      expect(saved.first.photosCount, equals(4));
      expect(saved.first.totalAmount, equals(2400.0));
    },
  );

  testWidgets(
    'FullScreenImageViewer rotates per page, zooms via buttons, double-tap and pinch, and stays overflow-free',
    (tester) async {
      tester.view.physicalSize = const Size(360, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final img1 = samplePngBase64(120, 80);
      final img2 = samplePngBase64(120, 80);

      await tester.pumpWidget(
        MaterialApp(
          home: FullScreenImageViewer(
            imagesBase64: [img1, img2],
            title: 'Bill No: P262706751',
            subtitle: '2 Photos Attached',
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('100%'), findsOneWidget);
      expect(tester.widget<RotatedBox>(find.byType(RotatedBox).first).quarterTurns, equals(0));

      // Rotate Right 90 deg -> quarterTurns == 1
      await tester.tap(find.byKey(const ValueKey('viewer_rotate_right_btn')));
      await tester.pumpAndSettle();
      expect(tester.widget<RotatedBox>(find.byType(RotatedBox).first).quarterTurns, equals(1));

      // Rotate Left 90 deg -> back to 0
      await tester.tap(find.byKey(const ValueKey('viewer_rotate_left_btn')));
      await tester.pumpAndSettle();
      expect(tester.widget<RotatedBox>(find.byType(RotatedBox).first).quarterTurns, equals(0));

      // Rotate via bottom Rotate button too -> quarterTurns == 1
      await tester.tap(find.byKey(const ValueKey('viewer_bottom_rotate_btn')));
      await tester.pumpAndSettle();
      expect(tester.widget<RotatedBox>(find.byType(RotatedBox).first).quarterTurns, equals(1));

      // Zoom in button -> 150%
      await tester.tap(find.byKey(const ValueKey('viewer_zoom_in_btn')));
      await tester.pumpAndSettle();
      expect(find.text('150%'), findsOneWidget);

      // Double-tap while zoomed -> smoothly resets to 100%
      final center = tester.getCenter(find.byType(PageView));
      await tester.tapAt(center);
      await tester.pump(kDoubleTapMinTime + const Duration(milliseconds: 20));
      await tester.tapAt(center);
      await tester.pumpAndSettle();
      expect(find.text('100%'), findsOneWidget);

      // Two-finger pinch out on PageView canvas -> zooms cleanly without PageView hijacking
      final g1 = await tester.startGesture(center.translate(-30, 0), pointer: 1);
      final g2 = await tester.startGesture(center.translate(30, 0), pointer: 2);
      await tester.pump();
      await g1.moveBy(const Offset(-60, 0));
      await g2.moveBy(const Offset(60, 0));
      await tester.pump();
      await g1.up();
      await g2.up();
      await tester.pumpAndSettle();
      expect(find.text('100%'), findsNothing);

      // Reset zoom via pill
      await tester.tap(find.byKey(const ValueKey('viewer_zoom_reset_btn')));
      await tester.pumpAndSettle();
      expect(find.text('100%'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Pending bill edit permission is strictly Super Admin, Akash, and Billing/Office only, and edits amount/no/photos in place',
    (tester) async {
      final users = UserModel.getInitialUsers();
      final superAdmin = users.firstWhere((u) => u.isSuperAdmin);
      final office = users.firstWhere((u) => u.isOffice);
      final akash = users.firstWhere((u) => u.isAkashUser);
      final atharva = users.firstWhere((u) => u.name == 'Atharva');
      final driver = users.firstWhere((u) => u.isDriver);
      final orderUser = users.firstWhere((u) => u.isOrder);
      final collectionOnly = UserModel(
        id: 'col_1',
        phone: '9000000099',
        name: 'Collector 1',
        role: UserRole.collection,
        password: 'p',
      );

      expect(superAdmin.canEditPendingBills, isTrue);
      expect(office.canEditPendingBills, isTrue);
      expect(akash.canEditPendingBills, isTrue);
      expect(atharva.canEditPendingBills, isFalse);
      expect(driver.canEditPendingBills, isFalse);
      expect(orderUser.canEditPendingBills, isFalse);
      expect(collectionOnly.canEditPendingBills, isFalse);

      SharedPreferences.setMockInitialValues({
        'forced_clean_transactions_v5': true,
        'app_users_cache_v1': jsonEncode([
          superAdmin.toJson(),
          office.toJson(),
          akash.toJson(),
          atharva.toJson(),
          driver.toJson(),
        ]),
        'current_logged_in_user_id_v1': atharva.id,
      });

      final auth = AuthProvider();
      await auth.initialize();
      final provider = CollectionProvider();
      await provider.initialize();
      addTearDown(provider.dispose);
      addTearDown(auth.dispose);

      final route = await provider.addRoute(name: 'Chakan');
      final shop = await provider.addShop(
        name: 'Samruddhi Mart',
        routeId: route.id,
        routeName: route.name,
        mobileNumber: '9876543210',
        address: 'Chakan',
      );
      final photo1 = samplePngBase64(24, 32);
      final bill = PendingBillModel(
        id: 'pb_edit_1',
        businessName: 'Purva Enterprises',
        routeId: route.id,
        routeName: route.name,
        shopId: shop.id,
        shopName: shop.name,
        invoiceDate: DateTime(2026, 12, 17),
        deliveryDate: DateTime(2026, 12, 18),
        billNumber: 'PE-101',
        totalAmount: 1000,
        photosBase64: [photo1],
      );
      await provider.addPendingBill(bill);

      // 1. Atharva (non-Akash salesman) must NOT see Edit button or Edit menu option.
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<AuthProvider>.value(value: auth),
            ChangeNotifierProvider<CollectionProvider>.value(value: provider),
          ],
          child: const MaterialApp(home: PendingBillsListScreen()),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('edit_pending_bill_btn_pb_edit_1')),
        findsNothing,
      );

      // 2. Switch to Akash -> Edit button IS visible & updates bill in place (no duplicate, clears photo when removed).
      await auth.login(akash.phone, akash.password);
      await tester.pumpAndSettle();
      final editBtn = find.byKey(
        const ValueKey('edit_pending_bill_btn_pb_edit_1'),
      );
      expect(editBtn, findsOneWidget);
      await tester.tap(editBtn);
      await tester.pumpAndSettle();

      expect(find.text('Edit Pending Bill'), findsOneWidget);
      expect(find.text('Update Pending Bill'), findsOneWidget);
      expect(find.widgetWithText(TextFormField, 'PE-101'), findsOneWidget);

      await tester.enterText(
        find.widgetWithText(TextFormField, 'PE-101'),
        'PE-101-REV',
      );
      await tester.ensureVisible(find.byKey(const Key('add_bill_amount_field')));
      await tester.enterText(
        find.byKey(const Key('add_bill_amount_field')),
        '1250',
      );
      await tester.enterText(
        find.byKey(const Key('add_bill_chitti_field')),
        '250',
      );
      await tester.ensureVisible(find.text('Clear'));
      await tester.tap(find.text('Clear'));
      await tester.pumpAndSettle();

      final updateBtn = find.text('Update Pending Bill');
      await tester.ensureVisible(updateBtn);
      await tester.tap(updateBtn);
      await tester.pumpAndSettle();

      expect(provider.allPendingBills, hasLength(1));
      final updated = provider.allPendingBills.first;
      expect(updated.id, equals('pb_edit_1'));
      expect(updated.billNumber, equals('PE-101-REV'));
      expect(updated.totalAmount, equals(1500.0));
      expect(updated.allPhotos, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'DriverDashboardScreen shows all bill & collection photos, opens FullScreenImageViewer on tap, and allows zoom & rotate',
    (tester) async {
      final driver = UserModel.getInitialUsers().firstWhere((u) => u.isDriver);
      final photoBill = samplePngBase64(60, 40);
      final photoChitti = samplePngBase64(40, 60);

      SharedPreferences.setMockInitialValues({
        'forced_clean_transactions_v5': true,
        'app_users_cache_v1': jsonEncode([driver.toJson()]),
        'current_logged_in_user_id_v1': driver.id,
      });

      final auth = AuthProvider();
      await auth.initialize();
      final provider = CollectionProvider();
      await provider.initialize();
      addTearDown(provider.dispose);
      addTearDown(auth.dispose);

      final route = await provider.addRoute(name: 'Chakan');
      final shop = await provider.addShop(
        name: 'Shree Saraswati Traders',
        routeId: route.id,
        routeName: route.name,
        mobileNumber: '9822001122',
        address: 'Chakan',
      );
      final bill = PendingBillModel(
        id: 'pb_drv_photo_1',
        businessName: 'Purva Enterprises',
        routeId: route.id,
        routeName: route.name,
        shopId: shop.id,
        shopName: shop.name,
        invoiceDate: DateTime(2026, 12, 18),
        deliveryDate: DateTime(2026, 12, 18),
        billNumber: 'P262706751',
        totalAmount: 4816,
        photosBase64: [photoBill],
      );
      await provider.addPendingBill(bill);
      // Attach second Chitti photo on matching collection record to verify driver merges all unique photos.
      await provider.addCollection(
        CollectionModel(
          id: 'col_drv_photo_1',
          businessName: 'Purva Enterprises',
          routeId: route.id,
          routeName: route.name,
          shopId: shop.id,
          shopName: shop.name,
          billNumber: 'P262706751',
          billAmount: 4816,
          collectedAmount: 0,
          balanceRemaining: 4816,
          paymentMode: PaymentMode.cash,
          salesmanName: 'Akash',
          photosBase64: [photoChitti],
        ),
      );
      await provider.dispatchBillsToDriver(bills: [bill], driver: driver);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<AuthProvider>.value(value: auth),
            ChangeNotifierProvider<CollectionProvider>.value(value: provider),
          ],
          child: const MaterialApp(home: DriverDashboardScreen()),
        ),
      );
      await tester.pumpAndSettle();

      // Thumbnail badge shows combined 2P count directly on the Driver card.
      final thumb = find.byKey(
        const ValueKey('driver_bill_photo_thumb_pb_drv_photo_1'),
      );
      expect(thumb, findsOneWidget);
      expect(find.text('2P'), findsOneWidget);

      // Tapping card opens Driver detail sheet showing BOTH photos tappable.
      await tester.tap(
        find.byKey(const ValueKey('driver_bill_card_pb_drv_photo_1')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Bill & Chitti Photos (2)'), findsOneWidget);
      final sheetPhoto2 = find.byKey(
        const ValueKey('driver_sheet_photo_pb_drv_photo_1_1'),
      );
      await tester.ensureVisible(sheetPhoto2);
      await tester.pumpAndSettle();

      // Tapping Photo #2 opens FullScreenImageViewer at 2/2 with working zoom & rotate.
      await tester.tap(sheetPhoto2);
      await tester.pumpAndSettle();
      expect(find.byType(FullScreenImageViewer), findsOneWidget);
      expect(find.text('2/2'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('viewer_zoom_in_btn')));
      await tester.pumpAndSettle();
      expect(find.text('150%'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Driver sees route pending bills uploaded under English/duplicate route IDs and auto-opens Route Pending when none dispatched',
    (tester) async {
      final baseDriver = UserModel.getInitialUsers().firstWhere(
        (u) => u.isDriver,
      );
      SharedPreferences.setMockInitialValues({
        'forced_clean_transactions_v5': true,
      });
      final provider = CollectionProvider();
      await provider.initialize();
      addTearDown(provider.dispose);

      final marathiRoute = await provider.addRoute(name: 'पाबळ रोड');
      final driver = baseDriver.copyWith(assignedRouteIds: [marathiRoute.id]);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('app_users_cache_v1', jsonEncode([driver.toJson()]));
      await prefs.setString('current_logged_in_user_id_v1', driver.id);
      final auth = AuthProvider();
      await auth.initialize();
      addTearDown(auth.dispose);

      final shop = await provider.addShop(
        name: 'Aditya Dairy & Kirana',
        routeId: marathiRoute.id,
        routeName: marathiRoute.name,
        mobileNumber: '9876543210',
        address: 'Market Yard Khed',
      );

      final bill1 = PendingBillModel(
        id: 'pb_m7215',
        businessName: 'Manas Sales',
        routeId: marathiRoute.id,
        routeName: 'पाबळ रोड',
        shopId: shop.id,
        shopName: shop.name,
        invoiceDate: DateTime(2026, 12, 11),
        deliveryDate: DateTime(2026, 12, 11),
        billNumber: 'M7215',
        totalAmount: 4081.0,
        status: 'pending',
      );
      final bill2 = PendingBillModel(
        id: 'pb_m2900',
        businessName: 'Manas Sales',
        routeId: 'old_pabal_english_route',
        routeName: 'Pabal Road',
        shopId: shop.id,
        shopName: shop.name,
        invoiceDate: DateTime(2026, 11, 13),
        deliveryDate: DateTime(2026, 11, 13),
        billNumber: 'M2900',
        totalAmount: 3332.0,
        collectedAmount: 1432.0,
        status: 'partial',
      );
      final otherBill = PendingBillModel(
        id: 'pb_other_chakan',
        businessName: 'Manas Sales',
        routeId: 'r_chakan_other',
        routeName: 'Chakan',
        shopId: 'shop_other',
        shopName: 'Other Store',
        invoiceDate: DateTime(2026, 12, 12),
        deliveryDate: DateTime(2026, 12, 12),
        billNumber: 'M9999',
        totalAmount: 1500.0,
        status: 'pending',
      );
      await provider.addPendingBill(bill1);
      await provider.addPendingBill(bill2);
      await provider.addPendingBill(otherBill);

      final routeBills = provider.getRoutePendingBillsForDriver(driver);
      expect(
        routeBills.map((b) => b.billNumber).toSet(),
        equals({'M7215', 'M2900'}),
      );
      expect(routeBills.any((b) => b.billNumber == 'M9999'), isFalse);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<AuthProvider>.value(value: auth),
            ChangeNotifierProvider<CollectionProvider>.value(value: provider),
          ],
          child: const MaterialApp(home: DriverDashboardScreen()),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Route Pending (2)'), findsOneWidget);
      expect(find.text('2 Route Pending'), findsOneWidget);
      expect(find.textContaining('M7215'), findsOneWidget);
      expect(find.textContaining('M2900'), findsOneWidget);
      expect(find.textContaining('M9999'), findsNothing);
    },
  );

  test(
    'SupabaseService.offloadPendingBillPhotos converts inline base64 to storage URLs cleanly',
    () async {
      final svc = SupabaseService();
      final uploaded = <String>[];
      svc.testPhotoUploader = (id, bytes) async {
        uploaded.add(id);
        return 'https://example.supabase.co/storage/v1/object/public/product-images/pending_bills/$id.jpg';
      };
      addTearDown(() => svc.testPhotoUploader = null);

      final bill = PendingBillModel(
        id: 'pb_offload_1',
        businessName: 'Manas Sales',
        routeId: 'r1',
        routeName: 'Pabal Road',
        shopId: 's1',
        shopName: 'Aditya Dairy',
        invoiceDate: DateTime(2026, 12, 11),
        deliveryDate: DateTime(2026, 12, 11),
        billNumber: 'M7215',
        totalAmount: 4081.0,
        photosBase64: [samplePngBase64(20, 20), samplePngBase64(24, 20)],
      );

      final offloaded = await svc.offloadPendingBillPhotos(bill);
      expect(uploaded, equals(['pending_pb_offload_1_0', 'pending_pb_offload_1_1']));
      expect(
        offloaded.allPhotos,
        everyElement(startsWith('https://example.supabase.co/')),
      );

      // Re-running offload on already-URL photos does NOT re-upload
      final second = await svc.offloadPendingBillPhotos(offloaded);
      expect(uploaded.length, equals(2));
      expect(second.allPhotos, equals(offloaded.allPhotos));
    },
  );

  testWidgets(
    'ERP bill promoted after delivery allows Collection & Driver to attach Signed Bill + Chitti photos without AI overwrite',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final users = UserModel.getInitialUsers();
      final atharva = users.firstWhere((u) => u.name == 'Atharva');
      final baseDriver = users.firstWhere((u) => u.isDriver);

      SharedPreferences.setMockInitialValues({
        'forced_clean_transactions_v5': true,
        'app_users_cache_v1': jsonEncode([
          atharva.toJson(),
          baseDriver.toJson(),
        ]),
        'current_logged_in_user_id_v1': atharva.id,
      });

      final auth = AuthProvider();
      await auth.initialize();
      final provider = CollectionProvider();
      await provider.initialize();
      addTearDown(provider.dispose);
      addTearDown(auth.dispose);

      final route = await provider.addRoute(name: 'Pabal Road');
      final assignedDriver = UserModel(
        id: baseDriver.id,
        phone: baseDriver.phone,
        name: baseDriver.name,
        role: UserRole.driver,
        password: baseDriver.password,
        assignedRouteIds: [route.id],
      );
      final shop = await provider.addShop(
        name: 'Shree Ganesh Super Market',
        routeId: route.id,
        routeName: route.name,
        mobileNumber: '9822005544',
        address: 'Pabal Road',
      );

      final erpBill = PendingBillModel(
        id: 'pb_sb_erp_1',
        businessName: 'Purva Enterprises',
        routeId: route.id,
        routeName: route.name,
        shopId: shop.id,
        shopName: shop.name,
        invoiceDate: DateTime(2026, 12, 19),
        deliveryDate: DateTime(2026, 12, 20),
        billNumber: 'ERP-701',
        totalAmount: 1850.0,
        status: 'awaiting_delivery',
      );
      await provider.addPendingBill(erpBill);

      // Assign to driver & complete delivery with no cash yet -> promoted to Pending for Collection & Driver
      await provider.dispatchBillsToDriver(
        bills: [erpBill],
        driver: assignedDriver,
      );
      await provider.markDeliveryPending(bill: erpBill, driver: assignedDriver);
      final promoted = provider.getPendingBillById('pb_sb_erp_1')!;
      expect(promoted.status, equals('pending'));
      expect(promoted.allPhotos, isEmpty);

      // Collection user (non-admin) sees Signed Bill / Chitti attach button, not amount Edit button
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<AuthProvider>.value(value: auth),
            ChangeNotifierProvider<CollectionProvider>.value(value: provider),
          ],
          child: const MaterialApp(home: PendingBillsListScreen()),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('edit_pending_bill_btn_pb_sb_erp_1')),
        findsNothing,
      );
      final attachListBtn = find.byKey(
        const ValueKey('attach_bill_chitti_photo_btn_pb_sb_erp_1'),
      );
      expect(attachListBtn, findsOneWidget);

      // Attach Signed Bill + Chitti directly via zero-OCR PendingBillPhotoAttachSheet
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<AuthProvider>.value(value: auth),
            ChangeNotifierProvider<CollectionProvider>.value(value: provider),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (ctx) => Center(
                  child: ElevatedButton(
                    key: const Key('open_attach_sheet_host_btn'),
                    onPressed: () {
                      PendingBillPhotoAttachSheet.show(
                        ctx,
                        bill: provider.getPendingBillById('pb_sb_erp_1')!,
                        cameraPickerOverride: () async => [
                          samplePngBase64(24, 24),
                        ],
                      );
                    },
                    child: const Text('Open'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('open_attach_sheet_host_btn')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('attach_sheet_signed_bill_btn')));
      await tester.pumpAndSettle();
      expect(find.text('Signed Bill (1)'), findsOneWidget);
      expect(find.text('Save Photos (1)'), findsOneWidget);

      await tester.tap(find.byKey(const Key('attach_sheet_chitti_btn')));
      await tester.pumpAndSettle();
      expect(find.text('Chitti (1)'), findsOneWidget);
      expect(find.text('Save Photos (2)'), findsOneWidget);

      await tester.tap(find.byKey(const Key('attach_sheet_save_btn')));
      await tester.pumpAndSettle();

      final saved = provider.getPendingBillById('pb_sb_erp_1')!;
      expect(saved.photosCount, equals(2));
      expect(saved.billNumber, equals('ERP-701'));
      expect(saved.totalAmount, equals(1850.0));

      // Driver dashboard Route Pending subtab also exposes attach photo button
      SharedPreferences.setMockInitialValues({
        'forced_clean_transactions_v5': true,
        'app_users_cache_v1': jsonEncode([assignedDriver.toJson()]),
        'current_logged_in_user_id_v1': assignedDriver.id,
      });
      final driverAuth = AuthProvider();
      await driverAuth.initialize();
      addTearDown(driverAuth.dispose);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<AuthProvider>.value(value: driverAuth),
            ChangeNotifierProvider<CollectionProvider>.value(value: provider),
          ],
          child: const MaterialApp(home: DriverDashboardScreen()),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('driver_subtab_route_pending')));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('driver_attach_photo_btn_pb_sb_erp_1')),
        findsOneWidget,
      );
    },
  );
}
