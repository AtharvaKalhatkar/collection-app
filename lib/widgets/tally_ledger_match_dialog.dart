import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../models/erp_billing_models.dart';
import '../services/tally_integration_service.dart';
import '../services/tally_master_sync_service.dart';
import '../services/order_catalog_service.dart';
import 'tally_master_review_dialog.dart';
import '../services/tally_ledger_mapping_service.dart';
import '../services/tally_sales_sequence.dart';
import '../utils/marathi_search_helper.dart';

Future<TallyRemoteLedger?> showTallyLedgerPicker(
  BuildContext context, {
  required List<TallyRemoteLedger> ledgers,
  required String label,
}) => showDialog<TallyRemoteLedger>(
  context: context,
  builder: (_) => _TallyLedgerPicker(ledgers: ledgers, outlet: label),
);

Future<bool> showTallySalesForceConfirmation(
  BuildContext context,
  TallySalesForceSendWarning warning,
) async {
  var acknowledged = false;
  return await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDialogState) => AlertDialog(
            title: const Text('Force send this bill?'),
            content: SizedBox(
              width: 480,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SelectableText(
                      'Invoice: ${warning.bill.billNumber}\n'
                      'Date: ${DateFormat('dd MMM yyyy').format(warning.bill.billDate)}\n'
                      'Customer: ${warning.bill.shopName}\n'
                      'Tally ledger: ${warning.ledger}\n'
                      'Company: ${warning.company}\n'
                      'Amount: ₹${warning.bill.grandTotal.toStringAsFixed(2)}',
                    ),
                    const SizedBox(height: 12),
                    Text(
                      warning.existingVoucherFound
                          ? 'This bill is already in Tally.'
                          : 'We could not find this bill in Tally now.',
                    ),
                    if (warning.previousResultUnknown)
                      const Text('Tally did not confirm the earlier send.'),
                    const SizedBox(height: 12),
                    const Text(
                      'This sends a NEW copy of this bill. If it is already in Tally, '
                      'it may be counted twice in sales, stock and the customer balance. '
                      'It will not replace the old copy. We keep your ERP bill number. '
                      'Tally can still refuse the entry; we will show its reply.',
                    ),
                    const SizedBox(height: 8),
                    CheckboxListTile(
                      key: const ValueKey('acknowledge_force_tally_sale'),
                      contentPadding: EdgeInsets.zero,
                      controlAffinity: ListTileControlAffinity.leading,
                      value: acknowledged,
                      onChanged: (value) =>
                          setDialogState(() => acknowledged = value == true),
                      title: const Text(
                        'I checked this bill and want a new entry, even if a copy exists.',
                      ),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                autofocus: true,
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                key: const ValueKey('confirm_force_tally_sale'),
                onPressed: acknowledged ? () => Navigator.pop(ctx, true) : null,
                child: const Text('Force send new entry'),
              ),
            ],
          ),
        ),
      ) ??
      false;
}

Future<bool> showTallySalesSequenceWarning(
  BuildContext context,
  TallySalesSequenceWarning warning, {
  required String company,
}) async =>
    await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: const Text('Missing invoice numbers'),
        content: SizedBox(
          width: 440,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Before invoice ${warning.beforeInvoice} in $company:'),
                const SizedBox(height: 12),
                for (final gap in warning.gaps)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Text(
                      gap.label,
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                  ),
                const SizedBox(height: 8),
                const Text(
                  'These numbers are not in the selected bills and were not found '
                  'in Tally for this series. They may be unselected or cancelled bills. '
                  'OK continues with the next selected invoice, keeping its ERP number. '
                  'No missing invoice will be created.',
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Stop batch'),
          ),
          FilledButton(
            autofocus: true,
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('OK, continue'),
          ),
        ],
      ),
    ) ??
    false;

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
  final _scroll = ScrollController();
  final _dialogFocus = FocusNode(debugLabel: 'Tally send');
  late final List<SalesBillModel> _orderedBills;
  final Map<String, List<_MatchVoucherRef>> _groups = {};
  Map<String, TallyLedgerMatch> _matches = {};
  List<TallyRemoteLedger> _ledgers = [];
  final Map<String, TallyBillSendOutcome> _results = {};
  Map<String, String> _stockNames = {};
  bool _busy = true;
  bool _sending = false;
  String? _message;
  String? _progress;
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
          for (final b in _orderedBills)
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

  bool get _canSend =>
      !_busy &&
      !widget.exportOnly &&
      _target.isNotEmpty &&
      _allVouchers.isNotEmpty &&
      TallyIntegrationService.canConnectToLocalTally;

  int get _remainingToSend => _allVouchers.where((b) => _results[b.id]?.accepted != true).length;
  bool get _canSendRemaining => _canSend && _remainingToSend > 0;

  KeyEventResult _navigationKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    if (_busy ||
        HardwareKeyboard.instance.isControlPressed ||
        HardwareKeyboard.instance.isAltPressed ||
        HardwareKeyboard.instance.isMetaPressed) {
      return KeyEventResult.ignored;
    }
    final focused = FocusManager.instance.primaryFocus;
    final editing =
        focused?.context?.findAncestorWidgetOfExactType<EditableText>() != null;
    if (editing) return KeyEventResult.ignored;
    if (event.logicalKey == LogicalKeyboardKey.arrowDown ||
        event.logicalKey == LogicalKeyboardKey.arrowUp) {
      if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
        FocusScope.of(context).nextFocus();
      } else {
        FocusScope.of(context).previousFocus();
      }
      return KeyEventResult.handled;
    }
    if (focused == _dialogFocus &&
        (event.logicalKey == LogicalKeyboardKey.enter ||
            event.logicalKey == LogicalKeyboardKey.numpadEnter)) {
      final first = _visibleGroups.firstOrNull;
      if (_ledgers.isNotEmpty && first != null) _search(first.key);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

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
    _orderedBills = TallySalesSequence.ordered(widget.bills.where((b) => b.status.toLowerCase() != 'reserved'));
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
    _scroll.dispose();
    _dialogFocus.dispose();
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

  Future<bool> _prepareMasters({
    required bool alwaysReview,
    List<SalesBillModel>? bills,
  }) async {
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
            bills: bills ?? _orderedBills,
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

  Future<void> _run(String action, {SalesBillModel? forceBill}) async {
    final isSend = action == 'send' || action == 'force';
    final sendingBills = forceBill == null
        ? _orderedBills.where((b) => _results[b.id]?.accepted != true).toList()
        : [forceBill];
    final sendingPurchases = widget.purchaseBills.where((b) => _results[b.id]?.accepted != true).toList();
    if (action == 'send' && _remainingToSend == 0) return;
    if (isSend || action == 'masters') {
      if (_busy || _target.isEmpty || _allVouchers.isEmpty) return;
    } else if (!_ready) {
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _message = null;
      _sending = isSend;
      _progress = _sending ? 'Checking Tally before sending…' : null;
    });
    try {
      if (isSend || action == 'masters') {
        if (!await _prepareMasters(
          alwaysReview: action == 'masters',
          bills: sendingBills,
        )) {
          return;
        }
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
            bills: _orderedBills,
            companyName: _target,
            partyNameOverridesByBillId: _byBill,
            stockNameOverrides: _stockNames,
          );
        }
        _message =
            'XML downloaded with the chosen ledger names. Import it once in $_target. This download is not a Tally acceptance.';
      } else {
        String? stoppedBefore;
        final results = _isPurchase
            ? await _service.sendPurchaseReviewed(
                bills: sendingPurchases,
                firm: widget.firm,
                company: _target,
                ledgerByBill: _byBill,
                stockNameOverrides: _stockNames,
                onResult: (result) {
                  if (mounted) setState(() => _results[result.billId] = result);
                },
              )
            : await _service.sendReviewed(
                bills: sendingBills,
                firm: widget.firm,
                company: _target,
                ledgerByBill: {
                  for (final bill in sendingBills) bill.id: _byBill[bill.id]!,
                },
                stockNameOverrides: _stockNames,
                forceBillIds: forceBill == null ? const {} : {forceBill.id},
                confirmForceSend: (warning) async {
                  if (!mounted) return false;
                  setState(
                    () => _progress = 'Waiting for Force send confirmation',
                  );
                  final proceed = await showTallySalesForceConfirmation(
                    context,
                    warning,
                  );
                  if (mounted && proceed) {
                    setState(
                      () => _progress =
                          'Force sending ${warning.bill.billNumber}',
                    );
                  }
                  return proceed && mounted;
                },
                onResult: (result) {
                  if (mounted) setState(() => _results[result.billId] = result);
                },
                onProgress: (bill, position, total) {
                  if (mounted) {
                    setState(() {
                      _progress =
                          'Processing $position of $total • ${bill.billNumber}';
                    });
                  }
                },
                confirmSequenceGap: (warning) async {
                  if (!mounted) return false;
                  setState(
                    () => _progress = 'Waiting for missing-number confirmation',
                  );
                  final proceed = await showTallySalesSequenceWarning(
                    context,
                    warning,
                    company: _target,
                  );
                  if (!proceed) stoppedBefore = warning.beforeInvoice;
                  return proceed && mounted;
                },
              );
        final sent = results.where((r) => r.status == 'sent').length;
        final skipped = results.where((r) => r.status == 'existing').length;
        final review = results
            .where((r) => !r.accepted && r.status != 'cancelled')
            .length;
        final cancelled = results.where((r) => r.status == 'cancelled').length;
        final remaining =
            (_isPurchase ? sendingPurchases.length : sendingBills.length) -
            results.length;
        _message =
            '${stoppedBefore == null ? '' : 'Stopped before $stoppedBefore. '}'
            '$sent sent • $skipped already in Tally • $review need checking • $remaining not sent yet'
            '${cancelled == 0 ? '' : ' • $cancelled cancelled'}.';
      }
    } catch (e) {
      _error = '$e';
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _sending = false;
          _progress = null;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final narrow = size.width < 750;
    return ScrollbarTheme(
      data: ScrollbarTheme.of(context).copyWith(minThumbLength: 48),
      child: PopScope(
        canPop: !_busy,
        child: CallbackShortcuts(
          bindings: {
            const SingleActivator(
              LogicalKeyboardKey.enter,
              control: true,
              includeRepeats: false,
            ): () {
              if (_canSend) _run('send');
            },
            const SingleActivator(
              LogicalKeyboardKey.numpadEnter,
              control: true,
              includeRepeats: false,
            ): () {
              if (_canSend) _run('send');
            },
            const SingleActivator(
              LogicalKeyboardKey.keyS,
              control: true,
              includeRepeats: false,
            ): () {
              if (_ready) _run('save');
            },
            const SingleActivator(
              LogicalKeyboardKey.escape,
              includeRepeats: false,
            ): () {
              if (!_busy) Navigator.of(context).maybePop();
            },
          },
          child: Focus(
            focusNode: _dialogFocus,
            autofocus: true,
            onKeyEvent: _navigationKey,
            child: Dialog(
              insetPadding: EdgeInsets.all(narrow ? 8 : 16),
              clipBehavior: Clip.antiAlias,
              child: SizedBox(
                width: size.width - (narrow ? 16 : 32),
                height: size.height - (narrow ? 16 : 32),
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
                            onPressed: _busy
                                ? null
                                : () => Navigator.pop(context),
                            icon: const Icon(Icons.close, color: Colors.white),
                          ),
                        ],
                      ),
                    ),
                    if (_busy) const LinearProgressIndicator(minHeight: 3),
                    if (_progress != null)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                        child: Text(
                          _progress!,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                      ),
                    Expanded(
                      child: Scrollbar(
                        key: const ValueKey('tally_sales_scrollbar'),
                        controller: _scroll,
                        thumbVisibility: true,
                        trackVisibility: true,
                        interactive: true,
                        thickness: narrow ? 10 : 14,
                        radius: const Radius.circular(8),
                        child: ListView(
                          controller: _scroll,
                          padding: const EdgeInsets.fromLTRB(16, 16, 30, 16),
                          children: [
                            Text(
                              '${widget.firm} • ${_allVouchers.length} ${_isPurchase ? 'purchase' : 'sales'} bills • ${_groups.length} ledgers',
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 16,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              _isPurchase
                                  ? 'Choose the Tally supplier ledger for each purchase bill.'
                                  : 'Choose the Tally ledger for each outlet. ERP outlet names stay unchanged. With GST and Without GST choices are saved separately.',
                            ),
                            const SizedBox(height: 6),
                            Text(
                              _isPurchase ? 'Purchase bills send one by one.' : 'Bills send one by one in invoice-number order. Gaps pause for your confirmation.',
                            ),
                            const SizedBox(height: 6),
                            SelectableText(
                              'Send order: ${_allVouchers.map((bill) => bill.billNumber).join(' → ')}',
                            ),
                            if (!narrow)
                              const Padding(
                                padding: EdgeInsets.only(top: 6),
                                child: Text(
                                  'Tab / ↑ ↓: move • Enter: choose • Ctrl+Enter: send • Ctrl+S: save choices • Esc: back',
                                ),
                              ),
                            const SizedBox(height: 16),
                            TextField(
                              key: const ValueKey('tally_company'),
                              controller: _company,
                              enabled: !_busy,
                              decoration: const InputDecoration(
                                labelText:
                                    'Target company — exact name in Tally',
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
                              onSubmitted: (_) {
                                if (!_busy) _connect();
                              },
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
                                padding: const EdgeInsets.symmetric(
                                  vertical: 8,
                                ),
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
                                decoration: const InputDecoration(
                                  hintText:
                                      'Find outlet, bill or matched ledger',
                                  prefixIcon: Icon(Icons.search),
                                  border: OutlineInputBorder(),
                                  isDense: true,
                                ),
                                onChanged: (value) =>
                                    setState(() => _outletQuery = value),
                                onSubmitted: (_) {
                                  final first = _visibleGroups.firstOrNull;
                                  if (!_busy && first != null) {
                                    _search(first.key);
                                  }
                                },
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
                                    onSelected: (_) => setState(
                                      () => _matchFilter = 'missing',
                                    ),
                                  ),
                                  ChoiceChip(
                                    label: Text(
                                      'Matched (${_groups.length - _missing})',
                                    ),
                                    selected: _matchFilter == 'matched',
                                    onSelected: (_) => setState(
                                      () => _matchFilter = 'matched',
                                    ),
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
                              for (final bill in _allVouchers)
                                ListTile(
                                  dense: true,
                                  contentPadding: EdgeInsets.zero,
                                  leading: Icon(
                                    _results[bill.id]?.accepted == true
                                        ? Icons.check_circle
                                        : Icons.info_outline,
                                    color: _results[bill.id]?.accepted == true
                                        ? Colors.teal
                                        : Colors.orange,
                                  ),
                                  title: Text(
                                    '${bill.billNumber} • ${bill.partyName}',
                                  ),
                                  subtitle: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      SelectableText(
                                        _results[bill.id]?.message ??
                                            'Not attempted',
                                      ),
                                      if (_results[bill.id]
                                              ?.technicalDetails
                                              .isNotEmpty ==
                                          true)
                                        ExpansionTile(
                                          tilePadding: EdgeInsets.zero,
                                          title: const Text(
                                            'Details from Tally',
                                          ),
                                          children: [
                                            SelectableText(
                                              _results[bill.id]!
                                                  .technicalDetails,
                                            ),
                                          ],
                                        ),
                                      if (!_isPurchase &&
                                          !widget.exportOnly &&
                                          _results.containsKey(bill.id))
                                        TextButton.icon(
                                          key: ValueKey(
                                            'force_tally_sale_${bill.id}',
                                          ),
                                          onPressed: _canSend
                                              ? () => _run(
                                                  'force',
                                                  forceBill: bill.sales!,
                                                )
                                              : null,
                                          icon: const Icon(
                                            Icons.warning_amber_rounded,
                                            size: 18,
                                          ),
                                          label: const Text(
                                            'Force send this bill',
                                          ),
                                        ),
                                    ],
                                  ),
                                  trailing: Text(
                                    _results[bill.id]?.label ?? 'Waiting',
                                  ),
                                ),
                            ],
                          ],
                        ),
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
                                  key: const ValueKey(
                                    'send_matched_tally_bills',
                                  ),
                                  onPressed: _canSendRemaining
                                      ? () => _run('send')
                                      : null,
                                  icon: const Icon(Icons.send),
                                  label: Text(
                                    _sending
                                        ? 'Sending…'
                                        : _remainingToSend == 0
                                        ? 'All bills accepted'
                                        : 'Send $_remainingToSend bills to Tally',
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
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SelectableText(
          error ? tallySalesErrorMessage(text) : text,
          style: TextStyle(
            color: error ? const Color(0xFF9F1239) : const Color(0xFF115E59),
          ),
        ),
        if (error && tallySalesErrorMessage(text) != text)
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            title: const Text('Details from Tally'),
            children: [SelectableText(text)],
          ),
      ],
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
  int _cursor = 0;
  final _scroll = ScrollController();

  List<TallyRemoteLedger> get _visible {
    final query = MarathiSearchHelper.prepareQuery(_query);
    return widget.ledgers.where((l) => query.matches(l.searchText)).toList();
  }

  double get _rowHeight =>
      76 * MediaQuery.textScalerOf(context).scale(1).clamp(1, 2);

  void _chooseCurrent() {
    final list = _visible;
    if (list.isNotEmpty) {
      Navigator.pop(context, list[_cursor.clamp(0, list.length - 1)]);
    }
  }

  KeyEventResult _key(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    if (HardwareKeyboard.instance.isControlPressed ||
        HardwareKeyboard.instance.isAltPressed ||
        HardwareKeyboard.instance.isMetaPressed) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter) {
      if (event is KeyDownEvent) _chooseCurrent();
      return KeyEventResult.handled;
    }
    if (key != LogicalKeyboardKey.arrowDown &&
        key != LogicalKeyboardKey.arrowUp) {
      return KeyEventResult.ignored;
    }
    final list = _visible;
    if (list.isNotEmpty) {
      setState(
        () =>
            _cursor = (_cursor + (key == LogicalKeyboardKey.arrowDown ? 1 : -1))
                .clamp(0, list.length - 1),
      );
      if (_scroll.hasClients) {
        final top = _cursor * _rowHeight;
        final bottom = top + _rowHeight;
        final viewport = _scroll.position.viewportDimension;
        final target = top < _scroll.offset
            ? top
            : bottom > _scroll.offset + viewport
            ? bottom - viewport
            : _scroll.offset;
        _scroll.jumpTo(target.clamp(0, _scroll.position.maxScrollExtent));
      }
    }
    return KeyEventResult.handled;
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final list = _visible;
    return ScrollbarTheme(
      data: ScrollbarTheme.of(context).copyWith(minThumbLength: 48),
      child: AlertDialog(
        title: Text('Tally ledger for ${widget.outlet}'),
        content: Focus(
          onKeyEvent: _key,
          child: SizedBox(
            width: 900,
            height:
                (MediaQuery.sizeOf(context).height -
                    MediaQuery.viewInsetsOf(context).bottom) *
                .7,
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
                  onChanged: (value) {
                    setState(() {
                      _query = value;
                      _cursor = 0;
                    });
                    if (_scroll.hasClients) _scroll.jumpTo(0);
                  },
                  onSubmitted: (_) => _chooseCurrent(),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Text(
                    '${list.length} ledgers • ↑ ↓ move • Enter select',
                  ),
                ),
                Expanded(
                  child: list.isEmpty
                      ? const Center(
                          child: Text('No ledger found. Try another name.'),
                        )
                      : Scrollbar(
                          key: const ValueKey('tally_ledger_picker_scrollbar'),
                          controller: _scroll,
                          thumbVisibility: true,
                          trackVisibility: true,
                          interactive: true,
                          thickness: 14,
                          radius: const Radius.circular(8),
                          child: ListView.builder(
                            controller: _scroll,
                            padding: const EdgeInsets.only(right: 18),
                            itemExtent: _rowHeight,
                            itemCount: list.length,
                            itemBuilder: (_, index) {
                              final ledger = list[index];
                              return ListTile(
                                selected: index == _cursor,
                                selectedTileColor: const Color(0xFFE7EFFB),
                                title: Text(
                                  ledger.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                subtitle: Text(
                                  [
                                    ledger.group,
                                    ledger.gstin,
                                    ledger.phone,
                                  ].where((s) => s.isNotEmpty).join(' • '),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                onTap: () => Navigator.pop(context, ledger),
                              );
                            },
                          ),
                        ),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
        ],
      ),
    );
  }
}
