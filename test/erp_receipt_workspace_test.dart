import 'package:daily_collection_app/models/collection_model.dart';
import 'package:daily_collection_app/models/pending_bill_model.dart';
import 'package:daily_collection_app/providers/auth_provider.dart';
import 'package:daily_collection_app/providers/collection_provider.dart';
import 'package:daily_collection_app/services/supabase_service.dart';
import 'package:daily_collection_app/utils/theme.dart';
import 'package:daily_collection_app/widgets/desktop_keyboard_workspace.dart';
import 'package:daily_collection_app/widgets/erp_receipt_collection_panel.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'erp_receipt_collection_selection_test.dart' show TestReceiptAuth, admin;

void main() {
  late CollectionProvider provider;
  late TestReceiptAuth auth;
  late ValueNotifier<String> firm;

  setUp(() async {
    SupabaseService.forceTestOffline = true;
    SharedPreferences.setMockInitialValues({
      'app_sample_data_initialized_v1': true,
      'forced_clean_transactions_v5': true,
    });
    provider = CollectionProvider(autoInitialize: false);
    await provider.initialize();
    provider.setCurrentUser(admin);
    auth = TestReceiptAuth();
    firm = ValueNotifier('Purva Enterprises');
    final route = await provider.addRoute(name: 'Chakan');
    for (var i = 1; i <= 4; i++) {
      final shop = await provider.addShop(
        name: 'Outlet $i',
        address: 'Main',
        mobileNumber: '900000000$i',
        routeId: route.id,
        routeName: route.name,
      );
      await provider.addPendingBill(
        PendingBillModel(
          id: 'bill-$i',
          businessName: i == 4 ? 'Manas Sales' : 'Purva Enterprises',
          shopId: shop.id,
          shopName: 'Outlet $i',
          routeId: route.id,
          routeName: 'Chakan',
          billNumber: 'P-00$i',
          totalAmount: 1000,
          invoiceDate: DateTime(2026, 12, 25 + i, 23, 59),
          deliveryDate: DateTime(2026, 12, 25 + i),
        ),
      );
    }
    // One partial, one paid, one untouched pending bill, one other-firm bill.
    for (var i = 1; i <= 2; i++) {
      final amount = i == 1 ? 200.0 : 1000.0;
      await provider.recordPaymentForBills(
        receiptId: 'receipt-$i',
        receivingFirm: 'Purva Enterprises',
        allocations: {'bill-$i': amount},
        amount: amount,
        paymentMode: PaymentMode.cash,
        collectionDate: DateTime(2026, 12, 28 + i, 23, 59),
      );
    }
  });
  tearDown(() {
    provider.dispose();
    auth.dispose();
    firm.dispose();
    SupabaseService.forceTestOffline = null;
  });

  Future<void> mount(WidgetTester tester, {double width = 1400}) async {
    tester.view.physicalSize = Size(width, 950);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<CollectionProvider>.value(value: provider),
          ChangeNotifierProvider<AuthProvider>.value(value: auth),
        ],
        child: MaterialApp(
          theme: AppTheme.lightTheme,
          builder: (_, child) => DesktopKeyboardWorkspace(child: child!),
          home: Scaffold(body: ErpReceiptCollectionPanel(firmNotifier: firm)),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> key(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(key);
    await tester.pumpAndSettle();
  }

  Future<void> range(
    WidgetTester tester,
    String button,
    String from,
    String to,
  ) async {
    await tester.tap(find.byKey(ValueKey(button)));
    await tester.pumpAndSettle();
    final fields = find.descendant(
      of: find.byType(DateRangePickerDialog),
      matching: find.byType(TextField),
    );
    expect(fields, findsNWidgets(2));
    await tester.enterText(fields.at(0), from);
    await tester.enterText(fields.at(1), to);
    await tester.tap(find.text('OK').last);
    await tester.pumpAndSettle();
    expect(find.byType(DateRangePickerDialog), findsNothing);
  }

  testWidgets(
    'pending default hides inline editor and paid/other-firm search results',
    (tester) async {
      await mount(tester);
      expect(
        tester
            .widget<ChoiceChip>(
              find.byKey(const ValueKey('erp_receipt_pending_tab')),
            )
            .selected,
        isTrue,
      );
      expect(find.text('Update & Save Receipt'), findsNothing);
      expect(
        find.byKey(const ValueKey('erp_receipt_bill_bill-1')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('erp_receipt_bill_bill-3')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('erp_receipt_bill_bill-2')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('erp_receipt_bill_bill-4')),
        findsNothing,
      );
      await tester.enterText(
        find.byKey(const ValueKey('erp_receipt_search')),
        'P-002',
      );
      await key(tester, LogicalKeyboardKey.enter);
      expect(
        find.byKey(const ValueKey('receipt_voucher_window')),
        findsNothing,
      );
      await tester.enterText(
        find.byKey(const ValueKey('erp_receipt_search')),
        'P-001',
      );
      await key(tester, LogicalKeyboardKey.enter);
      expect(
        find.byKey(const ValueKey('receipt_voucher_window')),
        findsOneWidget,
      );
      expect(
        tester
            .widget<TextField>(
              find.byKey(const ValueKey('receipt_wizard_amount_field')),
            )
            .controller!
            .text,
        '800',
      );
      expect(find.text('Outlet 1\nInvoice #P-001'), findsOneWidget);
      final size = tester.getSize(
        find.byKey(const ValueKey('receipt_voucher_window')),
      );
      expect(size.width, greaterThan(1000));
      expect(size.height, greaterThan(700));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'keyboard search selects new invoice instead of previous selection and saves once',
    (tester) async {
      await mount(tester);
      await tester.tap(find.byKey(const ValueKey('erp_receipt_bill_bill-3')));
      await tester.enterText(
        find.byKey(const ValueKey('erp_receipt_search')),
        'P-001',
      );
      await key(tester, LogicalKeyboardKey.enter);
      // Bill -> date -> amount -> payment mode -> narration -> review -> save.
      await key(tester, LogicalKeyboardKey.enter);
      await key(tester, LogicalKeyboardKey.enter);
      await tester.enterText(
        find.byKey(const ValueKey('receipt_wizard_amount_field')),
        '300',
      );
      await key(tester, LogicalKeyboardKey.enter);
      await key(tester, LogicalKeyboardKey.enter);
      await tester.enterText(
        find.byKey(const ValueKey('receipt_wizard_note_field')),
        'Keyboard receipt',
      );
      await key(tester, LogicalKeyboardKey.enter);
      expect(find.text('Accept Receipt Voucher?'), findsOneWidget);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyS);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      expect(find.text('Accept Receipt Voucher?'), findsOneWidget);
      await key(tester, LogicalKeyboardKey.enter);
      expect(
        find.byKey(const ValueKey('receipt_voucher_window')),
        findsNothing,
      );
      await tester.runAsync(() async {
        for (var i = 0; i < 40 && provider.collections.length == 2; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
      });
      await tester.pumpAndSettle();
      expect(
        provider.collections.length,
        3,
        reason: tester
            .widgetList<Text>(find.byType(Text))
            .map((t) => t.data)
            .join(' | '),
      );
      expect(
        provider.allPendingBills.firstWhere((b) => b.id == 'bill-1').balanceDue,
        500,
      );
      expect(
        provider.allPendingBills.firstWhere((b) => b.id == 'bill-3').balanceDue,
        1000,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'pending and recorded ranges are inclusive and remain independent',
    (tester) async {
      await mount(tester);
      await range(
        tester,
        'receipt_pending_date_range',
        '12/26/2026',
        '12/26/2026',
      );
      expect(
        find.byKey(const ValueKey('erp_receipt_bill_bill-1')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('erp_receipt_bill_bill-3')),
        findsNothing,
      );
      await tester.tap(
        find.byKey(const ValueKey('erp_receipt_register_toggle_btn')),
      );
      await tester.pumpAndSettle();
      await range(
        tester,
        'receipt_recorded_date_range',
        '12/29/2026',
        '12/29/2026',
      );
      expect(
        find.byKey(const ValueKey('receipt_register_select_receipt-1')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('receipt_register_select_receipt-2')),
        findsNothing,
      );
      await range(
        tester,
        'receipt_recorded_date_range',
        '12/29/2026',
        '12/30/2026',
      );
      expect(
        find.byKey(const ValueKey('receipt_register_select_receipt-1')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('receipt_register_select_receipt-2')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('erp_receipt_pending_tab')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('erp_receipt_bill_bill-3')),
        findsNothing,
      );
      await tester.tap(find.byKey(const ValueKey('receipt_all_dates')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('erp_receipt_bill_bill-3')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('narrow receipt window scrolls without overflow', (tester) async {
    await mount(tester, width: 390);
    await tester.enterText(
      find.byKey(const ValueKey('erp_receipt_search')),
      'P-001',
    );
    await key(tester, LogicalKeyboardKey.enter);
    final save = find.byKey(const ValueKey('receipt_wizard_accept_btn'));
    await tester.ensureVisible(save);
    await tester.pumpAndSettle();
    expect(save.hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
