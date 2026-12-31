import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:daily_collection_app/models/erp_billing_models.dart';
import 'package:daily_collection_app/models/erp_settings_model.dart';
import 'package:daily_collection_app/models/order_model.dart';
import 'package:daily_collection_app/models/route_model.dart';
import 'package:daily_collection_app/models/shop_model.dart';
import 'package:daily_collection_app/models/user_model.dart';
import 'package:daily_collection_app/providers/auth_provider.dart';
import 'package:daily_collection_app/providers/collection_provider.dart';
import 'package:daily_collection_app/services/order_catalog_service.dart';
import 'package:daily_collection_app/services/storage_service.dart';
import 'package:daily_collection_app/services/supabase_service.dart';
import 'package:daily_collection_app/services/tally_integration_service.dart';
import 'package:daily_collection_app/widgets/erp_sales_invoice_builder.dart';
import 'package:daily_collection_app/widgets/tally_voucher_widgets.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Map<String, Object> basePrefs({
    List<CatalogProduct> products = const [],
    List<RouteModel> routes = const [],
    List<ShopModel> shops = const [],
  }) {
    final office = UserModel.getInitialUsers().firstWhere((u) => u.isOffice);
    return {
      'app_sample_data_initialized_v1': true,
      'catalog_purva_stksum_v3': true,
      'catalog_purva_rate_sync_v5': true,
      'catalog_purva_hsn_fix_v4': true,
      'catalog_purva_tax_backfill_v1': true,
      'catalog_clean_purva_manas_v2': true,
      'purva_real_catalog_reset_v1': true,
      'manas_stksum_reset_dec26_v1': true,
      'app_routes_v1': [for (final r in routes) jsonEncode(r.toJson())],
      'app_shops_v1': [for (final s in shops) jsonEncode(s.toJson())],
      'app_users_cache_v1': jsonEncode([office.toJson()]),
      'current_logged_in_user_id_v1': office.id,
      'app_custom_products_v1': [
        for (final p in products) jsonEncode(p.toJson()),
      ],
    };
  }

  test(
    'Per-firm forward date lock persists per firm, blocks earlier dates, allows lock date or above, and leaves other firm independent',
    () async {
      SharedPreferences.setMockInitialValues(basePrefs());
      final storage = StorageService();
      final provider = CollectionProvider(
        storage: storage,
        supabase: SupabaseService.forTesting(),
      );
      await provider.initialize();

      final dec31 = DateTime(2026, 12, 31);
      final jan01 = DateTime(2027, 1, 1);
      final jan02 = DateTime(2027, 1, 2);

      // Initially neither firm is locked
      expect(
        provider.minWorkingDateForFirm(OrderCatalogService.purva),
        isNull,
      );
      expect(
        provider.minWorkingDateForFirm(OrderCatalogService.manas),
        isNull,
      );
      expect(
        provider.effectiveVoucherDateForFirm(
          OrderCatalogService.purva,
          now: dec31,
        ),
        dec31,
      );

      // Selecting today (31 Dec on 31 Dec) does not create a forward lock
      expect(
        await provider.lockFirmForwardDateIfNeeded(
          OrderCatalogService.purva,
          dec31,
          now: dec31,
        ),
        isFalse,
      );

      // Selecting 1 Jan on 31 Dec in Purva locks Purva >= 1 Jan ONLY
      expect(
        await provider.lockFirmForwardDateIfNeeded(
          OrderCatalogService.purva,
          jan01,
          now: dec31,
        ),
        isTrue,
      );
      expect(
        provider.minWorkingDateForFirm(OrderCatalogService.purva),
        jan01,
      );
      expect(
        provider.effectiveVoucherDateForFirm(
          OrderCatalogService.purva,
          now: dec31,
        ),
        jan01,
      );
      expect(
        provider.isDateBeforeFirmLock(OrderCatalogService.purva, dec31),
        isTrue,
      );
      expect(
        provider.isDateBeforeFirmLock(OrderCatalogService.purva, jan01),
        isFalse,
      );
      expect(
        provider.isDateBeforeFirmLock(OrderCatalogService.purva, jan02),
        isFalse,
      );

      // Manas Sales stays completely independent until it selects a forward date
      expect(
        provider.minWorkingDateForFirm(OrderCatalogService.manas),
        isNull,
      );
      expect(
        provider.isDateBeforeFirmLock(OrderCatalogService.manas, dec31),
        isFalse,
      );
      expect(
        provider.effectiveVoucherDateForFirm(
          OrderCatalogService.manas,
          now: dec31,
        ),
        dec31,
      );

      // Persists across fresh reload, and even when clock becomes 1 Jan, 31 Dec remains blocked
      final reloaded = CollectionProvider(
        storage: storage,
        supabase: SupabaseService.forTesting(),
      );
      await reloaded.initialize();
      expect(
        reloaded.minWorkingDateForFirm(OrderCatalogService.purva),
        jan01,
      );
      expect(
        reloaded.isDateBeforeFirmLock(OrderCatalogService.purva, dec31),
        isTrue,
      );
      expect(
        reloaded.minWorkingDateForFirm(OrderCatalogService.manas),
        isNull,
      );

      // ErpSettings JSON round-trip preserves minWorkingDates
      final rt = ErpSettings.fromJson(reloaded.erpSettings.toJson());
      expect(rt.minWorkingDateForFirm(OrderCatalogService.purva), jan01);
      expect(rt.minWorkingDateForFirm(OrderCatalogService.manas), isNull);
    },
  );

  testWidgets(
    'Clicking product in Sales Bill opens complete product list to swap product, and forward date lock blocks earlier dates per firm in UI',
    (tester) async {
      final prodA = CatalogProduct(
        id: 'swap_prod_a',
        name: 'SWAP INITIAL SPREAD 225G Rs.149 CL24',
        company: 'Funfoods',
        firm: OrderCatalogService.purva,
        category: 'Spreads',
        subcategory: 'Spreads',
        packing: '225G',
        rate: 109.05,
        mrp: 149.0,
        unitsPerCase: 24,
        stock: 100.0,
        defaultUnit: 'PCS',
        gstPercent: 5.0,
        hsnCode: '21039090',
        variants: const [],
      );
      final prodB = CatalogProduct(
        id: 'swap_prod_b',
        name: 'SWAP REPLACEMENT LIQUID 125ML Rs.91 CL96',
        company: 'Reckitt',
        firm: OrderCatalogService.purva,
        category: 'Antiseptic',
        subcategory: 'Antiseptic',
        packing: '125ML',
        rate: 76.29,
        mrp: 91.0,
        unitsPerCase: 96,
        stock: 48.0,
        defaultUnit: 'PCS',
        gstPercent: 18.0,
        hsnCode: '30049099',
        variants: const [],
      );
      final route = RouteModel(id: 'r_swap', name: 'Swap Route');
      final shop = ShopModel(
        id: 's_swap',
        name: 'Tushar Provision Stores',
        address: 'Main Road',
        mobileNumber: '9822001234',
        routeId: route.id,
        routeName: route.name,
      );

      SharedPreferences.setMockInitialValues(
        basePrefs(products: [prodA, prodB], routes: [route], shops: [shop]),
      );
      OrderCatalogService.setCustomProducts(const []);
      OrderCatalogService.setHiddenProductIds(const []);
      OrderCatalogService.setCompanySchemePercents(const {});
      OrderCatalogService.setComboRules(const []);

      final provider = CollectionProvider(
        storage: StorageService(),
        supabase: SupabaseService.forTesting(),
      );
      await provider.initialize();
      final authProvider = AuthProvider();
      await authProvider.initialize();

      SalesBillModel? savedBill;
      Widget wrap(Widget child) => MultiProvider(
        providers: [
          ChangeNotifierProvider<AuthProvider>.value(value: authProvider),
          ChangeNotifierProvider<CollectionProvider>.value(value: provider),
        ],
        child: MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(size: Size(1440, 900)),
            child: Scaffold(body: child),
          ),
        ),
      );

      await tester.pumpWidget(
        wrap(ErpSalesInvoiceBuilder(onBillSaved: (b) => savedBill = b)),
      );
      await tester.pumpAndSettle();

      // 1. Add initial product via item bar
      final searchField = find.descendant(
        of: find.byType(TallyStockItemAutocompleteBar),
        matching: find.byType(TextField),
      );
      await tester.tap(searchField);
      await tester.pumpAndSettle();
      await tester.enterText(searchField, 'SWAP INITIAL');
      await tester.pumpAndSettle();
      await tester.tap(
        find
            .descendant(
              of: find.byType(TallyStockItemAutocompleteBar),
              matching: find.textContaining('SWAP INITIAL SPREAD 225G'),
            )
            .first,
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const ValueKey('alloc_ut_field')), '2');
      await tester.tap(find.byKey(const ValueKey('alloc_confirm_btn')));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('sales_row_item_tap_0')),
        findsOneWidget,
      );
      expect(find.textContaining('SWAP INITIAL SPREAD'), findsWidgets);

      // 2. Tap the product row cell -> complete stock list opens -> replace with SWAP REPLACEMENT LIQUID
      await tester.tap(find.byKey(const ValueKey('sales_row_item_tap_0')));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('alt_s_stock_search_field')),
        findsOneWidget,
      );
      await tester.enterText(
        find.byKey(const ValueKey('alt_s_stock_search_field')),
        'SWAP REPLACEMENT LIQUID',
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(ValueKey('alt_s_stock_row_${prodB.id}_')),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('alloc_ut_field')), findsOneWidget);
      await tester.enterText(find.byKey(const ValueKey('alloc_ut_field')), '3');
      await tester.tap(find.byKey(const ValueKey('alloc_confirm_btn')));
      await tester.pumpAndSettle();

      // Row 0 replaced in-place cleanly with new SKU & rates; old SKU is gone from rows
      expect(find.textContaining('SWAP REPLACEMENT LIQUID'), findsWidgets);
      expect(
        find.byKey(ValueKey('sales_item_rate_${prodB.id}')),
        findsOneWidget,
      );
      expect(find.byKey(ValueKey('sales_item_rate_${prodA.id}')), findsNothing);

      // 3. Test forward date lock in Purva Enterprises (select tomorrow = today + 1 day)
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      final tomorrow = today.add(const Duration(days: 1));
      final dayAfterTomorrow = today.add(const Duration(days: 2));

      final dateField = find.byKey(const ValueKey('sales_invoice_date_field'));
      await tester.tap(dateField);
      await tester.pumpAndSettle();
      await tester.enterText(
        dateField,
        TallyDateParser.formatDisplay(tomorrow),
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();

      expect(
        provider.minWorkingDateForFirm(OrderCatalogService.purva),
        tomorrow,
      );
      expect(find.byKey(const ValueKey('sales_date_lock_badge')), findsOneWidget);

      // Switching to Manas Sales shows NO lock badge and stays on today's unlocked date
      await tester.tap(
        find.byKey(const ValueKey('sales_firm_Purva Enterprises')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Manas Sales').last);
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('sales_date_lock_badge')), findsNothing);
      final manasDateCtrl = tester
          .widget<TextField>(dateField)
          .controller!
          .text;
      expect(manasDateCtrl, TallyIntegrationService.formatDisplayDate(today));

      // Switch back to Purva Enterprises -> lock badge & tomorrow's date return
      await tester.tap(find.byKey(const ValueKey('sales_firm_Manas Sales')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Purva Enterprises').last);
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('sales_date_lock_badge')), findsOneWidget);
      expect(
        tester.widget<TextField>(dateField).controller!.text,
        TallyIntegrationService.formatDisplayDate(tomorrow),
      );

      // Try typing today's earlier date in locked Purva -> blocked by field error AND blocked on Save
      await tester.tap(dateField);
      await tester.pumpAndSettle();
      await tester.enterText(dateField, TallyDateParser.formatDisplay(today));
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();

      expect(
        find.text('Min ${TallyDateParser.formatDisplay(tomorrow)}'),
        findsOneWidget,
      );
      await tester.ensureVisible(
        find.byKey(const ValueKey('save_sales_bill_button')),
      );
      await tester.tap(find.byKey(const ValueKey('save_sales_bill_button')));
      await tester.pumpAndSettle();
      expect(savedBill, isNull);
      expect(
        find.textContaining('Date cannot be earlier than'),
        findsOneWidget,
      );

      // Dismiss SnackBar before inspecting calendar & saving valid forward date
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();

      // Open Calendar picker while locked >= tomorrow: verify DatePickerDialog opens cleanly without asserting and cannot pick today
      await tester.tap(
        find.descendant(
          of: dateField,
          matching: find.byIcon(Icons.calendar_today_outlined),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(DatePickerDialog), findsOneWidget);
      if (today.month == tomorrow.month && today.year == tomorrow.year) {
        await tester.tap(find.text('${today.day}').first, warnIfMissed: false);
        await tester.pumpAndSettle();
        // Dialog remains open because today is before firstDate (= tomorrow)
        expect(find.byType(DatePickerDialog), findsOneWidget);
      }
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      // Setting dayAfterTomorrow (>= lock date) succeeds and saves the replaced SKU cleanly!
      await tester.tap(dateField);
      await tester.pumpAndSettle();
      await tester.enterText(
        dateField,
        TallyDateParser.formatDisplay(dayAfterTomorrow),
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(
        provider.minWorkingDateForFirm(OrderCatalogService.purva),
        dayAfterTomorrow,
      );

      await tester.ensureVisible(
        find.byKey(const ValueKey('save_sales_bill_button')),
      );
      await tester.tap(find.byKey(const ValueKey('save_sales_bill_button')));
      await tester.pumpAndSettle();

      expect(savedBill, isNotNull);
      expect(savedBill!.items.length, 1);
      expect(savedBill!.items.first.productId, prodB.id);
      expect(savedBill!.items.first.totalUnits, 3);
      expect(
        ErpSettings.dateOnly(savedBill!.billDate),
        dayAfterTomorrow,
      );
    },
  );
}
