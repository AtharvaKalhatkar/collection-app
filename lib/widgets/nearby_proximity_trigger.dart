import 'package:flutter/material.dart';

import '../providers/auth_provider.dart';
import '../providers/collection_provider.dart';
import '../services/location_tracking_service.dart';
import '../services/supabase_service.dart';

/// Compact cloud/internet connectivity dot + silent GPS proximity initializer.
///
/// Displays a minimal Green (`Connected`) or Red (`Disconnected`) status dot
/// pill instead of a full-width red/green location banner bar, while silently
/// refreshing GPS so nearby (<= 50 m) stores still float to the top.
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
        'Location on • Stores within 50 m rise to the top & highlight light green',
    this.hintWhenOffline =
        'Location off • Tap to refresh nearby stores & connection',
  });

  @override
  State<NearbyProximityTrigger> createState() => _NearbyProximityTriggerState();
}

class _NearbyProximityTriggerState extends State<NearbyProximityTrigger> {
  bool _checking = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        LocationTrackingService().ensureFreshPosition();
      }
    });
  }

  Future<void> _refreshStatusAndLocation() async {
    if (_checking) return;
    setState(() => _checking = true);
    try {
      await LocationTrackingService().captureImmediate(
        auth: widget.auth,
        collectionProvider: widget.provider,
      );
      final online = await SupabaseService().checkCloudConnectivity();
      if (online) {
        await widget.provider.syncAllWithCloud(notify: true);
      }
    } catch (_) {
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: SupabaseService().cloudOnlineNotifier,
      builder: (ctx, isCloudOnline, _) {
        final connected = isCloudOnline || widget.provider.isCloudConnected;
        final dotColor = connected
            ? const Color(0xFF16A34A)
            : const Color(0xFFDC2626);
        return Container(
          color: Colors.white,
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              InkWell(
                key: const ValueKey('cloud_connectivity_status_pill'),
                borderRadius: BorderRadius.circular(20),
                onTap: _checking ? null : _refreshStatusAndLocation,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (_checking)
                        SizedBox(
                          width: 10,
                          height: 10,
                          child: CircularProgressIndicator(
                            strokeWidth: 1.8,
                            color: dotColor,
                          ),
                        )
                      else
                        Container(
                          key: ValueKey(
                            connected
                                ? 'connectivity_dot_green'
                                : 'connectivity_dot_red',
                          ),
                          width: 9,
                          height: 9,
                          decoration: BoxDecoration(
                            color: dotColor,
                            shape: BoxShape.circle,
                          ),
                        ),
                      const SizedBox(width: 6),
                      Text(
                        connected ? 'Connected' : 'Disconnected',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: dotColor,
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
    );
  }
}
