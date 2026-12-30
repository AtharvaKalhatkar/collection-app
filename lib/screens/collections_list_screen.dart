import 'package:flutter/material.dart';
import '../widgets/billing_type_dropdown.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:intl/intl.dart';
import '../providers/auth_provider.dart';
import '../providers/collection_provider.dart';
import '../services/location_tracking_service.dart';
import '../models/payment_mode.dart';
import '../models/bill_summary.dart';
import '../utils/currency_formatter.dart';
import '../utils/shop_proximity_helper.dart';
import '../utils/theme.dart';
import 'collection_details_dialog.dart';
import 'make_collection_screen.dart';
import 'send_reminder_dialog.dart';
import 'add_shop_screen.dart';
import '../widgets/fullscreen_image_viewer.dart';
import '../models/shop_model.dart';
import '../utils/marathi_search_helper.dart';
import '../widgets/clean_ui.dart';
import '../widgets/nearby_proximity_trigger.dart';
import '../widgets/cash_counter_card.dart';
import '../widgets/edit_invoice_payment_dialog.dart';
import 'cash_handover_screen.dart';

class CollectionsListScreen extends StatefulWidget {
  final int initialTabIndex;
  final VoidCallback? onBackToOverview;

  const CollectionsListScreen({
    super.key,
    this.initialTabIndex = 0,
    this.onBackToOverview,
  });

  @override
  State<CollectionsListScreen> createState() => _CollectionsListScreenState();
}

enum InvoiceFilterStatus { pending, paid, all }

class _CollectionsListScreenState extends State<CollectionsListScreen> {
  BillingType? _billingType;
  PaymentMode? _selectedModeFilter;
  InvoiceFilterStatus _invoiceStatusFilter = InvoiceFilterStatus.all;
  String _invoiceSearchQuery = '';
  DateTime? _invoiceDateFilter;
  String? _invoiceRouteIdFilter;
  String? _invoiceShopIdFilter;
  final TextEditingController _overdueDaysCtrl = TextEditingController();
  int? _overdueDaysFilter;

  @override
  void initState() {
    super.initState();
  }

  @override
  void dispose() {
    _overdueDaysCtrl.dispose();
    super.dispose();
  }

  Color _getModeColor(PaymentMode mode) {
    switch (mode) {
      case PaymentMode.cash:
        return AppTheme.cashColor;
      case PaymentMode.upi:
        return AppTheme.upiColor;
      case PaymentMode.cheque:
        return AppTheme.chequeColor;
      case PaymentMode.netBanking:
        return AppTheme.netBankingColor;
    }
  }

  Future<void> _pickDate(BuildContext context) async {
    final provider = context.read<CollectionProvider>();
    final picked = await showDatePicker(
      context: context,
      initialDate: provider.selectedDate,
      firstDate: DateTime(2020),
      lastDate: DateTime(2035),
    );
    if (picked != null) {
      provider.setSelectedDate(picked);
    }
  }

  void _shareSummary(BuildContext context) {
    final provider = context.read<CollectionProvider>();
    final text = provider.generateWhatsAppReportText();

    Clipboard.setData(ClipboardData(text: text));
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Daily Report copied to clipboard'),
        backgroundColor: AppTheme.secondary,
        duration: Duration(seconds: 2),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<CollectionProvider>();

    return DefaultTabController(
      initialIndex: widget.initialTabIndex,
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          backgroundColor: Colors.white,
          foregroundColor: AppTheme.primary,
          title: const Text('Ledger'),
          leading: widget.onBackToOverview != null || Navigator.canPop(context)
              ? IconButton(
                  icon: const Icon(Icons.arrow_back),
                  tooltip: 'Back to Overview',
                  onPressed: () {
                    if (Navigator.canPop(context)) {
                      Navigator.pop(context);
                    } else if (widget.onBackToOverview != null) {
                      widget.onBackToOverview!();
                    }
                  },
                )
              : null,
          actions: [
            const Padding(
              padding: EdgeInsets.only(right: 4),
              child: Center(child: OutletLanguageToggleButton(compact: true)),
            ),
            IconButton(
              icon: const Icon(Icons.calendar_month_outlined, size: 20),
              tooltip: 'Date',
              constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
              padding: const EdgeInsets.all(4),
              visualDensity: VisualDensity.compact,
              onPressed: () => _pickDate(context),
            ),
            if (MediaQuery.sizeOf(context).width >= 430) ...[
              IconButton(
                icon: const Icon(Icons.sync_rounded, size: 21),
                tooltip: 'Sync across Devices',
                onPressed: () async {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('Syncing across all devices...'),
                      duration: Duration(seconds: 1),
                    ),
                  );
                  final ok = await context.read<CollectionProvider>().syncAllWithCloud(notify: true);
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(ok
                            ? 'Synced collections and bills across all devices!'
                            : 'Sync failed: check internet connection'),
                        backgroundColor: ok ? const Color(0xFF10B981) : AppTheme.balanceDueColor,
                        duration: const Duration(seconds: 2),
                      ),
                    );
                  }
                },
              ),
              IconButton(
                icon: const Icon(Icons.add_business_outlined, size: 21),
                tooltip: 'Add Outlet',
                onPressed: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const AddShopScreen()),
                  );
                },
              ),
              IconButton(
                icon: const Icon(Icons.share_outlined, size: 20),
                tooltip: 'Copy',
                onPressed: () => _shareSummary(context),
              ),
            ] else
              PopupMenuButton<String>(
                tooltip: 'More Options',
                icon: const Icon(Icons.more_vert),
                onSelected: (val) async {
                  if (val == 'sync') {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('Syncing across all devices...'),
                        duration: Duration(seconds: 1),
                      ),
                    );
                    final ok = await context.read<CollectionProvider>().syncAllWithCloud(notify: true);
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(ok
                              ? 'Synced collections and bills!'
                              : 'Sync failed: check internet'),
                          backgroundColor: ok ? const Color(0xFF10B981) : AppTheme.balanceDueColor,
                          duration: const Duration(seconds: 2),
                        ),
                      );
                    }
                  } else if (val == 'add_outlet') {
                    Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => const AddShopScreen()),
                    );
                  } else if (val == 'copy') {
                    _shareSummary(context);
                  }
                },
                itemBuilder: (_) => const [
                  PopupMenuItem(
                    value: 'sync',
                    child: Row(
                      children: [
                        Icon(Icons.sync_rounded, size: 18),
                        SizedBox(width: 8),
                        Text('Sync'),
                      ],
                    ),
                  ),
                  PopupMenuItem(
                    value: 'add_outlet',
                    child: Row(
                      children: [
                        Icon(Icons.add_business_outlined, size: 18),
                        SizedBox(width: 8),
                        Text('Add Outlet'),
                      ],
                    ),
                  ),
                  PopupMenuItem(
                    value: 'copy',
                    child: Row(
                      children: [
                        Icon(Icons.share_outlined, size: 18),
                        SizedBox(width: 8),
                        Text('Copy Summary'),
                      ],
                    ),
                  ),
                ],
              ),
          ],
          bottom: PreferredSize(
            preferredSize: const Size.fromHeight(44),
            child: Container(
              decoration: const BoxDecoration(
                color: Colors.white,
                border: Border(top: BorderSide(color: AppTheme.border)),
              ),
              child: const TabBar(
                indicatorColor: AppTheme.purvaPrimary,
                indicatorWeight: 2.5,
                indicatorSize: TabBarIndicatorSize.tab,
                labelColor: AppTheme.purvaPrimary,
                unselectedLabelColor: AppTheme.textSecondary,
                labelStyle: TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                unselectedLabelStyle: TextStyle(fontWeight: FontWeight.w500, fontSize: 13),
                tabs: [
                  Tab(
                    height: 44,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.receipt_long_outlined, size: 16),
                        SizedBox(width: 6),
                        Text('Daily'),
                      ],
                    ),
                  ),
                  Tab(
                    height: 44,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.pending_actions_outlined, size: 16),
                        SizedBox(width: 6),
                        Text('Invoices'),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        body: ResponsiveContent(
          maxWidth: 860,
          child: TabBarView(
            children: [
              _buildDailyLedgerTab(context, provider),
              _buildInvoiceStatusTab(context, provider),
            ],
          ),
        ),
      ),
    );
  }

  // --- DUAL-FIRM QUICK SWITCHER (ALL / PURVA / MANAS) ---
  Widget _buildFirmFilterBar(CollectionProvider provider) {
    final purvaTotal = provider.getTotalCollectionForBusiness('Purva Enterprises');
    final manasTotal = provider.getTotalCollectionForBusiness('Manas Sales');
    final allTotal = purvaTotal + manasTotal;
    final selectedFirm = provider.filterBusiness;

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppTheme.border),
      ),
      child: Row(
        children: [
          // ALL FIRMS
          Expanded(
            child: InkWell(
              onTap: () => provider.setFilterBusiness(null),
              borderRadius: BorderRadius.circular(7),
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 8),
                decoration: BoxDecoration(
                  color: selectedFirm == null
                      ? AppTheme.primary
                      : Colors.grey.shade100,
                  borderRadius: BorderRadius.circular(7),
                  border: Border.all(
                    color: selectedFirm == null
                        ? AppTheme.primary
                        : AppTheme.border,
                  ),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'ALL',
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.5,
                        color: selectedFirm == null
                            ? Colors.white
                            : AppTheme.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      CurrencyFormatter.format(allTotal),
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w800,
                        color: selectedFirm == null
                            ? Colors.white
                            : AppTheme.primary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(width: 6),

          // PURVA
          Expanded(
            child: InkWell(
              onTap: () => provider.setFilterBusiness(
                selectedFirm == 'Purva Enterprises' ? null : 'Purva Enterprises',
              ),
              borderRadius: BorderRadius.circular(7),
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 8),
                decoration: BoxDecoration(
                  color: selectedFirm == 'Purva Enterprises'
                      ? AppTheme.purvaPrimary
                      : AppTheme.purvaLight,
                  borderRadius: BorderRadius.circular(7),
                  border: Border.all(
                    color: selectedFirm == 'Purva Enterprises'
                        ? AppTheme.purvaPrimary
                        : AppTheme.purvaBorder,
                  ),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'PURVA',
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.5,
                        color: selectedFirm == 'Purva Enterprises'
                            ? Colors.white
                            : AppTheme.purvaText,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      CurrencyFormatter.format(purvaTotal),
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w800,
                        color: selectedFirm == 'Purva Enterprises'
                            ? Colors.white
                            : AppTheme.purvaPrimary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(width: 6),

          // MANAS
          Expanded(
            child: InkWell(
              onTap: () => provider.setFilterBusiness(
                selectedFirm == 'Manas Sales' ? null : 'Manas Sales',
              ),
              borderRadius: BorderRadius.circular(7),
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 8),
                decoration: BoxDecoration(
                  color: selectedFirm == 'Manas Sales'
                      ? AppTheme.manasPrimary
                      : AppTheme.manasLight,
                  borderRadius: BorderRadius.circular(7),
                  border: Border.all(
                    color: selectedFirm == 'Manas Sales'
                        ? AppTheme.manasPrimary
                        : AppTheme.manasBorder,
                  ),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'MANAS',
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.5,
                        color: selectedFirm == 'Manas Sales'
                            ? Colors.white
                            : AppTheme.manasText,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      CurrencyFormatter.format(manasTotal),
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w800,
                        color: selectedFirm == 'Manas Sales'
                            ? Colors.white
                            : AppTheme.manasPrimary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  // --- TAB 1: DAILY TRANSACTION LEDGER ---
  Widget _buildDailyLedgerTab(BuildContext context, CollectionProvider provider) {
    final allForDay = provider.getFilteredCollections();
    final filteredList = _selectedModeFilter == null
        ? allForDay
        : allForDay.where((c) => c.paymentMode == _selectedModeFilter).toList();

    final dateStr = DateFormat('dd MMM yyyy').format(provider.selectedDate);
    final isToday = DateFormat('yyyy-MM-dd').format(provider.selectedDate) ==
        DateFormat('yyyy-MM-dd').format(DateTime.now());

    final subtotalCollected = filteredList.fold(0.0, (s, c) => s + c.collectedAmount);
    final subtotalBalance = provider.calculateTotalBalanceDue(filteredList);
    final auth = context.read<AuthProvider>();

    return ValueListenableBuilder<({double latitude, double longitude})?>(
      valueListenable: LocationTrackingService().livePositionNotifier,
      builder: (context, livePos, _) {
        final sortedList = ShopProximityHelper.sortByProximity(
          filteredList,
          shopFor: (c) => provider.getShopById(c.shopId),
          currentPosition: livePos,
        );
        return CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverToBoxAdapter(
              child: Column(
                children: [
                  NearbyProximityTrigger(
                    auth: auth,
                    provider: provider,
                    hintWhenNearby:
                        'Location on • Stores within 75 m float to top & highlight light green',
                    hintWhenOffline:
                        'Location off • Tap “Refresh Location” to highlight outlets within 75 m',
                  ),
                  // Filter Bar
                  Container(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                    color: Colors.white,
                    child: Column(
            children: [
              _buildFirmFilterBar(provider),
              // Date & Business Filter Row
              Row(
                children: [
                  Flexible(
                    child: InkWell(
                      onTap: () => _pickDate(context),
                      borderRadius: BorderRadius.circular(6),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                        decoration: BoxDecoration(
                          color: AppTheme.primary.withValues(alpha: 0.05),
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(color: AppTheme.border),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.event, size: 15, color: AppTheme.primary),
                            const SizedBox(width: 6),
                            Flexible(
                              child: Text(
                                isToday ? 'Today ($dateStr)' : dateStr,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 12,
                                  color: AppTheme.primary,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  if (!isToday)
                    TextButton(
                      onPressed: () => provider.setSelectedDate(DateTime.now()),
                      style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
                      child: const Text('Today', style: TextStyle(fontSize: 12)),
                    ),
                ],
              ),
              const SizedBox(height: 8),

              // Search Bar
              TextField(
                decoration: InputDecoration(
                  hintText: 'Search store, bill, route...',
                  prefixIcon: const Icon(Icons.search, size: 18),
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  suffixIcon: provider.searchQuery.isNotEmpty
                      ? IconButton(
                          icon: const Icon(Icons.clear, size: 16),
                          onPressed: () => provider.setSearchQuery(''),
                        )
                      : null,
                ),
                onChanged: (val) => provider.setSearchQuery(val),
              ),
              const SizedBox(height: 8),

              // Mode Filter Dropdown
              DropdownButtonFormField<PaymentMode?>(
                key: ValueKey('ledger_mode_dd_$_selectedModeFilter'),
                initialValue: _selectedModeFilter,
                isExpanded: true,
                decoration: InputDecoration(
                  labelText: 'Mode',
                  prefixIcon: Icon(
                    _selectedModeFilter?.icon ?? Icons.payments_outlined,
                    size: 18,
                    color: _selectedModeFilter != null ? _getModeColor(_selectedModeFilter!) : AppTheme.primary,
                  ),
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                ),
                items: [
                  DropdownMenuItem<PaymentMode?>(
                    value: null,
                    child: Text(
                      'All Modes (${allForDay.length} collections)',
                      style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
                    ),
                  ),
                  ...PaymentMode.values.map((mode) {
                    final count = allForDay.where((c) => c.paymentMode == mode).length;
                    return DropdownMenuItem<PaymentMode?>(
                      value: mode,
                      child: Row(
                        children: [
                          Icon(mode.icon, size: 16, color: _getModeColor(mode)),
                          const SizedBox(width: 8),
                          Text(
                            '${mode.label} ($count)',
                            style: TextStyle(
                              fontSize: 13,
                              color: _getModeColor(mode),
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    );
                  }),
                ],
                onChanged: (val) {
                  setState(() => _selectedModeFilter = val);
                },
              ),
            ],
          ),
        ),
        const Divider(height: 1),

        // Subtotal Bar
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          color: Colors.grey.shade50,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                '${filteredList.length} Entries',
                style: TextStyle(fontSize: 12, color: Colors.blueGrey.shade700, fontWeight: FontWeight.w600),
              ),
              const SizedBox(width: 8),
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerRight,
                  child: Row(
                    children: [
                      if (subtotalBalance > 0) ...[
                        Text(
                          'Due: ${CurrencyFormatter.format(subtotalBalance)}  |  ',
                          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: AppTheme.partialBadgeColor),
                        ),
                      ],
                      Text(
                        'Collected: ${CurrencyFormatter.format(subtotalCollected)}',
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.bold,
                          color: AppTheme.primary,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Builder(
                        builder: (btnCtx) {
                          final u = btnCtx.read<AuthProvider>().currentUser;
                          final isSubmitter =
                              u != null &&
                              !u.isSuperAdmin &&
                              !u.isOffice &&
                              !u.isAkashUser;
                          return InkWell(
                            key: const ValueKey('ledger_submit_report_btn'),
                            borderRadius: BorderRadius.circular(6),
                            onTap: () {
                              Navigator.push(
                                btnCtx,
                                MaterialPageRoute(
                                  builder: (_) => CashHandoverScreen(
                                    initialDate: provider.selectedDate,
                                    initialBusiness:
                                        provider.filterBusiness ?? 'All',
                                    initialStaffName:
                                        isSubmitter ? u.plainName : null,
                                    isSubmitReportFlow: isSubmitter,
                                  ),
                                ),
                              );
                            },
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                color: AppTheme.manasPrimary,
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Icon(
                                    Icons.fact_check_outlined,
                                    size: 13,
                                    color: Colors.white,
                                  ),
                                  const SizedBox(width: 4),
                                  Text(
                                    isSubmitter
                                        ? 'Submit Report'
                                        : 'Staff Reports',
                                    style: const TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w800,
                                      color: Colors.white,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
                ],
              ),
            ),

        // List of Collections
        if (filteredList.isEmpty)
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
                    Icon(Icons.receipt_long_outlined, size: 48, color: Colors.blueGrey.shade200),
                    const SizedBox(height: 10),
                    Text(
                      'No collections found',
                      style: TextStyle(color: Colors.blueGrey.shade600, fontSize: 13),
                    ),
                    const SizedBox(height: 12),
                    ElevatedButton.icon(
                      icon: const Icon(Icons.add, size: 16),
                      label: const Text('Collect'),
                      style: ElevatedButton.styleFrom(backgroundColor: AppTheme.primary),
                      onPressed: () {
                        Navigator.push(
                          context,
                          MaterialPageRoute(builder: (_) => const MakeCollectionScreen()),
                        );
                      },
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
              8,
              12,
              MediaQuery.paddingOf(context).bottom + 24,
            ),
            sliver: SliverList.builder(
              itemCount: sortedList.length,
              itemBuilder: (context, index) {
                final item = sortedList[index];
                    final modeColor = _getModeColor(item.paymentMode);
                    final timeStr = DateFormat('hh:mm a').format(item.collectedAt);
                    final billSummary = provider.getBillSummary(item.shopId, item.billNumber);
                    final currentBillDue = billSummary != null ? billSummary.balanceDue : (item.balanceRemaining ?? 0.0);
                    final isBillPending = currentBillDue > 0.50;
                    final billPhotos = item.allPhotoSources.isNotEmpty
                        ? item.allPhotoSources
                        : provider.getPhotosForBill(item.billNumber, businessName: item.businessName, shopId: item.shopId, shopName: item.shopName);
                    final firstPhoto = billPhotos.isNotEmpty ? billPhotos.first : item.photoBase64;
                    final hasPhotoSource = firstPhoto != null && firstPhoto.trim().isNotEmpty;
                    final distMeters = ShopProximityHelper.distanceMeters(
                      shop: provider.getShopById(item.shopId),
                      currentPosition: livePos,
                    );
                    final isNearby = ShopProximityHelper.isWithinRadius(distMeters);

                    return Card(
                      key: ValueKey('ledger_card_${item.id}'),
                      margin: const EdgeInsets.only(bottom: 8),
                      color: isNearby ? ShopProximityHelper.nearbyFillColor : null,
                      shape: isNearby
                          ? RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                              side: const BorderSide(
                                color: ShopProximityHelper.nearbyBorderColor,
                                width: 1.5,
                              ),
                            )
                          : null,
                      child: InkWell(
                        borderRadius: BorderRadius.circular(12),
                        onTap: () {
                          showDialog(
                            context: context,
                            builder: (ctx) => CollectionDetailsDialog(collection: item),
                          );
                        },
                        child: Padding(
                          padding: const EdgeInsets.all(12.0),
                          child: Row(
                            children: [
                              Builder(
                                builder: (ctx) {
                                  if (hasPhotoSource) {
                                    final hasMultiple = billPhotos.length > 1;
                                    final isUrl = firstPhoto.trim().startsWith('http://') || firstPhoto.trim().startsWith('https://');
                                    return Padding(
                                      padding: const EdgeInsets.only(right: 10.0),
                                      child: InkWell(
                                        onTap: () {
                                          Navigator.push(
                                            context,
                                            MaterialPageRoute(
                                              builder: (_) => FullScreenImageViewer(
                                                imagesBase64: billPhotos.isNotEmpty ? billPhotos : [firstPhoto],
                                                title: 'Bill No: ${item.billNumber} - ${provider.formatOutletDisplay(item.shopName)}',
                                                subtitle: hasMultiple
                                                    ? '${billPhotos.length} Photos Attached • ${item.businessName}'
                                                    : '${item.businessName} • ${provider.formatOutletDisplay(item.routeName)}',
                                              ),
                                            ),
                                          );
                                        },
                                        child: Stack(
                                          alignment: Alignment.bottomRight,
                                          children: [
                                            ClipRRect(
                                              borderRadius: BorderRadius.circular(8),
                                              child: SizedBox(
                                                width: 44,
                                                height: 44,
                                                child: CatalogProductImage(
                                                  photoBase64: isUrl ? null : firstPhoto,
                                                  photoUrl: isUrl ? firstPhoto : null,
                                                  fit: BoxFit.cover,
                                                  iconSize: 20,
                                                  cacheWidth: 140,
                                                ),
                                              ),
                                            ),
                                            Container(
                                              padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 1),
                                              decoration: BoxDecoration(
                                                color: Colors.black.withValues(alpha: 0.7),
                                                borderRadius: BorderRadius.circular(4),
                                              ),
                                              child: Row(
                                                mainAxisSize: MainAxisSize.min,
                                                children: [
                                                  if (hasMultiple) ...[
                                                    Text(
                                                      '${billPhotos.length}',
                                                      style: const TextStyle(fontSize: 9, color: Colors.amberAccent, fontWeight: FontWeight.bold),
                                                    ),
                                                    const SizedBox(width: 2),
                                                  ],
                                                  const Icon(Icons.zoom_in, size: 10, color: Colors.white),
                                                ],
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    );
                                  }

                                  return Container(
                                    width: 40,
                                    height: 40,
                                    margin: const EdgeInsets.only(right: 12),
                                    decoration: BoxDecoration(
                                      color: modeColor.withValues(alpha: 0.1),
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: Center(
                                      child: Icon(
                                        item.paymentMode.icon,
                                        size: 20,
                                        color: modeColor,
                                      ),
                                    ),
                                  );
                                },
                              ),

                              // Details
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    if (isNearby) ...[
                                      NearbyStoreBadge(distanceMeters: distMeters!),
                                      const SizedBox(height: 4),
                                    ],
                                    Row(
                                      children: [
                                        Expanded(
                                          child: Text(
                                            provider.formatOutletDisplay(item.shopName),
                                            style: const TextStyle(
                                              fontSize: 14,
                                              fontWeight: FontWeight.w700,
                                              color: Color(0xFF0F172A),
                                            ),
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ),
                                        if (hasPhotoSource)
                                          const Padding(
                                            padding: EdgeInsets.only(left: 4.0),
                                            child: Icon(Icons.attach_file, size: 14, color: Colors.blueGrey),
                                          ),
                                      ],
                                    ),
                                    const SizedBox(height: 2),
                                    Wrap(
                                      spacing: 8,
                                      runSpacing: 2,
                                      crossAxisAlignment: WrapCrossAlignment.center,
                                      children: [
                                        Text(
                                          'Bill #${item.billNumber}',
                                          style: TextStyle(fontSize: 12, color: Colors.blueGrey.shade700),
                                        ),
                                        Text(
                                          CurrencyFormatter.format(item.billAmount),
                                          style: TextStyle(fontSize: 11, color: Colors.blueGrey.shade500),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 3),
                                    Wrap(
                                      spacing: 6,
                                      runSpacing: 3,
                                      crossAxisAlignment: WrapCrossAlignment.center,
                                      children: [
                                        Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                                          decoration: BoxDecoration(
                                            color: AppTheme.getBusinessLightColor(item.businessName),
                                            borderRadius: BorderRadius.circular(4),
                                            border: Border.all(color: AppTheme.getBusinessBorderColor(item.businessName), width: 0.8),
                                          ),
                                          child: Text(
                                            item.businessName == 'Purva Enterprises' ? 'PURVA' : (item.businessName == 'Manas Sales' ? 'MANAS' : item.businessName),
                                            style: TextStyle(
                                              fontSize: 9,
                                              fontWeight: FontWeight.w800,
                                              color: AppTheme.getBusinessTextColor(item.businessName),
                                              letterSpacing: 0.3,
                                            ),
                                          ),
                                        ),
                                        Text(
                                          '${provider.formatOutletDisplay(item.routeName)} • $timeStr',
                                          style: TextStyle(fontSize: 11, color: Colors.blueGrey.shade400),
                                        ),
                                        if (isBillPending)
                                          Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                                            decoration: BoxDecoration(
                                              color: AppTheme.chequeColor.withValues(alpha: 0.1),
                                              borderRadius: BorderRadius.circular(3),
                                            ),
                                            child: Text(
                                              'Due: ${CurrencyFormatter.format(currentBillDue)}',
                                              style: const TextStyle(
                                                fontSize: 9,
                                                fontWeight: FontWeight.bold,
                                                color: AppTheme.partialBadgeColor,
                                              ),
                                            ),
                                          )
                                        else
                                          Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                                            decoration: BoxDecoration(
                                              color: Colors.green.withValues(alpha: 0.1),
                                              borderRadius: BorderRadius.circular(3),
                                            ),
                                            child: const Text(
                                              'Settled',
                                              style: TextStyle(
                                                fontSize: 9,
                                                fontWeight: FontWeight.bold,
                                                color: Colors.green,
                                              ),
                                            ),
                                          ),
                                      ],
                                    ),
                                    if (item.paymentMode == PaymentMode.cash &&
                                        (item.cashDenominations?.isNotEmpty ==
                                                true ||
                                            item.cashReturnedDenominations
                                                    ?.isNotEmpty ==
                                                true))
                                      Padding(
                                        padding: const EdgeInsets.only(top: 3),
                                        child: Text(
                                          formatCashDenominationsSummary(
                                            item.cashDenominations,
                                            returnedDenominations:
                                                item.cashReturnedDenominations,
                                          ),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            fontSize: 10.5,
                                            fontWeight: FontWeight.w700,
                                            color: AppTheme.cashColor,
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 8),

                              // Amount & Mode Badge
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.end,
                                children: [
                                  Text(
                                    CurrencyFormatter.format(item.collectedAmount),
                                    style: TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w800,
                                      color: modeColor,
                                    ),
                                  ),
                                  const SizedBox(height: 3),
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: modeColor.withValues(alpha: 0.08),
                                      borderRadius: BorderRadius.circular(4),
                                    ),
                                    child: Text(
                                      item.paymentMode.label,
                                      style: TextStyle(
                                        fontSize: 10,
                                        fontWeight: FontWeight.w700,
                                        color: modeColor,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
          ),
          ],
        );
      },
    );
  }

  // Searchable Route Picker Dialog / BottomSheet for Invoices
  void _openInvoiceRoutePicker(CollectionProvider provider) {
    final routes = provider.routes;
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) {
        String routeQuery = '';
        return StatefulBuilder(
          builder: (context, setModalState) {
            final filteredRoutes = routes.where((r) {
              if (routeQuery.trim().isEmpty) return true;
              return MarathiSearchHelper.matches(r.name, routeQuery.trim().toLowerCase());
            }).toList();

            return SafeArea(
              child: Padding(
                padding: EdgeInsets.only(
                  top: 16,
                  left: 16,
                  right: 16,
                  bottom: MediaQuery.of(context).viewInsets.bottom + 16,
                ),
                child: SizedBox(
                  height: MediaQuery.of(context).size.height * 0.65,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Text(
                            'Filter by Route',
                            style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
                          ),
                          IconButton(
                            icon: const Icon(Icons.close),
                            onPressed: () => Navigator.pop(ctx),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      TextField(
                        decoration: InputDecoration(
                          hintText: 'Search route...',
                          prefixIcon: const Icon(Icons.search, size: 20),
                          isDense: true,
                          filled: true,
                          fillColor: Colors.grey.shade100,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(10),
                            borderSide: BorderSide(color: Colors.grey.shade300),
                          ),
                        ),
                        onChanged: (val) => setModalState(() => routeQuery = val),
                      ),
                      const SizedBox(height: 8),
                      ListTile(
                        dense: true,
                        leading: const Icon(Icons.all_inclusive, color: AppTheme.primary, size: 20),
                        title: const Text('All Routes', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                        selected: _invoiceRouteIdFilter == null,
                        trailing: _invoiceRouteIdFilter == null
                            ? const Icon(Icons.check, color: AppTheme.primary, size: 18)
                            : null,
                        onTap: () {
                          setState(() {
                            _invoiceRouteIdFilter = null;
                          });
                          Navigator.pop(ctx);
                        },
                      ),
                      const Divider(height: 1),
                      Expanded(
                        child: filteredRoutes.isEmpty
                            ? Center(
                                child: Padding(
                                  padding: const EdgeInsets.all(20.0),
                                  child: Text('No routes found', style: TextStyle(color: Colors.blueGrey.shade600)),
                                ),
                              )
                            : ListView.separated(
                                itemCount: filteredRoutes.length,
                                separatorBuilder: (_, _) => const Divider(height: 1),
                                itemBuilder: (context, idx) {
                                  final r = filteredRoutes[idx];
                                  final isSelected = _invoiceRouteIdFilter == r.id;
                                  final shopCount = provider.getShopsForRoute(r.id).length;
                                  return ListTile(
                                    dense: true,
                                    leading: CircleAvatar(
                                      radius: 14,
                                      backgroundColor: isSelected ? AppTheme.primary : Colors.grey.shade200,
                                      child: Icon(Icons.alt_route, size: 15, color: isSelected ? Colors.white : Colors.blueGrey),
                                    ),
                                    title: Text(
                                      provider.formatOutletDisplay(r.name),
                                      style: TextStyle(
                                        fontWeight: isSelected ? FontWeight.bold : FontWeight.w600,
                                        fontSize: 13,
                                        color: isSelected ? AppTheme.primary : Colors.black87,
                                      ),
                                    ),
                                    subtitle: Text('$shopCount outlets', style: const TextStyle(fontSize: 11)),
                                    trailing: isSelected
                                        ? const Icon(Icons.check, color: AppTheme.primary, size: 18)
                                        : null,
                                    onTap: () {
                                      setState(() {
                                        _invoiceRouteIdFilter = r.id;
                                        if (_invoiceShopIdFilter != null) {
                                          final currentShop = provider.getShopById(_invoiceShopIdFilter!);
                                          if (currentShop != null && currentShop.routeId != r.id) {
                                            _invoiceShopIdFilter = null;
                                          }
                                        }
                                      });
                                      Navigator.pop(ctx);
                                    },
                                  );
                                },
                              ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  // Searchable Outlet Picker Dialog / BottomSheet for Invoices
  void _openInvoiceShopPicker(CollectionProvider provider) {
    final List<ShopModel> availableShops = _invoiceRouteIdFilter != null
        ? provider.getShopsForRoute(_invoiceRouteIdFilter!)
        : provider.shops;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) {
        String query = '';
        return StatefulBuilder(
          builder: (context, setModalState) {
            final filtered = availableShops.where((s) {
              if (query.trim().isEmpty) return true;
              final q = query.trim().toLowerCase();
              return MarathiSearchHelper.matches(s.name, q) ||
                  s.mobileNumber.contains(q) ||
                  MarathiSearchHelper.matches(s.address, q);
            }).toList();

            return SafeArea(
              child: Padding(
                padding: EdgeInsets.only(
                  top: 16,
                  left: 16,
                  right: 16,
                  bottom: MediaQuery.of(context).viewInsets.bottom + 16,
                ),
                child: SizedBox(
                  height: MediaQuery.of(context).size.height * 0.7,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'Filter by Outlet',
                                style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
                              ),
                              if (_invoiceRouteIdFilter != null)
                                Text(
                                  'Route: ${provider.getRouteName(_invoiceRouteIdFilter!)}',
                                  style: TextStyle(fontSize: 12, color: Colors.blueGrey.shade700),
                                ),
                            ],
                          ),
                          IconButton(
                            icon: const Icon(Icons.close),
                            onPressed: () => Navigator.pop(ctx),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      TextField(
                        decoration: InputDecoration(
                          hintText: 'Search outlet by name, phone...',
                          prefixIcon: const Icon(Icons.search, size: 20),
                          isDense: true,
                          filled: true,
                          fillColor: Colors.grey.shade100,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(10),
                            borderSide: BorderSide(color: Colors.grey.shade300),
                          ),
                        ),
                        onChanged: (val) {
                          setModalState(() => query = val);
                        },
                      ),
                      const SizedBox(height: 8),
                      ListTile(
                        dense: true,
                        leading: const Icon(Icons.all_inclusive, color: AppTheme.primary, size: 20),
                        title: const Text('All Outlets', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                        selected: _invoiceShopIdFilter == null,
                        trailing: _invoiceShopIdFilter == null
                            ? const Icon(Icons.check, color: AppTheme.primary, size: 18)
                            : null,
                        onTap: () {
                          setState(() {
                            _invoiceShopIdFilter = null;
                          });
                          Navigator.pop(ctx);
                        },
                      ),
                      const Divider(height: 1),
                      Expanded(
                        child: filtered.isEmpty
                            ? Center(
                                child: Padding(
                                  padding: const EdgeInsets.all(20.0),
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(Icons.storefront_outlined, size: 40, color: Colors.blueGrey.shade300),
                                      const SizedBox(height: 8),
                                      Text(
                                        query.isEmpty
                                            ? 'No outlets found'
                                            : 'No outlets match "$query"',
                                        style: TextStyle(color: Colors.blueGrey.shade600),
                                      ),
                                    ],
                                  ),
                                ),
                              )
                            : ListView.separated(
                                itemCount: filtered.length,
                                separatorBuilder: (_, _) => const Divider(height: 1),
                                itemBuilder: (context, idx) {
                                  final s = filtered[idx];
                                  final isSelected = s.id == _invoiceShopIdFilter;
                                  return ListTile(
                                    dense: true,
                                    contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                    leading: CircleAvatar(
                                      radius: 14,
                                      backgroundColor: isSelected ? AppTheme.primary : Colors.grey.shade200,
                                      foregroundColor: isSelected ? Colors.white : Colors.blueGrey.shade800,
                                      child: Text(
                                        s.name.isNotEmpty ? s.name[0].toUpperCase() : 'S',
                                        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
                                      ),
                                    ),
                                    title: Text(
                                      s.name,
                                      style: TextStyle(
                                        fontWeight: isSelected ? FontWeight.bold : FontWeight.w600,
                                        fontSize: 13,
                                        color: isSelected ? AppTheme.primary : const Color(0xFF0F172A),
                                      ),
                                    ),
                                    subtitle: Text(
                                      '${s.mobileNumber} • ${provider.getRouteName(s.routeId)}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(fontSize: 11, color: Colors.blueGrey.shade600),
                                    ),
                                    trailing: isSelected
                                        ? const Icon(Icons.check_circle, color: AppTheme.primary, size: 18)
                                        : null,
                                    onTap: () {
                                      setState(() {
                                        _invoiceShopIdFilter = s.id;
                                        if (_invoiceRouteIdFilter == null && s.routeId.isNotEmpty) {
                                          _invoiceRouteIdFilter = s.routeId;
                                        }
                                      });
                                      Navigator.pop(ctx);
                                    },
                                  );
                                },
                              ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  // --- TAB 2: INVOICE STATUS TRACKER (PENDING VS PAID) ---
  Widget _buildInvoiceStatusTab(BuildContext context, CollectionProvider provider) {
    final activeFirm = provider.filterBusiness;
    var allSummaries = provider.getAllBillSummaries(forBusiness: activeFirm, billingType: _billingType);

    // Apply Route filter
    if (_invoiceRouteIdFilter != null && _invoiceRouteIdFilter!.isNotEmpty) {
      allSummaries = allSummaries.where((b) => b.routeId == _invoiceRouteIdFilter).toList();
    }

    // Apply Shop filter
    if (_invoiceShopIdFilter != null && _invoiceShopIdFilter!.isNotEmpty) {
      allSummaries = allSummaries.where((b) => b.shopId == _invoiceShopIdFilter).toList();
    }

    // Apply Date filter
    if (_invoiceDateFilter != null) {
      final filterDateStr = DateFormat('yyyy-MM-dd').format(_invoiceDateFilter!);
      allSummaries = allSummaries.where((b) {
        final bDateStr = DateFormat('yyyy-MM-dd').format(b.billDate);
        return bDateStr == filterDateStr;
      }).toList();
    }

    // Apply Overdue Days from Delivery Date filter (exceeded N days while still due)
    final overdueLimit = _overdueDaysFilter;
    if (overdueLimit != null) {
      allSummaries = allSummaries
          .where(
            (b) => b.isPending && b.dueDaysFromDelivery() > overdueLimit,
          )
          .toList()
        ..sort(
          (a, b) =>
              b.dueDaysFromDelivery().compareTo(a.dueDaysFromDelivery()),
        );
    }

    final pendingBills = allSummaries.where((b) => b.isPending).toList();
    final paidBills = allSummaries.where((b) => b.isPaid).toList();

    List<BillSummary> displayedList;
    switch (_invoiceStatusFilter) {
      case InvoiceFilterStatus.pending:
        displayedList = pendingBills;
        break;
      case InvoiceFilterStatus.paid:
        displayedList = paidBills;
        break;
      case InvoiceFilterStatus.all:
        displayedList = allSummaries;
        break;
    }

    if (_invoiceSearchQuery.trim().isNotEmpty) {
      final q = _invoiceSearchQuery.toLowerCase().trim();
      displayedList = displayedList.where((b) {
        return MarathiSearchHelper.matches(b.shopName, q) ||
            provider.formatOutletDisplay(b.shopName).toLowerCase().contains(q) ||
            b.billNumber.toLowerCase().contains(q) ||
            MarathiSearchHelper.matches(b.routeName, q);
      }).toList();
    }

    final totalPendingDue = pendingBills.fold(0.0, (s, b) => s + b.balanceDue);
    final totalInvoiced = allSummaries.fold(0.0, (s, b) => s + b.billTotal);
    final auth = context.watch<AuthProvider>();
    final canEditPayments =
        (auth.currentUser ?? provider.currentUser)?.canEditRecordedPayments ??
        false;

    return ValueListenableBuilder<({double latitude, double longitude})?>(
      valueListenable: LocationTrackingService().livePositionNotifier,
      builder: (context, livePos, _) {
        final sortedDisplayed = ShopProximityHelper.sortByProximity(
          displayedList,
          shopFor: (b) => provider.getShopById(b.shopId),
          currentPosition: livePos,
        );
        return CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverToBoxAdapter(
              child: Column(
                children: [
                  NearbyProximityTrigger(
                    auth: auth,
                    provider: provider,
                    hintWhenNearby:
                        'Location on • Stores within 75 m float to top & highlight light green',
                    hintWhenOffline:
                        'Location off • Tap “Refresh Location” to highlight outlets within 75 m',
                  ),
                  // Filter bar for invoices
                  Container(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                    color: Colors.white,
                    child: Column(
            children: [
              _buildFirmFilterBar(provider),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: BillingTypeDropdown(key: const ValueKey('ledger_billing_type'),
                  value: _billingType, allowAll: true,
                  onChanged: (type) => setState(() => _billingType = type)),
              ),
              // Date, Delivery Overdue Days & Reset Filters Row
              Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      InkWell(
                        onTap: () async {
                          final picked = await showDatePicker(
                            context: context,
                            initialDate: _invoiceDateFilter ?? DateTime.now(),
                            firstDate: DateTime(2020),
                            lastDate: DateTime(2035),
                          );
                          if (picked != null) {
                            setState(() => _invoiceDateFilter = picked);
                          }
                        },
                        borderRadius: BorderRadius.circular(6),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                          decoration: BoxDecoration(
                            color: _invoiceDateFilter != null
                                ? AppTheme.primary.withValues(alpha: 0.1)
                                : Colors.grey.shade100,
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(
                              color: _invoiceDateFilter != null ? AppTheme.primary : AppTheme.border,
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.calendar_month_outlined,
                                size: 15,
                                color: _invoiceDateFilter != null ? AppTheme.primary : Colors.blueGrey,
                              ),
                              const SizedBox(width: 6),
                              Text(
                                _invoiceDateFilter != null
                                    ? 'Date: ${DateFormat('dd MMM yyyy').format(_invoiceDateFilter!)}'
                                    : 'All Dates',
                                style: TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 12,
                                  color: _invoiceDateFilter != null ? AppTheme.primary : Colors.blueGrey.shade800,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      if (_invoiceDateFilter != null) ...[
                        const SizedBox(width: 4),
                        InkWell(
                          onTap: () => setState(() => _invoiceDateFilter = null),
                          child: Container(
                            padding: const EdgeInsets.all(5),
                            decoration: BoxDecoration(
                              color: Colors.grey.shade200,
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: const Icon(Icons.close, size: 14, color: Colors.blueGrey),
                          ),
                        ),
                      ],
                    ],
                  ),
                  SizedBox(
                    width: 122,
                    height: 31,
                    child: TextField(
                      key: const ValueKey('ledger_invoice_overdue_days_input'),
                      controller: _overdueDaysCtrl,
                      keyboardType: TextInputType.number,
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                        color: _overdueDaysFilter != null
                            ? AppTheme.balanceDueColor
                            : const Color(0xFF0F172A),
                      ),
                      decoration: InputDecoration(
                        hintText: 'Days >',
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
                                  setState(() => _overdueDaysFilter = null);
                                },
                                child: const Icon(Icons.close, size: 14),
                              )
                            : null,
                        suffixIconConstraints: const BoxConstraints(
                          minWidth: 22,
                          minHeight: 22,
                        ),
                        isDense: true,
                        filled: true,
                        fillColor: _overdueDaysFilter != null
                            ? const Color(0xFFFEF2F2)
                            : Colors.grey.shade100,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 6,
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(6),
                          borderSide: BorderSide(
                            color: _overdueDaysFilter != null
                                ? AppTheme.balanceDueColor
                                : AppTheme.border,
                          ),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(6),
                          borderSide: const BorderSide(
                            color: AppTheme.primary,
                            width: 1.4,
                          ),
                        ),
                      ),
                      onChanged: (raw) {
                        final parsed = int.tryParse(raw.trim());
                        setState(() => _overdueDaysFilter = parsed);
                      },
                    ),
                  ),
                  if (_invoiceRouteIdFilter != null ||
                      _invoiceShopIdFilter != null ||
                      _invoiceDateFilter != null ||
                      _overdueDaysFilter != null)
                    InkWell(
                      onTap: () {
                        _overdueDaysCtrl.clear();
                        setState(() {
                          _invoiceDateFilter = null;
                          _invoiceRouteIdFilter = null;
                          _invoiceShopIdFilter = null;
                          _overdueDaysFilter = null;
                        });
                      },
                      borderRadius: BorderRadius.circular(6),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                        decoration: BoxDecoration(
                          color: Colors.red.shade50,
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(color: Colors.red.shade200),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.refresh, size: 12, color: Colors.red.shade700),
                            const SizedBox(width: 4),
                            Text(
                              'Reset Filters',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.bold,
                                color: Colors.red.shade700,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 8),

              // Route & Outlet Filters Row
              Row(
                children: [
                  // Route Filter
                  Expanded(
                    child: InkWell(
                      onTap: () => _openInvoiceRoutePicker(provider),
                      borderRadius: BorderRadius.circular(6),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                        decoration: BoxDecoration(
                          color: _invoiceRouteIdFilter != null
                              ? AppTheme.primary.withValues(alpha: 0.1)
                              : Colors.grey.shade100,
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(
                            color: _invoiceRouteIdFilter != null ? AppTheme.primary : AppTheme.border,
                          ),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              Icons.alt_route,
                              size: 15,
                              color: _invoiceRouteIdFilter != null ? AppTheme.primary : Colors.blueGrey,
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                _invoiceRouteIdFilter != null
                                    ? provider.getRouteName(_invoiceRouteIdFilter!)
                                    : 'All Routes',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 12,
                                  color: _invoiceRouteIdFilter != null ? AppTheme.primary : Colors.blueGrey.shade800,
                                ),
                              ),
                            ),
                            if (_invoiceRouteIdFilter != null)
                              GestureDetector(
                                onTap: () {
                                  setState(() => _invoiceRouteIdFilter = null);
                                },
                                child: const Padding(
                                  padding: EdgeInsets.only(left: 4),
                                  child: Icon(Icons.close, size: 14, color: AppTheme.primary),
                                ),
                              )
                            else
                              const Icon(Icons.arrow_drop_down, size: 18, color: Colors.blueGrey),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),

                  // Outlet Filter
                  Expanded(
                    child: InkWell(
                      onTap: () => _openInvoiceShopPicker(provider),
                      borderRadius: BorderRadius.circular(6),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                        decoration: BoxDecoration(
                          color: _invoiceShopIdFilter != null
                              ? AppTheme.primary.withValues(alpha: 0.1)
                              : Colors.grey.shade100,
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(
                            color: _invoiceShopIdFilter != null ? AppTheme.primary : AppTheme.border,
                          ),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              Icons.storefront_outlined,
                              size: 15,
                              color: _invoiceShopIdFilter != null ? AppTheme.primary : Colors.blueGrey,
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                _invoiceShopIdFilter != null
                                    ? (provider.getShopById(_invoiceShopIdFilter!)?.name ?? 'Selected Outlet')
                                    : 'All Outlets',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 12,
                                  color: _invoiceShopIdFilter != null ? AppTheme.primary : Colors.blueGrey.shade800,
                                ),
                              ),
                            ),
                            if (_invoiceShopIdFilter != null)
                              GestureDetector(
                                onTap: () {
                                  setState(() => _invoiceShopIdFilter = null);
                                },
                                child: const Padding(
                                  padding: EdgeInsets.only(left: 4),
                                  child: Icon(Icons.close, size: 14, color: AppTheme.primary),
                                ),
                              )
                            else
                              const Icon(Icons.arrow_drop_down, size: 18, color: Colors.blueGrey),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              // Active Firm & Pending Balance Badge Row
              Row(
                children: [
                  Expanded(
                    child: Text(
                      activeFirm ?? 'All Firms',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: activeFirm == null
                            ? AppTheme.primary
                            : AppTheme.getBusinessColor(activeFirm),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: AppTheme.chequeColor.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: AppTheme.chequeColor.withValues(alpha: 0.3)),
                    ),
                    child: Text(
                      'Due: ${CurrencyFormatter.format(totalPendingDue)}',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        color: AppTheme.balanceDueColor,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),

              // Search Bar
              TextField(
                decoration: InputDecoration(
                  hintText: 'Search bill, store...',
                  prefixIcon: const Icon(Icons.search, size: 18),
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  suffixIcon: _invoiceSearchQuery.isNotEmpty
                      ? IconButton(
                          icon: const Icon(Icons.clear, size: 16),
                          onPressed: () => setState(() => _invoiceSearchQuery = ''),
                        )
                      : null,
                ),
                onChanged: (val) => setState(() => _invoiceSearchQuery = val),
              ),
              const SizedBox(height: 8),

              // Status Filter Chips
              Row(
                children: [
                  Expanded(
                    child: ChoiceChip(
                      showCheckmark: false,
                      label: Center(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text('All (${allSummaries.length})'),
                        ),
                      ),
                      selected: _invoiceStatusFilter == InvoiceFilterStatus.all,
                      selectedColor: AppTheme.primary,
                      labelStyle: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        color: _invoiceStatusFilter == InvoiceFilterStatus.all
                            ? Colors.white
                            : Colors.blueGrey.shade800,
                      ),
                      onSelected: (val) {
                        if (val) setState(() => _invoiceStatusFilter = InvoiceFilterStatus.all);
                      },
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: ChoiceChip(
                      showCheckmark: false,
                      label: Center(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text('Pending (${pendingBills.length})'),
                        ),
                      ),
                      selected: _invoiceStatusFilter == InvoiceFilterStatus.pending,
                      selectedColor: const Color(0xFFD97706),
                      labelStyle: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        color: _invoiceStatusFilter == InvoiceFilterStatus.pending
                            ? Colors.white
                            : Colors.blueGrey.shade800,
                      ),
                      onSelected: (val) {
                        if (val) setState(() => _invoiceStatusFilter = InvoiceFilterStatus.pending);
                      },
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: ChoiceChip(
                      showCheckmark: false,
                      label: Center(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text('Paid (${paidBills.length})'),
                        ),
                      ),
                      selected: _invoiceStatusFilter == InvoiceFilterStatus.paid,
                      selectedColor: AppTheme.cashColor,
                      labelStyle: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        color: _invoiceStatusFilter == InvoiceFilterStatus.paid
                            ? Colors.white
                            : Colors.blueGrey.shade800,
                      ),
                      onSelected: (val) {
                        if (val) setState(() => _invoiceStatusFilter = InvoiceFilterStatus.paid);
                      },
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const Divider(height: 1),

        // Subtotal overview
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          color: Colors.grey.shade50,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                '${displayedList.length} Invoices',
                style: TextStyle(fontSize: 12, color: Colors.blueGrey.shade700, fontWeight: FontWeight.w600),
              ),
              Text(
                'Billed: ${CurrencyFormatter.format(totalInvoiced)}',
                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: AppTheme.primary),
              ),
            ],
          ),
        ),
                ],
              ),
            ),

        // Invoices List
        if (sortedDisplayed.isEmpty)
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
                    Icon(Icons.check_circle_outline, size: 48, color: Colors.blueGrey.shade200),
                    const SizedBox(height: 10),
                    Text(
                      _invoiceStatusFilter == InvoiceFilterStatus.pending
                          ? 'All bills paid!'
                          : 'No invoices found',
                      style: TextStyle(color: Colors.blueGrey.shade600, fontSize: 13),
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
              8,
              12,
              MediaQuery.paddingOf(context).bottom + 24,
            ),
            sliver: SliverList.builder(
              itemCount: sortedDisplayed.length,
              itemBuilder: (context, index) {
                final bill = sortedDisplayed[index];
                    final isPending = bill.isPending;
                    final distMeters = ShopProximityHelper.distanceMeters(
                      shop: provider.getShopById(bill.shopId),
                      currentPosition: livePos,
                    );
                    final isNearby = ShopProximityHelper.isWithinRadius(distMeters);

                    return Card(
                      key: ValueKey('invoice_card_${bill.shopId}_${bill.billNumber}'),
                      margin: const EdgeInsets.only(bottom: 10),
                      color: isNearby ? ShopProximityHelper.nearbyFillColor : null,
                      shape: isNearby
                          ? RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                              side: const BorderSide(
                                color: ShopProximityHelper.nearbyBorderColor,
                                width: 1.5,
                              ),
                            )
                          : null,
                      child: Padding(
                        padding: const EdgeInsets.all(14.0),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (isNearby) ...[
                              NearbyStoreBadge(distanceMeters: distMeters!),
                              const SizedBox(height: 6),
                            ],
                            // Header Row: Shop Name & Status Badge
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        provider.formatOutletDisplay(bill.shopName),
                                        style: const TextStyle(
                                          fontSize: 15,
                                          fontWeight: FontWeight.bold,
                                          color: Color(0xFF0F172A),
                                        ),
                                      ),
                                      const SizedBox(height: 3),
                                      Row(
                                        children: [
                                          Flexible(
                                            child: Text(
                                              'Bill #${bill.billNumber}',
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Colors.blueGrey.shade800),
                                            ),
                                          ),
                                          const SizedBox(width: 6),
                                          Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                                            decoration: BoxDecoration(
                                              color: AppTheme.getBusinessLightColor(bill.businessName),
                                              borderRadius: BorderRadius.circular(4),
                                              border: Border.all(color: AppTheme.getBusinessBorderColor(bill.businessName), width: 0.8),
                                            ),
                                            child: Text(
                                              bill.businessName == 'Purva Enterprises' ? 'PURVA' : (bill.businessName == 'Manas Sales' ? 'MANAS' : bill.businessName),
                                              style: TextStyle(
                                                fontSize: 9,
                                                fontWeight: FontWeight.w800,
                                                color: AppTheme.getBusinessTextColor(bill.businessName),
                                                letterSpacing: 0.3,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 3),
                                      Wrap(
                                        spacing: 6,
                                        runSpacing: 3,
                                        crossAxisAlignment: WrapCrossAlignment.center,
                                        children: [
                                          Text(
                                            'Deliv: ${DateFormat('dd MMM yyyy').format(bill.effectiveDeliveryDate)}',
                                            style: TextStyle(
                                              fontSize: 11,
                                              color: Colors.blueGrey.shade600,
                                              fontWeight: FontWeight.w500,
                                            ),
                                          ),
                                          if (isPending)
                                            Builder(
                                              builder: (_) {
                                                final dueDays = bill.dueDaysFromDelivery();
                                                final Color badgeBg = dueDays >= 7
                                                    ? const Color(0xFFFEE2E2)
                                                    : (dueDays >= 3
                                                        ? const Color(0xFFFEF3C7)
                                                        : const Color(0xFFF1F5F9));
                                                final Color badgeFg = dueDays >= 7
                                                    ? const Color(0xFFB91C1C)
                                                    : (dueDays >= 3
                                                        ? const Color(0xFF92400E)
                                                        : Colors.blueGrey.shade700);
                                                return Container(
                                                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                                                  decoration: BoxDecoration(
                                                    color: badgeBg,
                                                    borderRadius: BorderRadius.circular(4),
                                                  ),
                                                  child: Text(
                                                    dueDays == 0 ? 'Due Today' : '$dueDays d due',
                                                    style: TextStyle(
                                                      fontSize: 10,
                                                      fontWeight: FontWeight.w800,
                                                      color: badgeFg,
                                                    ),
                                                  ),
                                                );
                                              },
                                            ),
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                      decoration: BoxDecoration(
                                        color: isPending
                                            ? const Color(0xFFFEF3C7)
                                            : const Color(0xFFDCFCE7),
                                        borderRadius: BorderRadius.circular(6),
                                        border: Border.all(
                                          color: isPending
                                              ? const Color(0xFFD97706)
                                              : const Color(0xFF16A34A),
                                        ),
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Icon(
                                            isPending ? Icons.pending_outlined : Icons.check_circle,
                                            size: 13,
                                            color: isPending ? const Color(0xFFD97706) : const Color(0xFF16A34A),
                                          ),
                                          const SizedBox(width: 4),
                                          Text(
                                            isPending ? 'PENDING' : 'PAID',
                                            style: TextStyle(
                                              fontSize: 11,
                                              fontWeight: FontWeight.w800,
                                              color: isPending ? const Color(0xFF92400E) : const Color(0xFF166534),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    if (canEditPayments) ...[
                                      const SizedBox(width: 6),
                                      Tooltip(
                                        message: 'Edit Payment',
                                        child: InkWell(
                                          key: ValueKey(
                                            'invoice_edit_payment_btn_${bill.shopId}_${bill.billNumber}',
                                          ),
                                          onTap: () =>
                                              EditInvoicePaymentDialog.show(
                                                context,
                                                bill,
                                              ),
                                        borderRadius: BorderRadius.circular(6),
                                        child: Container(
                                          padding: const EdgeInsets.all(5),
                                          decoration: BoxDecoration(
                                            color: const Color(0xFFEFF6FF),
                                            borderRadius: BorderRadius.circular(
                                              6,
                                            ),
                                            border: Border.all(
                                              color: const Color(0xFF93C5FD),
                                              width: 0.8,
                                            ),
                                          ),
                                          child: const Icon(
                                            Icons.edit_outlined,
                                            size: 16,
                                            color: Color(0xFF1D4ED8),
                                          ),
                                        ),
                                      ),
                                      ),
                                    ],
                                    const SizedBox(width: 6),
                                    InkWell(
                                      onTap: () => _confirmDeleteBill(context, provider, bill),
                                      borderRadius: BorderRadius.circular(6),
                                      child: Container(
                                        padding: const EdgeInsets.all(5),
                                        decoration: BoxDecoration(
                                          color: Colors.red.shade50,
                                          borderRadius: BorderRadius.circular(6),
                                          border: Border.all(color: Colors.red.shade200, width: 0.8),
                                        ),
                                        child: Icon(Icons.delete_outline, size: 16, color: Colors.red.shade700),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                            const SizedBox(height: 10),

                            // Progress Bar
                            ClipRRect(
                              borderRadius: BorderRadius.circular(4),
                              child: LinearProgressIndicator(
                                value: bill.percentPaid / 100,
                                minHeight: 6,
                                backgroundColor: Colors.grey.shade200,
                                valueColor: AlwaysStoppedAnimation<Color>(
                                  isPending ? const Color(0xFFD97706) : AppTheme.cashColor,
                                ),
                              ),
                            ),
                            const SizedBox(height: 8),

                            // Amounts Breakdown
                            Wrap(
                              spacing: 10,
                              runSpacing: 4,
                              alignment: WrapAlignment.spaceBetween,
                              children: [
                                Text(
                                  'Total: ${CurrencyFormatter.format(bill.billTotal)}',
                                  style: TextStyle(fontSize: 12, color: Colors.blueGrey.shade600),
                                ),
                                Text(
                                  'Paid: ${CurrencyFormatter.format(bill.totalCollected)} (${bill.percentPaid.toStringAsFixed(0)}%)',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: isPending ? Colors.blueGrey.shade800 : AppTheme.cashColor,
                                  ),
                                ),
                                if (bill.discountAmount > 0.005)
                                  Text(
                                    'Dis: ${CurrencyFormatter.format(bill.discountAmount)}',
                                    style: const TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                      color: Color(0xFF1D4ED8),
                                    ),
                                  ),
                                if (bill.advanceAmount > 0.005)
                                  Text(
                                    'Adv: ${CurrencyFormatter.format(bill.advanceAmount)}',
                                    style: const TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                      color: Color(0xFF0F766E),
                                    ),
                                  ),
                                Text(
                                  isPending
                                      ? 'Due: ${CurrencyFormatter.format(bill.balanceDue)}'
                                      : 'Settled',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.bold,
                                    color: isPending ? AppTheme.balanceDueColor : AppTheme.cashColor,
                                  ),
                                ),
                              ],
                            ),

                            // Action Buttons
                            if (isPending) ...[
                              const Divider(height: 16),
                              Row(
                                children: [
                                  Expanded(
                                    flex: 3,
                                    child: ElevatedButton.icon(
                                      icon: const Icon(Icons.payments_outlined, size: 15),
                                      label: FittedBox(
                                        fit: BoxFit.scaleDown,
                                        child: Text(
                                          'Collect (${CurrencyFormatter.format(bill.balanceDue)})',
                                          maxLines: 1,
                                          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                                        ),
                                      ),
                                      style: ElevatedButton.styleFrom(
                                        backgroundColor: AppTheme.primary,
                                        foregroundColor: Colors.white,
                                        padding: const EdgeInsets.symmetric(vertical: 8),
                                        elevation: 0,
                                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
                                      ),
                                      onPressed: () {
                                        Navigator.push(
                                          context,
                                          MaterialPageRoute(
                                            builder: (_) => MakeCollectionScreen(
                                              initialBusiness: bill.businessName,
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
                                      icon: const Icon(Icons.notifications_active_outlined, size: 14, color: AppTheme.chequeColor),
                                      label: const Text(
                                        'Remind',
                                        style: TextStyle(color: AppTheme.chequeColor, fontSize: 12, fontWeight: FontWeight.bold),
                                      ),
                                      style: OutlinedButton.styleFrom(
                                        side: const BorderSide(color: AppTheme.chequeColor),
                                        padding: const EdgeInsets.symmetric(vertical: 8),
                                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
                                      ),
                                      onPressed: () {
                                        final shop = provider.getShopById(bill.shopId);
                                        showDialog(
                                          context: context,
                                          builder: (ctx) => SendReminderDialog(
                                            shopName: bill.shopName,
                                            mobileNumber: shop?.mobileNumber ?? '',
                                            businessName: bill.businessName,
                                            salesmanName: provider.salesmanName,
                                            balanceAmount: bill.balanceDue,
                                            billNumber: bill.billNumber,
                                            billTotal: bill.billTotal,
                                          ),
                                        );
                                      },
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
        );
      },
    );
  }

  Future<void> _confirmDeleteBill(
    BuildContext context,
    CollectionProvider provider,
    BillSummary bill,
  ) async {
    final hasSharedReceipt = provider.hasSharedReceiptForBillSummary(bill);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Row(
          children: [
            Icon(Icons.delete_forever, color: Colors.red.shade700, size: 24),
            const SizedBox(width: 8),
            const Text('Delete Bill', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Are you sure you want to permanently delete this bill?'),
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: Colors.grey.shade100,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: Colors.grey.shade300),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Outlet: ${bill.shopName}', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                  const SizedBox(height: 3),
                  Text('Bill No: ${bill.billNumber}', style: const TextStyle(fontSize: 12)),
                  const SizedBox(height: 3),
                  Text('Total Amount: ${CurrencyFormatter.format(bill.billTotal)}', style: const TextStyle(fontSize: 12)),
                  if (bill.collections.isNotEmpty) ...[
                    const SizedBox(height: 3),
                    Text('Recorded Collections: ${bill.collections.length}',
                        style: TextStyle(fontSize: 11, color: Colors.blueGrey.shade700)),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 10),
            Text(
              hasSharedReceipt
                  ? 'This bill shares a combined receipt with other bills. Deleting it will remove only this bill from that shared receipt and permanently delete this bill across all devices.'
                  : 'This bill and its associated payment records will be permanently removed across all devices.',
              style: TextStyle(fontSize: 11, color: Colors.red.shade800),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.red.shade700,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );

    if (confirmed == true && context.mounted) {
      final messenger = ScaffoldMessenger.of(context);
      try {
        await provider.deleteBillSummary(
          bill,
          detachSharedReceipts: hasSharedReceipt,
        );
        if (context.mounted) {
          messenger.showSnackBar(
            SnackBar(
              content: Text('Bill No: ${bill.billNumber} deleted'),
              backgroundColor: Colors.red.shade700,
              duration: const Duration(seconds: 2),
            ),
          );
        }
      } catch (e) {
        if (context.mounted) {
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
}
