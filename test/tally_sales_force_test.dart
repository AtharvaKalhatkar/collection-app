import 'dart:async';
import 'dart:convert';

import 'package:daily_collection_app/models/erp_billing_models.dart';
import 'package:daily_collection_app/services/tally_integration_service.dart';
import 'package:daily_collection_app/services/tally_ledger_mapping_service.dart';
import 'package:daily_collection_app/services/tally_master_sync_service.dart';
import 'package:daily_collection_app/widgets/tally_ledger_match_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xml/xml.dart';

import 'tally_ledger_matching_test.dart' as f;
import 'tally_master_sync_test.dart' as m;

String key(String firm, String company) =>
    'app_tally_sales_send_v1:${TallyLedgerMappingService.scope(firm, company)}';
Future<void> seed({
  String firm = f.firm,
  String company = f.company,
  String id = '1',
}) async {
  final prefs = await SharedPreferences.getInstance();
  await prefs.setString(
    key(firm, company),
    jsonEncode({
      id: {'status': 'sending'},
    }),
  );
}

Future<Map<String, dynamic>> history() async {
  final prefs = await SharedPreferences.getInstance();
  return Map<String, dynamic>.from(
    jsonDecode(prefs.getString(key(f.firm, f.company))!) as Map,
  );
}

Future<List<TallyBillSendOutcome>> send(
  TallyLedgerMappingService service, {
  bool force = false,
  Future<bool> Function(TallySalesForceSendWarning)? confirm,
  List<SalesBillModel>? bills,
}) => service.sendReviewed(
  bills: bills ?? [f.bill('1')],
  firm: f.firm,
  company: f.company,
  ledgerByBill: {
    for (final b in bills ?? [f.bill('1')]) b.id: 'OM SAI STORES',
  },
  forceBillIds: force ? {'1'} : {},
  confirmForceSend: confirm,
);
String guid(String xml) =>
    XmlDocument.parse(xml).findAllElements('GUID').single.innerText;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('confirmed force recovers a legacy unknown attempt', () async {
    await seed();
    final fake = f.FakeTally();
    final service = TallyLedgerMappingService(transport: fake.call);
    TallySalesForceSendWarning? warning;
    final recovered = await send(
      service,
      force: true,
      confirm: (value) async {
        warning = value;
        return true;
      },
    );
    expect(recovered.single.status, 'sent');
    expect(warning!.existingVoucherFound, isFalse);
    expect(warning!.previousResultUnknown, isTrue);
    expect(warning!.bill.billNumber, 'PE-1');
    expect(warning!.company, f.company);
    expect(fake.sent, ['PE-1']);
    expect((await send(service)).single.status, 'existing');
    expect(fake.sent, hasLength(1));
  });

  test(
    'force of existing bill creates a fresh identity without changing invoice contents',
    () async {
      final fake = f.FakeTally();
      final service = TallyLedgerMappingService(transport: fake.call);
      await send(service);
      final original = fake.accepted.single;
      final results = await send(
        service,
        force: true,
        confirm: (warning) async {
          expect(warning.existingVoucherFound, isTrue);
          return true;
        },
      );
      expect(results.single.status, 'sent');
      expect(fake.accepted, hasLength(2));
      final forced = fake.accepted.last;
      expect(guid(forced), isNot(guid(original)));
      for (final tag in [
        'DATE',
        'VOUCHERNUMBER',
        'REFERENCE',
        'PARTYLEDGERNAME',
        'STOCKITEMNAME',
        'AMOUNT',
      ]) {
        expect(
          XmlDocument.parse(
            forced,
          ).findAllElements(tag).map((e) => e.innerText),
          XmlDocument.parse(
            original,
          ).findAllElements(tag).map((e) => e.innerText),
        );
      }
      expect(
        XmlDocument.parse(
          forced,
        ).findAllElements('VOUCHER').single.getAttribute('ACTION'),
        'Create',
      );
      expect(forced, contains('Force-send attempt:'));
      final log = (await history())['1'] as Map;
      expect(log['forced'], true);
      expect(log['attempts'], hasLength(2));
      expect(log['voucherGuid'], guid(forced));
      expect((await send(service)).single.status, 'existing');
      expect(fake.sent, hasLength(2));
    },
  );

  test(
    'restored backup overrides all stale local statuses and sends in order',
    () async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        key(f.firm, f.company),
        jsonEncode({
          '71': {'status': 'existing'},
          '72': {'status': 'sending'},
          '73': {'status': 'uncertain'},
          '74': {'status': 'sent'},
        }),
      );
      final fake = f.FakeTally();
      var voucherReads = 0;
      final service = TallyLedgerMappingService(
        transport: (body, readOnly) async {
          if (readOnly && body.contains('<TYPE>Voucher</TYPE>')) voucherReads++;
          if (!readOnly) expect(voucherReads, greaterThan(0));
          return fake.call(body, readOnly);
        },
      );
      final selected = [74, 72, 71, 73].map((n) => f.bill('$n')).toList();
      final results = await send(service, bills: selected);
      expect(results.map((r) => r.status), everyElement('sent'));
      expect(fake.sent, ['PE-71', 'PE-72', 'PE-73', 'PE-74']);
      expect(
        (await send(service, bills: selected)).map((r) => r.status),
        everyElement('existing'),
      );
      expect(voucherReads, 2);
      expect(fake.sent, hasLength(4));
    },
  );

  test(
    'an absent forced attempt retries with its persisted identity after restore',
    () async {
      final fake = f.FakeTally()..loseResponse = true;
      final service = TallyLedgerMappingService(transport: fake.call);
      await send(service, force: true, confirm: (_) async => true);
      final originalGuid = guid(fake.accepted.single);
      fake.accepted.clear();
      fake.loseResponse = false;
      expect((await send(service)).single.status, 'sent');
      expect(guid(fake.accepted.single), originalGuid);
      expect((await send(service)).single.status, 'existing');
      expect(fake.sent, hasLength(2));
    },
  );

  test(
    'failed live lookup never treats stale history as proof of absence',
    () async {
      await seed();
      final fake = f.FakeTally()..malformedVouchers = true;
      final service = TallyLedgerMappingService(transport: fake.call);
      await expectLater(send(service), throwsFormatException);
      expect(fake.sent, isEmpty);
      expect((await history())['1']['status'], 'sending');
      fake.malformedVouchers = false;
      expect((await send(service)).single.status, 'sent');
    },
  );

  test(
    'same number for another customer is a conflict, not this bill already sent',
    () async {
      final fake = f.FakeTally()
        ..manualVoucher =
            '<VOUCHER><DATE>20261226</DATE><VOUCHERNUMBER>PE-1</VOUCHERNUMBER>'
            '<PARTYLEDGERNAME>Other customer</PARTYLEDGERNAME></VOUCHER>';
      final service = TallyLedgerMappingService(transport: fake.call);
      final result = (await send(service)).single;
      expect(result.status, 'review');
      expect(result.message, contains('Other customer'));
      expect(fake.sent, isEmpty);
      expect(
        (await send(
          service,
          force: true,
          confirm: (_) async => true,
        )).single.status,
        'sent',
      );
    },
  );

  test(
    'force cancellation and absent confirmation do not write or change history',
    () async {
      await seed();
      final before = await history();
      final fake = f.FakeTally();
      final service = TallyLedgerMappingService(transport: fake.call);
      await expectLater(send(service, force: true), throwsStateError);
      final result = await send(
        service,
        force: true,
        confirm: (_) async => false,
      );
      expect(result.single.status, 'cancelled');
      expect(fake.sent, isEmpty);
      expect(await history(), before);
      expect(
        (await send(
          service,
          force: true,
          confirm: (_) async => true,
        )).single.status,
        'sent',
      );
    },
  );

  test(
    'forced identity is saved before transport writes and survives lost reply and renumbering',
    () async {
      final fake = f.FakeTally()..loseResponse = true;
      final service = TallyLedgerMappingService(
        transport: (body, readOnly) async {
          if (!readOnly) {
            final log = (await history())['1'];
            expect(log['voucherGuid'], guid(body));
            expect(log['status'], 'sending');
          }
          return fake.call(body, readOnly);
        },
      );
      expect(
        (await send(
          service,
          force: true,
          confirm: (_) async => true,
        )).single.status,
        'uncertain',
      );
      final copied = XmlDocument.parse(
        fake.accepted.single,
      ).findAllElements('VOUCHER').single.copy();
      copied.getElement('DATE')!.innerText = '20261101';
      copied.getElement('VOUCHERNUMBER')!.innerText = 'TALLY-NEW-NUMBER';
      fake.accepted.clear();
      fake.manualVoucher = copied.toXmlString();
      fake.loseResponse = false;
      expect((await send(service)).single.status, 'existing');
      expect(fake.sent, hasLength(1));
      expect((await history())['1']['attempts'].single['status'], 'existing');
    },
  );

  test(
    'an old copy does not falsely confirm a newer lost forced attempt',
    () async {
      final fake = f.FakeTally();
      var dropWrite = false;
      final service = TallyLedgerMappingService(
        transport: (body, readOnly) async {
          if (!readOnly && dropWrite) throw TimeoutException('No response');
          return fake.call(body, readOnly);
        },
      );
      await send(service);
      dropWrite = true;
      expect(
        (await send(
          service,
          force: true,
          confirm: (_) async => true,
        )).single.status,
        'uncertain',
      );
      final result = (await send(service)).single;
      expect(result.status, 'review');
      expect(result.message, contains('older copy'));
      expect((await history())['1']['status'], 'sending');
      expect(fake.sent, hasLength(1));
    },
  );

  test('each separately confirmed force has its own identity', () async {
    final fake = f.FakeTally();
    final service = TallyLedgerMappingService(transport: fake.call);
    for (var i = 0; i < 2; i++) {
      await send(service, force: true, confirm: (_) async => true);
    }
    expect(fake.accepted.map(guid).toSet(), hasLength(2));
    expect((await history())['1']['attempts'], hasLength(2));
  });

  test('fresh preflight errors and cancelled bills cannot be forced', () async {
    for (final failure in ['company', 'ledger', 'vouchers', 'cancelled']) {
      final fake = f.FakeTally();
      if (failure == 'company') {
        fake.companiesXml = '<ENVELOPE><COMPANY NAME="Other"/></ENVELOPE>';
      }
      if (failure == 'ledger') {
        fake.masters =
            '<ENVELOPE><COLLECTION><LEDGER NAME="Other"/></COLLECTION></ENVELOPE>';
      }
      if (failure == 'vouchers') fake.malformedVouchers = true;
      final service = TallyLedgerMappingService(transport: fake.call);
      await expectLater(
        send(
          service,
          force: true,
          bills: [
            f
                .bill('1')
                .copyWith(
                  status: failure == 'cancelled' ? 'Cancelled' : 'Billed',
                ),
          ],
          confirm: (_) async =>
              fail('No confirmation should occur before successful preflight'),
        ),
        throwsA(anything),
      );
      expect(fake.sent, isEmpty, reason: failure);
    }
  });

  test(
    'concurrent click cannot force twice while confirmation is open',
    () async {
      final fake = f.FakeTally();
      final service = TallyLedgerMappingService(transport: fake.call);
      final opened = Completer<void>();
      final answer = Completer<bool>();
      final first = send(
        service,
        force: true,
        confirm: (_) {
          opened.complete();
          return answer.future;
        },
      );
      await opened.future;
      await expectLater(
        send(service, force: true, confirm: (_) async => true),
        throwsStateError,
      );
      answer.complete(true);
      expect((await first).single.status, 'sent');
      expect(fake.sent, hasLength(1));
    },
  );

  test(
    'Tally rejection and alteration are not reported as successful forced creation',
    () async {
      final fake = f.FakeTally();
      final service = TallyLedgerMappingService(transport: fake.call);
      fake.responses['PE-1'] =
          '<RESPONSE><ERRORS>1</ERRORS><LINEERROR>Duplicate voucher number</LINEERROR></RESPONSE>';
      final rejected = (await send(
        service,
        force: true,
        confirm: (_) async => true,
      )).single;
      expect(rejected.status, 'failed');
      expect(rejected.message, contains('Tally can still refuse'));
      expect(rejected.technicalDetails, contains('Duplicate voucher number'));
      fake.responses['PE-1'] =
          '<RESPONSE><CREATED>0</CREATED><ALTERED>1</ALTERED><ERRORS>0</ERRORS></RESPONSE>';
      expect(
        (await send(
          service,
          force: true,
          confirm: (_) async => true,
        )).single.status,
        'uncertain',
      );
    },
  );

  test(
    '74,72,71,73 sends 71 then 72 then 73 then 74 with one request in flight',
    () async {
      final fake = f.FakeTally();
      var active = 0;
      final service = TallyLedgerMappingService(
        transport: (body, readOnly) async {
          if (readOnly) return fake.call(body, readOnly);
          expect(++active, 1);
          await Future<void>.delayed(const Duration(milliseconds: 1));
          final result = await fake.call(body, false);
          active--;
          return result;
        },
      );
      await send(
        service,
        bills: [74, 72, 71, 73].map((n) => f.bill('$n')).toList(),
      );
      expect(fake.sent, ['PE-71', 'PE-72', 'PE-73', 'PE-74']);
    },
  );

  test('friendly messages separate actions from raw technical details', () {
    expect(
      tallySalesErrorMessage(TimeoutException('20s')),
      contains('taking too long'),
    );
    expect(
      tallySalesErrorMessage('SocketException: Connection refused'),
      contains('cannot connect'),
    );
    expect(
      tallySalesErrorMessage(const FormatException('XML')),
      contains('could not read'),
    );
    expect(
      tallySalesErrorMessage(StateError('Choose a ledger')),
      'Choose a ledger',
    );
    const result = TallyBillSendOutcome(
      '1',
      'failed',
      'Stock item Soap does not exist',
    );
    expect(result.message, contains('Items & new ledgers'));
    expect(result.technicalDetails, 'Stock item Soap does not exist');
    expect(result.label, 'Not sent');
  });

  for (final width in [390.0, 1280.0]) {
    testWidgets('force confirmation requires acknowledgement and fits $width', (
      tester,
    ) async {
      tester.view.physicalSize = Size(width, 850);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      bool? answer;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () async {
                  answer = await showTallySalesForceConfirmation(
                    context,
                    TallySalesForceSendWarning(
                      bill: f.bill('1'),
                      company: f.company,
                      ledger: 'OM SAI STORES',
                      existingVoucherFound: true,
                      previousResultUnknown: true,
                    ),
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
      expect(find.text('This bill is already in Tally.'), findsOneWidget);
      expect(find.textContaining('Amount: ₹118.00'), findsOneWidget);
      final confirm = find.byKey(const ValueKey('confirm_force_tally_sale'));
      expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(answer, false);
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      final acknowledge = find.byKey(
        const ValueKey('acknowledge_force_tally_sale'),
      );
      await tester.ensureVisible(acknowledge);
      await tester.tap(acknowledge);
      await tester.pumpAndSettle();
      await tester.tap(confirm);
      await tester.pumpAndSettle();
      expect(answer, true);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'screen force action recovers only the chosen bill and keeps other results',
    (tester) async {
      expect(TallyIntegrationService.canConnectToLocalTally, isTrue);
      tester.view.physicalSize = const Size(1280, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final fake = m.MasterTally();
      final plan = await m.prepare(fake);
      await TallyMasterSyncService(transport: fake.call).createAndVerify(plan);
      final service = TallyLedgerMappingService(transport: fake.call);
      final first = m.bill();
      final second = m.bill(id: 'two');
      await service.saveMappings(m.firm, m.company, {
        TallyLedgerMappingService.partyKey(first): 'New & Sons',
      });
      service.cacheLedgers(
        m.firm,
        m.company,
        (await TallyMasterSyncService(
          transport: fake.call,
        ).load(m.company)).ledgers,
      );
      await seed(firm: m.firm, company: m.company, id: first.id);
      fake.entries['Voucher']!.add(
        '<VOUCHER><DATE>20261229</DATE><VOUCHERNUMBER>P-one</VOUCHERNUMBER>'
        '<PARTYLEDGERNAME>Different customer</PARTYLEDGERNAME></VOUCHER>',
      );
      fake.writes.clear();
      await tester.pumpWidget(
        MaterialApp(
          home: TallyLedgerMatchDialog(
            bills: [second, first],
            firm: m.firm,
            service: service,
            autoConnect: false,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Send order: P-one → P-two'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('send_matched_tally_bills')));
      await tester.pumpAndSettle();
      expect(
        fake.writes,
        hasLength(1),
        reason: tester
            .widgetList<Text>(find.byType(Text))
            .map((t) => t.data)
            .join('\n'),
      );
      final sendButton = find.byKey(const ValueKey('send_matched_tally_bills'));
      expect(tester.widget<FilledButton>(sendButton).onPressed, isNotNull);
      expect(find.text('Send 1 bills to Tally'), findsOneWidget);
      final force = find.byKey(ValueKey('force_tally_sale_${first.id}'));
      await tester.ensureVisible(force);
      await tester.pumpAndSettle();
      await tester.tap(force);
      // The sending screen intentionally keeps its progress indicator active
      // while confirmation is open, so it cannot settle until we answer.
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.text('Force send this bill?'), findsOneWidget);
      await tester.tap(
        find.byKey(const ValueKey('acknowledge_force_tally_sale')),
      );
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.byKey(const ValueKey('confirm_force_tally_sale')));
      await tester.pumpAndSettle();
      expect(fake.writes, hasLength(2));
      expect(
        fake.writes.map(
          (body) => XmlDocument.parse(
            body,
          ).findAllElements('VOUCHERNUMBER').single.innerText,
        ),
        ['P-two', 'P-one'],
      );
      expect(find.textContaining('New entry created by Tally'), findsOneWidget);
      expect(find.text('Accepted by Tally'), findsOneWidget);
      expect(find.text('All bills accepted'), findsOneWidget);
      expect(tester.widget<FilledButton>(sendButton).onPressed, isNull);
      await tester.tap(sendButton);
      await tester.pumpAndSettle();
      expect(fake.writes, hasLength(2));
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );
}
