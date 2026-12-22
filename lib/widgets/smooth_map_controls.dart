import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:url_launcher/url_launcher.dart';

import '../models/shop_model.dart';

/// Google Maps visual styles:
/// - [street]: Google Maps Road/Street detail (`lyrs=m`).
/// - [satellite]: Google Maps Hybrid Satellite view (`lyrs=y`).
enum SmoothMapStyle { street, satellite }

/// Shared map interaction settings tuned for mobile touchscreens & web:
/// - Disables 2-finger rotation so pinch-zoom never spins the map sideways.
/// - Disables the gesture race lockout so 2-finger pinch-zoom responds at once.
/// - Omits doubleTapDragZoom so quick taps followed by a pan/pinch never lock into vertical-only zoom.
const InteractionOptions kSmoothMapInteractionOptions = InteractionOptions(
  flags: InteractiveFlag.drag |
      InteractiveFlag.pinchZoom |
      InteractiveFlag.pinchMove |
      InteractiveFlag.doubleTapZoom |
      InteractiveFlag.scrollWheelZoom |
      InteractiveFlag.flingAnimation,
  enableMultiFingerGestureRace: false,
  pinchZoomThreshold: 0.05,
  pinchMoveThreshold: 8.0,
  scrollWheelVelocity: 0.003,
  flingAnimationDampingRatio: 5.5,
);

/// Quantizes camera zoom to the discrete cluster breakpoints used by [clusterMapShops]
/// so continuous 2-finger pinch-zooming never tears down or rebuilds marker widgets mid-pinch.
double quantizeMapZoomTier(double zoom) {
  if (zoom < 12.8) return 11.5;
  if (zoom < 14.3) return 13.5;
  if (zoom < 15.6) return 15.0;
  if (zoom < 17.0) return 16.2;
  return 18.0;
}

/// Wraps a [FlutterMap] to support browser trackpad 2-finger pinch (`PointerScaleEvent`),
/// which Flutter Web dispatches when pinching on a trackpad but `flutter_map` 8.x omits.
class SmoothGoogleMapSurface extends StatelessWidget {
  final MapController controller;
  final double minZoom;
  final double maxZoom;
  final Widget child;

  const SmoothGoogleMapSurface({
    super.key,
    required this.controller,
    required this.child,
    this.minZoom = 5.0,
    this.maxZoom = 20.0,
  });

  @override
  Widget build(BuildContext context) {
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerSignal: (event) {
        if (event is PointerScaleEvent && event.scale > 0 && event.scale != 1.0) {
          GestureBinding.instance.pointerSignalResolver.register(event, (resolved) {
            final scaleEvent = resolved as PointerScaleEvent;
            try {
              final cam = controller.camera;
              final zoomDelta = math.log(scaleEvent.scale) / math.ln2;
              final nextZoom = (cam.zoom + zoomDelta).clamp(minZoom, maxZoom);
              if (nextZoom != cam.zoom) {
                final nextCenter = cam.focusedZoomCenter(scaleEvent.localPosition, nextZoom);
                cancelSmoothMapAnimation(controller);
                controller.move(nextCenter, nextZoom);
              }
            } catch (_) {}
          });
        }
      },
      child: child,
    );
  }
}

/// Shared Google Maps multi-subdomain tile layer (Google Road `lyrs=m` or Satellite Hybrid `lyrs=y`)
/// with generous tile buffering & smooth fade-in for glitch-free panning and zooming.
TileLayer buildSmoothMapTileLayer({
  SmoothMapStyle? style,
  bool isSatellite = false,
  double maxZoom = 20.0,
}) {
  final effectiveStyle =
      style ?? (isSatellite ? SmoothMapStyle.satellite : SmoothMapStyle.street);

  switch (effectiveStyle) {
    case SmoothMapStyle.satellite:
      return TileLayer(
        key: const ValueKey('tile_layer_google_satellite'),
        urlTemplate: 'https://{s}.google.com/vt/lyrs=y&x={x}&y={y}&z={z}',
        subdomains: const ['mt0', 'mt1', 'mt2', 'mt3'],
        userAgentPackageName: 'com.purva.dailycollection',
        minZoom: 0,
        maxZoom: maxZoom,
        maxNativeZoom: 20,
        keepBuffer: 6,
        panBuffer: 1,
        tileDisplay: const TileDisplay.fadeIn(
          duration: Duration(milliseconds: 80),
        ),
        evictErrorTileStrategy: EvictErrorTileStrategy.dispose,
      );
    case SmoothMapStyle.street:
      return TileLayer(
        key: const ValueKey('tile_layer_google_street'),
        urlTemplate: 'https://{s}.google.com/vt/lyrs=m&x={x}&y={y}&z={z}',
        subdomains: const ['mt0', 'mt1', 'mt2', 'mt3'],
        userAgentPackageName: 'com.purva.dailycollection',
        minZoom: 0,
        maxZoom: maxZoom,
        maxNativeZoom: 20,
        keepBuffer: 6,
        panBuffer: 1,
        tileDisplay: const TileDisplay.fadeIn(
          duration: Duration(milliseconds: 80),
        ),
        evictErrorTileStrategy: EvictErrorTileStrategy.dispose,
      );
  }
}

final Expando<AnimationController> _activeMapAnimations =
    Expando<AnimationController>('active_map_anim');

/// Cancels and disposes any in-flight camera animation for [controller].
/// Call from `State.dispose()` before disposing [controller].
void cancelSmoothMapAnimation(MapController controller) {
  final prev = _activeMapAnimations[controller];
  if (prev != null) {
    _activeMapAnimations[controller] = null;
    prev.stop();
    prev.dispose();
  }
}

/// Smoothly animates a [MapController] to [destLocation] and [destZoom].
void smoothAnimatedMapMove({
  required MapController controller,
  required TickerProvider vsync,
  required LatLng destLocation,
  required double destZoom,
  double minZoom = 5.0,
  double maxZoom = 20.0,
}) {
  cancelSmoothMapAnimation(controller);
  final targetZoom = destZoom.clamp(minZoom, maxZoom);
  LatLng startCenter;
  double startZoom;
  try {
    startCenter = controller.camera.center;
    startZoom = controller.camera.zoom;
  } catch (_) {
    try {
      controller.move(destLocation, targetZoom);
    } catch (_) {}
    return;
  }

  final latTween = Tween<double>(begin: startCenter.latitude, end: destLocation.latitude);
  final lngTween = Tween<double>(begin: startCenter.longitude, end: destLocation.longitude);
  final zoomTween = Tween<double>(begin: startZoom, end: targetZoom);

  final animController = AnimationController(
    duration: const Duration(milliseconds: 240),
    vsync: vsync,
  );
  _activeMapAnimations[controller] = animController;
  final animation = CurvedAnimation(parent: animController, curve: Curves.easeOutCubic);

  animController.addListener(() {
    try {
      controller.move(
        LatLng(latTween.evaluate(animation), lngTween.evaluate(animation)),
        zoomTween.evaluate(animation),
      );
    } catch (_) {}
  });

  animController.addStatusListener((status) {
    if (status == AnimationStatus.completed || status == AnimationStatus.dismissed) {
      if (identical(_activeMapAnimations[controller], animController)) {
        _activeMapAnimations[controller] = null;
      }
      animation.dispose();
      animController.dispose();
    }
  });

  animController.forward();
}

/// Smoothly steps the current map zoom level by [deltaZoom] (e.g. +1.0 or -1.0).
void smoothStepMapZoom({
  required MapController controller,
  required TickerProvider vsync,
  required double deltaZoom,
  double minZoom = 5.0,
  double maxZoom = 20.0,
}) {
  try {
    final cam = controller.camera;
    smoothAnimatedMapMove(
      controller: controller,
      vsync: vsync,
      destLocation: cam.center,
      destZoom: (cam.zoom + deltaZoom).clamp(minZoom, maxZoom),
      minZoom: minZoom,
      maxZoom: maxZoom,
    );
  } catch (_) {}
}

/// Spatial cluster of shops for clean, overlap-free Apple-Maps-style display.
class ShopMapCluster {
  final LatLng center;
  final List<ShopModel> shops;
  final int completedCount;

  const ShopMapCluster({
    required this.center,
    required this.shops,
    required this.completedCount,
  });

  bool get isSingle => shops.length == 1;
  ShopModel get firstShop => shops.first;
}

/// Groups nearby outlets into spatial grid clusters so dense markets
/// (e.g., 40+ shops in Chakan) never pile overlapping text cards on top of each other.
List<ShopMapCluster> clusterMapShops(
  List<ShopModel> shops,
  double zoom,
  LatLng Function(ShopModel shop) getLatLng, {
  Set<String> bookedShopIds = const {},
  String? selectedShopId,
}) {
  if (shops.isEmpty) return const [];

  final double cellDeg;
  if (zoom < 12.8) {
    cellDeg = 0.018;
  } else if (zoom < 14.3) {
    cellDeg = 0.0065;
  } else if (zoom < 15.6) {
    cellDeg = 0.0022;
  } else if (zoom < 17.0) {
    cellDeg = 0.00055;
  } else {
    cellDeg = 0.00010;
  }

  final buckets = <String, List<ShopModel>>{};
  ShopModel? selectedShop;
  for (final s in shops) {
    if (selectedShopId != null && s.id == selectedShopId) {
      selectedShop = s;
      continue;
    }
    final pos = getLatLng(s);
    final gx = (pos.latitude / cellDeg).floor();
    final gy = (pos.longitude / cellDeg).floor();
    buckets.putIfAbsent('$gx:$gy', () => []).add(s);
  }

  final clusters = <ShopMapCluster>[];
  for (final group in buckets.values) {
    double sumLat = 0;
    double sumLng = 0;
    int done = 0;
    for (final s in group) {
      final pos = getLatLng(s);
      sumLat += pos.latitude;
      sumLng += pos.longitude;
      if (bookedShopIds.contains(s.id)) done++;
    }
    clusters.add(
      ShopMapCluster(
        center: LatLng(sumLat / group.length, sumLng / group.length),
        shops: group,
        completedCount: done,
      ),
    );
  }

  if (selectedShop != null) {
    final pos = getLatLng(selectedShop);
    clusters.add(
      ShopMapCluster(
        center: pos,
        shops: [selectedShop],
        completedCount: bookedShopIds.contains(selectedShop.id) ? 1 : 0,
      ),
    );
  }
  return clusters;
}

/// Finds the closest pending/target shop from [origin] using Haversine distance.
({ShopModel shop, double distanceKm})? findNearestShop({
  required LatLng origin,
  required List<ShopModel> candidates,
  required LatLng Function(ShopModel shop) getLatLng,
}) {
  if (candidates.isEmpty) return null;
  ShopModel? best;
  double bestDist = double.infinity;
  for (final s in candidates) {
    final p = getLatLng(s);
    final d = _haversineKm(origin.latitude, origin.longitude, p.latitude, p.longitude);
    if (d < bestDist) {
      bestDist = d;
      best = s;
    }
  }
  if (best == null) return null;
  return (shop: best, distanceKm: bestDist);
}

double _haversineKm(double lat1, double lon1, double lat2, double lon2) {
  const r = 6371.0;
  final dLat = (lat2 - lat1) * math.pi / 180.0;
  final dLon = (lon2 - lon1) * math.pi / 180.0;
  final a = math.sin(dLat / 2) * math.sin(dLat / 2) +
      math.cos(lat1 * math.pi / 180.0) *
          math.cos(lat2 * math.pi / 180.0) *
          math.sin(dLon / 2) *
          math.sin(dLon / 2);
  final c = 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a));
  return r * c;
}

/// Launches Google Maps externally for turn-by-turn directions.
Future<void> launchExternalDirections({
  required double lat,
  required double lng,
  String? label,
  String? existingMapsUrl,
}) async {
  final encodedLabel = Uri.encodeComponent((label ?? '').trim());
  final Uri uri;
  if (existingMapsUrl != null && existingMapsUrl.trim().isNotEmpty) {
    uri = Uri.parse(existingMapsUrl);
  } else {
    uri = Uri.parse(
      encodedLabel.isNotEmpty
          ? 'https://maps.google.com/?q=$encodedLabel%20$lat,$lng'
          : 'https://maps.google.com/?q=$lat,$lng',
    );
  }
  try {
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  } catch (_) {}
}

/// Renders a Google-Maps-style circular cluster badge showing aggregated outlet count.
Widget buildClusterMarkerWidget({
  required int count,
  required int completedCount,
  Color primaryColor = const Color(0xFF1A73E8),
}) {
  final allDone = completedCount > 0 && completedCount == count;
  final bg = allDone ? const Color(0xFF16A34A) : primaryColor;
  return Container(
    width: 38,
    height: 38,
    decoration: BoxDecoration(
      color: bg,
      shape: BoxShape.circle,
      border: Border.all(color: Colors.white, width: 2.5),
      boxShadow: const [
        BoxShadow(color: Colors.black26, blurRadius: 6, offset: Offset(0, 2)),
      ],
    ),
    child: Center(
      child: Text(
        '$count',
        style: const TextStyle(
          color: Colors.white,
          fontSize: 12.5,
          fontWeight: FontWeight.w800,
        ),
      ),
    ),
  );
}

/// Renders a crisp Google-Maps-style shop pin:
/// - Clean circular icon pin at street/overview zooms (prevents text pile-ups)
/// - Crisp pill name badge at high zoom (`>= 15.6`) or when selected.
Widget buildGoogleStyleShopPin({
  required String name,
  required double zoom,
  required bool isSelected,
  bool isCompleted = false,
  int badgeCount = 0,
  Color activeColor = const Color(0xFF1A73E8),
}) {
  final showLabel = isSelected || zoom >= 12.0;
  final pinColor = isSelected
      ? const Color(0xFF0F172A)
      : (isCompleted ? const Color(0xFF16A34A) : activeColor);

  return Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      if (showLabel) ...[
        Container(
          constraints: const BoxConstraints(maxWidth: 116),
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
          decoration: BoxDecoration(
            color: isSelected
                ? const Color(0xFF0F172A)
                : Colors.white.withValues(alpha: 0.96),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: isSelected
                  ? const Color(0xFF38BDF8)
                  : pinColor.withValues(alpha: 0.7),
              width: isSelected ? 1.8 : 1.2,
            ),
            boxShadow: const [
              BoxShadow(color: Colors.black26, blurRadius: 4, offset: Offset(0, 1.5)),
            ],
          ),
          child: Text(
            name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w700,
              color: isSelected ? Colors.white : const Color(0xFF0F172A),
            ),
          ),
        ),
        const SizedBox(height: 2),
      ],
      Stack(
        clipBehavior: Clip.none,
        children: [
          Container(
            width: isSelected ? 34 : 28,
            height: isSelected ? 34 : 28,
            decoration: BoxDecoration(
              color: pinColor,
              shape: BoxShape.circle,
              border: Border.all(color: Colors.white, width: 2),
              boxShadow: const [
                BoxShadow(color: Colors.black26, blurRadius: 4, offset: Offset(0, 2)),
              ],
            ),
            child: Icon(
              isCompleted ? Icons.check_rounded : Icons.storefront_rounded,
              size: isSelected ? 18 : 15,
              color: Colors.white,
            ),
          ),
          if (badgeCount > 0)
            Positioned(
              right: -4,
              top: -4,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                decoration: BoxDecoration(
                  color: const Color(0xFFDC2626),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: Colors.white, width: 1.2),
                ),
                child: Text(
                  '$badgeCount',
                  style: const TextStyle(
                    fontSize: 8.5,
                    fontWeight: FontWeight.w800,
                    color: Colors.white,
                  ),
                ),
              ),
            ),
        ],
      ),
    ],
  );
}

/// Sleek Google Maps segmented switcher pill (`Map` / `Sat`).
class GoogleMapStylePill extends StatelessWidget {
  final SmoothMapStyle currentStyle;
  final ValueChanged<SmoothMapStyle> onChanged;

  const GoogleMapStylePill({
    super.key,
    required this.currentStyle,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      elevation: 3,
      color: Colors.white.withValues(alpha: 0.94),
      borderRadius: BorderRadius.circular(18),
      child: Padding(
        padding: const EdgeInsets.all(3),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _btn('Map', SmoothMapStyle.street, Icons.map_rounded),
            _btn('Sat', SmoothMapStyle.satellite, Icons.satellite_alt_rounded),
          ],
        ),
      ),
    );
  }

  Widget _btn(String label, SmoothMapStyle style, IconData icon) {
    final active = currentStyle == style;
    return InkWell(
      onTap: () => onChanged(style),
      borderRadius: BorderRadius.circular(14),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: active ? const Color(0xFF1A73E8) : Colors.transparent,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 13,
              color: active ? Colors.white : const Color(0xFF475569),
            ),
            const SizedBox(width: 4),
            Text(
              label,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: active ? Colors.white : const Color(0xFF334155),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Sleek Google/Apple Maps `+` / `-` zoom rocker pill for one-handed mobile use.
class MapZoomControlPill extends StatelessWidget {
  final VoidCallback onZoomIn;
  final VoidCallback onZoomOut;
  final bool horizontal;

  const MapZoomControlPill({
    super.key,
    required this.onZoomIn,
    required this.onZoomOut,
    this.horizontal = false,
  });

  @override
  Widget build(BuildContext context) {
    final zoomInBtn = Tooltip(
      message: 'Zoom In',
      child: InkWell(
        onTap: onZoomIn,
        borderRadius: horizontal
            ? const BorderRadius.horizontal(right: Radius.circular(12))
            : const BorderRadius.vertical(top: Radius.circular(12)),
        child: const SizedBox(
          width: 40,
          height: 38,
          child: Icon(Icons.add_rounded, size: 20, color: Color(0xFF0F172A)),
        ),
      ),
    );
    final zoomOutBtn = Tooltip(
      message: 'Zoom Out',
      child: InkWell(
        onTap: onZoomOut,
        borderRadius: horizontal
            ? const BorderRadius.horizontal(left: Radius.circular(12))
            : const BorderRadius.vertical(bottom: Radius.circular(12)),
        child: const SizedBox(
          width: 40,
          height: 38,
          child: Icon(Icons.remove_rounded, size: 20, color: Color(0xFF0F172A)),
        ),
      ),
    );

    return Material(
      elevation: 3,
      color: Colors.white.withValues(alpha: 0.94),
      borderRadius: BorderRadius.circular(12),
      child: horizontal
          ? Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                zoomOutBtn,
                Container(width: 1, height: 24, color: const Color(0xFFE2E8F0)),
                zoomInBtn,
              ],
            )
          : Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                zoomInBtn,
                Container(width: 24, height: 1, color: const Color(0xFFE2E8F0)),
                zoomOutBtn,
              ],
            ),
    );
  }
}

/// Watches a [MapController] and triggers [onBucketChanged] ONLY when the zoom
/// crosses [labelZoomThreshold], preventing mid-pinch marker rebuilds while
/// cleanly showing/hiding outlet name pills to prevent overcrowding.
class MapZoomLabelController {
  final MapController mapController;
  final double labelZoomThreshold;
  final VoidCallback onBucketChanged;

  StreamSubscription<MapEvent>? _sub;
  bool _showLabels = false;

  MapZoomLabelController({
    required this.mapController,
    this.labelZoomThreshold = 14.5,
    required this.onBucketChanged,
  }) {
    _sub = mapController.mapEventStream.listen((event) {
      final zoom = event.camera.zoom;
      final next = zoom >= labelZoomThreshold;
      if (next != _showLabels) {
        _showLabels = next;
        onBucketChanged();
      }
    });
  }

  bool get showZoomedLabels => _showLabels;

  void syncInitial(double initialZoom) {
    _showLabels = initialZoom >= labelZoomThreshold;
  }

  void dispose() {
    _sub?.cancel();
    _sub = null;
  }
}

/// Center-anchored live user GPS blue dot (`Alignment.center`).
/// Guaranteed to stay locked to exact [point] at every zoom level.
Marker buildFixedLiveLocationMarker(
  LatLng point, {
  bool isNavigationArrow = false,
}) {
  return Marker(
    point: point,
    width: 44,
    height: 44,
    alignment: Alignment.center,
    child: IgnorePointer(
      child: Stack(
        alignment: Alignment.center,
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: const Color(0xFF1A73E8).withValues(alpha: 0.22),
              shape: BoxShape.circle,
            ),
          ),
          Container(
            width: 22,
            height: 22,
            decoration: BoxDecoration(
              color: const Color(0xFF1A73E8),
              shape: BoxShape.circle,
              border: Border.all(color: Colors.white, width: 3),
              boxShadow: const [
                BoxShadow(color: Colors.black38, blurRadius: 5, offset: Offset(0, 1)),
              ],
            ),
            child: isNavigationArrow
                ? const Icon(Icons.navigation_rounded, color: Colors.white, size: 12)
                : null,
          ),
        ],
      ),
    ),
  );
}

/// Builds a zoom-invariant outlet marker anchored at `Alignment.center` on the
/// circular coordinate dot so zooming from 5x to 20x NEVER drifts the point.
///
/// Any optional label pill floats strictly ABOVE the centered dot inside the
/// symmetric container without shifting the dot by a single pixel.
Marker buildFixedOutletMarker({
  required LatLng point,
  required String name,
  required VoidCallback onTap,
  Key? markerKey,
  Key? tapKey,
  bool isSelected = false,
  bool isNearby = false,
  bool isCompleted = false,
  bool showLabel = false,
  int badgeCount = 0,
  int? routeStopNumber,
  bool isActiveRouteStop = false,
  Color baseColor = const Color(0xFF1D4ED8),
  String? tooltipMessage,
}) {
  final Color dotColor;
  if (isSelected || isActiveRouteStop) {
    dotColor = isNearby ? const Color(0xFF15803D) : const Color(0xFF0F172A);
  } else if (isNearby || isCompleted) {
    dotColor = const Color(0xFF16A34A);
  } else {
    dotColor = baseColor;
  }

  final double dotSize = (isSelected || isActiveRouteStop)
      ? 32.0
      : (isNearby ? 28.0 : 25.0);
  final bool hasHalo = isSelected || isNearby || isActiveRouteStop;
  final Color ringColor = isSelected
      ? const Color(0xFF38BDF8)
      : (isActiveRouteStop
            ? const Color(0xFF1A73E8)
            : (isNearby ? const Color(0xFF22C55E) : Colors.white));

  final dotCore = Container(
    width: dotSize,
    height: dotSize,
    decoration: BoxDecoration(
      color: dotColor,
      shape: BoxShape.circle,
      border: Border.all(
        color: isSelected || isActiveRouteStop ? ringColor : Colors.white,
        width: (isSelected || isActiveRouteStop) ? 2.8 : 2.4,
      ),
      boxShadow: const [
        BoxShadow(
          color: Color(0x55000000),
          blurRadius: 5,
          offset: Offset(0, 2),
        ),
      ],
    ),
    child: Center(
      child: routeStopNumber != null
          ? Text(
              '$routeStopNumber',
              style: TextStyle(
                color: Colors.white,
                fontSize: isActiveRouteStop ? 13.5 : 11.5,
                fontWeight: FontWeight.w900,
                height: 1.0,
              ),
            )
          : Icon(
              isCompleted ? Icons.check_rounded : Icons.storefront_rounded,
              size: isSelected ? 17 : 13.5,
              color: Colors.white,
            ),
    ),
  );

  final Widget dotWidget = Stack(
    alignment: Alignment.center,
    clipBehavior: Clip.none,
    children: [
      if (hasHalo)
        Container(
          width: dotSize + 12,
          height: dotSize + 12,
          decoration: BoxDecoration(
            color: ringColor.withValues(alpha: 0.28),
            shape: BoxShape.circle,
          ),
        ),
      dotCore,
      if (badgeCount > 0 && routeStopNumber == null)
        Positioned(
          right: -4,
          top: -4,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
            decoration: BoxDecoration(
              color: const Color(0xFFDC2626),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: Colors.white, width: 1.3),
            ),
            child: Text(
              '$badgeCount',
              style: const TextStyle(
                fontSize: 8.5,
                fontWeight: FontWeight.w900,
                color: Colors.white,
              ),
            ),
          ),
        ),
    ],
  );

  final Widget interactiveDot = GestureDetector(
    key: tapKey,
    behavior: HitTestBehavior.opaque,
    onTap: onTap,
    child: tooltipMessage != null
        ? Tooltip(message: tooltipMessage, child: dotWidget)
        : dotWidget,
  );

  final Widget? pillWidget = (showLabel && name.trim().isNotEmpty)
      ? GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Container(
            constraints: const BoxConstraints(maxWidth: 148),
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
            decoration: BoxDecoration(
              color: (isSelected || isActiveRouteStop)
                  ? const Color(0xFF0F172A)
                  : (isNearby
                        ? const Color(0xFFECFDF5)
                        : Colors.white.withValues(alpha: 0.96)),
              borderRadius: BorderRadius.circular(7),
              border: Border.all(
                color: (isSelected || isActiveRouteStop)
                    ? ringColor
                    : (isNearby ? const Color(0xFF16A34A) : dotColor),
                width: (isSelected || isNearby || isActiveRouteStop) ? 1.5 : 1.1,
              ),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x40000000),
                  blurRadius: 4,
                  offset: Offset(0, 1.5),
                ),
              ],
            ),
            child: Text(
              routeStopNumber != null ? '#$routeStopNumber $name' : name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w800,
                color: (isSelected || isActiveRouteStop)
                    ? Colors.white
                    : (isNearby ? const Color(0xFF15803D) : const Color(0xFF0F172A)),
              ),
            ),
          ),
        )
      : null;

  return Marker(
    key: markerKey,
    point: point,
    width: 156,
    height: 92,
    alignment: Alignment.center,
    child: SizedBox(
      width: 156,
      height: 92,
      child: Stack(
        alignment: Alignment.center,
        clipBehavior: Clip.none,
        children: [
          if (pillWidget != null)
            Positioned(
              bottom: 66,
              child: pillWidget,
            ),
          Center(child: interactiveDot),
        ],
      ),
    ),
  );
}
