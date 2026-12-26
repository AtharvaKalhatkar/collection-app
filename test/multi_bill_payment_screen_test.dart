import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:daily_collection_app/models/pending_bill_model.dart';
import 'package:daily_collection_app/providers/collection_provider.dart';
import 'package:daily_collection_app/screens/multi_bill_payment_screen.dart';
import 'package:daily_collection_app/services/supabase_service.dart';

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
    for (final entry in {'one': 20000.0, 'two': 25000.0}.entries) {
      await provider.addPendingBill(
        PendingBillModel(
          id: entry.key,
          businessName: 'Purva Enterprises',
          routeId: 'r',
          routeName: 'Main',
          shopId: 'super',
          shopName: 'Super Bazar',
          invoiceDate: DateTime(2026, 1, entry.key == 'one' ? 1 : 2),
          deliveryDate: DateTime(2026, 1, 2),
          billNumber: 'INV-${entry.key}',
          totalAmount: entry.value,
        ),
      );
    }
  });
  tearDown(() => provider.dispose());

  Future<void> open(
    WidgetTester tester, {
    Size size = const Size(900, 1300),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: provider,
        child: const MaterialApp(
          home: MultiBillPaymentScreen(initialBillId: 'one'),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets(
    'select bills, auto allocate, edit allocations and save one payment',
    (tester) async {
      await open(tester);
      await tester.tap(find.byKey(const ValueKey('select_bill_two')));
      await tester.enterText(
        find.byKey(const ValueKey('multi_payment_total')),
        '40000',
      );
      await tester.pumpAndSettle();
      final first = find.byKey(const ValueKey('allocate_bill_one'));
      final second = find.byKey(const ValueKey('allocate_bill_two'));
      expect(tester.widget<TextFormField>(first).controller!.text, '20000.00');
      expect(tester.widget<TextFormField>(second).controller!.text, '20000.00');
      await tester.tap(find.byKey(const ValueKey('partial_bill_one')));
      await tester.pumpAndSettle();
      await tester.enterText(first, '15000');
      await tester.enterText(second, '25000');
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('multi_payment_save')),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      // The provider's serialized transaction was initialized in setUp's real
      // async zone. Let it finish before settling the Flutter animations.
      await tester.runAsync(() async {
        await tester.tap(find.byKey(const ValueKey('multi_payment_save')));
        for (var i = 0; i < 200; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
          if (provider.collections.isNotEmpty &&
              !SupabaseService.localTransactionActive)
            break;
        }
      });
      await tester.pumpAndSettle();
      expect(provider.collections.length, 1);
      expect(provider.collections.single.receivedAmount, 40000);
      expect(provider.getPendingBillById('one')!.balanceDue, 5000);
      expect(provider.getPendingBillById('two')!.balanceDue, 0);
      expect(find.text('Bill allocations'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('partial amount updates total on mobile, overpayment rejected', (
    tester,
  ) async {
    await open(tester, size: const Size(390, 844));
    await tester.enterText(
      find.byKey(const ValueKey('multi_payment_total')),
      '19000',
    );
    await tester.enterText(
      find.byKey(const ValueKey('allocate_bill_one')),
      '21000',
    );
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('multi_payment_save')),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byKey(const ValueKey('multi_payment_save')));
    await tester.pumpAndSettle();
    expect(provider.collections, isEmpty);
    expect(provider.collections, isEmpty);
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('allocate_bill_one')),
      -300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Cannot exceed this bill’s due'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'cheque details are entered once for selected bills and require a date',
    (tester) async {
      await open(tester);
      await tester.tap(find.byKey(const ValueKey('select_bill_two')));
      await tester.enterText(
        find.byKey(const ValueKey('multi_payment_total')),
        '40000',
      );
      await tester.ensureVisible(
        find.byKey(const ValueKey('multi_mode_cheque')),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const ValueKey('multi_mode_cheque')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('multi_mode_cheque')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('multi_cheque_number')), findsOneWidget);
      expect(find.byKey(const ValueKey('multi_bank')), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('multi_cheque_number')),
        '001234',
      );
      await tester.enterText(
        find.byKey(const ValueKey('multi_bank')),
        'Union Bank',
      );
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('multi_payment_save')),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.byKey(const ValueKey('multi_payment_save')));
      await tester.pumpAndSettle();
      expect(provider.collections, isEmpty);
      expect(find.text('Select the cheque date.'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
