import 'package:daily_collection_app/models/collection_model.dart';
import 'package:daily_collection_app/widgets/erp_receipt_register.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

CollectionModel receipt(String id) => CollectionModel(
  id: id,
  businessName: 'Purva Enterprises',
  shopId: id,
  shopName: 'Outlet $id',
  routeId: 'r',
  routeName: 'Chakan',
  billNumber: 'P-$id',
  billAmount: 500,
  collectedAmount: 200,
  paymentMode: PaymentMode.upi,
  collectedAt: DateTime(2026, 12, 29),
  billDate: DateTime(2026, 12, 28),
);

void main() {
  for (final width in [390.0, 1200.0]) {
    testWidgets('receipt selection and actions at width $width', (
      tester,
    ) async {
      tester.view.physicalSize = Size(width, 850);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      var selected = <String>{'hidden'};
      final sent = <Set<String>>[];
      final opened = <String>[];
      var visible = [receipt('1'), receipt('2')];
      late StateSetter update;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) {
                update = setState;
                return ErpReceiptRegister(
                  receipts: visible,
                  selectedIds: selected,
                  canSelect: true,
                  busy: false,
                  displayName: (s) => s,
                  onSelectionChanged: (ids) => setState(() => selected = ids),
                  onSend: () => sent.add(
                    selected.intersection(visible.map((r) => r.id).toSet()),
                  ),
                  onOpen: (r) => opened.add(r.id),
                  onPrint: (_) {},
                  onAllDates: () {},
                );
              },
            ),
          ),
        ),
      );
      final send = find.byKey(const ValueKey('erp_send_receipts_tally'));
      expect(tester.widget<FilledButton>(send).onPressed, isNull);
      await tester.tap(find.byKey(const ValueKey('receipt_register_select_2')));
      await tester.pump();
      expect(selected, {'2'});
      expect(opened, isEmpty);
      await tester.tap(send);
      expect(sent, [
        {'2'},
      ]);
      await tester.tap(
        find.byKey(const ValueKey('receipt_register_select_all')),
      );
      await tester.pump();
      expect(selected, {'1', '2'});
      // Filtering must never include a selected receipt hidden by the filter.
      update(() => visible = [receipt('1')]);
      await tester.pump();
      expect(find.text('Send selected to Tally (1)'), findsOneWidget);
      await tester.tap(send);
      expect(sent.last, {'1'});
      await tester.tap(find.byKey(const ValueKey('receipt_register_row_1')));
      expect(opened, ['1']);
      expect(tester.takeException(), isNull);
    });
  }
  testWidgets('empty register offers all dates without enabling send', (
    tester,
  ) async {
    var allDates = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ErpReceiptRegister(
            receipts: const [],
            selectedIds: const {'gone'},
            canSelect: true,
            busy: false,
            displayName: (s) => s,
            onSelectionChanged: (_) {},
            onSend: () {},
            onOpen: (_) {},
            onPrint: (_) {},
            onAllDates: () => allDates = true,
          ),
        ),
      ),
    );
    expect(
      tester
          .widget<FilledButton>(
            find.byKey(const ValueKey('erp_send_receipts_tally')),
          )
          .onPressed,
      isNull,
    );
    await tester.tap(find.text('View all dates'));
    expect(allDates, isTrue);
    expect(tester.takeException(), isNull);
  });
}
