import 'dart:convert';

import 'package:excel/excel.dart' as xl;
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
import 'package:daily_collection_app/services/order_catalog_service.dart';
import 'package:daily_collection_app/services/scheme_calculation_service.dart';
import 'package:daily_collection_app/services/storage_service.dart';
import 'package:daily_collection_app/services/supabase_service.dart';
import 'package:daily_collection_app/widgets/erp_accounting_panel.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'SchemeCalculationService computes Billing & Salesman schemes, brand-wise (Dettol, Durex), product-wise, and valid Excel/PDF bytes',
    () async {
      final pDettolSoap = CatalogProduct(
        id: 'sc_dettol_soap',
        name: 'DETTOL SOAP ORIGINAL 100GM Rs.40 CL180',
        company: 'Reckitt',
        firm: OrderCatalogService.purva,
        category: 'Soaps',
        subcategory: 'Soaps',
        packing: '100GM',
        rate: 100.0,
        mrp: 120.0,
        unitsPerCase: 180,
        stock: 200.0,
        gstPercent: 5.0,
      );
      final pDurex = CatalogProduct(
        id: 'sc_durex_et',
        name: 'DUREX EXTRA TIME 3S Rs.99 CL72',
        company: 'Reckitt',
        firm: OrderCatalogService.purva,
        category: 'Wellness',
        subcategory: 'Condoms',
        packing: '3S',
        rate: 80.0,
        mrp: 99.0,
        unitsPerCase: 72,
        stock: 100.0,
        gstPercent: 12.0,
      );
      final pSantoor = CatalogProduct(
        id: 'sc_santoor',
        name: 'SANTOOR SOAP SANDAL 100G Rs.36 CL144',
        company: 'Wipro',
        firm: OrderCatalogService.purva,
        category: 'Soaps',
        subcategory: 'Soaps',
        packing: '100G',
        rate: 50.0,
        mrp: 60.0,
        unitsPerCase: 144,
        stock: 100.0,
        gstPercent: 5.0,
      );

      OrderCatalogService.setCustomProducts([pDettolSoap, pDurex, pSantoor]);
      addTearDown(() => OrderCatalogService.setCustomProducts(const []));

      final billDateIn = DateTime(2026, 12, 20);
      final billDateOut = DateTime(2026, 11, 10);

      // 1. Billing invoice with 10% discount on Dettol (5*100*10% = 50) + 1 free Dettol unit (100) + Wipro 20% discount (2*50*20% = 20)
      final bill1 = SalesBillModel(
        id: 'sb_sc_1',
        billNumber: 'P2627001',
        firm: OrderCatalogService.purva,
        orderId: 'ord_billed_already',
        orderNumber: 'ORD-100',
        routeId: 'r1',
        routeName: 'Route 1',
        shopId: 'sh_1',
        shopName: 'Shree Mart',
        salesmanName: 'Ramesh',
        billDate: billDateIn,
        subtotal: 530.0,
        totalGst: 26.5,
        grandTotal: 557.0,
        pendingBillId: 'pb_sc_1',
        items: [
          ErpBillLineItem(
            productId: pDettolSoap.id,
            productName: pDettolSoap.name,
            company: 'Reckitt',
            category: 'Soaps',
            unitsPerCase: 180,
            units: 5,
            rate: 100.0,
            discountPercent: 10.0,
            gstPercent: 5.0,
          ),
          ErpBillLineItem(
            productId: pDettolSoap.id,
            productName: pDettolSoap.name,
            company: 'Reckitt',
            category: 'Soaps',
            unitsPerCase: 180,
            units: 1,
            rate: 0.0,
            schemeOffer: 'COMBO FREE',
            isSchemeFree: true,
          ),
          ErpBillLineItem(
            productId: pSantoor.id,
            productName: pSantoor.name,
            company: 'Wipro',
            category: 'Soaps',
            unitsPerCase: 144,
            units: 2,
            rate: 50.0,
            discountPercent: 20.0,
            gstPercent: 5.0,
          ),
        ],
      );

      // Older bill outside Dec time range
      final oldBill = SalesBillModel(
        id: 'sb_sc_old',
        billNumber: 'P2627000',
        firm: OrderCatalogService.purva,
        routeId: 'r1',
        routeName: 'Route 1',
        shopId: 'sh_1',
        shopName: 'Shree Mart',
        salesmanName: 'Ramesh',
        billDate: billDateOut,
        subtotal: 90.0,
        totalGst: 4.5,
        grandTotal: 95.0,
        pendingBillId: 'pb_sc_old',
        items: [
          ErpBillLineItem(
            productId: pDettolSoap.id,
            productName: pDettolSoap.name,
            company: 'Reckitt',
            unitsPerCase: 180,
            units: 1,
            rate: 100.0,
            discountPercent: 50.0,
          ),
        ],
      );

      // 2. Billed order (must NOT double count under allCombined) + Unbilled Booked order with Durex 25% discount (2*80*25% = 40) + 1 free Durex (80)
      final alreadyBilledOrd = SalesOrderModel(
        id: 'ord_billed_already',
        orderNumber: 'ORD-100',
        firm: OrderCatalogService.purva,
        routeId: 'r1',
        routeName: 'Route 1',
        shopId: 'sh_1',
        shopName: 'Shree Mart',
        shopMobile: '9999999999',
        salesmanName: 'Ramesh',
        orderDate: billDateIn,
        status: 'Billed',
        totalAmount: 500,
        totalQuantity: 5,
        items: [
          OrderItem(
            productId: pDettolSoap.id,
            productName: pDettolSoap.name,
            company: 'Reckitt',
            category: 'Soaps',
            packing: '100GM',
            rate: 100.0,
            discountPercent: 10.0,
            quantity: 5,
            units: 5,
            unitsPerCase: 180,
          ),
        ],
      );

      final openOrder = SalesOrderModel(
        id: 'ord_open_2',
        orderNumber: 'ORD-101',
        firm: OrderCatalogService.purva,
        routeId: 'r1',
        routeName: 'Route 1',
        shopId: 'sh_2',
        shopName: 'Om Medical',
        shopMobile: '9888888888',
        salesmanName: 'Suresh',
        orderDate: DateTime(2026, 12, 22),
        status: 'Booked',
        totalAmount: 120.0,
        totalQuantity: 3,
        items: [
          OrderItem(
            productId: pDurex.id,
            productName: pDurex.name,
            company: 'Reckitt',
            category: 'Wellness',
            packing: '3S',
            rate: 80.0,
            discountPercent: 25.0,
            quantity: 2,
            units: 2,
            unitsPerCase: 72,
          ),
          OrderItem(
            productId: pDurex.id,
            productName: pDurex.name,
            company: 'Reckitt',
            category: 'Wellness',
            packing: '3S',
            rate: 0.0,
            quantity: 1,
            units: 1,
            unitsPerCase: 72,
            isFreeGift: true,
          ),
        ],
      );

      // Filter by Reckitt + Dec date range -> Dettol (150) + Durex (120) = 270; Wipro excluded, Nov excluded!
      final reckittDec = SchemeCalculationService.calculate(
        salesBills: [bill1, oldBill],
        salesOrders: [alreadyBilledOrd, openOrder],
        firmFilter: OrderCatalogService.purva,
        supplierCompanyFilter: 'Reckitt',
        fromDate: DateTime(2026, 12, 1),
        toDate: DateTime(2026, 12, 31),
        sourceFilter: SchemeSourceFilter.allCombined,
      );

      expect(reckittDec.totalVouchers, 2);
      expect(reckittDec.totalStores, 2);
      expect(reckittDec.totalDiscountScheme, closeTo(90.0, 0.01)); // 50 + 40
      expect(reckittDec.totalFreeGiftValue, closeTo(180.0, 0.01)); // 100 + 80
      expect(reckittDec.totalSchemeValue, closeTo(270.0, 0.01));
      expect(reckittDec.totalBillingScheme, closeTo(150.0, 0.01));
      expect(reckittDec.totalSalesmanScheme, closeTo(120.0, 0.01));

      expect(reckittDec.brands.map((b) => b.brand).toList(), [
        'Dettol',
        'Durex',
      ]);
      expect(reckittDec.brands[0].totalSchemeValue, closeTo(150.0, 0.01));
      expect(reckittDec.brands[1].totalSchemeValue, closeTo(120.0, 0.01));
      expect(reckittDec.products.length, 2);

      // Verify Excel & PDF generation
      final xlsx = SchemeCalculationService.buildExcelBytes(reckittDec);
      expect(xlsx.length, greaterThan(500));
      final decoded = xl.Excel.decodeBytes(xlsx);
      expect(decoded.tables.keys, contains('Brand-wise Summary'));
      expect(decoded.tables.keys, contains('Product-wise'));
      expect(decoded.tables.keys, contains('Store & Bill Detail'));
      final sheetText = decoded.tables['Brand-wise Summary']!.rows
          .expand((r) => r)
          .map((c) => c?.value?.toString() ?? '')
          .join(' ');
      expect(sheetText, contains('Dettol'));
      expect(sheetText, contains('Durex'));

      final pdf = await SchemeCalculationService.buildPdfBytes(reckittDec);
      expect(pdf.length, greaterThan(500));
      expect(utf8.decode(pdf.take(5).toList()), '%PDF-');
    },
  );

  testWidgets(
    'ErpAccountingPanel > Scheme calculation renders company/range filters, brand/product In Detail drilldown, and Excel/PDF actions',
    (tester) async {
      final pDettol = CatalogProduct(
        id: 'ui_dettol_1',
        name: 'DETTOL ANTISEPTIC LIQUID 125ML Rs.91 CL96',
        company: 'Reckitt',
        firm: OrderCatalogService.purva,
        category: 'Antiseptic',
        unitsPerCase: 96,
        rate: 80.0,
        stock: 50.0,
        gstPercent: 5.0,
      );
      final pDurex = CatalogProduct(
        id: 'ui_durex_1',
        name: 'DUREX AIR 3S Rs.95 CL72',
        company: 'Reckitt',
        firm: OrderCatalogService.purva,
        category: 'Wellness',
        unitsPerCase: 72,
        rate: 70.0,
        stock: 50.0,
        gstPercent: 12.0,
      );
      final route = RouteModel(id: 'r_sc_ui', name: 'Scheme Route');
      final shop = ShopModel(
        id: 's_sc_ui',
        name: 'Apollo Chemists',
        address: 'Main St',
        mobileNumber: '9822111222',
        routeId: route.id,
        routeName: route.name,
      );
      final office = UserModel.getInitialUsers().firstWhere((u) => u.isOffice);
      final sb = SalesBillModel(
        id: 'sb_ui_1',
        billNumber: 'P2627055',
        firm: OrderCatalogService.purva,
        routeId: route.id,
        routeName: route.name,
        shopId: shop.id,
        shopName: shop.name,
        salesmanName: 'Vikram',
        billDate: DateTime(2026, 12, 30),
        subtotal: 720.0,
        totalGst: 36.0,
        grandTotal: 756.0,
        pendingBillId: 'pb_ui_1',
        items: [
          ErpBillLineItem(
            productId: pDettol.id,
            productName: pDettol.name,
            company: 'Reckitt',
            category: 'Antiseptic',
            unitsPerCase: 96,
            units: 10,
            rate: 80.0,
            discountPercent: 10.0,
            gstPercent: 5.0,
          ),
        ],
      );
      final ord = SalesOrderModel(
        id: 'ord_ui_1',
        orderNumber: 'ORD-UI-9',
        firm: OrderCatalogService.purva,
        routeId: route.id,
        routeName: route.name,
        shopId: shop.id,
        shopName: shop.name,
        shopMobile: shop.mobileNumber,
        salesmanName: 'Vikram',
        orderDate: DateTime(2026, 12, 31),
        status: 'Booked',
        totalAmount: 126.0,
        totalQuantity: 2,
        items: [
          OrderItem(
            productId: pDurex.id,
            productName: pDurex.name,
            company: 'Reckitt',
            category: 'Wellness',
            packing: '3S',
            rate: 70.0,
            discountPercent: 10.0,
            quantity: 2,
            units: 2,
            unitsPerCase: 72,
          ),
        ],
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
          jsonEncode(pDettol.toJson()),
          jsonEncode(pDurex.toJson()),
        ],
        'app_sales_bills_v1': [jsonEncode(sb.toJson())],
        'app_sales_orders_v1': [jsonEncode(ord.toJson())],
      });
      OrderCatalogService.setCustomProducts(const []);

      final provider = CollectionProvider(
        storage: StorageService(),
        supabase: SupabaseService.forTesting(),
      );
      await provider.initialize();
      final authProvider = AuthProvider();
      await authProvider.initialize();

      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<AuthProvider>.value(value: authProvider),
            ChangeNotifierProvider<CollectionProvider>.value(value: provider),
          ],
          child: const MaterialApp(
            home: Scaffold(body: ErpAccountingPanel()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Open Scheme Calculation via quick header button
      await tester.tap(
        find.byKey(const ValueKey('accounting_quick_scheme_calc_btn')),
      );
      await tester.pumpAndSettle();

      // Both Billing (P2627055) & Salesman Order (ORD-UI-9) scheme rows appear
      expect(find.text('P2627055'), findsOneWidget);
      expect(find.text('ORD-UI-9'), findsOneWidget);
      expect(find.text('Apollo Chemists'), findsWidgets);

      // Select Product Company: Reckitt
      await tester.tap(
        find.byKey(const ValueKey('scheme_calc_company_dropdown')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Reckitt').last);
      await tester.pumpAndSettle();

      // Open Brand-wise tab -> shows Dettol & Durex
      await tester.tap(
        find.byKey(const ValueKey('scheme_view_brands_chip')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Dettol'), findsWidgets);
      expect(find.text('Durex'), findsWidgets);

      // Click Top "In Detail" -> opens Brand & Product Breakdown dialog -> tap Dettol filter -> shows DETTOL ANTISEPTIC
      await tester.tap(
        find.byKey(const ValueKey('scheme_calc_open_in_detail_btn')),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('scheme_detail_tab_brand')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('scheme_detail_excel_btn')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('scheme_detail_pdf_btn')),
        findsOneWidget,
      );

      await tester.tap(
        find.byKey(const ValueKey('scheme_detail_brand_chip_Dettol')),
      );
      await tester.pumpAndSettle();
      expect(
        find.textContaining('DETTOL ANTISEPTIC LIQUID'),
        findsOneWidget,
      );

      // Verify Excel & PDF buttons execute cleanly inside headless test
      await tester.tap(find.byKey(const ValueKey('scheme_detail_excel_btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('scheme_detail_pdf_btn')));
      await tester.pumpAndSettle();

      // Dismiss dialog and verify Accounting & Reports tab inside OfficeBillingHubScreen selects 'Scheme calculation' via Report dropdown
      Navigator.of(
        tester.element(find.byKey(const ValueKey('scheme_detail_tab_brand'))),
      ).pop();
      await tester.pumpAndSettle();

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<AuthProvider>.value(value: authProvider),
            ChangeNotifierProvider<CollectionProvider>.value(value: provider),
          ],
          child: const MaterialApp(home: OfficeBillingHubScreen()),
        ),
      );
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('Accounting & Reports').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Accounting & Reports').first);
      await tester.pumpAndSettle();

      final reportDropdown = find.byKey(const ValueKey('accounting_report'));
      expect(reportDropdown, findsOneWidget);
      tester
          .widget<DropdownButtonFormField<String>>(reportDropdown)
          .onChanged!('Scheme calculation');
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('scheme_calc_excel_btn')), findsOneWidget);
      expect(find.byKey(const ValueKey('scheme_calc_pdf_btn')), findsOneWidget);
      expect(find.text('P2627055'), findsOneWidget);
      expect(find.text('ORD-UI-9'), findsOneWidget);
    },
  );
}
