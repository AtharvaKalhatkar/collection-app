import 'package:daily_collection_app/models/erp_billing_models.dart';
import 'package:daily_collection_app/providers/auth_provider.dart';
import 'package:daily_collection_app/providers/collection_provider.dart';
import 'package:daily_collection_app/services/supabase_service.dart';
import 'package:daily_collection_app/services/order_catalog_service.dart';
import 'package:daily_collection_app/widgets/erp_purchase_bill_panel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'erp_receipt_collection_selection_test.dart' show TestReceiptAuth, admin;
import 'purchase_calculation_test.dart' show product;

class SavingProvider extends CollectionProvider {
  SavingProvider() : super(autoInitialize: false);
  Future<PurchaseBillModel>? pending;
  @override
  Future<PurchaseBillModel> savePurchaseBill(
    PurchaseBillModel bill, {
    Map<String, double>? saleRateOverridesByItemKey,
    Map<String, double>? mrpOverridesByItemKey,
  }) {
    return pending = super.savePurchaseBill(
      bill,
      saleRateOverridesByItemKey: saleRateOverridesByItemKey,
      mrpOverridesByItemKey: mrpOverridesByItemKey,
    );
  }
}

void main() {
  testWidgets(
    'manual editing preserves scan precision and additional discount without reposting quantity',
    (tester) async {
      SupabaseService.forceTestOffline = true;
      SharedPreferences.setMockInitialValues({
        'app_sample_data_initialized_v1': true,
        'forced_clean_transactions_v5': true,
      });
      final provider = SavingProvider();
      await provider.initialize();
      provider.setCurrentUser(admin);
      final auth = TestReceiptAuth();
      final firm = ValueNotifier('Purva Enterprises');
      addTearDown(() {
        provider.dispose();
        auth.dispose();
        firm.dispose();
        SupabaseService.forceTestOffline = null;
        OrderCatalogService.setCustomProducts([]);
      });
      await tester.runAsync(() => provider.addCustomProduct(product));
      const line = ErpBillLineItem(
        productId: 'purchase_test',
        productName: 'Purchase Test Soap',
        unitsPerCase: 12,
        units: 10,
        rate: 100.12345678,
        discountPercent: 12.34567891,
        gstPercent: 18,
      );
      final subtotal = double.parse(line.taxableAmount.toStringAsFixed(2));
      final gst = double.parse(line.gstAmount.toStringAsFixed(2));
      final grand = (subtotal + gst - 12.25).roundToDouble();
      await tester.runAsync(
        () => provider.savePurchaseBill(
          PurchaseBillModel(
            id: 'edit',
            billNumber: 'EDIT-1',
            firm: firm.value,
            supplierName: 'Supplier',
            purchaseDate: DateTime(2027, 1, 1),
            items: [line],
            subtotal: subtotal,
            totalGst: gst,
            additionalDiscount: 12.25,
            roundOff: grand - (subtotal + gst - 12.25),
            grandTotal: grand,
          ),
        ),
      );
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
            home: Scaffold(body: ErpPurchaseBillPanel(firmNotifier: firm)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Register (1)'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('edit_purchase_bill_edit')));
      await tester.pumpAndSettle();
      final discount = find.byKey(
        const ValueKey('purchase_additional_discount'),
      );
      expect(tester.widget<TextField>(discount).controller!.text, '12.25');
      await tester.enterText(discount, '22.25');
      provider.pending = null;
      await tester.runAsync(() async {
        await tester.tap(
          find.byKey(const ValueKey('save_purchase_bill_button')),
        );
        await provider.pending;
      });
      await tester.pumpAndSettle();
      final saved = provider.purchaseBills.single;
      expect(saved.additionalDiscount, 22.25);
      expect(saved.items.single.rate, line.rate);
      expect(saved.items.single.discountPercent, line.discountPercent);
      expect(saved.grandTotal, grand - 10);
      expect(OrderCatalogService.getLiveStock(product.id), 10);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'saved purchase allows product replacement and PCS or case rate editing without catalogue changes',
    (tester) async {
      SupabaseService.forceTestOffline = true;
      SharedPreferences.setMockInitialValues({
        'app_sample_data_initialized_v1': true,
        'forced_clean_transactions_v5': true,
      });
      final provider = SavingProvider();
      await provider.initialize();
      provider.setCurrentUser(admin);
      final auth = TestReceiptAuth();
      final firm = ValueNotifier('Purva Enterprises');
      final original = product.copyWith(mrp: 150, rate: 125, purchaseRate: 100);
      final replacement = product.copyWith(
        id: 'purchase_replacement',
        name: 'Replacement Soap',
        unitsPerCase: 24,
        mrp: 80,
        rate: 75,
        purchaseRate: 60,
      );
      await tester.runAsync(() async {
        await provider.addCustomProduct(original);
        await provider.addCustomProduct(replacement);
        await provider.addCustomProduct(
          replacement.copyWith(
            id: 'other_firm',
            name: 'Other Firm Soap',
            firm: 'Manas Sales',
          ),
        );
        await provider.savePurchaseBill(
          PurchaseBillModel(
            id: 'replace',
            billNumber: 'REPLACE-1',
            firm: firm.value,
            supplierName: 'Supplier',
            purchaseDate: DateTime(2027, 1, 1),
            items: const [
              ErpBillLineItem(
                productId: 'purchase_test',
                productName: 'Purchase Test Soap',
                unitsPerCase: 12,
                cases: 2,
                rate: 100,
                discountPercent: 10,
                gstPercent: 18,
              ),
            ],
            subtotal: 2160,
            totalGst: 388.8,
            roundOff: 0.2,
            grandTotal: 2549,
          ),
        );
      });
      addTearDown(() {
        provider.dispose();
        auth.dispose();
        firm.dispose();
        SupabaseService.forceTestOffline = null;
        OrderCatalogService.setCustomProducts([]);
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
            home: Scaffold(body: ErpPurchaseBillPanel(firmNotifier: firm)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      Future<void> openEdit() async {
        await tester.tap(find.text('Register (1)'));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('edit_purchase_bill_replace')),
        );
        await tester.pumpAndSettle();
      }

      await openEdit();
      final rate = find.descendant(
        of: find.byKey(const ValueKey('purchase_rate_0')),
        matching: find.byType(TextField),
      );
      String rateText() => tester.widget<TextField>(rate).controller!.text;
      Future<void> basis(String text) async {
        await tester.tap(find.byKey(const ValueKey('purchase_rate_basis_0')));
        await tester.pumpAndSettle();
        await tester.tap(find.text(text).last);
        await tester.pumpAndSettle();
      }

      expect(rateText(), '100');
      await basis('Case / CV');
      expect(rateText(), '1200');
      await basis('PCS');
      expect(rateText(), '100');
      await basis('Case / CV');
      await tester.enterText(rate, '1440');
      await tester.pumpAndSettle();
      await tester.tap(
        find
            .descendant(
              of: find.byKey(const ValueKey('purchase_product_0')),
              matching: find.byType(Text),
            )
            .first,
      );
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('map_bill_sku_search_field')),
        'Other Firm Soap',
      );
      await tester.pumpAndSettle();
      expect(find.text('No matching system SKU found.'), findsOneWidget);
      await tester.tap(find.text('Cancel').last);
      await tester.pumpAndSettle();
      expect(rateText(), '1440');
      await tester.tap(
        find
            .descendant(
              of: find.byKey(const ValueKey('purchase_product_0')),
              matching: find.byType(Text),
            )
            .first,
      );
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('map_bill_sku_search_field')),
        'Replacement Soap',
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find
            .descendant(
              of: find.byType(Dialog),
              matching: find.byType(ListTile),
            )
            .first,
      );
      await tester.pumpAndSettle();
      expect(rateText(), '1440');
      await basis('PCS');
      expect(rateText(), '60');
      await tester.runAsync(() async {
        await tester.tap(
          find.byKey(const ValueKey('save_purchase_bill_button')),
        );
        await provider.pending;
      });
      await tester.pumpAndSettle();
      final saved = provider.purchaseBills.single;
      final item = saved.items.single;
      expect(item.productId, replacement.id);
      expect(item.cases, 2);
      expect(item.totalUnits, 48);
      expect(item.rate, 60);
      expect(item.discountPercent, 10);
      expect(item.gstPercent, 18);
      expect(saved.subtotal, 2592);
      expect(saved.totalGst, 466.56);
      expect(saved.grandTotal, 3059);
      expect(OrderCatalogService.getLiveStock(original.id), 0);
      expect(OrderCatalogService.getLiveStock(replacement.id), 48);
      final catalog = OrderCatalogService.findProductById(replacement.id)!;
      expect(catalog.mrp, 80);
      expect(catalog.rate, 75);
      await openEdit();
      expect(rateText(), '60');
      await basis('Case / CV');
      expect(rateText(), '1440');
      expect(tester.takeException(), isNull);
    },
  );
}
