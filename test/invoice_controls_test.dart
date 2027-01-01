import 'package:daily_collection_app/models/user_model.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:daily_collection_app/models/erp_billing_models.dart';
import 'package:daily_collection_app/models/order_model.dart';
import 'package:daily_collection_app/providers/collection_provider.dart';
import 'package:daily_collection_app/services/order_catalog_service.dart';
import 'package:daily_collection_app/services/supabase_service.dart';
import 'business_integrity_regression_test.dart' show sales, item, firm;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late CollectionProvider provider;
  setUp(() async {
    SupabaseService.forceTestOffline = true;
    SharedPreferences.setMockInitialValues({'app_sample_data_initialized_v1': true, 'forced_clean_transactions_v5': true});
    OrderCatalogService.setCustomProducts([]);
    OrderCatalogService.setReservedOrderStock([]);
    provider = CollectionProvider(autoInitialize: false);
    await provider.initialize();
    provider.setCurrentUser(UserModel.getInitialUsers().firstWhere((u) => u.isSuperAdmin));
    await provider.addCustomProduct(CatalogProduct(id:'review_product', name:'Review product', company:'Review', category:'Review', firm:firm, packing:'1 piece', mrp:20, rate:10, purchaseRate:6, unitsPerCase:1, stock:100));
  });
  tearDown(() {
    provider.dispose();
    SupabaseService().testInvoiceNumberClaimer = null;
    SupabaseService.forceTestOffline = null;
  });
  test('server-issued number replaces stale preview and saving same draft is idempotent', () async {
    var calls = 0;
    SupabaseService().testInvoiceNumberClaimer = (_, _, _) async { calls++; return 'P262700999'; };
    final saved = await provider.createSalesBill(sales());
    expect(saved.billNumber, 'P262700999');
    expect(provider.allPendingBills.single.billNumber, 'P262700999');
    await provider.createSalesBill(sales());
    expect(calls, 1);
    expect(OrderCatalogService.getBaseStock('review_product'), 90);
  });
  test('offline number check leaves stock, sales and collections unchanged', () async {
    SupabaseService().testInvoiceNumberClaimer = (_, _, _) async => throw StateError('offline');
    await expectLater(provider.createSalesBill(sales()), throwsStateError);
    expect(provider.salesBills, isEmpty);
    expect(provider.allPendingBills, isEmpty);
    expect(OrderCatalogService.getBaseStock('review_product'), 100);
  });
  test('blank reserves only; filling it keeps number and creates stock/pending once', () async {
    final blank = await provider.createSalesBill(sales().copyWith(status:'Reserved', items:[], subtotal:0, totalGst:0, grandTotal:0));
    expect(provider.allPendingBills, isEmpty);
    expect(OrderCatalogService.getBaseStock('review_product'), 100);
    final reopened = CollectionProvider(autoInitialize:false);
    await reopened.initialize();
    expect(reopened.allPendingBills, isEmpty);
    expect(reopened.salesBills.single.status, 'Reserved');
    reopened.dispose();
    final filled = await provider.updateSalesBill(existingBill:blank,
      updatedDraft:blank.copyWith(items:[item(10)], subtotal:100, grandTotal:100, salesmanName:'Akash'));
    expect(filled.billNumber, blank.billNumber);
    expect(filled.status, 'Billed');
    expect(filled.salesmanName, 'Akash');
    expect(provider.allPendingBills.length, 1);
    expect(OrderCatalogService.getBaseStock('review_product'), 90);
  });
  test('cancel clears active products and amounts, retains audit and restores stock only once', () async {
    final saved = await provider.createSalesBill(sales());
    await provider.cancelSalesBill(saved.id);
    final cancelled = provider.salesBills.single;
    expect(cancelled.status, 'Cancelled');
    expect(cancelled.items, isEmpty);
    expect(cancelled.cancelledItems.length, 1);
    expect(cancelled.grandTotal, 0);
    expect(cancelled.billNumber, saved.billNumber);
    expect(OrderCatalogService.getBaseStock('review_product'), 100);
    expect(SalesBillModel.fromJson(cancelled.toJson()).cancelledItems.length, 1);
    await provider.cancelSalesBill(saved.id);
    await provider.deleteSalesBill(saved.id);
    expect(OrderCatalogService.getBaseStock('review_product'), 100);
  });
  test('editing cannot replace invoice number or company', () async {
    final saved = await provider.createSalesBill(sales());
    await expectLater(provider.updateSalesBill(existingBill:saved, updatedDraft:saved.copyWith(billNumber:'CUSTOM-9')), throwsStateError);
    await expectLater(provider.updateSalesBill(existingBill:saved, updatedDraft:saved.copyWith(firm:'Manas Sales')), throwsStateError);
    expect(provider.salesBills.single.billNumber, saved.billNumber);
    expect(OrderCatalogService.getBaseStock('review_product'), 90);
  });
}
