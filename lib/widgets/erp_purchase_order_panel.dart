import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../models/order_model.dart';
import '../models/purchase_order_model.dart';
import '../providers/collection_provider.dart';
import '../services/order_catalog_service.dart';
import '../services/purchase_item_mapping_store.dart';
import '../services/purchase_order_pdf_service.dart';
import '../utils/marathi_search_helper.dart';
import '../utils/theme.dart';
import 'tally_creation_chrome.dart';
import 'tally_voucher_widgets.dart';

enum _PoMode { autoPo, register, minimums }

class _ShortageEntry {
  final String key;
  final String productId;
  final String? variantLabel;
  final String productName;
  final String company;
  final int unitsPerCase;
  final double liveStockUnits;
  final int minimumCases;
  final double rate;
  final double gstPercent;
  final int suggestedCases;
  final int openPoUnits;

  const _ShortageEntry({
    required this.key,
    required this.productId,
    this.variantLabel,
    required this.productName,
    required this.company,
    required this.unitsPerCase,
    required this.liveStockUnits,
    required this.minimumCases,
    required this.rate,
    required this.gstPercent,
    required this.suggestedCases,
    required this.openPoUnits,
  });

  int get safeUnitsPerCase => unitsPerCase > 0 ? unitsPerCase : 1;

  String get stockLabel {
    final total = liveStockUnits;
    final cases = total ~/ safeUnitsPerCase;
    final units = (total % safeUnitsPerCase).round();
    if (cases > 0 && units > 0) return '$cases CS + $units UT';
    if (cases > 0) return '$cases CS';
    return '$units UT';
  }
}

class ErpPurchaseOrderPanel extends StatefulWidget {
  final ValueNotifier<String>? firmNotifier;

  const ErpPurchaseOrderPanel({super.key, this.firmNotifier});

  @override
  State<ErpPurchaseOrderPanel> createState() => _ErpPurchaseOrderPanelState();
}

class _ErpPurchaseOrderPanelState extends State<ErpPurchaseOrderPanel>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  CollectionProvider get _provider => context.read<CollectionProvider>();

  _PoMode _mode = _PoMode.autoPo;
  String _firm = OrderCatalogService.purva;
  String _company = 'All Companies';
  DateTime _poDate = DateTime.now();
  bool _saving = false;

  final TextEditingController _dateCtrl = TextEditingController();
  final FocusNode _dateFocus = FocusNode();
  final FocusNode _firmFocus = FocusNode();
  final FocusNode _companyFocus = FocusNode();

  final TextEditingController _minSearchCtrl = TextEditingController();
  String _minSearch = '';

  final Map<String, TextEditingController> _orderQtyCtrs = {};
  final Map<String, FocusNode> _orderQtyFocus = {};
  final Map<String, TextEditingController> _minCtrs = {};
  final Map<String, FocusNode> _minFocus = {};

  @override
  void initState() {
    super.initState();
    final initialFirm = widget.firmNotifier?.value;
    if (initialFirm != null && initialFirm.isNotEmpty) {
      _firm = initialFirm;
    }
    _poDate = _provider.effectiveVoucherDateForFirm(_firm);
    _dateCtrl.text = TallyDateParser.formatDisplay(_poDate);
    widget.firmNotifier?.addListener(_onExternalFirmChanged);
    unawaited(PurchaseItemMappingStore.load());
  }

  @override
  void dispose() {
    widget.firmNotifier?.removeListener(_onExternalFirmChanged);
    _dateCtrl.dispose();
    _dateFocus.dispose();
    _firmFocus.dispose();
    _companyFocus.dispose();
    _minSearchCtrl.dispose();
    _clearEntryFields();
    super.dispose();
  }

  void _onExternalFirmChanged() {
    final next = widget.firmNotifier?.value;
    if (!mounted || next == null || next == _firm) return;
    setState(() {
      _firm = next;
      _company = 'All Companies';
      _poDate = _provider.effectiveVoucherDateForFirm(next);
      _dateCtrl.text = TallyDateParser.formatDisplay(_poDate);
      _clearEntryFields();
    });
  }

  void _clearEntryFields() {
    for (final c in _orderQtyCtrs.values) {
      c.dispose();
    }
    for (final f in _orderQtyFocus.values) {
      f.dispose();
    }
    for (final c in _minCtrs.values) {
      c.dispose();
    }
    for (final f in _minFocus.values) {
      f.dispose();
    }
    _orderQtyCtrs.clear();
    _orderQtyFocus.clear();
    _minCtrs.clear();
    _minFocus.clear();
  }

  void _changeMode(_PoMode mode) {
    setState(() => _mode = mode);
  }

  List<String> get _companyOptions {
    final names = <String>{
      for (final p in OrderCatalogService.getProducts(firm: _firm))
        if (p.company.trim().isNotEmpty) p.company.trim(),
    }.toList()..sort();
    return ['All Companies', ...names];
  }

  String _thresholdKey(String productId, String? variantLabel) =>
      _provider.poThresholdKey(_firm, productId, variantLabel);

  Map<String, int> _openPoUnitsByKey() {
    final map = <String, int>{};
    for (final po in _provider.purchaseOrders) {
      if (po.firm != _firm || po.isCancelled) continue;
      for (final it in po.items) {
        final key = _thresholdKey(it.productId, it.variantLabel);
        map[key] = (map[key] ?? 0) + it.totalUnits;
      }
    }
    return map;
  }

  List<_ShortageEntry> _buildShortageEntries() {
    final thresholds = _provider.poThresholds;
    final openPo = _openPoUnitsByKey();
    final entries = <_ShortageEntry>[];
    for (final p in OrderCatalogService.getProducts(firm: _firm)) {
      final variants = p.hasVariants
          ? p.variants
          : const <ProductPackVariant?>[null];
      for (final v in variants) {
        final key = _thresholdKey(p.id, v?.label);
        final minCases = thresholds[key] ?? 0;
        if (minCases <= 0) continue;
        if (_company != 'All Companies' &&
            p.company.trim().toLowerCase() != _company.toLowerCase()) {
          continue;
        }
        final upc = (v?.unitsPerCase ?? p.unitsPerCase) > 0
            ? (v?.unitsPerCase ?? p.unitsPerCase)
            : 1;
        final live = OrderCatalogService.getLiveStock(
          p.id,
          variantLabel: v?.label,
        );
        final pending = (openPo[key] ?? 0).toDouble();
        final thresholdUnits = (minCases * upc).toDouble();
        if (live + pending >= thresholdUnits) continue;
        final shortageUnits = thresholdUnits - live - pending;
        final suggested = (shortageUnits / upc).ceil();
        final rate = (() {
          final pr = v?.purchaseRate ?? p.purchaseRate;
          if (pr > 0) return pr;
          final sr = v?.rate ?? p.rate;
          return sr;
        })();
        entries.add(
          _ShortageEntry(
            key: key,
            productId: p.id,
            variantLabel: v?.label,
            productName: p.tallyDisplayName(v),
            company: p.company,
            unitsPerCase: upc,
            liveStockUnits: live,
            minimumCases: minCases,
            rate: rate,
            gstPercent: v?.gstPercent ?? p.gstPercent,
            suggestedCases: suggested,
            openPoUnits: pending.round(),
          ),
        );
      }
    }
    entries.sort((a, b) {
      final c = a.company.toLowerCase().compareTo(b.company.toLowerCase());
      if (c != 0) return c;
      return a.productName.toLowerCase().compareTo(b.productName.toLowerCase());
    });
    return entries;
  }

  TextEditingController _orderQtyController(_ShortageEntry entry) {
    final existing = _orderQtyCtrs[entry.key];
    if (existing != null) return existing;
    final ctrl = TextEditingController(text: '${entry.suggestedCases}');
    final focus = FocusNode();
    _orderQtyCtrs[entry.key] = ctrl;
    _orderQtyFocus[entry.key] = focus;
    return ctrl;
  }

  TextEditingController _minControllerFor(
    String key,
    int currentCases,
  ) {
    final existing = _minCtrs[key];
    if (existing != null) return existing;
    final ctrl = TextEditingController(text: '$currentCases');
    _minFocus[key] = FocusNode();
    _minCtrs[key] = ctrl;
    return ctrl;
  }

  int _orderCasesFor(_ShortageEntry entry) {
    final ctrl = _orderQtyCtrs[entry.key];
    if (ctrl == null) return entry.suggestedCases;
    return (int.tryParse(ctrl.text.trim()) ?? 0).clamp(0, 100000);
  }

  double _entryValue(_ShortageEntry entry) {
    final units = _orderCasesFor(entry) * entry.safeUnitsPerCase;
    final taxable = units * entry.rate;
    return taxable * (1.0 + entry.gstPercent.clamp(0.0, 40.0) / 100.0);
  }

  void _error(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), backgroundColor: AppTheme.error),
    );
  }

  void _showPrintDialog({
    required String title,
    required String message,
    required Future<void> Function() onPrint,
  }) {
    showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(2),
          side: const BorderSide(color: TallyPalette.navyHeader),
        ),
        child: SizedBox(
          width: 400,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                color: TallyPalette.navyHeader,
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                child: Text(
                  title,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w900,
                    color: TallyPalette.focusGold,
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(14),
                child: Text(
                  message,
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppTheme.textPrimary,
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TextButton(
                      onPressed: () => Navigator.of(ctx).pop(),
                      child: const Text('Close'),
                    ),
                    const SizedBox(width: 8),
                    ElevatedButton.icon(
                      onPressed: () {
                        Navigator.of(ctx).pop();
                        onPrint();
                      },
                      style: ElevatedButton.styleFrom(
                        backgroundColor: TallyPalette.navyHeader,
                        foregroundColor: Colors.white,
                        visualDensity: VisualDensity.compact,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                      icon: const Icon(Icons.print_outlined, size: 15),
                      label: const Text(
                        'Print PO',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w800,
                        ),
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

  Future<void> _acceptPo() async {
    if (_saving) return;
    final typedDate = TallyDateParser.parse(_dateCtrl.text.trim());
    if (typedDate == null) {
      _error('Enter a valid PO Date first.');
      _dateFocus.requestFocus();
      return;
    }
    _poDate = typedDate;
    final minAllowed = _provider.minWorkingDateForFirm(_firm);
    if (minAllowed != null &&
        DateTime(typedDate.year, typedDate.month, typedDate.day)
            .isBefore(minAllowed)) {
      _error(
        'Date cannot be earlier than ${TallyDateParser.formatDisplay(minAllowed)} for $_firm.',
      );
      _dateFocus.requestFocus();
      return;
    }
    final entries = _buildShortageEntries();
    final items = <PurchaseOrderItem>[];
    for (final e in entries) {
      final cases = _orderCasesFor(e);
      if (cases <= 0) continue;
      items.add(
        PurchaseOrderItem(
          productId: e.productId,
          variantLabel: e.variantLabel,
          productName: e.productName,
          company: e.company,
          unitsPerCase: e.safeUnitsPerCase,
          orderCases: cases,
          rate: e.rate,
          gstPercent: e.gstPercent,
          liveStockUnits: e.liveStockUnits,
          minimumCases: e.minimumCases,
        ),
      );
    }
    if (items.isEmpty) {
      _error(
        'No purchase quantities. Set Minimum (CS) in "Set Minimums" and keep Order Qty above zero.',
      );
      return;
    }
    setState(() => _saving = true);
    try {
      final order = await _provider.savePurchaseOrder(
        firm: _firm,
        poDate: _poDate,
        items: items,
      );
      await _provider.lockFirmForwardDateIfNeeded(_firm, order.poDate);
      if (!mounted) return;
      setState(() {
        _saving = false;
        _clearEntryFields();
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: const Color(0xFF15803D),
          content: Text(
            'Purchase Order ${order.poNumber} accepted • ${order.items.length} items • ₹${order.grandTotal.toStringAsFixed(2)}',
          ),
        ),
      );
      _showPrintDialog(
        title: 'PO ${order.poNumber} accepted',
        message:
            'Purchase Order saved. You can print it now or reprint it anytime from the PO Register.',
        onPrint: () => PurchaseOrderPdfService.printPurchaseOrder(context, order),
      );
    } catch (e) {
      setState(() => _saving = false);
      _error('Save failed: $e');
    }
  }

  Future<void> _cancelPo(PurchaseOrderModel order) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Cancel Purchase Order?'),
        content: Text(
          'Cancel ${order.poNumber}? It will stop counting against shortage suggestions. Stock is not affected by a PO.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('No'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFB91C1C),
            ),
            child: const Text('Cancel PO'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await _provider.cancelPurchaseOrder(order.id);
  }

  Future<void> _deletePo(PurchaseOrderModel order) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Purchase Order?'),
        content: Text('Permanently delete ${order.poNumber}?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('No'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFF991B1B),
            ),
            child: const Text('Delete PO'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await _provider.deletePurchaseOrder(order.id);
  }

  TextStyle get _ribbonText => const TextStyle(
        fontSize: 12.5,
        fontWeight: FontWeight.w800,
        color: Colors.white,
      );

  Widget _buildModeBar() {
    final openCount = _provider.purchaseOrders
        .where((o) => o.firm == _firm && !o.isCancelled)
        .length;
    return Container(
      decoration: BoxDecoration(
        color: TallyPalette.listPanelBg,
        border: Border.all(color: TallyPalette.navyHeader, width: 0.9),
        borderRadius: BorderRadius.circular(2),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
      child: Row(
        children: [
          SegmentedButton<_PoMode>(
            style: const ButtonStyle(
              visualDensity: VisualDensity.compact,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            segments: [
              const ButtonSegment(
                value: _PoMode.autoPo,
                icon: Icon(Icons.auto_awesome_rounded, size: 15),
                label: Text('Auto PO', style: TextStyle(fontSize: 11.5)),
              ),
              ButtonSegment(
                value: _PoMode.register,
                icon: const Icon(Icons.receipt_long_rounded, size: 15),
                label: Text(
                  'PO Register ($openCount)',
                  style: const TextStyle(fontSize: 11.5),
                ),
              ),
              const ButtonSegment(
                value: _PoMode.minimums,
                icon: Icon(Icons.tune_rounded, size: 15),
                label: Text('Set Minimums', style: TextStyle(fontSize: 11.5)),
              ),
            ],
            selected: {_mode},
            onSelectionChanged: (s) => _changeMode(s.first),
          ),
          const Spacer(),
          Text(
            'Auto PO raises itself when live stock falls below the minimum set in cases (CS)',
            style: TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w600,
              color: TallyPalette.navyHeader.withValues(alpha: 0.9),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRibbon(Map<String, int> openPoByKey) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: const BoxDecoration(
        color: Color(0xFF1D4B8F),
        borderRadius: BorderRadius.vertical(top: Radius.circular(2)),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
            decoration: BoxDecoration(
              color: const Color(0xFFFACC15),
              borderRadius: BorderRadius.circular(2),
            ),
            child: const Text(
              'Alt+F9 : PURCHASE ORDER',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w900,
                color: Color(0xFF0F172A),
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              _mode == _PoMode.minimums
                  ? 'Set minimum stock (CS) per item — Auto PO uses these limits'
                  : _mode == _PoMode.register
                  ? 'Saved Purchase Orders for $_firm'
                  : 'Auto Shortage Purchase Order — items below minimum stock',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: _ribbonText,
            ),
          ),
          const Tooltip(
            message:
                'Keyboard: Alt+F9=PO • F2=Date • Ctrl+A=Accept PO • Alt+1=Auto PO • Alt+2=Register • Alt+3=Set Minimums',
            child: Icon(
              Icons.keyboard_outlined,
              size: 16,
              color: Color(0xFFBAE6FD),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            TallyDateParser.formatDisplay(_poDate),
            style: const TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w700,
              color: Color(0xFFDBEAFE),
            ),
          ),
          if (_mode == _PoMode.autoPo && openPoByKey.isNotEmpty) ...[
            const SizedBox(width: 8),
            Text(
              '${openPoByKey.length} items on open PO',
              style: const TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w700,
                color: Color(0xFFDBEAFE),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildHeaderFields() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
      decoration: const BoxDecoration(
        color: Color(0xFFF1F5F9),
        border: Border(bottom: BorderSide(color: Color(0xFF94A3B8))),
      ),
      child: Wrap(
        spacing: 6,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          SizedBox(
            width: 165,
            child: TallyKeyboardDropdown<String>(
              fieldKey: ValueKey('po_firm_$_firm'),
              focusNode: _firmFocus,
              value: _firm,
              items: const ['Purva Enterprises', 'Manas Sales'],
              labelText: 'Billing Firm',
              itemLabel: (v) => v,
              compactAccountingStyle: true,
              onChanged: (v) {
                setState(() {
                  _firm = v;
                  _company = 'All Companies';
                  _poDate = _provider.effectiveVoucherDateForFirm(v);
                  _dateCtrl.text = TallyDateParser.formatDisplay(_poDate);
                  _clearEntryFields();
                });
                widget.firmNotifier?.value = v;
              },
              onAdvanceFocus: () => _dateFocus.requestFocus(),
            ),
          ),
          SizedBox(
            width: 136,
            child: TallyKeyboardDateField(
              fieldKey: const ValueKey('po_date_field'),
              controller: _dateCtrl,
              focusNode: _dateFocus,
              labelText: 'PO Date',
              hintText: 'DD-MM-YYYY',
              allowEmpty: false,
              sharpAccountingStyle: true,
              pickerInitialDate: _poDate,
              minDate: _provider.minWorkingDateForFirm(_firm),
              onDateChanged: (d) {
                if (d != null) setState(() => _poDate = d);
              },
              onDateCommitted: (d) =>
                  unawaited(_provider.lockFirmForwardDateIfNeeded(_firm, d)),
              onSubmittedFocus: () => _companyFocus.requestFocus(),
              onPreviousFocus: () => _firmFocus.requestFocus(),
            ),
          ),
          Container(
            width: 128,
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 9),
            decoration: BoxDecoration(
              color: Colors.white,
              border: Border.all(color: const Color(0xFFCBD5E1)),
              borderRadius: BorderRadius.circular(2),
            ),
            child: const Text(
              'PO No: Auto',
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w700,
                color: Color(0xFF64748B),
              ),
            ),
          ),
          SizedBox(
            width: 190,
            child: TallyKeyboardDropdown<String>(
              fieldKey: ValueKey('po_company_$_company'),
              focusNode: _companyFocus,
              value: _company,
              items: _companyOptions,
              labelText: 'Company',
              itemLabel: (v) => v,
              compactAccountingStyle: true,
              onChanged: (v) => setState(() => _company = v),
              onAdvanceFocus: () => _dateFocus.requestFocus(),
            ),
          ),
          if (_mode == _PoMode.minimums)
            SizedBox(
              width: 320,
              child: TextField(
                controller: _minSearchCtrl,
                style: const TextStyle(fontSize: 12),
                onChanged: (v) => setState(() => _minSearch = v),
                decoration: InputDecoration(
                  isDense: true,
                  hintText: 'Search item to set minimum (CS)…',
                  hintStyle: const TextStyle(fontSize: 11.5),
                  prefixIcon: const Icon(Icons.search_rounded, size: 16),
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 9,
                  ),
                  filled: true,
                  fillColor: Colors.white,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildAutoPo() {
    final entries = _buildShortageEntries();
    if (entries.isEmpty) {
      return Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.inventory_2_outlined,
                size: 34,
                color: Color(0xFF94A3B8),
              ),
              const SizedBox(height: 6),
              Text(
                'No shortage items for $_firm',
                style: const TextStyle(
                  fontWeight: FontWeight.w800,
                  fontSize: 13,
                  color: AppTheme.textPrimary,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                'Set minimum stock in "Set Minimums" mode. Items whose live stock falls below that minimum will appear here automatically.',
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 11.5,
                  color: AppTheme.textSecondary,
                ),
              ),
            ],
          ),
        ),
      );
    }

    double totalValue = 0;
    int totalCases = 0;
    for (final e in entries) {
      totalValue += _entryValue(e);
      totalCases += _orderCasesFor(e);
    }

    return Container(
      decoration: BoxDecoration(
        color: TallyPalette.paperBg,
        borderRadius: BorderRadius.circular(3),
        border: Border.all(color: const Color(0xFF94A3B8)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(8),
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: DataTable(
                  headingRowHeight: 32,
                  dataRowMinHeight: 42,
                  dataRowMaxHeight: 56,
                  columnSpacing: 10,
                  horizontalMargin: 8,
                  border: TableBorder.all(
                    color: const Color(0xFFCBD5E1),
                    width: 0.7,
                  ),
                  headingRowColor:
                      WidgetStateProperty.all(TallyPalette.listPanelBg),
                  columns: const [
                    DataColumn(label: Text('#', style: _headStyle)),
                    DataColumn(
                      label: Text(
                        'Name of Item / Particulars',
                        style: _headStyle,
                      ),
                    ),
                    DataColumn(
                      label: Text('Company', style: _headStyle),
                    ),
                    DataColumn(
                      label: Text('Live Stock', style: _headStyle),
                    ),
                    DataColumn(
                      label: Text('Min (CS)', style: _headStyle),
                    ),
                    DataColumn(
                      label: Text('On Open PO', style: _headStyle),
                    ),
                    DataColumn(
                      label: Text('Order Qty (CS)', style: _headStyle),
                    ),
                    DataColumn(label: Text('Rate ₹', style: _headStyle)),
                    DataColumn(label: Text('Amount ₹', style: _headStyle)),
                  ],
                  rows: List.generate(entries.length, (idx) {
                    final e = entries[idx];
                    final qtyCtrl = _orderQtyController(e);
                    final qtyFocus = _orderQtyFocus[e.key]!;
                    return DataRow(
                      cells: [
                        DataCell(
                          Text(
                            '${idx + 1}',
                            style: const TextStyle(fontSize: 11.5),
                          ),
                        ),
                        DataCell(
                          SizedBox(
                            width: 240,
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  e.productName,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w700,
                                    fontSize: 12,
                                  ),
                                ),
                                Text(
                                  '${e.safeUnitsPerCase}/CS • GST ${e.gstPercent % 1 == 0 ? e.gstPercent.toInt() : e.gstPercent.toStringAsFixed(1)}%',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 10,
                                    color: AppTheme.textSecondary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        DataCell(
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0xFFE0F2FE),
                              borderRadius: BorderRadius.circular(2),
                            ),
                            child: Text(
                              e.company,
                              style: const TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ),
                        DataCell(
                          Text(
                            e.stockLabel,
                            style: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFFB91C1C),
                            ),
                          ),
                        ),
                        DataCell(
                          Text(
                            '${e.minimumCases} CS',
                            style: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFF475569),
                            ),
                          ),
                        ),
                        DataCell(
                          Text(
                            e.openPoUnits > 0
                                ? '${e.openPoUnits ~/ e.safeUnitsPerCase} CS'
                                : '-',
                            style: const TextStyle(
                              fontSize: 11,
                              color: Color(0xFF64748B),
                            ),
                          ),
                        ),
                        DataCell(
                          TallyGridNumField(
                            controller: qtyCtrl,
                            focusNode: qtyFocus,
                            width: 72,
                            warnZero: true,
                            onChanged: () => setState(() {}),
                            onAdvance: () => _dateFocus.requestFocus(),
                            onPrevious: () => _dateFocus.requestFocus(),
                            onMoveDown: () =>
                                _dateFocus.requestFocus(),
                          ),
                        ),
                        DataCell(
                          Text(
                            e.rate.toStringAsFixed(2),
                            style: const TextStyle(fontSize: 11.5),
                          ),
                        ),
                        DataCell(
                          Text(
                            '₹${_entryValue(e).toStringAsFixed(2)}',
                            style: const TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                      ],
                    );
                  }),
                ),
              ),
            ),
          ),
          Container(
            decoration: const BoxDecoration(
              color: TallyPalette.focusGold,
              border: Border(top: BorderSide(color: Color(0xFFB45309))),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: Row(
              children: [
                _totalCell('Items', '${entries.length}'),
                const SizedBox(width: 18),
                _totalCell('Order Qty', '$totalCases CS'),
                const SizedBox(width: 18),
                _totalCell('PO Value', '₹${totalValue.toStringAsFixed(2)}'),
                const Spacer(),
                if (_saving)
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 14),
                    child: SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  )
                else
                  ElevatedButton(
                    onPressed: _acceptPo,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: TallyPalette.navyHeader,
                      foregroundColor: Colors.white,
                      visualDensity: VisualDensity.compact,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(2),
                      ),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 18,
                        vertical: 8,
                      ),
                    ),
                    child: const Text(
                      'Ctrl+A: Accept Purchase Order',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  static const TextStyle _headStyle = TextStyle(
    fontSize: 11,
    fontWeight: FontWeight.w800,
  );

  Widget _totalCell(String label, String value) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(
            fontSize: 9.5,
            fontWeight: FontWeight.w700,
            color: Color(0xFF7C2D12),
          ),
        ),
        Text(
          value,
          style: const TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w900,
            color: TallyPalette.textDark,
          ),
        ),
      ],
    );
  }

  Widget _buildMinimums() {
    final q = _minSearch.trim().toLowerCase();
    final thresholds = _provider.poThresholds;
    final rows = <_ShortageEntry>[];
    for (final p in OrderCatalogService.getProducts(firm: _firm)) {
      if (_company != 'All Companies' &&
          p.company.trim().toLowerCase() != _company.toLowerCase()) {
        continue;
      }
      final variants = p.hasVariants
          ? p.variants
          : const <ProductPackVariant?>[null];
      for (final v in variants) {
        final key = _thresholdKey(p.id, v?.label);
        final upc = (v?.unitsPerCase ?? p.unitsPerCase) > 0
            ? (v?.unitsPerCase ?? p.unitsPerCase)
            : 1;
        final live = OrderCatalogService.getLiveStock(
          p.id,
          variantLabel: v?.label,
        );
        final name = p.tallyDisplayName(v);
        if (q.isNotEmpty &&
            !name.toLowerCase().contains(q) &&
            !MarathiSearchHelper.matches(name, q)) {
          continue;
        }
        rows.add(
          _ShortageEntry(
            key: key,
            productId: p.id,
            variantLabel: v?.label,
            productName: name,
            company: p.company,
            unitsPerCase: upc,
            liveStockUnits: live,
            minimumCases: thresholds[key] ?? 0,
            rate: 0,
            gstPercent: 0,
            suggestedCases: 0,
            openPoUnits: 0,
          ),
        );
      }
    }
    rows.sort((a, b) {
      final c = a.company.toLowerCase().compareTo(b.company.toLowerCase());
      if (c != 0) return c;
      return a.productName.toLowerCase().compareTo(b.productName.toLowerCase());
    });
    final visible = rows.take(250).toList();

    return Container(
      decoration: BoxDecoration(
        color: TallyPalette.paperBg,
        borderRadius: BorderRadius.circular(3),
        border: Border.all(color: const Color(0xFF94A3B8)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            color: const Color(0xFFF8FAFC),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            child: Text(
              'Set how many cases (CS) must remain in stock. When live stock drops below this minimum, the item is added to Auto PO automatically. 0 = disabled. Showing ${visible.length} of ${rows.length} items.',
              style: const TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w600,
                color: Color(0xFF475569),
              ),
            ),
          ),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(8),
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: DataTable(
                  headingRowHeight: 32,
                  dataRowMinHeight: 34,
                  dataRowMaxHeight: 40,
                  columnSpacing: 10,
                  horizontalMargin: 8,
                  border: TableBorder.all(
                    color: const Color(0xFFCBD5E1),
                    width: 0.7,
                  ),
                  headingRowColor:
                      WidgetStateProperty.all(TallyPalette.listPanelBg),
                  columns: const [
                    DataColumn(label: Text('Name of Item', style: _headStyle)),
                    DataColumn(label: Text('Company', style: _headStyle)),
                    DataColumn(label: Text('Live Stock', style: _headStyle)),
                    DataColumn(label: Text('Minimum (CS)', style: _headStyle)),
                  ],
                  rows: List.generate(visible.length, (idx) {
                    final e = visible[idx];
                    final ctrl = _minControllerFor(e.key, e.minimumCases);
                    final focus = _minFocus[e.key]!;
                    return DataRow(
                      cells: [
                        DataCell(
                          SizedBox(
                            width: 320,
                            child: Text(
                              e.productName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ),
                        DataCell(
                          Text(
                            e.company,
                            style: const TextStyle(fontSize: 11),
                          ),
                        ),
                        DataCell(
                          Text(
                            e.stockLabel,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: e.minimumCases > 0 &&
                                      e.liveStockUnits <
                                          e.minimumCases * e.safeUnitsPerCase
                                  ? const Color(0xFFB91C1C)
                                  : const Color(0xFF475569),
                            ),
                          ),
                        ),
                        DataCell(
                          TallyGridNumField(
                            controller: ctrl,
                            focusNode: focus,
                            width: 80,
                            warnZero: false,
                            onChanged: () {
                              final value =
                                  int.tryParse(ctrl.text.trim()) ?? 0;
                              _provider.setPoThreshold(e.key, value);
                              setState(() {});
                            },
                          ),
                        ),
                      ],
                    );
                  }),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRegister() {
    final orders = _provider.purchaseOrders
        .where((o) => o.firm == _firm)
        .toList()
      ..sort((a, b) => b.poDate.compareTo(a.poDate));
    final active = orders.where((o) => !o.isCancelled).toList();
    final totalValue = active.fold<double>(0.0, (s, o) => s + o.grandTotal);

    return Container(
      decoration: BoxDecoration(
        color: TallyPalette.paperBg,
        borderRadius: BorderRadius.circular(3),
        border: Border.all(color: const Color(0xFF94A3B8)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: const BoxDecoration(
              color: Color(0xFF1D4B8F),
              borderRadius: BorderRadius.vertical(top: Radius.circular(2)),
            ),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 7,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFACC15),
                    borderRadius: BorderRadius.circular(2),
                  ),
                  child: const Text(
                    'PURCHASE ORDER REGISTER',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w900,
                      color: Color(0xFF0F172A),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  _firm,
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                    color: Colors.white,
                  ),
                ),
                const Spacer(),
                Text(
                  '${active.length} open • ₹${totalValue.toStringAsFixed(2)}',
                  style: const TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFFDBEAFE),
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: orders.isEmpty
                ? Center(
                    child: Text(
                      'No purchase orders for $_firm yet.',
                      style: const TextStyle(
                        fontSize: 12,
                        color: TallyPalette.textMuted,
                      ),
                    ),
                  )
                : SingleChildScrollView(
                    padding: const EdgeInsets.all(8),
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: DataTable(
                        headingRowHeight: 32,
                        dataRowMinHeight: 34,
                        dataRowMaxHeight: 42,
                        columnSpacing: 12,
                        horizontalMargin: 8,
                        border: TableBorder.all(
                          color: const Color(0xFFCBD5E1),
                          width: 0.7,
                        ),
                        headingRowColor:
                            WidgetStateProperty.all(TallyPalette.listPanelBg),
                        columns: const [
                          DataColumn(label: Text('Date', style: _headStyle)),
                          DataColumn(
                            label: Text('PO No.', style: _headStyle),
                          ),
                          DataColumn(
                            label: Text('Companies', style: _headStyle),
                          ),
                          DataColumn(
                            label: Text('Items', style: _headStyle),
                          ),
                          DataColumn(label: Text('Qty', style: _headStyle)),
                          DataColumn(
                            label: Text('Value ₹', style: _headStyle),
                          ),
                          DataColumn(
                            label: Text('Status', style: _headStyle),
                          ),
                        ],
                        rows: orders
                            .map(
                              (o) => DataRow(
                                color: o.isCancelled
                                    ? WidgetStateProperty.all(
                                        const Color(0xFFF1F5F9),
                                      )
                                    : null,
                                cells: [
                                  DataCell(
                                    Text(
                                      DateFormat('dd-MMM-yy')
                                          .format(o.poDate),
                                      style: const TextStyle(fontSize: 11),
                                    ),
                                  ),
                                  DataCell(
                                    Text(
                                      o.poNumber,
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w800,
                                        decoration: o.isCancelled
                                            ? TextDecoration.lineThrough
                                            : null,
                                      ),
                                    ),
                                  ),
                                  DataCell(
                                    SizedBox(
                                      width: 150,
                                      child: Text(
                                        o.companies.join(', '),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(fontSize: 11),
                                      ),
                                    ),
                                  ),
                                  DataCell(
                                    Text(
                                      '${o.items.length}',
                                      style: const TextStyle(fontSize: 11),
                                    ),
                                  ),
                                  DataCell(
                                    Text(
                                      '${o.totalCases} CS',
                                      style: const TextStyle(fontSize: 11),
                                    ),
                                  ),
                                  DataCell(
                                    Text(
                                      o.grandTotal.toStringAsFixed(2),
                                      style: const TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                  ),
                                  DataCell(
                                    Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        if (o.isCancelled)
                                          const Padding(
                                            padding: EdgeInsets.only(right: 4),
                                            child: Text(
                                              'CANCELLED',
                                              style: TextStyle(
                                                fontSize: 10,
                                                fontWeight: FontWeight.w900,
                                                color: Color(0xFFB91C1C),
                                              ),
                                            ),
                                          )
                                        else ...[
                                          IconButton(
                                            tooltip: 'Print PO',
                                            visualDensity: VisualDensity.compact,
                                            onPressed: () =>
                                                PurchaseOrderPdfService
                                                    .printPurchaseOrder(
                                              context,
                                              o,
                                            ),
                                            icon: const Icon(
                                              Icons.print_outlined,
                                              size: 15,
                                            ),
                                          ),
                                          IconButton(
                                            tooltip: 'Cancel PO',
                                            visualDensity: VisualDensity.compact,
                                            onPressed: () => _cancelPo(o),
                                            icon: const Icon(
                                              Icons.cancel_outlined,
                                              size: 15,
                                              color: Color(0xFFB91C1C),
                                            ),
                                          ),
                                        ],
                                        IconButton(
                                          key: ValueKey('delete_po_${o.id}'),
                                          tooltip: 'Delete PO permanently',
                                          visualDensity: VisualDensity.compact,
                                          onPressed: () => _deletePo(o),
                                          icon: const Icon(
                                            Icons.delete_outline_rounded,
                                            size: 15,
                                            color: Color(0xFF991B1B),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            )
                            .toList(),
                      ),
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    context.watch<CollectionProvider>();
    final openPoByKey = _openPoUnitsByKey();
    return CallbackShortcuts(
      bindings: {
        if (_mode != _PoMode.register)
          const SingleActivator(LogicalKeyboardKey.escape, includeRepeats: false): () {
            if (!_saving) _changeMode(_PoMode.register);
          },
        const SingleActivator(LogicalKeyboardKey.f2): () =>
            _dateFocus.requestFocus(),
        const SingleActivator(LogicalKeyboardKey.keyA, control: true): () {
          if (!_saving && _mode == _PoMode.autoPo) _acceptPo();
        },
        const SingleActivator(LogicalKeyboardKey.keyS, control: true): () {
          if (!_saving && _mode == _PoMode.autoPo) _acceptPo();
        },
        const SingleActivator(LogicalKeyboardKey.digit1, alt: true): () =>
            _changeMode(_PoMode.autoPo),
        const SingleActivator(LogicalKeyboardKey.digit2, alt: true): () =>
            _changeMode(_PoMode.register),
        const SingleActivator(LogicalKeyboardKey.digit3, alt: true): () =>
            _changeMode(_PoMode.minimums),
      },
      child: FocusScope(
        autofocus: true,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(5, 3, 5, 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildModeBar(),
              const SizedBox(height: 4),
              Expanded(
                child: Container(
                  decoration: BoxDecoration(
                    color: TallyPalette.paperBg,
                    borderRadius: BorderRadius.circular(3),
                    border: Border.all(color: const Color(0xFF94A3B8)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _buildRibbon(openPoByKey),
                      if (_mode != _PoMode.register) _buildHeaderFields(),
                      Expanded(
                        child: _mode == _PoMode.autoPo
                            ? _buildAutoPo()
                            : _mode == _PoMode.minimums
                            ? _buildMinimums()
                            : _buildRegister(),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
