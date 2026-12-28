import 'dart:async';
import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:daily_collection_app/services/fuel_amount_service.dart';
import 'package:daily_collection_app/services/fuel_photo_service.dart';
import 'package:daily_collection_app/services/fuel_service.dart';
import 'package:daily_collection_app/services/ocr/ocr_stub_bridge.dart';

Position fix({double accuracy = 8}) => Position(
  latitude: 18.83,
  longitude: 73.80,
  timestamp: DateTime.now(),
  accuracy: accuracy,
  altitude: 0,
  altitudeAccuracy: 0,
  heading: 0,
  headingAccuracy: 0,
  speed: 0,
  speedAccuracy: 0,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'Android reads the bundled OCR channel before any network/key request',
    () async {
      const channel = MethodChannel('com.purva.daily_collection/fuel_ocr');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'readText');
        expect(call.arguments['bytes'], [1, 2, 3]);
        return 'AMOUNT\nRs. 2,003.76\nQuantity 22.1 KG\nRate 90.66';
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      expect(
        await OcrBridge.extractFuelTextFromBase64(base64Encode([1, 2, 3])),
        contains('2,003.76'),
      );
      final service = FuelAmountService(
        preferLocal: true,
        apiKey: () async =>
            throw StateError('Offline extraction must not request a key'),
        client: () =>
            throw StateError('Offline extraction must not send a request'),
      );
      expect(await service.extract(Uint8List.fromList([1, 2, 3])), 200376);
    },
  );
  test(
    'pump currency labels accepted without mistaking litres rate or ambiguous values',
    () {
      for (final value in [
        'Rs. 2003.76',
        'Rs.2003.76',
        '₹ 2003.76',
        '2003.76 Rs',
        'Rupees\n2003.76',
        'AMOUNT\nRs. 2003.76',
      ]) {
        expect(FuelAmountService.parseText(value), 200376, reason: value);
      }
      for (final value in [
        'Rate Rs 90.66',
        '2003.76\n22.1\n90.66',
        'Total KG 22.1',
        'Rs 200\nRs 300',
        'Rupees 2003.76 22.1',
      ]) {
        expect(FuelAmountService.parseText(value), isNull, reason: value);
      }
    },
  );
  test(
    'native GPS retries hardware provider when fused fix fails or is coarse',
    () async {
      for (final coarse in [true, false]) {
        final requests = <bool>[];
        final result = await getNativeFuelPosition(
          serviceEnabled: () async => true,
          checkPermission: () async => LocationPermission.whileInUse,
          accuracyStatus: () async => LocationAccuracyStatus.precise,
          locate: (forceGps) async {
            requests.add(forceGps);
            if (!forceGps && !coarse) throw TimeoutException('fused stalled');
            return fix(accuracy: forceGps ? 8 : 2000);
          },
        );
        expect(result.accuracy, 8);
        expect(requests, [false, true]);
      }
    },
  );
  test(
    'disabled GPS, blocked permission and approximate-only access are actionable',
    () async {
      for (var mode = 0; mode < 3; mode++) {
        await expectLater(
          getNativeFuelPosition(
            serviceEnabled: () async => mode != 0,
            checkPermission: () async => mode == 1
                ? LocationPermission.deniedForever
                : LocationPermission.whileInUse,
            accuracyStatus: () async => LocationAccuracyStatus.reduced,
            locate: (_) async => throw StateError('Must not acquire GPS'),
          ),
          throwsA(
            isA<FuelServiceException>().having(
              (e) => e.message,
              'action',
              contains(mode == 0 ? 'Location settings' : 'App permissions'),
            ),
          ),
        );
      }
    },
  );
  test(
    'native permission request completes before acquisition; fine fix returns immediately',
    () async {
      final events = <String>[];
      final position = await getNativeFuelPosition(
        serviceEnabled: () async => true,
        checkPermission: () async => LocationPermission.denied,
        requestPermission: () async {
          events.add('permission');
          return LocationPermission.whileInUse;
        },
        accuracyStatus: () async => LocationAccuracyStatus.precise,
        locate: (_) async {
          events.add('fix');
          return fix();
        },
      );
      expect(position.accuracy, 8);
      expect(events, ['permission', 'fix']);
    },
  );
}
