import 'package:flutter/material.dart';
import '../models/pending_bill_model.dart';
import '../models/shop_model.dart';
import '../services/location_tracking_service.dart';
import '../utils/currency_formatter.dart';

/// Shared 75m geofence helpers & cross-firm due alert utilities for field staff
/// (Order, Collection, Delivery Driver) and live admin/office store views.
class ShopProximityHelper {
  static const double radiusMeters = 75.0;
  static const Color nearbyFillColor = Color(0xFFECFDF5);
  static const Color nearbyBorderColor = Color(0xFF86EFAC);
  static const Color nearbyAccentColor = Color(0xFF15803D);

  static final RegExp _pinLatLngRegex = RegExp(
    r'!3d(-?\d{1,2}\.\d+)!4d(-?\d{1,3}\.\d+)',
  );
  static final RegExp _urlLatLngRegex = RegExp(
    r'(-?\d{1,2}\.\d+)(?:[,\s]+|%2[Cc])(-?\d{1,3}\.\d+)',
  );

  /// Resolves real GPS coordinates from a [ShopModel]'s fields or URL.
  /// Returns null when the store has no stored coordinates.
  static ({double latitude, double longitude})? resolveShopCoordinates(
    ShopModel? shop,
  ) {
    if (shop == null) return null;
    if (shop.latitude != null &&
        shop.longitude != null &&
        shop.latitude != 0.0 &&
        shop.longitude != 0.0) {
      return (latitude: shop.latitude!, longitude: shop.longitude!);
    }
    final url = shop.locationUrl?.trim() ?? '';
    if (url.isNotEmpty) {
      // Prefer exact pin coords (!3dLAT!4dLNG) over viewport camera (@LAT,LNG).
      final pinMatch = _pinLatLngRegex.firstMatch(url);
      if (pinMatch != null) {
        final lat = double.tryParse(pinMatch.group(1)!);
        final lng = double.tryParse(pinMatch.group(2)!);
        if (lat != null && lng != null && lat != 0.0 && lng != 0.0) {
          return (latitude: lat, longitude: lng);
        }
      }
      final match = _urlLatLngRegex.firstMatch(url);
      if (match != null) {
        final lat = double.tryParse(match.group(1)!);
        final lng = double.tryParse(match.group(2)!);
        if (lat != null && lng != null && lat != 0.0 && lng != 0.0) {
          return (latitude: lat, longitude: lng);
        }
      }
    }
    return null;
  }

  /// Distance in meters between [currentPosition] and [shop], or null if unavailable.
  static double? distanceMeters({
    required ShopModel? shop,
    required ({double latitude, double longitude})? currentPosition,
  }) {
    if (currentPosition == null) return null;
    final shopCoords = resolveShopCoordinates(shop);
    if (shopCoords == null) return null;
    return LocationTrackingService.haversineDistanceKm(
          currentPosition.latitude,
          currentPosition.longitude,
          shopCoords.latitude,
          shopCoords.longitude,
        ) *
        1000.0;
  }

  static bool isWithinRadius(
    double? meters, {
    double maxMeters = radiusMeters,
  }) {
    return meters != null && meters <= maxMeters;
  }

  static String formatDistanceLabel(double meters) {
    if (meters < 10) return 'At Store';
    return '${meters.round()}m away';
  }

  /// Floats items within [maxMeters] (75m) to the top sorted closest-first,
  /// while preserving the exact original order of every item outside the radius.
  static List<T> sortByProximity<T>(
    List<T> items, {
    required ShopModel? Function(T item) shopFor,
    required ({double latitude, double longitude})? currentPosition,
    double maxMeters = radiusMeters,
  }) {
    if (currentPosition == null || items.length <= 1) {
      return List<T>.from(items);
    }
    final indexed = <({int index, T item, double? meters})>[];
    bool anyNearby = false;
    for (int i = 0; i < items.length; i++) {
      final item = items[i];
      final d = distanceMeters(
        shop: shopFor(item),
        currentPosition: currentPosition,
      );
      if (isWithinRadius(d, maxMeters: maxMeters)) {
        anyNearby = true;
      }
      indexed.add((index: i, item: item, meters: d));
    }
    if (!anyNearby) {
      return List<T>.from(items);
    }
    indexed.sort((a, b) {
      final aNear = isWithinRadius(a.meters, maxMeters: maxMeters);
      final bNear = isWithinRadius(b.meters, maxMeters: maxMeters);
      if (aNear != bNear) {
        return aNear ? -1 : 1;
      }
      if (aNear && bNear) {
        final cmp = a.meters!.compareTo(b.meters!);
        if (cmp != 0) return cmp;
      }
      return a.index.compareTo(b.index);
    });
    return indexed.map((e) => e.item).toList();
  }

  /// Summarizes open unpaid bills per firm (`Purva Enterprises` / `Manas Sales`)
  /// across the given [allBills], plus which shops should trigger a cross-firm alert dot.
  ///
  /// When at least one shop in [allShops] (or [candidateShops]) is within 50m
  /// of [currentPosition], firm red-dot alerts focus specifically on those nearby
  /// store(s) so staff immediately know that the store in front of them also owes
  /// the other firm. Otherwise, falls back to [candidateShops].
  static CrossFirmDueFlags computeCrossFirmFlags({
    required List<PendingBillModel> allBills,
    required List<ShopModel> candidateShops,
    required List<ShopModel> allShops,
    required ({double latitude, double longitude})? currentPosition,
  }) {
    final purvaDueByShop = <String, double>{};
    final manasDueByShop = <String, double>{};

    for (final b in allBills) {
      if (b.isPaid || b.balanceDue <= 0.50) continue;
      if (b.firmName == 'Manas Sales') {
        manasDueByShop[b.shopId] =
            (manasDueByShop[b.shopId] ?? 0.0) + b.balanceDue;
      } else {
        purvaDueByShop[b.shopId] =
            (purvaDueByShop[b.shopId] ?? 0.0) + b.balanceDue;
      }
    }

    final nearbyShopIds = <String>{};
    if (currentPosition != null) {
      for (final s in allShops) {
        final d = distanceMeters(shop: s, currentPosition: currentPosition);
        if (isWithinRadius(d)) {
          nearbyShopIds.add(s.id);
        }
      }
    }

    final scopeShopIds = nearbyShopIds.isNotEmpty
        ? nearbyShopIds
        : candidateShops.map((s) => s.id).toSet();

    final hasManasAlertDot = scopeShopIds.any(
      (id) => (manasDueByShop[id] ?? 0.0) > 0.50,
    );
    final hasPurvaAlertDot = scopeShopIds.any(
      (id) => (purvaDueByShop[id] ?? 0.0) > 0.50,
    );

    return CrossFirmDueFlags(
      purvaDueByShop: purvaDueByShop,
      manasDueByShop: manasDueByShop,
      nearbyShopIds: nearbyShopIds,
      hasManasAlertDot: hasManasAlertDot,
      hasPurvaAlertDot: hasPurvaAlertDot,
    );
  }
}

class CrossFirmDueFlags {
  final Map<String, double> purvaDueByShop;
  final Map<String, double> manasDueByShop;
  final Set<String> nearbyShopIds;
  final bool hasManasAlertDot;
  final bool hasPurvaAlertDot;

  const CrossFirmDueFlags({
    required this.purvaDueByShop,
    required this.manasDueByShop,
    required this.nearbyShopIds,
    required this.hasManasAlertDot,
    required this.hasPurvaAlertDot,
  });

  double dueInOtherFirm(String shopId, {required String currentFirm}) {
    if (currentFirm == 'Purva Enterprises') {
      return manasDueByShop[shopId] ?? 0.0;
    }
    return purvaDueByShop[shopId] ?? 0.0;
  }

  String otherFirmShortLabel({required String currentFirm}) {
    return currentFirm == 'Purva Enterprises' ? 'Manas' : 'Purva';
  }
}

/// Small red notification dot placed on firm tab pills (e.g. "Manas").
class FirmAlertRedDot extends StatelessWidget {
  final double size;

  const FirmAlertRedDot({super.key, this.size = 7.5});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: const Color(0xFFEF4444),
        shape: BoxShape.circle,
        border: Border.all(color: Colors.white, width: 1.0),
      ),
    );
  }
}

/// Compact pill badge shown on nearby (<= 50m) stores & bills.
class NearbyStoreBadge extends StatelessWidget {
  final double distanceMeters;

  const NearbyStoreBadge({super.key, required this.distanceMeters});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: const Color(0xFFDCFCE7),
        borderRadius: BorderRadius.circular(5),
        border: Border.all(color: const Color(0xFF86EFAC)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(
            Icons.my_location_rounded,
            size: 11,
            color: ShopProximityHelper.nearbyAccentColor,
          ),
          const SizedBox(width: 3),
          Text(
            'NEARBY • ${ShopProximityHelper.formatDistanceLabel(distanceMeters)}',
            style: const TextStyle(
              fontSize: 9.5,
              fontWeight: FontWeight.w800,
              color: ShopProximityHelper.nearbyAccentColor,
            ),
          ),
        ],
      ),
    );
  }
}

/// Red-dot warning chip placed on a store/bill card when that same outlet
/// also has pending balance due in the other firm (e.g. "Also Manas Due: ₹...").
class CrossFirmDueBadge extends StatelessWidget {
  final String otherFirmShortName;
  final double amount;
  final VoidCallback? onTap;

  const CrossFirmDueBadge({
    super.key,
    required this.otherFirmShortName,
    required this.amount,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final badge = Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
      decoration: BoxDecoration(
        color: const Color(0xFFFEF2F2),
        borderRadius: BorderRadius.circular(5),
        border: Border.all(color: const Color(0xFFFCA5A5)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const FirmAlertRedDot(size: 7),
          const SizedBox(width: 5),
          Text(
            '$otherFirmShortName Due: ${CurrencyFormatter.format(amount)}',
            style: const TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w800,
              color: Color(0xFFB91C1C),
            ),
          ),
        ],
      ),
    );
    if (onTap == null) return badge;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(5),
      child: badge,
    );
  }
}
