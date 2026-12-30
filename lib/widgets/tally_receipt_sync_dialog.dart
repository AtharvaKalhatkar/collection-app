import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:xml/xml.dart';

import '../models/collection_model.dart';
import '../services/receipt_accounting_service.dart';
import '../services/tally_integration_service.dart';
import '../services/tally_ledger_mapping_service.dart';
import '../services/tally_receipt_sync_service.dart';
import '../utils/file_download/file_download.dart';
import '../utils/marathi_search_helper.dart';
import 'tally_ledger_match_dialog.dart';

class TallyReceiptSyncDialog extends StatefulWidget {
  final List<CollectionModel> receipts;
  final String initialFirm;
  final TallyReceiptSyncService? service;
  final bool autoConnect;
  final Set<String> initialSelectedReceiptIds;
  // Re-read the authoritative collection before a transfer; a date/amount may
  // have changed on another screen/device while this review was open.
  final CollectionModel? Function(String)? currentReceipt;
  final bool Function()? canSend;
  const TallyReceiptSyncDialog({
    super.key,
    required this.receipts,
    required this.initialFirm,
    this.service,
    this.autoConnect = true,
    this.initialSelectedReceiptIds = const {},
    this.currentReceipt,
    this.canSend,
  });

  static Future<void> show(
    BuildContext context, {
    required List<CollectionModel> receipts,
    required String firm,
    required CollectionModel? Function(String) currentReceipt,
    required bool Function() canSend,
    Set<String> initialSelectedReceiptIds = const {},
  }) => showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => TallyReceiptSyncDialog(
      receipts: receipts,
      initialFirm: firm,
      currentReceipt: currentReceipt,
      canSend: canSend,
      initialSelectedReceiptIds: initialSelectedReceiptIds,
    ),
  );

  @override
  State<TallyReceiptSyncDialog> createState() => _TallyReceiptSyncDialogState();
}

class _TallyReceiptSyncDialogState extends State<TallyReceiptSyncDialog> {
  late final TallyReceiptSyncService _service;
  late String _firm;
  final _company = TextEditingController();
  final List<TallyReceiptDraft> _all = [];
  final Map<String, String> _invalid = {};
  final Set<String> _selected = {};
  List<TallyRemoteLedger> _ledgers = [];
  Map<String, String> _choices = {}, _billChoices = {};
  final Map<String, TallyReceiptOutcome> _results = {};
  bool _busy = false, _live = false, _issuesOnly = false;
  String _query = '', _message = '', _error = '';
  String get _target => _company.text.trim();
  List<TallyReceiptDraft> get _drafts =>
      _all.where((d) => d.voucher.firm == _firm).toList();
  List<TallyReceiptDraft> get _chosen =>
      _drafts.where((d) => _selected.contains(d.receipt.id)).toList();
  int get _ready =>
      _chosen.where((d) => _results[d.id]?.canSend == true).length;
  List<String> get _firms => {
    'Purva Enterprises',
    'Manas Sales',
    ..._all.map((d) => d.voucher.firm),
  }.toList();

  @override
  void initState() {
    super.initState();
    _firm = widget.initialFirm == 'ALL'
        ? 'Purva Enterprises'
        : widget.initialFirm;
    _service = widget.service ?? TallyReceiptSyncService();
    for (final receipt in widget.receipts) {
      try {
        final drafts = TallyReceiptSyncService.drafts(receipt);
        _all.addAll(drafts);
        if (drafts.isEmpty) {
          _invalid[receipt.id] =
              '${receipt.shopName}: bounced / no exportable entries. Review any earlier Tally posting separately.';
        }
      } catch (e) {
        _invalid[receipt.id] =
            '${receipt.shopName} • ${receipt.billNumber}: $e';
      }
    }
    _selected.addAll(
      widget.initialSelectedReceiptIds.intersection(
        widget.receipts.map((receipt) => receipt.id).toSet(),
      ),
    );
    _initialize();
  }

  Future<void> _initialize() async {
    final firm = _firm;
    final name = await _service.ledgers.lastCompany(firm);
    if (!mounted) return;
    if (_firm != firm) return;
    _company.text = name;
    setState(() {});
    if (widget.autoConnect && TallyIntegrationService.canConnectToLocalTally) {
      await _connect();
    }
  }

  @override
  void dispose() {
    _company.dispose();
    super.dispose();
  }

  Future<void> _work(Future<void> Function() body) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = '';
      _message = '';
    });
    try {
      await body();
    } catch (e) {
      _error = e.toString();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _match() async {
    final saved = await _service.mappings(_firm, _target);
    _billChoices = await _service.billMappings(_firm, _target);
    _choices = {
      for (final entry in saved.entries)
        if (entry.key.startsWith('bankType:') ||
            entry.key.startsWith('chequeBank:'))
          entry.key: entry.value,
    };
    for (final draft in _drafts) {
      for (final entry in draft.voucher.entries) {
        final key = draft.ledgerKey(entry);
        final match = TallyLedgerMappingService.match(
          ledgers: _ledgers,
          names: [draft.proposedName(entry), entry.ledger],
          savedName: saved[key],
        );
        if (match.selected != null) _choices[key] = match.selected!.name;
      }
      if (draft.receipt.paymentMode == PaymentMode.cheque ||
          draft.bankTransactionType(_choices) == 'Cheque/DD') {
        final bank = TallyReceiptSyncService.matchChequeBankName(
          draft.chequeBankName(_choices),
          TallyReceiptSyncService.chequeBankNames(_ledgers),
        );
        if (bank != null) _choices[draft.chequeBankKey] = bank;
      }
    }
    _results.clear();
  }

  Future<void> _connect() => _work(() async {
    final companies = await _service.ledgers.companies();
    if (!mounted) return;
    final company = await showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: Text('Tally company for $_firm'),
        children: [
          for (final name in companies)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, name),
              child: Text(name),
            ),
        ],
      ),
    );
    if (company == null) return;
    final list = await _service.ledgers.ledgers(company);
    _company.text = company;
    _ledgers = list;
    _live = true;
    await _match();
    _message =
        '${list.length} ledgers loaded. Select receipts, then verify their bills.';
  });

  Future<void> _import() => _work(() async {
    if (_target.isEmpty) {
      throw StateError('Enter the exact Tally company name first.');
    }
    final files = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['xml'],
    );
    if (files.isEmpty) return;
    final list = TallyLedgerMappingService.parseLedgers(
      TallyLedgerMappingService.decodeXmlFile(
        await files.first.xFile.readAsBytes(),
      ),
    );
    if (!mounted) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Confirm ledger file company'),
        content: Text(
          'Use ${files.first.name} for $_firm → $_target? Choose the ledger XML exported from this Tally company.',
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
    if (confirmed != true) return;
    _ledgers = list;
    _live = false;
    await _match();
    _message =
        'Ledger names loaded. Bill balances and prior imports require a live Tally connection to verify.';
  });

  void _ensureCurrent(List<TallyReceiptDraft> drafts) {
    if (widget.canSend != null && !widget.canSend!()) {
      throw StateError(
        'Tally transfer is unavailable for this login or while reviewing a restored backup.',
      );
    }
    for (final d in drafts) {
      if (widget.currentReceipt == null) continue;
      final current = widget.currentReceipt!(d.receipt.id);
      if (current == null ||
          jsonEncode(current.toJson()) != jsonEncode(d.receipt.toJson())) {
        throw StateError(
          'Receipt for ${d.receipt.shopName} changed or was removed during review. Close this screen and reopen it before sending.',
        );
      }
    }
  }

  Future<void> _verify() => _work(() async {
    _ensureCurrent(_chosen);
    await _service.saveMappings(_firm, _target, _choices, _billChoices);
    for (final d in _chosen) {
      _results.remove(d.id);
    }
    final outcomes = await _service.review(
      drafts: _chosen,
      firm: _firm,
      company: _target,
      choices: _choices,
      billChoices: _billChoices,
      onResult: (r) {
        if (mounted) setState(() => _results[r.id] = r);
      },
    );
    final confirmed = outcomes.where((r) => r.accepted).length;
    final ready = outcomes.where((r) => r.canSend).length;
    final blocked = outcomes.where((r) => r.status == 'blocked').length;
    _message =
        '$confirmed already in Tally • $ready ready to send • $blocked waiting for linked entries. Company: $_target. '
        'Existing entries will be skipped. Resolve any issues shown below before retrying.';
  });

  Future<void> _send({TallyReceiptDraft? update}) => _work(() async {
    final drafts = update == null ? _chosen : [update];
    _ensureCurrent(drafts);
    final outcomes = await _service.send(
      drafts: drafts,
      firm: _firm,
      company: _target,
      choices: _choices,
      billChoices: _billChoices,
      updateIds: {if (update != null) update.id},
      validateBeforeWrite: (draft) => _ensureCurrent([draft]),
      onResult: (r) {
        if (mounted) setState(() => _results[r.id] = r);
      },
    );
    final sent = outcomes
        .where((r) => r.status == 'sent' || r.status == 'updated')
        .length;
    final duplicates = outcomes.where((r) => r.status == 'existing').length;
    final issues = outcomes.where((r) => !r.accepted).length;
    _message =
        '$sent sent • $duplicates duplicates skipped (already in Tally) • $issues need attention • ${drafts.length - outcomes.length} not attempted. Company: $_target.';
    if (outcomes.isNotEmpty && outcomes.every((r) => r.accepted)) {
      final nextFirms = _all
          .where(
            (d) =>
                _selected.contains(d.receipt.id) &&
                d.receipt.businessName == _firm &&
                d.voucher.firm != _firm,
          )
          .map((d) => d.voucher.firm)
          .toSet();
      if (nextFirms.isNotEmpty) {
        _message +=
            ' Next: switch ERP firm to ${nextFirms.join(' / ')}, load that Tally company, and verify/send its linked journal. Each company is sent separately.';
      }
    }
    _issuesOnly = outcomes.any((r) => !r.accepted);
  });

  Future<void> _confirmMissing(TallyReceiptDraft draft) async {
    final target = _target;
    final firm = _firm;
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Confirm this entry is not in Tally'),
        content: SingleChildScrollView(
          child: Text(
            'Company: $target\n${draft.voucher.type}: ${draft.voucher.number}\n'
            '${draft.receipt.shopName} • ₹${draft.voucher.debit.toStringAsFixed(2)}\n'
            'Date: ${DateFormat('dd MMM yyyy').format(draft.voucher.date)}\n\n'
            'Continue only if you checked this company in Tally and deleted the entry or confirmed it is absent. '
            'The ERP will check Tally again and validate the bill balances. '
            'This step does not send an entry. If it becomes Ready, use Send matched.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const ValueKey('receipt_confirm_missing'),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('I checked — recheck Tally'),
          ),
        ],
      ),
    );
    if (yes != true || !mounted) return;
    await _work(() async {
      _ensureCurrent([draft]);
      if (target != _target || firm != _firm || !_live) {
        throw StateError(
          'The selected Tally company changed. Load and verify it again.',
        );
      }
      final outcome = await _service.confirmMissingTransfer(
        draft: draft,
        firm: firm,
        company: target,
        choices: _choices,
        billChoices: _billChoices,
        validateBeforeRecovery: (d) => _ensureCurrent([d]),
      );
      _results[draft.id] = outcome;
      _message = outcome.detail;
      if (outcome.canSend) _issuesOnly = false;
    });
  }

  Future<void> _update(TallyReceiptDraft draft) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Update the existing Tally receipt?'),
        content: Text(
          '${draft.receipt.shopName}\n${draft.voucher.number}\nCompany: $_target\n'
          'ERP date: ${DateFormat('dd MMM yyyy').format(draft.voucher.date)}\n'
          'Mode: ${draft.receipt.paymentMode.displayName}\nReference: ${draft.receipt.referenceNumber ?? draft.receipt.chequeNumber ?? "—"}\n\n'
          '${draft.bankTransactionType(_choices) == 'Cheque/DD' ? 'Cheque bank: ${draft.chequeBankName(_choices)}\n\n' : ''}'
          '${_results[draft.id]?.detail ?? 'Update the verified linked voucher.'}\n\n'
          'Proposed ledger entries:\n'
          '${draft.voucher.entries.map((e) => '${e.isDebit ? 'Dr' : 'Cr'} ₹${e.amount.toStringAsFixed(2)} — ${_choices[draft.ledgerKey(e)] ?? e.ledger}').join('\n')}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Update existing voucher'),
          ),
        ],
      ),
    );
    if (yes == true && mounted) await _send(update: draft);
  }

  Future<void> _chooseLedger(
    TallyReceiptDraft draft,
    ReceiptLedgerEntry entry,
  ) async {
    final chosen = await showTallyLedgerPicker(
      context,
      ledgers: _ledgers,
      label: entry.ledger,
    );
    if (chosen != null && mounted) {
      setState(() {
        _choices[draft.ledgerKey(entry)] = chosen.name;
        _results.clear();
      });
    }
  }

  Future<void> _chooseBill(
    TallyReceiptDraft draft,
    ReceiptLedgerEntry entry,
    VoucherBillReference ref,
  ) => _work(() async {
    final ledger = _choices[draft.ledgerKey(entry)];
    if (ledger == null) throw StateError('Select the customer ledger first.');
    final bills = await _service.bills(_target, ledger);
    if (!mounted) return;
    final chosen = await showDialog<String>(
      context: context,
      builder: (_) => _BillReferencePicker(
        ledger: ledger,
        original: ref.name,
        bills: bills.where((b) => b.availablePaise > 0).toList(),
      ),
    );
    if (chosen != null) {
      _billChoices[TallyReceiptDraft.billKey(ledger, ref.name)] = chosen;
      _results.clear();
      _message = 'Bill reference selected. Verify before sending.';
    }
  });

  Future<void> _export() => _work(() async {
    _ensureCurrent(_chosen);
    if (_chosen.isEmpty || _target.isEmpty) {
      throw StateError('Select receipts and a Tally company.');
    }
    if (_chosen.any(
      (d) =>
          _results[d.id]?.accepted == true ||
          {'changed', 'review', 'uncertain'}.contains(_results[d.id]?.status),
    )) {
      throw StateError(
        'Deselect already sent entries and entries needing review before exporting.',
      );
    }
    final names = _ledgers.map((l) => l.name).toSet();
    for (final d in _chosen) {
      if (d.voucher.entries.any(
        (e) => !names.contains(_choices[d.ledgerKey(e)]),
      )) {
        throw StateError(
          'Match every ledger before exporting ${d.voucher.number}.',
        );
      }
    }
    if (!mounted) return;
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Export receipt XML'),
        content: Text(
          'Export ${_chosen.length} entries for $_target. Import the file once in that company. '
          'This download is not a successful transfer. ${_live ? '' : 'Bill references and duplicate receipts have not been verified against live Tally.'}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Download XML'),
          ),
        ],
      ),
    );
    if (yes != true) return;
    await _service.saveMappings(_firm, _target, _choices, _billChoices);
    final docs = _chosen
        .map(
          (d) => XmlDocument.parse(
            TallyReceiptSyncService.xmlFor(d, _target, _choices, _billChoices),
          ),
        )
        .toList();
    final result = docs.first;
    final data = result.findAllElements('REQUESTDATA').single;
    for (final doc in docs.skip(1)) {
      data.children.add(doc.findAllElements('TALLYMESSAGE').single.copy());
    }
    await downloadFile(
      bytes: utf8.encode(result.toXmlString()),
      fileName:
          'Receipts_${_firm.replaceAll(' ', '_')}_${DateTime.now().millisecondsSinceEpoch}.xml',
      mimeType: 'application/xml',
    );
    _message =
        'XML downloaded. Import it once in $_target, then use Verify with a live connection to confirm acceptance.';
  });

  String _status(String value) =>
      const {
        'ready': 'Ready',
        'sent': 'Sent',
        'updated': 'Updated',
        'existing': 'Duplicate entry — skipped',
        'unmatched': 'Ledger missing',
        'bill_missing': 'Bill reference missing',
        'bank_missing': 'Cheque bank missing',
        'failed': 'Tally rejected',
        'verification_failed': 'Verification failed',
        'uncertain': 'Result unknown',
        'review': 'Needs review',
        'changed': 'Update available',
        'blocked': 'Waiting for linked entry',
      }[value] ??
      'Not verified';

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final search = MarathiSearchHelper.prepareQuery(_query);
    final groups = <String, List<TallyReceiptDraft>>{};
    for (final d in _drafts) {
      if (!search.matchesFields([
        d.receipt.shopName,
        d.receipt.billNumber,
        d.receipt.referenceNumber ?? '',
        d.voucher.number,
      ])) {
        continue;
      }
      if (_issuesOnly &&
          (_results[d.id]?.accepted == true ||
              _results[d.id]?.canSend == true)) {
        continue;
      }
      groups.putIfAbsent(d.receipt.id, () => []).add(d);
    }
    return PopScope(
      canPop: !_busy,
      child: Dialog(
        insetPadding: EdgeInsets.all(size.width < 650 ? 8 : 24),
        clipBehavior: Clip.antiAlias,
        child: SizedBox(
          width: 1120,
          height: size.height * .94,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                color: const Color(0xFF284F81),
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 8,
                ),
                child: Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'Send Receipts to Tally',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 18,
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
                  padding: const EdgeInsets.all(14),
                  children: [
                    Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      children: [
                        SizedBox(
                          width: 230,
                          child: DropdownButtonFormField<String>(
                            initialValue: _firm,
                            isExpanded: true,
                            decoration: const InputDecoration(
                              labelText: 'ERP firm',
                              border: OutlineInputBorder(),
                            ),
                            items: _firms
                                .map(
                                  (f) => DropdownMenuItem(
                                    value: f,
                                    child: Text(f),
                                  ),
                                )
                                .toList(),
                            onChanged: _busy
                                ? null
                                : (f) {
                                    if (f == null) return;
                                    setState(() {
                                      _firm = f;
                                      _live = false;
                                      _ledgers = [];
                                      _choices.clear();
                                      _results.clear();
                                      _selected.clear();
                                    });
                                    _initialize();
                                  },
                          ),
                        ),
                        SizedBox(
                          width: size.width < 650 ? size.width - 64 : 360,
                          child: TextField(
                            controller: _company,
                            enabled: !_busy,
                            decoration: const InputDecoration(
                              labelText: 'Exact Tally company name',
                              border: OutlineInputBorder(),
                            ),
                            onChanged: (_) => setState(() {
                              _live = false;
                              _ledgers = [];
                              _choices.clear();
                              _results.clear();
                            }),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        OutlinedButton.icon(
                          key: const ValueKey('receipt_tally_connect'),
                          onPressed: _busy ? null : _connect,
                          icon: const Icon(Icons.sync),
                          label: const Text('Load from Tally'),
                        ),
                        OutlinedButton.icon(
                          onPressed: _busy ? null : _import,
                          icon: const Icon(Icons.upload_file),
                          label: const Text('Import ledger XML'),
                        ),
                        TextButton(
                          onPressed: _busy || _ledgers.isEmpty
                              ? null
                              : () => _work(() async {
                                  await _service.saveMappings(
                                    _firm,
                                    _target,
                                    _choices,
                                    _billChoices,
                                  );
                                  _message =
                                      'Ledger and bill choices saved on this device.';
                                }),
                          child: const Text('Save choices'),
                        ),
                      ],
                    ),
                    if (!TallyIntegrationService.canConnectToLocalTally)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 8),
                        child: Text(
                          'Direct sending uses the updated desktop app or http://localhost:5050 on the Tally computer. On this site, import ledger XML and export matched receipt XML.',
                        ),
                      ),
                    const Text(
                      'Combined payments credit the other firm directly in the receiving company’s receipt. Then switch ERP firm and send the linked journal in the other company. Later transfers keep their dated journals. Cash is split into each firm’s cash book.',
                    ),
                    if (_error.isNotEmpty) _notice(_error, true),
                    if (_message.isNotEmpty) _notice(_message, false),
                    for (final invalid in _invalid.values)
                      _notice(invalid, true),
                    const SizedBox(height: 10),
                    TextField(
                      key: const ValueKey('receipt_tally_search'),
                      decoration: const InputDecoration(
                        prefixIcon: Icon(Icons.search),
                        labelText: 'Search outlet, bill or payment reference',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                      onChanged: (s) => setState(() => _query = s),
                    ),
                    Wrap(
                      spacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        TextButton(
                          onPressed: _busy
                              ? null
                              : () => setState(
                                  () => _selected.addAll(groups.keys),
                                ),
                          child: const Text('Select visible'),
                        ),
                        TextButton(
                          onPressed: _busy
                              ? null
                              : () => setState(_selected.clear),
                          child: const Text('Clear selection'),
                        ),
                        FilterChip(
                          label: const Text('Needs attention'),
                          selected: _issuesOnly,
                          onSelected: (v) => setState(() => _issuesOnly = v),
                        ),
                        Text(
                          '${_chosen.length} entries selected • $_ready ready',
                        ),
                      ],
                    ),
                    if (groups.isEmpty)
                      const Padding(
                        padding: EdgeInsets.all(20),
                        child: Text(
                          'No receipts for this firm and filter. Change the receipt date or select All dates in Receipt Collection.',
                        ),
                      ),
                    for (final group in groups.entries)
                      _receiptCard(group.key, group.value),
                  ],
                ),
              ),
              const Divider(height: 1),
              Padding(
                padding: const EdgeInsets.all(10),
                child: Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    OutlinedButton(
                      key: const ValueKey('receipt_tally_export'),
                      onPressed: _busy || _chosen.isEmpty || _ledgers.isEmpty
                          ? null
                          : _export,
                      child: const Text('Export XML'),
                    ),
                    OutlinedButton(
                      key: const ValueKey('receipt_tally_verify'),
                      onPressed: _busy || !_live || _chosen.isEmpty
                          ? null
                          : _verify,
                      child: const Text('Verify selected'),
                    ),
                    FilledButton.icon(
                      key: const ValueKey('receipt_tally_send'),
                      onPressed: _busy || !_live || _ready == 0
                          ? null
                          : () => _send(),
                      icon: const Icon(Icons.send, size: 16),
                      label: Text('Send matched ($_ready)'),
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
    margin: const EdgeInsets.symmetric(vertical: 6),
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: error ? const Color(0xFFFFF1F0) : const Color(0xFFEAF6F1),
      borderRadius: BorderRadius.circular(6),
    ),
    child: SelectableText(
      text,
      style: TextStyle(
        color: error ? const Color(0xFF9B1C1C) : const Color(0xFF0F766E),
      ),
    ),
  );

  Widget _chequeBankField(TallyReceiptDraft draft) {
    final selected = draft.chequeBankName(_choices);
    final names = <String>{
      ...TallyReceiptSyncService.chequeBankNames(_ledgers),
      for (final receipt in widget.receipts)
        if (receipt.paymentMode == PaymentMode.cheque &&
            (receipt.bankName?.trim().isNotEmpty ?? false))
          receipt.bankName!.trim(),
      for (final choice in _choices.entries)
        if (choice.key.startsWith('chequeBank:') &&
            choice.value.trim().isNotEmpty)
          choice.value.trim(),
    }.toList()..sort();
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Autocomplete<String>(
        key: ValueKey('receipt_cheque_bank_${draft.id}'),
        initialValue: TextEditingValue(text: selected),
        optionsBuilder: (value) {
          final query = value.text.trim().toLowerCase();
          return names.where(
            (name) =>
                query.isEmpty ||
                query == selected.toLowerCase() ||
                name.toLowerCase().contains(query),
          );
        },
        onSelected: (name) => setState(() {
          _choices[draft.chequeBankKey] = name;
          for (final related in _all.where(
            (d) => d.receipt.id == draft.receipt.id,
          )) {
            _results.remove(related.id);
          }
        }),
        fieldViewBuilder: (context, controller, focus, submit) => TextField(
          controller: controller,
          focusNode: focus,
          enabled: !_busy,
          decoration: const InputDecoration(
            labelText: 'Cheque issuing bank',
            helperText:
                'Search Tally banks or type the bank printed on the cheque.',
            helperMaxLines: 2,
            border: OutlineInputBorder(),
            suffixIcon: Icon(Icons.arrow_drop_down),
          ),
          onChanged: (name) => setState(() {
            _choices[draft.chequeBankKey] = name.trim();
            for (final related in _all.where(
              (d) => d.receipt.id == draft.receipt.id,
            )) {
              _results.remove(related.id);
            }
          }),
        ),
      ),
    );
  }

  Widget _receiptCard(String id, List<TallyReceiptDraft> drafts) {
    final receipt = drafts.first.receipt;
    final relatedFirms = _all
        .where((d) => d.receipt.id == id)
        .map((d) => d.voucher.firm)
        .toSet();
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 6),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            CheckboxListTile(
              key: ValueKey('receipt_select_$id'),
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: _selected.contains(id),
              onChanged: _busy
                  ? null
                  : (v) => setState(() {
                      if (v == true) {
                        _selected.add(id);
                      } else {
                        _selected.remove(id);
                      }
                    }),
              title: Text(
                MarathiSearchHelper.toEnglishDisplay(receipt.shopName),
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              subtitle: Text(
                '${DateFormat('dd MMM yyyy').format(receipt.collectedAt)} • ${receipt.paymentMode.displayName} • Received ₹${receipt.receivedAmount.toStringAsFixed(2)}\n${receipt.billNumber}',
              ),
            ),
            if (relatedFirms.length > 1)
              Text(
                'Linked company batches: ${relatedFirms.join(' + ')}',
                style: const TextStyle(color: Color(0xFF284F81)),
              ),
            for (final draft in drafts) ...[
              const Divider(),
              Text(
                '${draft.voucher.type} • ${draft.voucher.number}',
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              Text(
                _status(_results[draft.id]?.status ?? ''),
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  color: _results[draft.id]?.accepted == true
                      ? Colors.teal
                      : const Color(0xFF284F81),
                ),
              ),
              if (_results[draft.id] != null)
                _notice(
                  _results[draft.id]!.detail,
                  !_results[draft.id]!.accepted && !_results[draft.id]!.canSend,
                ),
              if (_results[draft.id]?.status == 'changed')
                Align(
                  alignment: Alignment.centerLeft,
                  child: OutlinedButton(
                    onPressed: _busy ? null : () => _update(draft),
                    child: const Text('Review update'),
                  ),
                ),
              if (_results[draft.id]?.canConfirmMissing == true)
                Align(
                  alignment: Alignment.centerLeft,
                  child: OutlinedButton(
                    key: ValueKey('receipt_recover_${draft.id}'),
                    onPressed: _busy || !_live
                        ? null
                        : () => _confirmMissing(draft),
                    child: const Text('Confirm deleted / not in Tally'),
                  ),
                ),
              ExpansionTile(
                key: ValueKey('receipt_allocations_${draft.id}'),
                tilePadding: EdgeInsets.zero,
                title: const Text('Ledgers & bill allocations'),
                initiallyExpanded:
                    receipt.paymentMode == PaymentMode.cheque ||
                    _results[draft.id]?.status == 'unmatched' ||
                    _results[draft.id]?.status == 'bill_missing',
                children: [
                  for (final entry in draft.voucher.entries)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            '${entry.isDebit ? 'Dr' : 'Cr'} ₹${entry.amount.toStringAsFixed(2)} • ${entry.ledger}',
                          ),
                          OutlinedButton(
                            onPressed: _busy || _ledgers.isEmpty
                                ? null
                                : () => _chooseLedger(draft, entry),
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child: Text(
                                _choices[draft.ledgerKey(entry)] ??
                                    'Select Tally ledger',
                              ),
                            ),
                          ),
                          if (draft.hasBankAllocation(entry))
                            Padding(
                              padding: const EdgeInsets.only(top: 8),
                              child: DropdownButtonFormField<String>(
                                key: ValueKey('receipt_bank_type_${draft.id}'),
                                initialValue: draft.bankTransactionType(
                                  _choices,
                                ),
                                isExpanded: true,
                                decoration: const InputDecoration(
                                  labelText: 'Bank transaction type',
                                  border: OutlineInputBorder(),
                                ),
                                items: TallyReceiptDraft.bankTransactionTypes
                                    .map(
                                      (type) => DropdownMenuItem(
                                        value: type,
                                        child: Text(type),
                                      ),
                                    )
                                    .toList(),
                                onChanged: _busy
                                    ? null
                                    : (type) {
                                        if (type == null) return;
                                        setState(() {
                                          _choices[draft.bankTypeKey] = type;
                                          _results.remove(draft.id);
                                        });
                                      },
                              ),
                            ),
                          if (draft.hasBankAllocation(entry) &&
                              draft.bankTransactionType(_choices) ==
                                  'Cheque/DD')
                            _chequeBankField(draft),
                          for (final ref in entry.references)
                            if (ref.type == 'Agst Ref')
                              TextButton(
                                onPressed: _busy || !_live
                                    ? null
                                    : () => _chooseBill(draft, entry, ref),
                                child: Align(
                                  alignment: Alignment.centerLeft,
                                  child: Text(
                                    'Bill ${ref.name} → ${_billChoices[TallyReceiptDraft.billKey(_choices[draft.ledgerKey(entry)] ?? '', ref.name)] ?? ref.name} • ₹${ref.amount.toStringAsFixed(2)}',
                                  ),
                                ),
                              )
                            else
                              Text(
                                '${ref.type}: ₹${ref.amount.toStringAsFixed(2)}',
                              ),
                        ],
                      ),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _BillReferencePicker extends StatefulWidget {
  final String ledger, original;
  final List<TallyOutstandingBill> bills;
  const _BillReferencePicker({
    required this.ledger,
    required this.original,
    required this.bills,
  });
  @override
  State<_BillReferencePicker> createState() => _BillReferencePickerState();
}

class _BillReferencePickerState extends State<_BillReferencePicker> {
  String _query = '';
  @override
  Widget build(BuildContext context) {
    final list = widget.bills
        .where((b) => b.name.toLowerCase().contains(_query.toLowerCase()))
        .toList();
    return AlertDialog(
      title: Text('Tally bill for ${widget.original}'),
      content: SizedBox(
        width: 520,
        height: MediaQuery.sizeOf(context).height * .5,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(widget.ledger),
            TextField(
              autofocus: true,
              decoration: const InputDecoration(
                labelText: 'Search outstanding bill',
              ),
              onChanged: (v) => setState(() => _query = v),
            ),
            Expanded(
              child: list.isEmpty
                  ? const Center(
                      child: Text(
                        'No outstanding bills found. Send the sales invoice first, or check earlier payments.',
                      ),
                    )
                  : ListView.builder(
                      itemCount: list.length,
                      itemBuilder: (_, i) => ListTile(
                        title: Text(list[i].name),
                        subtitle: Text(
                          'Outstanding ₹${(list[i].availablePaise / 100).toStringAsFixed(2)}',
                        ),
                        onTap: () => Navigator.pop(context, list[i].name),
                      ),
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
