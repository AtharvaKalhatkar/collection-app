import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:daily_collection_app/models/erp_billing_models.dart';
import 'package:daily_collection_app/models/order_model.dart';
import 'package:daily_collection_app/models/pending_bill_model.dart';
import 'package:daily_collection_app/models/collection_model.dart';
import 'package:daily_collection_app/providers/collection_provider.dart';
import 'package:daily_collection_app/services/order_catalog_service.dart';
import 'package:daily_collection_app/services/supabase_service.dart';

const firm = 'Purva Enterprises';
final date = DateTime(2026, 12, 21);
ErpBillLineItem item(int units, {double rate = 10}) => ErpBillLineItem(
  productId: 'review_product',
  productName: 'Review product',
  unitsPerCase: 1,
  units: units,
  rate: rate,
);
PendingBillModel pending(String id, {String business = firm}) =>
    PendingBillModel(
      id: id,
      businessName: business,
      routeId: 'r',
      routeName: 'Route',
      shopId: 's',
      shopName: 'Shop',
      invoiceDate: date,
      deliveryDate: date,
      billNumber: 'INV-1',
      totalAmount: 100,
    );
SalesBillModel sales() => SalesBillModel(
  id: 'review_sales',
  billNumber: 'INV-1',
  firm: firm,
  routeId: '',
  routeName: '',
  shopId: '',
  shopName: 'Shop',
  billDate: date,
  items: [item(10)],
  subtotal: 100,
  totalGst: 0,
  grandTotal: 100,
  pendingBillId: 'pb_sb_review',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late CollectionProvider provider;
  setUp(() async {
    SupabaseService.forceTestOffline = true;
    SharedPreferences.setMockInitialValues({
      'app_sample_data_initialized_v1': true,
    });
    OrderCatalogService.setCustomProducts([]);
    OrderCatalogService.setReservedOrderStock([]);
    provider = CollectionProvider(autoInitialize: false);
    await provider.initialize();
    await provider.addCustomProduct(
      CatalogProduct(
        id: 'review_product',
        name: 'Review product',
        company: 'Review',
        category: 'Review',
        firm: firm,
        packing: '1 piece',
        mrp: 20,
        rate: 10,
        purchaseRate: 6,
        unitsPerCase: 1,
        stock: 100,
      ),
    );
  });
  tearDown(() {
    provider.dispose();
  });

  test(
    'cheque scan survives full settlement and local/cloud metadata roundtrip',
    () async {
      final bill = pending('cheque_full');
      await provider.addPendingBill(bill);
      await provider.recordSplitCollectionForPendingBill(
        pendingBill: bill,
        splits: [
          (
            mode: PaymentMode.cheque,
            amount: 100.0,
            bankName: 'HDFC Bank',
            chequeNumber: '001234',
            referenceNumber: null,
          ),
        ],
        collectionDate: date,
        chequeDate: date,
        chequePhotoBase64: 'cheque-proof',
      );
      final saved = provider.collections.single;
      expect(saved.collectedAmount, 100);
      expect(saved.allPhotos, ['cheque-proof']);
      for (final json in [saved.toJson(), saved.toSupabaseJson()]) {
        final restored = CollectionModel.fromJson(json);
        expect(restored.chequeNumber, '001234');
        expect(restored.bankName, 'HDFC Bank');
        expect(restored.chequeDate, date);
        expect(restored.allPhotos, ['cheque-proof']);
      }
    },
  );

  test('main collection cheque scan survives later cash settlement', () async {
    final bill = pending('cheque_partial');
    await provider.addPendingBill(bill);
    await provider.recordCollectionForPendingBill(
      pendingBill: bill,
      collectedAmount: 40,
      paymentMode: PaymentMode.cheque,
      collectionDate: date,
      chequeNumber: '001234',
      bankName: 'HDFC Bank',
      chequePhotoBase64: 'cheque-proof',
      remarks: 'Cheque Date: 21 Dec 2026',
    );
    await provider.recordCollectionForPendingBill(
      pendingBill: bill,
      collectedAmount: 60,
      paymentMode: PaymentMode.cash,
      collectionDate: date,
    );
    final saved = provider.collections.singleWhere(
      (c) => c.paymentMode == PaymentMode.cheque,
    );
    expect(saved.allPhotos, ['cheque-proof']);
    expect(saved.chequeDate, date);
    expect(provider.getPendingBillById(bill.id)!.balanceDue, 0);
  });

  test(
    'unchanged purchase with repeated SKU must not add stock again',
    () async {
      final bill = PurchaseBillModel(
        id: 'p',
        billNumber: 'P1',
        firm: firm,
        supplierName: 'Supplier',
        purchaseDate: date,
        items: [item(10), item(5)],
        subtotal: 150,
        totalGst: 0,
        grandTotal: 150,
      );
      await provider.savePurchaseBill(bill);
      expect(OrderCatalogService.getBaseStock('review_product'), 115);
      await provider.savePurchaseBill(bill);
      expect(OrderCatalogService.getBaseStock('review_product'), 115);
    },
  );

  test('return note must preserve distinct purchase and sale prices', () async {
    await provider.addCreditNote(
      partyId: 's',
      partyName: 'Shop',
      referencePendingBillId: null,
      referenceBillNumber: null,
      items: [item(1)],
      subtotal: 10,
      totalGst: 0,
      roundOff: 0,
      grandTotal: 10,
    );
    expect(
      OrderCatalogService.findProductById('review_product')!.purchaseRate,
      6,
    );
  });

  test('debit cancellation must not invent unavailable stock', () async {
    await provider.adjustProductVariantStock(
      productId: 'review_product',
      newStockUnits: 3,
    );
    final note = await provider.addDebitNote(
      partyId: 'supplier',
      partyName: 'Supplier',
      referencePendingBillId: null,
      referenceBillNumber: null,
      items: [item(10)],
      subtotal: 100,
      totalGst: 0,
      roundOff: 0,
      grandTotal: 100,
    );
    expect(OrderCatalogService.getBaseStock('review_product'), 0);
    await provider.cancelDebitCreditNote(note.id);
    expect(OrderCatalogService.getBaseStock('review_product'), 3);
  });

  test('Purva receipt must not settle a same-number Manas invoice', () async {
    await provider.addPendingBill(pending('purva'));
    await provider.addPendingBill(pending('manas', business: 'Manas Sales'));
    await provider.addCollection(
      CollectionModel(
        id: 'receipt',
        businessName: firm,
        shopId: 's',
        shopName: 'Shop',
        routeId: 'r',
        routeName: 'Route',
        billNumber: 'INV-1',
        billAmount: 100,
        collectedAmount: 100,
        balanceRemaining: 0,
        paymentMode: PaymentMode.cash,
        salesmanName: 'Staff',
        collectedAt: date,
        billDate: date,
      ),
      sendAutoWhatsApp: false,
    );
    expect(provider.getPendingBillById('manas')!.collectedAmount, 0);
  });

  test('cancelled invoice must stay cancelled after reopening app', () async {
    await provider.createSalesBill(sales());
    await provider.cancelSalesBill('review_sales');
    expect(provider.getPendingBillById('pb_sb_review')!.status, 'cancelled');
    final reopened = CollectionProvider(autoInitialize: false);
    addTearDown(reopened.dispose);
    await reopened.initialize();
    expect(reopened.getPendingBillById('pb_sb_review')!.status, 'cancelled');
  });

  test('referenced credit note must reduce customer outstanding', () async {
    await provider.addPendingBill(pending('invoice'));
    await provider.addCreditNote(
      partyId: 's',
      partyName: 'Shop',
      referencePendingBillId: 'invoice',
      referenceBillNumber: 'INV-1',
      items: [item(2)],
      subtotal: 20,
      totalGst: 0,
      roundOff: 0,
      grandTotal: 20,
    );
    expect(provider.getTotalBalanceForShop('s'), 80);
  });

  test('stale payment form must not record more than outstanding', () async {
    final stale = pending('invoice');
    await provider.addPendingBill(stale);
    await provider.recordCollectionForPendingBill(
      pendingBill: stale,
      collectedAmount: 60,
      paymentMode: PaymentMode.cash,
      collectionDate: date,
    );
    await provider.recordCollectionForPendingBill(
      pendingBill: stale,
      collectedAmount: 60,
      paymentMode: PaymentMode.cash,
      collectionDate: date,
    );
    final received = provider
        .getCollectionsForBill('INV-1', shopId: 's')
        .fold<double>(0, (sum, c) => sum + c.collectedAmount);
    expect(received, lessThanOrEqualTo(100));
  });

  test('cancelled full credit restores receivable after restart', () async {
    await provider.addPendingBill(pending('invoice'));
    final note = await provider.addCreditNote(
      partyId: 's',
      partyName: 'Shop',
      referencePendingBillId: 'invoice',
      referenceBillNumber: 'INV-1',
      items: [item(10)],
      subtotal: 100,
      totalGst: 0,
      roundOff: 0,
      grandTotal: 100,
    );
    expect(provider.getPendingBillById('invoice')!.balanceDue, 0);
    await provider.cancelDebitCreditNote(note.id);
    final reopened = CollectionProvider(autoInitialize: false);
    addTearDown(reopened.dispose);
    await reopened.initialize();
    final bill = reopened.getPendingBillById('invoice')!;
    expect(bill.balanceDue, 100);
    expect(bill.isPaid, isFalse);
  });

  test('simultaneous stale payment submissions are serialized', () async {
    final stale = pending('invoice');
    await provider.addPendingBill(stale);
    await Future.wait(
      List.generate(
        2,
        (_) => provider.recordCollectionForPendingBill(
          pendingBill: stale,
          collectedAmount: 60,
          paymentMode: PaymentMode.cash,
          collectionDate: date,
        ),
      ),
    );
    final received = provider
        .getCollectionsForBill('INV-1', shopId: 's')
        .fold<double>(0, (sum, c) => sum + c.collectedAmount);
    expect(received, 100);
    expect(provider.getPendingBillById('invoice')!.balanceDue, 0);
  });

  test('saving same sales ID twice must not deduct stock twice', () async {
    final bill = sales();
    await provider.createSalesBill(bill);
    expect(OrderCatalogService.getBaseStock('review_product'), 90);
    await provider.createSalesBill(bill);
    expect(OrderCatalogService.getBaseStock('review_product'), 90);
  });
}
