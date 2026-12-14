import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:daily_collection_app/models/collection_model.dart';
import 'package:daily_collection_app/models/order_model.dart';
import 'package:daily_collection_app/models/pending_bill_model.dart';
import 'package:daily_collection_app/models/erp_billing_models.dart';
import 'package:daily_collection_app/models/payment_mode.dart';
import 'package:daily_collection_app/providers/collection_provider.dart';
import 'package:daily_collection_app/services/order_catalog_service.dart';

Future<CollectionProvider> createProvider() async {
  final provider = CollectionProvider(autoInitialize: false);
  await provider.initialize();
  return provider;
}

void main() {
  SharedPreferences.setMockInitialValues({});
  TestWidgetsFlutterBinding.ensureInitialized();

  test('credits increase stock', () async {
    final provider = await createProvider();
    final productId = 'purva_fena_detergents_wash_fena_detergent_powder';
    OrderCatalogService.setCustomProducts([
      CatalogProduct(
        id: productId,
        name: 'Fena Detergent Powder',
        category: 'Home Care',
        company: 'Fena',
        firm: 'Purva Enterprises',
        packing: '₹10 • 110 g (8.80 kg)',
        mrp: 10.0,
        rate: 7.49,
        purchaseRate: 6.03,
        gstPercent: 18.0,
        hsnCode: '34029011',
        unitsPerCase: 72,
        stock: 100.0,
      ),
    ]);

    await provider.addCreditNote(
      partyId: 'cust-1',
      partyName: 'Test Customer',
      referenceBillNumber: 'REF-001',
      referencePendingBillId: 'pending-1',
      items: [
        ErpBillLineItem(
          productId: productId,
          productName: 'Fena Detergent Powder',
          variantLabel: null,
          company: 'Fena',
          category: 'Home Care',
          subcategory: 'Detergents & Wash',
          unit: 'Pcs',
          unitsPerCase: 72,
          cases: 0,
          units: 5,
          mrp: 10.0,
          rate: 7.49,
          gstPercent: 18.0,
          hsnCode: '34029011',
          isSchemeFree: false,
        ),
      ],
      subtotal: 37.45,
      totalGst: 6.74,
      roundOff: 0.0,
      grandTotal: 44.19,
    );

    final newStock = OrderCatalogService.getLiveStock(productId);
    expect(newStock, greaterThan(100.0),
        reason: 'Credit note should increase stock by 5 units');
  });

  test('debits decrease stock', () async {
    final provider = await createProvider();
    final productId = 'purva_fena_detergents_wash_fena_detergent_powder';
    OrderCatalogService.setCustomProducts([
      CatalogProduct(
        id: productId,
        name: 'Fena Detergent Powder',
        category: 'Home Care',
        company: 'Fena',
        firm: 'Purva Enterprises',
        packing: '₹10 • 110 g (8.80 kg)',
        mrp: 10.0,
        rate: 7.49,
        purchaseRate: 6.03,
        gstPercent: 18.0,
        hsnCode: '34029011',
        unitsPerCase: 72,
        stock: 100.0,
      ),
    ]);

    await provider.addDebitNote(
      partyId: 'supp-1',
      partyName: 'Test Supplier',
      referenceBillNumber: 'REF-001',
      referencePendingBillId: 'pending-1',
      items: [
        ErpBillLineItem(
          productId: productId,
          productName: 'Fena Detergent Powder',
          variantLabel: null,
          company: 'Fena',
          category: 'Home Care',
          subcategory: 'Detergents & Wash',
          unit: 'Pcs',
          unitsPerCase: 72,
          cases: 0,
          units: 5,
          mrp: 10.0,
          rate: 7.49,
          gstPercent: 18.0,
          hsnCode: '34029011',
          isSchemeFree: false,
        ),
      ],
      subtotal: 37.45,
      totalGst: 6.74,
      roundOff: 0.0,
      grandTotal: 44.19,
    );

    final newStock = OrderCatalogService.getLiveStock(productId);
    expect(newStock, lessThan(100.0),
        reason: 'Debit note should decrease stock by 5 units');
  });

  test('cancel credit reverses stock', () async {
    final provider = await createProvider();
    final productId = 'purva_fena_detergents_wash_fena_detergent_powder';
    OrderCatalogService.setCustomProducts([
      CatalogProduct(
        id: productId,
        name: 'Fena Detergent Powder',
        category: 'Home Care',
        company: 'Fena',
        firm: 'Purva Enterprises',
        packing: '₹10 • 110 g (8.80 kg)',
        mrp: 10.0,
        rate: 7.49,
        purchaseRate: 6.03,
        gstPercent: 18.0,
        hsnCode: '34029011',
        unitsPerCase: 72,
        stock: 100.0,
      ),
    ]);

    await provider.addCreditNote(
      partyId: 'cust-1',
      partyName: 'Test Customer',
      referenceBillNumber: 'REF-001',
      referencePendingBillId: 'pending-1',
      items: [
        ErpBillLineItem(
          productId: productId,
          productName: 'Fena Detergent Powder',
          variantLabel: null,
          company: 'Fena',
          category: 'Home Care',
          subcategory: 'Detergents & Wash',
          unit: 'Pcs',
          unitsPerCase: 72,
          cases: 0,
          units: 5,
          mrp: 10.0,
          rate: 7.49,
          gstPercent: 18.0,
          hsnCode: '34029011',
          isSchemeFree: false,
        ),
      ],
      subtotal: 37.45,
      totalGst: 6.74,
      roundOff: 0.0,
      grandTotal: 44.19,
    );

    final noteId = provider.creditNotes.first.id;
    await provider.cancelDebitCreditNote(noteId);

    final stockAfterCancel = OrderCatalogService.getLiveStock(productId);
    expect(stockAfterCancel, equals(100.0),
        reason: 'After cancel credit note, stock should revert to initial value');
  });

  test('cancel debit reverses stock', () async {
    final provider = await createProvider();
    final productId = 'purva_fena_detergents_wash_fena_detergent_powder';
    OrderCatalogService.setCustomProducts([
      CatalogProduct(
        id: productId,
        name: 'Fena Detergent Powder',
        category: 'Home Care',
        company: 'Fena',
        firm: 'Purva Enterprises',
        packing: '₹10 • 110 g (8.80 kg)',
        mrp: 10.0,
        rate: 7.49,
        purchaseRate: 6.03,
        gstPercent: 18.0,
        hsnCode: '34029011',
        unitsPerCase: 72,
        stock: 100.0,
      ),
    ]);

    await provider.addDebitNote(
      partyId: 'supp-1',
      partyName: 'Test Supplier',
      referenceBillNumber: 'REF-001',
      referencePendingBillId: 'pending-1',
      items: [
        ErpBillLineItem(
          productId: productId,
          productName: 'Fena Detergent Powder',
          variantLabel: null,
          company: 'Fena',
          category: 'Home Care',
          subcategory: 'Detergents & Wash',
          unit: 'Pcs',
          unitsPerCase: 72,
          cases: 0,
          units: 5,
          mrp: 10.0,
          rate: 7.49,
          gstPercent: 18.0,
          hsnCode: '34029011',
          isSchemeFree: false,
        ),
      ],
      subtotal: 37.45,
      totalGst: 6.74,
      roundOff: 0.0,
      grandTotal: 44.19,
    );

    final noteId = provider.debitNotes.first.id;
    await provider.cancelDebitCreditNote(noteId);

    final stockAfterCancel = OrderCatalogService.getLiveStock(productId);
    expect(stockAfterCancel, equals(100.0),
        reason: 'After cancel debit note, stock should revert to initial value');
  });

  test('scheme-free items should not affect stock', () async {
    final provider = await createProvider();
    final productId = 'purva_fena_detergents_wash_fena_detergent_powder';
    OrderCatalogService.setCustomProducts([
      CatalogProduct(
        id: productId,
        name: 'Fena Detergent Powder',
        category: 'Home Care',
        company: 'Fena',
        firm: 'Purva Enterprises',
        packing: '₹10 • 110 g (8.80 kg)',
        mrp: 10.0,
        rate: 7.49,
        purchaseRate: 6.03,
        gstPercent: 18.0,
        hsnCode: '34029011',
        unitsPerCase: 72,
        stock: 100.0,
      ),
    ]);

    await provider.addCreditNote(
      partyId: 'cust-1',
      partyName: 'Test Customer',
      referenceBillNumber: 'REF-001',
      referencePendingBillId: 'pending-1',
      items: [
        ErpBillLineItem(
          productId: productId,
          productName: 'Fena Detergent Powder',
          variantLabel: null,
          company: 'Fena',
          category: 'Home Care',
          subcategory: 'Detergents & Wash',
          unit: 'Pcs',
          unitsPerCase: 72,
          cases: 0,
          units: 5,
          mrp: 10.0,
          rate: 7.49,
          gstPercent: 18.0,
          hsnCode: '34029011',
          isSchemeFree: true,
        ),
      ],
      subtotal: 0.0,
      totalGst: 0.0,
      roundOff: 0.0,
      grandTotal: 0.0,
    );

    final newStock = OrderCatalogService.getLiveStock(productId);
    expect(newStock, equals(100.0),
        reason: 'Scheme-free items should not affect stock');
  });

  test('double cancel should be idempotent', () async {
    final provider = await createProvider();
    final productId = 'purva_fena_detergents_wash_fena_detergent_powder';
    OrderCatalogService.setCustomProducts([
      CatalogProduct(
        id: productId,
        name: 'Fena Detergent Powder',
        category: 'Home Care',
        company: 'Fena',
        firm: 'Purva Enterprises',
        packing: '₹10 • 110 g (8.80 kg)',
        mrp: 10.0,
        rate: 7.49,
        purchaseRate: 6.03,
        gstPercent: 18.0,
        hsnCode: '34029011',
        unitsPerCase: 72,
        stock: 100.0,
      ),
    ]);

    await provider.addCreditNote(
      partyId: 'cust-1',
      partyName: 'Test Customer',
      referenceBillNumber: 'REF-001',
      referencePendingBillId: 'pending-1',
      items: [
        ErpBillLineItem(
          productId: productId,
          productName: 'Fena Detergent Powder',
          variantLabel: null,
          company: 'Fena',
          category: 'Home Care',
          subcategory: 'Detergents & Wash',
          unit: 'Pcs',
          unitsPerCase: 72,
          cases: 0,
          units: 5,
          mrp: 10.0,
          rate: 7.49,
          gstPercent: 18.0,
          hsnCode: '34029011',
          isSchemeFree: false,
        ),
      ],
      subtotal: 37.45,
      totalGst: 6.74,
      roundOff: 0.0,
      grandTotal: 44.19,
    );

    final noteId = provider.creditNotes.first.id;
    await provider.cancelDebitCreditNote(noteId);
    final stockAfterFirstCancel = OrderCatalogService.getLiveStock(productId);
    expect(stockAfterFirstCancel, equals(100.0),
        reason: 'First cancel should revert stock');

    await provider.cancelDebitCreditNote(noteId);
    final stockAfterSecondCancel = OrderCatalogService.getLiveStock(productId);
    expect(stockAfterSecondCancel, equals(100.0),
        reason: 'Second cancel should not further change stock');
  });
}