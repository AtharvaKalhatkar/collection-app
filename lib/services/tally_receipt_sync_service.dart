import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';
import 'package:xml/xml.dart';

import '../models/collection_model.dart';
import '../utils/marathi_search_helper.dart';
import 'receipt_accounting_service.dart';
import 'tally_integration_service.dart';
import 'tally_ledger_mapping_service.dart';
import 'tally_transfer_status_service.dart';

/// A receipt can credit another firm directly with a destination journal, or
/// produce dated paired journals for later transfers, or independent
/// cash receipts in two firms. Always build these from the original receipt,
/// never the register's forBusiness projection.
class TallyReceiptDraft {
  final CollectionModel receipt;
  final ReceiptAccountingVoucher voucher;
  const TallyReceiptDraft(this.receipt, this.voucher);

  String get id => const Uuid().v5(
    '6ba7b811-9dad-11d1-80b4-00c04fd430c8',
    jsonEncode([
      'purva-erp/receipt/v1',
      voucher.firm,
      receipt.id,
      voucher.type,
      voucher.number,
    ]),
  );

  BillingType? partyType(ReceiptLedgerEntry entry) {
    if (!entry.references.any((r) => r.type != 'New Ref')) return null;
    for (final type in BillingType.values) {
      if (entry.ledger ==
          '${receipt.shopName}${type == BillingType.withoutGst ? ' [Without GST]' : ''}') {
        return type;
      }
    }
    return null;
  }

  String ledgerKey(ReceiptLedgerEntry entry) {
    final type = partyType(entry);
    return type == null
        ? 'account:${entry.ledger}'
        : 'party:${jsonEncode([receipt.shopId.isNotEmpty ? receipt.shopId : receipt.shopName.trim().toLowerCase(), type.name])}';
  }

  String proposedName(ReceiptLedgerEntry entry) => partyType(entry) == null
      ? entry.ledger
      : '${MarathiSearchHelper.toEnglishDisplay(receipt.shopName)}${partyType(entry) == BillingType.withoutGst ? ' [Without GST]' : ''}';

  static String billKey(String ledger, String original) =>
      jsonEncode([ledger, original]);

  String get bankTypeKey => 'bankType:$id';
  String get chequeBankKey => 'chequeBank:${receipt.id}';

  String chequeBankName(Map<String, String> choices) {
    final fromRemarks = RegExp(
      r'cheque issuing bank\s*:\s*(.+?)(?:\s*\|\s*|$)',
      caseSensitive: false,
    ).firstMatch(receipt.remarks ?? '')?.group(1)?.trim();
    return (choices[chequeBankKey] ??
            fromRemarks ??
            // Backward compatibility for old receipts where bankName held
            // the cheque issuer instead of the receiving bank.
            (receipt.paymentMode == PaymentMode.cheque
                ? receipt.bankName
                : null) ??
            '')
        .trim();
  }

  bool hasBankAllocation(ReceiptLedgerEntry entry) =>
      (voucher.type == 'Receipt' || voucher.type == 'Contra') &&
      entry.isDebit &&
      entry.references.isEmpty &&
      entry.ledger != 'Discount Allowed' &&
      entry.ledger != 'Cheques Awaiting Clearance' &&
      receipt.paymentMode != PaymentMode.cash;

  static const bankTransactionTypes = [
    'Cheque/DD',
    'e-Fund Transfer',
    'UPI',
    'Others',
  ];

  String bankTransactionType(Map<String, String> choices) {
    final selected = choices[bankTypeKey];
    if (selected != null) {
      if (!bankTransactionTypes.contains(selected)) {
        throw StateError('Choose a valid Tally bank transaction type.');
      }
      return selected;
    }
    return switch (receipt.paymentMode) {
      PaymentMode.cheque => 'Cheque/DD',
      PaymentMode.upi => 'UPI',
      PaymentMode.netBanking => 'e-Fund Transfer',
      _ => 'Others',
    };
  }
}

class TallyReceiptOutcome {
  final String id;
  final String status;
  final String detail;
  final bool canConfirmMissing;
  const TallyReceiptOutcome(
    this.id,
    this.status,
    this.detail, {
    this.canConfirmMissing = false,
  });
  bool get accepted => {'sent', 'existing', 'updated'}.contains(status);
  bool get canSend => status == 'ready';
}

class TallyOutstandingBill {
  final String name;
  final int availablePaise;
  const TallyOutstandingBill(this.name, this.availablePaise);
}

/// Matching preferences and a write-ahead journal are device-local (and included
/// in the full backup). Stable GUIDs plus fresh remote checks protect retries
/// after lost responses, cleared storage, and transfers from another device.
class TallyReceiptSyncService {
  final TallyXmlTransport transport;
  late final TallyLedgerMappingService ledgers;
  static final Set<String> _sending = {};

  TallyReceiptSyncService({TallyXmlTransport? transport})
    : transport =
          transport ??
          ((body, readOnly) => TallyIntegrationService.requestLocalTallyXml(
            xmlBody: body,
            exportRequest: readOnly,
          )) {
    ledgers = TallyLedgerMappingService(transport: this.transport);
  }

  static List<String> chequeBankNames(List<TallyRemoteLedger> ledgers) => {
    for (final ledger in ledgers)
      if (ledger.bankName.trim().isNotEmpty)
        ledger.bankName.trim()
      else if ([
        'bank accounts',
        'bank od a/c',
        'bank occ a/c',
      ].contains(ledger.group.trim().toLowerCase()))
        ledger.name.trim(),
  }.where((name) => name.isNotEmpty).toList()..sort();

  static String _bankNameKey(String name) {
    final key = name
        .toLowerCase()
        .replaceAll(RegExp(r'\b(limited|ltd|pvt|private|bank)\b'), '')
        .replaceAll(RegExp(r'[^a-z0-9]'), '');
    return const {
          'sbi': 'stateofindia',
          'pnb': 'punjabnational',
          'bob': 'ofbaroda',
          'boi': 'ofindia',
          'bom': 'ofmaharashtra',
          'ubi': 'unionofindia',
          'union': 'unionofindia',
        }[key] ??
        key;
  }

  /// Return the actual Tally spelling only for an unambiguous name/alias match.
  static String? matchChequeBankName(String name, Iterable<String> banks) {
    final candidates = banks
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toSet();
    final exact = candidates
        .where((s) => s.toLowerCase() == name.trim().toLowerCase())
        .toList();
    if (exact.length == 1) return exact.single;
    final key = _bankNameKey(name);
    if (key.isEmpty) return null;
    final matches = candidates.where((s) => _bankNameKey(s) == key).toList();
    return matches.length == 1 ? matches.single : null;
  }

  static Map<String, String> resolveChequeBanks(
    List<TallyReceiptDraft> drafts,
    Map<String, String> choices,
    List<TallyRemoteLedger> ledgers,
  ) {
    final resolved = {...choices};
    final banks = chequeBankNames(ledgers);
    for (final draft in drafts) {
      if (!draft.voucher.entries.any(draft.hasBankAllocation) ||
          draft.bankTransactionType(resolved) != 'Cheque/DD') {
        continue;
      }
      final raw = draft.chequeBankName(resolved);
      final match = matchChequeBankName(raw, banks);
      if (match != null) {
        resolved[draft.chequeBankKey] = match;
      } else if (raw.isNotEmpty &&
          banks.where((b) => _bankNameKey(b) == _bankNameKey(raw)).length > 1) {
        throw StateError(
          'Cheque bank "$raw" matches multiple Tally banks. Select the exact issuing bank for receipt ${draft.receipt.id}.',
        );
      }
    }
    return resolved;
  }

  static List<TallyReceiptDraft> drafts(CollectionModel receipt) {
    if (receipt.isBounced) return [];
    // Historic mixed-company receipts without explicit accounting metadata must
    // not silently put the other firm's bank money into this firm's books.
    if (!receipt.isConsolidatedCash &&
        !receipt.isAccountingReceipt &&
        receipt.billAllocations.any(
          (a) =>
              a.businessName != null && a.businessName != receipt.businessName,
        )) {
      throw StateError('Legacy mixed-firm receipt needs accounting review.');
    }
    final vouchers = ReceiptAccountingService.vouchers(receipt);
    for (final v in vouchers) {
      if (!v.isBalanced ||
          v.debit <= 0 ||
          v.entries.any(
            (e) =>
                !e.amount.isFinite ||
                e.amount < 0 ||
                e.references.any((r) => !r.amount.isFinite || r.amount < 0),
          )) {
        throw StateError(
          'Receipt ${receipt.id} has invalid accounting amounts.',
        );
      }
    }
    return vouchers.map((v) => TallyReceiptDraft(receipt, v)).toList();
  }

  static String _key(String kind, String firm, String company) =>
      'app_tally_receipt_${kind}_v1:${TallyLedgerMappingService.scope(firm, company)}';

  Future<Map<String, dynamic>> _read(
    String kind,
    String firm,
    String company,
  ) async {
    final raw = (await SharedPreferences.getInstance()).getString(
      _key(kind, firm, company),
    );
    return raw == null ? {} : Map<String, dynamic>.from(jsonDecode(raw) as Map);
  }

  Future<void> _write(
    String kind,
    String firm,
    String company,
    Map<String, dynamic> value,
  ) async {
    if (!await (await SharedPreferences.getInstance()).setString(
      _key(kind, firm, company),
      jsonEncode(value),
    )) {
      throw StateError(
        'Could not save the Tally transfer log. Stop and check Tally before retrying.',
      );
    }
  }

  Future<Map<String, String>> mappings(String firm, String company) async => {
    for (final e in (await ledgers.mappings(firm, company)).entries)
      'party:${e.key}': e.value,
    ...Map<String, String>.from(await _read('accounts', firm, company)),
  };

  Future<Map<String, String>> billMappings(String firm, String company) async =>
      Map<String, String>.from(await _read('bills', firm, company));

  Future<void> saveMappings(
    String firm,
    String company,
    Map<String, String> choices,
    Map<String, String> billChoices,
  ) async {
    await ledgers.saveMappings(firm, company, {
      for (final e in choices.entries)
        if (e.key.startsWith('party:')) e.key.substring(6): e.value,
    });
    await _write('accounts', firm, company, {
      ...await _read('accounts', firm, company),
      for (final e in choices.entries)
        if (e.key.startsWith('account:') ||
            e.key.startsWith('bankType:') ||
            e.key.startsWith('chequeBank:'))
          e.key: e.value,
    });
    await _write('bills', firm, company, {
      ...await _read('bills', firm, company),
      ...billChoices,
    });
  }

  static XmlDocument _document(String body) {
    final clean = body.replaceAllMapped(RegExp(r'&#(\d+);'), (m) {
      final n = int.parse(m[1]!);
      return n < 32 && !{9, 10, 13}.contains(n) ? '' : m[0]!;
    });
    final doc = XmlDocument.parse(clean);
    final errors = [
      ...doc.findAllElements('LINEERROR'),
      ...doc.findAllElements('ERROR'),
    ].map((e) => e.innerText.trim()).where((e) => e.isNotEmpty);
    if (errors.isNotEmpty ||
        doc.findAllElements('STATUS').any((e) => e.innerText.trim() == '0')) {
      throw FormatException(
        errors.isEmpty
            ? 'Tally could not read this company.'
            : errors.join(' • '),
      );
    }
    if (doc.findAllElements('COLLECTION').isEmpty) {
      throw const FormatException(
        'Tally did not return the requested records. Nothing was sent.',
      );
    }
    return doc;
  }

  static String _field(XmlElement e, String name) =>
      e.getElement(name)?.innerText.trim() ?? '';
  static String _escape(String s) => TallyIntegrationService.xmlEscape(s);

  static String _request(
    String company,
    String type,
    String fields, {
    Map<String, String> variables = const {},
    String? childOf,
    String? filter,
  }) =>
      '''
<ENVELOPE><HEADER><VERSION>1</VERSION><TALLYREQUEST>Export</TALLYREQUEST><TYPE>Collection</TYPE><ID>PurvaReceiptReview</ID></HEADER>
<BODY><DESC><STATICVARIABLES><SVEXPORTFORMAT>\$\$SysName:XML</SVEXPORTFORMAT><SVCURRENTCOMPANY>${_escape(company)}</SVCURRENTCOMPANY>
<SVFROMDATE TYPE="Date">19000101</SVFROMDATE><SVTODATE TYPE="Date">21001231</SVTODATE>
${variables.entries.map((e) => '<${e.key} TYPE="String">${_escape(e.value)}</${e.key}>').join()}
</STATICVARIABLES><TDL><TDLMESSAGE>
${variables.keys.map((k) => '<VARIABLE NAME="$k"><TYPE>String</TYPE></VARIABLE>').join()}
<COLLECTION NAME="PurvaReceiptReview" ISMODIFY="No"><TYPE>$type</TYPE><NATIVEMETHOD>$fields</NATIVEMETHOD>
${childOf == null ? '' : '<CHILDOF>$childOf</CHILDOF>'}
${filter == null ? '' : '<FILTER>PurvaReceiptFilter</FILTER>'}</COLLECTION>
${filter == null ? '' : '<SYSTEM TYPE="Formulae" NAME="PurvaReceiptFilter">${_escape(filter)}</SYSTEM>'}
</TDLMESSAGE></TDL></DESC></BODY></ENVELOPE>''';

  Future<List<TallyOutstandingBill>> bills(
    String company,
    String ledger,
  ) async {
    final doc = _document(
      await transport(
        _request(
          company,
          'Bills',
          'Name,ClosingBalance',
          variables: {'PurvaReceiptLedger': ledger},
          childOf: '##PurvaReceiptLedger',
        ),
        true,
      ),
    );
    return [
      for (final e in doc.findAllElements('BILL'))
        TallyOutstandingBill(
          _field(e, 'NAME').isEmpty
              ? e.getAttribute('NAME') ?? ''
              : _field(e, 'NAME'),
          // Tally's signed XML amount uses negative for debtor balances.
          -_money(_field(e, 'CLOSINGBALANCE')),
        ),
    ].where((b) => b.name.isNotEmpty).toList();
  }

  static int _money(String s) {
    var text = s.trim().replaceAll(',', '');
    if (text.isEmpty) return 0;
    // Tally exports can append the balance type, currency symbol, unit text,
    // or use accounting parentheses. Keep the numeric value and preserve its
    // sign; the caller applies the Dr/Cr sign where Tally provides one.
    final isParenthesized = text.startsWith('(') && text.endsWith(')');
    text = text.replaceAll('₹', '').replaceAll(RegExp(r'\s+'), ' ').trim();
    final suffix = RegExp(
      r'\s+(Dr|Cr)\s*$',
      caseSensitive: false,
    ).firstMatch(text);
    final balanceType = suffix?.group(1)?.toLowerCase();
    if (suffix != null) text = text.substring(0, suffix.start).trim();
    text = text.replaceAll(RegExp(r'[^0-9.+-]'), '');
    if (text.isEmpty) return 0;
    final match = RegExp(
      r'^([+-]?\d+(?:\.\d+)?)$',
      caseSensitive: false,
    ).firstMatch(text);
    if (match == null) throw FormatException('Unrecognised Tally amount: $s');
    var value = (double.parse(match[1]!) * 100).round();
    if (isParenthesized) value = -value.abs();
    return balanceType == 'dr'
        ? -value.abs()
        : balanceType == 'cr'
        ? value.abs()
        : value;
  }

  Future<List<XmlElement>> _existing(
    TallyReceiptDraft draft,
    String company,
  ) async {
    final previous = (await _read(
      'history',
      draft.voucher.firm,
      company,
    ))[draft.id];
    final masterId = previous is Map
        ? '${previous['tallyMasterId'] ?? ''}'
        : '';
    final savedGuid = previous is Map ? '${previous['tallyGuid'] ?? ''}' : '';
    final legacyNumber = draft.receipt.id.length > 16
        ? draft.receipt.id.substring(0, 16)
        : draft.receipt.id;
    final doc = _document(
      await transport(
        _request(
          company,
          'Voucher',
          'GUID,MasterID,AlterID,VoucherNumber,VoucherTypeName,Date,Narration,IsCancelled,IsOptional,AllLedgerEntries.*',
          variables: {
            'PurvaReceiptGuid': draft.id,
            'PurvaReceiptNumber': draft.voucher.number,
            'PurvaReceiptType': draft.voucher.type,
            'PurvaLegacyReceiptNumber': legacyNumber,
            'PurvaReceiptMarker': 'ERP Receipt: ${draft.receipt.id}',
            'PurvaVoucherMarker': 'ERP Voucher: ${draft.id}',
            if (savedGuid.isNotEmpty) 'PurvaSavedGuid': savedGuid,
            if (int.tryParse(masterId) != null && int.parse(masterId) > 0)
              'PurvaMasterId': masterId,
          },
          filter:
              r'($GUID = ##PurvaReceiptGuid) OR '
              '${savedGuid.isEmpty ? '' : r'($GUID = ##PurvaSavedGuid) OR '}'
              '${int.tryParse(masterId) != null && int.parse(masterId) > 0 ? r'($$String:$MasterID = ##PurvaMasterId) OR ' : ''}'
              r'((($VoucherNumber = ##PurvaReceiptNumber) OR ($VoucherNumber = ##PurvaLegacyReceiptNumber) OR ($Narration Contains ##PurvaReceiptMarker) OR ($Narration Contains ##PurvaVoucherMarker)) AND ($VoucherTypeName = ##PurvaReceiptType))',
        ),
        true,
      ),
    );
    return doc
        .findAllElements('VOUCHER')
        .where(
          (v) =>
              _field(v, 'GUID') == draft.id ||
              _linkedTo(draft, v, previous) ||
              (masterId.isNotEmpty && _field(v, 'MASTERID') == masterId) ||
              ((_field(v, 'VOUCHERNUMBER') == draft.voucher.number ||
                      (draft.voucher.type == 'Receipt' &&
                          _field(v, 'VOUCHERNUMBER') == legacyNumber)) &&
                  _field(v, 'VOUCHERTYPENAME') == draft.voucher.type),
        )
        .toList();
  }

  static bool _marker(XmlElement voucher, String label, String value) => RegExp(
    '(?:^|\\|\\s*)${RegExp.escape(label)}:\\s*${RegExp.escape(value)}(?=\\s*(?:\\||\$))',
  ).hasMatch(_field(voucher, 'NARRATION'));

  // A voucher number alone is not an identity: Tally may allocate its own
  // number. Older exports already contain the receipt UUID in the narration.
  // That marker only finds candidates; accounting content is checked below.
  static bool _linkedTo(
    TallyReceiptDraft draft,
    XmlElement v,
    dynamic previous,
  ) {
    if (_field(v, 'VOUCHERTYPENAME') != draft.voucher.type) return false;
    if (_field(v, 'GUID') == draft.id ||
        _field(v, 'REMOTEID') == draft.id ||
        v.getAttribute('REMOTEID') == draft.id ||
        (previous is Map &&
            '${previous['tallyGuid'] ?? ''}'.isNotEmpty &&
            _field(v, 'GUID') == previous['tallyGuid'])) {
      return true;
    }
    if (_field(v, 'NARRATION').contains('ERP Voucher:')) {
      return _marker(v, 'ERP Voucher', draft.id);
    }
    return _marker(v, 'ERP Receipt', draft.receipt.id);
  }

  static Iterable<XmlElement> _entries(XmlElement voucher) =>
      voucher.children.whereType<XmlElement>().where(
        (e) => {
          'ALLLEDGERENTRIES.LIST',
          'LEDGERENTRIES.LIST',
        }.contains(e.name.local),
      );

  /// Compare actual accounting content, not just the GUID or a narration marker.
  /// Sorting handles Tally reordering its nested XML on export.
  static String signature(
    XmlElement voucher, {
    bool includeChequeBank = true,
    bool normalizeOnAccount = false,
  }) {
    final entries = [
      for (final e in _entries(voucher))
        jsonEncode([
          _field(e, 'LEDGERNAME'),
          _money(_field(e, 'AMOUNT')),
          ([
            for (final r in e.findElements('BILLALLOCATIONS.LIST'))
              jsonEncode([
                normalizeOnAccount && _field(r, 'BILLTYPE') == 'On Account'
                    ? ''
                    : _field(r, 'NAME'),
                _field(r, 'BILLTYPE'),
                _money(_field(r, 'AMOUNT')),
              ]),
          ]..sort()),
          ([
            for (final bank in e.findElements('BANKALLOCATIONS.LIST'))
              jsonEncode([
                _field(bank, 'TRANSACTIONTYPE'),
                _field(bank, 'INSTRUMENTNUMBER'),
                _field(bank, 'INSTRUMENTDATE'),
                if (includeChequeBank &&
                    _field(bank, 'TRANSACTIONTYPE') == 'Cheque/DD')
                  _field(bank, 'BANKNAME'),
                _money(_field(bank, 'AMOUNT')),
              ]),
          ]..sort()),
        ]),
    ]..sort();
    return sha256
        .convert(
          utf8.encode(
            jsonEncode([
              _field(voucher, 'DATE'),
              _field(voucher, 'VOUCHERTYPENAME'),
              _field(voucher, 'NARRATION').replaceFirst(
                RegExp(r'\s*\|\s*ERP Voucher: [0-9a-fA-F-]{36}$'),
                '',
              ),
              entries,
            ]),
          ),
        )
        .toString();
  }

  // Earlier app versions did not include the issuing bank in their transfer
  // signature. Accept that exact legacy signature to review a metadata update.
  static bool _matchesHistory(Map previous, XmlElement remote) =>
      previous['signature'] == signature(remote) ||
      previous['signature'] == signature(remote, includeChequeBank: false);

  // Tally exports an empty collection row even when no bill allocation exists.
  // Keep raw fingerprints for history/concurrent-edit checks, and remove only
  // unnamed, untyped, zero placeholders from semantic comparisons.
  static bool _emptyBillAllocation(XmlElement row) =>
      _field(row, 'NAME').isEmpty &&
      _field(row, 'BILLTYPE').isEmpty &&
      _money(_field(row, 'AMOUNT')) == 0;

  static XmlElement _withoutEmptyBillAllocations(XmlElement voucher) {
    final result = voucher.copy();
    for (final entry in _entries(result)) {
      entry.children.removeWhere(
        (e) =>
            e is XmlElement &&
            e.name.local == 'BILLALLOCATIONS.LIST' &&
            _emptyBillAllocation(e),
      );
    }
    return result;
  }

  // Tally supplies display names for On Account allocations and can add bank
  // allocation defaults when an ERP clearing account is mapped to a bank.
  // Compare every bank detail we actually requested, without treating those
  // extra defaults as a missing receipt. Never relax ledger/amount/bill checks.
  static bool _sameImportedContent(XmlElement remote, XmlElement desired) {
    final requestedBanks = _entries(desired)
        .where((e) => e.findElements('BANKALLOCATIONS.LIST').isNotEmpty)
        .map((e) => _field(e, 'LEDGERNAME'))
        .toSet();
    final normalized = _withoutEmptyBillAllocations(remote);
    for (final entry in _entries(normalized)) {
      if (!requestedBanks.contains(_field(entry, 'LEDGERNAME'))) {
        entry.children.removeWhere(
          (e) => e is XmlElement && e.name.local == 'BANKALLOCATIONS.LIST',
        );
      }
    }
    return signature(normalized, normalizeOnAccount: true) ==
        signature(
          _withoutEmptyBillAllocations(desired),
          normalizeOnAccount: true,
        );
  }

  // Non-billwise inter-firm accounts retain the ledger posting but Tally can
  // omit its auxiliary New Ref. Only accept that omission after a live master
  // explicitly says No. Never infer this from the group or a missing field.
  Future<XmlElement> _comparisonVoucher(
    TallyReceiptDraft draft,
    String company,
    Map<String, String> choices,
    XmlElement remote,
    XmlElement desired,
  ) async {
    final accounts = {
      ReceiptAccountingService.interFirmLedger(draft.receipt.businessName),
      for (final journal in draft.receipt.interFirmJournals)
        ReceiptAccountingService.interFirmLedger(journal.targetFirm),
    };
    final candidates = <String>{};
    for (final entry in draft.voucher.entries) {
      if (!accounts.contains(entry.ledger) ||
          entry.references.isEmpty ||
          entry.references.any((r) => r.type != 'New Ref')) {
        continue;
      }
      final name = choices[draft.ledgerKey(entry)];
      final actual = _entries(
        remote,
      ).where((e) => _field(e, 'LEDGERNAME') == name).toList();
      final expected = _entries(
        desired,
      ).where((e) => _field(e, 'LEDGERNAME') == name).toList();
      if (name != null &&
          actual.length == 1 &&
          expected.length == 1 &&
          actual.single
              .findElements('BILLALLOCATIONS.LIST')
              .every(_emptyBillAllocation)) {
        candidates.add(name);
      }
    }
    if (candidates.isEmpty) return desired;
    final nonBillwise = (await ledgers.ledgers(company))
        .where((l) => candidates.contains(l.name) && l.isBillWiseOn == false)
        .map((l) => l.name)
        .toSet();
    final result = desired.copy();
    for (final entry in _entries(result)) {
      if (nonBillwise.contains(_field(entry, 'LEDGERNAME'))) {
        entry.children.removeWhere(
          (e) => e is XmlElement && e.name.local == 'BILLALLOCATIONS.LIST',
        );
      }
    }
    return result;
  }

  static String _differenceDetail(XmlElement remote, XmlElement desired) {
    remote = _withoutEmptyBillAllocations(remote);
    desired = _withoutEmptyBillAllocations(desired);
    final differences = <String>[];
    for (final key in ['DATE', 'VOUCHERTYPENAME']) {
      if (_field(remote, key) != _field(desired, key)) {
        differences.add(
          '$key: Tally "${_field(remote, key)}", ERP "${_field(desired, key)}"',
        );
      }
    }
    final actual = _entries(remote).toList();
    final expected = _entries(desired).toList();
    for (final entry in expected) {
      final name = _field(entry, 'LEDGERNAME');
      final matches = actual
          .where((e) => _field(e, 'LEDGERNAME') == name)
          .toList();
      if (matches.length != 1) {
        differences.add(
          'Ledger "$name": expected one posting, found ${matches.length} in Tally',
        );
        continue;
      }
      final other = matches.single;
      if (_money(_field(other, 'AMOUNT')) != _money(_field(entry, 'AMOUNT'))) {
        differences.add(
          'Amount for "$name": Tally ${_field(other, 'AMOUNT')}, ERP ${_field(entry, 'AMOUNT')}',
        );
      }
      for (final tag in ['BILLALLOCATIONS.LIST', 'BANKALLOCATIONS.LIST']) {
        if (tag == 'BANKALLOCATIONS.LIST' && entry.findElements(tag).isEmpty) {
          continue;
        }
        List<String> values(XmlElement e) => [
          for (final item in e.findElements(tag))
            tag == 'BILLALLOCATIONS.LIST'
                ? '${_field(item, 'BILLTYPE')} ${_field(item, 'BILLTYPE') == 'On Account' ? '' : _field(item, 'NAME')} (${_money(_field(item, 'AMOUNT')) / 100})'
                : '${_field(item, 'TRANSACTIONTYPE')} / ${_field(item, 'INSTRUMENTNUMBER')} / ${_field(item, 'INSTRUMENTDATE')} / ${_field(item, 'BANKNAME')} (${_money(_field(item, 'AMOUNT')) / 100})',
        ]..sort();
        final a = values(other), b = values(entry);
        if (jsonEncode(a) != jsonEncode(b)) {
          differences.add(
            '${tag == 'BILLALLOCATIONS.LIST' ? 'Bill references' : 'Bank details'} for "$name": Tally ${a.isEmpty ? 'none' : a.join(', ')}, ERP ${b.isEmpty ? 'none' : b.join(', ')}',
          );
        }
      }
    }
    final extra = actual.where(
      (e) => !expected.any(
        (d) => _field(d, 'LEDGERNAME') == _field(e, 'LEDGERNAME'),
      ),
    );
    for (final entry in extra) {
      differences.add(
        'Unexpected Tally ledger "${_field(entry, 'LEDGERNAME')}"',
      );
    }
    if (differences.isEmpty) {
      differences.add('Narration or other saved voucher details differ');
    }
    return differences.join('; ');
  }

  static String xmlFor(
    TallyReceiptDraft draft,
    String company,
    Map<String, String> choices,
    Map<String, String> billChoices, {
    String? masterId,
    String? originalDate,
    String? originalGuid,
    String? originalNumber,
  }) {
    final v = draft.voucher;
    final r = draft.receipt;
    final date = TallyIntegrationService.formatTallyDate(v.date);
    // Tally also resolves bank-party/header names as ledgers. Never put the
    // original ERP outlet name here after the user has mapped it to Tally.
    final party =
        v.entries.where((e) => draft.partyType(e) != null).firstOrNull ??
        v.entries.where((e) => !e.isDebit).firstOrNull;
    final partyName = party == null ? null : choices[draft.ledgerKey(party)];
    final b = StringBuffer(
      '<?xml version="1.0" encoding="utf-8"?><ENVELOPE><HEADER><TALLYREQUEST>Import Data</TALLYREQUEST></HEADER>'
      '<BODY><IMPORTDATA><REQUESTDESC><REPORTNAME>Vouchers</REPORTNAME><STATICVARIABLES><SVCURRENTCOMPANY>${_escape(company)}</SVCURRENTCOMPANY></STATICVARIABLES></REQUESTDESC><REQUESTDATA>',
    );
    b.write(
      '<TALLYMESSAGE xmlns:UDF="TallyUDF"><VOUCHER DATE="${_escape(originalDate ?? date)}" REMOTEID="${draft.id}" VCHTYPE="${v.type}" ACTION="${masterId == null ? 'Create' : 'Alter'}"'
      '${masterId == null ? '' : ' TAGNAME="Master ID" TAGVALUE="${_escape(masterId)}"'} OBJVIEW="Accounting Voucher View">',
    );
    b.write(
      '<GUID>${_escape(originalGuid ?? draft.id)}</GUID><DATE>$date</DATE><EFFECTIVEDATE>$date</EFFECTIVEDATE><VOUCHERTYPENAME>${v.type}</VOUCHERTYPENAME>'
      '<VOUCHERNUMBER>${_escape(originalNumber ?? v.number)}</VOUCHERNUMBER><PERSISTEDVIEW>Accounting Voucher View</PERSISTEDVIEW>'
      '${partyName == null ? '' : '<PARTYLEDGERNAME>${_escape(partyName)}</PARTYLEDGERNAME>'}'
      '<NARRATION>${_escape('${v.narration} | Mode: ${r.paymentMode.displayName} | ERP Receipt: ${r.id} | ERP Voucher: ${draft.id}')}</NARRATION>',
    );
    for (final entry in v.entries) {
      final ledger = choices[draft.ledgerKey(entry)];
      if (ledger == null || ledger.trim().isEmpty) {
        throw StateError('Choose a Tally ledger for ${entry.ledger}.');
      }
      final sign = entry.isDebit ? '-' : '';
      b.write(
        '<ALLLEDGERENTRIES.LIST><LEDGERNAME>${_escape(ledger)}</LEDGERNAME><ISDEEMEDPOSITIVE>${entry.isDebit ? 'Yes' : 'No'}</ISDEEMEDPOSITIVE>'
        '<AMOUNT>$sign${entry.amount.toStringAsFixed(2)}</AMOUNT>',
      );
      for (final ref in entry.references) {
        final name = ref.type == 'Agst Ref'
            ? billChoices[TallyReceiptDraft.billKey(ledger, ref.name)] ??
                  ref.name
            : ref.name;
        b.write(
          '<BILLALLOCATIONS.LIST><NAME>${_escape(name)}</NAME><BILLTYPE>${ref.type}</BILLTYPE><AMOUNT>$sign${ref.amount.toStringAsFixed(2)}</AMOUNT></BILLALLOCATIONS.LIST>',
        );
      }
      if (draft.hasBankAllocation(entry)) {
        final bankType = draft.bankTransactionType(choices);
        final chequeBank = draft.chequeBankName(choices);
        if (bankType == 'Cheque/DD' && chequeBank.isEmpty) {
          throw StateError(
            'Choose the cheque issuing bank for receipt ${r.id} under Ledgers & bill allocations. This is the bank printed on the cheque.',
          );
        }
        b.write(
          '<BANKALLOCATIONS.LIST><DATE>$date</DATE><INSTRUMENTDATE>${r.paymentMode == PaymentMode.cheque && r.chequeDate != null ? TallyIntegrationService.formatTallyDate(r.chequeDate!) : date}</INSTRUMENTDATE>'
          '<TRANSACTIONTYPE>${_escape(bankType)}</TRANSACTIONTYPE>'
          '${bankType == 'Cheque/DD' ? '<BANKNAME>${_escape(chequeBank)}</BANKNAME>' : ''}'
          '<INSTRUMENTNUMBER>${_escape(r.paymentMode == PaymentMode.cheque ? r.chequeNumber ?? '' : r.referenceNumber ?? '')}</INSTRUMENTNUMBER>'
          '<BANKPARTYNAME>${_escape(partyName ?? ledger)}</BANKPARTYNAME><AMOUNT>-${entry.amount.toStringAsFixed(2)}</AMOUNT></BANKALLOCATIONS.LIST>',
        );
      }
      b.write('</ALLLEDGERENTRIES.LIST>');
    }
    b.write(
      '</VOUCHER></TALLYMESSAGE></REQUESTDATA></IMPORTDATA></BODY></ENVELOPE>',
    );
    return b.toString();
  }

  Future<TallyReceiptOutcome> _check(
    TallyReceiptDraft draft,
    String company,
    Map<String, String> choices,
    Map<String, String> billChoices,
    Set<String> remoteLedgers, {
    Map<String, List<TallyOutstandingBill>>? billCache,
    bool checkDependencies = true,
    bool confirmedMissing = false,
  }) async {
    for (final entry in draft.voucher.entries) {
      final name = choices[draft.ledgerKey(entry)];
      if (name == null || !remoteLedgers.contains(name)) {
        return TallyReceiptOutcome(
          draft.id,
          'unmatched',
          'Choose an existing Tally ledger for ${entry.ledger}.',
        );
      }
    }
    if (draft.voucher.entries.any(draft.hasBankAllocation) &&
        draft.bankTransactionType(choices) == 'Cheque/DD' &&
        draft.chequeBankName(choices).isEmpty) {
      return TallyReceiptOutcome(
        draft.id,
        'bank_missing',
        'Choose the cheque issuing bank under Ledgers & bill allocations. Use the bank name printed on the cheque.',
      );
    }
    final legacyConflict = await _legacySourceConflict(draft, company);
    if (legacyConflict != null) return legacyConflict;
    final desired = XmlDocument.parse(
      xmlFor(draft, company, choices, billChoices),
    ).findAllElements('VOUCHER').single;
    final previous = (await _read(
      'history',
      draft.voucher.firm,
      company,
    ))[draft.id];
    final existing = await _existing(draft, company);
    if (existing.length > 1) {
      return TallyReceiptOutcome(
        draft.id,
        'review',
        'Multiple vouchers match this receipt. Check Tally before continuing.',
      );
    }
    if (existing.isNotEmpty) {
      final remote = existing.single;
      if (['ISCANCELLED', 'ISOPTIONAL'].any(
        (key) =>
            {'yes', 'true', '1'}.contains(_field(remote, key).toLowerCase()),
      )) {
        return TallyReceiptOutcome(
          draft.id,
          'review',
          'The linked Tally voucher is cancelled or optional. Review it in Tally; it is not confirmed as a posted payment.',
        );
      }
      if (!_linkedTo(draft, remote, previous)) {
        return TallyReceiptOutcome(
          draft.id,
          'review',
          'Duplicate voucher number — not sent. ${draft.voucher.number} already exists in $company but is not linked to this ERP receipt. Check that voucher in Tally; no second entry was created.',
        );
      }
      final actual = signature(remote);
      final comparison = await _comparisonVoucher(
        draft,
        company,
        choices,
        remote,
        desired,
      );
      if (actual == signature(desired) ||
          _sameImportedContent(remote, comparison)) {
        await _record(draft, company, 'sent', actual, remote: remote);
        return TallyReceiptOutcome(
          draft.id,
          'existing',
          'Duplicate entry — not sent. ${draft.voucher.type} voucher ${_field(remote, 'VOUCHERNUMBER')} already exists in $company (ERP: ${draft.voucher.number}). The ledger, amount and bill allocations match; no second entry was created.',
        );
      }
      if (_isDirectReceipt(draft) && _field(remote, 'MASTERID').isNotEmpty) {
        final legacy =
            ReceiptAccountingService.vouchers(
              draft.receipt,
              legacyInterFirmLayout: true,
            ).singleWhere(
              (v) => v.type == 'Receipt' && v.firm == draft.voucher.firm,
            );
        final legacyDraft = TallyReceiptDraft(draft.receipt, legacy);
        // All original ledger choices must still be available. Never infer a
        // legacy party mapping from the new inter-firm credit.
        if (legacy.entries.every(
          (e) => choices[legacyDraft.ledgerKey(e)] != null,
        )) {
          final expected = XmlDocument.parse(
            xmlFor(legacyDraft, company, choices, billChoices),
          ).findAllElements('VOUCHER').single;
          if (_sameImportedContent(remote, expected)) {
            // Save the exact verified pre-update content for the second live
            // check. An explicit Review update is still required to alter it.
            await _record(draft, company, 'sent', actual, remote: remote);
            return TallyReceiptOutcome(
              draft.id,
              'changed',
              'Receipt ${_field(remote, 'VOUCHERNUMBER')} already exists with the earlier On Account layout. Review update will move the other firm’s share directly to its inter-firm ledger. The bank total and customer bill allocations stay the same. No old source journal was found; no second receipt will be created.',
            );
          }
        }
      }
      // Other structural changes remain blocked. Only metadata changes are
      // allowed through the ordinary update path.
      if (previous is Map &&
          _matchesHistory(previous, remote) &&
          _sameAccounting(remote, comparison) &&
          _field(remote, 'MASTERID').isNotEmpty) {
        return TallyReceiptOutcome(
          draft.id,
          'changed',
          'ERP date or payment details changed. Review and update the existing Tally voucher.',
        );
      }
      return TallyReceiptOutcome(
        draft.id,
        'review',
        'Found ${draft.voucher.type} voucher ${_field(remote, 'VOUCHERNUMBER')} in $company, but Tally and ERP differ. ${_differenceDetail(remote, comparison)}. Nothing is overwritten or duplicated. Correct the ERP mapping or review this voucher in Tally, then verify again.',
      );
    }
    if (previous is Map &&
        {'sending', 'uncertain'}.contains(previous['status']) &&
        !confirmedMissing) {
      return TallyReceiptOutcome(
        draft.id,
        'review',
        'The earlier transfer was not confirmed, and the live lookup did not find its voucher in $company. Check the ${draft.voucher.type} register for ${draft.receipt.shopName} on ${TallyIntegrationService.formatTallyDate(draft.voucher.date)} (ERP reference ${draft.receipt.id}). If you deleted it or confirmed it is absent, choose Confirm deleted / not in Tally below. The ERP will recheck Tally before allowing a resend.',
        canConfirmMissing: true,
      );
    }
    if (checkDependencies) {
      final dependency = await _checkDependencies(
        draft,
        company,
        choices,
        billChoices,
        remoteLedgers,
      );
      if (dependency != null) return dependency;
    }
    final totals = <String, int>{};
    for (final entry in draft.voucher.entries) {
      final ledger = choices[draft.ledgerKey(entry)]!;
      for (final ref in entry.references.where((r) => r.type == 'Agst Ref')) {
        final name =
            billChoices[TallyReceiptDraft.billKey(ledger, ref.name)] ??
            ref.name;
        final key = TallyReceiptDraft.billKey(ledger, name);
        totals[key] = (totals[key] ?? 0) + (ref.amount * 100).round();
        final list = billCache?[ledger] ?? await bills(company, ledger);
        billCache?[ledger] = list;
        final matched = list.where((b) => b.name == name).toList();
        if (matched.length != 1) {
          return TallyReceiptOutcome(
            draft.id,
            'bill_missing',
            'Bill "$name" is missing, settled or ambiguous in "$ledger". Select its actual outstanding Tally reference, or send the sales bill first.',
          );
        }
        if (totals[key]! > matched.single.availablePaise) {
          return TallyReceiptOutcome(
            draft.id,
            'review',
            'Allocation for "$name" exceeds the Tally outstanding ₹${(matched.single.availablePaise / 100).toStringAsFixed(2)}. Check earlier payments.',
          );
        }
      }
    }
    return TallyReceiptOutcome(
      draft.id,
      'ready',
      previous is Map && previous['status'] == 'sent'
          ? 'Previously sent voucher is no longer in this Tally company. Ledgers and outstanding bills rechecked; ready to create it again.'
          : 'Ledgers and bill references verified. Ready to send.',
    );
  }

  /// An operator explicitly confirmed that a previously uncertain transfer is
  /// absent. This only unlocks a retry after live checks; it never posts XML.
  Future<TallyReceiptOutcome> confirmMissingTransfer({
    required TallyReceiptDraft draft,
    required String firm,
    required String company,
    required Map<String, String> choices,
    Map<String, String> billChoices = const {},
    void Function(TallyReceiptDraft)? validateBeforeRecovery,
  }) async {
    _validateScope([draft], firm, company);
    final lock = company.trim().toLowerCase();
    if (!_sending.add(lock)) {
      throw StateError(
        'A receipt transfer to this company is already running.',
      );
    }
    try {
      if (!(await ledgers.companies()).contains(company)) {
        throw StateError('Open "$company" in Tally.');
      }
      final previous = (await _read('history', firm, company))[draft.id];
      final remoteLedgers = await ledgers.ledgers(company);
      final resolved = resolveChequeBanks([draft], choices, remoteLedgers);
      final names = remoteLedgers.map((l) => l.name).toSet();
      final uncertain =
          previous is Map &&
          {'sending', 'uncertain'}.contains(previous['status']);
      final outcome = await _check(
        draft,
        company,
        resolved,
        billChoices,
        names,
        confirmedMissing: uncertain,
      );
      if (!uncertain || !outcome.canSend) {
        await _recordCheck(draft, company, outcome);
        return outcome;
      }
      validateBeforeRecovery?.call(draft);
      final history = await _read('history', firm, company);
      if (jsonEncode(history[draft.id]) != jsonEncode(previous)) {
        throw StateError(
          'Transfer history changed during review. Verify this entry again.',
        );
      }
      final ready = TallyReceiptOutcome(
        draft.id,
        'ready',
        'Confirmed absent in $company. Ledgers, bill balances and linked entries were rechecked. Ready to resend; nothing has been sent yet.',
      );
      history[draft.id] = {
        ...Map<String, dynamic>.from(previous),
        'status': 'verified_missing',
        'displayStatus': ready.status,
        'displayDetail': ready.detail,
        'displayAt': DateTime.now().toIso8601String(),
        'missingRecovery': [
          if (previous['missingRecovery'] is List)
            ...previous['missingRecovery'] as List,
          {
            'at': DateTime.now().toIso8601String(),
            'previousStatus': previous['status'],
            'company': company,
            'confirmation':
                'Operator confirmed deleted or absent; live lookup and bill checks passed',
          },
        ],
      };
      await saveMappings(firm, company, resolved, billChoices);
      await _write('history', firm, company, history);
      TallyTransferStatusService.invalidate();
      return ready;
    } finally {
      _sending.remove(lock);
    }
  }

  static bool _isDirectReceipt(TallyReceiptDraft draft) =>
      draft.voucher.type == 'Receipt' &&
      draft.voucher.firm == draft.receipt.businessName &&
      ReceiptAccountingService.directInterFirmJournals(
        draft.receipt,
      ).isNotEmpty;

  Future<TallyReceiptOutcome?> _legacySourceConflict(
    TallyReceiptDraft draft,
    String company,
  ) async {
    if (!_isDirectReceipt(draft)) return null;
    final numbers = ReceiptAccountingService.directInterFirmJournals(
      draft.receipt,
    ).map((j) => j.number).toSet();
    final history = await _read('history', draft.voucher.firm, company);
    for (final v
        in ReceiptAccountingService.vouchers(
          draft.receipt,
          legacyInterFirmLayout: true,
        ).where(
          (v) =>
              v.firm == draft.voucher.firm &&
              v.type == 'Journal' &&
              numbers.contains(v.number),
        )) {
      final legacy = TallyReceiptDraft(draft.receipt, v);
      final found = await _existing(legacy, company);
      final previous = history[legacy.id];
      if (found.isNotEmpty ||
          (previous is Map &&
              {'sending', 'uncertain'}.contains(previous['status']))) {
        return TallyReceiptOutcome(
          draft.id,
          'review',
          found.isNotEmpty
              ? 'An earlier inter-firm journal (${found.map((v) => _field(v, 'VOUCHERNUMBER')).join(', ')}) exists in $company. Switching this receipt to a direct inter-firm credit would count that transfer twice. Review the existing receipt and journal together in Tally. Nothing was changed or sent.'
              : 'The earlier inter-firm journal ${v.number} has an unconfirmed transfer in $company. Confirm its result in Tally before changing the receipt format. Nothing was sent.',
        );
      }
    }
    return null;
  }

  Future<TallyReceiptOutcome?> _checkDependencies(
    TallyReceiptDraft draft,
    String company,
    Map<String, String> choices,
    Map<String, String> billChoices,
    Set<String> names,
  ) async {
    if (draft.voucher.type == 'Receipt') return null;
    final prerequisites = drafts(draft.receipt).where(
      (d) =>
          d.voucher.firm == draft.receipt.businessName &&
          (d.voucher.type == 'Receipt' ||
              (draft.voucher.type == 'Journal' &&
                  draft.voucher.firm != draft.receipt.businessName &&
                  d.voucher.type == 'Journal' &&
                  d.voucher.number == draft.voucher.number)),
    );
    for (final prerequisite in prerequisites) {
      final sameFirm = prerequisite.voucher.firm == draft.voucher.firm;
      final target = sameFirm
          ? company
          : await ledgers.lastCompany(prerequisite.voucher.firm);
      try {
        if (!sameFirm && !(await ledgers.companies()).contains(target)) {
          throw StateError('Open $target in Tally.');
        }
        final outcome = await _check(
          prerequisite,
          target,
          sameFirm
              ? choices
              : await mappings(prerequisite.voucher.firm, target),
          sameFirm
              ? billChoices
              : await billMappings(prerequisite.voucher.firm, target),
          sameFirm
              ? names
              : (await ledgers.ledgers(target)).map((e) => e.name).toSet(),
          checkDependencies: false,
        );
        await _recordCheck(prerequisite, target, outcome);
        if (outcome.accepted) continue;
        return TallyReceiptOutcome(
          draft.id,
          'blocked',
          'First confirm ${prerequisite.voucher.type} ${prerequisite.voucher.number} in ${prerequisite.voucher.firm} / $target. ${outcome.detail} Then verify this linked entry again.',
        );
      } catch (e) {
        return TallyReceiptOutcome(
          draft.id,
          'blocked',
          'Could not confirm the preceding ${prerequisite.voucher.type} in ${prerequisite.voucher.firm} / $target: $e. Open that company and verify its receipt first.',
        );
      }
    }
    return null;
  }

  static bool _sameAccounting(XmlElement a, XmlElement b) {
    XmlElement normalized(XmlElement v) {
      final copy = _withoutEmptyBillAllocations(v);
      copy.getElement('DATE')?.innerText = '';
      copy.getElement('NARRATION')?.innerText = '';
      for (final entry in _entries(copy)) {
        entry.children.removeWhere(
          (e) => e is XmlElement && e.name.local == 'BANKALLOCATIONS.LIST',
        );
      }
      return copy;
    }

    return signature(normalized(a), normalizeOnAccount: true) ==
        signature(normalized(b), normalizeOnAccount: true);
  }

  Future<void> _record(
    TallyReceiptDraft draft,
    String company,
    String status,
    String fingerprint, {
    XmlElement? remote,
    String? masterId,
  }) async {
    final history = await _read('history', draft.voucher.firm, company);
    final prior = history[draft.id];
    history[draft.id] = {
      if (prior is Map)
        for (final key in [
          'tallyMasterId',
          'tallyGuid',
          'tallyNumber',
          'missingRecovery',
        ])
          if (prior[key] != null) key: prior[key],
      'status': status,
      'signature': status == 'sent'
          ? fingerprint
          : (prior is Map ? prior['signature'] : null),
      'pendingSignature': fingerprint,
      'receiptId': draft.receipt.id,
      'number': draft.voucher.number,
      ...?(masterId == null ? null : {'tallyMasterId': masterId}),
      if (remote != null) ...{
        'tallyMasterId': _field(remote, 'MASTERID'),
        'tallyGuid': _field(remote, 'GUID'),
        'tallyNumber': _field(remote, 'VOUCHERNUMBER'),
      },
      'at': DateTime.now().toIso8601String(),
      'sourceFingerprint': TallyTransferStatusService.receiptFingerprint(
        draft.receipt,
      ),
    };
    await _write('history', draft.voucher.firm, company, history);
    TallyTransferStatusService.invalidate();
  }

  // Keep the safety journal intact while displaying the latest verification.
  // A missing/deleted remote voucher must not retain a green badge after review.
  Future<void> _recordCheck(
    TallyReceiptDraft draft,
    String company,
    TallyReceiptOutcome outcome,
  ) async {
    if (outcome.accepted) return; // _check already records confirmed matches.
    final history = await _read('history', draft.voucher.firm, company);
    final prior = history[draft.id];
    history[draft.id] = {
      if (prior is Map) ...Map<String, dynamic>.from(prior),
      'displayStatus': outcome.status,
      'displayDetail': outcome.detail,
      'displayAt': DateTime.now().toIso8601String(),
      'receiptId': draft.receipt.id,
      'number': draft.voucher.number,
    };
    await _write('history', draft.voucher.firm, company, history);
    TallyTransferStatusService.invalidate();
  }

  Future<List<TallyReceiptOutcome>> review({
    required List<TallyReceiptDraft> drafts,
    required String firm,
    required String company,
    required Map<String, String> choices,
    Map<String, String> billChoices = const {},
    void Function(TallyReceiptOutcome)? onResult,
  }) async {
    _validateScope(drafts, firm, company);
    if (!(await ledgers.companies()).contains(company)) {
      throw StateError('Open "$company" in Tally.');
    }
    final remoteLedgers = await ledgers.ledgers(company);
    final names = remoteLedgers.map((e) => e.name).toSet();
    choices = resolveChequeBanks(drafts, choices, remoteLedgers);
    final cache = <String, List<TallyOutstandingBill>>{};
    final result = <TallyReceiptOutcome>[];
    for (final draft in drafts) {
      TallyReceiptOutcome outcome;
      try {
        outcome = await _check(
          draft,
          company,
          choices,
          billChoices,
          names,
          billCache: cache,
        );
      } catch (e) {
        outcome = TallyReceiptOutcome(
          draft.id,
          'verification_failed',
          'Could not verify ${draft.voucher.number}: $e. No entry was sent. Reload from Tally and retry verification.',
        );
      }
      await _recordCheck(draft, company, outcome);
      result.add(outcome);
      onResult?.call(outcome);
    }
    return result;
  }

  static void _validateScope(
    List<TallyReceiptDraft> drafts,
    String firm,
    String company,
  ) {
    if (company.trim().isEmpty ||
        drafts.any((d) => d.voucher.firm != firm) ||
        drafts.map((d) => d.id).toSet().length != drafts.length) {
      throw StateError(
        'Choose one firm, its Tally company, and unique receipt entries.',
      );
    }
  }

  Future<TallyReceiptOutcome?> _reconcileAfterWrite(
    TallyReceiptDraft draft,
    String company,
    Map<String, String> choices,
    Map<String, String> billChoices,
    Set<String> names, {
    required bool updating,
  }) async {
    try {
      final checked = await _check(
        draft,
        company,
        choices,
        billChoices,
        names,
        checkDependencies: false,
      );
      if (!checked.accepted) return null;
      final record = (await _read(
        'history',
        draft.voucher.firm,
        company,
      ))[draft.id];
      final number = record is Map ? record['tallyNumber'] : null;
      return TallyReceiptOutcome(
        draft.id,
        updating ? 'updated' : 'sent',
        'Confirmed in $company: ${draft.voucher.type} ${number ?? draft.voucher.number}. Tally was checked after the transfer; no second entry was sent.',
      );
    } catch (_) {
      // A failed read-back is never permission to repeat an import.
      return null;
    }
  }

  Future<List<TallyReceiptOutcome>> send({
    required List<TallyReceiptDraft> drafts,
    required String firm,
    required String company,
    required Map<String, String> choices,
    Map<String, String> billChoices = const {},
    Set<String> updateIds = const {},
    void Function(TallyReceiptOutcome)? onResult,
    void Function(TallyReceiptDraft)? validateBeforeWrite,
  }) async {
    _validateScope(drafts, firm, company);
    final lock = company.trim().toLowerCase();
    if (!_sending.add(lock)) {
      throw StateError(
        'A receipt transfer to this company is already running.',
      );
    }
    try {
      if (!(await ledgers.companies()).contains(company)) {
        throw StateError('Open "$company" in Tally.');
      }
      final remoteLedgers = await ledgers.ledgers(company);
      final names = remoteLedgers.map((e) => e.name).toSet();
      choices = resolveChequeBanks(drafts, choices, remoteLedgers);
      await saveMappings(firm, company, choices, billChoices);
      final results = <TallyReceiptOutcome>[];
      final blockedReceipts = <String>{};
      void emit(TallyReceiptOutcome r) {
        results.add(r);
        onResult?.call(r);
      }

      for (final draft in drafts) {
        if (blockedReceipts.contains(draft.receipt.id)) {
          emit(
            TallyReceiptOutcome(
              draft.id,
              'blocked',
              'An earlier entry for this receipt needs attention. Resolve it before sending this linked entry.',
            ),
          );
          continue;
        }
        // Re-read immediately before every write. A previous receipt in this
        // batch may already have settled the bill.
        final TallyReceiptOutcome check;
        try {
          check = await _check(draft, company, choices, billChoices, names);
          await _recordCheck(draft, company, check);
        } catch (e) {
          emit(
            TallyReceiptOutcome(
              draft.id,
              'verification_failed',
              'Could not verify ${draft.voucher.number}: $e. Nothing was sent for this entry.',
            ),
          );
          blockedReceipts.add(draft.receipt.id);
          continue;
        }
        final updating =
            check.status == 'changed' && updateIds.contains(draft.id);
        if (!check.canSend && !updating) {
          emit(check);
          if (!check.accepted) blockedReceipts.add(draft.receipt.id);
          continue;
        }
        String? masterId;
        String? originalDate;
        String? originalGuid;
        String? originalNumber;
        if (updating) {
          final current = await _existing(draft, company);
          final history = (await _read('history', firm, company))[draft.id];
          if (current.length != 1 ||
              history is! Map ||
              !_matchesHistory(history, current.single)) {
            emit(
              TallyReceiptOutcome(
                draft.id,
                'review',
                'Tally changed during review. Reload before updating.',
              ),
            );
            continue;
          }
          final legacyConflict = await _legacySourceConflict(draft, company);
          if (legacyConflict != null) {
            emit(legacyConflict);
            blockedReceipts.add(draft.receipt.id);
            continue;
          }
          masterId = _field(current.single, 'MASTERID');
          originalDate = _field(current.single, 'DATE');
          originalGuid = _field(current.single, 'GUID');
          originalNumber = _field(current.single, 'VOUCHERNUMBER');
          if (masterId.isEmpty) {
            throw StateError('Tally voucher ID unavailable.');
          }
        }
        final body = xmlFor(
          draft,
          company,
          choices,
          billChoices,
          masterId: masterId,
          originalDate: originalDate,
          originalGuid: originalGuid,
          originalNumber: originalNumber,
        );
        final fingerprint = signature(
          XmlDocument.parse(body).findAllElements('VOUCHER').single,
        );
        validateBeforeWrite?.call(draft);
        await _record(draft, company, 'sending', fingerprint);
        try {
          final responseBody = await transport(body, false);
          final responseDoc = XmlDocument.parse(responseBody);
          final errors =
              [
                    ...responseDoc.findAllElements('LINEERROR'),
                    ...responseDoc.findAllElements('ERROR'),
                  ]
                  .map((e) => e.innerText.trim())
                  .where((e) => e.isNotEmpty)
                  .join(' • ');
          final created =
              int.tryParse(
                responseDoc.findAllElements('CREATED').firstOrNull?.innerText ??
                    '0',
              ) ??
              -1;
          final altered =
              int.tryParse(
                responseDoc.findAllElements('ALTERED').firstOrNull?.innerText ??
                    '0',
              ) ??
              -1;
          if (created == 0 && altered == 0 && errors.isNotEmpty) {
            await _record(draft, company, 'failed', fingerprint);
            emit(TallyReceiptOutcome(draft.id, 'failed', errors));
            blockedReceipts.add(draft.receipt.id);
            continue;
          }
          final lastId = responseDoc
              .findAllElements('LASTVCHID')
              .firstOrNull
              ?.innerText
              .trim();
          if (lastId != null && (int.tryParse(lastId) ?? 0) > 0) {
            // Tally's internal Master ID is distinct from its printed voucher
            // number. Keep it even if the import summary is incomplete.
            await _record(
              draft,
              company,
              'sending',
              fingerprint,
              masterId: lastId,
            );
          }
          final response = TallyIntegrationService.parseTallyImportResponse(
            responseBody,
          );
          final accepted =
              response.created == (updating ? 0 : 1) &&
              response.altered == (updating ? 1 : 0) &&
              response.errors == 0 &&
              response.ignored == 0 &&
              errors.isEmpty &&
              !responseDoc
                  .findAllElements('STATUS')
                  .any((e) => e.innerText.trim() == '0');
          final rejected =
              response.created == 0 &&
              response.altered == 0 &&
              response.errors > 0;
          if (accepted) {
            await _record(draft, company, 'sent', fingerprint);
            final confirmed = await _reconcileAfterWrite(
              draft,
              company,
              choices,
              billChoices,
              names,
              updating: updating,
            );
            emit(
              confirmed ??
                  TallyReceiptOutcome(
                    draft.id,
                    updating ? 'updated' : 'sent',
                    '${updating ? 'Updated existing voucher' : 'Accepted by Tally'} in $company.',
                  ),
            );
          } else if (rejected) {
            await _record(draft, company, 'failed', fingerprint);
            emit(
              TallyReceiptOutcome(
                draft.id,
                'failed',
                errors.isEmpty
                    ? 'Tally rejected this entry. Check its import log.'
                    : errors,
              ),
            );
            blockedReceipts.add(draft.receipt.id);
          } else {
            final confirmed = await _reconcileAfterWrite(
              draft,
              company,
              choices,
              billChoices,
              names,
              updating: updating,
            );
            if (confirmed != null) {
              emit(confirmed);
              continue;
            }
            await _record(draft, company, 'uncertain', fingerprint);
            emit(
              TallyReceiptOutcome(
                draft.id,
                'uncertain',
                'Tally did not return a clear confirmation, and the follow-up check could not confirm this entry in $company. Use Verify selected after checking the Tally receipt register. Do not create another receipt manually; linked entries have been stopped.',
              ),
            );
            break;
          }
        } catch (e) {
          final confirmed = await _reconcileAfterWrite(
            draft,
            company,
            choices,
            billChoices,
            names,
            updating: updating,
          );
          if (confirmed != null) {
            emit(confirmed);
            continue;
          }
          // Durable sending marker deliberately survives a lost response.
          await _record(draft, company, 'uncertain', fingerprint);
          emit(
            TallyReceiptOutcome(
              draft.id,
              'uncertain',
              'Transfer result unconfirmed in $company: $e. The automatic follow-up check could not confirm it. Use Verify selected; no second entry or later linked entry was sent.',
            ),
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
