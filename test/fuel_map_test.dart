import 'dart:async';
import 'package:daily_collection_app/models/fuel_entry.dart';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:daily_collection_app/services/fuel_map_service.dart';
import 'package:daily_collection_app/services/fuel_photo_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as img;
import 'package:shared_preferences/shared_preferences.dart';
import 'fuel_feature_test.dart' as fixture;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));
  final tile = img.encodePng(
    img.Image(width: 256, height: 256)..clear(img.ColorRgb8(190, 215, 180)),
  );
  final place = jsonEncode({
    'features': [
      {
        'properties': {
          'name': 'Wakad',
          'street': 'Park Street',
          'city': 'Pimpri-Chinchwad',
          'state': 'Maharashtra',
          'country': 'India',
          'postcode': '411057',
        },
      },
    ],
  });

  testWidgets(
    'map uses captured coordinates, centres the pin and caches tiles',
    (tester) async {
      await tester.runAsync(() async {
        final requests = <http.Request>[];
        final service = FuelMapService(
          client: MockClient((r) async {
            requests.add(r);
            expect(r.headers.containsKey('x-staff-auth'), isFalse);
            expect(r.body, isEmpty);
            if (r.url.host == 'photon.komoot.io') {
              expect(r.url.queryParameters['lat'], '18.598992');
              return http.Response(place, 200);
            }
            expect(r.headers['user-agent'], contains('PurvaERP-Fuel'));
            return http.Response.bytes(tile, 200);
          }),
        );
        final result = await service.load(18.598992, 73.779183);
        expect(result.title, 'Pimpri-Chinchwad, Maharashtra, India');
        expect(result.address, contains('Park Street'));
        final map = img.decodePng(result.mapPng!)!;
        expect(map.width, 256);
        expect(map.height, 256);
        expect(map.getPixel(128, 120).r, greaterThan(200));
        expect(map.getPixel(128, 120).g, lessThan(70));
        expect(map.getPixel(10, 10).g, 215);
        final count = requests
            .where((r) => r.url.host == 'tile.openstreetmap.org')
            .length;
        expect(count, inInclusiveRange(1, 4));
        await service.load(18.598992, 73.779183);
        expect(
          requests.where((r) => r.url.host == 'tile.openstreetmap.org').length,
          count,
        );
      });
    },
  );
  test('missing address or map returns a truthful partial result', () async {
    final result = await FuelMapService(
      client: MockClient(
        (r) async => r.url.host == 'photon.komoot.io'
            ? http.Response(place, 200)
            : http.Response('Unavailable', 503),
      ),
    ).load(18.6, 73.7);
    expect(result.address, contains('Park Street'));
    expect(result.mapPng, isNull);
    expect(FuelMapService.parsePlace({'features': []}).title, isEmpty);
  });
  test('slow services and invalid coordinates never block evidence', () async {
    final service = FuelMapService(
      client: MockClient((_) => Completer<http.Response>().future),
      deadline: const Duration(milliseconds: 30),
    );
    final result = await service
        .load(18.6, 73.7)
        .timeout(const Duration(seconds: 1));
    expect(result.mapPng, isNull);
    expect(result.address, isEmpty);
    expect((await service.load(double.nan, 73.7)).mapPng, isNull);
  });
  test('provider error images are never stamped or cached as maps', () async {
    var tileRequests = 0;
    final service = FuelMapService(
      client: MockClient((r) async {
        if (r.url.host == 'photon.komoot.io') return http.Response(place, 200);
        tileRequests++;
        return http.Response.bytes(
          tile,
          200,
          headers: {'cache-control': 'no-cache'},
        );
      }),
    );
    expect((await service.load(18.6, 73.7)).mapPng, isNull);
    final firstRequests = tileRequests;
    expect((await service.load(18.6, 73.7)).mapPng, isNull);
    expect(tileRequests, greaterThan(firstRequests));
  });
  test(
    'viewport handles tile boundaries and date line without extra downloads',
    () {
      for (final location in [
        (18.6, 73.7),
        (0.0, 0.0),
        (85.0, 180.0),
        (-85.0, -180.0),
      ]) {
        final view = FuelMapViewport(location.$1, location.$2);
        expect(view.tiles.length, lessThanOrEqualTo(4));
        expect(view.left.isFinite && view.top.isFinite, isTrue);
      }
    },
  );
  testWidgets(
    'GPS camera stamp renders map, full photo and long address within upload limit',
    (tester) async {
      await tester.runAsync(() async {
        const preview = String.fromEnvironment('FUEL_MAP_PREVIEW');
        const liveFixtures = String.fromEnvironment('FUEL_MAP_FIXTURES');
        final service = FuelMapService(
          client: MockClient((r) async {
            if (liveFixtures.isNotEmpty) {
              final file = r.url.host == 'photon.komoot.io'
                  ? File('$liveFixtures/place.json')
                  : File(
                      '$liveFixtures/${r.url.pathSegments[1]}-${r.url.pathSegments[2]}',
                    );
              return http.Response.bytes(file.readAsBytesSync(), 200);
            }
            return r.url.host == 'photon.komoot.io'
                ? http.Response(place, 200)
                : http.Response.bytes(tile, 200);
          }),
        );
        final map = await service.load(18.598992, 73.779183);
        final photo = img.Image(width: 1280, height: 720)
          ..clear(img.ColorRgb8(225, 230, 235));
        img.fillRect(
          photo,
          x1: 160,
          y1: 100,
          x2: 1120,
          y2: 580,
          color: img.ColorRgb8(38, 53, 46),
        );
        img.drawString(
          photo,
          '2003.76',
          font: img.arial48,
          x: 500,
          y: 310,
          color: img.ColorRgb8(215, 255, 195),
        );
        final entry = fixture.entry();
        final evidence = entry.toJson()
          ..addAll({
            'address': map.address,
            'latitude': 18.598992,
            'longitude': 73.779183,
            'amountPaise': 200376,
            'driverName': 'उमेश पाटील',
            'vehicleNumber': 'MH 14 HG 2426',
          });
        final output = await stampFuelPhoto(
          FuelCapture(
            bytes: Uint8List.fromList(img.encodeJpg(photo)),
            capturedAt: entry.capturedAt,
          ),
          FuelEntry.fromJson(evidence),
          mapContext: map,
        );
        final rendered = img.decodeJpg(output)!;
        expect(rendered.width, 1280);
        expect(rendered.height, greaterThan(720));
        expect(rendered.getPixel(10, 10).r, closeTo(225, 8));
        expect(output.length, lessThan(4 * 1024 * 1024));
        if (preview.isNotEmpty) File(preview).writeAsBytesSync(output);
      });
    },
  );
}
