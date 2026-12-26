import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart' as ll;
import '../models/user_model.dart';
import '../models/pending_bill_model.dart';
import '../models/erp_billing_models.dart';
import '../models/order_model.dart';
import '../models/shop_model.dart';
import '../models/collection_model.dart';
import '../providers/auth_provider.dart';
import '../providers/collection_provider.dart';
import '../utils/currency_formatter.dart';
import '../utils/image_compress_helper.dart';
import '../utils/theme.dart';
import '../utils/marathi_search_helper.dart';
import '../utils/shop_proximity_helper.dart';
import '../widgets/payment_receipt_dialog.dart';
import '../widgets/payment_qr_dialog.dart';
import '../widgets/clean_ui.dart';
import '../widgets/fullscreen_image_viewer.dart';
import '../widgets/nearby_proximity_trigger.dart';
import '../utils/firm_details.dart';
import '../services/location_tracking_service.dart';
import '../widgets/route_guidance_bar.dart';
import '../widgets/smooth_map_controls.dart';
import '../widgets/split_payment_sheet.dart';
import '../widgets/pending_bill_photo_attach_sheet.dart';
import 'cash_handover_screen.dart';

class DriverDashboardScreen extends StatefulWidget {
  const DriverDashboardScreen({super.key});

  @override
  State<DriverDashboardScreen> createState() => _DriverDashboardScreenState();
}

class _DriverDashboardScreenState extends State<DriverDashboardScreen>
    with TickerProviderStateMixin {
  int _currentTab = 0;
  int _billSubTab =
      0; // 0: Delivery Bills (Dispatched) | 1: Route Pending Bills
  bool _userPickedBillSubTab = false;
  final TextEditingController _searchCtrl = TextEditingController();
  String _searchQuery = '';
  late final MapController _mapController;
  late final MapZoomLabelController _zoomLabelCtrl;
  ShopModel? _selectedMapShop;
  SmoothMapStyle _mapStyle = SmoothMapStyle.street;
  bool _isRouteActive = false;
  final Set<String> _visitedRouteShopIds = {};
  int _initialRouteTotalCount = 0;

  ll.LatLng _getShopLatLng(ShopModel shop) {
    final resolved = ShopProximityHelper.resolveShopCoordinates(shop);
    if (resolved != null) {
      return ll.LatLng(resolved.latitude, resolved.longitude);
    }
    final hash = shop.id.hashCode.abs();
    final jitterLat = ((hash % 60) - 30) * 0.00030;
    final jitterLng = (((hash ~/ 60) % 60) - 30) * 0.00030;
    final r = '${shop.routeName} ${shop.address}'.toLowerCase();
    if (r.contains('चाकण') || r.contains('chakan')) {
      return ll.LatLng(18.7565 + jitterLat, 73.8550 + jitterLng);
    }
    if (r.contains('खेड') ||
        r.contains('राजगुरूनगर') ||
        r.contains('khed') ||
        r.contains('rajgurunagar')) {
      return ll.LatLng(18.8550 + jitterLat, 73.8880 + jitterLng);
    }
    if (r.contains('आळंदी') || r.contains('alandi')) {
      return ll.LatLng(18.6750 + jitterLat, 73.8960 + jitterLng);
    }
    if (r.contains('भोसरी') || r.contains('bhosari')) {
      return ll.LatLng(18.6490 + jitterLat, 73.8460 + jitterLng);
    }
    return ll.LatLng(18.8550 + jitterLat, 73.8880 + jitterLng);
  }

  @override
  void initState() {
    super.initState();
    _mapController = MapController();
    _zoomLabelCtrl = MapZoomLabelController(
      mapController: _mapController,
      onBucketChanged: () {
        if (mounted) setState(() {});
      },
    )..syncInitial(13.0);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        final auth = context.read<AuthProvider>();
        final provider = context.read<CollectionProvider>();
        LocationTrackingService().startTracking(
          auth: auth,
          collectionProvider: provider,
        );
      }
    });
  }

  @override
  void dispose() {
    _zoomLabelCtrl.dispose();
    cancelSmoothMapAnimation(_mapController);
    _mapController.dispose();
    _searchCtrl.dispose();
    super.dispose();
  }

  void _openGoogleMaps(ShopModel shop) async {
    final auth = context.read<AuthProvider>();
    if (auth.currentUser != null) {
      LocationTrackingService().recordCustomEvent(
        user: auth.currentUser!,
        eventType: 'deliveryVisit',
        details: 'Driver delivery stop at ${shop.name}',
        latitude: shop.latitude,
        longitude: shop.longitude,
        landmark: '${shop.name} (${shop.address})',
        shopName: shop.name,
        routeName: shop.routeName,
      );
    }
    final url =
        shop.mapsUrl ??
        'https://maps.google.com/?q=${Uri.encodeComponent('${shop.name}, ${shop.address}')}';
    try {
      final uri = Uri.parse(url);
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Could not open Maps: $e')));
      }
    }
  }

  void _callPhone(String phone) async {
    if (phone.trim().isEmpty) return;
    final uri = Uri.parse('tel:$phone');
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri);
    }
  }

  Future<void> _showCollectPaymentDialog(
    BuildContext context,
    PendingBillModel bill, {
    bool isDeliveryFlow = true,
  }) => _runDriverPaymentSheet(
    context,
    bill,
    isDeliveryFlow: isDeliveryFlow,
    allowZeroCredit: false,
    prefillFullCash: true,
    title: 'Collect Payment',
    submitLabel: 'Save & Verify',
  );

  Future<void> _showDeliveredActionSheet(
    BuildContext context,
    PendingBillModel bill,
  ) => _runDriverPaymentSheet(
    context,
    bill,
    isDeliveryFlow: true,
    allowZeroCredit: true,
    prefillFullCash: false,
    title: 'Confirm Delivery',
    submitLabel: 'Confirm Delivered',
  );

  Future<void> _runDriverPaymentSheet(
    BuildContext context,
    PendingBillModel bill, {
    required bool isDeliveryFlow,
    required bool allowZeroCredit,
    required bool prefillFullCash,
    required String title,
    required String submitLabel,
  }) async {
    final provider = context.read<CollectionProvider>();
    final auth = context.read<AuthProvider>();
    final currentUser = auth.currentUser;
    if (currentUser == null) return;

    final shop = provider.shops.firstWhere(
      (s) => s.id == bill.shopId,
      orElse: () => ShopModel(
        id: bill.shopId,
        name: bill.shopName,
        routeId: bill.routeId,
        routeName: bill.routeName,
        mobileNumber: '',
        address: '',
      ),
    );

    final res = await SplitPaymentBottomSheet.show(
      context,
      bill: bill,
      shopDisplayName: provider.formatOutletDisplay(bill.shopName),
      title: title,
      allowZeroCredit: allowZeroCredit,
      prefillFullCash: prefillFullCash,
      showCashCounter: true,
      submitLabel: submitLabel,
    );
    if (res == null || !context.mounted) return;

    if (allowZeroCredit && res.totalPaid <= 0.001) {
      await provider.markDeliveryPending(
        bill: bill,
        driver: currentUser,
        note: res.note ?? 'Delivered (Credit)',
      );
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Bill #${bill.billNumber} marked Delivered (Balance Pending: ${CurrencyFormatter.format(bill.balanceDue)})',
            ),
            backgroundColor: const Color(0xFF0F766E),
          ),
        );
      }
      return;
    }

    if (isDeliveryFlow) {
      await provider.markDeliverySplitPaid(
        bill: bill,
        splits: res.legs,
        collectionDate: DateTime.now(),
        discountAmount: res.discountAmount,
        advanceCredited: res.advanceCredited,
        chequeDate: res.chequeDate,
        chequePhotoBase64: res.chequePhotoBase64,
        remarks: res.note,
        cashDenominations: res.cashDenominations,
        collectorName: currentUser.plainName,
      );
    } else {
      await provider.recordSplitCollectionForPendingBill(
        pendingBill: bill,
        splits: res.legs,
        collectionDate: DateTime.now(),
        discountAmount: res.discountAmount,
        advanceCredited: res.advanceCredited,
        chequeDate: res.chequeDate,
        chequePhotoBase64: res.chequePhotoBase64,
        remarks: res.note,
        cashDenominations: res.cashDenominations,
        collectorName: currentUser.plainName,
      );
    }

    if (!context.mounted) return;
    final remaining =
        (bill.balanceDue -
                (res.totalPaid - res.advanceCredited + res.discountAmount)) >
            0
        ? (bill.balanceDue -
              (res.totalPaid - res.advanceCredited + res.discountAmount))
        : 0.0;
    await PaymentReceiptDialog.show(
      context,
      customerName: provider.formatOutletDisplay(bill.shopName),
      customerMobile: shop.mobileNumber,
      firmName: bill.businessName,
      billNo: bill.billNumber,
      billTotal: bill.totalAmount,
      amountCollected: res.totalPaid,
      discountAmount: res.discountAmount,
      advanceCredited: res.advanceCredited,
      balanceRemaining: remaining,
      paymentMode: res.primaryMode,
      modeBreakdownText: res.breakdownSummary,
      salesmanName: currentUser.plainName,
      collectionDate: DateTime.now(),
    );
  }

  Future<void> _confirmMarkPending(
    BuildContext context,
    PendingBillModel bill,
  ) async {
    final auth = context.read<AuthProvider>();
    final provider = context.read<CollectionProvider>();
    final user = auth.currentUser;
    if (user == null) return;

    final noteCtrl = TextEditingController();
    final choice = await showDialog<String>(
      context: context,
      builder: (dlgCtx) => AlertDialog(
        title: const Text('Mark Delivery Pending / Cancel'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Bill #${bill.billNumber} (${provider.formatOutletDisplay(bill.shopName)}) • ${CurrencyFormatter.format(bill.balanceDue)}',
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: noteCtrl,
              decoration: const InputDecoration(
                labelText: 'Note (Optional)',
                hintText: 'Shop closed / pay later',
                isDense: true,
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dlgCtx),
            child: const Text('Close'),
          ),
          OutlinedButton(
            style: OutlinedButton.styleFrom(
              foregroundColor: AppTheme.balanceDueColor,
              side: const BorderSide(color: Color(0xFFFCA5A5)),
            ),
            onPressed: () => Navigator.pop(dlgCtx, 'cancel_bill'),
            child: const Text('Cancel Bill'),
          ),
          OutlinedButton(
            style: OutlinedButton.styleFrom(
              foregroundColor: const Color(0xFFB45309),
              side: const BorderSide(color: Color(0xFFFCD34D)),
            ),
            onPressed: () => Navigator.pop(dlgCtx, 'reassign'),
            child: const Text('Re-assign'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFD97706),
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(dlgCtx, 'collection'),
            child: const Text('Mark Pending for Collection'),
          ),
        ],
      ),
    );
    final note = noteCtrl.text.trim();
    noteCtrl.dispose();

    if (!context.mounted || choice == null) return;
    if (choice == 'collection') {
      await provider.markDeliveryPending(bill: bill, driver: user, note: note);
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Bill #${bill.billNumber} marked Delivered • Sent to Collection!',
            ),
            backgroundColor: const Color(0xFFD97706),
          ),
        );
      }
    } else if (choice == 'reassign') {
      await provider.markDeliveryRescheduled(
        bill: bill,
        driver: user,
        note: note,
      );
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Bill #${bill.billNumber} returned Pending to Office Assign!',
            ),
            backgroundColor: const Color(0xFFD97706),
          ),
        );
      }
    } else if (choice == 'cancel_bill') {
      await provider.markDeliveryCancelled(bill: bill, actor: user, note: note);
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Bill #${bill.billNumber} marked Cancelled.'),
            backgroundColor: AppTheme.balanceDueColor,
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthProvider>();
    final provider = context.watch<CollectionProvider>();
    final user = auth.currentUser;

    if (user == null) {
      return const Scaffold(
        body: Center(child: Text('Session expired. Please log in.')),
      );
    }

    // Strictly scoped ONLY to ticked/dispatched bills & exact outlets assigned to this driver
    final allDispatchedBills = provider.getDispatchedBillsForDriver(user);
    final completedTodayBills = provider
        .getDispatchedBillsForDriver(user, includeCompleted: true)
        .where((b) => provider.getDispatchForBill(b.id)?.isCompleted == true)
        .toList();
    final hasAnyDispatch =
        allDispatchedBills.isNotEmpty || completedTodayBills.isNotEmpty;
    final allRoutePending = provider.getRoutePendingBillsForDriver(user);
    final routePendingBills = allRoutePending.where((b) {
      if (_searchQuery.trim().isEmpty) return true;
      final q = _searchQuery.toLowerCase().trim();
      return MarathiSearchHelper.matches(b.shopName, q) ||
          b.billNumber.toLowerCase().contains(q);
    }).toList();
    final hasAnyWork = hasAnyDispatch || allRoutePending.isNotEmpty;

    final dispatchedRoutesSet = allDispatchedBills
        .map((b) => b.routeName)
        .where((r) => r.trim().isNotEmpty)
        .toSet();
    final pendingRoutesSet = allRoutePending
        .map((b) => b.routeName)
        .where((r) => r.trim().isNotEmpty)
        .toSet();
    final routeNamesStr = dispatchedRoutesSet.isNotEmpty
        ? dispatchedRoutesSet.join(', ')
        : (pendingRoutesSet.isNotEmpty
              ? pendingRoutesSet.join(', ')
              : (user.assignedRouteIds.isEmpty
                    ? 'No bills dispatched'
                    : 'Awaiting bill dispatch'));

    final deliveryBills = allDispatchedBills.where((b) {
      if (_searchQuery.trim().isEmpty) return true;
      final q = _searchQuery.toLowerCase().trim();
      return MarathiSearchHelper.matches(b.shopName, q) ||
          b.billNumber.toLowerCase().contains(q);
    }).toList();

    final routeShops = provider.getDispatchedShopsForDriver(user).where((s) {
      if (_searchQuery.trim().isEmpty) return true;
      final q = _searchQuery.toLowerCase().trim();
      return MarathiSearchHelper.matches(s.name, q) ||
          s.address.toLowerCase().contains(q) ||
          s.mobileNumber.contains(q);
    }).toList();

    // Driver's collections today
    final todayCollections = provider.getFilteredCollections();
    final todayTotal = todayCollections.fold(
      0.0,
      (s, c) => s + c.collectedAmount,
    );

    return Scaffold(
      backgroundColor: AppTheme.background,
      appBar: AppBar(
        backgroundColor: Colors.white,
        foregroundColor: AppTheme.primary,
        elevation: 0,
        titleSpacing: 10,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(
                  Icons.local_shipping_outlined,
                  size: 17,
                  color: Color(0xFF0284C7),
                ),
                const SizedBox(width: 5),
                Expanded(
                  child: Text(
                    user.name,
                    style: const TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w700,
                      color: AppTheme.primary,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 5),
                Flexible(
                  fit: FlexFit.loose,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 5,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFFE0F2FE),
                        borderRadius: BorderRadius.circular(4),
                        border: Border.all(color: const Color(0xFFBAE6FD)),
                      ),
                      child: const Text(
                        'DRIVER',
                        style: TextStyle(
                          fontSize: 8.5,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF0369A1),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 2),
            Text(
              'Route: $routeNamesStr',
              style: const TextStyle(
                fontSize: 11,
                color: AppTheme.textSecondary,
              ),
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
        actions: [
          const Padding(
            padding: EdgeInsets.only(right: 2),
            child: Center(child: OutletLanguageToggleButton(compact: true)),
          ),
          IconButton(
            tooltip: 'Sync Data',
            padding: const EdgeInsets.all(4),
            constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.sync, size: 19, color: AppTheme.primary),
            onPressed: () async {
              await auth.initialize();
              provider.setCurrentUser(auth.currentUser);
              await provider.syncAllWithCloud(notify: true);
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('Delivery data refreshed!'),
                    duration: Duration(seconds: 1),
                  ),
                );
              }
            },
          ),
          if (MediaQuery.sizeOf(context).width >= 430) ...[
            IconButton(
              key: const ValueKey('driver_appbar_submit_report_btn'),
              tooltip: 'Submit Report',
              padding: const EdgeInsets.all(4),
              constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
              visualDensity: VisualDensity.compact,
              icon: const Icon(
                Icons.fact_check_outlined,
                size: 20,
                color: Color(0xFF047857),
              ),
              onPressed: () => _openSubmitReportScreen(context, user),
            ),
            IconButton(
              tooltip: 'Payment QR',
              padding: const EdgeInsets.all(4),
              constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
              visualDensity: VisualDensity.compact,
              icon: const Icon(
                Icons.qr_code_2_rounded,
                size: 20,
                color: AppTheme.primary,
              ),
              onPressed: () => PaymentQrDialog.show(context),
            ),
            IconButton(
              tooltip: 'Bank Details',
              padding: const EdgeInsets.all(4),
              constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
              visualDensity: VisualDensity.compact,
              icon: const Icon(
                Icons.account_balance_outlined,
                size: 19,
                color: AppTheme.primary,
              ),
              onPressed: () => FirmDetailsHelper.showQuickShareModal(context),
            ),
            IconButton(
              tooltip: 'Logout',
              padding: const EdgeInsets.all(4),
              constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
              visualDensity: VisualDensity.compact,
              icon: const Icon(
                Icons.logout,
                size: 19,
                color: AppTheme.balanceDueColor,
              ),
              onPressed: () async {
                final confirm = await showDialog<bool>(
                  context: context,
                  builder: (ctx) => AlertDialog(
                    title: const Text('Logout Driver?'),
                    content: const Text(
                      'Are you sure you want to log out of the Driver account?',
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(ctx, false),
                        child: const Text('Cancel'),
                      ),
                      ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.red,
                        ),
                        onPressed: () => Navigator.pop(ctx, true),
                        child: const Text(
                          'Logout',
                          style: TextStyle(color: Colors.white),
                        ),
                      ),
                    ],
                  ),
                );
                if (confirm == true) {
                  await auth.logout();
                }
              },
            ),
          ] else
            PopupMenuButton<String>(
              tooltip: 'More Options',
              icon: const Icon(Icons.more_vert, color: AppTheme.primary),
              onSelected: (val) async {
                if (val == 'submit_report') {
                  _openSubmitReportScreen(context, user);
                } else if (val == 'qr') {
                  PaymentQrDialog.show(context);
                } else if (val == 'bank') {
                  FirmDetailsHelper.showQuickShareModal(context);
                } else if (val == 'logout') {
                  final confirm = await showDialog<bool>(
                    context: context,
                    builder: (ctx) => AlertDialog(
                      title: const Text('Logout Driver?'),
                      content: const Text('Log out of your Driver account?'),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.pop(ctx, false),
                          child: const Text('Cancel'),
                        ),
                        ElevatedButton(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Colors.red,
                          ),
                          onPressed: () => Navigator.pop(ctx, true),
                          child: const Text(
                            'Logout',
                            style: TextStyle(color: Colors.white),
                          ),
                        ),
                      ],
                    ),
                  );
                  if (confirm == true) {
                    await auth.logout();
                  }
                }
              },
              itemBuilder: (_) => const [
                PopupMenuItem(
                  value: 'submit_report',
                  child: Row(
                    children: [
                      Icon(
                        Icons.fact_check_outlined,
                        size: 18,
                        color: Color(0xFF047857),
                      ),
                      SizedBox(width: 8),
                      Text('Submit Report'),
                    ],
                  ),
                ),
                PopupMenuItem(
                  value: 'qr',
                  child: Row(
                    children: [
                      Icon(
                        Icons.qr_code_2_rounded,
                        size: 18,
                        color: AppTheme.primary,
                      ),
                      SizedBox(width: 8),
                      Text('Payment QR'),
                    ],
                  ),
                ),
                PopupMenuItem(
                  value: 'bank',
                  child: Row(
                    children: [
                      Icon(
                        Icons.account_balance_outlined,
                        size: 18,
                        color: AppTheme.primary,
                      ),
                      SizedBox(width: 8),
                      Text('Bank Details'),
                    ],
                  ),
                ),
                PopupMenuItem(
                  value: 'logout',
                  child: Row(
                    children: [
                      Icon(
                        Icons.logout,
                        size: 18,
                        color: AppTheme.balanceDueColor,
                      ),
                      SizedBox(width: 8),
                      Text(
                        'Logout',
                        style: TextStyle(color: AppTheme.balanceDueColor),
                      ),
                    ],
                  ),
                ),
              ],
            ),
        ],
      ),
      body: !hasAnyWork
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24.0),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(20),
                      decoration: BoxDecoration(
                        color: Colors.amber.shade50,
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        Icons.route,
                        size: 54,
                        color: Colors.amber.shade800,
                      ),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      user.assignedRouteIds.isEmpty
                          ? 'No Delivery Route Assigned Today'
                          : 'No Delivery Bills Dispatched Yet',
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                      ),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Dispatched bills will appear here.',
                      style: TextStyle(
                        fontSize: 13,
                        color: Colors.blueGrey.shade600,
                      ),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 20),
                    ElevatedButton.icon(
                      icon: const Icon(Icons.refresh),
                      label: const Text('Check for Assigned Route'),
                      onPressed: () async {
                        await auth.initialize();
                        provider.setCurrentUser(auth.currentUser);
                        await provider.syncAllWithCloud(notify: true);
                        if (context.mounted &&
                            (auth.currentUser?.assignedRouteIds.isEmpty ??
                                true)) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text(
                                'No route assigned yet. Contact Super Admin or Sales.',
                              ),
                              duration: Duration(seconds: 2),
                            ),
                          );
                        }
                      },
                    ),
                  ],
                ),
              ),
            )
          : Column(
              children: [
                // Top Search Bar
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 10,
                  ),
                  color: Colors.white,
                  child: TextField(
                    controller: _searchCtrl,
                    decoration: InputDecoration(
                      hintText: _currentTab == 0
                          ? 'Search delivery bills by shop or #...'
                          : (_currentTab == 1 || _currentTab == 2
                                ? 'Search assigned outlets by name or area...'
                                : 'Search collections...'),
                      prefixIcon: const Icon(Icons.search, size: 20),
                      suffixIcon: _searchQuery.isNotEmpty
                          ? IconButton(
                              icon: const Icon(Icons.clear, size: 18),
                              onPressed: () {
                                _searchCtrl.clear();
                                setState(() => _searchQuery = '');
                              },
                            )
                          : null,
                      filled: true,
                      fillColor: const Color(0xFFF1F5F9),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 8,
                      ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: BorderSide.none,
                      ),
                    ),
                    onChanged: (val) => setState(() => _searchQuery = val),
                  ),
                ),
                const Divider(height: 1),

                // Tab Content
                Expanded(
                  child: IndexedStack(
                    index: _currentTab,
                    children: [
                      // Tab 0: Delivery Pending Bills + Route Pending
                      _buildDeliveryBillsTab(
                        deliveryBills,
                        routePendingBills: routePendingBills,
                      ),
                      // Tab 1: Route Outlets & Navigation
                      _buildOutletsTab(routeShops),
                      // Tab 2: Delivery Map (ONLY Driver Assigned Outlets)
                      _buildDeliveryMapTab(routeShops, deliveryBills, user),
                      // Tab 3: My Collections Today
                      _buildCollectionsTab(todayCollections, todayTotal),
                    ],
                  ),
                ),
              ],
            ),
      bottomNavigationBar: Container(
        decoration: const BoxDecoration(
          color: Colors.white,
          border: Border(top: BorderSide(color: AppTheme.border)),
        ),
        child: NavigationBar(
          selectedIndex: _currentTab,
          onDestinationSelected: (idx) => setState(() => _currentTab = idx),
          indicatorColor: const Color(0xFF0284C7).withValues(alpha: 0.12),
          destinations: [
            NavigationDestination(
              icon: Badge(
                isLabelVisible: hasAnyDispatch && deliveryBills.isNotEmpty,
                label: Text('${deliveryBills.length}'),
                child: const Icon(Icons.local_shipping_outlined),
              ),
              selectedIcon: const Icon(
                Icons.local_shipping,
                color: AppTheme.primary,
              ),
              label: 'Delivery Bills',
            ),
            NavigationDestination(
              icon: Badge(
                isLabelVisible: hasAnyDispatch && routeShops.isNotEmpty,
                label: Text('${routeShops.length}'),
                child: const Icon(Icons.storefront_outlined),
              ),
              selectedIcon: const Icon(
                Icons.storefront,
                color: AppTheme.primary,
              ),
              label: 'Route Outlets',
            ),
            NavigationDestination(
              icon: Badge(
                isLabelVisible: hasAnyDispatch && routeShops.isNotEmpty,
                label: Text('${routeShops.length}'),
                child: const Icon(Icons.map_outlined),
              ),
              selectedIcon: const Icon(Icons.map, color: AppTheme.primary),
              label: 'Delivery Map',
            ),
            NavigationDestination(
              icon: Badge(
                isLabelVisible: todayCollections.isNotEmpty,
                label: Text('${todayCollections.length}'),
                child: const Icon(Icons.check_circle_outline),
              ),
              selectedIcon: const Icon(
                Icons.check_circle,
                color: AppTheme.primary,
              ),
              label: 'My Collections',
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDeliveryBillsTab(
    List<PendingBillModel> bills, {
    List<PendingBillModel> routePendingBills = const [],
  }) {
    final effectiveSubTab =
        (!_userPickedBillSubTab &&
            bills.isEmpty &&
            routePendingBills.isNotEmpty)
        ? 1
        : _billSubTab;
    final activeList = effectiveSubTab == 1 ? routePendingBills : bills;
    final isRoutePendingMode = effectiveSubTab == 1;
    final totalPendingAmount = activeList.fold(0.0, (s, b) => s + b.balanceDue);

    return Column(
      children: [
        NearbyProximityTrigger(
          auth: context.read<AuthProvider>(),
          provider: context.read<CollectionProvider>(),
          hintWhenNearby: 'GPS active • Nearby first',
          hintWhenOffline: 'GPS off • Refresh for nearby',
        ),
        if (routePendingBills.isNotEmpty || effectiveSubTab == 1)
          Container(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
            color: Colors.white,
            child: Row(
              children: [
                Expanded(
                  child: ChoiceChip(
                    key: const ValueKey('driver_subtab_delivery_bills'),
                    showCheckmark: false,
                    label: Center(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          'Delivery Bills (${bills.length})',
                          maxLines: 1,
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                    selected: effectiveSubTab == 0,
                    onSelected: (_) => setState(() {
                      _userPickedBillSubTab = true;
                      _billSubTab = 0;
                    }),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: ChoiceChip(
                    key: const ValueKey('driver_subtab_route_pending'),
                    showCheckmark: false,
                    label: Center(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          'Route Pending (${routePendingBills.length})',
                          maxLines: 1,
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                    selected: effectiveSubTab == 1,
                    onSelected: (_) => setState(() {
                      _userPickedBillSubTab = true;
                      _billSubTab = 1;
                    }),
                  ),
                ),
              ],
            ),
          ),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          color: const Color(0xFFEFF6FF),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text(
                  isRoutePendingMode
                      ? '${activeList.length} Route Pending'
                      : '${activeList.length} Delivery Bills',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 13,
                    color: Color(0xFF1E3A8A),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                'Total: ${CurrencyFormatter.format(totalPendingAmount)}',
                style: const TextStyle(
                  fontWeight: FontWeight.w900,
                  fontSize: 14,
                  color: Color(0xFF1E3A8A),
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: ValueListenableBuilder<({double latitude, double longitude})?>(
            valueListenable: LocationTrackingService().livePositionNotifier,
            builder: (ctx, livePos, _) {
              final provider = ctx.read<CollectionProvider>();
              final sortedActiveList = ShopProximityHelper.sortByProximity(
                activeList,
                shopFor: (bill) => provider.getShopById(bill.shopId),
                currentPosition: livePos,
              );
              return sortedActiveList.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24.0),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(
                              Icons.done_all_rounded,
                              size: 54,
                              color: Colors.green.shade400,
                            ),
                            const SizedBox(height: 12),
                            const Text(
                              'No Pending Bills on this Route',
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              'All bills on your assigned route are settled!',
                              style: TextStyle(
                                color: Colors.blueGrey.shade600,
                                fontSize: 13,
                              ),
                            ),
                          ],
                        ),
                      ),
                    )
                  : ListView.separated(
                      padding: const EdgeInsets.all(12),
                      itemCount: sortedActiveList.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 10),
                      itemBuilder: (ctx, idx) {
                        final provider = ctx.watch<CollectionProvider>();
                        final bill = sortedActiveList[idx];
                        final distanceMeters =
                            ShopProximityHelper.distanceMeters(
                              shop: provider.getShopById(bill.shopId),
                              currentPosition: livePos,
                            );
                        final isNearby = ShopProximityHelper.isWithinRadius(
                          distanceMeters,
                        );
                        final salesBill = provider.getSalesBillForPendingBill(
                          bill,
                        );
                        final billPhotos = _collectPhotosForDriverBill(
                          provider,
                          bill,
                        );
                        final dateStr = DateFormat(
                          'dd MMM yyyy',
                        ).format(bill.invoiceDate);

                        return Card(
                          elevation: 0,
                          color: isNearby
                              ? ShopProximityHelper.nearbyFillColor
                              : null,
                          clipBehavior: Clip.antiAlias,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                            side: BorderSide(
                              color: isNearby
                                  ? ShopProximityHelper.nearbyBorderColor
                                  : Colors.blueGrey.shade200,
                              width: isNearby ? 1.4 : 1.0,
                            ),
                          ),
                          child: InkWell(
                            key: ValueKey('driver_bill_card_${bill.id}'),
                            onTap: () => _showDriverBillDetailSheet(
                              context,
                              bill,
                              isDeliveryFlow: !isRoutePendingMode,
                            ),
                            child: Padding(
                              padding: const EdgeInsets.all(14.0),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      if (billPhotos.isNotEmpty) ...[
                                        InkWell(
                                          key: ValueKey(
                                            'driver_bill_photo_thumb_${bill.id}',
                                          ),
                                          borderRadius: BorderRadius.circular(
                                            8,
                                          ),
                                          onTap: () => _openDriverPhotoViewer(
                                            context,
                                            billPhotos,
                                            bill: bill,
                                            outletName: provider
                                                .formatOutletDisplay(
                                                  bill.shopName,
                                                ),
                                          ),
                                          child: Stack(
                                            children: [
                                              ClipRRect(
                                                borderRadius:
                                                    BorderRadius.circular(8),
                                                child: Container(
                                                  width: 52,
                                                  height: 52,
                                                  color: const Color(
                                                    0xFFF1F5F9,
                                                  ),
                                                  child:
                                                      _buildDriverPhotoWidget(
                                                        billPhotos.first,
                                                        width: 52,
                                                        height: 52,
                                                        fit: BoxFit.cover,
                                                      ),
                                                ),
                                              ),
                                              if (billPhotos.length > 1)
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
                                                      '${billPhotos.length}P',
                                                      style: const TextStyle(
                                                        color: Colors.white,
                                                        fontSize: 9,
                                                        fontWeight:
                                                            FontWeight.w800,
                                                      ),
                                                    ),
                                                  ),
                                                ),
                                              Positioned(
                                                bottom: 2,
                                                right: 2,
                                                child: Container(
                                                  padding: const EdgeInsets.all(
                                                    2,
                                                  ),
                                                  decoration: BoxDecoration(
                                                    color: Colors.black
                                                        .withValues(
                                                          alpha: 0.65,
                                                        ),
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                          4,
                                                        ),
                                                  ),
                                                  child: const Icon(
                                                    Icons.zoom_in,
                                                    size: 11,
                                                    color: Colors.white,
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                        const SizedBox(width: 10),
                                      ],
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            if (isNearby) ...[
                                              NearbyStoreBadge(
                                                distanceMeters: distanceMeters!,
                                              ),
                                              const SizedBox(height: 5),
                                            ],
                                            Text(
                                              provider.formatOutletDisplay(
                                                bill.shopName,
                                              ),
                                              style: const TextStyle(
                                                fontSize: 15,
                                                fontWeight: FontWeight.w800,
                                              ),
                                            ),
                                            const SizedBox(height: 2),
                                            Text(
                                              'Bill #${bill.billNumber} • $dateStr • ${bill.businessName}',
                                              style: TextStyle(
                                                fontSize: 12,
                                                color: Colors.blueGrey.shade600,
                                              ),
                                            ),
                                            const SizedBox(height: 5),
                                            Container(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                    horizontal: 8,
                                                    vertical: 3,
                                                  ),
                                              decoration: BoxDecoration(
                                                color: const Color(0xFFEFF6FF),
                                                borderRadius:
                                                    BorderRadius.circular(6),
                                                border: Border.all(
                                                  color: const Color(
                                                    0xFFBFDBFE,
                                                  ),
                                                ),
                                              ),
                                              child: Row(
                                                mainAxisSize: MainAxisSize.min,
                                                children: [
                                                  const Icon(
                                                    Icons.receipt_long_outlined,
                                                    size: 13,
                                                    color: Color(0xFF1D4ED8),
                                                  ),
                                                  const SizedBox(width: 4),
                                                  Flexible(
                                                    child: Text(
                                                      salesBill != null
                                                          ? '${salesBill.items.length} items • ${salesBill.totalUnits} UT'
                                                          : (billPhotos
                                                                    .isNotEmpty
                                                                ? (billPhotos.length >
                                                                          1
                                                                      ? '${billPhotos.length} Photos'
                                                                      : 'Photo Bill')
                                                                : 'View Bill'),
                                                      maxLines: 1,
                                                      overflow:
                                                          TextOverflow.ellipsis,
                                                      style: const TextStyle(
                                                        fontSize: 11,
                                                        fontWeight:
                                                            FontWeight.w700,
                                                        color: Color(
                                                          0xFF1D4ED8,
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
                                      const SizedBox(width: 8),
                                      Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.end,
                                        children: [
                                          Text(
                                            CurrencyFormatter.format(
                                              bill.balanceDue,
                                            ),
                                            style: const TextStyle(
                                              fontSize: 16,
                                              fontWeight: FontWeight.w900,
                                              color: Color(0xFFDC2626),
                                            ),
                                          ),
                                          Text(
                                            'Due of ${CurrencyFormatter.format(bill.totalAmount)}',
                                            style: TextStyle(
                                              fontSize: 11,
                                              color: Colors.blueGrey.shade500,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 12),
                                  Wrap(
                                    spacing: 6,
                                    runSpacing: 6,
                                    crossAxisAlignment:
                                        WrapCrossAlignment.center,
                                    children: [
                                      if (!isRoutePendingMode)
                                        ElevatedButton.icon(
                                          key: ValueKey(
                                            'driver_delivered_btn_${bill.id}',
                                          ),
                                          style: ElevatedButton.styleFrom(
                                            backgroundColor: const Color(
                                              0xFF0F766E,
                                            ),
                                            foregroundColor: Colors.white,
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 11,
                                              vertical: 9,
                                            ),
                                            shape: RoundedRectangleBorder(
                                              borderRadius:
                                                  BorderRadius.circular(8),
                                            ),
                                          ),
                                          icon: const Icon(
                                            Icons.task_alt_rounded,
                                            size: 16,
                                          ),
                                          label: const Text(
                                            'Delivered',
                                            style: TextStyle(
                                              fontWeight: FontWeight.bold,
                                              fontSize: 12.5,
                                            ),
                                          ),
                                          onPressed: () =>
                                              _showDeliveredActionSheet(
                                                context,
                                                bill,
                                              ),
                                        ),
                                      ElevatedButton.icon(
                                        key: ValueKey(
                                          'driver_paid_btn_${bill.id}',
                                        ),
                                        style: ElevatedButton.styleFrom(
                                          backgroundColor: const Color(
                                            0xFF10B981,
                                          ),
                                          foregroundColor: Colors.white,
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 11,
                                            vertical: 9,
                                          ),
                                          shape: RoundedRectangleBorder(
                                            borderRadius: BorderRadius.circular(
                                              8,
                                            ),
                                          ),
                                        ),
                                        icon: const Icon(
                                          Icons.payments_outlined,
                                          size: 16,
                                        ),
                                        label: Text(
                                          isRoutePendingMode
                                              ? 'Collect'
                                              : 'Paid',
                                          style: const TextStyle(
                                            fontWeight: FontWeight.bold,
                                            fontSize: 12.5,
                                          ),
                                        ),
                                        onPressed: () =>
                                            _showCollectPaymentDialog(
                                              context,
                                              bill,
                                              isDeliveryFlow:
                                                  !isRoutePendingMode,
                                            ),
                                      ),
                                      if (!isRoutePendingMode)
                                        OutlinedButton.icon(
                                          key: ValueKey(
                                            'driver_pending_btn_${bill.id}',
                                          ),
                                          style: OutlinedButton.styleFrom(
                                            foregroundColor: const Color(
                                              0xFFD97706,
                                            ),
                                            side: const BorderSide(
                                              color: Color(0xFFF59E0B),
                                              width: 1.4,
                                            ),
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 11,
                                              vertical: 9,
                                            ),
                                            shape: RoundedRectangleBorder(
                                              borderRadius:
                                                  BorderRadius.circular(8),
                                            ),
                                          ),
                                          icon: const Icon(
                                            Icons.schedule_send_outlined,
                                            size: 16,
                                          ),
                                          label: const Text(
                                            'Pending',
                                            style: TextStyle(
                                              fontWeight: FontWeight.bold,
                                              fontSize: 12.5,
                                            ),
                                          ),
                                          onPressed: () => _confirmMarkPending(
                                            context,
                                            bill,
                                          ),
                                        ),
                                      IconButton.outlined(
                                        key: ValueKey(
                                          'driver_attach_photo_btn_${bill.id}',
                                        ),
                                        tooltip: 'Upload Signed Bill / Chitti',
                                        icon: Icon(
                                          billPhotos.isNotEmpty
                                              ? Icons.add_a_photo_outlined
                                              : Icons.camera_alt_outlined,
                                          size: 18,
                                          color: const Color(0xFF1D4ED8),
                                        ),
                                        onPressed: () async {
                                          await PendingBillPhotoAttachSheet.show(
                                            context,
                                            bill: bill,
                                          );
                                          if (mounted) setState(() {});
                                        },
                                      ),
                                      IconButton.outlined(
                                        tooltip: 'Show QR',
                                        icon: const Icon(
                                          Icons.qr_code_2_rounded,
                                          size: 18,
                                          color: AppTheme.primary,
                                        ),
                                        onPressed: () => PaymentQrDialog.show(
                                          context,
                                          initialFirm: bill.businessName,
                                        ),
                                      ),
                                      IconButton.outlined(
                                        tooltip: 'Send Bank Details',
                                        icon: const Icon(
                                          Icons.chat_bubble_outline,
                                          size: 18,
                                          color: Color(0xFF10B981),
                                        ),
                                        onPressed: () {
                                          final p = context
                                              .read<CollectionProvider>();
                                          final shop = p.shops.firstWhere(
                                            (s) => s.id == bill.shopId,
                                            orElse: () => ShopModel(
                                              id: bill.shopId,
                                              name: bill.shopName,
                                              routeId: bill.routeId,
                                              routeName: bill.routeName,
                                              mobileNumber: '',
                                              address: '',
                                            ),
                                          );
                                          FirmDetailsHelper.showQuickShareModal(
                                            context,
                                            defaultFirm: bill.businessName,
                                            recipientMobile: shop.mobileNumber,
                                            recipientName: bill.shopName,
                                          );
                                        },
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ),
                        );
                      },
                    );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildOutletsTab(List<ShopModel> shops) {
    if (shops.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24.0),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                Icons.storefront_outlined,
                size: 54,
                color: Colors.blueGrey.shade300,
              ),
              const SizedBox(height: 12),
              const Text(
                'No Outlets on this Route',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
              ),
            ],
          ),
        ),
      );
    }

    return ListView.separated(
      padding: const EdgeInsets.all(12),
      itemCount: shops.length,
      separatorBuilder: (_, _) => const SizedBox(height: 10),
      itemBuilder: (ctx, idx) {
        final provider = ctx.watch<CollectionProvider>();
        final shop = shops[idx];

        return Card(
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: BorderSide(color: Colors.blueGrey.shade200),
          ),
          child: Padding(
            padding: const EdgeInsets.all(14.0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: const Color(0xFF0284C7).withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: const Icon(
                        Icons.storefront,
                        color: Color(0xFF0284C7),
                        size: 20,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            provider.formatOutletDisplay(shop.name),
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          if (shop.ownerName != null &&
                              shop.ownerName!.isNotEmpty)
                            Text(
                              'Owner: ${shop.ownerName}',
                              style: TextStyle(
                                fontSize: 12,
                                color: Colors.blueGrey.shade700,
                              ),
                            ),
                          if (shop.address.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(top: 2.0),
                              child: Text(
                                shop.address,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: Colors.blueGrey.shade600,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    // Google Maps Navigation Button
                    Expanded(
                      child: ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF0284C7),
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 9),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8),
                          ),
                        ),
                        icon: const Icon(Icons.navigation_rounded, size: 18),
                        label: const Text(
                          'Navigate',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 13,
                          ),
                        ),
                        onPressed: () => _openGoogleMaps(shop),
                      ),
                    ),
                    if (shop.mobileNumber.isNotEmpty) ...[
                      const SizedBox(width: 8),
                      OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 9,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8),
                          ),
                        ),
                        icon: const Icon(
                          Icons.phone,
                          size: 16,
                          color: Color(0xFF10B981),
                        ),
                        label: const Text(
                          'Call',
                          style: TextStyle(
                            color: Color(0xFF10B981),
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        onPressed: () => _callPhone(shop.mobileNumber),
                      ),
                    ],
                    const SizedBox(width: 6),
                    IconButton.outlined(
                      tooltip: 'Send Bank Details',
                      constraints: const BoxConstraints(
                        minWidth: 34,
                        minHeight: 34,
                      ),
                      padding: EdgeInsets.zero,
                      visualDensity: VisualDensity.compact,
                      icon: const Icon(
                        Icons.chat_bubble_outline,
                        size: 16,
                        color: Color(0xFF10B981),
                      ),
                      onPressed: () {
                        FirmDetailsHelper.showQuickShareModal(
                          context,
                          recipientMobile: shop.mobileNumber,
                          recipientName: shop.name,
                        );
                      },
                    ),
                    const SizedBox(width: 4),
                    IconButton.outlined(
                      tooltip: 'Show QR',
                      constraints: const BoxConstraints(
                        minWidth: 34,
                        minHeight: 34,
                      ),
                      padding: EdgeInsets.zero,
                      visualDensity: VisualDensity.compact,
                      icon: const Icon(
                        Icons.qr_code_2_rounded,
                        size: 16,
                        color: AppTheme.primary,
                      ),
                      onPressed: () => PaymentQrDialog.show(context),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  void _openSubmitReportScreen(BuildContext context, UserModel user) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => CashHandoverScreen(
          initialDate: DateTime.now(),
          initialBusiness: 'All',
          initialStaffName: user.plainName,
          isSubmitReportFlow: true,
        ),
      ),
    );
  }

  Widget _buildSubmitReportCard(
    BuildContext context,
    CollectionProvider provider,
    UserModel user,
    double total,
  ) {
    final existing = provider.getLatestReportForStaff(
      DateTime.now(),
      staffName: user.plainName,
      business: 'All',
    );
    final submitted = existing != null;
    return SizedBox(
      width: double.infinity,
      child: ElevatedButton.icon(
        key: const ValueKey('driver_submit_report_btn'),
        onPressed: () => _openSubmitReportScreen(context, user),
        icon: Icon(
          submitted ? Icons.verified_rounded : Icons.fact_check_rounded,
          size: 18,
        ),
        label: Text(
          submitted
              ? 'Submitted • ${CurrencyFormatter.format(existing.totalCounted)}'
              : 'Submit Report (${CurrencyFormatter.format(total)})',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13),
        ),
        style: ElevatedButton.styleFrom(
          backgroundColor: submitted
              ? const Color(0xFF047857)
              : AppTheme.primary,
          foregroundColor: Colors.white,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
        ),
      ),
    );
  }

  Widget _buildCollectionsTab(List<CollectionModel> collections, double total) {
    final auth = context.read<AuthProvider>();
    final user = auth.currentUser!;
    final provider = context.watch<CollectionProvider>();

    if (collections.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24.0),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                Icons.receipt_long_outlined,
                size: 54,
                color: Colors.blueGrey.shade300,
              ),
              const SizedBox(height: 12),
              const Text(
                'No Collections Recorded Today',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 6),
              Text(
                'Deliver pending bills and tap "Collect Payment" to record receipts.',
                style: TextStyle(color: Colors.blueGrey.shade600, fontSize: 13),
              ),
              const SizedBox(height: 16),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 360),
                child: _buildSubmitReportCard(context, provider, user, total),
              ),
            ],
          ),
        ),
      );
    }

    final cash = collections
        .where((c) => c.paymentMode == PaymentMode.cash)
        .fold(0.0, (s, c) => s + c.collectedAmount);
    final upi = collections
        .where((c) => c.paymentMode == PaymentMode.upi)
        .fold(0.0, (s, c) => s + c.collectedAmount);

    return Column(
      children: [
        Container(
          padding: const EdgeInsets.fromLTRB(14, 14, 14, 12),
          color: Colors.white,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Total Collected Today',
                          style: TextStyle(
                            fontSize: 12,
                            color: Colors.blueGrey,
                          ),
                        ),
                        Text(
                          CurrencyFormatter.format(total),
                          style: const TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.w900,
                            color: Color(0xFF10B981),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF1F5F9),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text(
                          'Cash: ${CurrencyFormatter.format(cash)}',
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        Text(
                          'UPI: ${CurrencyFormatter.format(upi)}',
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                            color: Color(0xFF0284C7),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              _buildSubmitReportCard(context, provider, user, total),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: ListView.separated(
            padding: const EdgeInsets.all(12),
            itemCount: collections.length,
            separatorBuilder: (_, _) => const SizedBox(height: 8),
            itemBuilder: (ctx, idx) {
              final provider = ctx.watch<CollectionProvider>();
              final c = collections[idx];
              final timeStr = DateFormat('hh:mm a').format(c.collectedAt);

              return Card(
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                  side: BorderSide(color: Colors.blueGrey.shade200),
                ),
                child: ListTile(
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 4,
                  ),
                  title: Row(
                    children: [
                      Expanded(
                        child: Text(
                          provider.formatOutletDisplay(c.shopName),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 14,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        CurrencyFormatter.format(c.collectedAmount),
                        style: const TextStyle(
                          fontWeight: FontWeight.w900,
                          fontSize: 15,
                          color: Color(0xFF10B981),
                        ),
                      ),
                    ],
                  ),
                  subtitle: Text(
                    'Bill #${c.billNumber} • ${c.paymentMode.label} • $timeStr',
                    style: TextStyle(
                      fontSize: 12,
                      color: Colors.blueGrey.shade600,
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildDeliveryMapTab(
    List<ShopModel> routeShops,
    List<PendingBillModel> deliveryBills,
    UserModel user,
  ) {
    final displayShops = _searchQuery.trim().isEmpty
        ? routeShops
        : routeShops.where((s) {
            final q = _searchQuery.toLowerCase().trim();
            return s.name.toLowerCase().contains(q) ||
                s.address.toLowerCase().contains(q) ||
                s.routeName.toLowerCase().contains(q);
          }).toList();

    ll.LatLng initialPos = const ll.LatLng(18.8550, 73.8880);
    if (user.latitude != null &&
        user.longitude != null &&
        user.latitude != 0.0) {
      initialPos = ll.LatLng(user.latitude!, user.longitude!);
    } else if (displayShops.isNotEmpty) {
      initialPos = _getShopLatLng(displayShops.first);
    }

    if (displayShops.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24.0),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.storefront_outlined,
                size: 54,
                color: Colors.blueGrey.shade300,
              ),
              const SizedBox(height: 12),
              const Text(
                'No Assigned Outlets Found',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
              ),
              const SizedBox(height: 6),
              Text(
                'No outlets match your assigned route or search query.',
                style: TextStyle(fontSize: 12, color: Colors.blueGrey.shade600),
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      );
    }

    final provider = context.watch<CollectionProvider>();
    return ValueListenableBuilder<({double latitude, double longitude})?>(
      valueListenable: LocationTrackingService().livePositionNotifier,
      builder: (context, livePos, _) {
        final effectiveLat = livePos?.latitude ?? user.latitude;
        final effectiveLng = livePos?.longitude ?? user.longitude;
        final hasLiveGps = effectiveLat != null &&
            effectiveLng != null &&
            effectiveLat != 0.0 &&
            effectiveLng != 0.0;
        final ({double latitude, double longitude})? effectivePos = hasLiveGps
            ? (latitude: effectiveLat, longitude: effectiveLng)
            : null;
        final ll.LatLng activeInitialPos = hasLiveGps
            ? ll.LatLng(effectiveLat, effectiveLng)
            : initialPos;

        final routePlan = _isRouteActive
            ? RouteGuidanceHelper.buildPlan(
                candidates: displayShops,
                getCoords: _getShopLatLng,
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
              initialCenter: activeInitialPos,
              initialZoom: 13.0,
              minZoom: 6.0,
              maxZoom: 20.0,
              backgroundColor: const Color(0xFFEBEAE4),
              interactionOptions: kSmoothMapInteractionOptions,
              onTap: (_, _) {
                if (_selectedMapShop != null) {
                  setState(() => _selectedMapShop = null);
                }
              },
            ),
            children: [
              buildSmoothMapTileLayer(style: _mapStyle),
              if (routePlan != null && !routePlan.isEmpty)
                PolylineLayer(
                  polylines: RouteGuidanceHelper.buildPolylines(routePlan),
                ),
              MarkerLayer(
                markers: [
                  ...displayShops.map((shop) {
                    final pos = _getShopLatLng(shop);
                    final isSelected = _selectedMapShop?.id == shop.id;
                    final shopBills = deliveryBills
                        .where((b) => b.shopId == shop.id)
                        .toList();
                    final distM = ShopProximityHelper.distanceMeters(
                      shop: shop,
                      currentPosition: effectivePos,
                    );
                    final isNearby = ShopProximityHelper.isWithinRadius(distM);
                    final stopNum = stopNumByShopId[shop.id];
                    final isNextStop = stopNum == 1;

                    return buildFixedOutletMarker(
                      point: pos,
                      name: provider.formatOutletDisplay(shop.name),
                      isSelected: isSelected,
                      isNearby: isNearby,
                      isCompleted: _isRouteActive &&
                          _visitedRouteShopIds.contains(shop.id),
                      badgeCount: shopBills.length,
                      routeStopNumber: stopNum,
                      isActiveRouteStop: isNextStop,
                      baseColor: shopBills.isNotEmpty
                          ? const Color(0xFFDC2626)
                          : const Color(0xFF0284C7),
                      showLabel: _zoomLabelCtrl.showZoomedLabels ||
                          isNearby ||
                          isNextStop ||
                          displayShops.length <= 12,
                      onTap: () {
                        setState(() => _selectedMapShop = shop);
                        smoothAnimatedMapMove(
                          controller: _mapController,
                          vsync: this,
                          destLocation: pos,
                          destZoom: 15.0,
                          minZoom: 6.0,
                        );
                      },
                    );
                  }),
                  if (hasLiveGps)
                    buildFixedLiveLocationMarker(
                      ll.LatLng(effectiveLat, effectiveLng),
                      isNavigationArrow: true,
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
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Flexible(
                    child: Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 6,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xFF0F172A).withValues(alpha: 0.9),
                            borderRadius: BorderRadius.circular(20),
                            boxShadow: const [
                              BoxShadow(color: Colors.black26, blurRadius: 4),
                            ],
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(
                                Icons.local_shipping,
                                size: 14,
                                color: Color(0xFF38BDF8),
                              ),
                              const SizedBox(width: 6),
                              Text(
                                '${displayShops.length} Stops',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (displayShops.isNotEmpty)
                          StartRoutePillButton(
                            isActive: _isRouteActive,
                            remainingStops: routePlan?.stops.length ?? 0,
                            onPressed: () {
                              if (_isRouteActive) {
                                setState(() {
                                  _isRouteActive = false;
                                  _visitedRouteShopIds.clear();
                                  _initialRouteTotalCount = 0;
                                });
                                return;
                              }
                              final initial = RouteGuidanceHelper.buildPlan(
                                candidates: displayShops,
                                getCoords: _getShopLatLng,
                                livePosition: effectivePos,
                                formatShopName: provider.formatOutletDisplay,
                              );
                              setState(() {
                                _isRouteActive = true;
                                _visitedRouteShopIds.clear();
                                _initialRouteTotalCount = initial.stops.length;
                                _selectedMapShop = initial.nextStop?.shop;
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
                  Flexible(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerRight,
                      child: GoogleMapStylePill(
                        currentStyle: _mapStyle,
                        onChanged: (style) => setState(() => _mapStyle = style),
                      ),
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
                  child: Builder(
                    builder: (overlayCtx) {
                      final isCompactHeight =
                          MediaQuery.sizeOf(overlayCtx).height < 520;
                      final controls = <Widget>[
                        MapZoomControlPill(
                          horizontal: isCompactHeight,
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
                        if (user.latitude != null &&
                            user.longitude != null) ...[
                          SizedBox(
                            width: isCompactHeight ? 8 : 0,
                            height: isCompactHeight ? 0 : 8,
                          ),
                          FloatingActionButton.small(
                            heroTag: 'driver_my_loc',
                            backgroundColor: Colors.white.withValues(
                              alpha: 0.94,
                            ),
                            foregroundColor: const Color(0xFF1A73E8),
                            tooltip: 'My GPS Location',
                            onPressed: () {
                              smoothAnimatedMapMove(
                                controller: _mapController,
                                vsync: this,
                                destLocation: ll.LatLng(
                                  user.latitude!,
                                  user.longitude!,
                                ),
                                destZoom: 15.5,
                                minZoom: 6.0,
                              );
                            },
                            child: const Icon(Icons.my_location, size: 18),
                          ),
                        ],
                        if (displayShops.isNotEmpty) ...[
                          SizedBox(
                            width: isCompactHeight ? 8 : 0,
                            height: isCompactHeight ? 0 : 8,
                          ),
                          FloatingActionButton.small(
                            heroTag: 'driver_nearest_stop',
                            backgroundColor: Colors.white.withValues(
                              alpha: 0.94,
                            ),
                            foregroundColor: const Color(0xFF0F172A),
                            tooltip: 'Nearest Delivery Stop',
                            onPressed: () {
                              final origin =
                                  (user.latitude != null &&
                                      user.longitude != null)
                                  ? ll.LatLng(user.latitude!, user.longitude!)
                                  : initialPos;
                              final nearest = findNearestShop(
                                origin: origin,
                                candidates: displayShops,
                                getLatLng: _getShopLatLng,
                              );
                              if (nearest == null) return;
                              final pos = _getShopLatLng(nearest.shop);
                              setState(() => _selectedMapShop = nearest.shop);
                              smoothAnimatedMapMove(
                                controller: _mapController,
                                vsync: this,
                                destLocation: pos,
                                destZoom: 16.0,
                                minZoom: 6.0,
                              );
                            },
                            child: const Icon(Icons.near_me_rounded, size: 18),
                          ),
                          SizedBox(
                            width: isCompactHeight ? 8 : 0,
                            height: isCompactHeight ? 0 : 8,
                          ),
                          FloatingActionButton.small(
                            heroTag: 'driver_center_route',
                            backgroundColor: Colors.white.withValues(
                              alpha: 0.94,
                            ),
                            foregroundColor: const Color(0xFF0F172A),
                            tooltip: 'Focus Route Start',
                            onPressed: () {
                              final pos = _getShopLatLng(displayShops.first);
                              smoothAnimatedMapMove(
                                controller: _mapController,
                                vsync: this,
                                destLocation: pos,
                                destZoom: 14.0,
                                minZoom: 6.0,
                              );
                            },
                            child: const Icon(Icons.route, size: 18),
                          ),
                        ],
                      ];
                      return isCompactHeight
                          ? Row(
                              mainAxisSize: MainAxisSize.min,
                              children: controls,
                            )
                          : Column(
                              mainAxisSize: MainAxisSize.min,
                              children: controls,
                            );
                    },
                  ),
                ),
                if (_isRouteActive && routePlan != null) ...[
                  const SizedBox(height: 10),
                  RouteGuidanceBottomCard(
                    plan: routePlan,
                    totalPlannedCount: _initialRouteTotalCount > 0
                        ? _initialRouteTotalCount
                        : displayShops.length,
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
                        setState(() => _selectedMapShop = stop.shop);
                        smoothAnimatedMapMove(
                          controller: _mapController,
                          vsync: this,
                          destLocation: stop.coords,
                          destZoom: 16.0,
                          minZoom: 6.0,
                        );
                      },
                    ),
                    secondaryAction: routePlan.nextStop != null
                        ? OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              foregroundColor: const Color(0xFF15803D),
                              side: const BorderSide(color: Color(0xFF86EFAC)),
                              backgroundColor: Colors.white,
                              visualDensity: VisualDensity.compact,
                            ),
                            icon: const Icon(Icons.payments_rounded, size: 15),
                            label: const Text(
                              'Bills',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            onPressed: () {
                              final nextShop = routePlan.nextStop!.shop;
                              final shopBills = deliveryBills
                                  .where((b) => b.shopId == nextShop.id)
                                  .toList();
                              if (shopBills.length == 1) {
                                _showCollectPaymentDialog(
                                  context,
                                  shopBills.first,
                                );
                              } else {
                                setState(() {
                                  _searchCtrl.text = nextShop.name;
                                  _searchQuery = nextShop.name;
                                  _currentTab = 0;
                                });
                              }
                            },
                          )
                        : null,
                    onMarkDoneNext: () {
                      final doneStop = routePlan.nextStop;
                      if (doneStop == null) return;
                      setState(() {
                        _visitedRouteShopIds.add(doneStop.shop.id);
                      });
                      final nextPlan = RouteGuidanceHelper.buildPlan(
                        candidates: displayShops,
                        getCoords: _getShopLatLng,
                        livePosition: (
                          latitude: doneStop.coords.latitude,
                          longitude: doneStop.coords.longitude,
                        ),
                        visitedShopIds: _visitedRouteShopIds,
                        formatShopName: provider.formatOutletDisplay,
                      );
                      setState(() => _selectedMapShop = nextPlan.nextStop?.shop);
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
                  ),
                ] else if (_selectedMapShop != null) ...[
                  const SizedBox(height: 10),
                  Card(
                    margin: EdgeInsets.zero,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                    ),
                    elevation: 8,
                    child: Padding(
                      padding: const EdgeInsets.all(14.0),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Expanded(
                                child: Text(
                                  context
                                      .read<CollectionProvider>()
                                      .formatOutletDisplay(
                                        _selectedMapShop!.name,
                                      ),
                                  style: const TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 15,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              IconButton(
                                icon: const Icon(
                                  Icons.close,
                                  size: 18,
                                  color: Colors.blueGrey,
                                ),
                                visualDensity: VisualDensity.compact,
                                onPressed: () =>
                                    setState(() => _selectedMapShop = null),
                              ),
                            ],
                          ),
                          if (_selectedMapShop!.address.isNotEmpty) ...[
                            const SizedBox(height: 2),
                            Text(
                              _selectedMapShop!.address,
                              style: TextStyle(
                                fontSize: 11.5,
                                color: Colors.blueGrey.shade600,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                          const SizedBox(height: 10),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              ElevatedButton.icon(
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: const Color(0xFF1A73E8),
                                  foregroundColor: Colors.white,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 8,
                                  ),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                ),
                                icon: const Icon(Icons.directions, size: 16),
                                label: const Text(
                                  'Google Maps',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                                onPressed: () =>
                                    _openGoogleMaps(_selectedMapShop!),
                              ),
                              ElevatedButton.icon(
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: const Color(0xFF10B981),
                                  foregroundColor: Colors.white,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 8,
                                  ),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                ),
                                icon: const Icon(Icons.payments, size: 16),
                                label: const Text(
                                  'Paid',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                                onPressed: () {
                                  final shopBills = deliveryBills
                                      .where(
                                        (b) => b.shopId == _selectedMapShop!.id,
                                      )
                                      .toList();
                                  if (shopBills.length == 1) {
                                    _showCollectPaymentDialog(
                                      context,
                                      shopBills.first,
                                    );
                                  } else {
                                    setState(() {
                                      _searchCtrl.text = _selectedMapShop!.name;
                                      _searchQuery = _selectedMapShop!.name;
                                      _currentTab = 0;
                                    });
                                  }
                                },
                              ),
                              OutlinedButton.icon(
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: const Color(0xFFD97706),
                                  side: const BorderSide(
                                    color: Color(0xFFF59E0B),
                                  ),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 8,
                                  ),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                ),
                                icon: const Icon(
                                  Icons.schedule_send_outlined,
                                  size: 16,
                                ),
                                label: const Text(
                                  'Pending',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                                onPressed: () {
                                  final shopBills = deliveryBills
                                      .where(
                                        (b) => b.shopId == _selectedMapShop!.id,
                                      )
                                      .toList();
                                  if (shopBills.length == 1) {
                                    _confirmMarkPending(
                                      context,
                                      shopBills.first,
                                    );
                                  } else {
                                    setState(() {
                                      _searchCtrl.text = _selectedMapShop!.name;
                                      _searchQuery = _selectedMapShop!.name;
                                      _currentTab = 0;
                                    });
                                  }
                                },
                              ),
                              OutlinedButton.icon(
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: const Color(0xFF1D4ED8),
                                  side: const BorderSide(
                                    color: Color(0xFF93C5FD),
                                  ),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 8,
                                  ),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                ),
                                icon: const Icon(
                                  Icons.receipt_long_outlined,
                                  size: 16,
                                ),
                                label: const Text(
                                  'View Bill',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                                onPressed: () {
                                  final shopBills = deliveryBills
                                      .where(
                                        (b) => b.shopId == _selectedMapShop!.id,
                                      )
                                      .toList();
                                  if (shopBills.length == 1) {
                                    _showDriverBillDetailSheet(
                                      context,
                                      shopBills.first,
                                    );
                                  } else {
                                    setState(() {
                                      _searchCtrl.text = _selectedMapShop!.name;
                                      _searchQuery = _selectedMapShop!.name;
                                      _currentTab = 0;
                                    });
                                  }
                                },
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
      },
    );
  }

  List<String> _collectPhotosForDriverBill(
    CollectionProvider provider,
    PendingBillModel bill,
  ) {
    final seen = <String>{};
    final out = <String>[];
    void addAllUnique(Iterable<String> sources) {
      for (final raw in sources) {
        final clean = raw.trim();
        if (clean.isEmpty) continue;
        if (seen.add(clean)) {
          out.add(clean);
        }
      }
    }

    addAllUnique(bill.allPhotos);
    addAllUnique(
      provider.getPhotosForBill(
        bill.billNumber,
        businessName: bill.businessName,
        shopId: bill.shopId,
        shopName: bill.shopName,
      ),
    );
    return out;
  }

  void _openDriverPhotoViewer(
    BuildContext context,
    List<String> photos, {
    required PendingBillModel bill,
    required String outletName,
    int initialIndex = 0,
  }) {
    if (photos.isEmpty) return;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => FullScreenImageViewer(
          imagesBase64: photos,
          initialIndex: initialIndex,
          title: 'Bill No: ${bill.billNumber} - $outletName',
          subtitle: photos.length > 1
              ? '${photos.length} Photos Attached'
              : null,
        ),
      ),
    );
  }

  Widget _buildDriverPhotoWidget(
    String rawPhoto, {
    double? width,
    double? height,
    BoxFit fit = BoxFit.contain,
  }) {
    final src = rawPhoto.trim();
    Widget fallback(String msg) => Container(
      width: width,
      height: height,
      padding: const EdgeInsets.all(8),
      color: const Color(0xFFF1F5F9),
      alignment: Alignment.center,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.broken_image_outlined, size: 22, color: Colors.grey),
          if (width == null || width >= 100) ...[
            const SizedBox(height: 4),
            Text(
              msg,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 11.5, color: Colors.blueGrey),
            ),
          ],
        ],
      ),
    );

    if (src.startsWith('http://') || src.startsWith('https://')) {
      return Image.network(
        src,
        width: width,
        height: height,
        fit: fit,
        errorBuilder: (_, _, _) => fallback('Unable to load image'),
      );
    }
    if (src.startsWith('asset:')) {
      return Image.asset(
        src.substring('asset:'.length),
        width: width,
        height: height,
        fit: fit,
        errorBuilder: (_, _, _) => fallback('Unable to load image'),
      );
    }
    final bytes = ImageCompressHelper.safeBase64Decode(src);
    if (bytes == null || bytes.isEmpty) {
      return fallback('Unable to decode image');
    }
    return Image.memory(
      bytes,
      width: width,
      height: height,
      fit: fit,
      errorBuilder: (_, _, _) => fallback('Unable to decode image'),
    );
  }

  /// Displays the complete bill details inline right inside the Driver screen
  /// (items, quantities, rates, GST, totals, notes or photo — no PDF viewer).
  void _showDriverBillDetailSheet(
    BuildContext context,
    PendingBillModel bill, {
    bool isDeliveryFlow = true,
  }) {
    final provider = context.read<CollectionProvider>();
    final SalesBillModel? salesBill = provider.getSalesBillForPendingBill(bill);
    final billPhotos = _collectPhotosForDriverBill(provider, bill);
    final shop = provider.getShopById(bill.shopId);
    final dispatch = provider.getDispatchForBill(bill.id);
    final outletName = provider.formatOutletDisplay(bill.shopName);
    final dateStr = DateFormat('dd MMM yyyy').format(bill.invoiceDate);

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetCtx) {
        return DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.78,
          minChildSize: 0.45,
          maxChildSize: 0.95,
          builder: (_, scrollCtrl) {
            return Column(
              children: [
                const SizedBox(height: 8),
                Container(
                  width: 42,
                  height: 4,
                  decoration: BoxDecoration(
                    color: const Color(0xFFCBD5E1),
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 10, 8),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              outletName,
                              style: const TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.w900,
                                color: Color(0xFF0F172A),
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              'Bill #${bill.billNumber} • $dateStr • ${bill.businessName}',
                              style: const TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                                color: Color(0xFF0369A1),
                              ),
                            ),
                            if (bill.routeName.isNotEmpty ||
                                (shop?.address.isNotEmpty ?? false))
                              Padding(
                                padding: const EdgeInsets.only(top: 2),
                                child: Text(
                                  [
                                    if (bill.routeName.isNotEmpty)
                                      'Route: ${bill.routeName}',
                                    if (shop != null && shop.address.isNotEmpty)
                                      shop.address,
                                  ].join(' • '),
                                  style: const TextStyle(
                                    fontSize: 11.5,
                                    color: Color(0xFF64748B),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                      if (shop != null && shop.mobileNumber.isNotEmpty)
                        IconButton(
                          tooltip: 'Call Outlet',
                          icon: const Icon(
                            Icons.call_outlined,
                            color: Color(0xFF10B981),
                          ),
                          onPressed: () => _callPhone(shop.mobileNumber),
                        ),
                      IconButton(
                        tooltip: 'Close',
                        icon: const Icon(Icons.close),
                        onPressed: () => Navigator.of(sheetCtx).pop(),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                Expanded(
                  child: ListView(
                    controller: scrollCtrl,
                    padding: const EdgeInsets.all(16),
                    children: [
                      // Financial Summary Tiles
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF8FAFC),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: const Color(0xFFE2E8F0)),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: _driverBillStatTile(
                                'Bill Total',
                                CurrencyFormatter.format(bill.totalAmount),
                                const Color(0xFF0F172A),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: _driverBillStatTile(
                                'Paid',
                                CurrencyFormatter.format(bill.collectedAmount),
                                const Color(0xFF15803D),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: _driverBillStatTile(
                                'Balance Due',
                                CurrencyFormatter.format(bill.balanceDue),
                                bill.balanceDue > 0
                                    ? const Color(0xFFDC2626)
                                    : const Color(0xFF15803D),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),
                      if (salesBill != null && salesBill.items.isNotEmpty) ...[
                        Text(
                          'Items (${salesBill.items.length} SKUs • ${salesBill.totalUnits} UT)',
                          style: const TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFF0F172A),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Container(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: const Color(0xFFE2E8F0)),
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: Column(
                            children: [
                              Container(
                                color: const Color(0xFFF1F5F9),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 8,
                                ),
                                child: const Row(
                                  children: [
                                    Expanded(
                                      flex: 4,
                                      child: Text(
                                        'Item',
                                        style: TextStyle(
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w800,
                                        ),
                                      ),
                                    ),
                                    Expanded(
                                      flex: 2,
                                      child: Text(
                                        'Qty',
                                        textAlign: TextAlign.right,
                                        style: TextStyle(
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w800,
                                        ),
                                      ),
                                    ),
                                    Expanded(
                                      flex: 2,
                                      child: Text(
                                        'Rate',
                                        textAlign: TextAlign.right,
                                        style: TextStyle(
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w800,
                                        ),
                                      ),
                                    ),
                                    Expanded(
                                      flex: 3,
                                      child: Text(
                                        'Amount',
                                        textAlign: TextAlign.right,
                                        style: TextStyle(
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w800,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              for (int i = 0; i < salesBill.items.length; i++)
                                Container(
                                  decoration: const BoxDecoration(
                                    border: Border(
                                      top: BorderSide(color: Color(0xFFE2E8F0)),
                                    ),
                                  ),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 8,
                                  ),
                                  child: Row(
                                    children: [
                                      Expanded(
                                        flex: 4,
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              '${i + 1}. ${salesBill.items[i].displayName}',
                                              style: const TextStyle(
                                                fontSize: 12,
                                                fontWeight: FontWeight.w700,
                                              ),
                                            ),
                                            if (salesBill.items[i].gstPercent >
                                                0)
                                              Text(
                                                'GST ${salesBill.items[i].gstPercent.toInt()}%${salesBill.items[i].discountPercent > 0 ? " • Disc ${OrderItem.formatDiscountPercent(salesBill.items[i].discountPercent)}" : ""}',
                                                style: const TextStyle(
                                                  fontSize: 10.5,
                                                  color: Color(0xFF64748B),
                                                ),
                                              ),
                                          ],
                                        ),
                                      ),
                                      Expanded(
                                        flex: 2,
                                        child: Text(
                                          '${salesBill.items[i].cases}C ${salesBill.items[i].units}U\n(${salesBill.items[i].totalUnits} ${salesBill.items[i].unit})',
                                          textAlign: TextAlign.right,
                                          style: const TextStyle(
                                            fontSize: 11,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ),
                                      Expanded(
                                        flex: 2,
                                        child: FittedBox(
                                          fit: BoxFit.scaleDown,
                                          alignment: Alignment.centerRight,
                                          child: Text(
                                            '₹${salesBill.items[i].rate.toStringAsFixed(2)}',
                                            style: const TextStyle(
                                              fontSize: 11.5,
                                            ),
                                          ),
                                        ),
                                      ),
                                      Expanded(
                                        flex: 3,
                                        child: FittedBox(
                                          fit: BoxFit.scaleDown,
                                          alignment: Alignment.centerRight,
                                          child: Text(
                                            CurrencyFormatter.format(
                                              salesBill.items[i].lineTotal,
                                            ),
                                            style: const TextStyle(
                                              fontSize: 12,
                                              fontWeight: FontWeight.w800,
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
                        const SizedBox(height: 12),
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: const Color(0xFFF0FDF4),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: const Color(0xFFBBF7D0)),
                          ),
                          child: Column(
                            children: [
                              _driverTotalLine(
                                'Taxable Subtotal',
                                CurrencyFormatter.format(salesBill.subtotal),
                              ),
                              _driverTotalLine(
                                'CGST + SGST',
                                CurrencyFormatter.format(salesBill.totalGst),
                              ),
                              if (salesBill.roundOff.abs() > 0.001)
                                _driverTotalLine(
                                  'Round Off',
                                  salesBill.roundOff.toStringAsFixed(2),
                                ),
                              const Divider(height: 12),
                              _driverTotalLine(
                                'Grand Total',
                                CurrencyFormatter.format(salesBill.grandTotal),
                                bold: true,
                              ),
                            ],
                          ),
                        ),
                      ],
                      if (billPhotos.isNotEmpty) ...[
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                billPhotos.length > 1
                                    ? 'Bill & Chitti Photos (${billPhotos.length})'
                                    : 'Bill Photo',
                                style: const TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: const Color(0xFFEFF6FF),
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(
                                  color: const Color(0xFFBFDBFE),
                                ),
                              ),
                              child: const Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.zoom_in,
                                    size: 13,
                                    color: Color(0xFF1D4ED8),
                                  ),
                                  SizedBox(width: 4),
                                  Text(
                                    'Tap to zoom / rotate',
                                    style: TextStyle(
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w700,
                                      color: Color(0xFF1D4ED8),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            TextButton.icon(
                              style: TextButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 4,
                                ),
                              ),
                              icon: const Icon(
                                Icons.add_a_photo_outlined,
                                size: 15,
                                color: Color(0xFF1D4ED8),
                              ),
                              label: const Text(
                                '+ Signed / Chitti',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w700,
                                  color: Color(0xFF1D4ED8),
                                ),
                              ),
                              onPressed: () async {
                                Navigator.of(sheetCtx).pop();
                                await PendingBillPhotoAttachSheet.show(
                                  context,
                                  bill: bill,
                                );
                                if (mounted) setState(() {});
                              },
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        for (int i = 0; i < billPhotos.length; i++)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 10),
                            child: InkWell(
                              key: ValueKey('driver_sheet_photo_${bill.id}_$i'),
                              borderRadius: BorderRadius.circular(10),
                              onTap: () => _openDriverPhotoViewer(
                                context,
                                billPhotos,
                                bill: bill,
                                outletName: outletName,
                                initialIndex: i,
                              ),
                              child: Stack(
                                children: [
                                  ClipRRect(
                                    borderRadius: BorderRadius.circular(10),
                                    child: Container(
                                      width: double.infinity,
                                      constraints: const BoxConstraints(
                                        maxHeight: 360,
                                      ),
                                      decoration: BoxDecoration(
                                        color: const Color(0xFF0F172A),
                                        borderRadius: BorderRadius.circular(10),
                                        border: Border.all(
                                          color: const Color(0xFFCBD5E1),
                                        ),
                                      ),
                                      child: _buildDriverPhotoWidget(
                                        billPhotos[i],
                                        fit: BoxFit.contain,
                                      ),
                                    ),
                                  ),
                                  Positioned(
                                    bottom: 8,
                                    right: 8,
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 4,
                                      ),
                                      decoration: BoxDecoration(
                                        color: Colors.black.withValues(
                                          alpha: 0.72,
                                        ),
                                        borderRadius: BorderRadius.circular(14),
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          const Icon(
                                            Icons.fullscreen_rounded,
                                            size: 14,
                                            color: Colors.white,
                                          ),
                                          const SizedBox(width: 4),
                                          Text(
                                            billPhotos.length > 1
                                                ? '${i + 1}/${billPhotos.length} • Zoom'
                                                : 'Tap to Zoom',
                                            style: const TextStyle(
                                              fontSize: 10.5,
                                              fontWeight: FontWeight.w700,
                                              color: Colors.white,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                      ],
                      if (salesBill == null && billPhotos.isEmpty) ...[
                        Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: const Color(0xFFF8FAFC),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: const Color(0xFFE2E8F0)),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'Bill Summary',
                                style: TextStyle(
                                  fontWeight: FontWeight.w800,
                                  fontSize: 13,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text('Firm: ${bill.businessName}'),
                              Text('Bill No: #${bill.billNumber}'),
                              Text('Outlet: $outletName'),
                              Text('Route: ${bill.routeName}'),
                              Text('Invoice Date: $dateStr'),
                              if (dispatch != null &&
                                  (dispatch.note?.isNotEmpty ?? false))
                                Text('Note: ${dispatch.note}'),
                            ],
                          ),
                        ),
                      ],
                      if (billPhotos.isEmpty) ...[
                        const SizedBox(height: 12),
                        OutlinedButton.icon(
                          key: ValueKey(
                            'driver_sheet_attach_photo_btn_${bill.id}',
                          ),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: const Color(0xFF1D4ED8),
                            backgroundColor: const Color(0xFFEFF6FF),
                            side: const BorderSide(color: Color(0xFF93C5FD)),
                            minimumSize: const Size.fromHeight(44),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10),
                            ),
                          ),
                          icon: const Icon(
                            Icons.add_a_photo_outlined,
                            size: 18,
                          ),
                          label: const Text(
                            'Upload Signed Bill / Chitti Photo',
                            style: TextStyle(fontWeight: FontWeight.w700),
                          ),
                          onPressed: () async {
                            Navigator.of(sheetCtx).pop();
                            await PendingBillPhotoAttachSheet.show(
                              context,
                              bill: bill,
                            );
                            if (mounted) setState(() {});
                          },
                        ),
                      ],
                    ],
                  ),
                ),
                Container(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
                  decoration: const BoxDecoration(
                    color: Colors.white,
                    border: Border(top: BorderSide(color: Color(0xFFE2E8F0))),
                  ),
                  child: SafeArea(
                    top: false,
                    child: Row(
                      children: [
                        if (isDeliveryFlow) ...[
                          Expanded(
                            child: ElevatedButton.icon(
                              style: ElevatedButton.styleFrom(
                                backgroundColor: const Color(0xFF0F766E),
                                foregroundColor: Colors.white,
                                minimumSize: const Size(0, 46),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 11,
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(10),
                                ),
                              ),
                              icon: const Icon(
                                Icons.task_alt_rounded,
                                size: 17,
                              ),
                              label: const FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(
                                  'Delivered',
                                  maxLines: 1,
                                  style: TextStyle(fontWeight: FontWeight.bold),
                                ),
                              ),
                              onPressed: () {
                                Navigator.of(sheetCtx).pop();
                                _showDeliveredActionSheet(context, bill);
                              },
                            ),
                          ),
                          const SizedBox(width: 8),
                        ],
                        Expanded(
                          child: ElevatedButton.icon(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: const Color(0xFF10B981),
                              foregroundColor: Colors.white,
                              minimumSize: const Size(0, 46),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 11,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(10),
                              ),
                            ),
                            icon: const Icon(Icons.payments_outlined, size: 18),
                            label: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                isDeliveryFlow ? 'Paid' : 'Collect',
                                maxLines: 1,
                                style: const TextStyle(
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                            onPressed: () {
                              Navigator.of(sheetCtx).pop();
                              _showCollectPaymentDialog(
                                context,
                                bill,
                                isDeliveryFlow: isDeliveryFlow,
                              );
                            },
                          ),
                        ),
                        if (isDeliveryFlow) ...[
                          const SizedBox(width: 8),
                          Expanded(
                            child: OutlinedButton.icon(
                              style: OutlinedButton.styleFrom(
                                foregroundColor: const Color(0xFFD97706),
                                side: const BorderSide(
                                  color: Color(0xFFF59E0B),
                                  width: 1.5,
                                ),
                                minimumSize: const Size(0, 46),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 11,
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(10),
                                ),
                              ),
                              icon: const Icon(
                                Icons.schedule_send_outlined,
                                size: 18,
                              ),
                              label: const FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(
                                  'Pending',
                                  maxLines: 1,
                                  style: TextStyle(fontWeight: FontWeight.bold),
                                ),
                              ),
                              onPressed: () {
                                Navigator.of(sheetCtx).pop();
                                _confirmMarkPending(context, bill);
                              },
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }

  Widget _driverBillStatTile(String label, String value, Color valueColor) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            fontSize: 10.5,
            fontWeight: FontWeight.w600,
            color: Color(0xFF64748B),
          ),
        ),
        const SizedBox(height: 2),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(
            value,
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w900,
              color: valueColor,
            ),
          ),
        ),
      ],
    );
  }

  Widget _driverTotalLine(String label, String value, {bool bold = false}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: bold ? 13.5 : 12,
                fontWeight: bold ? FontWeight.w900 : FontWeight.w600,
                color: const Color(0xFF0F172A),
              ),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            value,
            style: TextStyle(
              fontSize: bold ? 14 : 12,
              fontWeight: bold ? FontWeight.w900 : FontWeight.w700,
              color: bold ? const Color(0xFF15803D) : const Color(0xFF0F172A),
            ),
          ),
        ],
      ),
    );
  }
}
