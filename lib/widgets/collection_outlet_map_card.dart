import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart' as ll;
import 'package:url_launcher/url_launcher.dart';

import '../models/pending_bill_model.dart';
import '../models/route_model.dart';
import '../models/shop_model.dart';
import '../providers/collection_provider.dart';
import '../services/location_tracking_service.dart';
import '../utils/currency_formatter.dart';
import '../utils/shop_proximity_helper.dart';
import '../utils/theme.dart';
import 'route_guidance_bar.dart';
import 'smooth_map_controls.dart';

Uri? buildCollectionOutletDirectionsUri(ShopModel shop) {
  final latitude = shop.latitude;
  final longitude = shop.longitude;
  final hasValidCoordinates =
      latitude != null &&
      longitude != null &&
      latitude.isFinite &&
      longitude.isFinite &&
      latitude >= -90 &&
      latitude <= 90 &&
      longitude >= -180 &&
      longitude <= 180;
  final savedMapUrl = shop.locationUrl?.trim();
  final destination = hasValidCoordinates
      ? '$latitude,$longitude'
      : (savedMapUrl == null || savedMapUrl.isEmpty ? null : shop.mapsUrl);
  if (destination == null || destination.trim().isEmpty) return null;

  return Uri.https('www.google.com', '/maps/dir/', {
    'api': '1',
    'destination': destination,
    'travelmode': 'driving',
  });
}

class CollectionOutletMapCard extends StatefulWidget {
  final CollectionProvider provider;
  final List<String> assignedRouteIds;
  final bool fillAvailableHeight;
  final String? initialRouteFilterId;
  final void Function(ShopModel shop, PendingBillModel? firstPendingBill)?
      onCollect;
  final void Function(ShopModel shop, double dueAmount)? onRemind;
  final ValueChanged<ShopModel>? onAddLocation;

  const CollectionOutletMapCard({
    super.key,
    required this.provider,
    required this.assignedRouteIds,
    this.fillAvailableHeight = false,
    this.initialRouteFilterId,
    this.onCollect,
    this.onRemind,
    this.onAddLocation,
  });

  @override
  State<CollectionOutletMapCard> createState() =>
      _CollectionOutletMapCardState();
}

class _CollectionOutletMapCardState extends State<CollectionOutletMapCard>
    with TickerProviderStateMixin {
  String? _selectedShopId;
  late String _activeRouteFilter;
  late final MapController _inlineMapController;
  late final MapZoomLabelController _inlineZoomLabelCtrl;
  SmoothMapStyle _inlineMapStyle = SmoothMapStyle.street;
  bool _isRouteActive = false;
  final Set<String> _visitedRouteShopIds = {};
  int _initialRouteTotalCount = 0;

  @override
  void initState() {
    super.initState();
    _activeRouteFilter = widget.initialRouteFilterId ?? 'all';
    _inlineMapController = MapController();
    _inlineZoomLabelCtrl = MapZoomLabelController(
      mapController: _inlineMapController,
      onBucketChanged: () {
        if (mounted) setState(() {});
      },
    )..syncInitial(12.5);
  }

  @override
  void dispose() {
    _inlineZoomLabelCtrl.dispose();
    cancelSmoothMapAnimation(_inlineMapController);
    _inlineMapController.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant CollectionOutletMapCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialRouteFilterId != widget.initialRouteFilterId) {
      _activeRouteFilter = widget.initialRouteFilterId ?? 'all';
      _selectedShopId = null;
    }
  }

  ll.LatLng? _coordsFor(ShopModel shop) {
    final resolved = ShopProximityHelper.resolveShopCoordinates(shop);
    if (resolved == null) return null;
    return ll.LatLng(resolved.latitude, resolved.longitude);
  }

  void _fitCameraToShops(
    List<ShopModel> shops, {
    MapController? controller,
  }) {
    final ctrl = controller ?? _inlineMapController;
    final pts = <ll.LatLng>[
      for (final s in shops) ?_coordsFor(s),
    ];
    if (pts.isEmpty) return;
    try {
      cancelSmoothMapAnimation(ctrl);
      if (pts.length == 1) {
        smoothAnimatedMapMove(
          controller: ctrl,
          vsync: this,
          destLocation: pts.first,
          destZoom: 15.2,
          minZoom: 5.0,
          maxZoom: 20.0,
        );
      } else {
        final bounds = LatLngBounds.fromPoints(pts);
        ctrl.fitCamera(
          CameraFit.bounds(
            bounds: bounds,
            padding: const EdgeInsets.all(52),
            maxZoom: 16.0,
          ),
        );
      }
    } catch (_) {}
  }

  void _focusShopOnMap(
    ShopModel shop, {
    MapController? controller,
  }) {
    final pos = _coordsFor(shop);
    if (pos == null) return;
    final ctrl = controller ?? _inlineMapController;
    double targetZoom = 15.5;
    try {
      targetZoom = math.max(ctrl.camera.zoom, 15.2).clamp(5.0, 20.0);
    } catch (_) {}
    smoothAnimatedMapMove(
      controller: ctrl,
      vsync: this,
      destLocation: pos,
      destZoom: targetZoom,
      minZoom: 5.0,
      maxZoom: 20.0,
    );
  }

  @override
  Widget build(BuildContext context) {
    final routeIds = widget.assignedRouteIds.toSet();
    final dueByShop = <String, double>{};
    final dueBillCountByShop = <String, int>{};
    for (final summary in widget.provider.getAllBillSummaries()) {
      if (routeIds.contains(summary.routeId) && summary.balanceDue > 0) {
        dueByShop.update(
          summary.shopId,
          (amount) => amount + summary.balanceDue,
          ifAbsent: () => summary.balanceDue,
        );
        dueBillCountByShop.update(
          summary.shopId,
          (c) => c + 1,
          ifAbsent: () => 1,
        );
      }
    }

    final firstPendingBillByShop = <String, PendingBillModel>{};
    for (final pb in widget.provider.pendingBills) {
      if (!pb.isPaid && pb.balanceDue > 0.5 && routeIds.contains(pb.routeId)) {
        firstPendingBillByShop.putIfAbsent(pb.shopId, () => pb);
      }
    }

    final allDueShops =
        widget.provider.shops
            .where(
              (shop) =>
                  routeIds.contains(shop.routeId) &&
                  (dueByShop[shop.id] ?? 0) > 0,
            )
            .toList()
          ..sort(
            (a, b) => widget.provider
                .formatOutletDisplay(a.name)
                .compareTo(widget.provider.formatOutletDisplay(b.name)),
          );
    final assignedRoutes = _assignedRoutes(routeIds);
    final effectiveRouteFilter =
        _activeRouteFilter == 'all' ||
            assignedRoutes.any((r) => r.id == _activeRouteFilter)
        ? _activeRouteFilter
        : 'all';
    final dueShops = effectiveRouteFilter == 'all'
        ? allDueShops
        : allDueShops
              .where((s) => s.routeId == effectiveRouteFilter)
              .toList();
    final locatedShops = dueShops.where(_hasCoordinates).toList();
    final unmappedShops = dueShops.where((s) => !_hasCoordinates(s)).toList();
    final selectedShop = _shopById(dueShops, _selectedShopId);

    if (widget.fillAvailableHeight) {
      return _buildFullHeightMapWorkspace(
        context: context,
        assignedRoutes: assignedRoutes,
        allDueShops: allDueShops,
        dueShops: dueShops,
        locatedShops: locatedShops,
        unmappedShops: unmappedShops,
        dueByShop: dueByShop,
        dueBillCountByShop: dueBillCountByShop,
        firstPendingBillByShop: firstPendingBillByShop,
        effectiveRouteFilter: effectiveRouteFilter,
        selectedShop: selectedShop,
      );
    }

    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppTheme.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 14, 10, 12),
              child: Row(
                children: [
                  const Icon(
                    Icons.map_outlined,
                    color: AppTheme.primary,
                    size: 20,
                  ),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text(
                      'Outlets with collection due',
                      style: TextStyle(
                        color: AppTheme.primary,
                        fontSize: 14,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  Text(
                    '${locatedShops.length} on map',
                    style: const TextStyle(
                      color: AppTheme.textSecondary,
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  IconButton(
                    key: const ValueKey('expand_collection_outlet_map'),
                    tooltip: 'Expand map',
                    onPressed: locatedShops.isEmpty
                        ? null
                        : () => _showFullScreenMap(
                            routes: assignedRoutes,
                            dueShops: allDueShops,
                            dueByShop: dueByShop,
                            firstPendingBillByShop: firstPendingBillByShop,
                          ),
                    icon: const Icon(Icons.fullscreen_rounded),
                    visualDensity: VisualDensity.compact,
                    color: AppTheme.primary,
                  ),
                ],
              ),
            ),
            if (locatedShops.isEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 18),
                child: Text(
                  dueShops.isEmpty
                      ? 'No assigned-route outlets have collection due.'
                      : 'Collection is due, but no saved coordinates are available for map markers.',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: AppTheme.textSecondary,
                    fontSize: 12,
                  ),
                ),
              )
            else
              SizedBox(
                height: 360,
                child: SmoothGoogleMapSurface(
                  controller: _inlineMapController,
                  minZoom: 5.0,
                  maxZoom: 20.0,
                  child: _buildMap(
                    locatedShops: locatedShops,
                    dueByShop: dueByShop,
                    selectedShopId: _selectedShopId,
                    controller: _inlineMapController,
                    mapStyle: _inlineMapStyle,
                    onSelect: (shopId) {
                      setState(() => _selectedShopId = shopId);
                      final picked = _shopById(locatedShops, shopId);
                      if (picked != null) _focusShopOnMap(picked);
                    },
                  ),
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
              child: Text(
                'Showing ${locatedShops.length} mapped of ${dueShops.length} assigned outlets with balance due.',
                style: const TextStyle(
                  color: AppTheme.textSecondary,
                  fontSize: 11,
                ),
              ),
            ),
            if (unmappedShops.isNotEmpty)
              _buildUnmappedOutlets(
                unmappedShops,
                dueByShop,
              ),
            if (selectedShop != null)
              _buildSelectedOutlet(
                context,
                selectedShop,
                dueByShop[selectedShop.id] ?? 0,
                billCount: dueBillCountByShop[selectedShop.id] ?? 0,
                firstPendingBill: firstPendingBillByShop[selectedShop.id],
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildFullHeightMapWorkspace({
    required BuildContext context,
    required List<RouteModel> assignedRoutes,
    required List<ShopModel> allDueShops,
    required List<ShopModel> dueShops,
    required List<ShopModel> locatedShops,
    required List<ShopModel> unmappedShops,
    required Map<String, double> dueByShop,
    required Map<String, int> dueBillCountByShop,
    required Map<String, PendingBillModel> firstPendingBillByShop,
    required String effectiveRouteFilter,
    required ShopModel? selectedShop,
  }) {
    final totalDue = dueShops.fold<double>(
      0.0,
      (sum, shop) => sum + (dueByShop[shop.id] ?? 0.0),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Top Route Filter & Summary Strip
        Container(
          color: Colors.white,
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(
                    Icons.payments_outlined,
                    size: 16,
                    color: AppTheme.primary,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      '${dueShops.length} Pending Outlet${dueShops.length == 1 ? '' : 's'} • Due ${CurrencyFormatter.format(totalDue)}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w800,
                        color: AppTheme.primary,
                      ),
                    ),
                  ),
                  if (unmappedShops.isNotEmpty)
                    InkWell(
                      key: const ValueKey('collection_unmapped_due_btn'),
                      onTap: () => _showUnmappedOutletsSheet(
                        context: context,
                        unmappedShops: unmappedShops,
                        dueByShop: dueByShop,
                        firstPendingBillByShop: firstPendingBillByShop,
                      ),
                      borderRadius: BorderRadius.circular(14),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xFFFEF3C7),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: const Color(0xFFF59E0B)),
                        ),
                        child: Text(
                          '${unmappedShops.length} No GPS',
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFFB45309),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              if (assignedRoutes.isNotEmpty) ...[
                const SizedBox(height: 6),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: ChoiceChip(
                          label: Text(
                            'All Due (${allDueShops.length})',
                            style: const TextStyle(fontSize: 11),
                          ),
                          visualDensity: VisualDensity.compact,
                          selected: effectiveRouteFilter == 'all',
                          onSelected: (_) {
                            setState(() {
                              _activeRouteFilter = 'all';
                              _selectedShopId = null;
                            });
                            WidgetsBinding.instance.addPostFrameCallback((_) {
                              if (mounted) {
                                _fitCameraToShops(
                                  allDueShops.where(_hasCoordinates).toList(),
                                );
                              }
                            });
                          },
                        ),
                      ),
                      for (final route in assignedRoutes)
                        Builder(
                          builder: (_) {
                            final count = allDueShops
                                .where((s) => s.routeId == route.id)
                                .length;
                            return Padding(
                              padding: const EdgeInsets.only(right: 6),
                              child: ChoiceChip(
                                key: ValueKey('collection_tab_map_route_${route.id}'),
                                label: Text(
                                  '${route.name} ($count)',
                                  style: const TextStyle(fontSize: 11),
                                ),
                                visualDensity: VisualDensity.compact,
                                selected: effectiveRouteFilter == route.id,
                                onSelected: (_) {
                                  setState(() {
                                    _activeRouteFilter = route.id;
                                    _selectedShopId = null;
                                  });
                                  WidgetsBinding.instance.addPostFrameCallback((_) {
                                    if (!mounted) return;
                                    final nextLocated = allDueShops
                                        .where(
                                          (s) =>
                                              s.routeId == route.id &&
                                              _hasCoordinates(s),
                                        )
                                        .toList();
                                    _fitCameraToShops(nextLocated);
                                  });
                                },
                              ),
                            );
                          },
                        ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
        const Divider(height: 1),
        // Full-Height Interactive Map Area
        Expanded(
          child: locatedShops.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          dueShops.isEmpty
                              ? Icons.check_circle_outline_rounded
                              : Icons.location_off_outlined,
                          size: 46,
                          color: dueShops.isEmpty
                              ? const Color(0xFF10B981)
                              : const Color(0xFFF59E0B),
                        ),
                        const SizedBox(height: 10),
                        Text(
                          dueShops.isEmpty
                              ? 'No assigned-route outlets have pending collection.'
                              : 'Pending collection exists (${dueShops.length} outlets), but none have saved GPS coordinates yet.',
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            color: AppTheme.textSecondary,
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        if (unmappedShops.isNotEmpty) ...[
                          const SizedBox(height: 12),
                          FilledButton.icon(
                            onPressed: () => _showUnmappedOutletsSheet(
                              context: context,
                              unmappedShops: unmappedShops,
                              dueByShop: dueByShop,
                              firstPendingBillByShop: firstPendingBillByShop,
                            ),
                            icon: const Icon(Icons.list_alt_rounded, size: 16),
                            label: Text(
                              'View ${unmappedShops.length} Pending Outlets',
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                )
              : SmoothGoogleMapSurface(
                  controller: _inlineMapController,
                  minZoom: 5.0,
                  maxZoom: 20.0,
                  child: ValueListenableBuilder<
                    ({double latitude, double longitude})?
                  >(
                    valueListenable:
                        LocationTrackingService().livePositionNotifier,
                    builder: (ctx, livePos, _) {
                      final inlineRoutePlan = _isRouteActive
                          ? RouteGuidanceHelper.buildPlan(
                              candidates: locatedShops,
                              getCoords: _coordsFor,
                              livePosition: livePos,
                              visitedShopIds: _visitedRouteShopIds,
                              formatShopName: widget.provider.formatOutletDisplay,
                            )
                          : null;
                      final stopNumByShopId = <String, int>{
                        if (inlineRoutePlan != null)
                          for (final st in inlineRoutePlan.stops)
                            st.shop.id: st.stepNumber,
                      };

                      return Stack(
                      fit: StackFit.expand,
                      children: [
                        _buildMap(
                          mapKey: const ValueKey('collection_tab_map'),
                          locatedShops: locatedShops,
                          dueByShop: dueByShop,
                          selectedShopId: _selectedShopId,
                          controller: _inlineMapController,
                          mapStyle: _inlineMapStyle,
                          livePosition: livePos,
                          showLabels: _inlineZoomLabelCtrl.showZoomedLabels,
                          polylines: inlineRoutePlan != null
                              ? RouteGuidanceHelper.buildPolylines(inlineRoutePlan)
                              : const [],
                          stopNumbersByShopId: stopNumByShopId,
                          visitedShopIds: _visitedRouteShopIds,
                          onSelect: (shopId) {
                            setState(() => _selectedShopId = shopId);
                            final picked = _shopById(locatedShops, shopId);
                            if (picked != null) _focusShopOnMap(picked);
                          },
                        ),
                        Positioned(
                          top: 10,
                          left: 10,
                          child: Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 5,
                                ),
                                decoration: BoxDecoration(
                                  color: Colors.white.withValues(alpha: 0.94),
                                  borderRadius: BorderRadius.circular(18),
                                  boxShadow: const [
                                    BoxShadow(color: Colors.black26, blurRadius: 4),
                                  ],
                                ),
                                child: Text(
                                  '${locatedShops.length} on map',
                                  style: const TextStyle(
                                    color: AppTheme.primary,
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ),
                              StartRoutePillButton(
                                isActive: _isRouteActive,
                                remainingStops: inlineRoutePlan?.stops.length ?? 0,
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
                                    candidates: locatedShops,
                                    getCoords: _coordsFor,
                                    livePosition: livePos,
                                    formatShopName:
                                        widget.provider.formatOutletDisplay,
                                  );
                                  setState(() {
                                    _isRouteActive = true;
                                    _visitedRouteShopIds.clear();
                                    _initialRouteTotalCount = initial.stops.length;
                                    _selectedShopId = initial.nextStop?.shop.id;
                                  });
                                  if (initial.nextStop != null) {
                                    _focusShopOnMap(initial.nextStop!.shop);
                                  }
                                },
                              ),
                            ],
                          ),
                        ),
                        Positioned(
                          top: 10,
                          right: 10,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              GoogleMapStylePill(
                                currentStyle: _inlineMapStyle,
                                onChanged: (style) =>
                                    setState(() => _inlineMapStyle = style),
                              ),
                              const SizedBox(width: 6),
                              Material(
                                color: Colors.white,
                                shape: const CircleBorder(),
                                elevation: 2,
                                child: IconButton(
                                  key: const ValueKey(
                                    'expand_collection_outlet_map',
                                  ),
                                  tooltip: 'Expand map',
                                  visualDensity: VisualDensity.compact,
                                  onPressed: () => _showFullScreenMap(
                                    routes: assignedRoutes,
                                    dueShops: allDueShops,
                                    dueByShop: dueByShop,
                                    firstPendingBillByShop:
                                        firstPendingBillByShop,
                                  ),
                                  icon: const Icon(
                                    Icons.fullscreen_rounded,
                                    color: AppTheme.primary,
                                    size: 20,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        Positioned(
                          top: 58,
                          right: 10,
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              MapZoomControlPill(
                                onZoomIn: () =>
                                    _stepMapZoom(_inlineMapController, 1),
                                onZoomOut: () =>
                                    _stepMapZoom(_inlineMapController, -1),
                              ),
                              const SizedBox(height: 6),
                              Material(
                                color: Colors.white,
                                shape: const CircleBorder(),
                                elevation: 2,
                                child: IconButton(
                                  tooltip: 'Nearest Pending Outlet',
                                  visualDensity: VisualDensity.compact,
                                  onPressed: () {
                                    final origin = livePos != null
                                        ? ll.LatLng(
                                            livePos.latitude,
                                            livePos.longitude,
                                          )
                                        : _centerOf(locatedShops);
                                    final nearest = findNearestShop(
                                      origin: origin,
                                      candidates: locatedShops,
                                      getLatLng: (s) => _coordsFor(s)!,
                                    );
                                    if (nearest == null) return;
                                    setState(
                                      () => _selectedShopId = nearest.shop.id,
                                    );
                                    _focusShopOnMap(nearest.shop);
                                  },
                                  icon: const Icon(
                                    Icons.near_me_rounded,
                                    size: 18,
                                    color: AppTheme.primary,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 6),
                              Material(
                                color: Colors.white,
                                shape: const CircleBorder(),
                                elevation: 2,
                                child: IconButton(
                                  tooltip: 'Center on Pending Outlets',
                                  visualDensity: VisualDensity.compact,
                                  onPressed: () =>
                                      _fitCameraToShops(locatedShops),
                                  icon: const Icon(
                                    Icons.my_location_rounded,
                                    size: 18,
                                    color: AppTheme.primary,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (_isRouteActive && inlineRoutePlan != null)
                          Positioned(
                            left: 8,
                            right: 8,
                            bottom: 8,
                            child: Center(
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(
                                  maxWidth: 460,
                                ),
                                child: RouteGuidanceBottomCard(
                                  plan: inlineRoutePlan,
                                  totalPlannedCount: _initialRouteTotalCount > 0
                                      ? _initialRouteTotalCount
                                      : locatedShops.length,
                                  formatShopName:
                                      widget.provider.formatOutletDisplay,
                                  onFitRoute: () =>
                                      _fitCameraToShops(locatedShops),
                                  onStopRoute: () => setState(() {
                                    _isRouteActive = false;
                                    _visitedRouteShopIds.clear();
                                    _initialRouteTotalCount = 0;
                                  }),
                                  onOpenStepsSheet: () =>
                                      showRouteItinerarySheet(
                                        context,
                                        plan: inlineRoutePlan,
                                        formatShopName:
                                            widget.provider.formatOutletDisplay,
                                        onSelectStop: (stop) {
                                          setState(
                                            () => _selectedShopId = stop.shop.id,
                                          );
                                          _focusShopOnMap(stop.shop);
                                        },
                                      ),
                                  secondaryAction: (inlineRoutePlan.nextStop !=
                                              null &&
                                          widget.onCollect != null)
                                      ? OutlinedButton.icon(
                                          style: OutlinedButton.styleFrom(
                                            foregroundColor:
                                                AppTheme.manasPrimary,
                                            visualDensity:
                                                VisualDensity.compact,
                                          ),
                                          icon: const Icon(
                                            Icons.payments_rounded,
                                            size: 15,
                                          ),
                                          label: const Text(
                                            'Collect',
                                            style: TextStyle(
                                              fontSize: 12,
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                          onPressed: () => widget.onCollect!(
                                            inlineRoutePlan.nextStop!.shop,
                                            firstPendingBillByShop[
                                                inlineRoutePlan
                                                    .nextStop!
                                                    .shop
                                                    .id],
                                          ),
                                        )
                                      : null,
                                  onMarkDoneNext: () {
                                    final doneStop = inlineRoutePlan.nextStop;
                                    if (doneStop == null) return;
                                    setState(() {
                                      _visitedRouteShopIds.add(doneStop.shop.id);
                                    });
                                    final nextPlan =
                                        RouteGuidanceHelper.buildPlan(
                                          candidates: locatedShops,
                                          getCoords: _coordsFor,
                                          livePosition: (
                                            latitude: doneStop.coords.latitude,
                                            longitude:
                                                doneStop.coords.longitude,
                                          ),
                                          visitedShopIds: _visitedRouteShopIds,
                                          formatShopName: widget
                                              .provider
                                              .formatOutletDisplay,
                                        );
                                    setState(
                                      () => _selectedShopId =
                                          nextPlan.nextStop?.shop.id,
                                    );
                                    if (nextPlan.nextStop != null) {
                                      _focusShopOnMap(nextPlan.nextStop!.shop);
                                    }
                                  },
                                ),
                              ),
                            ),
                          )
                        else if (selectedShop != null)
                          Positioned(
                            left: 8,
                            right: 8,
                            bottom: 8,
                            child: Center(
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(
                                  maxWidth: 460,
                                ),
                                child: _buildSelectedOutlet(
                                  context,
                                  selectedShop,
                                  dueByShop[selectedShop.id] ?? 0,
                                  billCount:
                                      dueBillCountByShop[selectedShop.id] ?? 0,
                                  firstPendingBill:
                                      firstPendingBillByShop[selectedShop.id],
                                  onClose: () =>
                                      setState(() => _selectedShopId = null),
                                ),
                              ),
                            ),
                          ),
                      ],
                    );
                    },
                  ),
                ),
        ),
      ],
    );
  }

  void _showUnmappedOutletsSheet({
    required BuildContext context,
    required List<ShopModel> unmappedShops,
    required Map<String, double> dueByShop,
    required Map<String, PendingBillModel> firstPendingBillByShop,
  }) {
    showModalBottomSheet<void>(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (sheetCtx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Pending Outlets Without GPS (${unmappedShops.length})',
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                  color: AppTheme.primary,
                ),
              ),
              const SizedBox(height: 10),
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: unmappedShops.length,
                  separatorBuilder: (_, _) => const Divider(height: 12),
                  itemBuilder: (_, idx) {
                    final shop = unmappedShops[idx];
                    final due = dueByShop[shop.id] ?? 0;
                    final bill = firstPendingBillByShop[shop.id];
                    return Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                widget.provider.formatOutletDisplay(shop.name),
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 13.5,
                                ),
                              ),
                              Text(
                                '${shop.routeName} • Due ${CurrencyFormatter.format(due)}',
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: AppTheme.partialBadgeColor,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (widget.onAddLocation != null)
                          TextButton.icon(
                            onPressed: () {
                              Navigator.pop(sheetCtx);
                              widget.onAddLocation!(shop);
                            },
                            icon: const Icon(Icons.add_location_alt_outlined, size: 15),
                            label: const Text('GPS'),
                          ),
                        if (widget.onCollect != null)
                          FilledButton(
                            onPressed: () {
                              Navigator.pop(sheetCtx);
                              widget.onCollect!(shop, bill);
                            },
                            style: FilledButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                            ),
                            child: const Text('Collect'),
                          ),
                      ],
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

  Widget _buildMap({
    required List<ShopModel> locatedShops,
    required Map<String, double> dueByShop,
    required String? selectedShopId,
    required ValueChanged<String> onSelect,
    Key? mapKey,
    MapController? controller,
    SmoothMapStyle? mapStyle,
    ({double latitude, double longitude})? livePosition,
    bool showLabels = false,
    List<Polyline> polylines = const [],
    Map<String, int> stopNumbersByShopId = const {},
    Set<String> visitedShopIds = const {},
  }) {
    return FlutterMap(
      key: mapKey,
      mapController: controller,
      options: MapOptions(
        initialCenter: _centerOf(locatedShops),
        initialZoom: locatedShops.length == 1 ? 15.0 : 12.5,
        minZoom: 5.0,
        maxZoom: 20.0,
        interactionOptions: kSmoothMapInteractionOptions,
      ),
      children: [
        buildSmoothMapTileLayer(style: mapStyle, maxZoom: 20),
        if (polylines.isNotEmpty) PolylineLayer(polylines: polylines),
        MarkerLayer(
          markers: [
            ...locatedShops.map((shop) {
              final distM = ShopProximityHelper.distanceMeters(
                shop: shop,
                currentPosition: livePosition,
              );
              final isNearby = ShopProximityHelper.isWithinRadius(distM);
              final stopNum = stopNumbersByShopId[shop.id];
              return _buildMarker(
                shop,
                dueByShop[shop.id] ?? 0,
                isSelected: shop.id == selectedShopId,
                isNearby: isNearby,
                isVisited: visitedShopIds.contains(shop.id),
                stopNumber: stopNum,
                showLabel: showLabels || isNearby || stopNum == 1,
                onTap: () => onSelect(shop.id),
              );
            }),
            if (livePosition != null &&
                livePosition.latitude != 0.0 &&
                livePosition.longitude != 0.0)
              buildFixedLiveLocationMarker(
                ll.LatLng(livePosition.latitude, livePosition.longitude),
              ),
          ],
        ),
      ],
    );
  }

  Widget _buildUnmappedOutlets(
    List<ShopModel> shops,
    Map<String, double> dueByShop,
  ) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Due outlets without map coordinates',
            style: TextStyle(
              color: AppTheme.textSecondary,
              fontSize: 11,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: shops.map((shop) {
              return ActionChip(
                label: Text(
                  '${shop.name} • ${CurrencyFormatter.format(dueByShop[shop.id] ?? 0)}',
                ),
                onPressed: () => setState(() => _selectedShopId = shop.id),
              );
            }).toList(),
          ),
        ],
      ),
    );
  }

  Widget _buildSelectedOutlet(
    BuildContext context,
    ShopModel shop,
    double dueAmount, {
    int billCount = 0,
    PendingBillModel? firstPendingBill,
    VoidCallback? onClose,
  }) {
    final directionsUri = buildCollectionOutletDirectionsUri(shop);
    final hasCoordinates = _hasCoordinates(shop);
    final locationDescription = hasCoordinates
        ? '${shop.latitude}, ${shop.longitude}'
        : (shop.locationUrl?.trim().isNotEmpty == true
              ? 'Saved Maps link'
              : 'No location saved');

    return Container(
      key: const ValueKey('collection_outlet_details'),
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppTheme.border),
        boxShadow: const [
          BoxShadow(color: Color(0x1F0F172A), blurRadius: 8),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              const Icon(
                Icons.storefront_rounded,
                color: AppTheme.primary,
                size: 19,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  widget.provider.formatOutletDisplay(shop.name),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: AppTheme.primary,
                    fontSize: 14,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Close outlet details',
                visualDensity: VisualDensity.compact,
                onPressed:
                    onClose ?? () => setState(() => _selectedShopId = null),
                icon: const Icon(Icons.close, size: 18),
              ),
            ],
          ),
          Text(
            '${shop.routeName} • Due ${CurrencyFormatter.format(dueAmount)}${billCount > 0 ? " ($billCount bill${billCount == 1 ? '' : 's'})" : ""}',
            style: const TextStyle(
              color: AppTheme.partialBadgeColor,
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 3),
          Text(
            shop.address.trim().isEmpty ? locationDescription : shop.address,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: AppTheme.textSecondary, fontSize: 11),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              FilledButton.icon(
                key: const ValueKey('navigate_to_collection_outlet'),
                onPressed: directionsUri == null
                    ? null
                    : () => _openDirections(context, directionsUri),
                icon: const Icon(Icons.directions_rounded, size: 16),
                label: const Text('Navigate'),
              ),
              if (widget.onCollect != null)
                FilledButton.icon(
                  key: ValueKey('collect_from_map_${shop.id}'),
                  onPressed: () => widget.onCollect!(shop, firstPendingBill),
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFF15803D),
                  ),
                  icon: const Icon(Icons.payments_outlined, size: 16),
                  label: const Text('Collect'),
                ),
              if (widget.onRemind != null && shop.mobileNumber.trim().isNotEmpty)
                OutlinedButton.icon(
                  onPressed: () => widget.onRemind!(shop, dueAmount),
                  icon: const Icon(Icons.notifications_active_outlined, size: 15),
                  label: const Text('Remind'),
                ),
              if (shop.mobileNumber.trim().isNotEmpty)
                OutlinedButton.icon(
                  onPressed: () =>
                      launchUrl(Uri.parse('tel:${shop.mobileNumber}')),
                  icon: const Icon(Icons.call_outlined, size: 15),
                  label: const Text('Call'),
                ),
            ],
          ),
          if (directionsUri == null)
            const Padding(
              padding: EdgeInsets.only(top: 6),
              child: Text(
                'Navigation is unavailable until coordinates or a Maps link are saved for this outlet.',
                style: TextStyle(color: AppTheme.textSecondary, fontSize: 11),
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _openDirections(BuildContext context, Uri uri) async {
    final opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!opened && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not open map directions.')),
      );
    }
  }

  Future<void> _showFullScreenMap({
    required List<RouteModel> routes,
    required List<ShopModel> dueShops,
    required Map<String, double> dueByShop,
    Map<String, PendingBillModel> firstPendingBillByShop = const {},
  }) async {
    if (routes.isEmpty) return;
    var selectedRouteId =
        _routeForShop(routes, _selectedShopId) ??
        routes
            .firstWhere(
              (route) => dueShops.any((shop) => shop.routeId == route.id),
              orElse: () => routes.first,
            )
            .id;
    var selectedShopId = _shopById(
      dueShops.where((shop) => shop.routeId == selectedRouteId).toList(),
      _selectedShopId,
    )?.id;
    final mapController = MapController();
    var mapStyle = SmoothMapStyle.street;
    try {
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => StatefulBuilder(
          builder: (context, setDialogState) {
            final routeShops = dueShops
                .where((shop) => shop.routeId == selectedRouteId)
                .toList();
            final routeLocatedShops = routeShops.where(_hasCoordinates).toList();
            void selectRoute(String routeId) {
              setDialogState(() {
                selectedRouteId = routeId;
                selectedShopId = null;
              });
              WidgetsBinding.instance.addPostFrameCallback((_) {
                final nextLocated = dueShops
                    .where((s) => s.routeId == routeId && _hasCoordinates(s))
                    .toList();
                _fitCameraToShops(nextLocated, controller: mapController);
              });
            }

            return Dialog.fullscreen(
              child: SafeArea(
                child: Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
                      child: Row(
                        children: [
                          const Expanded(
                            child: Text(
                              'Collection route map',
                              style: TextStyle(
                                color: AppTheme.primary,
                                fontSize: 17,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                          IconButton(
                            tooltip: 'Close map',
                            onPressed: () => Navigator.pop(dialogContext),
                            icon: const Icon(Icons.close_rounded),
                          ),
                        ],
                      ),
                    ),
                    Expanded(
                      child: LayoutBuilder(
                        builder: (context, constraints) {
                          final isWide = constraints.maxWidth >= 720;
                          final routeSidebar = _buildRouteSidebar(
                            routes: routes,
                            selectedRouteId: selectedRouteId,
                            dueShops: dueShops,
                            horizontal: false,
                            compact: !isWide,
                            onSelect: selectRoute,
                          );
                          final mapArea = _buildFullScreenMapArea(
                            routeId: selectedRouteId,
                            locatedShops: routeLocatedShops,
                            dueShops: routeShops,
                            dueByShop: dueByShop,
                            firstPendingBillByShop: firstPendingBillByShop,
                            selectedShopId: selectedShopId,
                            mapController: mapController,
                            mapStyle: mapStyle,
                            onMapStyleChanged: (style) {
                              setDialogState(() => mapStyle = style);
                            },
                            onSelectShop: (shopId) {
                              setDialogState(() => selectedShopId = shopId);
                              final picked = _shopById(routeLocatedShops, shopId);
                              if (picked != null) {
                                _focusShopOnMap(
                                  picked,
                                  controller: mapController,
                                );
                              }
                            },
                            onCloseDetails: () {
                              setDialogState(() => selectedShopId = null);
                            },
                          );
                          if (isWide) {
                            return Row(
                              key: const ValueKey(
                                'collection_fullscreen_split_layout',
                              ),
                              children: [
                                SizedBox(width: 244, child: routeSidebar),
                                const VerticalDivider(
                                  width: 1,
                                  thickness: 1,
                                  color: AppTheme.border,
                                ),
                                Expanded(child: mapArea),
                              ],
                            );
                          }
                          return Row(
                            key: const ValueKey(
                              'collection_fullscreen_mobile_split_layout',
                            ),
                            children: [
                              SizedBox(
                                width: (constraints.maxWidth * 0.33)
                                    .clamp(104.0, 144.0)
                                    .toDouble(),
                                child: routeSidebar,
                              ),
                              const VerticalDivider(
                                width: 1,
                                thickness: 1,
                                color: AppTheme.border,
                              ),
                              Expanded(child: mapArea),
                            ],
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
      );
    } finally {
      cancelSmoothMapAnimation(mapController);
      mapController.dispose();
    }
    if (mounted && _selectedShopId != selectedShopId) {
      setState(() => _selectedShopId = selectedShopId);
    }
  }

  Widget _buildRouteSidebar({
    required List<RouteModel> routes,
    required String selectedRouteId,
    required List<ShopModel> dueShops,
    required bool horizontal,
    bool compact = false,
    required ValueChanged<String> onSelect,
  }) {
    return Container(
      key: const ValueKey('collection_fullscreen_route_sidebar'),
      decoration: const BoxDecoration(
        color: Color(0xFFF8FAFC),
        border: Border(
          right: BorderSide(color: AppTheme.border),
          bottom: BorderSide(color: AppTheme.border),
        ),
      ),
      child: ListView.separated(
        scrollDirection: horizontal ? Axis.horizontal : Axis.vertical,
        padding: horizontal
            ? const EdgeInsets.symmetric(horizontal: 10, vertical: 8)
            : const EdgeInsets.all(12),
        itemCount: routes.length,
        separatorBuilder: (context, index) =>
            horizontal ? const SizedBox(width: 8) : const SizedBox(height: 8),
        itemBuilder: (context, index) {
          final route = routes[index];
          final isSelected = route.id == selectedRouteId;
          final dueCount = dueShops
              .where((shop) => shop.routeId == route.id)
              .length;
          return SizedBox(
            width: horizontal ? 176 : null,
            child: Material(
              color: isSelected ? AppTheme.primary : Colors.white,
              borderRadius: BorderRadius.circular(10),
              child: InkWell(
                key: ValueKey('collection_map_route_${route.id}'),
                borderRadius: BorderRadius.circular(10),
                onTap: () => onSelect(route.id),
                child: Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: compact ? 7 : 12,
                    vertical: compact ? 9 : 10,
                  ),
                  child: compact
                      ? Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Row(
                              children: [
                                Icon(
                                  Icons.route_rounded,
                                  size: 15,
                                  color: isSelected
                                      ? Colors.white
                                      : AppTheme.primary,
                                ),
                                const SizedBox(width: 4),
                                Expanded(
                                  child: Text(
                                    route.name,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: isSelected
                                          ? Colors.white
                                          : AppTheme.primary,
                                      fontSize: 11,
                                      height: 1.15,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Text(
                              '$dueCount pending',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: isSelected
                                    ? Colors.white70
                                    : AppTheme.textSecondary,
                                fontSize: 9,
                              ),
                            ),
                          ],
                        )
                      : Row(
                          children: [
                            Icon(
                              Icons.route_rounded,
                              size: 18,
                              color: isSelected
                                  ? Colors.white
                                  : AppTheme.primary,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    route.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: isSelected
                                          ? Colors.white
                                          : AppTheme.primary,
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  Text(
                                    '$dueCount pending outlet${dueCount == 1 ? '' : 's'}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: isSelected
                                          ? Colors.white70
                                          : AppTheme.textSecondary,
                                      fontSize: 10,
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
          );
        },
      ),
    );
  }

  Widget _buildFullScreenMapArea({
    required String routeId,
    required List<ShopModel> locatedShops,
    required List<ShopModel> dueShops,
    required Map<String, double> dueByShop,
    Map<String, PendingBillModel> firstPendingBillByShop = const {},
    required String? selectedShopId,
    required MapController mapController,
    required SmoothMapStyle mapStyle,
    required ValueChanged<SmoothMapStyle> onMapStyleChanged,
    required ValueChanged<String> onSelectShop,
    required VoidCallback onCloseDetails,
  }) {
    final selectedShop = _shopById(dueShops, selectedShopId);
    return Column(
      children: [
        Expanded(
          child: locatedShops.isEmpty
              ? const Center(
                  child: Padding(
                    padding: EdgeInsets.all(24),
                    child: Text(
                      'No pending outlets with saved coordinates on this route.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: AppTheme.textSecondary),
                    ),
                  ),
                )
              : KeyedSubtree(
                  key: const ValueKey('collection_fullscreen_map'),
                  child: SmoothGoogleMapSurface(
                    controller: mapController,
                    minZoom: 5.0,
                    maxZoom: 20.0,
                    child: ValueListenableBuilder<
                      ({double latitude, double longitude})?
                    >(
                      valueListenable:
                          LocationTrackingService().livePositionNotifier,
                      builder: (ctx, livePos, _) => Stack(
                        fit: StackFit.expand,
                        children: [
                          _buildMap(
                            locatedShops: locatedShops,
                            dueByShop: dueByShop,
                            selectedShopId: selectedShopId,
                            onSelect: onSelectShop,
                            mapKey: ValueKey('collection_route_map_$routeId'),
                            controller: mapController,
                            mapStyle: mapStyle,
                            livePosition: livePos,
                          ),
                          Positioned(
                            top: 10,
                            right: 10,
                            child: KeyedSubtree(
                              key: const ValueKey(
                                'collection_fullscreen_map_style_control',
                              ),
                              child: GoogleMapStylePill(
                                currentStyle: mapStyle,
                                onChanged: onMapStyleChanged,
                              ),
                            ),
                          ),
                          Positioned(
                            top: 58,
                            right: 10,
                            child: KeyedSubtree(
                              key: const ValueKey(
                                'collection_fullscreen_map_zoom_controls',
                              ),
                              child: MapZoomControlPill(
                                onZoomIn: () => _stepMapZoom(mapController, 1),
                                onZoomOut: () =>
                                    _stepMapZoom(mapController, -1),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
        ),
        if (selectedShop != null)
          _buildSelectedOutlet(
            context,
            selectedShop,
            dueByShop[selectedShop.id] ?? 0,
            firstPendingBill: firstPendingBillByShop[selectedShop.id],
            onClose: onCloseDetails,
          ),
      ],
    );
  }

  void _stepMapZoom(MapController controller, double delta) {
    smoothStepMapZoom(
      controller: controller,
      vsync: this,
      deltaZoom: delta,
      minZoom: 5.0,
      maxZoom: 20.0,
    );
  }

  Marker _buildMarker(
    ShopModel shop,
    double dueAmount, {
    required bool isSelected,
    bool isNearby = false,
    bool isVisited = false,
    int? stopNumber,
    bool showLabel = false,
    required VoidCallback onTap,
  }) {
    final point = _coordsFor(shop)!;
    final label =
        '${widget.provider.formatOutletDisplay(shop.name)} • ${CurrencyFormatter.format(dueAmount)}';
    return buildFixedOutletMarker(
      point: point,
      name: label,
      tapKey: ValueKey('collection_outlet_${shop.id}'),
      isSelected: isSelected,
      isNearby: isNearby,
      isCompleted: isVisited,
      routeStopNumber: stopNumber,
      isActiveRouteStop: stopNumber == 1,
      baseColor: const Color(0xFFDC2626),
      showLabel: showLabel && !isSelected,
      tooltipMessage:
          '${widget.provider.formatOutletDisplay(shop.name)} • Due ${CurrencyFormatter.format(dueAmount)}',
      onTap: onTap,
    );
  }

  bool _hasCoordinates(ShopModel shop) => _coordsFor(shop) != null;

  ll.LatLng _centerOf(List<ShopModel> shops) {
    final pts = <ll.LatLng>[
      for (final s in shops) ?_coordsFor(s),
    ];
    if (pts.isEmpty) return const ll.LatLng(18.7565, 73.8550);
    return ll.LatLng(
      pts.map((p) => p.latitude).reduce((a, b) => a + b) / pts.length,
      pts.map((p) => p.longitude).reduce((a, b) => a + b) / pts.length,
    );
  }

  ShopModel? _shopById(List<ShopModel> shops, String? id) {
    for (final shop in shops) {
      if (shop.id == id) return shop;
    }
    return null;
  }

  List<RouteModel> _assignedRoutes(Set<String> routeIds) {
    final routes = widget.provider.routes
        .where((route) => routeIds.contains(route.id))
        .toList();
    for (final routeId in routeIds) {
      if (routes.any((route) => route.id == routeId)) continue;
      ShopModel? routeShop;
      for (final shop in widget.provider.shops) {
        if (shop.routeId == routeId) {
          routeShop = shop;
          break;
        }
      }
      routes.add(
        RouteModel(id: routeId, name: routeShop?.routeName ?? 'Assigned route'),
      );
    }
    routes.sort((a, b) {
      final priority = a.priority.compareTo(b.priority);
      return priority == 0 ? a.name.compareTo(b.name) : priority;
    });
    return routes;
  }

  String? _routeForShop(List<RouteModel> routes, String? shopId) {
    final shop = _shopById(widget.provider.shops, shopId);
    if (shop == null || !routes.any((route) => route.id == shop.routeId)) {
      return null;
    }
    return shop.routeId;
  }
}
