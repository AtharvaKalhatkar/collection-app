import 'dart:async';
import 'dart:convert';

import 'package:daily_collection_app/models/collection_model.dart';
import 'package:daily_collection_app/services/receipt_accounting_service.dart';
import 'package:daily_collection_app/services/tally_receipt_sync_service.dart';
import 'package:daily_collection_app/services/tally_ledger_mapping_service.dart';
import 'package:daily_collection_app/services/tally_transfer_status_service.dart';
import 'package:daily_collection_app/widgets/tally_receipt_sync_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xml/xml.dart';

const purva = 'Purva Enterprises',
    manas = 'Manas Sales',
    company = 'Purva Books';
final day = DateTime(2026, 12, 28);
CollectionModel receipt(
  String id, {
  String shop = 'V Mart',
  String firm = purva,
  PaymentMode mode = PaymentMode.upi,
  double amount = 2000,
  List<BillPaymentAllocation> allocations = const [],
  List<InterFirmJournal> journals = const [],
  bool cashCombined = false,
  bool accounting = false,
  double advance = 0,
  double discount = 0,
  DateTime? date,
  String status = 'received',
  DateTime? cleared,
}) => CollectionModel(
  id: id,
  businessName: firm,
  shopId: shop,
  shopName: shop,
  routeId: 'route',
  routeName: 'Chakan',
  billNumber: 'P1',
  billAmount: 5000,
  collectedAmount: amount,
  paymentMode: mode,
  collectedAt: date ?? day,
  billDate: day,
  bankName: 'Union Bank',
  referenceNumber: 'UTR-12345',
  chequeNumber: '456789',
  billAllocations: allocations,
  interFirmJournals: journals,
  isConsolidatedCash: cashCombined,
  isAccountingReceipt: accounting,
  advanceCredited: advance,
  discountAmount: discount,
  receiptStatus: status,
  chequeClearedAt: cleared,
);

BillPaymentAllocation allocation(
  String bill,
  String firm,
  double amount, {
  String? journal,
  double discount = 0,
  BillingType type = BillingType.withGst,
}) => BillPaymentAllocation(
  pendingBillId: bill,
  billNumber: bill,
  businessName: firm,
  billAmount: 5000,
  amount: amount,
  balanceRemaining: 5000 - amount - discount,
  billDate: day,
  discountAmount: discount,
  billingType: type,
  journalId: journal,
);

Map<String, String> choices(List<TallyReceiptDraft> drafts) => {
  for (final d in drafts)
    for (final e in d.voucher.entries)
      d.ledgerKey(e): d.partyType(e) != null ? '${e.ledger} TALLY' : e.ledger,
};
String field(XmlElement e, String name) => e.getElement(name)?.innerText ?? '';

class FakeReceiptTally {
  final writes = <String>[];
  final billwise = <String, Map<String, String>>{};
  bool omitInterfirmReferences = false;
  bool emptyBillRows = false;
  final remote = <String, Map<String, XmlElement>>{};
  final opening = <String, Map<String, int>>{
    'V Mart TALLY': {
      'P1': 500000,
      'P2': 500000,
      'M1': 500000,
      'TALLY-OTHER': 500000,
    },
    'V Mart [Without GST] TALLY': {'P2': 500000},
    'Other shop TALLY': {'P1': 500000},
  };
  final masters = <String>{
    'V Mart TALLY',
    'V Mart [Without GST] TALLY',
    'Other shop TALLY',
    'Cash',
    'Union Bank',
    'Discount Allowed',
    'Cheques Awaiting Clearance',
    ReceiptAccountingService.interFirmLedger(purva),
    ReceiptAccountingService.interFirmLedger(manas),
  };
  final rejection = <String, String>{};
  bool loseResponse = false,
      hideVouchers = false,
      malformedBills = false,
      badResponse = false,
      tallyIdentifiers = false,
      legacyNarration = false,
      renameOnAccount = false;
  String? importResponse;
  final reads = <String>[];
  int nextId = 1;
  String? _find(XmlDocument doc, String tag) =>
      doc.findAllElements(tag).firstOrNull?.innerText;
  Future<String> call(String body, bool readOnly) async {
    final doc = XmlDocument.parse(body);
    if (readOnly &&
        doc.findAllElements('TYPE').any((e) => e.innerText == 'Company')) {
      return '<ENVELOPE><COLLECTION><COMPANY NAME="$company"/><COMPANY NAME="Manas Books"/></COLLECTION></ENVELOPE>';
    }
    final target = _find(doc, 'SVCURRENTCOMPANY')!;
    if (readOnly) {
      reads.add(body);
      final type = doc
          .findAllElements('COLLECTION')
          .single
          .getElement('TYPE')!
          .innerText;
      if (type == 'Ledger') {
        return '<ENVELOPE><COLLECTION>${masters.map((n) => '<LEDGER NAME="$n"><PARENT>Sundry Debtors</PARENT>${billwise[target]?[n] == null ? "" : "<ISBILLWISEON>${billwise[target]![n]}</ISBILLWISEON>"}</LEDGER>').join()}</COLLECTION></ENVELOPE>';
      }
      if (type == 'Voucher') {
        // Simulate the TDL filter, rather than returning every voucher and
        // accidentally testing only the client's second-stage filter.
        final candidates = (remote[target]?.values ?? <XmlElement>[]).where((
          v,
        ) {
          final guid = field(v, 'GUID');
          final narration = field(v, 'NARRATION');
          return guid == _find(doc, 'PurvaReceiptGuid') ||
              guid == _find(doc, 'PurvaSavedGuid') ||
              field(v, 'MASTERID') == _find(doc, 'PurvaMasterId') ||
              (field(v, 'VOUCHERTYPENAME') == _find(doc, 'PurvaReceiptType') &&
                  (field(v, 'VOUCHERNUMBER') ==
                          _find(doc, 'PurvaReceiptNumber') ||
                      field(v, 'VOUCHERNUMBER') ==
                          _find(doc, 'PurvaLegacyReceiptNumber') ||
                      (_find(doc, 'PurvaReceiptMarker') != null &&
                          narration.contains(
                            _find(doc, 'PurvaReceiptMarker')!,
                          )) ||
                      (_find(doc, 'PurvaVoucherMarker') != null &&
                          narration.contains(
                            _find(doc, 'PurvaVoucherMarker')!,
                          ))));
        });
        return '<ENVELOPE><COLLECTION>${hideVouchers ? '' : candidates.map((v) => v.toXmlString()).join()}</COLLECTION></ENVELOPE>';
      }
      expect(type, 'Bills');
      if (malformedBills) return '<RESPONSE>Unavailable</RESPONSE>';
      final party = _find(doc, 'PurvaReceiptLedger')!;
      final balances = Map<String, int>.from(opening[party] ?? {});
      for (final v in remote[target]?.values ?? <XmlElement>[]) {
        for (final e
            in v
                .findElements('ALLLEDGERENTRIES.LIST')
                .where((e) => field(e, 'LEDGERNAME') == party)) {
          for (final r
              in e
                  .findElements('BILLALLOCATIONS.LIST')
                  .where((r) => field(r, 'BILLTYPE') == 'Agst Ref')) {
            final n = field(r, 'NAME');
            balances[n] =
                (balances[n] ?? 0) -
                (double.parse(field(r, 'AMOUNT')) * 100).round();
          }
        }
      }
      return '<ENVELOPE><COLLECTION>${balances.entries.where((e) => e.value != 0).map((e) => '<BILL NAME="${e.key}"><NAME>${e.key}</NAME><CLOSINGBALANCE>${(-e.value / 100).toStringAsFixed(2)}</CLOSINGBALANCE></BILL>').join()}</COLLECTION></ENVELOPE>';
    }
    writes.add(body);
    final v = doc.findAllElements('VOUCHER').single.copy();
    final number = field(v, 'VOUCHERNUMBER');
    if (rejection[number] != null) return rejection[number]!;
    var id = field(v, 'GUID');
    final wasUpdate = v.getAttribute('ACTION') == 'Alter';
    String masterId;
    if (wasUpdate) {
      final prior = remote[target]!.entries.singleWhere(
        (e) => field(e.value, 'MASTERID') == v.getAttribute('TAGVALUE'),
      );
      id = prior.key;
      masterId = field(prior.value, 'MASTERID');
      expect(v.getAttribute('DATE'), field(prior.value, 'DATE'));
      expect(field(v, 'GUID'), field(prior.value, 'GUID'));
      expect(field(v, 'VOUCHERNUMBER'), field(prior.value, 'VOUCHERNUMBER'));
    } else {
      masterId = '${nextId++}';
    }
    v.children.add(XmlElement(XmlName('MASTERID'), [], [XmlText(masterId)]));
    if (tallyIdentifiers && !wasUpdate) {
      v.getElement('GUID')!.innerText = 'tally-company-${nextId - 1}';
      v.attributes.removeWhere((a) => a.name.local == 'REMOTEID');
      v.getElement('VOUCHERNUMBER')!.innerText = '${5352 + nextId - 1}';
    }
    if (legacyNarration) {
      final narration = v.getElement('NARRATION')!;
      narration.innerText = narration.innerText.replaceFirst(
        RegExp(r' \| ERP Voucher: .*$'),
        '',
      );
    }
    if (renameOnAccount) {
      for (final ref in v.findAllElements('BILLALLOCATIONS.LIST')) {
        if (field(ref, 'BILLTYPE') == 'On Account') {
          ref.getElement('NAME')!.innerText = 'On Account';
        }
      }
    }
    if (omitInterfirmReferences) {
      for (final entry in v.findElements('ALLLEDGERENTRIES.LIST')) {
        if (field(entry, 'LEDGERNAME').contains('Inter-firm Current A/c')) {
          entry.children.removeWhere(
            (e) => e is XmlElement && e.name.local == 'BILLALLOCATIONS.LIST',
          );
        }
      }
    }
    if (emptyBillRows) {
      for (final entry in v.findElements('ALLLEDGERENTRIES.LIST')) {
        entry.children.add(
          XmlDocument.parse(
            '<BILLALLOCATIONS.LIST><NAME></NAME><BILLTYPE></BILLTYPE><AMOUNT>0.00</AMOUNT></BILLALLOCATIONS.LIST>',
          ).rootElement.copy(),
        );
      }
    }
    remote.putIfAbsent(target, () => {})[id] = v;
    if (loseResponse) throw TimeoutException('Network response lost');
    if (badResponse) return '<RESPONSE><IGNORED>1</IGNORED></RESPONSE>';
    if (importResponse != null) return importResponse!;
    return '<RESPONSE><CREATED>${wasUpdate ? 0 : 1}</CREATED><ALTERED>${wasUpdate ? 1 : 0}</ALTERED><ERRORS>0</ERRORS><IGNORED>0</IGNORED></RESPONSE>';
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test(
    'Tally amount formats with currency, balance suffix and blank optional values are accepted',
    () {
      final voucher = XmlDocument.parse('''
      <VOUCHER><DATE>20261229</DATE><VOUCHERTYPENAME>Receipt</VOUCHERTYPENAME>
        <NARRATION>ERP Receipt: amount-format</NARRATION>
        <ALLLEDGERENTRIES.LIST><LEDGERNAME>UNION BANK OF INDIA 0004</LEDGERNAME><AMOUNT>-₹320.00 Dr</AMOUNT>
          <BANKALLOCATIONS.LIST><TRANSACTIONTYPE>Cheque/DD</TRANSACTIONTYPE><INSTRUMENTNUMBER></INSTRUMENTNUMBER><AMOUNT></AMOUNT></BANKALLOCATIONS.LIST>
        </ALLLEDGERENTRIES.LIST>
        <ALLLEDGERENTRIES.LIST><LEDGERNAME>KE MART SUPERMARKETS PVT LTD</LEDGERNAME><AMOUNT>₹320.00 Cr</AMOUNT></ALLLEDGERENTRIES.LIST>
      </VOUCHER>''').rootElement;
      expect(TallyReceiptSyncService.signature(voucher), isNotEmpty);
    },
  );

  test('Tally unit text is ignored when reading an amount', () {
    final voucher = XmlDocument.parse('''
      <VOUCHER><DATE>20261229</DATE><VOUCHERTYPENAME>Receipt</VOUCHERTYPENAME>
        <ALLLEDGERENTRIES.LIST><LEDGERNAME>Cash</LEDGERNAME><AMOUNT>1,512.00 Cr</AMOUNT></ALLLEDGERENTRIES.LIST>
      </VOUCHER>''').rootElement;
    expect(TallyReceiptSyncService.signature(voucher), isNotEmpty);
  });

  Future<List<TallyReceiptOutcome>> send(
    FakeReceiptTally fake,
    List<TallyReceiptDraft> ds, {
    Map<String, String>? map,
    String firm = purva,
    String target = company,
    Map<String, String> refs = const {},
    Set<String> update = const {},
  }) => TallyReceiptSyncService(transport: fake.call).send(
    drafts: ds,
    firm: firm,
    company: target,
    choices: map ?? choices(ds),
    billChoices: refs,
    updateIds: update,
  );

  List<TallyReceiptDraft> crossDrafts() => TallyReceiptSyncService.drafts(
    receipt(
      '873e45e3-f802-4582-9627-b2e989b9b298',
      amount: 320,
      accounting: true,
      mode: PaymentMode.cheque,
      status: 'awaiting_clearance',
      allocations: [
        allocation('P1', purva, 160),
        allocation('M1', manas, 160, journal: 'j'),
      ],
      journals: [
        InterFirmJournal(
          id: 'j',
          number: 'AUTO-cross',
          targetFirm: manas,
          date: day,
          amount: 160,
          narration: 'Inter-firm allocation',
          createdBy: 'A',
        ),
      ],
    ),
  );

  test(
    'receipt 5353 with Tally GUID and legacy narration recovers then sends only destination journal',
    () async {
      final fake = FakeReceiptTally()
        ..tallyIdentifiers = true
        ..legacyNarration = true
        ..renameOnAccount = true
        ..loseResponse = true
        ..hideVouchers = true;
      final all = crossDrafts();
      final source = all.where((d) => d.voucher.firm == purva).toList();
      expect((await send(fake, source)).single.status, 'uncertain');
      expect(fake.writes.length, 1);
      fake
        ..loseResponse = false
        ..hideVouchers = false;
      final service = TallyReceiptSyncService(transport: fake.call);
      final reviewed = await service.review(
        drafts: source,
        firm: purva,
        company: company,
        choices: choices(source),
      );
      expect(reviewed.map((r) => r.status), ['existing']);
      expect(reviewed.first.detail, contains('5353'));
      expect((await send(fake, source)).map((r) => r.status), ['existing']);
      final target = all.where((d) => d.voucher.firm == manas).toList();
      expect(
        (await send(
          fake,
          target,
          firm: manas,
          target: 'Manas Books',
        )).single.status,
        'sent',
      );
      expect(fake.writes.length, 2);
      expect(fake.remote[company]!.length, 1);
      expect(fake.remote['Manas Books']!.length, 1);
      expect(
        fake.reads.any(
          (r) => r.contains('Narration Contains ##PurvaReceiptMarker'),
        ),
        isTrue,
      );
    },
  );

  test('billwise metadata preserves Yes, No and unknown independently', () {
    final ls = TallyLedgerMappingService.parseLedgers(
      '<ENVELOPE>'
      '<LEDGER NAME="Yes"><ISBILLWISEON>Yes</ISBILLWISEON></LEDGER>'
      '<LEDGER NAME="No"><ISBILLWISEON>No</ISBILLWISEON></LEDGER>'
      '<LEDGER NAME="Unknown"/><LEDGER NAME="Invalid"><ISBILLWISEON>maybe</ISBILLWISEON></LEDGER></ENVELOPE>',
    );
    expect(ls.singleWhere((l) => l.name == 'Yes').isBillWiseOn, isTrue);
    expect(ls.singleWhere((l) => l.name == 'No').isBillWiseOn, isFalse);
    expect(ls.singleWhere((l) => l.name == 'Unknown').isBillWiseOn, isNull);
    expect(ls.singleWhere((l) => l.name == 'Invalid').isBillWiseOn, isNull);
  });

  test(
    '5354 non-billwise interfirm receipt verifies and destination sends once',
    () async {
      final fake = FakeReceiptTally()
        ..tallyIdentifiers = true
        ..nextId = 2
        ..omitInterfirmReferences = true;
      fake.billwise[company] = {
        ReceiptAccountingService.interFirmLedger(manas): 'No',
      };
      fake.billwise['Manas Books'] = {
        ReceiptAccountingService.interFirmLedger(purva): 'No',
      };
      final all = crossDrafts();
      final source = all.where((d) => d.voucher.firm == purva).toList();
      final target = all.where((d) => d.voucher.firm == manas).toList();
      expect((await send(fake, source)).single.accepted, isTrue);
      final remote = fake.remote[company]!.values.single;
      expect(field(remote, 'VOUCHERNUMBER'), '5354');
      expect(remote.findAllElements('BILLTYPE').map((e) => e.innerText), [
        'Agst Ref',
      ]);
      expect((await send(fake, source)).single.status, 'existing');
      expect(
        (await send(
          fake,
          target,
          firm: manas,
          target: 'Manas Books',
        )).single.status,
        'sent',
      );
      expect(
        (await send(
          fake,
          target,
          firm: manas,
          target: 'Manas Books',
        )).single.status,
        'existing',
      );
      expect(fake.writes.length, 2);
      expect(fake.reads.any((r) => r.contains('IsBillWiseOn')), isTrue);
    },
  );

  test(
    '5354 empty zero allocation rows reconcile source and destination without duplicates',
    () async {
      final fake = FakeReceiptTally()
        ..tallyIdentifiers = true
        ..nextId = 2
        ..omitInterfirmReferences = true
        ..emptyBillRows = true
        ..loseResponse = true;
      fake.billwise[company] = {
        ReceiptAccountingService.interFirmLedger(manas): 'No',
      };
      fake.billwise['Manas Books'] = {
        ReceiptAccountingService.interFirmLedger(purva): 'No',
      };
      final all = crossDrafts();
      final source = all.where((d) => d.voucher.firm == purva).toList();
      final target = all.where((d) => d.voucher.firm == manas).toList();
      expect((await send(fake, source)).single.status, 'sent');
      fake.loseResponse = false;
      final remote = fake.remote[company]!.values.single;
      expect(field(remote, 'VOUCHERNUMBER'), '5354');
      expect(remote.findAllElements('BILLALLOCATIONS.LIST').length, 4);
      expect((await send(fake, source)).single.status, 'existing');
      expect(
        (await send(
          fake,
          target,
          firm: manas,
          target: 'Manas Books',
        )).single.status,
        'sent',
      );
      expect(
        (await send(
          fake,
          target,
          firm: manas,
          target: 'Manas Books',
        )).single.status,
        'existing',
      );
      expect(fake.writes.length, 2);
      // Deletion permits one recreation after live checks, never duplicate imports.
      fake.remote['Manas Books']!.clear();
      expect(
        (await send(
          fake,
          target,
          firm: manas,
          target: 'Manas Books',
        )).single.status,
        'sent',
      );
      expect(
        (await send(
          fake,
          target,
          firm: manas,
          target: 'Manas Books',
        )).single.status,
        'existing',
      );
      expect(fake.writes.length, 3);
      fake.remote[company]!.clear();
      expect((await send(fake, source)).single.status, 'sent');
      expect((await send(fake, source)).single.status, 'existing');
      expect(fake.writes.length, 4);
      expect(fake.remote[company]!.length, 1);
      expect(fake.remote['Manas Books']!.length, 1);
    },
  );

  for (final change in [
    'name',
    'type',
    'amount',
    'customer missing',
    'bank instrument',
  ]) {
    test('zero-placeholder handling still rejects changed $change', () async {
      final fake = FakeReceiptTally()..emptyBillRows = true;
      final ds = TallyReceiptSyncService.drafts(receipt('placeholder-$change'));
      expect((await send(fake, ds)).single.status, 'sent');
      final remote = fake.remote[company]!.values.single;
      final entries = remote.findElements('ALLLEDGERENTRIES.LIST').toList();
      final placeholder = entries.first
          .findElements('BILLALLOCATIONS.LIST')
          .single;
      switch (change) {
        case 'name':
          placeholder.getElement('NAME')!.innerText = 'KEEP';
        case 'type':
          placeholder.getElement('BILLTYPE')!.innerText = 'On Account';
        case 'amount':
          placeholder.getElement('AMOUNT')!.innerText = '1.00';
        case 'customer missing':
          entries.last.findElements('BILLALLOCATIONS.LIST').first.remove();
        case 'bank instrument':
          remote.findAllElements('INSTRUMENTNUMBER').single.innerText = 'OTHER';
      }
      expect((await send(fake, ds)).single.status, 'review');
      expect(fake.writes.length, 1);
    });
  }

  for (final setting in ['Yes', '', 'invalid']) {
    test(
      'missing interfirm reference stays blocked for billwise setting "$setting"',
      () async {
        final fake = FakeReceiptTally()
          ..omitInterfirmReferences = true
          ..emptyBillRows = true;
        fake.billwise[company] = {
          ReceiptAccountingService.interFirmLedger(manas): setting,
        };
        final source = crossDrafts()
            .where((d) => d.voucher.firm == purva)
            .toList();
        await send(fake, source);
        final result = (await send(fake, source)).single;
        expect(result.status, 'review');
        expect(result.detail, contains('Bill references for'));
        expect(result.detail, contains('Tally none, ERP New Ref'));
        expect(fake.writes.length, 1);
      },
    );
  }

  for (final change in [
    'amount',
    'customer reference',
    'interfirm reference',
    'date',
    'bank ledger',
  ]) {
    test(
      'non-billwise interfirm exemption does not hide changed $change',
      () async {
        final fake = FakeReceiptTally()
          ..omitInterfirmReferences = true
          ..emptyBillRows = true;
        fake.billwise[company] = {
          ReceiptAccountingService.interFirmLedger(manas): 'No',
          'V Mart TALLY': 'No',
        };
        final source = crossDrafts()
            .where((d) => d.voucher.firm == purva)
            .toList();
        await send(fake, source);
        final remote = fake.remote[company]!.values.single;
        final entries = remote.findElements('ALLLEDGERENTRIES.LIST').toList();
        switch (change) {
          case 'amount':
            entries.last.getElement('AMOUNT')!.innerText = '159.00';
          case 'customer reference':
            entries[1].children.removeWhere(
              (e) => e is XmlElement && e.name.local == 'BILLALLOCATIONS.LIST',
            );
          case 'interfirm reference':
            entries.last.children.add(
              XmlDocument.parse(
                '<BILLALLOCATIONS.LIST><NAME>OTHER</NAME><BILLTYPE>New Ref</BILLTYPE><AMOUNT>160</AMOUNT></BILLALLOCATIONS.LIST>',
              ).rootElement.copy(),
            );
          case 'date':
            remote.getElement('DATE')!.innerText = '20261227';
          case 'bank ledger':
            entries.first.getElement('LEDGERNAME')!.innerText = 'Cash';
        }
        final result = (await send(fake, source)).single;
        expect(result.status, 'review');
        expect(result.detail, contains('Tally and ERP differ'));
        expect(fake.writes.length, 1);
      },
    );
  }

  List<TallyReceiptDraft> legacyCrossDrafts() {
    final c = crossDrafts().first.receipt;
    return ReceiptAccountingService.vouchers(
      c,
      legacyInterFirmLayout: true,
    ).map((v) => TallyReceiptDraft(c, v)).toList();
  }

  Future<void> seedLegacy(FakeReceiptTally fake, {bool journal = false}) async {
    final old = legacyCrossDrafts()
        .where((d) => d.voucher.firm == purva)
        .toList();
    for (final d in journal ? old : [old.first]) {
      await fake.call(
        TallyReceiptSyncService.xmlFor(d, company, choices(old), {}),
        false,
      );
    }
  }

  test(
    '320 receipt credits customer 160 and Manas 160 without customer advance',
    () {
      final all = crossDrafts();
      expect(all.length, 2);
      final v = all.first.voucher;
      expect(v.entries.map((e) => e.amount), [320, 160, 160]);
      expect(v.entries.map((e) => e.isDebit), [true, false, false]);
      expect(
        v.entries.last.ledger,
        ReceiptAccountingService.interFirmLedger(manas),
      );
      expect(v.entries[1].references.single.type, 'Agst Ref');
      expect(v.entries.last.references.single.type, 'New Ref');
      expect(
        v.entries
            .expand((e) => e.references)
            .any((r) => r.type == 'On Account'),
        isFalse,
      );
      expect(all.every((d) => d.voucher.isBalanced), isTrue);
      expect(all.last.voucher.firm, manas);
      expect(
        all.last.voucher.entries.first.ledger,
        ReceiptAccountingService.interFirmLedger(purva),
      );
      expect(all.last.voucher.entries.last.references.single.name, 'M1');
    },
  );

  test(
    'legacy 5353 is explicitly altered once, preserving number and bill allocations',
    () async {
      final fake = FakeReceiptTally()
        ..tallyIdentifiers = true
        ..legacyNarration = true
        ..renameOnAccount = true;
      await seedLegacy(fake);
      final source = crossDrafts()
          .where((d) => d.voucher.firm == purva)
          .toList();
      expect((await send(fake, source)).single.status, 'changed');
      expect(fake.writes.length, 1);
      final result = await send(fake, source, update: {source.single.id});
      expect(result.single.status, 'updated');
      expect(fake.remote[company]!.length, 1);
      final v = fake.remote[company]!.values.single;
      expect(field(v, 'VOUCHERNUMBER'), '5353');
      expect(field(v, 'MASTERID'), '1');
      expect(v.toXmlString(), isNot(contains('On Account')));
      expect(
        v.toXmlString(),
        contains(ReceiptAccountingService.interFirmLedger(manas)),
      );
      expect((await send(fake, source)).single.status, 'existing');
      expect(fake.writes.length, 2);
      final target = crossDrafts()
          .where((d) => d.voucher.firm == manas)
          .toList();
      expect(
        (await send(
          fake,
          target,
          firm: manas,
          target: 'Manas Books',
        )).single.status,
        'sent',
      );
    },
  );

  test(
    'existing legacy source journal blocks conversion and destination posting',
    () async {
      final fake = FakeReceiptTally();
      await seedLegacy(fake, journal: true);
      final source = crossDrafts()
          .where((d) => d.voucher.firm == purva)
          .toList();
      final result = await send(fake, source, update: {source.single.id});
      expect(result.single.status, 'review');
      expect(result.single.detail, contains('count that transfer twice'));
      final target = crossDrafts()
          .where((d) => d.voucher.firm == manas)
          .toList();
      expect(
        (await send(
          fake,
          target,
          firm: manas,
          target: 'Manas Books',
        )).single.status,
        'blocked',
      );
      expect(fake.writes.length, 2);
    },
  );

  test(
    'deleting legacy receipt but leaving source journal cannot create a new receipt',
    () async {
      final fake = FakeReceiptTally();
      await seedLegacy(fake, journal: true);
      final source = crossDrafts()
          .where((d) => d.voucher.firm == purva)
          .toList();
      fake.remote[company]!.remove(source.single.id);
      expect((await send(fake, source)).single.status, 'review');
      expect(fake.writes.length, 2);
    },
  );

  test(
    'manual edits to an old receipt block automatic format conversion',
    () async {
      final fake = FakeReceiptTally();
      await seedLegacy(fake);
      fake.remote[company]!.values.single
              .findAllElements('BILLALLOCATIONS.LIST')
              .first
              .getElement('NAME')!
              .innerText =
          'P2';
      final source = crossDrafts()
          .where((d) => d.voucher.firm == purva)
          .toList();
      expect(
        (await send(fake, source, update: {source.single.id})).single.status,
        'review',
      );
      expect(fake.writes.length, 1);
    },
  );

  test(
    'deleted confirmed receipts and destination journal can be recreated once',
    () async {
      final fake = FakeReceiptTally();
      final ds = crossDrafts();
      final source = ds.where((d) => d.voucher.firm == purva).toList();
      final target = ds.where((d) => d.voucher.firm == manas).toList();
      await send(fake, source);
      await send(fake, target, firm: manas, target: 'Manas Books');
      fake.remote[company]!.clear();
      fake.remote['Manas Books']!.clear();
      expect((await send(fake, source)).single.status, 'sent');
      expect(
        (await send(
          fake,
          target,
          firm: manas,
          target: 'Manas Books',
        )).single.status,
        'sent',
      );
      expect((await send(fake, source)).single.status, 'existing');
      expect(
        (await send(
          fake,
          target,
          firm: manas,
          target: 'Manas Books',
        )).single.status,
        'existing',
      );
      expect(fake.writes.length, 4);
      expect(fake.remote[company]!.length, 1);
      expect(fake.remote['Manas Books']!.length, 1);
    },
  );

  test(
    'lost acknowledgement recovers automatically without a second import',
    () async {
      final fake = FakeReceiptTally()
        ..loseResponse = true
        ..tallyIdentifiers = true;
      final ds = TallyReceiptSyncService.drafts(receipt('auto-recover'));
      final result = (await send(fake, ds)).single;
      expect(result.status, 'sent');
      expect(result.detail, contains('5353'));
      expect(fake.writes.length, 1);
      expect((await send(fake, ds)).single.status, 'existing');
      expect(fake.writes.length, 1);
    },
  );

  test(
    'LASTVCHID-only response is confirmed through live content and saved',
    () async {
      final fake = FakeReceiptTally()
        ..tallyIdentifiers = true
        ..importResponse =
            '<ENVELOPE><HEADER><STATUS>1</STATUS></HEADER><BODY><DATA><IMPORTRESULT><LASTVCHID>1</LASTVCHID></IMPORTRESULT></DATA></BODY></ENVELOPE>';
      final ds = TallyReceiptSyncService.drafts(receipt('last-id'));
      expect((await send(fake, ds)).single.status, 'sent');
      final prefs = await SharedPreferences.getInstance();
      final history =
          jsonDecode(
                prefs.getString(
                  'app_tally_receipt_history_v1:${TallyLedgerMappingService.scope(purva, company)}',
                )!,
              )
              as Map;
      expect(history[ds.single.id]['tallyMasterId'], '1');
      expect(history[ds.single.id]['tallyGuid'], 'tally-company-1');
      expect(history[ds.single.id]['tallyNumber'], '5353');
      expect(
        fake.reads.any(
          (r) => r.contains('<PurvaMasterId TYPE="String">1</PurvaMasterId>'),
        ),
        isTrue,
      );
    },
  );

  test(
    'legacy automatic-numbered receipt is recognised after clearing local storage',
    () async {
      final fake = FakeReceiptTally()
        ..tallyIdentifiers = true
        ..legacyNarration = true;
      final ds = TallyReceiptSyncService.drafts(receipt('legacy-auto'));
      await send(fake, ds);
      SharedPreferences.setMockInitialValues({});
      expect((await send(fake, ds)).single.status, 'existing');
      expect(fake.writes.length, 1);
    },
  );

  test(
    'legacy marker candidates still require exact amounts and bill allocations',
    () async {
      final fake = FakeReceiptTally()
        ..tallyIdentifiers = true
        ..legacyNarration = true;
      final ds = TallyReceiptSyncService.drafts(receipt('changed-ref'));
      await send(fake, ds);
      final v = fake.remote[company]!.values.single;
      v
              .findAllElements('BILLALLOCATIONS.LIST')
              .single
              .getElement('NAME')!
              .innerText =
          'P2';
      final result = (await send(fake, ds)).single;
      expect(result.status, 'review');
      expect(result.detail, contains('5353'));
      expect(fake.writes.length, 1);
    },
  );

  test(
    'duplicated receipt identity remains blocked even if both copies match',
    () async {
      final fake = FakeReceiptTally()
        ..tallyIdentifiers = true
        ..legacyNarration = true;
      final ds = TallyReceiptSyncService.drafts(receipt('two-matches'));
      await send(fake, ds);
      final copy = fake.remote[company]!.values.single.copy();
      copy.getElement('GUID')!.innerText = 'second-tally-guid';
      copy.getElement('MASTERID')!.innerText = '99';
      copy.getElement('VOUCHERNUMBER')!.innerText = '9999';
      fake.remote[company]!['second'] = copy;
      expect((await send(fake, ds)).single.status, 'review');
      expect(fake.writes.length, 1);
    },
  );

  test(
    'receipt reference must match completely, not just a UUID prefix',
    () async {
      final fake = FakeReceiptTally()
        ..tallyIdentifiers = true
        ..legacyNarration = true;
      await send(
        fake,
        TallyReceiptSyncService.drafts(receipt('same-prefix-long')),
      );
      final ds = TallyReceiptSyncService.drafts(receipt('same-prefix'));
      expect((await send(fake, ds)).single.status, 'sent');
      expect(fake.writes.length, 2);
    },
  );

  test('target journal cannot bypass a missing source receipt', () async {
    final fake = FakeReceiptTally();
    final ds = crossDrafts();
    final target = ds.where((d) => d.voucher.firm == manas).toList();
    final result = await send(fake, target, firm: manas, target: 'Manas Books');
    expect(result.single.status, 'blocked');
    expect(result.single.detail, contains('Receipt'));
    expect(fake.writes, isEmpty);
  });

  test(
    'target journal requires live source receipt, not an extra source journal',
    () async {
      final fake = FakeReceiptTally();
      final ds = crossDrafts();
      final source = ds.where((d) => d.voucher.firm == purva).toList();
      final target = ds.where((d) => d.voucher.firm == manas).toList();
      expect(source.length, 1);
      await send(fake, source);
      fake.remote[company]!.remove(source.single.id);
      expect(
        (await send(
          fake,
          target,
          firm: manas,
          target: 'Manas Books',
        )).single.status,
        'blocked',
      );
      expect(fake.remote['Manas Books'], isNull);
      expect((await send(fake, source)).single.status, 'sent');
      expect(
        (await send(
          fake,
          target,
          firm: manas,
          target: 'Manas Books',
        )).single.status,
        'sent',
      );
      expect(fake.remote[company]!.length, 1);
    },
  );

  test('uncertain source receipt blocks the destination journal', () async {
    final fake = FakeReceiptTally()
      ..loseResponse = true
      ..hideVouchers = true;
    final ds = crossDrafts();
    final source = ds.where((d) => d.voucher.firm == purva).toList();
    final target = ds.where((d) => d.voucher.firm == manas).toList();
    await send(fake, source);
    final results = await TallyReceiptSyncService(transport: fake.call).review(
      drafts: source,
      firm: purva,
      company: company,
      choices: choices(source),
    );
    expect(results.single.status, 'review');
    expect(
      (await send(
        fake,
        target,
        firm: manas,
        target: 'Manas Books',
      )).single.status,
      'blocked',
    );
    expect(fake.writes.length, 1);
  });

  test(
    'date correction retains Tally automatic number, GUID and Master ID',
    () async {
      final fake = FakeReceiptTally()
        ..tallyIdentifiers = true
        ..legacyNarration = true;
      final ds = TallyReceiptSyncService.drafts(receipt('native-update'));
      await send(fake, ds);
      final changed = TallyReceiptSyncService.drafts(
        receipt('native-update', date: DateTime(2026, 12, 29)),
      );
      expect((await send(fake, changed)).single.status, 'changed');
      expect(
        (await send(fake, changed, update: {changed.single.id})).single.status,
        'updated',
      );
      expect(fake.remote[company]!.length, 1);
      final v = fake.remote[company]!.values.single;
      expect(field(v, 'GUID'), 'tally-company-1');
      expect(field(v, 'MASTERID'), '1');
      expect(field(v, 'VOUCHERNUMBER'), '5353');
      expect(field(v, 'DATE'), '20261229');
    },
  );

  test(
    'cancelled automatic-numbered legacy receipt is not confirmed',
    () async {
      final fake = FakeReceiptTally()
        ..tallyIdentifiers = true
        ..legacyNarration = true;
      final ds = TallyReceiptSyncService.drafts(receipt('cancelled-native'));
      await send(fake, ds);
      fake.remote[company]!.values.single.children.add(
        XmlElement(XmlName('ISCANCELLED'), [], [XmlText('Yes')]),
      );
      expect((await send(fake, ds)).single.status, 'review');
      expect(fake.writes.length, 1);
    },
  );

  test(
    'a confirmed deleted automatic-numbered receipt can be recreated once',
    () async {
      final fake = FakeReceiptTally()
        ..tallyIdentifiers = true
        ..legacyNarration = true;
      final ds = TallyReceiptSyncService.drafts(receipt('deleted-native'));
      await send(fake, ds);
      fake.remote[company]!.clear();
      expect((await send(fake, ds)).single.status, 'sent');
      expect((await send(fake, ds)).single.status, 'existing');
      expect(fake.writes.length, 2);
    },
  );

  test(
    'LASTVCHID without visible matching content never authorises a retry',
    () async {
      final fake = FakeReceiptTally()
        ..hideVouchers = true
        ..importResponse = '<RESPONSE><LASTVCHID>1</LASTVCHID></RESPONSE>';
      final ds = TallyReceiptSyncService.drafts(receipt('id-not-proof'));
      expect((await send(fake, ds)).single.status, 'uncertain');
      expect((await send(fake, ds)).single.status, 'review');
      expect(fake.writes.length, 1);
      final prefs = await SharedPreferences.getInstance();
      final history =
          jsonDecode(
                prefs.getString(
                  'app_tally_receipt_history_v1:${TallyLedgerMappingService.scope(purva, company)}',
                )!,
              )
              as Map;
      expect(history[ds.single.id]['status'], 'uncertain');
      expect(history[ds.single.id]['tallyMasterId'], '1');
    },
  );

  test(
    'Tally-generated bank defaults on a mapped holding ledger do not hide the receipt',
    () async {
      final fake = FakeReceiptTally()
        ..tallyIdentifiers = true
        ..legacyNarration = true
        ..renameOnAccount = true;
      final ds = crossDrafts()
          .where((d) => d.voucher.type == 'Receipt')
          .toList();
      final map = {
        ...choices(ds),
        'account:Cheques Awaiting Clearance': 'Union Bank',
      };
      await send(fake, ds, map: map);
      final entry = fake.remote[company]!.values.single
          .findElements('ALLLEDGERENTRIES.LIST')
          .first;
      entry.children.add(
        XmlDocument.parse(
          '<BANKALLOCATIONS.LIST><TRANSACTIONTYPE>Cheque/DD</TRANSACTIONTYPE><INSTRUMENTNUMBER></INSTRUMENTNUMBER><INSTRUMENTDATE>20261228</INSTRUMENTDATE><BANKNAME></BANKNAME><AMOUNT>-320.00</AMOUNT></BANKALLOCATIONS.LIST>',
        ).rootElement.copy(),
      );
      SharedPreferences.setMockInitialValues({});
      expect((await send(fake, ds, map: map)).single.status, 'existing');
      expect(fake.writes.length, 1);
    },
  );

  test(
    'explicitly requested bank transaction details still require an exact match',
    () async {
      final fake = FakeReceiptTally()
        ..tallyIdentifiers = true
        ..legacyNarration = true;
      final ds = TallyReceiptSyncService.drafts(receipt('bank-changed'));
      await send(fake, ds);
      fake.remote[company]!.values.single
              .findAllElements('INSTRUMENTNUMBER')
              .single
              .innerText =
          'OTHER-UTR';
      expect((await send(fake, ds)).single.status, 'review');
      expect(fake.writes.length, 1);
    },
  );

  test(
    'UPI receipt uses actual ledger, bank, exact bill and retains payment metadata',
    () async {
      final fake = FakeReceiptTally();
      final ds = TallyReceiptSyncService.drafts(receipt('upi'));
      final result = await send(fake, ds);
      expect(result.single.status, 'sent');
      final v = fake.remote[company]!.values.single;
      final entries = v.findElements('ALLLEDGERENTRIES.LIST').toList();
      expect(field(entries[0], 'LEDGERNAME'), 'Union Bank');
      expect(field(entries[0], 'AMOUNT'), '-2000.00');
      expect(field(entries[1], 'LEDGERNAME'), 'V Mart TALLY');
      expect(field(entries[1], 'AMOUNT'), '2000.00');
      expect(v.findAllElements('BILLTYPE').single.innerText, 'Agst Ref');
      expect(v.findAllElements('NAME').single.innerText, 'P1');
      expect(
        v.findAllElements('INSTRUMENTNUMBER').single.innerText,
        'UTR-12345',
      );
      expect(field(v, 'NARRATION'), contains('UPI'));
      expect(v.findAllElements('TRANSACTIONTYPE').single.innerText, 'UPI');
      final remaining = await TallyReceiptSyncService(
        transport: fake.call,
      ).bills(company, 'V Mart TALLY');
      expect(
        remaining.singleWhere((b) => b.name == 'P1').availablePaise,
        300000,
      );
      expect((await send(fake, ds)).single.status, 'existing');
      expect(fake.writes.length, 1);
    },
  );

  test('mapped Marathi outlet is used in every Tally ledger field', () async {
    final fake = FakeReceiptTally();
    final ds = TallyReceiptSyncService.drafts(
      receipt('marathi', shop: 'साई किराणा स्टोअर्स'),
    );
    final map = choices(ds);
    for (final entry in ds.single.voucher.entries) {
      if (ds.single.partyType(entry) != null) {
        map[ds.single.ledgerKey(entry)] = 'V Mart TALLY';
      }
    }
    expect((await send(fake, ds, map: map)).single.status, 'sent');
    final doc = XmlDocument.parse(fake.writes.single);
    expect(
      doc.findAllElements('BANKPARTYNAME').single.innerText,
      'V Mart TALLY',
    );
    expect(
      doc.findAllElements('PARTYLEDGERNAME').single.innerText,
      'V Mart TALLY',
    );
    expect(doc.findAllElements('LEDGERNAME').map((e) => e.innerText), [
      'Union Bank',
      'V Mart TALLY',
    ]);
  });

  test(
    'bank mode defaults and overrides persist per receipt and company',
    () async {
      for (final mode in [PaymentMode.upi, PaymentMode.netBanking]) {
        final ds = TallyReceiptSyncService.drafts(
          receipt('mode-${mode.name}', mode: mode),
        );
        final expected = mode == PaymentMode.upi ? 'UPI' : 'e-Fund Transfer';
        final xml = XmlDocument.parse(
          TallyReceiptSyncService.xmlFor(ds.single, company, choices(ds), {}),
        );
        expect(
          xml.findAllElements('TRANSACTIONTYPE').single.innerText,
          expected,
        );
      }
      final fake = FakeReceiptTally();
      final service = TallyReceiptSyncService(transport: fake.call);
      final ds = TallyReceiptSyncService.drafts(receipt('override'));
      for (final type in TallyReceiptDraft.bankTransactionTypes) {
        final map = {
          ...choices(ds),
          ds.single.bankTypeKey: type,
          if (type == 'Cheque/DD') ds.single.chequeBankKey: 'HDFC Bank',
        };
        await service.saveMappings(purva, company, map, {});
        final saved = await service.mappings(purva, company);
        final xml = XmlDocument.parse(
          TallyReceiptSyncService.xmlFor(ds.single, company, saved, {}),
        );
        expect(xml.findAllElements('TRANSACTIONTYPE').single.innerText, type);
      }
      expect(
        (await service.mappings(manas, 'Manas Books'))[ds.single.bankTypeKey],
        isNull,
      );
      final cash = TallyReceiptSyncService.drafts(
        receipt('cash-type', mode: PaymentMode.cash),
      );
      expect(
        XmlDocument.parse(
          TallyReceiptSyncService.xmlFor(
            cash.single,
            company,
            choices(cash),
            {},
          ),
        ).findAllElements('BANKALLOCATIONS.LIST'),
        isEmpty,
      );
    },
  );

  test(
    'deleted confirmed receipt is recreated after live bill and voucher checks',
    () async {
      final fake = FakeReceiptTally();
      final ds = TallyReceiptSyncService.drafts(
        receipt('deleted', amount: 5000),
      );
      expect((await send(fake, ds)).single.status, 'sent');
      Future<TallyTransferState> marker() async =>
          (await TallyTransferStatusService.snapshot()).lookup(
            receipt: true,
            firm: purva,
            id: ds.single.id,
            fingerprint: TallyTransferStatusService.receiptFingerprint(
              ds.single.receipt,
            ),
          );
      expect((await marker()).confirmed, isTrue);
      fake.remote[company]!.clear();
      final service = TallyReceiptSyncService(transport: fake.call);
      final result = await service.review(
        drafts: ds,
        firm: purva,
        company: company,
        choices: choices(ds),
      );
      expect(result.single.status, 'ready');
      expect(result.single.detail, contains('no longer in this Tally company'));
      expect((await marker()).status, 'missing');
      expect((await send(fake, ds)).single.status, 'sent');
      expect((await marker()).confirmed, isTrue);
      final duplicate = (await send(fake, ds)).single;
      expect(duplicate.status, 'existing');
      expect(duplicate.detail, contains('Duplicate entry — not sent'));
      expect(duplicate.detail, contains(company));
      expect(duplicate.detail, contains(ds.single.voucher.number));
      expect(fake.remote[company]!.length, 1);
      expect(fake.writes.length, 2);
    },
  );

  test(
    'resend after deletion still refuses settled bills and failed live reads',
    () async {
      final fake = FakeReceiptTally();
      final ds = TallyReceiptSyncService.drafts(receipt('deleted-blocked'));
      await send(fake, ds);
      fake.remote[company]!.clear();
      fake.malformedBills = true;
      expect((await send(fake, ds)).single.status, 'verification_failed');
      fake.malformedBills = false;
      fake.opening['V Mart TALLY']!['P1'] = 0;
      expect((await send(fake, ds)).single.status, 'bill_missing');
      expect(fake.writes.length, 1);
    },
  );

  test(
    'multiple bills, discount and advance remain balanced with separate references',
    () async {
      final fake = FakeReceiptTally();
      final ds = TallyReceiptSyncService.drafts(
        receipt(
          'multi',
          amount: 3100,
          advance: 100,
          allocations: [
            allocation('P1', purva, 2000, discount: 50),
            allocation('P2', purva, 1000),
          ],
        ),
      );
      expect((await send(fake, ds)).single.status, 'sent');
      final v = fake.remote[company]!.values.single;
      expect(v.findAllElements('BILLTYPE').map((e) => e.innerText), [
        'Agst Ref',
        'Agst Ref',
        'On Account',
      ]);
      expect(
        v.findAllElements('LEDGERNAME').map((e) => e.innerText),
        contains('Discount Allowed'),
      );
      expect(
        v
            .findElements('ALLLEDGERENTRIES.LIST')
            .fold<double>(
              0,
              (sum, e) => sum + double.parse(field(e, 'AMOUNT')),
            ),
        0,
      );
    },
  );

  test(
    'consolidated cash produces one cash portion in each company and no bank/JV',
    () async {
      final fake = FakeReceiptTally();
      final ds = TallyReceiptSyncService.drafts(
        receipt(
          'cash',
          mode: PaymentMode.cash,
          amount: 6000,
          cashCombined: true,
          allocations: [
            allocation('P1', purva, 2000),
            allocation('M1', manas, 4000),
          ],
        ),
      );
      expect(ds.length, 2);
      expect(ds.map((d) => d.id).toSet().length, 2);
      for (final f in [purva, manas]) {
        final part = ds.where((d) => d.voucher.firm == f).toList();
        final target = f == purva ? company : 'Manas Books';
        expect(
          (await send(fake, part, firm: f, target: target)).single.status,
          'sent',
        );
        final v = fake.remote[target]!.values.single;
        expect(field(v, 'VOUCHERTYPENAME'), 'Receipt');
        expect(
          field(v.findElements('ALLLEDGERENTRIES.LIST').first, 'LEDGERNAME'),
          'Cash',
        );
      }
      expect(fake.writes.join(), isNot(contains('BANKALLOCATIONS')));
    },
  );

  test(
    'cross-firm receipt sends bank only to receiver and linked balanced journals to both',
    () async {
      final fake = FakeReceiptTally();
      final journal = InterFirmJournal(
        id: 'j',
        number: 'JV1',
        targetFirm: manas,
        date: day,
        amount: 4000,
        narration: 'For Manas bill',
        createdBy: 'Akash',
      );
      final ds = TallyReceiptSyncService.drafts(
        receipt(
          'cross',
          amount: 6000,
          accounting: true,
          journals: [journal],
          allocations: [
            allocation('P1', purva, 2000),
            allocation('M1', manas, 4000, journal: 'j'),
          ],
        ),
      );
      expect(ds.length, 3);
      for (final f in [purva, manas]) {
        final results = await send(
          fake,
          ds.where((d) => d.voucher.firm == f).toList(),
          firm: f,
          target: f == purva ? company : 'Manas Books',
        );
        expect(results.every((r) => r.status == 'sent'), isTrue);
      }
      expect(
        fake.remote['Manas Books']!.values.single.toXmlString(),
        isNot(contains('Union Bank')),
      );
      expect(
        fake.remote[company]!.values
            .where((v) => field(v, 'VOUCHERTYPENAME') == 'Receipt')
            .length,
        1,
      );
    },
  );

  test(
    'a failing source receipt blocks its dependent journal with an actionable reason',
    () async {
      final fake = FakeReceiptTally();
      final ds = TallyReceiptSyncService.drafts(
        receipt(
          'blocked',
          amount: 2000,
          accounting: true,
          journals: [
            InterFirmJournal(
              id: 'j',
              number: 'JV1',
              targetFirm: manas,
              date: day,
              amount: 2000,
              narration: '',
              createdBy: 'A',
            ),
          ],
          allocations: [allocation('M1', manas, 2000, journal: 'j')],
        ),
      );
      fake.rejection['RC-blocked'] =
          '<RESPONSE><LINEERROR>Bank ledger is not available</LINEERROR></RESPONSE>';
      final result = await send(
        fake,
        ds.where((d) => d.voucher.firm == purva).toList(),
      );
      expect(result.map((r) => r.status), ['failed', 'blocked']);
      expect(result.first.detail, contains('Bank ledger is not available'));
      expect(fake.writes.length, 1);
    },
  );

  test(
    'missing party/bank and bill references are explicit; corrected bill mapping persists',
    () async {
      final fake = FakeReceiptTally();
      final ds = TallyReceiptSyncService.drafts(receipt('missing'));
      var map = choices(ds)..remove('account:Union Bank');
      var result = await send(fake, ds, map: map);
      expect(result.single.status, 'unmatched');
      expect(result.single.detail, contains('Union Bank'));
      fake.opening['V Mart TALLY']!.remove('P1');
      result = await send(fake, ds);
      expect(result.single.status, 'bill_missing');
      expect(result.single.detail, contains('P1'));
      expect(fake.writes, isEmpty);
      final refs = {
        TallyReceiptDraft.billKey('V Mart TALLY', 'P1'): 'TALLY-OTHER',
      };
      expect((await send(fake, ds, refs: refs)).single.status, 'sent');
      expect(
        fake.remote[company]!.values.single
            .findAllElements('NAME')
            .single
            .innerText,
        'TALLY-OTHER',
      );
      expect(
        await TallyReceiptSyncService().billMappings(purva, company),
        refs,
      );
    },
  );

  test(
    'With/Without GST reuse saved sales aliases without merging firms or categories',
    () async {
      final c = receipt(
        'gst',
        allocations: [
          allocation('P1', purva, 1000),
          allocation('P2', purva, 1000, type: BillingType.withoutGst),
        ],
      );
      final ds = TallyReceiptSyncService.drafts(c);
      final service = TallyReceiptSyncService();
      await service.ledgers.saveMappings(purva, company, {
        jsonEncode(['V Mart', 'withGst']): 'GST PARTY',
        jsonEncode(['V Mart', 'withoutGst']): 'RETAIL PARTY',
      });
      final map = await service.mappings(purva, company);
      final partyEntries = ds.single.voucher.entries
          .where((e) => ds.single.partyType(e) != null)
          .toList();
      expect(partyEntries.map((e) => map[ds.single.ledgerKey(e)]), [
        'GST PARTY',
        'RETAIL PARTY',
      ]);
      expect(await service.mappings(manas, company), isEmpty);
      expect(await service.mappings(purva, 'Other Company'), isEmpty);
    },
  );

  test(
    'overpayment, settled bill, malformed response and wrong company never write',
    () async {
      final fake = FakeReceiptTally();
      final ds = TallyReceiptSyncService.drafts(receipt('over', amount: 6000));
      expect((await send(fake, ds)).single.detail, contains('exceeds'));
      fake.opening['V Mart TALLY']!['P1'] = 0;
      expect((await send(fake, ds)).single.status, 'bill_missing');
      fake.malformedBills = true;
      expect((await send(fake, ds)).single.status, 'verification_failed');
      await expectLater(
        send(fake, ds, target: 'Wrong company'),
        throwsStateError,
      );
      await expectLater(send(fake, ds, firm: manas), throwsStateError);
      await expectLater(send(fake, [ds.single, ds.single]), throwsStateError);
      expect(fake.writes, isEmpty);
    },
  );

  test(
    'multiple receipts for one bill refresh its remaining balance before each write',
    () async {
      final fake = FakeReceiptTally();
      final ds = [
        for (final id in ['first', 'second'])
          ...TallyReceiptSyncService.drafts(receipt(id, amount: 3000)),
      ];
      expect((await send(fake, ds)).map((r) => r.status), ['sent', 'review']);
      expect(fake.writes.length, 1);
    },
  );

  test(
    'exact Tally rejection is retained, successful receipts skipped on corrected retry',
    () async {
      final fake = FakeReceiptTally();
      final ds = [
        for (final id in ['a', 'b'])
          ...TallyReceiptSyncService.drafts(receipt(id, amount: 1000)),
      ];
      fake.rejection['RC-b'] =
          '<RESPONSE><CREATED>0</CREATED><ERRORS>1</ERRORS><LINEERROR>Voucher date is outside the financial year</LINEERROR></RESPONSE>';
      final result = await send(fake, ds);
      expect(result.map((r) => r.status), ['sent', 'failed']);
      expect(result.last.detail, 'Voucher date is outside the financial year');
      fake.rejection.clear();
      expect((await send(fake, ds)).map((r) => r.status), ['existing', 'sent']);
      expect(fake.writes.length, 3);
    },
  );

  test(
    'lost response stops batch; retry reconciles remotely, even after local storage clear',
    () async {
      final fake = FakeReceiptTally()
        ..loseResponse = true
        ..hideVouchers = true;
      final ds = [
        for (final id in ['a', 'b'])
          ...TallyReceiptSyncService.drafts(receipt(id, amount: 1000)),
      ];
      expect((await send(fake, ds)).single.status, 'uncertain');
      expect(fake.writes.length, 1);
      fake.loseResponse = false;
      fake.hideVouchers = false;
      SharedPreferences.setMockInitialValues({});
      expect((await send(fake, ds)).map((r) => r.status), ['existing', 'sent']);
      expect(fake.writes.length, 2);
    },
  );

  test(
    'uncertain transfer missing remotely is blocked, not blindly resent',
    () async {
      final fake = FakeReceiptTally()
        ..loseResponse = true
        ..hideVouchers = true;
      final ds = TallyReceiptSyncService.drafts(receipt('lost'));
      await send(fake, ds);
      fake.hideVouchers = true;
      expect((await send(fake, ds)).single.status, 'review');
      expect(fake.writes.length, 1);
    },
  );

  Future<Map> historyFor(TallyReceiptDraft d) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(
      'app_tally_receipt_history_v1:${TallyLedgerMappingService.scope(d.voucher.firm, company)}',
    )!;
    return (jsonDecode(raw) as Map)[d.id] as Map;
  }

  Future<void> makeUnconfirmed(
    FakeReceiptTally fake,
    List<TallyReceiptDraft> ds,
  ) async {
    fake
      ..loseResponse = true
      ..hideVouchers = true;
    expect((await send(fake, ds)).single.status, 'uncertain');
    fake
      ..loseResponse = false
      ..hideVouchers = false;
  }

  Future<TallyReceiptOutcome> recover(
    FakeReceiptTally fake,
    TallyReceiptDraft d,
  ) => TallyReceiptSyncService(transport: fake.call).confirmMissingTransfer(
    draft: d,
    firm: d.voucher.firm,
    company: company,
    choices: choices([d]),
  );

  test(
    'deleted uncertain cross-firm receipt recovers without posting and can send both firms once',
    () async {
      final fake = FakeReceiptTally();
      final all = crossDrafts();
      final source = all.where((d) => d.voucher.firm == purva).toList();
      final target = all.where((d) => d.voucher.firm == manas).toList();
      await makeUnconfirmed(fake, source);
      fake.remote[company]!.clear();
      final blocked = (await send(fake, source)).single;
      expect(blocked.canConfirmMissing, isTrue);
      expect(blocked.canSend, isFalse);
      expect((await recover(fake, source.single)).status, 'ready');
      expect(fake.writes.length, 1);
      expect((await historyFor(source.single))['status'], 'verified_missing');
      expect((await send(fake, source)).single.status, 'sent');
      expect(
        (await send(
          fake,
          target,
          firm: manas,
          target: 'Manas Books',
        )).single.status,
        'sent',
      );
      expect((await send(fake, source)).single.status, 'existing');
      expect(fake.writes.length, 3);
      final record = await historyFor(source.single);
      expect(record['status'], 'sent');
      expect(
        (record['missingRecovery'] as List).single['previousStatus'],
        'uncertain',
      );
    },
  );

  test(
    'confirmation discovers an existing receipt instead of clearing its status',
    () async {
      final fake = FakeReceiptTally();
      final ds = TallyReceiptSyncService.drafts(receipt('recover-existing'));
      await makeUnconfirmed(fake, ds);
      expect((await recover(fake, ds.single)).status, 'existing');
      expect((await historyFor(ds.single))['status'], 'sent');
      expect(fake.writes.length, 1);
    },
  );

  test(
    'reappearing voucher after missing confirmation is skipped on send',
    () async {
      final fake = FakeReceiptTally();
      final ds = TallyReceiptSyncService.drafts(receipt('reappeared'));
      await makeUnconfirmed(fake, ds);
      final prior = fake.remote[company]!.remove(ds.single.id)!;
      expect((await recover(fake, ds.single)).status, 'ready');
      fake.remote[company]![ds.single.id] = prior;
      expect((await send(fake, ds)).single.status, 'existing');
      expect(fake.writes.length, 1);
    },
  );

  test(
    'changed remote content cannot be bypassed by confirming deletion',
    () async {
      final fake = FakeReceiptTally();
      final ds = TallyReceiptSyncService.drafts(receipt('recover-changed'));
      await makeUnconfirmed(fake, ds);
      fake.remote[company]!.values.single
              .findAllElements('BILLALLOCATIONS.LIST')
              .single
              .getElement('NAME')!
              .innerText =
          'P2';
      final result = await recover(fake, ds.single);
      expect(result.status, 'review');
      expect(result.canConfirmMissing, isFalse);
      expect((await historyFor(ds.single))['status'], 'uncertain');
      expect(fake.writes.length, 1);
    },
  );

  test('settled bill cannot unlock a deleted uncertain transfer', () async {
    final fake = FakeReceiptTally();
    final ds = TallyReceiptSyncService.drafts(receipt('recover-settled'));
    await makeUnconfirmed(fake, ds);
    fake.remote[company]!.clear();
    fake.opening['V Mart TALLY']!.remove('P1');
    expect((await recover(fake, ds.single)).status, 'bill_missing');
    expect((await historyFor(ds.single))['status'], 'uncertain');
    expect(fake.writes.length, 1);
  });

  test(
    'failed live read leaves missing recovery locked and history intact',
    () async {
      final fake = FakeReceiptTally();
      final ds = TallyReceiptSyncService.drafts(receipt('recover-network'));
      await makeUnconfirmed(fake, ds);
      final before = await historyFor(ds.single);
      final service = TallyReceiptSyncService(
        transport: (body, readOnly) async {
          if (body.contains('<TYPE>Voucher</TYPE>')) {
            throw TimeoutException('Tally offline');
          }
          return fake.call(body, readOnly);
        },
      );
      await expectLater(
        service.confirmMissingTransfer(
          draft: ds.single,
          firm: purva,
          company: company,
          choices: choices(ds),
        ),
        throwsA(isA<TimeoutException>()),
      );
      expect(await historyFor(ds.single), before);
      expect(fake.writes.length, 1);
      // The recovery lock is released even on a failed query.
      expect((await recover(fake, ds.single)).status, 'existing');
    },
  );

  test(
    'date correction requires explicit update and alters the existing master ID',
    () async {
      final fake = FakeReceiptTally();
      final ds = TallyReceiptSyncService.drafts(receipt('edit'));
      await send(fake, ds);
      final changed = TallyReceiptSyncService.drafts(
        receipt('edit', date: DateTime(2026, 12, 27)),
      );
      expect(changed.single.id, ds.single.id);
      expect((await send(fake, changed)).single.status, 'changed');
      expect(fake.writes.length, 1);
      expect(
        (await send(fake, changed, update: {changed.single.id})).single.status,
        'updated',
      );
      expect(fake.remote[company]!.length, 1);
      expect(field(fake.remote[company]!.values.single, 'DATE'), '20261227');
    },
  );

  test(
    'manual Tally edits or changed ERP amounts block automatic overwrite',
    () async {
      final fake = FakeReceiptTally();
      final ds = TallyReceiptSyncService.drafts(receipt('edit'));
      await send(fake, ds);
      final changed = TallyReceiptSyncService.drafts(
        receipt('edit', amount: 2500),
      );
      expect(
        (await send(fake, changed, update: {changed.single.id})).single.status,
        'review',
      );
      final remote = fake.remote[company]!.values.single;
      remote.getElement('NARRATION')!.innerText = 'Manually changed in Tally';
      expect(
        (await send(fake, ds, update: {ds.single.id})).single.status,
        'review',
      );
      expect(fake.writes.length, 1);
    },
  );

  test(
    'legacy receipt voucher number without stable GUID blocks a duplicate',
    () async {
      final fake = FakeReceiptTally();
      final ds = TallyReceiptSyncService.drafts(
        receipt('legacy-receipt-long-id'),
      );
      fake.remote[company] = {
        'manual': XmlDocument.parse(
          '<VOUCHER><VOUCHERTYPENAME>Receipt</VOUCHERTYPENAME><VOUCHERNUMBER>legacy-receipt-l</VOUCHERNUMBER></VOUCHER>',
        ).rootElement,
      };
      fake.remote[company]!['manual']!.getElement('VOUCHERNUMBER')!.innerText =
          ds.single.receipt.id.substring(0, 16);
      expect((await send(fake, ds)).single.status, 'review');
      expect(fake.writes, isEmpty);
    },
  );

  test(
    'awaiting cheque uses clearing ledger; cleared cheque adds one contra and bounced is excluded',
    () async {
      final pending = TallyReceiptSyncService.drafts(
        receipt(
          'cheque',
          mode: PaymentMode.cheque,
          status: 'awaiting_clearance',
        ),
      );
      expect(
        pending.single.voucher.entries.first.ledger,
        'Cheques Awaiting Clearance',
      );
      final cleared = TallyReceiptSyncService.drafts(
        receipt(
          'cheque',
          mode: PaymentMode.cheque,
          status: 'cleared',
          cleared: day,
        ),
      );
      expect(cleared.map((d) => d.voucher.type), ['Receipt', 'Contra']);
      expect(
        TallyReceiptSyncService.drafts(receipt('cheque', status: 'bounced')),
        isEmpty,
      );
      expect(
        () => TallyReceiptSyncService.drafts(
          receipt(
            'oldmixed',
            amount: 2000,
            allocations: [allocation('M1', manas, 2000)],
          ),
        ),
        throwsStateError,
      );
    },
  );

  test(
    'authorization/source recheck stops a stale receipt before any write',
    () async {
      final fake = FakeReceiptTally();
      final ds = TallyReceiptSyncService.drafts(receipt('changed-while-open'));
      await expectLater(
        TallyReceiptSyncService(transport: fake.call).send(
          drafts: ds,
          firm: purva,
          company: company,
          choices: choices(ds),
          validateBeforeWrite: (_) =>
              throw StateError('Receipt was edited during review'),
        ),
        throwsStateError,
      );
      expect(fake.writes, isEmpty);
    },
  );

  test(
    'ambiguous import response is recovered by reading the posted voucher',
    () async {
      final fake = FakeReceiptTally()..badResponse = true;
      final ds = TallyReceiptSyncService.drafts(receipt('ignored'));
      expect((await send(fake, ds)).single.status, 'sent');
      fake.badResponse = false;
      expect((await send(fake, ds)).single.status, 'existing');
      expect(fake.writes.length, 1);
    },
  );

  test(
    'a rejected date correction can be retried without losing its last accepted signature',
    () async {
      final fake = FakeReceiptTally();
      final ds = TallyReceiptSyncService.drafts(receipt('retry-edit'));
      await send(fake, ds);
      final changed = TallyReceiptSyncService.drafts(
        receipt('retry-edit', date: DateTime(2026, 12, 27)),
      );
      fake.rejection['RC-retry-edit'] =
          '<RESPONSE><LINEERROR>Voucher is locked</LINEERROR></RESPONSE>';
      expect(
        (await send(fake, changed, update: {changed.single.id})).single.status,
        'failed',
      );
      fake.rejection.clear();
      expect(
        (await send(fake, changed, update: {changed.single.id})).single.status,
        'updated',
      );
      expect(fake.remote[company]!.length, 1);
    },
  );

  for (final mode in PaymentMode.values) {
    test(
      '${mode.name} and XML-special ledger/reference names survive export',
      () {
        final ds = TallyReceiptSyncService.drafts(
          receipt('mode-${mode.name}', mode: mode),
        );
        final map = choices(ds).map((k, v) => MapEntry(k, '$v & Sons'));
        final body = TallyReceiptSyncService.xmlFor(
          ds.single,
          'Purva & Co',
          map,
          {
            TallyReceiptDraft.billKey('V Mart TALLY & Sons', 'P1'):
                'Bill <01> & A',
          },
        );
        final doc = XmlDocument.parse(body);
        expect(
          doc.findAllElements('SVCURRENTCOMPANY').single.innerText,
          'Purva & Co',
        );
        expect(doc.findAllElements('NAME').single.innerText, 'Bill <01> & A');
        expect(
          doc.findAllElements('NARRATION').single.innerText,
          contains(mode.displayName),
        );
        if (mode == PaymentMode.cheque) {
          expect(
            doc.findAllElements('INSTRUMENTNUMBER').single.innerText,
            '456789',
          );
        }
      },
    );
  }

  test(
    'cancelled Tally voucher cannot be reported as a paid receipt',
    () async {
      final fake = FakeReceiptTally();
      final ds = TallyReceiptSyncService.drafts(receipt('cancelled-in-tally'));
      await send(fake, ds);
      fake.remote[company]!.values.single.children.add(
        XmlElement(XmlName('ISCANCELLED'), [], [XmlText('Yes')]),
      );
      final result = await send(fake, ds);
      expect(result.single.status, 'review');
      expect(result.single.detail, contains('cancelled or optional'));
      expect(fake.writes.length, 1);
    },
  );

  test(
    'cheque export preserves instrument date distinct from receipt/clearance date',
    () {
      final c = receipt(
        'dated-cheque',
        mode: PaymentMode.cheque,
        status: 'cleared',
        cleared: DateTime(2026, 12, 30),
      ).copyWith(remarks: 'Cheque Date: 27 Dec 2026');
      final ds = TallyReceiptSyncService.drafts(c);
      final clearance = ds.last;
      expect(clearance.bankTransactionType({}), 'Cheque/DD');
      final xml = XmlDocument.parse(
        TallyReceiptSyncService.xmlFor(clearance, company, choices(ds), {}),
      );
      expect(
        xml.findAllElements('INSTRUMENTDATE').single.innerText,
        '20261227',
      );
      expect(
        xml.findAllElements('VOUCHER').single.getElement('DATE')!.innerText,
        '20261230',
      );
      expect(
        xml.findAllElements('INSTRUMENTNUMBER').single.innerText,
        '456789',
      );
      expect(xml.findAllElements('BANKNAME').single.innerText, 'Union Bank');
    },
  );

  test(
    'cheque issuing bank is separate, escaped and saved for this company',
    () async {
      final fake = FakeReceiptTally();
      final service = TallyReceiptSyncService(transport: fake.call);
      final ds = TallyReceiptSyncService.drafts(
        receipt(
          'issuer',
          mode: PaymentMode.cheque,
          status: 'cleared',
          cleared: day,
        ),
      );
      final draft = ds.last;
      final map = {...choices(ds), draft.chequeBankKey: 'HDFC & Co Bank'};
      await service.saveMappings(purva, company, map, {});
      final saved = await service.mappings(purva, company);
      final xml = XmlDocument.parse(
        TallyReceiptSyncService.xmlFor(draft, company, saved, {}),
      );
      expect(
        xml.findAllElements('BANKNAME').single.innerText,
        'HDFC & Co Bank',
      );
      expect(
        xml.findAllElements('LEDGERNAME').map((e) => e.innerText),
        contains('Union Bank'),
      );
      expect(
        (await service.mappings(manas, 'Manas Books'))[draft.chequeBankKey],
        isNull,
      );
      expect(
        () => TallyReceiptSyncService.xmlFor(draft, company, {
          ...map,
          draft.chequeBankKey: '',
        }, {}),
        throwsStateError,
      );
    },
  );

  test(
    'existing cheque missing its bank can be updated without a second receipt',
    () async {
      final fake = FakeReceiptTally();
      final ds = TallyReceiptSyncService.drafts(
        receipt(
          'old-cheque',
          mode: PaymentMode.cheque,
          status: 'cleared',
          cleared: day,
        ),
      );
      final result = await send(fake, ds);
      expect(result.every((r) => r.accepted), isTrue);
      final clearance = ds.last;
      final remote = fake.remote[company]![clearance.id]!;
      for (final bank in remote.findAllElements('BANKALLOCATIONS.LIST')) {
        bank.children.removeWhere(
          (e) => e is XmlElement && e.name.local == 'BANKNAME',
        );
      }
      // Reproduce a receipt sent by the earlier version which omitted BANKNAME.
      final prefs = await SharedPreferences.getInstance();
      final historyKey =
          'app_tally_receipt_history_v1:${TallyLedgerMappingService.scope(purva, company)}';
      final history =
          jsonDecode(prefs.getString(historyKey)!) as Map<String, dynamic>;
      (history[clearance.id] as Map)['signature'] =
          TallyReceiptSyncService.signature(remote, includeChequeBank: false);
      await prefs.setString(historyKey, jsonEncode(history));
      final changed = await send(fake, ds);
      expect(changed.last.status, 'changed');
      final updated = await send(fake, ds, update: {clearance.id});
      expect(updated.last.status, 'updated');
      expect(fake.remote[company]!.length, ds.length);
      expect(
        fake.remote[company]![clearance.id]!
            .findAllElements('BANKNAME')
            .single
            .innerText,
        'Union Bank',
      );
    },
  );

  test('bank names are loaded from actual Tally ledger bank metadata', () {
    final list = TallyLedgerMappingService.parseLedgers(
      '<ENVELOPE><COLLECTION>'
      '<LEDGER NAME="Office Account 0004"><PARENT>Bank Accounts</PARENT>'
      '<BANKINGBANKNAME>Union Bank of India</BANKINGBANKNAME></LEDGER>'
      '</COLLECTION></ENVELOPE>',
    );
    expect(list.single.name, 'Office Account 0004');
    expect(list.single.bankName, 'Union Bank of India');
  });

  test(
    'collection bank abbreviations match unique actual Tally bank names',
    () {
      const banks = [
        'HDFC BANK',
        'ICICI Bank Limited',
        'State Bank of India',
        'Union Bank of India',
      ];
      expect(
        TallyReceiptSyncService.matchChequeBankName('hdfc', banks),
        'HDFC BANK',
      );
      expect(
        TallyReceiptSyncService.matchChequeBankName('ICICI', banks),
        'ICICI Bank Limited',
      );
      expect(
        TallyReceiptSyncService.matchChequeBankName('SBI', banks),
        'State Bank of India',
      );
      expect(
        TallyReceiptSyncService.matchChequeBankName('Union Bank', banks),
        'Union Bank of India',
      );
      expect(
        TallyReceiptSyncService.matchChequeBankName('Unknown', banks),
        isNull,
      );
      expect(
        TallyReceiptSyncService.matchChequeBankName('HDFC', [
          'HDFC BANK',
          'HDFC Bank Limited',
        ]),
        isNull,
      );
      expect(TallyReceiptSyncService.matchChequeBankName('', banks), isNull);
      final ds = TallyReceiptSyncService.drafts(
        receipt(
          'hdfc',
          mode: PaymentMode.cheque,
          status: 'cleared',
          cleared: day,
        ).copyWith(bankName: 'hdfc'),
      );
      final matched =
          TallyReceiptSyncService.resolveChequeBanks(ds, choices(ds), [
            const TallyRemoteLedger(
              name: 'HDFC Account 1234',
              group: 'Bank Accounts',
              bankName: 'HDFC BANK',
            ),
          ]);
      expect(matched[ds.last.chequeBankKey], 'HDFC BANK');
      final xml = XmlDocument.parse(
        TallyReceiptSyncService.xmlFor(ds.last, company, matched, {}),
      );
      expect(xml.findAllElements('BANKNAME').single.innerText, 'HDFC BANK');
      expect(ds.last.receipt.bankName, 'hdfc');
    },
  );

  for (final width in [390.0, 1200.0]) {
    testWidgets(
      'missing transfer confirmation can cancel or unlock without posting at $width',
      (tester) async {
        tester.view.physicalSize = Size(width, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final fake = FakeReceiptTally();
        final c = receipt('missing-ui');
        final ds = TallyReceiptSyncService.drafts(c);
        await makeUnconfirmed(fake, ds);
        fake.remote[company]!.clear();
        final service = TallyReceiptSyncService(transport: fake.call);
        await tester.pumpWidget(
          MaterialApp(
            home: TallyReceiptSyncDialog(
              receipts: [c],
              initialFirm: purva,
              initialSelectedReceiptIds: {c.id},
              service: service,
              autoConnect: false,
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('receipt_tally_connect')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        await tester.tap(find.widgetWithText(SimpleDialogOption, company));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('receipt_tally_verify')));
        await tester.pumpAndSettle();
        final recoverButton = find.byKey(
          ValueKey('receipt_recover_${ds.single.id}'),
        );
        await tester.scrollUntilVisible(
          recoverButton,
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await Scrollable.ensureVisible(
          tester.element(recoverButton),
          alignment: 0.5,
        );
        await tester.pumpAndSettle();
        await tester.tap(recoverButton);
        await tester.pumpAndSettle();
        expect(find.text('Confirm this entry is not in Tally'), findsOneWidget);
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
        expect((await historyFor(ds.single))['status'], 'uncertain');
        await tester.tap(recoverButton);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('receipt_confirm_missing')));
        await tester.pumpAndSettle();
        expect((await historyFor(ds.single))['status'], 'verified_missing');
        expect(fake.writes.length, 1);
        expect(
          tester
              .widget<FilledButton>(
                find.byKey(const ValueKey('receipt_tally_send')),
              )
              .onPressed,
          isNotNull,
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final width in [390.0, 1200.0]) {
    testWidgets('cheque bank text remains editable at width $width', (
      tester,
    ) async {
      tester.view.physicalSize = Size(width, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final fake = FakeReceiptTally();
      final service = TallyReceiptSyncService(transport: fake.call);
      final c = receipt(
        'bank-ui',
        mode: PaymentMode.cheque,
        status: 'cleared',
        cleared: day,
      );
      final drafts = TallyReceiptSyncService.drafts(c);
      final draft = drafts.last;
      await service.saveMappings(purva, company, choices(drafts), {});
      await tester.pumpWidget(
        MaterialApp(
          home: TallyReceiptSyncDialog(
            receipts: [c],
            initialFirm: purva,
            initialSelectedReceiptIds: {c.id},
            service: service,
            autoConnect: false,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('receipt_tally_connect')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.widgetWithText(SimpleDialogOption, company));
      await tester.pumpAndSettle();
      final bank = find.byKey(ValueKey('receipt_cheque_bank_${draft.id}'));
      await tester.scrollUntilVisible(
        bank,
        250,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      final input = find.descendant(of: bank, matching: find.byType(TextField));
      await tester.enterText(input, 'HDFC Bank');
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(input).controller!.text, 'HDFC Bank');
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.tap(find.byKey(const ValueKey('receipt_tally_verify')));
      await tester.pumpAndSettle();
      expect(
        (await service.mappings(purva, company))[draft.chequeBankKey],
        'HDFC Bank',
      );
      expect(tester.takeException(), isNull);
    });
  }

  for (final width in [390.0, 1200.0]) {
    testWidgets('receipt review and clear error results fit width $width', (
      tester,
    ) async {
      tester.view.physicalSize = Size(width, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final fake = FakeReceiptTally();
      final service = TallyReceiptSyncService(transport: fake.call);
      final c = receipt('ui');
      await service.saveMappings(
        purva,
        company,
        choices(TallyReceiptSyncService.drafts(c)),
        {},
      );
      await tester.pumpWidget(
        MaterialApp(
          home: TallyReceiptSyncDialog(
            receipts: [c],
            initialSelectedReceiptIds: {'ui'},
            initialFirm: purva,
            service: service,
            autoConnect: false,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('receipt_tally_connect')));
      // The progress indicator remains active beneath the company picker.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.widgetWithText(SimpleDialogOption, company));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('receipt_select_ui')),
        180,
        scrollable: find.byType(Scrollable).first,
      );
      expect(
        tester
            .widget<CheckboxListTile>(
              find.byKey(const ValueKey('receipt_select_ui')),
            )
            .value,
        isTrue,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('receipt_tally_verify')));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<FilledButton>(
              find.byKey(const ValueKey('receipt_tally_send')),
            )
            .onPressed,
        isNotNull,
      );
      await Scrollable.ensureVisible(
        tester.element(find.text('Ledgers & bill allocations')),
        alignment: 0.3,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Ledgers & bill allocations'));
      await tester.pumpAndSettle();
      final draft = TallyReceiptSyncService.drafts(c).single;
      final bankType = find.byKey(ValueKey('receipt_bank_type_${draft.id}'));
      await Scrollable.ensureVisible(tester.element(bankType), alignment: 0.3);
      await tester.pumpAndSettle();
      await tester.tap(bankType);
      await tester.pumpAndSettle();
      await tester.tap(find.text('e-Fund Transfer').last);
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<FilledButton>(
              find.byKey(const ValueKey('receipt_tally_send')),
            )
            .onPressed,
        isNull,
      );
      await tester.tap(find.byKey(const ValueKey('receipt_tally_verify')));
      await tester.pumpAndSettle();
      final saved = await service.mappings(purva, company);
      expect(saved[draft.bankTypeKey], 'e-Fund Transfer');
      fake.rejection['RC-ui'] =
          '<RESPONSE><LINEERROR>Bank allocation date is invalid</LINEERROR></RESPONSE>';
      await tester.tap(find.byKey(const ValueKey('receipt_tally_send')));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Bank allocation date is invalid'),
        180,
        scrollable: find.byType(Scrollable).first,
      );
      expect(
        XmlDocument.parse(
          fake.writes.single,
        ).findAllElements('TRANSACTIONTYPE').single.innerText,
        'e-Fund Transfer',
      );
      expect(find.text('Tally rejected'), findsOneWidget);
      expect(find.text('Bank allocation date is invalid'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
