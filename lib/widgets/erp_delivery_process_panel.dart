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
    final detectedVehicles =
        dateAndDriverScoped
            .map((d) => d.vehicleNo.trim())
            .where((v) => v.isNotEmpty)
            .toSet()
            .toList()
          ..sort();
    final String autoVehicleDisplay = detectedVehicles.isEmpty
        ? 'No Vehicle Tagged'
        : detectedVehicles.join(', ');

    final scopedByVehicle =
        (_selectedVehicleFilter == 'AUTO' ||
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
    }).toList()..sort((a, b) => b.dispatchDate.compareTo(a.dispatchDate));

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
                                  : DateFormat(
                                      'dd MMM yyyy',
                                    ).format(_selectedDate),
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
                            _selectedDate = _selectedDate.add(
                              const Duration(days: 1),
                            );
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
                        initialValue:
                            _selectedDriverId == 'ALL' ||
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
                      color: const Color(0xFF15803D),
                      bgColor: const Color(0xFFDCFCE7),
                      selected: _statusFilter == 'Delivered',
                      onTap: () => setState(() => _statusFilter = 'Delivered'),
                    ),
                    _StatusSummaryChip(
                      label: 'Pending: $pendingCount',
                      color: const Color(0xFFD97706),
                      bgColor: const Color(0xFFFEF3C7),
                      selected: _statusFilter == 'Pending',
                      onTap: () => setState(() => _statusFilter = 'Pending'),
                    ),
                    _StatusSummaryChip(
                      label: 'Cancelled: $cancelledCount',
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
            child: LayoutBuilder(
              builder: (context, constraints) {
                final tableWidth = constraints.maxWidth < 1120
                    ? 1120.0
                    : constraints.maxWidth;
                final table = SizedBox(
                  width: tableWidth,
                  height: constraints.maxHeight,
                  child: Column(
                    children: [
                      Container(
                        key: const ValueKey('delivery_process_table_header'),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 10,
                        ),
                        color: const Color(0xFF1D4B8F),
                        child: const Row(
                          children: [
                            _DeliveryTableHeaderCell(label: 'Date', flex: 2),
                            _DeliveryTableHeaderCell(
                              label: 'Invoice No.',
                              flex: 2,
                            ),
                            _DeliveryTableHeaderCell(
                              label: 'Outlet Name',
                              flex: 4,
                            ),
                            _DeliveryTableHeaderCell(
                              label: 'Amount',
                              flex: 2,
                              align: TextAlign.right,
                            ),
                            _DeliveryTableHeaderCell(label: 'Status', flex: 3),
                            _DeliveryTableHeaderCell(
                              label: 'Vehicle No.',
                              flex: 2,
                            ),
                            _DeliveryTableHeaderCell(label: 'Actions', flex: 4),
                          ],
                        ),
                      ),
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
                                separatorBuilder: (_, _) => const Divider(
                                  height: 1,
                                  color: Color(0xFFCBD5E1),
                                ),
                                itemBuilder: (ctx, i) {
                                  final d = filtered[i];
                                  final bill = billById[d.pendingBillId];
                                  final shopDisplay = provider
                                      .formatBillingDisplay(
                                        bill?.shopName ?? d.shopName,
                                      );
                                  final actor =
                                      auth.currentUser ??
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
                                    tagText = 'Pending';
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
                                    key: ValueKey(
                                      'delivery_process_row_${d.pendingBillId}',
                                    ),
                                    color: i.isEven
                                        ? Colors.white
                                        : const Color(0xFFF8FAFC),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                      vertical: 8,
                                    ),
                                    child: Row(
                                      children: [
                                        _DeliveryTableBodyCell(
                                          flex: 2,
                                          child: Text(
                                            DateFormat(
                                              'dd MMM yyyy',
                                            ).format(d.dispatchDate),
                                            style: const TextStyle(
                                              fontSize: 12,
                                              color: Color(0xFF334155),
                                            ),
                                          ),
                                        ),
                                        _DeliveryTableBodyCell(
                                          flex: 2,
                                          child: Text(
                                            d.billNumber,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              fontSize: 12,
                                              fontWeight: FontWeight.w800,
                                              color: Color(0xFF1D4B8F),
                                            ),
                                          ),
                                        ),
                                        _DeliveryTableBodyCell(
                                          flex: 4,
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                shopDisplay,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: const TextStyle(
                                                  fontSize: 12.5,
                                                  fontWeight: FontWeight.w800,
                                                ),
                                              ),
                                              Text(
                                                '${d.businessName} • ${provider.formatBillingDisplay(d.routeName)}',
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: const TextStyle(
                                                  fontSize: 10.5,
                                                  color: Color(0xFF64748B),
                                                ),
                                              ),
                                              if (d.note != null &&
                                                  d.note!.trim().isNotEmpty)
                                                Text(
                                                  d.note!.trim(),
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: const TextStyle(
                                                    fontSize: 10,
                                                    color: Color(0xFF475569),
                                                    fontStyle: FontStyle.italic,
                                                  ),
                                                ),
                                            ],
                                          ),
                                        ),
                                        _DeliveryTableBodyCell(
                                          flex: 2,
                                          align: Alignment.centerRight,
                                          child: Text(
                                            CurrencyFormatter.format(
                                              bill?.totalAmount ?? 0.0,
                                            ),
                                            style: const TextStyle(
                                              fontSize: 12,
                                              fontWeight: FontWeight.w900,
                                            ),
                                          ),
                                        ),
                                        _DeliveryTableBodyCell(
                                          flex: 3,
                                          child: Align(
                                            alignment: Alignment.centerLeft,
                                            child: Container(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                    horizontal: 8,
                                                    vertical: 5,
                                                  ),
                                              decoration: BoxDecoration(
                                                color: tagBg,
                                                borderRadius:
                                                    BorderRadius.circular(5),
                                              ),
                                              child: Text(
                                                tagText,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(
                                                  fontSize: 10.5,
                                                  fontWeight: FontWeight.w800,
                                                  color: tagFg,
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                        _DeliveryTableBodyCell(
                                          flex: 2,
                                          child: Text(
                                            d.vehicleNo.trim().isEmpty
                                                ? '—'
                                                : d.vehicleNo.trim(),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              fontSize: 11.5,
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                        ),
                                        _DeliveryTableBodyCell(
                                          flex: 4,
                                          child: Wrap(
                                            spacing: 4,
                                            runSpacing: 2,
                                            children: [
                                              if (!d.isPendingReassign &&
                                                  !d.isCancelled)
                                                _deliveryActionButton(
                                                  key: ValueKey(
                                                    'dp_reassign_${d.pendingBillId}',
                                                  ),
                                                  label: 'Pending',
                                                  color: const Color(
                                                    0xFFD97706,
                                                  ),
                                                  icon: Icons.replay_outlined,
                                                  onPressed:
                                                      (bill == null ||
                                                          actor == null)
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
                                                            ScaffoldMessenger.of(
                                                              context,
                                                            ).showSnackBar(
                                                              SnackBar(
                                                                content: Text(
                                                                  'Bill #${d.billNumber} moved to Assign with Pending (${DateFormat("dd MMM").format(d.dispatchDate)}) tag',
                                                                ),
                                                                backgroundColor:
                                                                    const Color(
                                                                      0xFFD97706,
                                                                    ),
                                                              ),
                                                            );
                                                          }
                                                        },
                                                ),
                                              if (!d.isDelivered &&
                                                  !d.isCancelled)
                                                _deliveryActionButton(
                                                  key: ValueKey(
                                                    'dp_delivered_${d.pendingBillId}',
                                                  ),
                                                  label: 'Delivered',
                                                  color: const Color(
                                                    0xFF15803D,
                                                  ),
                                                  icon: Icons
                                                      .check_circle_outline,
                                                  onPressed:
                                                      (bill == null ||
                                                          actor == null)
                                                      ? null
                                                      : () => provider
                                                            .markDeliveryPending(
                                                              bill: bill,
                                                              driver: actor,
                                                              note:
                                                                  'Marked Delivered by Office',
                                                            ),
                                                ),
                                              if (!d.isCancelled)
                                                _deliveryActionButton(
                                                  key: ValueKey(
                                                    'dp_cancel_${d.pendingBillId}',
                                                  ),
                                                  label: 'Cancel',
                                                  color:
                                                      AppTheme.balanceDueColor,
                                                  icon: Icons.cancel_outlined,
                                                  onPressed:
                                                      (bill == null ||
                                                          actor == null)
                                                      ? null
                                                      : () async {
                                                          final result =
                                                              await provider
                                                                  .markDeliveryCancelled(
                                                                    bill: bill,
                                                                    actor:
                                                                        actor,
                                                                  );
                                                          if (!context
                                                                  .mounted ||
                                                              result !=
                                                                  SalesCancellationResult
                                                                      .paymentReceived) {
                                                            return;
                                                          }
                                                          ScaffoldMessenger.of(
                                                            context,
                                                          ).showSnackBar(
                                                            const SnackBar(
                                                              content: Text(
                                                                'This bill has received payment and cannot be canceled.',
                                                              ),
                                                            ),
                                                          );
                                                        },
                                                ),
                                              _deliveryActionButton(
                                                key: ValueKey(
                                                  'dp_delete_${d.pendingBillId}',
                                                ),
                                                label: 'Delete',
                                                color: const Color(0xFF991B1B),
                                                icon: Icons.delete_outline,
                                                onPressed: () async {
                                                  final ok = await showDialog<bool>(
                                                    context: context,
                                                    builder: (dCtx) => AlertDialog(
                                                      title: Text(
                                                        'Delete Bill #${d.billNumber}?',
                                                      ),
                                                      content: Text(
                                                        'Permanently delete Bill #${d.billNumber} ($shopDisplay), remove its dispatch & linked payment entries, and restore uncancelled stock?',
                                                      ),
                                                      actions: [
                                                        TextButton(
                                                          onPressed: () =>
                                                              Navigator.pop(
                                                                dCtx,
                                                                false,
                                                              ),
                                                          child: const Text(
                                                            'Cancel',
                                                          ),
                                                        ),
                                                        FilledButton(
                                                          style:
                                                              FilledButton.styleFrom(
                                                                backgroundColor:
                                                                    const Color(
                                                                      0xFF991B1B,
                                                                    ),
                                                              ),
                                                          onPressed: () =>
                                                              Navigator.pop(
                                                                dCtx,
                                                                true,
                                                              ),
                                                          child: const Text(
                                                            'Delete',
                                                          ),
                                                        ),
                                                      ],
                                                    ),
                                                  );
                                                  if (ok != true) return;
                                                  final linkedSales = provider
                                                      .salesBills
                                                      .where(
                                                        (sb) =>
                                                            sb.pendingBillId ==
                                                                d
                                                                    .pendingBillId ||
                                                            (sb.billNumber
                                                                        .trim()
                                                                        .toLowerCase() ==
                                                                    d.billNumber
                                                                        .trim()
                                                                        .toLowerCase() &&
                                                                sb.firm
                                                                        .trim()
                                                                        .toLowerCase() ==
                                                                    d.businessName
                                                                        .trim()
                                                                        .toLowerCase() &&
                                                                sb.shopId
                                                                        .trim()
                                                                        .toLowerCase() ==
                                                                    d.shopId
                                                                        .trim()
                                                                        .toLowerCase()),
                                                      )
                                                      .firstOrNull;
                                                  if (linkedSales != null) {
                                                    await provider
                                                        .deleteSalesBill(
                                                          linkedSales.id,
                                                          reverseStock: true,
                                                        );
                                                  } else if (bill != null) {
                                                    await provider
                                                        .deletePendingBill(
                                                          bill.id,
                                                        );
                                                  } else {
                                                    await provider
                                                        .unassignDispatch(
                                                          d.pendingBillId,
                                                          updatePendingStatus:
                                                              false,
                                                        );
                                                  }
                                                },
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
                return constraints.maxWidth < tableWidth
                    ? SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: table,
                      )
                    : table;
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
  final String? sub;
  final Color color;
  final Color bgColor;
  final bool selected;
  final VoidCallback onTap;

  const _StatusSummaryChip({
    required this.label,
    this.sub,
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
            if (sub != null) ...[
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
          ],
        ),
      ),
    );
  }
}

class _DeliveryTableHeaderCell extends StatelessWidget {
  final String label;
  final int flex;
  final TextAlign align;

  const _DeliveryTableHeaderCell({
    required this.label,
    required this.flex,
    this.align = TextAlign.left,
  });

  @override
  Widget build(BuildContext context) => Expanded(
    flex: flex,
    child: Text(
      label,
      textAlign: align,
      style: const TextStyle(
        color: Colors.white,
        fontSize: 11,
        fontWeight: FontWeight.w800,
      ),
    ),
  );
}

class _DeliveryTableBodyCell extends StatelessWidget {
  final int flex;
  final Alignment align;
  final Widget child;

  const _DeliveryTableBodyCell({
    required this.flex,
    required this.child,
    this.align = Alignment.centerLeft,
  });

  @override
  Widget build(BuildContext context) => Expanded(
    flex: flex,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: Align(alignment: align, child: child),
    ),
  );
}

Widget _deliveryActionButton({
  required Key key,
  required String label,
  required Color color,
  required IconData icon,
  required VoidCallback? onPressed,
}) => OutlinedButton.icon(
  key: key,
  style: OutlinedButton.styleFrom(
    foregroundColor: color,
    side: BorderSide(color: color.withValues(alpha: 0.45)),
    visualDensity: VisualDensity.compact,
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
  ),
  icon: Icon(icon, size: 13),
  label: Text(label, style: const TextStyle(fontSize: 10)),
  onPressed: onPressed,
);
