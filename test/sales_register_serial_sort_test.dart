import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:daily_collection_app/models/erp_billing_models.dart';
import 'package:daily_collection_app/models/route_model.dart';
import 'package:daily_collection_app/models/shop_model.dart';
import 'package:daily_collection_app/models/user_model.dart';
import 'package:daily_collection_app/providers/auth_provider.dart';
import 'package:daily_collection_app/providers/collection_provider.dart';
import 'package:daily_collection_app/screens/office_billing_hub_screen.dart';
import 'package:daily_collection_app/services/order_catalog_service.dart';
import 'package:daily_collection_app/services/storage_service.dart';
import 'package:daily_collection_app/services/supabase_service.dart';

SalesBillModel _makeBill({
  required String id,
  required String billNumber,
  required DateTime billDate,
  String firm = OrderCatalogService.manas,
  String shopName = 'Test Mart',
}) {
  return SalesBillModel(
    id: id,
    billNumber: billNumber,
    firm: firm,
    routeId: 'r_sort',
    routeName: 'Sort Route',
    shopId: 's_sort',
    shopName: shopName,
    billDate: billDate,
    items: const [
      ErpBillLineItem(
        productId: 'p1',
        productName: 'ITEM 1',
        company: 'Wipro',
        unit: 'PCS',
        unitsPerCase: 24,
        cases: 0,
        units: 2,
        rate: 100.0,
        gstPercent: 5.0,
      ),
    ],
    subtotal: 200.0,
    totalGst: 10.0,
    roundOff: 0.0,
    grandTotal: 210.0,
    pendingBillId: 'pb_$id',
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'SalesBillModel.compareBySerialDesc sorts same-day bills serially regardless of intraday timestamp jitter and newer calendar days first',
    () {
      // Exact out-of-order scenario from Sales Register screenshot:
      // 31-Dec-26 bills with mixed timestamps (00:00 vs 17:30 vs 09:00) + 21-Dec-26 bills
      final unsorted = <SalesBillModel>[
        _makeBill(
          id: 'b_759',
          billNumber: 'M262707759',
          billDate: DateTime(2026, 12, 31, 17, 35),
        ),
        _makeBill(
          id: 'b_758',
          billNumber: 'M262707758',
          billDate: DateTime(2026, 12, 31, 15, 10),
        ),
        _makeBill(
          id: 'b_755',
          billNumber: 'M262707755',
          billDate: DateTime(2026, 12, 31, 13, 20),
        ),
        _makeBill(
          id: 'b_756',
          billNumber: 'M262707756',
          billDate: DateTime(2026, 12, 31, 13, 18),
        ),
        _makeBill(
          id: 'b_757',
          billNumber: 'M262707757',
          billDate: DateTime(2026, 12, 31, 13, 15),
        ),
        _makeBill(
          id: 'b_754',
          billNumber: 'M262707754',
          billDate: DateTime(2026, 12, 31, 11, 0),
        ),
        _makeBill(
          id: 'b_753',
          billNumber: 'M262707753',
          billDate: DateTime(2026, 12, 31, 0, 0),
        ),
        _makeBill(
          id: 'b_456',
          billNumber: 'M262707456',
          billDate: DateTime(2026, 12, 21, 0, 0),
        ),
        _makeBill(
          id: 'b_464',
          billNumber: 'M262707464',
          billDate: DateTime(2026, 12, 21, 0, 0),
        ),
        _makeBill(
          id: 'b_467',
          billNumber: 'M262707467',
          billDate: DateTime(2026, 12, 21, 0, 0),
        ),
      ];

      final sorted = [...unsorted]..sort(SalesBillModel.compareBySerialDesc);
      expect(
        sorted.map((b) => b.billNumber).toList(),
        const [
          'M262707759',
          'M262707758',
          'M262707757',
          'M262707756',
          'M262707755',
          'M262707754',
          'M262707753',
          'M262707467',
          'M262707464',
          'M262707456',
        ],
      );

      // Handles varying numeric widths too (PE-2612-10 > PE-2612-2 > PE-2612-1)
      expect(
        SalesBillModel.compareVoucherNumberDesc('PE-2612-10', 'PE-2612-2'),
        lessThan(0),
      );
      expect(
        SalesBillModel.compareVoucherNumberDesc('PE-2612-2', 'PE-2612-1'),
        lessThan(0),
      );
    },
  );

  testWidgets(
    'Sales Register renders same-day bills in strict serial voucher order after loading unsorted bills',
    (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final office = UserModel.getInitialUsers().firstWhere((u) => u.isOffice);
      final route = RouteModel(id: 'r_sort', name: 'Sort Route');
      final shop = ShopModel(
        id: 's_sort',
        name: 'Sort Mart',
        address: 'Main Road',
        mobileNumber: '9822000001',
        routeId: route.id,
        routeName: route.name,
      );
      final today = DateTime.now();
      final unsortedPurvaBills = [
        _makeBill(
          id: 'p1',
          billNumber: 'P262707755',
          billDate: DateTime(today.year, today.month, today.day, 14, 0),
          firm: OrderCatalogService.purva,
          shopName: 'Shop 7755',
        ),
        _makeBill(
          id: 'p2',
          billNumber: 'P262707757',
          billDate: DateTime(today.year, today.month, today.day, 0, 0),
          firm: OrderCatalogService.purva,
          shopName: 'Shop 7757',
        ),
        _makeBill(
          id: 'p3',
          billNumber: 'P262707756',
          billDate: DateTime(today.year, today.month, today.day, 11, 0),
          firm: OrderCatalogService.purva,
          shopName: 'Shop 7756',
        ),
        _makeBill(
          id: 'p4',
          billNumber: 'P262707754',
          billDate: DateTime(today.year, today.month, today.day, 16, 0),
          firm: OrderCatalogService.purva,
          shopName: 'Shop 7754',
        ),
      ];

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

      final storage = StorageService();
      await storage.saveSalesBills(unsortedPurvaBills);
      final provider = CollectionProvider(
        storage: storage,
        supabase: SupabaseService.forTesting(),
      );
      await provider.initialize();
      final authProvider = AuthProvider();
      await authProvider.initialize();

      // CollectionProvider itself must expose them serially sorted immediately
      expect(
        provider.salesBills.map((b) => b.billNumber).toList(),
        const ['P262707757', 'P262707756', 'P262707755', 'P262707754'],
      );

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<AuthProvider>.value(value: authProvider),
            ChangeNotifierProvider<CollectionProvider>.value(value: provider),
          ],
          child: const MaterialApp(
            home: MediaQuery(
              data: MediaQueryData(size: Size(1440, 900)),
              child: OfficeBillingHubScreen(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.textContaining('Register (4)').first);
      await tester.pumpAndSettle();

      final y7757 = tester.getTopLeft(find.text('P262707757')).dy;
      final y7756 = tester.getTopLeft(find.text('P262707756')).dy;
      final y7755 = tester.getTopLeft(find.text('P262707755')).dy;
      final y7754 = tester.getTopLeft(find.text('P262707754')).dy;

      expect(y7757, lessThan(y7756));
      expect(y7756, lessThan(y7755));
      expect(y7755, lessThan(y7754));
    },
  );
}
