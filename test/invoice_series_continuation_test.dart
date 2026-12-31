import 'dart:async';
import 'package:daily_collection_app/models/user_model.dart';
import 'package:daily_collection_app/widgets/tally_voucher_widgets.dart';
import 'package:flutter/services.dart';
import 'package:daily_collection_app/models/erp_billing_models.dart';
import 'package:daily_collection_app/models/erp_settings_model.dart';
import 'package:daily_collection_app/models/pending_bill_model.dart';
import 'package:daily_collection_app/providers/collection_provider.dart';
import 'package:daily_collection_app/providers/auth_provider.dart';
import 'package:daily_collection_app/screens/erp_settings_screen.dart';
import 'package:daily_collection_app/services/supabase_service.dart';
import 'package:daily_collection_app/utils/firm_details.dart';
import 'package:daily_collection_app/widgets/erp_sales_invoice_builder.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'erp_receipt_collection_selection_test.dart' show admin, TestReceiptAuth;

class InvoiceSalesmanAuth extends TestReceiptAuth {
  @override
  List<UserModel> get users => [
    UserModel(id: 'sales-person', name: 'Akash', phone: '9000000033', password: 'test', role: UserRole.salesman),
    UserModel(id: 'billing-login', name: 'Billing 2', phone: '9000000044', password: 'test', role: UserRole.office),
  ];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late CollectionProvider provider;
  setUp(() async {
    SupabaseService.forceTestOffline = true;
    SharedPreferences.setMockInitialValues({
      'app_sample_data_initialized_v1': true,
      'forced_clean_transactions_v5': true,
    });
    provider = CollectionProvider(autoInitialize: false);
    await provider.initialize();
    provider.setCurrentUser(admin);
  });
  tearDown(() {
    provider.dispose();
    SupabaseService.forceTestOffline = null;
  });

  testWidgets('both firms have keyboard salesman choice and blank reservation', (tester) async {
    tester.view.physicalSize = const Size(1600, 1050);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final auth = InvoiceSalesmanAuth();
    final firm = ValueNotifier<String>('Purva Enterprises');
    final saved = Completer<SalesBillModel>();
    addTearDown(auth.dispose);
    addTearDown(firm.dispose);
    await tester.pumpWidget(MultiProvider(providers: [
      ChangeNotifierProvider.value(value:provider),
      ChangeNotifierProvider<AuthProvider>.value(value:auth),
    ], child: MaterialApp(home:Scaffold(body: ErpSalesInvoiceBuilder(firmNotifier:firm, onBillSaved:saved.complete)))));
    await tester.pumpAndSettle();
    for (final company in ['Purva Enterprises', 'Manas Sales']) {
      firm.value = company;
      await tester.pumpAndSettle();
      final dropdown = find.byWidgetPredicate((w) => w is TallyKeyboardDropdown<String> && w.labelText == 'Salesman');
      final control = tester.widget<TallyKeyboardDropdown<String>>(dropdown);
      expect(control.items, contains('Akash'));
      expect(control.items, isNot(contains('Billing 2')));
      control.focusNode.requestFocus();
      await tester.pump();
      if (control.value != 'Akash') await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(tester.widget<TallyKeyboardDropdown<String>>(dropdown).value, 'Akash');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
    }
    await tester.tap(find.byKey(const ValueKey('reserve_blank_invoice')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Reserve number'));
    // The provider commit crosses real I/O and the widget's fake clock.
    for (var i = 0; i < 100 && !saved.isCompleted; i++) {
      await tester.pump(const Duration(milliseconds:20));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds:10)));
    }
    expect(saved.isCompleted, isTrue);
    await tester.pumpAndSettle();
    expect(provider.salesBills.single.status, 'Reserved');
    expect(provider.salesBills.single.firm, 'Manas Sales');
    expect(provider.salesBills.single.items, isEmpty);
    expect(provider.allPendingBills, isEmpty);
    expect(tester.takeException(), isNull);
  });

  Future<void> configure() => provider.updateErpSettings(
    provider.erpSettings.copyWith(
      salesSeries: {
        'purva': InvoiceSeriesConfig.continueAfter('P262700123'),
        'manas': InvoiceSeriesConfig.continueAfter('M262707334'),
      },
    ),
  );

  Future<void> pending(String firm, String number) => provider.addPendingBill(
    PendingBillModel(
      id: '$firm-$number',
      businessName: firm,
      shopId: 's',
      shopName: 'Test shop',
      routeId: 'r',
      routeName: 'Test route',
      billNumber: number,
      totalAmount: 100,
      invoiceDate: DateTime.now(),
      deliveryDate: DateTime.now(),
    ),
  );

  test(
    'startingFrom starts at exact supplied bill and continueAfter starts at next bill',
    () {
      final startExact = InvoiceSeriesConfig.startingFrom(' P262707133 ');
      expect(startExact.preview(DateTime(2026, 12)), 'P262707133');
      expect(startExact.preview(DateTime(2027, 4)), 'P262707133');

      final series = InvoiceSeriesConfig.continueAfter(' M262707334 ');
      expect(series.preview(DateTime(2026, 12)), 'M262707335');
      expect(series.preview(DateTime(2027, 4)), 'M262707335');
      expect(
        InvoiceSeriesConfig.fromJson(series.toJson()).preview(),
        'M262707335',
      );
      expect(InvoiceSeriesConfig.continueAfter('P000099').preview(), 'P000100');
      expect(InvoiceSeriesConfig.continueAfter('M999').preview(), 'M1000');
      for (final value in ['', 'MANAS', 'M 123', 'M1234567890123']) {
        expect(
          () => InvoiceSeriesConfig.continueAfter(value),
          throwsFormatException,
        );
      }
    },
  );

  test('period parsing excludes date digits and unrelated prefixes', () {
    const monthly = InvoiceSeriesConfig(prefix: 'PE', separator: '');
    expect(monthly.numberFrom('PE2612007', date: DateTime(2026, 12)), 7);
    expect(monthly.numberFrom('PE2611007', date: DateTime(2026, 12)), isNull);
    expect(monthly.numberFrom('MS2612007'), isNull);
    expect(monthly.numberFrom('PE2611007'), 7);
  });

  test(
    'firms count separately and imported pending invoices are skipped',
    () async {
      await configure();
      await pending('Purva Enterprises', 'P262799999');
      await pending('Manas Sales', 'M262707335');
      await pending('Manas Sales', 'OLD-9999999999');
      expect(
        provider.generateNextSalesInvoiceNumber('Manas Sales'),
        'M262707336',
      );
      expect(
        provider.generateNextSalesInvoiceNumber('Manas Sales', offset: 1),
        'M262707337',
      );
      expect(
        provider.generateNextSalesInvoiceNumber('Purva Enterprises'),
        'P262800000',
      );
      await provider.advanceSalesInvoiceSeries('Manas Sales', 'OLD-9999999999');
      expect(
        provider.erpSettings.seriesFor('Manas Sales').preview(),
        'M262707335',
      );
    },
  );

  test(
    'saving advances once, survives reload, and does not advance other firm',
    () async {
      await configure();
      final bill = SalesBillModel(
        id: 'numbering-bill',
        billNumber: 'M262707335',
        firm: 'Manas Sales',
        routeId: 'r',
        routeName: 'Route',
        shopId: 's',
        shopName: 'Shop',
        billDate: DateTime.now(),
        items: const [],
        subtotal: 0,
        totalGst: 0,
        grandTotal: 0,
        pendingBillId: 'numbering-pending',
      );
      await provider.createSalesBill(bill, deductStock: false);
      await provider.createSalesBill(bill, deductStock: false);
      expect(provider.salesBills.length, 1);
      expect(
        provider.generateNextSalesInvoiceNumber('Manas Sales'),
        'M262707336',
      );
      expect(
        provider.generateNextSalesInvoiceNumber('Purva Enterprises'),
        'P262700124',
      );
      final restored = CollectionProvider(autoInitialize: false);
      await restored.initialize();
      expect(
        restored.generateNextSalesInvoiceNumber('Manas Sales'),
        'M262707336',
      );
      restored.dispose();
    },
  );

  testWidgets(
    'open sales draft refreshes numbering and disallows manual numbers',
    (tester) async {
      tester.view.physicalSize = const Size(1400, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final auth = TestReceiptAuth();
      addTearDown(auth.dispose);
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: provider),
            ChangeNotifierProvider<AuthProvider>.value(value: auth),
          ],
          child: const MaterialApp(
            home: Scaffold(body: ErpSalesInvoiceBuilder()),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await configure();
      await tester.pumpAndSettle();
      final billField = find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.labelText == 'Bill No · Auto',
      );
      expect(
        tester.widget<TextField>(billField).controller!.text,
        'P262700124',
      );
      expect(tester.widget<TextField>(billField).readOnly, isTrue);
      await provider.advanceSalesInvoiceSeries(
        'Purva Enterprises',
        'P262700150',
      );
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(billField).controller!.text, 'P262700151');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('both firms show Next bill start from columns and save from settings', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: provider,
        child: const MaterialApp(home: ErpSettingsScreen()),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('INVOICE SERIES'));
    await tester.pumpAndSettle();

    expect(find.text('PURVA ENTERPRISES'), findsOneWidget);
    expect(find.text('MANAS SALES'), findsOneWidget);
    expect(find.text('NEXT BILL START FROM'), findsNWidgets(2));
    expect(find.text('Continue from last invoice'), findsNothing);
    expect(find.text('DATE PART IN THE NUMBER'), findsNothing);

    await tester.enterText(
      find.byKey(const ValueKey('next_bill_start_purva')),
      'P262700124',
    );
    await tester.enterText(
      find.byKey(const ValueKey('next_bill_start_manas')),
      'M262707335',
    );
    await tester.pumpAndSettle();

    expect(find.text('Next bill:  P262700124'), findsOneWidget);
    expect(find.text('Next bill:  M262707335'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('erp_settings_save_btn')));
    await tester.pumpAndSettle();
    expect(
      provider.generateNextSalesInvoiceNumber('Purva Enterprises'),
      'P262700124',
    );
    expect(
      provider.generateNextSalesInvoiceNumber('Manas Sales'),
      'M262707335',
    );
    expect(tester.takeException(), isNull);
  });

  test(
    'ignores wider typo and legacy short bills when computing next series number',
    () async {
      const purva9 = InvoiceSeriesConfig(
        prefix: 'P',
        separator: '',
        periodToken: InvoicePeriodToken.none,
        nextNumber: 262707122,
        numberPadding: 9,
        restartEachPeriod: false,
      );
      await provider.updateErpSettings(
        provider.erpSettings.copyWith(
          salesSeries: {
            ...provider.erpSettings.salesSeries,
            'purva': purva9,
          },
        ),
      );
      // 10-digit typo P2262706939 (extra leading '2') and legacy 4-digit P6940
      // must not hijack a 9-digit series set to P262707122.
      await pending('Purva Enterprises', 'P2262706939');
      await pending('Purva Enterprises', 'P6940');
      await pending('Purva Enterprises', 'P262707100');
      expect(
        provider.generateNextSalesInvoiceNumber(
          'Purva Enterprises',
          seriesOverride: purva9,
        ),
        'P262707122',
      );
      expect(
        provider.generateNextSalesInvoiceNumber('Purva Enterprises'),
        'P262707122',
      );

      // Saving a mismatched-width invoice number must not corrupt nextNumber.
      await provider.advanceSalesInvoiceSeries(
        'Purva Enterprises',
        'P2262706939',
      );
      expect(
        provider.erpSettings.seriesFor('Purva Enterprises').nextNumber,
        262707122,
      );

      // Exact configured-number collision still advances by 1 cleanly.
      await pending('Purva Enterprises', 'P262707122');
      expect(
        provider.generateNextSalesInvoiceNumber('Purva Enterprises'),
        'P262707123',
      );
    },
  );

  testWidgets(
    'ERP Settings Next bill preview honors P + 9-digit Next number 262707122 despite P2262706939 in DB',
    (tester) async {
      tester.view.physicalSize = const Size(1400, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await provider.updateErpSettings(
        provider.erpSettings.copyWith(
          salesSeries: {
            ...provider.erpSettings.salesSeries,
            'purva': const InvoiceSeriesConfig(
              prefix: 'P',
              separator: '',
              periodToken: InvoicePeriodToken.none,
              nextNumber: 2262706940,
              numberPadding: 9,
              restartEachPeriod: false,
            ),
          },
        ),
      );
      await pending('Purva Enterprises', 'P2262706939');
      await pending('Purva Enterprises', 'P262707100');

      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: provider,
          child: const MaterialApp(home: ErpSettingsScreen()),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('INVOICE SERIES'));
      await tester.pumpAndSettle();

      final purvaStartField = find.byKey(
        const ValueKey('next_bill_start_purva'),
      );
      expect(purvaStartField, findsOneWidget);
      await tester.enterText(purvaStartField, 'P262707122');
      await tester.pumpAndSettle();

      expect(find.text('Next bill:  P262707122'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('erp_settings_save_btn')));
      await tester.pumpAndSettle();
      expect(
        provider.generateNextSalesInvoiceNumber('Purva Enterprises'),
        'P262707122',
      );
      expect(tester.takeException(), isNull);
    },
  );

  test(
    'Purva & Manas mobile is +91 84596 71694 and legacy profile + settings JSON migrate cleanly',
    () {
      expect(
        FirmDetailsHelper.getInfo('Purva Enterprises').mobileNumber,
        '+91 84596 71694',
      );
      expect(
        FirmDetailsHelper.getInfo('Manas Sales').mobileNumber,
        '+91 84596 71694',
      );
      expect(
        FirmDetailsHelper.getInfo(
          'Manas Sales',
          bankHint: 'Current A/c',
        ).mobileNumber,
        '+91 84596 71694',
      );

      final migratedProfile = FirmBillProfile.fromJson({
        'id': 'manas_cc',
        'mobile': '+91 93098 62465',
      });
      expect(migratedProfile.mobile, '+91 84596 71694');

      final roundTripped = ErpSettings.fromJson({
        ...ErpSettings.defaults.toJson(),
        'salesSeries': {
          'purva': InvoiceSeriesConfig.startingFrom('P262707500').toJson(),
          'manas': InvoiceSeriesConfig.startingFrom('M262707900').toJson(),
        },
      });
      expect(
        roundTripped.seriesFor('Purva Enterprises').preview(),
        'P262707500',
      );
      expect(roundTripped.seriesFor('Manas Sales').preview(), 'M262707900');
    },
  );
}
