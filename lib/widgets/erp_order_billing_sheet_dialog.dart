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
import 'load_sheet_product_picker.dart';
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
  final List<SalesBillModel> updatedBills;
  final List<SalesBillModel> generatedBills;
  final bool printLoadSheetNow;
  final bool shareLoadSheetNow;
  final bool includeItemSheet;
  final bool includeBillingSheet;

  const ErpLoadSheetDialogResult({
    this.updatedOrders = const [],
    this.updatedBills = const [],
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
  final List<SalesBillModel> bills;
  final int initialStep;
  final String? titleOverride;
  final bool stockAllocationMode;

  const ErpOrderBillingSheetDialog({
    super.key,
    required this.firmName,
    this.orders = const [],
    this.bills = const [],
    this.initialStep = 0,
    this.titleOverride,
    this.stockAllocationMode = false,
  });

  static Future<ErpLoadSheetDialogResult?> show(
    BuildContext context, {
    required String firmName,
    List<SalesOrderModel> orders = const [],
    List<SalesBillModel> bills = const [],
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
        bills: bills,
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
  bool userOverrodeDisc;
  bool userEditedRate = false;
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
    this.userOverrodeDisc = false,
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
  final String? catalogProductId;
  final String? catalogVariantLabel;
  final bool hasCatalogTarget;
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
    this.catalogProductId,
    this.catalogVariantLabel,
    this.hasCatalogTarget = false,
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
    if (!hasCatalogTarget || catalogProductId == null) return 0;
    final prod = OrderCatalogService.findProductById(catalogProductId!);
    final effVariant = prod != null && prod.hasVariants
        ? OrderCatalogService.findLiveVariant(
            prod,
            catalogVariantLabel,
            fallbackToFirst: (catalogVariantLabel ?? '').trim().isEmpty,
          )
        : null;
    final res = prod != null
        ? (prod.hasVariants ? prod.resolveVariant(effVariant) : prod)
        : null;
    final scheme = res?.scheme ?? '';
    final targetId = catalogProductId!;
    final targetVar = effVariant?.label ?? catalogVariantLabel;
    final sameItem = !FreeQuantityScheme.isCrossProductScheme(
      paidProductId: targetId,
      paidVariantLabel: targetVar,
      freeProductId: res?.freeProductId,
      freeVariantLabel: res?.freeVariantLabel,
    );
    if (!sameItem || scheme.isEmpty) return 0;
    if (lines.any((l) => l.sourceItem.isFreeGift)) return 0;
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
  double heldByBills = 0.0;
  double get effectiveStock => liveStock + heldByBills;
  int get cartons => unitsPerCase > 1 ? (totalToBeBilled ~/ unitsPerCase) : 0;
  int get loose =>
      unitsPerCase > 1 ? (totalToBeBilled % unitsPerCase) : totalToBeBilled;
}

class _ErpOrderBillingSheetDialogState
    extends State<ErpOrderBillingSheetDialog> {
  static final _amtFmt = NumberFormat('#,##,##0.00', 'en_IN');

  late int _step; // 0 = Outlets, 1 = Products (SKU-wise)
  late List<SalesOrderModel> _orders;
  final Map<String, SalesBillModel> _billsById = {};
  final Map<String, ErpBillLineItem> _billItemsByKey = {};
  final Map<String, bool> _createBillByOrderId = {};
  final Map<String, Map<String, _MutableLineState>> _linesByOrder = {};
  final Map<String, List<OrderItem>> _syntheticComboItemsByOrder = {};
  final Map<String, TextEditingController> _skuStockCtrls = {};
  final Set<String> _removedLineKeys = {}; // "$orderId::$itemKey"
  final Set<String> _excludedCompanies = {};

  bool get _isBillMode => _billsById.isNotEmpty;

  static SalesOrderModel _wrapBillAsOrder(SalesBillModel b) => SalesOrderModel(
    id: b.id,
    orderNumber: b.billNumber,
    shopId: b.shopId,
    shopName: b.shopName,
    shopMobile: b.shopMobile,
    routeId: b.routeId,
    routeName: b.routeName,
    salesmanName: b.salesmanName,
    firm: b.firm,
    orderDate: b.billDate,
    status: b.status,
    totalAmount: b.grandTotal,
    totalQuantity: b.totalUnits,
    items: [
      for (final it in b.items)
        OrderItem(
          productId: it.productId,
          productName: it.productName,
          company: it.company,
          category: it.category,
          subcategory: it.subcategory,
          packing: it.packing,
          rate: it.rate,
          gstPercent: it.gstPercent,
          discountPercent: it.discountPercent,
          quantity: it.totalUnits,
          unit: it.unit,
          cases: it.cases,
          units: it.units,
          unitsPerCase: it.safeUnitsPerCase,
          variantLabel: it.variantLabel,
          isFreeGift: it.isSchemeFree,
          customRateLock: true,
        ),
    ],
  );

  int _dialogDataRev = 0;
  int _cachedRev = -1;
  int _cachedCatalogRev = -1;
  List<_SkuGroup>? _cachedAllSkus;
  Map<String, ({int totalQty, String summary})>? _cachedComboOffers;

  String? _selectedOrderId;
  String? _selectedSkuKey;
  final Set<String> _replacedBillIds = {};
  bool _busy = false;
  bool _hasUnsavedEdits = false;
  bool _includeItemSheet = true;
  bool _includeBillingSheet = true;

  void _invalidateSkuCache() {
    _dialogDataRev++;
    _cachedAllSkus = null;
    _cachedComboOffers = null;
  }

  ({
    CatalogProduct? product,
    ProductPackVariant? variant,
    bool hasCatalogTarget,
    double liveStock,
  })
  _resolveStockForOrderItem(SalesOrderModel ord, OrderItem it) {
    final resolved = OrderCatalogService.resolveOrderItemTarget(
      it,
      firm: ord.firm,
    );
    final double stk;
    if (resolved.hasCatalogTarget && resolved.product != null) {
      stk = OrderCatalogService.getLiveStock(
        resolved.product!.id,
        variantLabel: resolved.variant?.label ?? it.variantLabel,
        includeOrderReservations: false,
      );
    } else {
      stk = OrderCatalogService.getLegacyOrderStock(
        it.productId,
        variantLabel: it.variantLabel,
      );
    }
    return (
      product: resolved.product,
      variant: resolved.variant,
      hasCatalogTarget: resolved.hasCatalogTarget,
      liveStock: stk,
    );
  }

  @override
  void initState() {
    super.initState();
    _step = widget.initialStep.clamp(0, 1);
    if (widget.bills.isNotEmpty) {
      for (final b in widget.bills) {
        _billsById[b.id] = b;
      }
      _orders = widget.bills.map(_wrapBillAsOrder).toList(growable: false);
    } else {
      _orders = List<SalesOrderModel>.from(widget.orders);
    }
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
    _billItemsByKey.clear();
    _syntheticComboItemsByOrder.clear();
    _skuStockCtrls.clear();

    for (final ord in _orders) {
      _createBillByOrderId.putIfAbsent(ord.id, () => true);
      final map = <String, _MutableLineState>{};
      final origBill = _billsById[ord.id];
      final missingCombos = origBill != null
          ? const <OrderItem>[]
          : OrderCatalogService.expandMissingComboChildrenForOrder(ord);
      if (missingCombos.isNotEmpty) {
        _syntheticComboItemsByOrder[ord.id] = missingCombos;
      }
      final effectiveItems = missingCombos.isEmpty
          ? ord.items
          : <OrderItem>[...ord.items, ...missingCombos];
      for (int idx = 0; idx < effectiveItems.length; idx++) {
        final it = effectiveItems[idx];
        final baseKey = it.cartKey;
        final key = (origBill != null && map.containsKey(baseKey))
            ? '$baseKey::idx::$idx'
            : baseKey;
        final stockKey = it.baseCartKey;
        if (_removedLineKeys.contains('${ord.id}::$key')) continue;
        final origBillItem = (origBill != null && idx < origBill.items.length)
            ? origBill.items[idx]
            : null;
        if (origBillItem != null) {
          _billItemsByKey['${ord.id}::$key'] = origBillItem;
        }
        final resolved = _resolveStockForOrderItem(ord, it);
        final prod = resolved.product;
        final effPid = prod?.id ?? it.productId;
        final effVarLabel = resolved.variant?.label ?? it.variantLabel;
        final pricing = resolved.hasCatalogTarget
            ? OrderCatalogService.getLivePricing(
                effPid,
                variantLabel: effVarLabel,
              )
            : (
                rate: 0.0,
                purchaseRate: 0.0,
                mrp: 0.0,
                gstPercent: it.gstPercent,
                hsnCode: '',
                unitsPerCase: it.unitsPerCase > 0 ? it.unitsPerCase : 24,
                unit: it.unit,
              );
        final resolvedMrp = origBillItem != null
            ? (origBillItem.mrp > 0
                  ? origBillItem.mrp
                  : (pricing.mrp > 0 ? pricing.mrp : (prod?.mrp ?? 0.0)))
            : (pricing.mrp > 0
                  ? pricing.mrp
                  : (resolved.hasCatalogTarget ? (prod?.mrp ?? 0.0) : 0.0));
        final catalogRate = pricing.rate > 0
            ? pricing.rate
            : pricing.purchaseRate;
        final useLiveCatalogRate =
            origBillItem == null &&
            !it.isFreeGift &&
            resolved.hasCatalogTarget &&
            !it.customRateLock &&
            it.gheeMarginPerKg <= 0 &&
            catalogRate > 0;
        final resolvedRate = origBillItem != null
            ? (origBillItem.isSchemeFree ? 0.0 : origBillItem.rate)
            : (it.isFreeGift
                  ? 0.0
                  : (useLiveCatalogRate
                        ? catalogRate
                        : (it.rate > 0 ? it.rate : catalogRate)));
        final resolvedGst = origBillItem != null
            ? (origBillItem.isSchemeFree ? 0.0 : origBillItem.gstPercent)
            : (it.isFreeGift
                  ? 0.0
                  : (resolved.hasCatalogTarget
                        ? pricing.gstPercent
                        : (pricing.gstPercent > 0
                              ? pricing.gstPercent
                              : it.gstPercent)));
        final upc = origBillItem != null
            ? origBillItem.safeUnitsPerCase
            : (it.unitsPerCase > 0 ? it.unitsPerCase : pricing.unitsPerCase);
        final liveStk = resolved.liveStock;

        final initialDisc = origBillItem != null
            ? (origBillItem.isSchemeFree ? 0.0 : origBillItem.discountPercent)
            : (it.isFreeGift
                  ? 0.0
                  : (it.schemePerCase > 0
                        ? OrderItem.discountPercentForCaseScheme(
                            schemePerCase: it.schemePerCase,
                            rate: resolvedRate,
                            gstPercent: resolvedGst,
                            unitsPerCase: upc,
                          )
                        : (it.discountPercent > 0.0001
                              ? it.discountPercent
                              : _resolveLineAutoDisc(
                                  ord,
                                  it,
                                  it.totalUnits,
                                  upc,
                                  fallbackCompany: prod?.company,
                                ))));

        map[key] = _MutableLineState(
          order: ord,
          sourceItem: it,
          itemKey: key,
          orgQty: it.totalUnits,
          toBeBilledQty: it.totalUnits,
          mrp: resolvedMrp,
          rate: resolvedRate,
          discPercent: initialDisc,
          userOverrodeDisc: origBillItem != null || it.discountPercent > 0.0001,
          gstPercent: resolvedGst,
          unitsPerCase: upc,
          unit: it.unit.toUpperCase(),
        );
        _skuStockCtrls.putIfAbsent(
          stockKey,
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
    _invalidateSkuCache();
    final skus = _getAllSkuGroups();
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

  List<_SkuGroup> _getAllSkuGroups() {
    final catRev = OrderCatalogService.catalogRevision;
    if (_cachedAllSkus != null &&
        _cachedRev == _dialogDataRev &&
        _cachedCatalogRev == catRev) {
      return _cachedAllSkus!;
    }
    final map = <String, _SkuGroup>{};
    for (final ord in _selectedOrders) {
      final lineMap = _linesByOrder[ord.id];
      if (lineMap == null) continue;
      for (final l in lineMap.values) {
        final stkKey = l.sourceItem.baseCartKey;
        final existing = map[stkKey];
        if (existing != null) {
          existing.lines.add(l);
          continue;
        }
        final resolved = _resolveStockForOrderItem(ord, l.sourceItem);
        final prod = resolved.product;
        final heldForSku = _isBillMode ? _heldBillUnitsForBaseKey(stkKey) : 0.0;
        map[stkKey] =
            _SkuGroup(
                itemKey: stkKey,
                productId: l.sourceItem.productId,
                variantLabel: l.sourceItem.variantLabel,
                catalogProductId: prod?.id,
                catalogVariantLabel:
                    resolved.variant?.label ?? l.sourceItem.variantLabel,
                hasCatalogTarget: resolved.hasCatalogTarget,
                displayName: l.displayName,
                skuCode: _resolveSkuCode(l.sourceItem, prod),
                company: l.sourceItem.company,
                unit: l.unit,
                unitsPerCase: l.unitsPerCase,
                mrp: l.mrp,
                rate: l.rate,
                liveStock: resolved.liveStock,
              )
              ..heldByBills = heldForSku
              ..lines.add(l);
      }
    }
    final list = map.values.toList()
      ..sort((a, b) {
        final aShort = a.totalToBeBilled > a.effectiveStock ? 0 : 1;
        final bShort = b.totalToBeBilled > b.effectiveStock ? 0 : 1;
        if (aShort != bShort) return aShort.compareTo(bShort);
        return a.displayName.toLowerCase().compareTo(
          b.displayName.toLowerCase(),
        );
      });
    _cachedAllSkus = list;
    _cachedRev = _dialogDataRev;
    _cachedCatalogRev = catRev;
    _cachedComboOffers = _computeComboOfferMap(list);
    return list;
  }

  List<_SkuGroup> _buildSkuGroups({bool applyCompanyFilter = true}) {
    final all = _getAllSkuGroups();
    if (!applyCompanyFilter || _excludedCompanies.isEmpty) return all;
    return all
        .where((s) => !_excludedCompanies.contains(s.company.trim()))
        .toList(growable: false);
  }

  Map<String, ({int totalQty, String summary})> _computeComboOfferMap(
    List<_SkuGroup> skus,
  ) {
    final result = <String, ({int totalQty, String summary})>{};
    for (final sku in skus) {
      final qtyByName = <String, int>{};
      var total = 0;
      for (final parentLine in sku.lines) {
        final pCombo = parentLine.sourceItem.comboParentKey;
        if (pCombo != null && pCombo.trim().isNotEmpty) continue;
        final map = _linesByOrder[parentLine.order.id];
        if (map == null) continue;
        final parentKey = parentLine.sourceItem.baseCartKey;
        for (final childLine in map.values) {
          if (childLine.sourceItem.comboParentKey?.trim() != parentKey) {
            continue;
          }
          if (childLine.toBeBilledQty <= 0) continue;
          final label =
              '${childLine.displayName}${childLine.sourceItem.isFreeGift ? " (FREE)" : ""}';
          qtyByName[label] = (qtyByName[label] ?? 0) + childLine.toBeBilledQty;
          total += childLine.toBeBilledQty;
        }
      }
      result[sku.itemKey] = (
        totalQty: total,
        summary: qtyByName.entries
            .map((e) => '+${e.value} ${e.key}')
            .join(', '),
      );
    }
    return result;
  }

  ({int totalQty, String summary}) _comboOfferForSku(_SkuGroup sku) {
    final cached = _cachedComboOffers;
    if (cached != null && cached.containsKey(sku.itemKey)) {
      return cached[sku.itemKey]!;
    }
    final map = _computeComboOfferMap([sku]);
    return map[sku.itemKey] ?? (totalQty: 0, summary: '');
  }

  Future<void> _handleSetStock(
    _SkuGroup sku,
    CollectionProvider provider,
    String rawText,
  ) async {
    final trimmed = rawText.trim();
    final parsed = trimmed.isEmpty ? sku.liveStock : double.tryParse(trimmed);
    if (parsed == null) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Enter a valid stock number for ${sku.displayName}.'),
        ),
      );
      return;
    }
    final safeStock = parsed < 0 ? 0.0 : parsed;
    final ctrl = _skuStockCtrls[sku.itemKey];
    if (ctrl != null) {
      final str = '${safeStock.toInt()}';
      if (ctrl.text != str) ctrl.text = str;
    }
    if (sku.hasCatalogTarget && sku.catalogProductId != null) {
      await provider.adjustProductVariantStock(
        productId: sku.catalogProductId!,
        variantLabel: sku.catalogVariantLabel,
        newStockUnits: safeStock,
      );
    } else {
      await provider.setLegacyOrderAllocationStock(
        productId: sku.productId,
        variantLabel: sku.variantLabel,
        newStockUnits: safeStock,
      );
    }
    _invalidateSkuCache();
    if (!mounted) return;
    setState(() {});
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 2),
          backgroundColor: const Color(0xFF15803D),
          content: Text(
            sku.hasCatalogTarget
                ? 'Stock set: ${sku.displayName} → ${safeStock.toInt()} UT'
                : 'Stock set for billing: ${sku.displayName} → ${safeStock.toInt()} UT',
          ),
        ),
      );
  }

  double _resolveLineAutoDisc(
    SalesOrderModel ord,
    OrderItem it,
    int totalUnits,
    int upc, {
    String? fallbackCompany,
  }) {
    final safeUpc = upc > 0 ? upc : 1;
    final cases = safeUpc > 1 ? (totalUnits ~/ safeUpc) : 0;
    final units = safeUpc > 1 ? (totalUnits % safeUpc) : totalUnits;
    return OrderCatalogService.resolveEffectiveSchemePercent(
      firm: ord.firm,
      company: it.company.isNotEmpty ? it.company : (fallbackCompany ?? ''),
      productId: it.productId,
      variantLabel: it.variantLabel,
      cases: cases,
      units: units,
      unitsPerCase: safeUpc,
    );
  }

  void _refreshAutoDiscForLine(_MutableLineState line) {
    if (line.userOverrodeDisc || line.sourceItem.isFreeGift) return;
    final prod = OrderCatalogService.findProductById(line.sourceItem.productId);
    final nextDisc = _resolveLineAutoDisc(
      line.order,
      line.sourceItem,
      line.toBeBilledQty,
      line.unitsPerCase,
      fallbackCompany: prod?.company,
    );
    line.discPercent = nextDisc;
    final str = _MutableLineState._fmtNum(nextDisc);
    if (line.discCtrl.text != str) {
      line.discCtrl.value = TextEditingValue(
        text: str,
        selection: TextSelection.collapsed(offset: str.length),
      );
    }
  }

  void _syncComboChildrenForParentLine(_MutableLineState parentLine) {
    if (_isBillMode) return;
    final pCombo = parentLine.sourceItem.comboParentKey;
    if (pCombo != null && pCombo.trim().isNotEmpty) return;
    final map = _linesByOrder[parentLine.order.id];
    if (map == null) return;
    final parentBaseKey = parentLine.sourceItem.baseCartKey;
    final linked = map.values
        .where((l) => l.sourceItem.comboParentKey?.trim() == parentBaseKey)
        .toList();
    if (linked.isEmpty) return;

    final rules = OrderCatalogService.findComboRulesFor(
      firm: parentLine.order.firm,
      parentProductId: parentLine.sourceItem.productId,
      parentVariantLabel: parentLine.sourceItem.variantLabel,
    );
    if (rules.isEmpty) return;

    final expectedByChildBase = <String, int>{};
    final quantities = OrderCatalogService.comboQuantityForOrderItem(
      parentLine.order,
      parentLine.sourceItem,
      parentLine.toBeBilledQty,
    );
    if (parentLine.toBeBilledQty > 0) {
      for (final rule in rules) {
        for (final g in rule.computeGrants(
          parentTotalUnits: parentLine.toBeBilledQty,
          parentUnitsPerCase: parentLine.unitsPerCase,
          parentCases: quantities.cases,
          parentLooseUnits: quantities.units,
          parentPcsPerPatti: parentLine.sourceItem.pcsPerPatti,
          lookupProduct: OrderCatalogService.findProductById,
        )) {
          final ck = OrderItem.cartKeyFor(
            g.child.childProductId,
            g.childVariant?.label ?? g.child.childVariantLabel,
          );
          expectedByChildBase[ck] =
              (expectedByChildBase[ck] ?? 0) + g.totalUnits;
        }
      }
    }

    for (final childLine in linked) {
      final nextQty =
          expectedByChildBase[childLine.sourceItem.baseCartKey] ?? 0;
      childLine.toBeBilledQty = nextQty;
      final str = '$nextQty';
      if (childLine.qtyCtrl.text != str) {
        childLine.qtyCtrl.value = TextEditingValue(
          text: str,
          selection: TextSelection.collapsed(offset: str.length),
        );
      }
      _refreshAutoDiscForLine(childLine);
    }
  }

  /// Checks whether the precomputed combo cache exists or computes for [sku].
  ({int totalQty, String summary}) _lookupComboOfferForSku(_SkuGroup sku) =>
      _comboOfferForSku(sku);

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
    _refreshAutoDiscForLine(line);
    _syncComboChildrenForParentLine(line);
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

  Future<void> _replaceSku(_SkuGroup sku) async {
    if (_busy) return;
    final targets = List<_MutableLineState>.of(sku.lines);
    // Offers are tied to their parent product, not interchangeable paid SKUs.
    if (targets.any(
      (line) =>
          line.sourceItem.isFreeGift ||
          (line.sourceItem.comboParentKey?.isNotEmpty ?? false),
    )) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'This is an offer item. Change its main product to update the offer.',
          ),
        ),
      );
      return;
    }
    String? validate(LoadSheetProductChoice choice) {
      if (choice.product.firm.trim().toLowerCase() !=
          widget.firmName.trim().toLowerCase()) {
        return 'Choose a product from ${widget.firmName}.';
      }
      if (_isBillMode &&
          (targets.any(
                (line) => _billsById[line.order.id]!.items.any(
                  (item) =>
                      item.isSchemeFree ||
                      FreeQuantityScheme.parse(item.schemeOffer) != null,
                ),
              ) ||
              FreeQuantityScheme.parse(
                    choice.product.resolveVariant(choice.variant).scheme,
                  ) !=
                  null ||
              OrderCatalogService.findComboRulesFor(
                firm: widget.firmName,
                parentProductId: choice.product.id,
                parentVariantLabel: choice.variant?.label,
              ).isNotEmpty)) {
        return 'This saved bill involves a free-item offer. Change the product in the invoice editor so its free items are updated together.';
      }
      final baseKey = OrderItem.cartKeyFor(
        choice.product.id,
        choice.variant?.label,
      );
      if (baseKey == sku.itemKey) return 'Choose a different product.';
      for (final line in targets) {
        final otherLines = _linesByOrder[line.order.id]!.values;
        if (otherLines.any(
          (other) =>
              !targets.contains(other) &&
              other.sourceItem.baseCartKey == baseKey,
        )) {
          return 'This product is already in ${line.order.shopName}. '
              'Edit that existing row or choose another product.';
        }
      }
      return null;
    }

    final choice = await showDialog<LoadSheetProductChoice>(
      context: context,
      builder: (_) => LoadSheetProductPicker(
        firm: widget.firmName,
        currentName: sku.displayName,
        outletCount: targets.map((line) => line.order.id).toSet().length,
        validate: validate,
      ),
    );
    if (choice == null || !mounted || validate(choice) != null) return;
    final product = choice.product;
    final effective = product.resolveVariant(choice.variant);
    final pricing = OrderCatalogService.getLivePricing(
      product.id,
      variantLabel: choice.variant?.label,
    );
    final upc = pricing.unitsPerCase > 0 ? pricing.unitsPerCase : 1;
    final rate = pricing.rate > 0 ? pricing.rate : pricing.purchaseRate;
    _deleteOrderLines(targets);
    for (final old in targets) {
      final qty = old.toBeBilledQty;
      final replacement = OrderItem(
        productId: product.id,
        productName: product.name,
        company: product.company,
        category: product.category,
        subcategory: product.subcategory,
        packing: effective.packing,
        variantLabel: choice.variant?.label,
        rate: rate,
        gstPercent: pricing.gstPercent,
        quantity: qty,
        units: qty % upc,
        cases: qty ~/ upc,
        unitsPerCase: upc,
        unit: pricing.unit,
        weightKg: effective.weightKg,
        pcsPerPatti: effective.pcsPerPatti,
        pattiPerOuter: effective.pattiPerOuter,
        pcsPerOuter: effective.effectivePcsPerOuter,
        pcsPerJar: effective.pcsPerJar,
      );
      final items = <OrderItem>[replacement];
      if (!_isBillMode) {
        final draft = old.order.copyWith(items: [replacement]);
        items.addAll(
          OrderCatalogService.expandMissingComboChildrenForOrder(draft),
        );
      }
      for (final item in items) {
        final itemPricing = OrderCatalogService.getLivePricing(
          item.productId,
          variantLabel: item.variantLabel,
        );
        final free = item.isFreeGift;
        final disc = free
            ? 0.0
            : _resolveLineAutoDisc(
                old.order,
                item,
                item.totalUnits,
                item.unitsPerCase,
              );
        final key = _isBillMode
            ? '${item.cartKey}::replacement::${old.itemKey}'
            : item.cartKey;
        final line = _MutableLineState(
          order: old.order,
          sourceItem: item,
          itemKey: key,
          orgQty: old.orgQty,
          toBeBilledQty: item.totalUnits,
          mrp: itemPricing.mrp,
          rate: free ? 0 : item.rate,
          discPercent: disc,
          userOverrodeDisc: false,
          gstPercent: free ? 0 : item.gstPercent,
          unitsPerCase: item.unitsPerCase,
          unit: item.unit.toUpperCase(),
        );
        _linesByOrder[old.order.id]![key] = line;
        _removedLineKeys.remove('${old.order.id}::$key');
        _skuStockCtrls.putIfAbsent(
          item.baseCartKey,
          () => TextEditingController(
            text:
                '${_resolveStockForOrderItem(old.order, item).liveStock.toInt()}',
          ),
        );
        if (_isBillMode) {
          _replacedBillIds.add(old.order.id);
          _billItemsByKey['${old.order.id}::$key'] = ErpBillLineItem(
            productId: item.productId,
            productName: item.productName,
            variantLabel: item.variantLabel,
            company: item.company,
            category: item.category,
            subcategory: item.subcategory,
            packing: item.packing,
            unit: item.unit,
            unitsPerCase: item.unitsPerCase,
            cases: item.cases,
            units: item.units,
            mrp: itemPricing.mrp,
            rate: line.rate,
            gstPercent: line.gstPercent,
            hsnCode: itemPricing.hsnCode,
            discountPercent: disc,
          );
        } else {
          final extras = _syntheticComboItemsByOrder.putIfAbsent(
            old.order.id,
            () => [],
          );
          extras.removeWhere((extra) => extra.cartKey == item.cartKey);
          extras.add(item);
        }
      }
    }
    setState(() {
      _selectedSkuKey = OrderItem.cartKeyFor(product.id, choice.variant?.label);
      _excludedCompanies.remove(product.company.trim());
      _hasUnsavedEdits = true;
      _invalidateSkuCache();
    });
  }

  void _deleteOrderLines(
    List<_MutableLineState> targets, {
    String? feedbackLabel,
  }) {
    if (targets.isEmpty) return;
    final removeByOrder = <String, Set<String>>{};
    for (final t in targets) {
      final orderMap = _linesByOrder[t.order.id];
      if (orderMap == null || !orderMap.containsKey(t.itemKey)) continue;
      final set = removeByOrder.putIfAbsent(t.order.id, () => <String>{});
      set.add(t.itemKey);
      // Also remove combo-grant children tied to a deleted parent item.
      if (!_isBillMode) {
        final pCombo = t.sourceItem.comboParentKey?.trim() ?? '';
        if (pCombo.isEmpty) {
          final parentBaseKey = t.sourceItem.baseCartKey;
          for (final other in orderMap.values) {
            if (other.sourceItem.comboParentKey?.trim() == parentBaseKey) {
              set.add(other.itemKey);
            }
          }
        }
      }
    }

    var removedCount = 0;
    for (final entry in removeByOrder.entries) {
      final orderMap = _linesByOrder[entry.key];
      if (orderMap == null) continue;
      for (final key in entry.value) {
        final removedLine = orderMap.remove(key);
        if (removedLine != null) {
          removedLine.dispose();
          _removedLineKeys.add('${entry.key}::$key');
          removedCount++;
        }
      }
    }
    if (removedCount == 0) return;

    _invalidateSkuCache();
    final skus = _buildSkuGroups();
    if (skus.isNotEmpty && !skus.any((s) => s.itemKey == _selectedSkuKey)) {
      _selectedSkuKey = skus.first.itemKey;
    } else if (skus.isEmpty) {
      _selectedSkuKey = null;
    }
    setState(() {
      _hasUnsavedEdits = true;
    });
    if (mounted && feedbackLabel != null && feedbackLabel.isNotEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 2),
          content: Text(
            'Removed $feedbackLabel ($removedCount line${removedCount == 1 ? "" : "s"}). ${_isBillMode ? "Press Save." : "Press Save or Continue to Billing."}',
          ),
        ),
      );
    }
  }

  double _heldBillUnitsForBaseKey(String baseCartKey) {
    if (!_isBillMode) return 0.0;
    var total = 0;
    for (final b in _billsById.values) {
      for (final it in b.items) {
        if (OrderItem.cartKeyFor(it.productId, it.variantLabel) ==
            baseCartKey) {
          total += it.restoreUnits;
        }
      }
    }
    return total.toDouble();
  }

  void _removeZeroStockOrQty() {
    final zeroLines = <_MutableLineState>[
      for (final ord in _selectedOrders)
        for (final entry
            in (_linesByOrder[ord.id] ?? const <String, _MutableLineState>{})
                .entries)
          if ((_resolveStockForOrderItem(
                        ord,
                        entry.value.sourceItem,
                      ).liveStock +
                      _heldBillUnitsForBaseKey(
                        entry.value.sourceItem.baseCartKey,
                      )) <=
                  0.0001 ||
              entry.value.toBeBilledQty <= 0)
            entry.value,
    ];
    final before = _removedLineKeys.length;
    _deleteOrderLines(zeroLines);
    final removed = _removedLineKeys.length - before;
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
    final manualRateLocks = <String, Set<String>>{};
    for (final ord in _selectedOrders) {
      finalUnits[ord.id] = {};
      finalDiscounts[ord.id] = {};
      finalRates[ord.id] = {};
      manualRateLocks[ord.id] = <String>{};
      final map = _linesByOrder[ord.id] ?? {};
      final synth = _syntheticComboItemsByOrder[ord.id] ?? const <OrderItem>[];
      final allOrderItems = synth.isEmpty
          ? ord.items
          : <OrderItem>[...ord.items, ...synth];
      for (final it in allOrderItems) {
        final line = map[it.cartKey];
        if (line == null) {
          finalUnits[ord.id]![it.cartKey] = 0;
        } else {
          finalUnits[ord.id]![it.cartKey] = line.toBeBilledQty;
          finalDiscounts[ord.id]![it.cartKey] = line.discPercent;
          finalRates[ord.id]![it.cartKey] = line.rate;
          if (line.userEditedRate &&
              (line.rate - line.initialRate).abs() > 0.0001) {
            manualRateLocks[ord.id]!.add(it.cartKey);
          }
        }
      }
    }
    return provider.applyLoadSheetAdjustmentsToOrders(
      orders: _selectedOrders,
      finalUnitsByOrderAndItemKey: finalUnits,
      discountPercentByOrderAndItemKey: finalDiscounts,
      rateByOrderAndItemKey: finalRates,
      manualRateLockedKeysByOrder: manualRateLocks,
      extraItemsForOrder: (ord) =>
          _syntheticComboItemsByOrder[ord.id] ?? const <OrderItem>[],
      removeZeroQtyLines: true,
    );
  }

  Future<List<SalesBillModel>> _persistEditsToBills(
    CollectionProvider provider,
  ) async {
    final resultBills = <SalesBillModel>[];
    for (final ord in _selectedOrders) {
      final origBill = _billsById[ord.id];
      if (origBill == null) continue;
      final map = _linesByOrder[ord.id] ?? {};
      final nextItems = <ErpBillLineItem>[];
      var changed =
          _replacedBillIds.contains(origBill.id) ||
          map.length != origBill.items.length;

      for (final line in map.values) {
        final origItem = _billItemsByKey['${origBill.id}::${line.itemKey}'];
        if (origItem == null) continue;
        if (line.toBeBilledQty <= 0) {
          changed = true;
          continue;
        }
        final upc = line.unitsPerCase > 0 ? line.unitsPerCase : 1;
        final cases = upc > 1 ? (line.toBeBilledQty ~/ upc) : 0;
        final units = upc > 1 ? (line.toBeBilledQty % upc) : line.toBeBilledQty;
        final effRate = line.sourceItem.isFreeGift ? 0.0 : line.rate;
        final effDisc = line.sourceItem.isFreeGift ? 0.0 : line.discPercent;
        if (origItem.totalUnits != line.toBeBilledQty ||
            (origItem.rate - effRate).abs() > 0.0001 ||
            (origItem.mrp - line.mrp).abs() > 0.005 ||
            (origItem.discountPercent - effDisc).abs() > 0.0001) {
          changed = true;
        }
        nextItems.add(
          origItem.copyWith(
            cases: cases,
            units: units,
            mrp: line.mrp,
            rate: effRate,
            discountPercent: effDisc,
          ),
        );
      }

      if (!changed) {
        resultBills.add(origBill);
        continue;
      }
      if (nextItems.isEmpty) {
        // Keep original bill unmodified if every line was deleted or 0-qty.
        resultBills.add(origBill);
        continue;
      }

      final rawSubtotal = nextItems.fold<double>(
        0.0,
        (s, it) => s + it.taxableAmount,
      );
      final rawGst = origBill.billingType == BillingType.withoutGst
          ? 0.0
          : nextItems.fold<double>(0.0, (s, it) => s + it.gstAmount);
      final grandTotal = (rawSubtotal + rawGst).roundToDouble();
      final roundOff = grandTotal - (rawSubtotal + rawGst);
      final updatedDraft = origBill.copyWith(
        items: nextItems,
        subtotal: rawSubtotal,
        totalGst: rawGst,
        roundOff: roundOff,
        grandTotal: grandTotal,
      );
      final saved = await provider.updateSalesBill(
        existingBill: origBill,
        updatedDraft: updatedDraft,
      );
      _billsById[saved.id] = saved;
      resultBills.add(saved);
    }
    return resultBills;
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
      if (_isBillMode) {
        final updatedBills = await _persistEditsToBills(provider);
        final updatedById = {for (final b in updatedBills) b.id: b};
        if (!mounted) return;
        setState(() {
          for (final b in updatedById.values) {
            _billsById[b.id] = b;
          }
          _removedLineKeys.clear();
          _replacedBillIds.clear();
          _orders = _orders
              .map(
                (o) => updatedById[o.id] != null
                    ? _wrapBillAsOrder(updatedById[o.id]!)
                    : o,
              )
              .toList(growable: false);
          _initStateMaps();
          _hasUnsavedEdits = false;
        });
      } else {
        final updatedOrders = await _persistEditsToOrders(provider);
        final updatedById = {for (final o in updatedOrders) o.id: o};
        if (!mounted) return;
        setState(() {
          _orders = _orders
              .map((o) => updatedById[o.id] ?? o)
              .toList(growable: false);
          _hasUnsavedEdits = false;
        });
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            _isBillMode
                ? 'Saved changes to bills, live stock & pending ledger.'
                : 'Saved item changes. Generate & Share Load Sheet are now enabled.',
          ),
          backgroundColor: const Color(0xFF15803D),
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
    if (_isBillMode && _hasUnsavedEdits) {
      setState(() => _busy = true);
      try {
        final updatedBills = await _persistEditsToBills(provider);
        if (!mounted) return;
        Navigator.pop(
          context,
          ErpLoadSheetDialogResult(
            updatedBills: updatedBills,
            printLoadSheetNow: !shareOnly,
            shareLoadSheetNow: shareOnly,
            includeItemSheet: _includeItemSheet,
            includeBillingSheet: _includeBillingSheet,
          ),
        );
      } finally {
        if (mounted) setState(() => _busy = false);
      }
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
        updatedOrders: _isBillMode ? const [] : _selectedOrders,
        updatedBills: _isBillMode
            ? [for (final o in _selectedOrders) ?_billsById[o.id]]
            : const [],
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
    final allSkus = _getAllSkuGroups();
    final visibleSkus = _excludedCompanies.isEmpty
        ? allSkus
        : allSkus
              .where((s) => !_excludedCompanies.contains(s.company.trim()))
              .toList(growable: false);
    final companies = _availableCompanies;
    final shortageCount = allSkus
        .where((s) => s.totalToBeBilledWithFree > s.effectiveStock + 0.0001)
        .length;
    final zeroCount = allSkus
        .where((s) => s.effectiveStock <= 0.0001 || s.totalToBeBilled <= 0)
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
                          label: _isBillMode && _hasUnsavedEdits
                              ? 'Save & Generate Load Sheet (PDF)'
                              : 'Generate Load Sheet (PDF)',
                          color: const Color(0xFF1E3A5F),
                          icon: Icons.print_rounded,
                          onPressed:
                              (_busy || (!_isBillMode && _hasUnsavedEdits))
                              ? null
                              : () => _generateLoadSheet(provider),
                        ),
                        _sfaActionButton(
                          key: const ValueKey('sfa_share_load_sheet_btn'),
                          label: _isBillMode && _hasUnsavedEdits
                              ? 'Save & Share Load Sheet (PDF)'
                              : 'Share Load Sheet (PDF)',
                          color: const Color(0xFF0F766E),
                          icon: Icons.share_rounded,
                          onPressed:
                              (_busy || (!_isBillMode && _hasUnsavedEdits))
                              ? null
                              : () => _generateLoadSheet(
                                  provider,
                                  shareOnly: true,
                                ),
                        ),
                        if (!_isBillMode)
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

    final outletCols = <_GridCol>[
      const _GridCol('OutletCode', 96),
      const _GridCol('Outlet Name', 230, expand: true),
      const _GridCol('Route', 135),
      const _GridCol('BillType', 68, align: TextAlign.center),
      const _GridCol('SKUs', 52, align: TextAlign.right),
      const _GridCol('GrossAmt', 94, align: TextAlign.right),
      const _GridCol('RODSAmt', 82, align: TextAlign.right),
      const _GridCol('RTNAmt', 82, align: TextAlign.right),
      _GridCol(
        _isBillMode ? 'In Sheet' : 'Create Bill',
        88,
        align: TextAlign.center,
      ),
      _GridCol(_isBillMode ? 'Bill #' : 'Order #', 132),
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
      _GridCol('Del', 48, align: TextAlign.center),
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
                                      _invalidateSkuCache();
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
          '${_isBillMode ? 'Bill Details' : 'Order Details'}  •  ${MarathiSearchHelper.toProperEnglishName(activeOrder.shopName).toUpperCase()} (${activeOrder.orderNumber})',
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
                              (line.sourceItem.comboParentKey != null &&
                                      line.sourceItem.comboParentKey!
                                          .trim()
                                          .isNotEmpty)
                                  ? '${line.displayName} (Combo Offer)'
                                  : line.displayName,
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
                                    _refreshAutoDiscForLine(line);
                                    _syncComboChildrenForParentLine(line);
                                    _invalidateSkuCache();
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
                                  line.userEditedRate = true;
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
                                  _invalidateSkuCache();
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
                                  _invalidateSkuCache();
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
                                  line.userOverrodeDisc = true;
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
                            ),
                            _gridWidgetCell(
                              widths[11],
                              height: 36,
                              align: Alignment.center,
                              isLast: true,
                              child: IconButton(
                                key: ValueKey(
                                  'sfa_order_line_delete_${line.order.id}__${line.itemKey}',
                                ),
                                tooltip: 'Delete product',
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints.tightFor(
                                  width: 28,
                                  height: 28,
                                ),
                                icon: const Icon(
                                  Icons.delete_outline_rounded,
                                  size: 18,
                                  color: Color(0xFFDC2626),
                                ),
                                onPressed: _busy
                                    ? null
                                    : () => _deleteOrderLines([
                                        line,
                                      ], feedbackLabel: line.displayName),
                              ),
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
      _GridCol('Edit / Del', 76, align: TextAlign.center),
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
      _GridCol('Del', 48, align: TextAlign.center),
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
                          sku.totalToBeBilledWithFree >
                          sku.effectiveStock + 0.0001;
                      final isZero = sku.effectiveStock <= 0.0001;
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
                                () {
                                  final combo = _lookupComboOfferForSku(sku);
                                  if (sku.totalFreeQty > 0 &&
                                      combo.totalQty > 0) {
                                    return '${sku.totalToBeBilled} (+${sku.totalFreeQty} Free, +${combo.totalQty} Offer)';
                                  }
                                  if (sku.totalFreeQty > 0) {
                                    return '${sku.totalToBeBilled} (+${sku.totalFreeQty} Free)';
                                  }
                                  if (combo.totalQty > 0) {
                                    return '${sku.totalToBeBilled} (+${combo.totalQty} Offer)';
                                  }
                                  return '${sku.totalToBeBilled}';
                                }(),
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
                                        key: ValueKey(
                                          'sfa_sku_stock_input_${sku.itemKey}',
                                        ),
                                        controller: stockCtrl,
                                        keyboardType: TextInputType.number,
                                        textAlign: TextAlign.right,
                                        onSubmitted: (val) =>
                                            _handleSetStock(sku, provider, val),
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
                                    Material(
                                      color: const Color(0xFF1E3A5F),
                                      borderRadius: BorderRadius.circular(3),
                                      child: InkWell(
                                        key: ValueKey(
                                          'sfa_sku_set_btn_${sku.itemKey}',
                                        ),
                                        borderRadius: BorderRadius.circular(3),
                                        onTap: () => _handleSetStock(
                                          sku,
                                          provider,
                                          stockCtrl?.text ?? '',
                                        ),
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 7,
                                            vertical: 4,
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
                              ),
                              _gridWidgetCell(
                                widths[8],
                                height: 36,
                                align: Alignment.center,
                                isLast: true,
                                child: Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    IconButton(
                                      style: IconButton.styleFrom(
                                        tapTargetSize:
                                            MaterialTapTargetSize.shrinkWrap,
                                        minimumSize: const Size(28, 28),
                                      ),
                                      key: ValueKey(
                                        'sfa_sku_replace_${sku.itemKey}',
                                      ),
                                      tooltip:
                                          'Replace product in selected orders / bills',
                                      padding: EdgeInsets.zero,
                                      constraints:
                                          const BoxConstraints.tightFor(
                                            width: 28,
                                            height: 28,
                                          ),
                                      icon: const Icon(
                                        Icons.edit_outlined,
                                        size: 18,
                                        color: Color(0xFF1E3A5F),
                                      ),
                                      onPressed: _busy
                                          ? null
                                          : () => _replaceSku(sku),
                                    ),
                                    IconButton(
                                      style: IconButton.styleFrom(
                                        tapTargetSize:
                                            MaterialTapTargetSize.shrinkWrap,
                                        minimumSize: const Size(28, 28),
                                      ),
                                      key: ValueKey(
                                        'sfa_sku_delete_${sku.itemKey}',
                                      ),
                                      tooltip:
                                          'Delete product from selected orders',
                                      padding: EdgeInsets.zero,
                                      constraints:
                                          const BoxConstraints.tightFor(
                                            width: 28,
                                            height: 28,
                                          ),
                                      icon: const Icon(
                                        Icons.delete_outline_rounded,
                                        size: 18,
                                        color: Color(0xFFDC2626),
                                      ),
                                      onPressed: _busy
                                          ? null
                                          : () => _deleteOrderLines(
                                              sku.lines,
                                              feedbackLabel: sku.displayName,
                                            ),
                                    ),
                                  ],
                                ),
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
                    : () {
                        final combo = _lookupComboOfferForSku(activeSku);
                        final base =
                            'Order Details  •  ${activeSku.displayName}  (Ordered: ${activeSku.totalToBeBilled} / Org: ${activeSku.totalOrgQty} / Live Stock: ${activeSku.liveStock.toInt()})';
                        return combo.totalQty > 0
                            ? '$base  •  Offer: ${combo.summary}'
                            : base;
                      }(),
                maxLines: 2,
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
                              (line.sourceItem.comboParentKey != null &&
                                      line.sourceItem.comboParentKey!
                                          .trim()
                                          .isNotEmpty)
                                  ? '${MarathiSearchHelper.toProperEnglishName(line.order.shopName).toUpperCase()} (Combo)'
                                  : MarathiSearchHelper.toProperEnglishName(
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
                                  line.userEditedRate = true;
                                  _hasUnsavedEdits = true;
                                }),
                              ),
                            ),
                            _gridWidgetCell(
                              widths[6],
                              height: 36,
                              child: _compactInput(
                                fieldKey: ValueKey(
                                  'sfa_sku_qty_input_${line.order.id}__${line.itemKey}',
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
                                    _refreshAutoDiscForLine(line);
                                    _syncComboChildrenForParentLine(line);
                                    _invalidateSkuCache();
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
                                  _invalidateSkuCache();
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
                                  _invalidateSkuCache();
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
                            ),
                            _gridWidgetCell(
                              widths[11],
                              height: 36,
                              align: Alignment.center,
                              isLast: true,
                              child: IconButton(
                                key: ValueKey(
                                  'sfa_sku_outlet_delete_${line.order.id}__${activeSku.itemKey}',
                                ),
                                tooltip: 'Delete product for this outlet',
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints.tightFor(
                                  width: 28,
                                  height: 28,
                                ),
                                icon: const Icon(
                                  Icons.delete_outline_rounded,
                                  size: 18,
                                  color: Color(0xFFDC2626),
                                ),
                                onPressed: _busy
                                    ? null
                                    : () => _deleteOrderLines(
                                        [line],
                                        feedbackLabel:
                                            '${line.order.shopName} • ${activeSku.displayName}',
                                      ),
                              ),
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
