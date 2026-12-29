import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:image/image.dart' as img;
import 'package:intl/intl.dart';
import '../models/fuel_entry.dart';
import '../widgets/in_app_bill_camera_screen.dart';
import 'fuel_service.dart';
import 'fuel_map_service.dart';

class FuelCapture {
  final Uint8List bytes;
  final DateTime capturedAt;
  final DateTime? locationCapturedAt;
  final double? latitude, longitude, accuracy;
  final String suggestedPump, address;
  const FuelCapture({
    required this.bytes,
    required this.capturedAt,
    this.locationCapturedAt,
    this.latitude,
    this.longitude,
    this.accuracy,
    this.suggestedPump = '',
    this.address = '',
  });

  bool get hasLocation =>
      locationCapturedAt != null &&
      latitude != null &&
      longitude != null &&
      accuracy != null;

  FuelCapture withPosition(Position position) => FuelCapture(
    bytes: bytes,
    capturedAt: capturedAt,
    locationCapturedAt: position.timestamp.toUtc(),
    latitude: position.latitude,
    longitude: position.longitude,
    accuracy: position.accuracy,
    suggestedPump: suggestedPump,
    address: address,
  );
}

bool isUsableFuelPosition(Position position, DateTime now) =>
    position.latitude.isFinite &&
    position.longitude.isFinite &&
    position.latitude.abs() <= 90 &&
    position.longitude.abs() <= 180 &&
    position.accuracy.isFinite &&
    position.accuracy >= 0 &&
    position.accuracy <= 150 &&
    now.toUtc().difference(position.timestamp.toUtc()).abs() <=
        const Duration(seconds: 30);

/// Watch updates so an initial coarse fix can improve instead of failing the photo.
/// Every exit cancels the watch, including timeout, navigation and a retake.
Future<Position> watchFuelPosition({
  required Stream<Position> positions,
  Duration deadline = const Duration(seconds: 30),
  Future<void>? cancelled,
  DateTime Function()? clock,
}) async {
  final result = Completer<Position>();
  final subscription = positions.listen(
    (position) {
      if (!result.isCompleted &&
          isUsableFuelPosition(position, (clock ?? DateTime.now)())) {
        result.complete(position);
      }
    },
    onError: (Object error, StackTrace stack) {
      // Browsers may report a temporary unavailable fix and then recover on
      // the same watch. Keep waiting within the overall deadline in that case.
      if (error is PositionUpdateException || error is TimeoutException) return;
      if (!result.isCompleted) result.completeError(error, stack);
    },
    onDone: () {
      if (!result.isCompleted) {
        result.completeError(
          const FuelServiceException(
            'Location is unavailable. Turn on Location and tap Retry GPS.',
          ),
        );
      }
    },
  );
  if (cancelled != null) {
    unawaited(
      cancelled.then((_) {
        if (!result.isCompleted) {
          result.completeError(
            const FuelServiceException('Location request cancelled.'),
          );
        }
      }),
    );
  }
  try {
    return await result.future.timeout(deadline);
  } finally {
    await subscription.cancel();
  }
}

Future<Position> getFuelPosition({
  Future<LocationPermission> Function()? checkPermission,
  Future<LocationPermission> Function()? requestPermission,
  Future<Position> Function()? locate,
  Future<void>? cancelled,
  bool? web,
  Duration deadline = const Duration(seconds: 30),
}) async {
  try {
    // The browser watch requests permission itself. requestPermission would
    // make an additional unbounded GPS request in geolocator_web.
    if (!(web ?? kIsWeb)) {
      return await getNativeFuelPosition(
        checkPermission: checkPermission,
        requestPermission: requestPermission,
        cancelled: cancelled,
        locate: locate == null ? null : (_) => locate(),
      );
    }
    if (locate != null) return await locate().timeout(deadline);
    return await watchFuelPosition(
      positions: Geolocator.getPositionStream(
        locationSettings: (web ?? kIsWeb)
            ? WebSettings(
                accuracy: LocationAccuracy.high,
                maximumAge: const Duration(seconds: 30),
              )
            : const LocationSettings(accuracy: LocationAccuracy.high),
      ),
      deadline: deadline,
      cancelled: cancelled,
    );
  } on TimeoutException {
    throw const FuelServiceException(
      'GPS is taking longer. Your photo is kept. Turn on Location, allow location access, then tap Retry GPS near the pump.',
    );
  } on PermissionDeniedException {
    throw const FuelServiceException(
      'Location permission was denied. Allow location access for this app in phone/browser settings, then retry.',
    );
  } on LocationServiceDisabledException {
    throw const FuelServiceException(
      'Phone Location is turned off. Turn it on, then tap Retry GPS. Your photo is kept.',
    );
  }
}

/// Use independent one-shot fixes on Android. The geolocator position stream
/// is shared with staff tracking, whose distance/interval settings can prevent
/// a stationary driver at a pump from receiving a new event.
Future<Position> getNativeFuelPosition({
  Future<LocationPermission> Function()? checkPermission,
  Future<LocationPermission> Function()? requestPermission,
  Future<bool> Function()? serviceEnabled,
  Future<LocationAccuracyStatus> Function()? accuracyStatus,
  Future<Position> Function(bool forceGps)? locate,
  Future<void>? cancelled,
}) async {
  if (!await (serviceEnabled ?? Geolocator.isLocationServiceEnabled)().timeout(
    const Duration(seconds: 3),
  )) {
    throw const FuelServiceException(
      'Phone Location is off. Tap Location settings, turn it on, then Retry GPS. Your photo is kept.',
    );
  }
  var permission = await (checkPermission ?? Geolocator.checkPermission)()
      .timeout(const Duration(seconds: 3));
  if (permission == LocationPermission.denied) {
    permission = await (requestPermission ?? Geolocator.requestPermission)()
        .timeout(const Duration(seconds: 20));
  }
  if (permission != LocationPermission.whileInUse &&
      permission != LocationPermission.always) {
    throw const FuelServiceException(
      'Location permission is blocked. Tap App permissions, allow Location while using the app and enable Precise location, then Retry GPS.',
    );
  }
  final android = defaultTargetPlatform == TargetPlatform.android;
  if (android &&
      await (accuracyStatus ?? Geolocator.getLocationAccuracy)().timeout(
            const Duration(seconds: 3),
          ) ==
          LocationAccuracyStatus.reduced) {
    throw const FuelServiceException(
      'Only approximate location is allowed. Tap App permissions → Location → Use precise location, then Retry GPS.',
    );
  }
  Position? last;
  for (final forceGps in [false, true]) {
    final limit = Duration(seconds: forceGps ? 16 : 10);
    try {
      final request =
          (locate != null
                  ? locate(forceGps)
                  : Geolocator.getCurrentPosition(
                      locationSettings: android
                          ? AndroidSettings(
                              accuracy: LocationAccuracy.best,
                              forceLocationManager: forceGps,
                              timeLimit: limit,
                            )
                          : LocationSettings(
                              accuracy: LocationAccuracy.best,
                              timeLimit: limit,
                            ),
                    ))
              .timeout(limit);
      last = await Future.any<Position>([
        request,
        if (cancelled != null)
          cancelled.then<Position>(
            (_) =>
                throw const FuelServiceException('Location request cancelled.'),
          ),
      ]);
      if (isUsableFuelPosition(last, DateTime.now())) return last;
    } on FuelServiceException {
      rethrow;
    } on PermissionDeniedException {
      rethrow;
    } on LocationServiceDisabledException {
      rethrow;
    } catch (_) {
      // Retry once using Android's GPS provider if fused location is stalled.
    }
  }
  throw FuelServiceException(
    last == null
        ? 'GPS could not get a fix. Turn on Precise location and retry outdoors. Your photo and amount are kept.'
        : 'GPS accuracy is ${last.accuracy.round()} m. Wait near the pump outdoors and Retry GPS; an accuracy of 150 m or better is required.',
  );
}

Future<FuelCapture?> captureFuelPhoto(
  BuildContext context, {
  ValueChanged<String>? onStatus,
}) async {
  onStatus?.call('Opening camera…');
  if (!context.mounted) return null;
  final photos = await Navigator.of(context).push<List<String>>(
    MaterialPageRoute(
      builder: (_) =>
          const InAppBillCameraScreen(cameraOnly: true, singlePhoto: true),
    ),
  );
  if (photos == null || photos.isEmpty) return null;
  final capturedAt = DateTime.now().toUtc();
  if (!context.mounted) return null;
  return FuelCapture(
    bytes: base64Decode(photos.first),
    capturedAt: capturedAt,
    // Exact GPS identifies the refill; no station-name entry or external
    // address lookup holds up the camera or upload.
  );
}

Future<Uint8List> stampFuelPhoto(
  FuelCapture capture,
  FuelEntry entry, {
  FuelMapContext? mapContext,
}) async {
  await (_stampFont ??= _loadStampFont());
  final bytes = await compute(_preparePhoto, capture.bytes);
  final codec = await ui.instantiateImageCodec(bytes);
  final photo = (await codec.getNextFrame()).image;
  codec.dispose();
  ui.Image? map;
  if (mapContext?.mapPng != null) {
    try {
      final mapCodec = await ui.instantiateImageCodec(mapContext!.mapPng!);
      map = (await mapCodec.getNextFrame()).image;
      mapCodec.dispose();
    } catch (_) {}
  }
  final width = photo.width.toDouble();
  final scale = width / 720;
  final inset = 16 * scale, mapSize = 164 * scale;
  final textX = inset * 2 + mapSize;
  final textWidth = width - textX - inset * 2;
  final texts = <TextPainter>[];
  TextPainter text(
    String value,
    double size,
    Color color, {
    bool bold = false,
    double? maxWidth,
  }) {
    final painter = TextPainter(
      text: TextSpan(
        text: value,
        style: TextStyle(
          fontSize: size * scale,
          height: 1.25,
          fontFamily: 'FuelDevanagari',
          color: color,
          fontWeight: bold ? FontWeight.w700 : FontWeight.w400,
        ),
      ),
      textDirection: ui.TextDirection.ltr,
    )..layout(maxWidth: maxWidth ?? textWidth);
    texts.add(painter);
    return painter;
  }

  final place = mapContext?.title.trim() ?? '';
  final address = entry.address.trim();
  final rows = [
    text(place.isEmpty ? 'GPS location' : place, 22, Colors.white, bold: true),
    text(
      address.isEmpty
          ? 'Address unavailable • GPS coordinates recorded'
          : address,
      16,
      const Color(0xFFE5E7EB),
    ),
    text(
      'Lat ${entry.latitude.toStringAsFixed(6)}°  Long ${entry.longitude.toStringAsFixed(6)}°',
      16,
      Colors.white,
    ),
    text(
      '${DateFormat('EEEE, dd/MM/yyyy  hh:mm a').format(entry.indiaCapturedAt)}\nGMT +05:30  •  Accuracy +/- ${entry.accuracy.round()} m',
      15,
      const Color(0xFFE5E7EB),
    ),
    text(
      '${entry.vehicleNumber}  •  ${entry.fuelType}  •  ₹${entry.amount.toStringAsFixed(2)}',
      18,
      Colors.white,
      bold: true,
    ),
    text('Driver: ${entry.driverName}', 16, const Color(0xFFE5E7EB)),
  ];
  final gap = 5 * scale;
  final rowsHeight =
      rows.fold<double>(0, (sum, p) => sum + p.height) +
      gap * (rows.length - 1);
  final brand = text(
    'PURVA  •  GPS CAMERA',
    13,
    Colors.white,
    bold: true,
    maxWidth: width - 2 * inset,
  );
  final credit = text(
    '© OpenStreetMap contributors\nopenstreetmap.org/copyright',
    10,
    const Color(0xFFE5E7EB),
    maxWidth: mapSize,
  );
  final top = photo.height.toDouble();
  final cardTop = top + brand.height + inset;
  final contentHeight = math.max(rowsHeight, mapSize + credit.height + gap);
  final footerHeight = brand.height + contentHeight + inset * 3;
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.drawImage(photo, Offset.zero, Paint());
  // A short photo-backed footer gives the GPS-camera look without hiding any
  // part of the original pump display/receipt behind the location card.
  canvas.drawImageRect(
    photo,
    Rect.fromLTWH(
      0,
      math.max(0, top - 24 * scale),
      width,
      math.min(top, 24 * scale),
    ),
    Rect.fromLTWH(0, top, width, footerHeight),
    Paint(),
  );
  canvas.drawRect(
    Rect.fromLTWH(0, top, width, footerHeight),
    Paint()..color = const Color(0xA6000000),
  );
  brand.paint(canvas, Offset(width - inset - brand.width, top + 6 * scale));
  final card = RRect.fromRectAndRadius(
    Rect.fromLTWH(inset, cardTop, width - inset * 2, contentHeight + inset),
    Radius.circular(10 * scale),
  );
  canvas.drawRRect(card, Paint()..color = const Color(0xC724282D));
  final mapRect = Rect.fromLTWH(
    inset + 8 * scale,
    cardTop + 8 * scale,
    mapSize,
    mapSize,
  );
  canvas.save();
  canvas.clipRRect(
    RRect.fromRectAndRadius(mapRect, Radius.circular(8 * scale)),
  );
  if (map != null) {
    canvas.drawImageRect(
      map,
      Rect.fromLTWH(0, 0, map.width.toDouble(), map.height.toDouble()),
      mapRect,
      Paint(),
    );
  } else {
    canvas.drawRect(mapRect, Paint()..color = const Color(0xFF3D4853));
    final center = mapRect.center;
    canvas.drawCircle(
      center.translate(0, -12 * scale),
      17 * scale,
      Paint()..color = const Color(0xFFEF4444),
    );
    final pin = Path()
      ..moveTo(center.dx - 12 * scale, center.dy - 4 * scale)
      ..lineTo(center.dx + 12 * scale, center.dy - 4 * scale)
      ..lineTo(center.dx, center.dy + 16 * scale)
      ..close();
    canvas.drawPath(pin, Paint()..color = const Color(0xFFEF4444));
    canvas.drawCircle(
      center.translate(0, -12 * scale),
      6 * scale,
      Paint()..color = Colors.white,
    );
    final missing = text(
      'Map unavailable',
      13,
      Colors.white,
      maxWidth: mapSize - 16 * scale,
    );
    missing.paint(
      canvas,
      Offset(
        mapRect.left + 8 * scale,
        mapRect.bottom - missing.height - 12 * scale,
      ),
    );
  }
  canvas.restore();
  if (map != null || address.isNotEmpty) {
    credit.paint(canvas, Offset(mapRect.left, mapRect.bottom + gap));
  }
  var y = cardTop + 8 * scale;
  for (final row in rows) {
    row.paint(canvas, Offset(textX + 8 * scale, y));
    y += row.height + gap;
  }
  final picture = recorder.endRecording();
  final output = await picture.toImage(
    photo.width,
    (top + footerHeight).ceil(),
  );
  final png = await output.toByteData(format: ui.ImageByteFormat.png);
  picture.dispose();
  photo.dispose();
  map?.dispose();
  output.dispose();
  for (final painter in texts) {
    painter.dispose();
  }
  if (png == null) {
    throw const FuelServiceException(
      'Could not stamp the photo. Please retry.',
    );
  }
  return compute(_encodeStampedJpeg, png.buffer.asUint8List());
}

Future<void>? _stampFont;
Future<void> _loadStampFont() async {
  try {
    final loader = FontLoader('FuelDevanagari')
      ..addFont(rootBundle.load('assets/fonts/NotoSansDevanagari.ttf'));
    await loader.load();
  } catch (_) {
    _stampFont = null;
    rethrow;
  }
}

Uint8List _preparePhoto(Uint8List bytes) {
  var photo = img.decodeImage(bytes);
  if (photo == null) {
    throw const FuelServiceException(
      'Could not read the photo. Please retake it.',
    );
  }
  photo = img.bakeOrientation(photo);
  photo = img.copyResize(photo, width: photo.width.clamp(720, 1280));
  return Uint8List.fromList(img.encodeJpg(photo, quality: 92));
}

Uint8List _encodeStampedJpeg(Uint8List png) =>
    Uint8List.fromList(img.encodeJpg(img.decodePng(png)!, quality: 85));
