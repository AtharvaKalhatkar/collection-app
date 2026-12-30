import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';

class LocationFixResult {
  final double? latitude;
  final double? longitude;
  final String? errorMessage;

  const LocationFixResult({
    this.latitude,
    this.longitude,
    this.errorMessage,
  });

  bool get hasLocation => latitude != null && longitude != null;
}

class LocationService {
  static bool _promptedThisSession = false;

  /// Checks location permission and requests OS permission at most once per
  /// app session (avoiding permanent lockout across launches when OS temporary
  /// permissions expire, while never nagging in a background loop).
  static Future<bool> requestPermissionOnce() async {
    try {
      LocationPermission permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.always ||
          permission == LocationPermission.whileInUse) {
        return true;
      }
      if (permission == LocationPermission.deniedForever) {
        return false;
      }
      if (_promptedThisSession) {
        return false;
      }
      _promptedThisSession = true;
      permission = await Geolocator.requestPermission();
      return permission == LocationPermission.always ||
          permission == LocationPermission.whileInUse;
    } catch (_) {
      return false;
    }
  }

  /// Checks whether location permission is currently granted without prompting.
  static Future<bool> hasPermission() async {
    try {
      final permission = await Geolocator.checkPermission();
      return permission == LocationPermission.always ||
          permission == LocationPermission.whileInUse;
    } catch (_) {
      return false;
    }
  }

  /// Platform-tuned continuous stream settings (Android foreground service,
  /// iOS background location updates, and Web watchPosition).
  static LocationSettings buildContinuousSettings() {
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      return AndroidSettings(
        accuracy: LocationAccuracy.high,
        distanceFilter: 15,
        intervalDuration: const Duration(seconds: 5),
        foregroundNotificationConfig: const ForegroundNotificationConfig(
          notificationTitle: 'Purva Route Tracking Active',
          notificationText: 'Live field route & delivery tracking enabled',
          enableWakeLock: true,
        ),
      );
    }
    if (!kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.iOS ||
            defaultTargetPlatform == TargetPlatform.macOS)) {
      return AppleSettings(
        accuracy: LocationAccuracy.high,
        distanceFilter: 15,
        pauseLocationUpdatesAutomatically: false,
        allowBackgroundLocationUpdates: true,
        showBackgroundLocationIndicator: true,
      );
    }
    return const LocationSettings(
      accuracy: LocationAccuracy.high,
      distanceFilter: 15,
    );
  }

  /// Foreground-only stream settings without a persistent Android foreground
  /// notification service — used for Super Admin / Office live store proximity
  /// and as automatic fallback if Android rejects foreground service startup.
  static LocationSettings buildForegroundStreamSettings() {
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      return AndroidSettings(
        accuracy: LocationAccuracy.high,
        distanceFilter: 15,
        intervalDuration: const Duration(seconds: 5),
      );
    }
    if (!kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.iOS ||
            defaultTargetPlatform == TargetPlatform.macOS)) {
      return AppleSettings(
        accuracy: LocationAccuracy.high,
        distanceFilter: 15,
        pauseLocationUpdatesAutomatically: false,
      );
    }
    return const LocationSettings(
      accuracy: LocationAccuracy.high,
      distanceFilter: 15,
    );
  }

  /// Returns current GPS coordinates along with a user-friendly error message on failure.
  /// When [promptIfDenied] is false (default for background/periodic sync), uses the
  /// already-granted permission silently without repeatedly triggering OS popups.
  static Future<LocationFixResult> getCurrentLocationWithStatus({
    bool promptIfDenied = true,
  }) async {
    try {
      bool serviceEnabled = true;
      try {
        serviceEnabled = await Geolocator.isLocationServiceEnabled();
      } catch (_) {
        // Some web browsers throw or don't support isLocationServiceEnabled; continue to permission check.
      }

      LocationPermission permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        if (!promptIfDenied) {
          return const LocationFixResult(
            errorMessage: 'Location permission not granted yet.',
          );
        }
        permission = await Geolocator.requestPermission();
        if (permission == LocationPermission.denied) {
          return const LocationFixResult(
            errorMessage: 'Location permission denied. Please allow location access.',
          );
        }
      }

      if (permission == LocationPermission.deniedForever) {
        return const LocationFixResult(
          errorMessage: 'Location permission permanently denied. Enable it in browser/device settings.',
        );
      }

      if (!serviceEnabled) {
        return const LocationFixResult(
          errorMessage: 'Device GPS / Location service is turned off. Please turn on GPS.',
        );
      }

      Position? position;
      try {
        position = await Geolocator.getCurrentPosition(
          locationSettings: const LocationSettings(
            accuracy: LocationAccuracy.high,
            timeLimit: Duration(seconds: 5),
          ),
        );
      } catch (_) {
        // Fallback to balanced/medium accuracy when indoors or under weak sky view
        try {
          position = await Geolocator.getCurrentPosition(
            locationSettings: const LocationSettings(
              accuracy: LocationAccuracy.medium,
              timeLimit: Duration(seconds: 4),
            ),
          );
        } catch (_) {
          try {
            position = await Geolocator.getLastKnownPosition();
          } catch (_) {}
        }
      }

      if (position == null) {
        try {
          position = await Geolocator.getLastKnownPosition();
        } catch (_) {}
      }

      if (position != null) {
        return LocationFixResult(
          latitude: position.latitude,
          longitude: position.longitude,
        );
      }
      return const LocationFixResult(
        errorMessage: 'Could not lock GPS signal right now. Try again outdoors or paste a Google Maps link.',
      );
    } catch (e) {
      return LocationFixResult(
        errorMessage: 'Location error: $e',
      );
    }
  }

  /// Tries to get the current GPS coordinates without prompting repeatedly.
  static Future<({double latitude, double longitude})?> getCurrentLocation({
    bool promptIfDenied = false,
  }) async {
    final res = await getCurrentLocationWithStatus(promptIfDenied: promptIfDenied);
    if (res.hasLocation) {
      return (latitude: res.latitude!, longitude: res.longitude!);
    }
    return null;
  }

  /// Builds a Google Maps search/pin URL from coordinates
  static String buildMapsUrl(double latitude, double longitude) {
    return 'https://maps.google.com/?q=$latitude,$longitude';
  }
}
