import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:daily_collection_app/models/collection_model.dart';
import 'package:daily_collection_app/models/pending_bill_model.dart';
import 'package:daily_collection_app/providers/collection_provider.dart';
import 'package:daily_collection_app/screens/multi_bill_payment_screen.dart';
import 'package:daily_collection_app/services/supabase_service.dart';
import 'package:daily_collection_app/services/tally_integration_service.dart';
import 'package:daily_collection_app/widgets/erp_receipt_statement_dialog.dart';
import 'package:daily_collection_app/widgets/payment_qr_dialog.dart';
import 'package:daily_collection_app/utils/payment_bank_options.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late CollectionProvider provider;
  final day = DateTime(2026, 12, 22);
  setUp(() async {
    SupabaseService.forceTestOffline = true;
    SharedPreferences.setMockInitialValues({
      'app_sample_data_initialized_v1': true,
      'forced_clean_transactions_v5': true,
    });
    provider = CollectionProvider(autoInitialize: false);
    await provider.initialize();
    for (final id in ['one', 'two', 'other']) {
      await provider.addPendingBill(
        PendingBillModel(
          id: id,
          businessName: id == 'two' ? 'Manas Sales' : 'Purva Enterprises',
          routeId: id == 'other' ? 'r2' : 'r',
          routeName: id == 'other' ? 'Other Route' : 'Main Route',
          shopId: id == 'other' ? 'other-shop' : 'super',
          shopName: id == 'other' ? 'Other Shop' : 'Super Bazar',
          invoiceDate: day,
          deliveryDate: day,
          billNumber: 'INV-$id',
          totalAmount: id == 'two' ? 25000 : 20000,
        ),
      );
    }
  });
  tearDown(() => provider.dispose());

  Future<CollectionModel> pay(PaymentMode mode) =>
      provider.recordPaymentForBills(
        allocations: {'one': 20000, 'two': 20000},
        amount: 40000,
        paymentMode: mode,
        collectionDate: day,
        receiptId: 'mixed-payment',
        bankName: 'CC Bank',
        chequeNumber: '001234',
        chequeDate: day,
        chequePhotoBase64: mode == PaymentMode.cheque
            ? 'cheque-evidence'
            : null,
      );

  for (final mode in PaymentMode.values) {
    test(
      '${mode.name}: mixed-firm receipt reports each allocation once and survives reload',
      () async {
        final receipt = await pay(mode);
        expect(provider.collections, hasLength(1));
        expect(
          provider.collections.forBusiness('All').single.collectedAmount,
          40000,
        );
        for (final firm in ['Purva Enterprises', 'Manas Sales']) {
          final view = provider.collections.forBusiness(firm).single;
          expect(view.businessName, firm);
          expect(view.collectedAmount, 20000);
          expect(view.billAllocations, hasLength(1));
          expect(
            provider.getTotalCollectionForBusiness(firm, forDate: day),
            20000,
          );
          expect(
            provider
                .getStaffCollectionModeBreakdown(forDate: day, business: firm)
                .totalCollected,
            20000,
          );
          provider.setFilterBusiness(firm);
          expect(
            provider
                .getFilteredCollections(forDate: day)
                .single
                .collectedAmount,
            20000,
          );
          provider.setFilterBusiness(null);
        }
        expect(
          provider
              .getCollectionsForBill(
                'INV-two',
                businessName: 'Manas Sales',
                shopId: 'super',
              )
              .single
              .collectedAmount,
          20000,
        );
        expect(provider.getPendingBillById('two')!.balanceDue, 5000);
        final restored = CollectionModel.fromJson(receipt.toSupabaseJson());
        expect(restored.billEntries.map((c) => c.businessName), [
          'Purva Enterprises',
          'Manas Sales',
        ]);
        expect(restored.forBusiness('Manas Sales')!.collectedAmount, 20000);
        if (mode == PaymentMode.cheque) {
          expect(restored.allPhotos, ['cheque-evidence']);
          await provider.updateAllocatedChequeStatus(receipt.id, bounced: true);
          expect(
            provider.collections
                .forBusiness('Manas Sales')
                .single
                .collectedAmount,
            0,
          );
          expect(
            provider.collections
                .forBusiness('Manas Sales')
                .single
                .receivedAmount,
            20000,
          );
          expect(provider.getPendingBillById('one')!.balanceDue, 20000);
          expect(provider.getPendingBillById('two')!.balanceDue, 25000);
        }
        final reloaded = CollectionProvider(autoInitialize: false);
        await reloaded.initialize();
        expect(
          reloaded.collections.single.billAllocations.map(
            (a) => a.businessName,
          ),
          ['Purva Enterprises', 'Manas Sales'],
        );
        reloaded.dispose();
      },
    );
  }

  test(
    'mixed allocation protects invoices and Tally exports separate references',
    () async {
      final receipt = await pay(PaymentMode.upi);
      final summary = provider.getBillSummary(
        'super',
        'INV-two',
        businessName: 'Manas Sales',
      )!;
      await expectLater(provider.deleteBillSummary(summary), throwsStateError);
      final xml = TallyIntegrationService.generateReceiptsXml(
        collections: [receipt],
        companyName: 'All',
      );
      expect('<VOUCHER '.allMatches(xml), hasLength(1));
      expect('<BILLALLOCATIONS.LIST>'.allMatches(xml), hasLength(2));
      expect(xml, contains('<NAME>INV-one</NAME>'));
      expect(xml, contains('<NAME>INV-two</NAME>'));
      expect(xml, isNot(contains('<NAME>INV-one, INV-two</NAME>')));
      await provider.deleteCollection(receipt.id);
      expect(provider.getPendingBillById('two')!.balanceDue, 25000);
    },
  );

  test(
    'live sync avoids four-minute full reloads but preserves fallback and periodic recovery',
    () {
      expect(
        CollectionProvider.operationalRefreshDue(
          now: day,
          lastPull: null,
          realtimeConnected: true,
        ),
        isTrue,
      );
      expect(
        CollectionProvider.operationalRefreshDue(
          now: day.add(const Duration(minutes: 4)),
          lastPull: day,
          realtimeConnected: true,
        ),
        isFalse,
      );
      expect(
        CollectionProvider.operationalRefreshDue(
          now: day.add(const Duration(minutes: 16)),
          lastPull: day,
          realtimeConnected: true,
        ),
        isTrue,
      );
      expect(
        CollectionProvider.operationalRefreshDue(
          now: day.add(const Duration(minutes: 4)),
          lastPull: day,
          realtimeConnected: false,
        ),
        isTrue,
      );
      expect(paymentBanksForFirm('Purva Enterprises', PaymentMode.upi), [
        'Union Bank',
      ]);
      expect(paymentBanksForFirm('Manas Sales', PaymentMode.cheque), [
        'CC Bank',
        'Current Bank',
      ]);
    },
  );

  Future<void> open(
    WidgetTester tester, {
    Size size = const Size(900, 1800),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: provider,
        child: const MaterialApp(
          home: MultiBillPaymentScreen(
            initialBusiness: 'All',
            initialShopId: 'super',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Finder key(String key) => find.byKey(ValueKey(key));
  Future<void> tap(WidgetTester tester, String k) async {
    await tester.scrollUntilVisible(
      key(k),
      220,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(key(k));
    await tester.pumpAndSettle();
  }

  Finder dropdown(String prefix) => find.byWidgetPredicate(
    (w) =>
        w is DropdownButtonFormField<String> &&
        w.key is ValueKey &&
        (w.key as ValueKey).value.toString().startsWith(prefix),
  );
  DropdownButton<String> options(WidgetTester tester, String prefix) =>
      tester.widget<DropdownButton<String>>(
        find.descendant(
          of: dropdown(prefix),
          matching: find.byType(DropdownButton<String>),
        ),
      );
  DropdownButton<String> banks(WidgetTester tester) =>
      options(tester, 'multi_bank_options_');

  testWidgets(
    'mobile bill selection defaults full, partial edits total, full restores due',
    (tester) async {
      await open(tester, size: const Size(390, 844));
      await tap(tester, 'select_bill_one');
      final allocation = key('allocate_bill_one');
      expect(
        tester.widget<TextFormField>(allocation).controller!.text,
        '20000.00',
      );
      expect(
        tester
            .widget<TextField>(
              find.descendant(of: allocation, matching: find.byType(TextField)),
            )
            .readOnly,
        isTrue,
      );
      await tap(tester, 'partial_bill_one');
      final controller = tester.widget<TextFormField>(allocation).controller!;
      expect(controller.text, '0');
      await tester.ensureVisible(allocation);
      await tester.tap(allocation);
      await tester.pump();
      expect(
        controller.selection,
        const TextSelection(baseOffset: 0, extentOffset: 1),
      );
      // A keyboard insert replaces the selected zero instead of appending to it.
      tester.testTextInput.updateEditingValue(
        const TextEditingValue(
          text: '1',
          selection: TextSelection.collapsed(offset: 1),
        ),
      );
      await tester.pump();
      expect(controller.text, '1');
      await tester.enterText(allocation, '15000');
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        key('multi_payment_total'),
        -220,
        scrollable: find.byType(Scrollable).first,
      );
      expect(
        tester
            .widget<TextFormField>(key('multi_payment_total'))
            .controller!
            .text,
        '15000.00',
      );
      await tap(tester, 'full_bill_one');
      expect(
        tester.widget<TextFormField>(allocation).controller!.text,
        '20000.00',
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'outlet search finds English and Marathi names, selects and respects route scope',
    (tester) async {
      await tester.runAsync(
        () => provider.addPendingBill(
          PendingBillModel(
            id: 'marathi',
            businessName: 'Purva Enterprises',
            routeId: 'r',
            routeName: 'Main Route',
            shopId: 'marathi-shop',
            shopName: 'अंबिका ट्रेडर्स',
            invoiceDate: day,
            deliveryDate: day,
            billNumber: 'MAR-1',
            totalAmount: 1000,
          ),
        ),
      );
      await open(tester, size: const Size(390, 844));
      await tap(tester, 'multi_outlet_search');
      await tester.enterText(key('multi_outlet_query'), 'super');
      await tester.pumpAndSettle();
      expect(key('multi_outlet_result_super'), findsOneWidget);
      expect(key('multi_outlet_result_other-shop'), findsNothing);
      await tester.enterText(key('multi_outlet_query'), 'अंबिका');
      await tester.pumpAndSettle();
      await tester.tap(key('multi_outlet_result_marathi-shop'));
      await tester.pumpAndSettle();
      expect(key('select_bill_marathi'), findsOneWidget);
      await tester.ensureVisible(dropdown('multi_route_'));
      await tester.pumpAndSettle();
      await tester.tap(dropdown('multi_route_'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Other Route').last);
      await tester.pumpAndSettle();
      await tap(tester, 'multi_outlet_search');
      expect(key('multi_outlet_result_other-shop'), findsOneWidget);
      expect(key('multi_outlet_result_marathi-shop'), findsNothing);
      expect(key('multi_outlet_result_super'), findsNothing);
      await tester.enterText(key('multi_outlet_query'), 'no such outlet');
      await tester.pumpAndSettle();
      expect(find.text('No outlets match your search.'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'both firms supply receiving accounts regardless of selected bills, with QR and cheque capture',
    (tester) async {
      await open(tester);
      await tap(tester, 'select_bill_one');
      await tap(tester, 'multi_mode_upi');
      expect(banks(tester).items!.map((i) => i.value), [
        'Union Bank',
        'CC Bank',
        'Current Bank',
      ]);
      expect(banks(tester).value, 'Union Bank');
      await tap(tester, 'select_bill_two');
      expect(banks(tester).items!.map((i) => i.value), [
        'Union Bank',
        'CC Bank',
        'Current Bank',
      ]);
      await tap(tester, 'select_bill_one');
      expect(banks(tester).items!.map((i) => i.value), [
        'Union Bank',
        'CC Bank',
        'Current Bank',
      ]);
      expect(banks(tester).value, 'CC Bank');
      await tap(tester, 'multi_show_qr');
      expect(find.byType(PaymentQrDialog), findsOneWidget);
      expect(find.text('Manas - UPI QR'), findsOneWidget);
      expect(find.text('PURVA ENTERPRISES'), findsNothing);
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      await tap(tester, 'multi_mode_cheque');
      expect(banks(tester).items!.map((i) => i.value), [
        'RSBL',
        'Union Bank',
        'CC Bank',
        'Current Bank',
      ]);
      expect(find.text('Capture / upload cheque'), findsOneWidget);
      expect(key('attach_bill_two'), findsOneWidget);
      await tap(tester, 'multi_mode_netBanking');
      expect(banks(tester).items!.map((i) => i.value), [
        'Union Bank',
        'RSBL',
        'CC Bank',
        'Current Bank',
      ]);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'route selection filters outlets and clears previous bill allocation',
    (tester) async {
      await open(tester);
      await tap(tester, 'select_bill_one');
      final route = dropdown('multi_route_');
      await tester.tap(route);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Other Route').last);
      await tester.pumpAndSettle();
      expect(key('select_bill_one'), findsNothing);
      final outlet = options(tester, 'multi_shop_');
      expect(outlet.items!.map((i) => i.value), ['other-shop']);
      expect(
        tester
            .widget<TextFormField>(key('multi_payment_total'))
            .controller!
            .text,
        isEmpty,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'shared payment is visible in each firm statement and All opens original receipt',
    (tester) async {
      await tester.runAsync(() => pay(PaymentMode.upi));
      tester.view.physicalSize = const Size(1500, 1100);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      for (final firm in ['Purva Enterprises', 'Manas Sales', 'ALL']) {
        await tester.pumpWidget(
          ChangeNotifierProvider.value(
            value: provider,
            child: MaterialApp(
              home: Scaffold(
                body: ErpReceiptStatementDialog(
                  key: ValueKey(firm),
                  initialFirm: firm,
                  initialDate: day,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(key('erp_stmt_row_mixed-payment'), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
      await tester.tap(key('erp_stmt_row_mixed-payment'));
      await tester.pumpAndSettle();
      expect(find.text('Bill allocations'), findsOneWidget);
      expect(find.textContaining('INV-one:'), findsOneWidget);
      expect(find.textContaining('INV-two:'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
