import 'package:daily_collection_app/providers/auth_provider.dart';
import 'package:daily_collection_app/models/pending_bill_model.dart';
import 'package:daily_collection_app/providers/collection_provider.dart';
import 'package:daily_collection_app/screens/office_billing_hub_screen.dart';
import 'package:daily_collection_app/services/supabase_service.dart';
import 'package:daily_collection_app/utils/theme.dart';
import 'package:daily_collection_app/widgets/desktop_keyboard_workspace.dart';
import 'package:daily_collection_app/widgets/erp_accounting_panel.dart';
import 'package:daily_collection_app/widgets/erp_receipt_collection_panel.dart';
import 'package:daily_collection_app/widgets/erp_receipt_register.dart';
import 'package:daily_collection_app/widgets/tally_creation_chrome.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'desktop_keyboard_workspace_test.dart' show shortcut;
import 'erp_receipt_collection_selection_test.dart' show TestReceiptAuth, admin;
import 'erp_receipt_register_test.dart' show receipt;

void main() {
  late CollectionProvider provider;
  late TestReceiptAuth auth;
  setUp(() async {
    SupabaseService.forceTestOffline = true;
    SharedPreferences.setMockInitialValues({
      'app_sample_data_initialized_v1': true,
      'forced_clean_transactions_v5': true,
    });
    provider = CollectionProvider(autoInitialize: false);
    await provider.initialize();
    provider.setCurrentUser(admin);
    await provider.addPendingBill(
      PendingBillModel(
        id: 'keyboard-bill',
        businessName: 'Purva Enterprises',
        shopId: 'keyboard-shop',
        shopName: 'Keyboard outlet',
        routeId: 'keyboard-route',
        routeName: 'Keyboard route',
        billNumber: 'KEY-001',
        totalAmount: 500,
        invoiceDate: DateTime.now(),
        deliveryDate: DateTime.now(),
      ),
    );
    auth = TestReceiptAuth();
  });
  tearDown(() {
    auth.dispose();
    provider.dispose();
    SupabaseService.forceTestOffline = null;
  });

  Future<void> mount(WidgetTester tester, Widget child) async {
    tester.view.physicalSize = const Size(1400, 950);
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
          home: Scaffold(body: child),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> action(WidgetTester tester, String query) async {
    await shortcut(tester, LogicalKeyboardKey.keyK, ctrl: true);
    await tester.enterText(
      find
          .descendant(
            of: find.byType(Dialog).last,
            matching: find.byType(TextField),
          )
          .first,
      query,
    );
    await shortcut(tester, LogicalKeyboardKey.enter);
  }

  testWidgets('ERP workspace navigates via command search, F keys, and Esc', (
    tester,
  ) async {
    await mount(tester, const OfficeBillingHubScreen(isEmbedded: true));
    await action(tester, 'open receipt collection');
    expect(
      find.byType(ErpReceiptCollectionPanel).hitTestable(),
      findsOneWidget,
    );
    await shortcut(tester, LogicalKeyboardKey.keyN, ctrl: true);
    expect(
      find.byKey(const ValueKey('receipt_wizard_bill_search')),
      findsOneWidget,
    );
    // The first Escape dismisses the open bill suggestions, then the form.
    await shortcut(tester, LogicalKeyboardKey.escape);
    await shortcut(tester, LogicalKeyboardKey.escape);
    expect(
      find.byKey(const ValueKey('receipt_wizard_bill_search')),
      findsNothing,
    );
    await shortcut(tester, LogicalKeyboardKey.f7);
    expect(find.byType(ErpAccountingPanel).hitTestable(), findsOneWidget);
    await shortcut(tester, LogicalKeyboardKey.keyF, ctrl: true);
    final search = tester.widget<EditableText>(
      find.descendant(
        of: find.byKey(const ValueKey('accounting_search')),
        matching: find.byType(EditableText),
      ),
    );
    expect(search.focusNode.hasFocus, isTrue);
    await shortcut(tester, LogicalKeyboardKey.escape);
    expect(find.text('F8 : SALES MENU'), findsOneWidget);
    await shortcut(tester, LogicalKeyboardKey.f1);
    expect(find.text('Keyboard Shortcuts'), findsOneWidget);
    await shortcut(tester, LogicalKeyboardKey.escape);
    expect(find.text('Keyboard Shortcuts'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('receipt selection then send selected is keyboard accessible', (
    tester,
  ) async {
    var selected = <String>{};
    final sent = <Set<String>>[];
    await mount(
      tester,
      StatefulBuilder(
        builder: (_, update) => ErpReceiptRegister(
          receipts: [receipt('1')],
          selectedIds: selected,
          canSelect: true,
          busy: false,
          displayName: (s) => s,
          onSelectionChanged: (ids) => update(() => selected = ids),
          onSend: () => sent.add(Set.of(selected)),
          onOpen: (_) {},
          onPrint: (_) {},
          onAllDates: () {},
        ),
      ),
    );
    // Tab traversal activates the real checkbox; sending uses the real button.
    var rowFocused = false;
    for (var i = 0; i < 20 && !rowFocused; i++) {
      await shortcut(tester, LogicalKeyboardKey.tab);
      final focused = FocusManager.instance.primaryFocus?.context;
      final box = focused?.findAncestorWidgetOfExactType<Checkbox>();
      rowFocused = box?.key == const ValueKey('receipt_register_select_1');
    }
    expect(rowFocused, isTrue);
    await shortcut(tester, LogicalKeyboardKey.space);
    expect(selected, {'1'});
    await action(tester, 'send selected tally');
    expect(sent, [
      {'1'},
    ]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('receipt Esc retains edited amount and Ctrl+S opens one review', (
    tester,
  ) async {
    await mount(tester, const ErpReceiptCollectionPanel());
    await shortcut(tester, LogicalKeyboardKey.keyN, ctrl: true);
    final amount = find.byKey(const ValueKey('receipt_wizard_amount_field'));
    await tester.enterText(amount, '123');
    await shortcut(tester, LogicalKeyboardKey.escape);
    expect(find.text('Leave this entry?'), findsOneWidget);
    await shortcut(tester, LogicalKeyboardKey.escape);
    expect(tester.widget<TextField>(amount).controller!.text, '123');
    await shortcut(tester, LogicalKeyboardKey.keyS, ctrl: true);
    expect(find.text('Accept Receipt Voucher?'), findsOneWidget);
    await shortcut(tester, LogicalKeyboardKey.keyS, ctrl: true);
    expect(find.text('Accept Receipt Voucher?'), findsOneWidget);
    expect(provider.collections, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'master creation Esc confirms and Keep editing preserves the form',
    (tester) async {
      await mount(tester, const OfficeBillingHubScreen(isEmbedded: true));
      await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyP);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
      await tester.pumpAndSettle();
      expect(find.byType(TallyPrimeCreationShell), findsOneWidget);
      await shortcut(tester, LogicalKeyboardKey.escape);
      expect(find.text('Leave this entry?'), findsOneWidget);
      await shortcut(tester, LogicalKeyboardKey.escape);
      expect(find.text('Leave this entry?'), findsNothing);
      expect(find.byType(TallyPrimeCreationShell), findsOneWidget);
      await shortcut(tester, LogicalKeyboardKey.escape);
      await shortcut(tester, LogicalKeyboardKey.tab);
      await shortcut(tester, LogicalKeyboardKey.enter);
      expect(find.byType(TallyPrimeCreationShell), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
