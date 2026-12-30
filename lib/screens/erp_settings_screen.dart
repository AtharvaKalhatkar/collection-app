import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../models/erp_settings_model.dart';
import '../providers/collection_provider.dart';
import '../utils/firm_details.dart';
import '../widgets/tally_creation_chrome.dart';

/// ERP > Settings (Tally's F12 Configure): the letterhead every bill prints,
/// the invoice numbering series, and the wording blocks on the bill.
class ErpSettingsScreen extends StatefulWidget {
  const ErpSettingsScreen({super.key});

  static Future<void> open(BuildContext context) => Navigator.of(
    context,
  ).push(MaterialPageRoute(builder: (_) => const ErpSettingsScreen()));

  @override
  State<ErpSettingsScreen> createState() => _ErpSettingsScreenState();
}

class _ErpSettingsScreenState extends State<ErpSettingsScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs;
  late ErpSettings _draft;
  late String _firmId;
  bool _dirty = false;
  bool _saving = false;
  int _epoch = 0;
  final _formKey = GlobalKey<FormState>();

  static final _dateFmt = DateFormat('dd-MM-yyyy');

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: 4, vsync: this);
    _tabs.addListener(() => setState(() {}));
    _draft = context.read<CollectionProvider>().erpSettings;
    _firmId = FirmDetailsHelper.profileIds.first;
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  void _update(ErpSettings next) {
    setState(() {
      _draft = next;
      _dirty = true;
    });
  }

  void _updateProfile(String id, FirmBillProfile profile) {
    _update(
      _draft.copyWith(firmProfiles: {..._draft.firmProfiles, id: profile}),
    );
  }

  void _updateSeries(String key, InvoiceSeriesConfig series) {
    _update(_draft.copyWith(salesSeries: {..._draft.salesSeries, key: series}));
  }

  Future<void> _continueSeries(String key, String firm) async {
    final series = await showDialog<InvoiceSeriesConfig>(
      context: context,
      builder: (_) => _ContinueInvoiceSeriesDialog(firm: firm),
    );
    if (!mounted || series == null) return;
    _updateSeries(key, series);
    setState(() => _epoch++);
  }

  Future<void> _save() async {
    if (_saving) return;
    if (!(_formKey.currentState?.validate() ?? true)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Check the red fields, then save again.'),
          backgroundColor: Color(0xFFB3261E),
        ),
      );
      return;
    }
    setState(() => _saving = true);
    try {
      await context.read<CollectionProvider>().updateErpSettings(_draft);
    } catch (error) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Could not save settings. Please retry. $error'),
          backgroundColor: const Color(0xFFB3261E),
        ),
      );
      return;
    }
    if (!mounted) return;
    setState(() {
      _saving = false;
      _dirty = false;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Saved. The next bill prints with these settings.'),
        backgroundColor: Color(0xFF2E7D32),
      ),
    );
  }

  Future<void> _close() async {
    if (!_dirty) {
      Navigator.of(context).pop();
      return;
    }
    final leave = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Discard changes?'),
        content: const Text('The settings you edited have not been saved.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Keep editing'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFFB3261E),
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Discard'),
          ),
        ],
      ),
    );
    if (leave == true && mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final profile = _draft.profileFor(_firmId);
    final series = _draft.seriesFor(_firmId);
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyS, control: true): _save,
        const SingleActivator(LogicalKeyboardKey.keyS, meta: true): _save,
        const SingleActivator(LogicalKeyboardKey.escape): _close,
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          backgroundColor: TallyPalette.paperBg,
          appBar: AppBar(
            backgroundColor: TallyPalette.navyHeader,
            foregroundColor: Colors.white,
            leading: IconButton(
              tooltip: 'Back (Esc)',
              icon: const Icon(Icons.arrow_back),
              onPressed: _close,
            ),
            title: const Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'COMPANY CONFIGURATION',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.6,
                  ),
                ),
                Text(
                  'Letterhead · Invoice series · Print wording',
                  style: TextStyle(fontSize: 11, color: Color(0xFFBBD7F0)),
                ),
              ],
            ),
            actions: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: TextButton.icon(
                  key: const ValueKey('erp_settings_save_btn'),
                  onPressed: _saving ? null : _save,
                  style: TextButton.styleFrom(
                    backgroundColor: TallyPalette.focusGold,
                    foregroundColor: TallyPalette.textDark,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 18,
                      vertical: 10,
                    ),
                  ),
                  icon: _saving
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.save_outlined, size: 17),
                  label: const Text(
                    'SAVE  Ctrl+S',
                    style: TextStyle(
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.4,
                    ),
                  ),
                ),
              ),
            ],
            bottom: TabBar(
              controller: _tabs,
              indicatorColor: TallyPalette.focusGold,
              indicatorWeight: 3,
              labelColor: Colors.white,
              unselectedLabelColor: const Color(0xFFC7DCF2),
              labelStyle: const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.6,
              ),
              tabs: const [
                Tab(text: 'LETTERHEAD'),
                Tab(text: 'INVOICE SERIES'),
                Tab(text: 'PRINT'),
                Tab(text: 'LOAD SHEET'),
              ],
            ),
          ),
          body: Form(
            key: _formKey,
            child: IndexedStack(
              index: _tabs.index,
              children: [
                _letterheadTab(profile, series),
                _seriesTab(),
                _printTab(),
                _loadSheetTab(),
              ],
            ),
          ),
          bottomNavigationBar: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            decoration: const BoxDecoration(
              color: TallyPalette.fKeyPanelBg,
              border: Border(top: BorderSide(color: TallyPalette.borderSlate)),
            ),
            child: Row(
              children: [
                const Icon(
                  Icons.keyboard_outlined,
                  size: 15,
                  color: TallyPalette.textMuted,
                ),
                const SizedBox(width: 6),
                const Expanded(
                  child: Text(
                    'Ctrl+S save · Esc close · changes print on the next bill',
                    style: TextStyle(
                      fontSize: 11.5,
                      color: TallyPalette.textMuted,
                    ),
                  ),
                ),
                if (_dirty)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: TallyPalette.focusGoldSoft,
                      border: Border.all(color: TallyPalette.focusGold),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: const Text(
                      'UNSAVED CHANGES',
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.6,
                        color: TallyPalette.textDark,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // ── Letterhead ──────────────────────────────────────────────────────────

  Widget _letterheadTab(FirmBillProfile profile, InvoiceSeriesConfig series) {
    return _ResponsiveColumns(
      formChildren: [
        _ConfigCard(
          title: 'WHICH FIRM',
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final id in FirmDetailsHelper.profileIds)
                _FirmChip(
                  label: FirmDetailsHelper.baseFor(id)?.firmName ?? id,
                  selected: id == _firmId,
                  onTap: () => setState(() => _firmId = id),
                ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        KeyedSubtree(
          key: ValueKey('letterhead-$_firmId-$_epoch'),
          child: _ConfigCard(
            title: 'FIRM NAME ON THE BILL',
            trailing: TextButton(
              onPressed: () {
                final base = FirmDetailsHelper.baseFor(_firmId);
                if (base == null) return;
                _updateProfile(
                  _firmId,
                  FirmBillProfile.fromBase(_firmId, base),
                );
                setState(() => _epoch++);
              },
              child: const Text(
                'Reset to built-in',
                style: TextStyle(fontSize: 11.5),
              ),
            ),
            child: Column(
              children: [
                _TallyTextField(
                  label: 'Printed firm name / title',
                  initialValue: profile.invoiceTitle,
                  onChanged: (v) => _updateProfile(
                    _firmId,
                    profile.copyWith(invoiceTitle: v),
                  ),
                  validator: _required('Firm name'),
                ),
                _TallyTextField(
                  label: 'Address',
                  initialValue: profile.address,
                  maxLines: 2,
                  onChanged: (v) =>
                      _updateProfile(_firmId, profile.copyWith(address: v)),
                  validator: _required('Address'),
                ),
                _Row2(
                  left: _TallyTextField(
                    label: 'GSTIN',
                    initialValue: profile.gstin,
                    textCapitalization: TextCapitalization.characters,
                    validator: (v) {
                      final t = (v ?? '').trim();
                      if (t.isEmpty || t.length == 15) return null;
                      return 'GSTIN is 15 characters';
                    },
                    onChanged: (v) =>
                        _updateProfile(_firmId, profile.copyWith(gstin: v)),
                  ),
                  right: _TallyTextField(
                    label: 'State (name)',
                    initialValue: profile.stateName,
                    onChanged: (v) =>
                        _updateProfile(_firmId, profile.copyWith(stateName: v)),
                  ),
                ),
                _Row2(
                  left: _TallyTextField(
                    label: 'State code',
                    initialValue: profile.stateCode,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    validator: (v) {
                      final t = (v ?? '').trim();
                      if (t.isEmpty || t.length <= 2) return null;
                      return 'Use 27-style code';
                    },
                    onChanged: (v) =>
                        _updateProfile(_firmId, profile.copyWith(stateCode: v)),
                  ),
                  right: _TallyTextField(
                    label: 'FSSAI numbers (comma separated)',
                    initialValue: profile.fssaiNumbers.join(', '),
                    maxLines: 2,
                    onChanged: (v) => _updateProfile(
                      _firmId,
                      profile.copyWith(fssaiNumbers: _splitList(v)),
                    ),
                  ),
                ),
                _Row2(
                  left: _TallyTextField(
                    label: 'Email',
                    initialValue: profile.email,
                    keyboardType: TextInputType.emailAddress,
                    onChanged: (v) =>
                        _updateProfile(_firmId, profile.copyWith(email: v)),
                  ),
                  right: _TallyTextField(
                    label: 'Mobile',
                    initialValue: profile.mobile,
                    keyboardType: TextInputType.phone,
                    onChanged: (v) =>
                        _updateProfile(_firmId, profile.copyWith(mobile: v)),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        _ConfigCard(
          title: 'BANK DETAILS PRINTED ON THE BILL',
          child: Column(
            children: [
              _Row2(
                left: _TallyTextField(
                  label: 'Bank name',
                  initialValue: profile.bankName,
                  onChanged: (v) =>
                      _updateProfile(_firmId, profile.copyWith(bankName: v)),
                ),
                right: _TallyTextField(
                  label: 'Branch',
                  initialValue: profile.branch,
                  onChanged: (v) =>
                      _updateProfile(_firmId, profile.copyWith(branch: v)),
                ),
              ),
              _Row2(
                left: _TallyTextField(
                  label: 'A/c number',
                  initialValue: profile.accountNumber,
                  keyboardType: TextInputType.number,
                  onChanged: (v) => _updateProfile(
                    _firmId,
                    profile.copyWith(accountNumber: v),
                  ),
                ),
                right: _TallyTextField(
                  label: 'A/c type',
                  initialValue: profile.accountType,
                  onChanged: (v) =>
                      _updateProfile(_firmId, profile.copyWith(accountType: v)),
                ),
              ),
              _Row2(
                left: _TallyTextField(
                  label: 'IFSC',
                  initialValue: profile.ifscCode,
                  textCapitalization: TextCapitalization.characters,
                  onChanged: (v) =>
                      _updateProfile(_firmId, profile.copyWith(ifscCode: v)),
                ),
                right: _TallyTextField(
                  label: 'UPI ID',
                  initialValue: profile.upiId,
                  onChanged: (v) =>
                      _updateProfile(_firmId, profile.copyWith(upiId: v)),
                ),
              ),
            ],
          ),
        ),
      ],
      preview: _BillPreviewCard(
        profile: profile,
        series: series,
        heading: _draft.print.invoiceHeading,
        today: _dateFmt.format(DateTime.now()),
      ),
    );
  }

  // ── Invoice series ──────────────────────────────────────────────────────

  Widget _seriesTab() {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text(
          'Each firm numbers its own bills. The next saved bill takes the number '
          'shown in the preview, then the counter moves ahead by one.',
          style: TextStyle(fontSize: 12.5, color: TallyPalette.textMuted),
        ),
        const SizedBox(height: 12),
        for (final entry in const [
          ('purva', 'PURVA ENTERPRISES'),
          ('manas', 'MANAS SALES'),
        ])
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: _ConfigCard(
              title: entry.$2,
              child: _SeriesEditor(
                key: ValueKey('series-${entry.$1}-$_epoch'),
                series:
                    _draft.salesSeries[entry.$1] ??
                    InvoiceSeriesConfig.defaultsFor(entry.$1),
                dateFmt: _dateFmt,
                nextInvoice: context
                    .read<CollectionProvider>()
                    .generateNextSalesInvoiceNumber(
                      entry.$2,
                      seriesOverride: _draft.salesSeries[entry.$1],
                    ),
                onContinue: () => _continueSeries(entry.$1, entry.$2),
                onChanged: (s) => _updateSeries(entry.$1, s),
              ),
            ),
          ),
      ],
    );
  }

  // ── Print ───────────────────────────────────────────────────────────────

  Widget _printTab() {
    final print = _draft.print;
    void updatePrint(ErpPrintSettings next) =>
        _update(_draft.copyWith(print: next));
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        _ConfigCard(
          title: 'BILL HEADING',
          child: _TallyTextField(
            label:
                'Heading printed above the bill (TAX INVOICE / BILL OF SUPPLY)',
            initialValue: print.invoiceHeading,
            textCapitalization: TextCapitalization.characters,
            onChanged: (v) => updatePrint(print.copyWith(invoiceHeading: v)),
          ),
        ),
        const SizedBox(height: 12),
        _ConfigCard(
          title: 'BLOCKS ON THE BILL',
          child: Column(
            children: [
              _TallySwitchRow(
                label: 'Terms & conditions',
                value: print.showTerms,
                onChanged: (v) => updatePrint(print.copyWith(showTerms: v)),
              ),
              if (print.showTerms)
                _TallyTextField(
                  label: 'Terms text (one line per condition)',
                  initialValue: print.defaultTerms,
                  maxLines: 4,
                  onChanged: (v) =>
                      updatePrint(print.copyWith(defaultTerms: v)),
                ),
              _TallySwitchRow(
                label: 'Declaration',
                value: print.showDeclaration,
                onChanged: (v) =>
                    updatePrint(print.copyWith(showDeclaration: v)),
              ),
              if (print.showDeclaration)
                _TallyTextField(
                  label: 'Declaration text',
                  initialValue: print.declarationText,
                  maxLines: 3,
                  onChanged: (v) =>
                      updatePrint(print.copyWith(declarationText: v)),
                ),
              _TallySwitchRow(
                label: 'Signature block',
                value: print.showSignature,
                onChanged: (v) => updatePrint(print.copyWith(showSignature: v)),
              ),
              if (print.showSignature)
                _TallyTextField(
                  label: 'Signature label',
                  initialValue: print.signatureLabel,
                  onChanged: (v) =>
                      updatePrint(print.copyWith(signatureLabel: v)),
                ),
              _TallySwitchRow(
                label: 'Footer line',
                value: print.showFooter,
                onChanged: (v) => updatePrint(print.copyWith(showFooter: v)),
              ),
              if (print.showFooter)
                _TallyTextField(
                  label: 'Footer text',
                  initialValue: print.footerText,
                  onChanged: (v) => updatePrint(print.copyWith(footerText: v)),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _loadSheetTab() {
    final ls = _draft.loadSheet;
    void updateLoadSheet(ErpLoadSheetSettings next) {
      setState(() {
        _draft = _draft.copyWith(loadSheet: next);
        _dirty = true;
      });
    }

    const fontSizes = [8.5, 9.5, 10.5, 11.5, 12.5];

    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        _ConfigCard(
          title: 'PAGE LAYOUT & COLUMNS',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'PAGE ORIENTATION',
                style: TextStyle(
                  fontSize: 9.5,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.5,
                  color: TallyPalette.textMuted,
                ),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  ChoiceChip(
                    key: const Key('load_sheet_orientation_landscape'),
                    label: const Text('Landscape (Wide)'),
                    selected: ls.landscape,
                    onSelected: (_) =>
                        updateLoadSheet(ls.copyWith(landscape: true)),
                  ),
                  ChoiceChip(
                    key: const Key('load_sheet_orientation_portrait'),
                    label: const Text('Portrait (Tall)'),
                    selected: !ls.landscape,
                    onSelected: (_) =>
                        updateLoadSheet(ls.copyWith(landscape: false)),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              const Text(
                'COLUMNS PER PAGE',
                style: TextStyle(
                  fontSize: 9.5,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.5,
                  color: TallyPalette.textMuted,
                ),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  ChoiceChip(
                    key: const Key('load_sheet_cols_2'),
                    label: const Text('2 Columns Side-by-Side'),
                    selected: ls.columnsPerPage == 2,
                    onSelected: (_) =>
                        updateLoadSheet(ls.copyWith(columnsPerPage: 2)),
                  ),
                  ChoiceChip(
                    key: const Key('load_sheet_cols_1'),
                    label: const Text('1 Column Full Width'),
                    selected: ls.columnsPerPage == 1,
                    onSelected: (_) =>
                        updateLoadSheet(ls.copyWith(columnsPerPage: 1)),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Material(
                type: MaterialType.transparency,
                child: SwitchListTile.adaptive(
                  key: const Key('load_sheet_combine_outlets_switch'),
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: const Text(
                    'Put Outlets / Billing sheet in empty 2nd column',
                    style: TextStyle(
                      fontSize: 13,
                      color: TallyPalette.textDark,
                    ),
                  ),
                  subtitle: const Text(
                    'When Items fit in Column 1 on the last page, print the outlet billing table right next to it instead of wasting page 2.',
                    style: TextStyle(
                      fontSize: 11,
                      color: TallyPalette.textMuted,
                    ),
                  ),
                  value: ls.combineOutletsInSecondColumn,
                  onChanged: ls.columnsPerPage == 2
                      ? (v) => updateLoadSheet(
                          ls.copyWith(combineOutletsInSecondColumn: v),
                        )
                      : null,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        _ConfigCard(
          title: 'READABILITY & ROW DENSITY',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'TEXT SIZE (PT)',
                style: TextStyle(
                  fontSize: 9.5,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.5,
                  color: TallyPalette.textMuted,
                ),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  for (final sz in fontSizes)
                    ChoiceChip(
                      key: Key('load_sheet_font_${sz.toStringAsFixed(1)}'),
                      label: Text('${sz.toStringAsFixed(1)} pt'),
                      selected: (ls.fontSize - sz).abs() < 0.05,
                      onSelected: (_) =>
                          updateLoadSheet(ls.copyWith(fontSize: sz)),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'ROWS PER COLUMN',
                          style: TextStyle(
                            fontSize: 9.5,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 0.5,
                            color: TallyPalette.textMuted,
                          ),
                        ),
                        SizedBox(height: 2),
                        Text(
                          'Lower if large font wraps long product names across pages',
                          style: TextStyle(
                            fontSize: 11,
                            color: TallyPalette.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    key: const Key('load_sheet_rows_dec'),
                    onPressed: ls.rowsPerColumn > 10
                        ? () => updateLoadSheet(
                            ls.copyWith(rowsPerColumn: ls.rowsPerColumn - 1),
                          )
                        : null,
                    icon: const Icon(Icons.remove_circle_outline),
                  ),
                  Container(
                    key: const Key('load_sheet_rows_value'),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      border: Border.all(color: TallyPalette.borderSlate),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Text(
                      '${ls.rowsPerColumn}',
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                        color: TallyPalette.textDark,
                      ),
                    ),
                  ),
                  IconButton(
                    key: const Key('load_sheet_rows_inc'),
                    onPressed: ls.rowsPerColumn < 48
                        ? () => updateLoadSheet(
                            ls.copyWith(rowsPerColumn: ls.rowsPerColumn + 1),
                          )
                        : null,
                    icon: const Icon(Icons.add_circle_outline),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        _ConfigCard(
          title: 'DEFAULT SHEET SECTIONS',
          child: Column(
            children: [
              _TallySwitchRow(
                label: 'Include Loading Item Sheet by default',
                value: ls.includeItemSheetByDefault,
                onChanged: (v) =>
                    updateLoadSheet(ls.copyWith(includeItemSheetByDefault: v)),
              ),
              _TallySwitchRow(
                label: 'Include Loading Billing (Outlet) Sheet by default',
                value: ls.includeBillingSheetByDefault,
                onChanged: (v) => updateLoadSheet(
                  ls.copyWith(includeBillingSheetByDefault: v),
                ),
              ),
              _TallySwitchRow(
                label: 'Show (1 cartoon=X) pack conversion under items',
                value: ls.showCartoonFormula,
                onChanged: (v) =>
                    updateLoadSheet(ls.copyWith(showCartoonFormula: v)),
              ),
            ],
          ),
        ),
      ],
    );
  }

  static List<String> _splitList(String raw) => raw
      .split(RegExp(r'[,\n]'))
      .map((e) => e.trim())
      .where((e) => e.isNotEmpty)
      .toList();

  static FormFieldValidator<String>? _required(String name) => (v) {
    if ((v ?? '').trim().isEmpty) return '$name is required';
    return null;
  };
}

// ── Series editor ─────────────────────────────────────────────────────────

class _SeriesEditor extends StatelessWidget {
  final InvoiceSeriesConfig series;
  final DateFormat dateFmt;
  final ValueChanged<InvoiceSeriesConfig> onChanged;
  final VoidCallback onContinue;
  final String nextInvoice;

  const _SeriesEditor({
    super.key,
    required this.series,
    required this.dateFmt,
    required this.onChanged,
    required this.onContinue,
    required this.nextInvoice,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton.icon(
            onPressed: onContinue,
            icon: const Icon(Icons.play_arrow),
            label: const Text('Continue from last invoice'),
          ),
        ),
        const Padding(
          padding: EdgeInsets.only(bottom: 12),
          child: Text(
            'Switching from Tally? Enter the last invoice already issued. '
            'The next bill continues from the following number. Save settings to apply.',
          ),
        ),
        _Row2(
          left: _TallyTextField(
            label: 'Prefix',
            initialValue: series.prefix,
            textCapitalization: TextCapitalization.characters,
            validator: (v) =>
                (v ?? '').trim().isEmpty ? 'Prefix is required' : null,
            onChanged: (v) => onChanged(series.copyWith(prefix: v)),
          ),
          right: _TallyTextField(
            label: 'Separator',
            initialValue: series.separator,
            onChanged: (v) => onChanged(series.copyWith(separator: v)),
          ),
        ),
        _Row2(
          left: _TallyTextField(
            label: 'Next number',
            initialValue: '${series.nextNumber}',
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            validator: (v) {
              final n = int.tryParse((v ?? '').trim());
              if (n == null || n < 1) return 'At least 1';
              return null;
            },
            onChanged: (v) {
              final n = int.tryParse(v.trim());
              if (n != null && n > 0) {
                onChanged(series.copyWith(nextNumber: n));
              }
            },
          ),
          right: _TallyTextField(
            label: 'Digits (padding)',
            initialValue: '${series.numberPadding}',
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            validator: (v) {
              final n = int.tryParse((v ?? '').trim());
              if (n == null || n < 1 || n > 12) return '1 to 12';
              return null;
            },
            onChanged: (v) {
              final n = int.tryParse(v.trim());
              if (n != null && n >= 1 && n <= 12) {
                onChanged(series.copyWith(numberPadding: n));
              }
            },
          ),
        ),
        _TallyDropdown<InvoicePeriodToken>(
          label: 'Date part in the number',
          value: series.periodToken,
          items: const {
            InvoicePeriodToken.yearMonth: 'YYMM  (2512)',
            InvoicePeriodToken.year: 'YY  (25)',
            InvoicePeriodToken.financialYear: 'Financial year  (25-26)',
            InvoicePeriodToken.none: 'None',
          },
          onChanged: (v) {
            if (v != null) onChanged(series.copyWith(periodToken: v));
          },
        ),
        _TallySwitchRow(
          label: 'Restart numbering each new period',
          value: series.restartEachPeriod,
          onChanged: (v) => onChanged(series.copyWith(restartEachPeriod: v)),
        ),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: TallyPalette.focusGoldSoft,
            border: Border.all(color: TallyPalette.focusGold),
            borderRadius: BorderRadius.circular(4),
          ),
          child: Row(
            children: [
              const Icon(
                Icons.confirmation_number_outlined,
                size: 16,
                color: TallyPalette.textDark,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Next bill:  $nextInvoice',
                      style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w800,
                        color: TallyPalette.textDark,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                    if (nextInvoice != series.preview())
                      Text(
                        'Skipped past existing higher invoice(s) in this format to avoid duplicates.',
                        style: const TextStyle(
                          fontSize: 11,
                          color: TallyPalette.textMuted,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _ContinueInvoiceSeriesDialog extends StatefulWidget {
  final String firm;
  const _ContinueInvoiceSeriesDialog({required this.firm});

  @override
  State<_ContinueInvoiceSeriesDialog> createState() =>
      _ContinueInvoiceSeriesDialogState();
}

class _ContinueInvoiceSeriesDialogState
    extends State<_ContinueInvoiceSeriesDialog> {
  final _controller = TextEditingController();
  InvoiceSeriesConfig? _series;
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _changed(String value) {
    setState(() {
      _series = null;
      _error = null;
      if (value.trim().isEmpty) return;
      try {
        _series = InvoiceSeriesConfig.continueAfter(value);
      } on FormatException catch (error) {
        _error = error.message;
      }
    });
  }

  void _accept() {
    if (_series != null) Navigator.of(context).pop(_series);
  }

  @override
  Widget build(BuildContext context) {
    final next = _series == null
        ? null
        : context.read<CollectionProvider>().generateNextSalesInvoiceNumber(
            widget.firm,
            seriesOverride: _series,
          );
    return AlertDialog(
      title: Text('Continue numbering · ${widget.firm}'),
      content: SizedBox(
        width: 440,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'Enter the last invoice you already issued, not the first '
              'number you want to use. Existing invoices stay unchanged.',
            ),
            const SizedBox(height: 16),
            TextField(
              key: const ValueKey('last_issued_invoice'),
              controller: _controller,
              autofocus: true,
              textCapitalization: TextCapitalization.characters,
              decoration: InputDecoration(
                labelText: 'Last invoice already issued',
                hintText: widget.firm.contains('MANAS')
                    ? 'M262707334'
                    : 'P262707334',
                errorText: _error,
              ),
              onChanged: _changed,
              onSubmitted: (_) => _accept(),
            ),
            if (next != null) ...[
              const SizedBox(height: 16),
              Text(
                'Next invoice: $next',
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              const Text(
                'Keeps this format and continues without an automatic reset. '
                'Numbers already used in this firm are skipped.',
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _series == null ? null : _accept,
          child: const Text('Use this series'),
        ),
      ],
    );
  }
}

// ── Live bill preview ─────────────────────────────────────────────────────

class _BillPreviewCard extends StatelessWidget {
  final FirmBillProfile profile;
  final InvoiceSeriesConfig series;
  final String heading;
  final String today;

  const _BillPreviewCard({
    required this.profile,
    required this.series,
    required this.heading,
    required this.today,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border.all(color: TallyPalette.borderSlate),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(
                  profile.invoiceTitle.isEmpty
                      ? 'Firm name'
                      : profile.invoiceTitle,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    color: TallyPalette.navyHeader,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                decoration: BoxDecoration(
                  color: TallyPalette.navyHeader,
                  borderRadius: BorderRadius.circular(3),
                ),
                child: Text(
                  heading.isEmpty ? 'TAX INVOICE' : heading,
                  style: const TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.8,
                    color: Colors.white,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          if (profile.address.trim().isNotEmpty)
            Text(
              profile.address,
              style: const TextStyle(
                fontSize: 11.5,
                height: 1.35,
                color: TallyPalette.textMuted,
              ),
            ),
          const SizedBox(height: 4),
          Wrap(
            spacing: 14,
            runSpacing: 2,
            children: [
              if (profile.gstin.trim().isNotEmpty)
                Text(
                  'GSTIN: ${profile.gstin.trim()}',
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: TallyPalette.textDark,
                  ),
                ),
              if (profile.stateName.trim().isNotEmpty)
                Text(
                  'State: ${profile.stateName.trim()}'
                  '${profile.stateCode.trim().isEmpty ? '' : ' (${profile.stateCode.trim()})'}',
                  style: const TextStyle(
                    fontSize: 11,
                    color: TallyPalette.textMuted,
                  ),
                ),
            ],
          ),
          if (profile.fssaiNumbers.isNotEmpty) ...[
            const SizedBox(height: 2),
            Text(
              'FSSAI: ${profile.fssaiNumbers.join(', ')}',
              style: const TextStyle(
                fontSize: 11,
                color: TallyPalette.textMuted,
              ),
            ),
          ],
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            decoration: BoxDecoration(
              color: TallyPalette.listPanelBg,
              borderRadius: BorderRadius.circular(4),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'INV NO  ${series.preview()}',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      color: TallyPalette.textDark,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
                Text(
                  today,
                  style: const TextStyle(
                    fontSize: 11.5,
                    color: TallyPalette.textMuted,
                  ),
                ),
              ],
            ),
          ),
          if (profile.bankName.trim().isNotEmpty ||
              profile.accountNumber.trim().isNotEmpty) ...[
            const SizedBox(height: 10),
            const Text(
              'BANK DETAILS',
              style: TextStyle(
                fontSize: 9.5,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.8,
                color: TallyPalette.textMuted,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              [
                if (profile.bankName.trim().isNotEmpty) profile.bankName.trim(),
                if (profile.branch.trim().isNotEmpty) profile.branch.trim(),
                if (profile.accountNumber.trim().isNotEmpty)
                  'A/c ${profile.accountNumber.trim()}',
                if (profile.accountType.trim().isNotEmpty)
                  profile.accountType.trim(),
                if (profile.ifscCode.trim().isNotEmpty)
                  'IFSC ${profile.ifscCode.trim()}',
                if (profile.upiId.trim().isNotEmpty)
                  'UPI ${profile.upiId.trim()}',
              ].join(' · '),
              style: const TextStyle(
                fontSize: 11,
                height: 1.35,
                color: TallyPalette.textMuted,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

// ── Small Tally-styled pieces ─────────────────────────────────────────────

class _ConfigCard extends StatelessWidget {
  final String title;
  final Widget child;
  final Widget? trailing;

  const _ConfigCard({required this.title, required this.child, this.trailing});

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border.all(color: TallyPalette.borderSlate),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
            decoration: const BoxDecoration(
              color: TallyPalette.listPanelBg,
              borderRadius: BorderRadius.vertical(top: Radius.circular(5)),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    title,
                    style: const TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.8,
                      color: TallyPalette.listPanelHeader,
                    ),
                  ),
                ),
                ?trailing,
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
            child: child,
          ),
        ],
      ),
    );
  }
}

class _FirmChip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _FirmChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(4),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: selected ? TallyPalette.navyHeader : Colors.white,
          border: Border.all(
            color: selected
                ? TallyPalette.navyHeader
                : TallyPalette.borderSlate,
          ),
          borderRadius: BorderRadius.circular(4),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            color: selected ? Colors.white : TallyPalette.textDark,
          ),
        ),
      ),
    );
  }
}

class _TallyTextField extends StatelessWidget {
  final String label;
  final String initialValue;
  final ValueChanged<String> onChanged;
  final FormFieldValidator<String>? validator;
  final int maxLines;
  final TextInputType? keyboardType;
  final List<TextInputFormatter>? inputFormatters;
  final TextCapitalization textCapitalization;

  const _TallyTextField({
    required this.label,
    required this.initialValue,
    required this.onChanged,
    this.validator,
    this.maxLines = 1,
    this.keyboardType,
    this.inputFormatters,
    this.textCapitalization = TextCapitalization.none,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label.toUpperCase(),
            style: const TextStyle(
              fontSize: 9.5,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.5,
              color: TallyPalette.textMuted,
            ),
          ),
          const SizedBox(height: 3),
          TextFormField(
            initialValue: initialValue,
            onChanged: onChanged,
            validator: validator,
            maxLines: maxLines,
            keyboardType: keyboardType,
            inputFormatters: inputFormatters,
            textCapitalization: textCapitalization,
            style: const TextStyle(fontSize: 13, color: TallyPalette.textDark),
            decoration: InputDecoration(
              isDense: true,
              filled: true,
              fillColor: Colors.white,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 9,
                vertical: 9,
              ),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(3),
                borderSide: const BorderSide(color: TallyPalette.borderSlate),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(3),
                borderSide: const BorderSide(color: TallyPalette.borderSlate),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(3),
                borderSide: const BorderSide(
                  color: TallyPalette.navyHeader,
                  width: 1.4,
                ),
              ),
              errorStyle: const TextStyle(fontSize: 10.5),
            ),
          ),
        ],
      ),
    );
  }
}

class _TallyDropdown<T> extends StatelessWidget {
  final String label;
  final T value;
  final Map<T, String> items;
  final ValueChanged<T?> onChanged;

  const _TallyDropdown({
    required this.label,
    required this.value,
    required this.items,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label.toUpperCase(),
            style: const TextStyle(
              fontSize: 9.5,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.5,
              color: TallyPalette.textMuted,
            ),
          ),
          const SizedBox(height: 3),
          DropdownButtonFormField<T>(
            initialValue: value,
            items: [
              for (final entry in items.entries)
                DropdownMenuItem(value: entry.key, child: Text(entry.value)),
            ],
            onChanged: onChanged,
            style: const TextStyle(fontSize: 13, color: TallyPalette.textDark),
            decoration: InputDecoration(
              isDense: true,
              filled: true,
              fillColor: Colors.white,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 9,
                vertical: 9,
              ),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(3),
                borderSide: const BorderSide(color: TallyPalette.borderSlate),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(3),
                borderSide: const BorderSide(color: TallyPalette.borderSlate),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _TallySwitchRow extends StatelessWidget {
  final String label;
  final bool value;
  final ValueChanged<bool> onChanged;

  const _TallySwitchRow({
    required this.label,
    required this.value,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: () => onChanged(!value),
      borderRadius: BorderRadius.circular(4),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(
          children: [
            Expanded(
              child: Text(
                label,
                style: const TextStyle(
                  fontSize: 12.5,
                  color: TallyPalette.textDark,
                ),
              ),
            ),
            Switch(
              value: value,
              onChanged: onChanged,
              activeThumbColor: Colors.white,
              activeTrackColor: TallyPalette.navyHeader,
            ),
          ],
        ),
      ),
    );
  }
}

class _Row2 extends StatelessWidget {
  final Widget left;
  final Widget right;

  const _Row2({required this.left, required this.right});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 460) {
          return Column(children: [left, right]);
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: left),
            const SizedBox(width: 10),
            Expanded(child: right),
          ],
        );
      },
    );
  }
}

class _ResponsiveColumns extends StatelessWidget {
  final List<Widget> formChildren;
  final Widget preview;

  const _ResponsiveColumns({required this.formChildren, required this.preview});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 900) {
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [preview, const SizedBox(height: 12), ...formChildren],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              flex: 3,
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: formChildren,
              ),
            ),
            const SizedBox(width: 4),
            Expanded(
              flex: 2,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(8, 16, 16, 16),
                children: [
                  const Text(
                    'HOW THE BILL HEAD LOOKS',
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.8,
                      color: TallyPalette.textMuted,
                    ),
                  ),
                  const SizedBox(height: 8),
                  preview,
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}
