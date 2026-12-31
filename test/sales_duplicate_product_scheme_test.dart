import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:daily_collection_app/models/erp_billing_models.dart';
import 'package:daily_collection_app/models/order_model.dart';
import 'package:daily_collection_app/models/route_model.dart';
import 'package:daily_collection_app/models/shop_model.dart';
import 'package:daily_collection_app/models/user_model.dart';
import 'package:daily_collection_app/providers/auth_provider.dart';
import 'package:daily_collection_app/providers/collection_provider.dart';
import 'package:daily_collection_app/services/order_catalog_service.dart';
import 'package:daily_collection_app/services/storage_service.dart';
import 'package:daily_collection_app/services/supabase_service.dart';
import 'package:daily_collection_app/widgets/erp_sales_invoice_builder.dart';
import 'package:daily_collection_app/widgets/tally_voucher_widgets.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'ErpSalesInvoiceBuilder allows adding the same product multiple times (e.g. 3 pcs paid + 1 pc @ 99% scheme), enforces combined stock, and reloads both rows cleanly',
    (tester) async {
      final prod = CatalogProduct(
        id: 'dup_soap_1',
        name: 'DUP TEST SOAP 100G Rs.40 CL24',
        company: 'Wipro',
        firm: OrderCatalogService.purva,
        category: 'Soaps',
        subcategory: 'Soaps',
        packing: '100G',
        rate: 100.0,
        mrp: 120.0,
        unitsPerCase: 24,
        stock: 4.0,
        defaultUnit: 'PCS',
        gstPercent: 5.0,
        hsnCode: '34011190',
        variants: const [],
      );
      final route = RouteModel(id: 'r_dup', name: 'Dup Route');
      final shop = ShopModel(
        id: 's_dup',
        name: 'Dup Test Mart',
        address: 'Market Road',
        mobileNumber: '9822009999',
        routeId: route.id,
        routeName: route.name,
      );
      final office = UserModel.getInitialUsers().firstWhere((u) => u.isOffice);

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
        'app_custom_products_v1': [jsonEncode(prod.toJson())],
      });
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

      Future<void> pickProductInSearch() async {
        final searchField = find.descendant(
          of: find.byType(TallyStockItemAutocompleteBar),
          matching: find.byType(TextField),
        );
        await tester.tap(searchField);
        await tester.pumpAndSettle();
        await tester.enterText(searchField, 'DUP TEST SOAP');
        await tester.pumpAndSettle();
        await tester.tap(
          find
              .descendant(
                of: find.byType(TallyStockItemAutocompleteBar),
                matching: find.textContaining('DUP TEST SOAP 100G'),
              )
              .first,
        );
        await tester.pumpAndSettle();
      }

      // 1. Add first row: 3 pcs at normal rate (0% scheme)
      await pickProductInSearch();
      expect(find.byKey(const ValueKey('alloc_ut_field')), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('alloc_ut_field')),
        '3',
      );
      await tester.tap(find.byKey(const ValueKey('alloc_confirm_btn')));
      await tester.pumpAndSettle();

      // 2. Add SAME product a second time: 1 pc with 99% scheme
      await pickProductInSearch();
      expect(find.byKey(const ValueKey('alloc_ut_field')), findsOneWidget);
      // New line dialog must start empty (not prefilled with Row 1's 3 pcs!)
      final utField2 = tester.widget<TextField>(
        find.byKey(const ValueKey('alloc_ut_field')),
      );
      expect(utField2.controller?.text ?? '', isNot('3'));
      await tester.enterText(
        find.byKey(const ValueKey('alloc_ut_field')),
        '1',
      );
      await tester.enterText(
        find.byKey(const ValueKey('alloc_disc_field')),
        '99',
      );
      await tester.tap(find.byKey(const ValueKey('alloc_confirm_btn')));
      await tester.pumpAndSettle();

      // Both rows must coexist without overwriting or DuplicateKey errors
      expect(
        find.byKey(ValueKey('sales_item_rate_${prod.id}')),
        findsOneWidget,
      );
      expect(
        find.byKey(ValueKey('sales_item_rate_${prod.id}#1')),
        findsOneWidget,
      );

      // 3. Trying to add a 3rd row exceeds total live stock (4 = 3 + 1 already used)
      await pickProductInSearch();
      expect(find.byKey(const ValueKey('alloc_ut_field')), findsNothing);
      expect(find.textContaining('already allocated in bill'), findsOneWidget);

      // 4. Save bill -> persists BOTH rows (3 pcs @ 0%, 1 pc @ 99%) & deducts 4 stock (4 -> 0)
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      await tester.ensureVisible(
        find.byKey(const ValueKey('save_sales_bill_button')),
      );
      await tester.tap(find.byKey(const ValueKey('save_sales_bill_button')));
      await tester.pumpAndSettle();

      expect(savedBill, isNotNull);
      expect(savedBill!.items.length, 2);
      expect(savedBill!.items[0].productId, prod.id);
      expect(savedBill!.items[0].totalUnits, 3);
      expect(savedBill!.items[0].discountPercent, 0.0);
      expect(savedBill!.items[1].productId, prod.id);
      expect(savedBill!.items[1].totalUnits, 1);
      expect(savedBill!.items[1].discountPercent, 99.0);
      expect(savedBill!.totalUnits, 4);
      // 3 * 100 = 300.00 + 1 * 100 * 0.01 = 1.00 => 301 taxable + 5% GST = 316.05 -> rounded 316.0
      expect(savedBill!.grandTotal, 316.0);
      expect(OrderCatalogService.getBaseStock(prod.id), 0.0);

      // 5. Reopening saved bill for editing preserves BOTH rows cleanly
      await tester.pumpWidget(
        wrap(ErpSalesInvoiceBuilder(existingBill: savedBill)),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(ValueKey('sales_item_rate_${prod.id}')),
        findsOneWidget,
      );
      expect(
        find.byKey(ValueKey('sales_item_rate_${prod.id}#1')),
        findsOneWidget,
      );
    },
  );
}
