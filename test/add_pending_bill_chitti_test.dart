import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:daily_collection_app/providers/collection_provider.dart';
import 'package:daily_collection_app/screens/add_pending_bill_screen.dart';
import 'package:daily_collection_app/services/bill_ocr_service.dart';
import 'package:daily_collection_app/widgets/fullscreen_image_viewer.dart';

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
    'Uploading main bill extracts via AI once, and adding Chitti/extra photo skips AI and saves both photos',
    (tester) async {
      final (provider, routeId, shopId) = await createProviderWithShop();
      final billPhoto = samplePngBase64(20, 30);
      final chittiPhoto = samplePngBase64(30, 20);
      int ocrCalls = 0;
      int pickStep = 0;

      await tester.pumpWidget(
        ChangeNotifierProvider<CollectionProvider>.value(
          value: provider,
          child: MaterialApp(
            home: AddPendingBillScreen(
              initialRouteId: routeId,
              initialShopId: shopId,
              initialInvoiceDate: DateTime(2026, 12, 18),
              galleryPickerOverride: () async {
                pickStep++;
                return pickStep == 1 ? billPhoto : chittiPhoto;
              },
              ocrExtractorOverride: (b64, shops) async {
                ocrCalls++;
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

      // 1. Upload initial main bill -> triggers AI extraction ONCE
      await tester.tap(find.text('Upload File'));
      await tester.pumpAndSettle();
      expect(ocrCalls, equals(1));
      expect(find.text('Bill (1)'), findsOneWidget);
      expect(find.widgetWithText(TextFormField, 'PE-881'), findsOneWidget);

      // 2. Upload 2nd photo (Chitti / extra bill) -> must NOT call AI again
      await tester.tap(find.byKey(const Key('add_chitti_file_btn')));
      await tester.pumpAndSettle();
      expect(ocrCalls, equals(1));
      expect(find.byKey(const Key('chitti_attached_notice')), findsOneWidget);
      expect(find.text('Chitti / 2'), findsOneWidget);
      expect(find.widgetWithText(TextFormField, 'PE-881'), findsOneWidget);

      // 3. Save bill -> both Bill & Chitti photos preserved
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
      expect(saved.first.photosCount, equals(2));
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
}
