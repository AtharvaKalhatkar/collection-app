import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:daily_collection_app/models/erp_billing_models.dart';
import 'package:daily_collection_app/services/tally_integration_service.dart';
import 'package:daily_collection_app/services/tally_ledger_mapping_service.dart';
import 'package:daily_collection_app/services/tally_master_sync_service.dart';
import 'package:daily_collection_app/services/tally_transfer_status_service.dart';
import 'package:daily_collection_app/widgets/tally_ledger_match_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xml/xml.dart';

const firm = 'Purva Enterprises';
const company = 'Purva Enterprises 2026-27';
const ledgerXml =
    '<ENVELOPE><BODY><DATA><COLLECTION>'
    '<LEDGER NAME="A T A KIRANA &amp; SONS"><PARENT>Sundry Debtors</PARENT>'
    '<PARTYGSTIN>27ABC123</PARTYGSTIN><LEDGERMOBILE>9876543210</LEDGERMOBILE></LEDGER>'
    '<LEDGER NAME="OM SAI STORES"><PARENT>Sundry Debtors</PARENT></LEDGER>'
    '<LEDGER NAME="श्रीराम ट्रेडर्स"><PARENT>Sundry Debtors</PARENT></LEDGER>'
    '</COLLECTION></DATA></BODY></ENVELOPE>';
const successXml =
    '<RESPONSE><CREATED>1</CREATED><ALTERED>0</ALTERED>'
    '<IGNORED>0</IGNORED><ERRORS>0</ERRORS></RESPONSE>';

SalesBillModel bill(
  String id, {
  String name = 'Ata Kirana',
  String business = firm,
  BillingType billingType = BillingType.withGst,
}) => SalesBillModel(
  id: id,
  billNumber: 'PE-$id',
  firm: business,
  routeId: 'r',
  routeName: 'Chakan',
  shopId: id,
  shopName: name,
  billDate: DateTime(2026, 12, 26),
  items: const [
    ErpBillLineItem(
      productId: 'item',
      productName: 'Soap',
      units: 1,
      rate: 100,
      gstPercent: 18,
    ),
  ],
  subtotal: 100,
  totalGst: 18,
  grandTotal: 118,
  pendingBillId: 'pending-$id',
  billingType: billingType,
);

class FakeTally {
  final sent = <String>[];
  final accepted = <String>{};
  final responses = <String, String>{};
  String companiesXml =
      '<ENVELOPE><COLLECTION><COMPANY NAME="$company"/></COLLECTION></ENVELOPE>';
  String masters = ledgerXml;
  bool loseResponse = false;
  bool malformedVouchers = false;
  bool hideVouchers = false;
  String manualVoucher = '';

  Future<String> call(String body, bool readOnly) async {
    final doc = XmlDocument.parse(body);
    if (readOnly) {
      expect(doc.findAllElements('TALLYREQUEST').single.innerText, 'Export');
      final types = doc.findAllElements('TYPE').map((e) => e.innerText);
      if (types.contains('Company')) return companiesXml;
      expect(doc.findAllElements('SVCURRENTCOMPANY').single.innerText, company);
      if (types.contains('Ledger')) return masters;
      if (malformedVouchers) return '<RESPONSE>Unexpected</RESPONSE>';
      return '<ENVELOPE><COLLECTION>$manualVoucher'
          '${hideVouchers ? '' : accepted.map((body) {
                  final voucher = XmlDocument.parse(body).findAllElements('VOUCHER').single;
                  return voucher.toXmlString();
                }).join()}'
          '</COLLECTION></ENVELOPE>';
    }
    final number = doc.findAllElements('VOUCHERNUMBER').single.innerText;
    sent.add(number);
    if (loseResponse) {
      accepted.add(body);
      throw TimeoutException('Response lost');
    }
    final response = responses[number] ?? successXml;
    if (response == successXml) accepted.add(body);
    return response;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('reads actual ledger names and metadata without using aliases as new ledgers', () {
    final list = TallyLedgerMappingService.parseLedgers(ledgerXml);
    expect(list.length, 3);
    expect(list.first.name, 'A T A KIRANA & SONS');
    expect(list.first.gstin, '27ABC123');
    expect(list.first.phone, '9876543210');
    expect(
      () => TallyLedgerMappingService.parseLedgers(
        '<RESPONSE><LINEERROR>Company missing</LINEERROR></RESPONSE>',
      ),
      throwsFormatException,
    );
    expect(
      () => TallyLedgerMappingService.parseLedgers(
        '<ENVELOPE><VOUCHER/></ENVELOPE>',
      ),
      throwsFormatException,
    );
  });

  test(
    'imports UTF16 Tally XML and preserves Marathi names and XML entities',
    () {
      final bytes = Uint8List.fromList([
        255,
        254,
        ...ledgerXml.codeUnits.expand((c) => [c & 255, c >> 8]),
      ]);
      final text = TallyLedgerMappingService.decodeXmlFile(bytes);
      expect(text, ledgerXml);
      expect(
        TallyLedgerMappingService.parseLedgers(text)
            .any((l) => l.name == 'श्रीराम ट्रेडर्स'),
        isTrue,
      );
    },
  );

  test('only unique exact matches auto-select; fuzzy and ambiguous names require choice', () {
    final ledgers = TallyLedgerMappingService.parseLedgers(ledgerXml);
    final exact = TallyLedgerMappingService.match(
      ledgers: ledgers,
      names: [' om sai stores '],
    );
    expect(exact.selected?.name, 'OM SAI STORES');
    final fuzzy = TallyLedgerMappingService.match(
      ledgers: ledgers,
      names: ['Ata Kirana'],
    );
    expect(fuzzy.selected, isNull);
    expect(fuzzy.suggestions.first.name, 'A T A KIRANA & SONS');
    final ambiguous = TallyLedgerMappingService.match(
      ledgers: [
        const TallyRemoteLedger(name: 'ATA'),
        const TallyRemoteLedger(name: 'ata'),
      ],
      names: ['Ata'],
    );
    expect(ambiguous.selected, isNull);
  });

  test('removed saved ledger requires review even if another name now matches exactly', () {
    final result = TallyLedgerMappingService.match(
      ledgers: TallyLedgerMappingService.parseLedgers(ledgerXml),
      names: ['OM SAI STORES'],
      savedName: 'OM SAI OLD LEDGER',
    );
    expect(result.selected, isNull);
    expect(result.status, 'Saved ledger missing');
  });

  test(
    'mappings persist separately by firm, company, outlet and billing type',
    () async {
      final service = TallyLedgerMappingService();
      final gst = bill('outlet');
      final noGst = gst.copyWith(billingType: BillingType.withoutGst);
      await service.saveMappings(firm, company, {
        TallyLedgerMappingService.partyKey(gst): 'ATA GST',
        TallyLedgerMappingService.partyKey(noGst): 'ATA CASH',
      });
      await service.saveMappings('Manas Sales', company, {
        TallyLedgerMappingService.partyKey(gst): 'MANAS ATA',
      });
      final reloaded = TallyLedgerMappingService();
      expect(
        (await reloaded.mappings(firm, company)).values,
        containsAll(['ATA GST', 'ATA CASH']),
      );
      expect((await reloaded.mappings('Manas Sales', company)).values, [
        'MANAS ATA',
      ]);
      expect(await reloaded.mappings(firm, 'Other financial year'), isEmpty);
      expect(await reloaded.lastCompany(firm), company);
      expect(gst.shopName, 'Ata Kirana');
    },
  );

  test('XML uses chosen exact company and ledger in every party field and stable bill GUID', () {
    final invoice = bill('1');
    final result = TallyIntegrationService.generateSalesBillsXml(
      bills: [invoice],
      companyName: 'Purva & Co 2026',
      partyNameOverridesByBillId: {'1': 'श्रीराम & सन्स'},
    );
    final doc = XmlDocument.parse(result);
    expect(
      doc.findAllElements('SVCURRENTCOMPANY').single.innerText,
      'Purva & Co 2026',
    );
    expect(
      doc.findAllElements('PARTYLEDGERNAME').single.innerText,
      'श्रीराम & सन्स',
    );
    expect(doc.findAllElements('LEDGERNAME').first.innerText, 'श्रीराम & सन्स');
    expect(
      doc.findAllElements('GUID').single.innerText,
      TallyIntegrationService.salesVoucherGuid(invoice),
    );
    expect(doc.findAllElements('AMOUNT').first.innerText, '-118.00');
    expect(invoice.shopName, 'Ata Kirana');
  });

  test('local bridge supports read-only ledger requests', () async {
    final client = MockClient((request) async {
      expect(request.url.path, '/api/tally/export');
      expect(request.body, contains('<TYPE>Ledger</TYPE>'));
      return http.Response.bytes(
        utf8.encode(ledgerXml),
        200,
        headers: {'content-type': 'text/xml'},
      );
    });
    final result = await TallyIntegrationService.requestLocalTallyXml(
      xmlBody: TallyLedgerMappingService.collectionRequest(
        type: 'Ledger',
        fields: 'Name',
        company: company,
      ),
      exportRequest: true,
      isWebOverride: true,
      appUriOverride: Uri.parse('http://localhost:5050/'),
      client: client,
    );
    expect(TallyLedgerMappingService.parseLedgers(result).length, 3);
    expect(
      TallyLedgerMappingService.parseLedgers(result).last.name,
      'श्रीराम ट्रेडर्स',
    );
  });

  test(
    'partial failure reports each bill and retries only failed bills',
    () async {
      final fake = FakeTally();
      fake.responses['PE-2'] = '<RESPONSE><CREATED>0</CREATED><ERRORS>1</ERRORS><LINEERROR>Stock item missing</LINEERROR></RESPONSE>';
      final service = TallyLedgerMappingService(transport: fake.call);
      final bills = [bill('1'), bill('2')];
      final map = {'1': 'A T A KIRANA & SONS', '2': 'OM SAI STORES'};
      final first = await service.sendReviewed(
        bills: bills,
        firm: firm,
        company: company,
        ledgerByBill: map,
      );
      expect(first.map((r) => r.status), ['sent', 'failed']);
      expect(first.last.detail, contains('Stock item missing'));
      fake.responses.clear();
      final retry = await service.sendReviewed(
        bills: bills,
        firm: firm,
        company: company,
        ledgerByBill: map,
      );
      expect(retry.map((r) => r.status), ['existing', 'sent']);
      expect(fake.sent, ['PE-1', 'PE-2', 'PE-2']);
      final sentParty = XmlDocument.parse(fake.accepted.first)
          .findAllElements('PARTYLEDGERNAME')
          .single
          .innerText;
      expect(sentParty, map['1']);
    },
  );

  test('uncertain result stops batch, then reconciles accepted voucher before retry', () async {
    final fake = FakeTally()..loseResponse = true;
    final service = TallyLedgerMappingService(transport: fake.call);
    final bills = [bill('1'), bill('2')];
    final map = {'1': 'A T A KIRANA & SONS', '2': 'OM SAI STORES'};
    final first = await service.sendReviewed(
      bills: bills,
      firm: firm,
      company: company,
      ledgerByBill: map,
    );
    expect(first.single.status, 'uncertain');
    expect(fake.sent, ['PE-1']);
    fake.loseResponse = false;
    final retry = await service.sendReviewed(
      bills: bills,
      firm: firm,
      company: company,
      ledgerByBill: map,
    );
    expect(retry.map((r) => r.status), ['existing', 'sent']);
    expect(fake.sent, ['PE-1', 'PE-2']);
  });

  test(
    'explicit Tally rejection without counts can be corrected and retried',
    () async {
      final fake = FakeTally();
      fake.responses['PE-1'] =
          '<RESPONSE><LINEERROR>Stock item missing</LINEERROR></RESPONSE>';
      final service = TallyLedgerMappingService(transport: fake.call);
      final first = await service.sendReviewed(
        bills: [bill('1')],
        firm: firm,
        company: company,
        ledgerByBill: {'1': 'OM SAI STORES'},
      );
      expect(first.single.status, 'failed');
      fake.responses.clear();
      final retry = await service.sendReviewed(
        bills: [bill('1')],
        firm: firm,
        company: company,
        ledgerByBill: {'1': 'OM SAI STORES'},
      );
      expect(retry.single.status, 'sent');
      expect(fake.sent, ['PE-1', 'PE-1']);
    },
  );

  test(
    'fresh live absence after backup restore allows an uncertain bill to retry',
    () async {
      final fake = FakeTally()..loseResponse = true;
      final service = TallyLedgerMappingService(transport: fake.call);
      await service.sendReviewed(
        bills: [bill('1')],
        firm: firm,
        company: company,
        ledgerByBill: {'1': 'OM SAI STORES'},
      );
      final originalGuid = XmlDocument.parse(fake.accepted.single)
          .findAllElements('GUID')
          .single
          .innerText;
      fake.accepted.clear();
      fake.loseResponse = false;
      final retry = await service.sendReviewed(
        bills: [bill('1')],
        firm: firm,
        company: company,
        ledgerByBill: {'1': 'OM SAI STORES'},
      );
      expect(retry.single.status, 'sent');
      expect(fake.sent, ['PE-1', 'PE-1']);
      expect(
        XmlDocument.parse(fake.accepted.single)
            .findAllElements('GUID')
            .single
            .innerText,
        originalGuid,
      );
    },
  );

  test('deleted confirmed sales voucher can be sent again, existing voucher stays protected', () async {
    final fake = FakeTally();
    final service = TallyLedgerMappingService(transport: fake.call);
    await service.saveMappings(firm, company, {});
    Future<TallyTransferState> marker() async =>
        (await TallyTransferStatusService.snapshot()).lookup(
          receipt: false,
          firm: firm,
          id: '1',
          fingerprint: TallyTransferStatusService.salesFingerprint(bill('1')),
        );
    Future<List<TallyBillSendOutcome>> send() => service.sendReviewed(
      bills: [bill('1')],
      firm: firm,
      company: company,
      ledgerByBill: {'1': 'OM SAI STORES'},
    );
    expect((await send()).single.status, 'sent');
    expect((await marker()).confirmed, isTrue);
    fake.accepted.clear();
    expect((await send()).single.status, 'sent');
    final duplicate = (await send()).single;
    expect(duplicate.status, 'existing');
    expect((await marker()).status, 'existing');
    expect(duplicate.detail, contains('Duplicate entry — not sent'));
    expect(duplicate.detail, contains(company));
    expect(duplicate.detail, contains('PE-1'));
    expect(fake.sent, ['PE-1', 'PE-1']);
  });

  test(
    'previously sent invoice cannot resend when voucher export fails',
    () async {
      final fake = FakeTally();
      final service = TallyLedgerMappingService(transport: fake.call);
      Future<List<TallyBillSendOutcome>> send() => service.sendReviewed(
        bills: [bill('1')],
        firm: firm,
        company: company,
        ledgerByBill: {'1': 'OM SAI STORES'},
      );
      await send();
      fake.accepted.clear();
      fake.malformedVouchers = true;
      await expectLater(send(), throwsFormatException);
      expect(fake.sent, ['PE-1']);
    },
  );

  test(
    'redated invoice is found across the full period and is not recreated',
    () async {
      final fake = FakeTally();
      final service = TallyLedgerMappingService(
        transport: (body, readOnly) async {
          final doc = XmlDocument.parse(body);
          if (readOnly &&
              doc
                  .findAllElements('TYPE')
                  .any((e) => e.innerText == 'Voucher')) {
            expect(
              doc.findAllElements('SVFROMDATE').single.innerText,
              '19000101',
            );
            expect(
              doc.findAllElements('SVTODATE').single.innerText,
              '21001231',
            );
          }
          return fake.call(body, readOnly);
        },
      );
      Future<List<TallyBillSendOutcome>> send() => service.sendReviewed(
        bills: [bill('1')],
        firm: firm,
        company: company,
        ledgerByBill: {'1': 'OM SAI STORES'},
      );
      await send();
      final voucher = XmlDocument.parse(fake.accepted.single)
          .findAllElements('VOUCHER')
          .single
          .copy();
      voucher.getElement('DATE')!.innerText = '20261101';
      fake.accepted.clear();
      fake.manualVoucher = voucher.toXmlString();
      expect((await send()).single.status, 'existing');
      expect(fake.sent, ['PE-1']);
    },
  );

  test('duplicate lookup includes derived sales types using Tally sales filter', () async {
    final request = TallyLedgerMappingService.collectionRequest(
      type: 'Voucher',
      fields: 'VoucherNumber',
      company: company,
    );
    expect(request, contains(r'$$IsSales:$VoucherTypeName'));
    final fake = FakeTally()
      ..manualVoucher =
          '<VOUCHER><DATE>20261226</DATE><VOUCHERNUMBER>PE-1</VOUCHERNUMBER><VOUCHERTYPENAME>GST Sales</VOUCHERTYPENAME></VOUCHER>';
    final result = await TallyLedgerMappingService(transport: fake.call)
        .sendReviewed(
          bills: [bill('1')],
          firm: firm,
          company: company,
          ledgerByBill: {'1': 'OM SAI STORES'},
        );
    expect(result.single.status, 'existing');
    expect(fake.sent, isEmpty);
  });

  test('manually imported same date and bill number is skipped even without ERP GUID', () async {
    final fake = FakeTally()
      ..manualVoucher =
          '<VOUCHER><DATE>20261226</DATE><VOUCHERNUMBER>PE-1</VOUCHERNUMBER></VOUCHER>';
    final result = await TallyLedgerMappingService(transport: fake.call)
        .sendReviewed(
          bills: [bill('1')],
          firm: firm,
          company: company,
          ledgerByBill: {'1': 'OM SAI STORES'},
        );
    expect(result.single.status, 'existing');
    expect(fake.sent, isEmpty);
  });

  test('unmatched, cancelled and mixed firm bills never send', () async {
    final fake = FakeTally();
    final service = TallyLedgerMappingService(transport: fake.call);
    for (final bills in [
      [bill('1')],
      [bill('1', business: 'Manas Sales')],
      [bill('1').copyWith(status: 'Cancelled')],
    ]) {
      await expectLater(
        service.sendReviewed(
          bills: bills,
          firm: firm,
          company: company,
          ledgerByBill:
              bills.first.firm == firm && bills.first.status != 'Cancelled'
              ? {}
              : {'1': 'OM SAI STORES'},
        ),
        throwsStateError,
      );
    }
    expect(fake.sent, isEmpty);
  });

  test('missing company, stale ledger or malformed voucher response prevents any write', () async {
    final fake = FakeTally();
    final service = TallyLedgerMappingService(transport: fake.call);
    fake.companiesXml = '<ENVELOPE><COMPANY NAME="Manas"/></ENVELOPE>';
    await expectLater(
      service.sendReviewed(
        bills: [bill('1')],
        firm: firm,
        company: company,
        ledgerByBill: {'1': 'OM SAI STORES'},
      ),
      throwsStateError,
    );
    fake.companiesXml = '<ENVELOPE><COMPANY NAME="$company"/></ENVELOPE>';
    await expectLater(
      service.sendReviewed(
        bills: [bill('1')],
        firm: firm,
        company: company,
        ledgerByBill: {'1': 'Removed ledger'},
      ),
      throwsStateError,
    );
    fake.malformedVouchers = true;
    await expectLater(
      service.sendReviewed(
        bills: [bill('1')],
        firm: firm,
        company: company,
        ledgerByBill: {'1': 'OM SAI STORES'},
      ),
      throwsFormatException,
    );
    expect(fake.sent, isEmpty);
  });

  for (final width in [390.0, 1200.0]) {
    testWidgets(
      'review searches, selects and saves correct ledger at width $width',
      (tester) async {
        tester.view.resetPhysicalSize();
        tester.view.physicalSize = Size(width, 850);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final service = TallyLedgerMappingService();
        service.cacheLedgers(
          firm,
          firm,
          TallyLedgerMappingService.parseLedgers(ledgerXml),
        );
        final invoice = bill('ui-$width');
        await tester.pumpWidget(
          MaterialApp(
            home: TallyLedgerMatchDialog(
              bills: [invoice],
              firm: firm,
              service: service,
              autoConnect: false,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        final exportButton = find.byKey(
          const ValueKey('export_matched_tally_xml'),
        );
        expect(tester.widget<OutlinedButton>(exportButton).onPressed, isNull);
        await tester.scrollUntilVisible(
          find.text('Search / select Tally ledger').hitTestable(),
          100,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(find.text('Search / select Tally ledger'));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('tally_ledger_search')),
          '9876543210',
        );
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(ListTile, 'A T A KIRANA & SONS'));
        await tester.pumpAndSettle();
        expect(
          tester.widget<OutlinedButton>(exportButton).onPressed,
          isNotNull,
        );
        await tester.tap(find.text('Save choices'));
        await tester.pumpAndSettle();
        final saved = await service.mappings(firm, firm);
        expect(
          saved[TallyLedgerMappingService.partyKey(invoice)],
          'A T A KIRANA & SONS',
        );
        expect(invoice.shopName, 'Ata Kirana');
        expect(tester.takeException(), isNull);
      },
    );
  }

  test('sends Purchase vouchers to Tally, records status, skips duplicates, and drafts Sundry Creditors', () async {
    final pb = PurchaseBillModel(
      id: 'pb-1',
      billNumber: 'PUR-001',
      firm: firm,
      supplierName: 'Rekha Distributors',
      supplierGst: '27AAACR1234A1Z5',
      purchaseDate: DateTime(2026, 12, 30),
      items: const [
        ErpBillLineItem(
          productId: 'item',
          productName: 'Dettol Soap',
          units: 10,
          rate: 100,
          gstPercent: 5,
        ),
      ],
      subtotal: 1000,
      totalGst: 50,
      grandTotal: 1050,
    );

    final xmlOut = TallyIntegrationService.generatePurchaseBillsXml(
      bills: [pb],
      companyName: company,
      partyNameOverridesByBillId: {pb.id: 'A T A KIRANA & SONS'},
    );
    expect(xmlOut, contains('VCHTYPE="Purchase"'));
    expect(
      xmlOut,
      contains('<PARTYLEDGERNAME>A T A KIRANA &amp; SONS</PARTYLEDGERNAME>'),
    );
    expect(xmlOut, contains('<SVCURRENTCOMPANY>$company</SVCURRENTCOMPANY>'));

    final fake = FakeTally();
    final service = TallyLedgerMappingService(transport: fake.call);
    final first = await service.sendPurchaseReviewed(
      bills: [pb],
      firm: firm,
      company: company,
      ledgerByBill: {pb.id: 'OM SAI STORES'},
    );
    expect(first.single.status, 'sent');
    expect(fake.sent, ['PUR-001']);

    final snap = await TallyTransferStatusService.snapshot();
    final state = snap.lookup(
      receipt: false,
      purchase: true,
      firm: firm,
      id: pb.id,
      fingerprint: TallyTransferStatusService.purchaseFingerprint(pb),
    );
    expect(state.confirmed, isTrue);

    final second = await service.sendPurchaseReviewed(
      bills: [pb],
      firm: firm,
      company: company,
      ledgerByBill: {pb.id: 'OM SAI STORES'},
    );
    expect(second.single.status, 'existing');
    expect(fake.sent.length, 1);

    final plan = await TallyMasterSyncService(transport: fake.call)
        .planPurchase(
          bills: [pb],
          firm: firm,
          company: company,
          snapshot: TallyMasterSnapshot(
            ledgers: TallyLedgerMappingService.parseLedgers(ledgerXml),
            items: const [TallyStockMaster('Dettol Soap', 'Pcs', '')],
            units: const {'Pcs'},
            groups: const {},
          ),
        );
    expect(plan.parties.single.draft.parentGroup, 'Sundry Creditors');
  });

  testWidgets(
    'TallyLedgerMatchDialog in Purchase mode matches supplier ledger and enables Export XML',
    (tester) async {
      tester.view.resetPhysicalSize();
      tester.view.physicalSize = const Size(1200, 850);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final service = TallyLedgerMappingService();
      service.cacheLedgers(
        firm,
        firm,
        TallyLedgerMappingService.parseLedgers(ledgerXml),
      );
      final pb = PurchaseBillModel(
        id: 'pb-ui-1',
        billNumber: 'PUR-UI-1',
        firm: firm,
        supplierName: 'Ata Kirana',
        purchaseDate: DateTime(2026, 12, 30),
        items: const [
          ErpBillLineItem(
            productId: 'item',
            productName: 'Soap',
            units: 2,
            rate: 50,
            gstPercent: 5,
          ),
        ],
        subtotal: 100,
        totalGst: 5,
        grandTotal: 105,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: TallyLedgerMatchDialog(
            bills: const [],
            purchaseBills: [pb],
            firm: firm,
            service: service,
            autoConnect: false,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('purchase bills'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Search / select Tally ledger').hitTestable(),
        100,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.text('Search / select Tally ledger'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ListTile, 'OM SAI STORES'));
      await tester.pumpAndSettle();

      final exportBtn = find.byKey(const ValueKey('export_matched_tally_xml'));
      expect(tester.widget<OutlinedButton>(exportBtn).onPressed, isNotNull);
      expect(tester.takeException(), isNull);
    },
  );

  test('Tally XML strictly balances Debit and Credit to 0.00 even with multi-line discount rounding drift (M262707755 regression)', () {
    // Matches live Jagdamba Mart bill M262707755 where unrounded discounted
    // lines summed to 12775.1628 vs 2dp XML item sum 12775.18 (+0.02 drift).
    final jagdambaItems = [
      const ErpBillLineItem(
        productId: 'i0',
        productName: 'Item 0',
        units: 24,
        rate: 35.27,
        gstPercent: 5,
      ),
      const ErpBillLineItem(
        productId: 'i1',
        productName: 'Item 1',
        units: 12,
        rate: 160.49,
        gstPercent: 5,
      ),
      const ErpBillLineItem(
        productId: 'i2',
        productName: 'Item 2',
        units: 2,
        rate: 99.38,
        discountPercent: 3,
        gstPercent: 18,
      ),
      const ErpBillLineItem(
        productId: 'i3',
        productName: 'Item 3',
        units: 2,
        rate: 99.38,
        discountPercent: 3,
        gstPercent: 18,
      ),
      const ErpBillLineItem(
        productId: 'i4',
        productName: 'Item 4',
        units: 2,
        rate: 99.38,
        discountPercent: 3,
        gstPercent: 18,
      ),
      const ErpBillLineItem(
        productId: 'i5',
        productName: 'Item 5',
        units: 3,
        rate: 177.19,
        gstPercent: 18,
      ),
      const ErpBillLineItem(
        productId: 'i6',
        productName: 'Item 6',
        units: 3,
        rate: 92.45,
        gstPercent: 18,
      ),
      const ErpBillLineItem(
        productId: 'i7',
        productName: 'Item 7',
        units: 3,
        rate: 92.45,
        gstPercent: 18,
      ),
      const ErpBillLineItem(
        productId: 'i8',
        productName: 'Item 8',
        cases: 2,
        unitsPerCase: 24,
        rate: 84.74,
        discountPercent: 4,
        gstPercent: 18,
      ),
      const ErpBillLineItem(
        productId: 'i9',
        productName: 'Item 9',
        units: 6,
        rate: 139.79,
        gstPercent: 5,
      ),
      const ErpBillLineItem(
        productId: 'i10',
        productName: 'Item 10',
        units: 6,
        rate: 92.44,
        gstPercent: 18,
      ),
      const ErpBillLineItem(
        productId: 'i11',
        productName: 'Item 11',
        units: 3,
        rate: 176.42,
        gstPercent: 18,
      ),
      const ErpBillLineItem(
        productId: 'i12',
        productName: 'Item 12',
        units: 6,
        rate: 61.63,
        gstPercent: 18,
      ),
      const ErpBillLineItem(
        productId: 'i13',
        productName: 'Item 13',
        units: 12,
        rate: 70.99,
        discountPercent: 5,
        gstPercent: 5,
      ),
      const ErpBillLineItem(
        productId: 'i14',
        productName: 'Item 14',
        units: 6,
        rate: 76.28,
        discountPercent: 3,
        gstPercent: 18,
      ),
      const ErpBillLineItem(
        productId: 'i15',
        productName: 'Item 15',
        units: 12,
        rate: 76.26,
        discountPercent: 3,
        gstPercent: 18,
      ),
    ];
    final sb = SalesBillModel(
      id: 'sb_m262707755',
      billNumber: 'M262707755',
      firm: 'Manas Sales',
      routeId: 'r',
      routeName: 'Kuruli Nighoje',
      shopId: 's_jagdamba',
      shopName: 'Jagdamba Mart',
      billDate: DateTime(2026, 12, 31),
      items: jagdambaItems,
      subtotal: 12775.1628,
      totalGst: 1724.879124,
      roundOff: -0.041924,
      grandTotal: 14500.0,
      pendingBillId: 'pb_m262707755',
    );

    final salesXml = TallyIntegrationService.generateSalesBillsXml(
      bills: [sb],
      companyName: 'Manas Sales',
    );
    final salesDoc = XmlDocument.parse(salesXml);
    final voucher = salesDoc.findAllElements('VOUCHER').single;

    int sumLedgerPaise = 0;
    for (final le in voucher.findElements('LEDGERENTRIES.LIST')) {
      final amt = double.parse(le.findElements('AMOUNT').single.innerText);
      sumLedgerPaise += (amt * 100).round();
    }
    int sumInventoryPaise = 0;
    for (final ie in voucher.findElements('ALLINVENTORYENTRIES.LIST')) {
      final amt = double.parse(ie.findElements('AMOUNT').single.innerText);
      sumInventoryPaise += (amt * 100).round();
    }
    expect(sumLedgerPaise + sumInventoryPaise, 0);

    final pb = PurchaseBillModel(
      id: 'pb_drift',
      billNumber: 'PUR-DRIFT-1',
      firm: 'Manas Sales',
      supplierName: 'Reckitt',
      purchaseDate: DateTime(2026, 12, 31),
      items: jagdambaItems,
      subtotal: 12775.1628,
      totalGst: 1724.879124,
      roundOff: -0.041924,
      grandTotal: 14500.0,
    );
    final purchaseXml = TallyIntegrationService.generatePurchaseBillsXml(
      bills: [pb],
      companyName: 'Manas Sales',
    );
    final purchaseDoc = XmlDocument.parse(purchaseXml);
    final pv = purchaseDoc.findAllElements('VOUCHER').single;
    int pLedger = 0;
    for (final le in pv.findElements('LEDGERENTRIES.LIST')) {
      pLedger +=
          (double.parse(le.findElements('AMOUNT').single.innerText) * 100)
              .round();
    }
    int pInv = 0;
    for (final ie in pv.findElements('ALLINVENTORYENTRIES.LIST')) {
      pInv += (double.parse(ie.findElements('AMOUNT').single.innerText) * 100)
          .round();
    }
    expect(pLedger + pInv, 0);
  });
}
