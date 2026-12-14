import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:daily_collection_app/widgets/tally_cancel_sales_bill_dialog.dart';

void main() {
  testWidgets('Tally cancel dialog shows voucher impact and confirms', (
    tester,
  ) async {
    bool? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                result = await TallyCancelSalesBillDialog.show(
                  context,
                  billNumber: 'PE-1001',
                  outletName: 'Shree Store',
                  stockUnits: 24,
                  consequenceNote:
                      'A linked sales order will also be canceled.',
                );
              },
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(find.text('CANCEL SALES VOUCHER'), findsOneWidget);
    expect(find.text('PE-1001'), findsOneWidget);
    expect(find.text('Shree Store'), findsOneWidget);
    expect(find.text('24 UT'), findsOneWidget);
    expect(
      find.text('A linked sales order will also be canceled.'),
      findsOneWidget,
    );

    await tester.tap(
      find.byKey(const ValueKey('tally_cancel_voucher_confirm')),
    );
    await tester.pumpAndSettle();
    expect(result, isTrue);
  });

  testWidgets('Tally cancel dialog returns false when user backs out', (
    tester,
  ) async {
    bool? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                result = await TallyCancelSalesBillDialog.show(
                  context,
                  billNumber: 'PE-1002',
                  outletName: 'Outlet',
                  stockUnits: 1,
                  consequenceNote: 'Payment restrictions apply.',
                );
              },
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('tally_cancel_voucher_back')));
    await tester.pumpAndSettle();
    expect(result, isFalse);
  });
}
