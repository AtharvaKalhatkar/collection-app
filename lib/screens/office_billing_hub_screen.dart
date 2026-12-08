import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../models/erp_billing_models.dart';
import '../models/order_model.dart';
import '../providers/auth_provider.dart';
import '../providers/collection_provider.dart';
import '../services/order_catalog_service.dart';
import '../services/sales_invoice_pdf_service.dart';
import '../services/tally_integration_service.dart';
import '../utils/currency_formatter.dart';
import '../utils/marathi_search_helper.dart';
import '../utils/theme.dart';
import '../widgets/add_party_dialog.dart';
import '../widgets/add_product_dialog.dart';
import '../widgets/assign_routes_dialog.dart';
import '../widgets/clean_ui.dart';
import '../widgets/divide_sales_bill_dialog.dart';
import '../widgets/erp_catalog_hierarchy_panel.dart';
import '../widgets/erp_delivery_dispatch_panel.dart';
import '../widgets/erp_delivery_process_panel.dart';
import '../widgets/erp_purchase_bill_panel.dart';
import '../widgets/erp_receipt_collection_panel.dart';
import '../widgets/erp_sales_invoice_builder.dart';
import '../widgets/erp_sales_invoice_editor_dialog.dart';
import '../widgets/erp_stock_allocation_panel.dart';
import '../widgets/product_batch_dialog.dart';
import '../widgets/tally_day_book_panel.dart';
import '../widgets/tally_ledger_browser_panel.dart';
import '../widgets/tally_sync_dialog.dart';
import '../widgets/tally_voucher_widgets.dart';

enum _SalesSubMode { menu, orderToBill, manualBill, register }
enum _StockMasterView { summary, hierarchy, ledgers }

/// Billing-centric Laptop ERP workspace for Office Staff & Super Admin:
/// 1. Sales Billing (F8): Order -> Bill | Manual Bill | Sales Register
/// 2. Purchase (F9): Manual Entry | Import Excel (.xlsx) | Purchase Register
/// 3. Delivery Dispatch (F4): Select pending bills -> Assign Driver & Route
/// 4. Day Book (F10): Chronological Sales, Purchase & Receipt vouchers
/// 5. Stock & Catalog: Tally Stock Summary (Inward, Outward, Closing Value)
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
  _SalesSubMode _salesMode = _SalesSubMode.orderToBill;

  // Orders -> Billing state
  DateTime _orderDate = DateTime.now();
  bool _ordersAllDates = true;
  String _ordersStatus = 'Booked';
  String _ordersFirm = 'ALL';
  final Set<String> _selectedOrderIds = {};

  // Sales Register filter
  final TextEditingController _salesRegSearchCtrl = TextEditingController();
  String _salesRegSearch = '';
  bool _salesRegAllDates = true;
  DateTime _salesRegDate = DateTime.now();
  String _salesRegFirm = 'ALL';
  final Set<String> _selectedSalesRegIds = {};

  // Tally Day Book (F10) date filter & remote edit handoff notifiers
  final ValueNotifier<DateTime?> _dayBookDateNotifier =
      ValueNotifier<DateTime?>(null);
  final ValueNotifier<PurchaseBillModel?> _purchaseEditNotifier =
      ValueNotifier<PurchaseBillModel?>(null);
  final ValueNotifier<int> _salesFocusNotifier = ValueNotifier<int>(0);
  final ValueNotifier<int> _purchaseFocusNotifier = ValueNotifier<int>(0);
  final ValueNotifier<String?> _purchaseModeNotifier =
      ValueNotifier<String?>(null);
  final ValueNotifier<String?> _receiptModeNotifier =
      ValueNotifier<String?>(null);
  int _prevTabIndex = 0;

  // Stock master state
  final TextEditingController _stockSearchCtrl = TextEditingController();
  String _stockQuery = '';
  String _stockFirmFilter = 'All';
  String _stockCompanyFilter = 'All Companies';
  String _stockCategoryFilter = 'All Category';
  String _stockSubcategoryFilter = 'All Subcategory';
  _StockMasterView _stockMasterView = _StockMasterView.summary;

  @override
  void initState() {
    super.initState();
    _prevTabIndex = widget.initialTab.clamp(0, 6);
    _tabController = TabController(
      length: 7,
      vsync: this,
      initialIndex: _prevTabIndex,
    );
    _tabController.addListener(_onTabChanged);
  }

  void _onTabChanged() {
    if (!mounted || _tabController.indexIsChanging) return;
    final nextIdx = _tabController.index;
    if (nextIdx != _prevTabIndex) {
      _prevTabIndex = nextIdx;
      if (nextIdx == 0 && _salesMode == _SalesSubMode.orderToBill) {
        // Switching back to Sales Billing tab presents clean New Bill / Register chooser
        _salesMode = _SalesSubMode.menu;
      }
    }
    setState(() {});
  }

  Future<void> _pickTallyGlobalDate() async {
    final initial = _tabController.index == 0 && _salesMode == _SalesSubMode.register
        ? _salesRegDate
        : (_dayBookDateNotifier.value ?? DateTime.now());
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(2020),
      lastDate: DateTime(2035),
    );
    if (picked == null || !mounted) return;
    if (_tabController.index == 0 && _salesMode == _SalesSubMode.register) {
      setState(() {
        _salesRegAllDates = false;
        _salesRegDate = picked;
      });
    } else {
      _dayBookDateNotifier.value = picked;
      _tabController.animateTo(5);
    }
  }

  @override
  void dispose() {
    _tabController.removeListener(_onTabChanged);
    _tabController.dispose();
    _dayBookDateNotifier.dispose();
    _purchaseEditNotifier.dispose();
    _salesFocusNotifier.dispose();
    _purchaseFocusNotifier.dispose();
    _purchaseModeNotifier.dispose();
    _receiptModeNotifier.dispose();
    _salesRegSearchCtrl.dispose();
    _stockSearchCtrl.dispose();
    super.dispose();
  }

  void _openManualSalesKeyboard() {
    _prevTabIndex = 0;
    _tabController.animateTo(0);
    setState(() => _salesMode = _SalesSubMode.manualBill);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _salesFocusNotifier.value++;
    });
  }

  void _openPurchaseKeyboard() {
    _prevTabIndex = 1;
    _tabController.animateTo(1);
    setState(() {});
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _purchaseFocusNotifier.value++;
    });
  }

  void _openSalesMenuInline() {
    _prevTabIndex = 0;
    _tabController.animateTo(0);
    setState(() => _salesMode = _SalesSubMode.menu);
  }

  Future<void> _openPurchaseModeChooser() async {
    final choice = await TallyVoucherModeMenuDialog.show(
      context,
      title: 'Purchase Billing (F9)',
      badgeLabel: 'F9',
      options: const [
        TallyVoucherModeOption(
          id: 'manual',
          title: 'New Purchase Bill',
          subtitle: 'Supplier, Date & keyboard Item Allocation entry',
          icon: Icons.edit_note_rounded,
          accentColor: Color(0xFF1D4ED8),
          badge: 'New Bill',
        ),
        TallyVoucherModeOption(
          id: 'register',
          title: 'Purchase Register',
          subtitle: 'Inspect, alter, print or delete Purchase vouchers',
          icon: Icons.receipt_long_rounded,
          accentColor: Color(0xFF0F766E),
          badge: 'Register',
        ),
        TallyVoucherModeOption(
          id: 'import',
          title: 'Import Excel (.xlsx)',
          subtitle: 'Bulk import & auto-create supplier SKUs',
          icon: Icons.upload_file_rounded,
          accentColor: Color(0xFF7C3AED),
          badge: 'Excel',
        ),
        TallyVoucherModeOption(
          id: 'ai',
          title: 'AI Bill Scan (Photo / PDF)',
          subtitle: 'Auto-extract multi-page vendor invoices',
          icon: Icons.auto_awesome_rounded,
          accentColor: Color(0xFFD97706),
          badge: 'AI Scan',
        ),
      ],
    );
    if (!mounted || choice == null) return;
    _prevTabIndex = 1;
    _tabController.animateTo(1);
    _purchaseModeNotifier.value = '$choice#${DateTime.now().microsecondsSinceEpoch}';
  }

  Future<void> _openReceiptModeChooser() async {
    final choice = await TallyVoucherModeMenuDialog.show(
      context,
      title: 'Receipt Collection (F6)',
      badgeLabel: 'F6',
      options: const [
        TallyVoucherModeOption(
          id: 'new',
          title: 'New Receipt',
          subtitle: 'Select Route -> Outlet -> Pending Bill & Save / Print',
          icon: Icons.payments_outlined,
          accentColor: Color(0xFF0F766E),
          badge: 'New',
        ),
        TallyVoucherModeOption(
          id: 'register',
          title: 'Receipt Register',
          subtitle: 'View Cash, UPI/Online & Cheque receipts collected',
          icon: Icons.list_alt_rounded,
          accentColor: Color(0xFF1D4ED8),
          badge: 'Register',
        ),
        TallyVoucherModeOption(
          id: 'statement',
          title: 'Statement (Purva / Manas)',
          subtitle: 'Select Firm -> Date / Date Range -> Statement & Outlet/Bill Search',
          icon: Icons.summarize_outlined,
          accentColor: Color(0xFFD97706),
          badge: 'Statement',
        ),
      ],
    );
    if (!mounted || choice == null) return;
    _prevTabIndex = 4;
    _tabController.animateTo(4);
    _receiptModeNotifier.value = '$choice#${DateTime.now().microsecondsSinceEpoch}';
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
    final salesBills = provider.salesBills;
    final purchaseBills = provider.purchaseBills;
    final dispatchMap = {
      for (final d in provider.deliveryDispatches) d.pendingBillId: d,
    };
    final readyForDispatchCount = provider.allPendingBills
        .where((b) {
          if (!provider.isBillForDeliveryDispatch(b) ||
              b.status == 'paid' ||
              b.isPaid) {
            return false;
          }
          final disp = dispatchMap[b.id];
          return disp == null || disp.isPendingReassign;
        })
        .length;
    final activeDispatchCount = provider.deliveryDispatches
        .where((d) => d.isActiveForDriver)
        .length;

    final totalSalesVal =
        salesBills.fold<double>(0.0, (s, b) => s + b.grandTotal);
    final totalPurchaseVal =
        purchaseBills.fold<double>(0.0, (s, b) => s + b.grandTotal);
    final totalPendingCol = provider.pendingBills
        .where((b) => b.status != 'paid' && !b.isPaid && b.balanceDue > 0.50)
        .fold<double>(0.0, (s, b) => s + b.balanceDue);

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.f8): _openManualSalesKeyboard,
        const SingleActivator(LogicalKeyboardKey.f9): _openPurchaseKeyboard,
        const SingleActivator(LogicalKeyboardKey.f4): () {
          _tabController.animateTo(2);
          setState(() {});
        },
        const SingleActivator(LogicalKeyboardKey.f3): () {
          _tabController.animateTo(3);
          setState(() {});
        },
        const SingleActivator(LogicalKeyboardKey.f6): () {
          _tabController.animateTo(4);
          setState(() {});
        },
        const SingleActivator(LogicalKeyboardKey.f10): () {
          _tabController.animateTo(5);
          setState(() {});
        },
        const SingleActivator(LogicalKeyboardKey.f5): () {
          _tabController.animateTo(6);
          setState(() {});
        },
        const SingleActivator(LogicalKeyboardKey.f2): _pickTallyGlobalDate,
        const SingleActivator(LogicalKeyboardKey.keyP, alt: true): () =>
            AddPartyDialog.show(
              context,
              initialType: _tabController.index == 1
                  ? PartyCreationType.purchaseSupplier
                  : PartyCreationType.salesOutlet,
            ),
        const SingleActivator(LogicalKeyboardKey.keyI, alt: true): () async {
          await showDialog<CatalogProduct>(
            context: context,
            builder: (_) => const AddProductDialog(
              enableSchemeAndStock: true,
            ),
          );
          if (mounted) setState(() {});
        },
        const SingleActivator(LogicalKeyboardKey.keyS, alt: true): () async {
          await TallyStockListDialog.show(
            context,
            isSales: _tabController.index != 1,
            pickMode: false,
          );
        },
      },
      child: FocusScope(
        autofocus: true,
        child: Scaffold(
          backgroundColor: AppTheme.background,
      appBar: AppBar(
        automaticallyImplyLeading: !widget.isEmbedded,
        backgroundColor: Colors.white,
        foregroundColor: AppTheme.textPrimary,
        elevation: 0,
        toolbarHeight: 40,
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(5),
              decoration: BoxDecoration(
                color: AppTheme.primaryLight,
                borderRadius: BorderRadius.circular(7),
              ),
              child: const Icon(
                Icons.point_of_sale_rounded,
                color: AppTheme.primary,
                size: 16,
              ),
            ),
            const SizedBox(width: 8),
            const Expanded(
              child: Text(
                'Purva & Manas • Accounting & Billing ERP',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w900),
              ),
            ),
          ],
        ),
        actions: [
          if (MediaQuery.sizeOf(context).width >= 820) ...[
            Padding(
              padding: const EdgeInsets.only(right: 5),
              child: FilledButton.icon(
                key: const ValueKey('erp_quick_manual_sales_btn'),
                onPressed: _openManualSalesKeyboard,
                icon: const Icon(Icons.add_rounded, size: 14),
                label: const Text('Manual Sales Bill', style: TextStyle(fontSize: 11.5)),
                style: FilledButton.styleFrom(
                  backgroundColor: AppTheme.primary,
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(right: 5),
              child: OutlinedButton.icon(
                onPressed: _openPurchaseModeChooser,
                icon: const Icon(Icons.add_shopping_cart_rounded, size: 14),
                label: const Text('Purchase / Excel', style: TextStyle(fontSize: 11.5)),
                style: OutlinedButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                ),
              ),
            ),
          ],
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 3),
            child: Center(child: OutletLanguageToggleButton()),
          ),
          if (widget.onOpenOverview != null)
            IconButton(
              tooltip: 'Collection Overview',
              visualDensity: VisualDensity.compact,
              icon: const Icon(Icons.analytics_outlined, size: 19),
              onPressed: widget.onOpenOverview,
            ),
          if (user?.canAssignRoutes == true)
            IconButton(
              key: const ValueKey('erp_assign_routes_btn'),
              tooltip: 'Assign Routes to Staff',
              visualDensity: VisualDensity.compact,
              icon: const Icon(Icons.alt_route_rounded, size: 19),
              onPressed: () => AssignRoutesDialog.show(context),
            ),
          IconButton(
            tooltip: 'Accounting XML / Stock Sync',
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.sync_alt_rounded, size: 19),
            onPressed: () => TallySyncDialog.show(context),
          ),
          IconButton(
            tooltip: 'Sync Cloud Now',
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.cloud_sync_outlined, size: 19),
            onPressed: () => provider.syncAllWithCloud(notify: true),
          ),
          const SizedBox(width: 2),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(34),
          child: SizedBox(
            height: 34,
            child: TabBar(
              controller: _tabController,
              isScrollable: true,
              tabAlignment: TabAlignment.start,
              labelPadding: const EdgeInsets.symmetric(horizontal: 10),
              labelColor: AppTheme.primary,
              unselectedLabelColor: AppTheme.textSecondary,
              indicatorColor: AppTheme.primary,
              labelStyle: const TextStyle(fontWeight: FontWeight.w800, fontSize: 11.5),
              tabs: [
                Tab(text: 'Sales Billing (${salesBills.length})'),
                Tab(text: 'Purchase (${purchaseBills.length})'),
                Tab(
                  text: readyForDispatchCount > 0
                      ? 'Delivery Dispatch ($readyForDispatchCount Ready)'
                      : 'Delivery Dispatch ($activeDispatchCount Active)',
                ),
                const Tab(text: 'Delivery Process'),
                const Tab(text: 'Receipt Collection'),
                const Tab(text: 'Day Book (F10)'),
                const Tab(text: 'Stock & Catalog'),
              ],
            ),
          ),
        ),
      ),
      body: Column(
        children: [
          if (_tabController.index == 0 &&
              _salesMode == _SalesSubMode.orderToBill)
            Container(
              color: Colors.white,
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    _KpiChipTile(
                      icon: Icons.pending_actions_rounded,
                      color: AppTheme.primary,
                      label: 'Booked Orders',
                      value: '$bookedCount Pending',
                      onTap: () {
                        _tabController.animateTo(0);
                        setState(() => _salesMode = _SalesSubMode.orderToBill);
                      },
                    ),
                    const SizedBox(width: 6),
                    _KpiChipTile(
                      icon: Icons.receipt_long_rounded,
                      color: const Color(0xFF15803D),
                      label: 'Sales Register',
                      value:
                          '${CurrencyFormatter.format(totalSalesVal)} (${salesBills.length})',
                      onTap: () {
                        _tabController.animateTo(0);
                        setState(() => _salesMode = _SalesSubMode.register);
                      },
                    ),
                    const SizedBox(width: 6),
                    _KpiChipTile(
                      icon: Icons.inventory_rounded,
                      color: const Color(0xFF0F766E),
                      label: 'Purchase Inward',
                      value:
                          '${CurrencyFormatter.format(totalPurchaseVal)} (${purchaseBills.length})',
                      onTap: () => _tabController.animateTo(1),
                    ),
                    const SizedBox(width: 6),
                    _KpiChipTile(
                      icon: Icons.local_shipping_rounded,
                      color: const Color(0xFF0284C7),
                      label: 'Ready for Dispatch',
                      value: '$readyForDispatchCount Ready • $activeDispatchCount Out',
                      onTap: () => _tabController.animateTo(2),
                    ),
                    const SizedBox(width: 6),
                    _KpiChipTile(
                      icon: Icons.account_balance_wallet_outlined,
                      color: const Color(0xFFD97706),
                      label: 'Pending Collection',
                      value: CurrencyFormatter.format(totalPendingCol),
                      onTap: () => _tabController.animateTo(4),
                    ),
                  ],
                ),
              ),
            ),
          // Compact Function-Key Gateway Bar
          Container(
            width: double.infinity,
            color: const Color(0xFF0F172A),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            child: Wrap(
              spacing: 5,
              runSpacing: 3,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                const Text(
                  'GATEWAY:',
                  style: TextStyle(
                    fontSize: 9.5,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF94A3B8),
                    letterSpacing: 0.6,
                  ),
                ),
                TallyKeyHintPill(
                  keyLabel: 'F8',
                  actionLabel: 'Sales',
                  isActive: _tabController.index == 0,
                  onTap: _openSalesMenuInline,
                ),
                TallyKeyHintPill(
                  keyLabel: 'F9',
                  actionLabel: 'Purchase',
                  isActive: _tabController.index == 1,
                  activeColor: const Color(0xFF1D4ED8),
                  onTap: _openPurchaseModeChooser,
                ),
                TallyKeyHintPill(
                  keyLabel: 'F4',
                  actionLabel: 'Dispatch',
                  isActive: _tabController.index == 2,
                  activeColor: const Color(0xFF0284C7),
                  onTap: () => _tabController.animateTo(2),
                ),
                TallyKeyHintPill(
                  keyLabel: 'F3',
                  actionLabel: 'Process',
                  isActive: _tabController.index == 3,
                  activeColor: const Color(0xFFD97706),
                  onTap: () => _tabController.animateTo(3),
                ),
                TallyKeyHintPill(
                  keyLabel: 'F6',
                  actionLabel: 'Receipt',
                  isActive: _tabController.index == 4,
                  activeColor: const Color(0xFF0F766E),
                  onTap: _openReceiptModeChooser,
                ),
                TallyKeyHintPill(
                  keyLabel: 'F10',
                  actionLabel: 'Day Book',
                  isActive: _tabController.index == 5,
                  activeColor: const Color(0xFF7C3AED),
                  onTap: () => _tabController.animateTo(5),
                ),
                TallyKeyHintPill(
                  keyLabel: 'STK',
                  actionLabel: 'Stock',
                  isActive: _tabController.index == 6,
                  onTap: () => _tabController.animateTo(6),
                ),
                TallyKeyHintPill(
                  keyLabel: 'F2',
                  actionLabel: 'Date',
                  onTap: _pickTallyGlobalDate,
                ),
                Container(
                  width: 1,
                  height: 16,
                  color: const Color(0xFF334155),
                  margin: const EdgeInsets.symmetric(horizontal: 2),
                ),
                TallyKeyHintPill(
                  key: const ValueKey('erp_add_party_btn'),
                  keyLabel: 'Alt+P',
                  actionLabel: '+ Party / Ledger',
                  isActive: true,
                  activeColor: const Color(0xFF0F766E),
                  onTap: () => AddPartyDialog.show(
                    context,
                    initialType: _tabController.index == 1
                        ? PartyCreationType.purchaseSupplier
                        : PartyCreationType.salesOutlet,
                  ),
                ),
                TallyKeyHintPill(
                  key: const ValueKey('erp_add_item_btn'),
                  keyLabel: 'Alt+I',
                  actionLabel: '+ Add Item',
                  isActive: true,
                  activeColor: const Color(0xFF1D4ED8),
                  onTap: () async {
                    await showDialog<CatalogProduct>(
                      context: context,
                      builder: (_) => const AddProductDialog(
                        enableSchemeAndStock: true,
                      ),
                    );
                    if (mounted) setState(() {});
                  },
                ),
              ],
            ),
          ),
          Expanded(
            child: TabBarView(
              controller: _tabController,
              physics: const NeverScrollableScrollPhysics(),
              children: [
                _KeepAliveTabSlot(
                  child: _buildSalesBillingWorkspace(provider, bookedCount),
                ),
                ErpPurchaseBillPanel(
                  editBillNotifier: _purchaseEditNotifier,
                  focusTriggerNotifier: _purchaseFocusNotifier,
                  modeTriggerNotifier: _purchaseModeNotifier,
                ),
                const _KeepAliveTabSlot(child: ErpDeliveryDispatchPanel()),
                _KeepAliveTabSlot(
                  child: ErpDeliveryProcessPanel(
                    onSwitchToAssign: () => _tabController.animateTo(2),
                  ),
                ),
                _KeepAliveTabSlot(
                  child: ErpReceiptCollectionPanel(
                    modeTriggerNotifier: _receiptModeNotifier,
                  ),
                ),
                _KeepAliveTabSlot(
                  child: TallyDayBookPanel(
                    dateFilterNotifier: _dayBookDateNotifier,
                    onSwitchToSales: () {
                      _tabController.animateTo(0);
                      setState(() => _salesMode = _SalesSubMode.manualBill);
                    },
                    onSwitchToPurchase: () => _tabController.animateTo(1),
                    onEditPurchaseBill: (pb) {
                      _purchaseEditNotifier.value = pb;
                      _tabController.animateTo(1);
                    },
                  ),
                ),
                _KeepAliveTabSlot(child: _buildStockMasterTab(provider)),
              ],
            ),
          ),
        ],
      ),
        ),
      ),
    );
  }

  Widget _buildSalesBillingWorkspace(
    CollectionProvider provider,
    int bookedCount,
  ) {
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.digit1, alt: true): () =>
            setState(() => _salesMode = _SalesSubMode.orderToBill),
        const SingleActivator(LogicalKeyboardKey.digit2, alt: true):
            _openManualSalesKeyboard,
        const SingleActivator(LogicalKeyboardKey.digit3, alt: true): () =>
            setState(() => _salesMode = _SalesSubMode.register),
      },
      child: Padding(
        padding: const EdgeInsets.fromLTRB(5, 3, 5, 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Align(
              alignment: Alignment.centerRight,
              child: SegmentedButton<_SalesSubMode>(
                key: const ValueKey('sales_mode_selector'),
                style: ButtonStyle(
                  visualDensity: VisualDensity.compact,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                segments: [
                  ButtonSegment(
                    value: _SalesSubMode.orderToBill,
                    icon: const Icon(Icons.sync_alt_rounded, size: 15),
                    label: Text(
                      'Order → Bill ($bookedCount)',
                      style: const TextStyle(fontSize: 11.5),
                    ),
                  ),
                  const ButtonSegment(
                    value: _SalesSubMode.manualBill,
                    icon: Icon(Icons.edit_note_rounded, size: 15),
                    label: Text(
                      'Manual Sales Bill',
                      style: TextStyle(fontSize: 11.5),
                    ),
                  ),
                  ButtonSegment(
                    value: _SalesSubMode.register,
                    icon: const Icon(Icons.list_alt_rounded, size: 15),
                    label: Text(
                      'Register (${provider.salesBills.length})',
                      style: const TextStyle(fontSize: 11.5),
                    ),
                  ),
                ],
                selected: {_salesMode},
                emptySelectionAllowed: true,
                onSelectionChanged: (s) {
                  if (s.isEmpty) return;
                  setState(() => _salesMode = s.first);
                  if (s.first == _SalesSubMode.manualBill) {
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      if (mounted) _salesFocusNotifier.value++;
                    });
                  }
                },
              ),
            ),
            const SizedBox(height: 4),
            Expanded(
              child: switch (_salesMode) {
                _SalesSubMode.menu => _SalesInlineMenuChooser(
                    bookedCount: bookedCount,
                    registerCount: provider.salesBills.length,
                    onPickNewBill: _openManualSalesKeyboard,
                    onPickRegister: () =>
                        setState(() => _salesMode = _SalesSubMode.register),
                    onPickOrderToBill: () =>
                        setState(() => _salesMode = _SalesSubMode.orderToBill),
                  ),
                _SalesSubMode.orderToBill => _buildOrdersToBillingTab(provider),
                _SalesSubMode.manualBill => ErpSalesInvoiceBuilder(
                    focusTriggerNotifier: _salesFocusNotifier,
                  ),
                _SalesSubMode.register => _buildSalesRegisterTab(provider),
              },
            ),
          ],
        ),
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
        .where((o) =>
            _selectedOrderIds.contains(o.id) &&
            o.status != 'Billed' &&
            o.status != 'Cancelled')
        .toList();

    final demandMap = <String, double>{};
    final stockMap = <String, double>{};
    int zeroLineCount = 0;
    for (final ord in orders.where((o) => o.status == 'Booked')) {
      for (final it in ord.items) {
        final key = it.cartKey;
        final stk = OrderCatalogService.getLiveStock(
          it.productId,
          variantLabel: it.variantLabel,
          includeOrderReservations: false,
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

    return Column(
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
                key: const ValueKey('order_to_bill_convert_selected_btn'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: selectedOrders.isEmpty
                      ? const Color(0xFF94A3B8)
                      : (shortageSkuCount > 0 && selectedOrders.length > 1
                          ? const Color(0xFFD97706)
                          : AppTheme.primary),
                  foregroundColor: Colors.white,
                ),
                onPressed: selectedOrders.isEmpty
                    ? null
                    : () async {
                        final messenger = ScaffoldMessenger.of(context);
                        if (selectedOrders.length == 1) {
                          final sb = await ErpSalesInvoiceEditorDialog.show(
                            context,
                            sourceOrder: selectedOrders.single,
                          );
                          if (sb != null && mounted) {
                            setState(() => _selectedOrderIds.clear());
                            messenger.showSnackBar(
                              SnackBar(
                                content: Text(
                                  'Invoice #${sb.billNumber} generated (${CurrencyFormatter.format(sb.grandTotal)})!',
                                ),
                                backgroundColor: const Color(0xFF15803D),
                              ),
                            );
                          }
                        } else {
                          final bills = await ErpStockAllocationDialog.show(
                            context,
                            orders: selectedOrders,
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
                        }
                      },
                icon: const Icon(Icons.receipt_long_rounded, size: 17),
                label: Text(
                  selectedOrders.isEmpty
                      ? 'Convert to Bill (Select Orders)'
                      : (selectedOrders.length == 1
                          ? 'Convert Selected to Bill (1)'
                          : (shortageSkuCount > 0
                              ? 'Allocate Shortages ($shortageSkuCount) & Convert (${selectedOrders.length})'
                              : 'Convert Selected to Bill (${selectedOrders.length})')),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        if (orders.where((o) => o.status == 'Booked').isNotEmpty)
          Builder(
            builder: (_) {
              final bookedInView =
                  orders.where((o) => o.status == 'Booked').toList();
              final allSelected = bookedInView.every(
                (o) => _selectedOrderIds.contains(o.id),
              );
              final selectedCases = selectedOrders.fold<int>(
                0,
                (s, o) => s + o.totalCases,
              );
              final selectedUnits = selectedOrders.fold<int>(
                0,
                (s, o) => s + o.totalLooseUnits,
              );
              void toggleSelectAll(bool selectAll) {
                setState(() {
                  if (selectAll) {
                    _selectedOrderIds.addAll(bookedInView.map((o) => o.id));
                  } else {
                    _selectedOrderIds.removeAll(bookedInView.map((o) => o.id));
                  }
                });
              }

              return Container(
                margin: const EdgeInsets.only(bottom: 10),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                decoration: BoxDecoration(
                  color: allSelected
                      ? AppTheme.purvaLight
                      : const Color(0xFFF8FAFC),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: allSelected ? AppTheme.purvaBorder : AppTheme.border,
                  ),
                ),
                child: Wrap(
                  spacing: 10,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    InkWell(
                      borderRadius: BorderRadius.circular(6),
                      onTap: () => toggleSelectAll(!allSelected),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Checkbox(
                            key: const ValueKey('order_to_bill_select_all_checkbox'),
                            value: allSelected,
                            visualDensity: VisualDensity.compact,
                            onChanged: (v) => toggleSelectAll(v == true),
                          ),
                          Text(
                            'Select All (${selectedOrders.length}/${bookedInView.length})',
                            style: const TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 12.5,
                              color: AppTheme.textPrimary,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (selectedOrders.isNotEmpty)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 9,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(color: AppTheme.purvaBorder),
                        ),
                        child: Text(
                          '${selectedOrders.length} Selected • ${selectedCases}C ${selectedUnits}U',
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                            color: AppTheme.purvaPrimary,
                          ),
                        ),
                      ),
                  ],
                ),
              );
            },
          ),
        Expanded(
          child: orders.isEmpty
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.inbox_outlined, size: 40, color: Color(0xFF94A3B8)),
                      const SizedBox(height: 8),
                      const Text(
                        'No Booked Orders in this filter.',
                        style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
                      ),
                      const SizedBox(height: 8),
                      FilledButton.icon(
                        onPressed: () =>
                            setState(() => _salesMode = _SalesSubMode.manualBill),
                        icon: const Icon(Icons.edit_note_rounded, size: 17),
                        label: const Text('Create Manual Sales Bill Instead'),
                      ),
                    ],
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
                              includeOrderReservations: false,
                            ) <=
                            0.0001)
                        .length;
                    final shortItems = ord.items
                        .where((it) {
                          final stk = OrderCatalogService.getLiveStock(
                            it.productId,
                            variantLabel: it.variantLabel,
                            includeOrderReservations: false,
                          );
                          return stk > 0 && it.totalUnits > stk;
                        })
                        .length;

                    void toggleRowSelection(bool selected) {
                      setState(() {
                        if (selected) {
                          _selectedOrderIds.add(ord.id);
                        } else {
                          _selectedOrderIds.remove(ord.id);
                        }
                      });
                    }

                    return InkWell(
                      borderRadius: BorderRadius.circular(12),
                      onTap: ord.status == 'Booked'
                          ? () => toggleRowSelection(!isChecked)
                          : null,
                      child: Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: isChecked ? const Color(0xFFF0FDF4) : Colors.white,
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
                                key: ValueKey('order_to_bill_checkbox_${ord.id}'),
                                value: isChecked,
                                onChanged: (v) => toggleRowSelection(v == true),
                              ),
                          SizedBox(
                            width: 280,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '${provider.formatBillingDisplay(ord.shopName)} • #${ord.orderNumber}',
                                  style: const TextStyle(
                                      fontWeight: FontWeight.w800,
                                      fontSize: 13.5),
                                ),
                                Text(
                                  '${ord.firm} • Route: ${provider.formatBillingDisplay(ord.routeName)} • By ${provider.formatBillingDisplay(ord.salesmanName)} • ${DateFormat('dd MMM').format(ord.orderDate)}',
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
                              style: const TextStyle(
                                  fontSize: 11.5, fontWeight: FontWeight.w700),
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
                            ),
                        ],
                      ),
                    ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _buildSalesRegisterTab(CollectionProvider provider) {
    final bills = provider.salesBills.where((sb) {
      if (!_salesRegAllDates && !_isSameDay(sb.billDate, _salesRegDate)) {
        return false;
      }
      if (_salesRegFirm != 'ALL' && sb.firm != _salesRegFirm) {
        return false;
      }
      if (_salesRegSearch.trim().isEmpty) return true;
      final q = _salesRegSearch.toLowerCase().trim();
      return sb.billNumber.toLowerCase().contains(q) ||
          sb.shopName.toLowerCase().contains(q) ||
          provider.formatBillingDisplay(sb.shopName).toLowerCase().contains(q) ||
          MarathiSearchHelper.matches(sb.shopName, q) ||
          sb.routeName.toLowerCase().contains(q) ||
          provider.formatBillingDisplay(sb.routeName).toLowerCase().contains(q) ||
          MarathiSearchHelper.matches(sb.routeName, q);
    }).toList();

    final filteredTotalUnits = bills.fold<int>(0, (s, b) => s + b.totalUnits);
    final filteredTotalAmount = bills.fold<double>(0.0, (s, b) => s + b.grandTotal);
    final selectedBills = bills
        .where((b) => _selectedSalesRegIds.contains(b.id))
        .toList();

    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppTheme.border),
      ),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: Wrap(
              spacing: 10,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                SizedBox(
                  width: 260,
                  child: TextField(
                    controller: _salesRegSearchCtrl,
                    onChanged: (v) => setState(() => _salesRegSearch = v),
                    decoration: InputDecoration(
                      hintText: 'Search Bill No, Outlet or Route...',
                      prefixIcon: const Icon(Icons.search, size: 18),
                      isDense: true,
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                    ),
                  ),
                ),
                ChoiceChip(
                  label: const Text('All Dates', style: TextStyle(fontSize: 12)),
                  selected: _salesRegAllDates,
                  onSelected: (v) => setState(() => _salesRegAllDates = v),
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      icon: const Icon(Icons.chevron_left, size: 19),
                      tooltip: 'Previous Date',
                      visualDensity: VisualDensity.compact,
                      onPressed: () => setState(() {
                        _salesRegAllDates = false;
                        _salesRegDate = _salesRegDate.subtract(const Duration(days: 1));
                      }),
                    ),
                    InkWell(
                      onTap: () async {
                        final picked = await showDatePicker(
                          context: context,
                          initialDate: _salesRegDate,
                          firstDate: DateTime(2020),
                          lastDate: DateTime(2035),
                        );
                        if (picked != null) {
                          setState(() {
                            _salesRegAllDates = false;
                            _salesRegDate = picked;
                          });
                        }
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        decoration: BoxDecoration(
                          color: _salesRegAllDates ? const Color(0xFFF1F5F9) : AppTheme.purvaLight,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: AppTheme.purvaBorder),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.calendar_today_outlined, size: 14, color: AppTheme.purvaPrimary),
                            const SizedBox(width: 5),
                            Text(
                              _salesRegAllDates
                                  ? 'Pick Date'
                                  : DateFormat('dd MMM yyyy').format(_salesRegDate),
                              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                            ),
                          ],
                        ),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.chevron_right, size: 19),
                      tooltip: 'Next Date',
                      visualDensity: VisualDensity.compact,
                      onPressed: () => setState(() {
                        _salesRegAllDates = false;
                        _salesRegDate = _salesRegDate.add(const Duration(days: 1));
                      }),
                    ),
                  ],
                ),
                Wrap(
                  spacing: 6,
                  children: [
                    ('ALL', 'All Firms'),
                    (OrderCatalogService.purva, 'Purva'),
                    (OrderCatalogService.manas, 'Manas'),
                  ]
                      .map((f) => ChoiceChip(
                            label: Text(f.$2, style: const TextStyle(fontSize: 11.5)),
                            selected: _salesRegFirm == f.$1,
                            onSelected: (_) => setState(() => _salesRegFirm = f.$1),
                          ))
                      .toList(),
                ),
                Chip(
                  visualDensity: VisualDensity.compact,
                  backgroundColor: const Color(0xFFF0FDF4),
                  label: Text(
                    '${bills.length} Bills • $filteredTotalUnits UT • ${CurrencyFormatter.format(filteredTotalAmount)}',
                    style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: Color(0xFF15803D)),
                  ),
                ),
                OutlinedButton.icon(
                  key: const ValueKey('export_sales_tally_xml_btn'),
                  onPressed: bills.isEmpty
                      ? null
                      : () async {
                          final firmLabel = _salesRegFirm == 'ALL'
                              ? 'Purva_Manas'
                              : _salesRegFirm;
                          await TallyIntegrationService.exportSalesBillsToTallyXml(
                            bills: bills,
                            companyName: firmLabel,
                          );
                          if (!mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(
                                'Exported ${bills.length} Sales vouchers to Accounting XML',
                              ),
                            ),
                          );
                        },
                  icon: const Icon(Icons.code_rounded, size: 15),
                  label: const Text('Export Accounting XML', style: TextStyle(fontSize: 11.5)),
                  style: OutlinedButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    foregroundColor: const Color(0xFF0F766E),
                    side: const BorderSide(color: Color(0xFF5EEAD4)),
                  ),
                ),
                OutlinedButton.icon(
                  key: const ValueKey('export_sales_excel_btn'),
                  onPressed: bills.isEmpty
                      ? null
                      : () async {
                          await TallyIntegrationService
                              .exportSalesAndPurchaseRegisterExcel(
                            salesBills: bills,
                            fileNamePrefix: 'Sales_Register',
                            sheetTitle: 'Sales_Register',
                          );
                          if (!mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(
                                'Exported ${bills.length} Sales vouchers to Excel',
                              ),
                            ),
                          );
                        },
                  icon: const Icon(Icons.table_view_outlined, size: 15),
                  label: const Text('Export Excel', style: TextStyle(fontSize: 11.5)),
                  style: OutlinedButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    foregroundColor: const Color(0xFF15803D),
                    side: const BorderSide(color: Color(0xFF86EFAC)),
                  ),
                ),
                FilledButton.icon(
                  onPressed: () =>
                      setState(() => _salesMode = _SalesSubMode.manualBill),
                  icon: const Icon(Icons.add_rounded, size: 17),
                  label: const Text('New Manual Sales Bill'),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          if (bills.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
              child: TallyRegisterBatchBar(
                totalCount: bills.length,
                selectedCount: selectedBills.length,
                selectAllKey: const ValueKey('sales_reg_select_all_checkbox'),
                downloadKey: const ValueKey('sales_reg_bulk_download_btn'),
                printKey: const ValueKey('sales_reg_bulk_print_btn'),
                deleteKey: const ValueKey('sales_reg_bulk_delete_btn'),
                onToggleAll: (selectAll) {
                  setState(() {
                    if (selectAll) {
                      _selectedSalesRegIds
                        ..clear()
                        ..addAll(bills.map((b) => b.id));
                    } else {
                      _selectedSalesRegIds.clear();
                    }
                  });
                },
                onDownload: () => SalesInvoicePdfService.downloadBatchSalesInvoices(
                  context,
                  selectedBills,
                ),
                onPrint: () => SalesInvoicePdfService.printBatchSalesInvoices(
                  context,
                  selectedBills,
                ),
                onDelete: () =>
                    _confirmBatchDeleteSalesBills(context, provider, selectedBills),
              ),
            ),
          Expanded(
            child: bills.isEmpty
                ? Center(
                    child: Text(
                      _salesRegAllDates
                          ? 'No Sales Bills created yet.\nConvert a Booked Order or create a Manual Sales Bill.'
                          : 'No Sales Bills found for ${DateFormat('dd MMM yyyy').format(_salesRegDate)}.',
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Color(0xFF64748B)),
                    ),
                  )
                : ListView.separated(
                    padding: const EdgeInsets.all(12),
                    itemCount: bills.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (ctx, i) {
                      final sb = bills[i];
                      final disp = provider.getDispatchForBill(sb.pendingBillId);
                      final isSelected = _selectedSalesRegIds.contains(sb.id);
                      return Material(
                        color: isSelected
                            ? const Color(0xFFECFDF5)
                            : const Color(0xFFF8FAFC),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                          side: BorderSide(
                            color: isSelected
                                ? const Color(0xFF10B981)
                                : AppTheme.border,
                          ),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: ExpansionTile(
                          leading: Checkbox(
                            key: ValueKey('sales_reg_select_${sb.id}'),
                            value: isSelected,
                            visualDensity: VisualDensity.compact,
                            onChanged: (v) {
                              setState(() {
                                if (v == true) {
                                  _selectedSalesRegIds.add(sb.id);
                                } else {
                                  _selectedSalesRegIds.remove(sb.id);
                                }
                              });
                            },
                          ),
                          title: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  '${provider.formatBillingDisplay(sb.shopName)} • #${sb.billNumber}',
                                  style: const TextStyle(
                                      fontWeight: FontWeight.w800, fontSize: 13.5),
                                ),
                              ),
                              Text(
                                CurrencyFormatter.format(sb.grandTotal),
                                style: const TextStyle(
                                  fontWeight: FontWeight.w900,
                                  color: Color(0xFF15803D),
                                ),
                              ),
                            ],
                          ),
                          subtitle: Text(
                            '${sb.firm} • ${DateFormat('dd MMM yyyy').format(sb.billDate)} • Route: ${provider.formatBillingDisplay(sb.routeName)} • ${sb.items.length} items (${sb.totalUnits} UT)${disp != null ? " • Driver: ${provider.formatBillingDisplay(disp.driverName)}" : " • Ready for Dispatch"}',
                            style: const TextStyle(fontSize: 11.5, color: Color(0xFF64748B)),
                          ),
                          trailing: Wrap(
                            spacing: 6,
                            runSpacing: 4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              OutlinedButton.icon(
                                key: ValueKey('preview_sales_bill_${sb.id}'),
                                onPressed: () => SalesInvoicePdfService
                                    .showSalesInvoicePreviewDialog(context, sb),
                                icon: const Icon(Icons.visibility_outlined, size: 15),
                                label: const Text('Preview', style: TextStyle(fontSize: 11.5)),
                                style: OutlinedButton.styleFrom(
                                  visualDensity: VisualDensity.compact,
                                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
                                ),
                              ),
                              OutlinedButton.icon(
                                key: ValueKey('print_sales_bill_${sb.id}'),
                                onPressed: () => SalesInvoicePdfService
                                    .printSalesInvoice(context, sb),
                                icon: const Icon(Icons.print_outlined, size: 15),
                                label: const Text('Print', style: TextStyle(fontSize: 11.5)),
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: const Color(0xFF0F766E),
                                  side: const BorderSide(color: Color(0xFF5EEAD4)),
                                  visualDensity: VisualDensity.compact,
                                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
                                ),
                              ),
                              OutlinedButton.icon(
                                key: ValueKey('edit_sales_bill_${sb.id}'),
                                onPressed: () async {
                                  final messenger = ScaffoldMessenger.of(context);
                                  final updated = await ErpSalesInvoiceEditorDialog.show(
                                    context,
                                    existingBill: sb,
                                  );
                                  if (updated != null && mounted) {
                                    messenger.showSnackBar(
                                      SnackBar(
                                        backgroundColor: AppTheme.success,
                                        content: Text(
                                          'Sales Bill #${updated.billNumber} updated (${updated.totalUnits} UT, ${CurrencyFormatter.format(updated.grandTotal)})!',
                                        ),
                                      ),
                                    );
                                  }
                                },
                                icon: const Icon(Icons.edit_outlined, size: 15),
                                label: const Text('Edit', style: TextStyle(fontSize: 11.5)),
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: AppTheme.purvaPrimary,
                                  side: const BorderSide(color: Color(0xFF93C5FD)),
                                  visualDensity: VisualDensity.compact,
                                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
                                ),
                              ),
                              OutlinedButton.icon(
                                key: ValueKey('delete_sales_bill_${sb.id}'),
                                onPressed: () async {
                                  final messenger = ScaffoldMessenger.of(context);
                                  final confirm = await showDialog<bool>(
                                    context: context,
                                    builder: (dlgCtx) => AlertDialog(
                                      title: const Text('Delete Sales Bill?'),
                                      content: Text(
                                        'Delete Sales Bill #${sb.billNumber} (${provider.formatBillingDisplay(sb.shopName)}), restore ${sb.totalUnits} UT back to stock, and remove linked Dispatch / Pending entries?',
                                      ),
                                      actions: [
                                        TextButton(
                                          onPressed: () => Navigator.pop(dlgCtx, false),
                                          child: const Text('Cancel'),
                                        ),
                                        FilledButton(
                                          style: FilledButton.styleFrom(backgroundColor: AppTheme.balanceDueColor),
                                          onPressed: () => Navigator.pop(dlgCtx, true),
                                          child: const Text('Delete & Restore Stock'),
                                        ),
                                      ],
                                    ),
                                  );
                                  if (confirm == true) {
                                    await provider.deleteSalesBill(sb.id, restoreStock: true);
                                    if (mounted) {
                                      setState(() => _selectedSalesRegIds.remove(sb.id));
                                      messenger.showSnackBar(
                                        SnackBar(
                                          backgroundColor: const Color(0xFF15803D),
                                          content: Text(
                                            'Sales Bill #${sb.billNumber} deleted, stock restored & synced.',
                                          ),
                                        ),
                                      );
                                    }
                                  }
                                },
                                icon: const Icon(Icons.delete_outline, size: 15),
                                label: const Text('Delete', style: TextStyle(fontSize: 11.5)),
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: AppTheme.balanceDueColor,
                                  side: const BorderSide(color: Color(0xFFFCA5A5)),
                                  visualDensity: VisualDensity.compact,
                                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
                                ),
                              ),
                              PopupMenuButton<String>(
                                key: ValueKey('more_sales_bill_${sb.id}'),
                                tooltip: 'More Options (Divide Bill)',
                                icon: const Icon(Icons.more_vert, size: 18, color: Color(0xFF475569)),
                                padding: EdgeInsets.zero,
                                onSelected: (action) async {
                                  if (action != 'divide') return;
                                  final messenger = ScaffoldMessenger.of(context);
                                  final res = await DivideSalesBillDialog.show(
                                    context,
                                    bill: sb,
                                  );
                                  if (res != null && mounted) {
                                    messenger.showSnackBar(
                                      SnackBar(
                                        backgroundColor: const Color(0xFF15803D),
                                        content: Text(
                                          'Created New Bill #${res.createdNew.billNumber} (${CurrencyFormatter.format(res.createdNew.grandTotal)}) & updated #${res.updatedOriginal.billNumber} (${CurrencyFormatter.format(res.updatedOriginal.grandTotal)})!',
                                        ),
                                      ),
                                    );
                                  }
                                },
                                itemBuilder: (_) => [
                                  PopupMenuItem<String>(
                                    key: ValueKey('divide_sales_bill_${sb.id}'),
                                    value: 'divide',
                                    child: const Row(
                                      children: [
                                        Icon(Icons.call_split_rounded, size: 16, color: Color(0xFF0F766E)),
                                        SizedBox(width: 8),
                                        Expanded(
                                          child: Text(
                                            'Divide Bill (By Company)',
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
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
                                              '${it.tallyBillDisplayName} (${it.cases}C ${it.units}U = ${it.totalUnits} ${it.unit})',
                                              style: const TextStyle(fontSize: 12),
                                            ),
                                          ),
                                          Text(
                                            'Rate ${it.rate.toStringAsFixed(2)} • GST ${it.gstPercent.toInt()}% • ${CurrencyFormatter.format(it.lineTotal)}',
                                            style: const TextStyle(
                                                fontSize: 12, fontWeight: FontWeight.w600),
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

  Future<void> _confirmBatchDeleteSalesBills(
    BuildContext context,
    CollectionProvider provider,
    List<SalesBillModel> selected,
  ) async {
    if (selected.isEmpty) return;
    final messenger = ScaffoldMessenger.of(context);
    final totalUnits = selected.fold<int>(0, (s, b) => s + b.totalUnits);
    final confirm = await showDialog<bool>(
      context: context,
      builder: (dlgCtx) => AlertDialog(
        title: Text('Delete ${selected.length} Sales Bills?'),
        content: Text(
          'Delete ${selected.length} selected bill(s), restore $totalUnits UT back to stock, and remove linked Dispatch / Pending entries?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dlgCtx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: AppTheme.balanceDueColor,
            ),
            onPressed: () => Navigator.pop(dlgCtx, true),
            child: Text('Delete (${selected.length})'),
          ),
        ],
      ),
    );
    if (confirm != true) return;
    for (final sb in selected) {
      await provider.deleteSalesBill(sb.id, restoreStock: true);
    }
    if (mounted) {
      setState(() => _selectedSalesRegIds.clear());
      messenger.showSnackBar(
        SnackBar(
          backgroundColor: const Color(0xFF15803D),
          content: Text(
            'Deleted ${selected.length} Sales bill(s), stock restored & synced.',
          ),
        ),
      );
    }
  }

  Widget _buildStockMasterTab(CollectionProvider provider) {
    final effectiveFirm = _stockFirmFilter == 'All' ? null : _stockFirmFilter;
    final companies = ['All Companies', ...OrderCatalogService.getCompanies(effectiveFirm)];
    if (!companies.contains(_stockCompanyFilter)) {
      _stockCompanyFilter = 'All Companies';
    }
    final effComp = _stockCompanyFilter == 'All Companies' ? null : _stockCompanyFilter;
    final categories = ['All Category', ...OrderCatalogService.getCategories(effectiveFirm, effComp)];
    if (!categories.contains(_stockCategoryFilter)) {
      _stockCategoryFilter = 'All Category';
    }
    final effCat = _stockCategoryFilter == 'All Category' ? null : _stockCategoryFilter;
    final subcategories = [
      'All Subcategory',
      ...OrderCatalogService.getSubcategories(effectiveFirm, effComp, effCat),
    ];
    if (!subcategories.contains(_stockSubcategoryFilter)) {
      _stockSubcategoryFilter = 'All Subcategory';
    }
    final effSub = _stockSubcategoryFilter == 'All Subcategory' ? null : _stockSubcategoryFilter;

    final all = OrderCatalogService.getProducts(
      firm: effectiveFirm,
      company: effComp,
      category: effCat,
      subcategory: effSub,
      query: _stockQuery,
    );

    // Aggregate Tally Stock Summary Inward (Purchase) & Outward (Sales) per SKU+pack
    final inwardByKey = <String, int>{};
    for (final pb in provider.purchaseBills) {
      for (final it in pb.items) {
        final baseKey = OrderItem.cartKeyFor(it.productId, it.variantLabel);
        inwardByKey[baseKey] = (inwardByKey[baseKey] ?? 0) + it.totalUnits;
      }
    }
    final outwardByKey = <String, int>{};
    for (final sb in provider.salesBills) {
      for (final it in sb.items) {
        final baseKey = OrderItem.cartKeyFor(it.productId, it.variantLabel);
        outwardByKey[baseKey] = (outwardByKey[baseKey] ?? 0) + it.totalUnits;
      }
    }

    final flatRows = <({
      CatalogProduct product,
      ProductPackVariant? variant,
      double stock,
      int bookedUnits,
      double pRate,
      double sRate,
      double mrp,
      double gst,
      int inwardUnits,
      int outwardUnits,
      double closingValue,
    })>[];

    for (final p in all) {
      if (p.hasVariants) {
        for (final v in p.variants) {
          final res = p.resolveVariant(v);
          final k = OrderItem.cartKeyFor(p.id, v.label);
          final valRate = res.purchaseRate > 0 ? res.purchaseRate : res.rate;
          final liveStk = OrderCatalogService.getLiveStock(
            p.id,
            variantLabel: v.label,
          );
          final booked = OrderCatalogService.getReservedStock(
            p.id,
            variantLabel: v.label,
          ).toInt();
          flatRows.add((
            product: p,
            variant: v,
            stock: liveStk,
            bookedUnits: booked,
            pRate: res.purchaseRate,
            sRate: res.rate,
            mrp: res.mrp,
            gst: res.gstPercent,
            inwardUnits: inwardByKey[k] ?? 0,
            outwardUnits: outwardByKey[k] ?? 0,
            closingValue: (liveStk > 0 ? liveStk : 0.0) * valRate,
          ));
        }
      } else {
        final k = OrderItem.cartKeyFor(p.id, null);
        final valRate = p.purchaseRate > 0 ? p.purchaseRate : p.rate;
        final liveStk = OrderCatalogService.getLiveStock(p.id);
        final booked = OrderCatalogService.getReservedStock(p.id).toInt();
        flatRows.add((
          product: p,
          variant: null,
          stock: liveStk,
          bookedUnits: booked,
          pRate: p.purchaseRate,
          sRate: p.rate,
          mrp: p.mrp,
          gst: p.gstPercent,
          inwardUnits: inwardByKey[k] ?? 0,
          outwardUnits: outwardByKey[k] ?? 0,
          closingValue: (liveStk > 0 ? liveStk : 0.0) * valRate,
        ));
      }
    }

    final sumInward = flatRows.fold<int>(0, (s, r) => s + r.inwardUnits);
    final sumOutward = flatRows.fold<int>(0, (s, r) => s + r.outwardUnits);
    final sumClosingUnits =
        flatRows.fold<int>(0, (s, r) => s + (r.stock > 0 ? r.stock.toInt() : 0));
    final sumClosingValue =
        flatRows.fold<double>(0.0, (s, r) => s + r.closingValue);

    final customIds = OrderCatalogService.customProducts.map((c) => c.id).toSet();
    int priorityFor(dynamic row) {
      if (row.inwardUnits > 0 || row.outwardUnits > 0) return 0;
      final hasVariantBatch = (row.product as CatalogProduct)
          .batchesForVariant((row.variant as ProductPackVariant?)?.label)
          .isNotEmpty;
      if (hasVariantBatch ||
          customIds.contains(row.product.id) ||
          !OrderCatalogService.isBuiltInProduct(row.product.id)) {
        return 1;
      }
      if (row.stock > 0) return 2;
      return 3;
    }

    flatRows.sort((a, b) {
      final pa = priorityFor(a);
      final pb = priorityFor(b);
      if (pa != pb) return pa.compareTo(pb);
      return a.product
          .tallyDisplayName(a.variant)
          .toLowerCase()
          .compareTo(b.product.tallyDisplayName(b.variant).toLowerCase());
    });

    final displayRows = flatRows;

    return Padding(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              ChoiceChip(
                key: const ValueKey('stock_view_summary_chip'),
                avatar: const Icon(Icons.inventory_2_outlined, size: 15),
                label: const Text(
                  'Stock Summary',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800),
                ),
                selected: _stockMasterView == _StockMasterView.summary,
                onSelected: (_) =>
                    setState(() => _stockMasterView = _StockMasterView.summary),
              ),
              ChoiceChip(
                key: const ValueKey('stock_view_hierarchy_chip'),
                avatar: const Icon(Icons.account_tree_outlined, size: 15),
                label: const Text(
                  'Companies & Categories',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800),
                ),
                selected: _stockMasterView == _StockMasterView.hierarchy,
                onSelected: (_) => setState(
                  () => _stockMasterView = _StockMasterView.hierarchy,
                ),
              ),
              ChoiceChip(
                key: const ValueKey('stock_view_ledgers_chip'),
                avatar: const Icon(Icons.menu_book_outlined, size: 15),
                label: const Text(
                  'Ledgers & Groups',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800),
                ),
                selected: _stockMasterView == _StockMasterView.ledgers,
                onSelected: (_) =>
                    setState(() => _stockMasterView = _StockMasterView.ledgers),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (_stockMasterView == _StockMasterView.hierarchy)
            const Expanded(child: ErpCatalogHierarchyPanel())
          else if (_stockMasterView == _StockMasterView.ledgers)
            const Expanded(child: TallyLedgerBrowserPanel())
          else ...[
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
                SizedBox(
                  width: 240,
                  child: TextField(
                    controller: _stockSearchCtrl,
                    decoration: const InputDecoration(
                      hintText: 'Search SKU stock & rates...',
                      prefixIcon: Icon(Icons.search, size: 18),
                      isDense: true,
                      border: OutlineInputBorder(),
                    ),
                    onChanged: (v) => setState(() => _stockQuery = v),
                  ),
                ),
                SizedBox(
                  width: 160,
                  child: DropdownButtonFormField<String>(
                    key: ValueKey('stk_comp_${_stockCompanyFilter}_${companies.length}'),
                    initialValue: _stockCompanyFilter,
                    isExpanded: true,
                    isDense: true,
                    decoration: const InputDecoration(
                      labelText: 'Company',
                      border: OutlineInputBorder(),
                    ),
                    items: companies
                        .map((c) => DropdownMenuItem(value: c, child: Text(c, overflow: TextOverflow.ellipsis)))
                        .toList(),
                    onChanged: (v) => setState(() {
                      _stockCompanyFilter = v ?? 'All Companies';
                      _stockCategoryFilter = 'All Category';
                      _stockSubcategoryFilter = 'All Subcategory';
                    }),
                  ),
                ),
                SizedBox(
                  width: 160,
                  child: DropdownButtonFormField<String>(
                    key: ValueKey('stk_cat_${_stockCategoryFilter}_${categories.length}'),
                    initialValue: _stockCategoryFilter,
                    isExpanded: true,
                    isDense: true,
                    decoration: const InputDecoration(
                      labelText: 'Category',
                      border: OutlineInputBorder(),
                    ),
                    items: categories
                        .map((c) => DropdownMenuItem(value: c, child: Text(c, overflow: TextOverflow.ellipsis)))
                        .toList(),
                    onChanged: (v) => setState(() {
                      _stockCategoryFilter = v ?? 'All Category';
                      _stockSubcategoryFilter = 'All Subcategory';
                    }),
                  ),
                ),
                SizedBox(
                  width: 160,
                  child: DropdownButtonFormField<String>(
                    key: ValueKey('stk_sub_${_stockSubcategoryFilter}_${subcategories.length}'),
                    initialValue: _stockSubcategoryFilter,
                    isExpanded: true,
                    isDense: true,
                    decoration: const InputDecoration(
                      labelText: 'Subcategory',
                      border: OutlineInputBorder(),
                    ),
                    items: subcategories
                        .map((c) => DropdownMenuItem(value: c, child: Text(c, overflow: TextOverflow.ellipsis)))
                        .toList(),
                    onChanged: (v) =>
                        setState(() => _stockSubcategoryFilter = v ?? 'All Subcategory'),
                  ),
                ),
                ...['All', OrderCatalogService.purva, OrderCatalogService.manas].map(
                  (f) => ChoiceChip(
                    label: Text(f == 'All' ? 'All Firms' : f),
                    selected: _stockFirmFilter == f,
                    onSelected: (_) => setState(() => _stockFirmFilter = f),
                  ),
                ),
                Chip(
                  visualDensity: VisualDensity.compact,
                  backgroundColor: const Color(0xFFF0FDFA),
                  label: Text(
                    'Stock Summary • In: $sumInward UT • Out: $sumOutward UT • Cls: $sumClosingUnits UT • Val: ${CurrencyFormatter.format(sumClosingValue)} (${displayRows.length}/${flatRows.length})',
                    style: const TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF0F766E),
                    ),
                  ),
                ),
                FilledButton.icon(
                  key: const ValueKey('stock_tab_add_item_btn'),
                  onPressed: () async {
                    await showDialog<CatalogProduct>(
                      context: context,
                      builder: (_) => AddProductDialog(
                        initialFirm: _stockFirmFilter == 'All'
                            ? OrderCatalogService.purva
                            : _stockFirmFilter,
                        enableSchemeAndStock: true,
                      ),
                    );
                    if (mounted) setState(() {});
                  },
                  icon: const Icon(Icons.add_box_outlined, size: 16),
                  label: const Text('Add New Item'),
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFF0F766E),
                    visualDensity: VisualDensity.compact,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          Expanded(
            child: ListView.separated(
              itemCount: displayRows.length,
              separatorBuilder: (_, _) => const SizedBox(height: 6),
              itemBuilder: (ctx, i) {
                final item = displayRows[i];
                final label = item.product.tallyDisplayName(item.variant);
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
                              '${item.product.firm} • ${item.product.company} › ${item.product.category} › ${item.product.subcategory} • P.Rate ${item.pRate.toStringAsFixed(2)} • S.Rate ${item.sRate.toStringAsFixed(2)} • MRP ${item.mrp.toStringAsFixed(2)} • GST ${item.gst.toInt()}%',
                              style: const TextStyle(fontSize: 11.5, color: Color(0xFF64748B)),
                            ),
                            if (item.product.batches.isNotEmpty)
                              Padding(
                                padding: const EdgeInsets.only(top: 4),
                                child: Wrap(
                                  spacing: 5,
                                  runSpacing: 4,
                                  children: item.product.batches
                                      .map(
                                        (b) => Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 6,
                                            vertical: 2,
                                          ),
                                          decoration: BoxDecoration(
                                            color: b.stock > 0
                                                ? const Color(0xFFEEF2FF)
                                                : const Color(0xFFF1F5F9),
                                            borderRadius: BorderRadius.circular(5),
                                            border: Border.all(
                                              color: b.stock > 0
                                                  ? const Color(0xFFC7D2FE)
                                                  : const Color(0xFFE2E8F0),
                                            ),
                                          ),
                                          child: Text(
                                            '${b.batchNo}: ${b.formattedStock} UT @ ₹${b.effectiveRate.toStringAsFixed(2)}',
                                            style: TextStyle(
                                              fontSize: 10,
                                              fontWeight: FontWeight.w700,
                                              color: b.stock > 0
                                                  ? const Color(0xFF3730A3)
                                                  : const Color(0xFF64748B),
                                            ),
                                          ),
                                        ),
                                      )
                                      .toList(),
                                ),
                              ),
                          ],
                        ),
                      ),
                      Wrap(
                        spacing: 6,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                            decoration: BoxDecoration(
                              color: const Color(0xFFEFF6FF),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              'In ${item.inwardUnits} | Out ${item.outwardUnits}${item.bookedUnits > 0 ? " | Ord ${item.bookedUnits}" : ""}',
                              style: const TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: Color(0xFF1E3A8A),
                              ),
                            ),
                          ),
                          Chip(
                            backgroundColor: hasStk
                                ? const Color(0xFFDCFCE7)
                                : const Color(0xFFFEE2E2),
                            label: Text(
                              'Cls Stk: ${item.stock.toInt()} (${CurrencyFormatter.format(item.closingValue)})',
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w800,
                                color: hasStk
                                    ? const Color(0xFF15803D)
                                    : const Color(0xFFB91C1C),
                              ),
                            ),
                          ),
                          OutlinedButton.icon(
                            key: ValueKey('stock_manage_batches_${item.product.id}'),
                            onPressed: () async {
                              await ProductBatchManagerDialog.show(
                                context,
                                product: item.product,
                              );
                              if (mounted) setState(() {});
                            },
                            icon: const Icon(Icons.layers_outlined, size: 14),
                            label: Text(
                              item.product.batches.isNotEmpty
                                  ? 'Batches (${item.product.batches.length})'
                                  : '+ Batch',
                              style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700),
                            ),
                          ),
                          OutlinedButton(
                            onPressed: () => _showQuickStockRateDialog(
                              provider,
                              item.product,
                              item.variant,
                              OrderCatalogService.getBaseStock(
                                item.product.id,
                                variantLabel: item.variant?.label,
                              ),
                              item.pRate,
                              item.sRate,
                              item.mrp,
                              item.gst,
                            ),
                            child: const Text('Edit Stk / Rate', style: TextStyle(fontSize: 11.5)),
                          ),
                          IconButton(
                            tooltip: 'Edit Full Item / HSN',
                            icon: const Icon(Icons.edit_note_rounded, size: 19, color: Color(0xFF1D4ED8)),
                            visualDensity: VisualDensity.compact,
                            onPressed: () async {
                              await showDialog<CatalogProduct>(
                                context: context,
                                builder: (_) => AddProductDialog(
                                  existingProduct: item.product,
                                  enableSchemeAndStock: true,
                                ),
                              );
                              if (mounted) setState(() {});
                            },
                          ),
                          IconButton(
                            key: ValueKey('delete_stock_item_${item.product.id}'),
                            tooltip: 'Delete Item from Catalog',
                            icon: const Icon(Icons.delete_outline, size: 18, color: AppTheme.balanceDueColor),
                            visualDensity: VisualDensity.compact,
                            onPressed: () async {
                              final confirm = await showDialog<bool>(
                                context: context,
                                builder: (dlgCtx) => AlertDialog(
                                  title: const Text('Delete Item?'),
                                  content: Text(
                                    'Remove "${item.product.name}" from catalog across all logins & devices?',
                                  ),
                                  actions: [
                                    TextButton(
                                      onPressed: () => Navigator.pop(dlgCtx, false),
                                      child: const Text('Cancel'),
                                    ),
                                    FilledButton(
                                      style: FilledButton.styleFrom(backgroundColor: AppTheme.balanceDueColor),
                                      onPressed: () => Navigator.pop(dlgCtx, true),
                                      child: const Text('Delete Item'),
                                    ),
                                  ],
                                ),
                              );
                              if (confirm == true) {
                                await provider.deleteCustomProduct(item.product.id);
                                if (mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                      content: Text('Item "${item.product.name}" deleted & synced.'),
                                    ),
                                  );
                                }
                              }
                            },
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
    final initialScheme =
        (variant?.scheme.isNotEmpty == true ? variant!.scheme : product.scheme);
    final schCtrl = TextEditingController(text: initialScheme);
    final pFocus = FocusNode();
    final sFocus = FocusNode();
    final mFocus = FocusNode();
    final schFocus = FocusNode();
    double selectedGst = const [0.0, 5.0, 12.0, 18.0, 28.0].contains(gst) ? gst : 0.0;

    showDialog(
      context: context,
      builder: (dlgCtx) => StatefulBuilder(
        builder: (ctx, setDlgState) {
          Future<void> saveQuickEdit() async {
            await provider.adjustProductVariantStock(
              productId: product.id,
              variantLabel: variant?.label,
              newStockUnits: double.tryParse(stkCtrl.text.trim()) ?? stock,
              purchaseRate: double.tryParse(pCtrl.text.trim()),
              saleRate: double.tryParse(sCtrl.text.trim()),
              mrp: double.tryParse(mCtrl.text.trim()),
              gstPercent: selectedGst,
              scheme: schCtrl.text.trim(),
              preserveExistingBatchPrices: true,
            );
            if (dlgCtx.mounted) Navigator.pop(dlgCtx);
          }

          return AlertDialog(
            title: Text(
              product.tallyDisplayName(variant),
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
            ),
            content: SizedBox(
              width: 380,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: stkCtrl,
                    autofocus: true,
                    keyboardType: TextInputType.number,
                    onSubmitted: (_) => pFocus.requestFocus(),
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
                          focusNode: pFocus,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          onSubmitted: (_) => sFocus.requestFocus(),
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
                          focusNode: sFocus,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          onSubmitted: (_) => mFocus.requestFocus(),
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
                          focusNode: mFocus,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          onSubmitted: (_) => schFocus.requestFocus(),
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
                  const SizedBox(height: 10),
                  TextField(
                    controller: schCtrl,
                    focusNode: schFocus,
                    onSubmitted: (_) => saveQuickEdit(),
                    decoration: const InputDecoration(
                      labelText: 'Scheme / Offer (optional)',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(dlgCtx), child: const Text('Cancel')),
              ElevatedButton(
                onPressed: saveQuickEdit,
                child: const Text('Save'),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _KpiChipTile extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String label;
  final String value;
  final VoidCallback? onTap;

  const _KpiChipTile({
    required this.icon,
    required this.color,
    required this.label,
    required this.value,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.06),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: color.withValues(alpha: 0.22)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 17, color: color),
            const SizedBox(width: 8),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                    color: color,
                  ),
                ),
                Text(
                  value,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w900,
                    color: AppTheme.textPrimary,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _SalesInlineMenuChooser extends StatefulWidget {
  final int bookedCount;
  final int registerCount;
  final VoidCallback onPickNewBill;
  final VoidCallback onPickRegister;
  final VoidCallback onPickOrderToBill;

  const _SalesInlineMenuChooser({
    required this.bookedCount,
    required this.registerCount,
    required this.onPickNewBill,
    required this.onPickRegister,
    required this.onPickOrderToBill,
  });

  @override
  State<_SalesInlineMenuChooser> createState() =>
      _SalesInlineMenuChooserState();
}

class _SalesInlineMenuChooserState extends State<_SalesInlineMenuChooser> {
  final FocusNode _focus = FocusNode();
  int _selected = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focus.requestFocus();
    });
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  void _trigger(int idx) {
    switch (idx) {
      case 0:
        widget.onPickNewBill();
      case 1:
        widget.onPickRegister();
      default:
        widget.onPickOrderToBill();
    }
  }

  @override
  Widget build(BuildContext context) {
    final options = [
      (
        id: 'new',
        title: 'New Bill',
        subtitle: 'Route (All / Beat) -> Outlet -> Item Allocation -> Save / Print',
        icon: Icons.edit_note_rounded,
        color: const Color(0xFF0F766E),
      ),
      (
        id: 'reg',
        title: 'Register (${widget.registerCount})',
        subtitle: 'Open Sales Register to View, Edit (Revert Stock) or Print',
        icon: Icons.list_alt_rounded,
        color: const Color(0xFF1D4ED8),
      ),
      (
        id: 'ord',
        title: 'Order → Bill (${widget.bookedCount})',
        subtitle: 'Allocate stock & convert Booked salesman orders to invoices',
        icon: Icons.sync_alt_rounded,
        color: const Color(0xFFD97706),
      ),
    ];

    return Focus(
      focusNode: _focus,
      autofocus: true,
      onKeyEvent: (_, event) {
        if (event is! KeyDownEvent) return KeyEventResult.ignored;
        final k = event.logicalKey;
        if (k == LogicalKeyboardKey.arrowDown ||
            k == LogicalKeyboardKey.arrowRight) {
          setState(() => _selected = (_selected + 1) % options.length);
          return KeyEventResult.handled;
        }
        if (k == LogicalKeyboardKey.arrowUp ||
            k == LogicalKeyboardKey.arrowLeft) {
          setState(
            () => _selected = (_selected - 1 + options.length) % options.length,
          );
          return KeyEventResult.handled;
        }
        if (k == LogicalKeyboardKey.enter ||
            k == LogicalKeyboardKey.numpadEnter ||
            k == LogicalKeyboardKey.space) {
          _trigger(_selected);
          return KeyEventResult.handled;
        }
        if (k == LogicalKeyboardKey.digit1) {
          _trigger(0);
          return KeyEventResult.handled;
        }
        if (k == LogicalKeyboardKey.digit2) {
          _trigger(1);
          return KeyEventResult.handled;
        }
        if (k == LogicalKeyboardKey.digit3) {
          _trigger(2);
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(12),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: Container(
              decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: const Color(0xFF0F172A), width: 1.5),
            boxShadow: const [
              BoxShadow(
                color: Color(0x140F172A),
                blurRadius: 16,
                offset: Offset(0, 6),
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                decoration: const BoxDecoration(
                  color: Color(0xFF0F766E),
                  borderRadius:
                      BorderRadius.vertical(top: Radius.circular(8)),
                ),
                child: const Row(
                  children: [
                    Expanded(
                      child: Text(
                        'F8 : SALES MENU',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w900,
                          color: Color(0xFFFACC15),
                        ),
                      ),
                    ),
                    SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        '↑ / ↓ Choose • Enter Open',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.right,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFFCCFBF1),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: List.generate(options.length, (i) {
                    final o = options[i];
                    final active = i == _selected;
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: InkWell(
                        key: ValueKey('sales_inline_menu_${o.id}'),
                        borderRadius: BorderRadius.circular(8),
                        onTap: () => _trigger(i),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 11,
                          ),
                          decoration: BoxDecoration(
                            color: active
                                ? const Color(0xFFF6CF7D)
                                : const Color(0xFFF8FAFC),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: active
                                  ? const Color(0xFFB45309)
                                  : const Color(0xFFE2E8F0),
                              width: active ? 2.0 : 1.0,
                            ),
                          ),
                          child: Row(
                            children: [
                              Icon(o.icon, color: o.color, size: 22),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      '${i + 1}. ${o.title}',
                                      style: const TextStyle(
                                        fontSize: 14,
                                        fontWeight: FontWeight.w900,
                                        color: Color(0xFF0F172A),
                                      ),
                                    ),
                                    Text(
                                      o.subtitle,
                                      style: const TextStyle(
                                        fontSize: 11,
                                        color: Color(0xFF475569),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              if (active)
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 3,
                                  ),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFF0F172A),
                                    borderRadius: BorderRadius.circular(5),
                                  ),
                                  child: const Text(
                                    'Enter ↵',
                                    style: TextStyle(
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w800,
                                      color: Color(0xFFFACC15),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    );
                  }),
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
}

class _KeepAliveTabSlot extends StatefulWidget {
  final Widget child;
  const _KeepAliveTabSlot({required this.child});

  @override
  State<_KeepAliveTabSlot> createState() => _KeepAliveTabSlotState();
}

class _KeepAliveTabSlotState extends State<_KeepAliveTabSlot>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}
