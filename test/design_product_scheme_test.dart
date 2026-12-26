import 'dart:convert';

import 'package:daily_collection_app/models/order_model.dart';
import 'package:daily_collection_app/models/route_model.dart';
import 'package:daily_collection_app/models/shop_model.dart';
import 'package:daily_collection_app/models/user_model.dart';
import 'package:daily_collection_app/providers/auth_provider.dart';
import 'package:daily_collection_app/providers/collection_provider.dart';
import 'package:daily_collection_app/screens/office_billing_hub_screen.dart';
import 'package:daily_collection_app/screens/outlet_order_booking_screen.dart';
import 'package:daily_collection_app/services/order_catalog_service.dart';
import 'package:daily_collection_app/services/storage_service.dart';
import 'package:daily_collection_app/services/supabase_service.dart';
import 'package:daily_collection_app/widgets/erp_order_billing_sheet_dialog.dart';
import 'package:daily_collection_app/widgets/erp_sales_invoice_builder.dart';
import 'package:daily_collection_app/widgets/tally_voucher_widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const softouchId =
      'purva_wipro_cleaners_fabric_care_softouch_fabric_conditioner';
  const softouchBlue105Variant = '₹105 • BLUE FABCON 210+210 ml';

  late CollectionProvider provider;
  late AuthProvider authProvider;
  late RouteModel route;
  late ShopModel shop;

  Future<void> initProviders() async {
    final office = UserModel.getInitialUsers().firstWhere((u) => u.isOffice);
    route = RouteModel(id: 'r_ds_test', name: 'Design Scheme Route');
    shop = ShopModel(
      id: 's_ds_test',
      name: 'Design Scheme Store',
      address: 'Market Road',
      mobileNumber: '9822005555',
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
      'app_users_cache_v1': jsonEncode([office.toJson()]),
      'current_logged_in_user_id_v1': office.id,
    });
    OrderCatalogService.setCustomProducts(const []);
    OrderCatalogService.setHiddenProductIds(const []);
    OrderCatalogService.setCompanySchemePercents(const {});
    OrderCatalogService.setProductSchemeRules(const []);
    OrderCatalogService.setComboRules(const []);

    final supabase = SupabaseService.forTesting();
    final storage = StorageService();
    provider = CollectionProvider(storage: storage, supabase: supabase);
    await provider.initialize();
    authProvider = AuthProvider();
    await authProvider.initialize();
  }

  Widget wrapWidget(Widget child, {Size size = const Size(1440, 900)}) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider<AuthProvider>.value(value: authProvider),
        ChangeNotifierProvider<CollectionProvider>.value(value: provider),
      ],
      child: MaterialApp(
        key: UniqueKey(),
        home: MediaQuery(
          data: MediaQueryData(size: size),
          child: Scaffold(body: child),
        ),
      ),
    );
  }

  test('ProductSchemeRule computes PCS vs CV effective scheme accurately', () {
    final cvRule = ProductSchemeRule(
      id: ProductSchemeRule.ruleKey(
        OrderCatalogService.purva,
        softouchId,
        softouchBlue105Variant,
      ),
      firm: OrderCatalogService.purva,
      company: 'Wipro',
      productId: softouchId,
      variantLabel: softouchBlue105Variant,
      productName: 'SOFTOUCH BLUE FABCON 210+210ML Rs.105 CL20',
      percent: 7.0,
      applyOn: 'CV',
    );
    expect(
      cvRule.effectivePercentFor(cases: 0, units: 5, unitsPerCase: 20),
      0.0,
    );
    expect(
      cvRule.effectivePercentFor(cases: 1, units: 0, unitsPerCase: 20),
      7.0,
    );
    expect(
      cvRule.effectivePercentFor(cases: 1, units: 10, unitsPerCase: 20),
      4.67,
    );

    final pcsRule = cvRule.copyWith(applyOn: 'PCS');
    expect(
      pcsRule.effectivePercentFor(cases: 0, units: 5, unitsPerCase: 20),
      7.0,
    );
    expect(
      pcsRule.effectivePercentFor(cases: 1, units: 5, unitsPerCase: 20),
      7.0,
    );
  });

  testWidgets(
    'Design Scheme hides company/product schemes from Salesman Order Booking and automatically calculates PCS/CV & company schemes in ERP backend (Order->Bill & Sales Bill)',
    (tester) async {
      await initProviders();

      // Stock up Softouch Blue 105 (20 UT/CS) & a sibling Wipro item
      await provider.adjustProductVariantStock(
        productId: softouchId,
        variantLabel: softouchBlue105Variant,
        newStockUnits: 120,
      );
      final siblingWipro = OrderCatalogService.getProducts(
        firm: OrderCatalogService.purva,
        company: 'Wipro',
      ).firstWhere((p) => p.id != softouchId);
      final siblingVar = siblingWipro.hasVariants
          ? siblingWipro.variants.first
          : null;
      await provider.adjustProductVariantStock(
        productId: siblingWipro.id,
        variantLabel: siblingVar?.label,
        newStockUnits: 60,
      );

      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      // 1. Open Stock & Catalog > Design Scheme and configure Company Default (2%) + Product Rule (7% CV)
      await tester.pumpWidget(
        wrapWidget(const OfficeBillingHubScreen(initialTab: 6)),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Stock & Catalog'));
      await tester.pumpAndSettle();

      expect(find.text('Design Scheme'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('stock_view_schemes_chip')));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const ValueKey('company_scheme_input_wipro')),
        '2',
      );
      await tester.tap(find.byKey(const ValueKey('company_scheme_save_wipro')));
      await tester.pumpAndSettle();

      await tester.tap(
        find.byKey(const ValueKey('company_scheme_products_btn_wipro')),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('Design Scheme — Wipro'), findsOneWidget);

      await tester.enterText(
        find.byKey(const ValueKey('company_product_scheme_search')),
        'Softouch Blue 105',
      );
      await tester.pumpAndSettle();

      final softouchCartKey = OrderItem.cartKeyFor(
        softouchId,
        softouchBlue105Variant,
      );
      await tester.enterText(
        find.byKey(ValueKey('product_scheme_pct_$softouchCartKey')),
        '7.68',
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(ValueKey('product_scheme_unit_$softouchCartKey')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('CV').last);
      await tester.pumpAndSettle();

      await tester.tap(
        find.byKey(const ValueKey('company_product_schemes_save_btn')),
      );
      await tester.pumpAndSettle();

      final savedRule = OrderCatalogService.getProductSchemeRule(
        firm: OrderCatalogService.purva,
        productId: softouchId,
        variantLabel: softouchBlue105Variant,
      );
      expect(savedRule, isNotNull);
      expect(savedRule!.percent, 7.68);
      expect(savedRule.normalizedApplyOn, 'CV');

      // Reload provider from SharedPreferences to verify persistence
      final reloaded = CollectionProvider(
        storage: StorageService(),
        supabase: SupabaseService.forTesting(),
      );
      await reloaded.initialize();
      final persisted = OrderCatalogService.getProductSchemeRule(
        firm: OrderCatalogService.purva,
        productId: softouchId,
        variantLabel: softouchBlue105Variant,
      );
      expect(persisted?.percent, 7.68);
      expect(persisted?.normalizedApplyOn, 'CV');

      // 2. Salesman Order Booking hides company & Design Scheme % (`0`),
      //    yet automatically calculates & shows discounted ₹1,795 when 1 CS (1 CV) is selected!
      await tester.pumpWidget(
        wrapWidget(
          OutletOrderBookingScreen(
            shop: shop,
            selectedDate: DateTime(2026, 12, 23),
          ),
          size: const Size(480, 900),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const ValueKey('order_catalog_search_input')),
        'Softouch',
      );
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
      await tester.tap(find.byKey(const ValueKey('modal_pack_dropdown')));
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('210+210').last);
      await tester.pumpAndSettle();

      final schField = find.byKey(
        ValueKey('modal_scheme_input_$softouchCartKey'),
      );
      expect(find.textContaining('On CV only'), findsNothing);

      // Loose 5 PCS (0 CS) -> 0% CV scheme -> full ₹486 shown, Scheme stays empty
      await tester.enterText(
        find.byKey(ValueKey('modal_ut_input_$softouchCartKey')),
        '5',
      );
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(schField).controller?.text, isEmpty);
      double modalTotal() => double.parse(
        tester
            .widget<Text>(
              find
                  .descendant(
                    of: find.byKey(const ValueKey('order_detail_total')),
                    matching: find.byType(Text),
                  )
                  .last,
            )
            .data!
            .split('₹')
            .last,
      );
      expect(modalTotal().round(), 486);

      // Select 1 CS (0 UT) -> Scheme box stays empty (`0`), NO 7.68% badge leaked,
      // yet line amount & bottom TOTAL show ₹1,795!
      await tester.enterText(
        find.byKey(ValueKey('modal_ut_input_$softouchCartKey')),
        '',
      );
      await tester.enterText(
        find.byKey(ValueKey('modal_cs_input_$softouchCartKey')),
        '1',
      );
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(schField).controller?.text, isEmpty);
      expect(find.textContaining('7.68'), findsNothing);
      expect(modalTotal().round(), 1795);
      await tester.ensureVisible(
        find.byKey(const ValueKey('order_detail_close')),
      );
      await tester.tap(find.byKey(const ValueKey('order_detail_close')));
      await tester.pumpAndSettle();
      expect(find.text('₹1,795'), findsWidgets);

      // 3. Backend Order -> Bill calculation automatically applies 7.68% CV & 2% Company Default!
      final softouchBase = OrderCatalogService.findProductById(softouchId)!;
      final softouchVar = softouchBase.variantByLabel(softouchBlue105Variant)!;
      final softouchEff = softouchBase.resolveVariant(softouchVar);
      final siblingEff = siblingWipro.resolveVariant(siblingVar);

      final salesmanItems = [
        OrderItem(
          productId: softouchId,
          productName: '${softouchBase.name} ($softouchBlue105Variant)',
          company: 'Wipro',
          category: softouchEff.category,
          subcategory: softouchEff.subcategory,
          packing: softouchBlue105Variant,
          rate: softouchEff.rate,
          gstPercent: softouchEff.gstPercent,
          discountPercent: 0.0, // Hidden from salesman!
          backendSchemePercent: 7.68, // Silently lowers totalAmount to ₹1,795
          quantity: 20, // 1 CS
          unit: softouchEff.defaultUnit,
          cases: 1,
          units: 0,
          unitsPerCase: softouchEff.unitsPerCase,
          variantLabel: softouchBlue105Variant,
        ),
        OrderItem(
          productId: siblingWipro.id,
          productName: siblingVar != null
              ? '${siblingWipro.name} (${siblingVar.label})'
              : siblingWipro.name,
          company: 'Wipro',
          category: siblingEff.category,
          subcategory: siblingEff.subcategory,
          packing: siblingVar?.label ?? siblingEff.packing,
          rate: siblingEff.rate > 0 ? siblingEff.rate : siblingEff.purchaseRate,
          gstPercent: siblingEff.gstPercent,
          discountPercent: 0.0, // Hidden from salesman!
          backendSchemePercent: 2.0,
          quantity: 5,
          unit: siblingEff.defaultUnit,
          cases: 0,
          units: 5,
          unitsPerCase: siblingEff.unitsPerCase,
          variantLabel: siblingVar?.label,
        ),
      ];
      expect(salesmanItems[0].total.round(), 1795);
      final salesmanOrder = SalesOrderModel(
        id: 'ord_backend_test',
        orderNumber: 'ORD-BE-001',
        firm: OrderCatalogService.purva,
        routeId: route.id,
        routeName: route.name,
        shopId: shop.id,
        shopName: shop.name,
        shopMobile: shop.mobileNumber,
        salesmanName: 'Raju',
        orderDate: DateTime(2026, 12, 23),
        items: salesmanItems,
        totalAmount: salesmanItems.fold(0.0, (s, i) => s + i.total),
        totalQuantity: salesmanItems.fold(0, (s, i) => s + i.totalUnits),
      );
      expect(salesmanOrder.toPlainShareText().contains('7.68'), isFalse);

      // Full 1 CS -> 7.68% on Softouch, loose 5 PCS on sibling Wipro -> 2%
      final billItemsFull = provider.buildBillItemsFromOrder(salesmanOrder);
      expect(billItemsFull[0].discountPercent, 7.68);
      expect(billItemsFull[1].discountPercent, 2.0);

      // Verify ERP Order -> Bill list displays discounted backend total cleanly
      await provider.addSalesOrder(salesmanOrder);
      await tester.pumpWidget(
        wrapWidget(const OfficeBillingHubScreen(initialTab: 0)),
      );
      await tester.pumpAndSettle();

      // Allocated loose 5 PCS on Softouch CV rule -> 0% on Softouch
      final billItemsLoose = provider.buildBillItemsFromOrder(
        salesmanOrder,
        allocatedUnitsByItemKey: {softouchCartKey: 5},
      );
      expect(billItemsLoose[0].discountPercent, 0.0);

      // Allocated 30 UT (1 CS + 10 UT) -> 20/30 * 7.68% = 5.12% on Softouch CV rule
      final billItemsMixed = provider.buildBillItemsFromOrder(
        salesmanOrder,
        allocatedUnitsByItemKey: {softouchCartKey: 30},
      );
      expect(billItemsMixed[0].discountPercent, 5.12);

      // 4. Order -> Bill sheet dialog (ErpOrderBillingSheetDialog) computes & shows 7.68% and 2% in ERP backend
      await tester.pumpWidget(
        wrapWidget(
          ErpOrderBillingSheetDialog(
            firmName: OrderCatalogService.purva,
            orders: [salesmanOrder],
          ),
          size: const Size(1440, 900),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('7.68'), findsWidgets);
      expect(find.text('2'), findsWidgets);

      // 5. ERP Manual Sales Invoice Builder applies CV rule dynamically
      await tester.pumpWidget(
        wrapWidget(
          ErpSalesInvoiceBuilder(onBillSaved: (_) {}),
          size: const Size(1440, 900),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(
        find.descendant(
          of: find.byType(TallyStockItemAutocompleteBar),
          matching: find.byType(TextField),
        ),
        'SOFTOUCH BLUE FABCON 210+210ML Rs.105',
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.textContaining('SOFTOUCH BLUE FABCON 210+210').last,
      );
      await tester.pumpAndSettle();

      if (find
              .textContaining('Design Scheme: 7.68% on Full Cases')
              .evaluate()
              .isEmpty &&
          find
              .byKey(const ValueKey('alloc_variant_dropdown'))
              .evaluate()
              .isNotEmpty) {
        await tester.tap(find.byKey(const ValueKey('alloc_variant_dropdown')));
        await tester.pumpAndSettle();
        await tester.tap(find.textContaining('BLUE FABCON 210+210').last);
        await tester.pumpAndSettle();
      }

      // Loose 5 PCS only -> 0%
      await tester.enterText(find.byKey(const ValueKey('alloc_ut_field')), '5');
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('alloc_disc_field')))
            .controller
            ?.text,
        '0',
      );

      // 1 CS + 0 UT -> 7.68%
      await tester.enterText(find.byKey(const ValueKey('alloc_ut_field')), '0');
      await tester.enterText(find.byKey(const ValueKey('alloc_cs_field')), '1');
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('alloc_disc_field')))
            .controller
            ?.text,
        '7.68',
      );
      await tester.tap(find.byKey(const ValueKey('alloc_confirm_btn')));
      await tester.pumpAndSettle();

      // 6. Switching Softouch rule to PCS makes backend bill apply 7.68% even on 5 loose PCS
      await provider.saveCompanyProductSchemeRules(
        firm: OrderCatalogService.purva,
        company: 'Wipro',
        rulesForCompany: [savedRule.copyWith(applyOn: 'PCS')],
      );
      final billItemsPcs = provider.buildBillItemsFromOrder(
        salesmanOrder,
        allocatedUnitsByItemKey: {softouchCartKey: 5},
      );
      expect(billItemsPcs[0].discountPercent, 7.68);
    },
  );
}
