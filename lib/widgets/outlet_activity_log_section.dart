import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../models/collection_model.dart';
import '../models/erp_billing_models.dart';
import '../models/order_model.dart';
import '../providers/collection_provider.dart';
import '../utils/currency_formatter.dart';
import '../utils/theme.dart';

enum OutletActivityFilter { all, orders, payments }

/// Shared expandable chronological Activity Log matching the field reference
/// layout: filter pills (`All`, `Order`, `Rs`) + collapsible date headers with
/// arrows revealing itemized `Sku Name | Rate | Case | Unit | Amount` tables.
class OutletActivityLogSection extends StatefulWidget {
  final String shopId;
  final String repeatActionLabel;
  final void Function(SalesOrderModel order)? onRepeatOrder;

  const OutletActivityLogSection({
    super.key,
    required this.shopId,
    this.repeatActionLabel = 'Repeat',
    this.onRepeatOrder,
  });

  @override
  State<OutletActivityLogSection> createState() =>
      _OutletActivityLogSectionState();
}

class _OutletActivityLogSectionState extends State<OutletActivityLogSection> {
  OutletActivityFilter _filter = OutletActivityFilter.all;
  final Set<String> _expandedDateKeys = <String>{};
  bool _initializedExpanded = false;

  String _dateKey(DateTime dt) =>
      '${dt.year}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<CollectionProvider>();
    final orders = provider.getPreviousOrdersForShop(widget.shopId, limit: 100);
    final salesBills = provider.salesBills
        .where((sb) {
          if (sb.shopId != widget.shopId) return false;
          final st = sb.status.trim().toLowerCase();
          return st != 'cancelled' && st != 'canceled';
        })
        .toList()
      ..sort((a, b) => b.billDate.compareTo(a.billDate));
    final collections = provider.collections
        .where((c) => c.shopId == widget.shopId)
        .toList()
      ..sort((a, b) => b.collectedAt.compareTo(a.collectedAt));

    final Map<String, _DayBucket> buckets = {};

    if (_filter == OutletActivityFilter.all ||
        _filter == OutletActivityFilter.orders) {
      for (final ord in orders) {
        final key = _dateKey(ord.orderDate);
        buckets
            .putIfAbsent(key, () => _DayBucket(date: ord.orderDate))
            .orders
            .add(ord);
      }
      for (final sb in salesBills) {
        final alreadyLinkedOrder =
            sb.orderId != null && orders.any((o) => o.id == sb.orderId);
        if (alreadyLinkedOrder) continue;
        final key = _dateKey(sb.billDate);
        buckets
            .putIfAbsent(key, () => _DayBucket(date: sb.billDate))
            .directBills
            .add(sb);
      }
    }

    if (_filter == OutletActivityFilter.all ||
        _filter == OutletActivityFilter.payments) {
      for (final col in collections) {
        final key = _dateKey(col.collectedAt);
        buckets
            .putIfAbsent(key, () => _DayBucket(date: col.collectedAt))
            .collections
            .add(col);
      }
    }

    final sortedKeys = buckets.keys.toList()..sort((a, b) => b.compareTo(a));
    if (!_initializedExpanded && sortedKeys.isNotEmpty) {
      _expandedDateKeys.add(sortedKeys.first);
      _initializedExpanded = true;
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Activity Log & Previous Orders',
          style: TextStyle(
            fontWeight: FontWeight.w800,
            fontSize: 15,
            color: Color(0xFF0F172A),
          ),
        ),
        const SizedBox(height: 10),
        // Filter Chips (All | Order | Rs)
        Row(
          children: [
            _buildFilterChip(
              label: 'All',
              selected: _filter == OutletActivityFilter.all,
              onTap: () => setState(() => _filter = OutletActivityFilter.all),
            ),
            const SizedBox(width: 8),
            _buildFilterChip(
              label: 'Order',
              selected: _filter == OutletActivityFilter.orders,
              onTap: () => setState(() => _filter = OutletActivityFilter.orders),
            ),
            const SizedBox(width: 8),
            _buildFilterChip(
              label: 'Rs',
              selected: _filter == OutletActivityFilter.payments,
              onTap: () =>
                  setState(() => _filter = OutletActivityFilter.payments),
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (sortedKeys.isEmpty)
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Colors.grey.shade200),
            ),
            child: const Center(
              child: Text(
                'No previous activity recorded for this outlet.',
                style: TextStyle(color: Colors.grey, fontSize: 13),
              ),
            ),
          )
        else
          Container(
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: const Color(0xFFE2E8F0)),
            ),
            child: Column(
              children: [
                for (int i = 0; i < sortedKeys.length; i++) ...[
                  if (i > 0) const Divider(height: 1),
                  _buildDateAccordion(
                    keyStr: sortedKeys[i],
                    bucket: buckets[sortedKeys[i]]!,
                  ),
                ],
              ],
            ),
          ),
      ],
    );
  }

  Widget _buildFilterChip({
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(20),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        decoration: BoxDecoration(
          color: selected ? const Color(0xFFEFF6FF) : Colors.white,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: selected ? const Color(0xFF15429E) : const Color(0xFFCBD5E1),
            width: selected ? 1.4 : 1.0,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            color: selected ? const Color(0xFF15429E) : const Color(0xFF475569),
          ),
        ),
      ),
    );
  }

  Widget _buildDateAccordion({
    required String keyStr,
    required _DayBucket bucket,
  }) {
    final isExpanded = _expandedDateKeys.contains(keyStr);
    final dateTitle = DateFormat('EEEE, dd MMMM yyyy').format(bucket.date);
    final totalEntries = bucket.orders.length +
        bucket.directBills.length +
        bucket.collections.length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InkWell(
          key: ValueKey('outlet_date_arrow_$keyStr'),
          onTap: () {
            setState(() {
              if (isExpanded) {
                _expandedDateKeys.remove(keyStr);
              } else {
                _expandedDateKeys.add(keyStr);
              }
            });
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
            child: Row(
              children: [
                Icon(
                  isExpanded
                      ? Icons.arrow_drop_down_rounded
                      : Icons.arrow_right_rounded,
                  size: 22,
                  color: const Color(0xFF475569),
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: Text(
                    dateTitle,
                    style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 13.5,
                      color: Color(0xFF0F172A),
                    ),
                  ),
                ),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF1F5F9),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    '$totalEntries',
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF475569),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        if (isExpanded)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 14, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final ord in bucket.orders) _buildOrderEntry(ord),
                for (final sb in bucket.directBills) _buildSalesBillEntry(sb),
                for (final col in bucket.collections)
                  _buildCollectionEntry(col),
              ],
            ),
          ),
      ],
    );
  }

  Widget _buildOrderEntry(SalesOrderModel ord) {
    final bool isBilled = ord.status == 'Billed';
    final bool isNoOrder = ord.isNoOrder;
    final timeStr = DateFormat('hh:mm a').format(ord.orderDate);
    final totalAmount = ord.items.fold<double>(
      0.0,
      (s, it) => s + it.subtotal,
    );

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: isNoOrder ? const Color(0xFFFFFBEB) : const Color(0xFFFAFAFA),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: isNoOrder ? const Color(0xFFFDE68A) : const Color(0xFFE2E8F0),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  color: isNoOrder
                      ? const Color(0xFFD97706)
                      : (isBilled
                            ? const Color(0xFF16A34A)
                            : const Color(0xFF2563EB)),
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 6),
              Text(
                isNoOrder ? 'No Order Visit' : 'Order',
                style: const TextStyle(
                  fontWeight: FontWeight.w800,
                  fontSize: 13.5,
                  color: Color(0xFF0F172A),
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: isNoOrder
                      ? const Color(0xFFFEF3C7)
                      : (isBilled
                            ? const Color(0xFFDCFCE7)
                            : const Color(0xFFDBEAFE)),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  isNoOrder
                      ? 'No Order'
                      : (isBilled ? 'Fulfilled' : ord.status),
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                    color: isNoOrder
                        ? const Color(0xFFB45309)
                        : (isBilled
                              ? const Color(0xFF166534)
                              : const Color(0xFF1E40AF)),
                  ),
                ),
              ),
              const Spacer(),
              if (widget.onRepeatOrder != null && !isNoOrder && ord.items.isNotEmpty)
                TextButton(
                  style: TextButton.styleFrom(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  onPressed: () => widget.onRepeatOrder!(ord),
                  child: Text(
                    widget.repeatActionLabel,
                    style: const TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            'Order ID: ${ord.orderNumber}',
            style: const TextStyle(fontSize: 11.5, color: Color(0xFF475569)),
          ),
          Text(
            'Time: $timeStr • ${ord.firm == "Purva Enterprises" ? "Purva" : "Manas"} • By: ${ord.salesmanName}',
            style: const TextStyle(fontSize: 11.5, color: Color(0xFF64748B)),
          ),
          if (isNoOrder && (ord.noOrderReason?.isNotEmpty ?? false)) ...[
            const SizedBox(height: 6),
            Text(
              'Reason: ${ord.noOrderReason}',
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: Color(0xFFB45309),
              ),
            ),
          ],
          if (ord.items.isNotEmpty) ...[
            const SizedBox(height: 8),
            _buildSkuItemsTable(
              rows: [
                for (final it in ord.items)
                  (
                    name: it.displayName,
                    rate: it.rate,
                    cases: it.cases,
                    units: it.units,
                    amount: it.subtotal,
                  ),
              ],
              totalCases: ord.totalCases,
              totalUnits: ord.totalLooseUnits,
              grandAmount: totalAmount,
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildSalesBillEntry(SalesBillModel sb) {
    final totalAmount = sb.grandTotal;
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: const Color(0xFFF0FDF4),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFFBBF7D0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.receipt_long_rounded,
                  size: 14, color: Color(0xFF15803D)),
              const SizedBox(width: 6),
              Text(
                'Invoice #${sb.billNumber}',
                style: const TextStyle(
                  fontWeight: FontWeight.w800,
                  fontSize: 13,
                  color: Color(0xFF14532D),
                ),
              ),
              const Spacer(),
              Text(
                sb.firm == 'Purva Enterprises' ? 'Purva' : 'Manas',
                style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF15803D)),
              ),
            ],
          ),
          if (sb.items.isNotEmpty) ...[
            const SizedBox(height: 8),
            _buildSkuItemsTable(
              rows: [
                for (final it in sb.items)
                  (
                    name: it.displayName,
                    rate: it.rate,
                    cases: it.cases,
                    units: it.units,
                    amount: it.lineTotal,
                  ),
              ],
              totalCases: sb.totalCases,
              totalUnits: sb.totalLooseUnits,
              grandAmount: totalAmount,
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildCollectionEntry(CollectionModel col) {
    final timeStr = DateFormat('hh:mm a').format(col.collectedAt);
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Row(
        children: [
          const Icon(Icons.payments_outlined,
              size: 16, color: AppTheme.cashColor),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Payment • Bill #${col.billNumber}',
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 12.5,
                    color: Color(0xFF0F172A),
                  ),
                ),
                Text(
                  '$timeStr • ${col.paymentMode.displayName} • ${col.salesmanName}',
                  style: const TextStyle(
                      fontSize: 11, color: Color(0xFF64748B)),
                ),
              ],
            ),
          ),
          Text(
            CurrencyFormatter.format(col.collectedAmount),
            style: const TextStyle(
              fontWeight: FontWeight.w800,
              fontSize: 13,
              color: AppTheme.cashColor,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSkuItemsTable({
    required List<
            ({String name, double rate, int cases, int units, double amount})>
        rows,
    required int totalCases,
    required int totalUnits,
    required double grandAmount,
  }) {
    const headerStyle = TextStyle(
      fontSize: 11,
      fontWeight: FontWeight.w700,
      color: Color(0xFF475569),
    );
    const cellStyle = TextStyle(fontSize: 11.5, color: Color(0xFF0F172A));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Divider(height: 8),
        const Row(
          children: [
            Expanded(flex: 5, child: Text('Sku Name', style: headerStyle)),
            Expanded(
              flex: 2,
              child: Text('Rate', textAlign: TextAlign.right, style: headerStyle),
            ),
            Expanded(
              flex: 2,
              child: Text('Case', textAlign: TextAlign.right, style: headerStyle),
            ),
            Expanded(
              flex: 2,
              child: Text('Unit', textAlign: TextAlign.right, style: headerStyle),
            ),
            Expanded(
              flex: 3,
              child:
                  Text('Amount', textAlign: TextAlign.right, style: headerStyle),
            ),
          ],
        ),
        const SizedBox(height: 4),
        for (final r in rows)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 2.5),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  flex: 5,
                  child: Text(
                    r.name,
                    style: cellStyle.copyWith(fontWeight: FontWeight.w600),
                  ),
                ),
                Expanded(
                  flex: 2,
                  child: Text(
                    r.rate > 0 ? r.rate.toStringAsFixed(2) : '-',
                    textAlign: TextAlign.right,
                    style: cellStyle,
                  ),
                ),
                Expanded(
                  flex: 2,
                  child: Text(
                    '${r.cases}',
                    textAlign: TextAlign.right,
                    style: cellStyle,
                  ),
                ),
                Expanded(
                  flex: 2,
                  child: Text(
                    '${r.units}',
                    textAlign: TextAlign.right,
                    style: cellStyle,
                  ),
                ),
                Expanded(
                  flex: 3,
                  child: Text(
                    r.amount > 0 ? r.amount.toStringAsFixed(2) : '-',
                    textAlign: TextAlign.right,
                    style: cellStyle.copyWith(fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
          ),
        const Divider(height: 10),
        Row(
          children: [
            const Expanded(
              flex: 7,
              child: Text(
                'Total',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                  color: Color(0xFF0F172A),
                ),
              ),
            ),
            Expanded(
              flex: 2,
              child: Text(
                '$totalCases',
                textAlign: TextAlign.right,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
            Expanded(
              flex: 2,
              child: Text(
                '$totalUnits',
                textAlign: TextAlign.right,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
            Expanded(
              flex: 3,
              child: Text(
                grandAmount > 0 ? grandAmount.toStringAsFixed(2) : '-',
                textAlign: TextAlign.right,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w900,
                  color: Color(0xFF0F172A),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _DayBucket {
  final DateTime date;
  final List<SalesOrderModel> orders = [];
  final List<SalesBillModel> directBills = [];
  final List<CollectionModel> collections = [];

  _DayBucket({required this.date});
}
