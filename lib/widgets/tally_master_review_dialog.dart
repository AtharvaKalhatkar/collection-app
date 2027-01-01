import 'dart:convert';

import 'package:flutter/material.dart';

import '../services/tally_master_sync_service.dart';
import '../utils/file_download/file_download.dart';

/// The review is the user's concrete approval of the masters to create.
class TallyMasterReviewDialog extends StatefulWidget {
  final TallyMasterPlan plan;
  final TallyMasterSyncService service;
  final bool live;
  const TallyMasterReviewDialog({
    super.key,
    required this.plan,
    required this.service,
    required this.live,
  });
  @override
  State<TallyMasterReviewDialog> createState() =>
      _TallyMasterReviewDialogState();
}

class _TallyMasterReviewDialogState extends State<TallyMasterReviewDialog> {
  bool _busy = false;
  String? _error, _progress;
  TallyMasterPlan get plan => widget.plan;

  Future<String?> _pick(String title, List<String> names) async {
    var query = '';
    return showDialog<String>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) {
          final visible =
              names
                  .where((n) => n.toLowerCase().contains(query.toLowerCase()))
                  .toList()
                ..sort();
          return AlertDialog(
            title: Text(title),
            content: SizedBox(
              width: 550,
              height: MediaQuery.sizeOf(context).height * .5,
              child: Column(
                children: [
                  TextField(
                    autofocus: true,
                    decoration: const InputDecoration(
                      labelText: 'Search Tally name',
                      prefixIcon: Icon(Icons.search),
                    ),
                    onChanged: (v) => update(() => query = v),
                  ),
                  Expanded(
                    child: ListView(
                      children: [
                        for (final n in visible)
                          ListTile(
                            title: Text(n),
                            onTap: () => Navigator.pop(context, n),
                          ),
                      ],
                    ),
                  ),
                  if (visible.isEmpty)
                    const Text('No compatible master found.'),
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
        },
      ),
    );
  }

  Future<void> _ledger(TallyPartyPlan p) async {
    final d = p.draft;
    final values = <String, String>{
      'name': d.name,
      'address': d.address,
      'phone': d.phone,
      'gstin': d.gstin,
      'state': d.state,
    };
    var registration = d.registration;
    final accepted = await _edit(
      d.isCreditor ? 'New supplier ledger' : 'New customer ledger',
      (update) => [
        Text('Group: ${d.parentGroup} • Bill-wise tracking: On'),
        _field(values, 'name', 'Tally ledger name'),
        _field(values, 'address', 'Address'),
        _field(values, 'phone', 'Phone'),
        _field(values, 'state', 'State — exact Tally state name'),
        DropdownButtonFormField<String>(
          initialValue: registration,
          decoration: const InputDecoration(labelText: 'GST registration'),
          items: [
            for (final v in [
              'Regular',
              'Composition',
              'Unregistered',
              'Consumer',
            ])
              DropdownMenuItem(value: v, child: Text(v)),
          ],
          onChanged: (v) => update(() => registration = v!),
        ),
        _field(values, 'gstin', 'GSTIN (registered ${d.roleNoun}s)'),
      ],
      () => TallyNewLedger(
        name: values['name']!,
        address: values['address']!,
        phone: values['phone']!,
        state: values['state']!,
        gstin: values['gstin']!.trim().toUpperCase(),
        registration: registration,
        parentGroup: d.parentGroup,
      ).errors,
    );
    if (!accepted || !mounted) return;
    setState(() {
      d.name = values['name']!.trim();
      d.address = values['address']!.trim();
      d.phone = values['phone']!.trim();
      d.state = values['state']!.trim();
      d.gstin = values['gstin']!.trim().toUpperCase();
      d.registration = registration;
      p.selected = null;
      p.reviewed = true;
    });
  }

  Future<void> _item(TallyItemPlan p) async {
    final d = p.draft;
    final values = <String, String>{
      'name': d.name,
      'group': d.group,
      'alternate': d.alternateUnit,
      'conversion': '${d.conversion}',
      'hsn': d.hsn,
      'gst': '${d.gst}',
      'mrp': '${d.mrp}',
      'sale': '${d.saleRate}',
      'purchase': '${d.purchaseRate}',
    };
    var taxability = d.taxability;
    TallyNewItem draft() => TallyNewItem(
      name: values['name']!,
      group: values['group']!,
      unit: d.unit,
      effectiveFrom: d.effectiveFrom,
      alternateUnit: values['alternate']!,
      conversion: double.tryParse(values['conversion']!) ?? double.nan,
      hsn: values['hsn']!,
      taxability: taxability,
      gst: double.tryParse(values['gst']!) ?? double.nan,
      mrp: double.tryParse(values['mrp']!) ?? double.nan,
      saleRate: double.tryParse(values['sale']!) ?? double.nan,
      purchaseRate: double.tryParse(values['purchase']!) ?? double.nan,
    );
    final accepted = await _edit(
      'New stock item',
      (update) => [
        _field(values, 'name', 'Tally stock item name'),
        _field(values, 'group', 'Stock group (blank = Primary)'),
        Text('Base unit: ${d.unit} (as used in the bill)'),
        _field(values, 'alternate', 'Alternate unit (optional, e.g. Case)'),
        _field(
          values,
          'conversion',
          'Base units per 1 alternate unit',
          number: true,
        ),
        _field(values, 'hsn', 'HSN code'),
        DropdownButtonFormField<String>(
          initialValue: {'Taxable', 'Exempt', 'Nil Rated'}.contains(taxability)
              ? taxability
              : null,
          decoration: const InputDecoration(labelText: 'GST taxability'),
          items: [
            for (final v in ['Taxable', 'Exempt', 'Nil Rated'])
              DropdownMenuItem(value: v, child: Text(v)),
          ],
          onChanged: (v) => update(() => taxability = v!),
        ),
        _field(values, 'gst', 'GST %', number: true),
        _field(values, 'mrp', 'MRP per base unit', number: true),
        _field(
          values,
          'sale',
          'Standard selling rate per base unit',
          number: true,
        ),
        _field(values, 'purchase', 'Standard cost per base unit', number: true),
        const Text(
          'No opening stock or opening balance is added. Quantities are posted only through bills.',
        ),
      ],
      () => draft().errors,
    );
    if (!accepted || !mounted) return;
    final edited = draft();
    setState(() {
      d.name = edited.name.trim();
      d.group = edited.group.trim();
      d.alternateUnit = edited.alternateUnit.trim();
      d.conversion = edited.conversion;
      d.hsn = edited.hsn.trim();
      d.taxability = edited.taxability;
      d.gst = edited.gst;
      d.mrp = edited.mrp;
      d.saleRate = edited.saleRate;
      d.purchaseRate = edited.purchaseRate;
      p.selected = null;
      p.reviewed = true;
    });
  }

  Widget _field(
    Map<String, String> values,
    String key,
    String label, {
    bool number = false,
  }) => TextFormField(
    initialValue: values[key],
    decoration: InputDecoration(labelText: label),
    keyboardType: number
        ? const TextInputType.numberWithOptions(decimal: true)
        : TextInputType.text,
    onChanged: (value) => values[key] = value,
  );

  Future<bool> _edit(
    String title,
    List<Widget> Function(StateSetter) fields,
    List<String> Function() errors,
  ) async {
    String? error;
    return await showDialog<bool>(
          context: context,
          barrierDismissible: false,
          builder: (context) => StatefulBuilder(
            builder: (context, update) => AlertDialog(
              title: Text(title),
              content: SizedBox(
                width: 560,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final field in fields(update))
                        Padding(
                          padding: const EdgeInsets.only(bottom: 14),
                          child: field,
                        ),
                      if (error != null)
                        Text(error!, style: const TextStyle(color: Colors.red)),
                    ],
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context, false),
                  child: const Text('Cancel'),
                ),
                FilledButton(
                  onPressed: () {
                    final issues = errors();
                    if (issues.isNotEmpty) {
                      update(() => error = issues.join('\n'));
                      return;
                    }
                    Navigator.pop(context, true);
                  },
                  child: const Text('Use these details'),
                ),
              ],
            ),
          ),
        ) ??
        false;
  }

  Future<void> _apply() async {
    if (plan.errors.isNotEmpty) {
      setState(() => _error = plan.errors.join('\n'));
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (widget.live) {
        await widget.service.createAndVerify(
          plan,
          onProgress: (text) {
            if (mounted) setState(() => _progress = text);
          },
        );
      } else {
        final masters = TallyMasterSyncService.missingMasters(
          plan,
          plan.snapshot,
        );
        if (masters.isNotEmpty) {
          await downloadFile(
            bytes: utf8.encode(
              TallyMasterSyncService.envelope(
                plan.company,
                masters.map((m) => m.xml).toList(),
              ),
            ),
            fileName:
                'Tally_Missing_Masters_${DateTime.now().millisecondsSinceEpoch}.xml',
            mimeType: 'application/xml',
          );
        }
        await widget.service.saveItemMappings(plan);
      }
      if (mounted) Navigator.pop(context, plan);
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _card({
    required String title,
    required String subtitle,
    required String? selected,
    required bool reviewed,
    required VoidCallback edit,
    required VoidCallback pick,
  }) => Card(
    margin: const EdgeInsets.only(bottom: 10),
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title, style: const TextStyle(fontWeight: FontWeight.bold)),
          Text(subtitle, style: const TextStyle(color: Color(0xFF52627A))),
          const SizedBox(height: 6),
          Text(
            selected != null
                ? 'Matched: $selected'
                : reviewed
                ? 'New master details reviewed'
                : 'Missing — select an existing master or review new details',
            style: TextStyle(
              color: selected != null || reviewed
                  ? Colors.teal.shade800
                  : Colors.deepOrange.shade800,
            ),
          ),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              TextButton.icon(
                onPressed: _busy ? null : pick,
                icon: const Icon(Icons.search),
                label: const Text('Select existing'),
              ),
              TextButton.icon(
                onPressed: _busy ? null : edit,
                icon: const Icon(Icons.add),
                label: const Text('Review new master'),
              ),
            ],
          ),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_busy,
    child: Dialog(
      insetPadding: const EdgeInsets.all(12),
      child: SizedBox(
        width: 900,
        height: MediaQuery.sizeOf(context).height * .9,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                'Items & customer ledgers • ${plan.company}',
                style: Theme.of(context).textTheme.titleLarge,
              ),
            ),
            if (_busy) const LinearProgressIndicator(),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                children: [
                  Text(
                    '${plan.parties.length} customer ledgers • ${plan.items.length} items • ${plan.missingCount} to create',
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    widget.live
                        ? 'Review new masters, or select matching names already in this Tally company. Only missing masters will be created.'
                        : 'XML mode: import the downloaded masters file into this exact Tally company first, then import the matched sales XML. Exporting is not confirmation of creation.',
                  ),
                  for (final entry in plan.accountingLedgers.entries)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Text(
                        '${entry.key} • ${entry.value} — used for the additional purchase discount; created only if missing.',
                      ),
                    ),
                  if (_error != null)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: SelectableText(
                        _error!,
                        style: const TextStyle(color: Colors.red),
                      ),
                    ),
                  if (_progress != null)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Text(_progress!),
                    ),
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 12),
                    child: Text(
                      'Party ledgers',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 17,
                      ),
                    ),
                  ),
                  for (final p in plan.parties)
                    _card(
                      title: p.displayTitle,
                      subtitle: p.displaySubtitle,
                      selected: p.selected,
                      reviewed: p.reviewed,
                      edit: () => _ledger(p),
                      pick: () async {
                        final name = await _pick(
                          p.draft.isCreditor
                              ? 'Select supplier ledger'
                              : 'Select customer ledger',
                          plan.snapshot.ledgers.map((l) => l.name).toList(),
                        );
                        if (name != null && mounted) {
                          setState(() => p.selected = name);
                        }
                      },
                    ),
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 12),
                    child: Text(
                      'Stock items',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 17,
                      ),
                    ),
                  ),
                  for (final p in plan.items)
                    _card(
                      title: p.key,
                      subtitle:
                          'Bill units: ${p.billUnits.join(', ')} • HSN ${p.draft.hsn} • GST ${p.draft.gst}%',
                      selected: p.selected,
                      reviewed: p.reviewed,
                      edit: () => _item(p),
                      pick: () async {
                        final name = await _pick(
                          'Select item with compatible units',
                          plan.snapshot.items
                              .where((i) => p.billUnits.every(i.acceptsUnit))
                              .map((i) => i.name)
                              .toList(),
                        );
                        if (name != null && mounted) {
                          setState(() => p.selected = name);
                        }
                      },
                    ),
                ],
              ),
            ),
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.all(12),
              child: Wrap(
                alignment: WrapAlignment.end,
                spacing: 8,
                runSpacing: 8,
                children: [
                  TextButton(
                    onPressed: _busy ? null : () => Navigator.pop(context),
                    child: const Text('Cancel'),
                  ),
                  FilledButton.icon(
                    onPressed: _busy ? null : _apply,
                    icon: Icon(
                      widget.live ? Icons.cloud_upload : Icons.download,
                    ),
                    label: Text(
                      _busy
                          ? 'Checking Tally…'
                          : widget.live
                          ? (plan.missingCount > 0
                                ? 'Create missing masters & continue'
                                : 'Use matches & continue')
                          : (plan.missingCount > 0
                                ? 'Export missing masters XML'
                                : 'Use matches'),
                    ),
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
