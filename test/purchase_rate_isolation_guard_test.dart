import 'dart:convert';
import 'package:daily_collection_app/models/erp_billing_models.dart';
import 'package:daily_collection_app/models/order_model.dart';
import 'package:daily_collection_app/providers/auth_provider.dart';
import 'package:daily_collection_app/providers/collection_provider.dart';
import 'package:daily_collection_app/services/order_catalog_service.dart';
import 'package:daily_collection_app/services/purchase_bill_ai_service.dart';
import 'package:daily_collection_app/services/supabase_service.dart';
import 'package:daily_collection_app/widgets/erp_purchase_ai_scan_panel.dart';
import 'package:daily_collection_app/widgets/erp_purchase_bill_panel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'erp_receipt_collection_selection_test.dart' show TestReceiptAuth, admin;

class _TrackingProvider extends CollectionProvider {
  _TrackingProvider() : super(autoInitialize: false);
  Future<PurchaseBillModel>? pendingSave;

  @override
  Future<PurchaseBillModel> savePurchaseBill(
    PurchaseBillModel bill, {
    Map<String, double>? saleRateOverridesByItemKey,
    Map<String, double>? mrpOverridesByItemKey,
  }) {
    return pendingSave = super.savePurchaseBill(
      bill,
      saleRateOverridesByItemKey: saleRateOverridesByItemKey,
      mrpOverridesByItemKey: mrpOverridesByItemKey,
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const testItem = CatalogProduct(
    id: 'iso-dummy-123',
    name: 'Iso Dummy Item 123',
    category: 'Home Care',
    company: 'Fena',
    firm: 'Purva Enterprises',
    unitsPerCase: 12,
    rate: 123.0,
    purchaseRate: 100.0,
    mrp: 900.0,
    gstPercent: 18.0,
  );

  const fena1Kg = CatalogProduct(
    id: 'iso-fena-1kg',
    name: 'Iso Fena Powder 1Kg Test',
    category: 'Home Care',
    company: 'Fena',
    firm: 'Purva Enterprises',
    unitsPerCase: 25,
    rate: 67.80,
    purchaseRate: 57.54,
    mrp: 90.0,
    gstPercent: 18.0,
  );

  const fena3Kg = CatalogProduct(
    id: 'iso-fena-3kg',
    name: 'Iso Fena Powder 3Kg Rs360 Test',
    category: 'Home Care',
    company: 'Fena',
    firm: 'Purva Enterprises',
    unitsPerCase: 10,
    rate: 267.0,
    purchaseRate: 240.0,
    mrp: 360.0,
    gstPercent: 18.0,
  );

  setUp(() {
    SupabaseService.forceTestOffline = true;
    SharedPreferences.setMockInitialValues({
      'app_sample_data_initialized_v1': true,
      'forced_clean_transactions_v5': true,
    });
  });

  tearDown(() {
    OrderCatalogService.setCustomProducts([]);
    SupabaseService.forceTestOffline = null;
    ErpPurchaseAiScanPanel.testMultiFilePickerOverride = null;
    PurchaseBillAiService.testMultiExtractor = null;
  });

  testWidgets(
    'AI scan ignores wrong suggested_sale_rate/mrp, resets both on SKU switch, and does not overwrite untouched catalog rates on save',
    (tester) async {
      final provider = CollectionProvider(autoInitialize: false);
      await provider.initialize();
      OrderCatalogService.setCustomProducts([testItem, fena1Kg, fena3Kg]);
      provider.setCurrentUser(admin);
      final auth = TestReceiptAuth();
      final firm = ValueNotifier('Purva Enterprises');
      final orderSaved = SalesOrderModel(
        id: 'ord-open-fena',
        orderNumber: 'ORD-FENA-1',
        firm: 'Purva Enterprises',
        routeId: 'r1',
        routeName: 'Route 1',
        shopId: 'out-1',
        shopName: 'Test Store',
        shopMobile: '9999999999',
        salesmanName: 'Test Salesman',
        orderDate: DateTime(2027, 1, 1),
        status: 'Booked',
        totalAmount: 3150.6,
        totalQuantity: 10,
        items: [
          OrderItem(
            productId: fena3Kg.id,
            productName: fena3Kg.name,
            company: 'Fena',
            category: 'Home Care',
            packing: 'Pcs',
            quantity: 10,
            cases: 1,
            units: 0,
            unitsPerCase: 10,
            rate: 267.0,
            gstPercent: 18.0,
          ),
        ],
      );
      await tester.runAsync(() => provider.addSalesOrder(orderSaved));

      late String firstItemId;
      late String secondItemId;
      ErpPurchaseAiScanPanel.testMultiFilePickerOverride = () async => [
        (
          bytes: base64Decode(
            'iVBORw0KGgoAAAANSUhEUgAAABQAAAAUCAIAAAAC64paAAAAHUlEQVR4nGP8//8/A7mAiWydo5pHNY9qHtVMFc0AnKADJXYG/XsAAAAASUVORK5CYII=',
          ),
          fileName: 'fena_bill.png',
          mimeType: 'image/jpeg',
        ),
      ];
      PurchaseBillAiService.testMultiExtractor =
          ({required files, preferredFirm}) async {
            final res = PurchaseBillAiService.parseAndMatchStructuredJson(
              rawJsonText: jsonEncode({
                'supplier_name': 'FENA PRIVATE LIMITED',
                'bill_number': 'FENA-79726',
                'bill_date': '2027-01-01',
                'firm_hint': 'Purva Enterprises',
                'items': [
                  {
                    'raw_name': fena1Kg.name,
                    'cases': 2,
                    'purchase_rate': 58.0,
                    'mrp': 170.0,
                    'suggested_sale_rate': 123.0,
                    'gst_percent': 18,
                  },
                  {
                    'raw_name': testItem.name,
                    'cases': 1,
                    'purchase_rate': 252.5,
                    'mrp': 170.0,
                    'suggested_sale_rate': 123.0,
                    'gst_percent': 18,
                  },
                ],
              }),
              preferredFirm: preferredFirm,
            );
            firstItemId = res.items[0].id;
            secondItemId = res.items[1].id;
            return res;
          };

      addTearDown(() {
        provider.dispose();
        auth.dispose();
        firm.dispose();
      });

      tester.view.physicalSize = const Size(1600, 1100);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<CollectionProvider>.value(value: provider),
            ChangeNotifierProvider<AuthProvider>.value(value: auth),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: ErpPurchaseAiScanPanel(
                defaultFirm: 'Purva Enterprises',
                firmNotifier: firm,
                onLoadIntoManual:
                    ({
                      required firm,
                      required billNumber,
                      invoiceDate,
                      required supplierName,
                      required supplierGstin,
                      required purchaseLedger,
                      required additionalDiscount,
                      required items,
                      required saleRateOverrides,
                      required mrpOverrides,
                    }) {},
                onSavedToRegister: () {},
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.byKey(const ValueKey('purchase_ai_upload_btn')));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 120)),
      );
      await tester.pumpAndSettle();

      // 1) Matched 1kg pack must keep catalog MRP 90 and catalog Sale Rate 67.8 (not 170 / 123).
      expect(
        tester
            .widget<TextField>(find.byKey(ValueKey('ai_row_mrp_$firstItemId')))
            .controller!
            .text,
        '90.00',
      );
      expect(
        tester
            .widget<TextField>(
              find.byKey(ValueKey('ai_row_sale_rate_$firstItemId')),
            )
            .controller!
            .text,
        '67.80',
      );

      // 2) Switch second row off Test item (rate=123, mrp=900) to FENA POWDER 3KG (rate=267, mrp=360).
      final changeBtns = find.byTooltip('Change SKU');
      await tester.ensureVisible(changeBtns.at(1));
      await tester.tap(changeBtns.at(1));
      await tester.pumpAndSettle();
      final pickerSearch = find
          .descendant(
            of: find.byType(AlertDialog),
            matching: find.byType(TextField),
          )
          .first;
      await tester.enterText(pickerSearch, fena3Kg.name);
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining(fena3Kg.name.toUpperCase()).last);
      await tester.pumpAndSettle();

      // After SKU switch, MRP & Sale Rate MUST reset to the new SKU's real values.
      expect(
        tester
            .widget<TextField>(find.byKey(ValueKey('ai_row_mrp_$secondItemId')))
            .controller!
            .text,
        '360.00',
      );
      expect(
        tester
            .widget<TextField>(
              find.byKey(ValueKey('ai_row_sale_rate_$secondItemId')),
            )
            .controller!
            .text,
        '267.00',
      );

      // 3) Save bill without editing Sale Rate or MRP: catalog rate/mrp & open Booked order must stay 267/360 and 67.8/90.
      final saveBtn = find.byKey(const ValueKey('ai_purchase_save_btn'));
      await tester.ensureVisible(saveBtn);
      await tester.tap(saveBtn);
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        await tester.tap(find.text('Yes, Post Stock & Save'));
        await Future<void>.delayed(const Duration(milliseconds: 120));
      });
      await tester.pumpAndSettle();
      final skipPrint = find.text('No, Later');
      if (skipPrint.evaluate().isNotEmpty) {
        await tester.tap(skipPrint);
        await tester.pumpAndSettle();
      }

      final saved1Kg = OrderCatalogService.getLivePricing(fena1Kg.id);
      final saved3Kg = OrderCatalogService.getLivePricing(fena3Kg.id);
      expect(saved1Kg.rate, 67.8);
      expect(saved1Kg.mrp, 90.0);
      expect(saved1Kg.purchaseRate, 58.0);
      expect(saved3Kg.rate, 267.0);
      expect(saved3Kg.mrp, 360.0);
      expect(saved3Kg.purchaseRate, 252.5);

      final updatedOrder = provider.salesOrders.firstWhere(
        (o) => o.id == 'ord-open-fena',
      );
      expect(updatedOrder.items.single.rate, 267.0);
    },
  );

  testWidgets(
    'Manual purchase keeps selling master fields read-only and preserves catalog prices',
    (tester) async {
      final provider = (await tester.runAsync(() async {
        final p = _TrackingProvider();
        await p.initialize();
        return p;
      }))!;
      OrderCatalogService.setCustomProducts([testItem, fena1Kg, fena3Kg]);
      provider.setCurrentUser(admin);
      final auth = TestReceiptAuth();
      final firm = ValueNotifier('Purva Enterprises');
      final pendingLoad = PurchaseBillModel(
        id: 'pb-check',
        billNumber: 'PB-MAN-1',
        firm: 'Purva Enterprises',
        supplierName: 'FENA PRIVATE LIMITED',
        purchaseDate: DateTime(2027, 1, 1),
        items: const [
          ErpBillLineItem(
            productId: 'iso-fena-3kg',
            productName: 'Iso Fena Powder 3Kg Rs360 Test',
            unitsPerCase: 10,
            cases: 1,
            mrp: 170.0, // stale bill line MRP must not clobber catalog 360
            rate: 252.0,
            gstPercent: 18.0,
          ),
          ErpBillLineItem(
            productId: 'iso-fena-1kg',
            productName: 'Iso Fena Powder 1Kg Test',
            unitsPerCase: 25,
            cases: 1,
            mrp: 90.0,
            rate: 58.0,
            gstPercent: 18.0,
          ),
        ],
        subtotal: 4000.0,
        totalGst: 720.0,
        grandTotal: 4720.0,
      );
      final editNotifier = ValueNotifier<PurchaseBillModel?>(pendingLoad);

      addTearDown(() {
        provider.dispose();
        auth.dispose();
        firm.dispose();
        editNotifier.dispose();
      });

      tester.view.physicalSize = const Size(1600, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<CollectionProvider>.value(value: provider),
            ChangeNotifierProvider<AuthProvider>.value(value: auth),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: ErpPurchaseBillPanel(
                firmNotifier: firm,
                editBillNotifier: editNotifier,
              ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));

      // Purchase entry displays selling rates but cannot edit them.
      final key1KgSr = ValueKey(
        'purchase_row_sale_rate_${OrderItem.cartKeyFor(fena1Kg.id)}',
      );
      expect(tester.widget<TextField>(find.byKey(key1KgSr)).readOnly, isTrue);
      await tester.pump();

      provider.pendingSave = null;
      await tester.runAsync(() async {
        await tester.tap(
          find.byKey(const ValueKey('save_purchase_bill_button')),
        );
        if (provider.pendingSave != null) {
          await provider.pendingSave!.timeout(const Duration(seconds: 10));
        }
      });
      await tester.pumpAndSettle();
      expect(provider.pendingSave, isNotNull);

      final after1Kg = OrderCatalogService.getLivePricing(fena1Kg.id);
      final after3Kg = OrderCatalogService.getLivePricing(fena3Kg.id);
      expect(after1Kg.rate, 67.8);
      expect(after1Kg.mrp, 90.0);
      expect(after3Kg.rate, 267.0);
      expect(after3Kg.mrp, 360.0);
      expect(tester.takeException(), isNull);
    },
  );
}
