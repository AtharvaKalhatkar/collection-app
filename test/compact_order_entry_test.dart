import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:daily_collection_app/models/order_model.dart';
import 'package:daily_collection_app/models/shop_model.dart';
import 'package:daily_collection_app/providers/auth_provider.dart';
import 'package:daily_collection_app/providers/collection_provider.dart';
import 'package:daily_collection_app/screens/outlet_order_booking_screen.dart';
import 'package:daily_collection_app/services/order_catalog_service.dart';
import 'package:daily_collection_app/services/supabase_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late CollectionProvider provider;
  late AuthProvider auth;
  final sheet = find.byKey(const ValueKey('order_product_detail'));
  final photo = find.byKey(const ValueKey('order_detail_swipe_area'));
  Finder rows() => find.byWidgetPredicate(
    (w) =>
        w.key is ValueKey<String> &&
        (w.key! as ValueKey<String>).value.startsWith('order_compact_product_'),
  );
  Finder input(String kind) => find.byWidgetPredicate(
    (w) =>
        w is TextField &&
        w.key is ValueKey<String> &&
        (w.key! as ValueKey<String>).value.startsWith('modal_${kind}_input_'),
  );

  setUp(() async {
    SupabaseService.forceTestOffline = true;
    OrderCatalogService.setCustomProducts([]);
    OrderCatalogService.setHiddenProductIds([]);
    OrderCatalogService.setReservedOrderStock([]);
    SharedPreferences.setMockInitialValues({
      'app_sample_data_initialized_v1': true,
    });
    provider = CollectionProvider(autoInitialize: false);
    await provider.initialize();
    auth = AuthProvider();
    await auth.initialize();
    for (var i = 1; i <= 6; i++) {
      await provider.addCustomProduct(
        CatalogProduct(
          id: 'compact_demo_$i',
          name: 'Compact Demo Product $i',
          category: 'Groceries',
          subcategory: 'Food',
          company: 'Demo',
          firm: OrderCatalogService.purva,
          packing: '100g',
          mrp: 140,
          rate: 100,
          gstPercent: 18,
          unitsPerCase: 12,
          stock: 100,
          orderGroup: OrderCatalogService.ungroupedOrderGroupMarker,
        ),
      );
    }
  });
  tearDown(() {
    provider.dispose();
    auth.dispose();
    OrderCatalogService.setCustomProducts([]);
    OrderCatalogService.setHiddenProductIds([]);
  });

  Future<void> open(WidgetTester tester, Size size) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final font = File('/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf');
    if (font.existsSync()) {
      await (FontLoader('PreviewFont')..addFont(
            Future.value(ByteData.sublistView(font.readAsBytesSync())),
          ))
          .load();
    }
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: provider),
          ChangeNotifierProvider.value(value: auth),
        ],
        child: RepaintBoundary(
          key: const ValueKey('preview'),
          child: MaterialApp(
            theme: ThemeData(fontFamily: 'PreviewFont'),
            home: OutletOrderBookingScreen(
              shop: ShopModel(
                id: 'demo',
                name: 'Rahul Provision Stores',
                routeId: 'r',
                routeName: 'Chakan',
                mobileNumber: '',
                address: '',
              ),
              selectedDate: DateTime(2026, 12, 24),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('order_catalog_search_input')),
      'Compact Demo',
    );
    await tester.pumpAndSettle();
  }

  Future<void> capture(WidgetTester tester, String name) async {
    await tester.runAsync(() async {
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(const ValueKey('preview')),
      );
      final image = await boundary.toImage();
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      await File('/tmp/$name.png').writeAsBytes(bytes!.buffer.asUint8List());
      image.dispose();
    });
  }

  testWidgets(
    'mobile shows four complete rows and safely keeps entry while swiping',
    (tester) async {
      await open(tester, const Size(390, 844));
      final cartTop = tester
          .getTopLeft(find.byTooltip('Review & Submit Order'))
          .dy;
      final fullyVisible = rows().evaluate().where((e) {
        final box = e.renderObject! as RenderBox;
        return box.localToGlobal(Offset.zero).dy + box.size.height <= cartTop;
      }).length;
      expect(fullyVisible, greaterThanOrEqualTo(4));
      expect(find.byType(TextField), findsOneWidget);
      await capture(tester, 'compact-order-list');
      await tester.tap(rows().first);
      await tester.pumpAndSettle();
      final firstKey = tester.widget<TextField>(input('ut')).key;
      expect(
        tester
            .widget<IconButton>(
              find.byKey(const ValueKey('order_detail_previous')),
            )
            .onPressed,
        isNull,
      );
      await tester.enterText(input('ut'), '6');
      await tester.enterText(input('scheme'), '10');
      await tester.pumpAndSettle();
      expect(find.text('Net Rate 106.20'), findsOneWidget);
      expect(find.text('Total ₹637.20'), findsOneWidget);
      await capture(tester, 'compact-order-detail');

      await tester.tapAt(const Offset(8, 15));
      await tester.pumpAndSettle();
      expect(sheet, findsOneWidget);
      await tester.drag(photo, const Offset(0, 160));
      await tester.pumpAndSettle();
      expect(sheet, findsOneWidget);
      expect(tester.widget<TextField>(input('ut')).key, firstKey);
      await tester.drag(input('ut'), const Offset(-100, 0));
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(input('ut')).key, firstKey);
      await tester.drag(photo, const Offset(-200, 0));
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(input('ut')).key, isNot(firstKey));
      expect(
        tester.widget<TextField>(input('scheme')).controller!.text,
        isEmpty,
      );
      await tester.enterText(input('ut'), '2');
      await tester.drag(photo, const Offset(200, 0));
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(input('ut')).key, firstKey);
      expect(tester.widget<TextField>(input('ut')).controller!.text, '6');
      expect(tester.widget<TextField>(input('scheme')).controller!.text, '10');
      await tester.tap(find.byKey(const ValueKey('order_detail_close')));
      await tester.pumpAndSettle();
      expect(sheet, findsNothing);
      expect(find.textContaining('✓ 6 UT'), findsOneWidget);
      expect(find.textContaining('✓ 2 UT'), findsOneWidget);
      expect(
        provider.salesOrders,
        isEmpty,
        reason: 'Product entry must not submit an order',
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('small screen keyboard allows scrolling to total and Done', (
    tester,
  ) async {
    await open(tester, const Size(360, 740));
    await tester.tap(rows().first);
    await tester.pumpAndSettle();
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpAndSettle();
    await tester.ensureVisible(input('ut'));
    await tester.enterText(input('ut'), '3');
    await tester.pumpAndSettle();
    final done = find.byKey(const ValueKey('order_detail_done'));
    await tester.ensureVisible(done);
    await tester.pumpAndSettle();
    expect(tester.getBottomRight(done).dy, lessThanOrEqualTo(440));
    await tester.tap(done);
    await tester.pumpAndSettle();
    expect(sheet, findsNothing);
    expect(tester.takeException(), isNull);
  });
}
