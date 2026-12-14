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
}
