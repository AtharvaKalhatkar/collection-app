import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../models/erp_billing_models.dart';
import '../models/pending_bill_model.dart';
import '../models/user_model.dart';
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
  int _activeSection = 0; // 0: Delivery Status | 1: Issues
  String _issueStatusFilter = 'Pending'; // 'Pending' | 'Approved' | 'Rejected' | 'All'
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
      if (_selectedDriverId != 'ALL' && !d.includesDriver(_selectedDriverId)) {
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

    final search = MarathiSearchHelper.prepareQuery(_searchQuery);
    final filtered = scopedByVehicle.where((d) {
      if (_statusFilter == 'Delivered' && !d.isDelivered) return false;
      if (_statusFilter == 'Pending' &&
          !d.isActiveForDriver &&
          !d.isPendingReassign) {
        return false;
      }
      if (_statusFilter == 'Cancelled' && !d.isCancelled) return false;

      if (!search.matchesFields([d.shopName, d.billNumber, d.driverName,
          d.vehicleNo, provider.englishNameOverrideFor(d.shopName)])) return false;
      return true;
    }).toList()..sort((a, b) => b.dispatchDate.compareTo(a.dispatchDate));

    final givenAmount = scopedByVehicle.fold<double>(
      0.0,
      (s, d) => s + (billById[d.pendingBillId]?.totalAmount ?? 0.0),
    );

    // Issues scope (filtered by Firm, Driver, Vehicle, Search; Pending stays
    // visible across dates so night-time warehouse verification never misses an item).
    final allIssueDispatches = provider.deliveryIssueDispatches.where((d) {
      if (activeFirm != null &&
          (billById[d.pendingBillId]?.businessName ?? d.businessName) !=
              activeFirm) {
        return false;
      }
      if (_selectedDriverId != 'ALL' && !d.includesDriver(_selectedDriverId)) {
        return false;
      }
      if (_selectedVehicleFilter != 'AUTO' &&
          _selectedVehicleFilter != 'ALL' &&
          d.vehicleNo.trim() != _selectedVehicleFilter) {
        return false;
      }
      if (!search.matchesFields([
        d.shopName,
        d.billNumber,
        d.driverName,
        d.vehicleNo,
        provider.englishNameOverrideFor(d.shopName),
      ])) {
        return false;
      }
      return true;
    }).toList()
      ..sort(
        (a, b) => b.deliveryIssue!.reportedAt.compareTo(
          a.deliveryIssue!.reportedAt,
        ),
      );

    final pendingIssueDispatches = allIssueDispatches
        .where((d) => d.deliveryIssue!.isPending)
        .toList();
    final approvedIssueDispatches = allIssueDispatches
        .where(
          (d) =>
              d.deliveryIssue!.isApproved &&
              (_allDates || _isSameDay(d.dispatchDate, _selectedDate)),
        )
        .toList();
    final rejectedIssueDispatches = allIssueDispatches
        .where(
          (d) =>
              d.deliveryIssue!.isRejected &&
              (_allDates || _isSameDay(d.dispatchDate, _selectedDate)),
        )
        .toList();
    final historyAllIssues = allIssueDispatches
        .where(
          (d) =>
              d.deliveryIssue!.isPending ||
              _allDates ||
              _isSameDay(d.dispatchDate, _selectedDate),
        )
        .toList();

    final visibleIssues = switch (_issueStatusFilter) {
      'Pending' => pendingIssueDispatches,
      'Approved' => approvedIssueDispatches,
      'Rejected' => rejectedIssueDispatches,
      _ => historyAllIssues,
    };

    return Padding(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Top Sub-Screen Switcher: Delivery Status vs Issues
          Row(
            children: [
              ChoiceChip(
                key: const ValueKey('dp_section_status'),
                showCheckmark: false,
                selected: _activeSection == 0,
                selectedColor: const Color(0xFF1D4B8F),
                label: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.local_shipping_outlined,
                      size: 16,
                      color: _activeSection == 0
                          ? Colors.white
                          : const Color(0xFF1E3A8A),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      'Delivery Status ($totalGivenCount)',
                      style: TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 12.5,
                        color: _activeSection == 0
                            ? Colors.white
                            : const Color(0xFF1E3A8A),
                      ),
                    ),
                  ],
                ),
                onSelected: (_) => setState(() => _activeSection = 0),
              ),
              const SizedBox(width: 8),
              ChoiceChip(
                key: const ValueKey('dp_section_issues'),
                showCheckmark: false,
                selected: _activeSection == 1,
                selectedColor: const Color(0xFFB45309),
                label: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.assignment_return_outlined,
                      size: 16,
                      color: _activeSection == 1
                          ? Colors.white
                          : const Color(0xFFB45309),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      'Issue',
                      style: TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 12.5,
                        color: _activeSection == 1
                            ? Colors.white
                            : const Color(0xFFB45309),
                      ),
                    ),
                    if (pendingIssueDispatches.isNotEmpty) ...[
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 1.5,
                        ),
                        decoration: BoxDecoration(
                          color: _activeSection == 1
                              ? Colors.white
                              : const Color(0xFFDC2626),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          '${pendingIssueDispatches.length}',
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w900,
                            color: _activeSection == 1
                                ? const Color(0xFFB45309)
                                : Colors.white,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
                onSelected: (_) => setState(() => _activeSection = 1),
              ),
            ],
          ),
          const SizedBox(height: 10),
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
                if (_activeSection == 0)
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
                        onTap: () =>
                            setState(() => _statusFilter = 'Delivered'),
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
                        onTap: () =>
                            setState(() => _statusFilter = 'Cancelled'),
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
                  )
                else
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      _StatusSummaryChip(
                        label: 'Pending Approval: ${pendingIssueDispatches.length}',
                        color: const Color(0xFFB45309),
                        bgColor: const Color(0xFFFEF3C7),
                        selected: _issueStatusFilter == 'Pending',
                        onTap: () =>
                            setState(() => _issueStatusFilter = 'Pending'),
                      ),
                      _StatusSummaryChip(
                        label: 'Approved: ${approvedIssueDispatches.length}',
                        color: const Color(0xFF15803D),
                        bgColor: const Color(0xFFDCFCE7),
                        selected: _issueStatusFilter == 'Approved',
                        onTap: () =>
                            setState(() => _issueStatusFilter = 'Approved'),
                      ),
                      _StatusSummaryChip(
                        label: 'Rejected: ${rejectedIssueDispatches.length}',
                        color: const Color(0xFFDC2626),
                        bgColor: const Color(0xFFFEE2E2),
                        selected: _issueStatusFilter == 'Rejected',
                        onTap: () =>
                            setState(() => _issueStatusFilter = 'Rejected'),
                      ),
                      _StatusSummaryChip(
                        label: 'All Issues: ${historyAllIssues.length}',
                        color: const Color(0xFF1E3A8A),
                        bgColor: const Color(0xFFEFF6FF),
                        selected: _issueStatusFilter == 'All',
                        onTap: () => setState(() => _issueStatusFilter = 'All'),
                      ),
                    ],
                  ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          // Status List or Issues Screen
          Expanded(
            child: _activeSection == 1
                ? _buildIssuesList(
                    context: context,
                    provider: provider,
                    auth: auth,
                    drivers: drivers,
                    billById: billById,
                    issues: visibleIssues,
                  )
                : LayoutBuilder(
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
                                              if (d.deliveryIssue != null) ...[
                                                const SizedBox(height: 3),
                                                InkWell(
                                                  key: ValueKey(
                                                    'dp_issue_badge_${d.pendingBillId}',
                                                  ),
                                                  onTap: () => setState(
                                                    () => _activeSection = 1,
                                                  ),
                                                  child: Container(
                                                    padding:
                                                        const EdgeInsets.symmetric(
                                                          horizontal: 6,
                                                          vertical: 2,
                                                        ),
                                                    decoration: BoxDecoration(
                                                      color: d
                                                              .deliveryIssue!
                                                              .isApproved
                                                          ? const Color(
                                                              0xFFDCFCE7,
                                                            )
                                                          : d
                                                                .deliveryIssue!
                                                                .isRejected
                                                          ? const Color(
                                                              0xFFFEE2E2,
                                                            )
                                                          : const Color(
                                                              0xFFFEF3C7,
                                                            ),
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                            4,
                                                          ),
                                                    ),
                                                    child: Text(
                                                      d.deliveryIssue!.isApproved
                                                          ? 'Issue Approved (-${CurrencyFormatter.format(d.deliveryIssue!.returnTotal)})'
                                                          : d
                                                                .deliveryIssue!
                                                                .isRejected
                                                          ? 'Issue Rejected'
                                                          : 'Issue Pending (-${CurrencyFormatter.format(d.deliveryIssue!.returnTotal)}) • Open',
                                                      style: TextStyle(
                                                        fontSize: 10,
                                                        fontWeight:
                                                            FontWeight.w800,
                                                        color: d
                                                                .deliveryIssue!
                                                                .isApproved
                                                            ? const Color(
                                                                0xFF15803D,
                                                              )
                                                            : d
                                                                  .deliveryIssue!
                                                                  .isRejected
                                                            ? const Color(
                                                                0xFFDC2626,
                                                              )
                                                            : const Color(
                                                                0xFFB45309,
                                                              ),
                                                      ),
                                                    ),
                                                  ),
                                                ),
                                              ],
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
                                                  final messenger =
                                                      ScaffoldMessenger.of(
                                                        context,
                                                      );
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
                                                  try {
                                                    if (linkedSales != null) {
                                                      await provider
                                                          .deleteSalesBill(
                                                            linkedSales.id,
                                                            reverseStock: true,
                                                            detachSharedReceipts:
                                                                true,
                                                          );
                                                    } else if (bill != null) {
                                                      await provider
                                                          .deletePendingBill(
                                                            bill.id,
                                                            detachSharedReceipts:
                                                                true,
                                                          );
                                                    } else {
                                                      await provider
                                                          .unassignDispatch(
                                                            d.pendingBillId,
                                                            updatePendingStatus:
                                                                false,
                                                          );
                                                    }
                                                  } catch (e) {
                                                    if (context.mounted) {
                                                      messenger.showSnackBar(
                                                        SnackBar(
                                                          backgroundColor:
                                                              const Color(
                                                                0xFF991B1B,
                                                              ),
                                                          content: Text(
                                                            'Could not delete #${d.billNumber}: $e',
                                                          ),
                                                        ),
                                                      );
                                                    }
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

  Widget _buildIssuesList({
    required BuildContext context,
    required CollectionProvider provider,
    required AuthProvider auth,
    required List<UserModel> drivers,
    required Map<String, PendingBillModel> billById,
    required List<DeliveryDispatchModel> issues,
  }) {
    if (issues.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.assignment_turned_in_outlined,
                size: 52,
                color: Colors.blueGrey.shade300,
              ),
              const SizedBox(height: 10),
              Text(
                _issueStatusFilter == 'Pending'
                    ? 'No pending vehicle return issues to verify.'
                    : 'No delivery issues match this filter.',
                style: TextStyle(
                  color: Colors.blueGrey.shade600,
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      );
    }

    final actor =
        auth.currentUser ?? (drivers.isNotEmpty ? drivers.first : null);

    return ListView.separated(
      itemCount: issues.length,
      separatorBuilder: (_, _) => const SizedBox(height: 12),
      itemBuilder: (ctx, idx) {
        final d = issues[idx];
        final issue = d.deliveryIssue!;
        final bill = billById[d.pendingBillId];
        final shopDisplay = provider.formatBillingDisplay(
          bill?.shopName ?? d.shopName,
        );
        final changed = issue.changedItems;

        final Color badgeBg;
        final Color badgeFg;
        final String badgeText;
        if (issue.isApproved) {
          badgeBg = const Color(0xFFDCFCE7);
          badgeFg = const Color(0xFF15803D);
          badgeText = 'APPROVED • STOCK REVERTED';
        } else if (issue.isRejected) {
          badgeBg = const Color(0xFFFEE2E2);
          badgeFg = const Color(0xFFDC2626);
          badgeText = 'REJECTED';
        } else {
          badgeBg = const Color(0xFFFEF3C7);
          badgeFg = const Color(0xFFB45309);
          badgeText = 'PENDING VEHICLE CHECK';
        }

        return Container(
          key: ValueKey('erp_issue_card_${d.pendingBillId}'),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: issue.isPending
                  ? const Color(0xFFF59E0B)
                  : issue.isApproved
                  ? const Color(0xFF86EFAC)
                  : const Color(0xFFE2E8F0),
              width: issue.isPending ? 1.5 : 1.0,
            ),
          ),
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Header row: Invoice, Outlet, Driver, Vehicle, Status Badge
              Wrap(
                spacing: 10,
                runSpacing: 8,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '#${d.billNumber} • $shopDisplay',
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w900,
                          color: Color(0xFF0F172A),
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        '${d.businessName} • Route: ${provider.formatBillingDisplay(d.routeName)} • Dispatch: ${DateFormat("dd MMM yyyy").format(d.dispatchDate)}',
                        style: const TextStyle(
                          fontSize: 11.5,
                          color: Color(0xFF475569),
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Driver: ${issue.reportedBy}${issue.vehicleNo.isNotEmpty ? " • Vehicle: ${issue.vehicleNo}" : (d.vehicleNo.isNotEmpty ? " • Vehicle: ${d.vehicleNo}" : "")} • Reported: ${DateFormat("dd MMM, hh:mm a").format(issue.reportedAt)}',
                        style: const TextStyle(
                          fontSize: 11.5,
                          color: Color(0xFF0369A1),
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: badgeBg,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      badgeText,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w900,
                        color: badgeFg,
                      ),
                    ),
                  ),
                ],
              ),
              if (issue.driverNote != null && issue.driverNote!.isNotEmpty) ...[
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: const Color(0xFFE2E8F0)),
                  ),
                  child: Text(
                    'Driver Note: ${issue.driverNote}',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFF334155),
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 10),
              // Financial Breakdown Summary
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _issueStatBox(
                    'Original Bill',
                    CurrencyFormatter.format(issue.originalGrandTotal),
                    const Color(0xFF334155),
                    const Color(0xFFF8FAFC),
                  ),
                  _issueStatBox(
                    'Return Value (${issue.totalReturnedUnits} Pcs)',
                    '-${CurrencyFormatter.format(issue.returnTotal)}',
                    const Color(0xFFB45309),
                    const Color(0xFFFFFBEB),
                  ),
                  _issueStatBox(
                    issue.isFullCancellation
                        ? 'Bill Result'
                        : (issue.isApproved
                              ? 'Updated Bill Total'
                              : 'Bill Total After Approve'),
                    issue.isFullCancellation
                        ? 'FULL CANCEL (₹0)'
                        : CurrencyFormatter.format(issue.revisedGrandTotal),
                    const Color(0xFF15803D),
                    const Color(0xFFF0FDF4),
                  ),
                  if (bill != null && bill.collectedAmount > 0.001)
                    _issueStatBox(
                      'Collected Today',
                      CurrencyFormatter.format(bill.collectedAmount),
                      const Color(0xFF0369A1),
                      const Color(0xFFF0F9FF),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              // Item-by-item table of cancelled / changed quantities
              Container(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: const Color(0xFFCBD5E1)),
                ),
                clipBehavior: Clip.antiAlias,
                child: Column(
                  children: [
                    Container(
                      color: const Color(0xFF1E3A5F),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 7,
                      ),
                      child: const Row(
                        children: [
                          Expanded(
                            flex: 4,
                            child: Text(
                              'Item Description',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 11,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                          Expanded(
                            flex: 2,
                            child: Text(
                              'Billed Qty',
                              textAlign: TextAlign.right,
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 11,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                          Expanded(
                            flex: 2,
                            child: Text(
                              'New Qty',
                              textAlign: TextAlign.right,
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 11,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                          Expanded(
                            flex: 2,
                            child: Text(
                              'Return (Vehicle)',
                              textAlign: TextAlign.right,
                              style: TextStyle(
                                color: Color(0xFFFDE68A),
                                fontSize: 11,
                                fontWeight: FontWeight.w900,
                              ),
                            ),
                          ),
                          Expanded(
                            flex: 2,
                            child: Text(
                              'Orig -> New',
                              textAlign: TextAlign.right,
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 11,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    for (final ch in changed)
                      Container(
                        decoration: BoxDecoration(
                          color: ch.isCancelled
                              ? const Color(0xFFFEF2F2)
                              : const Color(0xFFFFFBEB),
                          border: const Border(
                            top: BorderSide(color: Color(0xFFE2E8F0)),
                          ),
                        ),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 7,
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              flex: 4,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    '${ch.productName}${ch.isSchemeFree ? " (FREE)" : ""}',
                                    style: const TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                  Text(
                                    ch.isCancelled
                                        ? 'CANCELLED ITEM • Rate ₹${ch.rate.toStringAsFixed(2)}'
                                        : 'QTY REDUCED • Rate ₹${ch.rate.toStringAsFixed(2)}',
                                    style: TextStyle(
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w700,
                                      color: ch.isCancelled
                                          ? const Color(0xFFDC2626)
                                          : const Color(0xFFB45309),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Expanded(
                              flex: 2,
                              child: Text(
                                '${ch.originalCases}C ${ch.originalUnits}U\n(${ch.originalTotalUnits} ${ch.unit})',
                                textAlign: TextAlign.right,
                                style: const TextStyle(fontSize: 11),
                              ),
                            ),
                            Expanded(
                              flex: 2,
                              child: Text(
                                ch.isCancelled
                                    ? '0 (CANCEL)'
                                    : '${ch.revisedCases}C ${ch.revisedUnits}U\n(${ch.revisedTotalUnits} ${ch.unit})',
                                textAlign: TextAlign.right,
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  color: ch.isCancelled
                                      ? const Color(0xFFDC2626)
                                      : const Color(0xFF15803D),
                                ),
                              ),
                            ),
                            Expanded(
                              flex: 2,
                              child: Text(
                                '+${ch.returnedUnits} ${ch.unit}\n(${ch.returnedCases}C ${ch.returnedLooseUnits}U)',
                                textAlign: TextAlign.right,
                                style: const TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w900,
                                  color: Color(0xFFB45309),
                                ),
                              ),
                            ),
                            Expanded(
                              flex: 2,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.end,
                                children: [
                                  Text(
                                    CurrencyFormatter.format(
                                      ch.originalLineTotal,
                                    ),
                                    style: const TextStyle(
                                      fontSize: 10,
                                      decoration: TextDecoration.lineThrough,
                                      color: Color(0xFF64748B),
                                    ),
                                  ),
                                  Text(
                                    CurrencyFormatter.format(
                                      ch.revisedLineTotal,
                                    ),
                                    style: const TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w900,
                                      color: Color(0xFF0F172A),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              if (issue.isPending)
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  alignment: WrapAlignment.end,
                  children: [
                    OutlinedButton.icon(
                      key: ValueKey('erp_issue_reject_${d.pendingBillId}'),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: const Color(0xFFDC2626),
                        side: const BorderSide(color: Color(0xFFFCA5A5)),
                      ),
                      icon: const Icon(Icons.close_rounded, size: 16),
                      label: const Text('Reject Issue'),
                      onPressed: actor == null
                          ? null
                          : () => _confirmRejectIssue(
                              context,
                              provider,
                              d,
                              actor,
                            ),
                    ),
                    ElevatedButton.icon(
                      key: ValueKey('erp_issue_approve_${d.pendingBillId}'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF15803D),
                        foregroundColor: Colors.white,
                      ),
                      icon: const Icon(Icons.verified_rounded, size: 17),
                      label: const Text(
                        'Approve (Revert Stock & Update Bill)',
                        style: TextStyle(fontWeight: FontWeight.w800),
                      ),
                      onPressed: actor == null
                          ? null
                          : () => _confirmApproveIssue(
                              context,
                              provider,
                              d,
                              shopDisplay,
                              actor,
                            ),
                    ),
                  ],
                )
              else if (issue.approvedBy != null)
                Text(
                  '${issue.isApproved ? "Approved" : "Rejected"} by ${issue.approvedBy}'
                  '${issue.approvedAt != null ? " on ${DateFormat("dd MMM, hh:mm a").format(issue.approvedAt!)}" : ""}'
                  '${issue.resolutionNote != null && issue.resolutionNote!.isNotEmpty ? " • ${issue.resolutionNote}" : ""}',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: issue.isApproved
                        ? const Color(0xFF15803D)
                        : const Color(0xFFDC2626),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }

  Widget _issueStatBox(String label, String val, Color fg, Color bg) =>
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: fg.withValues(alpha: 0.25)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              style: const TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w700,
                color: Color(0xFF64748B),
              ),
            ),
            Text(
              val,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w900,
                color: fg,
              ),
            ),
          ],
        ),
      );

  Future<void> _confirmApproveIssue(
    BuildContext context,
    CollectionProvider provider,
    DeliveryDispatchModel dispatch,
    String shopDisplay,
    UserModel actor,
  ) async {
    final issue = dispatch.deliveryIssue!;
    final noteCtrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (dlgCtx) => AlertDialog(
        title: Text('Approve Return • #${dispatch.billNumber}'),
        content: SizedBox(
          width: 440,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '$shopDisplay • Vehicle ${dispatch.vehicleNo.isNotEmpty ? dispatch.vehicleNo : "—"}',
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 8),
              const Text(
                'Stock to revert to inventory:',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                  color: Color(0xFFB45309),
                ),
              ),
              const SizedBox(height: 4),
              for (final ch in issue.changedItems)
                Text(
                  '• ${ch.productName}: +${ch.returnedUnits} ${ch.unit} (${ch.returnedCases}C ${ch.returnedLooseUnits}U)',
                  style: const TextStyle(fontSize: 12),
                ),
              const SizedBox(height: 8),
              Text(
                issue.isFullCancellation
                    ? 'Bill #${dispatch.billNumber} (${CurrencyFormatter.format(issue.originalGrandTotal)}) will be marked Cancelled.'
                    : 'Bill #${dispatch.billNumber} will auto-update: ${CurrencyFormatter.format(issue.originalGrandTotal)} -> ${CurrencyFormatter.format(issue.revisedGrandTotal)}',
                style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w800,
                  color: Color(0xFF15803D),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: noteCtrl,
                decoration: const InputDecoration(
                  labelText: 'Vehicle Check Note (Optional)',
                  hintText: 'Stock verified in vehicle at night',
                  isDense: true,
                  border: OutlineInputBorder(),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dlgCtx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton.icon(
            key: ValueKey('erp_issue_confirm_approve_${dispatch.pendingBillId}'),
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF15803D),
              foregroundColor: Colors.white,
            ),
            icon: const Icon(Icons.check_circle_outline, size: 17),
            label: const Text('Confirm Approve'),
            onPressed: () => Navigator.pop(dlgCtx, true),
          ),
        ],
      ),
    );
    final resNote = noteCtrl.text.trim();
    noteCtrl.dispose();
    if (ok != true || !context.mounted) return;
    try {
      await provider.approveDeliveryIssue(
        pendingBillId: dispatch.pendingBillId,
        actor: actor,
        note: resNote,
      );
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: const Color(0xFF15803D),
          content: Text(
            'Approved! Stock reverted (+${issue.totalReturnedUnits} Pcs) & Bill #${dispatch.billNumber} updated.',
          ),
        ),
      );
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: const Color(0xFFDC2626),
          content: Text(e.toString().replaceFirst('Bad state: ', '')),
        ),
      );
    }
  }

  Future<void> _confirmRejectIssue(
    BuildContext context,
    CollectionProvider provider,
    DeliveryDispatchModel dispatch,
    UserModel actor,
  ) async {
    final noteCtrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (dlgCtx) => AlertDialog(
        title: Text('Reject Issue • #${dispatch.billNumber}?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Rejecting keeps original billed stock and original bill amount unchanged.',
              style: TextStyle(fontSize: 12.5),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: noteCtrl,
              decoration: const InputDecoration(
                labelText: 'Rejection Reason (Optional)',
                isDense: true,
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dlgCtx, false),
            child: const Text('Back'),
          ),
          ElevatedButton(
            key: ValueKey('erp_issue_confirm_reject_${dispatch.pendingBillId}'),
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFDC2626),
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(dlgCtx, true),
            child: const Text('Reject'),
          ),
        ],
      ),
    );
    final resNote = noteCtrl.text.trim();
    noteCtrl.dispose();
    if (ok != true || !context.mounted) return;
    await provider.rejectDeliveryIssue(
      pendingBillId: dispatch.pendingBillId,
      actor: actor,
      note: resNote,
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
