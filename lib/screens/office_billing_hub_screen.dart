import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../models/order_model.dart';
import '../providers/auth_provider.dart';
import '../providers/collection_provider.dart';
import '../services/order_catalog_service.dart';
import '../services/sales_invoice_pdf_service.dart';
import '../utils/currency_formatter.dart';
import '../utils/theme.dart';
import '../widgets/clean_ui.dart';
import '../widgets/erp_delivery_dispatch_panel.dart';
import '../widgets/erp_purchase_bill_panel.dart';
import '../widgets/erp_sales_invoice_editor_dialog.dart';
import '../widgets/erp_stock_allocation_panel.dart';
import '../widgets/tally_sync_dialog.dart';

/// Laptop-first Billing, Purchase, Stock Allocation & Delivery Dispatch ERP Hub
/// dedicated to Office Staff & Super Admin without disrupting mobile field roles.
class OfficeBillingHubScreen extends StatefulWidget {
  final int initialTab;
  final bool isEmbedded;
  final VoidCallback? onOpenOverview;

  const OfficeBillingHubScreen({
    super.key,
    this.initialTab = 0,
    this.isEmbedded = false,
    this.onOpenOverview,
  });

  @override
  State<OfficeBillingHubScreen> createState() => _OfficeBillingHubScreenState();
}

class _OfficeBillingHubScreenState extends State<OfficeBillingHubScreen>
    with TickerProviderStateMixin {
  late TabController _tabController;

  // Orders -> Billing state
  DateTime _orderDate = DateTime.now();
  bool _ordersAllDates = true;
  String _ordersStatus = 'Booked';
  String _ordersFirm = 'ALL';
  final Set<String> _selectedOrderIds = {};

  // Stock master state
  final _stockSearchCtrl = TextEditingController();
  String _stockQuery = '';
  String _stockFirmFilter = 'All';

  @override
  void initState() {
    super.initState();
    _tabController = TabController(
      length: 5,
      vsync: this,
      initialIndex: widget.initialTab.clamp(0, 4),
    );
  }

  @override
  void dispose() {
    _tabController.dispose();
    _stockSearchCtrl.dispose();
    super.dispose();
  }

  bool _isSameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthProvider>();
    final provider = context.watch<CollectionProvider>();
    final user = auth.currentUser;

    if (user?.canAccessBillingErp != true) {
      return Scaffold(
        appBar: AppBar(title: const Text('Office Billing ERP')),
        body: const Center(
          child: Text('Only Office Staff and Super Admin can access Billing & Purchase ERP.'),
        ),
      );
    }

    final bookedCount =
        provider.salesOrders.where((o) => o.status == 'Booked').length;
    final assignedDispatchCount = provider.deliveryDispatches
        .where((d) => d.isActiveForDriver)
        .length;

    return Scaffold(
      backgroundColor: AppTheme.background,
      appBar: AppBar(
        automaticallyImplyLeading: !widget.isEmbedded,
        backgroundColor: Colors.white,
        foregroundColor: AppTheme.textPrimary,
        elevation: 0,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Office Billing, Purchase & Dispatch ERP',
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900),
            ),
            Text(
              '${user?.plainName ?? "Office Staff"} • Laptop Operations Console',
              style: const TextStyle(fontSize: 11.5, color: AppTheme.textSecondary),
            ),
          ],
        ),
        actions: [
          if (widget.onOpenOverview != null)
            TextButton.icon(
              onPressed: widget.onOpenOverview,
              icon: const Icon(Icons.analytics_outlined, size: 18),
              label: const Text('Collection Overview'),
            ),
          IconButton(
            tooltip: 'Tally Prime XML / Stock Sync',
            icon: const Icon(Icons.sync_alt_rounded),
            onPressed: () => TallySyncDialog.show(context),
          ),
          IconButton(
            tooltip: 'Sync Cloud Now',
            icon: const Icon(Icons.cloud_sync_outlined),
            onPressed: () => provider.syncAllWithCloud(notify: true),
          ),
          const SizedBox(width: 6),
        ],
        bottom: TabBar(
          controller: _tabController,
          isScrollable: true,
          labelColor: AppTheme.purvaPrimary,
          unselectedLabelColor: AppTheme.textSecondary,
          indicatorColor: AppTheme.purvaPrimary,
          labelStyle: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13),
          tabs: [
            Tab(text: 'Orders → Billing ($bookedCount)'),
            const Tab(text: 'Purchase Bill (Stock In)'),
            Tab(text: 'Sales Bills (${provider.salesBills.length})'),
            Tab(text: 'Delivery Dispatch ($assignedDispatchCount)'),
            const Tab(text: 'Stock & Rates'),
          ],
        ),
      ),
      body: TabBarView(
        controller: _tabController,
        children: [
          _buildOrdersToBillingTab(provider),
          const ErpPurchaseBillPanel(),
          _buildSalesBillsTab(provider),
          const ErpDeliveryDispatchPanel(),
          _buildStockMasterTab(provider),
        ],
      ),
    );
  }

  Widget _buildOrdersToBillingTab(CollectionProvider provider) {
    final orders = provider.salesOrders.where((o) {
      if (!_ordersAllDates && !_isSameDay(o.orderDate, _orderDate)) return false;
      if (_ordersStatus != 'ALL' && o.status != _ordersStatus) return false;
      if (_ordersFirm != 'ALL' && o.firm != _ordersFirm) return false;
      return true;
    }).toList();

    final selectedOrders = orders
        .where((o) => _selectedOrderIds.contains(o.id) && o.status != 'Billed' && o.status != 'Cancelled')
        .toList();

    // Detect shortages across visible booked orders
    final demandMap = <String, double>{};
    final stockMap = <String, double>{};
    int zeroLineCount = 0;
    for (final ord in orders.where((o) => o.status == 'Booked')) {
      for (final it in ord.items) {
        final key = it.cartKey;
        final stk = OrderCatalogService.getLiveStock(
          it.productId,
          variantLabel: it.variantLabel,
        );
        stockMap[key] = stk;
        if (stk <= 0.0001) zeroLineCount++;
        demandMap[key] = (demandMap[key] ?? 0.0) + it.totalUnits;
      }
    }
    int shortageSkuCount = 0;
    demandMap.forEach((key, req) {
      final stk = stockMap[key] ?? 0.0;
      if (stk > 0 && req > stk) shortageSkuCount++;
    });

    return Padding(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppTheme.border),
            ),
            child: Wrap(
              spacing: 10,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                ChoiceChip(
                  label: const Text('All Dates'),
                  selected: _ordersAllDates,
                  onSelected: (v) => setState(() => _ordersAllDates = v),
                ),
                if (!_ordersAllDates)
                  OutlinedButton.icon(
                    onPressed: () async {
                      final picked = await showDatePicker(
                        context: context,
                        initialDate: _orderDate,
                        firstDate: DateTime(2020),
                        lastDate: DateTime(2035),
                      );
                      if (picked != null) setState(() => _orderDate = picked);
                    },
                    icon: const Icon(Icons.calendar_today, size: 15),
                    label: Text(DateFormat('dd MMM yyyy').format(_orderDate)),
                  ),
                Wrap(
                  spacing: 6,
                  children: ['Booked', 'Billed', 'ALL']
                      .map((st) => ChoiceChip(
                            label: Text(st),
                            selected: _ordersStatus == st,
                            onSelected: (_) => setState(() => _ordersStatus = st),
                          ))
                      .toList(),
                ),
                Wrap(
                  spacing: 6,
                  children: [
                    ('ALL', 'All Firms'),
                    (OrderCatalogService.purva, 'Purva'),
                    (OrderCatalogService.manas, 'Manas'),
                  ]
                      .map((e) => ChoiceChip(
                            label: Text(e.$2),
                            selected: _ordersFirm == e.$1,
                            onSelected: (_) => setState(() => _ordersFirm = e.$1),
                          ))
                      .toList(),
                ),
                if (zeroLineCount > 0)
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFFDC2626),
                      foregroundColor: Colors.white,
                    ),
                    onPressed: () async {
                      final targetIds = selectedOrders.isNotEmpty
                          ? selectedOrders.map((o) => o.id).toList()
                          : orders
                              .where((o) => o.status == 'Booked')
                              .map((o) => o.id)
                              .toList();
                      final removed = await provider
                          .removeZeroStockItemsFromOrders(targetIds);
                      if (!mounted) return;
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(
                              'Remove Zeros: removed $removed out-of-stock line(s).',
                            ),
                          ),
                        );
                      }
                    },
                    icon: const Icon(Icons.cleaning_services_rounded, size: 16),
                    label: Text('Remove Zeros ($zeroLineCount)'),
                  ),
                ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: shortageSkuCount > 0
                        ? const Color(0xFFD97706)
                        : AppTheme.purvaPrimary,
                    foregroundColor: Colors.white,
                  ),
                  onPressed: orders.where((o) => o.status == 'Booked').isEmpty
                      ? null
                      : () async {
                          final batch = selectedOrders.isNotEmpty
                              ? selectedOrders
                              : orders
                                  .where((o) => o.status == 'Booked')
                                  .toList();
                          final messenger = ScaffoldMessenger.of(context);
                          final bills = await ErpStockAllocationDialog.show(
                            context,
                            orders: batch,
                          );
                          if (bills != null && bills.isNotEmpty && mounted) {
                            setState(() => _selectedOrderIds.clear());
                            messenger.showSnackBar(
                              SnackBar(
                                content: Text(
                                  'Converted ${bills.length} order(s) to Sales Bills & updated stock!',
                                ),
                                backgroundColor: const Color(0xFF15803D),
                              ),
                            );
                          }
                        },
                  icon: const Icon(Icons.balance_rounded, size: 17),
                  label: Text(
                    shortageSkuCount > 0
                        ? 'Allocate Shortages ($shortageSkuCount) & Batch Bill'
                        : 'Batch Allocate & Convert Bills',
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Expanded(
            child: orders.isEmpty
                ? const Center(
                    child: Text(
                      'No orders matching these filters.',
                      style: TextStyle(color: Color(0xFF64748B)),
                    ),
                  )
                : ListView.separated(
                    itemCount: orders.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (ctx, i) {
                      final ord = orders[i];
                      final isChecked = _selectedOrderIds.contains(ord.id);
                      final zeroItems = ord.items
                          .where((it) =>
                              OrderCatalogService.getLiveStock(
                                it.productId,
                                variantLabel: it.variantLabel,
                              ) <=
                              0.0001)
                          .length;
                      final shortItems = ord.items
                          .where((it) {
                            final stk = OrderCatalogService.getLiveStock(
                              it.productId,
                              variantLabel: it.variantLabel,
                            );
                            return stk > 0 && it.totalUnits > stk;
                          })
                          .length;

                      return Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: isChecked
                                ? AppTheme.purvaPrimary
                                : AppTheme.border,
                          ),
                        ),
                        child: Wrap(
                          spacing: 10,
                          runSpacing: 8,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            if (ord.status == 'Booked')
                              Checkbox(
                                value: isChecked,
                                onChanged: (v) {
                                  setState(() {
                                    if (v == true) {
                                      _selectedOrderIds.add(ord.id);
                                    } else {
                                      _selectedOrderIds.remove(ord.id);
                                    }
                                  });
                                },
                              ),
                            SizedBox(
                              width: 280,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    '${ord.shopName} • #${ord.orderNumber}',
                                    style: const TextStyle(
                                        fontWeight: FontWeight.w800,
                                        fontSize: 13.5),
                                  ),
                                  Text(
                                    '${ord.firm} • Route: ${ord.routeName} • By ${ord.salesmanName} • ${DateFormat('dd MMM').format(ord.orderDate)}',
                                    style: const TextStyle(
                                        fontSize: 11.5,
                                        color: Color(0xFF64748B)),
                                  ),
                                ],
                              ),
                            ),
                            Chip(
                              visualDensity: VisualDensity.compact,
                              label: Text(
                                '${ord.items.length} SKUs • ${ord.totalCases}C ${ord.totalLooseUnits}U',
                                style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700),
                              ),
                            ),
                            if (zeroItems > 0)
                              ActionChip(
                                backgroundColor: const Color(0xFFFEE2E2),
                                label: Text(
                                  'Remove $zeroItems Zeros',
                                  style: const TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w800,
                                      color: Color(0xFFB91C1C)),
                                ),
                                onPressed: () => provider
                                    .removeZeroStockItemsFromOrder(ord.id),
                              ),
                            if (shortItems > 0)
                              Chip(
                                backgroundColor: const Color(0xFFFEF3C7),
                                label: Text(
                                  '$shortItems Low Stk',
                                  style: const TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w800,
                                      color: Color(0xFFB45309)),
                                ),
                              ),
                            if (ord.status == 'Billed')
                              const Chip(
                                backgroundColor: Color(0xFFDCFCE7),
                                label: Text(
                                  'Converted to Bill',
                                  style: TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w800,
                                      color: Color(0xFF15803D)),
                                ),
                              )
                            else if (ord.status != 'Cancelled')
                              ElevatedButton.icon(
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: AppTheme.primary,
                                  foregroundColor: Colors.white,
                                ),
                                onPressed: () async {
                                  final messenger = ScaffoldMessenger.of(context);
                                  final sb = await ErpSalesInvoiceEditorDialog.show(
                                    context,
                                    sourceOrder: ord,
                                  );
                                  if (sb != null && mounted) {
                                    messenger.showSnackBar(
                                      SnackBar(
                                        content: Text(
                                          'Invoice #${sb.billNumber} generated (${CurrencyFormatter.format(sb.grandTotal)})!',
                                        ),
                                        backgroundColor: const Color(0xFF15803D),
                                      ),
                                    );
                                  }
                                },
                                icon: const Icon(Icons.receipt_long_rounded, size: 16),
                                label: const Text('Convert Order to Bill'),
                              ),
                          ],
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildSalesBillsTab(CollectionProvider provider) {
    final bills = provider.salesBills;
    return Padding(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Generated Sales Bills & GST Invoices',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                ),
              ),
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.purvaPrimary,
                  foregroundColor: Colors.white,
                ),
                onPressed: () async {
                  final sb = await ErpSalesInvoiceEditorDialog.show(context);
                  if (sb != null && mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text('Direct Sales Bill #${sb.billNumber} created!'),
                        backgroundColor: const Color(0xFF15803D),
                      ),
                    );
                  }
                },
                icon: const Icon(Icons.add_rounded, size: 18),
                label: const Text('New Direct Sales Bill'),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Expanded(
            child: bills.isEmpty
                ? const Center(
                    child: Text(
                      'No Sales Bills created yet.\nConvert a Booked Order or click "+ New Direct Sales Bill".',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Color(0xFF64748B)),
                    ),
                  )
                : ListView.separated(
                    itemCount: bills.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (ctx, i) {
                      final sb = bills[i];
                      final disp = provider.getDispatchForBill(sb.pendingBillId);
                      return Card(
                        elevation: 0,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                          side: const BorderSide(color: AppTheme.border),
                        ),
                        child: ExpansionTile(
                          title: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  '${sb.shopName} • #${sb.billNumber}',
                                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
                                ),
                              ),
                              Text(
                                CurrencyFormatter.format(sb.grandTotal),
                                style: const TextStyle(
                                    fontWeight: FontWeight.w900,
                                    color: Color(0xFF15803D)),
                              ),
                            ],
                          ),
                          subtitle: Text(
                            '${sb.firm} • ${DateFormat('dd MMM yyyy').format(sb.billDate)} • Route: ${sb.routeName} • ${sb.items.length} items (${sb.totalUnits} UT)${disp != null ? " • Driver: ${disp.driverName}" : " • Ready for Dispatch"}',
                            style: const TextStyle(fontSize: 11.5, color: Color(0xFF64748B)),
                          ),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              OutlinedButton.icon(
                                onPressed: () => SalesInvoicePdfService
                                    .printOrDownloadSalesInvoice(context, sb),
                                icon: const Icon(Icons.picture_as_pdf_outlined, size: 16),
                                label: const Text('GST Invoice PDF'),
                              ),
                            ],
                          ),
                          children: [
                            Padding(
                              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Divider(),
                                  for (final it in sb.items)
                                    Padding(
                                      padding: const EdgeInsets.symmetric(vertical: 2),
                                      child: Row(
                                        children: [
                                          Expanded(
                                            child: Text(
                                              '${it.displayName} (${it.cases}C ${it.units}U = ${it.totalUnits} ${it.unit})',
                                              style: const TextStyle(fontSize: 12),
                                            ),
                                          ),
                                          Text(
                                            'Rate ${it.rate.toStringAsFixed(2)} • GST ${it.gstPercent.toInt()}% • ${CurrencyFormatter.format(it.lineTotal)}',
                                            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                                          ),
                                        ],
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildStockMasterTab(CollectionProvider provider) {
    final all = OrderCatalogService.getProducts(
      firm: _stockFirmFilter == 'All' ? null : _stockFirmFilter,
      query: _stockQuery,
    );

    // Flatten products into rows (one row per variant for Dabur multi-pack SKUs, one row for standalone SKUs)
    final flatRows = <({
      CatalogProduct product,
      ProductPackVariant? variant,
      double stock,
      double pRate,
      double sRate,
      double mrp,
      double gst,
    })>[];

    for (final p in all) {
      if (p.hasVariants) {
        for (final v in p.variants) {
          final res = p.resolveVariant(v);
          flatRows.add((
            product: p,
            variant: v,
            stock: v.stock,
            pRate: res.purchaseRate,
            sRate: res.rate,
            mrp: res.mrp,
            gst: res.gstPercent,
          ));
        }
      } else {
        flatRows.add((
          product: p,
          variant: null,
          stock: p.stock,
          pRate: p.purchaseRate,
          sRate: p.rate,
          mrp: p.mrp,
          gst: p.gstPercent,
        ));
      }
    }

    final displayRows = flatRows.take(150).toList();

    return Padding(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 10,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SizedBox(
                width: 280,
                child: TextField(
                  controller: _stockSearchCtrl,
                  decoration: const InputDecoration(
                    hintText: 'Search Dabur / SKU stock & rates...',
                    prefixIcon: Icon(Icons.search, size: 18),
                    isDense: true,
                    border: OutlineInputBorder(),
                    filled: true,
                    fillColor: Colors.white,
                  ),
                  onChanged: (v) => setState(() => _stockQuery = v),
                ),
              ),
              ...['All', OrderCatalogService.purva, OrderCatalogService.manas].map(
                (f) => ChoiceChip(
                  label: Text(f == 'All' ? 'All Firms' : f),
                  selected: _stockFirmFilter == f,
                  onSelected: (_) => setState(() => _stockFirmFilter = f),
                ),
              ),
              Text(
                'Showing ${displayRows.length} of ${flatRows.length} SKU packs',
                style: const TextStyle(fontSize: 12, color: Color(0xFF64748B)),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Expanded(
            child: ListView.separated(
              itemCount: displayRows.length,
              separatorBuilder: (_, _) => const SizedBox(height: 6),
              itemBuilder: (ctx, i) {
                final item = displayRows[i];
                final label = item.variant != null
                    ? '${item.product.name} (${item.variant!.label})'
                    : item.product.name;
                final hasStk = item.stock > 0;
                return Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: AppTheme.border),
                  ),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 40,
                        height: 40,
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(6),
                          child: CatalogProductImage(
                            photoBase64: item.product.photoBase64,
                            photoUrl: item.product.photoUrl,
                            cacheWidth: 96,
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              label,
                              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13),
                            ),
                            Text(
                              '${item.product.firm} • ${item.product.company} • P.Rate ${item.pRate.toStringAsFixed(2)} • S.Rate ${item.sRate.toStringAsFixed(2)} • MRP ${item.mrp.toStringAsFixed(2)} • GST ${item.gst.toInt()}%',
                              style: const TextStyle(fontSize: 11.5, color: Color(0xFF64748B)),
                            ),
                          ],
                        ),
                      ),
                      Chip(
                        backgroundColor: hasStk
                            ? const Color(0xFFDCFCE7)
                            : const Color(0xFFFEE2E2),
                        label: Text(
                          'Stk: ${item.stock.toInt()}',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w800,
                            color: hasStk
                                ? const Color(0xFF15803D)
                                : const Color(0xFFB91C1C),
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      OutlinedButton(
                        onPressed: () => _showQuickStockRateDialog(
                          provider,
                          item.product,
                          item.variant,
                          item.stock,
                          item.pRate,
                          item.sRate,
                          item.mrp,
                          item.gst,
                        ),
                        child: const Text('Edit Stk / Rate', style: TextStyle(fontSize: 11.5)),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  void _showQuickStockRateDialog(
    CollectionProvider provider,
    CatalogProduct product,
    ProductPackVariant? variant,
    double stock,
    double pRate,
    double sRate,
    double mrp,
    double gst,
  ) {
    final stkCtrl = TextEditingController(text: '${stock.toInt()}');
    final pCtrl = TextEditingController(text: pRate > 0 ? pRate.toStringAsFixed(2) : '');
    final sCtrl = TextEditingController(text: sRate > 0 ? sRate.toStringAsFixed(2) : '');
    final mCtrl = TextEditingController(text: mrp > 0 ? mrp.toStringAsFixed(2) : '');
    double selectedGst = const [0.0, 5.0, 12.0, 18.0, 28.0].contains(gst) ? gst : 0.0;

    showDialog(
      context: context,
      builder: (dlgCtx) => StatefulBuilder(
        builder: (ctx, setDlgState) => AlertDialog(
          title: Text(
            variant != null ? '${product.name} (${variant.label})' : product.name,
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
          ),
          content: SizedBox(
            width: 360,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: stkCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Physical Stock (Units)',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: pCtrl,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        decoration: const InputDecoration(
                          labelText: 'Purchase Rate',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: sCtrl,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        decoration: const InputDecoration(
                          labelText: 'Sale Rate',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: mCtrl,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        decoration: const InputDecoration(
                          labelText: 'MRP',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: DropdownButtonFormField<double>(
                        initialValue: selectedGst,
                        decoration: const InputDecoration(
                          labelText: 'GST %',
                          border: OutlineInputBorder(),
                        ),
                        items: const [0.0, 5.0, 12.0, 18.0, 28.0]
                            .map((g) => DropdownMenuItem(value: g, child: Text('${g.toInt()}%')))
                            .toList(),
                        onChanged: (v) {
                          if (v != null) setDlgState(() => selectedGst = v);
                        },
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dlgCtx), child: const Text('Cancel')),
            ElevatedButton(
              onPressed: () async {
                await provider.adjustProductVariantStock(
                  productId: product.id,
                  variantLabel: variant?.label,
                  newStockUnits: double.tryParse(stkCtrl.text.trim()) ?? stock,
                  purchaseRate: double.tryParse(pCtrl.text.trim()),
                  saleRate: double.tryParse(sCtrl.text.trim()),
                  mrp: double.tryParse(mCtrl.text.trim()),
                  gstPercent: selectedGst,
                );
                if (dlgCtx.mounted) Navigator.pop(dlgCtx);
              },
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
  }
}
