import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:xml/xml.dart';

import '../models/erp_billing_models.dart';
import '../models/order_model.dart';
import '../utils/marathi_search_helper.dart';
import 'tally_integration_service.dart';
import 'tally_ledger_mapping_service.dart';

/// A name and its units as actually returned by the selected Tally company.
class TallyStockMaster {
  final String name, unit, alternateUnit;
  const TallyStockMaster(this.name, this.unit, this.alternateUnit);
  bool acceptsUnit(String value) =>
      _unitKey(value) == _unitKey(unit) ||
      (alternateUnit.isNotEmpty && _unitKey(value) == _unitKey(alternateUnit));

  // Tally commonly returns UOMs in upper case (for example PCS), while the
  // ERP catalogue may store the same unit as Pcs. UOM matching is semantic,
  // so casing and surrounding whitespace must not make an existing master
  // appear missing or incompatible.
  static String _unitKey(String value) => value.trim().toUpperCase();
}

class TallyMasterSnapshot {
  final List<TallyRemoteLedger> ledgers;
  final List<TallyStockMaster> items;
  final Set<String> units, groups;
  const TallyMasterSnapshot({
    required this.ledgers,
    required this.items,
    required this.units,
    required this.groups,
  });
}

/// Editable new master data. These values do not modify ERP catalog/outlet data.
class TallyNewLedger {
  String name, address, phone, gstin, state, registration, parentGroup;
  TallyNewLedger({
    required this.name,
    this.address = '',
    this.phone = '',
    this.gstin = '',
    this.state = '',
    this.registration = 'Unregistered',
    this.parentGroup = 'Sundry Debtors',
  });

  bool get isCreditor => parentGroup.toLowerCase().contains('creditor');
  String get roleNoun => isCreditor ? 'supplier' : 'customer';

  List<String> get errors => [
    if (name.trim().isEmpty) 'Enter a ledger name.',
    if (state.trim().isEmpty) 'Enter the $roleNoun state as named in Tally.',
    if (!{
      'Regular',
      'Composition',
      'Unregistered',
      'Consumer',
    }.contains(registration))
      'Select a GST registration type.',
    if ({'Regular', 'Composition'}.contains(registration) &&
        !RegExp(
          r'^[0-9]{2}[A-Z]{5}[0-9]{4}[A-Z][A-Z0-9]Z[A-Z0-9]$',
        ).hasMatch(gstin.trim()))
      'Enter the 15-character GSTIN for this registered $roleNoun.',
    if ({'Unregistered', 'Consumer'}.contains(registration) &&
        gstin.trim().isNotEmpty)
      'Choose Regular or Composition for a $roleNoun with a GSTIN.',
  ];
}

class TallyNewItem {
  String name, group, unit, alternateUnit, hsn, taxability;
  double conversion, gst, mrp, saleRate, purchaseRate;
  final DateTime effectiveFrom;
  TallyNewItem({
    required this.name,
    required this.unit,
    required this.effectiveFrom,
    this.group = '',
    this.alternateUnit = '',
    this.conversion = 0,
    this.hsn = '',
    this.taxability = 'Taxable',
    this.gst = 0,
    this.mrp = 0,
    this.saleRate = 0,
    this.purchaseRate = 0,
  });

  List<String> get errors => [
    if (name.trim().isEmpty) 'Enter the Tally item name.',
    if (unit.trim().isEmpty)
      'The bill unit is missing. Correct the ERP bill first.',
    if (!RegExp(r'^\d{4}(\d{2})?(\d{2})?$').hasMatch(hsn.trim()))
      'Enter a 4, 6 or 8 digit HSN code.',
    if (!{'Taxable', 'Exempt', 'Nil Rated'}.contains(taxability))
      'Select the GST taxability.',
    if (!gst.isFinite || gst < 0 || gst > 100)
      'GST must be between 0 and 100%.',
    if (taxability != 'Taxable' && gst != 0)
      'Exempt / Nil Rated items must have 0% GST.',
    if (alternateUnit.trim().isNotEmpty &&
        (alternateUnit.trim() == unit.trim() ||
            !conversion.isFinite ||
            conversion <= 0))
      'Use a different alternate unit and a positive conversion.',
    if ([mrp, saleRate, purchaseRate].any((v) => !v.isFinite || v < 0))
      'Rates and MRP must be valid non-negative amounts.',
  ];
}

class TallyPartyPlan {
  final String key;
  final List<SalesBillModel> bills;
  final List<PurchaseBillModel> purchaseBills;
  String? selected;
  final TallyNewLedger draft;
  bool reviewed = false;
  TallyPartyPlan(
    this.key,
    this.bills,
    this.selected,
    this.draft, {
    this.purchaseBills = const [],
  });

  String get displayTitle => bills.isNotEmpty
      ? bills.first.shopName
      : purchaseBills.first.supplierName;
  String get displaySubtitle => bills.isNotEmpty
      ? '${bills.first.billingType.label} • ${bills.map((b) => b.billNumber).join(', ')}'
      : '${purchaseBills.first.taxTypeLabel} • ${purchaseBills.map((b) => b.billNumber).join(', ')}';
}

class TallyItemPlan {
  /// Original stock name is also the key used by the existing voucher writer.
  final String key;
  final Set<String> billUnits;
  final TallyNewItem draft;
  String? selected;
  bool reviewed = false;
  TallyItemPlan(this.key, this.billUnits, this.selected, this.draft);
}

class TallyMasterPlan {
  final String firm, company;
  final TallyMasterSnapshot snapshot;
  final List<TallyPartyPlan> parties;
  final List<TallyItemPlan> items;
  final Map<String, String> accountingLedgers;
  TallyMasterPlan(
    this.firm,
    this.company,
    this.snapshot,
    this.parties,
    this.items, {
    this.accountingLedgers = const {},
  });
  int get missingCount =>
      parties.where((p) => p.selected == null).length +
      items.where((p) => p.selected == null).length +
      accountingLedgers.keys
          .where(
            (name) => !snapshot.ledgers.any(
              (l) => l.name.toLowerCase() == name.toLowerCase(),
            ),
          )
          .length;
  Map<String, String> get ledgerByBill => {
    for (final p in parties) ...{
      for (final b in p.bills) b.id: p.selected ?? p.draft.name.trim(),
      for (final pb in p.purchaseBills)
        pb.id: p.selected ?? p.draft.name.trim(),
    },
  };
  Map<String, String> get stockNames => {
    for (final p in items) p.key: p.selected ?? p.draft.name.trim(),
  };
  List<String> get errors => [
    for (final p in parties)
      if (p.selected == null) ...[
        if (!p.reviewed) '${p.draft.name}: review the new customer details.',
        ...p.draft.errors.map((e) => '${p.draft.name}: $e'),
      ],
    for (final p in items)
      if (p.selected == null) ...[
        if (!p.reviewed) '${p.draft.name}: review the new item details.',
        ...p.draft.errors.map((e) => '${p.draft.name}: $e'),
        if (p.billUnits.any(
          (u) => u != p.draft.unit && u != p.draft.alternateUnit,
        ))
          '${p.draft.name}: bills use incompatible units. Correct the bill units first.',
      ],
  ];
}

/// Create-only master import. No opening balances, stock, alteration or deletion.
/// Every write is checked against a fresh company snapshot, then read back.
class TallyMasterSyncService {
  final TallyXmlTransport transport;
  static final Set<String> _locks = {};
  TallyMasterSyncService({required this.transport});
  static String _norm(String s) => s.trim().toLowerCase();
  static String _prefsKey(String firm, String company) =>
      'app_tally_stock_mapping_v1:${TallyLedgerMappingService.scope(firm, company)}';

  static XmlDocument document(String raw) {
    final clean = raw.replaceAllMapped(RegExp(r'&#(\d+);'), (m) {
      final n = int.parse(m[1]!);
      return n < 32 && !{9, 10, 13}.contains(n) ? '' : m[0]!;
    });
    final doc = XmlDocument.parse(clean);
    final errors = [
      ...doc.findAllElements('LINEERROR'),
      ...doc.findAllElements('ERROR'),
    ].map((e) => e.innerText.trim()).where((s) => s.isNotEmpty).toSet();
    if (errors.isNotEmpty) throw StateError(errors.join(' • '));
    if (doc.findAllElements('STATUS').any((e) => e.innerText.trim() == '0')) {
      throw StateError(
        'Tally could not read the selected company. Open it and retry.',
      );
    }
    return doc;
  }

  static String field(XmlElement e, String tag) =>
      e.findElements(tag).firstOrNull?.innerText.trim() ?? '';
  static String name(XmlElement e) =>
      (e.getAttribute('NAME') ??
              e.findAllElements('NAME').firstOrNull?.innerText ??
              '')
          .trim();

  Future<XmlDocument> _read(String company, String type, String fields) async {
    final doc = document(
      await transport(
        TallyLedgerMappingService.collectionRequest(
          type: type,
          fields: fields,
          company: company,
        ),
        true,
      ),
    );
    if (doc.findAllElements('COLLECTION').isEmpty) {
      throw StateError(
        'Tally did not return a complete $type list. No masters were created. Reload from Tally.',
      );
    }
    return doc;
  }

  Future<TallyMasterSnapshot> load(String company) async {
    if (!(await TallyLedgerMappingService(
      transport: transport,
    ).companies()).contains(company)) {
      throw StateError('Open "$company" in Tally before checking masters.');
    }
    final ledgers = await _read(
      company,
      'Ledger',
      'Name,Parent,PartyGSTIN,LedgerMobile,GUID',
    );
    final items = await _read(
      company,
      'StockItem',
      'Name,BaseUnits,AdditionalUnits',
    );
    final units = await _read(company, 'Unit', 'Name');
    final groups = await _read(company, 'StockGroup', 'Name');
    return parseSnapshot([ledgers, items, units, groups]);
  }

  static TallyMasterSnapshot parseSnapshot(List<XmlDocument> docs) =>
      TallyMasterSnapshot(
        ledgers: [
          for (final doc in docs)
            for (final e in doc.findAllElements('LEDGER'))
              if (name(e).isNotEmpty)
                TallyRemoteLedger(
                  name: name(e),
                  group: field(e, 'PARENT'),
                  gstin: field(e, 'PARTYGSTIN'),
                  phone: field(e, 'LEDGERMOBILE'),
                  guid: field(e, 'GUID'),
                ),
        ],
        items: [
          for (final doc in docs)
            for (final e in doc.findAllElements('STOCKITEM'))
              if (name(e).isNotEmpty)
                TallyStockMaster(
                  name(e),
                  field(e, 'BASEUNITS'),
                  field(e, 'ADDITIONALUNITS'),
                ),
        ],
        units: {
          for (final doc in docs)
            for (final e in doc.findAllElements('UNIT'))
              if (name(e).isNotEmpty) name(e),
        },
        groups: {
          for (final doc in docs)
            for (final e in doc.findAllElements('STOCKGROUP'))
              if (name(e).isNotEmpty) name(e),
        },
      );

  Future<TallyMasterPlan> plan({
    required List<SalesBillModel> bills,
    required String firm,
    required String company,
    required TallyMasterSnapshot snapshot,
    Map<String, String> ledgerByBill = const {},
    Map<String, String> proposedNames = const {},
    List<CatalogProduct> products = const [],
  }) async {
    if (bills.isEmpty ||
        bills.any(
          (b) => b.firm != firm || b.status.toLowerCase() == 'cancelled',
        )) {
      throw StateError('Select active bills from one ERP firm.');
    }
    final prefs = await SharedPreferences.getInstance();
    final stored =
        jsonDecode(prefs.getString(_prefsKey(firm, company)) ?? '{}') as Map;
    final grouped = <String, List<SalesBillModel>>{};
    for (final b in bills) {
      grouped
          .putIfAbsent(TallyLedgerMappingService.partyKey(b), () => [])
          .add(b);
    }
    final parties = <TallyPartyPlan>[];
    for (final entry in grouped.entries) {
      final b = entry.value.first;
      final requested =
          ledgerByBill[b.id] ??
          proposedNames[b.id] ??
          MarathiSearchHelper.toProperEnglishName(b.shopName);
      final existing = snapshot.ledgers
          .where((l) => _norm(l.name) == _norm(requested))
          .firstOrNull;
      final gstin = b.buyerGstin.trim().toUpperCase();
      parties.add(
        TallyPartyPlan(
          entry.key,
          entry.value,
          existing?.name,
          TallyNewLedger(
            name: requested,
            address: b.shopAddress,
            phone: b.shopMobile,
            gstin: gstin,
            registration: gstin.isEmpty ? 'Unregistered' : 'Regular',
          ),
        ),
      );
    }
    final earliest = bills
        .map((b) => b.billDate)
        .reduce((a, b) => a.isBefore(b) ? a : b);
    final items = _planItems(
      firm: firm,
      snapshot: snapshot,
      stored: stored,
      lineLists: bills.map((b) => b.items),
      earliest: earliest,
      products: products,
    );
    return TallyMasterPlan(firm, company, snapshot, parties, items);
  }

  Future<TallyMasterPlan> planPurchase({
    required List<PurchaseBillModel> bills,
    required String firm,
    required String company,
    required TallyMasterSnapshot snapshot,
    Map<String, String> ledgerByBill = const {},
    List<CatalogProduct> products = const [],
  }) async {
    if (bills.isEmpty || bills.any((b) => b.firm != firm)) {
      throw StateError('Select purchase bills from one ERP firm.');
    }
    final prefs = await SharedPreferences.getInstance();
    final stored =
        jsonDecode(prefs.getString(_prefsKey(firm, company)) ?? '{}') as Map;
    final grouped = <String, List<PurchaseBillModel>>{};
    for (final b in bills) {
      grouped
          .putIfAbsent(TallyLedgerMappingService.purchasePartyKey(b), () => [])
          .add(b);
    }
    final parties = <TallyPartyPlan>[];
    for (final entry in grouped.entries) {
      final b = entry.value.first;
      final requested =
          ledgerByBill[b.id] ??
          MarathiSearchHelper.toEnglishDisplay(b.supplierName);
      final existing = snapshot.ledgers
          .where((l) => _norm(l.name) == _norm(requested))
          .firstOrNull;
      final gstin = b.supplierGst.trim().toUpperCase();
      parties.add(
        TallyPartyPlan(
          entry.key,
          const [],
          existing?.name,
          TallyNewLedger(
            name: requested,
            phone: b.supplierPhone,
            gstin: gstin,
            registration: gstin.isEmpty ? 'Unregistered' : 'Regular',
            parentGroup: 'Sundry Creditors',
          ),
          purchaseBills: entry.value,
        ),
      );
    }
    final earliest = bills
        .map((b) => b.purchaseDate)
        .reduce((a, b) => a.isBefore(b) ? a : b);
    final items = _planItems(
      firm: firm,
      snapshot: snapshot,
      stored: stored,
      lineLists: bills.map((b) => b.items),
      earliest: earliest,
      products: products,
    );
    return TallyMasterPlan(
      firm,
      company,
      snapshot,
      parties,
      items,
      accountingLedgers: {
        if (bills.any((b) => b.additionalDiscount > 0))
          'Discount Received': 'Indirect Incomes',
      },
    );
  }

  List<TallyItemPlan> _planItems({
    required String firm,
    required TallyMasterSnapshot snapshot,
    required Map stored,
    required Iterable<List<ErpBillLineItem>> lineLists,
    required DateTime earliest,
    required List<CatalogProduct> products,
  }) {
    final items = <String, TallyItemPlan>{};
    for (final lines in lineLists) {
      for (final line in lines) {
        final key = line.tallyBillDisplayName;
        if (items.containsKey(key)) {
          items[key]!.billUnits.add(line.unit);
          continue;
        }
        final saved = stored[key] as String?;
        final remote = snapshot.items
            .where(
              (i) =>
                  saved != null ? i.name == saved : _norm(i.name) == _norm(key),
            )
            .firstOrNull;
        final product = products
            .where((p) => p.id == line.productId && p.firm == firm)
            .firstOrNull;
        // Invoice values keep variant names and units intact. Catalog supplies master data,
        // but never a batch/free-line selling rate as a new standard rate.
        final variant = product?.variants
            .where((v) => v.label == line.variantLabel)
            .firstOrNull;
        final draft = TallyNewItem(
          name: saved ?? key,
          unit: line.unit,
          effectiveFrom: earliest,
          group: product?.company ?? line.company,
          hsn: line.hsnCode.isNotEmpty
              ? line.hsnCode
              : (variant?.hsnCode.isNotEmpty == true
                    ? variant!.hsnCode
                    : product?.hsnCode ?? ''),
          gst: variant != null && variant.gstPercent > 0
              ? variant.gstPercent
              : product?.gstPercent ?? line.gstPercent,
          taxability: product?.taxabilityType ?? 'Taxable',
          mrp: variant?.mrp ?? product?.mrp ?? line.mrp,
          saleRate:
              variant?.rate ??
              product?.rate ??
              (line.isSchemeFree ? 0 : line.rate),
          purchaseRate: variant?.purchaseRate ?? product?.purchaseRate ?? 0,
        );
        if (product != null &&
            product.defaultUnit == line.unit &&
            product.alternateUnit.isNotEmpty &&
            product.alternateUnit != line.unit &&
            line.unitsPerCase > 1) {
          draft.alternateUnit = product.alternateUnit;
          draft.conversion = line.unitsPerCase.toDouble();
        }
        items[key] = TallyItemPlan(key, {line.unit}, remote?.name, draft);
      }
    }
    // Existing master with a different UOM requires explicit selection/correction.
    for (final p in items.values) {
      final remote = snapshot.items
          .where((i) => i.name == p.selected)
          .firstOrNull;
      if (remote != null && p.billUnits.any((u) => !remote.acceptsUnit(u))) {
        p.selected = null;
      }
    }
    return items.values.toList();
  }

  static String _tag(String tag, Object value) =>
      '<$tag>${TallyIntegrationService.xmlEscape('$value')}</$tag>';
  static String envelope(String company, List<String> masters) =>
      '''<ENVELOPE><HEADER><TALLYREQUEST>Import Data</TALLYREQUEST></HEADER>
<BODY><IMPORTDATA><REQUESTDESC><REPORTNAME>All Masters</REPORTNAME><STATICVARIABLES>${_tag('SVCURRENTCOMPANY', company)}</STATICVARIABLES></REQUESTDESC>
<REQUESTDATA>${masters.map((m) => '<TALLYMESSAGE xmlns:UDF="TallyUDF">$m</TALLYMESSAGE>').join()}</REQUESTDATA></IMPORTDATA></BODY></ENVELOPE>''';

  static String unitXml(String name) =>
      '<UNIT ACTION="Create">${_tag('NAME', name)}<ISSIMPLEUNIT>Yes</ISSIMPLEUNIT><DECIMALPLACES>0</DECIMALPLACES></UNIT>';
  static String groupXml(String name) =>
      '<STOCKGROUP ACTION="Create">${_tag('NAME', name)}</STOCKGROUP>';
  static String ledgerXml(TallyNewLedger l) {
    if (l.errors.isNotEmpty) throw StateError(l.errors.join(' '));
    return '<LEDGER ACTION="Create">${_tag('NAME', l.name.trim())}'
        '<PARENT>${TallyIntegrationService.xmlEscape(l.parentGroup)}</PARENT><ISBILLWISEON>Yes</ISBILLWISEON>'
        '${_tag('MAILINGNAME', l.name.trim())}<ADDRESS.LIST TYPE="String">${_tag('ADDRESS', l.address.trim())}</ADDRESS.LIST>'
        '<COUNTRYNAME>India</COUNTRYNAME>${_tag('LEDSTATENAME', l.state.trim())}'
        '${_tag('LEDGERMOBILE', l.phone.trim())}${_tag('GSTREGISTRATIONTYPE', l.registration)}'
        '${_tag('PARTYGSTIN', l.gstin.trim())}</LEDGER>';
  }

  static String itemXml(TallyNewItem i) {
    if (i.errors.isNotEmpty) throw StateError(i.errors.join(' '));
    final date = TallyIntegrationService.formatTallyDate(i.effectiveFrom);
    final rates = {
      'CGST': i.gst / 2,
      'SGST/UTGST': i.gst / 2,
      'IGST': i.gst,
      'Cess': 0.0,
    };
    return '<STOCKITEM ACTION="Create">${_tag('NAME', i.name.trim())}'
        '${i.group.trim().isEmpty ? '' : _tag('PARENT', i.group.trim())}${_tag('BASEUNITS', i.unit)}'
        '${i.alternateUnit.trim().isEmpty ? '' : '${_tag('ADDITIONALUNITS', i.alternateUnit.trim())}${_tag('CONVERSION', i.conversion)}<DENOMINATOR>1</DENOMINATOR>'}'
        '<GSTAPPLICABLE>Applicable</GSTAPPLICABLE><GSTTYPEOFSUPPLY>Goods</GSTTYPEOFSUPPLY>'
        '<GSTDETAILS.LIST>${_tag('APPLICABLEFROM', date)}<CALCULATIONTYPE>On Value</CALCULATIONTYPE>'
        '${_tag('HSNCODE', i.hsn.trim())}${_tag('TAXABILITY', i.taxability)}'
        '<STATEWISEDETAILS.LIST><STATENAME>&#4; Any</STATENAME>'
        '${rates.entries.map((e) => '<RATEDETAILS.LIST>${_tag('GSTRATEDUTYHEAD', e.key)}<GSTRATEVALUATIONTYPE>Based on Value</GSTRATEVALUATIONTYPE>${_tag('GSTRATE', e.value)}</RATEDETAILS.LIST>').join()}'
        '</STATEWISEDETAILS.LIST></GSTDETAILS.LIST>'
        '<STANDARDPRICELIST.LIST>${_tag('DATE', date)}${_tag('RATE', '${i.saleRate.toStringAsFixed(2)}/${i.unit}')}</STANDARDPRICELIST.LIST>'
        '<STANDARDCOSTLIST.LIST>${_tag('DATE', date)}${_tag('RATE', '${i.purchaseRate.toStringAsFixed(2)}/${i.unit}')}</STANDARDCOSTLIST.LIST>'
        '<MRPDETAILS.LIST>${_tag('FROMDATE', date)}<MRPRATEDETAILS.LIST><STATENAME>&#4; Any</STATENAME>${_tag('MRPRATE', i.mrp.toStringAsFixed(2))}</MRPRATEDETAILS.LIST></MRPDETAILS.LIST>'
        '</STOCKITEM>';
  }

  static List<({String type, String name, String xml})> missingMasters(
    TallyMasterPlan plan,
    TallyMasterSnapshot current,
  ) {
    if (plan.errors.isNotEmpty) throw StateError(plan.errors.join('\n'));
    final result = <({String type, String name, String xml})>[];
    final unitNames = current.units.map(_norm).toSet();
    final groupNames = current.groups.map(_norm).toSet();
    final ledgerNames = current.ledgers.map((l) => _norm(l.name)).toSet();
    final itemNames = current.items.map((l) => _norm(l.name)).toSet();
    final planned = <String>{};
    for (final entry in plan.accountingLedgers.entries) {
      final existing = current.ledgers
          .where((l) => _norm(l.name) == _norm(entry.key))
          .firstOrNull;
      if (existing != null) {
        if (_norm(existing.group) != _norm(entry.value)) {
          throw StateError(
            '"${entry.key}" must be under ${entry.value} in Tally. Review this ledger before sending the purchase.',
          );
        }
        continue;
      }
      result.add((
        type: 'Ledger',
        name: entry.key,
        xml:
            '<LEDGER NAME="${TallyIntegrationService.xmlEscape(entry.key)}" ACTION="Create">${_tag('NAME', entry.key)}${_tag('PARENT', entry.value)}<ISBILLWISEON>No</ISBILLWISEON></LEDGER>',
      ));
      planned.add('Ledger:${_norm(entry.key)}');
    }
    for (final p in plan.parties.where((p) => p.selected == null)) {
      final name = p.draft.name.trim();
      if (ledgerNames.contains(_norm(name))) {
        throw StateError(
          'Ledger "$name" already exists. Select it from Tally instead of creating it.',
        );
      }
      if (!planned.add('Ledger:${_norm(name)}')) {
        throw StateError(
          'Two outlets use the new ledger "$name". Create it for one outlet first, then select it for the other.',
        );
      }
      result.add((type: 'Ledger', name: name, xml: ledgerXml(p.draft)));
    }
    for (final p in plan.items.where((p) => p.selected == null)) {
      final i = p.draft;
      final name = i.name.trim();
      if (itemNames.contains(_norm(name))) {
        throw StateError(
          'Stock item "$name" already exists. Select it, or correct its units in Tally.',
        );
      }
      if (!planned.add('StockItem:${_norm(name)}')) {
        throw StateError(
          'Two ERP items use the new Tally name "$name". Review their mappings first.',
        );
      }
      for (final unit in [
        i.unit,
        i.alternateUnit.trim(),
      ].where((u) => u.isNotEmpty)) {
        // Unit spelling in vouchers must be exactly the same as in Tally.
        if (unitNames.contains(_norm(unit)) &&
            !current.units.contains(unit) &&
            !result.any((r) => r.type == 'Unit' && r.name == unit)) {
          throw StateError(
            'Unit "$unit" differs from Tally spelling. Correct the ERP bill unit before sending.',
          );
        }
        if (unitNames.add(_norm(unit))) {
          result.add((type: 'Unit', name: unit, xml: unitXml(unit)));
        }
      }
      final group = i.group.trim();
      if (group.isNotEmpty && groupNames.add(_norm(group))) {
        result.add((type: 'StockGroup', name: group, xml: groupXml(group)));
      }
      result.add((type: 'StockItem', name: name, xml: itemXml(i)));
    }
    return result;
  }

  Future<Map<String, String>> itemMappings(String firm, String company) async {
    final prefs = await SharedPreferences.getInstance();
    return Map<String, String>.from(
      jsonDecode(prefs.getString(_prefsKey(firm, company)) ?? '{}') as Map,
    );
  }

  Future<void> saveItemMappings(TallyMasterPlan plan) async {
    final prefs = await SharedPreferences.getInstance();
    final key = _prefsKey(plan.firm, plan.company);
    final mappings = Map<String, String>.from(
      jsonDecode(prefs.getString(key) ?? '{}') as Map,
    )..addAll(plan.stockNames);
    if (!await prefs.setString(key, jsonEncode(mappings))) {
      throw StateError(
        'Could not save the item mappings. Retry before sending bills.',
      );
    }
  }

  void _validateSelections(TallyMasterPlan plan, TallyMasterSnapshot current) {
    for (final p in plan.parties.where((p) => p.selected != null)) {
      if (!current.ledgers.any((l) => l.name == p.selected)) {
        throw StateError(
          'Ledger "${p.selected}" no longer exists. Reload and review.',
        );
      }
    }
    for (final p in plan.items.where((p) => p.selected != null)) {
      final item = current.items.where((i) => i.name == p.selected).firstOrNull;
      if (item == null || p.billUnits.any((u) => !item.acceptsUnit(u))) {
        throw StateError(
          'Stock item "${p.selected}" is missing or has different units. Reload and review.',
        );
      }
    }
  }

  Future<void> createAndVerify(
    TallyMasterPlan plan, {
    void Function(String)? onProgress,
  }) async {
    final lock = TallyLedgerMappingService.scope(plan.firm, plan.company);
    if (!_locks.add(lock)) {
      throw StateError(
        'A master creation is already running for this company.',
      );
    }
    try {
      final current = await load(plan.company);
      _validateSelections(plan, current);
      final masters = missingMasters(plan, current);
      for (final master in masters) {
        onProgress?.call('Creating ${master.type}: ${master.name}');
        // Check immediately before each create. Never send Alter or overwrite an existing master.
        final before = await _read(plan.company, master.type, 'Name');
        final exists = before
            .findAllElements(master.type.toUpperCase())
            .any((e) => _norm(name(e)) == _norm(master.name));
        if (exists) {
          throw StateError(
            '${master.type} "${master.name}" appeared in Tally during this review. Reload and select it.',
          );
        }
        try {
          final response = document(
            await transport(envelope(plan.company, [master.xml]), false),
          );
          int count(String tag) =>
              int.tryParse(
                response.findAllElements(tag).firstOrNull?.innerText.trim() ??
                    '',
              ) ??
              -1;
          if (count('CREATED') != 1 ||
              count('ERRORS') != 0 ||
              (count('ALTERED') > 0) ||
              (count('IGNORED') > 0) ||
              (count('COMBINED') > 0)) {
            throw StateError(
              'Tally did not confirm one new master (created ${count('CREATED')}, errors ${count('ERRORS')}).',
            );
          }
          final after = await _read(plan.company, master.type, 'Name');
          if (!after
              .findAllElements(master.type.toUpperCase())
              .any((e) => name(e) == master.name)) {
            throw StateError('The new master could not be found on read-back.');
          }
        } catch (e) {
          throw StateError(
            '${master.type} "${master.name}": $e\nNo bills sent. Some masters may already be created. Reload from Tally before retrying.',
          );
        }
      }
      // Final read validates every mapped bill item and customer, not merely import counts.
      final finalSnapshot = await load(plan.company);
      for (final p in plan.parties) {
        p.selected ??= p.draft.name.trim();
      }
      for (final p in plan.items) {
        p.selected ??= p.draft.name.trim();
      }
      _validateSelections(plan, finalSnapshot);
      for (final entry in plan.accountingLedgers.entries) {
        if (!finalSnapshot.ledgers.any(
          (l) =>
              _norm(l.name) == _norm(entry.key) &&
              _norm(l.group) == _norm(entry.value),
        )) {
          throw StateError(
            'Could not verify ${entry.key} in Tally. No purchase bills sent.',
          );
        }
      }
      await saveItemMappings(plan);
    } finally {
      _locks.remove(lock);
    }
  }
}
