import 'backup_restore_screen.dart';
import '../widgets/erp_accounting_panel.dart';
import 'package:flutter/material.dart';
import '../widgets/billing_type_dropdown.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../models/erp_billing_models.dart';
import '../models/order_model.dart';
import '../providers/auth_provider.dart';
import '../providers/collection_provider.dart';
import '../services/erp_display_scale_service.dart';
import '../services/load_sheet_pdf_service.dart';
import '../services/order_catalog_service.dart';
import '../services/sales_invoice_pdf_service.dart';
import '../services/supabase_service.dart';
import '../services/tally_integration_service.dart';
import '../widgets/tally_ledger_match_dialog.dart';
import '../utils/confirm_delete_helper.dart';
import '../utils/currency_formatter.dart';
import '../utils/marathi_search_helper.dart';
import '../utils/theme.dart';
import '../widgets/add_party_dialog.dart';
import '../widgets/add_product_dialog.dart';
import '../widgets/assign_routes_dialog.dart';
import '../widgets/clean_ui.dart';
import '../widgets/divide_sales_bill_dialog.dart';
import '../widgets/erp_catalog_hierarchy_panel.dart';
import '../widgets/erp_force_sale_panel.dart';
import '../widgets/erp_schemes_combos_panel.dart';
import '../widgets/erp_debit_credit_note_panel.dart';
import '../widgets/erp_order_billing_sheet_dialog.dart';
import '../widgets/erp_purchase_order_panel.dart';
import '../widgets/erp_delivery_dispatch_panel.dart';
import '../widgets/erp_delivery_status_panel.dart';
import '../widgets/erp_delivery_process_panel.dart';
import '../widgets/erp_purchase_bill_panel.dart';
import '../widgets/erp_receipt_collection_panel.dart';
import '../widgets/erp_sales_invoice_builder.dart';
import '../widgets/erp_sales_invoice_editor_dialog.dart';
import '../widgets/firm_info_dialog.dart';
import '../widgets/offline_storage_backup_dialog.dart';
import '../widgets/tally_creation_chrome.dart';
import '../widgets/tally_cancel_sales_bill_dialog.dart';
import '../widgets/tally_day_book_panel.dart';
import '../widgets/tally_ledger_browser_panel.dart';
import '../widgets/tally_sync_dialog.dart';
import '../widgets/tally_transfer_badge.dart';
import 'erp_settings_screen.dart';
import '../widgets/tally_voucher_widgets.dart';

enum _SalesSubMode { menu, orderToBill, manualBill, register, itemWise }

enum _StockMasterView { summary, hierarchy, ledgers, schemes, forceSale }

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
  late _SalesSubMode _salesMode;
  final ValueNotifier<String> _activeFirmNotifier = ValueNotifier<String>(
    OrderCatalogService.purva,
  );

  String get _activeFirm => _activeFirmNotifier.value;

  void _setActiveFirm(String nextFirm) {
    if (_activeFirmNotifier.value == nextFirm) {
      return;
    }
    setState(() {
      _activeFirmNotifier.value = nextFirm;
      _selectedOrderSalesmanKey = null;
      _selectedOrderIds.clear();
      _selectedSalesRegIds.clear();
      _salesRegCursorIdx = 0;
      _salesRegExpandedId = null;
    });
  }

  // Orders -> Billing state
  DateTime _orderDate = DateTime.now();
  bool _ordersAllDates = true;
  String _ordersStatus = 'Booked';
  String? _selectedOrderSalesmanKey;
  final TextEditingController _orderSearchCtrl = TextEditingController();
  String _orderSearch = '';
  final Set<String> _selectedOrderIds = {};

  // Sales Register filter
  final TextEditingController _salesRegSearchCtrl = TextEditingController();
  final FocusNode _salesRegSearchFocus = FocusNode();
  final FocusNode _salesRegFocusNode = FocusNode();
  String _salesRegSearch = '';
  BillingType? _salesRegBillingType;
  bool _salesRegAllDates = true;
  DateTime _salesRegDate = DateTime.now();
  final Set<String> _selectedSalesRegIds = {};
  int _salesRegCursorIdx = 0;
  String? _salesRegExpandedId;

  // Item-wise Sales Register (Tally-style inventory extract)
  final TextEditingController _itemWiseSearchCtrl = TextEditingController();
  String _itemWiseSearch = '';
  bool _itemWiseAllDates = false;
  DateTime _itemWiseFrom = DateTime(
    DateTime.now().year,
    DateTime.now().month,
    1,
  );
  DateTime _itemWiseTo = DateTime.now();
  bool _itemWiseSortByAmount = true;

  // Tally Day Book (F10) date filter & remote edit handoff notifiers
  final ValueNotifier<DateTime?> _dayBookDateNotifier =
      ValueNotifier<DateTime?>(null);
  final ValueNotifier<PurchaseBillModel?> _purchaseEditNotifier =
      ValueNotifier<PurchaseBillModel?>(null);
  final ValueNotifier<int> _salesFocusNotifier = ValueNotifier<int>(0);
  final ValueNotifier<int> _purchaseFocusNotifier = ValueNotifier<int>(0);
  final ValueNotifier<String?> _purchaseModeNotifier = ValueNotifier<String?>(
    null,
  );
  final ValueNotifier<String?> _receiptModeNotifier = ValueNotifier<String?>(
    null,
  );
  final ValueNotifier<String?> _noteTypeNotifier = ValueNotifier<String?>(
    null,
  );
  bool _focusBillingMode = false;
  int _prevTabIndex = 0;

  // Stock master state
  final TextEditingController _stockSearchCtrl = TextEditingController();
  String _stockQuery = '';
  String _stockCompanyFilter = 'All Companies';
  String _stockCategoryFilter = 'All Category';
  String _stockSubcategoryFilter = 'All Subcategory';
  _StockMasterView _stockMasterView = _StockMasterView.summary;

  // Performance memoization caches to keep ERP UI snappy on large datasets
  int _cachedKpiStateRev = -1;
  String _cachedKpiFirm = '';
  ({
    int bookedCount,
    int salesCount,
    int purchaseCount,
    int readyForDispatchCount,
    int activeDispatchCount,
    int pendingIssueCount,
    double totalSalesVal,
    double totalPurchaseVal,
    double totalPendingCol,
  })? _cachedKpiStats;

  int _cachedSchemePreviewStateRev = -1;
  int _cachedSchemePreviewCatalogRev = -1;
  String _cachedSchemePreviewFirm = '';
  final Map<String, ({double displayAmt, bool hasBackendScheme, String sig})>
  _afterSchemePreviewCache = {};

  String _cachedStockSummaryKey = '';
  ({
    List<
      ({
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
      })
    >
    rows,
    int sumInward,
    int sumOutward,
    int sumClosingUnits,
    double sumClosingValue,
  })?
  _cachedStockSummaryData;

  @override
  void initState() {
    super.initState();
    _salesMode = widget.isEmbedded
        ? _SalesSubMode.register
        : _SalesSubMode.orderToBill;
    // Preserve existing initialTab callers when inserting Delivery Process.
    final requestedTab = widget.initialTab.clamp(0, 9);
    _prevTabIndex = requestedTab >= 4 ? requestedTab + 1 : requestedTab;
    _tabController = TabController(
      length: 11,
      vsync: this,
      initialIndex: _prevTabIndex,
    );
    _tabController.addListener(_onTabChanged);
    _activeFirmNotifier.addListener(_onActiveFirmChanged);
  }

  void _onActiveFirmChanged() {
    if (!mounted) return;
    setState(() {
      _selectedOrderIds.clear();
      _selectedSalesRegIds.clear();
      _salesRegCursorIdx = 0;
      _salesRegExpandedId = null;
    });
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
    final initial =
        _tabController.index == 0 && _salesMode == _SalesSubMode.register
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
      _tabController.animateTo(6);
    }
  }

  @override
  void dispose() {
    _activeFirmNotifier.removeListener(_onActiveFirmChanged);
    _activeFirmNotifier.dispose();
    _tabController.removeListener(_onTabChanged);
    _tabController.dispose();
    _dayBookDateNotifier.dispose();
    _purchaseEditNotifier.dispose();
    _salesFocusNotifier.dispose();
    _purchaseFocusNotifier.dispose();
    _purchaseModeNotifier.dispose();
    _receiptModeNotifier.dispose();
    _noteTypeNotifier.dispose();
    _orderSearchCtrl.dispose();
    _salesRegSearchCtrl.dispose();
    _salesRegSearchFocus.dispose();
    _salesRegFocusNode.dispose();
    _itemWiseSearchCtrl.dispose();
    _stockSearchCtrl.dispose();
    super.dispose();
  }

  void _openNoteVoucher({required bool isDebit}) {
    _tabController.animateTo(9);
    _noteTypeNotifier.value =
        '${isDebit ? 'debit' : 'credit'}#${DateTime.now().microsecondsSinceEpoch}';
    setState(() {});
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
    _purchaseModeNotifier.value =
        '$choice#${DateTime.now().microsecondsSinceEpoch}';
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
          subtitle:
              'Select Firm -> Date / Date Range -> Statement & Outlet/Bill Search',
          icon: Icons.summarize_outlined,
          accentColor: Color(0xFFD97706),
          badge: 'Statement',
        ),

      ],
    );
    if (!mounted || choice == null) return;
    _prevTabIndex = 5;
    _tabController.animateTo(5);
    _receiptModeNotifier.value =
        '$choice#${DateTime.now().microsecondsSinceEpoch}';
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
          child: Text(
            'Only Office Staff and Super Admin can access Billing & Purchase ERP.',
          ),
        ),
      );
    }

    final activeFirm = _activeFirm;
    final stateRev = provider.stateRevision;
    final kpi =
        (_cachedKpiStats != null &&
            _cachedKpiStateRev == stateRev &&
            _cachedKpiFirm == activeFirm)
        ? _cachedKpiStats!
        : () {
            final bookedCount = provider.salesOrders
                .where(
                  (o) =>
                      !o.isNoOrder &&
                      o.status == 'Booked' &&
                      o.firm == activeFirm,
                )
                .length;
            var salesCount = 0;
            var totalSalesVal = 0.0;
            for (final b in provider.salesBills) {
              if (b.firm == activeFirm) {
                salesCount++;
                totalSalesVal += b.grandTotal;
              }
            }
            var purchaseCount = 0;
            var totalPurchaseVal = 0.0;
            for (final b in provider.purchaseBills) {
              if (b.firm == activeFirm) {
                purchaseCount++;
                totalPurchaseVal += b.grandTotal;
              }
            }
            final pendingFirmById = <String, String>{};
            var totalPendingCol = 0.0;
            for (final b in provider.allPendingBills) {
              pendingFirmById[b.id] = b.businessName;
              if (b.businessName == activeFirm &&
                  b.status != 'paid' &&
                  !b.isPaid &&
                  b.balanceDue > 0.50) {
                totalPendingCol += b.balanceDue;
              }
            }
            final dispatchMap = {
              for (final d in provider.deliveryDispatches) d.pendingBillId: d,
            };
            var readyForDispatchCount = 0;
            for (final b in provider.allPendingBills) {
              if (b.businessName != activeFirm ||
                  !provider.isBillForDeliveryDispatch(b) ||
                  b.status == 'paid' ||
                  b.isPaid) {
                continue;
              }
              final disp = dispatchMap[b.id];
              if (disp == null || disp.isPendingReassign) {
                readyForDispatchCount++;
              }
            }
            var activeDispatchCount = 0;
            var pendingIssueCount = 0;
            for (final d in provider.deliveryDispatches) {
              final dFirm = pendingFirmById[d.pendingBillId] ?? d.businessName;
              if (d.isActiveForDriver && dFirm == activeFirm) {
                activeDispatchCount++;
              }
              if (d.hasPendingIssue && dFirm == activeFirm) {
                pendingIssueCount++;
              }
            }
            final computed = (
              bookedCount: bookedCount,
              salesCount: salesCount,
              purchaseCount: purchaseCount,
              readyForDispatchCount: readyForDispatchCount,
              activeDispatchCount: activeDispatchCount,
              pendingIssueCount: pendingIssueCount,
              totalSalesVal: totalSalesVal,
              totalPurchaseVal: totalPurchaseVal,
              totalPendingCol: totalPendingCol,
            );
            _cachedKpiStateRev = stateRev;
            _cachedKpiFirm = activeFirm;
            _cachedKpiStats = computed;
            return computed;
          }();
    final bookedCount = kpi.bookedCount;
    final salesCount = kpi.salesCount;
    final purchaseCount = kpi.purchaseCount;
    final readyForDispatchCount = kpi.readyForDispatchCount;
    final activeDispatchCount = kpi.activeDispatchCount;
    final pendingIssueCount = kpi.pendingIssueCount;
    final totalSalesVal = kpi.totalSalesVal;
    final totalPurchaseVal = kpi.totalPurchaseVal;
    final totalPendingCol = kpi.totalPendingCol;

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.f1, includeRepeats: false): _showTallyShortcutHelp,
        const SingleActivator(LogicalKeyboardKey.escape, includeRepeats: false): () {
          if (_tabController.index == 0 && _salesMode != _SalesSubMode.menu) {
            setState(() => _salesMode = _SalesSubMode.menu);
          } else if (_tabController.index != 0) {
            _tabController.animateTo(0);
            setState(() => _salesMode = _SalesSubMode.menu);
          } else {
            Navigator.of(context).maybePop();
          }
        },
        const SingleActivator(LogicalKeyboardKey.f8): _openManualSalesKeyboard,
        const SingleActivator(LogicalKeyboardKey.f9): _openPurchaseKeyboard,
        const SingleActivator(LogicalKeyboardKey.f4): () {
          _tabController.animateTo(3);
          setState(() {});
        },
        const SingleActivator(LogicalKeyboardKey.f3): () {
          _tabController.animateTo(4);
          setState(() {});
        },
        const SingleActivator(LogicalKeyboardKey.f6): () {
          _tabController.animateTo(5);
          setState(() {});
        },
        const SingleActivator(LogicalKeyboardKey.f10): () {
          _tabController.animateTo(6);
          setState(() {});
        },
        const SingleActivator(LogicalKeyboardKey.f5): () {
          _tabController.animateTo(7);
          setState(() {});
        },
        const SingleActivator(LogicalKeyboardKey.f7): () {
          _tabController.animateTo(8);
          setState(() {});
        },
        const SingleActivator(LogicalKeyboardKey.f5, alt: true): () =>
            _openNoteVoucher(isDebit: true),
        const SingleActivator(LogicalKeyboardKey.f6, alt: true): () =>
            _openNoteVoucher(isDebit: false),
        const SingleActivator(LogicalKeyboardKey.f9, alt: true): () {
          _tabController.animateTo(10);
          setState(() {});
        },
        const SingleActivator(LogicalKeyboardKey.f2): _pickTallyGlobalDate,
        const SingleActivator(LogicalKeyboardKey.keyP, alt: true): () =>
            AddPartyDialog.show(
              context,
              initialFirm: _activeFirm,
              initialType: _tabController.index == 1
                  ? PartyCreationType.purchaseSupplier
                  : PartyCreationType.salesOutlet,
              allowTypeSwitch: true,
            ),
        const SingleActivator(LogicalKeyboardKey.keyI, alt: true): () async {
          await showDialog<CatalogProduct>(
            context: context,
            builder: (_) => AddProductDialog(
              initialFirm: _activeFirm,
              enableSchemeAndStock: true,
            ),
          );
          if (mounted) setState(() {});
        },
        const SingleActivator(LogicalKeyboardKey.keyS, alt: true): () async {
          await TallyStockListDialog.show(
            context,
            preferredFirm: _activeFirm,
            isSales: _tabController.index != 1,
            pickMode: false,
          );
        },
        const SingleActivator(LogicalKeyboardKey.keyK, alt: true): () =>
            ErpSettingsScreen.open(context),
        const SingleActivator(LogicalKeyboardKey.f12): () =>
            setState(() => _focusBillingMode = !_focusBillingMode),
        const SingleActivator(LogicalKeyboardKey.minus, control: true): () =>
            ErpDisplayScaleService().zoomOut(),
        const SingleActivator(LogicalKeyboardKey.numpadSubtract, control: true):
            () => ErpDisplayScaleService().zoomOut(),
        const SingleActivator(LogicalKeyboardKey.equal, control: true): () =>
            ErpDisplayScaleService().zoomIn(),
        const SingleActivator(LogicalKeyboardKey.add, control: true): () =>
            ErpDisplayScaleService().zoomIn(),
        const SingleActivator(LogicalKeyboardKey.numpadAdd, control: true): () =>
            ErpDisplayScaleService().zoomIn(),
        const SingleActivator(LogicalKeyboardKey.digit0, control: true): () =>
            ErpDisplayScaleService().resetToDefault(),
      },
      child: FocusScope(
        autofocus: true,
        child: Scaffold(
          backgroundColor: const Color(0xFFDCE6F2),
          appBar: _focusBillingMode
              ? null
              : AppBar(
            automaticallyImplyLeading: !widget.isEmbedded,
            backgroundColor: TallyPalette.navyHeader,
            foregroundColor: Colors.white,
            elevation: 0,
            scrolledUnderElevation: 0,
            toolbarHeight: 34,
            titleSpacing: 8,
            iconTheme: const IconThemeData(color: Colors.white, size: 18),
            title: Row(
              children: [
                Container(
                  width: 22,
                  height: 22,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: TallyPalette.focusGold,
                    borderRadius: BorderRadius.circular(2),
                    border: Border.all(color: const Color(0xFF0E2F5A)),
                  ),
                  child: const Icon(
                    Icons.point_of_sale_rounded,
                    color: TallyPalette.navyHeader,
                    size: 14,
                  ),
                ),
                const SizedBox(width: 7),
                const Flexible(
                  child: Text(
                    'Accounting & Billing ERP',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w900,
                      color: Colors.white,
                      letterSpacing: 0.2,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Container(
                      height: 24,
                      padding: const EdgeInsets.only(left: 7, right: 2),
                      decoration: BoxDecoration(
                        color: TallyPalette.focusGold,
                        borderRadius: BorderRadius.circular(2),
                        border: Border.all(color: const Color(0xFF0E2F5A)),
                      ),
                      child: DropdownButtonHideUnderline(
                        child: DropdownButton<String>(
                          key: const ValueKey('erp_active_firm_dropdown'),
                          value: _activeFirm,
                          isDense: true,
                          borderRadius: BorderRadius.zero,
                          icon: const Icon(
                            Icons.arrow_drop_down,
                            size: 16,
                            color: TallyPalette.navyHeader,
                          ),
                          style: const TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w900,
                            color: TallyPalette.navyHeader,
                          ),
                          items: const [
                            DropdownMenuItem(
                              value: OrderCatalogService.purva,
                              child: Text('Purva Enterprises'),
                            ),
                            DropdownMenuItem(
                              value: OrderCatalogService.manas,
                              child: Text('Manas Sales'),
                            ),
                          ],
                          onChanged: (val) {
                            if (val != null) {
                              _setActiveFirm(val);
                              provider.setFilterBusiness(val);
                            }
                          },
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
            actions: [
              if (provider.currentUser?.isSuperAdmin == true)
                TextButton.icon(
                  onPressed: () => BackupRestoreScreen.open(context),
                  icon: const Icon(Icons.backup_outlined, color: Colors.white, size: 17),
                  label: const Text('Backup / Restore', style: TextStyle(color: Colors.white, fontSize: 11)),
                ),
              if (MediaQuery.sizeOf(context).width >= 1120) ...[
                Padding(
                  padding: const EdgeInsets.only(right: 5),
                  child: FilledButton.icon(
                    key: const ValueKey('erp_quick_manual_sales_btn'),
                    onPressed: _openManualSalesKeyboard,
                    icon: const Icon(Icons.add_rounded, size: 14),
                    label: const Text(
                      'Manual Sales Bill',
                      style: TextStyle(fontSize: 11.5),
                    ),
                    style: FilledButton.styleFrom(
                      backgroundColor: TallyPalette.focusGold,
                      foregroundColor: TallyPalette.navyHeader,
                      visualDensity: VisualDensity.compact,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(2),
                        side: const BorderSide(color: Color(0xFF0E2F5A)),
                      ),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 9,
                        vertical: 5,
                      ),
                      textStyle: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(right: 5),
                  child: OutlinedButton.icon(
                    onPressed: _openPurchaseModeChooser,
                    icon: const Icon(Icons.add_shopping_cart_rounded, size: 14),
                    label: const Text(
                      'Purchase / Excel',
                      style: TextStyle(fontSize: 11.5),
                    ),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.white,
                      side: const BorderSide(color: Color(0xFF7FA8D9)),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(2),
                      ),
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 5,
                      ),
                      textStyle: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                ),
              ],
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 3),
                child: Center(child: OutletLanguageToggleButton()),
              ),
              if (MediaQuery.sizeOf(context).width >= 600)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 2),
                  child: Center(
                    child: ValueListenableBuilder<double>(
                      valueListenable: ErpDisplayScaleService().scaleNotifier,
                      builder: (context, uiScale, _) {
                        final pct = (uiScale * 100).round();
                        return PopupMenuButton<double>(
                          key: const ValueKey('erp_zoom_scale_btn'),
                          tooltip:
                              'Display Zoom / Scale (Ctrl + - / + / 0)',
                          color: Colors.white,
                          onSelected: (v) =>
                              ErpDisplayScaleService().setScale(v),
                          itemBuilder: (_) => [
                            for (final p in ErpDisplayScaleService.presets)
                              PopupMenuItem<double>(
                                value: p,
                                height: 32,
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      (p - uiScale).abs() < 0.01
                                          ? Icons.check_circle_rounded
                                          : Icons.zoom_in_outlined,
                                      size: 15,
                                      color: (p - uiScale).abs() < 0.01
                                          ? const Color(0xFF0F766E)
                                          : const Color(0xFF64748B),
                                    ),
                                    const SizedBox(width: 8),
                                    Text(
                                      '${(p * 100).round()}%${(p - ErpDisplayScaleService.platformDefaultScale).abs() < 0.01 ? " (Default)" : (p == 1.0 ? " (Native)" : "")}',
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: (p - uiScale).abs() < 0.01
                                            ? FontWeight.w800
                                            : FontWeight.w600,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                          ],
                          child: Container(
                            height: 24,
                            padding: const EdgeInsets.symmetric(horizontal: 6),
                            decoration: BoxDecoration(
                              color: const Color(0xFF174480),
                              borderRadius: BorderRadius.circular(2),
                              border: Border.all(
                                color: const Color(0xFF7FA8D9),
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(
                                  Icons.zoom_out_map_rounded,
                                  size: 13,
                                  color: TallyPalette.focusGold,
                                ),
                                const SizedBox(width: 4),
                                Text(
                                  '$pct%',
                                  style: const TextStyle(
                                    fontSize: 10.5,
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
                  ),
                ),
              if (MediaQuery.sizeOf(context).width >= 600)
                IconButton(
                  key: const ValueKey('erp_expand_billing_btn'),
                  tooltip: 'Full Billing View (F12)',
                  visualDensity: VisualDensity.compact,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(
                    minWidth: 30,
                    minHeight: 30,
                  ),
                  icon: const Icon(Icons.fullscreen_rounded, size: 19),
                  onPressed: () =>
                      setState(() => _focusBillingMode = !_focusBillingMode),
                ),
              if (widget.onOpenOverview != null)
                IconButton(
                  tooltip: 'Collection Overview',
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.analytics_outlined, size: 18),
                  onPressed: widget.onOpenOverview,
                ),
              if (user?.canAssignRoutes == true)
                IconButton(
                  key: const ValueKey('erp_assign_routes_btn'),
                  tooltip: 'Assign Routes to Staff',
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.alt_route_rounded, size: 18),
                  onPressed: () => AssignRoutesDialog.show(context),
                ),
              IconButton(
                tooltip: 'Accounting XML / Stock Sync',
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.sync_alt_rounded, size: 18),
                onPressed: () => TallySyncDialog.show(context),
              ),
              IconButton(
                tooltip: 'Sync Cloud Now',
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.cloud_sync_outlined, size: 18),
                onPressed: () => provider.syncAllWithCloud(notify: true),
              ),
              if (widget.isEmbedded)
                IconButton(
                  key: const ValueKey('erp_sign_out_btn'),
                  tooltip: 'Sign Out',
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.logout_rounded, size: 18),
                  onPressed: () => auth.logout(),
                ),
              const SizedBox(width: 2),
            ],
            bottom: PreferredSize(
              preferredSize: const Size.fromHeight(47),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _buildTallyAppMenuStrip(),
                  Container(
                    height: 28,
                    decoration: const BoxDecoration(
                      color: TallyPalette.listPanelBg,
                      border: Border(
                        top: BorderSide(color: Color(0xFF163E75)),
                        bottom: BorderSide(color: Color(0xFF163E75)),
                      ),
                    ),
                    child: TabBar(
                      controller: _tabController,
                      isScrollable: true,
                      tabAlignment: TabAlignment.start,
                      labelPadding: const EdgeInsets.symmetric(horizontal: 9),
                      labelColor: TallyPalette.textDark,
                      unselectedLabelColor: const Color(0xFF1E3A5F),
                      indicator: const BoxDecoration(
                        color: TallyPalette.focusGold,
                      ),
                      indicatorSize: TabBarIndicatorSize.tab,
                      dividerColor: Colors.transparent,
                      labelStyle: const TextStyle(
                        fontWeight: FontWeight.w900,
                        fontSize: 11,
                      ),
                      unselectedLabelStyle: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 11,
                      ),
                      tabs: [
                        Tab(text: 'Sales Billing ($salesCount)'),
                        Tab(text: 'Purchase ($purchaseCount)'),
                        Tab(text: pendingIssueCount > 0 ? 'Status ($pendingIssueCount Issues)' : 'Status'),
                        Tab(text: readyForDispatchCount > 0
                          ? 'Delivery Dispatch ($readyForDispatchCount Ready)'
                          : 'Delivery Dispatch ($activeDispatchCount Active)'),
                        const Tab(text: 'Delivery Process'),
                        const Tab(text: 'Receipt Collection'),
                        const Tab(text: 'Day Book (F10)'),
                        const Tab(text: 'Stock & Catalog'),
                        const Tab(text: 'Accounting & Reports'),
                        const Tab(text: 'Debit / Credit Note'),
                        const Tab(text: 'Purchase Order (PO)'),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          body: Column(
            children: [
              if (_tabController.index == 0 &&
                  _salesMode == _SalesSubMode.orderToBill)
                _buildTallyKpiStrip(
                  bookedCount: bookedCount,
                  totalSalesVal: totalSalesVal,
                  salesCount: salesCount,
                  totalPurchaseVal: totalPurchaseVal,
                  purchaseCount: purchaseCount,
                  readyForDispatchCount: readyForDispatchCount,
                  activeDispatchCount: activeDispatchCount,
                  totalPendingCol: totalPendingCol,
                ),
              Expanded(
                child: TabBarView(
                  controller: _tabController,
                  physics: const NeverScrollableScrollPhysics(),
                  children: [
                    _KeepAliveTabSlot(
                      tabController: _tabController,
                      tabIndex: 0,
                      builder: (_) => _buildSalesBillingWorkspace(
                        provider,
                        bookedCount,
                        salesCount,
                      ),
                    ),
                    _KeepAliveTabSlot(
                      tabController: _tabController,
                      tabIndex: 1,
                      builder: (_) => ErpPurchaseBillPanel(
                        firmNotifier: _activeFirmNotifier,
                        editBillNotifier: _purchaseEditNotifier,
                        focusTriggerNotifier: _purchaseFocusNotifier,
                        modeTriggerNotifier: _purchaseModeNotifier,
                        isExpandedBilling: _focusBillingMode,
                        onToggleExpandBilling: () => setState(
                          () => _focusBillingMode = !_focusBillingMode,
                        ),
                      ),
                    ),
                    _KeepAliveTabSlot(
                      tabController: _tabController,
                      tabIndex: 2,
                      builder: (_) => ErpDeliveryStatusPanel(
                        firmNotifier: _activeFirmNotifier,
                        onEdit: _openSalesBillEditDialog,
                        onCancel: (bill) => _confirmCancelSingleSalesBill(provider, bill),
                        onDelete: (bill) => _confirmDeleteSingleSalesBill(provider, bill),
                        onSendToTally: _sendSalesRegisterToTally,
                      ),
                    ),
                    _KeepAliveTabSlot(
                      tabController: _tabController,
                      tabIndex: 3,
                      builder: (_) => ErpDeliveryDispatchPanel(firmNotifier: _activeFirmNotifier),
                    ),
                    _KeepAliveTabSlot(
                      tabController: _tabController,
                      tabIndex: 4,
                      builder: (_) => ErpDeliveryProcessPanel(
                        firmNotifier: _activeFirmNotifier,
                        onSwitchToAssign: () => _tabController.animateTo(3),
                      ),
                    ),
                    _KeepAliveTabSlot(
                      tabController: _tabController,
                      tabIndex: 5,
                      builder: (_) => ErpReceiptCollectionPanel(
                        firmNotifier: _activeFirmNotifier,
                        modeTriggerNotifier: _receiptModeNotifier,
                      ),
                    ),
                    _KeepAliveTabSlot(
                      tabController: _tabController,
                      tabIndex: 6,
                      builder: (_) => TallyDayBookPanel(
                        firmNotifier: _activeFirmNotifier,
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
                    _KeepAliveTabSlot(
                      tabController: _tabController,
                      tabIndex: 7,
                      builder: (_) => _buildStockMasterTab(provider),
                    ),
                    _KeepAliveTabSlot(
                      tabController: _tabController,
                      tabIndex: 8,
                      builder: (_) => Padding(
                        padding: const EdgeInsets.all(14),
                        child: ErpAccountingPanel(
                          firmNotifier: _activeFirmNotifier,
                        ),
                      ),
                    ),
                    _KeepAliveTabSlot(
                      tabController: _tabController,
                      tabIndex: 9,
                      builder: (_) => ErpDebitCreditNotePanel(
                        firmNotifier: _activeFirmNotifier,
                        typeTriggerNotifier: _noteTypeNotifier,
                      ),
                    ),
                    _KeepAliveTabSlot(
                      tabController: _tabController,
                      tabIndex: 10,
                      builder: (_) => ErpPurchaseOrderPanel(
                        firmNotifier: _activeFirmNotifier,
                      ),
                    ),
                  ].indexed.map((entry) => TickerMode(
                    enabled: entry.$1 == _tabController.index,
                    child: ExcludeFocus(
                      excluding: entry.$1 != _tabController.index,
                      child: entry.$2,
                    ),
                  )).toList(),
                ),
              ),
            ],
          ),
          bottomNavigationBar: _buildTallyGatewayBar(),
        ),
      ),
    );
  }

  Widget _buildTallyAppMenuStrip() {
    final menuStyle = TextStyle(
      fontSize: 10,
      fontWeight: FontWeight.w700,
      color: Colors.white.withValues(alpha: 0.94),
    );
    return Container(
      height: 19,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: const BoxDecoration(
        color: Color(0xFF2B6EB5),
        border: Border(bottom: BorderSide(color: Color(0xFF163E75))),
      ),
      child: Row(
        children: [
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  _TallyTopMenuItem(
                    keyCode: 'K',
                    label: 'Company',
                    textStyle: menuStyle,
                    onTap: () => FirmInfoDialog.show(context),
                  ),
                  _TallyTopMenuItem(
                    keyCode: 'Y',
                    label: 'Data',
                    textStyle: menuStyle,
                    onTap: () =>
                        TallySyncDialog.show(context, initialFirm: _activeFirm),
                  ),
                  _TallyTopMenuItem(
                    keyCode: 'O',
                    label: 'Import',
                    textStyle: menuStyle,
                    onTap: () => TallySyncDialog.show(
                      context,
                      initialTabIndex: 1,
                      initialFirm: _activeFirm,
                    ),
                  ),
                  _TallyTopMenuItem(
                    keyCode: 'E',
                    label: 'Export',
                    textStyle: menuStyle,
                    onTap: () =>
                        TallySyncDialog.show(context, initialFirm: _activeFirm),
                  ),
                ],
              ),
            ),
          ),
          _TallyTopMenuItem(
            keyCode: 'F1',
            label: 'Help · Ctrl+K Actions',
            textStyle: menuStyle,
            onTap: _showTallyShortcutHelp,
          ),
        ],
      ),
    );
  }

  void _showTallyShortcutHelp() {
    showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(2),
          side: const BorderSide(color: TallyPalette.navyHeader),
        ),
        child: SizedBox(
          width: 430,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                color: TallyPalette.navyHeader,
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                child: const Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Keyboard Shortcuts',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w900,
                          color: TallyPalette.focusGold,
                        ),
                      ),
                    ),
                    Text(
                      'Esc to close',
                      style: TextStyle(fontSize: 10, color: Color(0xFFBBD7F0)),
                    ),
                  ],
                ),
              ),
              Flexible(child: SingleChildScrollView(child: Container(
                color: TallyPalette.paperBg,
                padding: const EdgeInsets.all(12),
                child: const Column(
                  children: [
                    _TallyShortcutRow('Ctrl+K', 'Find an action / field on this screen'),
                    _TallyShortcutRow('Ctrl+F', 'Search / choose a search field'),
                    _TallyShortcutRow('Ctrl+S', 'Save / Accept current entry'),
                    _TallyShortcutRow('Ctrl+P / P', 'Print / Preview (P outside typing)'),
                    _TallyShortcutRow('Ctrl+N', 'New / Add entry'),
                    _TallyShortcutRow('Ctrl+E', 'Export / choose export format'),
                    _TallyShortcutRow('Tab / Shift+Tab', 'Next / previous control'),
                    _TallyShortcutRow('Enter / Space', 'Activate focused control'),
                    _TallyShortcutRow(
                      'F8',
                      'Sales Billing / Manual Sales Bill',
                    ),
                    _TallyShortcutRow('F9', 'Purchase Billing'),
                    _TallyShortcutRow('F4', 'Delivery Dispatch'),
                    _TallyShortcutRow('F3', 'Delivery Process'),
                    _TallyShortcutRow('F6', 'Receipt Collection'),
                    _TallyShortcutRow('F10', 'Day Book'),
                    _TallyShortcutRow('F5', 'Stock & Catalog'),
                    _TallyShortcutRow('F7', 'Accounting & Reports'),
                    _TallyShortcutRow('Alt+F5', 'Debit Note (Purchase Return)'),
                    _TallyShortcutRow('Alt+F6', 'Credit Note (Sales Return)'),
                    _TallyShortcutRow('Alt+F9', 'Purchase Order (Auto PO)'),
                    _TallyShortcutRow('F2', 'Change Date'),
                    _TallyShortcutRow('Alt+4', 'Item-wise Sales Register'),
                    _TallyShortcutRow('Alt+P', 'Create Party / Ledger'),
                    _TallyShortcutRow('Alt+I', 'Add Stock Item'),
                    _TallyShortcutRow('Alt+S', 'Stock List'),
                    _TallyShortcutRow('Esc', 'Close dialog / Go back'),
                  ],
                ),
              ))),
            ],
          ),
        ),
      ),
    );
  }

  String get _financialYearLabel {
    final now = DateTime.now();
    final start = now.month >= 4 ? now.year : now.year - 1;
    return '$start-${(start + 1) % 100}';
  }

  Widget _buildTallyGatewayBar() {
    final provider = context.watch<CollectionProvider>();
    final pendingSyncs = provider.pendingCloudWriteCount;
    final activeIdx = _tabController.index;
    Widget key(
      String code,
      String label, {
      bool active = false,
      VoidCallback? onTap,
      Key? buttonKey,
    }) {
      return _TallyGatewayKey(
        keyLabel: code,
        actionLabel: label,
        isActive: active,
        buttonKey: buttonKey,
        onTap: onTap,
      );
    }

    return Container(
      decoration: const BoxDecoration(
        color: TallyPalette.fKeyPanelBg,
        border: Border(
          top: BorderSide(color: TallyPalette.navyHeader, width: 1.4),
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (!_focusBillingMode)
            SizedBox(
              height: 25,
              child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: Row(
                children: [
                  const Text(
                    'GATEWAY:',
                    style: TextStyle(
                      fontSize: 9,
                      fontWeight: FontWeight.w900,
                      color: TallyPalette.navyHeader,
                      letterSpacing: 0.7,
                    ),
                  ),
                  const SizedBox(width: 7),
                  key(
                    'Alt+P',
                    'Party / Ledger',
                    buttonKey: const ValueKey('erp_add_party_btn'),
                    onTap: () => AddPartyDialog.show(
                      context,
                      initialFirm: _activeFirm,
                      initialType: _tabController.index == 1
                          ? PartyCreationType.purchaseSupplier
                          : PartyCreationType.salesOutlet,
                      allowTypeSwitch: true,
                    ),
                  ),
                  key(
                    'Alt+I',
                    'Add Item',
                    buttonKey: const ValueKey('erp_add_item_btn'),
                    onTap: () async {
                      await showDialog<CatalogProduct>(
                        context: context,
                        builder: (_) => AddProductDialog(
                          initialFirm: _activeFirm,
                          enableSchemeAndStock: true,
                        ),
                      );
                      if (mounted) setState(() {});
                    },
                  ),
                  const _TallyGatewayDivider(),
                  key(
                    'F8',
                    'Sales',
                    active: activeIdx == 0,
                    onTap: _openSalesMenuInline,
                  ),
                  key(
                    'F9',
                    'Purchase',
                    active: activeIdx == 1,
                    onTap: _openPurchaseModeChooser,
                  ),
                  key(
                    'F4',
                    'Dispatch',
                    active: activeIdx == 3,
                    onTap: () => _tabController.animateTo(3),
                  ),
                  key(
                    'F3',
                    'Process',
                    active: activeIdx == 4,
                    onTap: () => _tabController.animateTo(4),
                  ),
                  key(
                    'F6',
                    'Receipt',
                    active: activeIdx == 5,
                    onTap: _openReceiptModeChooser,
                  ),
                  key(
                    'F10',
                    'Day Book',
                    active: activeIdx == 6,
                    onTap: () => _tabController.animateTo(6),
                  ),
                  key(
                    'F5',
                    'Stock',
                    active: activeIdx == 7,
                    onTap: () => _tabController.animateTo(7),
                  ),
                  key(
                    'Alt+F5',
                    'Debit Note',
                    active: activeIdx == 9,
                    onTap: () => _openNoteVoucher(isDebit: true),
                  ),
                  key(
                    'Alt+F6',
                    'Credit Note',
                    active: activeIdx == 9,
                    onTap: () => _openNoteVoucher(isDebit: false),
                  ),
                  key(
                    'Alt+F9',
                    'PO',
                    active: activeIdx == 10,
                    onTap: () => _tabController.animateTo(10),
                  ),
                  key('F2', 'Date', onTap: _pickTallyGlobalDate),
                  key(
                    'F7',
                    'Accounting',
                    active: activeIdx == 8,
                    onTap: () {
                      _tabController.animateTo(8);
                    },
                  ),
                  key(
                    'Alt+K',
                    'Settings',
                    buttonKey: const ValueKey('erp_settings_btn'),
                    onTap: () => ErpSettingsScreen.open(context),
                  ),
                ],
              ),
            ),
            ),
          Container(
            height: 17,
            color: TallyPalette.navyHeader,
            padding: const EdgeInsets.symmetric(horizontal: 9),
            child: Row(
              children: [
                if (_focusBillingMode) ...[
                  InkWell(
                    key: const ValueKey('erp_exit_full_billing_chip'),
                    onTap: () => setState(() => _focusBillingMode = false),
                    child: Container(
                      margin: const EdgeInsets.only(right: 8),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 1,
                      ),
                      decoration: BoxDecoration(
                        color: TallyPalette.focusGold,
                        borderRadius: BorderRadius.circular(2),
                      ),
                      child: const Text(
                        'Exit Full View (F12)',
                        style: TextStyle(
                          fontSize: 9,
                          fontWeight: FontWeight.w900,
                          color: TallyPalette.navyHeader,
                        ),
                      ),
                    ),
                  ),
                ],
                Expanded(
                  child: Text(
                    '$_activeFirm • Financial Year $_financialYearLabel',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 9,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFFDDEAF7),
                      letterSpacing: 0.2,
                    ),
                  ),
                ),
                InkWell(
                  key: const ValueKey('erp_offline_status_chip'),
                  onTap: () => OfflineStorageBackupDialog.show(context),
                  child: ValueListenableBuilder<bool>(
                    valueListenable: SupabaseService().cloudOnlineNotifier,
                    builder: (context, isOnline, _) {
                      final dotColor = (isOnline && pendingSyncs == 0)
                          ? const Color(0xFF4ADE80)
                          : const Color(0xFFFBBF24);
                      final statusText = pendingSyncs > 0
                          ? 'Saved Offline ($pendingSyncs pending)'
                          : (isOnline
                                ? 'Saved Offline • Online'
                                : 'Offline • Saved Locally');
                      return Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 6,
                              height: 6,
                              decoration: BoxDecoration(
                                color: dotColor,
                                shape: BoxShape.circle,
                              ),
                            ),
                            const SizedBox(width: 4),
                            Text(
                              statusText,
                              style: const TextStyle(
                                fontSize: 9,
                                fontWeight: FontWeight.w700,
                                color: Color(0xFFE2E8F0),
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
                if (MediaQuery.sizeOf(context).width >= 480) ...[
                  const SizedBox(width: 6),
                  Text(
                    () {
                      final activeDate =
                          provider.effectiveVoucherDateForFirm(_activeFirm);
                      final isLocked =
                          provider.minWorkingDateForFirm(_activeFirm) != null;
                      final label =
                          DateFormat('EEE, d MMM yyyy').format(activeDate);
                      return isLocked ? '$label (Locked)' : label;
                    }(),
                    style: const TextStyle(
                      fontSize: 9,
                      fontWeight: FontWeight.w700,
                      color: TallyPalette.focusGold,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTallyKpiStrip({
    required int bookedCount,
    required double totalSalesVal,
    required int salesCount,
    required double totalPurchaseVal,
    required int purchaseCount,
    required int readyForDispatchCount,
    required int activeDispatchCount,
    required double totalPendingCol,
  }) {
    return Container(
      margin: const EdgeInsets.fromLTRB(6, 5, 6, 0),
      decoration: BoxDecoration(
        color: TallyPalette.paperBg,
        border: Border.all(color: TallyPalette.navyHeader, width: 0.9),
        borderRadius: BorderRadius.circular(2),
      ),
      clipBehavior: Clip.antiAlias,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            _KpiChipTile(
              icon: Icons.pending_actions_rounded,
              color: TallyPalette.navyHeader,
              label: 'Booked Orders',
              value: '$bookedCount Pending',
              onTap: () {
                _tabController.animateTo(0);
                setState(() => _salesMode = _SalesSubMode.orderToBill);
              },
            ),
            _KpiChipTile(
              icon: Icons.receipt_long_rounded,
              color: const Color(0xFF15803D),
              label: 'Sales Register',
              value: '${CurrencyFormatter.format(totalSalesVal)} ($salesCount)',
              onTap: () {
                _tabController.animateTo(0);
                setState(() => _salesMode = _SalesSubMode.register);
              },
            ),
            _KpiChipTile(
              icon: Icons.inventory_rounded,
              color: const Color(0xFF0F766E),
              label: 'Purchase Inward',
              value:
                  '${CurrencyFormatter.format(totalPurchaseVal)} ($purchaseCount)',
              onTap: () => _tabController.animateTo(1),
            ),
            _KpiChipTile(
              icon: Icons.local_shipping_rounded,
              color: const Color(0xFF1D4ED8),
              label: 'Ready for Dispatch',
              value: '$readyForDispatchCount Ready • $activeDispatchCount Out',
              onTap: () => _tabController.animateTo(3),
            ),
            _KpiChipTile(
              icon: Icons.account_balance_wallet_outlined,
              color: const Color(0xFFB45309),
              label: 'Pending Collection',
              value: CurrencyFormatter.format(totalPendingCol),
              onTap: () => _tabController.animateTo(5),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSalesBillingWorkspace(
    CollectionProvider provider,
    int bookedCount,
    int salesRegisterCount,
  ) {
    salesRegisterCount = provider.salesBills.where((b) => b.firm == _activeFirm && !provider.isSalesBillDelivered(b)).length;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.digit1, alt: true): () =>
            setState(() => _salesMode = _SalesSubMode.orderToBill),
        const SingleActivator(LogicalKeyboardKey.digit2, alt: true):
            _openManualSalesKeyboard,
        const SingleActivator(LogicalKeyboardKey.digit3, alt: true): () =>
            setState(() => _salesMode = _SalesSubMode.register),
        const SingleActivator(LogicalKeyboardKey.digit4, alt: true): () =>
            setState(() => _salesMode = _SalesSubMode.itemWise),
      },
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          4,
          _focusBillingMode && _salesMode == _SalesSubMode.manualBill ? 2 : 2,
          4,
          2,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!(_focusBillingMode && _salesMode == _SalesSubMode.manualBill)) ...[
              _buildTallySalesModeBar(bookedCount, salesRegisterCount),
              const SizedBox(height: 2),
            ],
            Expanded(
              child: switch (_salesMode) {
                _SalesSubMode.menu => _SalesInlineMenuChooser(
                  bookedCount: bookedCount,
                  registerCount: salesRegisterCount,
                  onPickNewBill: _openManualSalesKeyboard,
                  onPickRegister: () =>
                      setState(() => _salesMode = _SalesSubMode.register),
                  onPickOrderToBill: () =>
                      setState(() => _salesMode = _SalesSubMode.orderToBill),
                ),
                _SalesSubMode.orderToBill => _buildOrdersToBillingTab(provider),
                _SalesSubMode.manualBill => ErpSalesInvoiceBuilder(
                  onClose: () => setState(() => _salesMode = _SalesSubMode.menu),
                  firmNotifier: _activeFirmNotifier,
                  focusTriggerNotifier: _salesFocusNotifier,
                  isExpandedBilling: _focusBillingMode,
                  onToggleExpandBilling: () =>
                      setState(() => _focusBillingMode = !_focusBillingMode),
                ),
                _SalesSubMode.register => _buildSalesRegisterTab(provider),
                _SalesSubMode.itemWise => _buildItemWiseSalesTab(provider),
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTallySalesModeBar(int bookedCount, int registerCount) {
    void switchMode(_SalesSubMode mode) {
      setState(() => _salesMode = mode);
      if (mode == _SalesSubMode.manualBill) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _salesFocusNotifier.value++;
        });
      }
    }

    return Container(
      decoration: BoxDecoration(
        color: TallyPalette.listPanelBg,
        border: Border.all(color: TallyPalette.navyHeader, width: 0.9),
        borderRadius: BorderRadius.circular(2),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            const Text(
              'F8: SALES BILLING',
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w900,
                color: TallyPalette.navyHeader,
                letterSpacing: 0.4,
              ),
            ),
            const SizedBox(width: 10),
            _TallyModeButton(
              icon: Icons.sync_alt_rounded,
              label: 'Order → Bill ($bookedCount)',
              hint: 'Alt+1',
              isActive: _salesMode == _SalesSubMode.orderToBill,
              onTap: () => switchMode(_SalesSubMode.orderToBill),
            ),
            const SizedBox(width: 4),
            _TallyModeButton(
              icon: Icons.edit_note_rounded,
              label: 'Manual Sales Bill',
              hint: 'Alt+2',
              isActive: _salesMode == _SalesSubMode.manualBill,
              onTap: () => switchMode(_SalesSubMode.manualBill),
            ),
            const SizedBox(width: 4),
            _TallyModeButton(
              icon: Icons.list_alt_rounded,
              label: 'Register ($registerCount)',
              hint: 'Alt+3',
              isActive: _salesMode == _SalesSubMode.register,
              onTap: () => switchMode(_SalesSubMode.register),
            ),
            const SizedBox(width: 4),
            _TallyModeButton(
              icon: Icons.inventory_2_outlined,
              label: 'Item-wise Sales',
              hint: 'Alt+4',
              isActive: _salesMode == _SalesSubMode.itemWise,
              onTap: () => switchMode(_SalesSubMode.itemWise),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _openLoadSheetForSelectedBills(
    List<SalesBillModel> bills,
  ) async {
    final activeBills = bills
        .where((b) => b.status.trim().toLowerCase() != 'cancelled')
        .toList();
    if (activeBills.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Select at least 1 active bill for the Load Sheet.'),
        ),
      );
      return;
    }
    final res = await ErpOrderBillingSheetDialog.show(
      context,
      firmName: _activeFirm,
      bills: activeBills,
      initialStep: 0,
      titleOverride: 'LOAD SHEET & BILL ADJUSTMENT  •  ${_activeFirm.toUpperCase()}',
    );
    if (res == null || !mounted) return;
    final billsForSheet = res.updatedBills.isNotEmpty
        ? res.updatedBills
        : activeBills;
    final routes = billsForSheet
        .map((b) => MarathiSearchHelper.toEnglishDisplay(b.routeName).trim())
        .where((r) => r.isNotEmpty)
        .toSet()
        .join(', ');
    final lsCfg = context.read<CollectionProvider>().erpSettings.loadSheet;
    if (res.printLoadSheetNow) {
      await LoadSheetPdfService.previewOrPrintLoadSheet(
        context,
        firmName: _activeFirm,
        bills: billsForSheet,
        includeItemSheet: res.includeItemSheet,
        includeBillingSheet: res.includeBillingSheet,
        routeLabel: routes.isEmpty ? null : routes,
        settingsOverride: lsCfg,
      );
    } else if (res.shareLoadSheetNow) {
      await LoadSheetPdfService.shareLoadSheetPdf(
        context,
        firmName: _activeFirm,
        bills: billsForSheet,
        includeItemSheet: res.includeItemSheet,
        includeBillingSheet: res.includeBillingSheet,
        routeLabel: routes.isEmpty ? null : routes,
        settingsOverride: lsCfg,
      );
    }
  }

  Future<void> _openSfaOrderWorkflow(
    List<SalesOrderModel> targetOrders, {
    required int initialStep,
    String? titleOverride,
    bool stockAllocationMode = false,
  }) async {
    final messenger = ScaffoldMessenger.of(context);
    final res = await ErpOrderBillingSheetDialog.show(
      context,
      firmName: _activeFirm,
      orders: targetOrders,
      initialStep: initialStep,
      titleOverride: titleOverride,
      stockAllocationMode: stockAllocationMode,
    );
    if (res == null || !mounted) return;
    if (res.generatedBills.isNotEmpty) {
      setState(() => _selectedOrderIds.clear());
      final genBills = res.generatedBills;
      messenger.clearSnackBars();
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            'Converted ${genBills.length} order(s) to Sales Bills & updated stock!',
          ),
          backgroundColor: const Color(0xFF15803D),
          duration: const Duration(seconds: 4),
          persist: false,
          showCloseIcon: true,
          closeIconColor: Colors.white,
          action: SnackBarAction(
            label: 'Load Sheet PDF',
            textColor: Colors.white,
            onPressed: () {
              if (mounted) {
                _openLoadSheetForSelectedBills(genBills);
              }
            },
          ),
        ),
      );
    } else if (res.updatedOrders.isNotEmpty) {
      setState(() {});
      messenger.clearSnackBars();
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            'Load Sheet generated for ${res.updatedOrders.length} order(s).',
          ),
          backgroundColor: const Color(0xFF1E3A5F),
          duration: const Duration(seconds: 2),
          showCloseIcon: true,
          closeIconColor: Colors.white,
        ),
      );
      final routes = res.updatedOrders
          .map((o) => MarathiSearchHelper.toEnglishDisplay(o.routeName).trim())
          .where((r) => r.isNotEmpty)
          .toSet()
          .join(', ');
      final lsCfg = context.read<CollectionProvider>().erpSettings.loadSheet;
      if (res.printLoadSheetNow) {
        await LoadSheetPdfService.previewOrPrintLoadSheet(
          context,
          firmName: _activeFirm,
          orders: res.updatedOrders,
          includeItemSheet: res.includeItemSheet,
          includeBillingSheet: res.includeBillingSheet,
          routeLabel: routes.isEmpty ? null : routes,
          settingsOverride: lsCfg,
        );
      } else if (res.shareLoadSheetNow) {
        await LoadSheetPdfService.shareLoadSheetPdf(
          context,
          firmName: _activeFirm,
          orders: res.updatedOrders,
          includeItemSheet: res.includeItemSheet,
          includeBillingSheet: res.includeBillingSheet,
          routeLabel: routes.isEmpty ? null : routes,
          settingsOverride: lsCfg,
        );
      }
    }
  }

  Widget _buildOrdersToBillingTab(CollectionProvider provider) {
    final now = DateTime.now();
    final firmOrders = provider.salesOrders
        .where((o) => !o.isNoOrder && o.firm == _activeFirm)
        .toList();

    // Populate Salesman dropdown from salesmen who took orders today
    // (or on the picked date when filtering a specific day).
    final salesmanRefDate = _ordersAllDates ? now : _orderDate;
    final salesmanMap = <String, ({String label, int count})>{};
    var salesmanOrderTotal = 0;
    for (final o in firmOrders) {
      if (!_isSameDay(o.orderDate, salesmanRefDate)) continue;
      if (_ordersStatus != 'Cancelled' &&
          _ordersStatus != 'ALL' &&
          o.isCancelled) {
        continue;
      }
      final rawName = provider.formatBillingDisplay(o.salesmanName).trim();
      final label = rawName.isEmpty ? 'Salesman' : rawName;
      final key = label.toLowerCase();
      salesmanOrderTotal++;
      final prev = salesmanMap[key];
      salesmanMap[key] = prev == null
          ? (label: label, count: 1)
          : (label: prev.label, count: prev.count + 1);
    }
    final salesmanEntries = salesmanMap.entries.toList()
      ..sort(
        (a, b) =>
            a.value.label.toLowerCase().compareTo(b.value.label.toLowerCase()),
      );
    final activeSalesmanKey =
        (_selectedOrderSalesmanKey != null &&
            salesmanMap.containsKey(_selectedOrderSalesmanKey))
        ? _selectedOrderSalesmanKey
        : null;

    final orderQuery = MarathiSearchHelper.prepareQuery(_orderSearch);
    final orders = firmOrders.where((o) {
      if (!_ordersAllDates && !_isSameDay(o.orderDate, _orderDate)) {
        return false;
      }
      if (_ordersStatus == 'Cancelled') {
        if (!o.isCancelled) return false;
      } else if (_ordersStatus != 'ALL' && o.status != _ordersStatus) {
        return false;
      }
      if (activeSalesmanKey != null) {
        final rawName = provider.formatBillingDisplay(o.salesmanName).trim();
        final nameKey = (rawName.isEmpty ? 'Salesman' : rawName).toLowerCase();
        if (nameKey != activeSalesmanKey) return false;
      }
      if (_orderSearch.trim().isNotEmpty) {
        return orderQuery.matchesFields([
          o.shopName,
          provider.formatBillingDisplay(o.shopName),
          o.orderNumber,
          o.routeName,
          provider.formatBillingDisplay(o.routeName),
          o.salesmanName,
          provider.formatBillingDisplay(o.salesmanName),
        ]);
      }
      return true;
    }).toList();

    final selectedOrders = orders
        .where(
          (o) =>
              _selectedOrderIds.contains(o.id) &&
              o.status != 'Billed' &&
              !o.isCancelled,
        )
        .toList();

    Future<void> confirmAndCancelOrders(List<SalesOrderModel> targets) async {
      final cancellable = targets
          .where((o) => o.status != 'Billed' && !o.isCancelled)
          .toList();
      if (cancellable.isEmpty) return;

      final actor =
          context.read<AuthProvider>().currentUser?.plainName ?? 'Office ERP';
      final isSingle = cancellable.length == 1;
      final single = cancellable.first;
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dlgCtx) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
          title: Text(
            isSingle
                ? 'Cancel Order #${single.orderNumber}?'
                : 'Cancel ${cancellable.length} Selected Orders?',
            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
          ),
          content: Text(
            isSingle
                ? 'Cancel order #${single.orderNumber} for "${provider.formatBillingDisplay(single.shopName)}"?\n\nReserved stock will be released and the order will immediately show as Cancelled on the salesman\'s Orders screen.'
                : 'Cancel all ${cancellable.length} selected booked orders?\n\nReserved stock will be released and the salesman will see each order marked Cancelled.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dlgCtx, false),
              child: const Text('Keep Order'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFFB91C1C),
                foregroundColor: Colors.white,
              ),
              onPressed: () => Navigator.pop(dlgCtx, true),
              child: Text(isSingle ? 'Cancel Order' : 'Cancel Orders'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;

      var cancelledCount = 0;
      var paymentBlocked = 0;
      for (final ord in cancellable) {
        final res = await provider.cancelSalesOrder(
          ord.id,
          note: 'Cancelled by $actor',
        );
        if (res == SalesCancellationResult.cancelled ||
            res == SalesCancellationResult.alreadyCancelled) {
          cancelledCount++;
          _selectedOrderIds.remove(ord.id);
        } else if (res == SalesCancellationResult.paymentReceived) {
          paymentBlocked++;
        }
      }
      if (!mounted) return;
      setState(() {});
      final msg = paymentBlocked > 0
          ? 'Cancelled $cancelledCount order(s); $paymentBlocked skipped (payment already received).'
          : (isSingle
                ? 'Order #${single.orderNumber} cancelled (salesman notified).'
                : 'Cancelled $cancelledCount order(s) (salesman notified).');
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(msg),
          backgroundColor: paymentBlocked > 0
              ? const Color(0xFFD97706)
              : const Color(0xFFB91C1C),
        ),
      );
    }

    Future<void> confirmAndDeleteOrders(List<SalesOrderModel> targets) async {
      if (targets.isEmpty) return;
      final isSingle = targets.length == 1;
      final single = targets.first;
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dlgCtx) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
          title: Text(
            isSingle
                ? 'Delete Order #${single.orderNumber}?'
                : 'Delete ${targets.length} Selected Orders?',
            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
          ),
          content: Text(
            isSingle
                ? 'Permanently delete order #${single.orderNumber} for "${provider.formatBillingDisplay(single.shopName)}"?\n\nReserved stock (if any) will be released and the order will be removed from all devices.'
                : 'Permanently delete all ${targets.length} selected orders across synced devices?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dlgCtx, false),
              child: const Text('Keep Order'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFF991B1B),
              ),
              onPressed: () => Navigator.pop(dlgCtx, true),
              child: Text(isSingle ? 'Delete Order' : 'Delete Orders'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
      final targetIds = targets.map((o) => o.id).toList();
      final deletedCount = await provider.deleteSalesOrdersBulk(targetIds);
      if (!mounted) return;
      setState(() {
        _selectedOrderIds.removeAll(targetIds);
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            isSingle
                ? 'Order #${single.orderNumber} deleted.'
                : 'Deleted $deletedCount order(s).',
          ),
          backgroundColor: const Color(0xFF991B1B),
        ),
      );
    }

    final demandMap = <String, double>{};
    final stockMap = <String, double>{};
    final liveCatalogRateMap = <String, double?>{};
    final zeroItemsByOrderId = <String, int>{};
    final shortItemsByOrderId = <String, int>{};
    final staleRateOrderIds = <String>[];
    int zeroLineCount = 0;
    for (final ord in orders.where((o) => o.status == 'Booked')) {
      var zeroItems = 0;
      var shortItems = 0;
      var hasStaleRate = false;
      for (final it in ord.items) {
        final key = it.cartKey;
        final rateLookupKey = '${ord.firm}::$key';
        final bool needStock = !stockMap.containsKey(key);
        final bool needRate = !liveCatalogRateMap.containsKey(rateLookupKey);
        final resolvedTarget = (needStock || needRate)
            ? OrderCatalogService.resolveOrderItemTarget(it, firm: ord.firm)
            : null;
        final double stk;
        if (!needStock) {
          stk = stockMap[key]!;
        } else {
          final target = resolvedTarget!;
          stk = target.hasCatalogTarget && target.product != null
              ? OrderCatalogService.getLiveStock(
                  target.product!.id,
                  variantLabel: target.variant?.label ?? it.variantLabel,
                  includeOrderReservations: false,
                )
              : OrderCatalogService.getLegacyOrderStock(
                  it.productId,
                  variantLabel: it.variantLabel,
                );
          stockMap[key] = stk;
        }
        if (needRate) {
          final target = resolvedTarget!;
          double? liveRate;
          if (target.hasCatalogTarget) {
            final pricing = OrderCatalogService.getLivePricing(
              target.product?.id ?? it.productId,
              variantLabel: target.variant?.label ?? it.variantLabel,
            );
            final candidate = pricing.rate > 0
                ? pricing.rate
                : pricing.purchaseRate;
            if (candidate > 0) liveRate = candidate;
          }
          liveCatalogRateMap[rateLookupKey] = liveRate;
        }
        if (!hasStaleRate &&
            !ord.isNoOrder &&
            !it.isFreeGift &&
            !it.customRateLock &&
            it.gheeMarginPerKg <= 0) {
          final liveRate = liveCatalogRateMap[rateLookupKey];
          if (liveRate != null && (liveRate - it.rate).abs() > 0.005) {
            hasStaleRate = true;
          }
        }
        if (stk <= 0.0001) {
          zeroLineCount++;
          zeroItems++;
        } else if (it.totalUnits > stk) {
          shortItems++;
        }
        demandMap[key] = (demandMap[key] ?? 0.0) + it.totalUnits;
      }
      zeroItemsByOrderId[ord.id] = zeroItems;
      shortItemsByOrderId[ord.id] = shortItems;
      if (hasStaleRate) {
        staleRateOrderIds.add(ord.id);
      }
    }
    int shortageSkuCount = 0;
    demandMap.forEach((key, req) {
      final stk = stockMap[key] ?? 0.0;
      if (stk > 0 && req > stk) shortageSkuCount++;
    });

    Future<void> pickOrderDate() async {
      final picked = await showDatePicker(
        context: context,
        initialDate: _orderDate,
        firstDate: DateTime(2020),
        lastDate: DateTime(2035),
      );
      if (picked == null) return;
      setState(() {
        _ordersAllDates = false;
        _orderDate = picked;
      });
    }

    Future<void> convertSingleOrder(SalesOrderModel ord) async {
      final messenger = ScaffoldMessenger.of(context);
      final sb = await ErpSalesInvoiceEditorDialog.show(
        context,
        sourceOrder: ord,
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
    }

    final bookedInView = orders.where((o) => o.status == 'Booked').toList();
    final totalVisibleCases = orders.fold<int>(0, (s, o) => s + o.totalCases);
    final totalVisibleUnits = orders.fold<int>(
      0,
      (s, o) => s + o.totalLooseUnits,
    );
    final totalVisibleAmount = orders.fold<double>(
      0.0,
      (s, o) => s + o.totalAmount,
    );
    final selectedCases = selectedOrders.fold<int>(
      0,
      (s, o) => s + o.totalCases,
    );
    final selectedUnits = selectedOrders.fold<int>(
      0,
      (s, o) => s + o.totalLooseUnits,
    );
    final selectedAmount = selectedOrders.fold<double>(
      0.0,
      (s, o) => s + o.totalAmount,
    );

    return LayoutBuilder(
      builder: (context, outerConstraints) {
        final isWide = outerConstraints.maxWidth >= 980;
        final isTabular = outerConstraints.maxWidth >= 700;
        final isCompactScroll =
            outerConstraints.maxHeight < 480 || outerConstraints.maxWidth < 680;

        final headerBanner = Container(
          color: TallyPalette.subHeaderIce,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Wrap(
            spacing: 10,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            alignment: WrapAlignment.spaceBetween,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  const Text(
                    'List of Orders to Bill',
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w900,
                      color: TallyPalette.textDark,
                    ),
                  ),
                  _OrderMetricBadge(
                    label: '${orders.length} Orders',
                    tone: _TallyTagTone.info,
                  ),
                  _OrderMetricBadge(
                    label: '${totalVisibleCases}C ${totalVisibleUnits}U',
                    tone: _TallyTagTone.neutral,
                  ),
                  _OrderMetricBadge(
                    label: CurrencyFormatter.format(totalVisibleAmount),
                    tone: _TallyTagTone.success,
                  ),
                  if (shortageSkuCount > 0)
                    _OrderMetricBadge(
                      label: '$shortageSkuCount Shortage SKU',
                      tone: _TallyTagTone.warning,
                    ),
                ],
              ),
              Wrap(
                spacing: 10,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: TallyPalette.navyHeader,
                      borderRadius: BorderRadius.circular(3),
                    ),
                    child: Text(
                      _activeFirm.toUpperCase(),
                      style: const TextStyle(
                        fontSize: 9.5,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                        letterSpacing: 0.4,
                      ),
                    ),
                  ),
                  Text(
                    _ordersAllDates
                        ? 'Period: All Dates'
                        : 'Period: ${DateFormat('dd MMM yyyy').format(_orderDate)}',
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: TallyPalette.navyHeader,
                    ),
                  ),
                ],
              ),
            ],
          ),
        );

        final filterToolbar = Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: const BoxDecoration(
            color: Colors.white,
            border: Border(
              bottom: BorderSide(color: TallyPalette.borderSlate),
            ),
          ),
          child: Wrap(
            spacing: 10,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _TallyFilterButton(
                icon: Icons.calendar_month_rounded,
                label: 'All Dates',
                isSelected: _ordersAllDates,
                onTap: () {
                  setState(() {
                    _ordersAllDates = !_ordersAllDates;
                    _selectedOrderIds.clear();
                  });
                },
              ),
              _TallyFilterButton(
                icon: Icons.today_rounded,
                label: _ordersAllDates
                    ? 'Pick Date'
                    : DateFormat('dd MMM yyyy').format(_orderDate),
                isSelected: !_ordersAllDates,
                onTap: pickOrderDate,
              ),
              Container(
                width: 1,
                height: 22,
                color: TallyPalette.borderSlate,
              ),
              SizedBox(
                width: 220,
                child: InputDecorator(
                  decoration: InputDecoration(
                    labelText: 'Salesman',
                    labelStyle: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      color: TallyPalette.navyHeader,
                    ),
                    prefixIcon: const Icon(
                      Icons.person_outline_rounded,
                      size: 16,
                      color: TallyPalette.navyHeader,
                    ),
                    prefixIconConstraints: const BoxConstraints(
                      minWidth: 32,
                      minHeight: 32,
                    ),
                    isDense: true,
                    filled: true,
                    fillColor: activeSalesmanKey != null
                        ? const Color(0xFFEFF6FF)
                        : const Color(0xFFF8FAFC),
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(4),
                      borderSide: const BorderSide(
                        color: TallyPalette.borderSlate,
                      ),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(4),
                      borderSide: BorderSide(
                        color: activeSalesmanKey != null
                            ? TallyPalette.navyHeader
                            : TallyPalette.borderSlate,
                      ),
                    ),
                  ),
                  child: DropdownButtonHideUnderline(
                    child: DropdownButton<String?>(
                      key: const ValueKey('order_to_bill_salesman_dropdown'),
                      value: activeSalesmanKey,
                      isDense: true,
                      isExpanded: true,
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: TallyPalette.textDark,
                      ),
                      items: [
                        DropdownMenuItem<String?>(
                          value: null,
                          child: Row(
                            children: [
                              const Expanded(
                                child: Text(
                                  'All',
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              if (salesmanOrderTotal > 0)
                                Text(
                                  '($salesmanOrderTotal)',
                                  style: const TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600,
                                    color: TallyPalette.textMuted,
                                  ),
                                ),
                            ],
                          ),
                        ),
                        for (final e in salesmanEntries)
                          DropdownMenuItem<String?>(
                            value: e.key,
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    e.value.label,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                Text(
                                  '(${e.value.count})',
                                  style: const TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                    color: TallyPalette.navyHeader,
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                      onChanged: (nextKey) {
                        setState(() {
                          _selectedOrderSalesmanKey = nextKey;
                          _selectedOrderIds.clear();
                        });
                      },
                    ),
                  ),
                ),
              ),
              Container(
                width: 1,
                height: 22,
                color: TallyPalette.borderSlate,
              ),
              for (final st in ['Booked', 'Billed', 'Cancelled', 'ALL'])
                _TallyFilterButton(
                  label: st,
                  isSelected: _ordersStatus == st,
                  onTap: () => setState(() => _ordersStatus = st),
                ),
              SizedBox(
                width: 230,
                height: 32,
                child: TextField(
                  key: const ValueKey('order_to_bill_search_field'),
                  controller: _orderSearchCtrl,
                  style: const TextStyle(fontSize: 12),
                  decoration: InputDecoration(
                    hintText: 'Search party, #order, route...',
                    hintStyle: const TextStyle(
                      fontSize: 11.5,
                      color: TallyPalette.textMuted,
                    ),
                    prefixIcon: const Icon(
                      Icons.search_rounded,
                      size: 16,
                      color: TallyPalette.textMuted,
                    ),
                    suffixIcon: _orderSearch.isNotEmpty
                        ? IconButton(
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(
                              minWidth: 26,
                              minHeight: 26,
                            ),
                            icon: const Icon(Icons.close_rounded, size: 15),
                            onPressed: () {
                              _orderSearchCtrl.clear();
                              setState(() => _orderSearch = '');
                            },
                          )
                        : null,
                    isDense: true,
                    filled: true,
                    fillColor: const Color(0xFFF8FAFC),
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 6,
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(4),
                      borderSide: const BorderSide(
                        color: TallyPalette.borderSlate,
                      ),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(4),
                      borderSide: const BorderSide(
                        color: TallyPalette.borderSlate,
                      ),
                    ),
                  ),
                  onChanged: (v) => setState(() => _orderSearch = v),
                ),
              ),
            ],
          ),
        );

        final allSelected =
            bookedInView.isNotEmpty &&
            bookedInView.every((o) => _selectedOrderIds.contains(o.id));
        void toggleSelectAll(bool selectAll) {
          setState(() {
            if (selectAll) {
              _selectedOrderIds.addAll(bookedInView.map((o) => o.id));
            } else {
              _selectedOrderIds.removeAll(bookedInView.map((o) => o.id));
            }
          });
        }

        // Dedicated Workflow & Bulk Selection Bar (separated from Filters)
        final workflowActionBar = Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          decoration: BoxDecoration(
            color: selectedOrders.isNotEmpty
                ? TallyPalette.focusGoldSoft
                : const Color(0xFFF1F5F9),
            border: const Border(
              bottom: BorderSide(color: TallyPalette.borderSlate),
            ),
          ),
          child: Wrap(
            spacing: 10,
            runSpacing: 8,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (bookedInView.isNotEmpty)
                    InkWell(
                      onTap: () => toggleSelectAll(!allSelected),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Checkbox(
                            key: const ValueKey(
                              'order_to_bill_select_all_checkbox',
                            ),
                            value: allSelected,
                            visualDensity: VisualDensity.compact,
                            materialTapTargetSize:
                                MaterialTapTargetSize.shrinkWrap,
                            onChanged: (v) => toggleSelectAll(v == true),
                          ),
                          Text(
                            'Select All (${selectedOrders.length}/${bookedInView.length})',
                            style: const TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 12,
                              color: TallyPalette.navyHeader,
                            ),
                          ),
                        ],
                      ),
                    ),
                  if (selectedOrders.isNotEmpty) ...[
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(3),
                        border: Border.all(
                          color: TallyPalette.navyHeader,
                          width: 0.8,
                        ),
                      ),
                      child: Text(
                        '${selectedOrders.length} Selected • ${selectedCases}C ${selectedUnits}U • ${CurrencyFormatter.format(selectedAmount)}',
                        style: const TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w800,
                          color: TallyPalette.navyHeader,
                        ),
                      ),
                    ),
                    TextButton(
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        textStyle: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      onPressed: () =>
                          setState(() => _selectedOrderIds.clear()),
                      child: const Text('Clear'),
                    ),
                  ],
                ],
              ),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  OutlinedButton.icon(
                    key: const ValueKey('order_to_bill_load_sheet_btn'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: const Color(0xFF92400E),
                      backgroundColor: const Color(0xFFFEF3C7),
                      side: BorderSide(
                        color: (selectedOrders.isEmpty && bookedInView.isEmpty)
                            ? const Color(0xFFCBD5E1)
                            : const Color(0xFFD97706),
                      ),
                      visualDensity: VisualDensity.compact,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(4),
                      ),
                      textStyle: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    onPressed: (selectedOrders.isEmpty && bookedInView.isEmpty)
                        ? null
                        : () async {
                            final targetOrders = selectedOrders.isNotEmpty
                                ? selectedOrders
                                : bookedInView;
                            await _openSfaOrderWorkflow(
                              targetOrders,
                              initialStep: 0,
                            );
                          },
                    icon: const Icon(Icons.assignment_outlined, size: 15),
                    label: Text(
                      selectedOrders.isEmpty
                          ? 'Generate Load Sheet'
                          : 'Load Sheet (${selectedOrders.length})',
                    ),
                  ),
                  OutlinedButton.icon(
                    key: const ValueKey('order_to_bill_stock_allocation_btn'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: TallyPalette.navyHeader,
                      backgroundColor: Colors.white,
                      side: BorderSide(
                        color: selectedOrders.isEmpty
                            ? const Color(0xFFCBD5E1)
                            : TallyPalette.navyHeader,
                      ),
                      visualDensity: VisualDensity.compact,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(4),
                      ),
                      textStyle: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    onPressed: selectedOrders.isEmpty
                        ? null
                        : () async {
                            await _openSfaOrderWorkflow(
                              selectedOrders,
                              initialStep: 1,
                              stockAllocationMode: true,
                              titleOverride:
                                  'SFA Stock Allocation & Batch Billing (${selectedOrders.length} Orders)  •  ${_activeFirm.toUpperCase()}',
                            );
                          },
                    icon: const Icon(Icons.tune_rounded, size: 15),
                    label: Text(
                      selectedOrders.isEmpty
                          ? 'Stock Allocation'
                          : 'Stock Allocation (${selectedOrders.length})',
                    ),
                  ),
                  if (zeroLineCount > 0)
                    ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFFB91C1C),
                        foregroundColor: Colors.white,
                        visualDensity: VisualDensity.compact,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(4),
                        ),
                        textStyle: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      onPressed: () async {
                        final ok = await confirmDeleteAction(
                          context,
                          title: 'Remove Zero-Stock Items?',
                          message:
                              'Remove $zeroLineCount zero-stock line(s) from the selected booked order(s)? Orders with no remaining items will be cancelled.',
                          confirmLabel: 'Remove Zeros',
                        );
                        if (!ok || !mounted) return;
                        final targetIds = selectedOrders.isNotEmpty
                            ? selectedOrders.map((o) => o.id).toList()
                            : bookedInView.map((o) => o.id).toList();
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
                      icon: const Icon(Icons.cleaning_services_rounded, size: 15),
                      label: Text('Remove Zeros ($zeroLineCount)'),
                    ),
                  if (staleRateOrderIds.isNotEmpty)
                    Builder(
                      builder: (context) {
                        final staleSet = staleRateOrderIds.toSet();
                        final selectedStaleIds = selectedOrders
                            .map((o) => o.id)
                            .where(staleSet.contains)
                            .toList();
                        final syncIds = selectedStaleIds.isNotEmpty
                            ? selectedStaleIds
                            : staleRateOrderIds;
                        return OutlinedButton.icon(
                          key: const ValueKey('order_to_bill_sync_rates_btn'),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: const Color(0xFF0F766E),
                            backgroundColor: const Color(0xFFF0FDFA),
                            side: const BorderSide(color: Color(0xFF0D9488)),
                            visualDensity: VisualDensity.compact,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(4),
                            ),
                            textStyle: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          onPressed: () async {
                            final updatedCount = await provider
                                .syncBookedOrderRatesWithCatalog(
                                  orderIds: syncIds,
                                );
                            if (!mounted) return;
                            if (context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(
                                    updatedCount == 0
                                        ? 'Booked orders already match current catalog rates.'
                                        : 'Updated $updatedCount booked order(s) to current catalog rates.',
                                  ),
                                ),
                              );
                            }
                          },
                          icon: const Icon(Icons.sync_rounded, size: 15),
                          label: Text('Sync Rates (${syncIds.length})'),
                        );
                      },
                    ),
                  if (selectedOrders.isNotEmpty) ...[
                    OutlinedButton.icon(
                      key: const ValueKey('order_to_bill_cancel_selected_btn'),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: const Color(0xFFB91C1C),
                        backgroundColor: const Color(0xFFFEF2F2),
                        side: const BorderSide(color: Color(0xFFDC2626)),
                        visualDensity: VisualDensity.compact,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(4),
                        ),
                        textStyle: const TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      onPressed: () => confirmAndCancelOrders(selectedOrders),
                      icon: const Icon(Icons.cancel_outlined, size: 15),
                      label: Text('Cancel (${selectedOrders.length})'),
                    ),
                    OutlinedButton.icon(
                      key: const ValueKey('order_to_bill_delete_selected_btn'),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: const Color(0xFF991B1B),
                        backgroundColor: const Color(0xFFFFF1F2),
                        side: const BorderSide(color: Color(0xFF991B1B)),
                        visualDensity: VisualDensity.compact,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(4),
                        ),
                        textStyle: const TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      onPressed: () => confirmAndDeleteOrders(selectedOrders),
                      icon: const Icon(Icons.delete_outline_rounded, size: 15),
                      label: Text('Delete (${selectedOrders.length})'),
                    ),
                  ],
                  ElevatedButton.icon(
                    key: const ValueKey('order_to_bill_convert_selected_btn'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: selectedOrders.isEmpty
                          ? const Color(0xFF94A3B8)
                          : (shortageSkuCount > 0 && selectedOrders.length > 1
                                ? const Color(0xFFD97706)
                                : TallyPalette.navyHeader),
                      foregroundColor: Colors.white,
                      disabledBackgroundColor: const Color(0xFFB8C6D9),
                      disabledForegroundColor: Colors.white,
                      visualDensity: VisualDensity.compact,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(4),
                      ),
                      textStyle: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    onPressed: selectedOrders.isEmpty
                        ? null
                        : () async {
                            if (selectedOrders.length == 1) {
                              await convertSingleOrder(selectedOrders.single);
                            } else {
                              await _openSfaOrderWorkflow(
                                selectedOrders,
                                initialStep: 1,
                                stockAllocationMode: true,
                                titleOverride:
                                    'SFA Stock Allocation & Batch Billing (${selectedOrders.length} Orders)  •  ${_activeFirm.toUpperCase()}',
                              );
                            }
                          },
                    icon: const Icon(Icons.receipt_long_rounded, size: 15),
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
            ],
          ),
        );

        Widget buildOrderRowAt(int i) {
          final ord = orders[i];
          final isChecked = _selectedOrderIds.contains(ord.id);
          var zeroItems = zeroItemsByOrderId[ord.id] ?? 0;
          var shortItems = shortItemsByOrderId[ord.id] ?? 0;
          if (ord.status != 'Booked' && !zeroItemsByOrderId.containsKey(ord.id)) {
            for (final it in ord.items) {
              final stk =
                  stockMap[it.cartKey] ??
                  (() {
                    final target = OrderCatalogService.resolveOrderItemTarget(
                      it,
                      firm: ord.firm,
                    );
                    return target.hasCatalogTarget && target.product != null
                        ? OrderCatalogService.getLiveStock(
                            target.product!.id,
                            variantLabel:
                                target.variant?.label ?? it.variantLabel,
                            includeOrderReservations: false,
                          )
                        : OrderCatalogService.getLegacyOrderStock(
                            it.productId,
                            variantLabel: it.variantLabel,
                          );
                  })();
              if (stk <= 0.0001) {
                zeroItems++;
              } else if (it.totalUnits > stk) {
                shortItems++;
              }
            }
          }
          void toggleRowSelection() {
            setState(() {
              if (isChecked) {
                _selectedOrderIds.remove(ord.id);
              } else {
                _selectedOrderIds.add(ord.id);
              }
            });
          }

          return _buildOrderReportRow(
            provider: provider,
            ord: ord,
            index: i,
            isChecked: isChecked,
            zeroItems: zeroItems,
            shortItems: shortItems,
            isWide: isWide,
            isTabular: isTabular,
            onToggle: toggleRowSelection,
            onQuickBill: () => convertSingleOrder(ord),
            onRemoveZeros: () async {
              final ok = await confirmDeleteAction(
                context,
                title: 'Remove Zero-Stock Items?',
                message:
                    'Remove $zeroItems zero-stock item(s) from order #${ord.orderNumber}?',
                confirmLabel: 'Remove Zeros',
              );
              if (!ok || !mounted) return;
              await provider.removeZeroStockItemsFromOrder(ord.id);
            },
            onCancelOrder: () => confirmAndCancelOrders([ord]),
            onDeleteOrder: () => confirmAndDeleteOrders([ord]),
          );
        }

        final emptyState = Padding(
          padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 16),
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.inbox_outlined,
                  size: 38,
                  color: TallyPalette.textMuted,
                ),
                const SizedBox(height: 8),
                Text(
                  activeSalesmanKey != null
                      ? 'No $_ordersStatus orders for ${salesmanMap[activeSalesmanKey]?.label ?? 'selected salesman'}.'
                      : 'No $_ordersStatus orders in this filter.',
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 13,
                    color: TallyPalette.textDark,
                  ),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  alignment: WrapAlignment.center,
                  children: [
                    if (activeSalesmanKey != null || _orderSearch.isNotEmpty)
                      OutlinedButton.icon(
                        onPressed: () {
                          _orderSearchCtrl.clear();
                          setState(() {
                            _selectedOrderSalesmanKey = null;
                            _orderSearch = '';
                          });
                        },
                        icon: const Icon(
                          Icons.filter_alt_off_outlined,
                          size: 16,
                        ),
                        label: const Text('Show All Orders'),
                      ),
                    FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: TallyPalette.navyHeader,
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(3),
                        ),
                      ),
                      onPressed: () => setState(
                        () => _salesMode = _SalesSubMode.manualBill,
                      ),
                      icon: const Icon(Icons.edit_note_rounded, size: 17),
                      label: const Text('Create Manual Sales Bill Instead'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );

        return Container(
          decoration: BoxDecoration(
            color: TallyPalette.paperBg,
            borderRadius: BorderRadius.circular(4),
            border: Border.all(color: TallyPalette.navyHeader, width: 0.9),
          ),
          clipBehavior: Clip.antiAlias,
          child: isCompactScroll
              ? SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      headerBanner,
                      filterToolbar,
                      workflowActionBar,
                      _buildOrderReportHeader(isWide, isTabular),
                      if (orders.isEmpty)
                        emptyState
                      else
                        ListView.builder(
                          shrinkWrap: true,
                          physics: const NeverScrollableScrollPhysics(),
                          itemCount: orders.length,
                          itemBuilder: (_, i) => buildOrderRowAt(i),
                        ),
                    ],
                  ),
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    headerBanner,
                    filterToolbar,
                    workflowActionBar,
                    _buildOrderReportHeader(isWide, isTabular),
                    Expanded(
                      child: orders.isEmpty
                          ? emptyState
                          : ListView.builder(
                              itemCount: orders.length,
                              itemBuilder: (_, i) => buildOrderRowAt(i),
                            ),
                    ),
                  ],
                ),
        );
      },
    );
  }

  Widget _buildOrderReportHeader(bool isWide, bool isTabular) {
    const headerStyle = TextStyle(
      fontSize: 10.5,
      fontWeight: FontWeight.w800,
      color: TallyPalette.navyHeader,
      letterSpacing: 0.3,
    );
    return Container(
      height: 28,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: const BoxDecoration(
        color: Color(0xFFF1F5F9),
        border: Border(bottom: BorderSide(color: Color(0xFF94A3B8))),
      ),
      child: Row(
        children: [
          const SizedBox(width: 36),
          const Expanded(
            flex: 5,
            child: Text('Order / Party Particulars', style: headerStyle),
          ),
          if (isWide)
            const Expanded(
              flex: 4,
              child: Text('Route & Salesman', style: headerStyle),
            ),
          if (isTabular)
            const SizedBox(
              width: 135,
              child: Text('Qty & Stock', style: headerStyle),
            ),
          if (isWide)
            const SizedBox(
              width: 112,
              child: Text(
                'Amount',
                textAlign: TextAlign.right,
                style: headerStyle,
              ),
            ),
          if (isWide && isTabular) const SizedBox(width: 14),
          if (isTabular)
            const SizedBox(
              width: 245,
              child: Text('Status & Actions', style: headerStyle),
            ),
        ],
      ),
    );
  }

  Widget _buildOrderReportRow({
    required CollectionProvider provider,
    required SalesOrderModel ord,
    required int index,
    required bool isChecked,
    required int zeroItems,
    required int shortItems,
    required bool isWide,
    required bool isTabular,
    required VoidCallback onToggle,
    required VoidCallback onQuickBill,
    required VoidCallback onRemoveZeros,
    required VoidCallback onCancelOrder,
    required VoidCallback onDeleteOrder,
  }) {
    final rowBg = isChecked
        ? const Color(0xFFFEF3C7)
        : (ord.isCancelled
              ? const Color(0xFFFFF5F5)
              : (index.isEven ? Colors.white : const Color(0xFFF8FBFF)));
    final qtyTags = <Widget>[
      _TallyTag(
        text:
            '${ord.items.length} SKUs • ${ord.totalCases}C ${ord.totalLooseUnits}U',
      ),
      if (shortItems > 0 && !ord.isCancelled)
        _TallyTag(text: '$shortItems Low Stk', tone: _TallyTagTone.warning),
      if (zeroItems > 0 && !ord.isCancelled)
        _TallyTag(
          text: 'Remove $zeroItems Zeros',
          tone: _TallyTagTone.danger,
          onTap: onRemoveZeros,
        ),
    ];
    final statusTags = <Widget>[
      if (ord.status == 'Booked') ...[
        const _TallyTag(text: 'Booked', tone: _TallyTagTone.info),
        _TallyTag(
          key: ValueKey('order_to_bill_quick_bill_${ord.id}'),
          text: 'Make Bill',
          tone: _TallyTagTone.success,
          onTap: onQuickBill,
        ),
        _TallyTag(
          key: ValueKey('order_to_bill_cancel_${ord.id}'),
          text: 'Cancel Order',
          tone: _TallyTagTone.danger,
          onTap: onCancelOrder,
        ),
      ],
      if (ord.status == 'Billed')
        const _TallyTag(text: 'Converted to Bill', tone: _TallyTagTone.success),
      if (ord.isCancelled)
        const _TallyTag(text: 'Cancelled', tone: _TallyTagTone.danger),
      _TallyTag(
        key: ValueKey('order_to_bill_delete_${ord.id}'),
        text: 'Delete',
        tone: _TallyTagTone.danger,
        onTap: onDeleteOrder,
      ),
    ];

    return Material(
      color: rowBg,
      child: InkWell(
        onTap: ord.status == 'Booked' ? onToggle : null,
        child: Container(
          decoration: BoxDecoration(
            border: Border(
              left: BorderSide(
                color: isChecked
                    ? TallyPalette.focusGold
                    : (ord.isCancelled
                          ? const Color(0xFFDC2626)
                          : (ord.status == 'Billed'
                                ? const Color(0xFF16A34A)
                                : const Color(0xFF2563EB))),
                width: 3,
              ),
              bottom: const BorderSide(color: Color(0xFFE2E8F0), width: 0.7),
            ),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              SizedBox(
                width: 36,
                child: ord.status == 'Booked'
                    ? Checkbox(
                        key: ValueKey('order_to_bill_checkbox_${ord.id}'),
                        value: isChecked,
                        visualDensity: VisualDensity.compact,
                        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        onChanged: (_) => onToggle(),
                      )
                    : Icon(
                        ord.isCancelled
                            ? Icons.cancel_outlined
                            : Icons.check_circle_outline_rounded,
                        size: 16,
                        color: ord.isCancelled
                            ? const Color(0xFFB91C1C)
                            : const Color(0xFF15803D),
                      ),
              ),
              Expanded(
                flex: 5,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '${provider.formatBillingDisplay(ord.shopName)} • #${ord.orderNumber}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontWeight: isChecked
                            ? FontWeight.w900
                            : FontWeight.w800,
                        fontSize: 12.5,
                        color: TallyPalette.textDark,
                      ),
                    ),
                    if (!isWide)
                      Text(
                        '${ord.firm} • Route: ${provider.formatBillingDisplay(ord.routeName)} • By ${provider.formatBillingDisplay(ord.salesmanName)} • ${DateFormat('dd MMM').format(ord.orderDate)}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 10,
                          color: TallyPalette.textMuted,
                        ),
                      ),
                    if (!isTabular)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Wrap(
                          spacing: 4,
                          runSpacing: 4,
                          children: [...qtyTags, ...statusTags],
                        ),
                      ),
                  ],
                ),
              ),
              if (isWide)
                Expanded(
                  flex: 4,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        'Route: ${provider.formatBillingDisplay(ord.routeName)}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: TallyPalette.textDark,
                        ),
                      ),
                      const SizedBox(height: 1),
                      Text(
                        'By ${provider.formatBillingDisplay(ord.salesmanName)} • ${DateFormat('dd MMM yyyy').format(ord.orderDate)}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 10.5,
                          color: TallyPalette.textMuted,
                        ),
                      ),
                    ],
                  ),
                ),
              if (isTabular)
                SizedBox(
                  width: 135,
                  child: Wrap(spacing: 4, runSpacing: 4, children: qtyTags),
                ),
              if (isWide)
                Builder(
                  builder: (_) {
                    final catRev = OrderCatalogService.catalogRevision;
                    final stRev = provider.stateRevision;
                    if (_cachedSchemePreviewStateRev != stRev ||
                        _cachedSchemePreviewCatalogRev != catRev ||
                        _cachedSchemePreviewFirm != _activeFirm) {
                      _afterSchemePreviewCache.clear();
                      _cachedSchemePreviewStateRev = stRev;
                      _cachedSchemePreviewCatalogRev = catRev;
                      _cachedSchemePreviewFirm = _activeFirm;
                    }
                    final sig =
                        '${ord.updatedAt.millisecondsSinceEpoch}|${ord.totalAmount}|${ord.items.length}';
                    var cachedPreview = _afterSchemePreviewCache[ord.id];
                    if (cachedPreview == null || cachedPreview.sig != sig) {
                      double displayAmt = ord.totalAmount;
                      var hasBackendScheme = false;
                      if (ord.status == 'Booked' &&
                          (OrderCatalogService.companySchemePercents.isNotEmpty ||
                              OrderCatalogService
                                  .productSchemeRules
                                  .isNotEmpty)) {
                        final items = provider.buildBillItemsFromOrder(
                          ord,
                          removeZeros: false,
                        );
                        if (items.isNotEmpty) {
                          final exact = items.fold<double>(
                            0.0,
                            (s, i) => s + i.taxableAmount + i.gstAmount,
                          );
                          final rounded = exact.roundToDouble();
                          if ((rounded - ord.totalAmount).abs() >= 1.0 &&
                              items.any((i) => i.discountPercent > 0.0001)) {
                            displayAmt = rounded;
                            hasBackendScheme = true;
                          }
                        }
                      }
                      cachedPreview = (
                        displayAmt: displayAmt,
                        hasBackendScheme: hasBackendScheme,
                        sig: sig,
                      );
                      _afterSchemePreviewCache[ord.id] = cachedPreview;
                    }
                    final displayAmt = cachedPreview.displayAmt;
                    final hasBackendScheme = cachedPreview.hasBackendScheme;
                    return SizedBox(
                      width: 112,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Text(
                            CurrencyFormatter.format(displayAmt),
                            textAlign: TextAlign.right,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w800,
                              color: hasBackendScheme
                                  ? const Color(0xFF15803D)
                                  : TallyPalette.textDark,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                          if (hasBackendScheme)
                            const Text(
                              'After Scheme',
                              style: TextStyle(
                                fontSize: 9.5,
                                fontWeight: FontWeight.w700,
                                color: Color(0xFF0F766E),
                              ),
                            ),
                        ],
                      ),
                    );
                  },
                ),
              if (isWide && isTabular) const SizedBox(width: 14),
              if (isTabular)
                SizedBox(
                  width: 245,
                  child: Wrap(spacing: 4, runSpacing: 4, children: statusTags),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _pickSalesRegDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _salesRegDate,
      firstDate: DateTime(2020),
      lastDate: DateTime(2035),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _salesRegAllDates = false;
      _salesRegDate = picked;
      _salesRegCursorIdx = 0;
    });
  }

  Future<void> _openSalesBillEditDialog(SalesBillModel sb) async {
    if (sb.status.trim().toLowerCase() == 'cancelled') return;
    if (!context.read<CollectionProvider>().canChangeSalesBill(sb)) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Office confirmed this delivery. Only Super Admin can edit or cancel this bill.')));
      return;
    }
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
  }

  Future<void> _confirmCancelSingleSalesBill(
    CollectionProvider provider,
    SalesBillModel sb,
  ) async {
    if (sb.status.trim().toLowerCase() == 'cancelled') return;
    if (!context.read<CollectionProvider>().canChangeSalesBill(sb)) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Office confirmed this delivery. Only Super Admin can edit or cancel this bill.')));
      return;
    }
    final messenger = ScaffoldMessenger.of(context);
    final confirm = await TallyCancelSalesBillDialog.show(
      context,
      billNumber: sb.billNumber,
      outletName: provider.formatBillingDisplay(sb.shopName),
      stockUnits: sb.totalUnits,
      consequenceNote:
          'Any linked sales order will also be canceled. Bills with received payments cannot be canceled.',
    );
    if (confirm == true) {
      final result = await provider.cancelSalesBill(sb.id);
      if (mounted) {
        if (result == SalesCancellationResult.cancelled ||
            result == SalesCancellationResult.alreadyCancelled) {
          setState(() {
            _selectedSalesRegIds.remove(sb.id);
            if (_salesRegExpandedId == sb.id) _salesRegExpandedId = null;
          });
        }
        messenger.showSnackBar(
          SnackBar(
            backgroundColor: result == SalesCancellationResult.paymentReceived
                ? AppTheme.balanceDueColor
                : const Color(0xFF15803D),
            content: Text(switch (result) {
              SalesCancellationResult.cancelled =>
                'Sales Bill #${sb.billNumber} canceled; stock restored.',
              SalesCancellationResult.alreadyCancelled =>
                'Sales Bill #${sb.billNumber} is already canceled.',
              SalesCancellationResult.paymentReceived =>
                'Cannot cancel #${sb.billNumber}: payment has been received.',
              SalesCancellationResult.notFound =>
                'Sales Bill #${sb.billNumber} was not found.',
            }),
          ),
        );
      }
    }
  }

  Future<void> _confirmDeleteSingleSalesBill(
    CollectionProvider provider,
    SalesBillModel sb,
  ) async {
    if (!provider.canDeleteInvoices) return;
    final messenger = ScaffoldMessenger.of(context);
    final isCancelled = sb.status.trim().toLowerCase() == 'cancelled';
    final hasSharedReceipt = provider.hasSharedReceiptForSalesBill(sb);
    final confirm = await showDialog<bool>(
      context: context,
      builder: (dlgCtx) => AlertDialog(
        title: Text('Delete Sales Bill #${sb.billNumber}?'),
        content: Text(
          'Permanently delete Sales Bill #${sb.billNumber} for "${provider.formatBillingDisplay(sb.shopName)}"?\n\n'
          '${isCancelled ? "This cancelled bill and its linked pending/dispatch records will be permanently removed." : "Its ${sb.totalUnits} UT stock will be restored (and any linked dispatch / pending bill / receipt entries removed) across synced devices."}'
          '${hasSharedReceipt ? "\n\nNote: This bill shares a combined receipt with other bills; only this bill's portion will be removed from that receipt." : ""}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dlgCtx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFF991B1B),
            ),
            onPressed: () => Navigator.pop(dlgCtx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirm != true || !mounted) return;
    try {
      final deleted = await provider.deleteSalesBill(
        sb.id,
        reverseStock: true,
        detachSharedReceipts: hasSharedReceipt,
      );
      if (!mounted) return;
      if (deleted) {
        setState(() {
          _selectedSalesRegIds.remove(sb.id);
          if (_salesRegExpandedId == sb.id) _salesRegExpandedId = null;
        });
      }
      messenger.showSnackBar(
        SnackBar(
          backgroundColor: const Color(0xFF991B1B),
          content: Text(
            deleted
                ? 'Sales Bill #${sb.billNumber} permanently deleted.'
                : 'Sales Bill #${sb.billNumber} was not found.',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      messenger.showSnackBar(
        SnackBar(
          backgroundColor: const Color(0xFF991B1B),
          content: Text('Could not delete #${sb.billNumber}: $e'),
        ),
      );
    }
  }

  Future<void> _openDivideSalesBillDialog(SalesBillModel sb) async {
    if (!context.read<CollectionProvider>().canChangeSalesBill(sb)) return;
    final messenger = ScaffoldMessenger.of(context);
    final res = await DivideSalesBillDialog.show(context, bill: sb);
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
  }

  Future<void> _exportSalesRegisterXml(List<SalesBillModel> bills) async {
    bills = bills
        .where((b) {
          final st = b.status.trim().toLowerCase();
          return st != 'reserved' && st != 'cancelled';
        })
        .toList();
    if (bills.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Select at least one active, filled invoice before exporting to Tally.')));
      return;
    }
    final provider = context.read<CollectionProvider>();
    await TallyLedgerMatchDialog.show(context,
      bills: bills,
      firm: _activeFirm,
      exportOnly: true,
      proposedNames: provider.buildSalesTallyPartyNameOverrides(
        bills,
      ),
    );
  }

  Future<void> _sendSalesRegisterToTally(List<SalesBillModel> bills) async {
    bills = bills
        .where((b) {
          final st = b.status.trim().toLowerCase();
          return st != 'reserved' && st != 'cancelled';
        })
        .toList();
    if (bills.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Select at least one active, filled invoice before sending to Tally.')));
      return;
    }
    final provider = context.read<CollectionProvider>();
    await TallyLedgerMatchDialog.show(context, bills: bills, firm: _activeFirm,
      proposedNames: provider.buildSalesTallyPartyNameOverrides(bills));
  }

  Future<void> _exportSalesRegisterExcel(List<SalesBillModel> bills) async {
    bills = bills
        .where((b) {
          final st = b.status.trim().toLowerCase();
          return st != 'reserved' && st != 'cancelled';
        })
        .toList();
    if (bills.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('No active filled invoices to export.')));
      return;
    }
    final provider = context.read<CollectionProvider>();
    await TallyIntegrationService.exportSalesBillsToTallyExcel(
      bills: bills,
      companyName: _activeFirm,
      partyNameOverridesByBillId: provider.buildSalesTallyPartyNameOverrides(
        bills,
      ),
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Exported ${bills.length} Sales vouchers to Tally Excel (Accounting Voucher template)',
        ),
      ),
    );
  }

  Widget _buildSalesRegisterTab(CollectionProvider provider) {
    final search = MarathiSearchHelper.prepareQuery(_salesRegSearch);
    final bills = provider.salesBills.where((sb) {
      if (provider.isSalesBillDelivered(sb)) return false;
      if (_salesRegBillingType != null && sb.billingType != _salesRegBillingType) return false;
      if (sb.firm != _activeFirm) return false;
      if (!_salesRegAllDates && !_isSameDay(sb.billDate, _salesRegDate)) {
        return false;
      }
      return search.matchesFields([sb.billNumber, sb.shopName, sb.routeName,
          provider.englishNameOverrideFor(sb.shopName)]);
    }).toList()..sort(SalesBillModel.compareBySerialDesc);

    final activeBills = bills
        .where((b) => b.status.trim().toLowerCase() != 'cancelled')
        .toList();
    final cancelledBills = bills
        .where((b) => b.status.trim().toLowerCase() == 'cancelled')
        .toList();
    final filteredTotalUnits = activeBills.fold<int>(
      0,
      (s, b) => s + b.totalUnits,
    );
    final filteredTotalAmount = activeBills.fold<double>(
      0.0,
      (s, b) => s + b.grandTotal,
    );
    final cancelledTotalAmount = cancelledBills.fold<double>(
      0.0,
      (s, b) => s + b.grandTotal,
    );
    final selectedBills = activeBills
        .where((b) => _selectedSalesRegIds.contains(b.id))
        .toList();
    final selectedAnyBills = bills
        .where((b) => _selectedSalesRegIds.contains(b.id))
        .toList();
    final int cursorIdx = bills.isEmpty
        ? 0
        : _salesRegCursorIdx.clamp(0, bills.length - 1);
    final SalesBillModel? cursorBill = bills.isEmpty ? null : bills[cursorIdx];
    final bool allSelected =
        activeBills.isNotEmpty && selectedBills.length == activeBills.length;
    final bool? selectAllTriState = activeBills.isEmpty
        ? false
        : (selectedBills.isEmpty ? false : (allSelected ? true : null));

    void toggleSelectAll(bool selectAll) {
      setState(() {
        if (selectAll) {
          _selectedSalesRegIds
            ..clear()
            ..addAll(activeBills.map((b) => b.id));
        } else {
          _selectedSalesRegIds.clear();
        }
      });
    }

    final sideActions = <TallyFKeyAction>[
      TallyFKeyAction(
        keyCode: 'F2',
        label: 'Date',
        onPressed: _pickSalesRegDate,
      ),
      TallyFKeyAction(
        keyCode: 'Alt+D',
        label: 'All Dates',
        highlighted: _salesRegAllDates,
        onPressed: () => setState(() {
          _salesRegAllDates = !_salesRegAllDates;
          _salesRegCursorIdx = 0;
        }),
      ),
      TallyFKeyAction(
        keyCode: 'Space',
        label: 'Select Vch',
        enabled: cursorBill != null,
        onPressed: cursorBill == null
            ? null
            : () => setState(() {
                if (_selectedSalesRegIds.contains(cursorBill.id)) {
                  _selectedSalesRegIds.remove(cursorBill.id);
                } else {
                  _selectedSalesRegIds.add(cursorBill.id);
                }
              }),
      ),
      TallyFKeyAction(
        keyCode: 'Ctrl+A',
        label: allSelected ? 'Clear All' : 'Select All',
        enabled: bills.isNotEmpty,
        highlighted: selectedBills.isNotEmpty,
        onPressed: () => toggleSelectAll(!allSelected),
      ),
      TallyFKeyAction(
        keyCode: 'A',
        label: 'Add Vch',
        onPressed: _openManualSalesKeyboard,
      ),
      TallyFKeyAction(
        keyCode: 'V',
        label: 'Preview',
        enabled: cursorBill != null,
        onPressed: cursorBill == null
            ? null
            : () => SalesInvoicePdfService.showSalesInvoicePreviewDialog(
                context,
                cursorBill,
              ),
      ),
      TallyFKeyAction(
        keyCode: 'P',
        label: selectedBills.length > 1
            ? 'Print (${selectedBills.length})'
            : 'Print',
        enabled: cursorBill != null || selectedBills.isNotEmpty,
        onPressed: () {
          if (selectedBills.isNotEmpty) {
            SalesInvoicePdfService.printBatchSalesInvoices(
              context,
              selectedBills,
            );
          } else if (cursorBill != null) {
            SalesInvoicePdfService.printSalesInvoice(context, cursorBill);
          }
        },
      ),
      TallyFKeyAction(
        buttonKey: const ValueKey('sales_reg_tally_print_single_btn'),
        keyCode: 'Shift+P',
        label: selectedBills.length > 1
            ? '1 Copy (${selectedBills.length})'
            : '1 Copy',
        enabled: cursorBill != null || selectedBills.isNotEmpty,
        onPressed: () {
          if (selectedBills.isNotEmpty) {
            SalesInvoicePdfService.printBatchSalesInvoices(
              context,
              selectedBills,
              singleCopy: true,
            );
          } else if (cursorBill != null) {
            SalesInvoicePdfService.printSalesInvoice(
              context,
              cursorBill,
              singleCopy: true,
            );
          }
        },
      ),
      TallyFKeyAction(
        buttonKey: const ValueKey('export_sales_tally_xml_btn'),
        keyCode: 'E',
        label: 'Export XML',
        enabled: bills.isNotEmpty,
        onPressed: () => _exportSalesRegisterXml(bills),
      ),
      TallyFKeyAction(
        buttonKey: const ValueKey('send_sales_tally_btn'),
        keyCode: 'T',
        label: 'Send to Tally',
        enabled: activeBills.isNotEmpty,
        onPressed: () => _sendSalesRegisterToTally(
          selectedBills.isNotEmpty ? selectedBills : activeBills,
        ),
      ),
      TallyFKeyAction(
        buttonKey: const ValueKey('export_sales_excel_btn'),
        keyCode: 'X',
        label: 'Excel',
        enabled: bills.isNotEmpty,
        onPressed: () => _exportSalesRegisterExcel(bills),
      ),
    ];

    Widget buildRowActions(SalesBillModel sb, int rowIndex, bool compact) {
      final isExpanded = _salesRegExpandedId == sb.id;
      final isCancelled = sb.status.trim().toLowerCase() == 'cancelled';
      return Row(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          if (!compact)
            _RegActionIcon(
              tooltip: isExpanded ? 'Hide Items' : 'Peek Items (I)',
              icon: isExpanded
                  ? Icons.expand_less_rounded
                  : Icons.expand_more_rounded,
              iconSize: 16,
              color: TallyPalette.textMuted,
              onTap: () => setState(() {
                _salesRegCursorIdx = rowIndex;
                _salesRegExpandedId = isExpanded ? null : sb.id;
              }),
            ),
          _RegActionIcon(
            buttonKey: ValueKey('preview_sales_bill_${sb.id}'),
            tooltip: 'Preview (V)',
            icon: Icons.visibility_outlined,
            color: TallyPalette.textDark,
            onTap: () => SalesInvoicePdfService.showSalesInvoicePreviewDialog(
              context,
              sb,
            ),
          ),
          _RegActionIcon(
            buttonKey: ValueKey('print_sales_bill_${sb.id}'),
            tooltip: 'Print (P)',
            icon: Icons.print_outlined,
            color: const Color(0xFF0F766E),
            onTap: () => SalesInvoicePdfService.printSalesInvoice(context, sb),
          ),
          if (!isCancelled)
            _RegActionIcon(
              buttonKey: ValueKey('edit_sales_bill_${sb.id}'),
              tooltip: 'Alter / Edit (Enter)',
              icon: Icons.edit_outlined,
              color: TallyPalette.navyHeader,
              onTap: () => _openSalesBillEditDialog(sb),
            ),
          if (!isCancelled)
            _RegActionIcon(
              buttonKey: ValueKey('cancel_sales_bill_${sb.id}'),
              tooltip: 'Cancel (C)',
              icon: Icons.cancel_outlined,
              color: AppTheme.balanceDueColor,
              onTap: () => _confirmCancelSingleSalesBill(provider, sb),
            ),
          if (provider.canDeleteInvoices) _RegActionIcon(
            buttonKey: ValueKey('delete_sales_bill_${sb.id}'),
            tooltip: 'Delete Permanently',
            icon: Icons.delete_outline_rounded,
            color: const Color(0xFF991B1B),
            onTap: () => _confirmDeleteSingleSalesBill(provider, sb),
          ),
          if (!isCancelled)
            PopupMenuButton<String>(
              key: ValueKey('more_sales_bill_${sb.id}'),
              tooltip: 'Divide Bill (By Company)',
              padding: EdgeInsets.zero,
              onSelected: (action) {
                if (action == 'divide') {
                  _openDivideSalesBillDialog(sb);
                }
              },
              itemBuilder: (_) => [
                PopupMenuItem<String>(
                  key: ValueKey('divide_sales_bill_${sb.id}'),
                  value: 'divide',
                  child: const Row(
                    children: [
                      Icon(
                        Icons.call_split_rounded,
                        size: 16,
                        color: Color(0xFF0F766E),
                      ),
                      SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Divide Bill (By Company)',
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              child: const SizedBox(
                width: 24,
                height: 26,
                child: Center(
                  child: Icon(
                    Icons.more_vert,
                    size: 15,
                    color: TallyPalette.textMuted,
                  ),
                ),
              ),
            ),
        ],
      );
    }

    return Focus(
      focusNode: _salesRegFocusNode,
      onKeyEvent: (_, event) {
        if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
          return KeyEventResult.ignored;
        }
        final k = event.logicalKey;
        if (_salesRegSearchFocus.hasFocus) {
          if (k == LogicalKeyboardKey.escape ||
              k == LogicalKeyboardKey.arrowDown) {
            _salesRegFocusNode.requestFocus();
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        }
        if (k == LogicalKeyboardKey.f2) {
          _pickSalesRegDate();
          return KeyEventResult.handled;
        }
        if (k == LogicalKeyboardKey.keyD &&
            HardwareKeyboard.instance.isAltPressed) {
          setState(() {
            _salesRegAllDates = !_salesRegAllDates;
            _salesRegCursorIdx = 0;
          });
          return KeyEventResult.handled;
        }
        if (k == LogicalKeyboardKey.keyA &&
            HardwareKeyboard.instance.isControlPressed &&
            bills.isNotEmpty) {
          toggleSelectAll(!allSelected);
          return KeyEventResult.handled;
        }
        // Letter actions are unmodified keys. Let the shared Ctrl shortcuts
        // handle search/export and preserve copy/cut/select-all semantics.
        if (HardwareKeyboard.instance.isControlPressed ||
            HardwareKeyboard.instance.isMetaPressed ||
            HardwareKeyboard.instance.isAltPressed) {
          final printShortcut = k == LogicalKeyboardKey.keyP &&
              !HardwareKeyboard.instance.isAltPressed &&
              (HardwareKeyboard.instance.isControlPressed ||
                  HardwareKeyboard.instance.isMetaPressed);
          if (!printShortcut) return KeyEventResult.ignored;
        }
        if (bills.isEmpty) {
          if (k == LogicalKeyboardKey.keyA) {
            _openManualSalesKeyboard();
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        }
        final activeBill = bills[cursorIdx];
        if (k == LogicalKeyboardKey.arrowDown) {
          setState(() => _salesRegCursorIdx = (cursorIdx + 1) % bills.length);
          return KeyEventResult.handled;
        }
        if (k == LogicalKeyboardKey.arrowUp) {
          setState(
            () => _salesRegCursorIdx =
                (cursorIdx - 1 + bills.length) % bills.length,
          );
          return KeyEventResult.handled;
        }
        if (k == LogicalKeyboardKey.space) {
          setState(() {
            if (_selectedSalesRegIds.contains(activeBill.id)) {
              _selectedSalesRegIds.remove(activeBill.id);
            } else {
              _selectedSalesRegIds.add(activeBill.id);
            }
          });
          return KeyEventResult.handled;
        }
        if (k == LogicalKeyboardKey.enter ||
            k == LogicalKeyboardKey.numpadEnter) {
          _openSalesBillEditDialog(activeBill);
          return KeyEventResult.handled;
        }
        if (k == LogicalKeyboardKey.keyV) {
          SalesInvoicePdfService.showSalesInvoicePreviewDialog(
            context,
            activeBill,
          );
          return KeyEventResult.handled;
        }
        if (k == LogicalKeyboardKey.keyP) {
          final singleCopy = HardwareKeyboard.instance.isShiftPressed;
          if (selectedBills.isNotEmpty) {
            SalesInvoicePdfService.printBatchSalesInvoices(
              context,
              selectedBills,
              singleCopy: singleCopy,
            );
          } else {
            SalesInvoicePdfService.printSalesInvoice(
              context,
              activeBill,
              singleCopy: singleCopy,
            );
          }
          return KeyEventResult.handled;
        }
        if (k == LogicalKeyboardKey.keyA) {
          _openManualSalesKeyboard();
          return KeyEventResult.handled;
        }
        if (k == LogicalKeyboardKey.keyI) {
          setState(
            () => _salesRegExpandedId = _salesRegExpandedId == activeBill.id
                ? null
                : activeBill.id,
          );
          return KeyEventResult.handled;
        }
        if (k == LogicalKeyboardKey.keyC) {
          if (selectedBills.isNotEmpty) {
            _confirmBatchCancelSalesBills(context, provider, selectedBills);
          } else {
            _confirmCancelSingleSalesBill(provider, activeBill);
          }
          return KeyEventResult.handled;
        }
        if (k == LogicalKeyboardKey.delete) {
          if (!provider.canDeleteInvoices) return KeyEventResult.handled;
          if (selectedAnyBills.isNotEmpty) {
            _confirmBatchDeleteSalesBills(context, provider, selectedAnyBills);
          } else {
            _confirmDeleteSingleSalesBill(provider, activeBill);
          }
          return KeyEventResult.handled;
        }
        if (k == LogicalKeyboardKey.keyE) {
          _exportSalesRegisterXml(bills);
          return KeyEventResult.handled;
        }
        if (k == LogicalKeyboardKey.keyT) {
          _sendSalesRegisterToTally(
            selectedBills.isNotEmpty ? selectedBills : activeBills,
          );
          return KeyEventResult.handled;
        }
        if (k == LogicalKeyboardKey.keyX) {
          _exportSalesRegisterExcel(bills);
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: LayoutBuilder(
        builder: (context, constraints) {
          final isWide = constraints.maxWidth >= 820;
          final isTabular = constraints.maxWidth >= 660;
          return Container(
            decoration: BoxDecoration(
              color: TallyPalette.paperBg,
              borderRadius: BorderRadius.circular(4),
              border: Border.all(color: TallyPalette.borderSlate),
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                // Classic Tally SubHeader Strip: Report Title + Centered Active Company + Date Period
                Container(
                  color: TallyPalette.subHeaderIce,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 5,
                  ),
                  child: Row(
                    children: [
                      const Text(
                        'List of All Sales Vouchers',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w900,
                          color: TallyPalette.textDark,
                        ),
                      ),
                      const SizedBox(width: 8),
                      if (isWide)
                        Expanded(
                          child: Center(
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: TallyPalette.navyHeader,
                                borderRadius: BorderRadius.circular(3),
                              ),
                              child: Text(
                                _activeFirm.toUpperCase(),
                                style: const TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w800,
                                  color: Colors.white,
                                  letterSpacing: 0.4,
                                ),
                              ),
                            ),
                          ),
                        )
                      else
                        const Spacer(),
                      InkWell(
                        onTap: _pickSalesRegDate,
                        child: Text(
                          _salesRegAllDates
                              ? 'All Dates'
                              : DateFormat('d-MMM-yy').format(_salesRegDate),
                          style: const TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w800,
                            color: TallyPalette.navyHeader,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),

                // Smart Compact Utility Bar: Search + Date Steppers + Selected Batch Actions
                Container(
                  color: const Color(0xFFF8FAFC),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      SizedBox(
                        width: isWide ? 235 : 175,
                        height: 30,
                        child: TextField(
                          controller: _salesRegSearchCtrl,
                          focusNode: _salesRegSearchFocus,
                          onChanged: (v) => setState(() {
                            _salesRegSearch = v;
                            _salesRegCursorIdx = 0;
                          }),
                          style: const TextStyle(fontSize: 12),
                          decoration: const InputDecoration(
                            hintText: 'Search Bill No, Outlet or Route...',
                            prefixIcon: Icon(Icons.search, size: 15),
                            isDense: true,
                            contentPadding: EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 6,
                            ),
                            filled: true,
                            fillColor: Colors.white,
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                      SizedBox(
                        width: isWide ? 150 : 135,
                        child: BillingTypeDropdown(
                          key: const ValueKey('sales_register_billing_type'),
                          value: _salesRegBillingType,
                          allowAll: true,
                          onChanged: (value) => setState(() {
                            _salesRegBillingType = value;
                            _salesRegCursorIdx = 0;
                          }),
                        ),
                      ),
                      ChoiceChip(
                        label: const Text(
                          'All Dates',
                          style: TextStyle(fontSize: 11),
                        ),
                        selected: _salesRegAllDates,
                        visualDensity: VisualDensity.compact,
                        onSelected: (v) => setState(() {
                          _salesRegAllDates = v;
                          _salesRegCursorIdx = 0;
                        }),
                      ),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            icon: const Icon(Icons.chevron_left, size: 17),
                            tooltip: 'Previous Date',
                            visualDensity: VisualDensity.compact,
                            constraints: const BoxConstraints(
                              minWidth: 26,
                              minHeight: 26,
                            ),
                            padding: EdgeInsets.zero,
                            onPressed: () => setState(() {
                              _salesRegAllDates = false;
                              _salesRegDate = _salesRegDate.subtract(
                                const Duration(days: 1),
                              );
                              _salesRegCursorIdx = 0;
                            }),
                          ),
                          InkWell(
                            onTap: _pickSalesRegDate,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                color: _salesRegAllDates
                                    ? const Color(0xFFF1F5F9)
                                    : TallyPalette.focusGoldSoft,
                                borderRadius: BorderRadius.circular(4),
                                border: Border.all(
                                  color: _salesRegAllDates
                                      ? TallyPalette.borderSlate
                                      : const Color(0xFFD97706),
                                ),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Icon(
                                    Icons.calendar_today_outlined,
                                    size: 12,
                                    color: TallyPalette.navyHeader,
                                  ),
                                  const SizedBox(width: 4),
                                  Text(
                                    _salesRegAllDates
                                        ? 'Pick Date'
                                        : DateFormat(
                                            'dd MMM yyyy',
                                          ).format(_salesRegDate),
                                    style: const TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          IconButton(
                            icon: const Icon(Icons.chevron_right, size: 17),
                            tooltip: 'Next Date',
                            visualDensity: VisualDensity.compact,
                            constraints: const BoxConstraints(
                              minWidth: 26,
                              minHeight: 26,
                            ),
                            padding: EdgeInsets.zero,
                            onPressed: () => setState(() {
                              _salesRegAllDates = false;
                              _salesRegDate = _salesRegDate.add(
                                const Duration(days: 1),
                              );
                              _salesRegCursorIdx = 0;
                            }),
                          ),
                        ],
                      ),
                      if (selectedAnyBills.isNotEmpty) ...[
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xFFECFDF5),
                            borderRadius: BorderRadius.circular(4),
                            border: Border.all(color: const Color(0xFF10B981)),
                          ),
                          child: Wrap(
                            spacing: 6,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text(
                                '${selectedAnyBills.length} Selected',
                                style: const TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w800,
                                  color: Color(0xFF065F46),
                                ),
                              ),
                              if (selectedBills.isNotEmpty) ...[
                                OutlinedButton.icon(
                                  key: const ValueKey(
                                    'sales_reg_bulk_download_btn',
                                  ),
                                  onPressed: () =>
                                      SalesInvoicePdfService.downloadBatchSalesInvoices(
                                        context,
                                        selectedBills,
                                      ),
                                  icon: const Icon(
                                    Icons.download_outlined,
                                    size: 13,
                                  ),
                                  label: Text(
                                    'Download (${selectedBills.length})',
                                    style: const TextStyle(fontSize: 11),
                                  ),
                                  style: OutlinedButton.styleFrom(
                                    visualDensity: VisualDensity.compact,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 7,
                                      vertical: 2,
                                    ),
                                  ),
                                ),
                                OutlinedButton.icon(
                                  key: const ValueKey('sales_reg_bulk_print_btn'),
                                  onPressed: () =>
                                      SalesInvoicePdfService.printBatchSalesInvoices(
                                        context,
                                        selectedBills,
                                      ),
                                  icon: const Icon(
                                    Icons.print_outlined,
                                    size: 13,
                                  ),
                                  label: Text(
                                    'Print (${selectedBills.length})',
                                    style: const TextStyle(fontSize: 11),
                                  ),
                                  style: OutlinedButton.styleFrom(
                                    visualDensity: VisualDensity.compact,
                                    foregroundColor: const Color(0xFF0F766E),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 7,
                                      vertical: 2,
                                    ),
                                  ),
                                ),
                                OutlinedButton.icon(
                                  key: const ValueKey(
                                    'sales_reg_bulk_print_single_btn',
                                  ),
                                  onPressed: () =>
                                      SalesInvoicePdfService.printBatchSalesInvoices(
                                        context,
                                        selectedBills,
                                        singleCopy: true,
                                      ),
                                  icon: const Icon(
                                    Icons.article_outlined,
                                    size: 13,
                                  ),
                                  label: Text(
                                    '1 Copy (${selectedBills.length})',
                                    style: const TextStyle(fontSize: 11),
                                  ),
                                  style: OutlinedButton.styleFrom(
                                    visualDensity: VisualDensity.compact,
                                    foregroundColor: TallyPalette.navyHeader,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 7,
                                      vertical: 2,
                                    ),
                                  ),
                                ),
                                OutlinedButton.icon(
                                  key: const ValueKey('sales_reg_load_sheet_btn'),
                                  onPressed: () =>
                                      _openLoadSheetForSelectedBills(
                                        selectedBills,
                                      ),
                                  icon: const Icon(
                                    Icons.assignment_outlined,
                                    size: 13,
                                  ),
                                  label: Text(
                                    'Load Sheet (${selectedBills.length})',
                                    style: const TextStyle(fontSize: 11),
                                  ),
                                  style: OutlinedButton.styleFrom(
                                    visualDensity: VisualDensity.compact,
                                    foregroundColor: const Color(0xFF92400E),
                                    backgroundColor: const Color(0xFFFEF3C7),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 7,
                                      vertical: 2,
                                    ),
                                  ),
                                ),
                                OutlinedButton.icon(
                                  key: const ValueKey(
                                    'sales_reg_bulk_cancel_btn',
                                  ),
                                  onPressed: () =>
                                      _confirmBatchCancelSalesBills(
                                        context,
                                        provider,
                                        selectedBills,
                                      ),
                                  icon: const Icon(
                                    Icons.cancel_outlined,
                                    size: 13,
                                  ),
                                  label: Text(
                                    'Cancel (${selectedBills.length})',
                                    style: const TextStyle(fontSize: 11),
                                  ),
                                  style: OutlinedButton.styleFrom(
                                    visualDensity: VisualDensity.compact,
                                    foregroundColor: AppTheme.balanceDueColor,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 7,
                                      vertical: 2,
                                    ),
                                  ),
                                ),
                              ],
                              if (provider.canDeleteInvoices) OutlinedButton.icon(
                                key: const ValueKey(
                                  'sales_reg_bulk_delete_btn',
                                ),
                                onPressed: () => _confirmBatchDeleteSalesBills(
                                  context,
                                  provider,
                                  selectedAnyBills,
                                ),
                                icon: const Icon(
                                  Icons.delete_outline_rounded,
                                  size: 13,
                                ),
                                label: Text(
                                  'Delete (${selectedAnyBills.length})',
                                  style: const TextStyle(fontSize: 11),
                                ),
                                style: OutlinedButton.styleFrom(
                                  visualDensity: VisualDensity.compact,
                                  foregroundColor: const Color(0xFF991B1B),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 7,
                                    vertical: 2,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ] else ...[
                        FilledButton.icon(
                          onPressed: _openManualSalesKeyboard,
                          icon: const Icon(Icons.add_rounded, size: 15),
                          label: const Text(
                            'Add Sales (A)',
                            style: TextStyle(fontSize: 11.5),
                          ),
                          style: FilledButton.styleFrom(
                            backgroundColor: TallyPalette.navyHeader,
                            visualDensity: VisualDensity.compact,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 5,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                if (!isWide)
                  Container(
                    width: double.infinity,
                    color: TallyPalette.fKeyPanelBg,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          for (final a in sideActions)
                            Padding(
                              padding: const EdgeInsets.only(right: 6),
                              child: OutlinedButton(
                                key: a.buttonKey,
                                onPressed: a.enabled ? a.onPressed : null,
                                style: OutlinedButton.styleFrom(
                                  visualDensity: VisualDensity.compact,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 4,
                                  ),
                                  backgroundColor: a.highlighted
                                      ? TallyPalette.focusGold
                                      : Colors.white,
                                ),
                                child: Text(
                                  '${a.keyCode}: ${a.label}',
                                  style: const TextStyle(fontSize: 10.5),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                const Divider(height: 1, color: TallyPalette.borderSlate),

                // Main Spreadsheet Area + Right Tally F-Key Rail
                Expanded(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(
                        child: Column(
                          children: [
                            // Tally Voucher Column Header Row
                            Container(
                              height: 30,
                              decoration: const BoxDecoration(
                                color: Color(0xFFF1F5F9),
                                border: Border(
                                  bottom: BorderSide(
                                    color: Color(0xFF94A3B8),
                                    width: 1,
                                  ),
                                ),
                              ),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                              ),
                              child: Row(
                                children: [
                                  SizedBox(
                                    width: 30,
                                    child: Tooltip(
                                      message:
                                          'Select All / Clear All (Ctrl+A)',
                                      child: Checkbox(
                                        key: const ValueKey(
                                          'sales_reg_select_all_checkbox',
                                        ),
                                        tristate: true,
                                        value: selectAllTriState,
                                        visualDensity: VisualDensity.compact,
                                        materialTapTargetSize:
                                            MaterialTapTargetSize.shrinkWrap,
                                        onChanged: bills.isEmpty
                                            ? null
                                            : (_) =>
                                                  toggleSelectAll(!allSelected),
                                      ),
                                    ),
                                  ),
                                  if (isTabular)
                                    const SizedBox(
                                      width: 72,
                                      child: Text(
                                        'Date',
                                        style: TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w800,
                                          color: TallyPalette.textDark,
                                        ),
                                      ),
                                    ),
                                  const Expanded(
                                    child: Text(
                                      'Particulars',
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w800,
                                        color: TallyPalette.textDark,
                                      ),
                                    ),
                                  ),
                                  if (isTabular) ...[
                                    const SizedBox(
                                      width: 52,
                                      child: Text(
                                        'Vch Type',
                                        textAlign: TextAlign.center,
                                        style: TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w800,
                                          color: TallyPalette.textDark,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(
                                      width: 106,
                                      child: Text(
                                        'Vch No.',
                                        style: TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w800,
                                          color: TallyPalette.textDark,
                                        ),
                                      ),
                                    ),
                                  ],
                                  const SizedBox(
                                    width: 86,
                                    child: Text(
                                      'Debit Amount',
                                      textAlign: TextAlign.right,
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w800,
                                        color: TallyPalette.textDark,
                                      ),
                                    ),
                                  ),
                                  if (isTabular)
                                    const SizedBox(
                                      width: 184,
                                      child: Text(
                                        'Actions',
                                        textAlign: TextAlign.right,
                                        style: TextStyle(
                                          fontSize: 10.5,
                                          fontWeight: FontWeight.w700,
                                          color: TallyPalette.textMuted,
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),

                            // Spreadsheet Voucher Rows
                            Expanded(
                              child: bills.isEmpty
                                  ? Center(
                                      child: Text(
                                        _salesRegAllDates
                                            ? 'No Sales Bills recorded for $_activeFirm yet.\nConvert a Booked Order or press A / Add Sales to create a voucher.'
                                            : 'No Sales Bills found for $_activeFirm on ${DateFormat('dd MMM yyyy').format(_salesRegDate)}.',
                                        textAlign: TextAlign.center,
                                        style: const TextStyle(
                                          color: TallyPalette.textMuted,
                                        ),
                                      ),
                                    )
                                  : ListView.builder(
                                      itemCount: bills.length,
                                      itemBuilder: (ctx, i) {
                                        final sb = bills[i];
                                        final disp = provider
                                            .getDispatchForBill(
                                              sb.pendingBillId,
                                            );
                                        final isCancelled =
                                            sb.status.trim().toLowerCase() ==
                                            'cancelled';
                                        final isSelected = _selectedSalesRegIds
                                            .contains(sb.id);
                                        final isCursor = i == cursorIdx;
                                        final isExpanded =
                                            _salesRegExpandedId == sb.id;
                                        final rowBg = isCursor
                                            ? TallyPalette.focusGold
                                            : (isCancelled
                                                  ? const Color(0xFFFFF1F2)
                                                  : (isSelected
                                                        ? const Color(
                                                            0xFFECFDF5,
                                                          )
                                                        : (i.isEven
                                                              ? Colors.white
                                                              : const Color(
                                                                  0xFFF8FAFC,
                                                                ))));
                                        return Column(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Container(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                    horizontal: 8,
                                                    vertical: 4,
                                                  ),
                                              decoration: BoxDecoration(
                                                color: rowBg,
                                                border: isCursor
                                                    ? null
                                                    : const Border(
                                                        bottom: BorderSide(
                                                          color: Color(
                                                            0xFFE2E8F0,
                                                          ),
                                                          width: 0.6,
                                                        ),
                                                      ),
                                              ),
                                              child: Row(
                                                children: [
                                                  SizedBox(
                                                    width: 30,
                                                    child: Checkbox(
                                                      key: ValueKey(
                                                        'sales_reg_select_${sb.id}',
                                                      ),
                                                      value: isSelected,
                                                      visualDensity:
                                                          VisualDensity.compact,
                                                      materialTapTargetSize:
                                                          MaterialTapTargetSize
                                                              .shrinkWrap,
                                                      onChanged: (v) {
                                                        setState(() {
                                                          _salesRegCursorIdx =
                                                              i;
                                                          if (v == true) {
                                                            _selectedSalesRegIds
                                                                .add(sb.id);
                                                          } else {
                                                            _selectedSalesRegIds
                                                                .remove(sb.id);
                                                          }
                                                        });
                                                      },
                                                    ),
                                                  ),
                                                  Expanded(
                                                    child: InkWell(
                                                      onTap: () {
                                                        setState(
                                                          () =>
                                                              _salesRegCursorIdx =
                                                                  i,
                                                        );
                                                        _salesRegFocusNode
                                                            .requestFocus();
                                                      },
                                                      child: Row(
                                                        children: [
                                                          if (isTabular)
                                                            SizedBox(
                                                              width: 72,
                                                              child: Text(
                                                                DateFormat(
                                                                  'd-MMM-yy',
                                                                ).format(
                                                                  sb.billDate,
                                                                ),
                                                                style: TextStyle(
                                                                  fontSize:
                                                                      11.5,
                                                                  fontWeight:
                                                                      isCursor
                                                                      ? FontWeight
                                                                            .w700
                                                                      : FontWeight
                                                                            .w500,
                                                                  color: TallyPalette
                                                                      .textDark,
                                                                ),
                                                              ),
                                                            ),
                                                          Expanded(
                                                            child: Column(
                                                              crossAxisAlignment:
                                                                  CrossAxisAlignment
                                                                      .start,
                                                              mainAxisSize:
                                                                  MainAxisSize
                                                                      .min,
                                                              children: [
                                                                Text(
                                                                  provider.formatBillingDisplay(
                                                                    sb.shopName,
                                                                  ),
                                                                  maxLines: 1,
                                                                  overflow:
                                                                      TextOverflow
                                                                          .ellipsis,
                                                                  style: TextStyle(
                                                                    fontSize:
                                                                        12,
                                                                    fontWeight:
                                                                        isCursor
                                                                        ? FontWeight
                                                                              .w900
                                                                        : FontWeight
                                                                              .w700,
                                                                    color: TallyPalette
                                                                        .textDark,
                                                                  ),
                                                                ),
                                                                Text(
                                                                  isTabular
                                                                      ? '${provider.formatBillingDisplay(sb.routeName)} • ${sb.items.length} items (${sb.totalUnits} UT) • ${disp != null ? "Driver: ${provider.formatBillingDisplay(disp.driverName)}" : "Ready"}${isCancelled ? " • CANCELLED" : sb.status == "Reserved" ? " • RESERVED / BLANK" : ""}'
                                                                      : '${DateFormat('d-MMM').format(sb.billDate)} • #${sb.billNumber} • ${sb.totalUnits} UT${isCancelled ? " • CANCELLED" : sb.status == "Reserved" ? " • RESERVED / BLANK" : ""}',
                                                                  maxLines: 1,
                                                                  overflow:
                                                                      TextOverflow
                                                                          .ellipsis,
                                                                  style: TextStyle(
                                                                    fontSize:
                                                                        10,
                                                                    color:
                                                                        isCancelled
                                                                        ? AppTheme
                                                                              .balanceDueColor
                                                                        : (isCursor
                                                                              ? TallyPalette.textDark.withValues(
                                                                                  alpha: 0.78,
                                                                                )
                                                                              : TallyPalette.textMuted),
                                                                  ),
                                                                ),
                                                                TallyTransferBadge.sales(sb),
                                                              ],
                                                            ),
                                                          ),
                                                          if (isTabular) ...[
                                                            SizedBox(
                                                              width: 52,
                                                              child: Text(
                                                                'Sales',
                                                                textAlign:
                                                                    TextAlign
                                                                        .center,
                                                                style: TextStyle(
                                                                  fontSize: 11,
                                                                  fontWeight:
                                                                      isCursor
                                                                      ? FontWeight
                                                                            .w700
                                                                      : FontWeight
                                                                            .w500,
                                                                  color: TallyPalette
                                                                      .textDark,
                                                                ),
                                                              ),
                                                            ),
                                                            SizedBox(
                                                              width: 106,
                                                              child: Text(
                                                                sb.billNumber,
                                                                maxLines: 1,
                                                                overflow:
                                                                    TextOverflow
                                                                        .ellipsis,
                                                                style: TextStyle(
                                                                  fontSize:
                                                                      11.5,
                                                                  fontWeight:
                                                                      isCursor
                                                                      ? FontWeight
                                                                            .w800
                                                                      : FontWeight
                                                                            .w600,
                                                                  color: TallyPalette
                                                                      .textDark,
                                                                ),
                                                              ),
                                                            ),
                                                          ],
                                                          SizedBox(
                                                            width: 86,
                                                            child: Text(
                                                              CurrencyFormatter.format(
                                                                sb.grandTotal,
                                                              ),
                                                              textAlign:
                                                                  TextAlign
                                                                      .right,
                                                              style: TextStyle(
                                                                fontSize: 12,
                                                                fontWeight:
                                                                    FontWeight
                                                                        .w800,
                                                                fontFeatures:
                                                                    const [
                                                                      FontFeature.tabularFigures(),
                                                                    ],
                                                                color: isCursor
                                                                    ? TallyPalette
                                                                          .textDark
                                                                    : const Color(
                                                                        0xFF15803D,
                                                                      ),
                                                              ),
                                                            ),
                                                          ),
                                                        ],
                                                      ),
                                                    ),
                                                  ),
                                                  if (isTabular)
                                                    SizedBox(
                                                      width: 184,
                                                      child: buildRowActions(
                                                        sb,
                                                        i,
                                                        false,
                                                      ),
                                                    ),
                                                ],
                                              ),
                                            ),
                                            if (!isTabular)
                                              Container(
                                                width: double.infinity,
                                                color: rowBg,
                                                padding:
                                                    const EdgeInsets.fromLTRB(
                                                      38,
                                                      0,
                                                      8,
                                                      4,
                                                    ),
                                                child: buildRowActions(
                                                  sb,
                                                  i,
                                                  true,
                                                ),
                                              ),
                                            if (isExpanded)
                                              Container(
                                                width: double.infinity,
                                                color: TallyPalette
                                                    .focusGoldSoft
                                                    .withValues(alpha: 0.45),
                                                padding:
                                                    const EdgeInsets.fromLTRB(
                                                      36,
                                                      6,
                                                      14,
                                                      8,
                                                    ),
                                                child: Column(
                                                  crossAxisAlignment:
                                                      CrossAxisAlignment.start,
                                                  children: [
                                                    for (final it in sb.items)
                                                      Padding(
                                                        padding:
                                                            const EdgeInsets.symmetric(
                                                              vertical: 1.5,
                                                            ),
                                                        child: Row(
                                                          children: [
                                                            Expanded(
                                                              child: Text(
                                                                '• ${it.isSchemeFree ? it.tallyBillDisplayNameWithBatch : it.tallyBillDisplayName} (${it.cases}C ${it.units}U = ${it.totalUnits} ${it.unit})',
                                                                style: const TextStyle(
                                                                  fontSize: 11,
                                                                  color: TallyPalette
                                                                      .textDark,
                                                                ),
                                                              ),
                                                            ),
                                                            Text(
                                                              'Rate ${it.rate.toStringAsFixed(2)} • GST ${it.gstPercent.toInt()}% • ${CurrencyFormatter.format(it.lineTotal)}',
                                                              style: const TextStyle(
                                                                fontSize: 11,
                                                                fontWeight:
                                                                    FontWeight
                                                                        .w700,
                                                              ),
                                                            ),
                                                          ],
                                                        ),
                                                      ),
                                                  ],
                                                ),
                                              ),
                                          ],
                                        );
                                      },
                                    ),
                            ),

                            // Anchored Bottom Grand Total Strip (Tally Style)
                            Container(
                              height: 28,
                              decoration: const BoxDecoration(
                                color: Color(0xFFF8FAFC),
                                border: Border(
                                  top: BorderSide(
                                    color: Color(0xFF94A3B8),
                                    width: 1,
                                  ),
                                ),
                              ),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                              ),
                              child: Row(
                                children: [
                                  const Text(
                                    'Total :',
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w800,
                                      color: TallyPalette.textDark,
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      '${activeBills.length} Active • $filteredTotalUnits PCS • ${cancelledBills.length} Canceled (${CurrencyFormatter.format(cancelledTotalAmount)})',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w600,
                                        color: TallyPalette.textMuted,
                                      ),
                                    ),
                                  ),
                                  SizedBox(
                                    width: 100,
                                    child: Text(
                                      CurrencyFormatter.format(
                                        filteredTotalAmount,
                                      ),
                                      textAlign: TextAlign.right,
                                      style: const TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w900,
                                        fontFeatures: [
                                          FontFeature.tabularFigures(),
                                        ],
                                        color: TallyPalette.textDark,
                                      ),
                                    ),
                                  ),
                                  if (isTabular) const SizedBox(width: 156),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (isWide)
                        TallyFKeyRailPane(sideActions: sideActions, width: 124),
                    ],
                  ),
                ),

                // Classic Tally Bottom Function Keycap Strip
                Container(
                  height: 28,
                  width: double.infinity,
                  decoration: const BoxDecoration(
                    color: TallyPalette.listPanelBg,
                    border: Border(
                      top: BorderSide(color: Color(0xFF94A3B8), width: 1),
                    ),
                  ),
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        _SalesRegKeycap(
                          keyCode: 'Q',
                          label: 'Back',
                          onTap: () =>
                              setState(() => _salesMode = _SalesSubMode.menu),
                        ),
                        _SalesRegKeycap(
                          keyCode: 'Enter',
                          label: 'Alter',
                          onTap: cursorBill == null
                              ? null
                              : () => _openSalesBillEditDialog(cursorBill),
                        ),
                        _SalesRegKeycap(
                          keyCode: 'Space',
                          label: 'Select',
                          onTap: cursorBill == null
                              ? null
                              : () => setState(() {
                                  if (_selectedSalesRegIds.contains(
                                    cursorBill.id,
                                  )) {
                                    _selectedSalesRegIds.remove(cursorBill.id);
                                  } else {
                                    _selectedSalesRegIds.add(cursorBill.id);
                                  }
                                }),
                        ),
                        _SalesRegKeycap(
                          keyCode: 'A',
                          label: 'Add Vch',
                          onTap: _openManualSalesKeyboard,
                        ),
                        _SalesRegKeycap(
                          keyCode: 'V',
                          label: 'Preview',
                          onTap: cursorBill == null
                              ? null
                              : () =>
                                    SalesInvoicePdfService.showSalesInvoicePreviewDialog(
                                      context,
                                      cursorBill,
                                    ),
                        ),
                        _SalesRegKeycap(
                          keyCode: 'P',
                          label: 'Print',
                          onTap: cursorBill == null
                              ? null
                              : () => SalesInvoicePdfService.printSalesInvoice(
                                  context,
                                  cursorBill,
                                ),
                        ),
                        _SalesRegKeycap(
                          keyCode: 'I',
                          label: 'Items',
                          onTap: cursorBill == null
                              ? null
                              : () => setState(
                                  () => _salesRegExpandedId =
                                      _salesRegExpandedId == cursorBill.id
                                      ? null
                                      : cursorBill.id,
                                ),
                        ),
                        _SalesRegKeycap(
                          keyCode: 'C',
                          label: 'Cancel',
                          onTap: cursorBill == null
                              ? null
                              : () => _confirmCancelSingleSalesBill(
                                  provider,
                                  cursorBill,
                                ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Future<void> _pickItemWisePeriod() async {
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2020),
      lastDate: DateTime(2100),
      initialDateRange: DateTimeRange(start: _itemWiseFrom, end: _itemWiseTo),
      helpText: 'Item-wise Sales Period',
      saveText: 'Apply',
    );
    if (picked == null || !mounted) return;
    setState(() {
      _itemWiseAllDates = false;
      _itemWiseFrom = DateUtils.dateOnly(picked.start);
      _itemWiseTo = DateUtils.dateOnly(picked.end);
    });
  }

  String get _itemWisePeriodLabel => _itemWiseAllDates
      ? 'All Dates'
      : '${DateFormat('d-MMM-yy').format(_itemWiseFrom)} to ${DateFormat('d-MMM-yy').format(_itemWiseTo)}';

  List<_ItemWiseSaleRow> _buildItemWiseSaleRows(CollectionProvider provider) {
    final from = DateUtils.dateOnly(_itemWiseFrom);
    final to = DateUtils.dateOnly(_itemWiseTo);
    final byKey = <String, _ItemWiseSaleRow>{};
    for (final bill in provider.salesBills) {
      if (bill.firm != _activeFirm) continue;
      if (bill.status.toLowerCase() == 'cancelled') continue;
      if (!_itemWiseAllDates) {
        final billDay = DateUtils.dateOnly(bill.billDate);
        if (billDay.isBefore(from) || billDay.isAfter(to)) continue;
      }
      for (final line in bill.items) {
        final key =
            '${line.productId}|${line.variantLabel ?? ''}|${line.unit}|${line.safeUnitsPerCase}';
        final row = byKey.putIfAbsent(
          key,
          () => _ItemWiseSaleRow(
            key: key,
            firm: _activeFirm,
            productId: line.productId,
            variantLabel: line.variantLabel,
            name: line.displayName,
            unit: line.unit,
            unitsPerCase: line.safeUnitsPerCase,
            company: line.company,
            category: line.category,
          ),
        );
        row.add(bill, line);
      }
    }
    final query = MarathiSearchHelper.prepareQuery(_itemWiseSearch);
    final rows = byKey.values.where((row) {
      return query.matchesFields([row.name, row.company, row.category]);
    }).toList();
    rows.sort(
      (a, b) => _itemWiseSortByAmount
          ? b.amount.compareTo(a.amount)
          : b.totalUnits.compareTo(a.totalUnits),
    );
    return rows;
  }

  Widget _buildItemWiseSalesTab(CollectionProvider provider) {
    final rows = _buildItemWiseSaleRows(provider);
    final totalVouchers = rows.fold<int>(0, (s, r) => s + r.billCount);
    final totalAmount = rows.fold<double>(0.0, (s, r) => s + r.amount);
    final totalGst = rows.fold<double>(0.0, (s, r) => s + r.gst);

    return Container(
      key: const ValueKey('item_wise_sales_register'),
      decoration: BoxDecoration(
        color: TallyPalette.paperBg,
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: TallyPalette.borderSlate),
      ),
      clipBehavior: Clip.antiAlias,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final isWide = constraints.maxWidth >= 900;
          final isTabular = constraints.maxWidth >= 640;
          return Column(
            children: [
              Container(
                color: TallyPalette.subHeaderIce,
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 5,
                ),
                child: Row(
                  children: [
                    const Text(
                      'Item-wise Sales Register',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w900,
                        color: TallyPalette.textDark,
                      ),
                    ),
                    const SizedBox(width: 8),
                    if (isWide)
                      Expanded(
                        child: Center(
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: TallyPalette.navyHeader,
                              borderRadius: BorderRadius.circular(3),
                            ),
                            child: Text(
                              _activeFirm.toUpperCase(),
                              style: const TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w800,
                                color: Colors.white,
                                letterSpacing: 0.4,
                              ),
                            ),
                          ),
                        ),
                      )
                    else
                      const Spacer(),
                    InkWell(
                      onTap: _pickItemWisePeriod,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            Icons.calendar_month_outlined,
                            size: 12,
                            color: TallyPalette.navyHeader,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            _itemWisePeriodLabel,
                            style: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w800,
                              color: TallyPalette.navyHeader,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              Container(
                color: const Color(0xFFF8FAFC),
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 6,
                ),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    SizedBox(
                      width: isWide ? 230 : 165,
                      height: 30,
                      child: TextField(
                        key: const ValueKey('item_wise_sales_search'),
                        controller: _itemWiseSearchCtrl,
                        onChanged: (v) => setState(() => _itemWiseSearch = v),
                        style: const TextStyle(fontSize: 12),
                        decoration: const InputDecoration(
                          hintText: 'Search stock item...',
                          prefixIcon: Icon(Icons.search, size: 15),
                          isDense: true,
                          contentPadding: EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 6,
                          ),
                          filled: true,
                          fillColor: Colors.white,
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                    _TallyFilterButton(
                      label: 'Period',
                      isSelected: !_itemWiseAllDates,
                      icon: Icons.date_range_rounded,
                      onTap: _pickItemWisePeriod,
                    ),
                    _TallyFilterButton(
                      label: 'All Dates',
                      isSelected: _itemWiseAllDates,
                      icon: Icons.event_available_rounded,
                      onTap: () => setState(() => _itemWiseAllDates = true),
                    ),
                    _TallyFilterButton(
                      label: 'By Amount',
                      isSelected: _itemWiseSortByAmount,
                      icon: Icons.sort_rounded,
                      onTap: () => setState(() => _itemWiseSortByAmount = true),
                    ),
                    _TallyFilterButton(
                      label: 'By Qty',
                      isSelected: !_itemWiseSortByAmount,
                      icon: Icons.stacked_bar_chart_rounded,
                      onTap: () =>
                          setState(() => _itemWiseSortByAmount = false),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF0FDF4),
                        borderRadius: BorderRadius.circular(4),
                        border: Border.all(color: const Color(0xFFBBF7D0)),
                      ),
                      child: Text(
                        '${rows.length} Items • $totalVouchers Vch • ${CurrencyFormatter.format(totalAmount)}',
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF15803D),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Container(
                height: 30,
                decoration: const BoxDecoration(
                  color: Color(0xFFF1F5F9),
                  border: Border(
                    bottom: BorderSide(color: Color(0xFF94A3B8), width: 1),
                  ),
                ),
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'Stock Item',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          color: TallyPalette.textDark,
                        ),
                      ),
                    ),
                    SizedBox(
                      width: isTabular ? 108 : 0,
                      child: isTabular
                          ? const Text(
                              'Quantity',
                              textAlign: TextAlign.right,
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w800,
                                color: TallyPalette.textDark,
                              ),
                            )
                          : const SizedBox.shrink(),
                    ),
                    if (isTabular)
                      const SizedBox(
                        width: 108,
                        child: Text(
                          'Cur Stock',
                          textAlign: TextAlign.right,
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                            color: TallyPalette.textDark,
                          ),
                        ),
                      ),
                    if (isTabular)
                      const SizedBox(
                        width: 88,
                        child: Text(
                          'Rate',
                          textAlign: TextAlign.right,
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                            color: TallyPalette.textDark,
                          ),
                        ),
                      ),
                    if (isWide)
                      const SizedBox(
                        width: 108,
                        child: Text(
                          'Taxable',
                          textAlign: TextAlign.right,
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                            color: TallyPalette.textDark,
                          ),
                        ),
                      ),
                    if (isWide)
                      const SizedBox(
                        width: 88,
                        child: Text(
                          'GST',
                          textAlign: TextAlign.right,
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                            color: TallyPalette.textDark,
                          ),
                        ),
                      ),
                    const SizedBox(
                      width: 112,
                      child: Text(
                        'Amount',
                        textAlign: TextAlign.right,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          color: TallyPalette.textDark,
                        ),
                      ),
                    ),
                    if (isTabular)
                      const SizedBox(
                        width: 46,
                        child: Text(
                          'Vch',
                          textAlign: TextAlign.right,
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                            color: TallyPalette.textMuted,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              Expanded(
                child: rows.isEmpty
                    ? Center(
                        child: Text(
                          'No item-wise sales found for $_activeFirm.\n'
                          '${_itemWiseAllDates ? 'Record a Sales Bill to see stock item movement here.' : 'Try a different period or tap All Dates.'}',
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: TallyPalette.textMuted),
                        ),
                      )
                    : ListView.builder(
                        itemCount: rows.length,
                        itemBuilder: (ctx, i) {
                          final row = rows[i];
                          final rowBg = i.isEven
                              ? Colors.white
                              : const Color(0xFFF8FAFC);
                          return InkWell(
                            key: ValueKey('item_wise_sale_row_$i'),
                            onTap: () => _showItemWiseDrilldown(provider, row),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 5,
                              ),
                              decoration: BoxDecoration(
                                color: rowBg,
                                border: const Border(
                                  bottom: BorderSide(
                                    color: Color(0xFFE2E8F0),
                                    width: 0.6,
                                  ),
                                ),
                              ),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: isTabular
                                        ? Tooltip(
                                            message: row.name,
                                            child: Text(
                                              row.name,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(
                                                fontSize: 11.5,
                                                fontWeight: FontWeight.w700,
                                                color: TallyPalette.textDark,
                                              ),
                                            ),
                                          )
                                        : Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Text(
                                                row.name,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: const TextStyle(
                                                  fontSize: 11.5,
                                                  fontWeight: FontWeight.w700,
                                                  color: TallyPalette.textDark,
                                                ),
                                              ),
                                              const SizedBox(height: 1),
                                              Text(
                                                '${row.qtyLabel} • Stk ${row.currentStockLabel} • ${CurrencyFormatter.format(row.avgRate, showDecimals: true)}/unit • ${row.billCount} Vch',
                                                style: const TextStyle(
                                                  fontSize: 9.5,
                                                  color: TallyPalette.textMuted,
                                                ),
                                              ),
                                            ],
                                          ),
                                  ),
                                  SizedBox(
                                    width: isTabular ? 108 : 0,
                                    child: isTabular
                                        ? Text(
                                            row.qtyLabel,
                                            textAlign: TextAlign.right,
                                            style: const TextStyle(
                                              fontSize: 11,
                                              fontWeight: FontWeight.w600,
                                              color: TallyPalette.textDark,
                                            ),
                                          )
                                        : const SizedBox.shrink(),
                                  ),
                                  if (isTabular)
                                    SizedBox(
                                      width: 108,
                                      child: Text(
                                        row.currentStockLabel,
                                        textAlign: TextAlign.right,
                                        style: TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w700,
                                          color: row.currentStockUnits <= 0.0001
                                              ? const Color(0xFFDC2626)
                                              : const Color(0xFF0F766E),
                                        ),
                                      ),
                                    ),
                                  if (isTabular)
                                    SizedBox(
                                      width: 88,
                                      child: Text(
                                        CurrencyFormatter.format(
                                          row.avgRate,
                                          showDecimals: true,
                                        ),
                                        textAlign: TextAlign.right,
                                        style: const TextStyle(
                                          fontSize: 11,
                                          color: TallyPalette.textMuted,
                                        ),
                                      ),
                                    ),
                                  if (isWide)
                                    SizedBox(
                                      width: 108,
                                      child: Text(
                                        CurrencyFormatter.format(row.taxable),
                                        textAlign: TextAlign.right,
                                        style: const TextStyle(
                                          fontSize: 11,
                                          color: TallyPalette.textMuted,
                                        ),
                                      ),
                                    ),
                                  if (isWide)
                                    SizedBox(
                                      width: 88,
                                      child: Text(
                                        CurrencyFormatter.format(row.gst),
                                        textAlign: TextAlign.right,
                                        style: const TextStyle(
                                          fontSize: 11,
                                          color: TallyPalette.textMuted,
                                        ),
                                      ),
                                    ),
                                  SizedBox(
                                    width: 112,
                                    child: Text(
                                      CurrencyFormatter.format(row.amount),
                                      textAlign: TextAlign.right,
                                      style: const TextStyle(
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w800,
                                        color: TallyPalette.textDark,
                                      ),
                                    ),
                                  ),
                                  if (isTabular)
                                    SizedBox(
                                      width: 46,
                                      child: Text(
                                        '${row.billCount}',
                                        textAlign: TextAlign.right,
                                        style: const TextStyle(
                                          fontSize: 10.5,
                                          color: TallyPalette.textMuted,
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
              ),
              Container(
                decoration: const BoxDecoration(
                  color: TallyPalette.subHeaderIce,
                  border: Border(
                    top: BorderSide(color: TallyPalette.navyHeader, width: 0.8),
                  ),
                ),
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 5,
                ),
                child: Row(
                  children: [
                    Text(
                      '${rows.length} Stock Items',
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w900,
                        color: TallyPalette.textDark,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Text(
                      '$totalVouchers Vouchers',
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: TallyPalette.textMuted,
                      ),
                    ),
                    const Spacer(),
                    if (isWide)
                      Padding(
                        padding: const EdgeInsets.only(right: 10),
                        child: Text(
                          'GST ${CurrencyFormatter.format(totalGst)}',
                          style: const TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                            color: TallyPalette.textMuted,
                          ),
                        ),
                      ),
                    Text(
                      'Total ${CurrencyFormatter.format(totalAmount)}',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w900,
                        color: TallyPalette.navyHeader,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  void _showItemWiseDrilldown(
    CollectionProvider provider,
    _ItemWiseSaleRow row,
  ) {
    final entries = [...row.entries]
      ..sort((a, b) => SalesBillModel.compareBySerialDesc(a.bill, b.bill));
    showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        insetPadding: const EdgeInsets.all(14),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(2),
          side: const BorderSide(color: TallyPalette.navyHeader),
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 780, maxHeight: 580),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                color: TallyPalette.navyHeader,
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 9,
                ),
                child: Row(
                  children: [
                    const Icon(
                      Icons.inventory_2_outlined,
                      color: Colors.white,
                      size: 18,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Text(
                            'ITEM-WISE SALES • VOUCHER BREAKUP',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w800,
                              color: TallyPalette.subHeaderIce,
                              letterSpacing: 0.4,
                            ),
                          ),
                          Text(
                            row.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w800,
                              color: Colors.white,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.pop(ctx),
                      icon: const Icon(
                        Icons.close_rounded,
                        color: Colors.white,
                        size: 18,
                      ),
                      visualDensity: VisualDensity.compact,
                      tooltip: 'Close',
                    ),
                  ],
                ),
              ),
              Container(
                color: TallyPalette.subHeaderIce,
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                child: Wrap(
                  spacing: 14,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      _activeFirm,
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        color: TallyPalette.textDark,
                      ),
                    ),
                    Text(
                      _itemWisePeriodLabel,
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: TallyPalette.textDark,
                      ),
                    ),
                    Text(
                      'Qty ${row.qtyLabel}',
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: TallyPalette.textDark,
                      ),
                    ),
                    Text(
                      'Cur Stock ${row.currentStockLabel}',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        color: row.currentStockUnits <= 0.0001
                            ? const Color(0xFFDC2626)
                            : const Color(0xFF0F766E),
                      ),
                    ),
                    Text(
                      'Taxable ${CurrencyFormatter.format(row.taxable)}',
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: TallyPalette.textDark,
                      ),
                    ),
                    Text(
                      'GST ${CurrencyFormatter.format(row.gst)}',
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: TallyPalette.textDark,
                      ),
                    ),
                    Text(
                      'Amount ${CurrencyFormatter.format(row.amount)}',
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w900,
                        color: TallyPalette.navyHeader,
                      ),
                    ),
                  ],
                ),
              ),
              Container(
                height: 27,
                color: const Color(0xFFF1F5F9),
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: const Row(
                  children: [
                    SizedBox(
                      width: 70,
                      child: Text(
                        'Date',
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w800,
                          color: TallyPalette.textDark,
                        ),
                      ),
                    ),
                    Expanded(
                      child: Text(
                        'Voucher / Party',
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w800,
                          color: TallyPalette.textDark,
                        ),
                      ),
                    ),
                    SizedBox(
                      width: 96,
                      child: Text(
                        'Qty',
                        textAlign: TextAlign.right,
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w800,
                          color: TallyPalette.textDark,
                        ),
                      ),
                    ),
                    SizedBox(
                      width: 74,
                      child: Text(
                        'Rate',
                        textAlign: TextAlign.right,
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w800,
                          color: TallyPalette.textDark,
                        ),
                      ),
                    ),
                    SizedBox(
                      width: 92,
                      child: Text(
                        'Amount',
                        textAlign: TextAlign.right,
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w800,
                          color: TallyPalette.textDark,
                        ),
                      ),
                    ),
                    SizedBox(width: 58),
                  ],
                ),
              ),
              Flexible(
                child: entries.isEmpty
                    ? const Padding(
                        padding: EdgeInsets.all(24),
                        child: Center(child: Text('No vouchers found.')),
                      )
                    : ListView.builder(
                        itemCount: entries.length,
                        itemBuilder: (_, i) {
                          final entry = entries[i];
                          final line = entry.line;
                          return Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 5,
                            ),
                            decoration: BoxDecoration(
                              color: i.isEven
                                  ? Colors.white
                                  : const Color(0xFFF8FAFC),
                              border: const Border(
                                bottom: BorderSide(
                                  color: Color(0xFFE2E8F0),
                                  width: 0.6,
                                ),
                              ),
                            ),
                            child: Row(
                              children: [
                                SizedBox(
                                  width: 70,
                                  child: Text(
                                    DateFormat(
                                      'd-MMM-yy',
                                    ).format(entry.bill.billDate),
                                    style: const TextStyle(
                                      fontSize: 10.5,
                                      color: TallyPalette.textMuted,
                                    ),
                                  ),
                                ),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        '#${entry.bill.billNumber} • ${provider.formatBillingDisplay(entry.bill.shopName)}',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w700,
                                          color: TallyPalette.textDark,
                                        ),
                                      ),
                                      Text(
                                        'Route: ${provider.formatBillingDisplay(entry.bill.routeName)}',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontSize: 9.5,
                                          color: TallyPalette.textMuted,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                SizedBox(
                                  width: 96,
                                  child: Text(
                                    _itemWiseLineQty(line),
                                    textAlign: TextAlign.right,
                                    style: const TextStyle(
                                      fontSize: 10.5,
                                      color: TallyPalette.textDark,
                                    ),
                                  ),
                                ),
                                SizedBox(
                                  width: 74,
                                  child: Text(
                                    CurrencyFormatter.format(
                                      line.rate,
                                      showDecimals: true,
                                    ),
                                    textAlign: TextAlign.right,
                                    style: const TextStyle(
                                      fontSize: 10.5,
                                      color: TallyPalette.textMuted,
                                    ),
                                  ),
                                ),
                                SizedBox(
                                  width: 92,
                                  child: Text(
                                    CurrencyFormatter.format(line.lineTotal),
                                    textAlign: TextAlign.right,
                                    style: const TextStyle(
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w800,
                                      color: TallyPalette.textDark,
                                    ),
                                  ),
                                ),
                                SizedBox(
                                  width: 56,
                                  child: Row(
                                    mainAxisAlignment: MainAxisAlignment.end,
                                    children: [
                                      Tooltip(
                                        message: 'Preview Voucher',
                                        child: InkWell(
                                          onTap: () =>
                                              SalesInvoicePdfService.showSalesInvoicePreviewDialog(
                                                ctx,
                                                entry.bill,
                                              ),
                                          child: const SizedBox(
                                            width: 24,
                                            height: 24,
                                            child: Icon(
                                              Icons.visibility_outlined,
                                              size: 15,
                                              color: TallyPalette.navyHeader,
                                            ),
                                          ),
                                        ),
                                      ),
                                      Tooltip(
                                        message: 'Print Voucher',
                                        child: InkWell(
                                          onTap: () =>
                                              SalesInvoicePdfService.printSalesInvoice(
                                                ctx,
                                                entry.bill,
                                              ),
                                          child: const SizedBox(
                                            width: 24,
                                            height: 24,
                                            child: Icon(
                                              Icons.print_outlined,
                                              size: 15,
                                              color: Color(0xFF0F766E),
                                            ),
                                          ),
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
              Container(
                color: TallyPalette.subHeaderIce,
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                child: Row(
                  children: [
                    Text(
                      '${row.billCount} Vouchers • ${row.qtyLabel}',
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        color: TallyPalette.textDark,
                      ),
                    ),
                    const Spacer(),
                    Text(
                      'Total ${CurrencyFormatter.format(row.amount)}',
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w900,
                        color: TallyPalette.navyHeader,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _itemWiseLineQty(ErpBillLineItem line) {
    final parts = <String>[];
    if (line.cases > 0) parts.add('${line.cases} CS');
    if (line.units > 0 || line.cases == 0) {
      parts.add('${line.units} ${line.unit.toUpperCase()}');
    }
    return parts.join(' + ');
  }

  Future<void> _confirmBatchCancelSalesBills(
    BuildContext context,
    CollectionProvider provider,
    List<SalesBillModel> selected,
  ) async {
    if (selected.isEmpty) return;
    final messenger = ScaffoldMessenger.of(context);
    final confirm = await showDialog<bool>(
      context: context,
      builder: (dlgCtx) => AlertDialog(
        title: Text('Cancel ${selected.length} Sales Bills?'),
        content: Text(
          'Cancel ${selected.length} selected unpaid sales bill(s), restore their stock, and cancel linked orders? Bills with received payments will be left unchanged.',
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
            child: Text('Cancel (${selected.length})'),
          ),
        ],
      ),
    );
    if (confirm != true) return;
    var cancelled = 0;
    var blockedByPayment = 0;
    for (final sb in selected) {
      final result = await provider.cancelSalesBill(sb.id);
      if (result == SalesCancellationResult.cancelled) cancelled++;
      if (result == SalesCancellationResult.paymentReceived) {
        blockedByPayment++;
      }
    }
    if (mounted) {
      setState(() => _selectedSalesRegIds.clear());
      messenger.showSnackBar(
        SnackBar(
          backgroundColor: blockedByPayment > 0
              ? AppTheme.balanceDueColor
              : const Color(0xFF15803D),
          content: Text(
            '$cancelled sales bill(s) canceled; $blockedByPayment blocked because payment was received.',
          ),
        ),
      );
    }
  }

  Future<void> _confirmBatchDeleteSalesBills(
    BuildContext context,
    CollectionProvider provider,
    List<SalesBillModel> selected,
  ) async {
    if (!provider.canDeleteInvoices) return;
    if (selected.isEmpty) return;
    final messenger = ScaffoldMessenger.of(context);
    final hasSharedReceipt = selected.any(provider.hasSharedReceiptForSalesBill);
    final confirm = await showDialog<bool>(
      context: context,
      builder: (dlgCtx) => AlertDialog(
        title: Text('Delete ${selected.length} Sales Bills?'),
        content: Text(
          'Permanently delete ${selected.length} selected sales bill(s), restore stock for non-cancelled bills, and remove linked pending/dispatch/collection records across synced devices?'
          '${hasSharedReceipt ? "\n\nNote: Combined payment receipts covering remaining bills will have only the deleted bill allocations removed." : ""}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dlgCtx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFF991B1B),
            ),
            onPressed: () => Navigator.pop(dlgCtx, true),
            child: Text('Delete (${selected.length})'),
          ),
        ],
      ),
    );
    if (confirm != true) return;
    try {
      final deleted = await provider.deleteSalesBillsBulk(
        selected.map((b) => b.id).toList(),
        reverseStock: true,
        detachSharedReceipts: hasSharedReceipt,
      );
      if (mounted) {
        setState(() => _selectedSalesRegIds.clear());
        messenger.showSnackBar(
          SnackBar(
            backgroundColor: const Color(0xFF991B1B),
            content: Text('Permanently deleted $deleted sales bill(s).'),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        messenger.showSnackBar(
          SnackBar(
            backgroundColor: const Color(0xFF991B1B),
            content: Text('Could not delete selected bills: $e'),
          ),
        );
      }
    }
  }

  Widget _buildStockMasterTab(CollectionProvider provider) {
    final effectiveFirm = _activeFirm;
    final companies = [
      'All Companies',
      ...OrderCatalogService.getCompanies(effectiveFirm),
    ];
    if (!companies.contains(_stockCompanyFilter)) {
      _stockCompanyFilter = 'All Companies';
    }
    final effComp = _stockCompanyFilter == 'All Companies'
        ? null
        : _stockCompanyFilter;
    final categories = [
      'All Category',
      ...OrderCatalogService.getCategories(effectiveFirm, effComp),
    ];
    if (!categories.contains(_stockCategoryFilter)) {
      _stockCategoryFilter = 'All Category';
    }
    final effCat = _stockCategoryFilter == 'All Category'
        ? null
        : _stockCategoryFilter;
    final subcategories = [
      'All Subcategory',
      ...OrderCatalogService.getSubcategories(effectiveFirm, effComp, effCat),
    ];
    if (!subcategories.contains(_stockSubcategoryFilter)) {
      _stockSubcategoryFilter = 'All Subcategory';
    }
    final effSub = _stockSubcategoryFilter == 'All Subcategory'
        ? null
        : _stockSubcategoryFilter;

    final stockSummaryCacheKey =
        '${provider.stateRevision}|${OrderCatalogService.catalogRevision}|$effectiveFirm|$_stockQuery|$effComp|$effCat|$effSub';
    final cachedStockData =
        (_cachedStockSummaryData != null &&
            _cachedStockSummaryKey == stockSummaryCacheKey)
        ? _cachedStockSummaryData!
        : () {
            final all = OrderCatalogService.getProducts(
              firm: effectiveFirm,
              company: effComp,
              category: effCat,
              subcategory: effSub,
              query: _stockQuery,
            );
            final searchRankByProductId = {
              for (var i = 0; i < all.length; i++) all[i].id: i,
            };
            final stockSearchTokens = OrderCatalogService.tokenizeProductQuery(
              _stockQuery,
            );
            bool matchesStockSearch(
              CatalogProduct product, {
              ProductPackVariant? variant,
            }) {
              if (stockSearchTokens.isEmpty) return true;
              final corpus = OrderCatalogService.buildSearchCorpus(
                product,
                variant: variant,
              );
              return stockSearchTokens.every(
                (token) => OrderCatalogService.tokenMatchesCorpus(corpus, token),
              );
            }

            final inwardByKey = <String, int>{};
            for (final pb in provider.purchaseBills) {
              if (pb.firm != effectiveFirm) continue;
              for (final it in pb.items) {
                final baseKey = OrderItem.cartKeyFor(
                  it.productId,
                  it.variantLabel,
                );
                inwardByKey[baseKey] =
                    (inwardByKey[baseKey] ?? 0) + it.totalUnits;
              }
            }
            final outwardByKey = <String, int>{};
            for (final sb in provider.salesBills) {
              if (sb.firm != effectiveFirm) continue;
              for (final it in sb.items) {
                final baseKey = OrderItem.cartKeyFor(
                  it.productId,
                  it.variantLabel,
                );
                outwardByKey[baseKey] =
                    (outwardByKey[baseKey] ?? 0) + it.totalUnits;
              }
            }

            final flatRows =
                <
                  ({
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
                  })
                >[];

            for (final p in all) {
              if (p.hasVariants) {
                final matchingVariants = p.variants
                    .where((v) => matchesStockSearch(p, variant: v))
                    .toList();
                final variantsToShow = matchingVariants.isEmpty
                    ? p.variants
                    : matchingVariants;
                for (final v in variantsToShow) {
                  final res = p.resolveVariant(v);
                  final k = OrderItem.cartKeyFor(p.id, v.label);
                  final valRate = res.purchaseRate > 0
                      ? res.purchaseRate
                      : res.rate;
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
                if (!matchesStockSearch(p)) continue;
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
            final sumOutward = flatRows.fold<int>(
              0,
              (s, r) => s + r.outwardUnits,
            );
            final sumClosingUnits = flatRows.fold<int>(
              0,
              (s, r) => s + (r.stock > 0 ? r.stock.toInt() : 0),
            );
            final sumClosingValue = flatRows.fold<double>(
              0.0,
              (s, r) => s + r.closingValue,
            );

            final customIds = OrderCatalogService.customProducts
                .map((c) => c.id)
                .toSet();
            int priorityFor(
              ({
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
              })
              row,
            ) {
              if (row.inwardUnits > 0 || row.outwardUnits > 0) return 0;
              final hasVariantBatch = row.product
                  .batchesForVariant(row.variant?.label)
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
              if (_stockQuery.trim().isNotEmpty) {
                final searchRankCompare =
                    (searchRankByProductId[a.product.id] ?? 0).compareTo(
                      searchRankByProductId[b.product.id] ?? 0,
                    );
                if (searchRankCompare != 0) return searchRankCompare;
              }
              final forceA = OrderCatalogService.isForceSaleActiveForProduct(
                a.product,
                variant: a.variant,
              );
              final forceB = OrderCatalogService.isForceSaleActiveForProduct(
                b.product,
                variant: b.variant,
              );
              if (forceA != forceB) return forceA ? -1 : 1;
              final pa = priorityFor(a);
              final pb = priorityFor(b);
              if (pa != pb) return pa.compareTo(pb);
              return a.product
                  .tallyDisplayName(a.variant)
                  .toLowerCase()
                  .compareTo(
                    b.product.tallyDisplayName(b.variant).toLowerCase(),
                  );
            });

            final computed = (
              rows: flatRows,
              sumInward: sumInward,
              sumOutward: sumOutward,
              sumClosingUnits: sumClosingUnits,
              sumClosingValue: sumClosingValue,
            );
            _cachedStockSummaryKey = stockSummaryCacheKey;
            _cachedStockSummaryData = computed;
            return computed;
          }();

    final flatRows = cachedStockData.rows;
    final sumInward = cachedStockData.sumInward;
    final sumOutward = cachedStockData.sumOutward;
    final sumClosingUnits = cachedStockData.sumClosingUnits;
    final sumClosingValue = cachedStockData.sumClosingValue;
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
                  'Companies & Groups',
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
              ChoiceChip(
                key: const ValueKey('stock_view_schemes_chip'),
                avatar: const Icon(Icons.card_giftcard_rounded, size: 15),
                label: const Text(
                  'Design Scheme',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800),
                ),
                selected: _stockMasterView == _StockMasterView.schemes,
                onSelected: (_) =>
                    setState(() => _stockMasterView = _StockMasterView.schemes),
              ),
              ChoiceChip(
                key: const ValueKey('stock_view_force_sale_chip'),
                avatar: const Icon(Icons.local_fire_department_rounded, size: 15),
                label: const Text(
                  'Force Sale',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800),
                ),
                selected: _stockMasterView == _StockMasterView.forceSale,
                onSelected: (_) => setState(
                  () => _stockMasterView = _StockMasterView.forceSale,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (_stockMasterView == _StockMasterView.hierarchy)
            Expanded(
              child: ErpCatalogHierarchyPanel(
                firmNotifier: _activeFirmNotifier,
              ),
            )
          else if (_stockMasterView == _StockMasterView.ledgers)
            Expanded(
              child: TallyLedgerBrowserPanel(firmNotifier: _activeFirmNotifier),
            )
          else if (_stockMasterView == _StockMasterView.schemes)
            Expanded(
              child: ErpSchemesCombosPanel(firmNotifier: _activeFirmNotifier),
            )
          else if (_stockMasterView == _StockMasterView.forceSale)
            Expanded(
              child: ErpForceSalePanel(firmNotifier: _activeFirmNotifier),
            )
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
                      key: const ValueKey('stk_comp_dropdown'),
                      initialValue: companies.contains(_stockCompanyFilter)
                          ? _stockCompanyFilter
                          : 'All Companies',
                      isExpanded: true,
                      isDense: true,
                      decoration: const InputDecoration(
                        labelText: 'Company',
                        border: OutlineInputBorder(),
                      ),
                      items: companies
                          .map(
                            (c) => DropdownMenuItem(
                              value: c,
                              child: Text(c, overflow: TextOverflow.ellipsis),
                            ),
                          )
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
                      key: const ValueKey('stk_cat_dropdown'),
                      initialValue: categories.contains(_stockCategoryFilter)
                          ? _stockCategoryFilter
                          : 'All Category',
                      isExpanded: true,
                      isDense: true,
                      decoration: const InputDecoration(
                        labelText: 'Category',
                        border: OutlineInputBorder(),
                      ),
                      items: categories
                          .map(
                            (c) => DropdownMenuItem(
                              value: c,
                              child: Text(c, overflow: TextOverflow.ellipsis),
                            ),
                          )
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
                      key: const ValueKey('stk_sub_dropdown'),
                      initialValue:
                          subcategories.contains(_stockSubcategoryFilter)
                          ? _stockSubcategoryFilter
                          : 'All Subcategory',
                      isExpanded: true,
                      isDense: true,
                      decoration: const InputDecoration(
                        labelText: 'Subcategory',
                        border: OutlineInputBorder(),
                      ),
                      items: subcategories
                          .map(
                            (c) => DropdownMenuItem(
                              value: c,
                              child: Text(c, overflow: TextOverflow.ellipsis),
                            ),
                          )
                          .toList(),
                      onChanged: (v) => setState(
                        () => _stockSubcategoryFilter = v ?? 'All Subcategory',
                      ),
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
                          initialFirm: _activeFirm,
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
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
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
                              Wrap(
                                spacing: 6,
                                runSpacing: 2,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  Text(
                                    label,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w800,
                                      fontSize: 13,
                                    ),
                                  ),
                                  if (OrderCatalogService
                                      .isForceSaleActiveForProduct(
                                        item.product,
                                        variant: item.variant,
                                      ))
                                    Container(
                                      key: ValueKey(
                                        'stock_summary_new_tag_${item.product.id}_${item.variant?.label ?? "base"}',
                                      ),
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 5,
                                        vertical: 1.5,
                                      ),
                                      decoration: BoxDecoration(
                                        color: const Color(0xFFDC2626),
                                        borderRadius: BorderRadius.circular(4),
                                      ),
                                      child: const Text(
                                        'NEW',
                                        style: TextStyle(
                                          fontSize: 9.5,
                                          fontWeight: FontWeight.w900,
                                          color: Colors.white,
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                              Text(
                                () {
                                  final resolvedPack = item.product
                                      .resolveVariant(item.variant);
                                  final packParts = <String>[
                                    if (resolvedPack.pcsPerPatti > 0)
                                      '1 Pt=${resolvedPack.pcsPerPatti} PCS',
                                    if (resolvedPack.effectivePcsPerOuter > 0)
                                      '1 Ot=${resolvedPack.effectivePcsPerOuter} PCS',
                                    if (resolvedPack.pcsPerJar > 0)
                                      '1 Jr=${resolvedPack.pcsPerJar} PCS',
                                  ];
                                  final packSuffix = packParts.isNotEmpty
                                      ? ' • ${packParts.join(' • ')}'
                                      : '';
                                  final activeScheme =
                                      resolvedPack.scheme.trim();
                                  final schemeSuffix = activeScheme.isNotEmpty
                                      ? ' • Scheme: $activeScheme'
                                      : '';
                                  return '${item.product.firm} • ${item.product.company} › ${item.product.category} › ${item.product.subcategory} • P.Rate ${item.pRate.toStringAsFixed(2)} • S.Rate ${item.sRate.toStringAsFixed(2)} • MRP ${item.mrp.toStringAsFixed(2)} • GST ${item.gst.toInt()}%$packSuffix$schemeSuffix';
                                }(),
                                style: const TextStyle(
                                  fontSize: 11.5,
                                  color: Color(0xFF64748B),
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
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 3,
                              ),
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
                              child: const Text(
                                'Edit Stk / Rate',
                                style: TextStyle(fontSize: 11.5),
                              ),
                            ),
                            IconButton(
                              tooltip: 'Edit Full Item / HSN',
                              icon: const Icon(
                                Icons.edit_note_rounded,
                                size: 19,
                                color: Color(0xFF1D4ED8),
                              ),
                              visualDensity: VisualDensity.compact,
                              onPressed: () async {
                                await showDialog<CatalogProduct>(
                                  context: context,
                                  builder: (_) => AddProductDialog(
                                    existingProduct: item.product,
                                    focusedVariantLabel: item.variant?.label,
                                    enableSchemeAndStock: true,
                                  ),
                                );
                                if (mounted) setState(() {});
                              },
                            ),
                            IconButton(
                              key: ValueKey(
                                'delete_stock_item_${item.product.id}_${item.variant?.label ?? "base"}',
                              ),
                              tooltip: 'Delete Item from Catalog',
                              icon: const Icon(
                                Icons.delete_outline,
                                size: 18,
                                color: AppTheme.balanceDueColor,
                              ),
                              visualDensity: VisualDensity.compact,
                              onPressed: () async {
                                final confirm = await showDialog<bool>(
                                  context: context,
                                  builder: (dlgCtx) => AlertDialog(
                                    title: const Text('Delete Item?'),
                                    content: Text(
                                      'Remove "$label" from catalog across all logins & devices?',
                                    ),
                                    actions: [
                                      TextButton(
                                        onPressed: () =>
                                            Navigator.pop(dlgCtx, false),
                                        child: const Text('Cancel'),
                                      ),
                                      FilledButton(
                                        style: FilledButton.styleFrom(
                                          backgroundColor:
                                              AppTheme.balanceDueColor,
                                        ),
                                        onPressed: () =>
                                            Navigator.pop(dlgCtx, true),
                                        child: const Text('Delete Item'),
                                      ),
                                    ],
                                  ),
                                );
                                if (confirm == true) {
                                  try {
                                    await provider.deleteProductOrVariant(
                                      product: item.product,
                                      variant: item.variant,
                                    );
                                    if (mounted) {
                                      ScaffoldMessenger.of(context).showSnackBar(
                                        SnackBar(
                                          content: Text(
                                            'Item "$label" deleted & synced.',
                                          ),
                                        ),
                                      );
                                    }
                                  } catch (e) {
                                    if (mounted) {
                                      ScaffoldMessenger.of(context).showSnackBar(
                                        SnackBar(
                                          backgroundColor:
                                              AppTheme.balanceDueColor,
                                          content: Text(
                                            'Could not delete "$label": $e',
                                          ),
                                        ),
                                      );
                                    }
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
    final pCtrl = TextEditingController(
      text: pRate > 0 ? pRate.toStringAsFixed(2) : '',
    );
    final sCtrl = TextEditingController(
      text: sRate > 0 ? sRate.toStringAsFixed(2) : '',
    );
    final mCtrl = TextEditingController(
      text: mrp > 0 ? mrp.toStringAsFixed(2) : '',
    );
    final bool isolateMultiVariant = product.variants.length > 1;
    final initialScheme = isolateMultiVariant
        ? (variant?.scheme ?? '')
        : (variant?.scheme.isNotEmpty == true
              ? variant!.scheme
              : product.scheme);
    final schCtrl = TextEditingController(text: initialScheme);
    final resolvedProd = product.resolveVariant(variant);
    final initOuterPcs = resolvedProd.effectivePcsPerOuter;
    bool showPatti = resolvedProd.pcsPerPatti > 0;
    bool showOuter = initOuterPcs > 0;
    bool showJar = resolvedProd.pcsPerJar > 0;
    final pattiPcsCtrl = TextEditingController(
      text: resolvedProd.pcsPerPatti > 0 ? '${resolvedProd.pcsPerPatti}' : '',
    );
    final outerValCtrl = TextEditingController(
      text: initOuterPcs > 0 ? '$initOuterPcs' : '',
    );
    final jarValCtrl = TextEditingController(
      text: resolvedProd.pcsPerJar > 0 ? '${resolvedProd.pcsPerJar}' : '',
    );
    final pFocus = FocusNode();
    final sFocus = FocusNode();
    final mFocus = FocusNode();
    final schFocus = FocusNode();
    double selectedGst = const [0.0, 5.0, 12.0, 18.0, 28.0].contains(gst)
        ? gst
        : 0.0;

    showDialog(
      context: context,
      builder: (dlgCtx) => StatefulBuilder(
        builder: (ctx, setDlgState) {
          final parsedPattiPcs = showPatti
              ? (int.tryParse(pattiPcsCtrl.text.trim()) ?? 0).clamp(0, 99999)
              : 0;
          final parsedOuterPcs = showOuter
              ? (int.tryParse(outerValCtrl.text.trim()) ?? 0).clamp(0, 99999)
              : 0;
          final parsedJarPcs = showJar
              ? (int.tryParse(jarValCtrl.text.trim()) ?? 0).clamp(0, 99999)
              : 0;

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
              pcsPerPatti: parsedPattiPcs,
              pattiPerOuter: 0,
              pcsPerOuter: parsedOuterPcs,
              pcsPerJar: parsedJarPcs,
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
              width: 390,
              child: SingleChildScrollView(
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
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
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
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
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
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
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
                              .map(
                                (g) => DropdownMenuItem(
                                  value: g,
                                  child: Text('${g.toInt()}%'),
                                ),
                              )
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
                      labelText: 'Scheme / Offer (e.g. 25 + 2 free)',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  if (showPatti || showOuter || showJar) ...[
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        if (showPatti)
                          Expanded(
                            child: TextField(
                              controller: pattiPcsCtrl,
                              keyboardType: TextInputType.number,
                              inputFormatters: [
                                FilteringTextInputFormatter.digitsOnly,
                              ],
                              onChanged: (_) => setDlgState(() {}),
                              decoration: InputDecoration(
                                labelText: '1 Patti = PCS',
                                hintText: 'e.g. 24',
                                border: const OutlineInputBorder(),
                                suffixIcon: IconButton(
                                  tooltip: 'Remove Patti',
                                  icon: const Icon(Icons.close, size: 16),
                                  onPressed: () => setDlgState(() {
                                    showPatti = false;
                                    pattiPcsCtrl.clear();
                                  }),
                                ),
                              ),
                            ),
                          ),
                        if (showPatti && showOuter) const SizedBox(width: 8),
                        if (showOuter)
                          Expanded(
                            child: TextField(
                              controller: outerValCtrl,
                              keyboardType: TextInputType.number,
                              inputFormatters: [
                                FilteringTextInputFormatter.digitsOnly,
                              ],
                              onChanged: (_) => setDlgState(() {}),
                              decoration: InputDecoration(
                                labelText: '1 Outer = PCS',
                                hintText: 'e.g. 192',
                                border: const OutlineInputBorder(),
                                suffixIcon: IconButton(
                                  tooltip: 'Remove Outer',
                                  icon: const Icon(Icons.close, size: 16),
                                  onPressed: () => setDlgState(() {
                                    showOuter = false;
                                    outerValCtrl.clear();
                                  }),
                                ),
                              ),
                            ),
                          ),
                        if ((showPatti || showOuter) && showJar)
                          const SizedBox(width: 8),
                        if (showJar)
                          Expanded(
                            child: TextField(
                              controller: jarValCtrl,
                              keyboardType: TextInputType.number,
                              inputFormatters: [
                                FilteringTextInputFormatter.digitsOnly,
                              ],
                              onChanged: (_) => setDlgState(() {}),
                              decoration: InputDecoration(
                                labelText: '1 Jar = PCS',
                                hintText: 'e.g. 50',
                                border: const OutlineInputBorder(),
                                suffixIcon: IconButton(
                                  tooltip: 'Remove Jar',
                                  icon: const Icon(Icons.close, size: 16),
                                  onPressed: () => setDlgState(() {
                                    showJar = false;
                                    jarValCtrl.clear();
                                  }),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],
                  if (!showPatti || !showOuter || !showJar) ...[
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      children: [
                        if (!showPatti)
                          ActionChip(
                            avatar: const Icon(Icons.add, size: 15),
                            label: const Text('Add 1 Patti (PCS)'),
                            onPressed: () =>
                                setDlgState(() => showPatti = true),
                          ),
                        if (!showOuter)
                          ActionChip(
                            avatar: const Icon(Icons.add, size: 15),
                            label: const Text('Add 1 Outer (PCS)'),
                            onPressed: () =>
                                setDlgState(() => showOuter = true),
                          ),
                        if (!showJar)
                          ActionChip(
                            avatar: const Icon(Icons.add, size: 15),
                            label: const Text('Add 1 Jar (PCS)'),
                            onPressed: () =>
                                setDlgState(() => showJar = true),
                          ),
                      ],
                    ),
                  ],
                  if (parsedPattiPcs > 0 ||
                      parsedOuterPcs > 0 ||
                      parsedJarPcs > 0) ...[
                    const SizedBox(height: 6),
                    Text(
                      [
                        if (parsedPattiPcs > 0) '1 Patti = $parsedPattiPcs PCS',
                        if (parsedOuterPcs > 0) '1 Outer = $parsedOuterPcs PCS',
                        if (parsedJarPcs > 0) '1 Jar = $parsedJarPcs PCS',
                        '1 CV = ${resolvedProd.unitsPerCase} PCS',
                      ].join(' • '),
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF0F766E),
                      ),
                    ),
                  ],
                ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dlgCtx),
                child: const Text('Cancel'),
              ),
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

class _TallyTopMenuItem extends StatelessWidget {
  final String keyCode;
  final String label;
  final TextStyle textStyle;
  final VoidCallback? onTap;

  const _TallyTopMenuItem({
    required this.keyCode,
    required this.label,
    required this.textStyle,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '$keyCode:',
                style: textStyle.copyWith(
                  color: TallyPalette.focusGold,
                  fontWeight: FontWeight.w900,
                ),
              ),
              const SizedBox(width: 2),
              Text(label, style: textStyle),
            ],
          ),
        ),
      ),
    );
  }
}

class _TallyShortcutRow extends StatelessWidget {
  final String keyCode;
  final String label;

  const _TallyShortcutRow(this.keyCode, this.label);

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 4),
      decoration: const BoxDecoration(
        border: Border(
          bottom: BorderSide(color: Color(0xFFE2E8F0), width: 0.6),
        ),
      ),
      child: Row(
        children: [
          Container(
            width: 74,
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(
              color: TallyPalette.fKeyPanelBg,
              border: Border.all(color: TallyPalette.borderSlate),
              borderRadius: BorderRadius.circular(2),
            ),
            child: Text(
              keyCode,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w900,
                color: TallyPalette.navyHeader,
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              label,
              style: const TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: TallyPalette.textDark,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _TallyGatewayKey extends StatelessWidget {
  final String keyLabel;
  final String actionLabel;
  final bool isActive;
  final Key? buttonKey;
  final VoidCallback? onTap;

  const _TallyGatewayKey({
    required this.keyLabel,
    required this.actionLabel,
    this.isActive = false,
    this.buttonKey,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: isActive ? TallyPalette.focusGold : Colors.transparent,
      child: InkWell(
        key: buttonKey,
        onTap: onTap,
        child: Container(
          margin: const EdgeInsets.symmetric(horizontal: 1, vertical: 2),
          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
          decoration: BoxDecoration(
            border: Border.all(
              color: isActive ? TallyPalette.navyHeader : Colors.transparent,
              width: 0.8,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                keyLabel,
                style: const TextStyle(
                  fontSize: 9,
                  fontWeight: FontWeight.w900,
                  color: Color(0xFF9A3412),
                ),
              ),
              const SizedBox(width: 4),
              Text(
                actionLabel,
                style: const TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  color: TallyPalette.textDark,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TallyGatewayDivider extends StatelessWidget {
  const _TallyGatewayDivider();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 1,
      height: 14,
      margin: const EdgeInsets.symmetric(horizontal: 5),
      color: TallyPalette.borderSlate,
    );
  }
}

class _TallyModeButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final String hint;
  final bool isActive;
  final VoidCallback onTap;

  const _TallyModeButton({
    required this.icon,
    required this.label,
    required this.hint,
    required this.isActive,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: isActive ? TallyPalette.focusGold : Colors.white,
      child: InkWell(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
          decoration: BoxDecoration(
            border: Border.all(
              color: isActive
                  ? TallyPalette.navyHeader
                  : TallyPalette.borderSlate,
            ),
            borderRadius: BorderRadius.circular(2),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 13, color: TallyPalette.navyHeader),
              const SizedBox(width: 4),
              Text(
                label,
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: isActive ? FontWeight.w900 : FontWeight.w700,
                  color: TallyPalette.textDark,
                ),
              ),
              const SizedBox(width: 6),
              Text(
                hint,
                style: const TextStyle(
                  fontSize: 8,
                  fontWeight: FontWeight.w800,
                  color: TallyPalette.textMuted,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

(Color bg, Color border, Color fg) _tallyToneColors(
  _TallyTagTone tone, {
  Color? neutralBg,
}) => switch (tone) {
  _TallyTagTone.info => (
    const Color(0xFFDBEAFE),
    const Color(0xFF93C5FD),
    const Color(0xFF1E3A8A),
  ),
  _TallyTagTone.success => (
    const Color(0xFFDCFCE7),
    const Color(0xFF86EFAC),
    const Color(0xFF15803D),
  ),
  _TallyTagTone.warning => (
    const Color(0xFFFEF3C7),
    const Color(0xFFFCD34D),
    const Color(0xFFB45309),
  ),
  _TallyTagTone.danger => (
    const Color(0xFFFEE2E2),
    const Color(0xFFFCA5A5),
    const Color(0xFFB91C1C),
  ),
  _TallyTagTone.neutral => (
    neutralBg ?? const Color(0xFFF1F5F9),
    const Color(0xFFCBD5E1),
    const Color(0xFF0F172A),
  ),
};

class _OrderMetricBadge extends StatelessWidget {
  final String label;
  final _TallyTagTone tone;

  const _OrderMetricBadge({required this.label, required this.tone});

  @override
  Widget build(BuildContext context) {
    final (bg, border, fg) = _tallyToneColors(tone, neutralBg: Colors.white);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: bg,
        border: Border.all(color: border, width: 0.8),
        borderRadius: BorderRadius.circular(3),
      ),
      child: Text(
        label,
        style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: fg),
      ),
    );
  }
}

class _TallyFilterButton extends StatelessWidget {
  final String label;
  final bool isSelected;
  final VoidCallback onTap;
  final IconData? icon;

  const _TallyFilterButton({
    required this.label,
    required this.isSelected,
    required this.onTap,
    this.icon,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: isSelected ? TallyPalette.focusGold : Colors.white,
      child: InkWell(
        onTap: onTap,
        child: Container(
          height: 26,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          decoration: BoxDecoration(
            border: Border.all(
              color: isSelected
                  ? TallyPalette.navyHeader
                  : TallyPalette.borderSlate,
            ),
            borderRadius: BorderRadius.circular(2),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(icon, size: 13, color: TallyPalette.navyHeader),
                const SizedBox(width: 4),
              ],
              Text(
                label,
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: isSelected ? FontWeight.w900 : FontWeight.w700,
                  color: TallyPalette.textDark,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

enum _TallyTagTone { neutral, info, success, warning, danger }

class _TallyTag extends StatelessWidget {
  final String text;
  final _TallyTagTone tone;
  final VoidCallback? onTap;

  const _TallyTag({
    super.key,
    required this.text,
    this.tone = _TallyTagTone.neutral,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final (bg, border, fg) = _tallyToneColors(tone);
    final content = Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
      decoration: BoxDecoration(
        color: bg,
        border: Border.all(color: border, width: 0.8),
        borderRadius: BorderRadius.circular(2),
      ),
      child: Text(
        text,
        style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w800, color: fg),
      ),
    );
    if (onTap == null) return content;
    return Material(
      color: Colors.transparent,
      child: InkWell(onTap: onTap, child: content),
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
    return Material(
      color: const Color(0xFFF6FAFE),
      child: InkWell(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
          decoration: const BoxDecoration(
            border: Border(right: BorderSide(color: TallyPalette.borderSlate)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(width: 3, height: 24, color: color),
              const SizedBox(width: 6),
              Icon(icon, size: 13, color: color),
              const SizedBox(width: 5),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    label.toUpperCase(),
                    style: const TextStyle(
                      fontSize: 8,
                      fontWeight: FontWeight.w800,
                      color: TallyPalette.navyHeader,
                      letterSpacing: 0.4,
                    ),
                  ),
                  Text(
                    value,
                    style: const TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w900,
                      color: TallyPalette.textDark,
                      fontFeatures: [FontFeature.tabularFigures()],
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
        subtitle:
            'Route (All / Beat) -> Outlet -> Item Allocation -> Save / Print',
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
                color: TallyPalette.paperBg,
                borderRadius: BorderRadius.circular(2),
                border: Border.all(color: TallyPalette.navyHeader, width: 1.2),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
                    ),
                    decoration: const BoxDecoration(
                      color: TallyPalette.navyHeader,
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
                              color: TallyPalette.focusGold,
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
                              color: Color(0xFFBBD7F0),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.all(10),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: List.generate(options.length, (i) {
                        final o = options[i];
                        final active = i == _selected;
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 6),
                          child: InkWell(
                            key: ValueKey('sales_inline_menu_${o.id}'),
                            borderRadius: BorderRadius.circular(2),
                            onTap: () => _trigger(i),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 9,
                              ),
                              decoration: BoxDecoration(
                                color: active
                                    ? TallyPalette.focusGold
                                    : Colors.white,
                                borderRadius: BorderRadius.circular(2),
                                border: Border.all(
                                  color: active
                                      ? TallyPalette.navyHeader
                                      : TallyPalette.borderSlate,
                                  width: active ? 1.4 : 0.8,
                                ),
                              ),
                              child: Row(
                                children: [
                                  Icon(
                                    o.icon,
                                    color: TallyPalette.navyHeader,
                                    size: 20,
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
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
  final Widget? child;
  final WidgetBuilder? builder;
  final TabController? tabController;
  final int? tabIndex;

  const _KeepAliveTabSlot({
    this.child,
    this.builder,
    this.tabController,
    this.tabIndex,
  }) : assert(child != null || builder != null);

  @override
  State<_KeepAliveTabSlot> createState() => _KeepAliveTabSlotState();
}

class _KeepAliveTabSlotState extends State<_KeepAliveTabSlot>
    with AutomaticKeepAliveClientMixin {
  Widget? _lastBuiltChild;
  bool _hasActivated = false;

  @override
  bool get wantKeepAlive => _hasActivated || widget.builder == null;

  @override
  void initState() {
    super.initState();
    widget.tabController?.addListener(_onTabChanged);
    if (widget.tabController == null ||
        widget.tabIndex == null ||
        widget.tabController!.index == widget.tabIndex) {
      _hasActivated = true;
    }
  }

  @override
  void didUpdateWidget(covariant _KeepAliveTabSlot oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.tabController != widget.tabController) {
      oldWidget.tabController?.removeListener(_onTabChanged);
      widget.tabController?.addListener(_onTabChanged);
    }
  }

  void _onTabChanged() {
    if (!mounted) return;
    if (widget.tabIndex != null &&
        widget.tabController?.index == widget.tabIndex) {
      if (!_hasActivated) {
        _hasActivated = true;
        updateKeepAlive();
      }
      setState(() {});
    }
  }

  @override
  void dispose() {
    widget.tabController?.removeListener(_onTabChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    if (widget.builder != null) {
      final isActive =
          widget.tabController == null ||
          widget.tabIndex == null ||
          widget.tabController!.index == widget.tabIndex;
      if (!_hasActivated) {
        if (!isActive) return const SizedBox.shrink();
        _hasActivated = true;
        updateKeepAlive();
      }
      if (isActive || _lastBuiltChild == null) {
        _lastBuiltChild = widget.builder!(context);
      }
      return _lastBuiltChild!;
    }
    return widget.child!;
  }
}

class _SalesRegKeycap extends StatelessWidget {
  final String keyCode;
  final String label;
  final VoidCallback? onTap;

  const _SalesRegKeycap({
    required this.keyCode,
    required this.label,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null;
    return Padding(
      padding: const EdgeInsets.only(right: 10),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(2),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 3),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '$keyCode:',
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w900,
                  color: enabled
                      ? TallyPalette.navyHeader
                      : TallyPalette.textMuted,
                ),
              ),
              const SizedBox(width: 3),
              Text(
                label,
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w600,
                  color: enabled
                      ? TallyPalette.textDark
                      : TallyPalette.textMuted,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _RegActionIcon extends StatelessWidget {
  final Key? buttonKey;
  final String tooltip;
  final IconData icon;
  final double iconSize;
  final Color color;
  final VoidCallback onTap;

  const _RegActionIcon({
    this.buttonKey,
    required this.tooltip,
    required this.icon,
    this.iconSize = 15,
    required this.color,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        key: buttonKey,
        onTap: onTap,
        borderRadius: BorderRadius.circular(3),
        child: SizedBox(
          width: 26,
          height: 26,
          child: Center(
            child: Icon(icon, size: iconSize, color: color),
          ),
        ),
      ),
    );
  }
}

class _ItemWiseSaleEntry {
  final SalesBillModel bill;
  final ErpBillLineItem line;

  const _ItemWiseSaleEntry(this.bill, this.line);
}

class _ItemWiseSaleRow {
  final String key;
  final String firm;
  final String productId;
  final String? variantLabel;
  final String name;
  final String unit;
  final int unitsPerCase;
  final String company;
  final String category;

  int cases = 0;
  int looseUnits = 0;
  int totalUnits = 0;
  int billCount = 0;
  double taxable = 0.0;
  double gst = 0.0;
  double amount = 0.0;

  final Set<String> billIds = {};
  final List<_ItemWiseSaleEntry> entries = [];

  _ItemWiseSaleRow({
    required this.key,
    required this.firm,
    required this.productId,
    this.variantLabel,
    required this.name,
    required this.unit,
    required this.unitsPerCase,
    required this.company,
    required this.category,
  });

  double get avgRate => totalUnits == 0 ? 0.0 : taxable / totalUnits;

  double get currentStockUnits {
    if (OrderCatalogService.findProductById(productId) != null) {
      return OrderCatalogService.getLiveStock(
        productId,
        variantLabel: variantLabel,
        includeOrderReservations: false,
      );
    }
    final normName = name.trim().toLowerCase();
    for (final candidate in OrderCatalogService.getProducts(firm: firm)) {
      if (candidate.name.trim().toLowerCase() == normName ||
          candidate.tallyDisplayName().trim().toLowerCase() == normName) {
        return OrderCatalogService.getLiveStock(
          candidate.id,
          variantLabel: variantLabel,
          includeOrderReservations: false,
        );
      }
    }
    return OrderCatalogService.getLegacyOrderStock(
      productId,
      variantLabel: variantLabel,
    );
  }

  String get currentStockLabel {
    final stk = currentStockUnits;
    if (stk <= 0.0001) return '0 ${unit.toUpperCase()}';
    final upc = unitsPerCase > 0 ? unitsPerCase : 1;
    if (upc > 1) {
      final wholeUnits = stk.round();
      if ((stk - wholeUnits).abs() < 0.01) {
        final cs = wholeUnits ~/ upc;
        final rem = wholeUnits % upc;
        final parts = <String>[
          if (cs > 0) '$cs CS',
          if (rem > 0 || cs == 0) '$rem ${unit.toUpperCase()}',
        ];
        return parts.join(' + ');
      }
    }
    final numTxt = stk == stk.roundToDouble()
        ? '${stk.toInt()}'
        : stk.toStringAsFixed(1);
    return '$numTxt ${unit.toUpperCase()}';
  }

  String get qtyLabel {
    final parts = <String>[];
    if (cases > 0) parts.add('$cases CS');
    if (looseUnits > 0 || cases == 0) {
      parts.add('$looseUnits ${unit.toUpperCase()}');
    }
    return parts.join(' + ');
  }

  void add(SalesBillModel bill, ErpBillLineItem line) {
    entries.add(_ItemWiseSaleEntry(bill, line));
    if (billIds.add(bill.id)) billCount += 1;
    cases += line.cases;
    looseUnits += line.units;
    totalUnits += line.totalUnits;
    taxable += line.taxableAmount;
    gst += line.gstAmount;
    amount += line.lineTotal;
  }
}
