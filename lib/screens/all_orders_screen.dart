import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../models/order_model.dart';
import '../models/erp_billing_models.dart';
import '../models/shop_model.dart';
import '../providers/auth_provider.dart';
import '../providers/collection_provider.dart';
import '../services/godown_billing_pdf_service.dart';
import '../utils/currency_formatter.dart';
import '../utils/marathi_search_helper.dart';
import '../utils/theme.dart';
import 'outlet_order_booking_screen.dart';
import '../widgets/tally_sync_dialog.dart';
import '../widgets/clean_ui.dart';

class AllOrdersScreen extends StatefulWidget {
  final DateTime? initialDate;
  final String? initialStaffName;

  const AllOrdersScreen({super.key, this.initialDate, this.initialStaffName});

  @override
  State<AllOrdersScreen> createState() => _AllOrdersScreenState();
}

class _AllOrdersScreenState extends State<AllOrdersScreen> {
  late DateTime _fromDate;
  late DateTime _toDate;
  bool _allDates = false;
  String _selectedFirm = 'ALL';
  String _selectedStatus = 'ALL';
  String _selectedStaff = '';
  String _selectedRouteId = 'ALL';
  String _searchQuery = '';
  final TextEditingController _searchController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _fromDate = widget.initialDate ?? DateTime.now();
    _toDate = _fromDate;
    if (widget.initialStaffName != null &&
        widget.initialStaffName!.isNotEmpty) {
      _selectedStaff = widget.initialStaffName!;
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _pickDateRange() async {
    final picked = await showDateRangePicker(
      context: context,
      initialDateRange: DateTimeRange(start: _fromDate, end: _toDate),
      firstDate: DateTime(2020),
      lastDate: DateTime(2035),
    );
    if (picked != null) {
      setState(() {
        _fromDate = DateTime(
          picked.start.year,
          picked.start.month,
          picked.start.day,
        );
        _toDate = DateTime(picked.end.year, picked.end.month, picked.end.day);
        _allDates = false;
      });
    }
  }

  bool _isWithinDateRange(DateTime date) {
    final start = DateTime(_fromDate.year, _fromDate.month, _fromDate.day);
    final end = DateTime(
      _toDate.year,
      _toDate.month,
      _toDate.day,
      23,
      59,
      59,
      999,
    );
    return !date.isBefore(start) && !date.isAfter(end);
  }

  ({double gross, double cancelled}) _orderReportValues(
    SalesOrderModel order,
    List<SalesBillModel> salesBills,
  ) {
    final linkedBills = salesBills
        .where((bill) => bill.orderId == order.id)
        .toList();
    if (linkedBills.isEmpty) {
      return (
        gross: order.totalAmount,
        cancelled: order.status.trim().toLowerCase() == 'cancelled'
            ? order.totalAmount
            : 0.0,
      );
    }

    final gross = linkedBills.fold<double>(
      0.0,
      (sum, bill) => sum + bill.grandTotal,
    );
    final cancelledBills = linkedBills
        .where((bill) => bill.status.trim().toLowerCase() == 'cancelled')
        .fold<double>(0.0, (sum, bill) => sum + bill.grandTotal);
    return (
      gross: gross,
      cancelled: order.status.trim().toLowerCase() == 'cancelled'
          ? gross
          : cancelledBills,
    );
  }

  Color _getStaffColor(String staffName) {
    final s = staffName.toLowerCase();
    if (s.contains('akash')) return const Color(0xFFD97706); // Amber
    if (s.contains('atharva')) return const Color(0xFF7C3AED); // Purple
    if (s.contains('order')) return const Color(0xFF2563EB); // Royal Blue
    if (s.contains('admin')) return const Color(0xFF0D9488); // Teal
    return const Color(0xFF475569); // Slate
  }

  IconData _getStaffIcon(String staffName) {
    final s = staffName.toLowerCase();
    if (s.contains('akash') || s.contains('atharva'))
      return Icons.two_wheeler_rounded;
    if (s.contains('order')) return Icons.shopping_bag_rounded;
    if (s.contains('admin')) return Icons.shield_rounded;
    return Icons.person_rounded;
  }

  Future<void> _shareOnWhatsApp(SalesOrderModel order) async {
    final buffer = StringBuffer();
    buffer.writeln('*${order.firm.toUpperCase()} - STORE ORDER*');
    buffer.writeln('--------------------------------');
    buffer.writeln('Order No: ${order.orderNumber}');
    buffer.writeln('Store: ${order.shopName}');
    buffer.writeln('Route: ${order.routeName}');
    buffer.writeln('Booked By: ${order.salesmanName}');
    buffer.writeln(
      'Date: ${DateFormat('dd-MMM-yyyy hh:mm a').format(order.orderDate)}',
    );
    buffer.writeln('--------------------------------');
    buffer.writeln('*ORDERED ITEMS:*');
    for (int i = 0; i < order.items.length; i++) {
      final it = order.items[i];
      buffer.writeln('${i + 1}. ${it.displayName} [${it.subcategory}]');
      if (it.rate > 0) {
        buffer.writeln(
          '   Qty: ${it.cases} CS + ${it.units} UT @ ₹${it.rate.toStringAsFixed(2)} = ${CurrencyFormatter.format(it.subtotal)}',
        );
      } else {
        buffer.writeln(
          '   Qty: ${it.cases} CS + ${it.units} UT (${it.totalUnits} ${it.unit})',
        );
      }
    }
    buffer.writeln('--------------------------------');
    buffer.writeln('*Total CS:* ${order.totalCases} Cases');
    buffer.writeln('*Total UT:* ${order.totalLooseUnits} Loose');
    if (order.totalWeightKg > 0) {
      buffer.writeln(
        '*Total Weight:* ${order.totalWeightKg.toStringAsFixed(2)} kg',
      );
    }
    if (order.totalAmount > 0) {
      buffer.writeln(
        '*GRAND TOTAL: ${CurrencyFormatter.format(order.totalAmount)}*',
      );
    }
    if (order.notes != null && order.notes!.isNotEmpty) {
      buffer.writeln('Notes: ${order.notes}');
    }

    final url = Uri.parse(
      'https://api.whatsapp.com/send?text=${Uri.encodeComponent(buffer.toString())}',
    );
    try {
      await launchUrl(url, mode: LaunchMode.externalApplication);
    } catch (_) {}
  }

  void _confirmCancelOrder(SalesOrderModel order) {
    if (order.status.trim().toLowerCase() == 'cancelled') return;
    showDialog(
      context: context,
      builder: (dlgCtx) => AlertDialog(
        title: const Text('Cancel Order?'),
        content: Text(
          'Cancel order #${order.orderNumber} for ${order.shopName}? A linked unpaid invoice will also be canceled and its stock restored. Orders with received payments cannot be canceled.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dlgCtx),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFDC2626),
            ),
            onPressed: () async {
              Navigator.pop(dlgCtx);
              final provider = Provider.of<CollectionProvider>(
                context,
                listen: false,
              );
              final messenger = ScaffoldMessenger.of(context);
              final result = await provider.cancelSalesOrder(order.id);
              if (mounted) {
                setState(() {});
                messenger.showSnackBar(
                  SnackBar(
                    content: Text(switch (result) {
                      SalesCancellationResult.cancelled =>
                        'Order #${order.orderNumber} canceled.',
                      SalesCancellationResult.alreadyCancelled =>
                        'Order #${order.orderNumber} is already canceled.',
                      SalesCancellationResult.paymentReceived =>
                        'Cannot cancel order #${order.orderNumber}: payment has been received.',
                      SalesCancellationResult.notFound =>
                        'Order #${order.orderNumber} was not found.',
                    }),
                    backgroundColor: const Color(0xFF0F172A),
                    duration: const Duration(seconds: 2),
                  ),
                );
              }
            },
            child: const Text(
              'Cancel Order',
              style: TextStyle(color: Colors.white),
            ),
          ),
        ],
      ),
    );
  }

  void _confirmDeleteOrder(SalesOrderModel order) {
    showDialog(
      context: context,
      builder: (dlgCtx) => AlertDialog(
        title: const Text('Delete Order?'),
        content: Text(
          'Permanently delete order #${order.orderNumber} for ${order.shopName}? It will be removed from all devices.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dlgCtx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFF991B1B),
            ),
            onPressed: () async {
              Navigator.pop(dlgCtx);
              final provider = Provider.of<CollectionProvider>(
                context,
                listen: false,
              );
              final messenger = ScaffoldMessenger.of(context);
              await provider.deleteSalesOrder(order.id);
              if (mounted) {
                setState(() {});
                messenger.showSnackBar(
                  SnackBar(
                    content: Text('Order #${order.orderNumber} deleted.'),
                    backgroundColor: const Color(0xFF991B1B),
                    duration: const Duration(seconds: 2),
                  ),
                );
              }
            },
            child: const Text('Delete Order'),
          ),
        ],
      ),
    );
  }

  Future<void> _openEditOrder(SalesOrderModel order) async {
    final provider = Provider.of<CollectionProvider>(context, listen: false);
    final shop =
        provider.allShops.where((s) => s.id == order.shopId).firstOrNull ??
        ShopModel(
          id: order.shopId,
          name: order.shopName,
          address: '',
          routeId: order.routeId,
          routeName: order.routeName,
          mobileNumber: order.shopMobile,
        );

    final result = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => OutletOrderBookingScreen(
          shop: shop,
          selectedDate: order.orderDate,
          existingOrder: order,
        ),
      ),
    );
    if (result == true && mounted) {
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthProvider>();
    final provider = context.watch<CollectionProvider>();
    final accessibleRoutes = provider.routes;
    // Orders scoped to the selected date range (or All Dates).
    var dateOrders = provider.getAccessibleSalesOrders(auth.currentUser).where((
      o,
    ) {
      if (!_allDates && !_isWithinDateRange(o.orderDate)) return false;
      return true;
    }).toList();

    if (_selectedFirm != 'ALL') {
      dateOrders = dateOrders.where((o) => o.firm == _selectedFirm).toList();
    }

    if (_selectedStatus != 'ALL') {
      dateOrders = dateOrders.where((o) {
        if (_selectedStatus == 'No Order') return o.isNoOrder;
        return !o.isNoOrder && o.status == _selectedStatus;
      }).toList();
    }

    final staffSet = auth.users
        .where((user) => user.isSalesman || user.isOrder)
        .map((user) => user.plainName.trim())
        .where((name) => name.isNotEmpty)
        .toSet();
    final sortedStaffList = staffSet.toList()..sort();
    final validStaffSelection = sortedStaffList.contains(_selectedStaff)
        ? _selectedStaff
        : (sortedStaffList.isEmpty ? '' : sortedStaffList.first);

    var filteredOrders = dateOrders;

    if (validStaffSelection.isNotEmpty) {
      filteredOrders = filteredOrders
          .where(
            (o) =>
                o.salesmanName.toLowerCase().trim() ==
                validStaffSelection.toLowerCase().trim(),
          )
          .toList();
    } else {
      filteredOrders = [];
    }

    if (_selectedRouteId != 'ALL') {
      filteredOrders = filteredOrders
          .where((o) => o.routeId == _selectedRouteId)
          .toList();
    }

    // Filter by search query (shop name, order number, route name)
    filteredOrders = filteredOrders.where((o) {
      if (_searchQuery.trim().isEmpty) return true;
      final q = _searchQuery.toLowerCase().trim();
      return MarathiSearchHelper.matches(o.shopName, q) ||
          provider.formatOutletDisplay(o.shopName).toLowerCase().contains(q) ||
          o.orderNumber.toLowerCase().contains(q) ||
          MarathiSearchHelper.matches(o.routeName, q) ||
          provider.formatOutletDisplay(o.routeName).toLowerCase().contains(q) ||
          o.salesmanName.toLowerCase().contains(q);
    }).toList();

    final bookedFilteredOrders =
        filteredOrders.where((o) => !o.isNoOrder).toList();
    final noOrderFilteredCount =
        filteredOrders.where((o) => o.isNoOrder).length;
    final reportValues = bookedFilteredOrders
        .map((order) => _orderReportValues(order, provider.salesBills))
        .toList();
    final grossAmount = reportValues.fold<double>(
      0.0,
      (sum, values) => sum + values.gross,
    );
    final cancelledAmount = reportValues.fold<double>(
      0.0,
      (sum, values) => sum + values.cancelled,
    );
    final netAmount = grossAmount - cancelledAmount;
    final totalCases = bookedFilteredOrders.fold(0, (sum, o) => sum + o.totalCases);
    final totalUnits = bookedFilteredOrders.fold(
      0,
      (sum, o) => sum + o.totalLooseUnits,
    );
    final totalWeight = bookedFilteredOrders.fold(
      0.0,
      (sum, o) => sum + o.totalWeightKg,
    );

    return Scaffold(
      backgroundColor: AppTheme.background,
      appBar: AppBar(
        backgroundColor: Colors.white,
        foregroundColor: AppTheme.primary,
        elevation: 0,
        title: const Text('Orders Master'),
        actions: [
          const Padding(
            padding: EdgeInsets.only(right: 4),
            child: Center(child: OutletLanguageToggleButton(compact: true)),
          ),
          if (bookedFilteredOrders.isNotEmpty) ...[
            if (auth.currentUser?.canAccessTally == true)
              IconButton(
                icon: const Icon(
                  Icons.swap_horiz_rounded,
                  color: AppTheme.primary,
                ),
                tooltip: 'Export Orders to Accounting XML',
                onPressed: () => TallySyncDialog.show(
                  context,
                  initialTabIndex: 0,
                  initialFirm: _selectedFirm == 'ALL' ? null : _selectedFirm,
                ),
              ),
            IconButton(
              icon: const Icon(
                Icons.picture_as_pdf_rounded,
                color: AppTheme.primary,
              ),
              tooltip: 'Export Godown Slip PDF',
              onPressed: () {
                GodownBillingPdfService.previewOrSharePdf(
                  context,
                  orders: bookedFilteredOrders,
                  salesmanName: validStaffSelection,
                  firmFilter: _selectedFirm == 'ALL' ? null : _selectedFirm,
                  reportDate:
                      _allDates ||
                          _fromDate.year != _toDate.year ||
                          _fromDate.month != _toDate.month ||
                          _fromDate.day != _toDate.day
                      ? null
                      : _fromDate,
                );
              },
            ),
          ],
          IconButton(
            icon: const Icon(Icons.refresh_rounded, color: AppTheme.primary),
            tooltip: 'Refresh',
            onPressed: () async {
              final messenger = ScaffoldMessenger.of(context);
              final ok = await provider.syncAllWithCloud(notify: true);
              if (mounted) {
                setState(() {});
                messenger.showSnackBar(
                  SnackBar(
                    content: Text(
                      ok
                          ? 'Orders synced from cloud'
                          : 'Showing offline cached orders',
                    ),
                    duration: const Duration(seconds: 1),
                  ),
                );
              }
            },
          ),
        ],
      ),
      body: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverToBoxAdapter(
            child: Column(
              children: [
                // 1. Inclusive date range selector
          Container(
            color: Colors.white,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            child: Row(
              children: [
                Expanded(
                  child: InkWell(
                    onTap: _pickDateRange,
                    borderRadius: BorderRadius.circular(8),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF1F5F9),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            Icons.date_range_rounded,
                            size: 14,
                            color: AppTheme.purvaPrimary,
                          ),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              _allDates
                                  ? 'All Dates'
                                  : '${DateFormat('dd MMM yyyy').format(_fromDate)}  –  ${DateFormat('dd MMM yyyy').format(_toDate)}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.bold,
                                color: AppTheme.primary,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                InkWell(
                  onTap: () => setState(() => _allDates = !_allDates),
                  borderRadius: BorderRadius.circular(8),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: _allDates
                          ? AppTheme.purvaPrimary
                          : AppTheme.subtleSurface,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: _allDates
                            ? AppTheme.purvaPrimary
                            : AppTheme.border,
                      ),
                    ),
                    child: Text(
                      'All Dates',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: _allDates ? Colors.white : AppTheme.primary,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),

          // Firm Segmented Pill (All | Purva | Manas)
          Container(
            color: Colors.white,
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
            child: Container(
              padding: const EdgeInsets.all(3),
              decoration: BoxDecoration(
                color: AppTheme.subtleSurface,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: AppTheme.border),
              ),
              child: Row(
                children: [
                  _buildFirmFilterBtn('All Firms', 'ALL', AppTheme.primary),
                  _buildFirmFilterBtn(
                    'Purva',
                    'Purva Enterprises',
                    AppTheme.purvaPrimary,
                  ),
                  _buildFirmFilterBtn(
                    'Manas',
                    'Manas Sales',
                    AppTheme.manasPrimary,
                  ),
                ],
              ),
            ),
          ),

          // Status Filter Chips
          Container(
            color: Colors.white,
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children:
                    [
                      'ALL',
                      'Booked',
                      'No Order',
                      'Dispatched',
                      'Billed',
                      'Delivered',
                      'Cancelled',
                    ].map((status) {
                      final selected = _selectedStatus == status;
                      return Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: ChoiceChip(
                          label: Text(status == 'ALL' ? 'All Status' : status),
                          selected: selected,
                          visualDensity: VisualDensity.compact,
                          selectedColor: AppTheme.primary.withValues(
                            alpha: 0.12,
                          ),
                          labelStyle: TextStyle(
                            fontSize: 11,
                            fontWeight: selected
                                ? FontWeight.w800
                                : FontWeight.w600,
                            color: selected
                                ? AppTheme.primary
                                : AppTheme.textSecondary,
                          ),
                          onSelected: (_) =>
                              setState(() => _selectedStatus = status),
                        ),
                      );
                    }).toList(),
              ),
            ),
          ),

          // 2. Filter Dropdowns Bar (Staff & Route Filter)
          Container(
            color: Colors.white,
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 10),
            child: Row(
              children: [
                // Staff Selector Dropdown
                Expanded(
                  flex: 6,
                  child: Container(
                    height: 42,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF8FAFC),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: const Color(0xFFCBD5E1)),
                    ),
                    child: DropdownButtonHideUnderline(
                      child: DropdownButton<String>(
                        value: validStaffSelection.isEmpty
                            ? null
                            : validStaffSelection,
                        isExpanded: true,
                        icon: const Icon(
                          Icons.arrow_drop_down_rounded,
                          color: Color(0xFF1E3A8A),
                        ),
                        hint: const Text('No Sales / Order Logins'),
                        items: sortedStaffList.map((staff) {
                          final count = dateOrders
                              .where(
                                (o) =>
                                    o.salesmanName.toLowerCase().trim() ==
                                    staff.toLowerCase().trim(),
                              )
                              .length;
                          final color = _getStaffColor(staff);
                          return DropdownMenuItem<String>(
                            value: staff,
                            child: Row(
                              children: [
                                Icon(
                                  _getStaffIcon(staff),
                                  size: 16,
                                  color: color,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    '$staff ($count)',
                                    style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w600,
                                      color: color,
                                    ),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ],
                            ),
                          );
                        }).toList(),
                        onChanged: (val) {
                          if (val != null) {
                            setState(() => _selectedStaff = val);
                          }
                        },
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                // Route Selector Dropdown
                Expanded(
                  flex: 5,
                  child: Container(
                    height: 42,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF8FAFC),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: const Color(0xFFCBD5E1)),
                    ),
                    child: DropdownButtonHideUnderline(
                      child: DropdownButton<String>(
                        value:
                            accessibleRoutes.any(
                              (r) => r.id == _selectedRouteId,
                            )
                            ? _selectedRouteId
                            : 'ALL',
                        isExpanded: true,
                        icon: const Icon(
                          Icons.arrow_drop_down_rounded,
                          color: Color(0xFF0F766E),
                        ),
                        items: [
                          const DropdownMenuItem<String>(
                            value: 'ALL',
                            child: Row(
                              children: [
                                Icon(
                                  Icons.alt_route_rounded,
                                  size: 16,
                                  color: Color(0xFF0F766E),
                                ),
                                SizedBox(width: 6),
                                Expanded(
                                  child: Text(
                                    'All Routes',
                                    style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.bold,
                                      color: Color(0xFF0F766E),
                                    ),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          ...accessibleRoutes.map((r) {
                            return DropdownMenuItem<String>(
                              value: r.id,
                              child: Row(
                                children: [
                                  const Icon(
                                    Icons.place_outlined,
                                    size: 15,
                                    color: Color(0xFF475569),
                                  ),
                                  const SizedBox(width: 6),
                                  Expanded(
                                    child: Text(
                                      provider.formatOutletDisplay(r.name),
                                      style: const TextStyle(
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w600,
                                        color: Color(0xFF334155),
                                      ),
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                ],
                              ),
                            );
                          }),
                        ],
                        onChanged: (val) {
                          if (val != null) {
                            setState(() => _selectedRouteId = val);
                          }
                        },
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),

          // 3. Search Bar
          Container(
            color: Colors.white,
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 10),
            child: TextField(
              controller: _searchController,
              onChanged: (val) => setState(() => _searchQuery = val),
              decoration: InputDecoration(
                hintText: 'Search by store, route, order #...',
                hintStyle: const TextStyle(
                  fontSize: 12.5,
                  color: Color(0xFF94A3B8),
                ),
                prefixIcon: const Icon(
                  Icons.search,
                  size: 18,
                  color: Color(0xFF64748B),
                ),
                suffixIcon: _searchQuery.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.clear, size: 16),
                        onPressed: () {
                          _searchController.clear();
                          setState(() => _searchQuery = '');
                        },
                      )
                    : null,
                filled: true,
                fillColor: const Color(0xFFF8FAFC),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                ),
              ),
            ),
          ),

          // 4. Clean White Executive Summary Strip
          Container(
            margin: const EdgeInsets.fromLTRB(12, 10, 12, 6),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppTheme.border),
            ),
            child: Wrap(
              alignment: WrapAlignment.spaceAround,
              spacing: 16,
              runSpacing: 10,
              children: [
                _buildSummaryCol('Orders', '${bookedFilteredOrders.length}'),
                if (noOrderFilteredCount > 0)
                  _buildSummaryCol('No Order', '$noOrderFilteredCount'),
                _buildSummaryCol(
                  'Canceled',
                  CurrencyFormatter.format(cancelledAmount),
                ),
                _buildSummaryCol(
                  'Gross Value',
                  CurrencyFormatter.format(grossAmount),
                ),
                _buildSummaryCol(
                  'Net Value',
                  CurrencyFormatter.format(netAmount),
                  isBoldVal: true,
                ),
                _buildSummaryCol('Cases', '$totalCases CS'),
                _buildSummaryCol('Units', '$totalUnits UT'),
                if (totalWeight > 0)
                  _buildSummaryCol(
                    'Weight',
                    '${totalWeight.toStringAsFixed(1)} kg',
                  ),
              ],
            ),
          ),
              ],
            ),
          ),

          // 5. Orders List (full-height scrollable on mobile)
          if (filteredOrders.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: Center(
                child: Padding(
                  padding: EdgeInsets.fromLTRB(
                    24,
                    24,
                    24,
                    MediaQuery.paddingOf(context).bottom + 24,
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const Icon(
                        Icons.inventory_2_outlined,
                        size: 54,
                        color: Color(0xFF94A3B8),
                      ),
                      const SizedBox(height: 12),
                      Text(
                        validStaffSelection.isEmpty
                            ? 'No Sales / Order Logins found'
                            : 'No store orders booked by $validStaffSelection in this date range',
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.bold,
                          color: Color(0xFF475569),
                        ),
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 6),
                      const Text(
                        'Book store orders via "Book Orders" on Overview.',
                        style: TextStyle(
                          fontSize: 12,
                          color: Color(0xFF94A3B8),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            )
          else
            SliverPadding(
              padding: EdgeInsets.fromLTRB(
                12,
                4,
                12,
                MediaQuery.paddingOf(context).bottom + 24,
              ),
              sliver: SliverList.builder(
                itemCount: filteredOrders.length,
                itemBuilder: (context, idx) {
                  final order = filteredOrders[idx];
                  return _buildOrderCard(order);
                },
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildFirmFilterBtn(String label, String firmKey, Color activeColor) {
    final isSelected = _selectedFirm == firmKey;
    return Expanded(
      child: InkWell(
        onTap: () => setState(() => _selectedFirm = firmKey),
        borderRadius: BorderRadius.circular(7),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 6),
          decoration: BoxDecoration(
            color: isSelected ? activeColor : Colors.transparent,
            borderRadius: BorderRadius.circular(7),
          ),
          child: Center(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                color: isSelected ? Colors.white : AppTheme.textSecondary,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSummaryCol(
    String label,
    String value, {
    bool isBoldVal = false,
  }) {
    return Column(
      children: [
        Text(
          label,
          style: const TextStyle(
            fontSize: 10.5,
            color: AppTheme.textSecondary,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          value,
          style: AppTheme.tabularAmount(
            fontSize: isBoldVal ? 13 : 12.5,
            fontWeight: FontWeight.w800,
            color: isBoldVal ? AppTheme.purvaPrimary : AppTheme.primary,
          ),
        ),
      ],
    );
  }

  Widget _buildOrderCard(SalesOrderModel order) {
    final provider = context.watch<CollectionProvider>();
    final isNoOrder = order.isNoOrder;
    final orderValues = _orderReportValues(order, provider.salesBills);
    final netOrderValue = orderValues.gross - orderValues.cancelled;
    final staffColor = _getStaffColor(order.salesmanName);
    final staffIcon = _getStaffIcon(order.salesmanName);
    final isPurva = order.firm == 'Purva Enterprises';
    final firmColor = isPurva ? AppTheme.purvaPrimary : AppTheme.manasPrimary;
    final canUpdateStatus =
        context.read<AuthProvider>().currentUser?.canAccessTally == true;
    final statusColor = isNoOrder
        ? const Color(0xFFD97706)
        : (order.status == 'Billed' || order.status == 'Delivered'
              ? AppTheme.manasPrimary
              : (order.status == 'Cancelled'
                    ? AppTheme.balanceDueColor
                    : AppTheme.purvaPrimary));

    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
          color: isNoOrder ? const Color(0xFFFDE68A) : const Color(0xFFE2E8F0),
        ),
      ),
      elevation: 0,
      color: isNoOrder ? const Color(0xFFFFFBEB) : Colors.white,
      child: ExpansionTile(
        key: ValueKey('order_card_${order.id}'),
        tilePadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
        childrenPadding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
        leading: Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            color: (isNoOrder ? const Color(0xFFD97706) : staffColor).withValues(
              alpha: 0.12,
            ),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Icon(
            isNoOrder ? Icons.event_busy_rounded : staffIcon,
            color: isNoOrder ? const Color(0xFFD97706) : staffColor,
            size: 20,
          ),
        ),
        title: Row(
          children: [
            Expanded(
              child: Text(
                provider.formatOutletDisplay(order.shopName),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 14,
                  color: Color(0xFF0F172A),
                ),
              ),
            ),
            if (!isNoOrder) ...[
              const SizedBox(width: 8),
              Text(
                netOrderValue > 0
                    ? CurrencyFormatter.format(netOrderValue)
                    : (order.status.trim().toLowerCase() == 'cancelled'
                          ? 'Cancelled'
                          : '${order.totalCases} CS, ${order.totalLooseUnits} UT'),
                style: AppTheme.tabularAmount(
                  fontWeight: FontWeight.w800,
                  fontSize: 13,
                  color: order.status.trim().toLowerCase() == 'cancelled'
                      ? AppTheme.balanceDueColor
                      : const Color(0xFF16A34A),
                ),
              ),
            ],
          ],
        ),
        subtitle: Padding(
          padding: const EdgeInsets.only(top: 4.0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 5,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  InkWell(
                    onTap: (!isNoOrder && canUpdateStatus)
                        ? () => _showStatusPicker(order)
                        : null,
                    borderRadius: BorderRadius.circular(4),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: statusColor.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(4),
                        border: Border.all(color: statusColor.withValues(alpha: 0.35)),
                      ),
                      child: Text(
                        isNoOrder ? 'No Order' : order.status,
                        style: TextStyle(
                          fontSize: 9.5,
                          fontWeight: FontWeight.w800,
                          color: statusColor,
                        ),
                      ),
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 5,
                      vertical: 1.5,
                    ),
                    decoration: BoxDecoration(
                      color: firmColor.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Text(
                      isPurva ? 'PURVA' : 'MANAS',
                      style: TextStyle(
                        fontSize: 9.5,
                        fontWeight: FontWeight.w800,
                        color: firmColor,
                      ),
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: staffColor.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(staffIcon, size: 11, color: staffColor),
                        const SizedBox(width: 3),
                        Text(
                          order.salesmanName,
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.bold,
                            color: staffColor,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (order.visitedOnLocation != null)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 5,
                        vertical: 1.5,
                      ),
                      decoration: BoxDecoration(
                        color: order.visitedOnLocation!
                            ? const Color(0xFFDCFCE7)
                            : const Color(0xFFFEE2E2),
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            order.visitedOnLocation!
                                ? Icons.verified_rounded
                                : Icons.location_off_rounded,
                            size: 10.5,
                            color: order.visitedOnLocation!
                                ? const Color(0xFF15803D)
                                : const Color(0xFFB91C1C),
                          ),
                          const SizedBox(width: 3),
                          Text(
                            order.visitedOnLocation!
                                ? 'On Location${order.formattedVisitDistance.isNotEmpty ? " (${order.formattedVisitDistance})" : ""}'
                                : 'Not at Store${order.formattedVisitDistance.isNotEmpty ? " (${order.formattedVisitDistance})" : ""}',
                            style: TextStyle(
                              fontSize: 9.5,
                              fontWeight: FontWeight.w800,
                              color: order.visitedOnLocation!
                                  ? const Color(0xFF15803D)
                                  : const Color(0xFFB91C1C),
                            ),
                          ),
                        ],
                      ),
                    ),
                  Text(
                    '${provider.formatOutletDisplay(order.routeName)} • ${DateFormat('hh:mm a').format(order.orderDate)}',
                    style: const TextStyle(
                      fontSize: 11,
                      color: Color(0xFF64748B),
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
              if (isNoOrder && (order.noOrderReason?.isNotEmpty ?? false)) ...[
                const SizedBox(height: 5),
                Text(
                  'Reason: ${order.noOrderReason}',
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFFB45309),
                  ),
                ),
              ],
            ],
          ),
        ),
        children: [
          const Divider(height: 12),
          // Quantity / Reason info chips
          Row(
            children: [
              Flexible(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF1F5F9),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    '${isNoOrder ? "Visit" : "Order"}: ${order.orderNumber}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFF475569),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              if (!isNoOrder)
                Flexible(
                  child: Text(
                    order.totalWeightKg > 0
                        ? '${order.totalCases} CS + ${order.totalLooseUnits} UT (${order.totalWeightKg.toStringAsFixed(1)} kg)'
                        : '${order.totalCases} CS + ${order.totalLooseUnits} UT',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.end,
                    style: const TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.bold,
                      color: Color(0xFF0284C7),
                    ),
                  ),
                )
              else
                const Text(
                  'No Order Logged',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.bold,
                    color: Color(0xFFB45309),
                  ),
                ),
            ],
          ),
          if (order.items.isNotEmpty) ...[
            const SizedBox(height: 8),
            // Items List
            for (final it in order.items) ...[
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3.0),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            it.displayName,
                            style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                              color: Color(0xFF1E293B),
                            ),
                          ),
                          Text(
                            '${it.subcategory} • 1 CS = ${it.unitsPerCase} UT${it.discountPercent > 0 ? " • Sch ${OrderItem.formatDiscountPercent(it.discountPercent)}" : ""}',
                            style: const TextStyle(
                              fontSize: 10.5,
                              color: Color(0xFF94A3B8),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Text(
                      '${it.cases} CS + ${it.units} UT',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF0F172A),
                      ),
                    ),
                    if (it.subtotal > 0) ...[
                      const SizedBox(width: 14),
                      Text(
                        CurrencyFormatter.format(it.subtotal),
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                          color: Color(0xFF16A34A),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ],

          if (order.notes != null && order.notes!.isNotEmpty) ...[
            const SizedBox(height: 6),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: const Color(0xFFFEF3C7),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                'Note: ${order.notes}',
                style: const TextStyle(fontSize: 11, color: Color(0xFF92400E)),
              ),
            ),
          ],

          const SizedBox(height: 10),
          Row(
            children: [
              if (!isNoOrder) ...[
                Expanded(
                  child: OutlinedButton.icon(
                    icon: const Icon(
                      Icons.picture_as_pdf_rounded,
                      size: 15,
                      color: Color(0xFF1E3A8A),
                    ),
                    label: const Text(
                      'Slip',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12, color: Color(0xFF1E3A8A)),
                    ),
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
                      side: const BorderSide(color: Color(0xFF1E3A8A)),
                    ),
                    onPressed: () {
                      GodownBillingPdfService.previewOrSharePdf(
                        context,
                        orders: [order],
                        salesmanName: order.salesmanName,
                      );
                    },
                  ),
                ),
                const SizedBox(width: 6),
              ],
              Expanded(
                child: ElevatedButton.icon(
                  icon: const Icon(
                    Icons.send_rounded,
                    size: 15,
                    color: Colors.white,
                  ),
                  label: const Text(
                    'WhatsApp',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, color: Colors.white),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF25D366),
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
                  ),
                  onPressed: () => _shareOnWhatsApp(order),
                ),
              ),
              const SizedBox(width: 4),
              IconButton(
                tooltip: isNoOrder ? 'Edit / Book Order' : 'Edit Order',
                constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
                padding: EdgeInsets.zero,
                visualDensity: VisualDensity.compact,
                icon: const Icon(
                  Icons.edit_note_rounded,
                  color: Color(0xFF1E3A8A),
                  size: 22,
                ),
                onPressed: order.status.trim().toLowerCase() == 'cancelled'
                    ? null
                    : () => _openEditOrder(order),
              ),
              IconButton(
                tooltip: isNoOrder ? 'Cancel Visit' : 'Cancel Order',
                constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
                padding: EdgeInsets.zero,
                visualDensity: VisualDensity.compact,
                icon: const Icon(
                  Icons.cancel_outlined,
                  color: Colors.red,
                  size: 20,
                ),
                onPressed: order.status.trim().toLowerCase() == 'cancelled'
                    ? null
                    : () => _confirmCancelOrder(order),
              ),
              IconButton(
                key: ValueKey('all_orders_delete_${order.id}'),
                tooltip: isNoOrder ? 'Delete Visit' : 'Delete Order',
                constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
                padding: EdgeInsets.zero,
                visualDensity: VisualDensity.compact,
                icon: const Icon(
                  Icons.delete_outline_rounded,
                  color: Color(0xFF991B1B),
                  size: 20,
                ),
                onPressed: () => _confirmDeleteOrder(order),
              ),
            ],
          ),
        ],
      ),
    );
  }

  void _showStatusPicker(SalesOrderModel order) {
    const statuses = ['Booked', 'Dispatched', 'Billed', 'Delivered'];
    showModalBottomSheet<void>(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 6,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Order Status • ${order.orderNumber}',
                        style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 15,
                          color: AppTheme.primary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              for (final st in statuses)
                ListTile(
                  leading: Icon(
                    order.status == st
                        ? Icons.radio_button_checked
                        : Icons.radio_button_off,
                    color: order.status == st
                        ? AppTheme.purvaPrimary
                        : AppTheme.textSecondary,
                  ),
                  title: Text(
                    st,
                    style: TextStyle(
                      fontWeight: order.status == st
                          ? FontWeight.w700
                          : FontWeight.w500,
                    ),
                  ),
                  onTap: () async {
                    Navigator.pop(ctx);
                    await context
                        .read<CollectionProvider>()
                        .updateSalesOrderStatus(order.id, st);
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }
}
