import 'dart:async';
import 'dart:convert';

import 'package:daily_collection_app/models/erp_billing_models.dart';
import 'package:daily_collection_app/models/order_model.dart';
import 'package:daily_collection_app/models/shop_model.dart';
import 'package:daily_collection_app/providers/auth_provider.dart';
import 'package:daily_collection_app/providers/collection_provider.dart';
import 'package:daily_collection_app/services/order_catalog_service.dart';
import 'package:daily_collection_app/services/storage_service.dart';
import 'package:daily_collection_app/services/supabase_service.dart';
import 'package:daily_collection_app/widgets/erp_sales_invoice_builder.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const productId = 'rate_memory_bulb';
const firm = OrderCatalogService.purva;
final date = DateTime(2026, 12, 21);
final shop = ShopModel(
  id: 'rate_shop',
  name: 'Rate Test Store',
  address: '',
  mobileNumber: '',
  routeId: 'rate_route',
  routeName: 'Rate Route',
);
ErpBillLineItem line(double rate, {int units = 2, String? variant}) =>
    ErpBillLineItem(
      productId: productId,
      productName: 'Rate Memory Bulb',
      company: 'Rate Test',
      category: 'Lighting',
      unitsPerCase: 10,
      units: units,
      rate: rate,
      variantLabel: variant,
    );
SalesBillModel bill(String id, List<ErpBillLineItem> items) => SalesBillModel(
  id: id,
  billNumber: id,
  firm: firm,
  routeId: shop.routeId,
  routeName: shop.routeName,
  shopId: shop.id,
  shopName: shop.name,
  billDate: date,
  items: items,
  subtotal: items.fold(0.0, (s, i) => s + i.taxableAmount),
  totalGst: items.fold(0.0, (s, i) => s + i.gstAmount),
  grandTotal: items.fold(0.0, (s, i) => s + i.taxableAmount + i.gstAmount),
  pendingBillId: 'pending_$id',
);
CatalogProduct get product => OrderCatalogService.findProductById(productId)!;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late CollectionProvider provider;
  setUp(() async {
    SupabaseService.forceTestOffline = true;
    SharedPreferences.setMockInitialValues({
      'app_sample_data_initialized_v1': true,
      'app_shops_v1': [jsonEncode(shop.toJson())],
    });
    OrderCatalogService.setCustomProducts([]);
    OrderCatalogService.setReservedOrderStock([]);
    provider = CollectionProvider(autoInitialize: false);
    await provider.initialize();
    await provider.addCustomProduct(
      const CatalogProduct(
        id: productId,
        name: 'Rate Memory Bulb',
        company: 'Rate Test',
        category: 'Lighting',
        firm: firm,
        unitsPerCase: 10,
        rate: 80,
        purchaseRate: 50,
        mrp: 150,
        stock: 100,
      ),
    );
  });
  tearDown(() => provider.dispose());

  test(
    'changed bill rate stays on that bill only and never overwrites system catalog rate',
    () async {
      final item = line(90.1234).copyWith(discountPercent: 10, gstPercent: 18);
      final saved = await provider.createSalesBill(
        bill('new', [item]),
        saleRateUpdateItemKeys: {item.itemKey},
      );
      expect(saved.items.single.rate, 90.1234);
      expect(product.rate, 80);
      expect(product.purchaseRate, 50);
      expect(product.mrp, 150);
      expect(product.stock, 98);

      final stored = (await StorageService().loadCustomProducts()).singleWhere(
        (p) => p.id == productId,
      );
      expect(stored.rate, 80);

      final reopened = CollectionProvider(autoInitialize: false);
      await reopened.initialize();
      expect(product.rate, 80);
      reopened.dispose();
    },
  );

  test(
    'editing a bill rate updates only that invoice while preserving system rate & pending total',
    () async {
      final saved = await provider.createSalesBill(bill('edit', [line(80)]));
      final item = line(95);
      final updated = await provider.updateSalesBill(
        existingBill: saved,
        updatedDraft: saved.copyWith(
          items: [item],
          subtotal: 190,
          grandTotal: 190,
        ),
        saleRateUpdateItemKeys: {item.itemKey},
      );
      expect(updated.items.single.rate, 95);
      expect(product.rate, 80);
      expect(product.stock, 98);
      expect(
        provider.getPendingBillById(saved.pendingBillId)!.totalAmount,
        190,
      );
    },
  );

  test('variant & order conversion rate tweaks keep system rates intact', () async {
    await provider.addCustomProduct(
      product.copyWith(
        variants: const [
          ProductPackVariant(
            label: '9W',
            unitsPerCase: 10,
            rate: 80,
            purchaseRate: 50,
            stock: 60,
          ),
          ProductPackVariant(
            label: '12W',
            unitsPerCase: 10,
            rate: 110,
            purchaseRate: 70,
            stock: 40,
          ),
        ],
      ),
    );
    final item = line(120, variant: '12W');
    await provider.createSalesBill(
      bill('variant', [item]),
      saleRateUpdateItemKeys: {item.itemKey},
    );
    expect(product.variantByLabel('12W')!.rate, 110);
    expect(product.variantByLabel('12W')!.stock, 38);
    expect(product.variantByLabel('9W')!.rate, 80);

    final order = SalesOrderModel(
      id: 'order_rate',
      orderNumber: 'OR1',
      firm: firm,
      routeId: shop.routeId,
      routeName: shop.routeName,
      shopId: shop.id,
      shopName: shop.name,
      shopMobile: '',
      salesmanName: 'Test',
      orderDate: date,
      items: [line(80, variant: '9W').toOrderItem()],
      totalAmount: 160,
      totalQuantity: 2,
    );
    final converted = await provider.convertOrderToBill(
      order: order,
      items: [line(99, variant: '9W')],
      saleRateUpdateItemKeys: {line(99, variant: '9W').itemKey},
    );
    expect(converted.items.single.rate, 99);
    expect(product.variantByLabel('9W')!.rate, 80);
  });

  late Completer<SalesBillModel> savedFromEditor;

  Future<void> mountEditor(
    WidgetTester tester, {
    SalesBillModel? existing,
    ValueChanged<SalesBillModel>? onSaved,
  }) async {
    savedFromEditor = Completer<SalesBillModel>();
    tester.view.physicalSize = const Size(1400, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: provider),
          ChangeNotifierProvider(create: (_) => AuthProvider()),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: ErpSalesInvoiceBuilder(
              existingBill: existing,
              onBillSaved: (bill) {
                onSaved?.call(bill);
                if (!savedFromEditor.isCompleted) {
                  savedFromEditor.complete(bill);
                }
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> saveEditor(WidgetTester tester) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyS);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    for (var i = 0; i < 50 && !savedFromEditor.isCompleted; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(savedFromEditor.isCompleted, isTrue);
    await tester.pumpAndSettle();
  }

  testWidgets(
    'new bill saves changed rate on that bill only and next bill still loads system rate (80)',
    (tester) async {
      SalesBillModel? result;
      await mountEditor(tester, onSaved: (b) => result = b);
      final search = find.byKey(const ValueKey('tally_sales_item_search'));
      await tester.enterText(search, 'Rate Memory Bulb');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const ValueKey('alloc_ut_field')), '2');
      await tester.enterText(
        find.byKey(const ValueKey('alloc_rate_field')),
        '92.1234',
      );
      await tester.tap(find.byKey(const ValueKey('alloc_confirm_btn')));
      await tester.pumpAndSettle();
      expect(product.rate, 80);
      await saveEditor(tester);
      expect(result, isNotNull);
      expect(result!.items.single.rate, 92.1234);
      expect(product.rate, 80);

      // Opening a fresh bill must still load the system rate (80), NOT 92.1234.
      await tester.pumpWidget(const SizedBox());
      await mountEditor(tester);
      await tester.enterText(search, 'Rate Memory Bulb');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(
        double.parse(
          tester
              .widget<TextField>(find.byKey(const ValueKey('alloc_rate_field')))
              .controller!
              .text,
        ),
        80.0,
      );
    },
  );

  testWidgets(
    'editing saved bill rate keeps custom rate on that invoice while system rate stays 80',
    (tester) async {
      final item = line(80).copyWith(gstPercent: 18, discountPercent: 10);
      final saved = (await tester.runAsync(
        () => provider.createSalesBill(bill('ui_gst', [item])),
      ))!;
      SalesBillModel? result;
      await mountEditor(tester, existing: saved, onSaved: (b) => result = b);
      await tester.tap(find.byKey(const ValueKey('sales_rate_mode_chip')));
      await tester.pumpAndSettle();
      final field = find.descendant(
        of: find.byKey(ValueKey('sales_item_rate_${item.itemKey}')),
        matching: find.byType(TextField),
      );
      await tester.enterText(field, '106.20');
      await saveEditor(tester);
      expect(result!.items.single.rate, 90);
      expect(result!.items.single.discountPercent, 10);
      expect(product.rate, 80);
      expect(product.stock, 98);
    },
  );
}
