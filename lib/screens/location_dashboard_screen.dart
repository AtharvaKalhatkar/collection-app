import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart' as ll;
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../models/shop_model.dart';
import '../models/user_model.dart';
import '../providers/auth_provider.dart';
import '../providers/collection_provider.dart';
import '../services/location_service.dart';
import '../services/location_tracking_service.dart';
import '../services/supabase_service.dart';
import '../utils/marathi_search_helper.dart';
import '../utils/shop_proximity_helper.dart';
import '../utils/theme.dart';
import '../widgets/clean_ui.dart';
import '../widgets/nearby_proximity_trigger.dart';
import '../widgets/route_guidance_bar.dart';
import '../widgets/smooth_map_controls.dart';

/// Focused workspace for [UserRole.location] logins:
/// Displays ONLY the outlets ticked for this login by Super Admin, showing
/// outlet location / mobile numbers / address, highlighting outlets within 50 m
/// in light green with nearest-first ordering, and a Route Map with only
/// those selected outlets + "Open Location" in Google Maps.
class LocationDashboardScreen extends StatefulWidget {
  final int initialTabIndex;

  const LocationDashboardScreen({
    super.key,
    this.initialTabIndex = 0,
  });

  @override
  State<LocationDashboardScreen> createState() =>
      _LocationDashboardScreenState();
}

class _LocationDashboardScreenState extends State<LocationDashboardScreen>
    with TickerProviderStateMixin {
  static const Color _tealAccent = Color(0xFF0D9488);

  late int _currentTabIndex;
  String _searchQuery = '';
  bool _showSearchBar = false;
  String _selectedRouteFilterId = 'all';
  String? _selectedMapShopId;
  bool _initialFitDone = false;
  SmoothMapStyle _mapStyle = SmoothMapStyle.street;
  bool _isRouteActive = false;
  final Set<String> _visitedRouteShopIds = {};
  int _initialRouteTotalCount = 0;

  final TextEditingController _searchCtrl = TextEditingController();
  late final MapController _mapController;
  late final MapZoomLabelController _zoomLabelCtrl;

  @override
  void initState() {
    super.initState();
    _currentTabIndex = widget.initialTabIndex.clamp(0, 1);
    _mapController = MapController();
    _zoomLabelCtrl = MapZoomLabelController(
      mapController: _mapController,
      onBucketChanged: () {
        if (mounted) setState(() {});
      },
    )..syncInitial(13.5);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || SupabaseService().isTestMode) return;
      final auth = context.read<AuthProvider>();
      final provider = context.read<CollectionProvider>();
      LocationTrackingService().captureImmediate(
        auth: auth,
        collectionProvider: provider,
      );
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

  /// Resolves the exact list of outlets assigned to this Location login.
  List<ShopModel> _selectedOutletsForUser(
    CollectionProvider provider,
    UserModel? user,
  ) {
    if (user == null) return const [];
    final allShops = provider.allShops;
    if (user.assignedShopIds.isNotEmpty) {
      final allowed = user.assignedShopIds.toSet();
      return allShops.where((s) => allowed.contains(s.id)).toList();
    }
    if (user.effectiveAssignedRouteIds.isNotEmpty) {
      final routeAllowed = user.effectiveAssignedRouteIds.toSet();
      return allShops.where((s) => routeAllowed.contains(s.routeId)).toList();
    }
    return const [];
  }

  Future<void> _openLocationInGoogleMaps(ShopModel shop) async {
    final resolved = ShopProximityHelper.resolveShopCoordinates(shop);
    if (resolved != null) {
      await launchExternalDirections(
        lat: resolved.latitude,
        lng: resolved.longitude,
        label: shop.name,
        existingMapsUrl: shop.mapsUrl,
      );
      return;
    }
    final query = [
      shop.name.trim(),
      if (shop.address.trim().isNotEmpty) shop.address.trim(),
    ].where((s) => s.isNotEmpty).join(', ');
    final uri = Uri.parse(
      'https://www.google.com/maps/search/?api=1&query=${Uri.encodeComponent(query)}',
    );
    try {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not open Google Maps: $e')),
        );
      }
    }
  }

  Future<void> _callOutlet(String mobile) async {
    final clean = mobile.trim();
    if (clean.isEmpty) return;
    final uri = Uri.parse('tel:$clean');
    try {
      await launchUrl(uri);
    } catch (_) {}
  }

  Future<void> _copyMobile(String mobile) async {
    final clean = mobile.trim();
    if (clean.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: clean));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Copied mobile number: $clean'),
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 2),
      ),
    );
  }

  Future<void> _captureShopGps(ShopModel shop) async {
    final fix = await LocationService.getCurrentLocationWithStatus();
    if (!mounted) return;
    if (!fix.hasLocation) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            fix.errorMessage ?? 'Could not capture GPS location right now.',
          ),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }
    final url = LocationService.buildMapsUrl(fix.latitude!, fix.longitude!);
    await context.read<CollectionProvider>().updateShopLocation(
      shop.id,
      locationUrl: url,
      latitude: fix.latitude,
      longitude: fix.longitude,
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('GPS location saved for ${shop.name}!'),
        backgroundColor: const Color(0xFF15803D),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  String _formatDistance(double meters) {
    if (meters < 10) return 'At Store';
    if (meters < 1000) return '${meters.round()} m';
    return '${(meters / 1000.0).toStringAsFixed(1)} km';
  }

  List<({ShopModel shop, double? meters})> _sortNearestFirst(
    List<ShopModel> outlets,
    ({double latitude, double longitude})? livePos,
    CollectionProvider provider,
  ) {
    final items = outlets.map((s) {
      final d = ShopProximityHelper.distanceMeters(
        shop: s,
        currentPosition: livePos,
      );
      return (shop: s, meters: d);
    }).toList();

    items.sort((a, b) {
      final aNear = ShopProximityHelper.isWithinRadius(a.meters);
      final bNear = ShopProximityHelper.isWithinRadius(b.meters);
      if (aNear != bNear) return aNear ? -1 : 1;

      if (a.meters != null && b.meters != null) {
        final cmp = a.meters!.compareTo(b.meters!);
        if (cmp != 0) return cmp;
      } else if (a.meters != null || b.meters != null) {
        return a.meters != null ? -1 : 1;
      }
      return provider
          .formatOutletDisplay(a.shop.name)
          .toLowerCase()
          .compareTo(provider.formatOutletDisplay(b.shop.name).toLowerCase());
    });
    return items;
  }

  void _fitCameraToOutlets(
    List<ShopModel> outlets,
    ({double latitude, double longitude})? livePos,
  ) {
    final pts = <ll.LatLng>[];
    for (final s in outlets) {
      final c = ShopProximityHelper.resolveShopCoordinates(s);
      if (c != null) pts.add(ll.LatLng(c.latitude, c.longitude));
    }
    if (livePos != null &&
        livePos.latitude != 0.0 &&
        livePos.longitude != 0.0) {
      pts.add(ll.LatLng(livePos.latitude, livePos.longitude));
    }
    if (pts.isEmpty) return;
    try {
      cancelSmoothMapAnimation(_mapController);
      if (pts.length == 1) {
        smoothAnimatedMapMove(
          controller: _mapController,
          vsync: this,
          destLocation: pts.first,
          destZoom: 15.2,
          minZoom: 5.0,
          maxZoom: 20.0,
        );
      } else {
        final bounds = LatLngBounds.fromPoints(pts);
        _mapController.fitCamera(
          CameraFit.bounds(
            bounds: bounds,
            padding: const EdgeInsets.all(56),
            maxZoom: 16.0,
          ),
        );
      }
    } catch (_) {}
  }

  void _focusLatLng(double lat, double lng, {double? zoom}) {
    double nextZoom = zoom ?? 15.5;
    try {
      nextZoom = math.max(_mapController.camera.zoom, nextZoom).clamp(5.0, 20.0);
    } catch (_) {}
    smoothAnimatedMapMove(
      controller: _mapController,
      vsync: this,
      destLocation: ll.LatLng(lat, lng),
      destZoom: nextZoom,
      minZoom: 5.0,
      maxZoom: 20.0,
    );
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthProvider>();
    final provider = context.watch<CollectionProvider>();
    final user = auth.currentUser;
    final allSelected = _selectedOutletsForUser(provider, user);

    // Distinct routes represented among the selected outlets
    final routeMap = <String, String>{};
    for (final s in allSelected) {
      if (s.routeId.isNotEmpty) {
        routeMap[s.routeId] = s.routeName.trim().isNotEmpty
            ? s.routeName.trim()
            : provider.getRouteName(s.routeId);
      }
    }
    final activeRouteFilter =
        _selectedRouteFilterId == 'all' ||
            routeMap.containsKey(_selectedRouteFilterId)
        ? _selectedRouteFilterId
        : 'all';

    final routeFiltered = activeRouteFilter == 'all'
        ? allSelected
        : allSelected.where((s) => s.routeId == activeRouteFilter).toList();

    final q = _searchQuery.trim().toLowerCase();
    final visibleOutlets = routeFiltered.where((s) {
      if (q.isEmpty) return true;
      return MarathiSearchHelper.matches(s.name, q) ||
          MarathiSearchHelper.matches(s.address, q) ||
          MarathiSearchHelper.matches(s.routeName, q) ||
          s.mobileNumber.toLowerCase().contains(q) ||
          s.name.toLowerCase().contains(q);
    }).toList();

    return ValueListenableBuilder<({double latitude, double longitude})?>(
      valueListenable: LocationTrackingService().livePositionNotifier,
      builder: (context, livePos, _) {
        final effectivePos =
            (livePos != null &&
                livePos.latitude != 0.0 &&
                livePos.longitude != 0.0)
            ? livePos
            : (user?.latitude != null &&
                      user?.longitude != null &&
                      user!.latitude != 0.0 &&
                      user.longitude != 0.0
                  ? (latitude: user.latitude!, longitude: user.longitude!)
                  : null);

        final sortedEntries = _sortNearestFirst(
          visibleOutlets,
          effectivePos,
          provider,
        );
        final nearestWithDistance = sortedEntries
            .where((e) => e.meters != null)
            .firstOrNull;

        return Scaffold(
          backgroundColor: AppTheme.background,
          appBar: AppBar(
            backgroundColor: Colors.white,
            foregroundColor: AppTheme.primary,
            elevation: 0,
            surfaceTintColor: Colors.transparent,
            titleSpacing: 14,
            title: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(7),
                  decoration: BoxDecoration(
                    color: const Color(0xFFCCFBF1),
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: const Icon(
                    Icons.location_on_rounded,
                    color: _tealAccent,
                    size: 19,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Outlet Locations',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                          color: AppTheme.primary,
                        ),
                      ),
                      Text(
                        '${user?.plainName ?? "Location"} • ${allSelected.length} selected',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: AppTheme.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            actions: [
              IconButton(
                tooltip: _showSearchBar ? 'Close Search' : 'Search Outlet / Mobile',
                icon: Icon(_showSearchBar ? Icons.search_off_rounded : Icons.search_rounded),
                onPressed: () {
                  setState(() {
                    _showSearchBar = !_showSearchBar;
                    if (!_showSearchBar) {
                      _searchCtrl.clear();
                      _searchQuery = '';
                    }
                  });
                },
              ),
              IconButton(
                tooltip: 'Refresh GPS & Data',
                icon: const Icon(Icons.my_location_rounded, color: _tealAccent),
                onPressed: () async {
                  await LocationTrackingService().captureImmediate(
                    auth: context.read<AuthProvider>(),
                    collectionProvider: context.read<CollectionProvider>(),
                  );
                },
              ),
              IconButton(
                tooltip: 'Sign Out',
                icon: const Icon(Icons.logout_rounded),
                onPressed: () => auth.logout(),
              ),
            ],
            bottom: PreferredSize(
              preferredSize: const Size.fromHeight(1),
              child: Container(height: 1, color: AppTheme.border),
            ),
          ),
          body: SmoothTabStack(
            index: _currentTabIndex,
            builders: [
              (_) => ResponsiveContent(
                maxWidth: 860,
                child: _buildOutletsTab(
                  context: context,
                  provider: provider,
                  auth: auth,
                  allSelected: allSelected,
                  sortedEntries: sortedEntries,
                  nearestWithDistance: nearestWithDistance,
                  routeMap: routeMap,
                  activeRouteFilter: activeRouteFilter,
                  effectivePos: effectivePos,
                ),
              ),
              (_) => _buildRouteMapTab(
                context: context,
                provider: provider,
                allSelected: allSelected,
                sortedEntries: sortedEntries,
                nearestWithDistance: nearestWithDistance,
                routeMap: routeMap,
                activeRouteFilter: activeRouteFilter,
                effectivePos: effectivePos,
              ),
            ],
          ),
          bottomNavigationBar: NavigationBar(
            selectedIndex: _currentTabIndex,
            onDestinationSelected: (idx) {
              setState(() => _currentTabIndex = idx);
              if (idx == 1 && !_initialFitDone) {
                _initialFitDone = true;
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (mounted) {
                    _fitCameraToOutlets(
                      sortedEntries.map((e) => e.shop).toList(),
                      effectivePos,
                    );
                  }
                });
              }
            },
            indicatorColor: _tealAccent.withValues(alpha: 0.14),
            destinations: [
              NavigationDestination(
                key: const ValueKey('location_tab_outlets'),
                icon: const Icon(Icons.storefront_outlined),
                selectedIcon: const Icon(Icons.storefront_rounded, color: _tealAccent),
                label: 'Outlets (${allSelected.length})',
              ),
              const NavigationDestination(
                key: ValueKey('location_tab_map'),
                icon: Icon(Icons.map_outlined),
                selectedIcon: Icon(Icons.map_rounded, color: _tealAccent),
                label: 'Route Map',
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildOutletsTab({
    required BuildContext context,
    required CollectionProvider provider,
    required AuthProvider auth,
    required List<ShopModel> allSelected,
    required List<({ShopModel shop, double? meters})> sortedEntries,
    required ({ShopModel shop, double? meters})? nearestWithDistance,
    required Map<String, String> routeMap,
    required String activeRouteFilter,
    required ({double latitude, double longitude})? effectivePos,
  }) {
    return Column(
      children: [
        NearbyProximityTrigger(
          auth: auth,
          provider: provider,
          hintWhenNearby:
              'Nearest outlets on top • Within 50 m highlighted green',
          hintWhenOffline:
              'GPS off • Tap Refresh Location to see nearest outlet',
        ),

        if (_showSearchBar || _searchQuery.isNotEmpty)
          Container(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
            color: Colors.white,
            child: TextField(
              controller: _searchCtrl,
              autofocus: _showSearchBar && _searchQuery.isEmpty,
              onChanged: (v) => setState(() => _searchQuery = v),
              decoration: InputDecoration(
                hintText: 'Search outlet name, mobile no, address...',
                prefixIcon: const Icon(Icons.search, size: 18),
                isDense: true,
                suffixIcon: _searchQuery.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.clear, size: 16),
                        onPressed: () {
                          _searchCtrl.clear();
                          setState(() => _searchQuery = '');
                        },
                      )
                    : null,
              ),
            ),
          ),

        if (routeMap.length > 1)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 8),
            color: Colors.white,
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  _routeFilterChip('all', 'All (${allSelected.length})'),
                  for (final entry in routeMap.entries) ...[
                    const SizedBox(width: 6),
                    _routeFilterChip(
                      entry.key,
                      '${provider.formatBillingDisplay(entry.value)} (${allSelected.where((s) => s.routeId == entry.key).length})',
                      activeFilter: activeRouteFilter,
                    ),
                  ],
                ],
              ),
            ),
          ),

        if (nearestWithDistance != null)
          _buildNearestSummaryBanner(
            provider: provider,
            nearest: nearestWithDistance,
          ),

        Expanded(
          child: allSelected.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.location_searching_rounded,
                          size: 56,
                          color: Color(0xFF94A3B8),
                        ),
                        const SizedBox(height: 12),
                        const Text(
                          'No Outlets Selected Yet',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                            color: AppTheme.primary,
                          ),
                        ),
                        const SizedBox(height: 6),
                        const Text(
                          'Ask Super Admin to select routes and tick outlets for this Location login.',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 13,
                            color: AppTheme.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                )
              : sortedEntries.isEmpty
                  ? const Center(
                      child: Padding(
                        padding: EdgeInsets.all(24),
                        child: Text(
                          'No selected outlets match your filter.',
                          style: TextStyle(color: AppTheme.textSecondary),
                        ),
                      ),
                    )
                  : ListView.separated(
                      padding: const EdgeInsets.all(12),
                      itemCount: sortedEntries.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 10),
                      itemBuilder: (_, idx) {
                        final item = sortedEntries[idx];
                        final isNearest =
                            nearestWithDistance?.shop.id == item.shop.id;
                        return _buildOutletCard(
                          provider: provider,
                          shop: item.shop,
                          distMeters: item.meters,
                          isNearest: isNearest,
                        );
                      },
                    ),
        ),
      ],
    );
  }

  Widget _routeFilterChip(
    String routeId,
    String label, {
    String? activeFilter,
  }) {
    final current = activeFilter ?? _selectedRouteFilterId;
    final selected = current == routeId;
    return ChoiceChip(
      label: Text(label),
      selected: selected,
      visualDensity: VisualDensity.compact,
      selectedColor: _tealAccent,
      backgroundColor: AppTheme.subtleSurface,
      labelStyle: TextStyle(
        fontSize: 11.5,
        fontWeight: FontWeight.w700,
        color: selected ? Colors.white : AppTheme.primary,
      ),
      side: BorderSide(color: selected ? _tealAccent : AppTheme.border),
      onSelected: (_) => setState(() => _selectedRouteFilterId = routeId),
    );
  }

  Widget _buildNearestSummaryBanner({
    required CollectionProvider provider,
    required ({ShopModel shop, double? meters}) nearest,
  }) {
    final dist = nearest.meters!;
    final isWithin50 = ShopProximityHelper.isWithinRadius(dist);
    final shop = nearest.shop;

    return Container(
      key: const ValueKey('location_nearest_card'),
      margin: const EdgeInsets.fromLTRB(12, 8, 12, 2),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: isWithin50
            ? ShopProximityHelper.nearbyFillColor
            : const Color(0xFFF0FDFA),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isWithin50
              ? ShopProximityHelper.nearbyBorderColor
              : const Color(0xFF99F6E4),
          width: isWithin50 ? 1.5 : 1.0,
        ),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: isWithin50
                  ? const Color(0xFFDCFCE7)
                  : const Color(0xFFCCFBF1),
              borderRadius: BorderRadius.circular(9),
            ),
            child: Icon(
              Icons.near_me_rounded,
              color: isWithin50
                  ? ShopProximityHelper.nearbyAccentColor
                  : _tealAccent,
              size: 19,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  isWithin50
                      ? 'AT NEAREST OUTLET • ${_formatDistance(dist)}'
                      : 'NEAREST OUTLET • ${_formatDistance(dist)}',
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.4,
                    color: isWithin50
                        ? ShopProximityHelper.nearbyAccentColor
                        : _tealAccent,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  provider.formatOutletDisplay(shop.name),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w800,
                    color: AppTheme.primary,
                  ),
                ),
                if (shop.mobileNumber.trim().isNotEmpty ||
                    shop.routeName.trim().isNotEmpty)
                  Text(
                    [
                      if (shop.routeName.trim().isNotEmpty) shop.routeName.trim(),
                      if (shop.mobileNumber.trim().isNotEmpty)
                        'Mob: ${shop.mobileNumber.trim()}',
                    ].join(' • '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 11.5,
                      color: AppTheme.textSecondary,
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 6),
          ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: isWithin50
                  ? ShopProximityHelper.nearbyAccentColor
                  : _tealAccent,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              visualDensity: VisualDensity.compact,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(9),
              ),
            ),
            onPressed: () => _openLocationInGoogleMaps(shop),
            icon: const Icon(Icons.directions_rounded, size: 15),
            label: const Text(
              'Open',
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildOutletCard({
    required CollectionProvider provider,
    required ShopModel shop,
    required double? distMeters,
    required bool isNearest,
  }) {
    final isNearby = ShopProximityHelper.isWithinRadius(distMeters);
    final resolvedCoords = ShopProximityHelper.resolveShopCoordinates(shop);
    final hasGps = resolvedCoords != null || shop.hasLocation;
    final mobile = shop.mobileNumber.trim();
    final routeDisplay = shop.routeName.trim().isNotEmpty
        ? provider.formatBillingDisplay(shop.routeName)
        : provider.formatBillingDisplay(provider.getRouteName(shop.routeId));

    return Container(
      key: ValueKey('location_outlet_card_${shop.id}'),
      padding: const EdgeInsets.all(13),
      decoration: BoxDecoration(
        color: isNearby ? ShopProximityHelper.nearbyFillColor : Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: isNearby
              ? ShopProximityHelper.nearbyBorderColor
              : (isNearest ? const Color(0xFF99F6E4) : AppTheme.border),
          width: isNearby ? 1.7 : 1.0,
        ),
        boxShadow: const [
          BoxShadow(
            color: Color(0x08000000),
            blurRadius: 4,
            offset: Offset(0, 1),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (isNearby || isNearest || distMeters != null) ...[
            Wrap(
              spacing: 6,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (isNearby)
                  NearbyStoreBadge(distanceMeters: distMeters!)
                else if (isNearest && distMeters != null)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 7,
                      vertical: 2.5,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFFCCFBF1),
                      borderRadius: BorderRadius.circular(5),
                      border: Border.all(color: const Color(0xFF99F6E4)),
                    ),
                    child: Text(
                      'NEAREST • ${_formatDistance(distMeters)}',
                      style: const TextStyle(
                        fontSize: 9.5,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF0F766E),
                      ),
                    ),
                  )
                else if (distMeters != null)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 7,
                      vertical: 2.5,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF1F5F9),
                      borderRadius: BorderRadius.circular(5),
                    ),
                    child: Text(
                      _formatDistance(distMeters),
                      style: const TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF475569),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 6),
          ],

          // Header row: Name + Route pill + View on Map
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: isNearby
                      ? const Color(0xFFDCFCE7)
                      : (hasGps
                            ? const Color(0xFFCCFBF1)
                            : const Color(0xFFF1F5F9)),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(
                  hasGps
                      ? Icons.location_on_rounded
                      : Icons.location_off_outlined,
                  color: isNearby
                      ? ShopProximityHelper.nearbyAccentColor
                      : (hasGps ? _tealAccent : const Color(0xFF94A3B8)),
                  size: 21,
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
                        color: AppTheme.primary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      routeDisplay,
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: _tealAccent,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),

          if (shop.address.trim().isNotEmpty ||
              (shop.ownerName ?? '').trim().isNotEmpty) ...[
            const SizedBox(height: 8),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(
                  Icons.place_outlined,
                  size: 14,
                  color: AppTheme.textSecondary,
                ),
                const SizedBox(width: 5),
                Expanded(
                  child: Text(
                    [
                      if ((shop.ownerName ?? '').trim().isNotEmpty)
                        shop.ownerName!.trim(),
                      if (shop.address.trim().isNotEmpty) shop.address.trim(),
                    ].join(' • '),
                    style: const TextStyle(
                      fontSize: 12.5,
                      color: AppTheme.textSecondary,
                    ),
                  ),
                ),
              ],
            ),
          ],

          // Mobile Number row
          const SizedBox(height: 6),
          Row(
            children: [
              const Icon(
                Icons.phone_outlined,
                size: 14,
                color: AppTheme.textSecondary,
              ),
              const SizedBox(width: 5),
              Expanded(
                child: Text(
                  mobile.isNotEmpty ? mobile : 'No mobile number saved',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight:
                        mobile.isNotEmpty ? FontWeight.w700 : FontWeight.w500,
                    color: mobile.isNotEmpty
                        ? AppTheme.primary
                        : AppTheme.textSecondary,
                  ),
                ),
              ),
              if (mobile.isNotEmpty)
                IconButton(
                  tooltip: 'Copy Mobile No',
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.copy_rounded, size: 15),
                  onPressed: () => _copyMobile(mobile),
                ),
            ],
          ),

          // Location Coordinates status line
          const SizedBox(height: 4),
          Row(
            children: [
              Icon(
                hasGps ? Icons.gps_fixed_rounded : Icons.gps_not_fixed_rounded,
                size: 13.5,
                color: hasGps ? const Color(0xFF15803D) : const Color(0xFFD97706),
              ),
              const SizedBox(width: 5),
              Expanded(
                child: Text(
                  resolvedCoords != null
                      ? '${resolvedCoords.latitude.toStringAsFixed(5)}, ${resolvedCoords.longitude.toStringAsFixed(5)}'
                      : (shop.hasLocation
                            ? (shop.locationUrl ?? 'Saved Map Link')
                            : 'No GPS coordinates saved yet'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: hasGps
                        ? const Color(0xFF15803D)
                        : const Color(0xFFB45309),
                  ),
                ),
              ),
            ],
          ),

          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (mobile.isNotEmpty)
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: const Color(0xFF15803D),
                    side: const BorderSide(color: Color(0xFF86EFAC)),
                    backgroundColor: const Color(0xFFF0FDF4),
                    visualDensity: VisualDensity.compact,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(9),
                    ),
                  ),
                  icon: const Icon(Icons.call_rounded, size: 15),
                  label: const Text(
                    'Call',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                  ),
                  onPressed: () => _callOutlet(mobile),
                ),
              ElevatedButton.icon(
                key: ValueKey('location_open_map_${shop.id}'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: isNearby
                      ? ShopProximityHelper.nearbyAccentColor
                      : _tealAccent,
                  foregroundColor: Colors.white,
                  visualDensity: VisualDensity.compact,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(9),
                  ),
                ),
                icon: const Icon(Icons.open_in_new_rounded, size: 15),
                label: Text(
                  hasGps ? 'Open Location' : 'Search Maps',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                onPressed: () => _openLocationInGoogleMaps(shop),
              ),
              if (resolvedCoords != null)
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppTheme.primary,
                    visualDensity: VisualDensity.compact,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(9),
                    ),
                  ),
                  icon: const Icon(Icons.map_outlined, size: 15),
                  label: const Text(
                    'On Route Map',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                  ),
                  onPressed: () {
                    setState(() {
                      _selectedMapShopId = shop.id;
                      _currentTabIndex = 1;
                    });
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      if (mounted) {
                        _focusLatLng(
                          resolvedCoords.latitude,
                          resolvedCoords.longitude,
                          zoom: 16.0,
                        );
                      }
                    });
                  },
                ),
              if (!hasGps)
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: const Color(0xFFD97706),
                    side: const BorderSide(color: Color(0xFFFCD34D)),
                    visualDensity: VisualDensity.compact,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(9),
                    ),
                  ),
                  icon: const Icon(Icons.add_location_alt_outlined, size: 15),
                  label: const Text(
                    'Save My GPS',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                  ),
                  onPressed: () => _captureShopGps(shop),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildRouteMapTab({
    required BuildContext context,
    required CollectionProvider provider,
    required List<ShopModel> allSelected,
    required List<({ShopModel shop, double? meters})> sortedEntries,
    required ({ShopModel shop, double? meters})? nearestWithDistance,
    required Map<String, String> routeMap,
    required String activeRouteFilter,
    required ({double latitude, double longitude})? effectivePos,
  }) {
    final mappedEntries = <({
      ShopModel shop,
      ll.LatLng coords,
      double? meters,
    })>[
      for (final e in sortedEntries)
        if (ShopProximityHelper.resolveShopCoordinates(e.shop) case final c?)
          (
            shop: e.shop,
            coords: ll.LatLng(c.latitude, c.longitude),
            meters: e.meters,
          ),
    ];

    final hasLiveGps = effectivePos != null &&
        effectivePos.latitude != 0.0 &&
        effectivePos.longitude != 0.0;

    final ll.LatLng initialCenter = hasLiveGps
        ? ll.LatLng(effectivePos.latitude, effectivePos.longitude)
        : (mappedEntries.isNotEmpty
              ? mappedEntries.first.coords
              : const ll.LatLng(18.8567, 73.8847));

    final routePlan = _isRouteActive
        ? RouteGuidanceHelper.buildPlan(
            candidates: mappedEntries.map((e) => e.shop).toList(),
            getCoords: (s) {
              final c = ShopProximityHelper.resolveShopCoordinates(s);
              return c == null ? null : ll.LatLng(c.latitude, c.longitude);
            },
            livePosition: effectivePos,
            visitedShopIds: _visitedRouteShopIds,
            formatShopName: provider.formatOutletDisplay,
          )
        : null;
    final stopNumByShopId = <String, int>{
      if (routePlan != null)
        for (final st in routePlan.stops) st.shop.id: st.stepNumber,
    };

    final selectedEntry = _selectedMapShopId == null
        ? null
        : mappedEntries
              .where((e) => e.shop.id == _selectedMapShopId)
              .firstOrNull;
    final activeBottomEntry = selectedEntry ??
        mappedEntries.where((e) => ShopProximityHelper.isWithinRadius(e.meters)).firstOrNull ??
        mappedEntries.firstOrNull;

    if (allSelected.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: const [
              Icon(Icons.map_outlined, size: 56, color: Color(0xFF94A3B8)),
              SizedBox(height: 12),
              Text(
                'No Selected Outlets for Map',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                  color: AppTheme.primary,
                ),
              ),
              SizedBox(height: 6),
              Text(
                'Only outlets ticked by Super Admin appear on your Route Map.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 13, color: AppTheme.textSecondary),
              ),
            ],
          ),
        ),
      );
    }

    return Stack(
      children: [
        SmoothGoogleMapSurface(
          controller: _mapController,
          minZoom: 5.0,
          maxZoom: 20.0,
          child: FlutterMap(
            mapController: _mapController,
            options: MapOptions(
              initialCenter: initialCenter,
              initialZoom: 13.5,
              minZoom: 5.0,
              maxZoom: 20.0,
              backgroundColor: const Color(0xFFEBEAE4),
              interactionOptions: kSmoothMapInteractionOptions,
              onTap: (_, _) {
                if (_selectedMapShopId != null) {
                  setState(() => _selectedMapShopId = null);
                }
              },
            ),
            children: [
              buildSmoothMapTileLayer(style: _mapStyle, maxZoom: 20),
              if (routePlan != null && !routePlan.isEmpty)
                PolylineLayer(
                  polylines: RouteGuidanceHelper.buildPolylines(routePlan),
                ),
              MarkerLayer(
                markers: [
                  ...mappedEntries.map((entry) {
                    final s = entry.shop;
                    final pos = entry.coords;
                    final isNearby =
                        ShopProximityHelper.isWithinRadius(entry.meters);
                    final isSelected = _selectedMapShopId == s.id;
                    final stopNum = stopNumByShopId[s.id];
                    final isVisited = _visitedRouteShopIds.contains(s.id);
                    final isNextStop = stopNum == 1;

                    return buildFixedOutletMarker(
                      tapKey: ValueKey('location_map_marker_${s.id}'),
                      point: pos,
                      name: provider.formatOutletDisplay(s.name),
                      isSelected: isSelected,
                      isNearby: isNearby,
                      isCompleted: _isRouteActive && isVisited,
                      routeStopNumber: stopNum,
                      isActiveRouteStop: isNextStop,
                      baseColor: _tealAccent,
                      showLabel: _zoomLabelCtrl.showZoomedLabels ||
                          isNearby ||
                          isNextStop ||
                          mappedEntries.length <= 12,
                      onTap: () {
                        setState(() => _selectedMapShopId = s.id);
                        _focusLatLng(pos.latitude, pos.longitude);
                      },
                    );
                  }),
                  if (hasLiveGps)
                    buildFixedLiveLocationMarker(
                      ll.LatLng(
                        effectivePos.latitude,
                        effectivePos.longitude,
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),

        // Top HUD
        Positioned(
          top: 10,
          left: 10,
          right: 10,
          child: SafeArea(
            bottom: false,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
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
                              color: Colors.white.withValues(alpha: 0.94),
                              borderRadius: BorderRadius.circular(18),
                              boxShadow: const [
                                BoxShadow(color: Colors.black12, blurRadius: 5),
                              ],
                            ),
                            child: Text(
                              '${mappedEntries.length}/${sortedEntries.length} Selected on Map',
                              style: const TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w800,
                                color: AppTheme.primary,
                              ),
                            ),
                          ),
                          if (mappedEntries.isNotEmpty)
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
                                  candidates:
                                      mappedEntries.map((e) => e.shop).toList(),
                                  getCoords: (s) {
                                    final c =
                                        ShopProximityHelper.resolveShopCoordinates(
                                            s);
                                    return c == null
                                        ? null
                                        : ll.LatLng(c.latitude, c.longitude);
                                  },
                                  livePosition: effectivePos,
                                  formatShopName: provider.formatOutletDisplay,
                                );
                                setState(() {
                                  _isRouteActive = true;
                                  _visitedRouteShopIds.clear();
                                  _initialRouteTotalCount = initial.stops.length;
                                  _selectedMapShopId =
                                      initial.nextStop?.shop.id;
                                });
                                if (initial.nextStop != null) {
                                  _focusLatLng(
                                    initial.nextStop!.coords.latitude,
                                    initial.nextStop!.coords.longitude,
                                    zoom: 15.0,
                                  );
                                }
                              },
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 6),
                    GoogleMapStylePill(
                      currentStyle: _mapStyle,
                      onChanged: (s) => setState(() => _mapStyle = s),
                    ),
                  ],
                ),
                if (nearestWithDistance != null) ...[
                  const SizedBox(height: 8),
                  Builder(
                    builder: (_) {
                      final n = nearestWithDistance;
                      final nearCoords =
                          ShopProximityHelper.resolveShopCoordinates(n.shop);
                      final within50 =
                          ShopProximityHelper.isWithinRadius(n.meters);
                      return InkWell(
                        onTap: nearCoords == null
                            ? null
                            : () {
                                setState(() => _selectedMapShopId = n.shop.id);
                                _focusLatLng(
                                  nearCoords.latitude,
                                  nearCoords.longitude,
                                  zoom: 16.0,
                                );
                              },
                        borderRadius: BorderRadius.circular(14),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 6,
                          ),
                          decoration: BoxDecoration(
                            color: within50
                                ? ShopProximityHelper.nearbyFillColor
                                : Colors.white.withValues(alpha: 0.94),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: within50
                                  ? ShopProximityHelper.nearbyBorderColor
                                  : const Color(0xFF99F6E4),
                            ),
                            boxShadow: const [
                              BoxShadow(color: Colors.black12, blurRadius: 5),
                            ],
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.near_me_rounded,
                                size: 14,
                                color: within50
                                    ? ShopProximityHelper.nearbyAccentColor
                                    : _tealAccent,
                              ),
                              const SizedBox(width: 6),
                              Flexible(
                                child: Text(
                                  'Nearest: ${provider.formatOutletDisplay(n.shop.name)} • ${_formatDistance(n.meters!)}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w800,
                                    color: within50
                                        ? ShopProximityHelper.nearbyAccentColor
                                        : const Color(0xFF0F766E),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ],
              ],
            ),
          ),
        ),

        // Bottom controls + selected/nearest outlet card with Open Location button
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
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    if (mappedEntries.isNotEmpty)
                      FloatingActionButton.small(
                        heroTag: 'loc_fit_all_btn',
                        backgroundColor: Colors.white,
                        foregroundColor: AppTheme.primary,
                        tooltip: 'Fit All Selected Outlets',
                        onPressed: () => _fitCameraToOutlets(
                          mappedEntries.map((e) => e.shop).toList(),
                          effectivePos,
                        ),
                        child: const Icon(Icons.fit_screen_rounded, size: 19),
                      ),
                    if (hasLiveGps) ...[
                      const SizedBox(width: 8),
                      FloatingActionButton.small(
                        heroTag: 'loc_my_pos_btn',
                        backgroundColor: Colors.white,
                        foregroundColor: const Color(0xFF1A73E8),
                        tooltip: 'My Location',
                        onPressed: () => _focusLatLng(
                          effectivePos.latitude,
                          effectivePos.longitude,
                          zoom: 15.5,
                        ),
                        child: const Icon(Icons.my_location_rounded, size: 19),
                      ),
                    ],
                    const SizedBox(width: 8),
                    MapZoomControlPill(
                      horizontal: true,
                      onZoomIn: () => smoothStepMapZoom(
                        controller: _mapController,
                        vsync: this,
                        deltaZoom: 1.0,
                        minZoom: 5.0,
                      ),
                      onZoomOut: () => smoothStepMapZoom(
                        controller: _mapController,
                        vsync: this,
                        deltaZoom: -1.0,
                        minZoom: 5.0,
                      ),
                    ),
                  ],
                ),
                if (_isRouteActive && routePlan != null) ...[
                  const SizedBox(height: 10),
                  RouteGuidanceBottomCard(
                    plan: routePlan,
                    totalPlannedCount: _initialRouteTotalCount > 0
                        ? _initialRouteTotalCount
                        : mappedEntries.length,
                    formatShopName: provider.formatOutletDisplay,
                    onFitRoute: () => _fitCameraToOutlets(
                      routePlan.stops.map((s) => s.shop).toList(),
                      effectivePos,
                    ),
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
                        setState(() => _selectedMapShopId = stop.shop.id);
                        _focusLatLng(
                          stop.coords.latitude,
                          stop.coords.longitude,
                          zoom: 16.0,
                        );
                      },
                    ),
                    secondaryAction: (routePlan.nextStop?.shop.mobileNumber
                                .trim()
                                .isNotEmpty ??
                            false)
                        ? OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              foregroundColor: const Color(0xFF15803D),
                              side: const BorderSide(color: Color(0xFF86EFAC)),
                              backgroundColor: Colors.white,
                              visualDensity: VisualDensity.compact,
                            ),
                            icon: const Icon(Icons.call_rounded, size: 15),
                            label: const Text(
                              'Call',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            onPressed: () =>
                                _callOutlet(routePlan.nextStop!.shop.mobileNumber),
                          )
                        : null,
                    onMarkDoneNext: () {
                      final doneStop = routePlan.nextStop;
                      if (doneStop == null) return;
                      setState(() {
                        _visitedRouteShopIds.add(doneStop.shop.id);
                      });
                      final nextPlan = RouteGuidanceHelper.buildPlan(
                        candidates: mappedEntries.map((e) => e.shop).toList(),
                        getCoords: (s) {
                          final c = ShopProximityHelper.resolveShopCoordinates(s);
                          return c == null
                              ? null
                              : ll.LatLng(c.latitude, c.longitude);
                        },
                        livePosition: (
                          latitude: doneStop.coords.latitude,
                          longitude: doneStop.coords.longitude,
                        ),
                        visitedShopIds: _visitedRouteShopIds,
                        formatShopName: provider.formatOutletDisplay,
                      );
                      setState(() {
                        _selectedMapShopId = nextPlan.nextStop?.shop.id;
                      });
                      if (nextPlan.nextStop != null) {
                        _focusLatLng(
                          nextPlan.nextStop!.coords.latitude,
                          nextPlan.nextStop!.coords.longitude,
                          zoom: 15.5,
                        );
                      }
                    },
                  ),
                ] else if (activeBottomEntry != null) ...[
                  const SizedBox(height: 10),
                  _buildMapBottomOutletCard(
                    provider: provider,
                    entry: activeBottomEntry,
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildMapBottomOutletCard({
    required CollectionProvider provider,
    required ({ShopModel shop, ll.LatLng coords, double? meters}) entry,
  }) {
    final shop = entry.shop;
    final dist = entry.meters;
    final isNearby = ShopProximityHelper.isWithinRadius(dist);
    final mobile = shop.mobileNumber.trim();

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: isNearby
            ? ShopProximityHelper.nearbyFillColor
            : Colors.white.withValues(alpha: 0.96),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: isNearby
              ? ShopProximityHelper.nearbyBorderColor
              : AppTheme.border,
          width: isNearby ? 1.6 : 1.0,
        ),
        boxShadow: const [
          BoxShadow(color: Colors.black26, blurRadius: 8, offset: Offset(0, 2)),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      provider.formatOutletDisplay(shop.name),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w800,
                        color: AppTheme.primary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      [
                        if (shop.routeName.trim().isNotEmpty)
                          shop.routeName.trim(),
                        if (mobile.isNotEmpty) 'Mob: $mobile',
                        if (shop.address.trim().isNotEmpty)
                          shop.address.trim(),
                      ].join(' • '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 11.5,
                        color: AppTheme.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              if (dist != null) ...[
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: isNearby
                        ? const Color(0xFFDCFCE7)
                        : const Color(0xFFCCFBF1),
                    borderRadius: BorderRadius.circular(7),
                    border: Border.all(
                      color: isNearby
                          ? ShopProximityHelper.nearbyBorderColor
                          : const Color(0xFF99F6E4),
                    ),
                  ),
                  child: Text(
                    isNearby
                        ? 'NEARBY • ${_formatDistance(dist)}'
                        : _formatDistance(dist),
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w800,
                      color: isNearby
                          ? ShopProximityHelper.nearbyAccentColor
                          : const Color(0xFF0F766E),
                    ),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              if (mobile.isNotEmpty) ...[
                Expanded(
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: const Color(0xFF15803D),
                      side: const BorderSide(color: Color(0xFF86EFAC)),
                      backgroundColor: Colors.white,
                      visualDensity: VisualDensity.compact,
                    ),
                    icon: const Icon(Icons.call_rounded, size: 15),
                    label: Text(
                      mobile,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    onPressed: () => _callOutlet(mobile),
                  ),
                ),
                const SizedBox(width: 8),
              ],
              Expanded(
                child: ElevatedButton.icon(
                  key: const ValueKey('location_map_open_btn'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: isNearby
                        ? ShopProximityHelper.nearbyAccentColor
                        : _tealAccent,
                    foregroundColor: Colors.white,
                    visualDensity: VisualDensity.compact,
                  ),
                  icon: const Icon(Icons.open_in_new_rounded, size: 15),
                  label: const Text(
                    'Open Location',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                  ),
                  onPressed: () => _openLocationInGoogleMaps(shop),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
