import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:daily_collection_app/models/erp_billing_models.dart';
import 'package:daily_collection_app/models/order_model.dart';
import 'package:daily_collection_app/models/pending_bill_model.dart';
import 'package:daily_collection_app/models/route_model.dart';
import 'package:daily_collection_app/models/shop_model.dart';
import 'package:daily_collection_app/models/user_model.dart';
import 'package:daily_collection_app/providers/auth_provider.dart';
import 'package:daily_collection_app/providers/collection_provider.dart';
import 'package:daily_collection_app/screens/driver_dashboard_screen.dart';
import 'package:daily_collection_app/screens/main_navigation_shell.dart';
import 'package:daily_collection_app/screens/office_billing_hub_screen.dart';
import 'package:daily_collection_app/services/auth_service.dart';
import 'package:daily_collection_app/services/order_catalog_service.dart';
import 'package:daily_collection_app/services/sales_invoice_pdf_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    OrderCatalogService.setCustomProducts(const []);
  });

  group('Office Laptop ERP: Purchase, Stock Allocation & Billing Conversion', () {
    test('Purchase Bill adds stock + updates rates across Dabur pack variants, and edits adjust net delta', () async {
      SharedPreferences.setMockInitialValues({'app_sample_data_initialized_v1': true});
      final provider = CollectionProvider();
      await provider.initialize();
      addTearDown(provider.dispose);

      // Verify initial Dabur Amla 30 ml stock starts at 0
      expect(
        OrderCatalogService.getLiveStock('dabur_dabur_amla_hair_oil', variantLabel: '30 ml'),
        equals(0.0),
      );

      final purchase = PurchaseBillModel(
        id: 'pur_test_1',
        billNumber: 'INV-PUR-001',
        firm: OrderCatalogService.manas,
        supplierName: 'Dabur India Ltd',
        purchaseDate: DateTime(2026, 11, 13),
        items: const [
          ErpBillLineItem(
            productId: 'dabur_dabur_amla_hair_oil',
            productName: 'Dabur Amla Hair Oil',
            variantLabel: '30 ml',
            company: 'Dabar',
            category: 'Personal Care',
            subcategory: 'Hair Care',
            packing: '30 ml',
            unit: 'Pcs',
            unitsPerCase: 432,
            cases: 1,
            units: 18, // 432 + 18 = 450 units
            mrp: 35.0,
            rate: 22.0,
            gstPercent: 18.0,
          ),
        ],
        subtotal: 450 * 22.0,
        totalGst: 450 * 22.0 * 0.18,
        grandTotal: 450 * 22.0 * 1.18,
      );

      await provider.savePurchaseBill(
        purchase,
        saleRateOverridesByItemKey: {'dabur_dabur_amla_hair_oil__30 ml': 28.0},
      );

      expect(provider.purchaseBills.length, 1);
      expect(
        OrderCatalogService.getLiveStock('dabur_dabur_amla_hair_oil', variantLabel: '30 ml'),
        equals(450.0),
      );
      final pricing = OrderCatalogService.getLivePricing(
        'dabur_dabur_amla_hair_oil',
        variantLabel: '30 ml',
      );
      expect(pricing.purchaseRate, equals(22.0));
      expect(pricing.rate, equals(28.0));
      expect(pricing.mrp, equals(35.0));
      expect(pricing.gstPercent, equals(18.0));

      // Edit same Purchase Bill from 450 -> 500 units: delta must be +50 (total 500, NOT 950)
      await provider.savePurchaseBill(
        purchase.copyWith(
          items: const [
            ErpBillLineItem(
              productId: 'dabur_dabur_amla_hair_oil',
              productName: 'Dabur Amla Hair Oil',
              variantLabel: '30 ml',
              company: 'Dabar',
              category: 'Personal Care',
              subcategory: 'Hair Care',
              packing: '30 ml',
              unit: 'Pcs',
              unitsPerCase: 432,
              cases: 1,
              units: 68, // 500 units
              mrp: 35.0,
              rate: 22.0,
              gstPercent: 18.0,
            ),
          ],
        ),
      );
      expect(
        OrderCatalogService.getLiveStock('dabur_dabur_amla_hair_oil', variantLabel: '30 ml'),
        equals(500.0),
      );

      // Delete & reverse stock -> returns cleanly to 0
      await provider.deletePurchaseBill('pur_test_1', reverseStock: true);
      expect(provider.purchaseBills, isEmpty);
      expect(
        OrderCatalogService.getLiveStock('dabur_dabur_amla_hair_oil', variantLabel: '30 ml'),
        equals(0.0),
      );
    });

    test('Remove Zeros + 1000 vs 1200 Shortage Allocation + Batch Bill Conversion + GST PDF generation', () async {
      SharedPreferences.setMockInitialValues({'app_sample_data_initialized_v1': true});
      final provider = CollectionProvider();
      await provider.initialize();
      addTearDown(provider.dispose);

      // Stock: 180 ml has 1000 units @ Rs.50 GST 12%; 30 ml has 0 stock
      await provider.adjustProductVariantStock(
        productId: 'dabur_dabur_amla_hair_oil',
        variantLabel: '180 ml',
        newStockUnits: 1000,
        saleRate: 50.0,
        mrp: 65.0,
        gstPercent: 12.0,
      );

      final ordA = SalesOrderModel(
        id: 'ord_A',
        orderNumber: 'ORD-A',
        firm: OrderCatalogService.manas,
        routeId: 'r1',
        routeName: 'Chakan',
        shopId: 'sA',
        shopName: 'Shop Alpha',
        shopMobile: '9999900001',
        salesmanName: 'Akash',
        orderDate: DateTime(2026, 11, 13),
        items: [
          OrderItem(
            productId: 'dabur_dabur_amla_hair_oil',
            productName: 'Dabur Amla Hair Oil (180 ml)',
            company: 'Dabar',
            category: 'Personal Care',
            subcategory: 'Hair Care',
            packing: '180 ml',
            rate: 50,
            quantity: 500,
            cases: 13,
            units: 32,
            unitsPerCase: 36,
            variantLabel: '180 ml',
          ),
          OrderItem(
            productId: 'dabur_dabur_amla_hair_oil',
            productName: 'Dabur Amla Hair Oil (30 ml)',
            company: 'Dabar',
            category: 'Personal Care',
            subcategory: 'Hair Care',
            packing: '30 ml',
            rate: 28,
            quantity: 10,
            cases: 0,
            units: 10,
            unitsPerCase: 432,
            variantLabel: '30 ml', // 0 stock!
          ),
        ],
        totalAmount: 25280,
        totalQuantity: 510,
      );
      final ordB = SalesOrderModel(
        id: 'ord_B',
        orderNumber: 'ORD-B',
        firm: OrderCatalogService.manas,
        routeId: 'r1',
        routeName: 'Chakan',
        shopId: 'sB',
        shopName: 'Shop Beta',
        shopMobile: '9999900002',
        salesmanName: 'Akash',
        orderDate: DateTime(2026, 11, 13),
        items: [
          OrderItem(
            productId: 'dabur_dabur_amla_hair_oil',
            productName: 'Dabur Amla Hair Oil (180 ml)',
            company: 'Dabar',
            category: 'Personal Care',
            subcategory: 'Hair Care',
            packing: '180 ml',
            rate: 50,
            quantity: 400,
            cases: 11,
            units: 4,
            unitsPerCase: 36,
            variantLabel: '180 ml',
          ),
        ],
        totalAmount: 20000,
        totalQuantity: 400,
      );
      final ordC = SalesOrderModel(
        id: 'ord_C',
        orderNumber: 'ORD-C',
        firm: OrderCatalogService.manas,
        routeId: 'r1',
        routeName: 'Chakan',
        shopId: 'sC',
        shopName: 'Shop Gamma',
        shopMobile: '9999900003',
        salesmanName: 'Akash',
        orderDate: DateTime(2026, 11, 13),
        items: [
          OrderItem(
            productId: 'dabur_dabur_amla_hair_oil',
            productName: 'Dabur Amla Hair Oil (180 ml)',
            company: 'Dabar',
            category: 'Personal Care',
            subcategory: 'Hair Care',
            packing: '180 ml',
            rate: 50,
            quantity: 300,
            cases: 8,
            units: 12,
            unitsPerCase: 36,
            variantLabel: '180 ml',
          ),
        ],
        totalAmount: 15000,
        totalQuantity: 300,
      );

      await provider.addSalesOrder(ordA);
      await provider.addSalesOrder(ordB);
      await provider.addSalesOrder(ordC);

      // 1. Remove Zeros strips the out-of-stock 30 ml item from ordA
      final removedCount = await provider.removeZeroStockItemsFromOrders(['ord_A', 'ord_B', 'ord_C']);
      expect(removedCount, equals(1));
      final updatedOrdA = provider.salesOrders.firstWhere((o) => o.id == 'ord_A');
      expect(updatedOrdA.items.length, equals(1));
      expect(updatedOrdA.items.first.variantLabel, equals('180 ml'));

      // 2. Allocate 1000 stock across 1200 demand -> 400 / 350 / 250
      final createdBills = await provider.convertOrdersBatchToBills(
        orders: [
          provider.salesOrders.firstWhere((o) => o.id == 'ord_A'),
          ordB,
          ordC,
        ],
        allocatedUnitsByOrderAndItemKey: {
          'ord_A': {'dabur_dabur_amla_hair_oil__180 ml': 400},
          'ord_B': {'dabur_dabur_amla_hair_oil__180 ml': 350},
          'ord_C': {'dabur_dabur_amla_hair_oil__180 ml': 250},
        },
      );

      expect(createdBills.length, equals(3));
      expect(provider.salesBills.length, equals(3));
      expect(provider.allPendingBills.length, equals(3));
      // Source orders marked Billed
      for (final id in ['ord_A', 'ord_B', 'ord_C']) {
        expect(provider.salesOrders.firstWhere((o) => o.id == id).status, equals('Billed'));
      }
      // Total stock 1000 deducted cleanly to 0
      expect(
        OrderCatalogService.getLiveStock('dabur_dabur_amla_hair_oil', variantLabel: '180 ml'),
        equals(0.0),
      );
      // Shop A invoice: 400 * 50 = 20000 taxable + 12% GST = 22400
      final billA = createdBills.firstWhere((b) => b.shopId == 'sA');
      expect(billA.subtotal, closeTo(20000.0, 0.01));
      expect(billA.totalGst, closeTo(2400.0, 0.01));
      expect(billA.grandTotal, closeTo(22400.0, 0.01));

      // Verify GST Invoice PDF bytes generate offline cleanly
      final pdfBytes = await SalesInvoicePdfService.generateSalesInvoicePdfBytes(billA);
      expect(pdfBytes.length, greaterThan(500));
      expect(utf8.decode(pdfBytes.sublist(0, 4)), equals('%PDF'));
    });

    test('AuthService filters out ERP document prefixes pbill_, sbill_, disp_', () async {
      final office = UserModel(
        id: 'user_office_1',
        phone: '7620995547',
        name: 'Office Staff 1',
        role: UserRole.office,
        password: 'pass',
      );
      final fakeErpDoc = UserModel(
        id: 'pbill_123',
        phone: 'PUR-001',
        name: 'Dabur India',
        role: UserRole.salesman,
        password: '{}',
      );
      final fakeDispDoc = UserModel(
        id: 'disp_pb_1',
        phone: 'user1',
        name: 'Shop 1',
        role: UserRole.salesman,
        password: '{}',
      );

      SharedPreferences.setMockInitialValues({
        'app_users_cache_v1': jsonEncode([
          office.toJson(),
          fakeErpDoc.toJson(),
          fakeDispDoc.toJson(),
        ]),
      });

      final loaded = await AuthService().loadUsers();
      expect(loaded.length, equals(1));
      expect(loaded.first.id, equals('user_office_1'));
    });
  });

  group('Delivery Dispatch & Driver Strict Ticked-Bills + Paid/Pending Flow', () {
    testWidgets('Driver ONLY sees ticked dispatched bills & outlets on screen and can mark Paid vs Pending',
        (tester) async {
      final route = RouteModel(id: 'r_chakan', name: 'Chakan');
      final shopA = ShopModel(
        id: 's_ticked',
        name: 'Omkar Super Market',
        address: 'Chakan Chowk',
        mobileNumber: '9800000001',
        routeId: route.id,
        routeName: route.name,
        latitude: 18.7565,
        longitude: 73.8550,
      );
      final shopB = ShopModel(
        id: 's_unticked',
        name: 'Unassigned Unticked Store',
        address: 'Far End',
        mobileNumber: '9800000002',
        routeId: route.id,
        routeName: route.name,
        latitude: 18.7600,
        longitude: 73.8600,
      );
      final billTicked = PendingBillModel(
        id: 'pb_tick_1',
        businessName: OrderCatalogService.purva,
        routeId: route.id,
        routeName: route.name,
        shopId: shopA.id,
        shopName: shopA.name,
        invoiceDate: DateTime(2026, 11, 13),
        deliveryDate: DateTime(2026, 11, 13),
        billNumber: 'PE-1301',
        totalAmount: 1500,
      );
      final billUnticked = PendingBillModel(
        id: 'pb_untick_2',
        businessName: OrderCatalogService.purva,
        routeId: route.id,
        routeName: route.name,
        shopId: shopB.id,
        shopName: shopB.name,
        invoiceDate: DateTime(2026, 11, 13),
        deliveryDate: DateTime(2026, 11, 13),
        billNumber: 'PE-1302',
        totalAmount: 2500,
      );
      // Even though route IS assigned, Driver strictly sees ONLY ticked/dispatched bills!
      final driver = UserModel(
        id: 'user_driver_user1',
        phone: 'user1',
        name: 'Driver',
        role: UserRole.driver,
        password: 'p',
        assignedRouteIds: [route.id],
      );

      SharedPreferences.setMockInitialValues({
        'app_sample_data_initialized_v1': true,
        'app_users_cache_v1': jsonEncode([driver.toJson()]),
        'current_logged_in_user_id_v1': driver.id,
        'app_routes_v1': [jsonEncode(route.toJson())],
        'app_shops_v1': [jsonEncode(shopA.toJson()), jsonEncode(shopB.toJson())],
        'app_pending_bills_v1': [
          jsonEncode(billTicked.toJson()),
          jsonEncode(billUnticked.toJson()),
        ],
      });

      final auth = AuthProvider();
      final collection = CollectionProvider();
      await auth.initialize();
      await collection.initialize();
      addTearDown(collection.dispose);
      collection.setCurrentUser(driver);

      // Dispatch ONLY billTicked to driver
      await collection.dispatchBillsToDriver(
        bills: [billTicked],
        driver: driver,
        dispatchDate: DateTime(2026, 11, 13),
      );

      expect(collection.getDispatchedBillsForDriver(driver).map((b) => b.id), equals(['pb_tick_1']));
      expect(collection.getDispatchedShopsForDriver(driver).map((s) => s.id), equals(['s_ticked']));

      // Verify Trip Sheet PDF generates cleanly for ticked bills
      final tripPdf = await SalesInvoicePdfService.generateDriverTripSheetPdfBytes(
        driverName: driver.plainName,
        dispatchDate: DateTime(2026, 11, 13),
        bills: [billTicked],
        shops: [shopA],
      );
      expect(utf8.decode(tripPdf.sublist(0, 4)), equals('%PDF'));

      tester.view.physicalSize = const Size(412, 892);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: auth),
            ChangeNotifierProvider.value(value: collection),
          ],
          child: const MaterialApp(home: DriverDashboardScreen()),
        ),
      );
      await tester.pumpAndSettle();

      // Only ticked Shop A bill appears; unticked Shop B is hidden!
      expect(find.text('Omkar Super Market'), findsOneWidget);
      expect(find.text('Unassigned Unticked Store'), findsNothing);
      expect(find.text('Paid'), findsOneWidget);
      expect(find.text('Pending'), findsOneWidget);

      // Tap Pending -> Confirm -> bill remains in pending_bills for Collection, dispatch completed
      await tester.tap(find.text('Pending'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Mark Pending for Collection'));
      await tester.pumpAndSettle();

      expect(collection.allPendingBills.firstWhere((b) => b.id == 'pb_tick_1').isPaid, isFalse);
      expect(collection.getDispatchForBill('pb_tick_1')?.status, equals('delivered_pending'));
      expect(collection.getDispatchedBillsForDriver(driver), isEmpty);
    });

    testWidgets('Office Staff opens directly into Laptop Billing ERP inside desktop NavigationRail without overflow',
        (tester) async {
      final office = UserModel.getInitialUsers().firstWhere((u) => u.isOffice);
      final route = RouteModel(id: 'r1', name: 'Chakan');
      final shop = ShopModel(
        id: 's1',
        name: 'Omkar Mart',
        address: 'Chakan',
        mobileNumber: '9822001122',
        routeId: route.id,
        routeName: route.name,
      );

      SharedPreferences.setMockInitialValues({
        'app_sample_data_initialized_v1': true,
        'app_users_cache_v1': jsonEncode([office.toJson()]),
        'current_logged_in_user_id_v1': office.id,
        'app_routes_v1': [jsonEncode(route.toJson())],
        'app_shops_v1': [jsonEncode(shop.toJson())],
      });

      final auth = AuthProvider();
      final collection = CollectionProvider();
      await auth.initialize();
      await collection.initialize();
      addTearDown(collection.dispose);
      collection.setCurrentUser(office);

      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: auth),
            ChangeNotifierProvider.value(value: collection),
          ],
          child: const MaterialApp(home: MainNavigationShell()),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(NavigationRail), findsOneWidget);
      expect(find.byType(OfficeBillingHubScreen), findsOneWidget);
      expect(find.text('Office Billing, Purchase & Dispatch ERP'), findsOneWidget);
      expect(find.text('Purchase Bill (Stock In)'), findsOneWidget);
      expect(find.text('Delivery Dispatch (0)'), findsOneWidget);
    });

    testWidgets('Office Laptop ERP Tabs render Allocation, Purchase, Sales Bills & Dispatch without overflow on 1280x800',
        (tester) async {
      final office = UserModel.getInitialUsers().firstWhere((u) => u.isOffice);
      final driver = UserModel.getInitialUsers().firstWhere((u) => u.isDriver);
      final route = RouteModel(id: 'r1', name: 'Chakan');
      final shop = ShopModel(
        id: 's1',
        name: 'Omkar Mart',
        address: 'Chakan',
        mobileNumber: '9822001122',
        routeId: route.id,
        routeName: route.name,
      );
      final bill = PendingBillModel(
        id: 'pb_disp_1',
        businessName: OrderCatalogService.manas,
        routeId: route.id,
        routeName: route.name,
        shopId: shop.id,
        shopName: shop.name,
        invoiceDate: DateTime.now(),
        deliveryDate: DateTime.now(),
        billNumber: 'MS-2611-001',
        totalAmount: 1200,
      );
      final order = SalesOrderModel(
        id: 'ord_erp_ui',
        orderNumber: 'ORD-ERP-1',
        firm: OrderCatalogService.manas,
        routeId: route.id,
        routeName: route.name,
        shopId: shop.id,
        shopName: shop.name,
        shopMobile: shop.mobileNumber,
        salesmanName: 'Akash',
        orderDate: DateTime.now(),
        items: [
          OrderItem(
            productId: 'dabur_dabur_amla_hair_oil',
            productName: 'Dabur Amla Hair Oil (180 ml)',
            company: 'Dabar',
            category: 'Personal Care',
            subcategory: 'Hair Care',
            packing: '180 ml',
            rate: 50,
            quantity: 36,
            cases: 1,
            units: 0,
            unitsPerCase: 36,
            variantLabel: '180 ml',
          ),
        ],
        totalAmount: 1800,
        totalQuantity: 36,
      );

      SharedPreferences.setMockInitialValues({
        'app_sample_data_initialized_v1': true,
        'app_users_cache_v1': jsonEncode([office.toJson(), driver.toJson()]),
        'current_logged_in_user_id_v1': office.id,
        'app_routes_v1': [jsonEncode(route.toJson())],
        'app_shops_v1': [jsonEncode(shop.toJson())],
        'app_pending_bills_v1': [jsonEncode(bill.toJson())],
        'app_sales_orders_v1': [jsonEncode(order.toJson())],
      });

      final auth = AuthProvider();
      final collection = CollectionProvider();
      await auth.initialize();
      await collection.initialize();
      addTearDown(collection.dispose);
      collection.setCurrentUser(office);

      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: auth),
            ChangeNotifierProvider.value(value: collection),
          ],
          child: const MaterialApp(home: OfficeBillingHubScreen()),
        ),
      );
      await tester.pumpAndSettle();

      // Tab 0: Orders -> Billing
      expect(find.text('Convert Order to Bill'), findsOneWidget);
      await tester.tap(find.text('Purchase Bill (Stock In)'));
      await tester.pumpAndSettle();
      expect(find.text('New Purchase Bill (Stock Inward & Rates)'), findsOneWidget);

      await tester.tap(find.text('Delivery Dispatch (0)'));
      await tester.pumpAndSettle();
      expect(find.text('Assign Ticked Bills to Driver'), findsOneWidget);
      expect(find.text('Omkar Mart'), findsOneWidget);

      // Tick bill row & dispatch to Driver -> verify driver immediately gets the ticked bill!
      await tester.tap(find.text('Omkar Mart'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Assign Ticked Bills to Driver'));
      await tester.pumpAndSettle();

      expect(collection.getDispatchedBillsForDriver(driver).map((b) => b.id), equals(['pb_disp_1']));
    });
  });
}
