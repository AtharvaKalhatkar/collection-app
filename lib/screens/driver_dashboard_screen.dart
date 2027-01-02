import 'vehicle_team_report_screen.dart';
import 'fuel_upload_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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
import 'multi_bill_payment_screen.dart';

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
        LocationTrackingService().ensureFreshPosition();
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

    final disp = provider.getDispatchForBill(bill.id);
    final pendingIssue =
        disp?.deliveryIssue?.isPending == true ? disp!.deliveryIssue : null;
    final effectiveDue = provider.effectiveDriverBalanceDue(bill);
    final res = await SplitPaymentBottomSheet.show(
      context,
      bill: bill,
      shopDisplayName: provider.formatOutletDisplay(bill.shopName),
      title: title,
      allowZeroCredit: allowZeroCredit,
      prefillFullCash: prefillFullCash,
      showCashCounter: true,
      balanceDueOverride: pendingIssue != null ? effectiveDue : null,
      subtitleNote: pendingIssue != null
          ? 'Driver Issue Adjusted: -${CurrencyFormatter.format(pendingIssue.returnTotal)} • Orig ${CurrencyFormatter.format(bill.totalAmount)} (pending ERP night approval)'
          : null,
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
              'Bill #${bill.billNumber} marked Delivered (Balance Pending: ${CurrencyFormatter.format(effectiveDue)})',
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
        cashReturnedDenominations: res.cashReturnedDenominations,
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
        cashReturnedDenominations: res.cashReturnedDenominations,
        collectorName: currentUser.plainName,
      );
    }

    if (!context.mounted) return;
    final effectiveBillTotal = pendingIssue?.revisedGrandTotal ?? bill.totalAmount;
    final remaining =
        (effectiveDue -
                (res.totalPaid - res.advanceCredited + res.discountAmount)) >
            0
        ? (effectiveDue -
              (res.totalPaid - res.advanceCredited + res.discountAmount))
        : 0.0;
    await PaymentReceiptDialog.show(
      context,
      customerName: provider.formatOutletDisplay(bill.shopName),
      customerMobile: shop.mobileNumber,
      firmName: bill.businessName,
      billNo: bill.billNumber,
      billTotal: effectiveBillTotal,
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
    final todayCollections = provider.getDriverCollections();
    final visibleCollections = provider.getDriverCollections(query: _searchQuery);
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
          if (MediaQuery.sizeOf(context).width >= 540) ...[
            IconButton(
              key: const ValueKey('driver_appbar_multi_pay_btn'),
              tooltip: 'Multi-Bill / Split Pay',
              padding: const EdgeInsets.all(4),
              constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
              visualDensity: VisualDensity.compact,
              icon: const Icon(
                Icons.call_split_rounded,
                size: 20,
                color: Color(0xFF0369A1),
              ),
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => const MultiBillPaymentScreen(),
                ),
              ),
            ),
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
          ],
            PopupMenuButton<String>(
              tooltip: 'More Options',
              icon: const Icon(Icons.more_vert, color: AppTheme.primary),
              onSelected: (val) async {
                if (val == 'multi_pay') {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => const MultiBillPaymentScreen(),
                    ),
                  );
                } else if (val == 'fuel') {
                  Navigator.push(context, MaterialPageRoute(builder: (_) => const FuelUploadScreen()));
                } else if (val == 'submit_report') {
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
                  value: 'multi_pay',
                  child: Row(
                    children: [
                      Icon(
                        Icons.call_split_rounded,
                        size: 18,
                        color: Color(0xFF0369A1),
                      ),
                      SizedBox(width: 8),
                      Text('Multi-Bill / Split Pay'),
                    ],
                  ),
                ),
                PopupMenuItem(value: 'fuel', child: Row(children: [
                  Icon(Icons.local_gas_station_outlined, size: 18, color: AppTheme.primary),
                  SizedBox(width: 8), Text('Fuel entry'),
                ])),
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
                  child: SmoothTabStack(
                    index: _currentTab,
                    builders: [
                      // Tab 0: Delivery Pending Bills + Route Pending
                      (_) => _buildDeliveryBillsTab(
                        deliveryBills,
                        routePendingBills: routePendingBills,
                      ),
                      // Tab 1: Route Outlets & Navigation (click any outlet to see/edit its assigned bills)
                      (_) => _buildOutletsTab(
                        routeShops,
                        deliveryBills,
                        completedTodayBills,
                      ),
                      // Tab 2: Delivery Map (ONLY Driver Assigned Outlets)
                      (_) => _buildDeliveryMapTab(routeShops, deliveryBills, user),
                      // Tab 3: My Collections Today
                      (_) => _buildCollectionsTab(visibleCollections, todayTotal),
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
          onDestinationSelected: (idx) => setState(() {
            _currentTab = idx;
            _searchQuery = '';
            _searchCtrl.clear();
          }),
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
                        final dispatch = provider.getDispatchForBill(bill.id);
                        final pendingIssue =
                            dispatch?.deliveryIssue?.isPending == true
                            ? dispatch!.deliveryIssue
                            : null;
                        final approvedIssue =
                            dispatch?.deliveryIssue?.isApproved == true
                            ? dispatch!.deliveryIssue
                            : null;
                        final effectiveDue = provider.effectiveDriverBalanceDue(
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
                                            if (pendingIssue != null) ...[
                                              const SizedBox(height: 4),
                                              Container(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                      horizontal: 7,
                                                      vertical: 2.5,
                                                    ),
                                                decoration: BoxDecoration(
                                                  color: const Color(
                                                    0xFFFEF3C7,
                                                  ),
                                                  borderRadius:
                                                      BorderRadius.circular(5),
                                                  border: Border.all(
                                                    color: const Color(
                                                      0xFFF59E0B,
                                                    ),
                                                  ),
                                                ),
                                                child: Text(
                                                  'Issue: New ${CurrencyFormatter.format(pendingIssue.revisedGrandTotal)} (-${CurrencyFormatter.format(pendingIssue.returnTotal)})',
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: const TextStyle(
                                                    fontSize: 10.5,
                                                    fontWeight: FontWeight.w800,
                                                    color: Color(0xFF92400E),
                                                  ),
                                                ),
                                              ),
                                            ] else if (approvedIssue != null) ...[
                                              const SizedBox(height: 4),
                                              Container(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                      horizontal: 7,
                                                      vertical: 2.5,
                                                    ),
                                                decoration: BoxDecoration(
                                                  color: const Color(
                                                    0xFFDCFCE7,
                                                  ),
                                                  borderRadius:
                                                      BorderRadius.circular(5),
                                                  border: Border.all(
                                                    color: const Color(
                                                      0xFF86EFAC,
                                                    ),
                                                  ),
                                                ),
                                                child: const Text(
                                                  'ERP Issue Approved',
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: TextStyle(
                                                    fontSize: 10.5,
                                                    fontWeight: FontWeight.w800,
                                                    color: Color(0xFF15803D),
                                                  ),
                                                ),
                                              ),
                                            ],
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
                                              effectiveDue,
                                            ),
                                            style: const TextStyle(
                                              fontSize: 16,
                                              fontWeight: FontWeight.w900,
                                              color: Color(0xFFDC2626),
                                            ),
                                          ),
                                          Text(
                                            pendingIssue != null
                                                ? 'Orig ${CurrencyFormatter.format(bill.totalAmount)}'
                                                : 'Due of ${CurrencyFormatter.format(bill.totalAmount)}',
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

  void _openOutletAssignedBills(
    BuildContext context,
    ShopModel shop,
    List<PendingBillModel> activeBills, {
    List<PendingBillModel> completedTodayBills = const [],
  }) {
    final provider = context.read<CollectionProvider>();
    var shopBills = activeBills.where((b) => b.shopId == shop.id).toList();
    if (shopBills.isEmpty) {
      shopBills = completedTodayBills
          .where((b) => b.shopId == shop.id)
          .toList();
    }
    if (shopBills.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'No assigned bills for ${provider.formatOutletDisplay(shop.name)}.',
          ),
        ),
      );
      return;
    }
    if (shopBills.length == 1) {
      _showDriverBillDetailSheet(context, shopBills.first);
      return;
    }
    final outletTitle = provider.formatOutletDisplay(shop.name);
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetCtx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          outletTitle,
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                        Text(
                          '${shopBills.length} Assigned Bills • Tap a bill to view / edit items',
                          style: const TextStyle(
                            fontSize: 12,
                            color: Color(0xFF64748B),
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (shopBills.length > 1)
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: OutlinedButton.icon(
                        key: const ValueKey('driver_outlet_multi_bill_pay_btn'),
                        style: OutlinedButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 6,
                          ),
                        ),
                        icon: const Icon(Icons.call_split_rounded, size: 16),
                        label: const Text(
                          'Multi-Bill Pay',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        onPressed: () {
                          Navigator.of(sheetCtx).pop();
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => MultiBillPaymentScreen(
                                initialShopId: shop.id,
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.of(sheetCtx).pop(),
                  ),
                ],
              ),
              const Divider(height: 16),
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.sizeOf(sheetCtx).height * 0.55,
                ),
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: shopBills.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (_, idx) {
                    final bill = shopBills[idx];
                    final disp = provider.getDispatchForBill(bill.id);
                    final pendingIssue = disp?.deliveryIssue?.isPending == true
                        ? disp!.deliveryIssue
                        : null;
                    final due = provider.effectiveDriverBalanceDue(bill);
                    final sb = provider.getSalesBillForPendingBill(bill);
                    return InkWell(
                      key: ValueKey('outlet_picker_bill_${bill.id}'),
                      borderRadius: BorderRadius.circular(10),
                      onTap: () {
                        Navigator.of(sheetCtx).pop();
                        _showDriverBillDetailSheet(context, bill);
                      },
                      child: Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF8FAFC),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: pendingIssue != null
                                ? const Color(0xFFF59E0B)
                                : const Color(0xFFE2E8F0),
                          ),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Bill #${bill.billNumber} • ${bill.businessName}',
                                    style: const TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    '${DateFormat('dd MMM yyyy').format(bill.invoiceDate)}${sb != null ? " • ${sb.items.length} items (${sb.totalUnits} UT)" : ""}',
                                    style: const TextStyle(
                                      fontSize: 11.5,
                                      color: Color(0xFF64748B),
                                    ),
                                  ),
                                  if (pendingIssue != null) ...[
                                    const SizedBox(height: 4),
                                    Text(
                                      'Issue Reported • Revised ${CurrencyFormatter.format(pendingIssue.revisedGrandTotal)} (-${CurrencyFormatter.format(pendingIssue.returnTotal)})',
                                      style: const TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w800,
                                        color: Color(0xFFB45309),
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                Text(
                                  CurrencyFormatter.format(due),
                                  style: const TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w900,
                                    color: Color(0xFFDC2626),
                                  ),
                                ),
                                const Icon(
                                  Icons.chevron_right_rounded,
                                  size: 18,
                                  color: Color(0xFF64748B),
                                ),
                              ],
                            ),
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
      ),
    );
  }

  Widget _buildOutletsTab(
    List<ShopModel> shops,
    List<PendingBillModel> deliveryBills,
    List<PendingBillModel> completedTodayBills,
  ) {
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
        var shopBills = deliveryBills
            .where((b) => b.shopId == shop.id)
            .toList();
        if (shopBills.isEmpty) {
          shopBills = completedTodayBills
              .where((b) => b.shopId == shop.id)
              .toList();
        }
        final outletDue = shopBills.fold<double>(
          0.0,
          (s, b) => s + provider.effectiveDriverBalanceDue(b),
        );
        final hasPendingIssue = shopBills.any(
          (b) => provider.getDispatchForBill(b.id)?.hasPendingIssue == true,
        );

        return Card(
          elevation: 0,
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: BorderSide(
              color: hasPendingIssue
                  ? const Color(0xFFF59E0B)
                  : Colors.blueGrey.shade200,
            ),
          ),
          child: InkWell(
            key: ValueKey('driver_outlet_card_${shop.id}'),
            onTap: () => _openOutletAssignedBills(
              context,
              shop,
              deliveryBills,
              completedTodayBills: completedTodayBills,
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
                            if (shopBills.isNotEmpty) ...[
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
                                      color: const Color(0xFFEFF6FF),
                                      borderRadius: BorderRadius.circular(6),
                                      border: Border.all(
                                        color: const Color(0xFFBFDBFE),
                                      ),
                                    ),
                                    child: Text(
                                      '${shopBills.length} ${shopBills.length == 1 ? "Bill" : "Bills"} • Due ${CurrencyFormatter.format(outletDue)} • Tap to view/edit',
                                      style: const TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w700,
                                        color: Color(0xFF1D4ED8),
                                      ),
                                    ),
                                  ),
                                  if (hasPendingIssue)
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 7,
                                        vertical: 3,
                                      ),
                                      decoration: BoxDecoration(
                                        color: const Color(0xFFFEF3C7),
                                        borderRadius: BorderRadius.circular(6),
                                        border: Border.all(
                                          color: const Color(0xFFF59E0B),
                                        ),
                                      ),
                                      child: const Text(
                                        'Issue Reported',
                                        style: TextStyle(
                                          fontSize: 10.5,
                                          fontWeight: FontWeight.w800,
                                          color: Color(0xFF92400E),
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (shopBills.isNotEmpty)
                        ElevatedButton.icon(
                          key: ValueKey('driver_outlet_view_bills_${shop.id}'),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFF0F766E),
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 11,
                              vertical: 9,
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(8),
                            ),
                          ),
                          icon: const Icon(Icons.receipt_long_rounded, size: 16),
                          label: Text(
                            shopBills.length == 1
                                ? 'View / Edit Bill'
                                : 'Bills (${shopBills.length})',
                            style: const TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 12.5,
                            ),
                          ),
                          onPressed: () => _openOutletAssignedBills(
                            context,
                            shop,
                            deliveryBills,
                            completedTodayBills: completedTodayBills,
                          ),
                        ),
                      if (shopBills.length > 1)
                        OutlinedButton.icon(
                          key: ValueKey('driver_outlet_multi_pay_${shop.id}'),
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
                            Icons.call_split_rounded,
                            size: 16,
                            color: Color(0xFF0369A1),
                          ),
                          label: const Text(
                            'Multi-Pay',
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 12.5,
                              color: Color(0xFF0369A1),
                            ),
                          ),
                          onPressed: () => Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => MultiBillPaymentScreen(
                                initialShopId: shop.id,
                              ),
                            ),
                          ),
                        ),
                      ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF0284C7),
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 9,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8),
                          ),
                        ),
                        icon: const Icon(Icons.navigation_rounded, size: 17),
                        label: const Text(
                          'Navigate',
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 12.5,
                          ),
                        ),
                        onPressed: () => _openGoogleMaps(shop),
                      ),
                      if (shop.mobileNumber.isNotEmpty)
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
          ),
        );
      },
    );
  }

  void _openSubmitReportScreen(BuildContext context, UserModel user) {
    final provider = context.read<CollectionProvider>();
    final reportDate = provider.driverReportDate(user);
    if (provider.vehicleAssignments(reportDate, driverId: user.id).isNotEmpty ||
        provider.vehicleNumbersForDate(reportDate, collectorId: user.id).isNotEmpty) {
      Navigator.push(context, MaterialPageRoute(builder: (_) => VehicleTeamReportScreen(initialDate: reportDate)));
      return;
    }
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => CashHandoverScreen(
          initialDate: reportDate,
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
    final reportDate = provider.driverReportDate(user);
    final existing = provider.getLatestReportForStaff(
      reportDate,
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
              : DateUtils.isSameDay(reportDate, DateTime.now())
              ? 'Submit Report (${CurrencyFormatter.format(total)})'
              : 'Submit Report • ${DateFormat('dd MMM').format(reportDate)}',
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
              Text(
                _searchQuery.trim().isNotEmpty
                    ? 'No matching collections'
                    : 'No Collections Recorded Today',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 6),
              Text(
                _searchQuery.trim().isNotEmpty
                    ? 'Clear the search to see all your collections today.'
                    : 'Tap Paid or Collect on a bill and save the payment to record a receipt.',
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

    final allToday = provider.getDriverCollections();
    final cash = allToday
        .where((c) => c.paymentMode == PaymentMode.cash)
        .fold(0.0, (s, c) => s + c.collectedAmount);
    final upi = allToday
        .where((c) => c.paymentMode == PaymentMode.upi)
        .fold(0.0, (s, c) => s + c.collectedAmount);
    final bank = allToday
        .where((c) => c.paymentMode == PaymentMode.netBanking)
        .fold(0.0, (s, c) => s + c.collectedAmount);
    final cheque = allToday
        .where((c) => c.paymentMode == PaymentMode.cheque)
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
                        if (bank > 0.005)
                          Text(
                            'Bank: ${CurrencyFormatter.format(bank)}',
                            style: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                              color: Color(0xFF4338CA),
                            ),
                          ),
                        if (cheque > 0.005)
                          Text(
                            'Cheque: ${CurrencyFormatter.format(cheque)}',
                            style: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                              color: Color(0xFFB45309),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                key: const ValueKey('driver_collections_multi_pay_btn'),
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => const MultiBillPaymentScreen(),
                  ),
                ),
                icon: const Icon(Icons.call_split_rounded, size: 17),
                label: const Text(
                  'Multi-Bill / Split Pay (Cash + UPI / Bank / Cheque)',
                  style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5),
                ),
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
                                onPressed: () => _openOutletAssignedBills(
                                  context,
                                  _selectedMapShop!,
                                  deliveryBills,
                                ),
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
  /// (items, quantities, rates, GST, totals, photo + driver item cancel / qty
  /// modification with live recalculated payable amount for the owner).
  void _showDriverBillDetailSheet(
    BuildContext context,
    PendingBillModel bill, {
    bool isDeliveryFlow = true,
  }) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetCtx) => _DriverBillDetailSheet(
        billId: bill.id,
        initialBill: bill,
        isDeliveryFlow: isDeliveryFlow,
        collectPhotos: (p, b) => _collectPhotosForDriverBill(p, b),
        buildPhotoWidget: (raw) =>
            _buildDriverPhotoWidget(raw, fit: BoxFit.contain),
        onOpenPhotoViewer: (photos, b, outletName, initialIndex) =>
            _openDriverPhotoViewer(
              context,
              photos,
              bill: b,
              outletName: outletName,
              initialIndex: initialIndex,
            ),
        onCallPhone: _callPhone,
        onDelivered: (b) => _showDeliveredActionSheet(context, b),
        onCollectPayment: (b) =>
            _showCollectPaymentDialog(context, b, isDeliveryFlow: isDeliveryFlow),
        onMarkPending: (b) => _confirmMarkPending(context, b),
        onPhotoUpdated: () {
          if (mounted) setState(() {});
        },
      ),
    );
  }
}

class _DriverBillDetailSheet extends StatefulWidget {
  final String billId;
  final PendingBillModel initialBill;
  final bool isDeliveryFlow;
  final List<String> Function(CollectionProvider, PendingBillModel)
  collectPhotos;
  final Widget Function(String raw) buildPhotoWidget;
  final void Function(
    List<String> photos,
    PendingBillModel bill,
    String outletName,
    int initialIndex,
  )
  onOpenPhotoViewer;
  final void Function(String phone) onCallPhone;
  final void Function(PendingBillModel bill) onDelivered;
  final void Function(PendingBillModel bill) onCollectPayment;
  final void Function(PendingBillModel bill) onMarkPending;
  final VoidCallback onPhotoUpdated;

  const _DriverBillDetailSheet({
    required this.billId,
    required this.initialBill,
    required this.isDeliveryFlow,
    required this.collectPhotos,
    required this.buildPhotoWidget,
    required this.onOpenPhotoViewer,
    required this.onCallPhone,
    required this.onDelivered,
    required this.onCollectPayment,
    required this.onMarkPending,
    required this.onPhotoUpdated,
  });

  @override
  State<_DriverBillDetailSheet> createState() => _DriverBillDetailSheetState();
}

class _DriverBillDetailSheetState extends State<_DriverBillDetailSheet> {
  bool _editingItems = false;
  bool _savingIssue = false;
  final Map<int, int> _revisedUnitsByIndex = {};
  final Map<int, TextEditingController> _caseCtrls = {};
  final Map<int, TextEditingController> _unitCtrls = {};
  final TextEditingController _issueNoteCtrl = TextEditingController();

  void _disposeQtyControllers() {
    for (final c in _caseCtrls.values) {
      c.dispose();
    }
    for (final c in _unitCtrls.values) {
      c.dispose();
    }
    _caseCtrls.clear();
    _unitCtrls.clear();
  }

  @override
  void dispose() {
    _disposeQtyControllers();
    _issueNoteCtrl.dispose();
    super.dispose();
  }

  void _beginEditingItems(
    SalesBillModel salesBill,
    DeliveryIssueModel? existingIssue,
  ) {
    _revisedUnitsByIndex.clear();
    _disposeQtyControllers();
    final changeMap = (existingIssue != null && existingIssue.isPending)
        ? {for (final c in existingIssue.items) c.lineIndex: c}
        : const <int, DeliveryIssueItemChange>{};
    for (var i = 0; i < salesBill.items.length; i++) {
      final orig = salesBill.items[i];
      final upc = orig.safeUnitsPerCase;
      final existingChange = changeMap[i];
      final startUnits =
          (existingChange != null &&
              existingChange.productId == orig.productId)
          ? existingChange.revisedTotalUnits.clamp(0, orig.totalUnits)
          : orig.totalUnits;
      _revisedUnitsByIndex[i] = startUnits;
      _caseCtrls[i] = TextEditingController(text: '${startUnits ~/ upc}');
      _unitCtrls[i] = TextEditingController(text: '${startUnits % upc}');
    }
    _issueNoteCtrl.text =
        (existingIssue != null && existingIssue.isPending)
            ? (existingIssue.driverNote ?? '')
            : '';
    setState(() => _editingItems = true);
  }

  void _applyQtyControllers(
    int i,
    ErpBillLineItem orig, {
    bool isUnitField = false,
  }) {
    final upc = orig.safeUnitsPerCase;
    final origTotal = orig.totalUnits;
    final c = upc > 1
        ? (int.tryParse(_caseCtrls[i]?.text.trim() ?? '') ?? 0)
        : 0;
    final u = int.tryParse(_unitCtrls[i]?.text.trim() ?? '') ?? 0;
    var effectiveTotal = (c * upc) + u;
    if (isUnitField &&
        upc > 1 &&
        c == orig.cases &&
        u > orig.units &&
        u <= origTotal &&
        effectiveTotal > origTotal) {
      // Allow typing total loose Pcs directly (e.g. 41 out of 1C = 51 Pcs)
      // without manually zeroing Case first.
      _caseCtrls[i]?.text = '0';
      _caseCtrls[i]?.selection = const TextSelection.collapsed(offset: 1);
      effectiveTotal = u;
    } else if (effectiveTotal > origTotal) {
      final clampedCases = upc > 1 ? (origTotal ~/ upc) : 0;
      final clampedUnits = upc > 1 ? (origTotal % upc) : origTotal;
      if (upc > 1) {
        _caseCtrls[i]?.text = '$clampedCases';
        _caseCtrls[i]?.selection = TextSelection.collapsed(
          offset: '$clampedCases'.length,
        );
      }
      _unitCtrls[i]?.text = '$clampedUnits';
      _unitCtrls[i]?.selection = TextSelection.collapsed(
        offset: '$clampedUnits'.length,
      );
      effectiveTotal = origTotal;
    }
    setState(() => _revisedUnitsByIndex[i] = effectiveTotal.clamp(0, origTotal));
  }

  void _setLineQtyImmediate(int i, ErpBillLineItem orig, int totalUnits) {
    final upc = orig.safeUnitsPerCase;
    final clamped = totalUnits.clamp(0, orig.totalUnits);
    _caseCtrls[i]?.text = '${clamped ~/ upc}';
    _unitCtrls[i]?.text = '${clamped % upc}';
    setState(() => _revisedUnitsByIndex[i] = clamped);
  }

  Future<void> _saveIssue({
    required PendingBillModel currentBill,
    required SalesBillModel salesBill,
    required DeliveryDispatchModel? dispatch,
    required DeliveryIssueModel previewIssue,
  }) async {
    final provider = context.read<CollectionProvider>();
    final driver = context.read<AuthProvider>().currentUser;
    if (driver == null) return;

    setState(() => _savingIssue = true);
    try {
      if (!previewIssue.hasAnyChange) {
        if (dispatch?.deliveryIssue?.isPending == true) {
          await provider.clearDeliveryIssue(currentBill.id);
          if (mounted) {
            setState(() => _editingItems = false);
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text('Restored original items; pending issue cleared.'),
              ),
            );
          }
        } else if (mounted) {
          setState(() => _editingItems = false);
        }
        return;
      }

      final saved = await provider.submitDeliveryIssue(
        bill: currentBill,
        driver: driver,
        revisedTotalUnitsByLineIndex: Map<int, int>.from(
          _revisedUnitsByIndex,
        ),
        note: _issueNoteCtrl.text,
      );
      if (!mounted) return;
      setState(() => _editingItems = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: const Color(0xFFB45309),
          content: Text(
            'Issue saved! Tell Owner: ${CurrencyFormatter.format(saved.revisedGrandTotal)} (Return -${CurrencyFormatter.format(saved.returnTotal)} sent to ERP Delivery Process -> Issues)',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: const Color(0xFFDC2626),
          content: Text(e.toString().replaceFirst('Bad state: ', '')),
        ),
      );
    } finally {
      if (mounted) setState(() => _savingIssue = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<CollectionProvider>();
    final driver = context.read<AuthProvider>().currentUser;
    final bill = provider.getPendingBillById(widget.billId) ?? widget.initialBill;
    final salesBill = provider.getSalesBillForPendingBill(bill);
    final dispatch = provider.getDispatchForBill(bill.id);
    final savedIssue = dispatch?.deliveryIssue;
    final pendingIssue =
        (savedIssue != null && savedIssue.isPending) ? savedIssue : null;
    final effectiveDue = provider.effectiveDriverBalanceDue(bill);
    final billPhotos = widget.collectPhotos(provider, bill);
    final shop = provider.getShopById(bill.shopId);
    final outletName = provider.formatOutletDisplay(bill.shopName);
    final dateStr = DateFormat('dd MMM yyyy').format(bill.invoiceDate);

    final bool canEditItems =
        dispatch != null &&
        salesBill != null &&
        salesBill.items.isNotEmpty &&
        salesBill.status.trim().toLowerCase() != 'cancelled' &&
        savedIssue?.isApproved != true;

    final DeliveryIssueModel? activePreviewIssue =
        (_editingItems && salesBill != null && salesBill.items.isNotEmpty)
            ? DeliveryIssueCalculator.buildIssue(
                salesBill: salesBill,
                revisedTotalUnitsByLineIndex: _revisedUnitsByIndex,
                reportedById: driver?.id ?? '',
                reportedBy: driver?.plainName ?? 'Driver',
                vehicleNo: dispatch?.vehicleNo ?? '',
                driverNote: _issueNoteCtrl.text,
              )
            : pendingIssue;

    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.88,
        child: Column(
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
                      onPressed: () => widget.onCallPhone(shop.mobileNumber),
                    ),
                  IconButton(
                    tooltip: 'Close',
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: ListView(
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
                            activePreviewIssue != null &&
                                    activePreviewIssue.hasAnyChange
                                ? 'New Total'
                                : 'Bill Total',
                            CurrencyFormatter.format(
                              activePreviewIssue != null &&
                                      activePreviewIssue.hasAnyChange
                                  ? activePreviewIssue.revisedGrandTotal
                                  : bill.totalAmount,
                            ),
                            activePreviewIssue != null &&
                                    activePreviewIssue.hasAnyChange
                                ? const Color(0xFFB45309)
                                : const Color(0xFF0F172A),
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
                            CurrencyFormatter.format(
                              _editingItems &&
                                      activePreviewIssue != null &&
                                      activePreviewIssue.hasAnyChange
                                  ? (activePreviewIssue.revisedGrandTotal -
                                            bill.creditAdjustment -
                                            bill.advanceAdjustment -
                                            bill.collectedAmount -
                                            bill.discountAdjustment)
                                        .clamp(0.0, double.infinity)
                                  : effectiveDue,
                            ),
                            effectiveDue > 0
                                ? const Color(0xFFDC2626)
                                : const Color(0xFF15803D),
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (savedIssue != null && !_editingItems) ...[
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: savedIssue.isApproved
                            ? const Color(0xFFF0FDF4)
                            : savedIssue.isRejected
                            ? const Color(0xFFFEF2F2)
                            : const Color(0xFFFFFBEB),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: savedIssue.isApproved
                              ? const Color(0xFF86EFAC)
                              : savedIssue.isRejected
                              ? const Color(0xFFFCA5A5)
                              : const Color(0xFFFCD34D),
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Icon(
                                savedIssue.isApproved
                                    ? Icons.verified_rounded
                                    : savedIssue.isRejected
                                    ? Icons.cancel_outlined
                                    : Icons.pending_actions_rounded,
                                size: 17,
                                color: savedIssue.isApproved
                                    ? const Color(0xFF15803D)
                                    : savedIssue.isRejected
                                    ? const Color(0xFFDC2626)
                                    : const Color(0xFFB45309),
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  savedIssue.isApproved
                                      ? 'Issue Approved (${savedIssue.approvedBy ?? "Office"}) • Stock Reverted'
                                      : savedIssue.isRejected
                                      ? 'Issue Rejected (${savedIssue.approvedBy ?? "Office"})'
                                      : 'Issue Reported • Tell Owner: ${CurrencyFormatter.format(savedIssue.revisedGrandTotal)}',
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w800,
                                    color: savedIssue.isApproved
                                        ? const Color(0xFF15803D)
                                        : savedIssue.isRejected
                                        ? const Color(0xFFB91C1C)
                                        : const Color(0xFF92400E),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'Orig ${CurrencyFormatter.format(savedIssue.originalGrandTotal)} • Return -${CurrencyFormatter.format(savedIssue.returnTotal)} (${savedIssue.changedItems.length} item(s), ${savedIssue.totalReturnedUnits} ${savedIssue.totalReturnedUnits == 1 ? "unit" : "units"})',
                            style: const TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                              color: Color(0xFF334155),
                            ),
                          ),
                          if (savedIssue.driverNote != null &&
                              savedIssue.driverNote!.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(top: 3),
                              child: Text(
                                'Note: ${savedIssue.driverNote}',
                                style: const TextStyle(
                                  fontSize: 11,
                                  color: Color(0xFF475569),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 14),
                  if (salesBill != null && salesBill.items.isNotEmpty) ...[
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Items (${salesBill.items.length} SKUs • ${salesBill.totalUnits} UT)',
                            style: const TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF0F172A),
                            ),
                          ),
                        ),
                        if (canEditItems && !_editingItems)
                          OutlinedButton.icon(
                            key: ValueKey('driver_edit_items_btn_${bill.id}'),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: const Color(0xFFB45309),
                              backgroundColor: const Color(0xFFFFFBEB),
                              side: const BorderSide(color: Color(0xFFF59E0B)),
                              visualDensity: VisualDensity.compact,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 6,
                              ),
                            ),
                            icon: const Icon(
                              Icons.edit_note_rounded,
                              size: 16,
                            ),
                            label: Text(
                              pendingIssue != null
                                  ? 'Edit Issue'
                                  : 'Cancel / Edit Qty',
                              style: const TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            onPressed: () =>
                                _beginEditingItems(salesBill, savedIssue),
                          ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    if (_editingItems && activePreviewIssue != null)
                      _buildEditableItemsSection(
                        bill: bill,
                        salesBill: salesBill,
                        dispatch: dispatch,
                        previewIssue: activePreviewIssue,
                      )
                    else
                      _buildReadOnlyItemsTable(salesBill, pendingIssue),
                    const SizedBox(height: 12),
                    if (!_editingItems) ...[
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
                              CurrencyFormatter.format(
                                pendingIssue?.revisedSubtotal ??
                                    salesBill.subtotal,
                              ),
                            ),
                            _driverTotalLine(
                              'CGST + SGST',
                              CurrencyFormatter.format(
                                pendingIssue?.revisedTotalGst ??
                                    salesBill.totalGst,
                              ),
                            ),
                            if ((pendingIssue?.revisedRoundOff ??
                                        salesBill.roundOff)
                                    .abs() >
                                0.001)
                              _driverTotalLine(
                                'Round Off',
                                (pendingIssue?.revisedRoundOff ??
                                        salesBill.roundOff)
                                    .toStringAsFixed(2),
                              ),
                            const Divider(height: 12),
                            _driverTotalLine(
                              pendingIssue != null
                                  ? 'Revised Grand Total (Tell Owner)'
                                  : 'Grand Total',
                              CurrencyFormatter.format(
                                pendingIssue?.revisedGrandTotal ??
                                    salesBill.grandTotal,
                              ),
                              bold: true,
                            ),
                          ],
                        ),
                      ),
                    ],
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
                            border: Border.all(color: const Color(0xFFBFDBFE)),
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
                            Navigator.of(context).pop();
                            await PendingBillPhotoAttachSheet.show(
                              context,
                              bill: bill,
                            );
                            widget.onPhotoUpdated();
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
                          onTap: () => widget.onOpenPhotoViewer(
                            billPhotos,
                            bill,
                            outletName,
                            i,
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
                                  child: widget.buildPhotoWidget(billPhotos[i]),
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
                                    color: Colors.black.withValues(alpha: 0.72),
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
                      key: ValueKey('driver_sheet_attach_photo_btn_${bill.id}'),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: const Color(0xFF1D4ED8),
                        backgroundColor: const Color(0xFFEFF6FF),
                        side: const BorderSide(color: Color(0xFF93C5FD)),
                        minimumSize: const Size.fromHeight(44),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                      icon: const Icon(Icons.add_a_photo_outlined, size: 18),
                      label: const Text(
                        'Upload Signed Bill / Chitti Photo',
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                      onPressed: () async {
                        Navigator.of(context).pop();
                        await PendingBillPhotoAttachSheet.show(
                          context,
                          bill: bill,
                        );
                        widget.onPhotoUpdated();
                      },
                    ),
                  ],
                ],
              ),
            ),
            if (!_editingItems)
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
                      if (widget.isDeliveryFlow) ...[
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
                            icon: const Icon(Icons.task_alt_rounded, size: 17),
                            label: const FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                'Delivered',
                                maxLines: 1,
                                style: TextStyle(fontWeight: FontWeight.bold),
                              ),
                            ),
                            onPressed: () {
                              Navigator.of(context).pop();
                              widget.onDelivered(bill);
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
                              widget.isDeliveryFlow ? 'Paid' : 'Collect',
                              maxLines: 1,
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                          onPressed: () {
                            Navigator.of(context).pop();
                            widget.onCollectPayment(bill);
                          },
                        ),
                      ),
                      if (widget.isDeliveryFlow) ...[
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
                              Navigator.of(context).pop();
                              widget.onMarkPending(bill);
                            },
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildReadOnlyItemsTable(
    SalesBillModel salesBill,
    DeliveryIssueModel? pendingIssue,
  ) {
    final changeByIdx = pendingIssue != null
        ? {for (final c in pendingIssue.items) c.lineIndex: c}
        : const <int, DeliveryIssueItemChange>{};
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          Container(
            color: const Color(0xFFF1F5F9),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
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
            Builder(
              builder: (_) {
                final it = salesBill.items[i];
                final ch = changeByIdx[i];
                final hasChange = ch != null && ch.hasChange;
                final isCancelled = ch?.isCancelled == true;
                return Container(
                  decoration: BoxDecoration(
                    color: isCancelled
                        ? const Color(0xFFFEF2F2)
                        : hasChange
                        ? const Color(0xFFFFFBEB)
                        : Colors.white,
                    border: const Border(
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
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '${i + 1}. ${it.displayName}${it.isSchemeFree ? " (FREE)" : ""}',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                decoration: isCancelled
                                    ? TextDecoration.lineThrough
                                    : null,
                                color: isCancelled
                                    ? const Color(0xFF991B1B)
                                    : const Color(0xFF0F172A),
                              ),
                            ),
                            if (it.gstPercent > 0 || it.discountPercent > 0)
                              Text(
                                'GST ${it.gstPercent.toInt()}%${it.discountPercent > 0 ? " • Disc ${OrderItem.formatDiscountPercent(it.discountPercent)}" : ""}',
                                style: const TextStyle(
                                  fontSize: 10.5,
                                  color: Color(0xFF64748B),
                                ),
                              ),
                            if (hasChange)
                              Text(
                                isCancelled
                                    ? 'CANCELLED • Return ${ch.returnedUnits} ${it.unit}'
                                    : 'New Qty • Return ${ch.returnedUnits} ${it.unit}',
                                style: TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w800,
                                  color: isCancelled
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
                          hasChange
                              ? '${ch.revisedCases}C ${ch.revisedUnits}U\n(of ${it.cases}C ${it.units}U)'
                              : '${it.cases}C ${it.units}U\n(${it.totalUnits} ${it.unit})',
                          textAlign: TextAlign.right,
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: hasChange
                                ? const Color(0xFFB45309)
                                : const Color(0xFF0F172A),
                          ),
                        ),
                      ),
                      Expanded(
                        flex: 2,
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerRight,
                          child: Text(
                            '₹${it.rate.toStringAsFixed(2)}',
                            style: const TextStyle(fontSize: 11.5),
                          ),
                        ),
                      ),
                      Expanded(
                        flex: 3,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            if (hasChange)
                              Text(
                                CurrencyFormatter.format(it.lineTotal),
                                style: const TextStyle(
                                  fontSize: 10,
                                  decoration: TextDecoration.lineThrough,
                                  color: Color(0xFF64748B),
                                ),
                              ),
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerRight,
                              child: Text(
                                CurrencyFormatter.format(
                                  hasChange ? ch.revisedLineTotal : it.lineTotal,
                                ),
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w800,
                                  color: isCancelled
                                      ? const Color(0xFFDC2626)
                                      : const Color(0xFF0F172A),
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
        ],
      ),
    );
  }

  Widget _buildEditableItemsSection({
    required PendingBillModel bill,
    required SalesBillModel salesBill,
    required DeliveryDispatchModel? dispatch,
    required DeliveryIssueModel previewIssue,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (int i = 0; i < salesBill.items.length; i++)
          Builder(
            builder: (_) {
              final orig = salesBill.items[i];
              final upc = orig.safeUnitsPerCase;
              final origTotal = orig.totalUnits;
              final revTotal =
                  (_revisedUnitsByIndex[i] ?? origTotal).clamp(0, origTotal);
              final change = previewIssue.items.firstWhere(
                (c) => c.lineIndex == i,
              );
              final isChanged = change.hasChange;
              final isCancelled = change.isCancelled;
              final caseCtrl = _caseCtrls[i]!;
              final unitCtrl = _unitCtrls[i]!;

              return Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: isCancelled
                      ? const Color(0xFFFEF2F2)
                      : isChanged
                      ? const Color(0xFFFFFBEB)
                      : const Color(0xFFF8FAFC),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: isCancelled
                        ? const Color(0xFFFCA5A5)
                        : isChanged
                        ? const Color(0xFFFCD34D)
                        : const Color(0xFFE2E8F0),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '${i + 1}. ${orig.displayName}${orig.isSchemeFree ? " (FREE)" : ""}',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w800,
                                  decoration: isCancelled
                                      ? TextDecoration.lineThrough
                                      : null,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                upc > 1
                                    ? 'Billed: ${orig.cases} Case, ${orig.units} Pcs ($origTotal total)'
                                    : 'Billed: $origTotal ${orig.unit} • ₹${orig.rate.toStringAsFixed(2)}',
                                style: const TextStyle(
                                  fontSize: 11,
                                  color: Color(0xFF475569),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            if (isChanged)
                              Text(
                                CurrencyFormatter.format(orig.lineTotal),
                                style: const TextStyle(
                                  fontSize: 10.5,
                                  decoration: TextDecoration.lineThrough,
                                  color: Color(0xFF64748B),
                                ),
                              ),
                            Text(
                              isCancelled
                                  ? 'CANCELLED'
                                  : CurrencyFormatter.format(
                                      change.revisedLineTotal,
                                    ),
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w900,
                                color: isCancelled
                                    ? const Color(0xFFDC2626)
                                    : const Color(0xFF15803D),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Delivered Qty:',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: AppTheme.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        if (upc > 1) ...[
                          Expanded(
                            child: _qtyInputBox(
                              key: ValueKey('driver_item_case_field_$i'),
                              controller: caseCtrl,
                              label: 'Case',
                              onChanged: (_) => _applyQtyControllers(i, orig),
                            ),
                          ),
                          const SizedBox(width: 8),
                        ],
                        Expanded(
                          child: _qtyInputBox(
                            key: ValueKey('driver_item_unit_field_$i'),
                            controller: unitCtrl,
                            label: upc > 1 ? 'Pcs' : 'Qty (${orig.unit})',
                            onChanged: (_) => _applyQtyControllers(
                              i,
                              orig,
                              isUnitField: true,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        if (revTotal > 0)
                          OutlinedButton.icon(
                            key: ValueKey('driver_item_cancel_$i'),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: const Color(0xFFDC2626),
                              backgroundColor: Colors.white,
                              side: const BorderSide(
                                color: Color(0xFFFCA5A5),
                              ),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 10,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(8),
                              ),
                            ),
                            icon: const Icon(Icons.close_rounded, size: 15),
                            label: const Text(
                              'Cancel',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            onPressed: () =>
                                _setLineQtyImmediate(i, orig, 0),
                          )
                        else
                          OutlinedButton.icon(
                            key: ValueKey('driver_item_restore_$i'),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: const Color(0xFF0369A1),
                              backgroundColor: Colors.white,
                              side: const BorderSide(
                                color: Color(0xFF93C5FD),
                              ),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 10,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(8),
                              ),
                            ),
                            icon: const Icon(Icons.undo_rounded, size: 15),
                            label: const Text(
                              'Undo',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            onPressed: () =>
                                _setLineQtyImmediate(i, orig, origTotal),
                          ),
                      ],
                    ),
                    if (isChanged) ...[
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              'Return: ${change.returnedUnits} ${orig.unit} (-${CurrencyFormatter.format(change.returnedLineTotal)})',
                              style: const TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w800,
                                color: Color(0xFFB45309),
                              ),
                            ),
                          ),
                          if (revTotal > 0)
                            TextButton(
                              key: ValueKey('driver_item_restore_$i'),
                              style: TextButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                ),
                                minimumSize: Size.zero,
                              ),
                              onPressed: () =>
                                  _setLineQtyImmediate(i, orig, origTotal),
                              child: const Text(
                                'Reset',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ],
                  ],
                ),
              );
            },
          ),
        const SizedBox(height: 6),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: const Color(0xFFF0FDF4),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: const Color(0xFF86EFAC)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _driverTotalLine(
                'Original Bill Total',
                CurrencyFormatter.format(previewIssue.originalGrandTotal),
              ),
              _driverTotalLine(
                'Return / Cancelled (${previewIssue.totalReturnedUnits} Pcs)',
                '-${CurrencyFormatter.format(previewIssue.returnTotal)}',
              ),
              const Divider(height: 12),
              _driverTotalLine(
                'Correct Amt to Tell Owner',
                CurrencyFormatter.format(previewIssue.revisedGrandTotal),
                bold: true,
              ),
              const SizedBox(height: 8),
              TextField(
                key: const ValueKey('driver_issue_note_field'),
                controller: _issueNoteCtrl,
                decoration: const InputDecoration(
                  labelText: 'Reason / Note for Office',
                  hintText: 'e.g. Owner cancelled / damaged pcs returned in van',
                  filled: true,
                  fillColor: Colors.white,
                  isDense: true,
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: _savingIssue
                          ? null
                          : () => setState(() => _editingItems = false),
                      child: const Text('Cancel'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    flex: 2,
                    child: ElevatedButton.icon(
                      key: const ValueKey('driver_save_issue_btn'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFFB45309),
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 11),
                      ),
                      icon: const Icon(Icons.save_outlined, size: 17),
                      label: Text(
                        _savingIssue ? 'Saving...' : 'Save Issue',
                        style: const TextStyle(fontWeight: FontWeight.w800),
                      ),
                      onPressed: _savingIssue
                          ? null
                          : () => _saveIssue(
                              currentBill: bill,
                              salesBill: salesBill,
                              dispatch: dispatch,
                              previewIssue: previewIssue,
                            ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _qtyInputBox({
    required Key key,
    required TextEditingController controller,
    required String label,
    required ValueChanged<String> onChanged,
  }) => TextField(
    key: key,
    controller: controller,
    keyboardType: TextInputType.number,
    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
    textAlign: TextAlign.center,
    style: const TextStyle(
      fontSize: 14,
      fontWeight: FontWeight.w800,
      color: Color(0xFF0F172A),
    ),
    decoration: InputDecoration(
      labelText: label,
      labelStyle: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700),
      filled: true,
      fillColor: Colors.white,
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 9),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
    ),
    onTap: () {
      controller.selection = TextSelection(
        baseOffset: 0,
        extentOffset: controller.text.length,
      );
    },
    onChanged: onChanged,
  );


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
