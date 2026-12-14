import 'package:flutter/material.dart';

import '../providers/auth_provider.dart';
import '../providers/collection_provider.dart';
import '../services/location_tracking_service.dart';
import '../utils/theme.dart';

/// One-tap location refresh for field staff.
///
/// Tapping "Refresh Location" (re)prompts for GPS permission and acquires a
/// fix, which updates [LocationTrackingService.livePositionNotifier] and makes
/// every proximity screen (Driver Bills, Collection, Order, Pending Bills)
/// auto-float stores within 100 m to the top, highlight them light green, and
/// show the cross-firm red dot. When no fix is available, proximity sorting &
/// highlighting stay off.
class NearbyProximityTrigger extends StatefulWidget {
  final AuthProvider auth;
  final CollectionProvider provider;
  final String hintWhenNearby;
  final String hintWhenOffline;

  const NearbyProximityTrigger({
    super.key,
    required this.auth,
    required this.provider,
    this.hintWhenNearby =
        'Location on • Stores within 100 m rise to the top & highlight light green',
    this.hintWhenOffline =
        'Location off • Tap “Refresh Location” so nearby stores rise to the top',
  });

  @override
  State<NearbyProximityTrigger> createState() => _NearbyProximityTriggerState();
}

class _NearbyProximityTriggerState extends State<NearbyProximityTrigger> {
  bool _acquiring = false;

  Future<void> _refreshLocation() async {
    setState(() => _acquiring = true);
    try {
      final ok = await LocationTrackingService().captureImmediate(
        auth: widget.auth,
        collectionProvider: widget.provider,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            ok
                ? 'Location acquired — nearby stores will rise to the top & highlight green'
                : 'Could not acquire location — allow GPS permission and retry',
          ),
          backgroundColor: ok ? AppTheme.success : AppTheme.error,
          duration: const Duration(seconds: 4),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Location error: $e'),
          backgroundColor: AppTheme.error,
          duration: const Duration(seconds: 4),
        ),
      );
    } finally {
      if (mounted) setState(() => _acquiring = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<({double latitude, double longitude})?>(
      valueListenable: LocationTrackingService().livePositionNotifier,
      builder: (ctx, livePos, _) {
        final hasFix = livePos != null;
        return Container(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
          color: hasFix ? const Color(0xFFF0FDF4) : const Color(0xFFFEF2F2),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                hasFix ? Icons.my_location_rounded : Icons.location_off_rounded,
                size: 16,
                color: hasFix ? AppTheme.success : AppTheme.error,
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  hasFix
                      ? '${widget.hintWhenNearby} (${livePos.latitude.toStringAsFixed(4)}, ${livePos.longitude.toStringAsFixed(4)})'
                      : widget.hintWhenOffline,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: hasFix
                        ? const Color(0xFF166534)
                        : const Color(0xFF991B1B),
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 8),
              ActionChip(
                visualDensity: VisualDensity.compact,
                backgroundColor: _acquiring ? AppTheme.primaryLight : null,
                onPressed: _acquiring ? null : _refreshLocation,
                label: Text(
                  _acquiring ? 'Acquiring…' : 'Refresh Location',
                  style: const TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                avatar: Icon(
                  Icons.refresh,
                  size: 14,
                  color: _acquiring ? Colors.white : null,
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
