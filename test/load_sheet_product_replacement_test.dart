import 'package:daily_collection_app/models/erp_billing_models.dart';
import 'package:daily_collection_app/models/order_model.dart';
import 'package:daily_collection_app/models/user_model.dart';
import 'package:daily_collection_app/providers/auth_provider.dart';
import 'package:daily_collection_app/providers/collection_provider.dart';
import 'package:daily_collection_app/services/order_catalog_service.dart';
import 'package:daily_collection_app/services/supabase_service.dart';
import 'package:daily_collection_app/widgets/erp_order_billing_sheet_dialog.dart';
import 'package:daily_collection_app/widgets/tally_voucher_widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class RecordingProvider extends CollectionProvider {
  RecordingProvider() : super(autoInitialize: false);
  Future<SalesBillModel>? savingBill;
  @override
  Future<SalesBillModel> updateSalesBill({
    required SalesBillModel existingBill,
    required SalesBillModel updatedDraft,
    Set<String> saleRateUpdateItemKeys = const {},
  }) {
    return savingBill = super.updateSalesBill(
      existingBill: existingBill,
      updatedDraft: updatedDraft,
      saleRateUpdateItemKeys: saleRateUpdateItemKeys,
    );
  }
}

const firm = 'Manas Sales';
final user = UserModel.getInitialUsers().firstWhere((u) => u.isOffice);

class OfficeAuth extends AuthProvider {
  @override
  Future<void> initialize() async {}
  @override
  UserModel? get currentUser => user;
}

CatalogProduct product(
  String id, {
  String companyFirm = firm,
  bool variants = false,
}) => CatalogProduct(
  id: id,
  name: 'Replacement $id',
  firm: companyFirm,
  category: 'Test',
  company: 'Test',
  rate: 20,
  mrp: 30,
  gstPercent: 12,
  hsnCode: '1234',
  unitsPerCase: 6,
  stock: 100,
  variants: variants
      ? [
          const ProductPackVariant(
            label: 'Large',
            unitsPerCase: 8,
            rate: 40,
            mrp: 60,
            gstPercent: 18,
            hsnCode: '5678',
            stock: 100,
          ),
        ]
      : [],
);
OrderItem item(String id, {int qty = 12, bool free = false, String? parent}) =>
    OrderItem(
      productId: id,
      productName: 'Replacement $id',
      company: 'Test',
      category: 'Test',
      packing: '',
      rate: free ? 0 : 20,
      quantity: qty,
      units: qty,
      unitsPerCase: 6,
      gstPercent: free ? 0 : 12,
      discountPercent: free ? 0 : 9,
      isFreeGift: free,
      comboParentKey: parent,
    );
SalesOrderModel order(String id, List<OrderItem> items) => SalesOrderModel(
  id: id,
  orderNumber: 'ORD-$id',
  firm: firm,
  routeId: 'r',
  routeName: 'Route',
  shopId: 's$id',
  shopName: 'Shop $id',
  shopMobile: '',
  salesmanName: 'Salesman',
  orderDate: DateTime(2027, 1, 1),
  items: items,
  totalAmount: items.fold(0.0, (sum, it) => sum + it.subtotal),
  totalQuantity: items.fold(0, (sum, it) => sum + it.totalUnits),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late RecordingProvider provider;
  late OfficeAuth auth;
  setUp(() async {
    SupabaseService.forceTestOffline = true;
    SharedPreferences.setMockInitialValues({
      'app_sample_data_initialized_v1': true,
      'forced_clean_transactions_v5': true,
    });
    OrderCatalogService.setCustomProducts([]);
    OrderCatalogService.setReservedOrderStock([]);
    provider = RecordingProvider();
    await provider.initialize();
    provider.setCurrentUser(user);
    auth = OfficeAuth();
    for (final p in [
      product('old'),
      product('new', variants: true),
      product('third'),
      product('other'),
      product('wrong', companyFirm: 'Purva Enterprises'),
    ]) {
      await provider.addCustomProduct(p);
    }
  });
  tearDown(() {
    provider.dispose();
    auth.dispose();
    SupabaseService.forceTestOffline = null;
  });
  Future<void> open(
    WidgetTester tester, {
    List<SalesOrderModel> orders = const [],
    List<SalesBillModel> bills = const [],
  }) async {
    tester.view.physicalSize = const Size(1400, 950);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<CollectionProvider>.value(value: provider),
          ChangeNotifierProvider<AuthProvider>.value(value: auth),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: ErpOrderBillingSheetDialog(
              key: UniqueKey(),
              firmName: firm,
              orders: orders,
              bills: bills,
              initialStep: 1,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> choose(
    WidgetTester tester,
    String from,
    CatalogProduct to, {
    ProductPackVariant? variant,
    bool confirm = true,
  }) async {
    await tester.tap(find.byKey(ValueKey('sfa_sku_replace_$from')));
    await tester.pumpAndSettle();
    tester
        .widget<TallyStockItemAutocompleteBar>(
          find.byType(TallyStockItemAutocompleteBar),
        )
        .onItemSelected(to, variant);
    await tester.pumpAndSettle();
    if (confirm) {
      await tester.tap(
        find.byKey(const ValueKey('load_sheet_confirm_replace')),
      );
      await tester.pumpAndSettle();
    }
  }

  Future<void> save(WidgetTester tester) async {
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const ValueKey('sfa_save_edits_btn')));
      if (provider.savingBill != null) {
        await provider.savingBill;
      }
    });
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  }

  testWidgets(
    'replaces selected orders, preserves quantities and other lines, removes old offer, persists variant',
    (tester) async {
      final orders = [
        order('one', [
          item('old'),
          item('other', qty: 2),
          item('gift', qty: 1, free: true, parent: 'old'),
        ]),
        order('two', [item('old', qty: 7)]),
      ];
      for (final o in orders) {
        await provider.addSalesOrder(o);
      }
      await open(tester, orders: orders);
      final newProduct = product('new', variants: true);
      await choose(
        tester,
        'old',
        newProduct,
        variant: newProduct.variants.single,
      );
      await save(tester);
      for (final o in provider.salesOrders) {
        expect(
          o.items.any((i) => i.productId == 'old' || i.productId == 'gift'),
          isFalse,
        );
        final replaced = o.items.singleWhere((i) => i.productId == 'new');
        expect(replaced.totalUnits, o.id == 'one' ? 12 : 7);
        expect(replaced.variantLabel, 'Large');
        expect(replaced.unitsPerCase, 8);
        expect(replaced.rate, 40);
        expect(replaced.gstPercent, 18);
        expect(replaced.discountPercent, 0);
      }
      expect(
        provider.salesOrders
            .firstWhere((o) => o.id == 'one')
            .items
            .singleWhere((i) => i.productId == 'other')
            .totalUnits,
        2,
      );
      await open(tester, orders: provider.salesOrders);
      expect(
        find.byKey(const ValueKey('sfa_sku_replace_new__Large')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('sfa_sku_replace_old')), findsNothing);
    },
  );

  testWidgets(
    'repeated replacement before and after Save cannot resurrect removed products',
    (tester) async {
      final o = order('one', [item('old')]);
      await provider.addSalesOrder(o);
      await open(tester, orders: [o]);
      await choose(tester, 'old', product('other'));
      await choose(tester, 'other', product('third'));
      await save(tester);
      expect(provider.salesOrders.single.items.single.productId, 'third');
      await choose(tester, 'third', product('old'));
      await save(tester);
      expect(provider.salesOrders.single.items.single.productId, 'old');
      expect(provider.salesOrders.single.items.single.totalUnits, 12);
    },
  );

  testWidgets('cancel, wrong firm and duplicate target leave order unchanged', (
    tester,
  ) async {
    final o = order('one', [item('old'), item('other')]);
    await provider.addSalesOrder(o);
    await open(tester, orders: [o]);
    await choose(tester, 'old', product('other'), confirm: false);
    expect(find.textContaining('already in Shop one'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(
            find.byKey(const ValueKey('load_sheet_confirm_replace')),
          )
          .onPressed,
      isNull,
    );
    final bar = tester.widget<TallyStockItemAutocompleteBar>(
      find.byType(TallyStockItemAutocompleteBar),
    );
    expect(bar.strictFirm, isTrue);
    expect(bar.preferredFirm, firm);
    bar.onItemSelected(
      product('wrong', companyFirm: 'Purva Enterprises'),
      null,
    );
    await tester.pumpAndSettle();
    expect(find.text('Choose a product from Manas Sales.'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(provider.salesOrders.single.items.map((i) => i.productId), [
      'old',
      'other',
    ]);
    expect(find.byKey(const ValueKey('sfa_sku_replace_old')), findsOneWidget);
  });

  testWidgets(
    'existing bill replacement keeps number and reverses old stock before taking new stock',
    (tester) async {
      final bill = (await tester.runAsync(
        () => provider.createSalesBill(
          SalesBillModel(
            id: 'bill',
            billNumber: 'M1',
            firm: firm,
            shopId: 's',
            shopName: 'Shop',
            routeId: 'r',
            routeName: 'Route',
            billDate: DateTime(2027, 1, 1),
            pendingBillId: 'pending',
            items: [
              const ErpBillLineItem(
                productId: 'old',
                productName: 'Replacement old',
                company: 'Test',
                unitsPerCase: 6,
                units: 12,
                rate: 20,
                mrp: 30,
                gstPercent: 12,
              ),
            ],
            subtotal: 240,
            totalGst: 28.8,
            grandTotal: 269,
          ),
        ),
      ))!;
      expect(OrderCatalogService.getBaseStock('old'), 88);
      await open(tester, bills: [bill]);
      await choose(
        tester,
        'old',
        product('third').copyWith(scheme: '2+1'),
        confirm: false,
      );
      expect(find.textContaining('free-item offer'), findsOneWidget);
      expect(
        tester
            .widget<FilledButton>(
              find.byKey(const ValueKey('load_sheet_confirm_replace')),
            )
            .onPressed,
        isNull,
      );
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      final replacement = product('new', variants: true);
      await choose(
        tester,
        'old',
        replacement,
        variant: replacement.variants.single,
      );
      await save(tester);
      final saved = provider.salesBills.single;
      expect(saved.billNumber, bill.billNumber);
      expect(saved.items.single.productId, 'new');
      expect(saved.items.single.totalUnits, 12);
      expect(saved.items.single.hsnCode, '5678');
      expect(saved.items.single.rate, 40);
      expect(saved.items.single.gstPercent, 18);
      expect(saved.grandTotal, 566);
      expect(OrderCatalogService.getBaseStock('old'), 100);
      expect(
        OrderCatalogService.getLiveStock(
          'new',
          variantLabel: 'Large',
          includeOrderReservations: false,
        ),
        88,
      );
    },
  );
}
