import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart' as ll;
import 'package:url_launcher/url_launcher.dart';

import '../models/shop_model.dart';
import '../services/location_tracking_service.dart';
import '../utils/shop_proximity_helper.dart';
import '../utils/theme.dart';
import 'smooth_map_controls.dart';

class PlannedRouteStop {
  final int stepNumber;
  final ShopModel shop;
  final ll.LatLng coords;
  final String fromLabel;
  final ll.LatLng fromCoords;
  final double legDistanceMeters;
  final double cumulativeMeters;

  const PlannedRouteStop({
    required this.stepNumber,
    required this.shop,
    required this.coords,
    required this.fromLabel,
    required this.fromCoords,
    required this.legDistanceMeters,
    required this.cumulativeMeters,
  });
}

class RouteGuidancePlan {
  final ll.LatLng origin;
  final bool hasUserOrigin;
  final List<PlannedRouteStop> stops;

  const RouteGuidancePlan({
    required this.origin,
    required this.hasUserOrigin,
    required this.stops,
  });

  bool get isEmpty => stops.isEmpty;
  PlannedRouteStop? get nextStop => stops.isEmpty ? null : stops.first;
  double get totalDistanceMeters =>
      stops.isEmpty ? 0.0 : stops.last.cumulativeMeters;
}

class RouteGuidanceHelper {
  static String formatMeters(double meters) {
    if (meters < 15) return 'At Store';
    if (meters < 1000) return '${meters.round()} m';
    return '${(meters / 1000.0).toStringAsFixed(1)} km';
  }

  /// Computes a clean nearest-neighbor store-by-store route starting from the
  /// user's current live GPS (when valid) or the closest anchor store.
  static RouteGuidancePlan buildPlan({
    required List<ShopModel> candidates,
    required ll.LatLng? Function(ShopModel shop) getCoords,
    ({double latitude, double longitude})? livePosition,
    Set<String> visitedShopIds = const {},
    String Function(String name)? formatShopName,
  }) {
    final remaining = <({ShopModel shop, ll.LatLng coords})>[];
    for (final s in candidates) {
      if (visitedShopIds.contains(s.id)) continue;
      final c = getCoords(s);
      if (c != null) remaining.add((shop: s, coords: c));
    }

    final hasLive = livePosition != null &&
        livePosition.latitude != 0.0 &&
        livePosition.longitude != 0.0;

    if (remaining.isEmpty) {
      final fallback = hasLive
          ? ll.LatLng(livePosition.latitude, livePosition.longitude)
          : const ll.LatLng(18.8567, 73.8847);
      return RouteGuidancePlan(
        origin: fallback,
        hasUserOrigin: hasLive,
        stops: const [],
      );
    }

    final ll.LatLng startCoords = hasLive
        ? ll.LatLng(livePosition.latitude, livePosition.longitude)
        : remaining.first.coords;
    String currentLabel = hasLive ? 'Your Location' : 'Route Start';
    ll.LatLng currentCoords = startCoords;

    final stops = <PlannedRouteStop>[];
    final pool = List<({ShopModel shop, ll.LatLng coords})>.from(remaining);
    double cumulative = 0.0;

    while (pool.isNotEmpty) {
      int bestIdx = 0;
      double bestMeters = double.infinity;
      for (int i = 0; i < pool.length; i++) {
        final dMeters = LocationTrackingService.haversineDistanceKm(
              currentCoords.latitude,
              currentCoords.longitude,
              pool[i].coords.latitude,
              pool[i].coords.longitude,
            ) *
            1000.0;
        if (dMeters < bestMeters) {
          bestMeters = dMeters;
          bestIdx = i;
        }
      }

      final chosen = pool.removeAt(bestIdx);
      cumulative += bestMeters;
      final shopLabel =
          formatShopName?.call(chosen.shop.name) ?? chosen.shop.name;

      stops.add(
        PlannedRouteStop(
          stepNumber: stops.length + 1,
          shop: chosen.shop,
          coords: chosen.coords,
          fromLabel: currentLabel,
          fromCoords: currentCoords,
          legDistanceMeters: bestMeters,
          cumulativeMeters: cumulative,
        ),
      );

      currentCoords = chosen.coords;
      currentLabel = shopLabel;
    }

    return RouteGuidancePlan(
      origin: startCoords,
      hasUserOrigin: hasLive,
      stops: stops,
    );
  }

  /// Renders crisp white-cased route lines:
  /// - Bright blue for the immediate active leg (`From -> #1 Next Stop`).
  /// - Muted teal for upcoming store-to-store legs (`#1 -> #2 -> #3...`).
  static List<Polyline> buildPolylines(RouteGuidancePlan plan) {
    if (plan.stops.isEmpty) return const [];
    final polylines = <Polyline>[];

    if (plan.stops.length >= 2) {
      final upcomingPts = [for (final s in plan.stops) s.coords];
      polylines.add(
        Polyline(
          points: upcomingPts,
          color: Colors.white.withValues(alpha: 0.85),
          strokeWidth: 5.5,
        ),
      );
      polylines.add(
        Polyline(
          points: upcomingPts,
          color: const Color(0xFF0F766E).withValues(alpha: 0.72),
          strokeWidth: 3.2,
        ),
      );
    }

    final first = plan.stops.first;
    final activePts = <ll.LatLng>[first.fromCoords, first.coords];
    if (activePts.first.latitude != activePts.last.latitude ||
        activePts.first.longitude != activePts.last.longitude) {
      polylines.add(
        Polyline(
          points: activePts,
          color: Colors.white.withValues(alpha: 0.92),
          strokeWidth: 8.0,
        ),
      );
      polylines.add(
        Polyline(
          points: activePts,
          color: const Color(0xFF1A73E8),
          strokeWidth: 4.8,
        ),
      );
    }

    return polylines;
  }

  /// Builds a clean Google Maps multi-stop turn-by-turn directions URL.
  static Uri buildFullRouteDirectionsUri(RouteGuidancePlan plan) {
    final stops = plan.stops;
    final limitedStops = stops.length > 10 ? stops.sublist(0, 10) : stops;
    final dest = limitedStops.last.coords;
    final waypoints = limitedStops
        .take(limitedStops.length - 1)
        .map((s) => '${s.coords.latitude},${s.coords.longitude}')
        .toList();

    final params = <String, String>{
      'api': '1',
      if (plan.hasUserOrigin)
        'origin': '${plan.origin.latitude},${plan.origin.longitude}',
      'destination': '${dest.latitude},${dest.longitude}',
      if (waypoints.isNotEmpty) 'waypoints': waypoints.join('|'),
      'travelmode': 'driving',
    };
    return Uri.https('www.google.com', '/maps/dir/', params);
  }

  static Future<void> openStopInGoogleMaps(
    PlannedRouteStop stop, {
    ll.LatLng? origin,
    bool hasUserOrigin = false,
  }) async {
    if (hasUserOrigin && origin != null) {
      final uri = Uri.https('www.google.com', '/maps/dir/', {
        'api': '1',
        'origin': '${origin.latitude},${origin.longitude}',
        'destination': '${stop.coords.latitude},${stop.coords.longitude}',
        'travelmode': 'driving',
      });
      try {
        await launchUrl(uri, mode: LaunchMode.externalApplication);
        return;
      } catch (_) {}
    }
    await launchExternalDirections(
      lat: stop.coords.latitude,
      lng: stop.coords.longitude,
      label: stop.shop.name,
      existingMapsUrl: stop.shop.mapsUrl,
    );
  }

  static Future<void> openFullRouteInGoogleMaps(RouteGuidancePlan plan) async {
    if (plan.isEmpty) return;
    final uri = buildFullRouteDirectionsUri(plan);
    try {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {}
  }
}

/// Compact `Start Route` / `Route Active` pill button for map HUD toolbars.
class StartRoutePillButton extends StatelessWidget {
  final bool isActive;
  final int remainingStops;
  final VoidCallback onPressed;

  const StartRoutePillButton({
    super.key,
    required this.isActive,
    required this.remainingStops,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      elevation: 3,
      color: isActive ? const Color(0xFF0F172A) : const Color(0xFF1A73E8),
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        key: const ValueKey('start_route_toggle_btn'),
        borderRadius: BorderRadius.circular(18),
        onTap: onPressed,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6.5),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                isActive ? Icons.close_rounded : Icons.alt_route_rounded,
                size: 15,
                color: Colors.white,
              ),
              const SizedBox(width: 5),
              Text(
                isActive ? 'Stop Route ($remainingStops)' : 'Start Route',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Compact, functional turn-by-turn store-sequence card shown at the bottom of
/// a map while `Start Route` is active.
class RouteGuidanceBottomCard extends StatelessWidget {
  final RouteGuidancePlan plan;
  final int totalPlannedCount;
  final String Function(String name) formatShopName;
  final VoidCallback onFitRoute;
  final VoidCallback onStopRoute;
  final VoidCallback onMarkDoneNext;
  final VoidCallback? onOpenStepsSheet;
  final VoidCallback? onNavigate;
  final Widget? secondaryAction;

  const RouteGuidanceBottomCard({
    super.key,
    required this.plan,
    required this.totalPlannedCount,
    required this.formatShopName,
    required this.onFitRoute,
    required this.onStopRoute,
    required this.onMarkDoneNext,
    this.onOpenStepsSheet,
    this.onNavigate,
    this.secondaryAction,
  });

  @override
  Widget build(BuildContext context) {
    final next = plan.nextStop;
    if (next == null) {
      return Container(
        key: const ValueKey('route_guidance_completed_card'),
        padding: const EdgeInsets.all(13),
        decoration: BoxDecoration(
          color: ShopProximityHelper.nearbyFillColor,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: ShopProximityHelper.nearbyBorderColor,
            width: 1.5,
          ),
          boxShadow: const [BoxShadow(color: Colors.black26, blurRadius: 8)],
        ),
        child: Row(
          children: [
            const Icon(
              Icons.verified_rounded,
              color: ShopProximityHelper.nearbyAccentColor,
              size: 24,
            ),
            const SizedBox(width: 10),
            const Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'All Route Outlets Visited!',
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w800,
                      color: AppTheme.primary,
                    ),
                  ),
                  Text(
                    'Tap Finish to exit route mode.',
                    style: TextStyle(fontSize: 11.5, color: AppTheme.textSecondary),
                  ),
                ],
              ),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: ShopProximityHelper.nearbyAccentColor,
                foregroundColor: Colors.white,
                visualDensity: VisualDensity.compact,
              ),
              onPressed: onStopRoute,
              child: const Text('Finish', style: TextStyle(fontWeight: FontWeight.w700)),
            ),
          ],
        ),
      );
    }

    final shopName = formatShopName(next.shop.name);
    final secondStop = plan.stops.length > 1 ? plan.stops[1] : null;
    final currentPosNum = (totalPlannedCount - plan.stops.length) + 1;

    return Container(
      key: const ValueKey('route_guidance_card'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.97),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFBFDBFE), width: 1.4),
        boxShadow: const [
          BoxShadow(color: Colors.black26, blurRadius: 10, offset: Offset(0, 3)),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header strip
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                decoration: BoxDecoration(
                  color: const Color(0xFF1A73E8),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  'STOP $currentPosNum OF $totalPlannedCount',
                  style: const TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w900,
                    color: Colors.white,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                decoration: BoxDecoration(
                  color: const Color(0xFFEFF6FF),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  RouteGuidanceHelper.formatMeters(next.legDistanceMeters),
                  style: const TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF1D4ED8),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  '${RouteGuidanceHelper.formatMeters(plan.totalDistanceMeters)} left',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.textSecondary,
                  ),
                ),
              ),
              if (onOpenStepsSheet != null)
                IconButton(
                  key: const ValueKey('route_steps_list_btn'),
                  tooltip: 'All Stops (${plan.stops.length})',
                  visualDensity: VisualDensity.compact,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
                  icon: const Icon(Icons.format_list_numbered_rounded, size: 19),
                  onPressed: onOpenStepsSheet,
                ),
              IconButton(
                tooltip: 'Fit Route',
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
                icon: const Icon(Icons.fit_screen_rounded, size: 18),
                onPressed: onFitRoute,
              ),
              IconButton(
                tooltip: 'Stop Route',
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
                icon: const Icon(Icons.close_rounded, size: 18),
                onPressed: onStopRoute,
              ),
            ],
          ),
          const SizedBox(height: 6),

          // From -> To clear direction line
          Row(
            children: [
              const Icon(
                Icons.trip_origin_rounded,
                size: 13,
                color: Color(0xFF1A73E8),
              ),
              const SizedBox(width: 4),
              Flexible(
                child: Text(
                  next.fromLabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: AppTheme.textSecondary,
                  ),
                ),
              ),
              const Text(
                '  →  ',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w900,
                  color: Color(0xFF1A73E8),
                ),
              ),
              Expanded(
                flex: 2,
                child: Text(
                  shopName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w900,
                    color: AppTheme.primary,
                  ),
                ),
              ),
            ],
          ),

          if (secondStop != null) ...[
            const SizedBox(height: 3),
            Text(
              'Next (#${currentPosNum + 1}): ${formatShopName(secondStop.shop.name)} (+${RouteGuidanceHelper.formatMeters(secondStop.legDistanceMeters)})',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 11,
                color: AppTheme.textSecondary,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],

          const SizedBox(height: 9),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              ElevatedButton.icon(
                key: const ValueKey('route_navigate_btn'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF1A73E8),
                  foregroundColor: Colors.white,
                  visualDensity: VisualDensity.compact,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(9),
                  ),
                ),
                icon: const Icon(Icons.directions_rounded, size: 15),
                label: const Text(
                  'Open Location',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                ),
                onPressed: onNavigate ??
                    () => RouteGuidanceHelper.openStopInGoogleMaps(
                      next,
                      origin: plan.origin,
                      hasUserOrigin: plan.hasUserOrigin,
                    ),
              ),
              ?secondaryAction,
              OutlinedButton.icon(
                key: const ValueKey('route_done_next_btn'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: const Color(0xFF15803D),
                  side: const BorderSide(color: Color(0xFF86EFAC)),
                  backgroundColor: const Color(0xFFF0FDF4),
                  visualDensity: VisualDensity.compact,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(9),
                  ),
                ),
                icon: const Icon(Icons.check_rounded, size: 15),
                label: Text(
                  plan.stops.length > 1 ? 'Done • Next' : 'Finish Stop',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                onPressed: onMarkDoneNext,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Clean modal sheet showing the ordered store-by-store route sequence.
Future<void> showRouteItinerarySheet(
  BuildContext context, {
  required RouteGuidancePlan plan,
  required String Function(String name) formatShopName,
  required void Function(PlannedRouteStop stop) onSelectStop,
}) async {
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
    ),
    builder: (ctx) => SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(ctx).height * 0.72,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 10, 8),
              child: Row(
                children: [
                  const Icon(
                    Icons.alt_route_rounded,
                    color: Color(0xFF1A73E8),
                    size: 20,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Visit Order (${plan.stops.length} stops • ${RouteGuidanceHelper.formatMeters(plan.totalDistanceMeters)})',
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: AppTheme.primary,
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.pop(ctx),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: ListView.separated(
                padding: const EdgeInsets.all(12),
                itemCount: plan.stops.length,
                separatorBuilder: (_, _) => const SizedBox(height: 6),
                itemBuilder: (_, idx) {
                  final stop = plan.stops[idx];
                  final isNext = idx == 0;
                  return ListTile(
                    dense: true,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                      side: BorderSide(
                        color: isNext
                            ? const Color(0xFF93C5FD)
                            : AppTheme.border,
                      ),
                    ),
                    tileColor:
                        isNext ? const Color(0xFFEFF6FF) : Colors.white,
                    leading: CircleAvatar(
                      radius: 14,
                      backgroundColor: isNext
                          ? const Color(0xFF1A73E8)
                          : const Color(0xFF0F766E),
                      foregroundColor: Colors.white,
                      child: Text(
                        '${stop.stepNumber}',
                        style: const TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    title: Text(
                      formatShopName(stop.shop.name),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 13,
                      ),
                    ),
                    subtitle: Text(
                      'From ${stop.fromLabel} • ${RouteGuidanceHelper.formatMeters(stop.legDistanceMeters)} (Total ${RouteGuidanceHelper.formatMeters(stop.cumulativeMeters)})',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 11),
                    ),
                    trailing: IconButton(
                      tooltip: 'Open Location',
                      icon: const Icon(
                        Icons.directions_rounded,
                        color: Color(0xFF1A73E8),
                        size: 20,
                      ),
                      onPressed: () {
                        Navigator.pop(ctx);
                        RouteGuidanceHelper.openStopInGoogleMaps(
                          stop,
                          origin: plan.origin,
                          hasUserOrigin: plan.hasUserOrigin,
                        );
                      },
                    ),
                    onTap: () {
                      Navigator.pop(ctx);
                      onSelectStop(stop);
                    },
                  );
                },
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 6, 14, 14),
              child: ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF1A73E8),
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 11),
                ),
                icon: const Icon(Icons.map_rounded, size: 17),
                label: const Text(
                  'Open Full Route in Google Maps',
                  style: TextStyle(fontWeight: FontWeight.w800),
                ),
                onPressed: () {
                  Navigator.pop(ctx);
                  RouteGuidanceHelper.openFullRouteInGoogleMaps(plan);
                },
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
