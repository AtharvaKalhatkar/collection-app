import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../models/erp_billing_models.dart';
import '../models/order_model.dart';
import '../providers/auth_provider.dart';
import '../providers/collection_provider.dart';
import '../services/order_catalog_service.dart';
import '../utils/marathi_search_helper.dart';
import '../utils/theme.dart';

/// Return value when [ErpOrderBillingSheetDialog] completes:
/// - [generatedBills] is non-empty if the user clicked "Continue to Billing"
///   and converted the adjusted orders into Tax Invoices.
/// - [updatedOrders] holds the Booked orders saved with any Load Sheet qty /
///   damage / returns / zero-stock edits ("kami jaste") before or alongside billing.
class ErpLoadSheetDialogResult {
  final List<SalesOrderModel> updatedOrders;
  final List<SalesBillModel> generatedBills;
  final bool printLoadSheetNow;
  final bool includeItemSheet;
  final bool includeBillingSheet;

  const ErpLoadSheetDialogResult({
    this.updatedOrders = const [],
    this.generatedBills = const [],
    this.printLoadSheetNow = false,
    this.includeItemSheet = true,
    this.includeBillingSheet = true,
  });
}

/// Two-step SFA Auto Order Billing & Load Sheet desktop workspace:
/// - **Step 1 (Outlets -> Order Details):** Toggle selected outlets, review
///   computed Gross/Discount/Return amounts, and edit `TobeBilledQty`, `Mrp`,
///   `Rate`, `Damage`, `Returns`, and `Disc%` per outlet line.
/// - **Step 2 (SKU Summary -> Outlet Breakdown):** See total ordered vs live
///   godown stock per SKU, adjust stock or distribute `kami jaste` across outlets,
///   drop zero-stock items, generate `Loading Item Sheet` & `Loading Billing
///   Sheet` PDFs (saving reduced quantities onto Booked Orders), or convert directly
///   to official Sales Bills.
class ErpOrderBillingSheetDialog extends StatefulWidget {
  final String firmName;
  final List<SalesOrderModel> orders;
  final int initialStep;

  const ErpOrderBillingSheetDialog({
    super.key,
    required this.firmName,
    required this.orders,
    this.initialStep = 0,
  });

  static Future<ErpLoadSheetDialogResult?> show(
    BuildContext context, {
    required String firmName,
    required List<SalesOrderModel> orders,
    int initialStep = 0,
  }) {
    return showDialog<ErpLoadSheetDialogResult>(
      context: context,
      barrierDismissible: false,
      builder: (_) => ErpOrderBillingSheetDialog(
        firmName: firmName,
        orders: orders,
        initialStep: initialStep,
      ),
    );
  }

  @override
  State<ErpOrderBillingSheetDialog> createState() =>
      _ErpOrderBillingSheetDialogState();
}

class _MutableLineState {
  final SalesOrderModel order;
  final OrderItem sourceItem;
  final String itemKey;
  final int orgQty;
  int toBeBilledQty;
  int damage;
  int returns;
  double mrp;
  double rate;
  double discPercent;
  final double gstPercent;
  final int unitsPerCase;
  final String unit;

  final TextEditingController qtyCtrl;
  final TextEditingController mrpCtrl;
  final TextEditingController rateCtrl;
  final TextEditingController dmgCtrl;
  final TextEditingController retCtrl;
  final TextEditingController discCtrl;

  _MutableLineState({
    required this.order,
    required this.sourceItem,
    required this.itemKey,
    required this.orgQty,
    required this.toBeBilledQty,
    this.damage = 0,
    this.returns = 0,
    required this.mrp,
    required this.rate,
    required this.discPercent,
    required this.gstPercent,
    required this.unitsPerCase,
    required this.unit,
  })  : qtyCtrl = TextEditingController(text: '$toBeBilledQty'),
        mrpCtrl = TextEditingController(text: _fmtNum(mrp)),
        rateCtrl = TextEditingController(text: _fmtNum(rate)),
        dmgCtrl = TextEditingController(text: '$damage'),
        retCtrl = TextEditingController(text: '$returns'),
        discCtrl = TextEditingController(text: _fmtNum(discPercent));

  static String _fmtNum(double v) {
    if (v <= 0) return '0';
    final r = (v * 100).round() / 100.0;
    if ((r - r.roundToDouble()).abs() < 0.005) return '${r.round()}';
    return r.toStringAsFixed(2);
  }

  void dispose() {
    qtyCtrl.dispose();
    mrpCtrl.dispose();
    rateCtrl.dispose();
    dmgCtrl.dispose();
    retCtrl.dispose();
    discCtrl.dispose();
  }

  String get displayName => ErpBillLineItem.formatTallyStockItemName(
        productId: sourceItem.productId,
        productName: sourceItem.productName,
        variantLabel: sourceItem.variantLabel,
        packing: sourceItem.packing,
        unitsPerCase: unitsPerCase,
      );

  double get grossBeforeDisc => rate * toBeBilledQty;
  double get discRupees =>
      grossBeforeDisc * (discPercent.clamp(0.0, 100.0) / 100.0);
  double get returnDeductionRupees => rate * (damage + returns);
  double get netAmount {
    final taxable = (grossBeforeDisc - discRupees).clamp(0.0, double.infinity);
    return taxable * (1.0 + (gstPercent.clamp(0.0, 100.0) / 100.0));
  }
}

class _SkuGroup {
  final String itemKey;
  final String productId;
  final String? variantLabel;
  final String displayName;
  final String skuCode;
  final String company;
  final String unit;
  final int unitsPerCase;
  final double mrp;
  double liveStock;
  final List<_MutableLineState> lines = [];

  _SkuGroup({
    required this.itemKey,
    required this.productId,
    this.variantLabel,
    required this.displayName,
    required this.skuCode,
    required this.company,
    required this.unit,
    required this.unitsPerCase,
    required this.mrp,
    required this.liveStock,
  });

  int get totalToBeBilled => lines.fold<int>(0, (s, l) => s + l.toBeBilledQty);
  int get totalOrgQty => lines.fold<int>(0, (s, l) => s + l.orgQty);
  int get cartons => unitsPerCase > 1 ? (totalToBeBilled ~/ unitsPerCase) : 0;
  int get loose =>
      unitsPerCase > 1 ? (totalToBeBilled % unitsPerCase) : totalToBeBilled;
}

class _ErpOrderBillingSheetDialogState
    extends State<ErpOrderBillingSheetDialog> {
  static final _amtFmt = NumberFormat('#,##,##0.00', 'en_IN');

  late int _step; // 0 = Outlets, 1 = Products (SKU-wise)
  late List<SalesOrderModel> _orders;
  final Map<String, bool> _createBillByOrderId = {};
  // orderId -> itemKey -> _MutableLineState
  final Map<String, Map<String, _MutableLineState>> _linesByOrder = {};
  // itemKey -> TextEditingController for godown stock edits in Step 2
  final Map<String, TextEditingController> _skuStockCtrls = {};
  final Set<String> _removedLineKeys = {}; // "$orderId::$itemKey"

  String? _selectedOrderId;
  String? _selectedSkuKey;
  bool _busy = false;
  bool _includeItemSheet = true;
  bool _includeBillingSheet = true;

  @override
  void initState() {
    super.initState();
    _step = widget.initialStep.clamp(0, 1);
    _orders = List<SalesOrderModel>.from(widget.orders);
    _initStateMaps();
  }

  void _initStateMaps() {
    _disposeLineControllers();
    _linesByOrder.clear();
    _skuStockCtrls.clear();

    for (final ord in _orders) {
      _createBillByOrderId.putIfAbsent(ord.id, () => true);
      final map = <String, _MutableLineState>{};
      for (final it in ord.items) {
        final key = it.cartKey;
        if (_removedLineKeys.contains('${ord.id}::$key')) continue;
        final pricing = OrderCatalogService.getLivePricing(
          it.productId,
          variantLabel: it.variantLabel,
        );
        final prod = OrderCatalogService.findProductById(it.productId);
        final resolvedMrp = pricing.mrp > 0
            ? pricing.mrp
            : (prod?.mrp ?? 0.0);
        final resolvedRate = it.rate > 0
            ? it.rate
            : (pricing.rate > 0 ? pricing.rate : pricing.purchaseRate);
        final resolvedGst =
            pricing.gstPercent > 0 ? pricing.gstPercent : it.gstPercent;
        final upc = it.unitsPerCase > 0 ? it.unitsPerCase : pricing.unitsPerCase;
        final liveStk = OrderCatalogService.getLiveStock(
          it.productId,
          variantLabel: it.variantLabel,
          includeOrderReservations: false,
        );

        map[key] = _MutableLineState(
          order: ord,
          sourceItem: it,
          itemKey: key,
          orgQty: it.totalUnits,
          toBeBilledQty: it.totalUnits,
          mrp: resolvedMrp,
          rate: resolvedRate,
          discPercent: it.discountPercent,
          gstPercent: resolvedGst,
          unitsPerCase: upc,
          unit: it.unit.toUpperCase(),
        );
        _skuStockCtrls.putIfAbsent(
          key,
          () => TextEditingController(text: '${liveStk.toInt()}'),
        );
      }
      _linesByOrder[ord.id] = map;
    }

    if (_orders.isNotEmpty) {
      _selectedOrderId ??= _orders.first.id;
      if (!_linesByOrder.containsKey(_selectedOrderId)) {
        _selectedOrderId = _orders.first.id;
      }
    }
    final skus = _buildSkuGroups();
    if (skus.isNotEmpty &&
        (_selectedSkuKey == null ||
            !skus.any((s) => s.itemKey == _selectedSkuKey))) {
      _selectedSkuKey = skus.first.itemKey;
    }
  }

  void _disposeLineControllers() {
    for (final ordMap in _linesByOrder.values) {
      for (final l in ordMap.values) {
        l.dispose();
      }
    }
    for (final c in _skuStockCtrls.values) {
      c.dispose();
    }
  }

  @override
  void dispose() {
    _disposeLineControllers();
    super.dispose();
  }

  List<SalesOrderModel> get _selectedOrders => _orders
      .where((o) => _createBillByOrderId[o.id] == true)
      .toList(growable: false);

  List<_SkuGroup> _buildSkuGroups() {
    final map = <String, _SkuGroup>{};
    for (final ord in _selectedOrders) {
      final lineMap = _linesByOrder[ord.id];
      if (lineMap == null) continue;
      for (final l in lineMap.values) {
        final stk = OrderCatalogService.getLiveStock(
          l.sourceItem.productId,
          variantLabel: l.sourceItem.variantLabel,
          includeOrderReservations: false,
        );
        final prod = OrderCatalogService.findProductById(l.sourceItem.productId);
        final rawCode = (prod?.code?.trim().isNotEmpty == true)
            ? prod!.code!.trim()
            : l.sourceItem.productId.split('_').last.toUpperCase();
        map
            .putIfAbsent(
              l.itemKey,
              () => _SkuGroup(
                itemKey: l.itemKey,
                productId: l.sourceItem.productId,
                variantLabel: l.sourceItem.variantLabel,
                displayName: l.displayName,
                skuCode: rawCode.length > 10 ? rawCode.substring(0, 10) : rawCode,
                company: l.sourceItem.company,
                unit: l.unit,
                unitsPerCase: l.unitsPerCase,
                mrp: l.mrp,
                liveStock: stk,
              ),
            )
            .lines
            .add(l);
      }
    }
    final list = map.values.toList()
      ..sort((a, b) {
        final aShort = a.totalToBeBilled > a.liveStock ? 0 : 1;
        final bShort = b.totalToBeBilled > b.liveStock ? 0 : 1;
        if (aShort != bShort) return aShort.compareTo(bShort);
        return a.displayName.toLowerCase().compareTo(b.displayName.toLowerCase());
      });
    return list;
  }

  void _syncQtyText(_MutableLineState line, int newQty) {
    final safe = newQty.clamp(0, 1000000);
    line.toBeBilledQty = safe;
    final str = '$safe';
    if (line.qtyCtrl.text != str) {
      line.qtyCtrl.value = TextEditingValue(
        text: str,
        selection: TextSelection.collapsed(offset: str.length),
      );
    }
  }

  void _syncDamageOrReturns(_MutableLineState line, {int? dmg, int? ret}) {
    if (dmg != null) line.damage = dmg.clamp(0, line.orgQty);
    if (ret != null) line.returns = ret.clamp(0, line.orgQty);
    final derived = (line.orgQty - line.damage - line.returns).clamp(
      0,
      line.orgQty,
    );
    _syncQtyText(line, derived);
  }

  void _autoSplitProRata(_SkuGroup sku) {
    final avail = sku.liveStock.floor();
    if (avail <= 0) {
      for (final l in sku.lines) {
        _syncQtyText(l, 0);
      }
      setState(() {});
      return;
    }
    final totalReq = sku.lines.fold<int>(0, (s, l) => s + l.orgQty);
    if (totalReq <= avail) {
      for (final l in sku.lines) {
        _syncQtyText(l, (l.orgQty - l.damage - l.returns).clamp(0, l.orgQty));
      }
      setState(() {});
      return;
    }
    int assigned = 0;
    for (int i = 0; i < sku.lines.length; i++) {
      final l = sku.lines[i];
      final int share = i == sku.lines.length - 1
          ? (avail - assigned).clamp(0, l.orgQty)
          : ((l.orgQty / totalReq) * avail).floor();
      assigned += share;
      _syncQtyText(l, share);
    }
    setState(() {});
  }

  void _removeZeroStockOrQty() {
    int removed = 0;
    for (final ord in _selectedOrders) {
      final lineMap = _linesByOrder[ord.id];
      if (lineMap == null) continue;
      final keysToRemove = <String>[];
      for (final entry in lineMap.entries) {
        final stk = OrderCatalogService.getLiveStock(
          entry.value.sourceItem.productId,
          variantLabel: entry.value.sourceItem.variantLabel,
          includeOrderReservations: false,
        );
        if (stk <= 0.0001 || entry.value.toBeBilledQty <= 0) {
          keysToRemove.add(entry.key);
        }
      }
      for (final k in keysToRemove) {
        lineMap[k]?.dispose();
        lineMap.remove(k);
        _removedLineKeys.add('${ord.id}::$k');
        removed++;
      }
    }
    final skus = _buildSkuGroups();
    if (skus.isNotEmpty && !skus.any((s) => s.itemKey == _selectedSkuKey)) {
      _selectedSkuKey = skus.first.itemKey;
    } else if (skus.isEmpty) {
      _selectedSkuKey = null;
    }
    setState(() {});
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            removed > 0
                ? 'Removed $removed zero-stock / zero-qty line(s).'
                : 'No zero-stock or zero-qty lines to remove.',
          ),
        ),
      );
    }
  }

  /// Persists current edited quantities, discounts, rates, and removed lines
  /// onto the Booked orders in [CollectionProvider] so later Billing uses them.
  Future<List<SalesOrderModel>> _persistEditsToOrders(
    CollectionProvider provider,
  ) async {
    final finalUnits = <String, Map<String, int>>{};
    final finalDiscounts = <String, Map<String, double>>{};
    final finalRates = <String, Map<String, double>>{};
    for (final ord in _selectedOrders) {
      finalUnits[ord.id] = {};
      finalDiscounts[ord.id] = {};
      finalRates[ord.id] = {};
      final map = _linesByOrder[ord.id] ?? {};
      for (final it in ord.items) {
        final line = map[it.cartKey];
        if (line == null) {
          finalUnits[ord.id]![it.cartKey] = 0;
        } else {
          finalUnits[ord.id]![it.cartKey] = line.toBeBilledQty;
          finalDiscounts[ord.id]![it.cartKey] = line.discPercent;
          finalRates[ord.id]![it.cartKey] = line.rate;
        }
      }
    }
    return provider.applyLoadSheetAdjustmentsToOrders(
      orders: _selectedOrders,
      finalUnitsByOrderAndItemKey: finalUnits,
      discountPercentByOrderAndItemKey: finalDiscounts,
      rateByOrderAndItemKey: finalRates,
      removeZeroQtyLines: true,
    );
  }

  Future<void> _saveAndGenerateLoadSheet(CollectionProvider provider) async {
    if (_selectedOrders.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Select at least 1 outlet to generate Load Sheet.'),
        ),
      );
      return;
    }
    setState(() => _busy = true);
    try {
      final updatedOrders = await _persistEditsToOrders(provider);
      if (!mounted) return;
      Navigator.pop(
        context,
        ErpLoadSheetDialogResult(
          updatedOrders: updatedOrders,
          printLoadSheetNow: true,
          includeItemSheet: _includeItemSheet,
          includeBillingSheet: _includeBillingSheet,
        ),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _continueToBilling(CollectionProvider provider) async {
    if (_selectedOrders.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Select at least 1 outlet to convert to bills.'),
        ),
      );
      return;
    }
    final skus = _buildSkuGroups();
    final over = skus
        .where((s) => s.totalToBeBilled > s.liveStock + 0.0001)
        .toList();
    if (over.isNotEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: const Color(0xFFDC2626),
          content: Text(
            'Stock shortage: ${over.first.displayName} ordered ${over.first.totalToBeBilled} vs Stock ${over.first.liveStock.toInt()}. Reduce qty ("kami jaste") or click Auto Split Pro-Rata.',
          ),
        ),
      );
      return;
    }

    setState(() => _busy = true);
    try {
      final updatedOrders = await _persistEditsToOrders(provider);
      if (!mounted || updatedOrders.isEmpty) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('No items with quantity > 0 remain to bill.'),
            ),
          );
        }
        return;
      }

      final allocatedByOrder = <String, Map<String, int>>{};
      for (final ord in updatedOrders) {
        allocatedByOrder[ord.id] = {
          for (final it in ord.items) it.cartKey: it.totalUnits,
        };
      }
      final auth = context.read<AuthProvider>();
      final bills = await provider.convertOrdersBatchToBills(
        orders: updatedOrders,
        allocatedUnitsByOrderAndItemKey: allocatedByOrder,
        removeZeros: true,
        createdBy: auth.currentUser?.plainName ?? 'Office Staff',
      );
      if (mounted) {
        Navigator.pop(
          context,
          ErpLoadSheetDialogResult(
            updatedOrders: updatedOrders,
            generatedBills: bills,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<CollectionProvider>();
    final skuGroups = _buildSkuGroups();
    final shortageCount = skuGroups
        .where((s) => s.totalToBeBilled > s.liveStock + 0.0001)
        .length;
    final zeroCount = skuGroups
        .where((s) => s.liveStock <= 0.0001 || s.totalToBeBilled <= 0)
        .length;

    return Dialog(
      insetPadding: const EdgeInsets.all(14),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1180, maxHeight: 790),
        child: Container(
          color: const Color(0xFFEAF0F6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Title Bar (matching SFA Auto Order Billing header)
              Container(
                color: const Color(0xFF1E3A5F),
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 9,
                ),
                child: Row(
                  children: [
                    const Icon(
                      Icons.local_shipping_rounded,
                      color: Color(0xFFFDE68A),
                      size: 19,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'SFA AUTO ORDER BILLING & LOAD SHEET  •  ${widget.firmName.toUpperCase()}',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 13.5,
                          fontWeight: FontWeight.w900,
                          letterSpacing: 0.4,
                        ),
                      ),
                    ),
                    _stepBadge(
                      index: 0,
                      label: '1. Outlets (${_selectedOrders.length}/${_orders.length})',
                    ),
                    const SizedBox(width: 6),
                    _stepBadge(
                      index: 1,
                      label: '2. Products (${skuGroups.length} SKUs)',
                    ),
                    const SizedBox(width: 8),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      icon: const Icon(Icons.close, color: Colors.white),
                      onPressed: _busy ? null : () => Navigator.pop(context),
                    ),
                  ],
                ),
              ),

              // Summary & Sheet Type Toggles Strip
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                decoration: const BoxDecoration(
                  color: Colors.white,
                  border: Border(bottom: BorderSide(color: Color(0xFFCBD5E1))),
                ),
                child: Wrap(
                  spacing: 12,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Checkbox(
                          value: _includeItemSheet,
                          visualDensity: VisualDensity.compact,
                          onChanged: (v) =>
                              setState(() => _includeItemSheet = v == true),
                        ),
                        const Text(
                          'Loading Item Sheet',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Checkbox(
                          value: _includeBillingSheet,
                          visualDensity: VisualDensity.compact,
                          onChanged: (v) =>
                              setState(() => _includeBillingSheet = v == true),
                        ),
                        const Text(
                          'Loading Billing Sheet',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                    if (shortageCount > 0)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xFFFEF3C7),
                          borderRadius: BorderRadius.circular(4),
                          border: Border.all(color: const Color(0xFFF59E0B)),
                        ),
                        child: Text(
                          '$shortageCount Shortage SKU(s) — Adjust Qty below',
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFF92400E),
                          ),
                        ),
                      ),
                    if (zeroCount > 0)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xFFFEE2E2),
                          borderRadius: BorderRadius.circular(4),
                          border: Border.all(color: const Color(0xFFEF4444)),
                        ),
                        child: Text(
                          '$zeroCount Zero-Stock / 0-Qty SKU(s)',
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFF991B1B),
                          ),
                        ),
                      ),
                  ],
                ),
              ),

              // Main Two-Pane Body
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.all(10),
                  child: _step == 0
                      ? _buildOutletsView()
                      : _buildProductsView(provider, skuGroups),
                ),
              ),

              // Bottom Action Strip (matching Photos 4, 5, 6 buttons)
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 10,
                ),
                decoration: const BoxDecoration(
                  color: Colors.white,
                  border: Border(top: BorderSide(color: Color(0xFFCBD5E1))),
                ),
                child: Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (_step == 1)
                      _sfaActionButton(
                        key: const ValueKey('sfa_back_btn'),
                        label: 'Back',
                        color: const Color(0xFF64748B),
                        icon: Icons.arrow_back_rounded,
                        onPressed: _busy ? null : () => setState(() => _step = 0),
                      ),
                    if (_step == 0)
                      _sfaActionButton(
                        key: const ValueKey('sfa_continue_products_btn'),
                        label: 'Continue to Product(s)',
                        color: const Color(0xFFD97706),
                        icon: Icons.arrow_forward_rounded,
                        onPressed: _busy ? null : () => setState(() => _step = 1),
                      ),
                    if (_step == 1)
                      _sfaActionButton(
                        key: const ValueKey('sfa_remove_zero_stock_btn'),
                        label: 'Remove Zero Stock',
                        color: const Color(0xFFDC2626),
                        icon: Icons.cleaning_services_rounded,
                        onPressed: _busy ? null : _removeZeroStockOrQty,
                      ),
                    const SizedBox(width: 8),
                    _sfaActionButton(
                      key: const ValueKey('sfa_generate_load_sheet_btn'),
                      label: 'Save & Generate Load Sheet (PDF)',
                      color: const Color(0xFF1E3A5F),
                      icon: Icons.print_rounded,
                      onPressed: _busy
                          ? null
                          : () => _saveAndGenerateLoadSheet(provider),
                    ),
                    _sfaActionButton(
                      key: const ValueKey('sfa_continue_to_billing_btn'),
                      label: _busy
                          ? 'Converting...'
                          : 'Continue to Billing (${_selectedOrders.length})',
                      color: const Color(0xFF15803D),
                      icon: Icons.receipt_long_rounded,
                      onPressed:
                          _busy ? null : () => _continueToBilling(provider),
                    ),
                    OutlinedButton(
                      key: const ValueKey('sfa_exit_btn'),
                      onPressed: _busy ? null : () => Navigator.pop(context),
                      child: const Text('Exit'),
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

  Widget _stepBadge({required int index, required String label}) {
    final active = _step == index;
    return InkWell(
      onTap: _busy ? null : () => setState(() => _step = index),
      borderRadius: BorderRadius.circular(4),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: active ? const Color(0xFFFDE68A) : const Color(0xFF2B4D7A),
          borderRadius: BorderRadius.circular(4),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w800,
            color: active ? const Color(0xFF0F172A) : Colors.white,
          ),
        ),
      ),
    );
  }

  Widget _sfaActionButton({
    Key? key,
    required String label,
    required Color color,
    required IconData icon,
    VoidCallback? onPressed,
  }) =>
      ElevatedButton.icon(
        key: key,
        style: ElevatedButton.styleFrom(
          backgroundColor: color,
          foregroundColor: Colors.white,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
          textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800),
        ),
        onPressed: onPressed,
        icon: Icon(icon, size: 16),
        label: Text(label),
      );

  Widget _scrollableGridBox({
    required double minWidth,
    required Widget header,
    required Widget body,
  }) =>
      Container(
        decoration: BoxDecoration(
          color: Colors.white,
          border: Border.all(color: const Color(0xFF94A3B8)),
        ),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final tableWidth = math.max(constraints.maxWidth, minWidth);
            return SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: SizedBox(
                width: tableWidth,
                height: constraints.maxHeight,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    header,
                    Expanded(child: body),
                  ],
                ),
              ),
            );
          },
        ),
      );

  // ===========================================================================
  // VIEW 1: Outlet Grid (Top) + Selected Outlet's Editable Order Details (Bottom)
  // ===========================================================================
  Widget _buildOutletsView() {
    final activeOrder = _orders.firstWhere(
      (o) => o.id == _selectedOrderId,
      orElse: () => _orders.first,
    );
    final activeLines =
        _linesByOrder[activeOrder.id]?.values.toList() ?? const [];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          flex: 5,
          child: _scrollableGridBox(
            minWidth: 970,
            header: _gridHeaderRow(
              color: const Color(0xFFE9D5FF),
              cells: const [
                ('OutletCode', 90),
                ('Outlet Name', 240),
                ('Route', 130),
                ('BillType', 66),
                ('GrossAmt', 92),
                ('RODSAmt', 78),
                ('RTNAmt', 78),
                ('Create Bill', 86),
                ('Order #', 100),
              ],
            ),
            body: ListView.builder(
              itemCount: _orders.length,
              itemBuilder: (_, i) {
                final ord = _orders[i];
                final isSelected = ord.id == activeOrder.id;
                final createBill = _createBillByOrderId[ord.id] == true;
                final lines = _linesByOrder[ord.id]?.values.toList() ?? [];
                final grossAmt = lines.fold<double>(
                  0.0,
                  (s, l) => s + l.netAmount,
                );
                final discAmt = lines.fold<double>(
                  0.0,
                  (s, l) => s + l.discRupees,
                );
                final rtnAmt = lines.fold<double>(
                  0.0,
                  (s, l) => s + l.returnDeductionRupees,
                );
                final shortCode = ord.shopId.length > 6
                    ? ord.shopId.substring(ord.shopId.length - 6)
                    : ord.shopId;

                return InkWell(
                  key: ValueKey('sfa_outlet_row_${ord.id}'),
                  onTap: () => setState(() => _selectedOrderId = ord.id),
                  child: Container(
                    color: isSelected
                        ? const Color(0xFFFEF3C7)
                        : (createBill
                              ? const Color(0xFFF0FDF4)
                              : const Color(0xFFF8FAFC)),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 4,
                    ),
                    child: Row(
                      children: [
                        _fixedCell(shortCode, 90, bold: true),
                        _fixedCell(
                          MarathiSearchHelper.toProperEnglishName(
                            ord.shopName,
                          ).toUpperCase(),
                          240,
                          bold: isSelected,
                        ),
                        _fixedCell(
                          MarathiSearchHelper.toProperEnglishName(
                            ord.routeName,
                          ),
                          130,
                        ),
                        _fixedCell('CREDIT', 66),
                        _fixedCell(
                          _amtFmt.format(grossAmt),
                          92,
                          align: TextAlign.right,
                          bold: true,
                        ),
                        _fixedCell(
                          _amtFmt.format(discAmt),
                          78,
                          align: TextAlign.right,
                        ),
                        _fixedCell(
                          _amtFmt.format(rtnAmt),
                          78,
                          align: TextAlign.right,
                        ),
                        SizedBox(
                          width: 86,
                          child: InkWell(
                            onTap: () => setState(() {
                              _createBillByOrderId[ord.id] = !createBill;
                            }),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Checkbox(
                                  value: createBill,
                                  visualDensity: VisualDensity.compact,
                                  materialTapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                  onChanged: (v) => setState(() {
                                    _createBillByOrderId[ord.id] = v == true;
                                  }),
                                ),
                                Text(
                                  createBill ? 'YES' : 'NO',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w800,
                                    color: createBill
                                        ? const Color(0xFF15803D)
                                        : const Color(0xFFB91C1C),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        _fixedCell(ord.orderNumber, 100),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          'Order Details  •  ${MarathiSearchHelper.toProperEnglishName(activeOrder.shopName).toUpperCase()} (${activeOrder.orderNumber})',
          style: const TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w900,
            color: Color(0xFF0F172A),
          ),
        ),
        const SizedBox(height: 4),
        Expanded(
          flex: 5,
          child: _scrollableGridBox(
            minWidth: 860,
            header: _gridHeaderRow(
              color: const Color(0xFFE9D5FF),
              cells: const [
                ('SkuName', 270),
                ('OrgQty', 64),
                ('Unit', 46),
                ('TobeBilledQty', 110),
                ('MRP', 72),
                ('Rate', 74),
                ('Damage', 72),
                ('Returns', 72),
                ('Disc%', 66),
              ],
            ),
            body: activeLines.isEmpty
                ? const Center(
                    child: Text(
                      'No items remaining in this outlet order.',
                      style: TextStyle(color: Color(0xFF64748B)),
                    ),
                  )
                : ListView.separated(
                    itemCount: activeLines.length,
                    separatorBuilder: (_, _) =>
                        const Divider(height: 1, color: Color(0xFFE2E8F0)),
                    itemBuilder: (_, idx) {
                      final line = activeLines[idx];
                      return Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 3,
                        ),
                        child: Row(
                          children: [
                            _fixedCell(line.displayName, 270, bold: true),
                            _fixedCell(
                              '${line.orgQty}',
                              64,
                              align: TextAlign.right,
                            ),
                            _fixedCell(line.unit, 46),
                            SizedBox(
                              width: 110,
                              child: _qtyStepperField(
                                ctrl: line.qtyCtrl,
                                onStep: (delta) {
                                  setState(() {
                                    _syncQtyText(
                                      line,
                                      line.toBeBilledQty + delta,
                                    );
                                  });
                                },
                                onChanged: (v) {
                                  setState(() {
                                    line.toBeBilledQty =
                                        (int.tryParse(v.trim()) ?? 0)
                                            .clamp(0, 1000000);
                                  });
                                },
                              ),
                            ),
                            _editableNumCell(
                              ctrl: line.mrpCtrl,
                              width: 72,
                              onChanged: (v) => setState(() {
                                line.mrp =
                                    double.tryParse(v.trim()) ?? line.mrp;
                              }),
                            ),
                            _editableNumCell(
                              ctrl: line.rateCtrl,
                              width: 74,
                              onChanged: (v) => setState(() {
                                line.rate =
                                    double.tryParse(v.trim()) ?? line.rate;
                              }),
                            ),
                            _editableIntCell(
                              ctrl: line.dmgCtrl,
                              width: 72,
                              onChanged: (v) => setState(() {
                                _syncDamageOrReturns(
                                  line,
                                  dmg: int.tryParse(v.trim()) ?? 0,
                                );
                              }),
                            ),
                            _editableIntCell(
                              ctrl: line.retCtrl,
                              width: 72,
                              onChanged: (v) => setState(() {
                                _syncDamageOrReturns(
                                  line,
                                  ret: int.tryParse(v.trim()) ?? 0,
                                );
                              }),
                            ),
                            _editableNumCell(
                              ctrl: line.discCtrl,
                              width: 66,
                              onChanged: (v) => setState(() {
                                line.discPercent =
                                    (double.tryParse(v.trim()) ?? 0.0)
                                        .clamp(0.0, 100.0);
                              }),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
          ),
        ),
      ],
    );
  }

  // ===========================================================================
  // VIEW 2: SKU Summary (Top) + Outlet Breakdown for Selected SKU (Bottom)
  // Matches Photos 5 & 6 ("cdm rs 5 has 72 ordered and we have 24 so kami jaste here")
  // ===========================================================================
  Widget _buildProductsView(
    CollectionProvider provider,
    List<_SkuGroup> skuGroups,
  ) {
    final activeSku = skuGroups.isEmpty
        ? null
        : skuGroups.firstWhere(
            (s) => s.itemKey == _selectedSkuKey,
            orElse: () => skuGroups.first,
          );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          flex: 5,
          child: _scrollableGridBox(
            minWidth: 856,
            header: _gridHeaderRow(
              color: const Color(0xFFE9D5FF),
              cells: const [
                ('SkuCode', 92),
                ('SkuName', 340),
                ('MRP', 68),
                ('OrderQty', 92),
                ('Stock (Edit)', 140),
                ('CS / UT', 110),
              ],
            ),
            body: skuGroups.isEmpty
                ? const Center(
                    child: Text(
                      'No SKUs left in selected orders.',
                      style: TextStyle(color: Color(0xFF64748B)),
                    ),
                  )
                : ListView.builder(
                    itemCount: skuGroups.length,
                    itemBuilder: (_, idx) {
                      final sku = skuGroups[idx];
                      final isSelected =
                          activeSku != null && sku.itemKey == activeSku.itemKey;
                      final isShort =
                          sku.totalToBeBilled > sku.liveStock + 0.0001;
                      final isZero = sku.liveStock <= 0.0001;
                      final stockCtrl = _skuStockCtrls[sku.itemKey];

                      return InkWell(
                        key: ValueKey('sfa_sku_row_${sku.itemKey}'),
                        onTap: () =>
                            setState(() => _selectedSkuKey = sku.itemKey),
                        child: Container(
                          color: isSelected
                              ? const Color(0xFFFEF3C7)
                              : (isZero
                                    ? const Color(0xFFFEF2F2)
                                    : (isShort
                                          ? const Color(0xFFFFFBEB)
                                          : const Color(0xFFF0FDF4))),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 3,
                          ),
                          child: Row(
                            children: [
                              _fixedCell(sku.skuCode, 92),
                              _fixedCell(
                                sku.displayName,
                                340,
                                bold: isSelected,
                              ),
                              _fixedCell(
                                _amtFmt.format(sku.mrp),
                                68,
                                align: TextAlign.right,
                              ),
                              _fixedCell(
                                '${sku.totalToBeBilled}',
                                92,
                                align: TextAlign.right,
                                bold: true,
                                color: isShort
                                    ? const Color(0xFFB91C1C)
                                    : const Color(0xFF0F172A),
                              ),
                              SizedBox(
                                width: 140,
                                child: Row(
                                  mainAxisAlignment: MainAxisAlignment.end,
                                  children: [
                                    SizedBox(
                                      width: 68,
                                      height: 26,
                                      child: TextField(
                                        controller: stockCtrl,
                                        keyboardType: TextInputType.number,
                                        textAlign: TextAlign.right,
                                        style: const TextStyle(
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w800,
                                        ),
                                        decoration: const InputDecoration(
                                          isDense: true,
                                          contentPadding: EdgeInsets.symmetric(
                                            horizontal: 6,
                                            vertical: 4,
                                          ),
                                          filled: true,
                                          fillColor: Colors.white,
                                          border: OutlineInputBorder(),
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 4),
                                    InkWell(
                                      onTap: () async {
                                        final parsed =
                                            double.tryParse(
                                              stockCtrl?.text.trim() ?? '',
                                            ) ??
                                            sku.liveStock;
                                        await provider
                                            .adjustProductVariantStock(
                                              productId: sku.productId,
                                              variantLabel: sku.variantLabel,
                                              newStockUnits: parsed,
                                            );
                                        setState(() {});
                                      },
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 6,
                                          vertical: 4,
                                        ),
                                        decoration: BoxDecoration(
                                          color: const Color(0xFF1E3A5F),
                                          borderRadius:
                                              BorderRadius.circular(3),
                                        ),
                                        child: const Text(
                                          'Set',
                                          style: TextStyle(
                                            color: Colors.white,
                                            fontSize: 10.5,
                                            fontWeight: FontWeight.w800,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              _fixedCell(
                                sku.cartons > 0
                                    ? '${sku.cartons} CS, ${sku.loose} UT'
                                    : '${sku.loose} UT',
                                110,
                                align: TextAlign.right,
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: Text(
                activeSku == null
                    ? 'Order Details'
                    : 'Order Details  •  ${activeSku.displayName}  (Ordered: ${activeSku.totalToBeBilled} / Org: ${activeSku.totalOrgQty} / Stock: ${activeSku.liveStock.toInt()})',
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w900,
                  color: Color(0xFF0F172A),
                ),
              ),
            ),
            if (activeSku != null &&
                activeSku.totalToBeBilled > activeSku.liveStock &&
                activeSku.liveStock > 0)
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.purvaPrimary,
                  foregroundColor: Colors.white,
                  visualDensity: VisualDensity.compact,
                ),
                onPressed: () => _autoSplitProRata(activeSku),
                icon: const Icon(Icons.auto_fix_high_rounded, size: 15),
                label: const Text(
                  'Auto Split Pro-Rata',
                  style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800),
                ),
              ),
          ],
        ),
        const SizedBox(height: 4),
        Expanded(
          flex: 5,
          child: _scrollableGridBox(
            minWidth: 845,
            header: _gridHeaderRow(
              color: const Color(0xFFE9D5FF),
              cells: const [
                ('Sl', 36),
                ('Outlet', 230),
                ('Order #', 120),
                ('Mrp', 68),
                ('OrderQty (+ / -)', 124),
                ('Damage', 72),
                ('Returns', 72),
                ('OrgQty', 64),
                ('Unit', 46),
              ],
            ),
            body: activeSku == null
                ? const Center(child: Text('Select a SKU above.'))
                : ListView.separated(
                    itemCount: activeSku.lines.length,
                    separatorBuilder: (_, _) =>
                        const Divider(height: 1, color: Color(0xFFE2E8F0)),
                    itemBuilder: (_, idx) {
                      final line = activeSku.lines[idx];
                      return Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 3,
                        ),
                        child: Row(
                          children: [
                            _fixedCell('${idx + 1}', 36),
                            _fixedCell(
                              MarathiSearchHelper.toProperEnglishName(
                                line.order.shopName,
                              ).toUpperCase(),
                              230,
                              bold: true,
                            ),
                            _fixedCell(line.order.orderNumber, 120),
                            _editableNumCell(
                              ctrl: line.mrpCtrl,
                              width: 68,
                              onChanged: (v) => setState(() {
                                line.mrp =
                                    double.tryParse(v.trim()) ?? line.mrp;
                              }),
                            ),
                            SizedBox(
                              width: 124,
                              child: _qtyStepperField(
                                fieldKey: ValueKey(
                                  'sfa_sku_qty_input_${line.order.id}__${activeSku.itemKey}',
                                ),
                                ctrl: line.qtyCtrl,
                                onStep: (delta) {
                                  setState(() {
                                    _syncQtyText(
                                      line,
                                      line.toBeBilledQty + delta,
                                    );
                                  });
                                },
                                onChanged: (v) {
                                  setState(() {
                                    line.toBeBilledQty =
                                        (int.tryParse(v.trim()) ?? 0)
                                            .clamp(0, 1000000);
                                  });
                                },
                              ),
                            ),
                            _editableIntCell(
                              ctrl: line.dmgCtrl,
                              width: 72,
                              onChanged: (v) => setState(() {
                                _syncDamageOrReturns(
                                  line,
                                  dmg: int.tryParse(v.trim()) ?? 0,
                                );
                              }),
                            ),
                            _editableIntCell(
                              ctrl: line.retCtrl,
                              width: 72,
                              onChanged: (v) => setState(() {
                                _syncDamageOrReturns(
                                  line,
                                  ret: int.tryParse(v.trim()) ?? 0,
                                );
                              }),
                            ),
                            _fixedCell(
                              '${line.orgQty}',
                              64,
                              align: TextAlign.right,
                            ),
                            _fixedCell(line.unit, 46),
                          ],
                        ),
                      );
                    },
                  ),
          ),
        ),
      ],
    );
  }

  Widget _gridHeaderRow({
    required Color color,
    required List<(String, double)> cells,
  }) =>
      Container(
        color: color,
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
        child: Row(
          children: [
            for (final (label, w) in cells)
              SizedBox(
                width: w,
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF0F172A),
                  ),
                ),
              ),
          ],
        ),
      );

  Widget _fixedCell(
    String text,
    double width, {
    bool bold = false,
    TextAlign align = TextAlign.left,
    Color color = const Color(0xFF0F172A),
  }) =>
      SizedBox(
        width: width,
        child: Text(
          text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          textAlign: align,
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: bold ? FontWeight.w800 : FontWeight.w500,
            color: color,
          ),
        ),
      );

  Widget _qtyStepperField({
    Key? fieldKey,
    required TextEditingController ctrl,
    required void Function(int delta) onStep,
    required ValueChanged<String> onChanged,
  }) =>
      Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          InkWell(
            onTap: () => onStep(-1),
            child: const Padding(
              padding: EdgeInsets.all(3),
              child: Icon(Icons.remove_circle_outline, size: 16),
            ),
          ),
          SizedBox(
            width: 56,
            height: 26,
            child: TextField(
              key: fieldKey,
              controller: ctrl,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w800,
              ),
              decoration: const InputDecoration(
                isDense: true,
                contentPadding: EdgeInsets.symmetric(
                  horizontal: 4,
                  vertical: 4,
                ),
                border: OutlineInputBorder(),
              ),
              onChanged: onChanged,
            ),
          ),
          InkWell(
            onTap: () => onStep(1),
            child: const Padding(
              padding: EdgeInsets.all(3),
              child: Icon(Icons.add_circle_outline, size: 16),
            ),
          ),
        ],
      );

  Widget _editableIntCell({
    required TextEditingController ctrl,
    required double width,
    required ValueChanged<String> onChanged,
  }) =>
      SizedBox(
        width: width,
        height: 26,
        child: Padding(
          padding: const EdgeInsets.only(right: 4),
          child: TextField(
            controller: ctrl,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            textAlign: TextAlign.right,
            style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600),
            decoration: const InputDecoration(
              isDense: true,
              contentPadding: EdgeInsets.symmetric(horizontal: 5, vertical: 4),
              border: OutlineInputBorder(),
            ),
            onChanged: onChanged,
          ),
        ),
      );

  Widget _editableNumCell({
    required TextEditingController ctrl,
    required double width,
    required ValueChanged<String> onChanged,
  }) =>
      SizedBox(
        width: width,
        height: 26,
        child: Padding(
          padding: const EdgeInsets.only(right: 4),
          child: TextField(
            controller: ctrl,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            textAlign: TextAlign.right,
            style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600),
            decoration: const InputDecoration(
              isDense: true,
              contentPadding: EdgeInsets.symmetric(horizontal: 5, vertical: 4),
              border: OutlineInputBorder(),
            ),
            onChanged: onChanged,
          ),
        ),
      );
}
