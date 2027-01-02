import 'dart:convert';

import 'package:excel/excel.dart' as xl;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:daily_collection_app/models/collection_model.dart';
import 'package:daily_collection_app/models/erp_billing_models.dart';
import 'package:daily_collection_app/models/erp_settings_model.dart';
import 'package:daily_collection_app/models/order_model.dart';
import 'package:daily_collection_app/models/pending_bill_model.dart';
import 'package:daily_collection_app/models/route_model.dart';
import 'package:daily_collection_app/models/shop_model.dart';
import 'package:daily_collection_app/models/user_model.dart';
import 'package:daily_collection_app/providers/auth_provider.dart';
import 'package:daily_collection_app/providers/collection_provider.dart';
import 'package:daily_collection_app/screens/outlet_order_booking_screen.dart';
import 'package:daily_collection_app/services/order_catalog_service.dart';
import 'package:daily_collection_app/services/purchase_bill_ai_service.dart';
import 'package:daily_collection_app/services/storage_service.dart';
import 'package:daily_collection_app/services/supabase_service.dart';
import 'package:daily_collection_app/services/tally_integration_service.dart';
import 'package:daily_collection_app/utils/firm_details.dart';
import 'package:daily_collection_app/widgets/erp_sales_invoice_builder.dart';
import 'package:daily_collection_app/widgets/tally_voucher_widgets.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SupabaseService.forceTestOffline = true;
    OrderCatalogService.setCustomProducts(const []);
    OrderCatalogService.setHiddenProductIds(const []);
    OrderCatalogService.setCompanySchemePercents(const {});
    OrderCatalogService.setComboRules(const []);
  });

  tearDown(() {
    SupabaseService.forceTestOffline = null;
    OrderCatalogService.setCustomProducts(const []);
    OrderCatalogService.setHiddenProductIds(const []);
  });

  test('Purva built-in GSTIN and ErpSettings merge keep Purva GSTIN intact', () {
    expect(FirmDetailsHelper.purva.gstin, '27BDSPJ2229L1Z3');
    expect(FirmDetailsHelper.purva.fssaiNumbers, contains('11518038000103'));

    final cloud = ErpSettings.defaults;
    final wipedLocal = ErpSettings(
      firmProfiles: {
        'purva': cloud.profileFor('purva').copyWith(gstin: ''),
      },
      salesSeries: cloud.salesSeries,
      print: cloud.print,
    );
    final merged = wipedLocal.mergePreservingNonEmpty(cloud);
    expect(merged.profileFor('purva').gstin, '27BDSPJ2229L1Z3');
  });

  test(
    'Jo Soap 1-variant split keeps exact Tally name across catalog, line items, and preserves isolated variant rates + distinct MRP skuKey',
    () {
      const joSingleVar = CatalogProduct(
        id: 'purva_wipro_soaps_jo_perfume_soap',
        name: 'Jo Perfume Soap',
        category: 'Personal Care',
        subcategory: 'Soaps',
        company: 'Wipro',
        firm: 'Purva Enterprises',
        packing: '₹125 • COOL 100GX5',
        mrp: 125.0,
        rate: 108.22,
        purchaseRate: 86.25,
        gstPercent: 5.0,
        hsnCode: '34011190',
        unitsPerCase: 30,
        stock: 100.0,
        orderGroup: 'Jo Soap',
        variants: [
          ProductPackVariant(
            label: '₹125 • COOL 100GX5',
            unitsPerCase: 30,
            rate: 108.22,
            purchaseRate: 86.25,
            mrp: 125.0,
            gstPercent: 5.0,
            hsnCode: '34011190',
            stock: 100.0,
          ),
        ],
      );
      OrderCatalogService.setCustomProducts([joSingleVar]);
      expect(joSingleVar.tallyDisplayName(), 'T SOAP JO COOL 100GX5 Rs.125 CL30');
      expect(
        OrderCatalogService.formatLineItemName(
          productId: joSingleVar.id,
          productName: 'Jo Perfume Soap',
        ),
        'T SOAP JO COOL 100GX5 Rs.125 CL30',
      );

      // Multi-variant with 0 purchaseRate never inherits variant 0's purchaseRate.
      const multi = CatalogProduct(
        id: 'multi_rate_iso',
        name: 'Test Multi Soap',
        category: 'Soaps',
        company: 'Wipro',
        firm: 'Purva Enterprises',
        packing: '₹10 • LIME',
        mrp: 10.0,
        rate: 6.14,
        purchaseRate: 5.82,
        unitsPerCase: 216,
        variants: [
          ProductPackVariant(
            label: '₹10 • LIME',
            unitsPerCase: 216,
            rate: 6.14,
            purchaseRate: 5.82,
            mrp: 10.0,
          ),
          ProductPackVariant(
            label: '₹125 • NEEM',
            unitsPerCase: 30,
            rate: 108.22,
            purchaseRate: 0.0,
            mrp: 125.0,
          ),
        ],
      );
      final resolvedNeem = multi.resolveVariant(multi.variants[1]);
      expect(resolvedNeem.purchaseRate, 0.0);
      expect(resolvedNeem.rate, 108.22);

      // Multi-variant keeps exact skuKey separation across distinct names (`Rs.125` vs `Rs.130`)
      final p125 = joSingleVar.copyWith(
        id: 's1',
        name: 'T SOAP JO ALMOND & CRE 100GX5 Rs.125 CL30',
        variants: const [],
        mrp: 125,
        packing: '₹125 • ALMOND',
      );
      final p130 = p125.copyWith(
        id: 's2',
        name: 'T SOAP JO ALMOND & CRE 100GX5 Rs.130 CL30',
        mrp: 130,
        packing: '₹130 • ALMOND',
      );
      expect(
        OrderCatalogService.skuKey(p125) == OrderCatalogService.skuKey(p130),
        isFalse,
      );
    },
  );

  testWidgets(
    'OutletOrderBookingScreen displays T SOAP JO COOL 100GX5 Rs.125 CL30 instead of Jo Perfume Soap when 1 variant remains',
    (tester) async {
      const joSingleVar = CatalogProduct(
        id: 'purva_wipro_soaps_jo_perfume_soap',
        name: 'Jo Perfume Soap',
        category: 'Personal Care',
        subcategory: 'Soaps',
        company: 'Wipro',
        firm: 'Purva Enterprises',
        packing: '₹125 • COOL 100GX5',
        mrp: 125.0,
        rate: 108.22,
        purchaseRate: 86.25,
        gstPercent: 5.0,
        hsnCode: '34011190',
        unitsPerCase: 30,
        stock: 100.0,
        orderGroup: 'Jo Soap',
        variants: [
          ProductPackVariant(
            label: '₹125 • COOL 100GX5',
            unitsPerCase: 30,
            rate: 108.22,
            purchaseRate: 86.25,
            mrp: 125.0,
            gstPercent: 5.0,
            hsnCode: '34011190',
            stock: 100.0,
          ),
        ],
      );
      const sibling = CatalogProduct(
        id: 'cust-1798903503080',
        name: 'T SOAP JO ALMOND & CRE 100GX5 Rs.125 CL30',
        category: 'Personal Care',
        subcategory: 'Soaps',
        company: 'Wipro',
        firm: 'Purva Enterprises',
        packing: '₹125 • ALMOND & CRE 100GX5',
        mrp: 125.0,
        rate: 108.22,
        purchaseRate: 84.67,
        gstPercent: 5.0,
        hsnCode: '34011190',
        unitsPerCase: 30,
        stock: 100.0,
        orderGroup: 'Jo Soap',
      );
      final route = RouteModel(id: 'r1', name: 'Route 1');
      final shop = ShopModel(
        id: 's1',
        name: 'Test Outlet',
        address: 'Main',
        mobileNumber: '9822000000',
        routeId: route.id,
        routeName: route.name,
      );
      final office = UserModel.getInitialUsers().firstWhere((u) => u.isOffice);
      SharedPreferences.setMockInitialValues({
        'app_sample_data_initialized_v1': true,
        'forced_clean_transactions_v5': true,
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
          jsonEncode(joSingleVar.toJson()),
          jsonEncode(sibling.toJson()),
        ],
      });
      final provider = CollectionProvider(
        storage: StorageService(),
        supabase: SupabaseService.forTesting(),
      );
      final auth = AuthProvider();
      await auth.initialize();
      await provider.initialize();
      provider.setCurrentUser(office);
      addTearDown(provider.dispose);
      addTearDown(auth.dispose);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: auth),
            ChangeNotifierProvider.value(value: provider),
          ],
          child: MaterialApp(
            home: MediaQuery(
              data: const MediaQueryData(size: Size(1280, 900)),
              child: OutletOrderBookingScreen(
                shop: shop,
                selectedDate: DateTime(2027, 1, 2),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Filter to Jo Soap group cleanly and open its modal
      await tester.tap(find.byTooltip('Search SKU'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('order_catalog_search_input')),
        'Jo Soap',
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Jo Soap').first);
      await tester.pumpAndSettle();

      expect(
        find.textContaining('T SOAP JO COOL 100GX5 Rs.125 CL30'),
        findsWidgets,
      );
      expect(find.text('Jo Perfume Soap'), findsNothing);
    },
  );

  test(
    'Driver Multi-Mode Split Payment settles multiple dispatched + route bills atomically',
    () async {
      final route = RouteModel(id: 'r_drv', name: 'Chakan');
      final driver = UserModel(
        id: 'u_drv',
        name: 'Umesh Driver',
        phone: '9000000099',
        password: 'pass',
        role: UserRole.driver,
        assignedRouteIds: [route.id],
      );
      final shop = ShopModel(
        id: 's_drv',
        name: 'Om Mart',
        address: 'Main',
        mobileNumber: '9822000011',
        routeId: route.id,
        routeName: route.name,
      );
      final b1 = PendingBillModel(
        id: 'pb_drv_1',
        businessName: OrderCatalogService.purva,
        routeId: 'r_other',
        routeName: 'Outside Route',
        shopId: shop.id,
        shopName: shop.name,
        invoiceDate: DateTime(2027, 1, 2),
        deliveryDate: DateTime(2027, 1, 2),
        billNumber: 'P101',
        totalAmount: 500,
      );
      final b2 = PendingBillModel(
        id: 'pb_drv_2',
        businessName: OrderCatalogService.manas,
        routeId: route.id,
        routeName: route.name,
        shopId: shop.id,
        shopName: shop.name,
        invoiceDate: DateTime(2027, 1, 2),
        deliveryDate: DateTime(2027, 1, 2),
        billNumber: 'M202',
        totalAmount: 300,
      );
      final office = UserModel.getInitialUsers().firstWhere((u) => u.isOffice);
      SharedPreferences.setMockInitialValues({
        'app_sample_data_initialized_v1': true,
        'forced_clean_transactions_v5': true,
        'app_routes_v1': [jsonEncode(route.toJson())],
        'app_shops_v1': [jsonEncode(shop.toJson())],
        'app_pending_bills_v1': [jsonEncode(b1.toJson()), jsonEncode(b2.toJson())],
        'app_users_cache_v1': jsonEncode([office.toJson(), driver.toJson()]),
        'current_logged_in_user_id_v1': office.id,
      });
      final provider = CollectionProvider(
        storage: StorageService(),
        supabase: SupabaseService.forTesting(),
      );
      await provider.initialize();
      provider.setCurrentUser(office);
      addTearDown(provider.dispose);

      // Dispatch b1 (outside static route) to driver; b2 is in driver route
      await provider.dispatchBillsToDriver(
        bills: [b1],
        driver: driver,
        vehicleNo: 'MH14KA2059',
        dispatchDate: DateTime(2027, 1, 2),
      );
      provider.setCurrentUser(driver);

      final collectible = provider.collectibleOpenBillsForUser();
      expect(collectible.map((b) => b.id).toSet(), containsAll(['pb_drv_1', 'pb_drv_2']));

      final receipts = await provider.recordMultiModePaymentForBills(
        allocations: {'pb_drv_1': 500, 'pb_drv_2': 300},
        legs: [
          (
            mode: PaymentMode.cash,
            amount: 350,
            bankName: null,
            referenceNumber: null,
            chequeNumber: null,
            chequeDate: null,
            chequePhotoBase64: null,
            cashDenominations: null,
            cashReturnedDenominations: null,
          ),
          (
            mode: PaymentMode.upi,
            amount: 450,
            bankName: 'Union Bank',
            referenceNumber: 'UTR888',
            chequeNumber: null,
            chequeDate: null,
            chequePhotoBase64: null,
            cashDenominations: null,
            cashReturnedDenominations: null,
          ),
        ],
        collectionDate: DateTime(2027, 1, 2),
        baseReceiptId: 'rec_split_test',
        receivingFirm: OrderCatalogService.purva,
      );
      expect(receipts.length, 2);
      expect(provider.getPendingBillById('pb_drv_1')!.isPaid, isTrue);
      expect(provider.getPendingBillById('pb_drv_2')!.isPaid, isTrue);
    },
  );

  testWidgets(
    'ErpSalesInvoiceBuilder strictly blocks billing for previous dates',
    (tester) async {
      final prod = CatalogProduct(
        id: 'date_lock_prod',
        name: 'LOCK CHECK SOAP 100G',
        company: 'Wipro',
        firm: OrderCatalogService.purva,
        category: 'Soaps',
        rate: 50.0,
        mrp: 60.0,
        unitsPerCase: 12,
        stock: 50.0,
        gstPercent: 5.0,
      );
      final route = RouteModel(id: 'r_dl', name: 'DL Route');
      final shop = ShopModel(
        id: 's_dl',
        name: 'DL Shop',
        address: 'Main',
        mobileNumber: '9822000022',
        routeId: route.id,
        routeName: route.name,
      );
      final office = UserModel.getInitialUsers().firstWhere((u) => u.isOffice);
      SharedPreferences.setMockInitialValues({
        'app_sample_data_initialized_v1': true,
        'forced_clean_transactions_v5': true,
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
      final provider = CollectionProvider(
        storage: StorageService(),
        supabase: SupabaseService.forTesting(),
      );
      await provider.initialize();
      final auth = AuthProvider();
      await auth.initialize();
      addTearDown(provider.dispose);
      addTearDown(auth.dispose);

      SalesBillModel? saved;
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<AuthProvider>.value(value: auth),
            ChangeNotifierProvider<CollectionProvider>.value(value: provider),
          ],
          child: MaterialApp(
            home: MediaQuery(
              data: const MediaQueryData(size: Size(1440, 900)),
              child: Scaffold(
                body: ErpSalesInvoiceBuilder(onBillSaved: (b) => saved = b),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Today is strictly blocked from going backwards to yesterday
      final today = DateTime.now();
      final yesterday = DateTime(
        today.year,
        today.month,
        today.day,
      ).subtract(const Duration(days: 1));
      final dateField = find.byKey(const ValueKey('sales_invoice_date_field'));
      await tester.tap(dateField);
      await tester.pumpAndSettle();
      await tester.enterText(
        dateField,
        TallyDateParser.formatDisplay(yesterday),
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();

      expect(
        find.text(
          'Min ${TallyDateParser.formatDisplay(DateTime(today.year, today.month, today.day))}',
        ),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('save_sales_bill_button')));
      await tester.pumpAndSettle();
      expect(saved, isNull);
    },
  );

  test(
    'Purchase AI case-rate guard & Tally export (receipt filters, 4-decimal rates, no FREE suffix, no cancelled)',
    () {
      // 1. AI rate guard divides obvious case-rate parsed on single-unit rows
      const item = CatalogProduct(
        id: 'go_slice_test',
        name: 'GO CHEESE SLICE',
        company: 'Gowardhan',
        firm: 'Manas Sales',
        category: 'Dairy',
        mrp: 140.0,
        rate: 120.0,
        purchaseRate: 110.0,
        unitsPerCase: 64,
        stock: 10,
      );
      OrderCatalogService.setCustomProducts([item]);
      final row = PurchaseBillAiService.buildNormalizedItem(
        index: 0,
        rawName: 'GO CHEESE SLICE',
        cases: 0,
        looseUnits: 1,
        rawRate: 6978.98,
        mrp: 140.0,
        discountPercent: 0,
        gstPercent: 12,
        rateIncludesGst: true,
        rateIncludesDiscount: false,
        rateBasis: 'per_unit',
        freeUnits: 0,
        billedUnitType: 'PCS',
        discountAmount: 0,
        taxableAmount: 0,
        lineTotal: 109.05,
        preferredFirm: 'Manas Sales',
        unitsPerCaseOverride: 64,
      );
      expect(row.purchaseRate, lessThan(140.0));

      // 2. Tally XML receipt export filters by firm and dates
      final rIn = CollectionModel(
        id: 'r_in',
        businessName: OrderCatalogService.purva,
        shopId: 's1',
        shopName: 'Shop A',
        routeId: 'r1',
        routeName: 'Route 1',
        billNumber: 'P1',
        billAmount: 100,
        collectedAmount: 100,
        balanceRemaining: 0,
        paymentMode: PaymentMode.cash,
        collectedAt: DateTime(2027, 1, 2),
        salesmanName: 'Staff',
      );
      final rOutDate = rIn.copyWith(
        id: 'r_out_date',
        collectedAt: DateTime(2026, 12, 20),
      );
      final rOtherFirm = rIn.copyWith(
        id: 'r_other_firm',
        businessName: OrderCatalogService.manas,
      );
      final xmlOut = TallyIntegrationService.generateReceiptsXml(
        collections: [rIn, rOutDate, rOtherFirm],
        companyName: OrderCatalogService.purva,
        fromDate: DateTime(2027, 1, 1),
        toDate: DateTime(2027, 1, 2),
      );
      expect(xmlOut, contains('r_in'));
      expect(xmlOut, isNot(contains('r_out_date')));
      expect(xmlOut, isNot(contains('r_other_firm')));

      // 3. Tally Excel omits Cancelled sales bills, preserves 4-decimal rate, and strips (FREE)
      final activeBill = SalesBillModel(
        id: 'sb_ok',
        billNumber: 'P10',
        firm: OrderCatalogService.purva,
        shopId: 's1',
        shopName: 'Shop A',
        routeId: 'r1',
        routeName: 'Route 1',
        billDate: DateTime(2027, 1, 2),
        pendingBillId: 'pb10',
        items: [
          ErpBillLineItem(
            productId: 'go_slice_test',
            productName: 'GO CHEESE SLICE',
            units: 1,
            rate: 12.3456,
            isSchemeFree: true,
            schemeOffer: 'FREE',
          ),
        ],
        subtotal: 0,
        totalGst: 0,
        grandTotal: 0,
      );
      final cancelledBill = activeBill.copyWith(
        id: 'sb_can',
        billNumber: 'P11',
        status: 'Cancelled',
      );
      final excelBytes =
          TallyIntegrationService.buildAccountingVoucherExcelBytes(
            salesBills: [activeBill, cancelledBill],
          );
      final decoded = xl.Excel.decodeBytes(excelBytes);
      final sheet = decoded.tables['Accounting Voucher']!;
      final flat = sheet.rows
          .expand((r) => r.map((c) => c?.value?.toString() ?? ''))
          .join(' | ');
      expect(flat, contains('P10'));
      expect(flat, isNot(contains('P11')));
      expect(flat, isNot(contains('(FREE)')));
      expect(flat, contains('12.3456'));
    },
  );
}
