import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:daily_collection_app/models/fuel_entry.dart';
import 'package:daily_collection_app/models/user_model.dart';
import 'package:daily_collection_app/providers/auth_provider.dart';
import 'package:daily_collection_app/providers/collection_provider.dart';
import 'package:daily_collection_app/screens/home_dashboard_screen.dart';
import 'package:daily_collection_app/screens/fuel_register_screen.dart';
import 'package:daily_collection_app/screens/fuel_upload_screen.dart';
import 'package:daily_collection_app/services/fuel_photo_service.dart';
import 'package:daily_collection_app/services/fuel_map_service.dart';
import 'package:daily_collection_app/services/fuel_service.dart';
import 'package:daily_collection_app/services/fuel_amount_service.dart';
import 'package:daily_collection_app/utils/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as img;
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

UserModel user(UserRole role) => UserModel(
  id: role.name,
  name: 'Driver One',
  phone: '9000000000',
  password: 'test:::metadata',
  role: role,
);
FuelEntry entry() => FuelEntry(
  id: '12345678-1234-4123-8123-123456789abc',
  date: '2026-12-28',
  driverId: 'driver',
  driverName: 'Driver One',
  vehicleNumber: 'MH12 AB1234',
  fuelType: 'CNG',
  pumpName: 'Station One',
  address: 'Chakan',
  amountPaise: 123450,
  capturedAt: DateTime.utc(2026, 12, 27, 19),
  locationCapturedAt: DateTime.utc(2026, 12, 27, 19),
  latitude: 18.7,
  longitude: 73.8,
  accuracy: 10,
);

class FakeAuth extends AuthProvider {
  final UserModel value;
  FakeAuth(this.value);
  @override
  UserModel get currentUser => value;
  @override
  Future<void> initialize() async {}
}

class FakeFuel extends FuelService {
  List<String> vehicles = ['MH12 AB1234'];
  String? requestedDate;
  FuelEntry? saved;
  int uploads = 0;
  int deletions = 0;
  @override
  Future<List<String>> loadVehicles(UserModel u) async => vehicles;
  @override
  Future<void> upload(UserModel u, FuelEntry e, Uint8List p) async {
    saved = e;
    uploads++;
  }

  @override
  Future<List<FuelEntry>> list(UserModel u, String date) async {
    requestedDate = date;
    return deletions == 0 ? [entry()] : [];
  }

  @override
  Future<Uint8List> photo(UserModel u, FuelEntry e) async =>
      Uint8List.fromList(img.encodeJpg(img.Image(width: 20, height: 20)));
  @override
  Future<void> delete(UserModel u, FuelEntry e) async {
    deletions++;
  }
}

class FakeFuelMap extends FuelMapService {
  @override
  Future<FuelMapContext> load(double latitude, double longitude) async =>
      FuelMapContext(
        title: 'Chakan, Maharashtra, India',
        address: 'Chakan, Pune, Maharashtra, India',
        mapPng: Uint8List.fromList(
          img.encodePng(img.Image(width: 256, height: 256)),
        ),
      );
}

class FuelHomeCollections extends CollectionProvider {
  FuelHomeCollections() : super(autoInitialize: false);
  @override
  bool get isLoading => false;
}

Widget app(UserRole role, Widget screen) =>
    ChangeNotifierProvider<AuthProvider>(
      create: (_) => FakeAuth(user(role)),
      child: MaterialApp(theme: AppTheme.lightTheme, home: screen),
    );
void main() {
  testWidgets(
    'long camera session does not consume GPS deadline and amount can be retried',
    (tester) async {
      tester.view.physicalSize = const Size(800, 1500);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final camera = Completer<FuelCapture?>();
      var locations = 0, reads = 0;
      await tester.pumpWidget(
        app(
          UserRole.driver,
          FuelUploadScreen(
            service: FakeFuel(),
            capture: (_) => camera.future,
            extractAmount: (_) async => ++reads == 1 ? null : 200376,
            locate: () async {
              locations++;
              return Position(
                latitude: 18.83,
                longitude: 73.80,
                timestamp: DateTime.now(),
                accuracy: 8,
                altitude: 0,
                altitudeAccuracy: 0,
                heading: 0,
                headingAccuracy: 0,
                speed: 0,
                speedAccuracy: 0,
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('fuel_camera')));
      await tester.pump(const Duration(seconds: 45));
      expect(locations, 0);
      camera.complete(
        FuelCapture(
          bytes: Uint8List.fromList(
            img.encodeJpg(img.Image(width: 20, height: 20)),
          ),
          capturedAt: DateTime.now(),
        ),
      );
      await tester.pumpAndSettle();
      expect(locations, 1);
      expect(find.textContaining('GPS attached'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('fuel_retry_amount')));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<TextFormField>(find.byKey(const ValueKey('fuel_amount')))
            .controller!
            .text,
        '2003.76',
      );
    },
  );
  testWidgets('fuel records shortcut is on Super Admin home only', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    for (final scenario in [
      (UserRole.superAdmin, const Size(1200, 2200)),
      (UserRole.superAdmin, const Size(360, 800)),
      (UserRole.office, const Size(360, 800)),
    ]) {
      final role = scenario.$1;
      tester.view.physicalSize = scenario.$2;
      await tester.pumpWidget(
        MultiProvider(
          key: ValueKey(scenario),
          providers: [
            ChangeNotifierProvider<AuthProvider>(
              create: (_) => FakeAuth(user(role)),
            ),
            ChangeNotifierProvider<CollectionProvider>(
              create: (_) => FuelHomeCollections(),
            ),
          ],
          child: MaterialApp(
            theme: AppTheme.lightTheme,
            home: HomeDashboardScreen(
              onNavigateToRoutes: () {},
              onNavigateToCollections: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.text('CNG / Petrol records'),
        role == UserRole.superAdmin ? findsOneWidget : findsNothing,
      );
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('admin opens GPS photo and deletion refreshes the selected day', (
    tester,
  ) async {
    final service = FakeFuel();
    await tester.pumpWidget(
      app(UserRole.superAdmin, FuelRegisterScreen(service: service)),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey('fuel_entry_${entry().id}')));
    await tester.pumpAndSettle();
    expect(find.byType(Image), findsOneWidget);
    expect(find.text('Open GPS location in Maps'), findsOneWidget);
    await tester.tap(find.text('Delete entry'));
    await tester.pumpAndSettle();
    expect(service.deletions, 0);
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(service.deletions, 1);
    expect(find.text('No refills on this date.'), findsOneWidget);
    expect(service.requestedDate, FuelEntry.dateKey(DateTime.now()));
  });

  testWidgets(
    'GPS stamp preserves the full photo and measures long unicode captions',
    (tester) async {
      await tester.runAsync(() async {
        final photo = img.Image(width: 720, height: 420);
        img.fill(photo, color: img.ColorRgb8(220, 225, 230));
        img.fillRect(
          photo,
          x1: 80,
          y1: 70,
          x2: 640,
          y2: 350,
          color: img.ColorRgb8(40, 65, 55),
        );
        img.drawString(
          photo,
          '2003.76',
          font: img.arial48,
          x: 200,
          y: 160,
          color: img.ColorRgb8(220, 255, 210),
        );
        final capture = FuelCapture(
          bytes: Uint8List.fromList(img.encodeJpg(photo)),
          capturedAt: entry().capturedAt,
        );
        final normal = await stampFuelPhoto(capture, entry());
        final long = await stampFuelPhoto(
          capture,
          FuelEntry.fromJson({
            ...entry().toJson(),
            'driverName':
                'उमेश पाटील • A very long driver name that must wrap cleanly across multiple lines',
            'vehicleNumber': 'MH 14 HG 2426',
            'fuelType': 'Petrol',
            'amountPaise': 200376,
          }),
        );
        final rendered = img.decodeJpg(long)!;
        expect(rendered.width, 720);
        expect(rendered.height, greaterThan(img.decodeJpg(normal)!.height));
        expect(rendered.getPixel(10, 10).r, closeTo(220, 8));
        expect(rendered.getPixel(10, rendered.height - 8).r, lessThan(120));
        expect(long.length, lessThan(4 * 1024 * 1024));
        const preview = String.fromEnvironment('FUEL_STAMP_PREVIEW');
        if (preview.isNotEmpty) File(preview).writeAsBytesSync(long);
      });
    },
  );
  test(
    'web GPS uses one bounded request without an extra permission lookup',
    () async {
      var locations = 0;
      final position = Position(
        latitude: 18.7,
        longitude: 73.8,
        timestamp: DateTime.now(),
        accuracy: 10,
        altitude: 0,
        altitudeAccuracy: 0,
        heading: 0,
        headingAccuracy: 0,
        speed: 0,
        speedAccuracy: 0,
      );
      final result = await getFuelPosition(
        web: true,
        checkPermission: () async =>
            throw StateError('Must not query separately'),
        requestPermission: () async =>
            throw StateError('Must not request GPS twice'),
        locate: () async {
          locations++;
          return position;
        },
      );
      expect(result, position);
      expect(locations, 1);
    },
  );
  test(
    'a location provider that never responds times out with a retry message',
    () async {
      await expectLater(
        getFuelPosition(
          web: true,
          deadline: const Duration(milliseconds: 15),
          locate: () => Completer<Position>().future,
        ),
        throwsA(
          isA<FuelServiceException>().having(
            (e) => e.message,
            'message',
            contains('Your photo is kept'),
          ),
        ),
      );
    },
  );
  testWidgets(
    'cancelled camera wait releases the form and ignores late completion',
    (tester) async {
      tester.view.physicalSize = const Size(800, 1500);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final pending = Completer<FuelCapture?>();
      await tester.pumpWidget(
        app(
          UserRole.driver,
          FuelUploadScreen(service: FakeFuel(), capture: (_) => pending.future),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('fuel_camera')));
      await tester.pump();
      expect(find.text('Opening camera…'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('fuel_cancel_capture')));
      await tester.pump();
      final camera = tester.widget<OutlinedButton>(
        find.byKey(const ValueKey('fuel_camera')),
      );
      expect(camera.onPressed, isNotNull);
      pending.complete(null);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('fuel_cancel_capture')), findsNothing);
      expect(find.byType(LinearProgressIndicator), findsNothing);
    },
  );
  test('India calendar date and metadata round trip', () {
    expect(FuelEntry.dateKey(DateTime.utc(2026, 12, 27, 18, 29)), '2026-12-27');
    expect(FuelEntry.dateKey(DateTime.utc(2026, 12, 27, 18, 30)), '2026-12-28');
    expect(FuelEntry.fromJson(entry().toJson()).amount, 1234.5);
  });
  test('driver read/delete denied without sending a network request', () async {
    final service = FuelService(
      client: MockClient((_) async => throw StateError('Must not send')),
    );
    await expectLater(
      service.list(user(UserRole.driver), '2026-12-27'),
      throwsA(isA<FuelServiceException>()),
    );
    await expectLater(
      service.photo(user(UserRole.driver), entry()),
      throwsA(isA<FuelServiceException>()),
    );
    await expectLater(
      service.delete(user(UserRole.driver), entry()),
      throwsA(isA<FuelServiceException>()),
    );
  });
  test(
    'admin paginates date-filtered list, passes credentials only in header',
    () async {
      var calls = 0;
      final service = FuelService(
        client: MockClient((r) async {
          calls++;
          expect(r.url.queryParameters['date'], '2026-12-28');
          expect(r.url.toString(), isNot(contains('test')));
          final auth = jsonDecode(
            utf8.decode(base64Decode(r.headers['x-staff-auth']!)),
          );
          expect(auth['password'], 'test');
          if (calls == 1) {
            return http.Response(
              jsonEncode({
                'entries': [entry().toJson()],
                'cursor': 'page2',
              }),
              200,
            );
          }
          expect(r.url.queryParameters['cursor'], 'page2');
          return http.Response(
            jsonEncode({'entries': [], 'cursor': null}),
            200,
          );
        }),
      );
      expect(
        (await service.list(user(UserRole.superAdmin), '2026-12-28')).length,
        1,
      );
      expect(calls, 2);
    },
  );
  testWidgets('driver cannot open register even if routed directly', (
    tester,
  ) async {
    await tester.pumpWidget(
      app(UserRole.driver, FuelRegisterScreen(service: FakeFuel())),
    );
    await tester.pumpAndSettle();
    expect(find.text('Super Admin access required.'), findsOneWidget);
    expect(find.text('Station One'), findsNothing);
  });
  testWidgets(
    'admin register opens on today, displays driver vehicle and pump',
    (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final service = FakeFuel();
      await tester.pumpWidget(
        app(UserRole.superAdmin, FuelRegisterScreen(service: service)),
      );
      await tester.pumpAndSettle();
      expect(service.requestedDate, FuelEntry.dateKey(DateTime.now()));
      expect(find.textContaining('MH12 AB1234'), findsOneWidget);
      expect(find.textContaining('Driver One'), findsOneWidget);
      expect(find.textContaining('Station One'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('fuel_date')));
      await tester.pumpAndSettle();
      expect(find.byType(DatePickerDialog), findsOneWidget);
    },
  );
  testWidgets('driver uploads and photo disappears after success', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final service = FakeFuel();
    final now = DateTime.now().toUtc();
    final capture = FuelCapture(
      bytes: Uint8List.fromList(
        img.encodeJpg(img.Image(width: 100, height: 100)),
      ),
      capturedAt: now,
      locationCapturedAt: now,
      latitude: 18.7,
      longitude: 73.8,
      accuracy: 10,
    );
    await tester.pumpWidget(
      app(
        UserRole.driver,
        FuelUploadScreen(
          service: service,
          mapService: FakeFuelMap(),
          capture: (_) async => capture,
          extractAmount: (_) async => 99900,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('MH12 AB1234'), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('fuel_amount')),
      '1200.50',
    );
    expect(find.byKey(const ValueKey('fuel_pump')), findsNothing);
    await tester.ensureVisible(find.byKey(const ValueKey('fuel_camera')));
    await tester.tap(find.byKey(const ValueKey('fuel_camera')));
    await tester.pumpAndSettle();
    expect(find.byType(Image), findsNWidgets(2));
    expect(find.text('Chakan, Maharashtra, India'), findsOneWidget);
    await tester.ensureVisible(find.byKey(const ValueKey('fuel_upload')));
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const ValueKey('fuel_upload')));
      await Future<void>.delayed(const Duration(seconds: 2));
    });
    await tester.pumpAndSettle();
    expect(service.uploads, 1);
    expect(service.saved!.amountPaise, 120050);
    expect(service.saved!.driverName, 'Driver One');
    expect(service.saved!.pumpName, isEmpty);
    expect(service.saved!.address, 'Chakan, Pune, Maharashtra, India');
    expect(find.text('Fuel entry uploaded'), findsOneWidget);
    expect(find.byType(Image), findsNothing);
    expect(find.byKey(const ValueKey('fuel_upload')), findsNothing);
  });

  testWidgets(
    'fuel header has visible white back button and returns to previous screen',
    (tester) async {
      await tester.pumpWidget(
        app(
          UserRole.driver,
          Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => FuelUploadScreen(service: FakeFuel()),
                  ),
                ),
                child: const Text('Open fuel'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open fuel'));
      await tester.pumpAndSettle();
      final bar = tester.widget<AppBar>(find.byType(AppBar));
      expect(bar.titleTextStyle!.color, Colors.white);
      expect(bar.iconTheme!.color, Colors.white);
      await tester.tap(find.byKey(const ValueKey('fuel_back')));
      await tester.pumpAndSettle();
      expect(find.text('Open fuel'), findsOneWidget);
    },
  );
  testWidgets('unassigned driver cannot take or submit a fuel photo', (
    tester,
  ) async {
    final service = FakeFuel()..vehicles = [];
    await tester.pumpWidget(
      app(UserRole.driver, FuelUploadScreen(service: service)),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('No vehicle assigned.'), findsOneWidget);
    expect(
      tester
          .widget<OutlinedButton>(find.byKey(const ValueKey('fuel_camera')))
          .onPressed,
      isNull,
    );
    expect(
      tester
          .widget<FilledButton>(find.byKey(const ValueKey('fuel_upload')))
          .onPressed,
      isNull,
    );
  });
  testWidgets(
    'photo fills blank amount but late recognition preserves manual entry',
    (tester) async {
      tester.view.physicalSize = const Size(800, 1500);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final now = DateTime.now();
      final capture = FuelCapture(
        bytes: Uint8List.fromList(
          img.encodeJpg(img.Image(width: 20, height: 20)),
        ),
        capturedAt: now,
        locationCapturedAt: now,
        latitude: 18.7,
        longitude: 73.8,
        accuracy: 10,
      );
      var pending = Completer<int?>();
      await tester.pumpWidget(
        app(
          UserRole.driver,
          FuelUploadScreen(
            service: FakeFuel(),
            capture: (_) async => capture,
            extractAmount: (_) => pending.future,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('fuel_camera')));
      await tester.pump();
      pending.complete(25050);
      await tester.pumpAndSettle();
      TextFormField amount() => tester.widget<TextFormField>(
        find.byKey(const ValueKey('fuel_amount')),
      );
      expect(amount().controller!.text, '250.50');
      pending = Completer<int?>();
      await tester.tap(find.byKey(const ValueKey('fuel_camera')));
      await tester.pump();
      await tester.enterText(find.byKey(const ValueKey('fuel_amount')), '300');
      pending.complete(45000);
      await tester.pumpAndSettle();
      expect(amount().controller!.text, '300');
      await tester.tap(find.byKey(const ValueKey('fuel_use_photo_amount')));
      await tester.pumpAndSettle();
      expect(amount().controller!.text, '450.00');
    },
  );
  test(
    'fuel OCR selects payment, never litres/rate/bill number or ambiguous totals',
    () {
      expect(
        FuelAmountService.parseText(
          'Bill No 123456\nRate 89.00\nQty 2.81 KG\nAmount Rs. 250.50',
        ),
        25050,
      );
      expect(
        FuelAmountService.parseText(
          'Subtotal 230.00\nGST 20.50\nGrand Total\nINR 250.50',
        ),
        25050,
      );
      expect(FuelAmountService.parseText('Amount 100\nGrand Total 120'), 12000);
      expect(FuelAmountService.parseText('Amount 100\nAmount 200'), isNull);
      expect(
        FuelAmountService.parseText('Rate 89.00\nLitres 12.50\n123456'),
        isNull,
      );
      expect(
        FuelAmountService.parseText('Total litres 15.50\nTotal Rs 1,250.00'),
        125000,
      );
      expect(FuelAmountService.toPaise(double.nan), isNull);
      expect(FuelAmountService.toPaise(-1), isNull);
    },
  );
  test(
    'fuel recognition uses cloud response and falls back to local labelled OCR',
    () async {
      final service = FuelAmountService(
        preferLocal: false,
        apiKey: () async => 'test-key',
        readText: (_) async => 'Amount Rs 325.00',
        client: () => MockClient((request) async {
          expect(request.headers['x-goog-api-key'], 'test-key');
          expect(request.url.toString(), isNot(contains('test-key')));
          return http.Response(
            jsonEncode({
              'candidates': [
                {
                  'content': {
                    'parts': [
                      {'text': '{"amount":250.50}'},
                    ],
                  },
                },
              ],
            }),
            200,
          );
        }),
      );
      expect(await service.extract(Uint8List(4)), 25050);
      final fallback = FuelAmountService(
        apiKey: () async => null,
        readText: (_) async => 'Rate 90\nTotal 325.00',
      );
      expect(await fallback.extract(Uint8List(4)), 32500);
    },
  );

  test(
    'GPS watch skips coarse and stale fixes and cancels after an accurate fix',
    () async {
      var cancelled = false;
      final stream = StreamController<Position>(
        onCancel: () => cancelled = true,
      );
      final now = DateTime.now();
      Position fix(double accuracy, DateTime time) => Position(
        latitude: 18.7,
        longitude: 73.8,
        timestamp: time,
        accuracy: accuracy,
        altitude: 0,
        altitudeAccuracy: 0,
        heading: 0,
        headingAccuracy: 0,
        speed: 0,
        speedAccuracy: 0,
      );
      final result = watchFuelPosition(
        positions: stream.stream,
        clock: () => now,
      );
      stream.add(fix(2000, now));
      stream.add(fix(10, now.subtract(const Duration(minutes: 5))));
      stream.add(fix(20, now));
      expect((await result).accuracy, 20);
      expect(cancelled, isTrue);
      await stream.close();
    },
  );

  test(
    'GPS watch stops on timeout and cancellation instead of leaking a phone location watch',
    () async {
      for (final cancel in [false, true]) {
        var stopped = false;
        final stream = StreamController<Position>(
          onCancel: () => stopped = true,
        );
        final cancellation = Completer<void>();
        final result = watchFuelPosition(
          positions: stream.stream,
          deadline: const Duration(milliseconds: 20),
          cancelled: cancellation.future,
        );
        final assertion = expectLater(
          result,
          throwsA(
            cancel ? isA<FuelServiceException>() : isA<TimeoutException>(),
          ),
        );
        if (cancel) cancellation.complete();
        await assertion;
        expect(stopped, isTrue);
        await stream.close();
      }
    },
  );

  testWidgets(
    'photo and editable extracted amount survive GPS failure; retry attaches GPS without retaking',
    (tester) async {
      tester.view.physicalSize = const Size(800, 1500);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final service = FakeFuel();
      final now = DateTime.now();
      final photo = FuelCapture(
        bytes: Uint8List.fromList(
          img.encodeJpg(img.Image(width: 20, height: 20)),
        ),
        capturedAt: now,
      );
      var photos = 0, fixes = 0;
      final pending = Completer<Position>();
      await tester.pumpWidget(
        app(
          UserRole.driver,
          FuelUploadScreen(
            service: service,
            capture: (_) async {
              photos++;
              return photo;
            },
            extractAmount: (_) async => 25050,
            locate: () {
              fixes++;
              return pending.future;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      // A single assignment is filled automatically without any vehicle dropdown.
      expect(find.byType(DropdownButtonFormField<String>), findsOneWidget);
      final vehicle = tester.widget<TextFormField>(
        find.byKey(const ValueKey('fuel_vehicle_MH12 AB1234')),
      );
      expect(vehicle.initialValue, 'MH12 AB1234');
      expect(
        tester
            .widget<TextField>(
              find.descendant(
                of: find.byKey(const ValueKey('fuel_vehicle_MH12 AB1234')),
                matching: find.byType(TextField),
              ),
            )
            .readOnly,
        isTrue,
      );
      expect(
        tester.getTopLeft(find.byKey(const ValueKey('fuel_camera'))).dy,
        lessThan(
          tester.getTopLeft(find.byKey(const ValueKey('fuel_amount'))).dy,
        ),
      );
      await tester.tap(find.byKey(const ValueKey('fuel_camera')));
      await tester.pumpAndSettle();
      expect(find.byType(Image), findsOneWidget);
      final amount = find.byKey(const ValueKey('fuel_amount'));
      expect(tester.widget<TextFormField>(amount).controller!.text, '250.50');
      expect(
        tester
            .widget<TextField>(
              find.descendant(of: amount, matching: find.byType(TextField)),
            )
            .readOnly,
        isFalse,
      );
      pending.completeError(
        const FuelServiceException('GPS is taking longer. Your photo is kept.'),
      );
      await tester.pumpAndSettle();
      expect(find.byType(Image), findsOneWidget);
      expect(
        tester
            .widget<FilledButton>(find.byKey(const ValueKey('fuel_upload')))
            .onPressed,
        isNull,
      );
      await tester.enterText(amount, '300');
      // Retry gets a new location result without calling the camera again.
      await tester.pumpWidget(
        app(
          UserRole.driver,
          FuelUploadScreen(
            service: service,
            capture: (_) async {
              photos++;
              return photo;
            },
            extractAmount: (_) async => 25050,
            locate: () async {
              fixes++;
              return Position(
                latitude: 18.7,
                longitude: 73.8,
                timestamp: DateTime.now(),
                accuracy: 10,
                altitude: 0,
                altitudeAccuracy: 0,
                heading: 0,
                headingAccuracy: 0,
                speed: 0,
                speedAccuracy: 0,
              );
            },
          ),
        ),
      );
      await tester.tap(find.byKey(const ValueKey('fuel_retry_gps')));
      await tester.pumpAndSettle();
      expect(photos, 1);
      expect(fixes, 2);
      expect(find.textContaining('GPS attached'), findsOneWidget);
      expect(tester.widget<TextFormField>(amount).controller!.text, '300');
      expect(
        tester
            .widget<FilledButton>(find.byKey(const ValueKey('fuel_upload')))
            .onPressed,
        isNotNull,
      );
      expect(service.uploads, 0);
    },
  );
}
