import 'package:flutter/services.dart';
import 'dart:convert';

import 'package:daily_collection_app/models/erp_billing_models.dart';
import 'package:daily_collection_app/models/order_model.dart';
import 'package:daily_collection_app/models/route_model.dart';
import 'package:daily_collection_app/models/shop_model.dart';
import 'package:daily_collection_app/models/user_model.dart';
import 'package:daily_collection_app/providers/auth_provider.dart';
import 'package:daily_collection_app/providers/collection_provider.dart';
import 'package:daily_collection_app/screens/driver_dashboard_screen.dart';
import 'package:daily_collection_app/screens/office_billing_hub_screen.dart';
import 'package:daily_collection_app/services/location_tracking_service.dart';
import 'package:daily_collection_app/services/order_catalog_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  tearDown(() {
    OrderCatalogService.setCustomProducts(const []);
    OrderCatalogService.setReservedOrderStock(const []);
    OrderCatalogService.setTaxonomyOverrides();
    LocationTrackingService().setMockLivePosition(null, null);
  });

  group('Delivery Issue Flow (Driver Outlet Item Cancel/Qty -> ERP Issue Approve)', () {
    test(
      'DeliveryIssueCalculator computes exact revised totals and round-trips through DeliveryDispatchModel JSON',
      () {
        const item1 = ErpBillLineItem(
          productId: 'p_calc_1',
          productName: 'Test Oil 1L',
          unit: 'Pcs',
          unitsPerCase: 10,
          cases: 2,
          units: 0,
          rate: 10.0,
          gstPercent: 18.0,
        );
        const item2 = ErpBillLineItem(
          productId: 'p_calc_2',
          productName: 'Test Soap Pack',
          unit: 'Pcs',
          unitsPerCase: 10,
          cases: 1,
          units: 0,
          rate: 50.0,
          gstPercent: 5.0,
        );
        final origTotals = DeliveryIssueCalculator.computeTotals([item1, item2]);
        final sb = SalesBillModel(
          id: 'sb_calc_1',
          billNumber: 'PE-CALC-01',
          firm: OrderCatalogService.purva,
          routeId: 'r1',
          routeName: 'Chakan',
          shopId: 's1',
          shopName: 'Omkar Kirana',
          billDate: DateTime(2026, 12, 27),
          items: [item1, item2],
          subtotal: origTotals.subtotal,
          totalGst: origTotals.totalGst,
          roundOff: origTotals.roundOff,
          grandTotal: origTotals.grandTotal,
          pendingBillId: 'pb_calc_1',
        );
        // Orig: item1 = 200+36 = 236; item2 = 500+25 = 525 => 761
        expect(sb.grandTotal, 761.0);

        // Cancel item2 completely (10->0) and reduce item1 (20->10) => 10*10*1.18 = 118
        final issue = DeliveryIssueCalculator.buildIssue(
          salesBill: sb,
          revisedTotalUnitsByLineIndex: {0: 10, 1: 0},
          reportedById: 'drv_1',
          reportedBy: 'Ramesh Driver',
          vehicleNo: 'MH 14 AB 1234',
          driverNote: 'Owner refused soap & 10 pcs oil',
        );

        expect(issue.hasAnyChange, isTrue);
        expect(issue.originalGrandTotal, 761.0);
        expect(issue.revisedGrandTotal, 118.0);
        expect(issue.returnTotal, 643.0);
        expect(issue.totalReturnedUnits, 20);
        expect(issue.cancelledItemsCount, 1);
        expect(issue.qtyReducedItemsCount, 1);
        expect(issue.isFullCancellation, isFalse);

        final dispatch = DeliveryDispatchModel(
          pendingBillId: 'pb_calc_1',
          salesBillId: 'sb_calc_1',
          billNumber: 'PE-CALC-01',
          businessName: OrderCatalogService.purva,
          shopId: 's1',
          shopName: 'Omkar Kirana',
          routeId: 'r1',
          routeName: 'Chakan',
          billDate: DateTime(2026, 12, 27),
          dispatchDate: DateTime(2026, 12, 27),
          driverId: 'drv_1',
          driverName: 'Ramesh Driver',
          vehicleNo: 'MH 14 AB 1234',
          assignedAt: DateTime(2026, 12, 27),
          deliveryIssue: issue,
        );

        final roundTripped = DeliveryDispatchModel.fromJson(
          jsonDecode(jsonEncode(dispatch.toJson())) as Map<String, dynamic>,
        );
        expect(roundTripped.hasPendingIssue, isTrue);
        expect(roundTripped.deliveryIssue!.revisedGrandTotal, 118.0);
        expect(roundTripped.deliveryIssue!.totalReturnedUnits, 20);
        expect(roundTripped.deliveryIssue!.items, hasLength(2));
        expect(roundTripped.deliveryIssue!.items[1].isCancelled, isTrue);
      },
    );

    testWidgets(
      'Driver opens outlet in Route Outlets, cancels/edits qty, gets revised payable & pays; ERP Delivery Process -> Issue approves, reverts stock & auto-updates bill',
      (tester) async {
        final office = UserModel.getInitialUsers().firstWhere(
          (u) => u.isOffice,
        );
        final driver = UserModel.getInitialUsers().firstWhere(
          (u) => u.isDriver,
        );
        final route = RouteModel(id: 'r_issue_1', name: 'Pabal Road');
        final shop = ShopModel(
          id: 's_issue_1',
          name: 'Shree Ganesh Kirana',
          address: 'Main Bazaar',
          mobileNumber: '9822005566',
          routeId: route.id,
          routeName: route.name,
        );

        SharedPreferences.setMockInitialValues({
          'app_sample_data_initialized_v1': true,
          'app_users_cache_v1': jsonEncode([office.toJson(), driver.toJson()]),
          'current_logged_in_user_id_v1': driver.id,
          'app_routes_v1': [jsonEncode(route.toJson())],
          'app_shops_v1': [jsonEncode(shop.toJson())],
        });

        final auth = AuthProvider();
        final provider = CollectionProvider();
        await auth.initialize();
        await provider.initialize();
        addTearDown(provider.dispose);

        // Save 2 products cleanly into OrderCatalogService + provider custom products
        const p1 = CatalogProduct(
          id: 'prod_iss_1',
          name: 'Gowardhan Ghee 500ML',
          category: 'Dairy',
          company: 'Gowardhan',
          firm: OrderCatalogService.purva,
          rate: 100.0,
          stock: 50.0,
          unitsPerCase: 12,
          gstPercent: 0.0,
        );
        const p2 = CatalogProduct(
          id: 'prod_iss_2',
          name: 'Fena Soap 200G',
          category: 'Detergent',
          company: 'Fena',
          firm: OrderCatalogService.purva,
          rate: 80.0,
          stock: 40.0,
          unitsPerCase: 10,
          gstPercent: 0.0,
        );
        await provider.addCustomProduct(p1);
        await provider.addCustomProduct(p2);

        // Create Sales Bill: 12 Pcs of p1 (₹1,200) + 5 Pcs of p2 (₹400) = ₹1,600
        provider.setCurrentUser(office);
        final createdBill = await provider.createSalesBill(
          SalesBillModel(
            id: 'sb_iss_1',
            billNumber: 'PE-2612-777',
            firm: OrderCatalogService.purva,
            routeId: route.id,
            routeName: route.name,
            shopId: shop.id,
            shopName: shop.name,
            billDate: DateTime.now(),
            items: const [
              ErpBillLineItem(
                productId: 'prod_iss_1',
                productName: 'Gowardhan Ghee 500ML',
                company: 'Gowardhan',
                category: 'Dairy',
                packing: '12/CS',
                unit: 'Pcs',
                unitsPerCase: 12,
                cases: 1,
                units: 0,
                rate: 100.0,
                gstPercent: 0.0,
              ),
              ErpBillLineItem(
                productId: 'prod_iss_2',
                productName: 'Fena Soap 200G',
                company: 'Fena',
                category: 'Detergent',
                packing: '10/CS',
                unit: 'Pcs',
                unitsPerCase: 10,
                cases: 0,
                units: 5,
                rate: 80.0,
                gstPercent: 0.0,
              ),
            ],
            subtotal: 1600.0,
            totalGst: 0.0,
            grandTotal: 1600.0,
            pendingBillId: 'pb_iss_1',
          ),
        );

        // Verify stock deducted: p1 = 38, p2 = 35
        expect(OrderCatalogService.getBaseStock('prod_iss_1'), 38.0);
        expect(OrderCatalogService.getBaseStock('prod_iss_2'), 35.0);

        final pb = provider.getPendingBillById(createdBill.pendingBillId)!;
        await provider.dispatchBillsToDriver(
          bills: [pb],
          driver: driver,
          vehicleNo: 'MH 14 XY 9999',
          assignedBy: office.plainName,
          dispatchDate: DateTime.now(),
        );

        // ─── STEP A: Driver Login on narrow 360x800 phone ───
        provider.setCurrentUser(driver);
        await auth.login(driver.phone, driver.password);

        tester.view.physicalSize = const Size(360, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: auth),
              ChangeNotifierProvider.value(value: provider),
            ],
            child: const MaterialApp(
              key: ValueKey('driver_issue_test_app'),
              home: DriverDashboardScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Tap Route Outlets tab -> click the outlet card -> opens bill directly!
        await tester.tap(find.text('Route Outlets'));
        await tester.pumpAndSettle();
        expect(
          find.byKey(ValueKey('driver_outlet_card_${shop.id}')),
          findsOneWidget,
        );
        expect(find.textContaining('1 Bill • Due ₹1,600'), findsOneWidget);

        await tester.tap(find.byKey(ValueKey('driver_outlet_card_${shop.id}')));
        await tester.pumpAndSettle();

        // Detail sheet opened: tap Cancel / Edit Qty
        expect(
          find.byKey(ValueKey('driver_edit_items_btn_${pb.id}')),
          findsOneWidget,
        );
        await tester.tap(find.byKey(ValueKey('driver_edit_items_btn_${pb.id}')));
        await tester.pumpAndSettle();

        Future<void> scrollTo(Finder finder) async {
          await tester.ensureVisible(finder);
          await tester.pumpAndSettle();
        }

        // Cancel Item 2 (index 1, ₹400) and type '10' directly into Pcs for Item 1 (index 0: 1 Case = 12 Pcs)
        // Verifies -1U/+1U chips are gone and typing loose Pcs auto-zeroes Case to 0 -> 10 Pcs (₹1,000).
        expect(find.text('-1U'), findsNothing);
        await scrollTo(find.byKey(const ValueKey('driver_item_cancel_1')));
        await tester.tap(find.byKey(const ValueKey('driver_item_cancel_1')));
        await tester.pumpAndSettle();
        await scrollTo(find.byKey(const ValueKey('driver_item_unit_field_0')));
        await tester.enterText(
          find.byKey(const ValueKey('driver_item_unit_field_0')),
          '10',
        );
        await tester.pumpAndSettle();

        final caseField = tester.widget<TextField>(
          find.byKey(const ValueKey('driver_item_case_field_0')),
        );
        expect(caseField.controller?.text, '0');

        // Live Correct Amt to Tell Owner must show ₹1,000!
        await scrollTo(find.text('Correct Amt to Tell Owner'));
        expect(find.text('Correct Amt to Tell Owner'), findsOneWidget);
        expect(find.text('₹1,000'), findsWidgets);

        await scrollTo(find.byKey(const ValueKey('driver_issue_note_field')));
        await tester.enterText(
          find.byKey(const ValueKey('driver_issue_note_field')),
          'Owner returned Fena Soap & 2 pcs Ghee',
        );
        await scrollTo(find.byKey(const ValueKey('driver_save_issue_btn')));
        await tester.tap(find.byKey(const ValueKey('driver_save_issue_btn')));
        await tester.pumpAndSettle();

        // Verify BEFORE night approval: stock & official bill MUST NOT have reverted/changed yet!
        expect(OrderCatalogService.getBaseStock('prod_iss_1'), 38.0);
        expect(OrderCatalogService.getBaseStock('prod_iss_2'), 35.0);
        expect(provider.salesBills.first.grandTotal, 1600.0);
        expect(provider.salesBills.first.items, hasLength(2));
        expect(provider.getDispatchForBill(pb.id)!.hasPendingIssue, isTrue);
        expect(provider.effectiveDriverBalanceDue(pb), 1000.0);

        // Driver collects the revised ₹1,000 right at the outlet via Paid -> Cash Counter (2 x ₹500)!
        await tester.tap(find.text('Paid').last);
        await tester.pumpAndSettle();
        expect(find.textContaining('Driver Issue Adjusted'), findsOneWidget);
        await scrollTo(find.byKey(const ValueKey('cash_denomination_count_500')));
        await tester.enterText(
          find.byKey(const ValueKey('cash_denomination_count_500')),
          '2',
        );
        await tester.pumpAndSettle();
        await scrollTo(find.byKey(const ValueKey('split_payment_submit_btn')));
        await tester.tap(find.byKey(const ValueKey('split_payment_submit_btn')));
        await tester.pumpAndSettle();
        if (find.text('Done').evaluate().isNotEmpty) {
          await tester.tap(find.text('Done').last);
          await tester.pumpAndSettle();
        }

        // Verify ₹1,000 collected; PendingBill temporarily partial (₹600 balance waiting ERP night approval)
        final afterPayPb = provider.getPendingBillById(pb.id)!;
        expect(afterPayPb.collectedAmount, 1000.0);
        expect(afterPayPb.status, 'partial');
        expect(provider.getDispatchForBill(pb.id)!.hasPendingIssue, isTrue);

        // Assert zero Flutter layout overflow errors on mobile phone!
        expect(tester.takeException(), isNull);

        // ─── STEP B: Office ERP Delivery Process -> Issue -> Approve at Night ───
        provider.setCurrentUser(office);
        await auth.login(office.phone, office.password);

        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: auth),
              ChangeNotifierProvider.value(value: provider),
            ],
            child: const MaterialApp(
              key: ValueKey('erp_issue_test_app'),
              home: OfficeBillingHubScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Delivery Process remains separate; restoring it must not shift shortcuts.
        expect(find.text('Delivery Process'), findsOneWidget);
        final tabs = tester.widget<TabBar>(find.byType(TabBar));
        for (final entry in {
          LogicalKeyboardKey.f3: 4,
          LogicalKeyboardKey.f4: 3,
          LogicalKeyboardKey.f6: 5,
          LogicalKeyboardKey.f10: 6,
          LogicalKeyboardKey.f5: 7,
          LogicalKeyboardKey.f7: 8,
        }.entries) {
          await tester.sendKeyEvent(entry.key);
          await tester.pumpAndSettle();
          expect(tabs.controller!.index, entry.value);
          expect(tester.takeException(), isNull);
        }
        await tester.sendKeyEvent(LogicalKeyboardKey.f3);
        await tester.pumpAndSettle();
        expect(find.text('All Logins (Drivers)'), findsOneWidget);
        expect(find.text('Issue'), findsOneWidget);

        expect(find.text('Status (1 Issues)'), findsOneWidget);
        await tester.ensureVisible(find.text('Status (1 Issues)'));
        await tester.tap(find.text('Status (1 Issues)'));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const ValueKey('delivery_status_Issues')));
        await tester.pumpAndSettle();

        // Verify full details visible on Issues screen
        expect(find.byKey(ValueKey('erp_issue_card_${pb.id}')), findsOneWidget);
        expect(find.textContaining('#PE-2612-777'), findsWidgets);
        expect(find.textContaining('MH 14 XY 9999'), findsWidgets);
        expect(find.textContaining('+2 Pcs'), findsWidgets);
        expect(find.textContaining('+5 Pcs'), findsWidgets);
        expect(find.textContaining('CANCELLED ITEM'), findsOneWidget);
        expect(find.textContaining('QTY REDUCED'), findsOneWidget);

        // Click Approve -> Confirm Approve!
        await tester.tap(find.byKey(ValueKey('erp_issue_approve_${pb.id}')));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(ValueKey('erp_issue_confirm_approve_${pb.id}')),
        );
        await tester.pumpAndSettle();

        // VERIFY: Stock reverted (+2 on p1 -> 40, +5 on p2 -> 40),
        // Sales Bill auto-updated (1 item, 10 Pcs, ₹1,000),
        // Pending Bill auto-changed (₹1,000 total, ₹0 due, PAID),
        // Dispatch marked delivered_paid & Issue marked Approved!
        expect(OrderCatalogService.getBaseStock('prod_iss_1'), 40.0);
        expect(OrderCatalogService.getBaseStock('prod_iss_2'), 40.0);

        final updatedSalesBill = provider.salesBills.firstWhere(
          (b) => b.id == 'sb_iss_1',
        );
        expect(updatedSalesBill.items, hasLength(1));
        expect(updatedSalesBill.items.first.productId, 'prod_iss_1');
        expect(updatedSalesBill.items.first.totalUnits, 10);
        expect(updatedSalesBill.grandTotal, 1000.0);

        final settledPb = provider.getPendingBillById(pb.id)!;
        expect(settledPb.totalAmount, 1000.0);
        expect(settledPb.balanceDue, 0.0);
        expect(settledPb.status, 'paid');
        expect(settledPb.isPaid, isTrue);

        final approvedDisp = provider.getDispatchForBill(pb.id)!;
        expect(approvedDisp.deliveryIssue!.isApproved, isTrue);
        expect(approvedDisp.status, 'delivered_paid');
        expect(tester.takeException(), isNull);
      },
    );

    test(
      'Approving 100% cancelled items cancels the bill and reverts all stock; rejecting keeps bill and stock unchanged',
      () async {
        final office = UserModel.getInitialUsers().firstWhere(
          (u) => u.isOffice,
        );
        final driver = UserModel.getInitialUsers().firstWhere(
          (u) => u.isDriver,
        );
        final route = RouteModel(id: 'r_iss_2', name: 'Chakan');
        final shop = ShopModel(
          id: 's_iss_2',
          name: 'Mahalaxmi Mart',
          address: 'Bazaar',
          mobileNumber: '9811112222',
          routeId: route.id,
          routeName: route.name,
        );

        SharedPreferences.setMockInitialValues({
          'app_sample_data_initialized_v1': true,
          'app_users_cache_v1': jsonEncode([office.toJson(), driver.toJson()]),
          'app_routes_v1': [jsonEncode(route.toJson())],
          'app_shops_v1': [jsonEncode(shop.toJson())],
        });

        final provider = CollectionProvider();
        await provider.initialize();
        addTearDown(provider.dispose);
        provider.setCurrentUser(office);

        const p1 = CatalogProduct(
          id: 'prod_iss_full_cancel',
          name: 'Test Item Full',
          category: 'General',
          company: 'TestCo',
          firm: OrderCatalogService.purva,
          rate: 50.0,
          stock: 30.0,
          unitsPerCase: 1,
        );
        await provider.addCustomProduct(p1);

        final sbFull = await provider.createSalesBill(
          SalesBillModel(
            id: 'sb_full_1',
            billNumber: 'PE-FULL-1',
            firm: OrderCatalogService.purva,
            routeId: route.id,
            routeName: route.name,
            shopId: shop.id,
            shopName: shop.name,
            billDate: DateTime.now(),
            items: const [
              ErpBillLineItem(
                productId: 'prod_iss_full_cancel',
                productName: 'Test Item Full',
                unit: 'Pcs',
                unitsPerCase: 1,
                units: 6,
                rate: 50.0,
              ),
            ],
            subtotal: 300.0,
            totalGst: 0.0,
            grandTotal: 300.0,
            pendingBillId: 'pb_full_1',
          ),
        );
        final sbReject = await provider.createSalesBill(
          SalesBillModel(
            id: 'sb_rej_1',
            billNumber: 'PE-REJ-1',
            firm: OrderCatalogService.purva,
            routeId: route.id,
            routeName: route.name,
            shopId: shop.id,
            shopName: shop.name,
            billDate: DateTime.now(),
            items: const [
              ErpBillLineItem(
                productId: 'prod_iss_full_cancel',
                productName: 'Test Item Full',
                unit: 'Pcs',
                unitsPerCase: 1,
                units: 4,
                rate: 50.0,
              ),
            ],
            subtotal: 200.0,
            totalGst: 0.0,
            grandTotal: 200.0,
            pendingBillId: 'pb_rej_1',
          ),
        );
        // Stock after creating both bills (30 - 6 - 4 = 20)
        expect(OrderCatalogService.getBaseStock('prod_iss_full_cancel'), 20.0);

        final pbFull = provider.getPendingBillById(sbFull.pendingBillId)!;
        final pbRej = provider.getPendingBillById(sbReject.pendingBillId)!;
        await provider.dispatchBillsToDriver(
          bills: [pbFull, pbRej],
          driver: driver,
          vehicleNo: 'MH 14 TT 1010',
        );

        // Driver cancels 100% of pbFull, and reports 2 Pcs return on pbRej
        await provider.submitDeliveryIssue(
          bill: pbFull,
          driver: driver,
          revisedTotalUnitsByLineIndex: {0: 0},
          note: 'Shop closed / returned full',
        );
        await provider.submitDeliveryIssue(
          bill: pbRej,
          driver: driver,
          revisedTotalUnitsByLineIndex: {0: 2},
          note: '2 pcs damaged claim',
        );

        // Office approves pbFull -> all 6 pcs revert (20 -> 26) & bill cancelled
        await provider.approveDeliveryIssue(
          pendingBillId: pbFull.id,
          actor: office,
          note: 'All 6 pcs back in vehicle',
        );
        expect(OrderCatalogService.getBaseStock('prod_iss_full_cancel'), 26.0);
        expect(
          provider.salesBills
              .firstWhere((b) => b.id == 'sb_full_1')
              .status
              .toLowerCase(),
          'cancelled',
        );
        expect(provider.getPendingBillById(pbFull.id)!.status, 'cancelled');
        expect(
          provider.getDispatchForBill(pbFull.id)!.deliveryIssue!.isApproved,
          isTrue,
        );

        // Office rejects pbRej -> stock stays 26 and bill stays 4 Pcs / ₹200
        await provider.rejectDeliveryIssue(
          pendingBillId: pbRej.id,
          actor: office,
          note: 'Stock missing from van',
        );
        expect(OrderCatalogService.getBaseStock('prod_iss_full_cancel'), 26.0);
        expect(
          provider.salesBills
              .firstWhere((b) => b.id == 'sb_rej_1')
              .grandTotal,
          200.0,
        );
        expect(
          provider.getDispatchForBill(pbRej.id)!.deliveryIssue!.isRejected,
          isTrue,
        );
      },
    );
  });
}
