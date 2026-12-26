import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:daily_collection_app/providers/collection_provider.dart';
import 'package:daily_collection_app/screens/multi_bill_payment_screen.dart';
import 'package:daily_collection_app/widgets/erp_accounting_panel.dart';
import 'package:daily_collection_app/services/supabase_service.dart';
import 'package:daily_collection_app/services/erp_accounting_report_service.dart';
import 'package:daily_collection_app/models/collection_model.dart';
import 'automatic_inter_firm_accounting_test.dart' as fixture;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late CollectionProvider p;
  setUp(() async {
    SupabaseService.forceTestOffline = true;
    SharedPreferences.setMockInitialValues({
      'app_sample_data_initialized_v1': true,
      'forced_clean_transactions_v5': true,
    });
    p = CollectionProvider(autoInitialize: false);
    await p.initialize();
    await p.addPendingBill(fixture.bill('P', fixture.purva, 2000));
    await p.addPendingBill(fixture.bill('M', fixture.manas, 4000));
  });
  tearDown(() => p.dispose());
  Future<void> open(WidgetTester tester, Widget page, Size size) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final fontFile = File('/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf');
    if (fontFile.existsSync()) {
      final loader = FontLoader('Roboto')
        ..addFont(
          Future.value(ByteData.sublistView(fontFile.readAsBytesSync())),
        );
      await loader.load();
    }
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: p,
        child: MaterialApp(
          theme: ThemeData(fontFamily: 'Roboto'),
          home: RepaintBoundary(key: const ValueKey('capture'), child: page),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> capture(WidgetTester tester, String name) async {
    await tester.runAsync(() async {
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(const ValueKey('capture')),
      );
      final image = await boundary.toImage();
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      await File('/tmp/$name.png').writeAsBytes(bytes!.buffer.asUint8List());
      image.dispose();
    });
  }

  testWidgets('report language toggles preserve ledger keys and GST filters', (
    tester,
  ) async {
    const nativeName = 'श्री किराणा';
    await tester.runAsync(() async {
      for (final type in BillingType.values) {
        final bill = fixture
            .bill(
              'language-${type.name}',
              fixture.purva,
              1500,
              type: type,
              shop: 'language-shop',
            )
            .copyWith(shopName: nativeName);
        await p.createSalesBill(fixture.sale(bill), deductStock: false);
      }
    });
    await open(
      tester,
      const Scaffold(body: ErpAccountingPanel()),
      const Size(1600, 1000),
    );
    final report = find.byKey(const ValueKey('accounting_report'));
    Future<void> select(String value) async {
      tester.widget<DropdownButtonFormField<String>>(report).onChanged!(value);
      await tester.pumpAndSettle();
    }

    await select('Receivables');
    expect(find.text(nativeName), findsNWidgets(2));
    final search = find.byKey(const ValueKey('accounting_search'));
    await tester.enterText(search, 'withoutgst shri');
    await tester.pumpAndSettle();
    expect(find.text('language-withoutGst'), findsOneWidget);
    expect(find.text('language-withGst'), findsNothing);
    await tester.enterText(search, 'हनुमान');
    await tester.pumpAndSettle();
    expect(find.text(nativeName), findsNothing);
    await tester.enterText(search, '');
    await tester.pumpAndSettle();
    await tester.runAsync(() => p.setPreferEnglishOutlets(true));
    await tester.pumpAndSettle();
    final englishName = p.formatBillingDisplay(nativeName);
    expect(englishName, isNot(nativeName));
    expect(find.text(nativeName), findsNothing);
    expect(find.text(englishName), findsNWidgets(2));
    final billingType = find.byKey(const ValueKey('accounting_billing_type'));
    tester.widget<DropdownButtonFormField<String>>(billingType).onChanged!(
      BillingType.withoutGst.name,
    );
    await tester.pumpAndSettle();
    expect(find.text('language-withoutGst'), findsOneWidget);
    expect(find.text('language-withGst'), findsNothing);
    await select('Party-wise sales');
    expect(find.text(englishName), findsOneWidget);
    await select('Ledger balances');
    await tester.tap(find.text(englishName));
    await tester.pumpAndSettle();
    final ledger = tester.widget<DropdownButton<String>>(
      find.descendant(
        of: find.byKey(const ValueKey('accounting_ledger_Purva Enterprises')),
        matching: find.byType(DropdownButton<String>),
      ),
    );
    expect(ledger.value, nativeName);
    expect(find.textContaining('1,500.00 Dr'), findsWidgets);
    await tester.runAsync(() => p.setPreferEnglishOutlets(false));
    await tester.pumpAndSettle();
    expect(find.textContaining(nativeName), findsWidgets);
    expect(
      p.salesBills
          .where((b) => b.shopId == 'language-shop')
          .every((b) => b.shopName == nativeName),
      isTrue,
    );
    expect(tester.takeException(), isNull);
  });

  for (final size in [const Size(1360, 960), const Size(390, 844)]) {
    testWidgets('accounting reports render and filter each firm at $size', (
      tester,
    ) async {
      await tester.runAsync(
        () => p.recordPaymentForBills(
          receivingFirm: fixture.purva,
          receiptId: 'screen',
          amount: 6000,
          allocations: {'P': 2000, 'M': 4000},
          paymentMode: PaymentMode.upi,
          bankName: 'Union Bank',
          collectionDate: fixture.paymentDate,
        ),
      );
      await open(tester, const Scaffold(body: ErpAccountingPanel()), size);
      expect(find.text('ACCOUNTING & REPORTS'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await capture(
        tester,
        size.width > 1000 ? 'accounting-desktop' : 'accounting-mobile',
      );
      final report = find.byKey(const ValueKey('accounting_report'));
      final choices = tester
          .widget<DropdownButton<String>>(
            find.descendant(
              of: report,
              matching: find.byType(DropdownButton<String>),
            ),
          )
          .items!
          .map((i) => i.value!)
          .toList();
      for (final choice in choices) {
        tester.widget<DropdownButtonFormField<String>>(report).onChanged!(
          choice,
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: choice);
      }
      final firm = find.byKey(
        const ValueKey('accounting_firm_Purva Enterprises'),
      );
      tester.widget<DropdownButtonFormField<String>>(firm).onChanged!(
        fixture.manas,
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(
        find.byKey(const ValueKey('accounting_firm_Manas Sales')),
        findsOneWidget,
      );
    });
  }
  testWidgets(
    'desktop multiple bill receipt uses two panes and saves automatic entries',
    (tester) async {
      await open(
        tester,
        const MultiBillPaymentScreen(initialShopId: 'v'),
        const Size(1360, 1000),
      );
      expect(find.text('Payment details'), findsOneWidget);
      for (final id in ['P', 'M']) {
        final key = find.byKey(ValueKey('select_bill_$id'));
        await tester.ensureVisible(key);
        await tester.tap(key);
        await tester.pumpAndSettle();
      }
      final mode = find.byKey(const ValueKey('multi_mode_upi'));
      await tester.ensureVisible(mode);
      await tester.tap(mode);
      await tester.pumpAndSettle();
      final right = find.byType(ListView).last;
      await tester.drag(right, const Offset(0, -550));
      await tester.pumpAndSettle();
      await capture(tester, 'multiple-bills-desktop');
      final save = find.byKey(const ValueKey('multi_payment_save'));
      await tester.scrollUntilVisible(
        save,
        250,
        scrollable: find
            .descendant(of: right, matching: find.byType(Scrollable))
            .first,
      );
      await tester.runAsync(() async {
        await tester.tap(save);
        for (var n = 0; n < 200; n++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
          if (p.collections.isNotEmpty &&
              !SupabaseService.localTransactionActive)
            break;
        }
      });
      await tester.pumpAndSettle();
      expect(p.collections.single.interFirmJournals.single.amount, 4000);
      expect(p.collections.single.businessName, fixture.purva);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('Purva partial bill can be received into Manas bank on mobile', (
    tester,
  ) async {
    await tester.runAsync(
      () => p.updatePendingBill(fixture.bill('P', fixture.purva, 5000)),
    );
    await open(
      tester,
      const MultiBillPaymentScreen(initialShopId: 'v'),
      const Size(390, 844),
    );
    final scroll = find.byType(Scrollable).first;
    Future<void> tapKey(String key) async {
      final target = find.byKey(ValueKey(key));
      await tester.scrollUntilVisible(target, 200, scrollable: scroll);
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    await tapKey('select_bill_P');
    await tapKey('partial_bill_P');
    await tester.enterText(
      find.byKey(const ValueKey('allocate_bill_P')),
      '2000',
    );
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    await tapKey('multi_mode_upi');
    final bank = find.byWidgetPredicate(
      (w) =>
          w is DropdownButtonFormField<String> &&
          w.key.toString().contains('multi_bank_options_'),
    );
    await tester.ensureVisible(bank);
    await tester.tap(bank);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Manas Sales • CC Bank').last);
    await tester.pumpAndSettle();
    expect(find.textContaining('Central Bank of India'), findsOneWidget);
    await tapKey('multi_show_qr');
    expect(find.text('Manas - UPI QR'), findsOneWidget);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    final save = find.byKey(const ValueKey('multi_payment_save'));
    await tester.scrollUntilVisible(save, 200, scrollable: scroll);
    await tester.runAsync(() async {
      await tester.tap(save);
      for (var n = 0; n < 200; n++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
        if (p.collections.isNotEmpty && !SupabaseService.localTransactionActive)
          break;
      }
    });
    await tester.pumpAndSettle();
    final receipt = p.collections.single;
    expect(receipt.businessName, fixture.manas);
    expect(receipt.bankName, 'CC Bank');
    expect(receipt.receivedAmount, 2000);
    expect(receipt.billAllocations.single.businessName, fixture.purva);
    expect(receipt.interFirmJournals.single.targetFirm, fixture.purva);
    expect(receipt.interFirmJournals.single.amount, 2000);
    expect(p.getPendingBillById('P')!.balanceDue, 3000);
    expect(p.getPendingBillById('M')!.balanceDue, 4000);
    final books = ErpAccountingReportService.build(
      sales: p.allPendingBills.map(fixture.sale).toList(),
      purchases: [],
      receipts: p.collections,
      pending: p.allPendingBills,
      masters: [],
      shops: [],
    );
    expect(books.issues, isEmpty);
    expect(
      books
          .balances(fixture.purva)
          .singleWhere((b) => b.name == 'V Mart')
          .closingPaise,
      300000,
    );
    expect(
      books
          .balances(fixture.manas)
          .singleWhere((b) => b.name == 'CC Bank')
          .closingPaise,
      200000,
    );
    expect(books.vouchers.every((v) => v.isBalanced), isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'mobile cash combines both firms without receiving firm dropdown',
    (tester) async {
      await open(
        tester,
        const MultiBillPaymentScreen(initialShopId: 'v'),
        const Size(390, 844),
      );
      final scroll = find.byType(Scrollable).first;
      for (final id in ['M', 'P']) {
        final bill = find.byKey(ValueKey('select_bill_$id'));
        await tester.scrollUntilVisible(bill, 200, scrollable: scroll);
        await tester.tap(bill);
        await tester.pumpAndSettle();
      }
      await tester.scrollUntilVisible(
        find.text('Payment details'),
        200,
        scrollable: scroll,
      );
      expect(find.byKey(const ValueKey('multi_cash_firm')), findsNothing);
      expect(find.text('Cash received by'), findsNothing);
      final upi = find.byKey(const ValueKey('multi_mode_upi'));
      await tester.ensureVisible(upi);
      await tester.tap(upi);
      await tester.pumpAndSettle();
      expect(find.text('Receive in account'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('multi_mode_cash')));
      await tester.pumpAndSettle();
      final save = find.byKey(const ValueKey('multi_payment_save'));
      await tester.scrollUntilVisible(save, 200, scrollable: scroll);
      expect(find.textContaining('Combined cash:'), findsOneWidget);
      expect(
        find.textContaining('Inter-firm entries are created'),
        findsNothing,
      );
      await tester.runAsync(() async {
        await tester.tap(save);
        for (var n = 0; n < 200; n++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
          if (p.collections.isNotEmpty &&
              !SupabaseService.localTransactionActive)
            break;
        }
      });
      await tester.pumpAndSettle();
      expect(p.collections.single.isConsolidatedCash, isTrue);
      expect(p.collections.single.collectedAmount, 6000);
      expect(p.collections.single.interFirmJournals, isEmpty);
      expect(p.allPendingBills.every((b) => b.balanceDue == 0), isTrue);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('mobile multiple bill design retains full partial controls', (
    tester,
  ) async {
    await open(
      tester,
      const MultiBillPaymentScreen(initialBillId: 'P'),
      const Size(390, 844),
    );
    final partial = find.byKey(const ValueKey('partial_bill_P'));
    await tester.scrollUntilVisible(
      partial,
      150,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(partial);
    await tester.pumpAndSettle();
    final field = find.byKey(const ValueKey('allocate_bill_P'));
    await tester.ensureVisible(field);
    await tester.tap(field);
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextFormField>(field).controller!.selection,
      const TextSelection(baseOffset: 0, extentOffset: 1),
    );
    await tester.enterText(field, '1500');
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('multi_payment_total')),
      -220,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<TextFormField>(
            find.byKey(const ValueKey('multi_payment_total')),
          )
          .controller!
          .text,
      '1500.00',
    );
    await capture(tester, 'multiple-bills-mobile');
    expect(tester.takeException(), isNull);
  });
}
