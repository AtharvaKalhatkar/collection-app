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

/// Return value when [ErpOrderBillingSheetDialog] completes:
/// - [generatedBills] is non-empty if the user converted adjusted orders into
///   official Tax Invoices ("Continue to Billing" / "Convert All to Bills").
/// - [updatedOrders] holds Booked orders persisted with any qty (`kami jaste`),
///   damage, returns, rate, discount, or removed zero-stock edits.
/// - [printLoadSheetNow] triggers `LoadSheetPdfService.previewOrPrintLoadSheet`
///   immediately after the modal closes cleanly.
class ErpLoadSheetDialogResult {
  final List<SalesOrderModel> updatedOrders;
  final List<SalesBillModel> generatedBills;
  final bool printLoadSheetNow;
  final bool shareLoadSheetNow;
  final bool includeItemSheet;
  final bool includeBillingSheet;

  const ErpLoadSheetDialogResult({
    this.updatedOrders = const [],
    this.generatedBills = const [],
    this.printLoadSheetNow = false,
    this.shareLoadSheetNow = false,
    this.includeItemSheet = true,
    this.includeBillingSheet = true,
  });
}

/// Two-step SFA Auto Order Billing, Stock Allocation & Load Sheet workspace:
/// - **Step 1 (Outlets -> Order Details):** Toggle selected outlets, review
///   computed Gross/Discount/Return amounts, and edit `TobeBilledQty`, `MRP`,
///   `Rate`, `Damage`, `Returns`, and `Disc%` per outlet line.
/// - **Step 2 (SKU Summary -> Outlet Breakdown):** View live stock vs demand,
///   filter by Company, update godown stock inline, auto-split pro-rata or edit
///   `OrderQty (+ / -)` per outlet, remove zero-stock lines, generate Tally
///   `Loading Item Sheet` & `Loading Billing Sheet` PDFs, or convert directly
///   to Sales Bills.
class ErpOrderBillingSheetDialog extends StatefulWidget {
  final String firmName;
  final List<SalesOrderModel> orders;
  final int initialStep;
  final String? titleOverride;
  final bool stockAllocationMode;

  const ErpOrderBillingSheetDialog({
    super.key,
    required this.firmName,
    required this.orders,
    this.initialStep = 0,
    this.titleOverride,
    this.stockAllocationMode = false,
  });

  static Future<ErpLoadSheetDialogResult?> show(
    BuildContext context, {
    required String firmName,
    required List<SalesOrderModel> orders,
    int initialStep = 0,
    String? titleOverride,
    bool stockAllocationMode = false,
  }) {
    return showDialog<ErpLoadSheetDialogResult>(
      context: context,
      barrierDismissible: false,
      builder: (_) => ErpOrderBillingSheetDialog(
        firmName: firmName,
        orders: orders,
        initialStep: initialStep,
        titleOverride: titleOverride,
        stockAllocationMode: stockAllocationMode,
      ),
    );
  }

  @override
  State<ErpOrderBillingSheetDialog> createState() =>
      _ErpOrderBillingSheetDialogState();
}

class _GridCol {
  final String label;
  final double minWidth;
  final TextAlign align;
  final bool expand;

  const _GridCol(
    this.label,
    this.minWidth, {
    this.align = TextAlign.left,
    this.expand = false,
  });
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
  final double initialRate;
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
  }) : initialRate = rate,
       qtyCtrl = TextEditingController(text: '$toBeBilledQty'),
       mrpCtrl = TextEditingController(text: _fmtNum(mrp)),
       rateCtrl = TextEditingController(text: _fmtRate(rate)),
       dmgCtrl = TextEditingController(text: '$damage'),
       retCtrl = TextEditingController(text: '$returns'),
       discCtrl = TextEditingController(text: _fmtNum(discPercent));

  static String _fmtNum(double v) {
    if (v <= 0) return '0';
    final r = (v * 100).round() / 100.0;
    if ((r - r.roundToDouble()).abs() < 0.005) return '${r.round()}';
    return r.toStringAsFixed(2);
  }

  static String _fmtRate(double v) {
    if (v <= 0) return '0';
    final r4 = (v * 10000).round() / 10000.0;
    if ((r4 - r4.roundToDouble()).abs() < 0.0001) return '${r4.round()}';
    final r2 = (v * 100).round() / 100.0;
    if ((r4 - r2).abs() < 0.0001) return r2.toStringAsFixed(2);
    return r4.toStringAsFixed(4).replaceFirst(RegExp(r'0+$'), '');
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
  final double rate;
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
    required this.rate,
    required this.liveStock,
  });

  int get totalToBeBilled => lines.fold<int>(0, (s, l) => s + l.toBeBilledQty);
  int get totalFreeQty {
    final prod = OrderCatalogService.findProductById(productId);
    final res = prod?.resolveVariant(prod.variantByLabel(variantLabel));
    final scheme = res?.scheme ?? '';
    final sameItem = !FreeQuantityScheme.isCrossProductScheme(
      paidProductId: productId,
      paidVariantLabel: variantLabel,
      freeProductId: res?.freeProductId,
      freeVariantLabel: res?.freeVariantLabel,
    );
    if (!sameItem || scheme.isEmpty) return 0;
    return lines.fold<int>(
      0,
      (s, l) =>
          s +
          (l.sourceItem.isFreeGift
              ? 0
              : FreeQuantityScheme.freeUnitsFor(scheme, l.toBeBilledQty)),
    );
  }
  int get totalToBeBilledWithFree => totalToBeBilled + totalFreeQty;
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
  final Map<String, Map<String, _MutableLineState>> _linesByOrder = {};
  final Map<String, TextEditingController> _skuStockCtrls = {};
  final Set<String> _removedLineKeys = {}; // "$orderId::$itemKey"
  final Set<String> _excludedCompanies = {};

  String? _selectedOrderId;
  String? _selectedSkuKey;
  bool _busy = false;
  bool _hasUnsavedEdits = false;
  bool _includeItemSheet = true;
  bool _includeBillingSheet = true;

  @override
  void initState() {
    super.initState();
    _step = widget.initialStep.clamp(0, 1);
    _orders = List<SalesOrderModel>.from(widget.orders);
    try {
      final ls = context.read<CollectionProvider>().erpSettings.loadSheet;
      _includeItemSheet = ls.includeItemSheetByDefault;
      _includeBillingSheet = ls.includeBillingSheetByDefault;
    } catch (_) {}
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
        final resolvedMrp = pricing.mrp > 0 ? pricing.mrp : (prod?.mrp ?? 0.0);
        final resolvedRate = it.isFreeGift
            ? 0.0
            : (it.rate > 0
                  ? it.rate
                  : (pricing.rate > 0 ? pricing.rate : pricing.purchaseRate));
        final resolvedGst = it.isFreeGift
            ? 0.0
            : (pricing.gstPercent > 0 ? pricing.gstPercent : it.gstPercent);
        final upc = it.unitsPerCase > 0
            ? it.unitsPerCase
            : pricing.unitsPerCase;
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

  List<String> get _availableCompanies {
    final set = <String>{};
    for (final map in _linesByOrder.values) {
      for (final l in map.values) {
        final comp = l.sourceItem.company.trim();
        if (comp.isNotEmpty) set.add(comp);
      }
    }
    return set.toList()..sort();
  }

  static String _resolveSkuCode(OrderItem item, CatalogProduct? prod) {
    final explicit = prod?.code?.trim() ?? '';
    if (explicit.isNotEmpty) {
      return explicit.length > 10 ? explicit.substring(0, 10) : explicit;
    }
    final hsn = prod?.hsnCode.trim() ?? '';
    if (hsn.isNotEmpty) {
      return hsn.length > 8 ? hsn.substring(0, 8) : hsn;
    }
    final compClean = item.company
        .replaceAll(RegExp(r'[^A-Za-z0-9]'), '')
        .toUpperCase();
    final prefix = compClean.length >= 3
        ? compClean.substring(0, 3)
        : compClean.padRight(3, 'X');
    final numTag =
        (item.productId.codeUnits.fold<int>(
              0,
              (h, c) => (h * 31 + c) & 0x7fffffff,
            ) %
            900) +
        100;
    return '$prefix-$numTag';
  }

  static String _shortOutletCode(String shopId) {
    final cleaned = shopId.replaceFirst(RegExp(r'^shop_?'), '').trim();
    if (cleaned.isEmpty) return shopId.toUpperCase();
    return (cleaned.length > 10
            ? cleaned.substring(cleaned.length - 10)
            : cleaned)
        .toUpperCase();
  }

  List<_SkuGroup> _buildSkuGroups({bool applyCompanyFilter = true}) {
    final map = <String, _SkuGroup>{};
    for (final ord in _selectedOrders) {
      final lineMap = _linesByOrder[ord.id];
      if (lineMap == null) continue;
      for (final l in lineMap.values) {
        if (applyCompanyFilter &&
            _excludedCompanies.contains(l.sourceItem.company.trim())) {
          continue;
        }
        final stk = OrderCatalogService.getLiveStock(
          l.sourceItem.productId,
          variantLabel: l.sourceItem.variantLabel,
          includeOrderReservations: false,
        );
        final prod = OrderCatalogService.findProductById(
          l.sourceItem.productId,
        );
        map
            .putIfAbsent(
              l.itemKey,
              () => _SkuGroup(
                itemKey: l.itemKey,
                productId: l.sourceItem.productId,
                variantLabel: l.sourceItem.variantLabel,
                displayName: l.displayName,
                skuCode: _resolveSkuCode(l.sourceItem, prod),
                company: l.sourceItem.company,
                unit: l.unit,
                unitsPerCase: l.unitsPerCase,
                mrp: l.mrp,
                rate: l.rate,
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
        return a.displayName.toLowerCase().compareTo(
          b.displayName.toLowerCase(),
        );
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
    setState(() {
      if (removed > 0) {
        _hasUnsavedEdits = true;
      }
    });
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            removed > 0
                ? 'Removed $removed zero-stock / zero-qty line(s). Press Save to enable Generate / Share.'
                : 'No zero-stock or zero-qty lines to remove.',
          ),
        ),
      );
    }
  }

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

  Future<void> _saveEditsInPlace(CollectionProvider provider) async {
    if (_selectedOrders.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Select at least 1 outlet to save changes.'),
        ),
      );
      return;
    }
    setState(() => _busy = true);
    try {
      final updatedOrders = await _persistEditsToOrders(provider);
      final updatedById = {for (final o in updatedOrders) o.id: o};
      if (!mounted) return;
      setState(() {
        _orders = _orders
            .map((o) => updatedById[o.id] ?? o)
            .toList(growable: false);
        _hasUnsavedEdits = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Saved item changes. Generate & Share Load Sheet are now enabled.',
          ),
          backgroundColor: Color(0xFF15803D),
        ),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _generateLoadSheet(
    CollectionProvider provider, {
    bool shareOnly = false,
  }) async {
    if (_selectedOrders.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Select at least 1 outlet to generate Load Sheet.'),
        ),
      );
      return;
    }
    if (_hasUnsavedEdits) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Press Save first before generating or sharing Load Sheet.',
          ),
        ),
      );
      return;
    }
    Navigator.pop(
      context,
      ErpLoadSheetDialogResult(
        updatedOrders: _selectedOrders,
        printLoadSheetNow: !shareOnly,
        shareLoadSheetNow: shareOnly,
        includeItemSheet: _includeItemSheet,
        includeBillingSheet: _includeBillingSheet,
      ),
    );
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
    final skus = _buildSkuGroups(applyCompanyFilter: false);
    final over = skus
        .where((s) => s.totalToBeBilledWithFree > s.liveStock + 0.0001)
        .toList();
    if (over.isNotEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: const Color(0xFFDC2626),
          content: Text(
            'Stock shortage: ${over.first.displayName} ordered ${over.first.totalToBeBilled}${over.first.totalFreeQty > 0 ? " + ${over.first.totalFreeQty} free" : ""} vs Stock ${over.first.liveStock.toInt()}. Reduce qty ("kami jaste") before billing.',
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
        saleRateUpdateItemKeysByOrder: {
          for (final order in updatedOrders)
            order.id: {
              for (final line
                  in (_linesByOrder[order.id]?.values ??
                      const <_MutableLineState>[]))
                if (line.toBeBilledQty > 0 &&
                    (line.rate - line.initialRate).abs() > 0.00005)
                  line.itemKey,
            },
        },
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
    final allSkus = _buildSkuGroups(applyCompanyFilter: false);
    final visibleSkus = _buildSkuGroups(applyCompanyFilter: true);
    final companies = _availableCompanies;
    final shortageCount = allSkus
        .where((s) => s.totalToBeBilledWithFree > s.liveStock + 0.0001)
        .length;
    final zeroCount = allSkus
        .where((s) => s.liveStock <= 0.0001 || s.totalToBeBilled <= 0)
        .length;
    final headerTitle =
        widget.titleOverride ??
        'SFA AUTO ORDER BILLING & LOAD SHEET  •  ${widget.firmName.toUpperCase()}';

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () {
          if (!_busy && mounted) Navigator.pop(context);
        },
      },
      child: Focus(
        autofocus: true,
        child: Dialog(
          insetPadding: const EdgeInsets.all(14),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1220, maxHeight: 810),
            child: Container(
              color: const Color(0xFFEAF0F6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Header Bar
                  Container(
                    color: const Color(0xFF1E3A5F),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 9,
                    ),
                    child: Row(
                      children: [
                        Icon(
                          widget.stockAllocationMode
                              ? Icons.tune_rounded
                              : Icons.local_shipping_rounded,
                          color: const Color(0xFFFDE68A),
                          size: 19,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            headerTitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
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
                          label:
                              '1. Outlets (${_selectedOrders.length}/${_orders.length})',
                        ),
                        const SizedBox(width: 6),
                        _stepBadge(
                          index: 1,
                          label: '2. Products (${allSkus.length} SKUs)',
                        ),
                        const SizedBox(width: 8),
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          icon: const Icon(Icons.close, color: Colors.white),
                          onPressed: _busy
                              ? null
                              : () => Navigator.pop(context),
                        ),
                      ],
                    ),
                  ),

                  // Controls, Sheet Toggles, Company Filters & Shortage Banner
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 6,
                    ),
                    decoration: const BoxDecoration(
                      color: Colors.white,
                      border: Border(
                        bottom: BorderSide(color: Color(0xFFCBD5E1)),
                      ),
                    ),
                    child: Wrap(
                      spacing: 10,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Checkbox(
                              value: _includeItemSheet,
                              visualDensity: VisualDensity.compact,
                              materialTapTargetSize:
                                  MaterialTapTargetSize.shrinkWrap,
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
                              materialTapTargetSize:
                                  MaterialTapTargetSize.shrinkWrap,
                              onChanged: (v) => setState(
                                () => _includeBillingSheet = v == true,
                              ),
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
                        if (companies.isNotEmpty) ...[
                          const Text(
                            '|  Companies:',
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF475569),
                            ),
                          ),
                          for (final comp in companies)
                            FilterChip(
                              key: ValueKey('alloc_company_tick_$comp'),
                              label: Text(
                                comp,
                                style: const TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              selected: !_excludedCompanies.contains(comp),
                              visualDensity: VisualDensity.compact,
                              materialTapTargetSize:
                                  MaterialTapTargetSize.shrinkWrap,
                              onSelected: (checked) {
                                setState(() {
                                  if (checked) {
                                    _excludedCompanies.remove(comp);
                                  } else {
                                    _excludedCompanies.add(comp);
                                  }
                                  final nextSkus = _buildSkuGroups();
                                  if (nextSkus.isNotEmpty &&
                                      !nextSkus.any(
                                        (s) => s.itemKey == _selectedSkuKey,
                                      )) {
                                    _selectedSkuKey = nextSkus.first.itemKey;
                                  }
                                });
                              },
                            ),
                        ],
                        if (shortageCount > 0)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0xFFFEF3C7),
                              borderRadius: BorderRadius.circular(4),
                              border: Border.all(
                                color: const Color(0xFFF59E0B),
                              ),
                            ),
                            child: Text(
                              '$shortageCount Shortage SKU(s) — Adjust Qty or Split below',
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
                              border: Border.all(
                                color: const Color(0xFFEF4444),
                              ),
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

                  // Two-Pane Body
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.all(10),
                      child: _step == 0
                          ? _buildOutletsView()
                          : _buildProductsView(provider, visibleSkus),
                    ),
                  ),

                  // Bottom Action Strip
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
                            label: 'Back to Outlets',
                            color: const Color(0xFF64748B),
                            icon: Icons.arrow_back_rounded,
                            onPressed: _busy
                                ? null
                                : () => setState(() => _step = 0),
                          ),
                        if (_step == 0)
                          _sfaActionButton(
                            key: const ValueKey('sfa_continue_products_btn'),
                            label: 'Continue to Product(s)',
                            color: const Color(0xFFD97706),
                            icon: Icons.arrow_forward_rounded,
                            onPressed: _busy
                                ? null
                                : () => setState(() => _step = 1),
                          ),
                        if (_step == 1)
                          _sfaActionButton(
                            key: const ValueKey('sfa_remove_zero_stock_btn'),
                            label: 'Remove Zero Stock',
                            color: const Color(0xFFDC2626),
                            icon: Icons.cleaning_services_rounded,
                            onPressed: _busy ? null : _removeZeroStockOrQty,
                          ),
                        _sfaActionButton(
                          key: const ValueKey('sfa_save_edits_btn'),
                          label: 'Save',
                          color: _hasUnsavedEdits
                              ? const Color(0xFF2563EB)
                              : const Color(0xFF64748B),
                          icon: Icons.save_rounded,
                          onPressed: (_busy || !_hasUnsavedEdits)
                              ? null
                              : () => _saveEditsInPlace(provider),
                        ),
                        _sfaActionButton(
                          key: const ValueKey('sfa_generate_load_sheet_btn'),
                          label: 'Generate Load Sheet (PDF)',
                          color: const Color(0xFF1E3A5F),
                          icon: Icons.print_rounded,
                          onPressed: (_busy || _hasUnsavedEdits)
                              ? null
                              : () => _generateLoadSheet(provider),
                        ),
                        _sfaActionButton(
                          key: const ValueKey('sfa_share_load_sheet_btn'),
                          label: 'Share Load Sheet (PDF)',
                          color: const Color(0xFF0F766E),
                          icon: Icons.share_rounded,
                          onPressed: (_busy || _hasUnsavedEdits)
                              ? null
                              : () => _generateLoadSheet(
                                  provider,
                                  shareOnly: true,
                                ),
                        ),
                        _sfaActionButton(
                          key: const ValueKey('sfa_continue_to_billing_btn'),
                          label: _busy
                              ? 'Converting...'
                              : (widget.stockAllocationMode
                                    ? 'Convert All (${_selectedOrders.length}) to Bills'
                                    : 'Continue to Billing (${_selectedOrders.length})'),
                          color: const Color(0xFF15803D),
                          icon: Icons.receipt_long_rounded,
                          onPressed: _busy
                              ? null
                              : () => _continueToBilling(provider),
                        ),
                        OutlinedButton(
                          key: const ValueKey('sfa_exit_btn'),
                          onPressed: _busy
                              ? null
                              : () => Navigator.pop(context),
                          child: const Text('Exit'),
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
  }) => ElevatedButton.icon(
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

  /// Renders a responsive, full-width, horizontally scrollable Excel/Tally
  /// table where headers and body cells share exact column widths and vertical borders.
  Widget _responsiveGrid({
    required List<_GridCol> cols,
    required Widget Function(List<double> colWidths) bodyBuilder,
  }) => Container(
    decoration: BoxDecoration(
      color: Colors.white,
      border: Border.all(color: const Color(0xFF94A3B8)),
    ),
    child: LayoutBuilder(
      builder: (context, constraints) {
        final sumMin = cols.fold<double>(0.0, (s, c) => s + c.minWidth);
        final tableWidth = math.max(constraints.maxWidth, sumMin);
        final extra = tableWidth - sumMin;
        final flexCount = cols.where((c) => c.expand).length;
        final extraPerFlex = flexCount > 0 ? extra / flexCount : 0.0;
        final colWidths = <double>[
          for (final c in cols)
            c.expand ? (c.minWidth + extraPerFlex) : c.minWidth,
        ];

        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: SizedBox(
            width: tableWidth,
            height: constraints.maxHeight,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _gridHeaderRow(cols: cols, widths: colWidths),
                Expanded(child: bodyBuilder(colWidths)),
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
        (_linesByOrder[activeOrder.id]?.values ?? const Iterable.empty())
            .where(
              (l) => !_excludedCompanies.contains(l.sourceItem.company.trim()),
            )
            .toList();

    const outletCols = <_GridCol>[
      _GridCol('OutletCode', 96),
      _GridCol('Outlet Name', 230, expand: true),
      _GridCol('Route', 135),
      _GridCol('BillType', 68, align: TextAlign.center),
      _GridCol('SKUs', 52, align: TextAlign.right),
      _GridCol('GrossAmt', 94, align: TextAlign.right),
      _GridCol('RODSAmt', 82, align: TextAlign.right),
      _GridCol('RTNAmt', 82, align: TextAlign.right),
      _GridCol('Create Bill', 88, align: TextAlign.center),
      _GridCol('Order #', 132),
    ];

    const outletLineCols = <_GridCol>[
      _GridCol('Sl', 40, align: TextAlign.center),
      _GridCol('SkuName', 250, expand: true),
      _GridCol('OrgQty', 68, align: TextAlign.right),
      _GridCol('Unit', 56, align: TextAlign.center),
      _GridCol('TobeBilledQty', 94, align: TextAlign.right),
      _GridCol('MRP', 74, align: TextAlign.right),
      _GridCol('Rate', 78, align: TextAlign.right),
      _GridCol('Damage', 72, align: TextAlign.center),
      _GridCol('Returns', 72, align: TextAlign.center),
      _GridCol('Disc%', 66, align: TextAlign.center),
      _GridCol('NetAmt', 90, align: TextAlign.right),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          flex: 5,
          child: _responsiveGrid(
            cols: outletCols,
            bodyBuilder: (widths) => ListView.builder(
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

                return InkWell(
                  key: ValueKey('sfa_outlet_row_${ord.id}'),
                  onTap: () => setState(() => _selectedOrderId = ord.id),
                  child: Container(
                    height: 32,
                    decoration: BoxDecoration(
                      color: isSelected
                          ? const Color(0xFFFEF3C7)
                          : (createBill
                                ? (i.isEven
                                      ? Colors.white
                                      : const Color(0xFFF8FAFC))
                                : const Color(0xFFF1F5F9)),
                      border: const Border(
                        bottom: BorderSide(color: Color(0xFFE2E8F0)),
                      ),
                    ),
                    child: Row(
                      children: [
                        _gridTextCell(
                          _shortOutletCode(ord.shopId),
                          widths[0],
                          height: 32,
                          bold: true,
                        ),
                        _gridTextCell(
                          MarathiSearchHelper.toProperEnglishName(
                            ord.shopName,
                          ).toUpperCase(),
                          widths[1],
                          height: 32,
                          bold: isSelected,
                        ),
                        _gridTextCell(
                          MarathiSearchHelper.toProperEnglishName(
                            ord.routeName,
                          ),
                          widths[2],
                          height: 32,
                        ),
                        _gridTextCell(
                          'CREDIT',
                          widths[3],
                          height: 32,
                          align: TextAlign.center,
                        ),
                        _gridTextCell(
                          '${lines.length}',
                          widths[4],
                          height: 32,
                          align: TextAlign.right,
                        ),
                        _gridTextCell(
                          _amtFmt.format(grossAmt),
                          widths[5],
                          height: 32,
                          align: TextAlign.right,
                          bold: true,
                        ),
                        _gridTextCell(
                          _amtFmt.format(discAmt),
                          widths[6],
                          height: 32,
                          align: TextAlign.right,
                        ),
                        _gridTextCell(
                          _amtFmt.format(rtnAmt),
                          widths[7],
                          height: 32,
                          align: TextAlign.right,
                        ),
                        _gridWidgetCell(
                          widths[8],
                          height: 32,
                          align: Alignment.center,
                          child: InkWell(
                            onTap: () => setState(() {
                              _createBillByOrderId[ord.id] = !createBill;
                            }),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                SizedBox(
                                  width: 22,
                                  height: 22,
                                  child: Checkbox(
                                    value: createBill,
                                    visualDensity: VisualDensity.compact,
                                    materialTapTargetSize:
                                        MaterialTapTargetSize.shrinkWrap,
                                    onChanged: (v) => setState(() {
                                      _createBillByOrderId[ord.id] = v == true;
                                    }),
                                  ),
                                ),
                                const SizedBox(width: 4),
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
                        _gridTextCell(
                          ord.orderNumber,
                          widths[9],
                          height: 32,
                          isLast: true,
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
          child: _responsiveGrid(
            cols: outletLineCols,
            bodyBuilder: (widths) => activeLines.isEmpty
                ? const Center(
                    child: Text(
                      'No items remaining in this outlet order.',
                      style: TextStyle(color: Color(0xFF64748B)),
                    ),
                  )
                : ListView.builder(
                    itemCount: activeLines.length,
                    itemBuilder: (_, idx) {
                      final line = activeLines[idx];
                      return Container(
                        height: 36,
                        decoration: BoxDecoration(
                          color: idx.isEven
                              ? Colors.white
                              : const Color(0xFFF8FAFC),
                          border: const Border(
                            bottom: BorderSide(color: Color(0xFFE2E8F0)),
                          ),
                        ),
                        child: Row(
                          children: [
                            _gridTextCell(
                              '${idx + 1}',
                              widths[0],
                              height: 36,
                              align: TextAlign.center,
                            ),
                            _gridTextCell(
                              line.displayName,
                              widths[1],
                              height: 36,
                              bold: true,
                            ),
                            _gridTextCell(
                              '${line.orgQty}',
                              widths[2],
                              height: 36,
                              align: TextAlign.right,
                            ),
                            _gridTextCell(
                              line.unit,
                              widths[3],
                              height: 36,
                              align: TextAlign.center,
                            ),
                            _gridWidgetCell(
                              widths[4],
                              height: 36,
                              child: _compactInput(
                                ctrl: line.qtyCtrl,
                                bold: true,
                                onChanged: (v) {
                                  setState(() {
                                    line.toBeBilledQty =
                                        (int.tryParse(v.trim()) ?? 0).clamp(
                                          0,
                                          1000000,
                                        );
                                    _hasUnsavedEdits = true;
                                  });
                                },
                              ),
                            ),
                            _gridWidgetCell(
                              widths[5],
                              height: 36,
                              child: _compactInput(
                                ctrl: line.mrpCtrl,
                                decimal: true,
                                onChanged: (v) => setState(() {
                                  line.mrp =
                                      double.tryParse(v.trim()) ?? line.mrp;
                                  _hasUnsavedEdits = true;
                                }),
                              ),
                            ),
                            _gridWidgetCell(
                              widths[6],
                              height: 36,
                              child: _compactInput(
                                ctrl: line.rateCtrl,
                                decimal: true,
                                onChanged: (v) => setState(() {
                                  line.rate =
                                      double.tryParse(v.trim()) ?? line.rate;
                                  _hasUnsavedEdits = true;
                                }),
                              ),
                            ),
                            _gridWidgetCell(
                              widths[7],
                              height: 36,
                              child: _compactInput(
                                ctrl: line.dmgCtrl,
                                onChanged: (v) => setState(() {
                                  _syncDamageOrReturns(
                                    line,
                                    dmg: int.tryParse(v.trim()) ?? 0,
                                  );
                                  _hasUnsavedEdits = true;
                                }),
                              ),
                            ),
                            _gridWidgetCell(
                              widths[8],
                              height: 36,
                              child: _compactInput(
                                ctrl: line.retCtrl,
                                onChanged: (v) => setState(() {
                                  _syncDamageOrReturns(
                                    line,
                                    ret: int.tryParse(v.trim()) ?? 0,
                                  );
                                  _hasUnsavedEdits = true;
                                }),
                              ),
                            ),
                            _gridWidgetCell(
                              widths[9],
                              height: 36,
                              child: _compactInput(
                                ctrl: line.discCtrl,
                                decimal: true,
                                onChanged: (v) => setState(() {
                                  line.discPercent =
                                      (double.tryParse(v.trim()) ?? 0.0).clamp(
                                        0.0,
                                        100.0,
                                      );
                                  _hasUnsavedEdits = true;
                                }),
                              ),
                            ),
                            _gridTextCell(
                              _amtFmt.format(line.netAmount),
                              widths[10],
                              height: 36,
                              align: TextAlign.right,
                              bold: true,
                              isLast: true,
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

    const skuCols = <_GridCol>[
      _GridCol('SkuCode', 90),
      _GridCol('SkuName', 270, expand: true),
      _GridCol('MRP', 72, align: TextAlign.right),
      _GridCol('Rate', 76, align: TextAlign.right),
      _GridCol('OrderQty', 82, align: TextAlign.right),
      _GridCol('LiveStk', 74, align: TextAlign.right),
      _GridCol('Set Stock', 136, align: TextAlign.center),
      _GridCol('CS / UT', 102, align: TextAlign.right),
    ];

    const skuOutletCols = <_GridCol>[
      _GridCol('Sl', 40, align: TextAlign.center),
      _GridCol('OutletCode', 90),
      _GridCol('Outlet', 220, expand: true),
      _GridCol('Order #', 132),
      _GridCol('MRP', 70, align: TextAlign.right),
      _GridCol('Rate', 74, align: TextAlign.right),
      _GridCol('OrderQty', 86, align: TextAlign.right),
      _GridCol('Damage', 72, align: TextAlign.center),
      _GridCol('Returns', 72, align: TextAlign.center),
      _GridCol('OrgQty', 68, align: TextAlign.right),
      _GridCol('Unit', 56, align: TextAlign.center),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          flex: 5,
          child: _responsiveGrid(
            cols: skuCols,
            bodyBuilder: (widths) => skuGroups.isEmpty
                ? const Center(
                    child: Text(
                      'No SKUs left in selected filter/orders.',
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
                          sku.totalToBeBilledWithFree > sku.liveStock + 0.0001;
                      final isZero = sku.liveStock <= 0.0001;
                      final stockCtrl = _skuStockCtrls[sku.itemKey];

                      return InkWell(
                        key: ValueKey('sfa_sku_row_${sku.itemKey}'),
                        onTap: () =>
                            setState(() => _selectedSkuKey = sku.itemKey),
                        child: Container(
                          height: 36,
                          decoration: BoxDecoration(
                            color: isSelected
                                ? const Color(0xFFFEF3C7)
                                : (isZero
                                      ? const Color(0xFFFEF2F2)
                                      : (isShort
                                            ? const Color(0xFFFFFBEB)
                                            : (idx.isEven
                                                  ? Colors.white
                                                  : const Color(0xFFF8FAFC)))),
                            border: const Border(
                              bottom: BorderSide(color: Color(0xFFE2E8F0)),
                            ),
                          ),
                          child: Row(
                            children: [
                              _gridTextCell(
                                sku.skuCode,
                                widths[0],
                                height: 36,
                                color: const Color(0xFF475569),
                              ),
                              _gridTextCell(
                                sku.displayName,
                                widths[1],
                                height: 36,
                                bold: isSelected,
                              ),
                              _gridTextCell(
                                _amtFmt.format(sku.mrp),
                                widths[2],
                                height: 36,
                                align: TextAlign.right,
                              ),
                              _gridTextCell(
                                _amtFmt.format(sku.rate),
                                widths[3],
                                height: 36,
                                align: TextAlign.right,
                              ),
                              _gridTextCell(
                                sku.totalFreeQty > 0
                                    ? '${sku.totalToBeBilled} (+${sku.totalFreeQty} Free)'
                                    : '${sku.totalToBeBilled}',
                                widths[4],
                                height: 36,
                                align: TextAlign.right,
                                bold: true,
                                color: isShort
                                    ? const Color(0xFFB91C1C)
                                    : const Color(0xFF0F172A),
                              ),
                              _gridTextCell(
                                '${sku.liveStock.toInt()}',
                                widths[5],
                                height: 36,
                                align: TextAlign.right,
                                bold: true,
                                color: isZero
                                    ? const Color(0xFFB91C1C)
                                    : const Color(0xFF15803D),
                              ),
                              _gridWidgetCell(
                                widths[6],
                                height: 36,
                                align: Alignment.center,
                                child: Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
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
                                    const SizedBox(width: 5),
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
                                          horizontal: 7,
                                          vertical: 4,
                                        ),
                                        decoration: BoxDecoration(
                                          color: const Color(0xFF1E3A5F),
                                          borderRadius: BorderRadius.circular(
                                            3,
                                          ),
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
                              _gridTextCell(
                                sku.cartons > 0
                                    ? '${sku.cartons} CS, ${sku.loose} UT'
                                    : '${sku.loose} UT',
                                widths[7],
                                height: 36,
                                align: TextAlign.right,
                                isLast: true,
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
                    : 'Order Details  •  ${activeSku.displayName}  (Ordered: ${activeSku.totalToBeBilled} / Org: ${activeSku.totalOrgQty} / Live Stock: ${activeSku.liveStock.toInt()})',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w900,
                  color: Color(0xFF0F172A),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Expanded(
          flex: 5,
          child: _responsiveGrid(
            cols: skuOutletCols,
            bodyBuilder: (widths) => activeSku == null
                ? const Center(child: Text('Select a SKU above.'))
                : ListView.builder(
                    itemCount: activeSku.lines.length,
                    itemBuilder: (_, idx) {
                      final line = activeSku.lines[idx];
                      return Container(
                        height: 36,
                        decoration: BoxDecoration(
                          color: idx.isEven
                              ? Colors.white
                              : const Color(0xFFF8FAFC),
                          border: const Border(
                            bottom: BorderSide(color: Color(0xFFE2E8F0)),
                          ),
                        ),
                        child: Row(
                          children: [
                            _gridTextCell(
                              '${idx + 1}',
                              widths[0],
                              height: 36,
                              align: TextAlign.center,
                            ),
                            _gridTextCell(
                              _shortOutletCode(line.order.shopId),
                              widths[1],
                              height: 36,
                              color: const Color(0xFF475569),
                            ),
                            _gridTextCell(
                              MarathiSearchHelper.toProperEnglishName(
                                line.order.shopName,
                              ).toUpperCase(),
                              widths[2],
                              height: 36,
                              bold: true,
                            ),
                            _gridTextCell(
                              line.order.orderNumber,
                              widths[3],
                              height: 36,
                            ),
                            _gridWidgetCell(
                              widths[4],
                              height: 36,
                              child: _compactInput(
                                ctrl: line.mrpCtrl,
                                decimal: true,
                                onChanged: (v) => setState(() {
                                  line.mrp =
                                      double.tryParse(v.trim()) ?? line.mrp;
                                  _hasUnsavedEdits = true;
                                }),
                              ),
                            ),
                            _gridWidgetCell(
                              widths[5],
                              height: 36,
                              child: _compactInput(
                                ctrl: line.rateCtrl,
                                decimal: true,
                                onChanged: (v) => setState(() {
                                  line.rate =
                                      double.tryParse(v.trim()) ?? line.rate;
                                  _hasUnsavedEdits = true;
                                }),
                              ),
                            ),
                            _gridWidgetCell(
                              widths[6],
                              height: 36,
                              child: _compactInput(
                                fieldKey: ValueKey(
                                  'sfa_sku_qty_input_${line.order.id}__${activeSku.itemKey}',
                                ),
                                ctrl: line.qtyCtrl,
                                bold: true,
                                onChanged: (v) {
                                  setState(() {
                                    line.toBeBilledQty =
                                        (int.tryParse(v.trim()) ?? 0).clamp(
                                          0,
                                          1000000,
                                        );
                                    _hasUnsavedEdits = true;
                                  });
                                },
                              ),
                            ),
                            _gridWidgetCell(
                              widths[7],
                              height: 36,
                              child: _compactInput(
                                ctrl: line.dmgCtrl,
                                onChanged: (v) => setState(() {
                                  _syncDamageOrReturns(
                                    line,
                                    dmg: int.tryParse(v.trim()) ?? 0,
                                  );
                                  _hasUnsavedEdits = true;
                                }),
                              ),
                            ),
                            _gridWidgetCell(
                              widths[8],
                              height: 36,
                              child: _compactInput(
                                ctrl: line.retCtrl,
                                onChanged: (v) => setState(() {
                                  _syncDamageOrReturns(
                                    line,
                                    ret: int.tryParse(v.trim()) ?? 0,
                                  );
                                  _hasUnsavedEdits = true;
                                }),
                              ),
                            ),
                            _gridTextCell(
                              '${line.orgQty}',
                              widths[9],
                              height: 36,
                              align: TextAlign.right,
                              bold: true,
                            ),
                            _gridTextCell(
                              line.unit,
                              widths[10],
                              height: 36,
                              align: TextAlign.center,
                              isLast: true,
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

  Widget _gridHeaderRow({
    required List<_GridCol> cols,
    required List<double> widths,
  }) => Container(
    height: 30,
    decoration: const BoxDecoration(
      color: Color(0xFFE9D5FF),
      border: Border(bottom: BorderSide(color: Color(0xFF94A3B8))),
    ),
    child: Row(
      children: [
        for (int i = 0; i < cols.length; i++)
          Container(
            width: widths[i],
            height: 30,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            alignment: cols[i].align == TextAlign.right
                ? Alignment.centerRight
                : (cols[i].align == TextAlign.center
                      ? Alignment.center
                      : Alignment.centerLeft),
            decoration: i == cols.length - 1
                ? null
                : const BoxDecoration(
                    border: Border(right: BorderSide(color: Color(0xFFC4B5FD))),
                  ),
            child: Text(
              cols[i].label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: cols[i].align,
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

  Widget _gridTextCell(
    String text,
    double width, {
    required double height,
    bool bold = false,
    TextAlign align = TextAlign.left,
    Color color = const Color(0xFF0F172A),
    bool isLast = false,
  }) => Container(
    width: width,
    height: height,
    padding: const EdgeInsets.symmetric(horizontal: 8),
    alignment: align == TextAlign.right
        ? Alignment.centerRight
        : (align == TextAlign.center ? Alignment.center : Alignment.centerLeft),
    decoration: isLast
        ? null
        : const BoxDecoration(
            border: Border(right: BorderSide(color: Color(0xFFE2E8F0))),
          ),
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

  Widget _gridWidgetCell(
    double width, {
    required double height,
    required Widget child,
    Alignment align = Alignment.centerRight,
    bool isLast = false,
  }) => Container(
    width: width,
    height: height,
    padding: const EdgeInsets.symmetric(horizontal: 6),
    alignment: align,
    decoration: isLast
        ? null
        : const BoxDecoration(
            border: Border(right: BorderSide(color: Color(0xFFE2E8F0))),
          ),
    child: child,
  );

  Widget _compactInput({
    Key? fieldKey,
    required TextEditingController ctrl,
    bool decimal = false,
    bool bold = false,
    required ValueChanged<String> onChanged,
  }) => SizedBox(
    height: 26,
    child: TextField(
      key: fieldKey,
      controller: ctrl,
      keyboardType: decimal
          ? const TextInputType.numberWithOptions(decimal: true)
          : TextInputType.number,
      inputFormatters: decimal
          ? null
          : [FilteringTextInputFormatter.digitsOnly],
      textAlign: TextAlign.right,
      style: TextStyle(
        fontSize: 11.5,
        fontWeight: bold ? FontWeight.w800 : FontWeight.w600,
      ),
      decoration: const InputDecoration(
        isDense: true,
        contentPadding: EdgeInsets.symmetric(horizontal: 5, vertical: 4),
        filled: true,
        fillColor: Colors.white,
        border: OutlineInputBorder(),
      ),
      onChanged: onChanged,
    ),
  );
}
