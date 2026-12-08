import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../models/pending_bill_model.dart';
import '../providers/auth_provider.dart';
import '../providers/collection_provider.dart';
import '../services/sales_invoice_pdf_service.dart';
import '../utils/currency_formatter.dart';
import '../utils/marathi_search_helper.dart';
import '../utils/theme.dart';

/// Dedicated Delivery Process Tracker in Billing ERP:
/// Select Date + Driver Login -> Vehicle auto-populates from that date's run ->
/// see Delivered / Pending / Cancelled counts out of total bills given, and
/// move Pending bills back into Dispatch Assign with a Pending date tag.
class ErpDeliveryProcessPanel extends StatefulWidget {
  final VoidCallback? onSwitchToAssign;
  final ValueNotifier<String>? firmNotifier;

  const ErpDeliveryProcessPanel({
    super.key,
    this.onSwitchToAssign,
    this.firmNotifier,
  });

  @override
  State<ErpDeliveryProcessPanel> createState() =>
      _ErpDeliveryProcessPanelState();
}

class _ErpDeliveryProcessPanelState extends State<ErpDeliveryProcessPanel> {
  DateTime _selectedDate = DateTime.now();
  bool _allDates = false;
  String _selectedDriverId = 'ALL';
  String _selectedVehicleFilter = 'AUTO'; // 'AUTO' / 'ALL' / specific vehicle
  String _statusFilter = 'All'; // 'All' | 'Delivered' | 'Pending' | 'Cancelled'
  String _searchQuery = '';
  final TextEditingController _searchCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    widget.firmNotifier?.addListener(_onExternalFirmChanged);
  }

  @override
  void didUpdateWidget(covariant ErpDeliveryProcessPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.firmNotifier != widget.firmNotifier) {
      oldWidget.firmNotifier?.removeListener(_onExternalFirmChanged);
      widget.firmNotifier?.addListener(_onExternalFirmChanged);
    }
  }

  void _onExternalFirmChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    widget.firmNotifier?.removeListener(_onExternalFirmChanged);
    _searchCtrl.dispose();
    super.dispose();
  }

  bool _isSameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<CollectionProvider>();
    final auth = context.watch<AuthProvider>();
    final drivers = auth.users.where((u) => u.isActive && u.isDriver).toList();
    final billById = <String, PendingBillModel>{
      for (final b in provider.allPendingBills) b.id: b,
    };

    // 1. Scope dispatches by active Firm, selected Date + Driver Login
    final activeFirm = widget.firmNotifier?.value;
    final dateAndDriverScoped = provider.deliveryDispatches.where((d) {
      if (activeFirm != null &&
          billById[d.pendingBillId]?.businessName != activeFirm) {
        return false;
      }
      if (!_allDates && !_isSameDay(d.dispatchDate, _selectedDate)) {
        return false;
      }
      if (_selectedDriverId != 'ALL' && d.driverId != _selectedDriverId) {
        return false;
      }
      return true;
    }).toList();

    // Auto-detected vehicles for the selected Date + Login
    final detectedVehicles = dateAndDriverScoped
        .map((d) => d.vehicleNo.trim())
        .where((v) => v.isNotEmpty)
        .toSet()
        .toList()
      ..sort();
    final String autoVehicleDisplay = detectedVehicles.isEmpty
        ? 'No Vehicle Tagged'
        : detectedVehicles.join(', ');

    final scopedByVehicle = (_selectedVehicleFilter == 'AUTO' ||
            _selectedVehicleFilter == 'ALL' ||
            !detectedVehicles.contains(_selectedVehicleFilter))
        ? dateAndDriverScoped
        : dateAndDriverScoped
            .where((d) => d.vehicleNo.trim() == _selectedVehicleFilter)
            .toList();

    final deliveredCount = scopedByVehicle.where((d) => d.isDelivered).length;
    final pendingCount = scopedByVehicle
        .where((d) => d.isActiveForDriver || d.isPendingReassign)
        .length;
    final cancelledCount = scopedByVehicle.where((d) => d.isCancelled).length;
    final totalGivenCount = scopedByVehicle.length;

    final filtered = scopedByVehicle.where((d) {
      if (_statusFilter == 'Delivered' && !d.isDelivered) return false;
      if (_statusFilter == 'Pending' &&
          !d.isActiveForDriver &&
          !d.isPendingReassign) {
        return false;
      }
      if (_statusFilter == 'Cancelled' && !d.isCancelled) return false;

      if (_searchQuery.trim().isNotEmpty) {
        final q = _searchQuery.trim().toLowerCase();
        final shopEn = provider.formatBillingDisplay(d.shopName).toLowerCase();
        if (!MarathiSearchHelper.matches(d.shopName, q) &&
            !shopEn.contains(q) &&
            !d.billNumber.toLowerCase().contains(q) &&
            !d.driverName.toLowerCase().contains(q) &&
            !d.vehicleNo.toLowerCase().contains(q)) {
          return false;
        }
      }
      return true;
    }).toList()
      ..sort((a, b) => b.dispatchDate.compareTo(a.dispatchDate));

    final givenAmount = scopedByVehicle.fold<double>(
      0.0,
      (s, d) => s + (billById[d.pendingBillId]?.totalAmount ?? 0.0),
    );

    return Padding(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Controls Header: Date -> Driver Login -> Auto Vehicle -> Status Chips
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppTheme.border),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          icon: const Icon(Icons.chevron_left),
                          tooltip: 'Previous Day',
                          onPressed: () => setState(() {
                            _allDates = false;
                            _selectedDate = _selectedDate.subtract(
                              const Duration(days: 1),
                            );
                          }),
                        ),
                        InkWell(
                          onTap: () async {
                            final picked = await showDatePicker(
                              context: context,
                              initialDate: _selectedDate,
                              firstDate: DateTime(2020),
                              lastDate: DateTime(2035),
                            );
                            if (picked != null) {
                              setState(() {
                                _allDates = false;
                                _selectedDate = picked;
                              });
                            }
                          },
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 7,
                            ),
                            decoration: BoxDecoration(
                              color: _allDates
                                  ? const Color(0xFFF1F5F9)
                                  : const Color(0xFFEFF6FF),
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                color: const Color(0xFFBFDBFE),
                              ),
                            ),
                            child: Text(
                              _allDates
                                  ? 'All Dates'
                                  : DateFormat('dd MMM yyyy')
                                      .format(_selectedDate),
                              style: const TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 12.5,
                              ),
                            ),
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.chevron_right),
                          tooltip: 'Next Day',
                          onPressed: () => setState(() {
                            _allDates = false;
                            _selectedDate =
                                _selectedDate.add(const Duration(days: 1));
                          }),
                        ),
                        FilterChip(
                          label: const Text(
                            'All Dates',
                            style: TextStyle(fontSize: 12),
                          ),
                          selected: _allDates,
                          onSelected: (v) => setState(() => _allDates = v),
                        ),
                      ],
                    ),
                    SizedBox(
                      width: 220,
                      child: DropdownButtonFormField<String>(
                        key: ValueKey('dp_driver_$_selectedDriverId'),
                        initialValue: _selectedDriverId == 'ALL' ||
                                drivers.any((d) => d.id == _selectedDriverId)
                            ? _selectedDriverId
                            : 'ALL',
                        isExpanded: true,
                        isDense: true,
                        decoration: const InputDecoration(
                          labelText: 'Driver / Login',
                          border: OutlineInputBorder(),
                        ),
                        items: [
                          const DropdownMenuItem(
                            value: 'ALL',
                            child: Text('All Logins (Drivers)'),
                          ),
                          ...drivers.map(
                            (d) => DropdownMenuItem(
                              value: d.id,
                              child: Text(
                                '${d.plainName} (${d.phone})',
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ),
                        ],
                        onChanged: (v) => setState(() {
                          _selectedDriverId = v ?? 'ALL';
                          _selectedVehicleFilter = 'AUTO';
                        }),
                      ),
                    ),
                    // Auto Vehicle Indicator / Selector
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF0F9FF),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: const Color(0xFFBAE6FD)),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            Icons.local_shipping_outlined,
                            size: 16,
                            color: Color(0xFF0369A1),
                          ),
                          const SizedBox(width: 6),
                          Text(
                            'Vehicle: $autoVehicleDisplay',
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF0369A1),
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (detectedVehicles.length > 1)
                      SizedBox(
                        width: 170,
                        child: DropdownButtonFormField<String>(
                          key: ValueKey('dp_veh_$_selectedVehicleFilter'),
                          initialValue:
                              detectedVehicles.contains(_selectedVehicleFilter)
                                  ? _selectedVehicleFilter
                                  : 'AUTO',
                          isExpanded: true,
                          isDense: true,
                          decoration: const InputDecoration(
                            labelText: 'Filter Vehicle',
                            border: OutlineInputBorder(),
                          ),
                          items: [
                            const DropdownMenuItem(
                              value: 'AUTO',
                              child: Text('All Detected'),
                            ),
                            ...detectedVehicles.map(
                              (v) => DropdownMenuItem(
                                value: v,
                                child: Text(v, overflow: TextOverflow.ellipsis),
                              ),
                            ),
                          ],
                          onChanged: (v) => setState(
                            () => _selectedVehicleFilter = v ?? 'AUTO',
                          ),
                        ),
                      ),
                    SizedBox(
                      width: 210,
                      child: TextField(
                        controller: _searchCtrl,
                        decoration: const InputDecoration(
                          hintText: 'Search outlet / bill #...',
                          prefixIcon: Icon(Icons.search, size: 18),
                          isDense: true,
                          border: OutlineInputBorder(),
                        ),
                        onChanged: (v) => setState(() => _searchQuery = v),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                // Live 4-KPI Status Bar + Filter Taps
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    _StatusSummaryChip(
                      label: 'Given: $totalGivenCount',
                      sub: CurrencyFormatter.format(givenAmount),
                      color: const Color(0xFF1E3A8A),
                      bgColor: const Color(0xFFEFF6FF),
                      selected: _statusFilter == 'All',
                      onTap: () => setState(() => _statusFilter = 'All'),
                    ),
                    _StatusSummaryChip(
                      label: 'Delivered: $deliveredCount',
                      sub: totalGivenCount > 0
                          ? '${((deliveredCount / totalGivenCount) * 100).round()}%'
                          : '0%',
                      color: const Color(0xFF15803D),
                      bgColor: const Color(0xFFDCFCE7),
                      selected: _statusFilter == 'Delivered',
                      onTap: () => setState(() => _statusFilter = 'Delivered'),
                    ),
                    _StatusSummaryChip(
                      label: 'Pending: $pendingCount',
                      sub: 'Out / Re-assign',
                      color: const Color(0xFFD97706),
                      bgColor: const Color(0xFFFEF3C7),
                      selected: _statusFilter == 'Pending',
                      onTap: () => setState(() => _statusFilter = 'Pending'),
                    ),
                    _StatusSummaryChip(
                      label: 'Cancelled: $cancelledCount',
                      sub: 'Returned',
                      color: const Color(0xFFDC2626),
                      bgColor: const Color(0xFFFEE2E2),
                      selected: _statusFilter == 'Cancelled',
                      onTap: () => setState(() => _statusFilter = 'Cancelled'),
                    ),
                    if (_selectedDriverId != 'ALL' &&
                        scopedByVehicle.isNotEmpty)
                      OutlinedButton.icon(
                        icon: const Icon(Icons.print_outlined, size: 16),
                        label: const Text('Trip PDF'),
                        onPressed: () {
                          final driverUser = drivers.firstWhere(
                            (u) => u.id == _selectedDriverId,
                          );
                          final bills = scopedByVehicle
                              .map((d) => billById[d.pendingBillId])
                              .whereType<PendingBillModel>()
                              .toList();
                          if (bills.isEmpty) return;
                          SalesInvoicePdfService.printOrDownloadDriverTripSheet(
                            context,
                            driverName: driverUser.plainName,
                            vehicleNo: autoVehicleDisplay,
                            dispatchDate: _selectedDate,
                            bills: bills,
                            shops: provider.allShops,
                          );
                        },
                      ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          // Status List
          Expanded(
            child: filtered.isEmpty
                ? Center(
                    child: Text(
                      'No delivery records match this date, login & status filter.',
                      style: TextStyle(
                        color: Colors.blueGrey.shade600,
                        fontSize: 13,
                      ),
                    ),
                  )
                : ListView.separated(
                    itemCount: filtered.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (ctx, i) {
                      final d = filtered[i];
                      final bill = billById[d.pendingBillId];
                      final shopDisplay = provider.formatBillingDisplay(
                        bill?.shopName ?? d.shopName,
                      );
                      final actor = auth.currentUser ??
                          (drivers.isNotEmpty
                              ? drivers.first
                              : null);

                      final Color tagBg;
                      final Color tagFg;
                      final String tagText;
                      if (d.status == 'delivered_paid') {
                        tagBg = const Color(0xFFDCFCE7);
                        tagFg = const Color(0xFF15803D);
                        tagText = 'Delivered (Paid)';
                      } else if (d.isDelivered) {
                        tagBg = const Color(0xFFD1FAE5);
                        tagFg = const Color(0xFF047857);
                        tagText =
                            'Delivered • Due ${CurrencyFormatter.format(bill?.balanceDue ?? 0)}';
                      } else if (d.isPendingReassign) {
                        tagBg = const Color(0xFFFEF3C7);
                        tagFg = const Color(0xFF92400E);
                        tagText =
                            'Pending (Re-assign • ${DateFormat("dd MMM").format(d.dispatchDate)})';
                      } else if (d.isCancelled) {
                        tagBg = const Color(0xFFFEE2E2);
                        tagFg = const Color(0xFFB91C1C);
                        tagText = 'Cancelled';
                      } else {
                        tagBg = const Color(0xFFE0F2FE);
                        tagFg = const Color(0xFF0369A1);
                        tagText = 'Out for Delivery';
                      }

                      return Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: AppTheme.border),
                        ),
                        child: Wrap(
                          spacing: 10,
                          runSpacing: 8,
                          alignment: WrapAlignment.spaceBetween,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            ConstrainedBox(
                              constraints: const BoxConstraints(
                                minWidth: 220,
                                maxWidth: 460,
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    '$shopDisplay • #${d.billNumber}',
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w800,
                                      fontSize: 13.5,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    '${DateFormat("dd MMM yyyy").format(d.dispatchDate)} • ${provider.formatBillingDisplay(d.driverName)}${d.vehicleNo.isNotEmpty ? " (${d.vehicleNo})" : ""} • ${d.businessName} • ${provider.formatBillingDisplay(d.routeName)}',
                                    style: const TextStyle(
                                      fontSize: 11.5,
                                      color: Color(0xFF64748B),
                                    ),
                                  ),
                                  if (d.note != null && d.note!.trim().isNotEmpty)
                                    Text(
                                      'Note: ${d.note}',
                                      style: const TextStyle(
                                        fontSize: 11,
                                        color: Color(0xFF475569),
                                        fontStyle: FontStyle.italic,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 9,
                                    vertical: 4,
                                  ),
                                  decoration: BoxDecoration(
                                    color: tagBg,
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Text(
                                    tagText,
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w800,
                                      color: tagFg,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Text(
                                  CurrencyFormatter.format(
                                    bill?.totalAmount ?? 0.0,
                                  ),
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w900,
                                    fontSize: 13.5,
                                  ),
                                ),
                              ],
                            ),
                            Wrap(
                              spacing: 6,
                              children: [
                                if (!d.isPendingReassign && !d.isCancelled)
                                  OutlinedButton.icon(
                                    key: ValueKey('dp_reassign_${d.pendingBillId}'),
                                    style: OutlinedButton.styleFrom(
                                      foregroundColor: const Color(0xFFD97706),
                                      side: const BorderSide(
                                        color: Color(0xFFFCD34D),
                                      ),
                                      visualDensity: VisualDensity.compact,
                                    ),
                                    icon: const Icon(Icons.replay_outlined, size: 15),
                                    label: const Text('Pending (Assign)', style: TextStyle(fontSize: 11)),
                                    onPressed: (bill == null || actor == null)
                                        ? null
                                        : () async {
                                            await provider
                                                .markDeliveryRescheduled(
                                              bill: bill,
                                              driver: actor,
                                              note:
                                                  'Pending from ${DateFormat("dd MMM").format(d.dispatchDate)}',
                                            );
                                            if (context.mounted) {
                                              ScaffoldMessenger.of(context)
                                                  .showSnackBar(
                                                SnackBar(
                                                  content: Text(
                                                    'Bill #${d.billNumber} moved to Assign with Pending (${DateFormat("dd MMM").format(d.dispatchDate)}) tag',
                                                  ),
                                                  backgroundColor:
                                                      const Color(0xFFD97706),
                                                ),
                                              );
                                            }
                                          },
                                  ),
                                if (!d.isDelivered && !d.isCancelled)
                                  OutlinedButton.icon(
                                    key: ValueKey('dp_delivered_${d.pendingBillId}'),
                                    style: OutlinedButton.styleFrom(
                                      foregroundColor: const Color(0xFF15803D),
                                      side: const BorderSide(
                                        color: Color(0xFF86EFAC),
                                      ),
                                      visualDensity: VisualDensity.compact,
                                    ),
                                    icon: const Icon(Icons.check_circle_outline, size: 15),
                                    label: const Text('Delivered', style: TextStyle(fontSize: 11)),
                                    onPressed: (bill == null || actor == null)
                                        ? null
                                        : () => provider.markDeliveryPending(
                                              bill: bill,
                                              driver: actor,
                                              note: 'Marked Delivered by Office',
                                            ),
                                  ),
                                if (!d.isCancelled)
                                  OutlinedButton.icon(
                                    key: ValueKey('dp_cancel_${d.pendingBillId}'),
                                    style: OutlinedButton.styleFrom(
                                      foregroundColor: AppTheme.balanceDueColor,
                                      side: const BorderSide(
                                        color: Color(0xFFFCA5A5),
                                      ),
                                      visualDensity: VisualDensity.compact,
                                    ),
                                    icon: const Icon(Icons.cancel_outlined, size: 15),
                                    label: const Text('Cancel', style: TextStyle(fontSize: 11)),
                                    onPressed: (bill == null || actor == null)
                                        ? null
                                        : () => provider.markDeliveryCancelled(
                                              bill: bill,
                                              actor: actor,
                                            ),
                                  ),
                              ],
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
}

class _StatusSummaryChip extends StatelessWidget {
  final String label;
  final String sub;
  final Color color;
  final Color bgColor;
  final bool selected;
  final VoidCallback onTap;

  const _StatusSummaryChip({
    required this.label,
    required this.sub,
    required this.color,
    required this.bgColor,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: bgColor,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: selected ? color : color.withValues(alpha: 0.35),
            width: selected ? 2.0 : 1.0,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              style: TextStyle(
                fontWeight: FontWeight.w900,
                fontSize: 12.5,
                color: color,
              ),
            ),
            const SizedBox(width: 6),
            Text(
              '($sub)',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: color.withValues(alpha: 0.85),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
