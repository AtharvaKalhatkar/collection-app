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

CollectionModel combinedReceipt() => receipt('combined').copyWith(
  isAccountingReceipt: true,
  collectedAmount: 320,
  billNumber: 'P-160, M-160',
  billAllocations: [
    for (final firm in ['Purva Enterprises', 'Manas Sales'])
      BillPaymentAllocation(
        pendingBillId: firm,
        billNumber: firm == 'Manas Sales' ? 'M-160' : 'P-160',
        businessName: firm,
        billAmount: 160,
        amount: 160,
        balanceRemaining: 0,
        billDate: DateTime(2026, 12, 29),
        journalId: firm == 'Manas Sales' ? 'j' : null,
      ),
  ],
  interFirmJournals: [
    InterFirmJournal(
      id: 'j',
      number: 'AUTO-combined',
      targetFirm: 'Manas Sales',
      date: DateTime(2026, 12, 29),
      amount: 160,
      narration: 'Transfer',
      createdBy: 'Admin',
    ),
  ],
);

void main() {
  test(
    'destination receipt view exposes only its share without changing accounting views',
    () {
      final original = combinedReceipt();
      final view = ErpReceiptRegister.viewForFirm(original, 'Manas Sales')!;
      expect(view.id, original.id);
      expect(view.collectedAmount, 160);
      expect(view.billNumber, 'M-160');
      expect(view.billAllocations.single.businessName, 'Manas Sales');
      expect(ErpReceiptRegister.isLinkedView(view, original), isTrue);
      expect(original.forBusiness('Manas Sales'), isNull);
      expect(
        ErpReceiptRegister.viewForFirm(original, 'Purva Enterprises'),
        same(original),
      );
      expect(ErpReceiptRegister.viewForFirm(original, 'ALL'), same(original));
      expect(ErpReceiptRegister.viewForFirm(original, 'Other firm'), isNull);
      expect(original.collectedAmount, 320);
    },
  );
  testWidgets('linked view opens and prints the full original receipt', (
    tester,
  ) async {
    final original = combinedReceipt();
    CollectionModel? opened, printed;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ErpReceiptRegister(
            receipts: [
              ErpReceiptRegister.viewForFirm(original, 'Manas Sales')!,
            ],
            receiptOriginals: {original.id: original},
            selectedIds: const {},
            canSelect: true,
            busy: false,
            displayName: (s) => s,
            onSelectionChanged: (_) {},
            onSend: () {},
            onOpen: (r) => opened = r,
            onPrint: (r) => printed = r,
            onAllDates: () {},
          ),
        ),
      ),
    );
    await tester.tap(
      find.byKey(const ValueKey('receipt_register_row_combined')),
    );
    expect(opened, same(original));
    await tester.tap(find.byTooltip('Print / share receipt'));
    expect(printed, same(original));
    expect(
      find.text('Received by Purva Enterprises · linked settlement'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });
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
