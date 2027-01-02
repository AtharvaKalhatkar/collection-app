import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:intl/intl.dart';
import 'package:latlong2/latlong.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../models/order_model.dart';
import '../models/route_model.dart';
import '../models/shop_model.dart';
import '../providers/auth_provider.dart';
import '../providers/collection_provider.dart';
import '../services/godown_billing_pdf_service.dart';
import '../services/location_service.dart';
import '../services/location_tracking_service.dart';
import '../services/order_catalog_service.dart';
import '../utils/currency_formatter.dart';
import '../utils/marathi_search_helper.dart';
import '../utils/order_share_helper.dart';
import '../utils/shop_proximity_helper.dart';
import '../utils/theme.dart';
import '../widgets/add_product_dialog.dart';
import '../widgets/assign_routes_dialog.dart';
import '../widgets/nearby_proximity_trigger.dart';
import '../widgets/outlet_activity_log_section.dart';
import 'add_shop_screen.dart';
import 'admin_products_screen.dart';
import 'all_orders_screen.dart';
import 'outlet_order_booking_screen.dart';
import '../widgets/clean_ui.dart';
import '../widgets/route_guidance_bar.dart';
import '../widgets/smooth_map_controls.dart';
import '../widgets/store_photo_thumbnail.dart';

const Color _bizomBlue = Color(0xFF15429E);

class OrderDashboardScreen extends StatefulWidget {
  final String? initialRouteId;
  final bool isEmbedded;
  final VoidCallback? onBackToOverview;

  const OrderDashboardScreen({
    super.key,
    this.initialRouteId,
    this.isEmbedded = false,
    this.onBackToOverview,
  });

  static String formatOrderWhatsAppText(SalesOrderModel order) {
    return order.toPlainShareText(
      resolveCatalogFirm: (item) =>
          OrderCatalogService.findProductById(item.productId)?.firm,
    );
  }

  @override
  State<OrderDashboardScreen> createState() => _OrderDashboardScreenState();
}

class _OrderDashboardScreenState extends State<OrderDashboardScreen>
    with TickerProviderStateMixin {
  int _currentBottomNavIndex = 0; // 0: Retailers, 1: Route Map, 2: Transactions
  late TabController
  _retailerStatusTabController; // 0: Pending, 1: Completed, 2: All

  final DateTime _selectedDate = DateTime.now();
  String? _selectedRouteId;
  String _searchQuery = '';
  bool _showSearchBar = false;
  String _txnFilter = 'All'; // All | Purva | Manas | Booked | Billed
  final TextEditingController _searchController = TextEditingController();

  final MapController _mapController = MapController();
  late final MapZoomLabelController _zoomLabelCtrl;
  SmoothMapStyle _mapStyle = SmoothMapStyle.street;
  String _mapStatusFilter = 'all'; // all | pending | completed
  bool _isRouteActive = false;
  final Set<String> _visitedRouteShopIds = {};
  int _initialRouteTotalCount = 0;

  @override
  void initState() {
    super.initState();
    _zoomLabelCtrl = MapZoomLabelController(
      mapController: _mapController,
      onBucketChanged: () {
        if (mounted) setState(() {});
      },
    )..syncInitial(13.5);
    _retailerStatusTabController = TabController(length: 3, vsync: this);
    _selectedRouteId = widget.initialRouteId;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final auth = context.read<AuthProvider>();
      final provider = context.read<CollectionProvider>();
      if (auth.currentUser != null) {
        LocationTrackingService().startTracking(
          auth: auth,
          collectionProvider: provider,
        );
        LocationTrackingService().ensureFreshPosition();
      }
      // Pull latest cloud stock, catalog rates/GST/schemes, orders, and billed deductions after route slide completes.
      runAfterRouteTransition(context, () {
        if (!mounted) return;
        provider.syncLightweightOperationalIfStale(
          minAge: const Duration(seconds: 20),
          notify: false,
        );
      });
    });
  }

  @override
  void dispose() {
    _zoomLabelCtrl.dispose();
    _retailerStatusTabController.dispose();
    _searchController.dispose();
    cancelSmoothMapAnimation(_mapController);
    _mapController.dispose();
    super.dispose();
  }

  bool _isSameDay(DateTime a, DateTime b) {
    return a.year == b.year && a.month == b.month && a.day == b.day;
  }

  Future<void> _openAddProduct() async {
    final user = context.read<AuthProvider>().currentUser;
    final enableErpFields =
        user?.isSuperAdmin == true || user?.canAccessBillingErp == true;
    await showDialog(
      context: context,
      builder: (_) => AddProductDialog(enableSchemeAndStock: enableErpFields),
    );
    if (mounted) setState(() {});
  }

  Future<void> _openAddShop(String? routeId) async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => AddShopScreen(initialRouteId: routeId)),
    );
    if (mounted) setState(() {});
  }

  Future<void> _openOutletInfo(ShopModel shop) async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => _OutletInfoDetailScreen(
          shop: shop,
          selectedDate: _selectedDate,
          onBookOrder: ({SalesOrderModel? existingOrder}) =>
              _openOutletOrder(shop, existingOrder: existingOrder),
        ),
      ),
    );
    if (mounted) setState(() {});
  }

  Future<void> _openOutletOrder(
    ShopModel shop, {
    SalesOrderModel? existingOrder,
  }) async {
    final result = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => OutletOrderBookingScreen(
          shop: shop,
          selectedDate: _selectedDate,
          existingOrder: existingOrder,
        ),
      ),
    );
    if (result == true && mounted) {
      setState(() {});
    }
  }

  bool _isCancelledOrder(SalesOrderModel order) {
    final s = order.status.trim().toLowerCase();
    return s == 'cancelled' || s == 'canceled';
  }

  void _confirmCancelOrder(SalesOrderModel order) {
    if (_isCancelledOrder(order)) return;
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

  Future<void> _shareOrderWhatsApp(SalesOrderModel order) async {
    await shareOrderCleanOnWhatsApp(context, order);
  }

  void _showCompletedShopSheet(ShopModel shop, List<SalesOrderModel> orders) {
    if (orders.isEmpty) return;
    final activeOrders = orders.where((o) => !_isCancelledOrder(o)).toList();
    final displayOrders = activeOrders.isNotEmpty ? activeOrders : orders;
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) => Padding(
        padding: const EdgeInsets.all(16),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                shop.name,
                style: const TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 16,
                ),
              ),
              const SizedBox(height: 10),
              for (int idx = 0; idx < displayOrders.length; idx++) ...[
                if (idx > 0) const Divider(height: 22),
                Builder(
                  builder: (_) {
                    final order = displayOrders[idx];
                    final isNoOrder = order.isNoOrder;
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                '${isNoOrder ? "Visit" : "Order"} #${order.orderNumber} • ${DateFormat('dd MMM hh:mm a').format(order.orderDate)}',
                                style: const TextStyle(
                                  color: Color(0xFF64748B),
                                  fontSize: 12,
                                ),
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: _isCancelledOrder(order)
                                    ? const Color(0xFFFEF2F2)
                                    : (isNoOrder
                                          ? const Color(0xFFFEF3C7)
                                          : const Color(0xFFDCFCE7)),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                isNoOrder
                                    ? 'No Order'
                                    : '${order.firm == 'Purva Enterprises' ? 'PURVA' : 'MANAS'} • ${order.status}',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.bold,
                                  color: _isCancelledOrder(order)
                                      ? AppTheme.balanceDueColor
                                      : (isNoOrder
                                            ? const Color(0xFFB45309)
                                            : const Color(0xFF15803D)),
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        if (isNoOrder)
                          Text(
                            'Reason: ${order.noOrderReason ?? "Not specified"}',
                            style: const TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 13,
                              color: Color(0xFFB45309),
                            ),
                          )
                        else
                          Text(
                            order.totalAmount > 0
                                ? 'Amount: ${CurrencyFormatter.format(order.totalAmount)} • ${order.totalCases} CS, ${order.totalLooseUnits} UT (${order.items.length} lines)'
                                : '${order.totalCases} CS, ${order.totalLooseUnits} UT • ${order.items.length} lines',
                            style: const TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 13,
                              color: Color(0xFF0F172A),
                            ),
                          ),
                        if (order.visitedOnLocation != null) ...[
                          const SizedBox(height: 4),
                          Text(
                            order.visitedOnLocation!
                                ? 'GPS Verified: On Location (${order.formattedVisitDistance})'
                                : 'GPS Check: Not at Store (${order.formattedVisitDistance} away)',
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              color: order.visitedOnLocation!
                                  ? const Color(0xFF15803D)
                                  : const Color(0xFFB91C1C),
                            ),
                          ),
                        ],
                        if (!_isCancelledOrder(order)) ...[
                          const SizedBox(height: 10),
                          Row(
                            children: [
                              if (!isNoOrder) ...[
                                Expanded(
                                  child: OutlinedButton.icon(
                                    icon: const Icon(
                                      Icons.picture_as_pdf_rounded,
                                      size: 16,
                                      color: Color(0xFFDC2626),
                                    ),
                                    label: const Text('Godown Slip'),
                                    style: OutlinedButton.styleFrom(
                                      foregroundColor: const Color(0xFFDC2626),
                                      side: const BorderSide(
                                        color: Color(0xFFDC2626),
                                      ),
                                      padding: const EdgeInsets.symmetric(
                                        vertical: 9,
                                      ),
                                    ),
                                    onPressed: () {
                                      Navigator.pop(ctx);
                                      GodownBillingPdfService.previewOrSharePdf(
                                        context,
                                        orders: [order],
                                        salesmanName: order.salesmanName,
                                      );
                                    },
                                  ),
                                ),
                                const SizedBox(width: 8),
                              ],
                              Expanded(
                                child: ElevatedButton.icon(
                                  icon: Icon(
                                    isNoOrder
                                        ? Icons.add_shopping_cart
                                        : Icons.edit_note_rounded,
                                    size: 16,
                                    color: Colors.white,
                                  ),
                                  label: Text(
                                    isNoOrder
                                        ? 'Book Order / Change'
                                        : 'Edit Order',
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: _bizomBlue,
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 9,
                                    ),
                                  ),
                                  onPressed: () {
                                    Navigator.pop(ctx);
                                    _openOutletOrder(
                                      shop,
                                      existingOrder: order,
                                    );
                                  },
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          Row(
                            children: [
                              Expanded(
                                child: OutlinedButton.icon(
                                  icon: const Icon(
                                    Icons.cancel_outlined,
                                    size: 16,
                                    color: Colors.red,
                                  ),
                                  label: Text(
                                    isNoOrder
                                        ? 'Cancel No Order'
                                        : (displayOrders.length > 1
                                              ? 'Cancel ${order.firm == 'Purva Enterprises' ? 'Purva' : 'Manas'}'
                                              : 'Cancel Order'),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(color: Colors.red),
                                  ),
                                  style: OutlinedButton.styleFrom(
                                    side: const BorderSide(color: Colors.red),
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 9,
                                    ),
                                  ),
                                  onPressed: () {
                                    Navigator.pop(ctx);
                                    _confirmCancelOrder(order);
                                  },
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: OutlinedButton.icon(
                                  icon: const Icon(
                                    Icons.delete_outline_rounded,
                                    size: 16,
                                    color: Color(0xFF991B1B),
                                  ),
                                  label: const Text(
                                    'Delete Order',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(color: Color(0xFF991B1B)),
                                  ),
                                  style: OutlinedButton.styleFrom(
                                    side: const BorderSide(
                                      color: Color(0xFF991B1B),
                                    ),
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 9,
                                    ),
                                  ),
                                  onPressed: () {
                                    Navigator.pop(ctx);
                                    _confirmDeleteOrder(order);
                                  },
                                ),
                              ),
                            ],
                          ),
                        ] else ...[
                          const SizedBox(height: 8),
                          SizedBox(
                            width: double.infinity,
                            child: OutlinedButton.icon(
                              icon: const Icon(
                                Icons.delete_outline_rounded,
                                size: 16,
                                color: Color(0xFF991B1B),
                              ),
                              label: const Text(
                                'Delete Order',
                                style: TextStyle(color: Color(0xFF991B1B)),
                              ),
                              style: OutlinedButton.styleFrom(
                                side: const BorderSide(
                                  color: Color(0xFF991B1B),
                                ),
                                padding: const EdgeInsets.symmetric(
                                  vertical: 9,
                                ),
                              ),
                              onPressed: () {
                                Navigator.pop(ctx);
                                _confirmDeleteOrder(order);
                              },
                            ),
                          ),
                        ],
                      ],
                    );
                  },
                ),
              ],
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  icon: const Icon(
                    Icons.add_shopping_cart,
                    size: 16,
                    color: Color(0xFF16A34A),
                  ),
                  label: const Text(
                    'Book Additional',
                    style: TextStyle(color: Color(0xFF16A34A)),
                  ),
                  style: OutlinedButton.styleFrom(
                    side: const BorderSide(color: Color(0xFF16A34A)),
                    padding: const EdgeInsets.symmetric(vertical: 10),
                  ),
                  onPressed: () {
                    Navigator.pop(ctx);
                    _openOutletOrder(shop);
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthProvider>();
    final provider = context.watch<CollectionProvider>();
    final user = auth.currentUser;

    // Field roles only see routes actively assigned to them (empty if unassigned or expired after 10 PM).
    // Akash / Super Admin / Office Staff see all routes unrestricted.
    final bool hasFullRouteAccess = user == null || user.bypassRouteScoping;
    final List<RouteModel> availableRoutes;
    if (hasFullRouteAccess) {
      availableRoutes = provider.allRoutes;
    } else {
      final assigned = user.effectiveAssignedRouteIds;
      availableRoutes = assigned.isEmpty
          ? <RouteModel>[]
          : provider.allRoutes.where((r) => assigned.contains(r.id)).toList();
    }

    final String? effectiveRouteId = availableRoutes.isEmpty
        ? null
        : (availableRoutes.any((r) => r.id == _selectedRouteId)
              ? _selectedRouteId
              : availableRoutes.first.id);
    _selectedRouteId = effectiveRouteId;

    final selectedRoute = availableRoutes.firstWhere(
      (r) => r.id == effectiveRouteId,
      orElse: () => availableRoutes.isNotEmpty
          ? availableRoutes.first
          : RouteModel(
              id: '',
              name: hasFullRouteAccess
                  ? 'No Route Available'
                  : 'No Route Assigned',
            ),
    );

    // Get all shops for this route
    final allRouteShops = effectiveRouteId == null
        ? <ShopModel>[]
        : provider.allShops
              .where((s) => s.routeId == effectiveRouteId)
              .toList();

    // Selected-date active orders (newest first so lookup matches latest order)
    // Exclude canceled orders so those outlets immediately leave Completed and
    // return to Pending while audit history stays intact in All Booked Orders.
    final allDateOrders =
        provider.salesOrders
            .where(
              (o) =>
                  !_isCancelledOrder(o) &&
                  _isSameDay(o.orderDate, _selectedDate),
            )
            .toList()
          ..sort((a, b) => b.orderDate.compareTo(a.orderDate));

    // Staff visibility: non-admin/office/Akash see own orders on Transactions tab
    final allDateOrdersIncludingCancelled =
        provider.salesOrders
            .where((o) => _isSameDay(o.orderDate, _selectedDate))
            .toList()
          ..sort((a, b) => b.orderDate.compareTo(a.orderDate));

    List<SalesOrderModel> scopeOrdersToUser(List<SalesOrderModel> source) =>
        (user != null && !user.bypassRouteScoping)
            ? source.where((o) {
                final staff = o.salesmanName.toLowerCase().trim();
                return staff == user.plainName.toLowerCase().trim() ||
                    staff == user.name.toLowerCase().trim();
              }).toList()
            : source;

    final userDateOrders = scopeOrdersToUser(allDateOrders);
    final userDateAllOrders = scopeOrdersToUser(allDateOrdersIncludingCancelled);

    final bookedShopIds = allDateOrders.map((o) => o.shopId).toSet();

    // Group shops: Completed vs Pending
    final completedShops = allRouteShops
        .where((s) => bookedShopIds.contains(s.id))
        .toList();
    final pendingShops = allRouteShops
        .where((s) => !bookedShopIds.contains(s.id))
        .toList();

    final bool canGoBack =
        widget.onBackToOverview != null || Navigator.canPop(context);

    return Scaffold(
      backgroundColor: AppTheme.background,
      appBar: AppBar(
        backgroundColor: widget.isEmbedded ? Colors.white : _bizomBlue,
        foregroundColor: widget.isEmbedded ? AppTheme.primary : Colors.white,
        iconTheme: IconThemeData(
          color: widget.isEmbedded ? AppTheme.primary : Colors.white,
          size: 22,
        ),
        actionsIconTheme: IconThemeData(
          color: widget.isEmbedded ? AppTheme.primary : Colors.white,
          size: 22,
        ),
        elevation: 0,
        leading: canGoBack
            ? IconButton(
                icon: const Icon(Icons.arrow_back),
                tooltip: 'Back',
                onPressed: () {
                  if (widget.onBackToOverview != null) {
                    widget.onBackToOverview!();
                  } else if (Navigator.canPop(context)) {
                    Navigator.pop(context);
                  }
                },
              )
            : null,
        titleSpacing: canGoBack ? 4 : 16,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (widget.isEmbedded) ...[
                  const Icon(
                    Icons.store_mall_directory_rounded,
                    size: 18,
                    color: _bizomBlue,
                  ),
                  const SizedBox(width: 6),
                ],
                Flexible(
                  child: Text(
                    _currentBottomNavIndex == 2 ? 'Transactions' : 'RETAILER',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 16.5,
                      letterSpacing: 0.4,
                      color: widget.isEmbedded
                          ? AppTheme.primary
                          : Colors.white,
                    ),
                  ),
                ),
              ],
            ),
            if (user != null)
              Text(
                user.plainName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w600,
                  color: widget.isEmbedded
                      ? AppTheme.textSecondary
                      : Colors.white.withValues(alpha: 0.85),
                ),
              ),
          ],
        ),
        actions: [
          const Padding(
            padding: EdgeInsets.only(right: 4),
            child: Center(child: OutletLanguageToggleButton(compact: true)),
          ),
          if (_currentBottomNavIndex == 0)
            IconButton(
              visualDensity: VisualDensity.compact,
              icon: Icon(
                _showSearchBar
                    ? Icons.search_off_rounded
                    : Icons.search_rounded,
              ),
              tooltip: 'Search Retailers',
              onPressed: () {
                setState(() {
                  _showSearchBar = !_showSearchBar;
                  if (!_showSearchBar) {
                    _searchController.clear();
                    _searchQuery = '';
                  }
                });
              },
            ),
          if (user?.canAccessBillingErp == true)
            IconButton(
              visualDensity: VisualDensity.compact,
              icon: const Icon(Icons.add_box_outlined),
              tooltip: 'Add Product to Catalog',
              onPressed: _openAddProduct,
            ),
          if (MediaQuery.sizeOf(context).width >= 520) ...[
            if (user?.canAssignRoutes == true)
              IconButton(
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.alt_route_rounded),
                tooltip: 'Assign Routes',
                onPressed: () => AssignRoutesDialog.show(context),
              ),
            if (user?.isOrder != true)
              IconButton(
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.list_alt_rounded),
                tooltip: 'All Booked Orders',
                onPressed: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) =>
                          AllOrdersScreen(initialDate: _selectedDate),
                    ),
                  );
                },
              ),
            if (user?.isSuperAdmin == true)
              IconButton(
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.inventory_2_outlined),
                tooltip: 'Products, Stock & Schemes',
                onPressed: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => const AdminProductsScreen(),
                    ),
                  );
                },
              ),
            if (!widget.isEmbedded)
              IconButton(
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.logout_rounded),
                tooltip: 'Sign Out',
                onPressed: () => auth.logout(),
              ),
          ] else if (user?.isOrder == true) ...[
            if (!widget.isEmbedded)
              IconButton(
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.logout_rounded),
                tooltip: 'Sign Out',
                onPressed: () => auth.logout(),
              ),
          ] else
            PopupMenuButton<String>(
              icon: const Icon(Icons.more_vert_rounded),
              tooltip: 'More Options',
              onSelected: (val) {
                if (val == 'assign_routes') {
                  AssignRoutesDialog.show(context);
                } else if (val == 'all_orders') {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) =>
                          AllOrdersScreen(initialDate: _selectedDate),
                    ),
                  );
                } else if (val == 'products_admin') {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => const AdminProductsScreen(),
                    ),
                  );
                } else if (val == 'logout') {
                  auth.logout();
                }
              },
              itemBuilder: (_) => [
                if (user?.canAssignRoutes == true)
                  const PopupMenuItem(
                    value: 'assign_routes',
                    child: Text('Assign Routes'),
                  ),
                if (user?.isOrder != true)
                  const PopupMenuItem(
                    value: 'all_orders',
                    child: Text('All Booked Orders'),
                  ),
                if (user?.isSuperAdmin == true)
                  const PopupMenuItem(
                    value: 'products_admin',
                    child: Text('Products, Stock & Schemes'),
                  ),
                if (!widget.isEmbedded)
                  const PopupMenuItem(value: 'logout', child: Text('Sign Out')),
              ],
            ),
        ],
        bottom: widget.isEmbedded
            ? PreferredSize(
                preferredSize: const Size.fromHeight(48),
                child: Container(
                  decoration: const BoxDecoration(
                    color: Colors.white,
                    border: Border(top: BorderSide(color: AppTheme.border)),
                  ),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  child: Row(
                    children: [
                      _buildHeaderTabChip(
                        title: 'Retailers (${pendingShops.length})',
                        icon: Icons.storefront_outlined,
                        isSelected: _currentBottomNavIndex == 0,
                        onTap: () => setState(() => _currentBottomNavIndex = 0),
                      ),
                      const SizedBox(width: 6),
                      _buildHeaderTabChip(
                        title: 'Route Map',
                        icon: Icons.map_outlined,
                        isSelected: _currentBottomNavIndex == 1,
                        onTap: () => setState(() => _currentBottomNavIndex = 1),
                      ),
                      const SizedBox(width: 6),
                      _buildHeaderTabChip(
                        title: 'Orders (${userDateOrders.length})',
                        icon: Icons.receipt_long_outlined,
                        isSelected: _currentBottomNavIndex == 2,
                        onTap: () => setState(() => _currentBottomNavIndex = 2),
                      ),
                    ],
                  ),
                ),
              )
            : null,
      ),
      body: SmoothTabStack(
        index: _currentBottomNavIndex,
        builders: [
          (_) => ResponsiveContent(
            maxWidth: 860,
            child: _buildRetailersTab(
              availableRoutes,
              selectedRoute,
              pendingShops,
              completedShops,
              allRouteShops,
              allDateOrders,
              provider,
            ),
          ),
          (_) => _buildOrderMapTab(allRouteShops, completedShops, bookedShopIds),
          (_) => ResponsiveContent(
            maxWidth: 860,
            child: _buildTransactionsTab(userDateAllOrders),
          ),
        ],
      ),
      bottomNavigationBar: widget.isEmbedded
          ? null
          : NavigationBar(
              selectedIndex: _currentBottomNavIndex,
              onDestinationSelected: (idx) =>
                  setState(() => _currentBottomNavIndex = idx),
              indicatorColor: _bizomBlue.withValues(alpha: 0.12),
              destinations: [
                NavigationDestination(
                  icon: const Icon(Icons.storefront_outlined),
                  selectedIcon: const Icon(Icons.storefront, color: _bizomBlue),
                  label: 'Retailers (${pendingShops.length})',
                ),
                const NavigationDestination(
                  icon: Icon(Icons.map_outlined),
                  selectedIcon: Icon(Icons.map, color: _bizomBlue),
                  label: 'Route Map',
                ),
                NavigationDestination(
                  icon: const Icon(Icons.receipt_long_outlined),
                  selectedIcon: const Icon(
                    Icons.receipt_long,
                    color: _bizomBlue,
                  ),
                  label: 'Transactions (${userDateOrders.length})',
                ),
              ],
            ),
    );
  }

  Widget _buildHeaderTabChip({
    required String title,
    required IconData icon,
    required bool isSelected,
    required VoidCallback onTap,
  }) {
    return Expanded(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 8),
          decoration: BoxDecoration(
            color: isSelected ? _bizomBlue : AppTheme.subtleSurface,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                icon,
                size: 15,
                color: isSelected ? Colors.white : AppTheme.textSecondary,
              ),
              const SizedBox(width: 4),
              Flexible(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: isSelected ? FontWeight.w700 : FontWeight.w600,
                    color: isSelected ? Colors.white : AppTheme.textPrimary,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildRetailersTab(
    List<RouteModel> availableRoutes,
    RouteModel selectedRoute,
    List<ShopModel> pendingShops,
    List<ShopModel> completedShops,
    List<ShopModel> allRouteShops,
    List<SalesOrderModel> dateOrders,
    CollectionProvider provider,
  ) {
    final isToday = _isSameDay(_selectedDate, DateTime.now());

    return Column(
      children: [
        // Green "Today" Bar matching Bizom Reference Image 1
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(vertical: 5),
          color: const Color(0xFF16A34A),
          child: Text(
            isToday ? 'Today' : DateFormat('EEEE').format(_selectedDate),
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.bold,
              fontSize: 12.5,
            ),
          ),
        ),

        // Today-Only Date & Beat Header (Locked to Today's Date)
        Container(
          color: Colors.white,
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
          child: Center(
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 2,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.calendar_today_outlined,
                        size: 13,
                        color: _bizomBlue,
                      ),
                      const SizedBox(width: 5),
                      Text(
                        DateFormat('dd MMMM yyyy').format(_selectedDate),
                        style: const TextStyle(
                          fontWeight: FontWeight.w600,
                          fontSize: 12.5,
                          color: Color(0xFF475569),
                        ),
                      ),
                    ],
                  ),
                ),
                if (availableRoutes.length > 1)
                  DropdownButtonHideUnderline(
                    child: DropdownButton<String>(
                      isExpanded: true,
                      value:
                          availableRoutes.any((r) => r.id == _selectedRouteId)
                          ? _selectedRouteId
                          : availableRoutes.first.id,
                      isDense: true,
                      itemHeight: kMinInteractiveDimension,
                      onTap: () => FocusManager.instance.primaryFocus?.unfocus(),
                      alignment: Alignment.center,
                      icon: const Icon(
                        Icons.keyboard_arrow_down_rounded,
                        color: _bizomBlue,
                        size: 18,
                      ),
                      items: availableRoutes.map((r) {
                        return DropdownMenuItem(
                          value: r.id,
                          child: Text(
                            provider.formatOutletDisplay(r.name).toUpperCase(),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 13.5,
                              color: Color(0xFF0F172A),
                            ),
                          ),
                        );
                      }).toList(),
                      onChanged: (val) {
                        if (val != null) setState(() => _selectedRouteId = val);
                      },
                    ),
                  )
                else
                  Text(
                    selectedRoute.name.toUpperCase(),
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 13.5,
                      color: Color(0xFF0F172A),
                    ),
                  ),
              ],
            ),
          ),
        ),

        // 3 Status Tabs: Pending (X) | Completed (Y) | All (Z) + Add Shop Button
        NearbyProximityTrigger(
          auth: context.read<AuthProvider>(),
          provider: provider,
          hintWhenNearby: 'Nearby stores first',
          hintWhenOffline: 'GPS off • Refresh for nearby',
        ),
        Container(
          color: Colors.white,
          padding: const EdgeInsets.only(right: 10),
          child: Row(
            children: [
              Expanded(
                child: TabBar(
                  controller: _retailerStatusTabController,
                  indicatorColor: _bizomBlue,
                  indicatorWeight: 2.5,
                  labelColor: _bizomBlue,
                  unselectedLabelColor: const Color(0xFF64748B),
                  labelPadding: const EdgeInsets.symmetric(horizontal: 4),
                  labelStyle: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 12.5,
                  ),
                  tabs: [
                    Tab(text: 'Pending (${pendingShops.length})'),
                    Tab(text: 'Completed (${completedShops.length})'),
                    Tab(text: 'All (${allRouteShops.length})'),
                  ],
                ),
              ),
              InkWell(
                onTap: () => _openAddShop(
                  selectedRoute.id.isNotEmpty ? selectedRoute.id : null,
                ),
                borderRadius: BorderRadius.circular(8),
                child: Tooltip(
                  message: 'Add New Retailer / Outlet',
                  child: Container(
                    padding: const EdgeInsets.all(7),
                    decoration: BoxDecoration(
                      color: const Color(0xFFEFF6FF),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: _bizomBlue.withValues(alpha: 0.3),
                      ),
                    ),
                    child: const Icon(
                      Icons.add_business_outlined,
                      size: 18,
                      color: _bizomBlue,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),

        // Expandable Search bar
        if (_showSearchBar || _searchQuery.isNotEmpty)
          Container(
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 8),
            color: Colors.white,
            child: Container(
              height: 38,
              decoration: BoxDecoration(
                color: const Color(0xFFF1F5F9),
                borderRadius: BorderRadius.circular(8),
              ),
              child: TextField(
                controller: _searchController,
                autofocus: _showSearchBar && _searchQuery.isEmpty,
                decoration: InputDecoration(
                  hintText: 'Search outlet name, ID or address...',
                  hintStyle: const TextStyle(
                    fontSize: 12,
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
                  border: InputBorder.none,
                  contentPadding: const EdgeInsets.symmetric(vertical: 8),
                ),
                onChanged: (val) => setState(() => _searchQuery = val),
              ),
            ),
          ),

        const Divider(height: 1, thickness: 1, color: Color(0xFFE2E8F0)),

        // Outlets List View
        Expanded(
          child: TabBarView(
            controller: _retailerStatusTabController,
            children: [
              _buildShopsListView(pendingShops, false, dateOrders, provider),
              _buildShopsListView(completedShops, true, dateOrders, provider),
              _buildShopsListView(allRouteShops, null, dateOrders, provider),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildShopsListView(
    List<ShopModel> shops,
    bool? isCompletedFilter,
    List<SalesOrderModel> dateOrders,
    CollectionProvider provider,
  ) {
    final filtered = shops.where((s) {
      if (_searchQuery.trim().isEmpty) return true;
      return MarathiSearchHelper.matches(s.name, _searchQuery) ||
          MarathiSearchHelper.matches(s.address, _searchQuery) ||
          s.id.toLowerCase().contains(_searchQuery.toLowerCase()) ||
          s.mobileNumber.contains(_searchQuery);
    }).toList();

    if (filtered.isEmpty) {
      final authUser = context.read<AuthProvider>().currentUser;
      final isUnassignedFieldStaff =
          authUser != null &&
          !authUser.bypassRouteScoping &&
          authUser.effectiveAssignedRouteIds.isEmpty;
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                isUnassignedFieldStaff
                    ? Icons.route_outlined
                    : (isCompletedFilter == true
                          ? Icons.check_circle_outline_rounded
                          : Icons.storefront_outlined),
                size: 56,
                color: isUnassignedFieldStaff
                    ? Colors.amber.shade700
                    : const Color(0xFFCBD5E1),
              ),
              const SizedBox(height: 10),
              Text(
                isUnassignedFieldStaff
                    ? 'No Route Assigned Today'
                    : (isCompletedFilter == true
                          ? 'No orders booked yet today on this route.'
                          : 'No outlets found.'),
                style: const TextStyle(
                  fontWeight: FontWeight.bold,
                  color: Color(0xFF64748B),
                  fontSize: 14,
                ),
                textAlign: TextAlign.center,
              ),
              if (isUnassignedFieldStaff) ...[
                const SizedBox(height: 6),
                const Text(
                  'Ask Super Admin to assign your beat. Assigned routes automatically clear at 10:00 PM.',
                  style: TextStyle(color: Color(0xFF94A3B8), fontSize: 12),
                  textAlign: TextAlign.center,
                ),
              ],
            ],
          ),
        ),
      );
    }

    // Two-month activity badges (matching OCT NOV in reference screenshot 1)
    final prevMonthDate = DateTime(
      _selectedDate.year,
      _selectedDate.month - 1,
      1,
    );
    final currMonthLabel = DateFormat(
      'MMM',
    ).format(_selectedDate).toUpperCase();
    final prevMonthLabel = DateFormat(
      'MMM',
    ).format(prevMonthDate).toUpperCase();

    return ValueListenableBuilder<({double latitude, double longitude})?>(
      valueListenable: LocationTrackingService().livePositionNotifier,
      builder: (ctx, livePos, _) {
        final sortedFiltered = ShopProximityHelper.sortByProximity(
          filtered,
          shopFor: (s) => s,
          currentPosition: livePos,
        );

        return ListView.separated(
          padding: const EdgeInsets.all(10),
          itemCount: sortedFiltered.length,
          separatorBuilder: (context, index) => const SizedBox(height: 8),
          itemBuilder: (ctx, index) {
            final shop = sortedFiltered[index];
            final distMeters = ShopProximityHelper.distanceMeters(
              shop: shop,
              currentPosition: livePos,
            );
            final isNearby = ShopProximityHelper.isWithinRadius(distMeters);
            final shopTodayOrders = dateOrders
                .where((o) => o.shopId == shop.id)
                .toList();
            final cancelledTodayOrders = provider.salesOrders
                .where(
                  (o) =>
                      _isCancelledOrder(o) &&
                      !o.isNoOrder &&
                      o.shopId == shop.id &&
                      _isSameDay(o.orderDate, _selectedDate),
                )
                .toList()
              ..sort((a, b) => b.orderDate.compareTo(a.orderDate));
            final latestCancelledOrder = cancelledTodayOrders.firstOrNull;
            final bookedTodayOrders =
                shopTodayOrders.where((o) => !o.isNoOrder).toList();
            final noOrderVisit =
                shopTodayOrders.where((o) => o.isNoOrder).firstOrNull;
            final hasBookedOrder = bookedTodayOrders.isNotEmpty;
            final hasNoOrder = !hasBookedOrder && noOrderVisit != null;
            final hasOrder = hasBookedOrder || hasNoOrder;
            final shopDayCases = bookedTodayOrders.fold<int>(
              0,
              (sum, o) => sum + o.totalCases,
            );
            final shopDayUnits = bookedTodayOrders.fold<int>(
              0,
              (sum, o) => sum + o.totalLooseUnits,
            );
            final shopDayAmount = bookedTodayOrders.fold<double>(
              0.0,
              (sum, o) => sum + o.totalAmount,
            );
            final shopDayLines = bookedTodayOrders.fold<int>(
              0,
              (sum, o) => sum + o.items.length,
            );

            final allShopHistory = provider.getPreviousOrdersForShop(
              shop.id,
              limit: 25,
            );
            final lastVisitDate = allShopHistory.isNotEmpty
                ? DateFormat('dd MMMM yyyy').format(allShopHistory.first.orderDate)
                : 'Not visited';
            final hasPrevMonth = allShopHistory.any(
              (o) =>
                  o.orderDate.year == prevMonthDate.year &&
                  o.orderDate.month == prevMonthDate.month,
            );
            final hasCurrMonth =
                hasOrder ||
                allShopHistory.any(
                  (o) =>
                      o.orderDate.year == _selectedDate.year &&
                      o.orderDate.month == _selectedDate.month,
                );

            final shortId = shop.id.length > 6
                ? shop.id.substring(shop.id.length - 6)
                : shop.id;

            return Container(
              key: ValueKey('order_shop_card_${shop.id}'),
              decoration: BoxDecoration(
                color: isNearby
                    ? ShopProximityHelper.nearbyFillColor
                    : Colors.white,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: isNearby
                      ? ShopProximityHelper.nearbyBorderColor
                      : (hasBookedOrder
                            ? const Color(0xFF86EFAC)
                            : (hasNoOrder
                                  ? const Color(0xFFFCD34D)
                                  : const Color(0xFFE2E8F0))),
                  width: (isNearby || hasOrder) ? 1.4 : 1.0,
                ),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.025),
                    blurRadius: 4,
                    offset: const Offset(0, 1),
                  ),
                ],
              ),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: () => hasOrder
                    ? _showCompletedShopSheet(shop, shopTodayOrders)
                    : _openOutletOrder(shop),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 11, 6, 8),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (isNearby) ...[
                            NearbyStoreBadge(distanceMeters: distMeters!),
                            const SizedBox(height: 6),
                          ],
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          // Store Square Thumbnail (shows saved store photo if available)
                          StorePhotoThumbnail(
                            photoSource: shop.storePhoto,
                            width: 44,
                            height: 44,
                            viewerTitle: provider.formatOutletDisplay(
                              shop.name,
                            ),
                            viewerSubtitle: shop.address.trim().isNotEmpty
                                ? shop.address.trim()
                                : null,
                            fallback: Container(
                              width: 44,
                              height: 44,
                              decoration: BoxDecoration(
                                color: hasBookedOrder
                                    ? const Color(0xFFECFDF5)
                                    : (hasNoOrder
                                          ? const Color(0xFFFEF3C7)
                                          : const Color(0xFFF1F5F9)),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Icon(
                                hasNoOrder
                                    ? Icons.event_busy_rounded
                                    : Icons.storefront_rounded,
                                color: hasBookedOrder
                                    ? const Color(0xFF16A34A)
                                    : (hasNoOrder
                                          ? const Color(0xFFD97706)
                                          : const Color(0xFF94A3B8)),
                                size: 24,
                              ),
                            ),
                          ),
                          const SizedBox(width: 11),

                          // Status + Store Name + ID + Address
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Text(
                                      hasBookedOrder
                                          ? 'Completed'
                                          : (hasNoOrder
                                                ? 'No Order'
                                                : 'Not Started'),
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w700,
                                        color: hasBookedOrder
                                            ? const Color(0xFF16A34A)
                                            : (hasNoOrder
                                                  ? const Color(0xFFD97706)
                                                  : const Color(0xFF64748B)),
                                      ),
                                    ),
                                    if (shop.hasGst) ...[
                                      const SizedBox(width: 6),
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 5,
                                          vertical: 1,
                                        ),
                                        decoration: BoxDecoration(
                                          color: const Color(0xFFEFF6FF),
                                          borderRadius: BorderRadius.circular(
                                            4,
                                          ),
                                          border: Border.all(
                                            color: const Color(0xFFBFDBFE),
                                          ),
                                        ),
                                        child: const Text(
                                          'GST',
                                          style: TextStyle(
                                            fontSize: 9.5,
                                            fontWeight: FontWeight.w800,
                                            color: Color(0xFF1D4ED8),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  provider
                                      .formatOutletDisplay(shop.name)
                                      .toUpperCase(),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w800,
                                    fontSize: 13.5,
                                    color: Color(0xFF0F172A),
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  'ID: $shortId${shop.address.trim().isNotEmpty ? ' • ${shop.address.trim()}' : ''}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 11,
                                    color: Color(0xFF64748B),
                                  ),
                                ),
                              ],
                            ),
                          ),

                          // Top-Right Pin + Info (i) + 3-Dot Action Cluster
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Padding(
                                padding: const EdgeInsets.only(right: 2),
                                child: Icon(
                                  shop.hasLocation
                                      ? Icons.location_on_rounded
                                      : Icons.location_off_outlined,
                                  size: 18,
                                  color: shop.hasLocation
                                      ? const Color(0xFF16A34A)
                                      : const Color(0xFF94A3B8),
                                ),
                              ),
                              InkWell(
                                onTap: () => _openOutletInfo(shop),
                                borderRadius: BorderRadius.circular(14),
                                child: const Padding(
                                  padding: EdgeInsets.all(4),
                                  child: Icon(
                                    Icons.info_outline_rounded,
                                    size: 19,
                                    color: Color(0xFF334155),
                                  ),
                                ),
                              ),
                              IconButton(
                                tooltip: 'Edit Store Information',
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints(
                                  minWidth: 32,
                                  minHeight: 32,
                                ),
                                icon: const Icon(
                                  Icons.edit_outlined,
                                  size: 19,
                                  color: Color(0xFF64748B),
                                ),
                                onPressed: () async {
                                  final edited =
                                      await Navigator.push<ShopModel>(
                                        context,
                                        MaterialPageRoute(
                                          builder: (_) => AddShopScreen(
                                            existingShop: shop,
                                            allowDeleteShop: false,
                                          ),
                                        ),
                                      );
                                  if (edited != null && mounted) {
                                    setState(() {});
                                  }
                                },
                              ),
                            ],
                          ),
                        ],
                      ),

                      const SizedBox(height: 8),
                      // Last Visited + Two-Month Indicator (matching OCT NOV in Reference Image 1)
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Flexible(
                            child: Text(
                              'Last Visited: $lastVisitDate',
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 11.5,
                                color: Color(0xFF475569),
                              ),
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.only(right: 6),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  prevMonthLabel,
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w800,
                                    color: hasPrevMonth
                                        ? const Color(0xFF16A34A)
                                        : const Color(0xFF94A3B8),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  currMonthLabel,
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w800,
                                    color: hasCurrMonth
                                        ? const Color(0xFF16A34A)
                                        : const Color(0xFF94A3B8),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),

                // Bottom Green Strip on Completed Cards / Amber Strip on No Order Visits
                if (hasBookedOrder)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 7,
                    ),
                    color: const Color(0xFFECFDF5),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.check_rounded,
                          size: 15,
                          color: Color(0xFF15803D),
                        ),
                        const SizedBox(width: 6),
                        const Text(
                          'Orders',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF15803D),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            shopDayAmount > 0
                                ? '$shopDayCases CS, $shopDayUnits UT • ${CurrencyFormatter.format(shopDayAmount)}'
                                : '$shopDayCases CS, $shopDayUnits UT • $shopDayLines items',
                            textAlign: TextAlign.right,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF15803D),
                            ),
                          ),
                        ),
                      ],
                    ),
                  )
                else if (hasNoOrder)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 7,
                    ),
                    color: const Color(0xFFFEF3C7),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.info_outline_rounded,
                          size: 15,
                          color: Color(0xFFB45309),
                        ),
                        const SizedBox(width: 6),
                        const Text(
                          'No Order',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFFB45309),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            noOrderVisit.noOrderReason ?? '',
                            textAlign: TextAlign.right,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFFB45309),
                            ),
                          ),
                        ),
                      ],
                    ),
                  )
                else if (latestCancelledOrder != null)
                  Container(
                    key: ValueKey('shop_cancelled_order_banner_${shop.id}'),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 7,
                    ),
                    color: const Color(0xFFFEF2F2),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.cancel_outlined,
                          size: 15,
                          color: Color(0xFFB91C1C),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            'Order #${latestCancelledOrder.orderNumber} Cancelled',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFFB91C1C),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        const Text(
                          'Tap to re-book',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFFDC2626),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
      },
    );
  }

  Widget _buildOrderMapTab(
    List<ShopModel> allRouteShops,
    List<ShopModel> completedShops,
    Set<String> bookedShopIds,
  ) {
    final provider = context.watch<CollectionProvider>();
    final authUser = context.watch<AuthProvider>().currentUser;
    final shopsWithResolvedCoords = <({ShopModel shop, LatLng coords})>[
      for (final s in allRouteShops)
        if (ShopProximityHelper.resolveShopCoordinates(s) case final c?)
          if (_mapStatusFilter == 'all' ||
              (_mapStatusFilter == 'pending' &&
                  !bookedShopIds.contains(s.id)) ||
              (_mapStatusFilter == 'completed' &&
                  bookedShopIds.contains(s.id)))
            (shop: s, coords: LatLng(c.latitude, c.longitude)),
    ];
    final isUnassignedFieldStaff =
        authUser != null &&
        !authUser.bypassRouteScoping &&
        authUser.effectiveAssignedRouteIds.isEmpty;

    return ValueListenableBuilder<({double latitude, double longitude})?>(
      valueListenable: LocationTrackingService().livePositionNotifier,
      builder: (context, livePos, _) {
        final effectiveLat = livePos?.latitude ?? authUser?.latitude;
        final effectiveLng = livePos?.longitude ?? authUser?.longitude;
        final hasLiveGps =
            effectiveLat != null &&
            effectiveLng != null &&
            effectiveLat != 0.0 &&
            effectiveLng != 0.0;

        LatLng initialCenter = const LatLng(
          18.8567,
          73.8847,
        ); // Default Khed / Pune
        if (hasLiveGps) {
          initialCenter = LatLng(effectiveLat, effectiveLng);
        } else if (shopsWithResolvedCoords.isNotEmpty) {
          initialCenter = shopsWithResolvedCoords.first.coords;
        }

        final ({double latitude, double longitude})? effectivePos = hasLiveGps
            ? (latitude: effectiveLat, longitude: effectiveLng)
            : null;
        final routeCandidates = shopsWithResolvedCoords
            .where((e) => !bookedShopIds.contains(e.shop.id))
            .map((e) => e.shop)
            .toList();
        final coordsLookup = {
          for (final e in shopsWithResolvedCoords) e.shop.id: e.coords,
        };
        final routePlan = _isRouteActive
            ? RouteGuidanceHelper.buildPlan(
                candidates: routeCandidates.isNotEmpty
                    ? routeCandidates
                    : shopsWithResolvedCoords.map((e) => e.shop).toList(),
                getCoords: (s) => coordsLookup[s.id],
                livePosition: effectivePos,
                visitedShopIds: _visitedRouteShopIds,
                formatShopName: provider.formatOutletDisplay,
              )
            : null;
        final stopNumByShopId = <String, int>{
          if (routePlan != null)
            for (final st in routePlan.stops) st.shop.id: st.stepNumber,
        };

        return Stack(
          children: [
            SmoothGoogleMapSurface(
              controller: _mapController,
              minZoom: 6.0,
              maxZoom: 20.0,
              child: FlutterMap(
                mapController: _mapController,
                options: MapOptions(
                  initialCenter: initialCenter,
                  initialZoom: 13.5,
                  minZoom: 6.0,
                  maxZoom: 20.0,
                  backgroundColor: const Color(0xFFEBEAE4),
                  interactionOptions: kSmoothMapInteractionOptions,
                ),
                children: [
                  buildSmoothMapTileLayer(style: _mapStyle),
                  if (routePlan != null && !routePlan.isEmpty)
                    PolylineLayer(
                      polylines: RouteGuidanceHelper.buildPolylines(routePlan),
                    ),
                  MarkerLayer(
                    markers: [
                      ...shopsWithResolvedCoords.map((entry) {
                        final s = entry.shop;
                        final pos = entry.coords;
                        final hasOrder = bookedShopIds.contains(s.id);
                        final distM = ShopProximityHelper.distanceMeters(
                          shop: s,
                          currentPosition: effectivePos,
                        );
                        final isNearby =
                            ShopProximityHelper.isWithinRadius(distM);
                        final stopNum = stopNumByShopId[s.id];
                        final isNextStop = stopNum == 1;

                        return buildFixedOutletMarker(
                          point: pos,
                          name: provider.formatOutletDisplay(s.name),
                          isCompleted: hasOrder ||
                              (_isRouteActive &&
                                  _visitedRouteShopIds.contains(s.id)),
                          isNearby: isNearby,
                          routeStopNumber: stopNum,
                          isActiveRouteStop: isNextStop,
                          baseColor: _bizomBlue,
                          showLabel: _zoomLabelCtrl.showZoomedLabels ||
                              isNearby ||
                              isNextStop ||
                              shopsWithResolvedCoords.length <= 12,
                          onTap: () {
                            double currentZoom = 15.0;
                            try {
                              currentZoom = _mapController.camera.zoom;
                            } catch (_) {}
                            smoothAnimatedMapMove(
                              controller: _mapController,
                              vsync: this,
                              destLocation: pos,
                              destZoom:
                                  currentZoom < 14.8 ? 15.2 : currentZoom,
                              minZoom: 6.0,
                            );
                            _showShopMapBottomSheet(
                              s,
                              hasOrder,
                              distanceKm:
                                  distM == null ? null : distM / 1000.0,
                            );
                          },
                        );
                      }),
                      if (hasLiveGps)
                        buildFixedLiveLocationMarker(
                          LatLng(effectiveLat, effectiveLng),
                        ),
                    ],
                  ),
                ],
              ),
            ),

            // Top HUD (compact & non-blocking so the entire map stays pinch/pan-ready)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: SafeArea(
                bottom: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Flexible(
                            child: Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                GoogleMapStylePill(
                                  currentStyle: _mapStyle,
                                  onChanged: (style) =>
                                      setState(() => _mapStyle = style),
                                ),
                                if (shopsWithResolvedCoords.isNotEmpty)
                                  StartRoutePillButton(
                                    isActive: _isRouteActive,
                                    remainingStops:
                                        routePlan?.stops.length ?? 0,
                                    onPressed: () {
                                      if (_isRouteActive) {
                                        setState(() {
                                          _isRouteActive = false;
                                          _visitedRouteShopIds.clear();
                                          _initialRouteTotalCount = 0;
                                        });
                                        return;
                                      }
                                      final initial =
                                          RouteGuidanceHelper.buildPlan(
                                            candidates:
                                                routeCandidates.isNotEmpty
                                                    ? routeCandidates
                                                    : shopsWithResolvedCoords
                                                          .map((e) => e.shop)
                                                          .toList(),
                                            getCoords: (s) => coordsLookup[s.id],
                                            livePosition: effectivePos,
                                            formatShopName:
                                                provider.formatOutletDisplay,
                                          );
                                      setState(() {
                                        _isRouteActive = true;
                                        _visitedRouteShopIds.clear();
                                        _initialRouteTotalCount =
                                            initial.stops.length;
                                      });
                                      if (initial.nextStop != null) {
                                        smoothAnimatedMapMove(
                                          controller: _mapController,
                                          vsync: this,
                                          destLocation: initial.nextStop!.coords,
                                          destZoom: 15.0,
                                          minZoom: 6.0,
                                        );
                                      }
                                    },
                                  ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          Builder(
                            builder: (topCtx) {
                              final isCompactHeight =
                                  MediaQuery.sizeOf(topCtx).height < 520;
                              final buttons = <Widget>[
                                FloatingActionButton.small(
                                  heroTag: 'map_recenter',
                                  backgroundColor:
                                      Colors.white.withValues(alpha: 0.94),
                                  foregroundColor: const Color(0xFF1A73E8),
                                  tooltip: 'My GPS Location',
                                  onPressed: () async {
                                    final auth = context.read<AuthProvider>();
                                    final collProv =
                                        context.read<CollectionProvider>();
                                    final messenger =
                                        ScaffoldMessenger.of(context);
                                    final fix =
                                        await LocationService.getCurrentLocationWithStatus();
                                    if (!mounted) return;
                                    if (fix.hasLocation) {
                                      LocationTrackingService().captureImmediate(
                                        auth: auth,
                                        collectionProvider: collProv,
                                      );
                                      smoothAnimatedMapMove(
                                        controller: _mapController,
                                        vsync: this,
                                        destLocation: LatLng(
                                          fix.latitude!,
                                          fix.longitude!,
                                        ),
                                        destZoom: 15.5,
                                        minZoom: 6.0,
                                      );
                                    } else if (shopsWithResolvedCoords.isNotEmpty) {
                                      smoothAnimatedMapMove(
                                        controller: _mapController,
                                        vsync: this,
                                        destLocation:
                                            shopsWithResolvedCoords.first.coords,
                                        destZoom: 14.0,
                                        minZoom: 6.0,
                                      );
                                    } else {
                                      messenger.showSnackBar(
                                        SnackBar(
                                          content: Text(
                                            fix.errorMessage ??
                                                'Could not fetch GPS.',
                                          ),
                                          behavior: SnackBarBehavior.floating,
                                        ),
                                      );
                                    }
                                  },
                                  child: const Icon(Icons.my_location_rounded),
                                ),
                                if (shopsWithResolvedCoords.any(
                                  (e) => !bookedShopIds.contains(e.shop.id),
                                )) ...[
                                  SizedBox(
                                    width: isCompactHeight ? 8 : 0,
                                    height: isCompactHeight ? 0 : 8,
                                  ),
                                  FloatingActionButton.small(
                                    heroTag: 'map_nearest_pending',
                                    backgroundColor:
                                        Colors.white.withValues(alpha: 0.94),
                                    foregroundColor: const Color(0xFF0F172A),
                                    tooltip: 'Nearest Pending Outlet',
                                    onPressed: () {
                                      final origin = hasLiveGps
                                          ? LatLng(effectiveLat, effectiveLng)
                                          : initialCenter;
                                      final pendingEntries =
                                          shopsWithResolvedCoords
                                              .where(
                                                (e) => !bookedShopIds
                                                    .contains(e.shop.id),
                                              )
                                              .toList();
                                      final coordsByShopId = {
                                        for (final e in pendingEntries)
                                          e.shop.id: e.coords,
                                      };
                                      final nearest = findNearestShop(
                                        origin: origin,
                                        candidates: pendingEntries
                                            .map((e) => e.shop)
                                            .toList(),
                                        getLatLng: (s) => coordsByShopId[s.id]!,
                                      );
                                      if (nearest == null) return;
                                      final pos = coordsByShopId[nearest.shop.id]!;
                                      smoothAnimatedMapMove(
                                        controller: _mapController,
                                        vsync: this,
                                        destLocation: pos,
                                        destZoom: 16.5,
                                        minZoom: 6.0,
                                      );
                                      _showShopMapBottomSheet(
                                        nearest.shop,
                                        false,
                                        distanceKm: nearest.distanceKm,
                                      );
                                    },
                                    child: const Icon(Icons.near_me_rounded),
                                  ),
                                ],
                              ];
                              return isCompactHeight
                                  ? Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: buttons,
                                    )
                                  : Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: buttons,
                                    );
                            },
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Container(
                        padding: const EdgeInsets.all(3),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.94),
                          borderRadius: BorderRadius.circular(20),
                          boxShadow: const [
                            BoxShadow(color: Colors.black12, blurRadius: 4),
                          ],
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            for (final opt in const [
                              ('all', 'All'),
                              ('pending', 'Pending'),
                              ('completed', 'Done'),
                            ])
                              InkWell(
                                onTap: () =>
                                    setState(() => _mapStatusFilter = opt.$1),
                                borderRadius: BorderRadius.circular(16),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 4,
                                  ),
                                  decoration: BoxDecoration(
                                    color: _mapStatusFilter == opt.$1
                                        ? _bizomBlue
                                        : Colors.transparent,
                                    borderRadius: BorderRadius.circular(16),
                                  ),
                                  child: Text(
                                    opt.$2,
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                      color: _mapStatusFilter == opt.$1
                                          ? Colors.white
                                          : const Color(0xFF475569),
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),

            // Bottom HUD (no Scrollable hit-shield over open map area so 2-finger pinch works everywhere)
            Positioned(
              left: 12,
              right: 12,
              bottom: 12,
              child: SafeArea(
                top: false,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Align(
                      alignment: Alignment.bottomRight,
                      child: MapZoomControlPill(
                        horizontal: MediaQuery.sizeOf(context).height < 520,
                        onZoomIn: () => smoothStepMapZoom(
                          controller: _mapController,
                          vsync: this,
                          deltaZoom: 1.0,
                          minZoom: 6.0,
                        ),
                        onZoomOut: () => smoothStepMapZoom(
                          controller: _mapController,
                          vsync: this,
                          deltaZoom: -1.0,
                          minZoom: 6.0,
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    if (_isRouteActive && routePlan != null)
                      RouteGuidanceBottomCard(
                        plan: routePlan,
                        totalPlannedCount: _initialRouteTotalCount > 0
                            ? _initialRouteTotalCount
                            : routeCandidates.length,
                        formatShopName: provider.formatOutletDisplay,
                        onFitRoute: () {
                          if (routePlan.stops.isEmpty) return;
                          final bounds = LatLngBounds.fromPoints([
                            routePlan.origin,
                            for (final st in routePlan.stops) st.coords,
                          ]);
                          try {
                            _mapController.fitCamera(
                              CameraFit.bounds(
                                bounds: bounds,
                                padding: const EdgeInsets.all(56),
                                maxZoom: 16.0,
                              ),
                            );
                          } catch (_) {}
                        },
                        onStopRoute: () => setState(() {
                          _isRouteActive = false;
                          _visitedRouteShopIds.clear();
                          _initialRouteTotalCount = 0;
                        }),
                        onOpenStepsSheet: () => showRouteItinerarySheet(
                          context,
                          plan: routePlan,
                          formatShopName: provider.formatOutletDisplay,
                          onSelectStop: (stop) {
                            smoothAnimatedMapMove(
                              controller: _mapController,
                              vsync: this,
                              destLocation: stop.coords,
                              destZoom: 16.0,
                              minZoom: 6.0,
                            );
                            _showShopMapBottomSheet(
                              stop.shop,
                              bookedShopIds.contains(stop.shop.id),
                              distanceKm: stop.legDistanceMeters / 1000.0,
                            );
                          },
                        ),
                        secondaryAction: routePlan.nextStop != null
                            ? OutlinedButton.icon(
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: _bizomBlue,
                                  visualDensity: VisualDensity.compact,
                                ),
                                icon: const Icon(Icons.add_shopping_cart, size: 15),
                                label: const Text(
                                  'Order',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                onPressed: () =>
                                    _openOutletOrder(routePlan.nextStop!.shop),
                              )
                            : null,
                        onMarkDoneNext: () {
                          final doneStop = routePlan.nextStop;
                          if (doneStop == null) return;
                          setState(() {
                            _visitedRouteShopIds.add(doneStop.shop.id);
                          });
                          final nextPlan = RouteGuidanceHelper.buildPlan(
                            candidates: routeCandidates.isNotEmpty
                                ? routeCandidates
                                : shopsWithResolvedCoords
                                      .map((e) => e.shop)
                                      .toList(),
                            getCoords: (s) => coordsLookup[s.id],
                            livePosition: (
                              latitude: doneStop.coords.latitude,
                              longitude: doneStop.coords.longitude,
                            ),
                            visitedShopIds: _visitedRouteShopIds,
                            formatShopName: provider.formatOutletDisplay,
                          );
                          if (nextPlan.nextStop != null) {
                            smoothAnimatedMapMove(
                              controller: _mapController,
                              vsync: this,
                              destLocation: nextPlan.nextStop!.coords,
                              destZoom: 15.5,
                              minZoom: 6.0,
                            );
                          }
                        },
                      )
                    else
                      Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.94),
                        borderRadius: BorderRadius.circular(12),
                        boxShadow: const [
                          BoxShadow(color: Colors.black12, blurRadius: 6),
                        ],
                      ),
                      child: isUnassignedFieldStaff
                          ? const Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(
                                  Icons.route_outlined,
                                  size: 15,
                                  color: Color(0xFFD97706),
                                ),
                                SizedBox(width: 6),
                                Flexible(
                                  child: Text(
                                    'No Route Assigned Today (Active until 10:00 PM once assigned)',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w700,
                                      color: Color(0xFF92400E),
                                    ),
                                  ),
                                ),
                              ],
                            )
                          : Row(
                              mainAxisAlignment: MainAxisAlignment.spaceAround,
                              children: [
                                Flexible(
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Container(
                                        width: 10,
                                        height: 10,
                                        decoration: const BoxDecoration(
                                          color: Color(0xFF16A34A),
                                          shape: BoxShape.circle,
                                        ),
                                      ),
                                      const SizedBox(width: 6),
                                      Flexible(
                                        child: Text(
                                          'Completed (${completedShops.length})',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.bold,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Flexible(
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Container(
                                        width: 10,
                                        height: 10,
                                        decoration: const BoxDecoration(
                                          color: Color(0xFF1A73E8),
                                          shape: BoxShape.circle,
                                        ),
                                      ),
                                      const SizedBox(width: 6),
                                      Flexible(
                                        child: Text(
                                          'Pending (${allRouteShops.length - completedShops.length})',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.bold,
                                          ),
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
            ),
          ],
        );
      },
    );
  }

  void _showShopMapBottomSheet(
    ShopModel shop,
    bool hasOrder, {
    double? distanceKm,
  }) {
    final provider = Provider.of<CollectionProvider>(context, listen: false);
    final orderForShop = provider.salesOrders
        .where(
          (o) =>
              !_isCancelledOrder(o) &&
              o.shopId == shop.id &&
              _isSameDay(o.orderDate, _selectedDate),
        )
        .firstOrNull;
    final resolvedCoords = ShopProximityHelper.resolveShopCoordinates(shop);
    final hasLatLng = resolvedCoords != null || shop.mapsUrl != null;

    showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (ctx) => Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    shop.name,
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 16,
                    ),
                  ),
                ),
                if (distanceKm != null) ...[
                  Container(
                    margin: const EdgeInsets.only(right: 6),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 7,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFFEFF6FF),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      distanceKm < 1.0
                          ? '${(distanceKm * 1000).round()} m'
                          : '${distanceKm.toStringAsFixed(1)} km',
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                        color: Color(0xFF007AFF),
                      ),
                    ),
                  ),
                ],
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: hasOrder
                        ? (orderForShop?.isNoOrder == true
                              ? const Color(0xFFFEF3C7)
                              : const Color(0xFFDCFCE7))
                        : const Color(0xFFFEF3C7),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    orderForShop?.isNoOrder == true
                        ? 'No Order'
                        : (hasOrder ? 'Order Completed' : 'Pending'),
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.bold,
                      color: hasOrder && orderForShop?.isNoOrder != true
                          ? const Color(0xFF15803D)
                          : const Color(0xFFB45309),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              shop.address,
              style: const TextStyle(color: Color(0xFF64748B), fontSize: 12),
            ),
            if (orderForShop != null) ...[
              const SizedBox(height: 6),
              Text(
                orderForShop.isNoOrder
                    ? 'Reason: ${orderForShop.noOrderReason ?? "Not specified"}'
                    : (orderForShop.totalAmount > 0
                          ? 'Booked: ${CurrencyFormatter.format(orderForShop.totalAmount)} (${orderForShop.totalCases} CS, ${orderForShop.totalLooseUnits} UT)'
                          : 'Booked: ${orderForShop.totalCases} CS, ${orderForShop.totalLooseUnits} UT (${orderForShop.items.length} items)'),
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 12.5,
                  color: orderForShop.isNoOrder
                      ? const Color(0xFFB45309)
                      : const Color(0xFF15803D),
                ),
              ),
            ],
            const SizedBox(height: 14),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                OutlinedButton.icon(
                  icon: const Icon(Icons.info_outline_rounded, size: 16),
                  label: const Text('Info'),
                  onPressed: () {
                    Navigator.pop(ctx);
                    _openOutletInfo(shop);
                  },
                ),
                if (hasLatLng) ...[
                  OutlinedButton.icon(
                    icon: const Icon(Icons.navigation_outlined, size: 16),
                    label: const Text('Google Maps'),
                    onPressed: () => launchExternalDirections(
                      lat: resolvedCoords?.latitude ?? 0.0,
                      lng: resolvedCoords?.longitude ?? 0.0,
                      label: shop.name,
                      existingMapsUrl: shop.mapsUrl,
                    ),
                  ),
                ],
                ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(backgroundColor: _bizomBlue),
                  icon: Icon(
                    hasOrder
                        ? Icons.edit_note_rounded
                        : Icons.add_shopping_cart,
                    size: 16,
                    color: Colors.white,
                  ),
                  label: Text(
                    hasOrder ? 'Edit Order' : 'Book Order',
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  onPressed: () {
                    Navigator.pop(ctx);
                    _openOutletOrder(shop, existingOrder: orderForShop);
                  },
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  // Transactions Tab (Matching Bizom Reference Image 3)
  Widget _buildTransactionsTab(List<SalesOrderModel> dateOrders) {
    final provider = context.watch<CollectionProvider>();
    if (dateOrders.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(
                Icons.receipt_long_outlined,
                size: 56,
                color: Color(0xFFCBD5E1),
              ),
              const SizedBox(height: 10),
              const Text(
                'No orders booked for this date.',
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 15,
                  color: Color(0xFF64748B),
                ),
              ),
              const SizedBox(height: 4),
              const Text(
                'Orders placed from the Retailers tab will appear here.',
                style: TextStyle(fontSize: 12, color: Color(0xFF94A3B8)),
              ),
            ],
          ),
        ),
      );
    }

    final filteredOrders = dateOrders.where((o) {
      switch (_txnFilter) {
        case 'Purva':
          return !o.isNoOrder && o.firm == 'Purva Enterprises';
        case 'Manas':
          return !o.isNoOrder && o.firm == 'Manas Sales';
        case 'Booked':
          return !o.isNoOrder && !_isCancelledOrder(o) && o.status == 'Booked';
        case 'Billed':
          return !o.isNoOrder && !_isCancelledOrder(o) && o.status == 'Billed';
        case 'Cancelled':
          return !o.isNoOrder && _isCancelledOrder(o);
        case 'No Order':
          return o.isNoOrder && !_isCancelledOrder(o);
        default:
          return true;
      }
    }).toList();

    final bookedTxnOrders = filteredOrders
        .where((o) => !o.isNoOrder && !_isCancelledOrder(o))
        .toList();
    final cancelledTxnCount =
        filteredOrders.where((o) => !o.isNoOrder && _isCancelledOrder(o)).length;
    final noOrderTxnCount =
        filteredOrders.where((o) => o.isNoOrder && !_isCancelledOrder(o)).length;

    final totalDayAmount = bookedTxnOrders.fold(
      0.0,
      (sum, o) => sum + o.totalAmount,
    );
    final totalDayCases = bookedTxnOrders.fold(
      0,
      (sum, o) => sum + o.totalCases,
    );
    final totalDayUnits = bookedTxnOrders.fold(
      0,
      (sum, o) => sum + o.totalLooseUnits,
    );

    return CustomScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      slivers: [
        SliverToBoxAdapter(
          child: Column(
            children: [
              // Filter Chips Strip (matching Image 3 pill row)
        Container(
          color: Colors.white,
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                'All',
                'Purva',
                'Manas',
                'Booked',
                'Billed',
                'Cancelled',
                'No Order',
              ].map((
                chip,
              ) {
                final isSelected = _txnFilter == chip;
                return Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: InkWell(
                    onTap: () => setState(() => _txnFilter = chip),
                    borderRadius: BorderRadius.circular(18),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: isSelected
                            ? const Color(0xFFE0E7FF)
                            : Colors.white,
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(
                          color: isSelected
                              ? _bizomBlue
                              : const Color(0xFFCBD5E1),
                        ),
                      ),
                      child: Text(
                        chip,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: isSelected
                              ? _bizomBlue
                              : const Color(0xFF334155),
                        ),
                      ),
                    ),
                  ),
                );
              }).toList(),
            ),
          ),
        ),

        // Summary Header Strip
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          color: const Color(0xFFF8FAFC),
          child: Wrap(
            spacing: 16,
            runSpacing: 8,
            alignment: WrapAlignment.spaceBetween,
            children: [
              _buildTransactionStat('Orders', '${bookedTxnOrders.length}'),
              if (cancelledTxnCount > 0)
                _buildTransactionStat('Cancelled', '$cancelledTxnCount'),
              if (noOrderTxnCount > 0)
                _buildTransactionStat('No Order', '$noOrderTxnCount'),
              _buildTransactionStat('Cases', '$totalDayCases CS'),
              _buildTransactionStat('Units', '$totalDayUnits UT'),
              if (totalDayAmount > 0)
                _buildTransactionStat(
                  'Amount',
                  CurrencyFormatter.format(totalDayAmount),
                ),
            ],
          ),
        ),
        if (context.read<AuthProvider>().currentUser?.isOrder != true) ...[
          Container(
            color: Colors.white,
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 8),
            child: InkWell(
              onTap: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => AllOrdersScreen(initialDate: _selectedDate),
                  ),
                );
              },
              borderRadius: BorderRadius.circular(8),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: const Color(0xFFEFF6FF),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: const Color(0xFFBFDBFE)),
                ),
                child: const Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      Icons.filter_list_rounded,
                      size: 16,
                      color: _bizomBlue,
                    ),
                    SizedBox(width: 6),
                    Text(
                      'All Booked Orders Master',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        color: _bizomBlue,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const Divider(height: 1),
        ],
              ],
            ),
          ),

        SliverPadding(
          padding: EdgeInsets.fromLTRB(
            10,
            10,
            10,
            MediaQuery.paddingOf(context).bottom + 24,
          ),
          sliver: SliverList.separated(
            itemCount: filteredOrders.length,
            separatorBuilder: (context, index) => const SizedBox(height: 10),
            itemBuilder: (ctx, index) {
              final order = filteredOrders[index];
              final isCancelled = _isCancelledOrder(order);
              final showAmountCol = order.totalAmount > 0;
              final shop =
                  provider.allShops
                      .where((s) => s.id == order.shopId)
                      .firstOrNull ??
                  ShopModel(
                    id: order.shopId,
                    name: order.shopName,
                    address: '',
                    routeId: order.routeId,
                    routeName: order.routeName,
                    mobileNumber: order.shopMobile,
                  );

              return Container(
                key: ValueKey('salesman_txn_order_${order.id}'),
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: isCancelled ? const Color(0xFFFFF5F5) : Colors.white,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: isCancelled
                        ? const Color(0xFFFCA5A5)
                        : const Color(0xFFE2E8F0),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Shop Title + Status Pill
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            order.shopName,
                            style: TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 14.5,
                              decoration: isCancelled
                                  ? TextDecoration.lineThrough
                                  : null,
                              color: isCancelled
                                  ? const Color(0xFF991B1B)
                                  : const Color(0xFF0F172A),
                            ),
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 2.5,
                          ),
                          decoration: BoxDecoration(
                            color: isCancelled
                                ? const Color(0xFFFEE2E2)
                                : (order.isNoOrder
                                      ? const Color(0xFFFEF3C7)
                                      : const Color(0xFFF3E8FF)),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            isCancelled
                                ? 'Cancelled'
                                : (order.isNoOrder
                                      ? 'No Order'
                                      : (order.status == 'Booked'
                                            ? 'Fulfilled'
                                            : order.status)),
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.bold,
                              color: isCancelled
                                  ? const Color(0xFFB91C1C)
                                  : (order.isNoOrder
                                        ? const Color(0xFFB45309)
                                        : const Color(0xFF6B21A8)),
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (isCancelled) ...[
                      const SizedBox(height: 6),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 9,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xFFFEE2E2),
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(color: const Color(0xFFFCA5A5)),
                        ),
                        child: Text(
                          (order.notes != null &&
                                  order.notes!.toLowerCase().contains('cancel'))
                              ? order.notes!
                              : 'Order Cancelled${order.notes != null && order.notes!.trim().isNotEmpty ? " • ${order.notes!.trim()}" : ""}',
                          style: const TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFFB91C1C),
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(height: 3),
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            '${order.isNoOrder ? "Visit" : "Order"} #${order.orderNumber}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 11.5,
                              color: Color(0xFF475569),
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          '• ${order.firm == 'Purva Enterprises' ? 'Purva' : 'Manas'} • ${DateFormat('hh:mm a').format(order.orderDate)}',
                          style: const TextStyle(
                            fontSize: 11,
                            color: Color(0xFF64748B),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Staff: ${order.salesmanName} (${provider.formatOutletDisplay(order.routeName)})${order.visitedOnLocation == true ? " • On Location" : (order.visitedOnLocation == false ? " • Not at Store (${order.formattedVisitDistance})" : "")}',
                      style: const TextStyle(
                        fontSize: 11,
                        color: Color(0xFF64748B),
                      ),
                    ),
                    const SizedBox(height: 8),
                    const Divider(height: 1),
                    const SizedBox(height: 8),

                    if (order.isNoOrder) ...[
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xFFFFFBEB),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: const Color(0xFFFDE68A)),
                        ),
                        child: Text(
                          'Reason: ${order.noOrderReason ?? "Not specified"}',
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFFB45309),
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                    ] else ...[
                    // Tabular Header Row (matching Image 3: Sku Name | Case/Bags | Unit | Amount)
                    Row(
                      children: [
                        const Expanded(
                          flex: 4,
                          child: Text(
                            'Sku Name',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFF64748B),
                            ),
                          ),
                        ),
                        const Expanded(
                          flex: 2,
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerRight,
                            child: Text(
                              'Case/Bags',
                              textAlign: TextAlign.right,
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: Color(0xFF64748B),
                              ),
                            ),
                          ),
                        ),
                        const Expanded(
                          flex: 2,
                          child: Text(
                            'Unit',
                            textAlign: TextAlign.right,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFF64748B),
                            ),
                          ),
                        ),
                        if (showAmountCol)
                          const Expanded(
                            flex: 3,
                            child: Text(
                              'Amount',
                              textAlign: TextAlign.right,
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: Color(0xFF64748B),
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 5),

                    // Line Items Table
                    ...order.items.map((it) {
                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 3),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              flex: 4,
                              child: Text(
                                it.discountPercent > 0
                                    ? '${it.displayName} (${OrderItem.formatDiscountPercent(it.discountPercent)} Sch)'
                                    : it.displayName,
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: Color(0xFF0F172A),
                                ),
                              ),
                            ),
                            Expanded(
                              flex: 2,
                              child: Text(
                                '${it.cases}',
                                textAlign: TextAlign.right,
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            Expanded(
                              flex: 2,
                              child: Text(
                                '${it.units}',
                                textAlign: TextAlign.right,
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            if (showAmountCol)
                              Expanded(
                                flex: 3,
                                child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  alignment: Alignment.centerRight,
                                  child: Text(
                                    it.subtotal > 0
                                        ? it.subtotal.toStringAsFixed(2)
                                        : '-',
                                    textAlign: TextAlign.right,
                                    style: const TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      );
                    }),

                    const SizedBox(height: 6),
                    const Divider(height: 1),
                    const SizedBox(height: 6),

                    // Total Summary Row
                    Row(
                      children: [
                        const Expanded(
                          flex: 4,
                          child: Text(
                            'Total',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF0F172A),
                            ),
                          ),
                        ),
                        Expanded(
                          flex: 2,
                          child: Text(
                            '${order.totalCases}',
                            textAlign: TextAlign.right,
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF0F172A),
                            ),
                          ),
                        ),
                        Expanded(
                          flex: 2,
                          child: Text(
                            '${order.totalLooseUnits}',
                            textAlign: TextAlign.right,
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF0F172A),
                            ),
                          ),
                        ),
                        if (showAmountCol)
                          Expanded(
                            flex: 3,
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerRight,
                              child: Text(
                                order.totalAmount.toStringAsFixed(0),
                                textAlign: TextAlign.right,
                                style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w800,
                                  color: Color(0xFF0F172A),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    ],

                    // Sharing & Action Row
                    Row(
                      children: [
                        if (!order.isNoOrder) ...[
                          Expanded(
                            child: OutlinedButton.icon(
                              icon: const Icon(
                                Icons.picture_as_pdf_rounded,
                                size: 15,
                                color: Color(0xFFDC2626),
                              ),
                              label: const Text(
                                'Slip',
                                style: TextStyle(fontSize: 12),
                              ),
                              style: OutlinedButton.styleFrom(
                                foregroundColor: const Color(0xFFDC2626),
                                side: const BorderSide(color: Color(0xFFDC2626)),
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
                              ),
                              onPressed: () =>
                                  GodownBillingPdfService.previewOrSharePdf(
                                    context,
                                    orders: [order],
                                    salesmanName: order.salesmanName,
                                  ),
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
                              style: TextStyle(fontSize: 12),
                            ),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: const Color(0xFF25D366),
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
                            ),
                            onPressed: () => _shareOrderWhatsApp(order),
                          ),
                        ),
                        if (!isCancelled) ...[
                          const SizedBox(width: 4),
                          IconButton(
                            tooltip: order.isNoOrder
                                ? 'Edit / Book Order'
                                : 'Edit Order',
                            constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
                            padding: EdgeInsets.zero,
                            visualDensity: VisualDensity.compact,
                            icon: const Icon(
                              Icons.edit_note_rounded,
                              color: _bizomBlue,
                              size: 22,
                            ),
                            onPressed: () =>
                                _openOutletOrder(shop, existingOrder: order),
                          ),
                          IconButton(
                            tooltip: order.isNoOrder
                                ? 'Cancel Visit'
                                : 'Cancel Order',
                            constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
                            padding: EdgeInsets.zero,
                            visualDensity: VisualDensity.compact,
                            icon: const Icon(
                              Icons.cancel_outlined,
                              color: Colors.red,
                              size: 20,
                            ),
                            onPressed: () => _confirmCancelOrder(order),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildTransactionStat(String label, String value) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(fontSize: 10, color: Color(0xFF64748B)),
        ),
        const SizedBox(height: 2),
        Text(
          value,
          style: const TextStyle(
            fontWeight: FontWeight.bold,
            fontSize: 13,
            color: Color(0xFF0F172A),
          ),
        ),
      ],
    );
  }
}

/// Dedicated Bizom-style Outlet Info Screen (Matching Reference Image 8: Pasted image (3).png)
class _OutletInfoDetailScreen extends StatelessWidget {
  final ShopModel shop;
  final DateTime selectedDate;
  final Future<void> Function({SalesOrderModel? existingOrder}) onBookOrder;

  const _OutletInfoDetailScreen({
    required this.shop,
    required this.selectedDate,
    required this.onBookOrder,
  });

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<CollectionProvider>();
    final liveShop = provider.getShopById(shop.id) ?? shop;
    final pendingDue = provider.getTotalBalanceForShop(liveShop.id);
    final history = provider.getPreviousOrdersForShop(liveShop.id, limit: 15);
    final todayOrder = history
        .where(
          (o) =>
              o.orderDate.year == selectedDate.year &&
              o.orderDate.month == selectedDate.month &&
              o.orderDate.day == selectedDate.day,
        )
        .firstOrNull;

    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        backgroundColor: _bizomBlue,
        foregroundColor: Colors.white,
        iconTheme: const IconThemeData(color: Colors.white, size: 22),
        actionsIconTheme: const IconThemeData(color: Colors.white, size: 22),
        elevation: 0,
        title: const Text(
          'Outlet Info',
          style: TextStyle(
            fontWeight: FontWeight.w700,
            fontSize: 17,
            color: Colors.white,
          ),
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.edit_outlined),
            tooltip: 'Edit Outlet',
            onPressed: () async {
              await Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => AddShopScreen(
                    existingShop: liveShop,
                    allowDeleteShop: false,
                  ),
                ),
              );
            },
          ),
          IconButton(
            icon: const Icon(Icons.sync_rounded),
            tooltip: 'Sync',
            onPressed: () => provider.syncAllWithCloud(notify: true),
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: ListView(
              padding: const EdgeInsets.all(14),
              children: [
                // Store Identity Card + 4 Action Icons Bar
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xFFE2E8F0)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          StorePhotoThumbnail(
                            photoSource: liveShop.storePhoto,
                            width: 52,
                            height: 52,
                            borderRadius: BorderRadius.circular(10),
                            viewerTitle: provider.formatOutletDisplay(
                              liveShop.name,
                            ),
                            viewerSubtitle: liveShop.address.trim().isNotEmpty
                                ? liveShop.address.trim()
                                : null,
                            fallback: Container(
                              width: 52,
                              height: 52,
                              decoration: BoxDecoration(
                                color: const Color(0xFFF1F5F9),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: const Icon(
                                Icons.storefront_rounded,
                                color: _bizomBlue,
                                size: 26,
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  provider
                                      .formatOutletDisplay(liveShop.name)
                                      .toUpperCase(),
                                  style: const TextStyle(
                                    fontSize: 15.5,
                                    fontWeight: FontWeight.w800,
                                    color: Color(0xFF0F172A),
                                  ),
                                ),
                                const SizedBox(height: 2),
                                if (liveShop.ownerName != null &&
                                    liveShop.ownerName!.isNotEmpty)
                                  Text(
                                    'Owner: ${liveShop.ownerName}',
                                    style: const TextStyle(
                                      fontSize: 12.5,
                                      color: Color(0xFF475569),
                                    ),
                                  ),
                                const SizedBox(height: 6),
                                Wrap(
                                  spacing: 6,
                                  runSpacing: 4,
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 3,
                                      ),
                                      decoration: BoxDecoration(
                                        color: const Color(0xFFFEF3C7),
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: Text(
                                        provider
                                            .formatOutletDisplay(
                                              liveShop.routeName,
                                            )
                                            .toUpperCase(),
                                        style: const TextStyle(
                                          fontSize: 10,
                                          fontWeight: FontWeight.w800,
                                          color: Color(0xFF92400E),
                                        ),
                                      ),
                                    ),
                                    if (liveShop.address.isNotEmpty)
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 8,
                                          vertical: 3,
                                        ),
                                        decoration: BoxDecoration(
                                          color: const Color(0xFFF1F5F9),
                                          borderRadius: BorderRadius.circular(
                                            6,
                                          ),
                                        ),
                                        child: Text(
                                          liveShop.address,
                                          style: const TextStyle(
                                            fontSize: 10,
                                            fontWeight: FontWeight.w600,
                                            color: Color(0xFF475569),
                                          ),
                                        ),
                                      ),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 3,
                                      ),
                                      decoration: BoxDecoration(
                                        color: liveShop.isGstRegistered
                                            ? const Color(0xFFECFDF5)
                                            : const Color(0xFFF1F5F9),
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: Text(
                                        liveShop.isGstRegistered
                                            ? 'GST Registered'
                                            : 'Unregistered',
                                        style: TextStyle(
                                          fontSize: 10,
                                          fontWeight: FontWeight.w700,
                                          color: liveShop.isGstRegistered
                                              ? const Color(0xFF15803D)
                                              : const Color(0xFF64748B),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                if (liveShop.isGstRegistered &&
                                    (liveShop.gstin.isNotEmpty ||
                                        liveShop.panNo.isNotEmpty)) ...[
                                  const SizedBox(height: 6),
                                  Text(
                                    [
                                      if (liveShop.gstin.isNotEmpty)
                                        'GSTIN: ${liveShop.gstin}',
                                      if (liveShop.panNo.isNotEmpty)
                                        'PAN: ${liveShop.panNo}',
                                    ].join(' • '),
                                    style: const TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w700,
                                      color: Color(0xFF0F172A),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ],
                      ),
                      if (liveShop.hasStorePhoto) ...[
                        const SizedBox(height: 12),
                        InkWell(
                          key: const ValueKey('outlet_info_store_photo'),
                          onTap: () => StorePhotoThumbnail.openViewer(
                            context,
                            photoSource: liveShop.storePhoto!,
                            title: provider.formatOutletDisplay(liveShop.name),
                            subtitle: liveShop.address.trim().isNotEmpty
                                ? liveShop.address.trim()
                                : null,
                          ),
                          borderRadius: BorderRadius.circular(10),
                          child: Container(
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                              color: const Color(0xFFF8FAFC),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: const Color(0xFFE2E8F0),
                              ),
                            ),
                            child: Row(
                              children: [
                                StorePhotoThumbnail(
                                  photoSource: liveShop.storePhoto,
                                  width: 56,
                                  height: 56,
                                  openViewerOnTap: false,
                                  fallback: const Icon(
                                    Icons.storefront_rounded,
                                    size: 28,
                                    color: _bizomBlue,
                                  ),
                                ),
                                const SizedBox(width: 12),
                                const Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        'Saved Store Photo',
                                        style: TextStyle(
                                          fontSize: 12.5,
                                          fontWeight: FontWeight.w700,
                                          color: Color(0xFF0F172A),
                                        ),
                                      ),
                                      SizedBox(height: 2),
                                      Text(
                                        'Tap to view full screen',
                                        style: TextStyle(
                                          fontSize: 11,
                                          color: Color(0xFF64748B),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const Icon(
                                  Icons.open_in_full_rounded,
                                  size: 16,
                                  color: _bizomBlue,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                      const SizedBox(height: 16),

                      // 4 Quick Icon Buttons Row (Directions, GPS Pin, WhatsApp, Call)
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceAround,
                        children: [
                          _buildActionIconBtn(
                            icon: Icons.directions_outlined,
                            label: 'Navigate',
                            enabled: liveShop.mapsUrl != null,
                            onTap: () {
                              if (liveShop.mapsUrl != null) {
                                launchUrl(
                                  Uri.parse(liveShop.mapsUrl!),
                                  mode: LaunchMode.externalApplication,
                                );
                              }
                            },
                          ),
                          _buildActionIconBtn(
                            icon: Icons.add_location_alt_outlined,
                            label: 'Update GPS',
                            enabled: true,
                            onTap: () async {
                              await Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) => AddShopScreen(
                                    existingShop: liveShop,
                                    allowDeleteShop: false,
                                  ),
                                ),
                              );
                            },
                          ),
                          _buildActionIconBtn(
                            icon: Icons.chat_outlined,
                            label: 'WhatsApp',
                            enabled: liveShop.mobileNumber.isNotEmpty,
                            onTap: () {
                              final clean = liveShop.mobileNumber.replaceAll(
                                RegExp(r'[^0-9]'),
                                '',
                              );
                              final phone = clean.length == 10
                                  ? '91$clean'
                                  : clean;
                              launchUrl(
                                Uri.parse('https://wa.me/$phone'),
                                mode: LaunchMode.externalApplication,
                              );
                            },
                          ),
                          _buildActionIconBtn(
                            icon: Icons.call_outlined,
                            label: 'Call',
                            enabled: liveShop.mobileNumber.isNotEmpty,
                            onTap: () => launchUrl(
                              Uri.parse('tel:${liveShop.mobileNumber}'),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),

                // Pending Due Line
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 12,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: const Color(0xFFE2E8F0)),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        'Pending Balance Due',
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                          color: Color(0xFF475569),
                        ),
                      ),
                      Text(
                        CurrencyFormatter.format(pendingDue),
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                          color: pendingDue > 0
                              ? const Color(0xFFDC2626)
                              : const Color(0xFF16A34A),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),

                // Expandable Chronological Activity Log & Previous Orders
                OutletActivityLogSection(
                  shopId: shop.id,
                  repeatActionLabel: 'Open',
                  onRepeatOrder: (ord) {
                    Navigator.pop(context);
                    onBookOrder(existingOrder: ord);
                  },
                ),
              ],
            ),
          ),

          // Sticky Bottom Full-Width Book Order CTA (Matching Reference Image 8)
          Container(
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 14),
            decoration: const BoxDecoration(
              color: Colors.white,
              border: Border(top: BorderSide(color: Color(0xFFE2E8F0))),
            ),
            child: SafeArea(
              child: SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: _bizomBlue,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  onPressed: () {
                    Navigator.pop(context);
                    onBookOrder(existingOrder: todayOrder);
                  },
                  child: Text(
                    todayOrder != null ? 'Edit Today\'s Order' : 'Book Order',
                    style: const TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 15,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildActionIconBtn({
    required IconData icon,
    required String label,
    required bool enabled,
    required VoidCallback onTap,
  }) {
    return Expanded(
      child: InkWell(
        onTap: enabled ? onTap : null,
        borderRadius: BorderRadius.circular(8),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
          child: Column(
            children: [
              Icon(
                icon,
                size: 22,
                color: enabled ? _bizomBlue : const Color(0xFFCBD5E1),
              ),
              const SizedBox(height: 4),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: enabled
                      ? const Color(0xFF475569)
                      : const Color(0xFFCBD5E1),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
