import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:daily_collection_app/models/order_model.dart';
import 'package:daily_collection_app/models/shop_model.dart';
import 'package:daily_collection_app/models/erp_billing_models.dart';
import 'package:daily_collection_app/models/user_model.dart';
import 'package:daily_collection_app/providers/collection_provider.dart';
import 'package:daily_collection_app/providers/auth_provider.dart';
import 'package:daily_collection_app/services/order_catalog_service.dart';
import 'package:daily_collection_app/services/supabase_service.dart';
import 'package:daily_collection_app/widgets/erp_purchase_bill_panel.dart';
import 'package:daily_collection_app/widgets/tally_voucher_widgets.dart';
import 'erp_receipt_collection_selection_test.dart' show TestReceiptAuth, admin;

const old = CatalogProduct(
  id: 'old-fena',
  name: 'Fena Rs.45 CL12',
  category: 'Soap',
  company: 'Fena',
  firm: 'Purva Enterprises',
  mrp: 45,
  rate: 40,
  purchaseRate: 30,
  unitsPerCase: 12,
  stock: 60,
  gstPercent: 18,
);
PurchaseBillModel purchase(String id, String productId, {int quantity = 12}) =>
    PurchaseBillModel(
      id: id,
      billNumber: id,
      firm: old.firm,
      supplierName: 'Fena Supplier',
      purchaseDate: DateTime(2027, 1, 2),
      items: [
        ErpBillLineItem(
          productId: productId,
          productName: 'Supplier description',
          units: quantity,
          unitsPerCase: 12,
          rate: 30,
          discountPercent: 10,
          mrp: 999,
          gstPercent: 18,
        ),
      ],
      subtotal: quantity * 27,
      totalGst: quantity * 27 * .18,
      grandTotal: quantity * 27 * 1.18,
    );
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late CollectionProvider p;
  setUp(() async {
    SupabaseService.forceTestOffline = true;
    SharedPreferences.setMockInitialValues({
      'app_sample_data_initialized_v1': true,
      'forced_clean_transactions_v5': true,
    });
    p = CollectionProvider(autoInitialize: false);
    await p.initialize();
    p.setCurrentUser(admin);
    await p.addCustomProduct(old);
  });
  tearDown(() {
    p.dispose();
    SupabaseService.forceTestOffline = null;
    OrderCatalogService.setCustomProducts([]);
  });
  Future<CatalogProduct> update({
    String name = 'Fena Rs.45 CL12',
    double mrp = 45,
    double sale = 42,
    int cl = 12,
    bool newVersion = false,
    bool hide = false,
  }) => p.savePurchaseProductDetails(
    productId: old.id,
    name: name,
    mrp: mrp,
    saleRate: sale,
    unitsPerCase: cl,
    packing: 'PCS',
    newVersion: newVersion,
    hideOldFromBilling: hide,
  );
  test(
    'manual price edits keep stock and bill rates; AI purchase cannot overwrite masters',
    () async {
      await update(name: 'Fena corrected Rs.45 CL12', sale: 43);
      expect(OrderCatalogService.findProductById(old.id)!.rate, 43);
      expect(OrderCatalogService.getLiveStock(old.id), 60);
      await p.savePurchaseBill(
        purchase('AI-BILL', old.id),
        saleRateOverridesByItemKey: {old.id: 1},
        mrpOverridesByItemKey: {old.id: 999},
      );
      final live = OrderCatalogService.findProductById(old.id)!;
      expect(live.rate, 43);
      expect(live.mrp, 45);
      expect(live.name, 'Fena corrected Rs.45 CL12');
      expect(OrderCatalogService.getLiveStock(old.id), 72);
      expect(p.purchaseBills.single.items.single.rate, 30);
      expect(p.purchaseBills.single.items.single.discountPercent, 10);
      await expectLater(update(mrp: 55), throwsStateError);
      await expectLater(update(cl: 24), throwsStateError);
      expect(OrderCatalogService.getLiveStock(old.id), 72);
    },
  );
  test(
    'new MRP pack retains old stock and records; billing visibility persists and is reversible',
    () async {
      await p.savePurchaseBill(purchase('OLD-BILL', old.id));
      final history = jsonEncode(p.purchaseBills.single.toJson());
      final next = await update(
        name: 'Fena Rs.55 CL24',
        mrp: 55,
        sale: 50,
        cl: 24,
        newVersion: true,
        hide: true,
      );
      expect(next.id, isNot(old.id));
      expect(next.stock, 0);
      expect(next.unitsPerCase, 24);
      expect(OrderCatalogService.getLiveStock(old.id), 72);
      expect(OrderCatalogService.findProductById(old.id)!.name, old.name);
      expect(jsonEncode(p.purchaseBills.single.toJson()), history);
      expect(
        OrderCatalogService.getProducts().any((v) => v.id == old.id),
        isTrue,
      );
      expect(
        OrderCatalogService.getProducts(
          forBilling: true,
        ).any((v) => v.id == old.id),
        isFalse,
      );
      expect(
        TallyStockItemOption.buildOptions(
          forSales: true,
        ).any((v) => v.product.id == old.id),
        isFalse,
      );
      expect(
        TallyStockItemOption.buildOptions().any((v) => v.product.id == old.id),
        isTrue,
      );
      await p.savePurchaseBill(purchase('NEW-BILL', next.id, quantity: 24));
      expect(OrderCatalogService.getLiveStock(next.id), 24);
      expect(OrderCatalogService.getLiveStock(old.id), 72);
      expect(OrderCatalogService.findProductById(next.id)!.rate, 50);
      expect(OrderCatalogService.findProductById(next.id)!.mrp, 55);
      final persisted = CatalogProduct.fromJson(
        OrderCatalogService.findProductById(old.id)!.toJson(),
      );
      expect(persisted.hiddenFromBilling, isTrue);
      expect(persisted.copyWith(stock: 0).hiddenFromBilling, isTrue);
      final reload = CollectionProvider(autoInitialize: false);
      await reload.initialize();
      expect(
        OrderCatalogService.findProductById(old.id)!.hiddenFromBilling,
        isTrue,
      );
      reload.dispose();
      await p.setProductBillingVisibility(old.id, hidden: false);
      expect(
        TallyStockItemOption.buildOptions(
          forSales: true,
        ).any((v) => v.product.id == old.id),
        isTrue,
      );
      await p.addCustomProduct(
        OrderCatalogService.findProductById(old.id)!.copyWith(stock: 0),
      );
      expect(OrderCatalogService.findProductById(old.id), isNotNull);
    },
  );
  test(
    'new version cannot merge an existing SKU and drivers cannot edit master prices',
    () async {
      await expectLater(update(newVersion: true, mrp: 55), throwsStateError);
      expect(OrderCatalogService.findProductById(old.id)!.stock, 60);
      p.setCurrentUser(
        UserModel(
          id: 'driver',
          name: 'Driver',
          phone: '1',
          password: 'test',
          role: UserRole.driver,
        ),
      );
      await expectLater(update(), throwsStateError);
      await expectLater(
        p.setProductBillingVisibility(old.id, hidden: true),
        throwsStateError,
      );
    },
  );
  test('hidden product cannot enter a new sales invoice', () async {
    await p.setProductBillingVisibility(old.id, hidden: true);
    await expectLater(
      p.createSalesBill(
        SalesBillModel(
          id: 'hidden-sale',
          billNumber: 'P1',
          firm: old.firm,
          shopId: 's',
          shopName: 'Shop',
          routeId: 'r',
          routeName: 'Route',
          billDate: DateTime(2027, 1, 2),
          pendingBillId: 'pb1',
          items: [
            ErpBillLineItem(
              productId: old.id,
              productName: old.name,
              units: 1,
              rate: 40,
            ),
          ],
          subtotal: 40,
          totalGst: 0,
          grandTotal: 40,
        ),
      ),
      throwsStateError,
    );
    expect(p.salesBills, isEmpty);
    expect(OrderCatalogService.getLiveStock(old.id), 60);
  });
  test(
    'short outlet address uses actual locality, normalizes whitespace and falls back only when empty',
    () {
      ShopModel shop(String address) => ShopModel(
        id: 's',
        name: 'Shop',
        routeId: 'r',
        routeName: 'Chakan',
        mobileNumber: '',
        address: address,
      );
      expect(shop(' Bangla\n  Vasti ').shortAddress, 'Bangla Vasti');
      expect(shop('  ').shortAddress, 'Chakan');
      expect(
        shop(List.filled(20, 'Bangla Vasti').join(' ')).shortAddress.length,
        lessThanOrEqualTo(65),
      );
    },
  );
  testWidgets(
    'purchase product menu edits price and creates a separate pack without losing bill values',
    (tester) async {
      await tester.runAsync(
        () => p.savePurchaseBill(purchase('MENU-BILL', old.id)),
      );
      final auth = TestReceiptAuth();
      final firm = ValueNotifier(old.firm);
      final edit = ValueNotifier<PurchaseBillModel?>(p.purchaseBills.single);
      addTearDown(() {
        auth.dispose();
        firm.dispose();
        edit.dispose();
      });
      tester.view.physicalSize = const Size(1600, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<CollectionProvider>.value(value: p),
            ChangeNotifierProvider<AuthProvider>.value(value: auth),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: ErpPurchaseBillPanel(
                firmNotifier: firm,
                editBillNotifier: edit,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      Future<void> menu(String label) async {
        await tester.tap(
          find.byKey(const ValueKey('purchase_product_options_0')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
      }

      Future<void> saveMaster() async {
        await tester.runAsync(() async {
          await tester.tap(find.byKey(const ValueKey('purchase_master_save')));
          await Future<void>.delayed(const Duration(milliseconds: 100));
        });
        await tester.pumpAndSettle();
      }

      await menu('Edit name, MRP, sale rate & CL');
      await tester.enterText(
        find.byKey(const ValueKey('purchase_master_sale')),
        '43',
      );
      await saveMaster();
      expect(OrderCatalogService.findProductById(old.id)!.rate, 43);
      expect(OrderCatalogService.getLiveStock(old.id), 72);
      await menu('New MRP / pack — keep old stock');
      await tester.enterText(
        find.byKey(const ValueKey('purchase_master_name')),
        'Fena New Rs.55 CL24',
      );
      await tester.enterText(
        find.byKey(const ValueKey('purchase_master_mrp')),
        '55',
      );
      // MRP edits must not derive a sale price automatically.
      expect(
        tester
            .widget<TextFormField>(
              find.byKey(const ValueKey('purchase_master_sale')),
            )
            .controller!
            .text,
        '43.0',
      );
      await tester.enterText(
        find.byKey(const ValueKey('purchase_master_sale')),
        '50',
      );
      await tester.enterText(
        find.byKey(const ValueKey('purchase_master_cl')),
        '24',
      );
      await saveMaster();
      final next = OrderCatalogService.customProducts.singleWhere(
        (v) => v.name == 'Fena New Rs.55 CL24',
      );
      expect(next.stock, 0);
      expect(next.mrp, 55);
      expect(next.rate, 50);
      expect(
        OrderCatalogService.findProductById(old.id)!.hiddenFromBilling,
        isTrue,
      );
      // Product master saves do not post or rewrite the purchase until Update.
      expect(p.purchaseBills.single.items.single.productId, old.id);
      await tester.runAsync(() async {
        await tester.tap(
          find.byKey(const ValueKey('save_purchase_bill_button')),
        );
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await tester.pumpAndSettle();
      expect(p.purchaseBills.single.items.single.productId, next.id);
      expect(p.purchaseBills.single.items.single.rate, 30);
      expect(p.purchaseBills.single.items.single.discountPercent, 10);
      expect(OrderCatalogService.getLiveStock(old.id), 60);
      expect(OrderCatalogService.getLiveStock(next.id), 12);
      expect(tester.takeException(), isNull);
    },
  );
}
