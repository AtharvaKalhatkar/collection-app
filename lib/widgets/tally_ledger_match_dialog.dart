import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../models/erp_billing_models.dart';
import '../services/tally_integration_service.dart';
import '../services/tally_master_sync_service.dart';
import '../services/order_catalog_service.dart';
import 'tally_master_review_dialog.dart';
import '../services/tally_ledger_mapping_service.dart';
import '../utils/marathi_search_helper.dart';

Future<TallyRemoteLedger?> showTallyLedgerPicker(
  BuildContext context, {
  required List<TallyRemoteLedger> ledgers,
  required String label,
}) => showDialog<TallyRemoteLedger>(
  context: context,
  builder: (_) => _TallyLedgerPicker(ledgers: ledgers, outlet: label),
);

class TallyLedgerMatchDialog extends StatefulWidget {
  final List<SalesBillModel> bills;
  final List<PurchaseBillModel> purchaseBills;
  final String firm;
  final Map<String, String> proposedNames;
  final TallyLedgerMappingService? service;
  final bool exportOnly;
  final bool autoConnect;

  const TallyLedgerMatchDialog({
    super.key,
    required this.bills,
    this.purchaseBills = const [],
    required this.firm,
    this.proposedNames = const {},
    this.service,
    this.exportOnly = false,
    this.autoConnect = true,
  });

  static Future<void> show(
    BuildContext context, {
    required List<SalesBillModel> bills,
    required String firm,
    required Map<String, String> proposedNames,
    bool exportOnly = false,
  }) => showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => TallyLedgerMatchDialog(
      bills: bills,
      firm: firm,
      proposedNames: proposedNames,
      exportOnly: exportOnly,
    ),
  );

  static Future<void> showPurchase(
    BuildContext context, {
    required List<PurchaseBillModel> bills,
    required String firm,
    bool exportOnly = false,
  }) => showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => TallyLedgerMatchDialog(
      bills: const [],
      purchaseBills: bills,
      firm: firm,
      exportOnly: exportOnly,
    ),
  );

  @override
  State<TallyLedgerMatchDialog> createState() => _TallyLedgerMatchDialogState();
}

class _MatchVoucherRef {
  final String id;
  final String billNumber;
  final String firm;
  final String partyName;
  final String billingLabel;
  final bool isWithGst;
  final SalesBillModel? sales;
  final PurchaseBillModel? purchase;

  const _MatchVoucherRef({
    required this.id,
    required this.billNumber,
    required this.firm,
    required this.partyName,
    required this.billingLabel,
    required this.isWithGst,
    this.sales,
    this.purchase,
  });
}

class _TallyLedgerMatchDialogState extends State<TallyLedgerMatchDialog> {
  late final TallyLedgerMappingService _service;
  final _company = TextEditingController();
  final Map<String, List<_MatchVoucherRef>> _groups = {};
  Map<String, TallyLedgerMatch> _matches = {};
  List<TallyRemoteLedger> _ledgers = [];
  final Map<String, TallyBillSendOutcome> _results = {};
  Map<String, String> _stockNames = {};
  bool _busy = true;
  bool _sending = false;
  String? _message;
  String? _error;
  String _source = '';
  String _matchFilter = 'all';
  String _outletQuery = '';

  bool get _isPurchase => widget.purchaseBills.isNotEmpty;
  String get _target => _company.text.trim();
  List<_MatchVoucherRef> get _allVouchers => _isPurchase
      ? [
          for (final pb in widget.purchaseBills)
            _MatchVoucherRef(
              id: pb.id,
              billNumber: pb.billNumber,
              firm: pb.firm,
              partyName: MarathiSearchHelper.toEnglishDisplay(pb.supplierName),
              billingLabel: pb.taxTypeLabel,
              isWithGst: pb.isWithGst,
              purchase: pb,
            ),
        ]
      : [
          for (final b in widget.bills)
            _MatchVoucherRef(
              id: b.id,
              billNumber: b.billNumber,
              firm: b.firm,
              partyName: b.shopName,
              billingLabel: b.billingType.label,
              isWithGst: b.billingType.name == 'withGst',
              sales: b,
            ),
        ];

  int get _missing =>
      _groups.keys.where((key) => _matches[key]?.selected == null).length;
  bool get _ready =>
      !_busy &&
      _target.isNotEmpty &&
      _ledgers.isNotEmpty &&
      _groups.isNotEmpty &&
      _missing == 0;

  Iterable<MapEntry<String, List<_MatchVoucherRef>>> get _visibleGroups {
    final query = MarathiSearchHelper.prepareQuery(_outletQuery);
    return _groups.entries.where((entry) {
      final matched = _matches[entry.key]?.selected != null;
      if (_matchFilter == 'missing' && matched) return false;
      if (_matchFilter == 'matched' && !matched) return false;
      return query.matchesFields([
        entry.value.first.partyName,
        ...entry.value.map((bill) => bill.billNumber),
        _matches[entry.key]?.selected?.name ?? '',
      ]);
    });
  }

  @override
  void initState() {
    super.initState();
    _service = widget.service ?? TallyLedgerMappingService();
    if (_isPurchase) {
      for (final v in _allVouchers) {
        _groups
            .putIfAbsent(
              TallyLedgerMappingService.purchasePartyKey(v.purchase!),
              () => [],
            )
            .add(v);
      }
    } else {
      for (final v in _allVouchers) {
        _groups
            .putIfAbsent(TallyLedgerMappingService.partyKey(v.sales!), () => [])
            .add(v);
      }
    }
    _initialize();
  }

  Future<void> _initialize() async {
    try {
      if (_allVouchers.any((b) => b.firm != widget.firm)) {
        throw StateError('Select bills from one ERP firm at a time.');
      }
      _company.text = await _service.lastCompany(widget.firm);
      _ledgers = _service.cachedLedgers(widget.firm, _target);
      if (_ledgers.isNotEmpty) {
        _source = 'Previously loaded ledger list';
        await _match();
      }
    } catch (e) {
      _error = e.toString();
    }
    if (!mounted) return;
    setState(() => _busy = false);
    if (widget.autoConnect && TallyIntegrationService.canConnectToLocalTally) {
      await _connect();
    }
  }

  @override
  void dispose() {
    _company.dispose();
    super.dispose();
  }

  Future<void> _match() async {
    final saved = await _service.mappings(widget.firm, _target);
    _matches = {
      for (final entry in _groups.entries)
        entry.key: TallyLedgerMappingService.match(
          ledgers: _ledgers,
          names: [
            widget.proposedNames[entry.value.first.id] ??
                entry.value.first.partyName,
            // Keep tax categories distinct even for the same party.
            if (entry.value.first.isWithGst) entry.value.first.partyName,
          ],
          savedName: saved[entry.key],
        ),
    };
  }

  Future<void> _connect() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _message = null;
    });
    try {
      final companies = await _service.companies();
      if (!mounted) return;
      final selected = await showDialog<String>(
        context: context,
        builder: (ctx) => SimpleDialog(
          title: Text('Tally company for ${widget.firm}'),
          children: [
            for (final company in companies)
              SimpleDialogOption(
                onPressed: () => Navigator.pop(ctx, company),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Text(
                    company,
                    style: TextStyle(
                      fontWeight: company.toLowerCase() == _target.toLowerCase()
                          ? FontWeight.bold
                          : FontWeight.normal,
                    ),
                  ),
                ),
              ),
          ],
        ),
      );
      if (selected == null) return;
      final ledgers = await _service.ledgers(selected);
      if (!mounted) return;
      _company.text = selected;
      _ledgers = ledgers;
      _service.cacheLedgers(widget.firm, selected, ledgers);
      _source = 'Loaded from Tally • ${ledgers.length} ledgers';
      _results.clear();
      _stockNames = {};
      await _match();
    } catch (e) {
      _error = '$e';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _importXml() async {
    if (_target.isEmpty) {
      setState(() => _error = 'Enter the exact Tally company name first.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _message = null;
    });
    try {
      final files = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['xml'],
      );
      if (files.isEmpty) return;
      final bytes = await files.first.xFile.readAsBytes();
      final ledgers = TallyLedgerMappingService.parseLedgers(
        TallyLedgerMappingService.decodeXmlFile(bytes),
      );
      if (!mounted) return;
      final confirm = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Confirm the ledger file company'),
          content: Text(
            '${files.first.name} contains ${ledgers.length} ledgers.\n\n'
            'Use this file for Tally company "$_target" and ERP firm "${widget.firm}"?\n\n'
            'Choose the ledger file exported from this company.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Use ledger list'),
            ),
          ],
        ),
      );
      if (confirm != true || !mounted) return;
      _ledgers = ledgers;
      _service.cacheLedgers(widget.firm, _target, ledgers);
      _source = '${files.first.name} • ${ledgers.length} ledgers';
      _results.clear();
      _stockNames = {};
      await _match();
    } catch (e) {
      _error = '$e';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _choose(String key, TallyRemoteLedger ledger) => setState(() {
    _matches[key] = TallyLedgerMatch(ledger, 'Selected', const []);
    _message = null;
  });

  Future<void> _search(String key) async {
    final chosen = await showDialog<TallyRemoteLedger>(
      context: context,
      builder: (_) => _TallyLedgerPicker(
        ledgers: _ledgers,
        outlet: _groups[key]!.first.partyName,
      ),
    );
    if (chosen != null && mounted) _choose(key, chosen);
  }

  Map<String, String> get _byBill => {
    for (final entry in _groups.entries)
      for (final bill in entry.value)
        if (_matches[entry.key]?.selected != null)
          bill.id: _matches[entry.key]!.selected!.name,
  };

  Future<void> _save() => _service.saveMappings(widget.firm, _target, {
    for (final entry in _matches.entries)
      if (entry.value.selected != null) entry.key: entry.value.selected!.name,
  });

  Future<bool> _prepareMasters({required bool alwaysReview}) async {
    final masterService = TallyMasterSyncService(transport: _service.transport);
    final live = TallyIntegrationService.canConnectToLocalTally;
    TallyMasterSnapshot snapshot;
    if (live) {
      snapshot = await masterService.load(_target);
    } else {
      // A complete master export permits a reviewed XML workflow on HTTPS PWA.
      final files = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['xml'],
      );
      if (files.isEmpty || !mounted) return false;
      final body = TallyLedgerMappingService.decodeXmlFile(
        await files.first.xFile.readAsBytes(),
      );
      final doc = TallyMasterSyncService.document(body);
      snapshot = TallyMasterSyncService.parseSnapshot([doc]);
      if (snapshot.ledgers.isEmpty) {
        throw StateError(
          'Choose the All Masters XML exported from Tally, including ledgers, stock items, stock groups and units.',
        );
      }
      if (!mounted) return false;
      final confirm = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Confirm All Masters export'),
          content: Text(
            '${files.first.name}\n${snapshot.ledgers.length} ledgers • ${snapshot.items.length} items • ${snapshot.units.length} units\n\n'
            'Was this file exported as All Masters from "$_target"? A partial or older file may omit existing items. Use a fresh complete export.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Use this company export'),
            ),
          ],
        ),
      );
      if (confirm != true) return false;
    }
    final plan = _isPurchase
        ? await masterService.planPurchase(
            bills: widget.purchaseBills,
            firm: widget.firm,
            company: _target,
            snapshot: snapshot,
            ledgerByBill: _byBill,
            products: OrderCatalogService.allProducts,
          )
        : await masterService.plan(
            bills: widget.bills,
            firm: widget.firm,
            company: _target,
            snapshot: snapshot,
            ledgerByBill: _byBill,
            proposedNames: widget.proposedNames,
            products: OrderCatalogService.allProducts,
          );
    if (!mounted) return false;
    TallyMasterPlan? accepted;
    if (!alwaysReview && live && plan.missingCount == 0) {
      await masterService.createAndVerify(plan);
      accepted = plan;
    } else {
      accepted = await showDialog<TallyMasterPlan>(
        context: context,
        barrierDismissible: false,
        builder: (_) => TallyMasterReviewDialog(
          plan: plan,
          service: masterService,
          live: live,
        ),
      );
    }
    if (accepted == null || !mounted) return false;
    _stockNames = accepted.stockNames;
    _ledgers = [...snapshot.ledgers];
    for (final party in accepted.parties) {
      final name = party.selected ?? party.draft.name.trim();
      final ledger =
          _ledgers.where((l) => l.name == name).firstOrNull ??
          TallyRemoteLedger(name: name);
      if (!_ledgers.any((l) => l.name == name)) _ledgers.add(ledger);
      _matches[party.key] = TallyLedgerMatch(
        ledger,
        live ? 'Verified in Tally' : 'XML choice — import masters first',
        const [],
      );
    }
    await _save();
    _message = live
        ? 'Item and ${_isPurchase ? 'supplier' : 'customer'} masters verified in $_target.'
        : 'Master XML prepared. Import it in $_target first, then use Export matched XML for the bills. Nothing has been sent to Tally.';
    return true;
  }

  Future<void> _run(String action) async {
    if (action == 'send' || action == 'masters') {
      if (_busy || _target.isEmpty || _allVouchers.isEmpty) return;
    } else if (!_ready) {
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _message = null;
      _sending = action == 'send';
    });
    try {
      if (action == 'send' || action == 'masters') {
        if (!await _prepareMasters(alwaysReview: action == 'masters')) return;
        if (action == 'masters') return;
      }
      await _save();
      if (action == 'save') {
        _message =
            'Ledger choices saved on this device for ${widget.firm} → $_target.';
      } else if (action == 'xml') {
        _stockNames = await TallyMasterSyncService(
          transport: _service.transport,
        ).itemMappings(widget.firm, _target);
        if (_isPurchase) {
          await TallyIntegrationService.exportPurchaseBillsToTallyXml(
            bills: widget.purchaseBills,
            companyName: _target,
            partyNameOverridesByBillId: _byBill,
            stockNameOverrides: _stockNames,
          );
        } else {
          await TallyIntegrationService.exportSalesBillsToTallyXml(
            bills: widget.bills,
            companyName: _target,
            partyNameOverridesByBillId: _byBill,
            stockNameOverrides: _stockNames,
          );
        }
        _message =
            'XML downloaded with the chosen ledger names. Import it once in $_target. This download is not a Tally acceptance.';
      } else {
        _results.clear();
        final results = _isPurchase
            ? await _service.sendPurchaseReviewed(
                bills: widget.purchaseBills,
                firm: widget.firm,
                company: _target,
                ledgerByBill: _byBill,
                stockNameOverrides: _stockNames,
                onResult: (result) {
                  if (mounted) setState(() => _results[result.billId] = result);
                },
              )
            : await _service.sendReviewed(
                bills: widget.bills,
                firm: widget.firm,
                company: _target,
                ledgerByBill: _byBill,
                stockNameOverrides: _stockNames,
                onResult: (result) {
                  if (mounted) setState(() => _results[result.billId] = result);
                },
              );
        final sent = results.where((r) => r.status == 'sent').length;
        final skipped = results.where((r) => r.status == 'existing').length;
        final review = results.where((r) => !r.accepted).length;
        final remaining = _allVouchers.length - results.length;
        _message =
            '$sent sent • $skipped duplicates skipped (already in Tally) • $review need review • $remaining not attempted.';
      }
    } catch (e) {
      _error = '$e';
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _sending = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final narrow = size.width < 750;
    return PopScope(
      canPop: !_busy,
      child: Dialog(
        insetPadding: EdgeInsets.all(narrow ? 10 : 28),
        clipBehavior: Clip.antiAlias,
        child: SizedBox(
          width: 1080,
          height: size.height * .9,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                color: const Color(0xFF284F81),
                padding: const EdgeInsets.all(16),
                child: Row(
                  children: [
                    const Icon(Icons.compare_arrows, color: Colors.white),
                    const SizedBox(width: 10),
                    const Expanded(
                      child: Text(
                        'Match Tally Ledgers',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 19,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    IconButton(
                      onPressed: _busy ? null : () => Navigator.pop(context),
                      icon: const Icon(Icons.close, color: Colors.white),
                    ),
                  ],
                ),
              ),
              if (_busy) const LinearProgressIndicator(minHeight: 3),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    Text(
                      _isPurchase
                          ? '${widget.firm} • ${_allVouchers.length} purchase bills • ${_groups.length} supplier ledgers'
                          : '${widget.firm} • ${_allVouchers.length} bills • ${_groups.length} outlet ledgers',
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 16,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      _isPurchase
                          ? 'Choose the Tally supplier ledger for each Purchase bill. ERP supplier names stay unchanged. With GST and Without GST choices are saved separately.'
                          : 'Choose the Tally ledger for each outlet. ERP outlet names stay unchanged. With GST and Without GST choices are saved separately.',
                    ),
                    const SizedBox(height: 16),
                    TextField(
                      key: const ValueKey('tally_company'),
                      controller: _company,
                      enabled: !_busy,
                      decoration: const InputDecoration(
                        labelText: 'Target company — exact name in Tally',
                        border: OutlineInputBorder(),
                        prefixIcon: Icon(Icons.business),
                      ),
                      onChanged: (_) => setState(() {
                        _ledgers = [];
                        _matches = {};
                        _results.clear();
                        _source = '';
                        _stockNames = {};
                        _message = null;
                      }),
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 10,
                      runSpacing: 8,
                      children: [
                        OutlinedButton.icon(
                          key: const ValueKey('load_tally_ledgers'),
                          onPressed: _busy ? null : _connect,
                          icon: const Icon(Icons.sync),
                          label: const Text('Load from Tally'),
                        ),
                        OutlinedButton.icon(
                          key: const ValueKey('import_tally_ledgers'),
                          onPressed: _busy ? null : _importXml,
                          icon: const Icon(Icons.upload_file),
                          label: const Text('Import ledger XML'),
                        ),
                        OutlinedButton.icon(
                          key: const ValueKey('review_tally_masters'),
                          onPressed: _busy || _target.isEmpty
                              ? null
                              : () => _run('masters'),
                          icon: const Icon(Icons.inventory_2_outlined),
                          label: const Text('Items & new ledgers'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    if (!TallyIntegrationService.canConnectToLocalTally)
                      const Text(
                        'On this PWA, Items & new ledgers uses a fresh All Masters XML from Tally and exports missing masters. Direct creation and sending use the Tally-connected desktop / localhost app.',
                        style: TextStyle(color: Color(0xFF52627A)),
                      ),
                    if (_ledgers.isEmpty)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 8),
                        child: Text(
                          'Tally: List of Accounts → Ledgers → Export → XML. Load that file above.',
                        ),
                      ),
                    if (_source.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Text(
                          '$_source • ${_groups.length - _missing} matched • $_missing to choose',
                          style: const TextStyle(
                            color: Color(0xFF0F766E),
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    if (_error != null) _notice(_error!, true),
                    if (_message != null) _notice(_message!, false),
                    const SizedBox(height: 8),
                    if (_ledgers.isNotEmpty) ...[
                      TextField(
                        key: const ValueKey('tally_outlet_filter'),
                        decoration: InputDecoration(
                          hintText: _isPurchase
                              ? 'Find supplier, bill or matched ledger'
                              : 'Find outlet, bill or matched ledger',
                          prefixIcon: const Icon(Icons.search),
                          border: const OutlineInputBorder(),
                          isDense: true,
                        ),
                        onChanged: (value) =>
                            setState(() => _outletQuery = value),
                      ),
                      Wrap(
                        spacing: 8,
                        children: [
                          ChoiceChip(
                            label: Text('All (${_groups.length})'),
                            selected: _matchFilter == 'all',
                            onSelected: (_) =>
                                setState(() => _matchFilter = 'all'),
                          ),
                          ChoiceChip(
                            label: Text('Needs matching ($_missing)'),
                            selected: _matchFilter == 'missing',
                            onSelected: (_) =>
                                setState(() => _matchFilter = 'missing'),
                          ),
                          ChoiceChip(
                            label: Text(
                              'Matched (${_groups.length - _missing})',
                            ),
                            selected: _matchFilter == 'matched',
                            onSelected: (_) =>
                                setState(() => _matchFilter = 'matched'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                    ],
                    for (final entry in _visibleGroups)
                      _partyRow(entry.key, entry.value, narrow),
                    if (_results.isNotEmpty) ...[
                      const Padding(
                        padding: EdgeInsets.only(top: 16, bottom: 8),
                        child: Text(
                          'Bill results',
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 17,
                          ),
                        ),
                      ),
                      for (final v in _allVouchers)
                        ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          leading: Icon(
                            _results[v.id]?.accepted == true
                                ? Icons.check_circle
                                : Icons.info_outline,
                            color: _results[v.id]?.accepted == true
                                ? Colors.teal
                                : Colors.orange,
                          ),
                          title: Text('${v.billNumber} • ${v.partyName}'),
                          subtitle: SelectableText(
                            _results[v.id]?.detail ?? 'Not attempted',
                          ),
                          trailing: Text(
                            _results[v.id]?.status ?? 'Waiting',
                          ),
                        ),
                    ],
                  ],
                ),
              ),
              const Divider(height: 1),
              Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (_ledgers.isNotEmpty && _missing > 0)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Text(
                          '$_missing ledger(s) need matching or creation. Use Items & new ledgers, or review them when sending.',
                        ),
                      ),
                    Wrap(
                      alignment: WrapAlignment.end,
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        TextButton(
                          onPressed: _busy
                              ? null
                              : () => Navigator.pop(context),
                          child: const Text('Close'),
                        ),
                        OutlinedButton(
                          onPressed: _ready ? () => _run('save') : null,
                          child: const Text('Save choices'),
                        ),
                        OutlinedButton.icon(
                          key: const ValueKey('export_matched_tally_xml'),
                          onPressed: _ready ? () => _run('xml') : null,
                          icon: const Icon(Icons.download),
                          label: const Text('Export matched XML'),
                        ),
                        if (!widget.exportOnly)
                          FilledButton.icon(
                            key: const ValueKey('send_matched_tally_bills'),
                            onPressed:
                                !_busy &&
                                    _target.isNotEmpty &&
                                    _allVouchers.isNotEmpty &&
                                    TallyIntegrationService
                                        .canConnectToLocalTally
                                ? () => _run('send')
                                : null,
                            icon: const Icon(Icons.send),
                            label: Text(
                              _sending
                                  ? 'Sending…'
                                  : _isPurchase
                                  ? 'Send ${_allVouchers.length} purchases to Tally'
                                  : 'Send ${_allVouchers.length} bills to Tally',
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _notice(String text, bool error) => Container(
    margin: const EdgeInsets.only(top: 8),
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: error ? const Color(0xFFFFF1F2) : const Color(0xFFF0FDFA),
      borderRadius: BorderRadius.circular(8),
    ),
    child: SelectableText(
      text,
      style: TextStyle(
        color: error ? const Color(0xFF9F1239) : const Color(0xFF115E59),
      ),
    ),
  );

  Widget _partyRow(String key, List<_MatchVoucherRef> bills, bool narrow) {
    final match = _matches[key];
    final selected = match?.selected;
    final outlet = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          bills.first.partyName,
          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
        ),
        const SizedBox(height: 4),
        Text(
          '${bills.first.billingLabel} • ${bills.length} bill(s)',
          style: const TextStyle(color: Color(0xFF52627A)),
        ),
        Text(
          bills.map((b) => b.billNumber).join(', '),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
      ],
    );
    final picker = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        OutlinedButton(
          onPressed: _busy || _ledgers.isEmpty ? null : () => _search(key),
          style: OutlinedButton.styleFrom(padding: const EdgeInsets.all(14)),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  selected?.name ?? 'Search / select Tally ledger',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 8),
              const Icon(Icons.search, size: 20),
            ],
          ),
        ),
        const SizedBox(height: 5),
        Text(
          match?.status ?? 'Load a ledger list first',
          style: TextStyle(
            color: selected != null
                ? const Color(0xFF0F766E)
                : const Color(0xFFB45309),
          ),
        ),
        if (selected == null && match != null && match.suggestions.isNotEmpty)
          Wrap(
            spacing: 6,
            children: [
              for (final suggestion in match.suggestions.take(3))
                ActionChip(
                  label: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 240),
                    child: Text(
                      suggestion.name,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  onPressed: _busy ? null : () => _choose(key, suggestion),
                ),
            ],
          ),
      ],
    );
    return Container(
      key: ValueKey('tally_match_$key'),
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: selected != null
              ? const Color(0xFF99D5C8)
              : const Color(0xFFD6DFEB),
        ),
      ),
      child: narrow
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [outlet, const SizedBox(height: 12), picker],
            )
          : Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: outlet),
                const Padding(
                  padding: EdgeInsets.all(12),
                  child: Icon(Icons.arrow_forward, size: 20),
                ),
                Expanded(child: picker),
              ],
            ),
    );
  }
}

class _TallyLedgerPicker extends StatefulWidget {
  final List<TallyRemoteLedger> ledgers;
  final String outlet;
  const _TallyLedgerPicker({required this.ledgers, required this.outlet});
  @override
  State<_TallyLedgerPicker> createState() => _TallyLedgerPickerState();
}

class _TallyLedgerPickerState extends State<_TallyLedgerPicker> {
  String _query = '';
  @override
  Widget build(BuildContext context) {
    final query = MarathiSearchHelper.prepareQuery(_query);
    final list = widget.ledgers
        .where((l) => query.matches(l.searchText))
        .toList();
    return AlertDialog(
      title: Text('Tally ledger for ${widget.outlet}'),
      content: SizedBox(
        width: 620,
        height:
            (MediaQuery.sizeOf(context).height -
                MediaQuery.viewInsetsOf(context).bottom) *
            .55,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              key: const ValueKey('tally_ledger_search'),
              autofocus: true,
              decoration: const InputDecoration(
                labelText: 'Search name, GSTIN or phone',
                prefixIcon: Icon(Icons.search),
              ),
              onChanged: (value) => setState(() => _query = value),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text('${list.length} ledgers'),
            ),
            Expanded(
              child: list.isEmpty
                  ? const Center(
                      child: Text('No ledger found. Try another name.'),
                    )
                  : ListView.builder(
                      itemCount: list.length,
                      itemBuilder: (_, index) {
                        final ledger = list[index];
                        return ListTile(
                          title: Text(ledger.name),
                          subtitle: Text(
                            [
                              ledger.group,
                              ledger.gstin,
                              ledger.phone,
                            ].where((s) => s.isNotEmpty).join(' • '),
                          ),
                          onTap: () => Navigator.pop(context, ledger),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
      ],
    );
  }
}
