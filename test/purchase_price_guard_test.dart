import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:daily_collection_app/models/erp_billing_models.dart';
import 'package:daily_collection_app/models/order_model.dart';
import 'package:daily_collection_app/models/user_model.dart';
import 'package:daily_collection_app/providers/auth_provider.dart';
import 'package:daily_collection_app/providers/collection_provider.dart';
import 'package:daily_collection_app/services/order_catalog_service.dart';
import 'package:daily_collection_app/services/purchase_price_guard.dart';
import 'package:daily_collection_app/services/purchase_bill_ai_service.dart';
import 'package:daily_collection_app/services/supabase_service.dart';
import 'package:daily_collection_app/widgets/purchase_price_alerts.dart';
import 'erp_receipt_collection_selection_test.dart' show TestReceiptAuth;

const product = CatalogProduct(
  id: 'safe-fena',
  name: 'Fena 1KG',
  company: 'Fena',
  category: 'Detergent',
  firm: 'Purva Enterprises',
  unitsPerCase: 10,
  rate: 75,
  purchaseRate: 60,
  mrp: 100,
  gstPercent: 18,
);
const line = ErpBillLineItem(
  productId: 'safe-fena',
  productName: 'Fena 1KG',
  unitsPerCase: 10,
  cases: 1,
  rate: 100,
  discountPercent: 10,
  mrp: 999,
  gstPercent: 5,
);
PurchaseBillModel bill() => PurchaseBillModel(
  id: 'guard-bill',
  billNumber: 'FENA-GUARD-1',
  firm: 'Purva Enterprises',
  supplierName: 'Fena Supplier',
  purchaseDate: DateTime(2027, 1, 1),
  items: [line],
  subtotal: 900,
  totalGst: 45,
  grandTotal: 945,
);

class OfficeAuth extends TestReceiptAuth {
  @override
  UserModel get currentUser => UserModel(
    id: 'office',
    name: 'Office',
    phone: '1234567890',
    password: 'test',
    role: UserRole.office,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    SupabaseService.forceTestOffline = true;
    SharedPreferences.setMockInitialValues({
      'app_sample_data_initialized_v1': true,
      'forced_clean_transactions_v5': true,
    });
    OrderCatalogService.setCustomProducts([product]);
  });
  tearDown(() {
    OrderCatalogService.setCustomProducts([]);
    SupabaseService.forceTestOffline = null;
  });
  test('warnings compare net per-piece cost, threshold, loss and MRP', () {
    final warnings = PurchasePriceGuard.review([line]);
    expect(warnings.join('\n'), contains('60.00 to ₹100.00'));
    expect(
      warnings.join('\n'),
      contains('below purchase cost ₹90.00 by ₹15.00'),
    );
    expect(warnings.join('\n'), contains('System MRP was kept'));
    expect(
      PurchasePriceGuard.review([
        line.copyWith(rate: 72, discountPercent: 0, mrp: 100),
      ]).single,
      contains('20.0%'),
    );
    expect(
      PurchasePriceGuard.review([
        line.copyWith(rate: 71.99, discountPercent: 0, mrp: 100),
      ]),
      isEmpty,
    );
    expect(
      PurchasePriceGuard.review([
        line.copyWith(rate: 100, discountPercent: 40, mrp: 100),
      ]).every((w) => !w.contains('below purchase')),
      isTrue,
    );
    expect(
      PurchasePriceGuard.review([
        line.copyWith(rate: 0, discountPercent: 0, mrp: 100),
      ]),
      isEmpty,
    );
  });
  test(
    'purchase save blocks all price overrides, persists warnings and updates only stock/cost',
    () async {
      final provider = CollectionProvider(autoInitialize: false);
      await provider.initialize();
      addTearDown(provider.dispose);
      await provider.addCustomProduct(product);
      final saved = await provider.savePurchaseBill(
        bill(),
        saleRateOverridesByItemKey: {line.itemKey: 1},
        mrpOverridesByItemKey: {line.itemKey: 999},
      );
      final p = OrderCatalogService.findProductById(product.id)!;
      expect(p.rate, 75);
      expect(p.mrp, 100);
      expect(p.gstPercent, 18);
      expect(p.purchaseRate, 100);
      expect(p.stock, 10);
      expect(saved.items.single.gstPercent, 5);
      expect(saved.priceWarnings.length, 3);
      final reloaded = CollectionProvider(autoInitialize: false);
      await reloaded.initialize();
      addTearDown(reloaded.dispose);
      expect(reloaded.purchaseBills.single.priceWarnings, saved.priceWarnings);
      final cloud = PurchaseBillModel.fromJson(saved.toJson());
      expect(cloud.priceWarnings, saved.priceWarnings);
      await provider.savePurchaseBill(saved);
      expect(OrderCatalogService.getLiveStock(product.id), 10);
      expect(provider.purchaseBills.single.priceWarnings.toSet().length, 3);
    },
  );
  test('purchase import cannot replace an existing catalog product', () async {
    final provider = CollectionProvider(autoInitialize: false);
    await provider.initialize();
    addTearDown(provider.dispose);
    await provider.addCustomProduct(product);
    await provider.importPurchaseVouchersBatch(
      bills: [bill()],
      newCatalogProducts: [product.copyWith(mrp: 999, rate: 1, gstPercent: 5)],
    );
    final saved = OrderCatalogService.findProductById(product.id)!;
    expect(saved.rate, 75);
    expect(saved.mrp, 100);
    expect(saved.gstPercent, 18);
    expect(saved.purchaseRate, 100);
    expect(provider.purchaseBills.single.priceWarnings, isNotEmpty);
  });
  test(
    'batch and sibling variant selling master prices survive receiving stock',
    () {
      final p = product.copyWith(
        firm: 'Batch Test Firm',
        company: 'Dabur',
        maintainInBatches: true,
        variants: [
          const ProductPackVariant(
            label: '1KG',
            unitsPerCase: 10,
            rate: 75,
            mrp: 100,
            purchaseRate: 60,
            gstPercent: 18,
          ),
          const ProductPackVariant(
            label: '2KG',
            unitsPerCase: 5,
            rate: 140,
            mrp: 200,
            purchaseRate: 120,
            gstPercent: 18,
          ),
        ],
        batches: [
          ProductBatch(
            id: 'lot1',
            batchNo: 'LOT-1',
            variantLabel: '1KG',
            stock: 20,
            saleRate: 78,
            mrp: 110,
            purchaseRate: 65,
            gstPercent: 18,
          ),
        ],
      );
      OrderCatalogService.setCustomProducts([p]);
      final result = OrderCatalogService.applyStockAndRatesDetailed(
        productId: p.id,
        variantLabel: '1KG',
        batchId: 'lot1',
        stockDeltaUnits: 10,
        purchaseRate: 90,
        preserveSellingMasterPrices: true,
      ).product;
      expect(result.rate, p.rate);
      expect(result.mrp, p.mrp);
      expect(result.gstPercent, p.gstPercent);
      for (final v in p.variants) {
        final after = result.variantByLabel(v.label)!;
        expect(after.rate, v.rate);
        expect(after.mrp, v.mrp);
        expect(after.gstPercent, v.gstPercent);
      }
      final batch = result.batchByNoOrId('LOT-1', batchId: 'lot1')!;
      expect(batch.saleRate, 78);
      expect(batch.mrp, 110);
      expect(batch.purchaseRate, 90);
      expect(batch.stock, 30);
    },
  );
  test(
    'printed net and discount are not deducted twice, including cases and GST',
    () {
      for (final perCase in [false, true]) {
        for (final inclusive in [false, true]) {
          for (final amountDiscount in [false, true]) {
            final raw = 90.0 * (perCase ? 10 : 1) * (inclusive ? 1.18 : 1);
            final row = PurchaseBillAiService.buildNormalizedItem(
              index: 0,
              rawName: 'Fena 1KG',
              cases: 1,
              packUnitsHint: 10,
              rawRate: raw,
              rateBasis: perCase ? 'per_case' : 'per_unit',
              rateIncludesGst: inclusive,
              rateIncludesDiscount: true,
              gstPercent: 18,
              discountPercent: amountDiscount ? 0 : 10,
              discountAmount: amountDiscount ? 100 : 0,
            );
            expect(row.purchaseRate, closeTo(90, 1e-7));
            expect(row.grossUnitRate, closeTo(100, 1e-7));
            expect(row.discountPercent, closeTo(10, 1e-7));
            final remap = PurchaseBillAiService.remapItem(
              row,
              product.copyWith(unitsPerCase: 20),
              null,
            );
            expect(remap.purchaseRate * remap.totalUnits, closeTo(900, 1e-7));
          }
        }
      }
      final row = PurchaseBillAiService.buildNormalizedItem(
        index: 0,
        rawName: 'Fena 1KG',
        totalUnits: 10,
        rawRate: 90,
        discountPercent: 10,
        lineTotal: 1062,
        gstPercent: 18,
      );
      expect(row.purchaseRate, closeTo(90, 1e-7));
      expect(row.grossUnitRate, closeTo(100, 1e-7));
    },
  );
  for (final isAdmin in [true, false]) {
    testWidgets('saved price warnings visible only to super admin: $isAdmin', (
      tester,
    ) async {
      final provider = CollectionProvider(autoInitialize: false);
      await provider.initialize();
      await tester.runAsync(() async {
        await provider.addCustomProduct(product);
        await provider.savePurchaseBill(bill());
      });
      final auth = isAdmin ? TestReceiptAuth() : OfficeAuth();
      addTearDown(() {
        provider.dispose();
        auth.dispose();
      });
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<CollectionProvider>.value(value: provider),
            ChangeNotifierProvider<AuthProvider>.value(value: auth),
          ],
          child: const MaterialApp(home: Scaffold(body: PurchasePriceAlerts())),
        ),
      );
      final button = find.byKey(const ValueKey('purchase_price_alerts'));
      expect(button, isAdmin ? findsOneWidget : findsNothing);
      if (isAdmin) {
        await tester.tap(button);
        await tester.pumpAndSettle();
        expect(find.textContaining('#FENA-GUARD-1'), findsOneWidget);
        expect(find.textContaining('below purchase cost'), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
    });
  }
}
