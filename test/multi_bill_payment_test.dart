import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:daily_collection_app/models/collection_model.dart';
import 'package:daily_collection_app/models/pending_bill_model.dart';
import 'package:daily_collection_app/providers/collection_provider.dart';
import 'package:daily_collection_app/services/supabase_service.dart';

const firm = 'Purva Enterprises';
final date = DateTime(2026, 12, 22);
PendingBillModel bill(String id, double total, {String business = firm, String shop = 'super', double collected = 0}) => PendingBillModel(
  id: id, businessName: business, routeId: 'r', routeName: 'Route',
  shopId: shop, shopName: 'Super Bazar', invoiceDate: date,
  deliveryDate: date, billNumber: 'INV-$id', totalAmount: total,
  collectedAmount: collected,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late CollectionProvider provider;
  setUp(() async {
    SupabaseService.forceTestOffline = true;
    SharedPreferences.setMockInitialValues({'app_sample_data_initialized_v1': true, 'forced_clean_transactions_v5': true});
    provider = CollectionProvider(autoInitialize: false);
    await provider.initialize();
    await provider.addPendingBill(bill('one', 20000));
    await provider.addPendingBill(bill('two', 25000));
  });
  tearDown(() => provider.dispose());

  Future<CollectionModel> pay({PaymentMode mode = PaymentMode.cash, Map<String, double>? allocations, double total = 40000, String id = 'payment-1'}) => provider.recordPaymentForBills(
    allocations: allocations ?? {'one': 20000, 'two': 20000}, amount: total,
    paymentMode: mode, collectionDate: date, receiptId: id,
    chequeNumber: mode == PaymentMode.cheque ? '001234' : null,
    bankName: mode == PaymentMode.cash ? null : 'Union Bank',
    chequeDate: mode == PaymentMode.cheque ? date : null,
    referenceNumber: 'UTR123',
  );

  for (final mode in PaymentMode.values) {
    test('${mode.name}: one 40000 receipt pays 20000 and leaves 5000 on second bill', () async {
      final receipt = await pay(mode: mode);
      expect(provider.collections.length, 1);
      expect(receipt.collectedAmount, 40000);
      expect(receipt.billAllocations.map((a) => a.amount), [20000, 20000]);
      expect(provider.getPendingBillById('one')!.balanceDue, 0);
      expect(provider.getPendingBillById('one')!.isPaid, true);
      expect(provider.getPendingBillById('two')!.balanceDue, 5000);
      expect(provider.getPendingBillById('two')!.isPartial, true);
      expect(provider.getPendingBillById('two')!.totalAmount, 25000);
      final summaries = provider.getAllBillSummaries(forShopId: 'super');
      expect(summaries.length, 2);
      expect(summaries.fold<double>(0, (s, b) => s + b.totalCollected), 40000);
      expect(summaries.fold<double>(0, (s, b) => s + b.balanceDue), 5000);
      expect(provider.getCollectionsForBill('INV-one', shopId: 'super').single.collectedAmount, 20000);
      expect(provider.getCollectionsForBill('INV-two', shopId: 'super').single.collectedAmount, 20000);
      expect(provider.calculateTotalBilled(provider.collections), 45000);
      expect(provider.calculateTotalBalanceDue(provider.collections), 5000);
      if (mode == PaymentMode.cheque) expect(receipt.isAwaitingClearance, true);
    });
  }

  test('editable allocation is preserved instead of silently reallocating', () async {
    await pay(allocations: {'one': 15000, 'two': 25000});
    expect(provider.getPendingBillById('one')!.balanceDue, 5000);
    expect(provider.getPendingBillById('two')!.balanceDue, 0);
  });

  test('one full cheque covers both bills', () async {
    final receipt = await pay(mode: PaymentMode.cheque, allocations: {'one': 20000, 'two': 25000}, total: 45000);
    expect(receipt.chequeNumber, '001234');
    expect(receipt.chequeDate, date);
    expect(receipt.bankName, 'Union Bank');
    expect(provider.collections.length, 1);
    expect(provider.getPendingBillById('two')!.balanceDue, 0);
  });

  test('same Save retry is idempotent, including concurrent calls', () async {
    final results = await Future.wait([pay(), pay()]);
    expect(results.map((r) => r.id).toSet(), {'payment-1'});
    expect(provider.collections.length, 1);
    expect(provider.getPendingBillById('two')!.collectedAmount, 20000);
  });

  test('cash allocation and original notes roundtrip locally and through legacy cloud schema', () async {
    final receipt = await provider.recordPaymentForBills(
      allocations: {'one': 20000, 'two': 20000}, amount: 40000,
      paymentMode: PaymentMode.cash, collectionDate: date, receiptId: 'cash-roundtrip',
      cashDenominations: {500: 80}, remarks: 'Customer payment',
    );
    final cloud = receipt.toSupabaseJson();
    expect(cloud.containsKey('billAllocations'), false);
    expect(cloud.containsKey('receiptStatus'), false);
    expect(cloud.containsKey('cashDenominations'), false);
    for (final json in [receipt.toJson(), cloud]) {
      final restored = CollectionModel.fromJson(json);
      expect(restored.billAllocations.map((a) => a.toJson()).toList(), receipt.billAllocations.map((a) => a.toJson()).toList());
      expect(restored.cashCountedTotal, 40000);
      expect(restored.remarks, 'Customer payment');
      expect(restored.copyWith(bankName: 'test').billAllocations.length, 2);
    }
    final restoredProvider = CollectionProvider(autoInitialize: false);
    await restoredProvider.initialize();
    expect(restoredProvider.collections.single.billAllocations.length, 2);
    expect(restoredProvider.getPendingBillById('two')!.balanceDue, 5000);
    restoredProvider.dispose();
  });

  test('allocation total, overpayment and invalid money are rejected without mutation', () async {
    for (final allocations in <Map<String, double>>[
      {'one': 20000, 'two': 19000}, {'one': 21000, 'two': 19000},
      {'one': double.nan, 'two': 20000}, {'one': double.infinity},
      {'one': -1, 'two': 40001}, {'one': 0, 'two': 40000},
      {'one': 19999.999, 'two': 20000.001}, {},
    ]) {
      await expectLater(pay(allocations: allocations), throwsA(anything));
      expect(provider.collections, isEmpty);
      expect(provider.getPendingBillById('one')!.collectedAmount, 0);
      expect(provider.getPendingBillById('two')!.collectedAmount, 0);
    }
  });

  test('bills from another outlet or firm cannot share a receipt', () async {
    await provider.addPendingBill(bill('other-outlet', 25000, shop: 'other'));
    await provider.addPendingBill(bill('other-firm', 25000, business: 'Manas Sales'));
    for (final id in ['other-outlet', 'other-firm', 'missing']) {
      await expectLater(pay(allocations: {'one': 20000, id: 20000}), throwsA(anything));
      expect(provider.collections, isEmpty);
    }
  });

  test('latest balance is validated after another payment', () async {
    await provider.recordCollectionForPendingBill(pendingBill: provider.getPendingBillById('two')!, collectedAmount: 10000, paymentMode: PaymentMode.upi, collectionDate: date);
    await expectLater(pay(), throwsStateError);
    expect(provider.collections.length, 1);
    expect(provider.getPendingBillById('one')!.balanceDue, 20000);
    expect(provider.getPendingBillById('two')!.balanceDue, 15000);
  });

  test('deletion reverses every allocation and retains unrelated prior payments', () async {
    await provider.recordCollectionForPendingBill(pendingBill: provider.getPendingBillById('two')!, collectedAmount: 1000, paymentMode: PaymentMode.upi, collectionDate: date);
    await pay();
    await provider.deleteCollection('payment-1');
    expect(provider.getPendingBillById('one')!.balanceDue, 20000);
    expect(provider.getPendingBillById('two')!.balanceDue, 24000);
    expect(provider.collections.single.collectedAmount, 1000);
  });

  test('deleting an old single-bill payment retains new allocations on that bill', () async {
    await provider.recordCollectionForPendingBill(pendingBill: provider.getPendingBillById('two')!, collectedAmount: 1000, paymentMode: PaymentMode.upi, collectionDate: date);
    final originalId = provider.collections.single.id;
    await pay();
    await provider.deleteCollection(originalId);
    expect(provider.getPendingBillById('two')!.collectedAmount, 20000);
  });

  test('bounce reverses all allocations once and preserves original cheque history', () async {
    await pay(mode: PaymentMode.cheque);
    await provider.updateAllocatedChequeStatus('payment-1', bounced: true);
    final bounced = provider.collections.single;
    expect(bounced.isBounced, true);
    expect(bounced.receivedAmount, 40000);
    expect(bounced.collectedAmount, 0);
    expect(provider.getPendingBillById('one')!.balanceDue, 20000);
    expect(provider.getPendingBillById('two')!.balanceDue, 25000);
    expect(provider.getAllBillSummaries(forShopId: 'super').fold<double>(0, (s, b) => s + b.totalCollected), 0);
    final restored = CollectionModel.fromJson(bounced.toSupabaseJson());
    expect(bounced.toSupabaseJson()['collectedAmount'], 0);
    expect(restored.receivedAmount, 40000);
    expect(restored.collectedAmount, 0);
    expect(restored.copyWith(remarks: 'retained').isBounced, true);
    await expectLater(provider.updateAllocatedChequeStatus('payment-1', bounced: true), throwsStateError);
    await provider.deleteCollection('payment-1');
    expect(provider.getPendingBillById('two')!.balanceDue, 25000);
  });

  test('clearing a cheque does not apply allocations twice', () async {
    await pay(mode: PaymentMode.cheque);
    await provider.updateAllocatedChequeStatus('payment-1', bounced: false);
    expect(provider.collections.single.receiptStatus, 'cleared');
    expect(provider.getPendingBillById('two')!.balanceDue, 5000);
    expect(provider.collections.single.collectedAmount, 40000);
  });

  test('cannot delete an individual bill underneath a shared payment', () async {
    await pay();
    await expectLater(provider.deletePendingBill('one'), throwsStateError);
    final summary = provider.getAllBillSummaries(forShopId: 'super').first;
    await expectLater(provider.deleteBillSummary(summary), throwsStateError);
    expect(provider.collections.length, 1);
  });
}
