import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:daily_collection_app/models/user_model.dart';
import 'package:daily_collection_app/providers/auth_provider.dart';
import 'package:daily_collection_app/providers/collection_provider.dart';
import 'package:daily_collection_app/screens/vehicle_team_report_screen.dart';
import 'package:daily_collection_app/services/supabase_service.dart';
import 'vehicle_team_reports_test.dart' as fixtures;
import 'package:daily_collection_app/widgets/erp_delivery_dispatch_panel.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late CollectionProvider p;
  late AuthProvider auth;
  final admin = fixtures.person('Admin', role: UserRole.superAdmin);
  Future<void> setup(UserModel user) async {
    SupabaseService.forceTestOffline = true;
    SharedPreferences.setMockInitialValues({
      'app_sample_data_initialized_v1': true,
      'forced_clean_transactions_v5': true,
      'app_users_cache_v1': jsonEncode([
        admin.toJson(),
        fixtures.person('A').toJson(),
        fixtures.person('B').toJson(),
      ]),
      'current_logged_in_user_id_v1': user.id,
    });
    auth = AuthProvider();
    await auth.initialize();
    p = CollectionProvider(autoInitialize: false);
    await p.initialize();
    await p.addPendingBill(fixtures.bill('A'));
    await p.addPendingBill(fixtures.bill('B'));
    await p.dispatchBillsToDriver(
      bills: [fixtures.bill('A'), fixtures.bill('B')],
      driver: fixtures.person('A'),
      secondDriver: fixtures.person('B'),
      vehicleNo: 'MH 14 1000',
      dispatchDate: fixtures.day,
    );
    for (final id in ['A', 'B']) {
      p.setCurrentUser(fixtures.person(id));
      await p.addCollection(
        fixtures.receipt(id, id, 500),
        syncPendingBill: false,
        sendAutoWhatsApp: false,
      );
      await p.submitVehicleReport(
        date: fixtures.day,
        vehicle: 'MH 14 1000',
        countedCash: 450,
      );
    }
    p.setCurrentUser(user);
  }

  Widget app(Widget home) => MultiProvider(
    providers: [
      ChangeNotifierProvider.value(value: p),
      ChangeNotifierProvider.value(value: auth),
    ],
    child: MaterialApp(home: home),
  );
  tearDown(() {
    p.dispose();
    auth.dispose();
    SupabaseService.forceTestOffline = null;
  });

  testWidgets('dispatch offers second driver and excludes the primary', (
    tester,
  ) async {
    await setup(admin);
    tester.view.physicalSize = const Size(1280, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      app(const Scaffold(body: ErpDeliveryDispatchPanel())),
    );
    final field = find.byKey(const ValueKey('disp_second_A_'));
    expect(field, findsOneWidget);
    final widget = tester.widget<DropdownButtonFormField<String>>(field);
    final dropdown = tester.widget<DropdownButton<String>>(
      find.descendant(of: field, matching: find.byType(DropdownButton<String>)),
    );
    expect(dropdown.items!.map((e) => e.value), ['', 'B']);
    expect(widget.initialValue, '');
    await tester.tap(field);
    await tester.pumpAndSettle();
    await tester.tap(find.text('B').last);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('disp_second_A_B')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'office must tick names, confirms equal shares and opens person totals',
    (tester) async {
      await setup(admin);
      tester.view.physicalSize = const Size(430, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        app(VehicleTeamReportScreen(initialDate: fixtures.day)),
      );
      await tester.enterText(
        find.byKey(const ValueKey('vehicle_actual_cash')),
        '900',
      );
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('save_vehicle_report')), 120,
        scrollable: find.descendant(of: find.byType(ListView).first, matching: find.byType(Scrollable)).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('save_vehicle_report')));
      await tester.pumpAndSettle();
      expect(
        find.text('Tick the people responsible for the cash shortage.'),
        findsOneWidget,
      );
      expect(p.vehicleSettlement(fixtures.day, 'MH141000'), isNull);
      for (final id in ['A', 'B']) {
        final box = find.byKey(ValueKey('shortage_person_$id'));
        await tester.ensureVisible(box);
        await tester.tap(box);
        await tester.pump();
      }
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('save_vehicle_report')), 120,
        scrollable: find.descendant(of: find.byType(ListView).first, matching: find.byType(Scrollable)).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('save_vehicle_report')));
      await tester.pumpAndSettle();
      expect(find.text('Confirm vehicle cash'), findsOneWidget);
      await tester.tap(find.text('Confirm'));
      await tester.pumpAndSettle();
      expect(
        p.vehicleSettlement(fixtures.day, 'MH141000')!.shortageSharesPaise,
        {'A': 5000, 'B': 5000},
      );
      await tester.tap(find.byTooltip('Person shortage totals'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Total shortage assigned:'), findsOneWidget);
      expect(find.text('MH 14 1000'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'driver edits own vehicle report, invalid amount does not crash',
    (tester) async {
      await setup(fixtures.person('B'));
      await tester.pumpWidget(
        app(VehicleTeamReportScreen(initialDate: fixtures.day)),
      );
      expect(find.text('Submit vehicle report'), findsOneWidget);
      expect(find.byKey(const ValueKey('vehicle_delivery_summary')), findsOneWidget);
      expect(find.text('Pending delivery: 2'), findsOneWidget);
      expect(find.text('Report submitted. Pending deliveries are with office for reassignment.'), findsOneWidget);
      expect(find.textContaining('Your system cash:'), findsOneWidget);
      expect(find.byKey(const ValueKey('vehicle_cash_counter_card')), findsOneWidget);
      final input = find.byKey(const ValueKey('vehicle_actual_cash'));
      await tester.enterText(input, 'Infinity');
      await tester.pump();
      expect(tester.takeException(), isNull);
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('save_vehicle_report')), 120,
        scrollable: find.descendant(of: find.byType(ListView).first, matching: find.byType(Scrollable)).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('save_vehicle_report')));
      await tester.pump();
      expect(find.text('Enter the cash amount, zero or more.'), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('vehicle_note_input_100')),
        '4',
      );
      await tester.enterText(
        find.byKey(const ValueKey('vehicle_note_input_50')),
        '1',
      );
      await tester.enterText(
        find.byKey(const ValueKey('vehicle_coins_input')),
        '25',
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(
        find.byKey(const ValueKey('vehicle_actual_cash'), skipOffstage: false),
      );
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(input).controller!.text,
        '475',
      );
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('save_vehicle_report')), 120,
        scrollable: find.descendant(of: find.byType(ListView).first, matching: find.byType(Scrollable)).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('save_vehicle_report')));
      await tester.pumpAndSettle();
      // Driver vehicle submission asks 2 times.
      expect(find.byKey(const ValueKey('driver_report_confirm_1')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('driver_report_confirm_1_next')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('driver_report_confirm_2')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('driver_report_confirm_2_submit')));
      await tester.pumpAndSettle();
      expect(p.vehicleReports(fixtures.day, 'MH141000').length, 2);
      final saved = p
          .vehicleReports(fixtures.day, 'MH141000')
          .singleWhere((h) => h.collectorId == 'B');
      expect(saved.totalCounted, 475);
      expect(saved.count100, 4);
      expect(saved.count50, 1);
      expect(saved.coinsAmount, 25);
      expect(tester.takeException(), isNull);
    },
  );
}
