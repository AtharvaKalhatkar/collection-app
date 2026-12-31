import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'ForceSaleRule interval & OrderCatalogService promotion moves product/group to top during active period and reverts on expiry',
    () {
      final today = DateTime(2026, 12, 31, 18, 30);
      final pTop = CatalogProduct(
        id: 'reckitt_dettol_soap_org_1',
        name: 'DETTOL SOAP ORIGINAL 100GM Rs.40 CL180',
        category: 'Toilet Soap',
        subcategory: 'ORG',
        company: 'Reckitt',
        firm: OrderCatalogService.manas,
        rate: 35.18,
        mrp: 40.0,
        stock: 100.0,
        unitsPerCase: 180,
        orderGroup: 'DETTOL SOAP ORG',
      );
      final pBottom1 = CatalogProduct(
        id: 'reckitt_harpic_small_1',
        name: 'HARPIC WC 200ML Rs.42 CL48',
        category: 'Home Care',
        subcategory: 'Harpic',
        company: 'Reckitt',
        firm: OrderCatalogService.manas,
        rate: 36.0,
        mrp: 42.0,
        stock: 50.0,
        unitsPerCase: 48,
        orderGroup: 'HARPIC',
      );
      final pBottom2 = CatalogProduct(
        id: 'reckitt_harpic_big_2',
        name: 'HARPIC WC 1LTR Rs.210 CL12',
        category: 'Home Care',
        subcategory: 'Harpic',
        company: 'Reckitt',
        firm: OrderCatalogService.manas,
        rate: 180.0,
        mrp: 210.0,
        stock: 50.0,
        unitsPerCase: 12,
        orderGroup: 'HARPIC',
      );

      OrderCatalogService.setForceSaleRules(const []);
      addTearDown(() => OrderCatalogService.setForceSaleRules(const []));

      // Baseline without Force Sale: Dettol Org Soap is ahead of Harpic, and 200ml is before 1L inside Harpic
      final baseGroups = OrderCatalogService.groupProductsForOrderBooking(
        [pTop, pBottom1, pBottom2],
        asOf: today,
      );
      expect(baseGroups.first.title, 'DETTOL SOAP ORG');
      expect(baseGroups.last.title, 'HARPIC');
      expect(baseGroups.last.skus.first.id, pBottom1.id);

      // Force Sale active for HARPIC WC 1LTR from Dec 31 -> Jan 05
      final rule = ForceSaleRule(
        id: ForceSaleRule.ruleKey(OrderCatalogService.manas, pBottom2.id),
        firm: OrderCatalogService.manas,
        company: 'Reckitt',
        productId: pBottom2.id,
        productName: pBottom2.name,
        startDate: DateTime(2026, 12, 31),
        endDate: DateTime(2027, 1, 5),
      );
      expect(rule.isActiveOn(DateTime(2026, 12, 31)), isTrue);
      expect(rule.isActiveOn(DateTime(2027, 1, 5)), isTrue);
      expect(rule.isActiveOn(DateTime(2026, 12, 30)), isFalse);
      expect(rule.isActiveOn(DateTime(2027, 1, 6)), isFalse);

      // JSON round-trip preserves dates & product match
      final roundTrip = ForceSaleRule.fromJson(rule.toJson());
      expect(roundTrip.id, rule.id);
      expect(roundTrip.startDate, DateTime(2026, 12, 31));
      expect(roundTrip.endDate, DateTime(2027, 1, 5));

      OrderCatalogService.setForceSaleRules([roundTrip]);

      // During active period: HARPIC jumps to #1 in Reckitt AND 1LTR jumps to #1 inside HARPIC!
      final activeGroups = OrderCatalogService.groupProductsForOrderBooking(
        [pTop, pBottom1, pBottom2],
        asOf: DateTime(2027, 1, 2),
      );
      expect(activeGroups.first.title, 'HARPIC');
      expect(activeGroups.first.skus.first.id, pBottom2.id);
      expect(
        OrderCatalogService.isForceSaleActiveForGroup(
          activeGroups.first,
          asOf: DateTime(2027, 1, 2),
        ),
        isTrue,
      );

      // After endDate (Jan 6): order & active status automatically revert!
      final expiredGroups = OrderCatalogService.groupProductsForOrderBooking(
        [pTop, pBottom1, pBottom2],
        asOf: DateTime(2027, 1, 6),
      );
      expect(expiredGroups.first.title, 'DETTOL SOAP ORG');
      expect(
        OrderCatalogService.isForceSaleActiveForGroup(
          expiredGroups.last,
          asOf: DateTime(2027, 1, 6),
        ),
        isFalse,
      );
    },
  );

  testWidgets(
    'ERP Stock & Catalog > Force Sale saves period, promotes item with NEW tag in Stock Summary & Order Login, and expires cleanly',
    (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final office = UserModel.getInitialUsers().firstWhere((u) => u.isOffice);
      final route = RouteModel(id: 'r_fs', name: 'Force Sale Route');
      final shop = ShopModel(
        id: 's_fs',
        name: 'Force Sale Kirana',
        address: 'Main Road',
        mobileNumber: '9822001122',
        routeId: route.id,
        routeName: route.name,
      );
      final pAlpha = CatalogProduct(
        id: 'fs_alpha_1',
        name: 'ALPHA TESTPUSH WIPRO Rs.10 CL10',
        category: 'Soaps',
        subcategory: 'Soaps',
        company: 'Wipro',
        firm: OrderCatalogService.purva,
        rate: 9.0,
        mrp: 10.0,
        stock: 50.0,
        unitsPerCase: 10,
        orderGroup: 'ALPHA GROUP',
      );
      final pZeta = CatalogProduct(
        id: 'fs_zeta_2',
        name: 'ZETA TESTPUSH WIPRO Rs.99 CL12',
        category: 'Soaps',
        subcategory: 'Soaps',
        company: 'Wipro',
        firm: OrderCatalogService.purva,
        rate: 85.0,
        mrp: 99.0,
        stock: 10.0,
        unitsPerCase: 12,
        orderGroup: 'ZETA GROUP',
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
        'app_custom_products_v1': [
          jsonEncode(pAlpha.toJson()),
          jsonEncode(pZeta.toJson()),
        ],
      });
      OrderCatalogService.setCustomProducts(const []);
      OrderCatalogService.setHiddenProductIds(const []);
      OrderCatalogService.setCompanySchemePercents(const {});
      OrderCatalogService.setProductSchemeRules(const []);
      OrderCatalogService.setForceSaleRules(const []);
      OrderCatalogService.setComboRules(const []);
      addTearDown(() => OrderCatalogService.setForceSaleRules(const []));

      final storage = StorageService();
      final provider = CollectionProvider(
        storage: storage,
        supabase: SupabaseService.forTesting(),
      );
      await provider.initialize();
      final authProvider = AuthProvider();
      await authProvider.initialize();

      Widget wrap(Widget child) => MultiProvider(
        providers: [
          ChangeNotifierProvider<AuthProvider>.value(value: authProvider),
          ChangeNotifierProvider<CollectionProvider>.value(value: provider),
        ],
        child: MaterialApp(home: Scaffold(body: child)),
      );

      // 1. Open ERP -> Stock & Catalog -> Force Sale tab
      await tester.pumpWidget(wrap(const OfficeBillingHubScreen()));
      await tester.pumpAndSettle();

      await tester.tap(find.textContaining('Stock & Catalog').first);
      await tester.pumpAndSettle();

      final forceSaleChip = find.byKey(
        const ValueKey('stock_view_force_sale_chip'),
      );
      expect(forceSaleChip, findsOneWidget);
      await tester.tap(forceSaleChip);
      await tester.pumpAndSettle();

      // Search & select ZETA TESTPUSH WIPRO (with 7 Days period) and click Save Force Sale
      await tester.enterText(
        find.byKey(const ValueKey('force_sale_search_field')),
        'ZETA TESTPUSH',
      );
      await tester.pumpAndSettle();

      final zetaRuleId = ForceSaleRule.ruleKey(
        OrderCatalogService.purva,
        pZeta.id,
      );
      await tester.tap(
        find.byKey(ValueKey('force_sale_checkbox_$zetaRuleId')),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('force_sale_preset_7')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('force_sale_save_btn')));
      await tester.pumpAndSettle();

      // Persisted cleanly + shows NEW badge in Force Sale list
      expect(provider.forceSaleRules.length, 1);
      expect(
        find.byKey(ValueKey('force_sale_new_tag_$zetaRuleId')),
        findsOneWidget,
      );

      // Verify persistence survives fresh CollectionProvider reload from StorageService
      final reloadedProvider = CollectionProvider(
        storage: storage,
        supabase: SupabaseService.forTesting(),
      );
      await reloadedProvider.initialize();
      expect(reloadedProvider.forceSaleRules.length, 1);
      expect(reloadedProvider.forceSaleRules.first.productId, pZeta.id);

      // 2. Check Stock Summary inside ERP Stock & Catalog: NEW badge appears on ZETA
      await tester.tap(find.byKey(const ValueKey('stock_view_summary_chip')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextField, 'Search SKU stock & rates...'),
        'ZETA TESTPUSH',
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(ValueKey('stock_summary_new_tag_${pZeta.id}_base')),
        findsOneWidget,
      );

      // 3. Open Order Login (OutletOrderBookingScreen) for Wipro -> ZETA GROUP is at TOP with NEW badge!
      tester.view.physicalSize = const Size(960, 900);
      await tester.pumpWidget(
        wrap(
          OutletOrderBookingScreen(
            shop: shop,
            selectedDate: DateTime(2026, 12, 31),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Company header shows NEW tag -> tap Wipro to expand
      expect(
        find.byKey(const ValueKey('order_company_force_sale_tag_Wipro')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('order_company_header_Wipro')));
      await tester.pumpAndSettle();

      final zetaGroupKey =
          'grp::purva enterprises::wipro::ZETA GROUP';
      final alphaGroupKey =
          'grp::purva enterprises::wipro::ALPHA GROUP';
      // Even without filtering, ZETA GROUP + NEW floats straight to the top of Wipro!
      expect(
        find.byKey(ValueKey('order_desktop_force_sale_tag_$zetaGroupKey')),
        findsOneWidget,
      );

      // Narrow to TESTPUSH WIPRO so both ZETA GROUP and ALPHA GROUP stack together
      await tester.enterText(
        find.byKey(const ValueKey('order_catalog_search_input')),
        'TESTPUSH WIPRO',
      );
      await tester.pumpAndSettle();
      final zetaY = tester.getTopLeft(find.text('ZETA GROUP')).dy;
      final alphaY = tester.getTopLeft(find.text('ALPHA GROUP')).dy;
      expect(zetaY, lessThan(alphaY));

      // 4. Expire interval (yesterday -> yesterday) -> NEW tags vanish and ALPHA returns above ZETA!
      final yesterday = DateTime.now().subtract(const Duration(days: 2));
      await provider.saveForceSaleRule(
        provider.forceSaleRules.first.copyWith(
          startDate: yesterday,
          endDate: yesterday,
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('order_company_force_sale_tag_Wipro')),
        findsNothing,
      );
      expect(
        find.byKey(ValueKey('order_desktop_force_sale_tag_$zetaGroupKey')),
        findsNothing,
      );
      final alphaAfterY = tester.getTopLeft(find.text('ALPHA GROUP')).dy;
      final zetaAfterY = tester.getTopLeft(find.text('ZETA GROUP')).dy;
      expect(alphaAfterY, lessThan(zetaAfterY));
      expect(find.byKey(ValueKey('order_force_sale_tag_$alphaGroupKey')), findsNothing);
    },
  );
}
