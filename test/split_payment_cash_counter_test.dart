import 'package:daily_collection_app/widgets/split_payment_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('driver payment modes show and save the cash counter', (
    tester,
  ) async {
    SplitPaymentResult? submitted;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: SplitPaymentEntryForm(
              billTotal: 2500,
              balanceDue: 2500,
              firmName: 'Purva Enterprises',
              prefillFullCash: false,
              onSubmit: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('split_cash_counter')), findsNothing);
    expect(find.byKey(const ValueKey('split_cash_input')), findsOneWidget);
    expect(find.text('Full Cash'), findsOneWidget);
    expect(find.text('Clear'), findsOneWidget);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: SplitPaymentEntryForm(
              billTotal: 2500,
              balanceDue: 2500,
              firmName: 'Purva Enterprises',
              prefillFullCash: false,
              showCashCounter: true,
              onSubmit: (result) => submitted = result,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    for (final mode in ['cash', 'upi', 'netBanking', 'cheque']) {
      expect(find.byKey(ValueKey('split_mode_$mode')), findsOneWidget);
    }
    expect(find.text('Full Cash'), findsNothing);
    expect(find.text('Full UPI / Online'), findsNothing);
    expect(find.text('Clear'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('split_mode_cash')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('split_cash_input')), findsOneWidget);
    expect(find.byKey(const ValueKey('split_cash_counter')), findsOneWidget);

    await tester.enterText(
      find.byKey(const ValueKey('cash_denomination_count_500')),
      '5',
    );
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<TextField>(find.byKey(const ValueKey('split_cash_input')))
          .controller!
          .text,
      '2500',
    );

    await tester.enterText(
      find.byKey(const ValueKey('split_cash_input')),
      '400',
    );
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<TextField>(
            find.byKey(const ValueKey('cash_denomination_count_500')),
          )
          .controller!
          .text,
      isEmpty,
    );
    await tester.ensureVisible(
      find.byKey(const ValueKey('split_payment_submit_btn')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('split_payment_submit_btn')));
    await tester.pumpAndSettle();
    expect(submitted, isNull);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const ValueKey('cash_denomination_count_500')),
      '5',
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.byKey(const ValueKey('split_payment_submit_btn')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('split_payment_submit_btn')));
    await tester.pumpAndSettle();
    expect(submitted?.legs.single.mode.name, 'cash');
    expect(submitted?.cashDenominations, {500: 5});
  });

  testWidgets(
    'records cash given minus change returned (bill ₹388, given ₹400, return ₹12)',
    (tester) async {
      SplitPaymentResult? submitted;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: SplitPaymentEntryForm(
                billTotal: 388,
                balanceDue: 388,
                firmName: 'Purva Enterprises',
                prefillFullCash: false,
                showCashCounter: true,
                onSubmit: (result) => submitted = result,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('split_mode_cash')));
      await tester.pumpAndSettle();

      // Customer gives 2 × ₹200 = ₹400
      await tester.enterText(
        find.byKey(const ValueKey('cash_denomination_count_200')),
        '2',
      );
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('split_cash_input')))
            .controller!
            .text,
        '400',
      );

      // Suggestion chip offers Give ₹12 Return -> auto-fills ₹10×1, ₹2×1
      final suggestBtn = find.byKey(
        const ValueKey('cash_denomination_count_return_suggest_btn'),
      );
      await tester.ensureVisible(suggestBtn);
      await tester.pumpAndSettle();
      await tester.tap(suggestBtn);
      await tester.pumpAndSettle();

      expect(
        tester
            .widget<TextField>(
              find.byKey(const ValueKey('cash_denomination_count_return_10')),
            )
            .controller!
            .text,
        '1',
      );
      expect(
        tester
            .widget<TextField>(
              find.byKey(const ValueKey('cash_denomination_count_return_2')),
            )
            .controller!
            .text,
        '1',
      );
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('split_cash_input')))
            .controller!
            .text,
        '388',
      );
      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey('split_cash_counter_total')),
            )
            .data,
        '₹388',
      );

      // Verify validation blocks return > received
      await tester.enterText(
        find.byKey(const ValueKey('cash_denomination_count_return_500')),
        '1',
      );
      await tester.pumpAndSettle();
      final submitBtn = find.byKey(const ValueKey('split_payment_submit_btn'));
      await tester.ensureVisible(submitBtn);
      await tester.pumpAndSettle();
      await tester.tap(submitBtn);
      await tester.pumpAndSettle();
      expect(submitted, isNull);
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();

      // Clear ₹500 return back to empty -> valid ₹400 - ₹12 = ₹388
      await tester.enterText(
        find.byKey(const ValueKey('cash_denomination_count_return_500')),
        '',
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(submitBtn);
      await tester.pumpAndSettle();
      await tester.tap(submitBtn);
      await tester.pumpAndSettle();

      expect(submitted, isNotNull);
      expect(submitted!.legs.single.mode.name, 'cash');
      expect(submitted!.legs.single.amount, 388);
      expect(submitted!.cashDenominations, {200: 2});
      expect(submitted!.cashReturnedDenominations, {10: 1, 2: 1});
    },
  );
}
