import 'dart:convert';
import 'dart:typed_data';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:xml/xml.dart';
import 'package:uuid/uuid.dart';

import '../models/erp_billing_models.dart';
import '../utils/marathi_search_helper.dart';
import 'tally_integration_service.dart';
import 'tally_transfer_status_service.dart';
import 'tally_sales_sequence.dart';

typedef TallyXmlTransport = Future<String> Function(String body, bool readOnly);

class TallyRemoteLedger {
  final String name;
  final String group;
  final String gstin;
  final String phone;
  final String guid;
  final String bankName;

  /// Null means Tally did not provide a recognised bill-wise setting.
  final bool? isBillWiseOn;

  const TallyRemoteLedger({
    required this.name,
    this.group = '',
    this.gstin = '',
    this.phone = '',
    this.guid = '',
    this.bankName = '',
    this.isBillWiseOn,
  });

  String get searchText => '$name $group $gstin $phone';
}

class TallyLedgerMatch {
  final TallyRemoteLedger? selected;
  final String status;
  final List<TallyRemoteLedger> suggestions;

  const TallyLedgerMatch(this.selected, this.status, this.suggestions);
}

class TallyBillSendOutcome {
  final String billId;
  final String status;
  final String detail;
  const TallyBillSendOutcome(this.billId, this.status, this.detail);
  bool get accepted => status == 'sent' || status == 'existing';
  String get label => switch (status) {
    'sent' => 'Sent',
    'existing' => 'Already in Tally',
    'failed' => 'Not sent',
    'uncertain' => 'Not confirmed',
    'review' => 'Check before retrying',
    'cancelled' => 'Cancelled',
    _ => 'Waiting',
  };
  String get message {
    if (status == 'uncertain') {
      return 'Tally did not confirm whether this bill was saved. '
          'Check the bill in Tally, then click Send to check again. '
          'To send a new copy, use Force send this bill.';
    }
    if (status != 'failed') return detail;
    final text = detail.toLowerCase();
    if (text.contains('duplicate') || text.contains('already exist')) {
      return 'Tally says this bill already exists. Check it in Tally. '
          'Force send skips the ERP warning, but Tally can still refuse a duplicate.';
    }
    if (text.contains('stock item') || text.contains('stockitem')) {
      return 'Tally could not accept an item on this bill. '
          'Open Items & new ledgers, check the item names and units, then send again.';
    }
    if (text.contains('ledger')) {
      return 'Tally could not accept a ledger on this bill. '
          'Click Load from Tally, check the selected customer and Items & new ledgers, then send again.';
    }
    if (text.contains('total') || text.contains('balance')) {
      return 'Tally says the bill amounts do not match. '
          'Check the item amounts, tax and round-off before sending again.';
    }
    return 'Tally did not accept this bill. Open Details from Tally below, '
        'correct the reported problem, then send again.';
  }

  String get technicalDetails =>
      {'failed', 'uncertain'}.contains(status) ? detail : '';
}

String tallySalesErrorMessage(Object error) {
  final text = error.toString();
  final lower = text.toLowerCase();
  if (lower.contains('timeout') || lower.contains('timed out')) {
    return 'Tally is taking too long to reply. Keep Tally open, select the correct '
        'company and try again. If you were sending bills, check Tally before retrying.';
  }
  if (lower.contains('socketexception') ||
      lower.contains('connection refused') ||
      lower.contains('failed to fetch') ||
      lower.contains('clientexception')) {
    return 'ERP cannot connect to Tally. Open Tally, check the connection, '
        'then click Load from Tally. If you were sending a bill, check whether Tally saved it first.';
  }
  if (lower.contains('formatexception')) {
    return 'ERP could not read Tally\'s reply. Click Load from Tally and try again. '
        'If you were sending a bill, check Tally before retrying.';
  }
  return text.replaceFirst(
    RegExp(r'^(Bad state|StateError|Exception):\s*'),
    '',
  );
}

class TallySalesForceSendWarning {
  final SalesBillModel bill;
  final String company;
  final String ledger;
  final bool existingVoucherFound;
  final bool previousResultUnknown;
  const TallySalesForceSendWarning({
    required this.bill,
    required this.company,
    required this.ledger,
    required this.existingVoucherFound,
    required this.previousResultUnknown,
  });
}

/// Party aliases belong to a firm, target Tally company, outlet and billing
/// type. They never mutate an ERP outlet or the ERP accounting ledger master.
class TallyLedgerMappingService {
  final TallyXmlTransport transport;
  static final Map<String, List<TallyRemoteLedger>> _ledgerCache = {};
  static final Set<String> _sending = {};

  TallyLedgerMappingService({TallyXmlTransport? transport})
    : transport =
          transport ??
          ((body, readOnly) => TallyIntegrationService.requestLocalTallyXml(
            xmlBody: body,
            exportRequest: readOnly,
          ));

  static String _key(String value) => value.trim().toLowerCase();
  static String scope(String firm, String company) =>
      jsonEncode([_key(firm), _key(company)]);

  static String partyKey(SalesBillModel bill) => jsonEncode([
    bill.shopId.isNotEmpty ? bill.shopId : _key(bill.shopName),
    bill.billingType.name,
  ]);

  static String purchasePartyKey(PurchaseBillModel bill) => jsonEncode([
    'purchase',
    _key(bill.supplierName),
    bill.isWithGst ? 'withGst' : 'withoutGst',
  ]);

  static String _preferenceKey(String kind, String firm, String company) =>
      'app_tally_${kind}_v1:${scope(firm, company)}';

  Future<String> lastCompany(String firm) async =>
      (await SharedPreferences.getInstance()).getString(
        'app_tally_company_v1:${_key(firm)}',
      ) ??
      firm;

  Future<Map<String, String>> mappings(String firm, String company) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_preferenceKey('party_mapping', firm, company));
    if (raw == null) return {};
    return Map<String, String>.from(jsonDecode(raw) as Map);
  }

  Future<void> saveMappings(
    String firm,
    String company,
    Map<String, String> selected,
  ) async {
    if (company.trim().isEmpty) throw StateError('Choose a Tally company.');
    final prefs = await SharedPreferences.getInstance();
    final merged = (await mappings(firm, company))..addAll(selected);
    if (!await prefs.setString(
      _preferenceKey('party_mapping', firm, company),
      jsonEncode(merged),
    )) {
      throw StateError(
        'Could not save Tally ledger choices. Nothing was sent.',
      );
    }
    await prefs.setString('app_tally_company_v1:${_key(firm)}', company.trim());
    TallyTransferStatusService.invalidate();
  }

  List<TallyRemoteLedger> cachedLedgers(String firm, String company) =>
      _ledgerCache[scope(firm, company)] ?? const [];

  void cacheLedgers(String firm, String company, List<TallyRemoteLedger> list) {
    _ledgerCache[scope(firm, company)] = List.unmodifiable(list);
  }

  static String collectionRequest({
    required String type,
    required String fields,
    String company = '',
    DateTime? from,
    DateTime? to,
    String voucherTypeFilter = 'Sales',
  }) {
    final escape = TallyIntegrationService.xmlEscape;
    final filterName = voucherTypeFilter.toLowerCase() == 'purchase'
        ? 'PurvaPurchaseOnly'
        : 'PurvaSalesOnly';
    final filterFn = voucherTypeFilter.toLowerCase() == 'purchase'
        ? r'$$IsPurchase:$VoucherTypeName'
        : r'$$IsSales:$VoucherTypeName';
    return '''<ENVELOPE><HEADER><VERSION>1</VERSION><TALLYREQUEST>Export</TALLYREQUEST><TYPE>Collection</TYPE><ID>PurvaLedgerReview</ID></HEADER>
<BODY><DESC><STATICVARIABLES><SVEXPORTFORMAT>\$\$SysName:XML</SVEXPORTFORMAT>
${company.isEmpty ? '' : '<SVCURRENTCOMPANY>${escape(company)}</SVCURRENTCOMPANY>'}
${from == null ? '' : '<SVFROMDATE TYPE="Date">${TallyIntegrationService.formatTallyDate(from)}</SVFROMDATE>'}
${to == null ? '' : '<SVTODATE TYPE="Date">${TallyIntegrationService.formatTallyDate(to)}</SVTODATE>'}
</STATICVARIABLES><TDL><TDLMESSAGE><COLLECTION NAME="PurvaLedgerReview" ISMODIFY="No">
<TYPE>$type</TYPE><NATIVEMETHOD>$fields</NATIVEMETHOD>
${type == 'Voucher' ? '<FILTER>$filterName</FILTER>' : ''}
</COLLECTION>
${type == 'Voucher' ? '<SYSTEM TYPE="Formulae" NAME="$filterName">$filterFn</SYSTEM>' : ''}
</TDLMESSAGE></TDL></DESC></BODY></ENVELOPE>''';
  }

  static XmlDocument _document(String body) {
    // Tally sometimes emits XML 1.0 control character entities in master data.
    final clean = body.replaceAllMapped(RegExp(r'&#(\d+);'), (match) {
      final value = int.parse(match[1]!);
      return value < 32 && !{9, 10, 13}.contains(value) ? '' : match[0]!;
    });
    final doc = XmlDocument.parse(clean);
    final errors = [
      ...doc.findAllElements('LINEERROR'),
      ...doc.findAllElements('ERROR'),
    ].map((e) => e.innerText.trim()).where((e) => e.isNotEmpty).toSet();
    if (errors.isNotEmpty) throw FormatException(errors.join(' • '));
    if (doc.findAllElements('STATUS').any((e) => e.innerText.trim() == '0')) {
      throw const FormatException(
        'Tally could not read this company. Open it in Tally and reload.',
      );
    }
    return doc;
  }

  static String _field(XmlElement element, String field) =>
      element.findElements(field).firstOrNull?.innerText.trim() ?? '';

  Future<List<String>> companies() async {
    final doc = _document(
      await transport(collectionRequest(type: 'Company', fields: 'Name'), true),
    );
    final names =
        doc
            .findAllElements('COMPANY')
            .map((e) => (e.getAttribute('NAME') ?? _field(e, 'NAME')).trim())
            .where((name) => name.isNotEmpty)
            .toSet()
            .toList()
          ..sort();
    if (names.isEmpty) throw StateError('No company is open in Tally.');
    return names;
  }

  Future<List<TallyRemoteLedger>> ledgers(String company) async => parseLedgers(
    await transport(
      collectionRequest(
        type: 'Ledger',
        fields: 'Name,Parent,PartyGSTIN,LedgerMobile,GUID,BankingBankName,IsBillWiseOn',
        company: company,
      ),
      true,
    ),
  );

  static List<TallyRemoteLedger> parseLedgers(String body) {
    final doc = _document(body);
    final found = <String, TallyRemoteLedger>{};
    for (final e in doc.findAllElements('LEDGER')) {
      final name =
          (e.getAttribute('NAME') ??
                  e.findAllElements('NAME').firstOrNull?.innerText ??
                  '')
              .trim();
      if (name.isEmpty) continue;
      found[name] = TallyRemoteLedger(
        name: name,
        group: _field(e, 'PARENT'),
        gstin: _field(e, 'PARTYGSTIN'),
        phone: _field(e, 'LEDGERMOBILE'),
        guid: _field(e, 'GUID'),
        bankName: _field(e, 'BANKINGBANKNAME'),
        isBillWiseOn: switch (_field(e, 'ISBILLWISEON').toLowerCase()) {
          'yes' || 'true' || '1' => true,
          'no' || 'false' || '0' => false,
          _ => null,
        },
      );
    }
    if (found.isEmpty) {
      throw const FormatException(
        'No ledger masters found. Export Ledgers from Tally as XML, then choose that file.',
      );
    }
    return found.values.toList()..sort((a, b) => a.name.compareTo(b.name));
  }

  static String decodeXmlFile(Uint8List bytes) =>
      TallyIntegrationService.decodeTallyXmlBytes(bytes);

  static TallyLedgerMatch match({
    required List<TallyRemoteLedger> ledgers,
    required List<String> names,
    String? savedName,
  }) {
    if (savedName != null) {
      final saved = ledgers.where((l) => l.name == savedName).firstOrNull;
      if (saved != null) {
        return TallyLedgerMatch(saved, 'Saved match', const []);
      }
      // A removed/renamed ledger must be chosen again, never replaced silently.
      return TallyLedgerMatch(
        null,
        'Saved ledger missing',
        _suggest(ledgers, names),
      );
    }
    final keys = names.map(_key).where((name) => name.isNotEmpty).toSet();
    final exact = ledgers.where((l) => keys.contains(_key(l.name))).toList();
    if (exact.length == 1) {
      return TallyLedgerMatch(exact.single, 'Exact match', const []);
    }
    final suggestions = exact.isNotEmpty ? exact : _suggest(ledgers, names);
    return TallyLedgerMatch(
      null,
      suggestions.isEmpty ? 'No match' : 'Confirm a ledger',
      suggestions,
    );
  }

  static List<TallyRemoteLedger> _suggest(
    List<TallyRemoteLedger> ledgers,
    List<String> names,
  ) {
    final tokens = names
        .map(MarathiSearchHelper.toEnglishDisplay)
        .expand(
          (name) =>
              name.toLowerCase().split(RegExp(r'[^a-z0-9\u0900-\u097f]+')),
        )
        .where((s) => s.length > 1)
        .toSet();
    final scored = <(TallyRemoteLedger, int)>[];
    for (final ledger in ledgers) {
      final haystack = MarathiSearchHelper.toEnglishDisplay(ledger.name)
          .toLowerCase();
      final score = tokens.where(haystack.contains).length;
      if (score > 0) scored.add((ledger, score));
    }
    scored.sort((a, b) => b.$2.compareTo(a.$2));
    return scored.take(5).map((e) => e.$1).toList();
  }

  Future<Map<String, dynamic>> _history(
    String kind,
    String firm,
    String company,
  ) async {
    final raw = (await SharedPreferences.getInstance()).getString(
      _preferenceKey(kind, firm, company),
    );
    return raw == null ? {} : Map<String, dynamic>.from(jsonDecode(raw) as Map);
  }

  Future<void> _recordVoucher({
    required String historyKind,
    required String firm,
    required String company,
    required String billId,
    required String billNumber,
    required String sourceFingerprint,
    required String status,
    required String ledger,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final history = await _history(historyKind, firm, company);
    final previous = history[billId];
    history[billId] = {
      'status': status,
      'bill': billNumber,
      'ledger': ledger,
      'at': DateTime.now().toIso8601String(),
      'sourceFingerprint': status == 'existing'
          ? (previous is Map ? previous['sourceFingerprint'] : null)
          : sourceFingerprint,
    };
    if (!await prefs.setString(
      _preferenceKey(historyKind, firm, company),
      jsonEncode(history),
    )) {
      throw StateError(
        'Could not save the Tally send log. Stop and check this bill in Tally before retrying.',
      );
    }
    await prefs.setString('app_tally_company_v1:${_key(firm)}', company.trim());
    TallyTransferStatusService.invalidate();
  }

  Future<void> _record(
    String firm,
    String company,
    SalesBillModel bill,
    String status,
    String ledger, {
    String? voucherGuid,
    bool? forced,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final history = await _history('sales_send', firm, company);
    final previous = history[bill.id];
    final attempts = <Map<String, dynamic>>[
      if (previous is Map && previous['attempts'] is List)
        for (final attempt in previous['attempts'])
          if (attempt is Map) Map<String, dynamic>.from(attempt),
    ];
    final at = DateTime.now().toIso8601String();
    if (voucherGuid != null) {
      if (status == 'sending') {
        attempts.add({
          'guid': voucherGuid,
          'forced': forced == true,
          'status': status,
          'at': at,
          'ledger': ledger,
        });
      } else {
        final index = attempts.lastIndexWhere((a) => a['guid'] == voucherGuid);
        if (index >= 0) {
          attempts[index] = {
            ...attempts[index],
            'status': status,
            'updatedAt': at,
          };
        }
      }
    }
    history[bill.id] = {
      if (previous is Map) ...Map<String, dynamic>.from(previous),
      'status': status,
      'bill': bill.billNumber,
      'ledger': ledger,
      'at': at,
      'voucherGuid': ?voucherGuid,
      'forced': ?forced,
      if (attempts.isNotEmpty) 'attempts': attempts,
      'sourceFingerprint': status == 'existing'
          ? (previous is Map ? previous['sourceFingerprint'] : null)
          : TallyTransferStatusService.salesFingerprint(bill),
    };
    if (!await prefs.setString(
      _preferenceKey('sales_send', firm, company),
      jsonEncode(history),
    )) {
      throw StateError(
        'Could not save the Tally send log. Stop and check this bill in Tally before retrying.',
      );
    }
    await prefs.setString('app_tally_company_v1:${_key(firm)}', company.trim());
    TallyTransferStatusService.invalidate();
  }

  /// Each bill has its own response. An ambiguous network result stops the
  /// batch; a retry first reads Tally and never blindly repeats that import.
  Future<List<TallyBillSendOutcome>> sendReviewed({
    required List<SalesBillModel> bills,
    required String firm,
    required String company,
    required Map<String, String> ledgerByBill,
    Map<String, String> stockNameOverrides = const {},
    void Function(TallyBillSendOutcome)? onResult,
    Future<bool> Function(TallySalesSequenceWarning)? confirmSequenceGap,
    void Function(SalesBillModel bill, int position, int total)? onProgress,
    Set<String> forceBillIds = const {},
    Future<bool> Function(TallySalesForceSendWarning)? confirmForceSend,
  }) async {
    if (bills.isEmpty) return [];
    if (forceBillIds.isNotEmpty &&
        (confirmForceSend == null ||
            forceBillIds.any((id) => !bills.any((b) => b.id == id)))) {
      throw StateError(
        'Force send requires confirmation for each selected bill.',
      );
    }
    final orderedBills = TallySalesSequence.ordered(bills);
    if (company.trim().isEmpty ||
        bills.any(
          (b) =>
              b.firm != firm ||
              b.status.toLowerCase() == 'cancelled' ||
              b.status.toLowerCase() == 'reserved' ||
              (ledgerByBill[b.id]?.trim().isEmpty ?? true),
        )) {
      throw StateError(
        'Every active bill needs a matched ledger in the selected firm and Tally company.',
      );
    }
    final lock = scope(firm, company);
    if (!_sending.add(lock)) {
      throw StateError('A send to this Tally company is already running.');
    }
    try {
      final companiesNow = await companies();
      if (!companiesNow.contains(company)) {
        throw StateError('Open "$company" in Tally before sending.');
      }
      final currentLedgers = (await ledgers(company))
          .map((l) => l.name)
          .toSet();
      if (ledgerByBill.values.any((name) => !currentLedgers.contains(name))) {
        throw StateError(
          'A chosen ledger no longer exists in Tally. Reload ledgers and review again.',
        );
      }
      final doc = _document(
        await transport(
          collectionRequest(
            type: 'Voucher',
            fields: 'GUID,VoucherNumber,Date,VoucherTypeName,PartyLedgerName',
            company: company,
            // A voucher may have been redated in Tally. Check the full period
            // before deciding that a previously sent invoice was deleted.
            from: DateTime(1900),
            to: DateTime(2100, 12, 31),
          ),
          true,
        ),
      );
      if (doc.findAllElements('COLLECTION').isEmpty) {
        throw const FormatException(
          'Tally did not return its voucher list. No bills were sent.',
        );
      }
      final existing = doc.findAllElements('VOUCHER').toList();
      final sequenceWarnings = TallySalesSequence.warnings(
        bills: orderedBills,
        existing: [
          for (final voucher in existing)
            if (_voucherDate(voucher) case final DateTime date)
              TallySalesExistingInvoice(_field(voucher, 'VOUCHERNUMBER'), date),
        ],
      );
      if (sequenceWarnings.isNotEmpty && confirmSequenceGap == null) {
        throw StateError(
          'Invoice sequence has gaps: '
          '${sequenceWarnings.values.expand((w) => w.gaps).map((g) => g.label).join(', ')}. '
          'Review the missing-number warning before sending. No bills were sent.',
        );
      }
      final guids = existing.map((e) => _field(e, 'GUID')).toSet();
      final references = <String, Set<String>>{};
      for (final voucher in existing) {
        references
            .putIfAbsent(
              '${_field(voucher, 'DATE')}|${_key(_field(voucher, 'VOUCHERNUMBER'))}',
              () => <String>{},
            )
            .add(_field(voucher, 'PARTYLEDGERNAME'));
      }
      final history = await _history('sales_send', firm, company);
      final results = <TallyBillSendOutcome>[];
      void result(SalesBillModel bill, String status, String detail) {
        final value = TallyBillSendOutcome(bill.id, status, detail);
        results.add(value);
        onResult?.call(value);
      }

      for (var index = 0; index < orderedBills.length; index++) {
        final bill = orderedBills[index];
        final warning = sequenceWarnings[bill.id];
        if (warning != null && !await confirmSequenceGap!(warning)) break;
        onProgress?.call(bill, index + 1, orderedBills.length);
        final canonicalGuid = TallyIntegrationService.salesVoucherGuid(bill);
        var guid = canonicalGuid;
        final ref =
            '${TallyIntegrationService.formatTallyDate(bill.billDate)}|${_key(bill.billNumber)}';
        final previous = history[bill.id];
        final priorGuid = previous is Map
            ? previous['voucherGuid']?.toString()
            : null;
        final knownGuids = <String>{
          canonicalGuid,
          ?priorGuid,
          if (previous is Map && previous['attempts'] is List)
            for (final attempt in previous['attempts'])
              if (attempt is Map && attempt['guid'] is String)
                attempt['guid'] as String,
        };
        final ledger = ledgerByBill[bill.id]!;
        final matchingParties = references[ref] ?? const <String>{};
        final exists =
            knownGuids.any(guids.contains) ||
            matchingParties.any(
              (party) => party.isEmpty || _key(party) == _key(ledger),
            );
        final unknown =
            previous is Map &&
            {'sending', 'uncertain'}.contains(previous['status']);
        final forceRequested = forceBillIds.contains(bill.id);
        var forced = forceRequested;
        if (forceRequested) {
          final proceed = await confirmForceSend!(
            TallySalesForceSendWarning(
              bill: bill,
              company: company,
              ledger: ledger,
              existingVoucherFound: exists,
              previousResultUnknown: unknown,
            ),
          );
          if (!proceed) {
            result(
              bill,
              'cancelled',
              'Force send cancelled. No new voucher was sent.',
            );
            continue;
          }
          guid = const Uuid().v4();
        } else if (exists &&
            unknown &&
            previous['forced'] == true &&
            (priorGuid == null || !guids.contains(priorGuid))) {
          result(
            bill,
            'review',
            'Tally did not confirm the last Force send in $company. '
                '${exists ? 'An older copy is there, but we cannot confirm the new copy. ' : ''}'
                'Check this bill in Tally. Use Force send this bill only if you want another copy.',
          );
          continue;
        } else if (exists) {
          await _record(
            firm,
            company,
            bill,
            'existing',
            ledgerByBill[bill.id]!,
            voucherGuid: priorGuid != null && guids.contains(priorGuid)
                ? priorGuid
                : null,
          );
          result(
            bill,
            'existing',
            'Duplicate entry — not sent. Bill ${bill.billNumber} is already in $company. '
                'We did not send it again. To deliberately add another copy, use Force send this bill.',
          );
          continue;
        }
        if (!forceRequested && !exists && matchingParties.isNotEmpty) {
          result(
            bill,
            'review',
            'Bill number ${bill.billNumber} is already used by ${matchingParties.join(', ')} '
                'in $company on this date, but this ERP bill is for $ledger. '
                'Check that entry in Tally. Use Force send this bill only if you want a separate entry.',
          );
          continue;
        }
        // The successful live export, not a status saved before a backup
        // restore, decides whether to send. Reuse the last attempt's identity
        // so a delayed/previous import is not given a new identity on retry.
        if (!forceRequested && priorGuid != null && priorGuid.isNotEmpty) {
          guid = priorGuid;
          forced = previous['forced'] == true;
        }
        await _record(
          firm,
          company,
          bill,
          'sending',
          ledger,
          voucherGuid: guid,
          forced: forced,
        );
        try {
          final responseBody = await transport(
            TallyIntegrationService.generateSalesBillsXml(
              bills: [bill],
              companyName: company,
              partyNameOverridesByBillId: {bill.id: ledger},
              stockNameOverrides: stockNameOverrides,
              voucherGuidOverridesByBillId: guid != canonicalGuid
                  ? {bill.id: guid}
                  : const {},
            ),
            false,
          );
          final responseDoc = XmlDocument.parse(responseBody);
          final hasCounts = [
            'CREATED',
            'ALTERED',
            'ERRORS',
            'IGNORED',
          ].any((tag) => responseDoc.findAllElements(tag).isNotEmpty);
          final rejection =
              [
                    ...responseDoc.findAllElements('LINEERROR'),
                    ...responseDoc.findAllElements('ERROR'),
                  ]
                  .map((e) => e.innerText.trim())
                  .where((text) => text.isNotEmpty)
                  .join(' • ');
          if (!hasCounts && rejection.isNotEmpty) {
            await _record(
              firm,
              company,
              bill,
              'failed',
              ledger,
              voucherGuid: guid,
            );
            result(bill, 'failed', rejection);
            continue;
          }
          final response = TallyIntegrationService.parseTallyImportResponse(
            responseBody,
          );
          final accepted =
              (forced
                  ? response.created == 1 && response.altered == 0
                  : response.created + response.altered == 1) &&
              response.errors == 0 &&
              response.ignored == 0 &&
              response.lineErrors.isEmpty;
          final rejected =
              response.created == 0 &&
              response.altered == 0 &&
              (response.errors > 0 || response.lineErrors.isNotEmpty);
          final status = accepted
              ? 'sent'
              : rejected
              ? 'failed'
              : 'uncertain';
          await _record(firm, company, bill, status, ledger, voucherGuid: guid);
          result(
            bill,
            status,
            accepted
                ? (forced
                      ? 'New entry created by Tally after Force send. Check for any earlier copies.'
                      : 'Accepted by Tally')
                : response.lineErrors.isNotEmpty
                ? response.lineErrors.join(' • ')
                : 'Created ${response.created}, altered ${response.altered}, ignored ${response.ignored}, errors ${response.errors}.',
          );
          if (accepted) {
            guids.add(guid);
            references.putIfAbsent(ref, () => <String>{}).add(ledger);
          }
          if (status == 'uncertain') break;
        } catch (error) {
          // Keep the durable 'sending' marker even if persisting fails here.
          result(
            bill,
            'uncertain',
            'Check this bill in Tally before retrying: $error',
          );
          break;
        }
      }
      return results;
    } finally {
      _sending.remove(lock);
    }
  }

  static DateTime? _voucherDate(XmlElement voucher) {
    final text = _field(voucher, 'DATE');
    if (!RegExp(r'^\d{8}$').hasMatch(text)) return null;
    return DateTime.tryParse(
      '${text.substring(0, 4)}-${text.substring(4, 6)}-${text.substring(6, 8)}',
    );
  }

  /// Sends reviewed Purchase bills (`VCHTYPE="Purchase"`) to Tally with full
  /// GUID/number duplicate protection and durable status logging.
  Future<List<TallyBillSendOutcome>> sendPurchaseReviewed({
    required List<PurchaseBillModel> bills,
    required String firm,
    required String company,
    required Map<String, String> ledgerByBill,
    Map<String, String> stockNameOverrides = const {},
    void Function(TallyBillSendOutcome)? onResult,
  }) => _sendVouchersReviewed<PurchaseBillModel>(
    bills: bills,
    firm: firm,
    company: company,
    ledgerByBill: ledgerByBill,
    historyKind: 'purchase_send',
    voucherType: 'Purchase',
    voucherLabel: 'Purchase',
    isInvalid: (b) => b.firm != firm,
    idOf: (b) => b.id,
    numberOf: (b) => b.billNumber,
    dateOf: (b) => b.purchaseDate,
    guidOf: TallyIntegrationService.purchaseVoucherGuid,
    fingerprintOf: TallyTransferStatusService.purchaseFingerprint,
    generateXml: (b, ledger) =>
        TallyIntegrationService.generatePurchaseBillsXml(
          bills: [b],
          companyName: company,
          partyNameOverridesByBillId: {b.id: ledger},
          stockNameOverrides: stockNameOverrides,
        ),
    onResult: onResult,
  );

  Future<List<TallyBillSendOutcome>> _sendVouchersReviewed<T>({
    required List<T> bills,
    required String firm,
    required String company,
    required Map<String, String> ledgerByBill,
    required String historyKind,
    required String voucherType,
    required String voucherLabel,
    required bool Function(T) isInvalid,
    required String Function(T) idOf,
    required String Function(T) numberOf,
    required DateTime Function(T) dateOf,
    required String Function(T) guidOf,
    required String Function(T) fingerprintOf,
    required String Function(T bill, String ledger) generateXml,
    void Function(TallyBillSendOutcome)? onResult,
  }) async {
    if (bills.isEmpty) return [];
    if (company.trim().isEmpty ||
        bills.any(
          (b) =>
              isInvalid(b) || (ledgerByBill[idOf(b)]?.trim().isEmpty ?? true),
        )) {
      throw StateError(
        'Every active bill needs a matched ledger in the selected firm and Tally company.',
      );
    }
    final lock = scope(firm, company);
    if (!_sending.add(lock)) {
      throw StateError('A send to this Tally company is already running.');
    }
    try {
      final companiesNow = await companies();
      if (!companiesNow.contains(company)) {
        throw StateError('Open "$company" in Tally before sending.');
      }
      final currentLedgers = (await ledgers(company))
          .map((l) => l.name)
          .toSet();
      if (ledgerByBill.values.any((name) => !currentLedgers.contains(name))) {
        throw StateError(
          'A chosen ledger no longer exists in Tally. Reload ledgers and review again.',
        );
      }
      final doc = _document(
        await transport(
          collectionRequest(
            type: 'Voucher',
            fields: 'GUID,VoucherNumber,Date,VoucherTypeName,PartyLedgerName',
            company: company,
            // A voucher may have been redated in Tally. Check the full period
            // before deciding that a previously sent invoice was deleted.
            from: DateTime(1900),
            to: DateTime(2100, 12, 31),
            voucherTypeFilter: voucherType,
          ),
          true,
        ),
      );
      if (doc.findAllElements('COLLECTION').isEmpty) {
        throw const FormatException(
          'Tally did not return its voucher list. No bills were sent.',
        );
      }
      final existing = doc.findAllElements('VOUCHER').toList();
      final guids = existing.map((e) => _field(e, 'GUID')).toSet();
      final references = existing
          .map(
            (e) => '${_field(e, 'DATE')}|${_key(_field(e, 'VOUCHERNUMBER'))}',
          )
          .toSet();
      final history = await _history(historyKind, firm, company);
      final results = <TallyBillSendOutcome>[];
      void result(T bill, String status, String detail) {
        final value = TallyBillSendOutcome(idOf(bill), status, detail);
        results.add(value);
        onResult?.call(value);
      }

      for (final bill in bills) {
        final id = idOf(bill);
        final number = numberOf(bill);
        final fp = fingerprintOf(bill);
        final guid = guidOf(bill);
        final ref =
            '${TallyIntegrationService.formatTallyDate(dateOf(bill))}|${_key(number)}';
        if (guids.contains(guid) || references.contains(ref)) {
          await _recordVoucher(
            historyKind: historyKind,
            firm: firm,
            company: company,
            billId: id,
            billNumber: number,
            sourceFingerprint: fp,
            status: 'existing',
            ledger: ledgerByBill[id]!,
          );
          result(
            bill,
            'existing',
            'Duplicate entry — not sent. $voucherLabel voucher $number already exists in $company. No second invoice was created. Review the existing voucher in Tally if its details need changing.',
          );
          continue;
        }
        final previous = history[id];
        if (previous is Map &&
            {'sending', 'uncertain'}.contains(previous['status'])) {
          result(
            bill,
            'review',
            'Previous send needs checking in Tally. Not sent again automatically.',
          );
          continue;
        }
        final ledger = ledgerByBill[id]!;
        await _recordVoucher(
          historyKind: historyKind,
          firm: firm,
          company: company,
          billId: id,
          billNumber: number,
          sourceFingerprint: fp,
          status: 'sending',
          ledger: ledger,
        );
        try {
          final responseBody = await transport(
            generateXml(bill, ledger),
            false,
          );
          final responseDoc = XmlDocument.parse(responseBody);
          final hasCounts = [
            'CREATED',
            'ALTERED',
            'ERRORS',
            'IGNORED',
          ].any((tag) => responseDoc.findAllElements(tag).isNotEmpty);
          final rejection =
              [
                    ...responseDoc.findAllElements('LINEERROR'),
                    ...responseDoc.findAllElements('ERROR'),
                  ]
                  .map((e) => e.innerText.trim())
                  .where((text) => text.isNotEmpty)
                  .join(' • ');
          if (!hasCounts && rejection.isNotEmpty) {
            await _recordVoucher(
              historyKind: historyKind,
              firm: firm,
              company: company,
              billId: id,
              billNumber: number,
              sourceFingerprint: fp,
              status: 'failed',
              ledger: ledger,
            );
            result(bill, 'failed', rejection);
            continue;
          }
          final response = TallyIntegrationService.parseTallyImportResponse(
            responseBody,
          );
          final accepted =
              response.created + response.altered == 1 &&
              response.errors == 0 &&
              response.ignored == 0 &&
              response.lineErrors.isEmpty;
          final rejected =
              response.created == 0 &&
              response.altered == 0 &&
              (response.errors > 0 || response.lineErrors.isNotEmpty);
          final status = accepted
              ? 'sent'
              : rejected
              ? 'failed'
              : 'uncertain';
          await _recordVoucher(
            historyKind: historyKind,
            firm: firm,
            company: company,
            billId: id,
            billNumber: number,
            sourceFingerprint: fp,
            status: status,
            ledger: ledger,
          );
          result(
            bill,
            status,
            accepted
                ? 'Accepted by Tally'
                : response.lineErrors.isNotEmpty
                ? response.lineErrors.join(' • ')
                : 'Created ${response.created}, altered ${response.altered}, ignored ${response.ignored}, errors ${response.errors}.',
          );
          if (accepted) {
            guids.add(guid);
            references.add(ref);
          }
          if (status == 'uncertain') break;
        } catch (error) {
          // Keep the durable 'sending' marker even if persisting fails here.
          result(
            bill,
            'uncertain',
            'Check this bill in Tally before retrying: $error',
          );
          break;
        }
      }
      return results;
    } finally {
      _sending.remove(lock);
    }
  }
}
