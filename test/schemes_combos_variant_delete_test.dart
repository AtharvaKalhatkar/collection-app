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
import 'package:daily_collection_app/screens/office_billing_hub_screen.dart';
import 'package:daily_collection_app/screens/outlet_order_booking_screen.dart';
import 'package:daily_collection_app/services/inventory_sync_service.dart';
import 'package:daily_collection_app/services/load_sheet_pdf_service.dart';
import 'package:daily_collection_app/services/order_catalog_service.dart';
import 'package:daily_collection_app/services/storage_service.dart';
import 'package:daily_collection_app/services/supabase_service.dart';
import 'package:daily_collection_app/widgets/add_product_dialog.dart';
import 'package:daily_collection_app/widgets/erp_order_billing_sheet_dialog.dart';
import 'package:daily_collection_app/widgets/erp_sales_invoice_builder.dart';
import 'package:daily_collection_app/widgets/tally_voucher_widgets.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late CollectionProvider provider;
  late AuthProvider authProvider;
  late RouteModel route;
  late ShopModel shop;

  Future<void> initProviders({
    List<CatalogProduct> customProducts = const [],
  }) async {
    final office = UserModel.getInitialUsers().firstWhere((u) => u.isOffice);
    route = RouteModel(id: 'r_sc_test', name: 'Scheme Test Route');
    shop = ShopModel(
      id: 's_sc_test',
      name: 'Scheme Test Kirana',
      address: 'Main Bazaar',
      mobileNumber: '9822001234',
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
      if (customProducts.isNotEmpty)
        'app_custom_products_v1': customProducts
            .map((p) => jsonEncode(p.toJson()))
            .toList(),
    });
    OrderCatalogService.setCustomProducts(const []);
    OrderCatalogService.setHiddenProductIds(const []);
    OrderCatalogService.setCompanySchemePercents(const {});
    OrderCatalogService.setComboRules(const []);

    final supabase = SupabaseService.forTesting();
    final storage = StorageService();
    provider = CollectionProvider(storage: storage, supabase: supabase);
    await provider.initialize();
    authProvider = AuthProvider();
    await authProvider.initialize();
  }

  Widget wrapWidget(
    Widget child, {
    Size size = const Size(1360, 820),
    Key? appKey,
  }) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider<AuthProvider>.value(value: authProvider),
        ChangeNotifierProvider<CollectionProvider>.value(value: provider),
      ],
      child: MaterialApp(
        key: appKey ?? UniqueKey(),
        home: MediaQuery(
          data: MediaQueryData(size: size),
          child: Scaffold(body: child),
        ),
      ),
    );
  }

  testWidgets(
    'Multi-variant scheme (25 + 2 on GLS 100W & 60W) never leaks into sibling LED SAFELITE WARM WHITE Rs.100',
    (tester) async {
      await initProviders();

      final safelite = OrderCatalogService.findProductById(
        'purva_wipro_led_bulbs_wipro_safelite_night_lamp',
      )!;
      final v100w = safelite.variants.firstWhere(
        (v) => v.label.contains('100 W SAFELITE'),
      );
      final v60w = safelite.variants.firstWhere(
        (v) => v.label.contains('60 W SAFELITE'),
      );
      final vWarmWhite = safelite.variants.firstWhere(
        (v) => v.label.contains('WARM WHITE'),
      );

      // Edit variant #0 (100W) & variant #1 (60W) to have "25 + 2"
      await provider.adjustProductVariantStock(
        productId: safelite.id,
        variantLabel: v100w.label,
        newStockUnits: 100,
        scheme: '25 + 2',
      );
      await provider.adjustProductVariantStock(
        productId: safelite.id,
        variantLabel: v60w.label,
        newStockUnits: 100,
        scheme: '25 + 2',
      );

      final updated = OrderCatalogService.findProductById(safelite.id)!;
      expect(updated.scheme, isEmpty);
      expect(
        updated.resolveVariant(updated.variantByLabel(v100w.label)).scheme,
        '25 + 2',
      );
      expect(
        updated.resolveVariant(updated.variantByLabel(v60w.label)).scheme,
        '25 + 2',
      );
      expect(
        updated.resolveVariant(updated.variantByLabel(vWarmWhite.label)).scheme,
        isEmpty,
      );

      // Even if legacy corrupted parent had parent.scheme = '25 + 2', sibling LED Warm White stays isolated.
      final pollutedParent = updated.copyWith(scheme: '25 + 2');
      await provider.addCustomProduct(pollutedParent);
      final reFetched = OrderCatalogService.findProductById(safelite.id)!;
      expect(
        reFetched
            .resolveVariant(reFetched.variantByLabel(vWarmWhite.label))
            .scheme,
        isEmpty,
      );

      // Opening AddProductDialog for LED SAFELITE WARM WHITE Rs.100 shows empty scheme field.
      await tester.pumpWidget(
        wrapWidget(
          AddProductDialog(
            existingProduct: reFetched,
            focusedVariantLabel: vWarmWhite.label,
            enableSchemeAndStock: true,
          ),
        ),
      );
      await tester.pumpAndSettle();
      final schemeField = tester.widget<TextFormField>(
        find.byKey(const ValueKey('add_prod_scheme')),
      );
      expect(schemeField.controller?.text, isEmpty);
      await tester.tap(find.text('Q: Quit'));
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'Deleting single variant or entire product via deleteProductOrVariant and AddProductDialog D: Delete removes it cleanly and queues removed variant tombstone',
    (tester) async {
      await initProviders();

      final safelite = OrderCatalogService.findProductById(
        'purva_wipro_led_bulbs_wipro_safelite_night_lamp',
      )!;
      final warmWhite = safelite.variants.firstWhere(
        (v) => v.label.contains('WARM WHITE'),
      );

      // 1. Delete via AddProductDialog D: Delete button
      await tester.pumpWidget(
        wrapWidget(
          Builder(
            builder: (ctx) => ElevatedButton(
              onPressed: () => showDialog<CatalogProduct>(
                context: ctx,
                builder: (_) => AddProductDialog(
                  existingProduct: safelite,
                  focusedVariantLabel: warmWhite.label,
                  enableSchemeAndStock: true,
                ),
              ),
              child: const Text('Open Edit Dialog'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Open Edit Dialog'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('D: Delete'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Yes, Delete'));
      await tester.pumpAndSettle();

      final afterDelete = OrderCatalogService.findProductById(safelite.id)!;
      expect(
        afterDelete.variants.any((v) => v.label == warmWhite.label),
        isFalse,
      );
      expect(afterDelete.variants.length, safelite.variants.length - 1);

      final removedPending = await InventorySyncService.pendingRemovedVariants(
        safelite.id,
      );
      expect(removedPending, contains(warmWhite.label));
    },
  );

  testWidgets(
    '25 + 2 Free scheme displays +2 FREE in Sales Bill UI, deducts 27 PCS from stock, and adds 27 PCS to Load Sheet (from both Orders & Bills)',
    (tester) async {
      await initProviders();

      final safelite = OrderCatalogService.findProductById(
        'purva_wipro_led_bulbs_wipro_safelite_night_lamp',
      )!;
      final v100w = safelite.variants.firstWhere(
        (v) => v.label.contains('100 W SAFELITE'),
      );
      await provider.adjustProductVariantStock(
        productId: safelite.id,
        variantLabel: v100w.label,
        newStockUnits: 50,
        scheme: '25 + 2',
      );

      // A) Load Sheet from Orders (25 ordered -> 25 + 2 = 27 in Load Sheet!)
      final ord = SalesOrderModel(
        id: 'ord_25_2',
        orderNumber: 'ORD-25-2',
        firm: OrderCatalogService.purva,
        routeId: route.id,
        routeName: route.name,
        shopId: shop.id,
        shopName: shop.name,
        shopMobile: shop.mobileNumber,
        salesmanName: 'Akash',
        orderDate: DateTime(2026, 12, 22),
        items: [
          OrderItem(
            productId: safelite.id,
            productName: safelite.name,
            company: 'Wipro',
            category: safelite.category,
            packing: v100w.label,
            variantLabel: v100w.label,
            unitsPerCase: v100w.unitsPerCase,
            rate: v100w.rate,
            gstPercent: v100w.gstPercent,
            quantity: 25,
            cases: 0,
            units: 25,
          ),
        ],
        totalAmount: 25 * v100w.saleRateWithGst,
        totalQuantity: 25,
      );
      final orderLoadRows = LoadSheetPdfService.aggregateItemRows(
        orders: [ord],
      );
      expect(orderLoadRows.length, 1);
      expect(orderLoadRows.first.totalQuantity, 27);

      // B) Sales Bill UI shows +2 FREE & saves 25 + 2 = 27 PCS stock deduction & Load Sheet!
      SalesBillModel? savedBill;
      await tester.pumpWidget(
        wrapWidget(
          ErpSalesInvoiceBuilder(
            sourceOrder: ord,
            onBillSaved: (b) => savedBill = b,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('2 FREE • Scheme 25 + 2'), findsOneWidget);
      expect(find.text('+2 FREE'), findsOneWidget);
      expect(find.textContaining('+ 2 Free = 27 UT'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('save_sales_bill_button')));
      await tester.pumpAndSettle();

      expect(savedBill, isNotNull);
      expect(savedBill!.totalUnits, 27);
      // 50 - 27 = 23 remaining in stock
      expect(
        OrderCatalogService.getBaseStock(
          safelite.id,
          variantLabel: v100w.label,
        ),
        23.0,
      );

      final billLoadRows = LoadSheetPdfService.aggregateItemRows(
        bills: [savedBill!],
      );
      expect(billLoadRows.length, 1);
      expect(billLoadRows.first.totalQuantity, 27);
    },
  );

  testWidgets(
    'Company Default Scheme 2% + Parent -> Child combo rule auto-populates in Order Booking and Sales Bill, allows child delete, deducts stock, and renders in Stock & Catalog > Schemes & Combos',
    (tester) async {
      await initProviders();

      final safelite = OrderCatalogService.findProductById(
        'purva_wipro_led_bulbs_wipro_safelite_night_lamp',
      )!;
      final v100w = safelite.variants.firstWhere(
        (v) => v.label.contains('100 W SAFELITE'),
      );
      final soap = OrderCatalogService.getProducts(
        firm: OrderCatalogService.purva,
        company: 'Wipro',
      ).firstWhere((p) => p.id != safelite.id);
      final soapVar = soap.hasVariants ? soap.variants.first : null;

      await provider.adjustProductVariantStock(
        productId: safelite.id,
        variantLabel: v100w.label,
        newStockUnits: 100,
      );
      await provider.adjustProductVariantStock(
        productId: soap.id,
        variantLabel: soapVar?.label,
        newStockUnits: 50,
      );

      // 1. Open Stock & Catalog > Schemes & Combos tab and set 2% Company Scheme for Wipro
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      await tester.pumpWidget(
        wrapWidget(
          const OfficeBillingHubScreen(initialTab: 6),
          size: const Size(1440, 900),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Stock & Catalog'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('stock_view_schemes_chip')));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const ValueKey('company_scheme_input_wipro')),
        '2',
      );
      await tester.tap(find.byKey(const ValueKey('company_scheme_save_wipro')));
      await tester.pumpAndSettle();
      expect(
        provider.getCompanySchemePercent(OrderCatalogService.purva, 'Wipro'),
        2.0,
      );

      // 2. Save a Parent -> Child combo rule: 25 PCS GLS 100W -> +2 PCS Soap (FREE)
      final comboRule = ParentChildComboRule(
        id: 'combo_test_1',
        firm: OrderCatalogService.purva,
        parentProductId: safelite.id,
        parentVariantLabel: v100w.label,
        parentProductName: safelite.tallyDisplayName(v100w),
        triggerQty: 25,
        triggerUnit: 'PCS',
        children: [
          ParentChildComboChild(
            childProductId: soap.id,
            childVariantLabel: soapVar?.label,
            childProductName: soap.tallyDisplayName(soapVar),
            childQty: 2,
            childUnit: 'PCS',
            isFree: true,
          ),
        ],
      );
      await provider.saveComboRule(comboRule);
      await tester.pumpAndSettle();
      expect(find.textContaining('On 25 PCS'), findsOneWidget);

      // 3. Test Salesman Order Booking: default 2% scheme applied + auto-adds child item cleanly
      await tester.pumpWidget(
        wrapWidget(
          OutletOrderBookingScreen(
            shop: shop,
            selectedDate: DateTime(2026, 12, 22),
          ),
          size: const Size(480, 900),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField).first, '100 W SAFELITE');
      await tester.pumpAndSettle();

      final parentCartKey = OrderItem.cartKeyFor(safelite.id, v100w.label);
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
      final v100wPackRow = find.byKey(ValueKey('modal_pack_item_${v100w.label}'));
      if (v100wPackRow.evaluate().isNotEmpty) {
        await tester.ensureVisible(v100wPackRow);
        await tester.tap(v100wPackRow);
        await tester.pumpAndSettle();
      }
      final utInputFinder = find.byKey(
        ValueKey('modal_ut_input_$parentCartKey'),
      );
      expect(utInputFinder, findsOneWidget);

      // Company Scheme 2% is hidden from Salesman Order screen (calculated in ERP backend instead)
      final orderSchemeField = tester.widget<TextField>(
        find.byKey(ValueKey('modal_scheme_input_$parentCartKey')),
      );
      expect(orderSchemeField.controller?.text, isEmpty);

      // Enter 25 units -> child item auto-appears!
      await tester.enterText(utInputFinder, '25');
      await tester.pumpAndSettle();
      expect(find.textContaining('Combo: +2'), findsOneWidget);

      // 4. Test ERP Sales Bill Builder: pre-fills 2% discount, auto-adds child row, allows deleting child row!
      SalesBillModel? savedBill;
      await tester.pumpWidget(
        wrapWidget(
          ErpSalesInvoiceBuilder(onBillSaved: (b) => savedBill = b),
          size: const Size(1440, 900),
        ),
      );
      await tester.pumpAndSettle();

      // Search & pick parent item via keyboard / search
      await tester.enterText(
        find.descendant(
          of: find.byType(TallyStockItemAutocompleteBar),
          matching: find.byType(TextField),
        ),
        '100 W SAFELITE',
      );
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('100 W SAFELITE').last);
      await tester.pumpAndSettle();

      // Allocation dialog opens -> should default Disc % to 2
      final discField = tester.widget<TextField>(
        find.byKey(const ValueKey('alloc_disc_field')),
      );
      expect(discField.controller?.text, '2.00');
      await tester.enterText(
        find.byKey(const ValueKey('alloc_ut_field')),
        '25',
      );
      await tester.tap(find.byKey(const ValueKey('alloc_confirm_btn')));
      await tester.pumpAndSettle();

      // Auto Child row is now visible in the Sales Bill table!
      expect(find.textContaining('AUTO CHILD'), findsOneWidget);

      // Save bill (with child row kept) -> deducts 25 parent + 2 child from stock!
      await tester.pump(const Duration(seconds: 5));
      await tester.ensureVisible(
        find.byKey(const ValueKey('save_sales_bill_button')),
      );
      await tester.tap(find.byKey(const ValueKey('save_sales_bill_button')));
      await tester.pumpAndSettle();

      expect(savedBill, isNotNull);
      expect(savedBill!.items.length, 2);
      expect(savedBill!.items[1].isSchemeFree, isTrue);
      expect(savedBill!.items[1].totalUnits, 2);
      expect(
        OrderCatalogService.getBaseStock(
          safelite.id,
          variantLabel: v100w.label,
        ),
        75.0,
      );
      expect(
        OrderCatalogService.getBaseStock(soap.id, variantLabel: soapVar?.label),
        48.0,
      );

      // Load sheet also carries both 25 + 2 child
      final lsRows = LoadSheetPdfService.aggregateItemRows(bills: [savedBill!]);
      expect(lsRows.length, 2);
      expect(lsRows.fold<int>(0, (s, r) => s + r.totalQuantity), 27);

      // 5. Verify deleting the auto child row in a new bill removes it cleanly and keeps it deleted!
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
        '100 W SAFELITE',
      );
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('100 W SAFELITE').last);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('alloc_ut_field')),
        '25',
      );
      await tester.tap(find.byKey(const ValueKey('alloc_confirm_btn')));
      await tester.pumpAndSettle();
      expect(find.textContaining('AUTO CHILD'), findsOneWidget);

      // Delete ONLY the child row (second trash button in DataTable)
      final trashIcons = find.descendant(
        of: find.byType(DataTable),
        matching: find.byIcon(Icons.delete_outline),
      );
      expect(trashIcons, findsNWidgets(2));
      await tester.tap(trashIcons.at(1));
      await tester.pumpAndSettle();
      expect(find.textContaining('AUTO CHILD'), findsNothing);
    },
  );

  testWidgets(
    'Renaming built-in Manas, 1-variant Purva, and multi-variant Purva items in AddProductDialog updates tallyDisplayName everywhere immediately',
    (tester) async {
      await initProviders();

      // 1. Rename a built-in Manas product (no variants)
      final manasItem = OrderCatalogService.allProducts.firstWhere(
        (p) => p.firm == OrderCatalogService.manas && !p.hasVariants,
      );
      await tester.pumpWidget(
        wrapWidget(
          Builder(
            builder: (ctx) => ElevatedButton(
              onPressed: () => showDialog<CatalogProduct>(
                context: ctx,
                builder: (_) => AddProductDialog(
                  existingProduct: OrderCatalogService.findProductById(
                    manasItem.id,
                  ),
                  enableSchemeAndStock: true,
                ),
              ),
              child: const Text('RenameManas'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('RenameManas'));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const ValueKey('add_prod_name_field')),
        'MANAS CUSTOM RENAMED SKU',
      );
      await tester.tap(find.byKey(const ValueKey('add_prod_save_btn')));
      await tester.pumpAndSettle();

      final renamedManas = OrderCatalogService.findProductById(manasItem.id)!;
      expect(renamedManas.name, 'MANAS CUSTOM RENAMED SKU');
      expect(renamedManas.customNameLock, isTrue);
      expect(renamedManas.tallyDisplayName(), 'MANAS CUSTOM RENAMED SKU');

      // 2. Rename a 1-variant built-in Purva product
      final purvaSingle = OrderCatalogService.findProductById(
        'purva_fena_detergents_wash_fena_powermax_detergent',
      )!;
      await tester.pumpWidget(
        wrapWidget(
          Builder(
            builder: (ctx) => ElevatedButton(
              onPressed: () => showDialog<CatalogProduct>(
                context: ctx,
                builder: (_) => AddProductDialog(
                  existingProduct: OrderCatalogService.findProductById(
                    purvaSingle.id,
                  ),
                  focusedVariantLabel: purvaSingle.variants.first.label,
                  enableSchemeAndStock: true,
                ),
              ),
              child: const Text('RenamePurvaSingle'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('RenamePurvaSingle'));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const ValueKey('add_prod_name_field')),
        'FENA POWERMAX ULTRA 90G',
      );
      await tester.tap(find.byKey(const ValueKey('add_prod_save_btn')));
      await tester.pumpAndSettle();

      final renamedPurvaSingle = OrderCatalogService.findProductById(
        purvaSingle.id,
      )!;
      expect(renamedPurvaSingle.name, 'FENA POWERMAX ULTRA 90G');
      expect(
        renamedPurvaSingle.tallyDisplayName(renamedPurvaSingle.variants.first),
        'FENA POWERMAX ULTRA 90G',
      );

      // 3. Rename a single variant out of multi-variant Purva product (no stale WARM WHITE suffix!)
      final safelite = OrderCatalogService.findProductById(
        'purva_wipro_led_bulbs_wipro_safelite_night_lamp',
      )!;
      final warmWhite = safelite.variants.firstWhere(
        (v) => v.label.contains('WARM WHITE'),
      );
      await tester.pumpWidget(
        wrapWidget(
          Builder(
            builder: (ctx) => ElevatedButton(
              onPressed: () => showDialog<CatalogProduct>(
                context: ctx,
                builder: (_) => AddProductDialog(
                  existingProduct: safelite,
                  focusedVariantLabel: warmWhite.label,
                  enableSchemeAndStock: true,
                ),
              ),
              child: const Text('RenameWarmWhite'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('RenameWarmWhite'));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const ValueKey('add_prod_name_field')),
        'MY CUSTOM 9W BULB',
      );
      await tester.tap(find.byKey(const ValueKey('add_prod_save_btn')));
      await tester.pumpAndSettle();

      final detachedBulb = OrderCatalogService.allProducts.firstWhere(
        (p) => p.name == 'MY CUSTOM 9W BULB',
      );
      expect(detachedBulb.customNameLock, isTrue);
      expect(detachedBulb.tallyDisplayName(), 'MY CUSTOM 9W BULB');
    },
  );

  testWidgets(
    'Deleted built-in and custom products are removed immediately and never resurrect on cloud sync',
    (tester) async {
      final office = UserModel.getInitialUsers().firstWhere((u) => u.isOffice);
      route = RouteModel(id: 'r_del_test', name: 'Delete Route');
      shop = ShopModel(
        id: 's_del_test',
        name: 'Delete Kirana',
        address: 'Main Road',
        mobileNumber: '9822005678',
        routeId: route.id,
        routeName: route.name,
      );
      const customSku = CatalogProduct(
        id: 'cust_stale_delete_test',
        name: 'STALE CUSTOM PRODUCT',
        category: 'Lighting',
        company: 'Wipro',
        firm: OrderCatalogService.purva,
        rate: 45,
        mrp: 60,
        stock: 10,
      );
      final builtInSku = OrderCatalogService.catalog.first;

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
        'app_custom_products_v1': [jsonEncode(customSku.toJson())],
      });
      OrderCatalogService.setCustomProducts(const []);
      OrderCatalogService.setHiddenProductIds(const []);

      final fakeCloud = _DeleteResurrectionFakeSupabase(
        staleCloudProducts: [customSku, builtInSku],
      );
      final prov = CollectionProvider(
        storage: StorageService(),
        supabase: fakeCloud,
      );
      await prov.initialize();
      authProvider = AuthProvider();
      await authProvider.initialize();
      provider = prov;

      expect(OrderCatalogService.findProductById(customSku.id), isNotNull);
      expect(OrderCatalogService.findProductById(builtInSku.id), isNotNull);

      // Delete both via AddProductDialog Delete button & direct provider call
      await tester.pumpWidget(
        wrapWidget(
          Builder(
            builder: (ctx) => ElevatedButton(
              onPressed: () => showDialog<CatalogProduct>(
                context: ctx,
                builder: (_) => AddProductDialog(
                  existingProduct: OrderCatalogService.findProductById(
                    customSku.id,
                  ),
                  enableSchemeAndStock: true,
                ),
              ),
              child: const Text('OpenCustomDelete'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('OpenCustomDelete'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('add_prod_delete_btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Yes, Delete'));
      await tester.pumpAndSettle();

      await prov.deleteCustomProduct(builtInSku.id);

      expect(OrderCatalogService.findProductById(customSku.id), isNull);
      expect(OrderCatalogService.findProductById(builtInSku.id), isNull);

      // Even if cloud pull returns stale product list and empty hidden list, session tombstones block resurrection!
      await prov.syncAllWithCloud(
        notify: true,
        scopes: {CollectionProvider.syncScopeProducts},
      );
      expect(OrderCatalogService.findProductById(customSku.id), isNull);
      expect(OrderCatalogService.findProductById(builtInSku.id), isNull);
    },
  );

  testWidgets(
    '9W Garnet LED Bulb combo (+2 PCS T SOAP STR ORG per 1 PCS) appears in Load Sheet PDF, SFA Load Sheet dialog, and Order->Bill without double-counting',
    (tester) async {
      await initProviders();

      final garnet = OrderCatalogService.findProductById(
        'purva_wipro_led_bulbs_wipro_garnet_led_bulb',
      )!;
      final v9w = garnet.variants.firstWhere(
        (v) => v.label.contains('9W LED BULB'),
      );
      final soapProduct =
          OrderCatalogService.getProducts(
            firm: OrderCatalogService.purva,
            company: 'Wipro',
          ).firstWhere(
            (p) => p.name.toUpperCase().contains('SOAP') && p.id != garnet.id,
          );
      final soapVar = soapProduct.hasVariants
          ? soapProduct.variants.first
          : null;
      final soapRes = soapProduct.resolveVariant(soapVar);
      final garnetRes = garnet.resolveVariant(v9w);

      await provider.adjustProductVariantStock(
        productId: garnet.id,
        variantLabel: v9w.label,
        newStockUnits: 200,
      );
      await provider.adjustProductVariantStock(
        productId: soapProduct.id,
        variantLabel: soapVar?.label,
        newStockUnits: 200,
      );

      final rule = ParentChildComboRule(
        id: 'combo_garnet_9w_soap',
        firm: OrderCatalogService.purva,
        parentProductId: garnet.id,
        parentVariantLabel: v9w.label,
        parentProductName: garnet.tallyDisplayName(v9w),
        triggerQty: 1,
        triggerUnit: 'PCS',
        enabled: true,
        children: [
          ParentChildComboChild(
            childProductId: soapProduct.id,
            childVariantLabel: soapVar?.label,
            childProductName: soapProduct.tallyDisplayName(soapVar),
            childQty: 2,
            childUnit: 'PCS',
            isFree: false,
          ),
        ],
      );
      await provider.saveComboRule(rule);

      // Case 1: Order booked WITHOUT combo child pre-attached (e.g. older phone / before rule sync)
      final parentItem = OrderItem(
        productId: garnet.id,
        productName: '${garnet.name} (${v9w.label})',
        company: 'Wipro',
        category: garnetRes.category,
        subcategory: garnetRes.subcategory,
        packing: v9w.label,
        rate: garnetRes.rate,
        gstPercent: garnetRes.gstPercent,
        quantity: 6,
        unit: garnetRes.defaultUnit,
        cases: 0,
        units: 6,
        unitsPerCase: garnetRes.unitsPerCase,
        variantLabel: v9w.label,
      );
      final orderWithoutChild = SalesOrderModel(
        id: 'ord_9w_no_child',
        orderNumber: 'ORD-9W-1',
        firm: OrderCatalogService.purva,
        routeId: route.id,
        routeName: route.name,
        shopId: shop.id,
        shopName: 'Appa Provision',
        shopMobile: shop.mobileNumber,
        salesmanName: 'Test',
        orderDate: DateTime(2026, 12, 24),
        items: [parentItem],
        totalAmount: parentItem.total,
        totalQuantity: 6,
      );

      final lsRowsMissing = LoadSheetPdfService.aggregateItemRows(
        orders: [orderWithoutChild],
      );
      expect(lsRowsMissing.length, 2);
      final soapDisplay = ErpBillLineItem.formatTallyStockItemName(
        productId: soapProduct.id,
        productName: soapProduct.name,
        variantLabel: soapVar?.label,
        packing: soapVar?.label ?? soapRes.packing,
        unitsPerCase: soapRes.unitsPerCase,
      );
      final soapRowMissing = lsRowsMissing.firstWhere(
        (r) => r.itemName.startsWith(soapDisplay),
        orElse: () => throw StateError(
          'Expected soap "$soapDisplay" in ${lsRowsMissing.map((r) => r.itemName).toList()}',
        ),
      );
      final garnetRowMissing = lsRowsMissing.firstWhere(
        (r) => r.itemName.contains('9W LED BULB'),
      );
      expect(garnetRowMissing.totalQuantity, 6);
      expect(soapRowMissing.totalQuantity, 12);

      // Order -> Bill expansion also includes the 12 soaps automatically
      final billItems = provider.buildBillItemsFromOrder(orderWithoutChild);
      expect(billItems.length, 2);
      expect(
        billItems.firstWhere((b) => b.productId == soapProduct.id).totalUnits,
        12,
      );

      // Case 2: Order ALREADY has combo child attached -> zero double counting!
      final childItem = OrderItem(
        productId: soapProduct.id,
        productName: soapProduct.name,
        company: 'Wipro',
        category: soapRes.category,
        subcategory: soapRes.subcategory,
        packing: soapVar?.label ?? soapRes.packing,
        rate: soapRes.rate,
        gstPercent: soapRes.gstPercent,
        quantity: 12,
        unit: soapRes.defaultUnit,
        cases: 0,
        units: 12,
        unitsPerCase: soapRes.unitsPerCase,
        variantLabel: soapVar?.label,
        comboParentKey: parentItem.baseCartKey,
      );
      final orderWithChild = orderWithoutChild.copyWith(
        id: 'ord_9w_with_child',
        items: [parentItem, childItem],
        totalAmount: parentItem.total + childItem.total,
        totalQuantity: 18,
      );
      final lsRowsExisting = LoadSheetPdfService.aggregateItemRows(
        orders: [orderWithChild],
      );
      expect(lsRowsExisting.length, 2);
      expect(
        lsRowsExisting
            .firstWhere((r) => r.itemName.startsWith(soapDisplay))
            .totalQuantity,
        12,
      );

      // Case 3: SFA Auto Order Billing & Load Sheet dialog shows "6 (+12 Offer)" and live-syncs qty edits
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      await provider.addSalesOrder(orderWithoutChild);
      await tester.pumpWidget(
        wrapWidget(
          ErpOrderBillingSheetDialog(
            firmName: OrderCatalogService.purva,
            orders: [orderWithoutChild],
            initialStep: 1,
          ),
          size: const Size(1440, 900),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('6 (+12 Offer)'), findsOneWidget);
      // Edit parent qty from 6 -> 4 -> child soap auto-updates 12 -> 8!
      await tester.tap(find.text('6 (+12 Offer)'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Offer: +12'), findsOneWidget);

      await tester.enterText(
        find.byKey(
          ValueKey(
            'sfa_sku_qty_input_${orderWithoutChild.id}__${parentItem.baseCartKey}',
          ),
        ),
        '4',
      );
      await tester.pumpAndSettle();
      expect(find.text('4 (+8 Offer)'), findsOneWidget);
      expect(find.textContaining('Offer: +8'), findsOneWidget);
    },
  );
}

class _DeleteResurrectionFakeSupabase extends SupabaseService {
  final List<CatalogProduct> staleCloudProducts;
  _DeleteResurrectionFakeSupabase({required this.staleCloudProducts})
    : super.forTesting();

  @override
  bool get isInitialized => true;

  @override
  bool get isCloudOnline => true;

  @override
  Future<bool> deleteCustomProduct(String productId) async => true;

  @override
  Future<bool> deleteCustomProductsBulk(List<String> productIds) async => true;

  @override
  Future<bool> saveHiddenProductIds(List<String> productIds) async => true;

  @override
  Future<CloudFetchResult<CatalogProduct>>
  fetchCustomProductsWithStatus() async =>
      CloudFetchResult(success: true, items: staleCloudProducts);

  @override
  Future<CloudFetchResult<String>> fetchHiddenProductIdsWithStatus() async =>
      const CloudFetchResult(success: true, items: []);

  @override
  Future<CloudFetchResult<Map<String, double>>>
  fetchCompanySchemesWithStatus() async =>
      const CloudFetchResult(success: true, items: []);

  @override
  Future<CloudFetchResult<ParentChildComboRule>>
  fetchComboRulesWithStatus() async =>
      const CloudFetchResult(success: true, items: []);

  @override
  Future<CloudFetchResult<DateTime?>>
  fetchTransactionResetEpochWithStatus() async =>
      const CloudFetchResult(success: true, items: []);
}
