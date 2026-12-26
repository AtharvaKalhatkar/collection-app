import 'dart:convert';

import 'package:daily_collection_app/models/erp_billing_models.dart';
import 'package:daily_collection_app/models/order_model.dart';
import 'package:daily_collection_app/models/route_model.dart';
import 'package:daily_collection_app/models/shop_model.dart';
import 'package:daily_collection_app/models/user_model.dart';
import 'package:daily_collection_app/providers/auth_provider.dart';
import 'package:daily_collection_app/providers/collection_provider.dart';
import 'package:daily_collection_app/screens/outlet_order_booking_screen.dart';
import 'package:daily_collection_app/services/order_catalog_service.dart';
import 'package:daily_collection_app/services/storage_service.dart';
import 'package:daily_collection_app/services/supabase_service.dart';
import 'package:daily_collection_app/utils/pack_hierarchy_helper.dart';
import 'package:daily_collection_app/widgets/erp_sales_invoice_builder.dart';
import 'package:daily_collection_app/widgets/erp_schemes_combos_panel.dart';
import 'package:daily_collection_app/widgets/tally_voucher_widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const product = CatalogProduct(
  id: 'scope_vatika',
  name: 'VATIKA TEST PATTI',
  company: 'Dabur',
  category: 'Shampoo',
  firm: OrderCatalogService.purva,
  packing: 'Patti',
  mrp: 16,
  rate: 13.85,
  unitsPerCase: 60,
  stock: 1000,
);
final rule = ParentChildComboRule(
  id: 'vatika_11_1',
  firm: OrderCatalogService.purva,
  parentProductId: product.id,
  parentProductName: product.name,
  triggerQty: 11,
  triggerUnit: 'PATTI',
  quantityScope: ComboQuantityScope.loose,
  children: [
    ParentChildComboChild(
      childProductId: product.id,
      childProductName: product.name,
      childQty: 1,
      childUnit: 'PATTI',
    ),
  ],
);

OrderItem item(int cases, int units) => OrderItem(
  productId: product.id,
  productName: product.name,
  company: product.company,
  category: product.category,
  packing: product.packing,
  rate: product.rate,
  quantity: cases * 60 + units,
  cases: cases,
  units: units,
  unitsPerCase: 60,
);

SalesOrderModel order(OrderItem parent) => SalesOrderModel(
  id: 'scope_order',
  orderNumber: 'SCOPE-1',
  firm: product.firm,
  routeId: 'scope_route',
  routeName: 'Test route',
  shopId: 'scope_shop',
  shopName: 'Test store',
  shopMobile: '9876543210',
  salesmanName: 'Test',
  orderDate: DateTime(2026, 12, 26),
  items: [parent],
  totalAmount: parent.total,
  totalQuantity: parent.totalUnits,
);

void main() {
  tearDown(() {
    OrderCatalogService.setComboRules([]);
    OrderCatalogService.setCustomProducts([]);
  });

  int granted(
    ParentChildComboRule r,
    int cases,
    int loose, {
    int pattiSize = 0,
  }) => r
      .computeGrants(
        parentTotalUnits: cases * 60 + loose,
        parentUnitsPerCase: 60,
        parentCases: cases,
        parentLooseUnits: loose,
        parentPcsPerPatti: pattiSize,
        lookupProduct: (_) => product,
      )
      .fold(0, (sum, grant) => sum + grant.totalUnits);

  test(
    'loose-only 11+1 excludes cases and retains loose quantities above a case',
    () {
      expect(granted(rule, 0, 10), 0);
      expect(granted(rule, 0, 11), 1);
      expect(granted(rule, 0, 22), 2);
      expect(granted(rule, 1, 0), 0);
      expect(granted(rule, 5, 0), 0);
      expect(granted(rule, 1, 11), 1);
      expect(granted(rule, 1, 66), 6);
      expect(granted(rule.copyWith(triggerUnit: 'PCS'), 1, 22), 2);
      expect(granted(rule.copyWith(enabled: false), 0, 22), 0);
    },
  );

  test(
    'case-only uses entered cases and both preserves the previous calculation',
    () {
      final caseRule = rule.copyWith(
        quantityScope: ComboQuantityScope.cases,
        triggerUnit: 'CS',
        triggerQty: 1,
      );
      expect(granted(caseRule, 1, 0), 1);
      expect(granted(caseRule, 0, 120), 0);
      expect(granted(caseRule, 2, 120), 2);
      expect(
        granted(rule.copyWith(quantityScope: ComboQuantityScope.both), 1, 11),
        6,
      );
      // No split supplied must not accidentally count case contents as loose.
      expect(
        rule.computeGrants(
          parentTotalUnits: 60,
          parentUnitsPerCase: 60,
          lookupProduct: (_) => product,
        ),
        isEmpty,
      );
    },
  );

  test('Patti converts using configured parent and child packing', () {
    final child = product.copyWith(pcsPerPatti: 12);
    final grants = rule.computeGrants(
      parentTotalUnits: 600 + 132,
      parentUnitsPerCase: 600,
      parentCases: 1,
      parentLooseUnits: 132,
      parentPcsPerPatti: 12,
      lookupProduct: (_) => child,
    );
    expect(grants.single.totalUnits, 12);
    expect(grants.single.child.isFree, isTrue);
    expect(
      rule.computeGrants(
        parentTotalUnits: 600,
        parentUnitsPerCase: 600,
        parentCases: 1,
        parentLooseUnits: 0,
        parentPcsPerPatti: 12,
        lookupProduct: (_) => child,
      ),
      isEmpty,
    );
  });

  test(
    'scope and Patti survive JSON and enabled edits; old rules stay both',
    () {
      final restored = ParentChildComboRule.fromJson(
        jsonDecode(jsonEncode(rule.toJson())),
      );
      expect(restored.quantityScope, ComboQuantityScope.loose);
      expect(restored.triggerUnit, 'PATTI');
      expect(restored.children.single.childUnit, 'PATTI');
      expect(
        restored.copyWith(enabled: false).quantityScope,
        ComboQuantityScope.loose,
      );
      final old = rule.toJson()..remove('quantityScope');
      expect(
        ParentChildComboRule.fromJson(old).quantityScope,
        ComboQuantityScope.both,
      );
    },
  );

  test(
    'order expansion and billing quantity keep the entered split and prevent duplicates',
    () {
      OrderCatalogService.setCustomProducts([product]);
      OrderCatalogService.setComboRules([rule]);
      for (final pair in [(0, 11, 1), (1, 0, 0), (1, 11, 1), (0, 66, 6)]) {
        final source = order(item(pair.$1, pair.$2));
        final restored = SalesOrderModel.fromJson(
          jsonDecode(jsonEncode(source.toJson())),
        );
        final children = OrderCatalogService.expandMissingComboChildrenForOrder(
          restored,
        );
        expect(children.fold<int>(0, (n, c) => n + c.totalUnits), pair.$3);
        final split = OrderCatalogService.comboQuantityForOrderItem(
          restored,
          restored.items.first,
          restored.items.first.totalUnits,
        );
        expect(split.cases, pair.$1);
        expect(split.units, pair.$2);
        final withChildren = restored.copyWith(
          items: [...restored.items, ...children],
        );
        expect(
          OrderCatalogService.expandMissingComboChildrenForOrder(withChildren),
          isEmpty,
        );
      }
    },
  );

  test('loose packing is not silently converted to cases when reopening', () {
    final normalized = OrderItem.normalizeCaseAndUnits(
      cases: 0,
      units: 66,
      unitsPerCase: 60,
      preserveLooseUnits: true,
    );
    expect(normalized, (cases: 0, units: 66, totalUnits: 66));
    final packed = PackHierarchyHelper.decomposeTotalUnits(
      totalUnits: 792,
      unitsPerCase: 720,
      pcsPerPatti: 12,
      enteredCases: 0,
    );
    expect(packed.cases, 0);
    expect(packed.pattis, 66);
  });

  Future<(CollectionProvider, AuthProvider, ShopModel)> init() async {
    final user = UserModel.getInitialUsers().firstWhere((u) => u.isOffice);
    final route = RouteModel(id: 'scope_route', name: 'Test route');
    final shop = ShopModel(
      id: 'scope_shop',
      name: 'Test store',
      address: '',
      mobileNumber: '9876543210',
      routeId: route.id,
      routeName: route.name,
    );
    SharedPreferences.setMockInitialValues({
      'app_sample_data_initialized_v1': true,
      'catalog_purva_stksum_v3': true,
      'catalog_purva_rate_sync_v5': true,
      'catalog_purva_hsn_fix_v4': true,
      'catalog_purva_tax_backfill_v1': true,
      'catalog_clean_purva_manas_v2': true,
      'purva_real_catalog_reset_v1': true,
      'manas_stksum_reset_dec26_v1': true,
      'app_routes_v1': [jsonEncode(route.toJson())],
      'app_shops_v1': [jsonEncode(shop.toJson())],
      'app_users_cache_v1': jsonEncode([user.toJson()]),
      'current_logged_in_user_id_v1': user.id,
      'app_custom_products_v1': [jsonEncode(product.toJson())],
    });
    final provider = CollectionProvider(
      storage: StorageService(),
      supabase: SupabaseService.forTesting(),
    );
    await provider.initialize();
    final auth = AuthProvider();
    await auth.initialize();
    await provider.saveComboRule(rule);
    addTearDown(provider.dispose);
    addTearDown(auth.dispose);
    return (provider, auth, shop);
  }

  test('stored loose order stays loose through load-sheet edits and bill conversion', () async {
    final (provider, _, _) = await init();
    final source = order(item(0, 66));
    await provider.addSalesOrder(source);
    final updated = await provider.applyLoadSheetAdjustmentsToOrders(
      orders: [source],
      finalUnitsByOrderAndItemKey: {
        source.id: {source.items.first.cartKey: 55},
      },
    );
    expect(updated.single.items.first.cases, 0);
    expect(updated.single.items.first.units, 55);
    final billItems = provider.buildBillItemsFromOrder(updated.single);
    expect(billItems.where((i) => !i.isSchemeFree).single.cases, 0);
    expect(billItems.where((i) => !i.isSchemeFree).single.units, 55);
    expect(billItems.where((i) => i.isSchemeFree).single.totalUnits, 5);
    final caseOnlyItems = provider.buildBillItemsFromOrder(order(item(1, 0)));
    expect(caseOnlyItems.where((i) => i.isSchemeFree), isEmpty);
    expect(caseOnlyItems.single.cases, 1);
  });

  Widget wrap(CollectionProvider provider, AuthProvider auth, Widget child) =>
      MultiProvider(
        providers: [
          ChangeNotifierProvider<CollectionProvider>.value(value: provider),
          ChangeNotifierProvider<AuthProvider>.value(value: auth),
        ],
        child: MaterialApp(home: Scaffold(body: child)),
      );

  testWidgets('scheme editor saves scope and Patti units and reloads them', (
    tester,
  ) async {
    final (provider, auth, _) = await init();
    tester.view.physicalSize = const Size(1440, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await provider.saveComboRule(
      rule.copyWith(
        quantityScope: ComboQuantityScope.both,
        triggerUnit: 'PCS',
        children: [rule.children.single.copyWith(childUnit: 'PCS')],
      ),
    );
    await tester.pumpWidget(
      wrap(provider, auth, const ErpSchemesCombosPanel()),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Edit rule'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('combo_quantity_scope_dropdown')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Loose Patti / PCS only').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('combo_trigger_unit_dropdown')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Patti').last);
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.byKey(const ValueKey('combo_child_unit_0')),
    );
    await tester.tap(find.byKey(const ValueKey('combo_child_unit_0')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Patti').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('combo_rule_save_btn')));
    await tester.pumpAndSettle();
    final saved = (await StorageService().loadComboRules()).single;
    expect(saved.quantityScope, ComboQuantityScope.loose);
    expect(saved.triggerUnit, 'PATTI');
    expect(saved.children.single.childUnit, 'PATTI');
    expect(find.text('Loose Patti / PCS only'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'manual invoice grants only loose Patti and deducts paid plus free stock',
    (tester) async {
      final (provider, auth, _) = await init();
      tester.view.physicalSize = const Size(1440, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      SalesBillModel? saved;
      await tester.pumpWidget(
        wrap(
          provider,
          auth,
          ErpSalesInvoiceBuilder(onBillSaved: (b) => saved = b),
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(
        find.descendant(
          of: find.byType(TallyStockItemAutocompleteBar),
          matching: find.byType(TextField),
        ),
        'VATIKA TEST',
      );
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('VATIKA TEST').last);
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const ValueKey('alloc_cs_field')), '1');
      await tester.enterText(
        find.byKey(const ValueKey('alloc_ut_field')),
        '11',
      );
      await tester.tap(find.byKey(const ValueKey('alloc_confirm_btn')));
      await tester.pumpAndSettle();
      expect(find.textContaining('AUTO CHILD'), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
      await tester.ensureVisible(
        find.byKey(const ValueKey('save_sales_bill_button')),
      );
      await tester.tap(find.byKey(const ValueKey('save_sales_bill_button')));
      await tester.pumpAndSettle();
      expect(saved, isNotNull);
      expect(saved!.items.where((i) => i.isSchemeFree).single.totalUnits, 1);
      expect(saved!.items.where((i) => !i.isSchemeFree).single.totalUnits, 71);
      expect(OrderCatalogService.getBaseStock(product.id), 928);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'salesman switches from loose to cases without stale free items',
    (tester) async {
      final (provider, auth, shop) = await init();
      tester.view.physicalSize = const Size(480, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        wrap(
          provider,
          auth,
          OutletOrderBookingScreen(
            shop: shop,
            selectedDate: DateTime(2026, 12, 26),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, 'VATIKA TEST');
      await tester.pumpAndSettle();
      await tester.tap(
        find
            .byWidgetPredicate(
              (w) =>
                  w.key is ValueKey<String> &&
                  (w.key! as ValueKey<String>).value.startsWith(
                    'order_compact_product_',
                  ),
            )
            .first,
      );
      await tester.pumpAndSettle();
      final ut = find.byKey(const ValueKey('modal_ut_input_scope_vatika'));
      final cs = find.byKey(const ValueKey('modal_cs_input_scope_vatika'));
      await tester.enterText(ut, '11');
      await tester.pumpAndSettle();
      expect(find.textContaining('Combo: +1'), findsOneWidget);
      await tester.enterText(ut, '0');
      await tester.enterText(cs, '1');
      await tester.pumpAndSettle();
      expect(find.textContaining('Combo: +'), findsNothing);
      await tester.enterText(ut, '66');
      await tester.pumpAndSettle();
      expect(find.textContaining('Combo: +6'), findsOneWidget);
      expect(tester.widget<TextField>(cs).controller!.text, '1');
      expect(tester.widget<TextField>(ut).controller!.text, '66');
      expect(tester.takeException(), isNull);
    },
  );
}
