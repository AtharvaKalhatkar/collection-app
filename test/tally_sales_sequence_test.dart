import 'dart:async';

import 'package:daily_collection_app/models/erp_billing_models.dart';
import 'package:daily_collection_app/services/tally_ledger_mapping_service.dart';
import 'package:daily_collection_app/services/tally_sales_sequence.dart';
import 'package:daily_collection_app/widgets/tally_ledger_match_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'tally_ledger_matching_test.dart' as fixtures;

SalesBillModel invoice(String number, {DateTime? date}) => fixtures
    .bill(number)
    .copyWith(billNumber: number, billDate: date ?? DateTime(2026, 12, 31));
TallySalesExistingInvoice remote(String number, {DateTime? date}) =>
    TallySalesExistingInvoice(number, date ?? DateTime(2026, 12, 31));

Map<String, TallySalesSequenceWarning> gaps(
  List<String> selected,
  List<String> existing,
) => TallySalesSequence.warnings(
  bills: selected.map((s) => invoice(s)),
  existing: existing.map((s) => remote(s)),
);

Future<List<TallyBillSendOutcome>> send(
  TallyLedgerMappingService service,
  List<SalesBillModel> bills, {
  Future<bool> Function(TallySalesSequenceWarning)? confirm,
  void Function(SalesBillModel, int, int)? progress,
}) => service.sendReviewed(
  bills: bills,
  firm: fixtures.firm,
  company: fixtures.company,
  ledgerByBill: {for (final b in bills) b.id: 'OM SAI STORES'},
  confirmSequenceGap: confirm,
  onProgress: progress,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test(
    'numeric ordering preserves exact invoice text and caller selection',
    () {
      final original = ['M262707759', 'M262707753', 'M262707755'];
      final selected = original.map((s) => invoice(s)).toList();
      expect(TallySalesSequence.ordered(selected).map((b) => b.billNumber), [
        'M262707753',
        'M262707755',
        'M262707759',
      ]);
      expect(selected.map((b) => b.billNumber), original);
      expect(
        TallySalesSequence.ordered(
          ['INV-10', 'INV-2', 'INV-001'].map((s) => invoice(s)),
        ).map((b) => b.billNumber),
        ['INV-001', 'INV-2', 'INV-10'],
      );
    },
  );

  test(
    'holes in selection warn before next invoice, existing Tally fills holes',
    () {
      final result = gaps(['PE-6', 'PE-1', 'PE-4'], ['PE-2']);
      expect(result.keys, ['PE-4', 'PE-6']);
      expect(result['PE-4']!.gaps.single.label, 'PE-3');
      expect(result['PE-6']!.gaps.single.label, 'PE-5');
      expect(gaps(['PE-1', 'PE-4'], ['PE-2', 'PE-3']), isEmpty);
    },
  );

  test(
    'preceding Tally invoice anchors warning before first selected number',
    () {
      final result = gaps(['M262707756'], ['M262707753']);
      expect(result.values.single.gaps.single.first, 'M262707754');
      expect(result.values.single.gaps.single.last, 'M262707755');
      expect(result.values.single.gaps.single.count, 2);
      expect(gaps(['M262707756'], []), isEmpty);
    },
  );

  test('padding, prefixes, periods and financial years stay separate', () {
    expect(
      gaps(['MS-2612-001', 'MS-2612-003'], []).values.single.gaps.single.label,
      'MS-2612-002',
    );
    expect(gaps(['MS-2612-003', 'MS-2701-008'], ['PE-2']), isEmpty);
    expect(
      TallySalesSequence.warnings(
        bills: [
          invoice('INV-1', date: DateTime(2026, 3, 31)),
          invoice('INV-7', date: DateTime(2026, 4, 1)),
        ],
        existing: [remote('INV-4', date: DateTime(2026, 3, 31))],
      ),
      isEmpty,
    );
  });

  test(
    'large missing ranges stay compact and do not enumerate millions of numbers',
    () {
      final result = gaps(['INV-1', 'INV-1000000000000'], []);
      expect(result.values.single.gaps, hasLength(1));
      expect(result.values.single.gaps.single.count, 999999999998);
    },
  );

  test('remote invoices above selection do not produce future gaps', () {
    expect(gaps(['INV-1', 'INV-2'], ['INV-999']), isEmpty);
    expect(gaps(['INV-6'], ['INV-2', 'INV-5']), isEmpty);
  });

  test(
    'ten shuffled invoices are imported strictly one at a time in number order',
    () async {
      final fake = fixtures.FakeTally();
      var activeWrites = 0;
      var maximumWrites = 0;
      final service = TallyLedgerMappingService(
        transport: (body, readOnly) async {
          if (readOnly) return fake.call(body, readOnly);
          activeWrites++;
          if (activeWrites > maximumWrites) maximumWrites = activeWrites;
          await Future<void>.delayed(const Duration(milliseconds: 1));
          try {
            return await fake.call(body, false);
          } finally {
            activeWrites--;
          }
        },
      );
      final selected = [
        10,
        3,
        7,
        2,
        9,
        1,
        6,
        8,
        4,
        5,
      ].map((n) => fixtures.bill('$n')).toList();
      final progress = <String>[];
      final result = await send(
        service,
        selected,
        progress: (bill, position, total) {
          progress.add('$position/$total:${bill.billNumber}');
        },
      );
      expect(fake.sent, List.generate(10, (i) => 'PE-${i + 1}'));
      expect(maximumWrites, 1);
      expect(result.every((r) => r.status == 'sent'), isTrue);
      expect(progress.last, '10/10:PE-10');
      expect(selected.first.billNumber, 'PE-10');
    },
  );

  test(
    'gap pauses before six, waits for OK, then continues without creating five',
    () async {
      final fake = fixtures.FakeTally();
      final service = TallyLedgerMappingService(transport: fake.call);
      final prompted = Completer<TallySalesSequenceWarning>();
      final acknowledgement = Completer<bool>();
      final batch = send(
        service,
        [6, 4, 2, 1, 3].map((n) => fixtures.bill('$n')).toList(),
        confirm: (warning) {
          prompted.complete(warning);
          return acknowledgement.future;
        },
      );
      final warning = await prompted.future;
      expect(warning.beforeInvoice, 'PE-6');
      expect(warning.gaps.single.label, 'PE-5');
      expect(fake.sent, ['PE-1', 'PE-2', 'PE-3', 'PE-4']);
      acknowledgement.complete(true);
      expect((await batch).map((r) => r.status), everyElement('sent'));
      expect(fake.sent, ['PE-1', 'PE-2', 'PE-3', 'PE-4', 'PE-6']);
    },
  );

  test(
    'stop leaves later bills unsent and lock is released for another attempt',
    () async {
      final fake = fixtures.FakeTally();
      final service = TallyLedgerMappingService(transport: fake.call);
      final bills = [fixtures.bill('3'), fixtures.bill('1')];
      final stopped = await send(service, bills, confirm: (_) async => false);
      expect(stopped.map((r) => r.billId), ['1']);
      expect(fake.sent, ['PE-1']);
      final resumed = await send(service, bills, confirm: (_) async => true);
      expect(resumed.map((r) => r.status), ['existing', 'sent']);
      expect(fake.sent, ['PE-1', 'PE-3']);
    },
  );

  test(
    'gap cannot be silently ignored by callers without a confirmation handler',
    () async {
      final fake = fixtures.FakeTally();
      final service = TallyLedgerMappingService(transport: fake.call);
      await expectLater(
        send(service, [fixtures.bill('1'), fixtures.bill('3')]),
        throwsStateError,
      );
      expect(fake.sent, isEmpty);
    },
  );

  test(
    'one rejected invoice does not fail later invoices or renumber them',
    () async {
      final fake = fixtures.FakeTally();
      fake.responses['PE-2'] =
          '<RESPONSE><CREATED>0</CREATED><ERRORS>1</ERRORS><LINEERROR>Stock item missing</LINEERROR></RESPONSE>';
      final service = TallyLedgerMappingService(transport: fake.call);
      final bills = [
        fixtures.bill('3'),
        fixtures.bill('2'),
        fixtures.bill('1'),
      ];
      final result = await send(service, bills);
      expect(result.map((r) => r.status), ['sent', 'failed', 'sent']);
      expect(result[1].detail, contains('Stock item missing'));
      expect(fake.sent, ['PE-1', 'PE-2', 'PE-3']);
      fake.responses.clear();
      final retry = await send(service, bills);
      expect(retry.map((r) => r.status), ['existing', 'sent', 'existing']);
      expect(fake.sent, ['PE-1', 'PE-2', 'PE-3', 'PE-2']);
    },
  );

  test(
    'already present unselected invoice fills gap and is never reimported',
    () async {
      final fake = fixtures.FakeTally()
        ..manualVoucher =
            '<VOUCHER><DATE>20261226</DATE><VOUCHERNUMBER>PE-2</VOUCHERNUMBER></VOUCHER>';
      final service = TallyLedgerMappingService(transport: fake.call);
      await send(
        service,
        [fixtures.bill('3'), fixtures.bill('1')],
        confirm: (_) async {
          fail(
            'PE-2 already exists in Tally; no missing-number warning expected',
          );
        },
      );
      expect(fake.sent, ['PE-1', 'PE-3']);
    },
  );

  for (final width in [390.0, 1280.0]) {
    testWidgets('gap warning accepts Enter and fits $width', (tester) async {
      tester.view.physicalSize = Size(width, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      bool? accepted;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () async {
                  accepted = await showTallySalesSequenceWarning(
                    context,
                    gaps(['M262707754', 'M262707756'], []).values.single,
                    company: 'MANAS SALES',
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
      expect(find.text('M262707755'), findsOneWidget);
      expect(accepted, isNull);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(accepted, isTrue);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Stop batch'));
      await tester.pumpAndSettle();
      expect(accepted, isFalse);
    });
  }

  testWidgets(
    'ledger picker arrows select, scroll, and Enter returns highlighted ledger',
    (tester) async {
      TallyRemoteLedger? selected;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () async {
                  selected = await showTallyLedgerPicker(
                    context,
                    label: 'Customer',
                    ledgers: List.generate(
                      80,
                      (i) => TallyRemoteLedger(
                        name: 'Ledger ${i + 1}',
                        group: 'Sundry Debtors',
                      ),
                    ),
                  );
                },
                child: const Text('Pick'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Pick'));
      await tester.pumpAndSettle();
      for (var i = 0; i < 30; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump();
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump();
      final scrollbar = tester.widget<Scrollbar>(
        find.byKey(const ValueKey('tally_ledger_picker_scrollbar')),
      );
      expect(scrollbar.controller!.offset, greaterThan(0));
      expect(scrollbar.thickness, 14);
      expect(scrollbar.interactive, isTrue);
      expect(
        ScrollbarTheme.of(
          tester.element(find.byWidget(scrollbar)),
        ).minThumbLength,
        48,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(selected?.name, 'Ledger 30');
      expect(tester.takeException(), isNull);
      selected = null;
      await tester.tap(find.text('Pick'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('tally_ledger_search')),
        'Ledger 80',
      );
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.numpadEnter);
      await tester.pumpAndSettle();
      expect(selected?.name, 'Ledger 80');
    },
  );

  testWidgets(
    'sales send window fills desktop, keeps wide scrollbar and Enter opens picker',
    (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final service = TallyLedgerMappingService();
      service.cacheLedgers(
        fixtures.firm,
        fixtures.firm,
        TallyLedgerMappingService.parseLedgers(fixtures.ledgerXml),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => showDialog<void>(
                  context: context,
                  builder: (_) => TallyLedgerMatchDialog(
                    bills: [fixtures.bill('1')],
                    firm: fixtures.firm,
                    service: service,
                    autoConnect: false,
                  ),
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(tester.getSize(find.byType(Dialog)).width, greaterThan(1350));
      final scrollbar = tester.widget<Scrollbar>(
        find.byKey(const ValueKey('tally_sales_scrollbar')),
      );
      expect(scrollbar.thickness, 14);
      expect(scrollbar.thumbVisibility, isTrue);
      expect(scrollbar.interactive, isTrue);
      expect(
        ScrollbarTheme.of(
          tester.element(find.byWidget(scrollbar)),
        ).minThumbLength,
        48,
      );
      final initialFocus = FocusManager.instance.primaryFocus;
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(FocusManager.instance.primaryFocus, isNot(initialFocus));
      initialFocus!.requestFocus();
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('tally_ledger_search')), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('tally_ledger_search')), findsNothing);
      expect(find.text('OM SAI STORES'), findsOneWidget);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyS);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      expect(
        (await service.mappings(fixtures.firm, fixtures.firm)).values,
        contains('OM SAI STORES'),
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('Match Tally Ledgers'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
