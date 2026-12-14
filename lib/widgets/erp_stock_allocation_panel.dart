import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/erp_billing_models.dart';
import '../models/order_model.dart';
import '../providers/auth_provider.dart';
import '../providers/collection_provider.dart';
import '../services/order_catalog_service.dart';
import '../utils/marathi_search_helper.dart';
import '../utils/theme.dart';

/// Laptop Stock Shortage & Multi-Shop Allocation Dialog:
/// When e.g. Live Stock = 1000 and total Booked Orders demand = 1200 across outlets,
/// Office Staff can remove zero-stock lines, adjust physical godown stock, auto-split
/// pro-rata, or manually edit exact allocated units per outlet before batch billing.
class ErpStockAllocationDialog extends StatefulWidget {
  final List<SalesOrderModel> orders;

  const ErpStockAllocationDialog({
    super.key,
    required this.orders,
  });

  static Future<List<SalesBillModel>?> show(
    BuildContext context, {
    required List<SalesOrderModel> orders,
  }) {
    return showDialog<List<SalesBillModel>>(
      context: context,
      builder: (_) => ErpStockAllocationDialog(orders: orders),
    );
  }

  @override
  State<ErpStockAllocationDialog> createState() => _ErpStockAllocationDialogState();
}

class _ErpStockAllocationDialogState extends State<ErpStockAllocationDialog> {
  // itemKey -> orderId -> allocatedUnits
  final Map<String, Map<String, int>> _allocations = {};
  // itemKey -> TextEditingControllers keyed by orderId
  final Map<String, Map<String, TextEditingController>> _allocCtrls = {};
  final Map<String, TextEditingController> _stockAdjustCtrls = {};
  final Set<String> _excludedCompanies = {};
  bool _converting = false;
  late List<SalesOrderModel> _workingOrders;

  @override
  void initState() {
    super.initState();
    _workingOrders = List<SalesOrderModel>.from(widget.orders);
    _rebuildFromOrders();
  }

  @override
  void dispose() {
    for (final m in _allocCtrls.values) {
      for (final c in m.values) {
        c.dispose();
      }
    }
    for (final c in _stockAdjustCtrls.values) {
      c.dispose();
    }
    super.dispose();
  }

  void _rebuildFromOrders() {
    for (final m in _allocCtrls.values) {
      for (final c in m.values) {
        c.dispose();
      }
    }
    for (final c in _stockAdjustCtrls.values) {
      c.dispose();
    }
    _allocations.clear();
    _allocCtrls.clear();
    _stockAdjustCtrls.clear();

    for (final ord in _workingOrders) {
      for (final it in ord.items) {
        final key = it.cartKey;
        final liveStock = OrderCatalogService.getLiveStock(
          it.productId,
          variantLabel: it.variantLabel,
          includeOrderReservations: false,
        );
        _allocations.putIfAbsent(key, () => {});
        _allocations[key]![ord.id] = liveStock <= 0 ? 0 : it.totalUnits;
        _allocCtrls.putIfAbsent(key, () => {});
        _allocCtrls[key]![ord.id] = TextEditingController(
          text: '${_allocations[key]![ord.id]}',
        );
        _stockAdjustCtrls.putIfAbsent(
          key,
          () => TextEditingController(text: '${liveStock.toInt()}'),
        );
      }
    }
  }

  void _autoDistributeProRata(_SkuDemand sku) {
    final avail = sku.liveStock.floor();
    if (avail <= 0) {
      for (final line in sku.orderLines) {
        _allocations[sku.itemKey]![line.order.id] = 0;
        _allocCtrls[sku.itemKey]![line.order.id]!.text = '0';
      }
      setState(() {});
      return;
    }

    final totalOrdered = sku.totalOrderedUnits;
    if (totalOrdered <= avail) {
      for (final line in sku.orderLines) {
        _allocations[sku.itemKey]![line.order.id] = line.orderedUnits;
        _allocCtrls[sku.itemKey]![line.order.id]!.text = '${line.orderedUnits}';
      }
      setState(() {});
      return;
    }

    int assigned = 0;
    for (int i = 0; i < sku.orderLines.length; i++) {
      final line = sku.orderLines[i];
      int share;
      if (i == sku.orderLines.length - 1) {
        share = (avail - assigned).clamp(0, line.orderedUnits);
      } else {
        share = ((line.orderedUnits / totalOrdered) * avail).floor();
      }
      assigned += share;
      _allocations[sku.itemKey]![line.order.id] = share;
      _allocCtrls[sku.itemKey]![line.order.id]!.text = '$share';
    }
    setState(() {});
  }

  List<_SkuDemand> _buildDemands() {
    final map = <String, _SkuDemand>{};
    for (final ord in _workingOrders) {
      for (final it in ord.items) {
        final key = it.cartKey;
        final stock = OrderCatalogService.getLiveStock(
          it.productId,
          variantLabel: it.variantLabel,
          includeOrderReservations: false,
        );
        map.putIfAbsent(
          key,
          () => _SkuDemand(
            itemKey: key,
            productId: it.productId,
            productName: it.productName,
            variantLabel: it.variantLabel,
            packing: it.packing,
            company: it.company,
            unit: it.unit,
            unitsPerCase: it.unitsPerCase,
            liveStock: stock,
          ),
        );
        map[key]!.orderLines.add(_OrderShopDemand(
              order: ord,
              orderedUnits: it.totalUnits,
            ));
      }
    }
    final list = map.values.toList();
    // Put shortages & zero-stock SKUs first for rapid Office decision making!
    list.sort((a, b) {
      final aPrio = a.liveStock <= 0 ? 0 : (a.totalOrderedUnits > a.liveStock ? 1 : 2);
      final bPrio = b.liveStock <= 0 ? 0 : (b.totalOrderedUnits > b.liveStock ? 1 : 2);
      if (aPrio != bPrio) return aPrio.compareTo(bPrio);
      return a.displayName.compareTo(b.displayName);
    });
    return list;
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<CollectionProvider>();
    final allDemands = _buildDemands();
    final companies = allDemands
        .map((d) => d.company.trim().isEmpty ? 'Other' : d.company.trim())
        .toSet()
        .toList()
      ..sort();
    final demands = allDemands
        .where(
          (d) => !_excludedCompanies.contains(
            d.company.trim().isEmpty ? 'Other' : d.company.trim(),
          ),
        )
        .toList();
    final zeroSkus = demands.where((d) => d.liveStock <= 0.0001).length;
    final shortageSkus = demands.where((d) => d.liveStock > 0 && d.totalOrderedUnits > d.liveStock).length;

    return Dialog(
      insetPadding: const EdgeInsets.all(16),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1080, maxHeight: 760),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(Icons.balance_rounded, color: AppTheme.purvaPrimary),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Stock Allocation & Batch Billing (${_workingOrders.length} Orders)',
                      style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w900),
                    ),
                  ),
                  if (zeroSkus > 0)
                    ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFFDC2626),
                        foregroundColor: Colors.white,
                      ),
                      onPressed: () async {
                        final removed = await provider.removeZeroStockItemsFromOrders(
                          _workingOrders.map((o) => o.id).toList(),
                        );
                        if (!mounted) return;
                        setState(() {
                          final ids = _workingOrders.map((o) => o.id).toSet();
                          _workingOrders = provider.salesOrders
                              .where((o) => ids.contains(o.id) && o.items.isNotEmpty)
                              .toList();
                          _rebuildFromOrders();
                        });
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text('Removed $removed zero-stock line(s) from selected orders.')),
                          );
                        }
                      },
                      icon: const Icon(Icons.cleaning_services_rounded, size: 16),
                      label: Text('Remove Zeros ($zeroSkus SKU)'),
                    ),
                  const SizedBox(width: 8),
                  IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Chip(
                    avatar: const Icon(Icons.inventory_2_outlined, size: 15),
                    label: Text('${demands.length} Ordered SKUs'),
                  ),
                  if (companies.length > 1) ...[
                    const Text(
                      'Companies:',
                      style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800),
                    ),
                    ...companies.map((comp) {
                      final isChecked = !_excludedCompanies.contains(comp);
                      return FilterChip(
                        key: ValueKey('alloc_company_tick_$comp'),
                        label: Text(comp, style: const TextStyle(fontSize: 11)),
                        selected: isChecked,
                        showCheckmark: true,
                        visualDensity: VisualDensity.compact,
                        onSelected: (v) => setState(() {
                          if (v) {
                            _excludedCompanies.remove(comp);
                          } else {
                            _excludedCompanies.add(comp);
                          }
                        }),
                      );
                    }),
                  ],
                  if (shortageSkus > 0)
                    Chip(
                      backgroundColor: const Color(0xFFFEF3C7),
                      avatar: const Icon(Icons.warning_amber_rounded, size: 15, color: Color(0xFFB45309)),
                      label: Text(
                        '$shortageSkus Shortage SKU(s) — Split or Adjust Stock below',
                        style: const TextStyle(fontWeight: FontWeight.w700, color: Color(0xFF92400E)),
                      ),
                    ),
                  if (zeroSkus > 0)
                    Chip(
                      backgroundColor: const Color(0xFFFEE2E2),
                      avatar: const Icon(Icons.block, size: 15, color: Color(0xFFB91C1C)),
                      label: Text(
                        '$zeroSkus Zero-Stock SKU(s)',
                        style: const TextStyle(fontWeight: FontWeight.w700, color: Color(0xFF991B1B)),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              Expanded(
                child: demands.isEmpty
                    ? const Center(child: Text('No items remaining in selected orders.'))
                    : ListView.separated(
                        itemCount: demands.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 10),
                        itemBuilder: (ctx, i) => _buildDemandCard(demands[i], provider),
                      ),
              ),
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  OutlinedButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('Cancel'),
                  ),
                  const SizedBox(width: 10),
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF15803D),
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 13),
                    ),
                    onPressed: (_converting || _workingOrders.isEmpty)
                        ? null
                        : () async {
                            final overSkus = allDemands.where((d) {
                              final c = d.company.trim().isEmpty
                                  ? 'Other'
                                  : d.company.trim();
                              if (_excludedCompanies.contains(c)) return false;
                              final allocSum = d.orderLines.fold<int>(
                                0,
                                (s, l) =>
                                    s + (_allocations[d.itemKey]?[l.order.id] ?? 0),
                              );
                              return allocSum > d.liveStock + 0.0001;
                            }).toList();
                            if (overSkus.isNotEmpty) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  backgroundColor: const Color(0xFFDC2626),
                                  content: Text(
                                    'Over-allocated: ${overSkus.first.displayName} exceeds available live stock (${overSkus.length} SKU(s)). Reduce Give Qty or click Auto Split Pro-Rata.',
                                  ),
                                ),
                              );
                              return;
                            }
                            setState(() => _converting = true);
                            final excludedItemKeys = allDemands
                                .where(
                                  (d) => _excludedCompanies.contains(
                                    d.company.trim().isEmpty
                                        ? 'Other'
                                        : d.company.trim(),
                                  ),
                                )
                                .map((d) => d.itemKey)
                                .toSet();
                            final byOrder = <String, Map<String, int>>{};
                            for (final entry in _allocations.entries) {
                              final isExcluded =
                                  excludedItemKeys.contains(entry.key);
                              for (final oEntry in entry.value.entries) {
                                byOrder.putIfAbsent(oEntry.key, () => {});
                                byOrder[oEntry.key]![entry.key] =
                                    isExcluded ? 0 : oEntry.value;
                              }
                            }
                            final auth = context.read<AuthProvider>();
                            final nav = Navigator.of(context);
                            final bills = await provider.convertOrdersBatchToBills(
                              orders: _workingOrders,
                              allocatedUnitsByOrderAndItemKey: byOrder,
                              removeZeros: true,
                              createdBy: auth.currentUser?.plainName ?? 'Office Staff',
                            );
                            if (mounted) nav.pop(bills);
                          },
                    icon: const Icon(Icons.receipt_long_rounded, size: 18),
                    label: Text(
                      _converting
                          ? 'Converting Bills...'
                          : 'Convert All (${_workingOrders.length}) Orders to Bills',
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildDemandCard(_SkuDemand sku, CollectionProvider provider) {
    final allocatedTotal = sku.orderLines.fold<int>(
      0,
      (s, l) => s + (_allocations[sku.itemKey]?[l.order.id] ?? 0),
    );
    final isZero = sku.liveStock <= 0.0001;
    final hasDemandShortage = sku.totalOrderedUnits > sku.liveStock;
    final overAllocated = allocatedTotal > sku.liveStock;

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: isZero
            ? const Color(0xFFFEF2F2)
            : (hasDemandShortage ? const Color(0xFFFFFBEB) : Colors.white),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: overAllocated || isZero
              ? const Color(0xFFFCA5A5)
              : (hasDemandShortage ? const Color(0xFFFCD34D) : const Color(0xFFE2E8F0)),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 10,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            alignment: WrapAlignment.spaceBetween,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    sku.displayName,
                    style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
                  ),
                  const SizedBox(width: 8),
                  Chip(
                    visualDensity: VisualDensity.compact,
                    label: Text(
                      'Ordered: ${sku.totalOrderedUnits} • Stock: ${sku.liveStock.toInt()} • Allocated: $allocatedTotal ${sku.unit}',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w800,
                        color: overAllocated ? const Color(0xFFB91C1C) : const Color(0xFF0F172A),
                      ),
                    ),
                  ),
                ],
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: 95,
                    child: TextField(
                      controller: _stockAdjustCtrls[sku.itemKey],
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Set Stock',
                        isDense: true,
                        filled: true,
                        fillColor: Colors.white,
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  OutlinedButton(
                    onPressed: () async {
                      final newStk = double.tryParse(
                            _stockAdjustCtrls[sku.itemKey]?.text.trim() ?? '',
                          ) ??
                          sku.liveStock;
                      await provider.adjustProductVariantStock(
                        productId: sku.productId,
                        variantLabel: sku.variantLabel,
                        newStockUnits: newStk,
                      );
                      final updatedSku = _SkuDemand(
                        itemKey: sku.itemKey,
                        productId: sku.productId,
                        productName: sku.productName,
                        variantLabel: sku.variantLabel,
                        company: sku.company,
                        unit: sku.unit,
                        unitsPerCase: sku.unitsPerCase,
                        liveStock: OrderCatalogService.getLiveStock(
                          sku.productId,
                          variantLabel: sku.variantLabel,
                          includeOrderReservations: false,
                        ),
                      )..orderLines.addAll(sku.orderLines);
                      _autoDistributeProRata(updatedSku);
                    },
                    child: const Text('Update Stock', style: TextStyle(fontSize: 12)),
                  ),
                  const SizedBox(width: 8),
                  if (hasDemandShortage && sku.liveStock > 0)
                    ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppTheme.purvaPrimary,
                        foregroundColor: Colors.white,
                      ),
                      onPressed: () => _autoDistributeProRata(sku),
                      icon: const Icon(Icons.auto_fix_high_rounded, size: 15),
                      label: const Text('Auto Split Pro-Rata', style: TextStyle(fontSize: 12)),
                    ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: sku.orderLines.map((line) {
              final ctrl = _allocCtrls[sku.itemKey]![line.order.id]!;
              return Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: const Color(0xFFCBD5E1)),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          MarathiSearchHelper.toProperEnglishName(line.order.shopName),
                          style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12),
                        ),
                        Text(
                          'Ord #${line.order.orderNumber} • ${MarathiSearchHelper.toProperEnglishName(line.order.routeName)} • Req: ${line.orderedUnits}',
                          style: const TextStyle(fontSize: 10.5, color: Color(0xFF64748B)),
                        ),
                      ],
                    ),
                    const SizedBox(width: 8),
                    SizedBox(
                      width: 68,
                      child: TextField(
                        controller: ctrl,
                        keyboardType: TextInputType.number,
                        textAlign: TextAlign.center,
                        style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5),
                        decoration: const InputDecoration(
                          labelText: 'Give',
                          isDense: true,
                          contentPadding: EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                          border: OutlineInputBorder(),
                        ),
                        onChanged: (v) {
                          setState(() {
                            _allocations[sku.itemKey]![line.order.id] =
                                (int.tryParse(v.trim()) ?? 0).clamp(0, 1000000);
                          });
                        },
                      ),
                    ),
                  ],
                ),
              );
            }).toList(),
          ),
        ],
      ),
    );
  }
}

class _SkuDemand {
  final String itemKey;
  final String productId;
  final String productName;
  final String? variantLabel;
  final String packing;
  final String company;
  final String unit;
  final int unitsPerCase;
  final double liveStock;
  final List<_OrderShopDemand> orderLines = [];

  _SkuDemand({
    required this.itemKey,
    required this.productId,
    required this.productName,
    this.variantLabel,
    this.packing = '',
    required this.company,
    required this.unit,
    required this.unitsPerCase,
    required this.liveStock,
  });

  String get displayName => ErpBillLineItem.formatTallyStockItemName(
        productId: productId,
        productName: productName,
        variantLabel: variantLabel,
        packing: packing,
        unitsPerCase: unitsPerCase,
      );

  int get totalOrderedUnits =>
      orderLines.fold<int>(0, (s, l) => s + l.orderedUnits);
}

class _OrderShopDemand {
  final SalesOrderModel order;
  final int orderedUnits;

  _OrderShopDemand({required this.order, required this.orderedUnits});
}
