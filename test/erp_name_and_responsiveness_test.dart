import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:daily_collection_app/models/erp_billing_models.dart';
import 'package:daily_collection_app/models/order_model.dart';
import 'package:daily_collection_app/models/pending_bill_model.dart';
import 'package:daily_collection_app/providers/auth_provider.dart';
import 'package:daily_collection_app/providers/collection_provider.dart';
import 'package:daily_collection_app/services/order_catalog_service.dart';
import 'package:daily_collection_app/services/storage_service.dart';
import 'package:daily_collection_app/services/supabase_service.dart';
import 'package:daily_collection_app/widgets/erp_sales_invoice_builder.dart';
import 'sync_engine_test.dart' show FakeSupabaseService, InMemoryCloudDatabase;

const sku = 'manas_dabur_gulabari_60ml_rs_30_cl96';
const newName = 'GULABARI 60ML Rs.32 CL96';

class SlowReadCloud extends FakeSupabaseService {
  Completer<CloudFetchResult<CatalogProduct>>? productRead;
  Completer<void>? readStarted;
  SlowReadCloud(super.db);

  @override
  Future<CloudFetchResult<CatalogProduct>> fetchCustomProductsWithStatus() {
    if (productRead != null) {
      readStarted?.complete();
      return productRead!.future;
    }
    return super.fetchCustomProductsWithStatus();
  }

  @override
  Future<bool> saveCustomProduct(CatalogProduct product) async {
    if (SupabaseService.localTransactionActive) return false;
    return super.saveCustomProduct(product);
  }

  @override
  Future<bool> saveCustomProductsBulk(List<CatalogProduct> products) async {
    if (SupabaseService.localTransactionActive) return false;
    return super.saveCustomProductsBulk(products);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late CollectionProvider provider;
  late SlowReadCloud cloud;
  late CatalogProduct original;
  setUp(() async {
    SharedPreferences.setMockInitialValues({
      'app_sample_data_initialized_v1': true,
    });
    SupabaseService.forceTestOffline = true;
    OrderCatalogService.setCustomProducts([]);
    OrderCatalogService.setHiddenProductIds([]);
    OrderCatalogService.setReservedOrderStock([]);
    original = OrderCatalogService.findProductById(sku)!;
    cloud = SlowReadCloud(InMemoryCloudDatabase());
    provider = CollectionProvider(supabase: cloud, autoInitialize: false);
    await provider.initialize();
    await provider.addCustomProduct(
      original.copyWith(
        name: newName,
        customNameLock: true,
        mrp: 32,
        rate: 24.65,
        stock: 141,
      ),
    );
  });
  tearDown(() => provider.dispose());

  ErpBillLineItem line(String name) => ErpBillLineItem(
    productId: sku,
    productName: name,
    unitsPerCase: 96,
    units: 1,
    rate: 24.65,
    mrp: 32,
  );

  test(
    'renamed name survives bill, order, JSON and later catalog edits',
    () async {
      final item = line(newName);
      expect(
        OrderCatalogService.findProductById(sku)!.tallyDisplayName(),
        newName,
      );
      expect(item.tallyBillDisplayName, newName);
      expect(
        ErpBillLineItem.fromJson(item.toJson()).tallyBillDisplayName,
        newName,
      );
      expect(
        OrderItem.fromJson(item.toOrderItem().toJson()).displayName,
        newName,
      );
      expect(
        line(original.name).tallyBillDisplayName,
        'GULABARI 60ML Rs.30 CL96',
      );
      await provider.addCustomProduct(
        OrderCatalogService.findProductById(
          sku,
        )!.copyWith(name: 'GULABARI Revised Again'),
      );
      expect(item.tallyBillDisplayName, newName);
      expect(
        line(original.name).tallyBillDisplayName,
        'GULABARI 60ML Rs.30 CL96',
      );
    },
  );

  test(
    'product index refreshes after edit, stock changes and hide/unhide',
    () async {
      expect(OrderCatalogService.findProductById(sku)!.name, newName);
      await provider.adjustProductVariantStock(
        productId: sku,
        newStockUnits: 150,
      );
      expect(OrderCatalogService.findProductById(sku)!.stock, 150);
      OrderCatalogService.setHiddenProductIds([sku]);
      expect(OrderCatalogService.findProductById(sku), isNull);
      OrderCatalogService.setHiddenProductIds([]);
      expect(OrderCatalogService.findProductById(sku)!.stock, 150);
    },
  );

  test(
    'stock Set completes while a cloud read is stalled; late data is discarded',
    () async {
      await provider.syncAllWithCloud(
        notify: false,
        scopes: {CollectionProvider.syncScopeProducts},
      );
      final old = OrderCatalogService.findProductById(sku)!;
      cloud.productRead = Completer();
      cloud.readStarted = Completer();
      final sync = provider.syncAllWithCloud(
        notify: false,
        scopes: {CollectionProvider.syncScopeProducts},
      );
      await cloud.readStarted!.future;
      final watch = Stopwatch()..start();
      await provider
          .adjustProductVariantStock(productId: sku, newStockUnits: 160)
          .timeout(const Duration(seconds: 2));
      watch.stop();
      print(
        'Stock Set during stalled cloud read: ${watch.elapsedMilliseconds} ms',
      );
      expect(cloud.productRead!.isCompleted, isFalse);
      expect(await sync, isFalse);
      expect(OrderCatalogService.findProductById(sku)!.stock, 160);
      expect(
        (await StorageService().loadCustomProducts())
            .singleWhere((p) => p.id == sku)
            .stock,
        160,
      );
      expect(
        (await SharedPreferences.getInstance()).getStringList(
          'dirty_product_ids_v1',
        ),
        contains(sku),
      );
      cloud.productRead!.complete(
        CloudFetchResult(success: true, items: [old]),
      );
      await Future<void>.delayed(Duration.zero);
      expect(OrderCatalogService.findProductById(sku)!.stock, 160);
      cloud.productRead = null;
      await provider.syncAllWithCloud(
        notify: false,
        scopes: {CollectionProvider.syncScopeProducts},
      );
      expect(cloud.db.products[sku]!.stock, 160);
      expect(
        (await SharedPreferences.getInstance()).getStringList(
          'dirty_product_ids_v1',
        ),
        isNot(contains(sku)),
      );
    },
  );

  test(
    'bill deletion completes during a stalled download and remains deleted',
    () async {
      final date = DateTime(2026, 12, 22);
      await provider.addPendingBill(
        PendingBillModel(
          id: 'slow_delete',
          businessName: 'Manas Sales',
          routeId: 'r',
          routeName: 'Route',
          shopId: 's',
          shopName: 'Shop',
          invoiceDate: date,
          deliveryDate: date,
          billNumber: 'SLOW-1',
          totalAmount: 100,
        ),
      );
      cloud.productRead = Completer();
      cloud.readStarted = Completer();
      final sync = provider.syncAllWithCloud(
        notify: false,
        scopes: {CollectionProvider.syncScopeProducts},
      );
      await cloud.readStarted!.future;
      final watch = Stopwatch()..start();
      await provider
          .deletePendingBill('slow_delete')
          .timeout(const Duration(seconds: 2));
      print(
        'Bill delete during stalled cloud read: ${watch.elapsedMilliseconds} ms',
      );
      expect(cloud.productRead!.isCompleted, isFalse);
      expect(await sync, isFalse);
      expect(
        (await StorageService().loadPendingBills()).any(
          (b) => b.id == 'slow_delete',
        ),
        isFalse,
      );
      cloud.productRead!.complete(
        const CloudFetchResult(success: true, items: []),
      );
      await Future<void>.delayed(Duration.zero);
      expect(provider.pendingBills.any((b) => b.id == 'slow_delete'), isFalse);
    },
  );

  testWidgets(
    'Manual Sales Bill selection shows Rs.32 instead of bundled Rs.30',
    (tester) async {
      tester.view.physicalSize = const Size(1500, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final firm = ValueNotifier('Manas Sales');
      addTearDown(firm.dispose);
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: provider),
            ChangeNotifierProvider(create: (_) => AuthProvider()),
          ],
          child: MaterialApp(
            home: Scaffold(body: ErpSalesInvoiceBuilder(firmNotifier: firm)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('tally_sales_item_search')),
        'gul 32',
      );
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const ValueKey('alloc_ut_field')), '1');
      await tester.tap(find.byKey(const ValueKey('alloc_confirm_btn')));
      await tester.pumpAndSettle();
      expect(find.text(newName), findsWidgets);
      expect(find.text('GULABARI 60ML Rs.30 CL96'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
