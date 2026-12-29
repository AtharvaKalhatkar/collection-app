import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:image/image.dart' as img;
import 'package:shared_preferences/shared_preferences.dart';
import 'supabase_service.dart';

class FuelMapContext {
  final String title, address;
  final Uint8List? mapPng;
  const FuelMapContext({this.title = '', this.address = '', this.mapPng});
}

/// A single 256px viewport at the captured fix, not a fleet/background map.
class FuelMapViewport {
  static const zoom = 16;
  final double left, top;
  FuelMapViewport(double latitude, double longitude)
    : left = (longitude + 180) / 360 * 65536 * 256 - 128,
      top =
          (1 -
                  math.log(
                        math.tan(
                              latitude.clamp(-85.05112878, 85.05112878) *
                                  math.pi /
                                  180,
                            ) +
                            1 /
                                math.cos(
                                  latitude.clamp(-85.05112878, 85.05112878) *
                                      math.pi /
                                      180,
                                ),
                      ) /
                      math.pi) /
              2 *
              65536 *
              256 -
          128;
  List<({int x, int y})> get tiles => [
    for (var y = (top / 256).floor(); y <= ((top + 255) / 256).floor(); y++)
      for (var x = (left / 256).floor(); x <= ((left + 255) / 256).floor(); x++)
        (x: x, y: y),
  ];
}

class FuelMapService {
  final http.Client? client;
  final Duration deadline;
  FuelMapService({this.client, this.deadline = const Duration(seconds: 4)});
  static const _ua =
      'PurvaERP-Fuel/1.0 (+https://purva-enterprises.kalhatkaratharva01.workers.dev)';
  static const _cacheKey = 'fuel_map_tiles_cache_v1';
  static Future<void> _cacheQueue = Future.value();

  Future<FuelMapContext> load(double latitude, double longitude) async {
    if (!latitude.isFinite ||
        !longitude.isFinite ||
        latitude.abs() > 90 ||
        longitude.abs() > 180) {
      return const FuelMapContext();
    }
    if (client == null && SupabaseService().isTestMode) {
      return const FuelMapContext();
    }
    final transport = client ?? http.Client();
    final headers = <String, String>{if (!kIsWeb) 'User-Agent': _ua};
    final viewport = FuelMapViewport(latitude, longitude);
    String title = '', address = '';
    Uint8List? map;
    try {
      await Future.wait([
        () async {
          try {
            final response = await transport
                .get(
                  Uri.https('photon.komoot.io', '/reverse', {
                    'lat': '$latitude',
                    'lon': '$longitude',
                    'limit': '1',
                    'lang': 'en',
                  }),
                  headers: headers,
                )
                .timeout(deadline);
            if (response.statusCode == 200) {
              final place = parsePlace(jsonDecode(response.body));
              title = place.title;
              address = place.address;
            }
          } catch (_) {}
        }(),
        () async {
          try {
            final tiles = await Future.wait(
              viewport.tiles.map((tile) async {
                final key = '16/${tile.x % 65536}/${tile.y.clamp(0, 65535)}';
                Uint8List? bytes = await _cached(key);
                if (bytes == null) {
                  final response = await transport
                      .get(
                        Uri.parse('https://tile.openstreetmap.org/$key.png'),
                        headers: headers,
                      )
                      .timeout(deadline);
                  if (response.statusCode != 200 ||
                      response.headers.containsKey('x-blocked') ||
                      response.headers['cache-control'] == 'no-cache' ||
                      response.bodyBytes.length > 512000) {
                    return null;
                  }
                  bytes = response.bodyBytes;
                  if (img.decodePng(bytes) == null) return null;
                  await _cache(key, bytes);
                }
                return (x: tile.x, y: tile.y, bytes: bytes);
              }),
            );
            if (tiles.any((t) => t == null)) return;
            map = await compute(composeFuelMap, {
              'left': viewport.left,
              'top': viewport.top,
              'tiles': [
                for (final t in tiles) {'x': t!.x, 'y': t.y, 'bytes': t.bytes},
              ],
            });
          } catch (_) {}
        }(),
      ]).timeout(deadline);
    } catch (_) {
      // Location evidence is valid even if online map/address data is unavailable.
    } finally {
      if (client == null) transport.close();
    }
    return FuelMapContext(title: title, address: address, mapPng: map);
  }

  static FuelMapContext parsePlace(dynamic json) {
    final features = json is Map ? json['features'] : null;
    if (features is! List || features.isEmpty) return const FuelMapContext();
    final p = features.first is Map ? features.first['properties'] : null;
    if (p is! Map) return const FuelMapContext();
    String value(String key) =>
        p[key] is String ? (p[key] as String).trim() : '';
    String unique(Iterable<String> values) =>
        values.where((v) => v.isNotEmpty).toSet().join(', ');
    final city = value('city').isNotEmpty ? value('city') : value('district');
    final title = unique([city, value('state'), value('country')]);
    final address = unique([
      value('name'),
      value('street'),
      value('locality'),
      city,
      value('postcode'),
      value('state'),
      value('country'),
    ]);
    return FuelMapContext(
      title: title,
      address: address.length > 180 ? address.substring(0, 180) : address,
    );
  }

  // Keep on-demand tiles for >=7 days, including native clients without HTTP cache.
  static Future<Uint8List?> _cached(String key) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final all = jsonDecode(prefs.getString(_cacheKey) ?? '{}') as Map;
      final cached = all[key];
      if (cached is Map &&
          DateTime.now().millisecondsSinceEpoch - (cached['at'] as int) <
              const Duration(days: 7).inMilliseconds) {
        return base64Decode(cached['data'] as String);
      }
    } catch (_) {}
    return null;
  }

  static Future<void> _cache(String key, Uint8List bytes) {
    _cacheQueue = _cacheQueue.then((_) async {
      try {
        final prefs = await SharedPreferences.getInstance();
        final all =
            jsonDecode(prefs.getString(_cacheKey) ?? '{}')
                as Map<String, dynamic>;
        final now = DateTime.now().millisecondsSinceEpoch;
        all.removeWhere(
          (_, v) =>
              v is! Map ||
              now - (v['at'] as int) >= const Duration(days: 7).inMilliseconds,
        );
        all[key] = {'at': now, 'data': base64Encode(bytes)};
        // No prefetch; only the viewport actually shown to the driver is fetched.
        await prefs.setString(_cacheKey, jsonEncode(all));
      } catch (_) {}
    });
    return _cacheQueue;
  }
}

Uint8List composeFuelMap(Map<String, dynamic> input) {
  final left = (input['left'] as num).toDouble(),
      top = (input['top'] as num).toDouble();
  final baseX = (left / 256).floor(), baseY = (top / 256).floor();
  final mosaic = img.Image(width: 512, height: 512);
  for (final tile in input['tiles'] as List) {
    final decoded = img.decodePng(tile['bytes'] as Uint8List)!;
    img.compositeImage(
      mosaic,
      decoded,
      dstX: ((tile['x'] as int) - baseX) * 256,
      dstY: ((tile['y'] as int) - baseY) * 256,
      dstW: 256,
      dstH: 256,
    );
  }
  final result = img.copyCrop(
    mosaic,
    x: (left - baseX * 256).floor(),
    y: (top - baseY * 256).floor(),
    width: 256,
    height: 256,
  );
  // The pin tip is the captured GPS fix at the viewport centre.
  img.fillPolygon(
    result,
    vertices: [img.Point(118, 108), img.Point(138, 108), img.Point(128, 128)],
    color: img.ColorRgb8(220, 38, 38),
  );
  img.fillCircle(
    result,
    x: 128,
    y: 105,
    radius: 13,
    color: img.ColorRgb8(220, 38, 38),
  );
  img.fillCircle(
    result,
    x: 128,
    y: 105,
    radius: 5,
    color: img.ColorRgb8(255, 255, 255),
  );
  return Uint8List.fromList(img.encodePng(result));
}
