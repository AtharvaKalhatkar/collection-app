import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:daily_collection_app/models/order_model.dart';
import 'package:daily_collection_app/providers/collection_provider.dart';
import 'package:daily_collection_app/services/order_catalog_service.dart';
import 'package:daily_collection_app/services/storage_service.dart';
import 'package:daily_collection_app/services/supabase_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late CollectionProvider provider;
  setUp(() async {
    SupabaseService.forceTestOffline = true;
    SharedPreferences.setMockInitialValues({
      'app_sample_data_initialized_v1': true,
      'forced_clean_transactions_v5': true,
    });
    OrderCatalogService.setCustomProducts([]);
    OrderCatalogService.setHiddenProductIds([]);
    provider = CollectionProvider(autoInitialize: false);
    await provider.initialize();
  });
  tearDown(() {
    provider.dispose();
    OrderCatalogService.setCustomProducts([]);
    SupabaseService.forceTestOffline = null;
  });

  List<CatalogProduct> silk() =>
      OrderCatalogService.groupProductsForOrderBooking(
        OrderCatalogService.getProducts(
          firm: OrderCatalogService.manas,
          company: 'Cadbury',
        ),
      ).firstWhere((g) => g.title.toUpperCase() == 'SILK').skus;

  test(
    'Silk ranking survives reload and preserves a newer stock and name edit',
    () async {
      await provider.assignProductsToOrderGroup(
        products: OrderCatalogService.getProducts(firm: OrderCatalogService.manas, company: 'Cadbury')
            .where((p) => p.name.toUpperCase().contains('SILK')).toList(),
        targetGroupName: 'SILK',
      );
      final original = silk();
      expect(original.length, greaterThan(2));
      final moved = original.last;
      await provider.addCustomProduct(
        moved.copyWith(
          stock: 789,
          rate: 77,
          name: '${moved.name} Updated',
          orderGroup: 'SILK',
        ),
      );
      await provider.reorderOrderGroupProducts(
        orderedProducts: [moved, ...original.take(original.length - 1)],
      );
      expect(silk().first.id, moved.id);
      expect(silk().first.stock, 789);
      expect(silk().first.rate, 77);
      expect(silk().first.name, endsWith('Updated'));
      final stored = await StorageService().loadCustomProducts();
      OrderCatalogService.setCustomProducts(stored);
      expect(silk().first.id, moved.id);
      expect(
        silk().map((p) => p.sortOrder).toList(),
        List.generate(original.length, (i) => i + 1),
      );
    },
  );

  test(
    'variant ranking preserves current variant stock and refuses stale variant membership',
    () async {
      final base = CatalogProduct(
        id: 'rank-variants',
        name: 'Rank Test',
        category: 'Soap',
        company: 'Wipro',
        firm: OrderCatalogService.purva,
        rate: 10,
        variants: const [
          ProductPackVariant(label: 'Small', rate: 10, stock: 5, unitsPerCase: 12),
          ProductPackVariant(label: 'Large', rate: 20, stock: 10, unitsPerCase: 24),
        ],
      );
      await provider.addCustomProduct(base);
      await provider.addCustomProduct(
        base.copyWith(
          variants: [
            base.variants.first.copyWith(stock: 99),
            base.variants.last,
          ],
        ),
      );
      await provider.reorderMultiVariantProductVariants(
        product: base,
        orderedVariants: base.variants.reversed.toList(),
      );
      final updated = OrderCatalogService.findProductById(base.id)!;
      expect(
        ProductPackVariant.sortMrpWise(updated.variants).first.label,
        'Large',
      );
      expect(updated.variants.firstWhere((v) => v.label == 'Small').stock, 99);
      await expectLater(
        provider.reorderMultiVariantProductVariants(
          product: base,
          orderedVariants: [base.variants.first],
        ),
        throwsStateError,
      );
      expect(OrderCatalogService.findProductById(base.id)!.variants.length, 2);
    },
  );
}
