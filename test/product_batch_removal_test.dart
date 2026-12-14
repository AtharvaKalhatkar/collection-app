import 'package:flutter_test/flutter_test.dart';
import 'package:daily_collection_app/models/order_model.dart';
import 'package:daily_collection_app/services/order_catalog_service.dart';

void main() {
  group('batch removal', () {
    test(
      'clears batches without changing product or variant stock and rates',
      () {
        final product = CatalogProduct(
          id: 'batch-removal-test',
          name: 'Test Product',
          category: 'Test',
          company: 'Test',
          firm: OrderCatalogService.purva,
          rate: 9.5,
          purchaseRate: 7.25,
          stock: 12,
          maintainInBatches: true,
          batches: [
            ProductBatch(
              id: 'batch-1',
              batchNo: 'B-01',
              saleRate: 9.5,
              purchaseRate: 7.25,
              stock: 12,
            ),
          ],
          variants: const [
            ProductPackVariant(
              label: 'Pack A',
              unitsPerCase: 1,
              rate: 4.5,
              purchaseRate: 3.25,
              stock: 6,
            ),
          ],
        );

        final result = product.withoutBatchTracking();

        expect(result.batches, isEmpty);
        expect(result.maintainInBatches, isFalse);
        expect(result.stock, 12);
        expect(result.rate, 9.5);
        expect(result.purchaseRate, 7.25);
        expect(result.variants.single.stock, 6);
        expect(result.variants.single.rate, 4.5);
        expect(result.variants.single.purchaseRate, 3.25);
      },
    );

    test('ignores legacy batch references and does not create new batches', () {
      const product = CatalogProduct(
        id: 'batchless-stock-test',
        name: 'Test Product',
        category: 'Test',
        company: 'Test',
        firm: OrderCatalogService.manas,
        rate: 9.5,
        stock: 12,
      );
      OrderCatalogService.setCustomProducts([product]);
      addTearDown(() => OrderCatalogService.setCustomProducts(const []));

      final result = OrderCatalogService.applyStockAndRatesDetailed(
        productId: product.id,
        batchId: 'legacy-batch-id',
        stockDeltaUnits: 3,
        autoCreateBatchOnRateChange: true,
      );

      expect(result.batch, isNull);
      expect(result.product.batches, isEmpty);
      expect(result.product.stock, 15);
    });
  });
}
