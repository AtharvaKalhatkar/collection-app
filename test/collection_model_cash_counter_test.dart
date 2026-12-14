import 'package:daily_collection_app/models/collection_model.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  CollectionModel makeCollection() => CollectionModel(
    id: 'collection-1',
    businessName: 'Purva Enterprises',
    shopId: 'shop-1',
    shopName: 'Outlet 1',
    routeId: 'route-1',
    routeName: 'Route 1',
    billNumber: 'INV-1',
    billAmount: 1200,
    collectedAmount: 1020,
    paymentMode: PaymentMode.cash,
    remarks: 'Received at outlet',
    cashDenominations: const {500: 2, 20: 1},
    salesmanName: 'Driver One',
  );

  test('cash counts survive local JSON and copyWith', () {
    final collection = makeCollection();
    final restored = CollectionModel.fromJson(collection.toJson());
    final copied = collection.copyWith(remarks: 'Updated remark');

    expect(restored.cashDenominations, {500: 2, 20: 1});
    expect(restored.cashCountedTotal, 1020);
    expect(copied.cashDenominations, {500: 2, 20: 1});
  });

  test(
    'cash counts round-trip through the existing Supabase remarks column',
    () {
      final collection = makeCollection();
      final cloudJson = collection.toSupabaseJson();
      final restored = CollectionModel.fromJson(cloudJson);

      expect(cloudJson.containsKey('cashDenominations'), isFalse);
      expect(cloudJson['remarks'], startsWith('__CASH_COUNTER_V1__:'));
      expect(restored.remarks, 'Received at outlet');
      expect(restored.cashDenominations, {500: 2, 20: 1});
      expect(restored.cashCountedTotal, 1020);
    },
  );
}
