import 'dart:async';
import 'dart:convert';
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

Future<Uint8List> stampFuelPhoto(FuelCapture capture, FuelEntry entry) async {
  await (_stampFont ??= _loadStampFont());
  final bytes = await compute(_preparePhoto, capture.bytes);
  final codec = await ui.instantiateImageCodec(bytes);
  final photo = (await codec.getNextFrame()).image;
  codec.dispose();
  final width = photo.width.toDouble();
  final scale = width / 720;
  final inset = 28 * scale;
  final textWidth = width - inset * 2;
  final texts = <TextPainter>[];
  TextPainter text(
    String value,
    double size,
    Color color, {
    bool bold = false,
  }) {
    final painter = TextPainter(
      text: TextSpan(
        text: value,
        style: TextStyle(
          fontSize: size * scale,
          height: 1.3,
          fontFamily: 'FuelDevanagari',
          color: color,
          fontWeight: bold ? FontWeight.w700 : FontWeight.w400,
        ),
      ),
      textDirection: ui.TextDirection.ltr,
    )..layout(maxWidth: textWidth);
    texts.add(painter);
    return painter;
  }

  // Measure every line, including wrapped/unicode names. A fixed bitmap-font
  // line height previously let wrapped vehicle/fuel text overlap the amount.
  final heading = text(
    'GPS CAMERA  •  FUEL RECEIPT',
    17,
    const Color(0xFF5EEAD4),
    bold: true,
  );
  final vehicle = text(entry.vehicleNumber, 30, Colors.white, bold: true);
  final amount = text(
    '${entry.fuelType}  •  ₹${entry.amount.toStringAsFixed(2)}',
    26,
    Colors.white,
    bold: true,
  );
  final driver = text(
    'Driver: ${entry.driverName}',
    20,
    const Color(0xFFE2E8F0),
  );
  final date = text(
    '${DateFormat('dd MMM yyyy  •  hh:mm:ss a').format(entry.indiaCapturedAt)} IST',
    20,
    const Color(0xFFE2E8F0),
  );
  final gps = text(
    '${entry.latitude.toStringAsFixed(6)}, ${entry.longitude.toStringAsFixed(6)}',
    21,
    Colors.white,
  );
  final accuracy = text(
    'GPS accuracy: +/- ${entry.accuracy.round()} m',
    17,
    const Color(0xFF94A3B8),
  );
  final address = entry.address.trim().isEmpty
      ? null
      : text(entry.address.trim(), 19, const Color(0xFFE2E8F0));
  final rows = [
    heading,
    vehicle,
    amount,
    driver,
    date,
    gps,
    accuracy,
    ?address,
  ];
  final gap = 10 * scale;
  final footerHeight =
      inset * 2 +
      rows.fold<double>(0, (sum, p) => sum + p.height) +
      gap * (rows.length - 1) +
      12 * scale;
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  // Keep the full meter/receipt visible. The GPS card is below the image.
  canvas.drawImage(photo, Offset.zero, Paint());
  final top = photo.height.toDouble();
  canvas.drawRect(
    Rect.fromLTWH(0, top, width, footerHeight),
    Paint()..color = const Color(0xFF0F172A),
  );
  canvas.drawRect(
    Rect.fromLTWH(0, top, width, 5 * scale),
    Paint()..color = const Color(0xFF14B8A6),
  );
  var y = top + inset;
  for (final row in rows) {
    row.paint(canvas, Offset(inset, y));
    y += row.height + gap;
    if (identical(row, heading)) y += 12 * scale;
  }
  final picture = recorder.endRecording();
  final output = await picture.toImage(
    photo.width,
    (top + footerHeight).ceil(),
  );
  final png = await output.toByteData(format: ui.ImageByteFormat.png);
  picture.dispose();
  photo.dispose();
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
