import 'dart:convert';
import 'package:daily_collection_app/models/erp_billing_models.dart';
import 'package:daily_collection_app/models/cash_handover_model.dart';
import 'package:daily_collection_app/models/pending_bill_model.dart';
import 'package:daily_collection_app/models/payment_mode.dart';
import 'package:daily_collection_app/models/user_model.dart';
import 'package:daily_collection_app/providers/collection_provider.dart';
import 'package:daily_collection_app/providers/auth_provider.dart';
import 'package:daily_collection_app/services/storage_service.dart';
import 'package:daily_collection_app/services/supabase_service.dart';
import 'package:daily_collection_app/widgets/erp_delivery_status_panel.dart';
import 'package:daily_collection_app/widgets/delivery_report_alerts.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

final day = DateTime(2027, 1, 1);
UserModel user(String id, UserRole role) =>
    UserModel(id: id, name: id, phone: id, password: 'test', role: role);
final driver = user('Driver', UserRole.driver),
    office = user('Office', UserRole.office),
    admin = user('Admin', UserRole.superAdmin);
PendingBillModel pending(String id) => PendingBillModel(
  id: id,
  businessName: 'Purva Enterprises',
  shopId: id,
  shopName: 'Shop $id',
  billNumber: id,
  totalAmount: 100,
  routeId: 'r',
  routeName: 'Route',
  invoiceDate: day,
  deliveryDate: day,
  status: 'awaiting_delivery',
);
SalesBillModel sales(String id) => SalesBillModel(
  id: 's$id',
  pendingBillId: id,
  billNumber: id,
  firm: 'Purva Enterprises',
  shopId: id,
  shopName: 'Shop $id',
  routeId: 'r',
  routeName: 'Route',
  billDate: day,
  items: const [],
  subtotal: 100,
  totalGst: 0,
  grandTotal: 100,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late CollectionProvider p;
  Future<void> setup({UserModel? login}) async {
    SupabaseService.forceTestOffline = true;
    SharedPreferences.setMockInitialValues({
      'app_sample_data_initialized_v1': true,
      'forced_clean_transactions_v5': true,
      'app_sales_bills_v1': [
        'A',
        'B',
      ].map((id) => jsonEncode(sales(id).toJson())).toList(),
      'app_pending_bills_v1': [
        'A',
        'B',
      ].map((id) => jsonEncode(pending(id).toJson())).toList(),
      'app_users_cache_v1': jsonEncode(
        [driver, office, admin].map((u) => u.toJson()).toList(),
      ),
      'current_logged_in_user_id_v1': (login ?? office).id,
      'app_managed_vehicles_v1': [
        'MH 14 HG 2426',
        'MH 14 GD 6212',
        'MH 14 KA 2059',
      ],
    });
    p = CollectionProvider(autoInitialize: false);
    await p.initialize();
    p.setCurrentUser(office);
    await p.dispatchBillsToDriver(
      bills: [pending('A'), pending('B')],
      driver: driver,
      vehicleNo: 'MH 14 1',
      dispatchDate: day,
    );
  }

  Future<void> reportDelivered() async {
    p.setCurrentUser(driver);
    await p.markDeliveryPending(bill: pending('A'), driver: driver);
  }

  Future<void> confirm() async {
    p.setCurrentUser(office);
    await p.confirmDeliveredBills({'A'});
  }

  tearDown(() {
    p.dispose();
    SupabaseService.forceTestOffline = null;
  });

  test(
    'driver reports delivery, office confirms, saved metadata survives reload',
    () async {
      await setup();
      await reportDelivered();
      expect(p.getDispatchForBill('A')!.isOfficeConfirmed, isFalse);
      await expectLater(p.confirmDeliveredBills({'A'}), throwsStateError);
      await confirm();
      final d = DeliveryDispatchModel.fromJson(
        p.getDispatchForBill('A')!.toJson(),
      );
      expect(d.isOfficeConfirmed, isTrue);
      expect(d.officeConfirmedBy, 'Office');
      final refreshed = CollectionProvider(autoInitialize: false);
      await refreshed.initialize();
      expect(refreshed.getDispatchForBill('A')!.isOfficeConfirmed, isTrue);
      refreshed.dispose();
    },
  );
  test(
    'confirmed edit cancel divide unassign and staff delete are blocked without mutations',
    () async {
      await setup();
      await reportDelivered();
      await confirm();
      final bill = p.salesBills.firstWhere((b) => b.id == 'sA');
      final before = jsonEncode(bill.toJson());
      await expectLater(
        p.updateSalesBill(
          existingBill: bill,
          updatedDraft: bill.copyWith(grandTotal: 1),
        ),
        throwsStateError,
      );
      await expectLater(p.cancelSalesBill(bill.id), throwsStateError);
      await expectLater(
        p.divideSalesBillByItems(originalBill: bill, lineIndicesToSplit: {0}),
        throwsStateError,
      );
      await expectLater(p.deleteSalesBill(bill.id), throwsStateError);
      await expectLater(p.deletePendingBill('A'), throwsStateError);
      await expectLater(p.unassignDispatch('A'), throwsStateError);
      await expectLater(
        p.markDeliveryRescheduled(bill: pending('A'), driver: office),
        throwsStateError,
      );
      expect(
        jsonEncode(p.salesBills.firstWhere((b) => b.id == 'sA').toJson()),
        before,
      );
    },
  );
  test(
    'super admin can cancel confirmed unpaid bill; office cannot delete even an undelivered bill',
    () async {
      await setup();
      await expectLater(p.deleteSalesBill('sB'), throwsStateError);
      await reportDelivered();
      await confirm();
      p.setCurrentUser(admin);
      expect(p.canChangeSalesBill(sales('A')), isTrue);
      expect(await p.cancelSalesBill('sA'), SalesCancellationResult.cancelled);
      expect(
        p.salesBills.firstWhere((b) => b.id == 'sA').status.toLowerCase(),
        'cancelled',
      );
    },
  );
  test(
    'confirmation validates whole batch and rejects unreported deliveries or pending issues',
    () async {
      await setup();
      await reportDelivered();
      p.setCurrentUser(office);
      await expectLater(p.confirmDeliveredBills({'A', 'B'}), throwsStateError);
      expect(p.getDispatchForBill('A')!.isOfficeConfirmed, isFalse);
      await expectLater(
        p.dispatchBillsToDriver(
          bills: [pending('B'), pending('A')],
          driver: driver,
        ),
        throwsStateError,
      );
      expect(p.getDispatchForBill('B')!.vehicleNo, 'MH 14 1');
    },
  );
  test(
    'submitted report archives active stops, preserves snapshots and reassigns pending without deleting money',
    () async {
      await setup();
      await reportDelivered();
      await p.submitVehicleReport(date: day, vehicle: 'MH141', countedCash: 0);
      expect(
        p.getDispatchedBillsForDriver(driver, includeCompleted: true),
        isEmpty,
      );
      expect(p.getDispatchForBill('B')!.isPendingReassign, isTrue);
      final h = p.cashHandovers.single;
      expect(h.deliveryBills.map((b) => b['deliveryResult']).toSet(), {
        'Delivered',
        'Pending delivery',
      });
      expect(CashHandoverModel.fromJson(h.toJson()).deliveryBills.length, 2);
      await expectLater(
        p.markDeliveryPending(bill: pending('B'), driver: driver),
        throwsStateError,
      );
      p.setCurrentUser(office);
      await p.dispatchBillsToDriver(
        bills: [pending('B')],
        driver: driver,
        vehicleNo: 'V2',
        dispatchDate: day.add(const Duration(days: 1)),
      );
      expect(p.getDispatchedBillsForDriver(driver).map((b) => b.id), ['B']);
      expect(p.cashHandovers.single.deliveryBills.last['vehicleNo'], 'MH 14 1');
      expect(p.salesBills.length, 2);
      expect(p.allPendingBills.length, 2);
    },
  );
  test('after-midnight report opens the unfinished run and returns pending bills to office', () async {
    await setup();
    await reportDelivered();
    final afterMidnight = day.add(const Duration(days: 1, minutes: 10));
    expect(p.driverReportDate(driver, now: afterMidnight), day);
    await p.submitVehicleReport(date: p.driverReportDate(driver, now: afterMidnight), vehicle: 'MH 14 1', countedCash: 0);
    expect(p.getDispatchedBillsForDriver(driver, includeCompleted: true), isEmpty);
    expect(p.getDispatchForBill('B')!.isPendingReassign, isTrue);
    expect(p.getDispatchForBill('A')!.isDelivered, isTrue);
    expect(p.cashHandovers.single.deliveryBills.length, 2);
    expect(p.driverReportDate(driver, now: afterMidnight), DateTime(2027, 1, 2));
    // Tomorrow's assignments must not move the report date into the future.
    p.setCurrentUser(office);
    await p.dispatchBillsToDriver(bills: [pending('B')], driver: driver, vehicleNo: 'MH 14 1', dispatchDate: day.add(const Duration(days: 2)));
    expect(p.driverReportDate(driver, now: afterMidnight), DateTime(2027, 1, 2));
  });
  test('current-day collections retain their date instead of entering the older run report', () async {
    await setup();
    final today = day.add(const Duration(days: 1));
    p.setCurrentUser(driver);
    await p.recordCollectionForPendingBill(pendingBill: p.getPendingBillById('A')!, collectedAmount: 10,
      paymentMode: PaymentMode.cash, collectionDate: today);
    expect(p.driverReportDate(driver, now: today), today);
    expect(p.getDispatchForBill('B')!.reportSubmittedAt, isNull);
  });
  test(
    'a submitted legacy report clears old assignments but not newer reassignments',
    () async {
      await setup();
      p.setCurrentUser(
        admin,
      ); // Imported historic report, with no new snapshot metadata.
      // A report from a clock slightly ahead also reproduces a same-tick
      // reassignment reliably on all platforms, including Windows.
      final reportTime = DateTime.now().add(const Duration(minutes: 1));
      await p.saveCashHandover(
        CashHandoverModel(
          id: 'legacy',
          date: day,
          businessName: 'All',
          salesmanName: driver.plainName,
          totalCounted: 0,
          totalExpected: 0,
          variance: 0,
          createdAt: reportTime,
        ),
      );
      expect(p.getDispatchedBillsForDriver(driver), isEmpty);
      expect(
        p.isDispatchPendingReassignment(p.getDispatchForBill('B')!),
        isTrue,
      );
      await p.dispatchBillsToDriver(
        bills: [pending('B')],
        driver: driver,
        vehicleNo: 'V2',
        dispatchDate: day,
      );
      expect(p.getDispatchedBillsForDriver(driver).map((b) => b.id), ['B']);
      expect(p.getDispatchForBill('B')!.assignedAt.isAfter(reportTime), isTrue);
    },
  );
  test(
    'collecting payment after office confirmation keeps the original delivery date and lock',
    () async {
      await setup();
      await reportDelivered();
      await confirm();
      final before = p.getDispatchForBill('A')!;
      await p.recordCollectionForPendingBill(
        pendingBill: p.getPendingBillById('A')!,
        collectedAmount: 100,
        paymentMode: PaymentMode.cash,
        collectionDate: day.add(const Duration(days: 3)),
      );
      final after = p.getDispatchForBill('A')!;
      expect(after.status, 'delivered_paid');
      expect(after.completedAt, before.completedAt);
      expect(after.officeConfirmedAt, before.officeConfirmedAt);
      expect(p.getPendingBillById('A')!.isPaid, isTrue);
    },
  );
  testWidgets(
    'delivered status offers office confirmation but no edit cancel delete; admin gets those actions',
    (tester) async {
      await tester.runAsync(() async {
        await setup();
        await reportDelivered();
        await confirm();
      });
      final auth = AuthProvider();
      await tester.runAsync(auth.initialize);
      final firm = ValueNotifier('Purva Enterprises');
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      Widget app() => MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: p),
          ChangeNotifierProvider.value(value: auth),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: ErpDeliveryStatusPanel(
              firmNotifier: firm,
              onEdit: (_) async {},
              onCancel: (_) async {},
              onDelete: (_) async {},
              onSendToTally: (_) async {},
            ),
          ),
        ),
      );
      await tester.pumpWidget(app());
      expect(find.byKey(const ValueKey('status_table_header')), findsOneWidget);
      expect(find.text('Invoice no.'), findsOneWidget);
      expect(find.text('Vehicle no.'), findsOneWidget);
      expect(tester.getSize(find.byKey(const ValueKey('status_bill_B'))).height, 68);
      await tester.tap(find.byKey(const ValueKey('delivery_status_Delivered')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('status_bill_A')), findsOneWidget);
      expect(find.byKey(const ValueKey('status_bill_B')), findsNothing);
      expect(find.byTooltip('Edit'), findsNothing);
      expect(find.byTooltip('Delete'), findsNothing);
      expect(find.byTooltip('Cancel bill'), findsNothing);
      await tester.runAsync(() => auth.login(admin.phone, admin.password));
      p.setCurrentUser(admin);
      await tester.pumpAndSettle();
      expect(find.byTooltip('Edit'), findsOneWidget);
      expect(find.byTooltip('Delete'), findsOneWidget);
      expect(find.text('Delivered on'), findsOneWidget);
      expect(tester.getSize(find.byKey(const ValueKey('status_bill_A'))).height, 68);
      // Compact screens retain the table and scroll horizontally to all actions.
      tester.view.physicalSize = const Size(600, 900);
      await tester.pumpAndSettle();
      final horizontal = find.byWidgetPredicate((w) => w is SingleChildScrollView && w.scrollDirection == Axis.horizontal);
      await tester.drag(horizontal, const Offset(-1000, 0));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Delete').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      firm.dispose();
      auth.dispose();
    },
  );
  testWidgets(
    'all saved vehicles are selectable and reassignment saves the chosen vehicle',
    (tester) async {
      await tester.runAsync(() async {
        await setup();
      });
      final auth = AuthProvider();
      await tester.runAsync(auth.initialize);
      final firm = ValueNotifier('Purva Enterprises');
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: p),
            ChangeNotifierProvider.value(value: auth),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: ErpDeliveryStatusPanel(
                firmNotifier: firm,
                onEdit: (_) async {},
                onCancel: (_) async {},
                onDelete: (_) async {},
                onSendToTally: (_) async {},
              ),
            ),
          ),
        ),
      );
      await tester.tap(
        find.descendant(
          of: find.byKey(const ValueKey('status_bill_B')),
          matching: find.byType(Checkbox),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('status_assign')));
      await tester.pump(const Duration(milliseconds: 350));
      await tester.tap(find.byKey(const ValueKey('status_assign_vehicle')));
      await tester.pump(const Duration(milliseconds: 350));
      for (final vehicle in p.vehicles) {
        expect(find.text(vehicle), findsWidgets);
      }
      await tester.tap(find.text('MH 14 KA 2059').last);
      await tester.pump(const Duration(milliseconds: 350));
      await tester.runAsync(() async {
        await tester.tap(find.widgetWithText(FilledButton, 'Assign'));
        await Future<void>.delayed(const Duration(milliseconds: 200));
      });
      await tester.pumpAndSettle();
      expect(p.getDispatchForBill('B')!.vehicleNo, 'MH 14 KA 2059');
      expect(p.getDispatchForBill('A')!.vehicleNo, 'MH 14 1');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      firm.dispose();
      auth.dispose();
    },
  );
  testWidgets(
    'date range includes both endpoints and clears without changing bills',
    (tester) async {
      await tester.runAsync(() async {
        await setup();
      });
      final auth = AuthProvider();
      await tester.runAsync(auth.initialize);
      final firm = ValueNotifier('Purva Enterprises');
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: p),
            ChangeNotifierProvider.value(value: auth),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: ErpDeliveryStatusPanel(
                firmNotifier: firm,
                onEdit: (_) async {},
                onCancel: (_) async {},
                onDelete: (_) async {},
                onSendToTally: (_) async {},
              ),
            ),
          ),
        ),
      );
      Future<void> range(String from, String to) async {
        await tester.tap(find.byKey(const ValueKey('status_date_range')));
        await tester.pumpAndSettle();
        final fields = find.descendant(
          of: find.byType(DateRangePickerDialog),
          matching: find.byType(TextField),
        );
        await tester.enterText(fields.at(0), from);
        await tester.enterText(fields.at(1), to);
        await tester.tap(find.text('OK').last);
        await tester.pumpAndSettle();
      }

      await range('01/01/2027', '01/01/2027');
      expect(find.byKey(const ValueKey('status_bill_A')), findsOneWidget);
      expect(find.byKey(const ValueKey('status_bill_B')), findsOneWidget);
      await range('01/02/2027', '01/03/2027');
      expect(find.byKey(const ValueKey('status_bill_A')), findsNothing);
      await tester.tap(find.text('All dates'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('status_bill_A')), findsOneWidget);
      expect(p.salesBills.length, 2);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      firm.dispose();
      auth.dispose();
    },
  );
  testWidgets(
    'phone report inbox is super admin only and opens delivered pending and cash detail',
    (tester) async {
      await tester.runAsync(() async {
        await setup(login: admin);
        await reportDelivered();
        await p.submitVehicleReport(
          date: day,
          vehicle: 'MH141',
          countedCash: 0,
        );
      });
      final auth = AuthProvider();
      await tester.runAsync(auth.initialize);
      p.setCurrentUser(admin);
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: p),
            ChangeNotifierProvider.value(value: auth),
          ],
          child: const MaterialApp(
            home: Scaffold(body: DeliveryReportAlerts()),
          ),
        ),
      );
      await tester.tap(find.byKey(const ValueKey('delivery_report_alerts')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Driver submitted the delivery report'));
      await tester.pumpAndSettle();
      expect(find.text('Submitted delivery report'), findsOneWidget);
      expect(find.textContaining('Expected cash:'), findsOneWidget);
      expect(find.textContaining('Pending delivery'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      auth.dispose();
    },
  );

  test(
    'driver dispatched Delivery Bills clear automatically after 9:00 PM and return to ERP dispatch',
    () async {
      await setup();
      // Legacy dispatch from yesterday morning (no explicit expiresAt field).
      final wallNow = DateTime.now();
      final futureDay = DateTime(wallNow.year, wallNow.month, wallNow.day + 2);
      final futureMorning = DateTime(
        futureDay.year,
        futureDay.month,
        futureDay.day,
        10,
        0,
      );
      final yesterdayDispatch = p.getDispatchForBill('B')!.copyWith(
        assignedAt: DateTime(2027, 1, 1, 10, 0),
        dispatchDate: DateTime(2027, 1, 1),
        clearExpiresAt: true,
      );
      final morningDispatch = DeliveryDispatchModel(
        pendingBillId: 'A',
        salesBillId: 'sA',
        billNumber: 'B-A',
        businessName: 'Purva Enterprises',
        shopId: 'shop1',
        shopName: 'Shop',
        routeId: 'r1',
        routeName: 'Route',
        billDate: futureDay,
        dispatchDate: futureDay,
        driverId: driver.id,
        driverName: driver.plainName,
        vehicleNo: 'MH 14 1',
        assignedAt: futureMorning,
        expiresAt: DeliveryDispatchModel.computeEffective9PmExpiry(
          assignedAt: futureMorning,
          dispatchDate: futureDay,
        ),
      );
      await StorageService().saveDeliveryDispatches([
        morningDispatch,
        yesterdayDispatch,
      ]);
      final reloaded = CollectionProvider(autoInitialize: false);
      await reloaded.initialize();
      addTearDown(reloaded.dispose);
      reloaded.setCurrentUser(driver);

      // Before 9:00 PM on the active dispatch day: morning dispatch stays visible, yesterday's legacy dispatch is expired.
      final before9Pm = DateTime(
        futureDay.year,
        futureDay.month,
        futureDay.day,
        20,
        45,
      );
      expect(
        reloaded
            .getDispatchedBillsForDriver(driver, now: before9Pm)
            .map((b) => b.id)
            .toList(),
        ['A'],
      );
      expect(
        reloaded.getDispatchedShopsForDriver(driver, now: before9Pm).length,
        1,
      );

      // After 9:00 PM: both leave Driver Login and auto-return to pending_redelivery.
      final after9Pm = DateTime(
        futureDay.year,
        futureDay.month,
        futureDay.day,
        21,
        5,
      );
      expect(
        reloaded.getDispatchedBillsForDriver(driver, now: after9Pm),
        isEmpty,
      );
      expect(
        reloaded.getDispatchedShopsForDriver(driver, now: after9Pm),
        isEmpty,
      );

      final returnedCount = await reloaded.expireDueDispatchesIfNeeded(
        now: after9Pm,
      );
      expect(returnedCount, 2);
      expect(reloaded.getDispatchForBill('A')!.status, 'pending_redelivery');
      expect(reloaded.getDispatchForBill('B')!.status, 'pending_redelivery');

      // Assigning at/after 9:00 PM stays active until 9:00 PM the next night.
      final lateExpiry = DeliveryDispatchModel.computeEffective9PmExpiry(
        assignedAt: DateTime(2027, 1, 2, 21, 30),
        dispatchDate: DateTime(2027, 1, 2),
      );
      expect(lateExpiry, DateTime(2027, 1, 3, 21, 0, 0));
    },
  );
}
