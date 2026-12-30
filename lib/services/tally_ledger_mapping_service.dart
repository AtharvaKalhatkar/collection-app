import 'dart:convert';
import 'dart:typed_data';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:xml/xml.dart';

import '../models/erp_billing_models.dart';
import '../utils/marathi_search_helper.dart';
import 'tally_integration_service.dart';
import 'tally_transfer_status_service.dart';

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
  }) {
    final escape = TallyIntegrationService.xmlEscape;
    return '''<ENVELOPE><HEADER><VERSION>1</VERSION><TALLYREQUEST>Export</TALLYREQUEST><TYPE>Collection</TYPE><ID>PurvaLedgerReview</ID></HEADER>
<BODY><DESC><STATICVARIABLES><SVEXPORTFORMAT>\$\$SysName:XML</SVEXPORTFORMAT>
${company.isEmpty ? '' : '<SVCURRENTCOMPANY>${escape(company)}</SVCURRENTCOMPANY>'}
${from == null ? '' : '<SVFROMDATE TYPE="Date">${TallyIntegrationService.formatTallyDate(from)}</SVFROMDATE>'}
${to == null ? '' : '<SVTODATE TYPE="Date">${TallyIntegrationService.formatTallyDate(to)}</SVTODATE>'}
</STATICVARIABLES><TDL><TDLMESSAGE><COLLECTION NAME="PurvaLedgerReview" ISMODIFY="No">
<TYPE>$type</TYPE><NATIVEMETHOD>$fields</NATIVEMETHOD>
${type == 'Voucher' ? '<FILTER>PurvaSalesOnly</FILTER>' : ''}
</COLLECTION>
${type == 'Voucher' ? '<SYSTEM TYPE="Formulae" NAME="PurvaSalesOnly">\$\$IsSales:\$VoucherTypeName</SYSTEM>' : ''}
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
        fields:
            'Name,Parent,PartyGSTIN,LedgerMobile,GUID,BankingBankName,IsBillWiseOn',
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
      final haystack = MarathiSearchHelper.toEnglishDisplay(
        ledger.name,
      ).toLowerCase();
      final score = tokens.where(haystack.contains).length;
      if (score > 0) scored.add((ledger, score));
    }
    scored.sort((a, b) => b.$2.compareTo(a.$2));
    return scored.take(5).map((e) => e.$1).toList();
  }

  Future<Map<String, dynamic>> _history(String firm, String company) async {
    final raw = (await SharedPreferences.getInstance()).getString(
      _preferenceKey('sales_send', firm, company),
    );
    return raw == null ? {} : Map<String, dynamic>.from(jsonDecode(raw) as Map);
  }

  Future<void> _record(
    String firm,
    String company,
    SalesBillModel bill,
    String status,
    String ledger,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    final history = await _history(firm, company);
    final previous = history[bill.id];
    history[bill.id] = {
      'status': status,
      'bill': bill.billNumber,
      'ledger': ledger,
      'at': DateTime.now().toIso8601String(),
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
  }) async {
    if (bills.isEmpty) return [];
    if (company.trim().isEmpty ||
        bills.any(
          (b) =>
              b.firm != firm ||
              b.status.toLowerCase() == 'cancelled' ||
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
      final currentLedgers = (await ledgers(
        company,
      )).map((l) => l.name).toSet();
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
      final guids = existing.map((e) => _field(e, 'GUID')).toSet();
      final references = existing
          .map(
            (e) => '${_field(e, 'DATE')}|${_key(_field(e, 'VOUCHERNUMBER'))}',
          )
          .toSet();
      final history = await _history(firm, company);
      final results = <TallyBillSendOutcome>[];
      void result(SalesBillModel bill, String status, String detail) {
        final value = TallyBillSendOutcome(bill.id, status, detail);
        results.add(value);
        onResult?.call(value);
      }

      for (final bill in bills) {
        final guid = TallyIntegrationService.salesVoucherGuid(bill);
        final ref =
            '${TallyIntegrationService.formatTallyDate(bill.billDate)}|${_key(bill.billNumber)}';
        if (guids.contains(guid) || references.contains(ref)) {
          await _record(
            firm,
            company,
            bill,
            'existing',
            ledgerByBill[bill.id]!,
          );
          result(
            bill,
            'existing',
            'Duplicate entry — not sent. Sales voucher ${bill.billNumber} already exists in $company. No second invoice was created. Review the existing voucher in Tally if its details need changing.',
          );
          continue;
        }
        final previous = history[bill.id];
        if (previous is Map &&
            {'sending', 'uncertain'}.contains(previous['status'])) {
          result(
            bill,
            'review',
            'Previous send needs checking in Tally. Not sent again automatically.',
          );
          continue;
        }
        final ledger = ledgerByBill[bill.id]!;
        await _record(firm, company, bill, 'sending', ledger);
        try {
          final responseBody = await transport(
            TallyIntegrationService.generateSalesBillsXml(
              bills: [bill],
              companyName: company,
              partyNameOverridesByBillId: {bill.id: ledger},
              stockNameOverrides: stockNameOverrides,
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
            await _record(firm, company, bill, 'failed', ledger);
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
          await _record(firm, company, bill, status, ledger);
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
