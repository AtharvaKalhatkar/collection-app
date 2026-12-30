import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:intl/intl.dart';
import '../providers/collection_provider.dart';
import '../models/pending_bill_model.dart';
import '../utils/currency_formatter.dart';
import '../utils/theme.dart';
import '../widgets/fullscreen_image_viewer.dart';
import '../utils/image_compress_helper.dart';
import 'add_pending_bill_screen.dart';
import 'make_collection_screen.dart';
import '../utils/marathi_search_helper.dart';
import '../utils/quick_alert.dart';
import '../services/location_tracking_service.dart';
import '../utils/shop_proximity_helper.dart';
import '../widgets/tally_sync_dialog.dart';
import '../widgets/clean_ui.dart';
import '../providers/auth_provider.dart';
import '../widgets/nearby_proximity_trigger.dart';
import '../widgets/pending_bill_photo_attach_sheet.dart';

class PendingBillsListScreen extends StatefulWidget {
  final DateTime? initialInvoiceDate;
  final String? initialFirm;

  const PendingBillsListScreen({
    super.key,
    this.initialInvoiceDate,
    this.initialFirm,
  });

  @override
  State<PendingBillsListScreen> createState() => _PendingBillsListScreenState();
}

class _PendingBillsListScreenState extends State<PendingBillsListScreen> {
  DateTime? _selectedInvoiceDate;
  String _selectedFirm = 'Purva Enterprises';
  String? _selectedRouteId;
  String _searchQuery = '';
  String _statusFilter = 'pending'; // 'pending', 'all', 'paid'
  final TextEditingController _overdueDaysCtrl = TextEditingController();
  int? _overdueDaysFilter;

  @override
  void initState() {
    super.initState();
    _selectedInvoiceDate = widget.initialInvoiceDate;
    _selectedFirm = widget.initialFirm ?? 'Purva Enterprises';
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        LocationTrackingService().ensureFreshPosition();
      }
    });
  }

  @override
  void dispose() {
    _overdueDaysCtrl.dispose();
    super.dispose();
  }

  int _dueDaysFromDelivery(CollectionProvider provider, PendingBillModel b) {
    if (b.isPaid || b.balanceDue <= 0.50) return 0;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final deliv = provider.getDispatchForBill(b.id)?.completedAt ?? b.deliveryDate;
    final delivDay = DateTime(deliv.year, deliv.month, deliv.day);
    final d = today.difference(delivDay).inDays;
    return d < 0 ? 0 : d;
  }

  Future<void> _pickInvoiceDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _selectedInvoiceDate ?? DateTime.now(),
      firstDate: DateTime(2020),
      lastDate: DateTime(2035),
    );
    if (picked != null) {
      setState(() => _selectedInvoiceDate = picked);
    }
  }

  void _stepDate(int days) {
    setState(() {
      final base = _selectedInvoiceDate ?? DateTime.now();
      _selectedInvoiceDate = base.add(Duration(days: days));
    });
  }

  Future<void> _navigateToAddBill() async {
    final added = await Navigator.push<PendingBillModel>(
      context,
      MaterialPageRoute(
        builder: (_) => AddPendingBillScreen(
          initialRouteId: _selectedRouteId,
          initialBusiness: _selectedFirm,
        ),
      ),
    );
    if (added != null && mounted) {
      setState(() {
        _selectedInvoiceDate = null;
        _selectedFirm = added.firmName.isNotEmpty
            ? added.firmName
            : _selectedFirm;
        _selectedRouteId = null;
        _statusFilter = 'pending';
        _searchQuery = '';
      });
    }
  }

  Future<void> _navigateToEditBill(PendingBillModel bill) async {
    final updated = await Navigator.push<PendingBillModel>(
      context,
      MaterialPageRoute(
        builder: (_) => AddPendingBillScreen(existingBill: bill),
      ),
    );
    if (updated != null && mounted) {
      setState(() {});
    }
  }

  Future<void> _openAttachPhotosSheet(PendingBillModel bill) async {
    final updated = await PendingBillPhotoAttachSheet.show(
      context,
      bill: bill,
    );
    if (updated != null && mounted) {
      setState(() {});
    }
  }

  Future<void> _confirmDelete(PendingBillModel bill) async {
    final provider = context.read<CollectionProvider>();
    final hasSharedReceipt = provider.hasSharedReceiptForPendingBill(bill.id);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Bill?'),
        content: Text(
          hasSharedReceipt
              ? 'Delete Bill No: ${bill.billNumber} for "${bill.shopName}"?\n\nNote: This bill shares a combined receipt with other bills. Its entry will be removed from that shared receipt.'
              : 'Delete Bill No: ${bill.billNumber} for "${bill.shopName}"?\nThis cannot be undone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AppTheme.error),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );

    if (confirmed == true && mounted) {
      final messenger = ScaffoldMessenger.of(context);
      try {
        await provider.deletePendingBill(
          bill.id,
          detachSharedReceipts: hasSharedReceipt,
        );
        if (mounted) {
          messenger.showSnackBar(
            SnackBar(
              content: Text('Bill No: ${bill.billNumber} deleted'),
              backgroundColor: AppTheme.error,
            ),
          );
        }
      } catch (e) {
        if (mounted) {
          messenger.showSnackBar(
            SnackBar(
              content: Text('Could not delete ${bill.billNumber}: $e'),
              backgroundColor: Colors.red.shade800,
            ),
          );
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<CollectionProvider>();
    final canEditPendingBills =
        context.watch<AuthProvider>().currentUser?.canEditPendingBills ?? false;
    final allBills = provider.pendingBills;
    final routes = provider.routes;

    // Filter bills
    final filteredBills = allBills.where((b) {
      // Firm filter
      if (b.firmName != _selectedFirm) return false;

      // Route filter
      if (_selectedRouteId != null && _selectedRouteId!.isNotEmpty) {
        if (b.routeId != _selectedRouteId) return false;
      }

      // Invoice Date filter
      if (_selectedInvoiceDate != null) {
        final filterStr = DateFormat(
          'yyyy-MM-dd',
        ).format(_selectedInvoiceDate!);
        final billDateStr = DateFormat('yyyy-MM-dd').format(b.invoiceDate);
        if (billDateStr != filterStr) return false;
      }

      // Status filter
      if (_statusFilter == 'pending' && (b.isPaid || b.balanceDue <= 0.50)) {
        return false;
      }
      if (_statusFilter == 'paid' && !b.isPaid) return false;

      // Overdue days from delivery filter (exceeded N days while still due)
      final overdueLimit = _overdueDaysFilter;
      if (overdueLimit != null) {
        if (b.isPaid ||
            b.balanceDue <= 0.50 ||
            _dueDaysFromDelivery(provider, b) <= overdueLimit) {
          return false;
        }
      }

      // Search query
      if (_searchQuery.trim().isNotEmpty) {
        final q = _searchQuery.toLowerCase().trim();
        return b.billNumber.toLowerCase().contains(q) ||
            MarathiSearchHelper.matches(b.shopName, q) ||
            provider
                .formatOutletDisplay(b.shopName)
                .toLowerCase()
                .contains(q) ||
            MarathiSearchHelper.matches(b.routeName, q);
      }

      return true;
    }).toList()..sort((a, b) => b.createdAt.compareTo(a.createdAt));

    // Summary calculations
    final totalPendingAmount = filteredBills.fold(
      0.0,
      (sum, b) => sum + b.balanceDue,
    );
    final totalBilledAmount = filteredBills.fold(
      0.0,
      (sum, b) => sum + b.totalAmount,
    );

    final purvaPendingCount = allBills
        .where(
          (b) =>
              b.firmName == 'Purva Enterprises' &&
              !b.isPaid &&
              b.balanceDue > 0.50,
        )
        .length;
    final manasPendingCount = allBills
        .where(
          (b) =>
              b.firmName == 'Manas Sales' && !b.isPaid && b.balanceDue > 0.50,
        )
        .length;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Pending Bills'),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          tooltip: 'Back',
          onPressed: () => Navigator.pop(context),
        ),
        actions: [
          const Padding(
            padding: EdgeInsets.only(right: 4),
            child: Center(child: OutletLanguageToggleButton(compact: true)),
          ),
          if (context.watch<AuthProvider>().currentUser?.canAccessTally == true)
            IconButton(
              icon: const Icon(Icons.swap_horiz_rounded),
              tooltip: 'Accounting Hub (Import / Export)',
              onPressed: () => TallySyncDialog.show(
                context,
                initialTabIndex: 1,
                initialFirm: _selectedFirm,
              ),
            ),
          IconButton(
            icon: const Icon(Icons.sync_rounded),
            tooltip: 'Sync Bills across Devices',
            onPressed: () async {
              QuickAlert.show(
                context,
                'Syncing with cloud...',
                duration: const Duration(seconds: 1),
              );
              await context
                  .read<CollectionProvider>()
                  .syncPendingBillsFromCloud();
              if (context.mounted) {
                QuickAlert.success(context, 'Synced successfully!');
              }
            },
          ),
          IconButton(
            icon: const Icon(Icons.note_add_outlined, size: 22),
            tooltip: 'Upload New Bill',
            onPressed: _navigateToAddBill,
          ),
        ],
      ),
      body: ValueListenableBuilder<({double latitude, double longitude})?>(
        valueListenable: LocationTrackingService().livePositionNotifier,
        builder: (context, livePos, _) {
          final provider = context.read<CollectionProvider>();
          final auth = context.read<AuthProvider>();
          final sortedBills = ShopProximityHelper.sortByProximity(
            filteredBills,
            shopFor: (b) => provider.getShopById(b.shopId),
            currentPosition: livePos,
          );
          final crossFirm = ShopProximityHelper.computeCrossFirmFlags(
            allBills: allBills,
            candidateShops: [
              for (final b in sortedBills)
                if (provider.getShopById(b.shopId) != null)
                  provider.getShopById(b.shopId)!,
            ],
            allShops: provider.allShops,
            currentPosition: livePos,
          );
          final showPurvaRedDot =
              _selectedFirm != 'Purva Enterprises' &&
              crossFirm.hasPurvaAlertDot;
          final showManasRedDot =
              _selectedFirm != 'Manas Sales' && crossFirm.hasManasAlertDot;

          return ResponsiveContent(
            maxWidth: 860,
            child: RefreshIndicator(
              onRefresh: () => context
                  .read<CollectionProvider>()
                  .syncPendingBillsFromCloud(),
              child: CustomScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                slivers: [
                  SliverToBoxAdapter(
                    child: Column(
                      children: [
                        NearbyProximityTrigger(
                          auth: auth,
                          provider: provider,
                          hintWhenNearby: 'Nearby (<75m) highlighted',
                          hintWhenOffline: 'GPS off • Refresh for nearby',
                        ),
                        // Filter Bar
                        Container(
                          padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
                          color: Colors.white,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                      // Firm Selector (Purva / Manas)
                      Container(
                        padding: const EdgeInsets.all(3),
                        decoration: BoxDecoration(
                          color: Colors.grey.shade100,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: AppTheme.border),
                        ),
                        child: Row(
                          children: [
                            // Purva
                            Expanded(
                              child: InkWell(
                                onTap: () => setState(
                                  () => _selectedFirm = 'Purva Enterprises',
                                ),
                                borderRadius: BorderRadius.circular(6),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 8,
                                  ),
                                  decoration: BoxDecoration(
                                    color: _selectedFirm == 'Purva Enterprises'
                                        ? AppTheme.purvaPrimary
                                        : Colors.transparent,
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Center(
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text(
                                          'Purva ($purvaPendingCount)',
                                          style: TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w800,
                                            color:
                                                _selectedFirm ==
                                                    'Purva Enterprises'
                                                ? Colors.white
                                                : AppTheme.purvaText,
                                          ),
                                        ),
                                        if (showPurvaRedDot) ...[
                                          const SizedBox(width: 5),
                                          const FirmAlertRedDot(
                                            key: ValueKey(
                                              'pending_bills_purva_red_dot',
                                            ),
                                          ),
                                        ],
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 4),

                            // Manas
                            Expanded(
                              child: InkWell(
                                onTap: () => setState(
                                  () => _selectedFirm = 'Manas Sales',
                                ),
                                borderRadius: BorderRadius.circular(6),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 8,
                                  ),
                                  decoration: BoxDecoration(
                                    color: _selectedFirm == 'Manas Sales'
                                        ? AppTheme.manasPrimary
                                        : Colors.transparent,
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Center(
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text(
                                          'Manas ($manasPendingCount)',
                                          style: TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w800,
                                            color:
                                                _selectedFirm == 'Manas Sales'
                                                ? Colors.white
                                                : AppTheme.manasText,
                                          ),
                                        ),
                                        if (showManasRedDot) ...[
                                          const SizedBox(width: 5),
                                          const FirmAlertRedDot(
                                            key: ValueKey(
                                              'pending_bills_manas_red_dot',
                                            ),
                                          ),
                                        ],
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 8),

                      // Invoice Date Filter Bar
                      Row(
                        children: [
                          // Date Pill with Calendar Picker
                          Expanded(
                            child: InkWell(
                              onTap: _pickInvoiceDate,
                              borderRadius: BorderRadius.circular(8),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 8,
                                ),
                                decoration: BoxDecoration(
                                  color: _selectedInvoiceDate != null
                                      ? AppTheme.primary.withValues(alpha: 0.08)
                                      : Colors.grey.shade50,
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(
                                    color: _selectedInvoiceDate != null
                                        ? AppTheme.primary
                                        : AppTheme.border,
                                  ),
                                ),
                                child: Row(
                                  children: [
                                    Icon(
                                      Icons.calendar_today_outlined,
                                      size: 16,
                                      color: _selectedInvoiceDate != null
                                          ? AppTheme.primary
                                          : Colors.blueGrey,
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        _selectedInvoiceDate != null
                                            ? DateFormat('dd MMM yyyy').format(_selectedInvoiceDate!)
                                            : 'All Dates',
                                        style: TextStyle(
                                          fontSize: 12.5,
                                          fontWeight: FontWeight.w700,
                                          color: _selectedInvoiceDate != null
                                              ? AppTheme.primary
                                              : Colors.blueGrey.shade800,
                                        ),
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),

                          if (_selectedInvoiceDate != null) ...[
                            const SizedBox(width: 4),
                            // Previous Day (<)
                            IconButton(
                              icon: const Icon(Icons.chevron_left, size: 20),
                              tooltip: 'Previous Day',
                              visualDensity: VisualDensity.compact,
                              onPressed: () => _stepDate(-1),
                            ),
                            // Next Day (>)
                            IconButton(
                              icon: const Icon(Icons.chevron_right, size: 20),
                              tooltip: 'Next Day',
                              visualDensity: VisualDensity.compact,
                              onPressed: () => _stepDate(1),
                            ),
                            // Clear (All Dates)
                            InkWell(
                              onTap: () =>
                                  setState(() => _selectedInvoiceDate = null),
                              borderRadius: BorderRadius.circular(6),
                              child: Container(
                                padding: const EdgeInsets.all(7),
                                decoration: BoxDecoration(
                                  color: Colors.grey.shade200,
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: const Icon(
                                  Icons.close,
                                  size: 16,
                                  color: Colors.blueGrey,
                                ),
                              ),
                            ),
                          ] else ...[
                            const SizedBox(width: 6),
                            ElevatedButton(
                              style: ElevatedButton.styleFrom(
                                backgroundColor: Colors.grey.shade100,
                                foregroundColor: Colors.blueGrey.shade800,
                                elevation: 0,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 8,
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(8),
                                ),
                              ),
                              onPressed: () => setState(
                                () => _selectedInvoiceDate = DateTime.now(),
                              ),
                              child: const Text(
                                'Today',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                          ],
                          const SizedBox(width: 6),
                          SizedBox(
                            width: 110,
                            height: 34,
                            child: TextField(
                              key: const ValueKey(
                                'pending_bills_overdue_days_input',
                              ),
                              controller: _overdueDaysCtrl,
                              keyboardType: TextInputType.number,
                              inputFormatters: [
                                FilteringTextInputFormatter.digitsOnly,
                              ],
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w800,
                                color: _overdueDaysFilter != null
                                    ? AppTheme.balanceDueColor
                                    : const Color(0xFF0F172A),
                              ),
                              decoration: InputDecoration(
                                hintText: 'Days',
                                prefixText: 'Due > ',
                                prefixStyle: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  color: _overdueDaysFilter != null
                                      ? AppTheme.balanceDueColor
                                      : Colors.blueGrey.shade700,
                                ),
                                suffixText: 'd',
                                suffixStyle: const TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  color: Colors.blueGrey,
                                ),
                                suffixIcon: _overdueDaysCtrl.text.isNotEmpty
                                    ? GestureDetector(
                                        onTap: () {
                                          _overdueDaysCtrl.clear();
                                          setState(
                                            () => _overdueDaysFilter = null,
                                          );
                                        },
                                        child: const Icon(Icons.close, size: 14),
                                      )
                                    : null,
                                suffixIconConstraints: const BoxConstraints(
                                  minWidth: 20,
                                  minHeight: 20,
                                ),
                                isDense: true,
                                filled: true,
                                fillColor: _overdueDaysFilter != null
                                    ? const Color(0xFFFEF2F2)
                                    : Colors.grey.shade100,
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 7,
                                ),
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(8),
                                ),
                              ),
                              onChanged: (raw) => setState(
                                () => _overdueDaysFilter = int.tryParse(
                                  raw.trim(),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),

                      // Route Filter Dropdown & Status Filter Chips
                      Row(
                        children: [
                          // Route Dropdown
                          Expanded(
                            child: DropdownButtonFormField<String?>(
                              initialValue:
                                  routes.any((r) => r.id == _selectedRouteId)
                                  ? _selectedRouteId
                                  : null,
                              isExpanded: true,
                              decoration: InputDecoration(
                                hintText: 'All Routes',
                                prefixIcon: const Icon(
                                  Icons.location_on_outlined,
                                  size: 16,
                                ),
                                isDense: true,
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 8,
                                ),
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(8),
                                ),
                              ),
                              items: [
                                const DropdownMenuItem<String?>(
                                  value: null,
                                  child: Text(
                                    'All Routes',
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                                ...routes.map(
                                  (r) => DropdownMenuItem<String?>(
                                    value: r.id,
                                    child: Text(
                                      provider.formatOutletDisplay(r.name),
                                      style: const TextStyle(fontSize: 12),
                                    ),
                                  ),
                                ),
                              ],
                              onChanged: (val) =>
                                  setState(() => _selectedRouteId = val),
                            ),
                          ),
                          const SizedBox(width: 8),

                          // Status Dropdown
                          DropdownButton<String>(
                            value: _statusFilter,
                            underline: const SizedBox(),
                            borderRadius: BorderRadius.circular(8),
                            items: const [
                              DropdownMenuItem(
                                value: 'pending',
                                child: Text(
                                  'Pending Only',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                    color: Color(0xFFD97706),
                                  ),
                                ),
                              ),
                              DropdownMenuItem(
                                value: 'all',
                                child: Text(
                                  'All Bills',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                              DropdownMenuItem(
                                value: 'paid',
                                child: Text(
                                  'Paid Only',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                    color: Color(0xFF16A34A),
                                  ),
                                ),
                              ),
                            ],
                            onChanged: (val) {
                              if (val != null)
                                setState(() => _statusFilter = val);
                            },
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),

                      // Search Box
                      TextField(
                        decoration: InputDecoration(
                          hintText: 'Search bill, store...',
                          prefixIcon: const Icon(Icons.search, size: 18),
                          isDense: true,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 8,
                          ),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(8),
                          ),
                          suffixIcon: _searchQuery.isNotEmpty
                              ? IconButton(
                                  icon: const Icon(Icons.clear, size: 16),
                                  onPressed: () =>
                                      setState(() => _searchQuery = ''),
                                )
                              : null,
                        ),
                        onChanged: (val) => setState(() => _searchQuery = val),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1),

                // Subtotal Bar
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 8,
                  ),
                  color: Colors.grey.shade50,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        '${filteredBills.length} Bills',
                        style: TextStyle(
                          fontSize: 12,
                          color: Colors.blueGrey.shade800,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Flexible(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerRight,
                          child: Row(
                            children: [
                              Text(
                                'Bill: ${CurrencyFormatter.format(totalBilledAmount)}  |  ',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: Colors.blueGrey.shade600,
                                ),
                              ),
                              Text(
                            'Due: ${CurrencyFormatter.format(totalPendingAmount)}',
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w800,
                              color: AppTheme.partialBadgeColor,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
          ],
        ),
      ),
      if (sortedBills.isEmpty)
        SliverFillRemaining(
          hasScrollBody: false,
          child: Center(
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                24,
                24,
                24,
                responsiveListBottomPadding(context),
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    allBills.isNotEmpty
                        ? Icons.filter_alt_off_outlined
                        : Icons.receipt_long_outlined,
                    size: 54,
                    color: Colors.blueGrey.shade300,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    allBills.isNotEmpty
                        ? 'No bills match active filters'
                        : 'No pending bills recorded yet',
                    style: TextStyle(
                      color: Colors.blueGrey.shade800,
                      fontSize: 15,
                      fontWeight: FontWeight.bold,
                    ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    allBills.isNotEmpty
                        ? '${allBills.length} bills hidden by active filters.'
                        : 'Uploaded bills appear here.',
                    style: TextStyle(
                      color: Colors.blueGrey.shade600,
                      fontSize: 12,
                    ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 16),
                  if (allBills.isNotEmpty) ...[
                    ElevatedButton.icon(
                      icon: const Icon(Icons.clear_all, size: 18),
                      label: const Text('Reset Filters'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppTheme.primary,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 10,
                        ),
                      ),
                      onPressed: () {
                        setState(() {
                          _selectedInvoiceDate = null;
                          _selectedFirm = 'Purva Enterprises';
                          _selectedRouteId = null;
                          _statusFilter = 'pending';
                          _searchQuery = '';
                        });
                      },
                    ),
                    const SizedBox(height: 10),
                    OutlinedButton.icon(
                      icon: const Icon(Icons.add, size: 16),
                      label: const Text('Add Another Bill'),
                      onPressed: _navigateToAddBill,
                    ),
                  ] else ...[
                    ElevatedButton.icon(
                      icon: const Icon(Icons.add, size: 18),
                      label: const Text('Add Bill'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppTheme.primary,
                        foregroundColor: Colors.white,
                      ),
                      onPressed: _navigateToAddBill,
                    ),
                  ],
                ],
              ),
            ),
          ),
        )
      else
        SliverPadding(
          padding: EdgeInsets.fromLTRB(
            12,
            8,
            12,
            responsiveListBottomPadding(context),
          ),
          sliver: SliverList.builder(
            itemCount: sortedBills.length,
            itemBuilder: (context, index) {
              final bill = sortedBills[index];
                              final shop = provider.getShopById(bill.shopId);
                              final distMeters =
                                  ShopProximityHelper.distanceMeters(
                                    shop: shop,
                                    currentPosition: livePos,
                                  );
                              final isNearby =
                                  ShopProximityHelper.isWithinRadius(
                                    distMeters,
                                  );
                              final otherFirmDue = crossFirm.dueInOtherFirm(
                                bill.shopId,
                                currentFirm: bill.firmName,
                              );
                              final isPurva =
                                  bill.firmName == 'Purva Enterprises';
                              final isPaid = bill.isPaid;
                              final isPartial =
                                  !isPaid &&
                                  bill.status == 'partial' &&
                                  bill.balanceDue > 0.50;

                              return Card(
                                key: ValueKey('pending_bill_card_${bill.id}'),
                                margin: const EdgeInsets.only(bottom: 10),
                                color: isNearby
                                    ? ShopProximityHelper.nearbyFillColor
                                    : Colors.white,
                                elevation: 1,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(10),
                                  side: BorderSide(
                                    color: isNearby
                                        ? ShopProximityHelper.nearbyBorderColor
                                        : (isPaid
                                              ? Colors.green.shade200
                                              : (isPartial
                                                    ? Colors.amber.shade200
                                                    : AppTheme.border)),
                                    width: isNearby ? 1.5 : 1.0,
                                  ),
                                ),
                                child: Padding(
                                  padding: const EdgeInsets.all(12.0),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      if (isNearby || otherFirmDue > 0.50) ...[
                                        Wrap(
                                          spacing: 6,
                                          runSpacing: 4,
                                          children: [
                                            if (isNearby)
                                              NearbyStoreBadge(
                                                distanceMeters: distMeters!,
                                              ),
                                            if (otherFirmDue > 0.50)
                                              CrossFirmDueBadge(
                                                otherFirmShortName: crossFirm
                                                    .otherFirmShortLabel(
                                                      currentFirm:
                                                          bill.firmName,
                                                    ),
                                                amount: otherFirmDue,
                                                onTap: () => setState(() {
                                                  _selectedFirm =
                                                      bill.firmName ==
                                                          'Purva Enterprises'
                                                      ? 'Manas Sales'
                                                      : 'Purva Enterprises';
                                                }),
                                              ),
                                          ],
                                        ),
                                        const SizedBox(height: 6),
                                      ],
                                      // Header: Bill Number, Firm Tag, Status Badge, & Menu
                                      Row(
                                        children: [
                                          // Firm Tag
                                          Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 6,
                                              vertical: 2,
                                            ),
                                            decoration: BoxDecoration(
                                              color: isPurva
                                                  ? AppTheme.purvaLight
                                                  : AppTheme.manasLight,
                                              borderRadius:
                                                  BorderRadius.circular(4),
                                              border: Border.all(
                                                color: isPurva
                                                    ? AppTheme.purvaBorder
                                                    : AppTheme.manasBorder,
                                                width: 0.8,
                                              ),
                                            ),
                                            child: Text(
                                              isPurva ? 'PURVA' : 'MANAS',
                                              style: TextStyle(
                                                fontSize: 9.5,
                                                fontWeight: FontWeight.w800,
                                                color: isPurva
                                                    ? AppTheme.purvaText
                                                    : AppTheme.manasText,
                                                letterSpacing: 0.4,
                                              ),
                                            ),
                                          ),
                                          const SizedBox(width: 8),

                                          // Bill Number
                                          Expanded(
                                            child: Text(
                                              'Bill No: ${bill.billNumber}',
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(
                                                fontSize: 14,
                                                fontWeight: FontWeight.w800,
                                                color: Color(0xFF0F172A),
                                              ),
                                            ),
                                          ),
                                          const SizedBox(width: 6),

                                          // Status Badge
                                          Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 7,
                                              vertical: 2,
                                            ),
                                            decoration: BoxDecoration(
                                              color: isPaid
                                                  ? const Color(0xFFDCFCE7)
                                                  : (isPartial
                                                        ? const Color(
                                                            0xFFFEF3C7,
                                                          )
                                                        : const Color(
                                                            0xFFFEE2E2,
                                                          )),
                                              borderRadius:
                                                  BorderRadius.circular(4),
                                            ),
                                            child: Text(
                                              isPaid
                                                  ? 'PAID'
                                                  : (isPartial
                                                        ? 'PARTIAL'
                                                        : 'PENDING'),
                                              style: TextStyle(
                                                fontSize: 10,
                                                fontWeight: FontWeight.w800,
                                                color: isPaid
                                                    ? const Color(0xFF166534)
                                                    : (isPartial
                                                          ? const Color(
                                                              0xFF92400E,
                                                            )
                                                          : const Color(
                                                              0xFF991B1B,
                                                            )),
                                              ),
                                            ),
                                          ),
                                          const SizedBox(width: 4),

                                          if (canEditPendingBills)
                                            IconButton(
                                              key: ValueKey(
                                                'edit_pending_bill_btn_${bill.id}',
                                              ),
                                              icon: const Icon(
                                                Icons.edit_outlined,
                                                size: 18,
                                                color: AppTheme.primary,
                                              ),
                                              tooltip: 'Edit Bill',
                                              padding: const EdgeInsets.all(4),
                                              constraints:
                                                  const BoxConstraints(
                                                    minWidth: 28,
                                                    minHeight: 28,
                                                  ),
                                              visualDensity:
                                                  VisualDensity.compact,
                                              onPressed: () =>
                                                  _navigateToEditBill(bill),
                                            ),
                                          // Edit / Delete Options
                                          PopupMenuButton<String>(
                                            icon: const Icon(
                                              Icons.more_vert,
                                              size: 18,
                                              color: Colors.blueGrey,
                                            ),
                                            padding: EdgeInsets.zero,
                                            tooltip: 'Options',
                                            onSelected: (val) {
                                              if (val == 'attach_photo') {
                                                _openAttachPhotosSheet(bill);
                                              } else if (val == 'edit' &&
                                                  canEditPendingBills) {
                                                _navigateToEditBill(bill);
                                              } else if (val == 'delete') {
                                                _confirmDelete(bill);
                                              }
                                            },
                                            itemBuilder: (ctx) => [
                                              PopupMenuItem(
                                                key: ValueKey(
                                                  'attach_pending_bill_menu_${bill.id}',
                                                ),
                                                value: 'attach_photo',
                                                child: const Row(
                                                  children: [
                                                    Icon(
                                                      Icons.add_a_photo_outlined,
                                                      color: Color(0xFF1D4ED8),
                                                      size: 18,
                                                    ),
                                                    SizedBox(width: 8),
                                                    Flexible(
                                                      child: Text(
                                                        'Upload Signed Bill / Chitti',
                                                        overflow: TextOverflow
                                                            .ellipsis,
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                              ),
                                              if (canEditPendingBills)
                                                PopupMenuItem(
                                                  key: ValueKey(
                                                    'edit_pending_bill_menu_${bill.id}',
                                                  ),
                                                  value: 'edit',
                                                  child: const Row(
                                                    children: [
                                                      Icon(
                                                        Icons.edit_outlined,
                                                        color: AppTheme.primary,
                                                        size: 18,
                                                      ),
                                                      SizedBox(width: 8),
                                                      Flexible(
                                                        child: Text(
                                                          'Edit Bill',
                                                          overflow: TextOverflow
                                                              .ellipsis,
                                                        ),
                                                      ),
                                                    ],
                                                  ),
                                                ),
                                              const PopupMenuItem(
                                                value: 'delete',
                                                child: Row(
                                                  children: [
                                                    Icon(
                                                      Icons.delete_outline,
                                                      color: AppTheme.error,
                                                      size: 18,
                                                    ),
                                                    SizedBox(width: 8),
                                                    Flexible(
                                                      child: Text(
                                                        'Delete Bill',
                                                        overflow: TextOverflow
                                                            .ellipsis,
                                                        style: TextStyle(
                                                          color: AppTheme.error,
                                                        ),
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                              ),
                                            ],
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 6),

                                      // Store Name & Route
                                      Row(
                                        children: [
                                          const Icon(
                                            Icons.storefront,
                                            size: 16,
                                            color: AppTheme.primary,
                                          ),
                                          const SizedBox(width: 6),
                                          Expanded(
                                            child: Text(
                                              provider.formatOutletDisplay(
                                                bill.shopName,
                                              ),
                                              style: const TextStyle(
                                                fontSize: 14.5,
                                                fontWeight: FontWeight.w700,
                                                color: Color(0xFF0F172A),
                                              ),
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 3),
                                      Row(
                                        children: [
                                          const Icon(
                                            Icons.place_outlined,
                                            size: 13,
                                            color: Colors.blueGrey,
                                          ),
                                          const SizedBox(width: 4),
                                          Expanded(
                                            child: Text(
                                              provider.formatOutletDisplay(
                                                bill.routeName,
                                              ),
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontSize: 11.5,
                                                color: Colors.blueGrey.shade600,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 8),

                                      // Dates Row (Invoice Date & Delivery Date)
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 10,
                                          vertical: 6,
                                        ),
                                        decoration: BoxDecoration(
                                          color: Colors.grey.shade50,
                                          borderRadius: BorderRadius.circular(
                                            6,
                                          ),
                                        ),
                                        child: Row(
                                          children: [
                                            Expanded(
                                              child: Row(
                                                children: [
                                                  const Icon(
                                                    Icons.event_note,
                                                    size: 13,
                                                    color: Colors.blueGrey,
                                                  ),
                                                  const SizedBox(width: 4),
                                                  Expanded(
                                                    child: Text(
                                                      'Inv: ${DateFormat('dd MMM yyyy').format(bill.invoiceDate)}',
                                                      maxLines: 1,
                                                      overflow:
                                                          TextOverflow.ellipsis,
                                                      style: TextStyle(
                                                        fontSize: 11,
                                                        color: Colors
                                                            .blueGrey
                                                            .shade800,
                                                        fontWeight:
                                                            FontWeight.w600,
                                                      ),
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                            Container(
                                              width: 1,
                                              height: 14,
                                              color: Colors.grey.shade300,
                                            ),
                                            const SizedBox(width: 8),
                                            Expanded(
                                              child: Row(
                                                children: [
                                                  const Icon(
                                                    Icons
                                                        .local_shipping_outlined,
                                                    size: 13,
                                                    color: Colors.blueGrey,
                                                  ),
                                                  const SizedBox(width: 4),
                                                  Expanded(
                                                    child: Builder(
                                                      builder: (_) {
                                                        final effDeliv =
                                                            provider
                                                                .getDispatchForBill(
                                                                  bill.id,
                                                                )
                                                                ?.completedAt ??
                                                            bill.deliveryDate;
                                                        final dueDays =
                                                            _dueDaysFromDelivery(
                                                              provider,
                                                              bill,
                                                            );
                                                        final dueSuffix =
                                                            !bill.isPaid &&
                                                                dueDays > 0
                                                            ? ' • ${dueDays}d due'
                                                            : '';
                                                        return Text(
                                                          'Del: ${DateFormat('dd MMM yyyy').format(effDeliv)}$dueSuffix',
                                                          maxLines: 1,
                                                          overflow: TextOverflow
                                                              .ellipsis,
                                                          style: TextStyle(
                                                            fontSize: 11,
                                                            color: dueDays >= 7
                                                                ? AppTheme
                                                                      .balanceDueColor
                                                                : Colors
                                                                      .blueGrey
                                                                      .shade800,
                                                            fontWeight:
                                                                dueDays >= 7
                                                                ? FontWeight
                                                                      .w800
                                                                : FontWeight
                                                                      .w600,
                                                          ),
                                                        );
                                                      },
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      const SizedBox(height: 8),

                                      // Amounts and Photo Thumbnail Row
                                      Row(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.center,
                                        children: [
                                          // Photo thumbnail if uploaded
                                          if (bill.hasPhoto) ...[
                                            InkWell(
                                              onTap: () {
                                                Navigator.push(
                                                  context,
                                                  MaterialPageRoute(
                                                    builder: (_) =>
                                                        FullScreenImageViewer(
                                                          imagesBase64:
                                                              bill.allPhotos,
                                                          title:
                                                              'Bill No: ${bill.billNumber} - ${bill.shopName}',
                                                          subtitle:
                                                              bill.photosCount >
                                                                  1
                                                              ? '${bill.photosCount} Photos Attached'
                                                              : null,
                                                        ),
                                                  ),
                                                );
                                              },
                                              child: Stack(
                                                alignment:
                                                    Alignment.bottomRight,
                                                children: [
                                                  ClipRRect(
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                          6,
                                                        ),
                                                    child: Builder(
                                                      builder: (ctx) {
                                                        final firstPhoto =
                                                            bill
                                                                .allPhotos
                                                                .isNotEmpty
                                                            ? bill
                                                                  .allPhotos
                                                                  .first
                                                                  .trim()
                                                            : '';
                                                        final isUrlOrAsset =
                                                            firstPhoto
                                                                .startsWith(
                                                                  'http://',
                                                                ) ||
                                                            firstPhoto
                                                                .startsWith(
                                                                  'https://',
                                                                ) ||
                                                            firstPhoto
                                                                .startsWith(
                                                                  'asset:',
                                                                );
                                                        final bytes =
                                                            isUrlOrAsset
                                                            ? null
                                                            : ImageCompressHelper.safeBase64Decode(
                                                                firstPhoto,
                                                              );
                                                        if (firstPhoto
                                                                .isEmpty ||
                                                            (!isUrlOrAsset &&
                                                                bytes ==
                                                                    null)) {
                                                          return Container(
                                                            width: 52,
                                                            height: 52,
                                                            color: Colors
                                                                .grey
                                                                .shade200,
                                                            child: const Icon(
                                                              Icons
                                                                  .broken_image,
                                                              size: 20,
                                                            ),
                                                          );
                                                        }
                                                        return SizedBox(
                                                          width: 52,
                                                          height: 52,
                                                          child:
                                                              CatalogProductImage(
                                                                photoBase64:
                                                                    isUrlOrAsset
                                                                    ? null
                                                                    : firstPhoto,
                                                                photoUrl:
                                                                    isUrlOrAsset
                                                                    ? firstPhoto
                                                                    : null,
                                                                fit: BoxFit
                                                                    .cover,
                                                                cacheWidth: 140,
                                                              ),
                                                        );
                                                      },
                                                    ),
                                                  ),
                                                  if (bill.photosCount > 1)
                                                    Positioned(
                                                      top: 2,
                                                      left: 2,
                                                      child: Container(
                                                        padding:
                                                            const EdgeInsets.symmetric(
                                                              horizontal: 4,
                                                              vertical: 1,
                                                            ),
                                                        decoration: BoxDecoration(
                                                          color: const Color(
                                                            0xFF0F172A,
                                                          ),
                                                          borderRadius:
                                                              BorderRadius.circular(
                                                                4,
                                                              ),
                                                        ),
                                                        child: Text(
                                                          '${bill.photosCount}P',
                                                          style:
                                                              const TextStyle(
                                                                color: Colors
                                                                    .white,
                                                                fontSize: 9,
                                                                fontWeight:
                                                                    FontWeight
                                                                        .bold,
                                                              ),
                                                        ),
                                                      ),
                                                    ),
                                                  Container(
                                                    padding:
                                                        const EdgeInsets.all(2),
                                                    decoration: BoxDecoration(
                                                      color: Colors.black
                                                          .withValues(
                                                            alpha: 0.6,
                                                          ),
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                            4,
                                                          ),
                                                    ),
                                                    child: const Icon(
                                                      Icons.zoom_in,
                                                      size: 12,
                                                      color: Colors.white,
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                            const SizedBox(width: 10),
                                          ],

                                          // Financials
                                          Expanded(
                                            child: Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              children: [
                                                Wrap(
                                                  spacing: 8,
                                                  runSpacing: 2,
                                                  alignment: WrapAlignment.spaceBetween,
                                                  children: [
                                                    Text(
                                                      'Bill: ${CurrencyFormatter.format(bill.totalAmount)}',
                                                      style: TextStyle(
                                                        fontSize: 12,
                                                        color: Colors
                                                            .blueGrey
                                                            .shade700,
                                                      ),
                                                    ),
                                                    if (bill.collectedAmount >
                                                        0)
                                                      Text(
                                                        'Paid: ${CurrencyFormatter.format(bill.collectedAmount)}',
                                                        style: const TextStyle(
                                                          fontSize: 11.5,
                                                          color: Color(
                                                            0xFF16A34A,
                                                          ),
                                                          fontWeight:
                                                              FontWeight.w600,
                                                        ),
                                                      ),
                                                  ],
                                                ),
                                                const SizedBox(height: 2),
                                                Text(
                                                  isPaid
                                                      ? 'Balance: Cleared'
                                                      : 'Due: ${CurrencyFormatter.format(bill.balanceDue)}',
                                                  style: TextStyle(
                                                    fontSize: 14,
                                                    fontWeight: FontWeight.w800,
                                                    color: isPaid
                                                        ? const Color(
                                                            0xFF16A34A,
                                                          )
                                                        : AppTheme
                                                              .partialBadgeColor,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ],
                                      ),

                                      // Collect & Signed Bill / Chitti Actions
                                      if (!isPaid) ...[
                                        const Divider(height: 14),
                                        Row(
                                          children: [
                                            Expanded(
                                              flex: 3,
                                              child: ElevatedButton.icon(
                                                icon: const Icon(
                                                  Icons.payments_outlined,
                                                  size: 16,
                                                ),
                                                label: FittedBox(
                                                  fit: BoxFit.scaleDown,
                                                  child: Text(
                                                    'Collect ${CurrencyFormatter.format(bill.balanceDue)}',
                                                    maxLines: 1,
                                                    style: const TextStyle(
                                                      fontWeight: FontWeight.bold,
                                                      fontSize: 13,
                                                    ),
                                                  ),
                                                ),
                                                style: ElevatedButton.styleFrom(
                                                  backgroundColor: const Color(
                                                    0xFF0D9488,
                                                  ),
                                                  foregroundColor: Colors.white,
                                                  padding:
                                                      const EdgeInsets.symmetric(
                                                        horizontal: 8,
                                                        vertical: 10,
                                                      ),
                                                  shape: RoundedRectangleBorder(
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                          6,
                                                        ),
                                                  ),
                                                ),
                                                onPressed: () {
                                                  Navigator.push(
                                                    context,
                                                    MaterialPageRoute(
                                                      builder: (_) =>
                                                          MakeCollectionScreen(
                                                            initialBusiness:
                                                                bill.firmName,
                                                            initialRouteId:
                                                                bill.routeId,
                                                            initialPendingBillId:
                                                                bill.id,
                                                          ),
                                                    ),
                                                  );
                                                },
                                              ),
                                            ),
                                            const SizedBox(width: 8),
                                            Expanded(
                                              flex: 2,
                                              child: OutlinedButton.icon(
                                                key: ValueKey(
                                                  'attach_bill_chitti_photo_btn_${bill.id}',
                                                ),
                                                icon: Icon(
                                                  bill.hasPhoto
                                                      ? Icons.add_a_photo_outlined
                                                      : Icons.camera_alt_outlined,
                                                  size: 15,
                                                ),
                                                label: FittedBox(
                                                  fit: BoxFit.scaleDown,
                                                  child: Text(
                                                    bill.hasPhoto
                                                        ? '+ Bill/Chitti (${bill.photosCount})'
                                                        : 'Signed Bill / Chitti',
                                                    maxLines: 1,
                                                    style: const TextStyle(
                                                      fontWeight: FontWeight.w700,
                                                      fontSize: 12,
                                                    ),
                                                  ),
                                                ),
                                                style: OutlinedButton.styleFrom(
                                                  foregroundColor: const Color(
                                                    0xFF1D4ED8,
                                                  ),
                                                  backgroundColor: bill.hasPhoto
                                                      ? Colors.white
                                                      : const Color(0xFFEFF6FF),
                                                  side: BorderSide(
                                                    color: bill.hasPhoto
                                                        ? const Color(0xFFBFDBFE)
                                                        : const Color(0xFF60A5FA),
                                                  ),
                                                  padding:
                                                      const EdgeInsets.symmetric(
                                                        horizontal: 8,
                                                        vertical: 10,
                                                      ),
                                                  shape: RoundedRectangleBorder(
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                          6,
                                                        ),
                                                  ),
                                                ),
                                                onPressed: () =>
                                                    _openAttachPhotosSheet(bill),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
              ],
            ),
          ),
        );
        },
      ),
      floatingActionButton: FloatingActionButton.extended(
        heroTag: 'pending_bills_list_fab',
        backgroundColor: AppTheme.primary,
        icon: const Icon(Icons.add, color: Colors.white),
        label: const Text(
          'Add Bill',
          style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
        ),
        onPressed: _navigateToAddBill,
      ),
    );
  }
}
