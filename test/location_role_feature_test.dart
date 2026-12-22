import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart' as ll;
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages
import 'package:url_launcher_platform_interface/link.dart';
// ignore: depend_on_referenced_packages
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';

import 'package:daily_collection_app/models/route_model.dart';
import 'package:daily_collection_app/models/shop_model.dart';
import 'package:daily_collection_app/models/user_model.dart';
import 'package:daily_collection_app/providers/auth_provider.dart';
import 'package:daily_collection_app/providers/collection_provider.dart';
import 'package:daily_collection_app/screens/location_dashboard_screen.dart';
import 'package:daily_collection_app/screens/main_navigation_shell.dart';
import 'package:daily_collection_app/services/location_tracking_service.dart';
import 'package:daily_collection_app/utils/shop_proximity_helper.dart';
import 'package:daily_collection_app/widgets/assign_routes_dialog.dart';
import 'package:daily_collection_app/widgets/route_guidance_bar.dart';
import 'package:daily_collection_app/widgets/smooth_map_controls.dart';

class _FakeUrlLauncher extends UrlLauncherPlatform {
  final List<String> launchedUrls = [];

  @override
  LinkDelegate? get linkDelegate => null;

  @override
  Future<bool> canLaunch(String url) async => true;

  @override
  Future<bool> launchUrl(String url, LaunchOptions options) async {
    launchedUrls.add(url);
    return true;
  }

  @override
  Future<bool> supportsMode(PreferredLaunchMode mode) async => true;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    LocationTrackingService().setMockLivePosition(null, null);
    SharedPreferences.setMockInitialValues({});
  });

  tearDown(() {
    LocationTrackingService().setMockLivePosition(null, null);
  });

  group('UserRole.location serialization & persistence', () {
    test('encodes assignedShopIds cleanly without 10 PM expiry', () {
      final locUser = UserModel(
        id: 'user_location_1',
        phone: 'location1',
        name: 'Location 1',
        role: UserRole.location,
        password: 'pass123',
        assignedRouteIds: const ['r_chakan', 'r_khed'],
        assignedShopIds: const ['shop_1', 'shop_3'],
        routeExpiresAt: DateTime(2026, 12, 22, 22, 0),
      );

      final encoded = locUser.toJson();
      expect(encoded['role'], 'location');
      expect(
        encoded['password'],
        contains(':::routes=r_chakan,r_khed'),
      );
      expect(encoded['password'], contains(':::shops=shop_1,shop_3'));

      final restored = UserModel.fromJson(encoded);
      expect(restored.role, UserRole.location);
      expect(restored.isLocation, isTrue);
      expect(restored.actualPassword, 'pass123');
      expect(restored.assignedRouteIds, ['r_chakan', 'r_khed']);
      expect(restored.assignedShopIds, ['shop_1', 'shop_3']);
      // Location selections must persist past 10:00 PM
      expect(
        restored.isRoutesExpiredAt(DateTime(2026, 12, 23, 23, 30)),
        isFalse,
      );
    });
  });

  group('SuperAdmin Location outlet selection & LocationDashboardScreen', () {
    testWidgets(
      'SuperAdmin selects route -> ticks outlets -> saves, and Location login shows only selected outlets, mobile/location, nearest sorting, 50m green highlight, Route Map, and Open Location',
      (tester) async {
        final fakeLauncher = _FakeUrlLauncher();
        UrlLauncherPlatform.instance = fakeLauncher;

        final superAdmin = UserModel(
          id: 'user_super_admin',
          phone: '9921977636',
          name: 'Super Admin',
          role: UserRole.superAdmin,
          password: 'pass123',
        );
        final locationUser = UserModel(
          id: 'user_location_1',
          phone: 'location1',
          name: 'Location 1',
          role: UserRole.location,
          password: 'pass123',
        );

        final routeChakan = RouteModel(id: 'r_chakan', name: 'Chakan', priority: 1);
        final routeRaj = RouteModel(
          id: 'r_raj',
          name: 'Rajgurunagar',
          priority: 2,
        );

        final shopAlpha = ShopModel(
          id: 'shop_alpha',
          name: 'Alpha Kirana',
          routeId: 'r_chakan',
          routeName: 'Chakan',
          mobileNumber: '9876543210',
          address: 'Main Bazaar, Chakan',
          latitude: 18.7600,
          longitude: 73.8600,
        );
        final shopBeta = ShopModel(
          id: 'shop_beta',
          name: 'Beta Unselected Store',
          routeId: 'r_chakan',
          routeName: 'Chakan',
          mobileNumber: '9111122222',
          address: 'Market Yard, Chakan',
          latitude: 18.7650,
          longitude: 73.8650,
        );
        final shopGamma = ShopModel(
          id: 'shop_gamma',
          name: 'Gamma Super Mart',
          routeId: 'r_raj',
          routeName: 'Rajgurunagar',
          mobileNumber: '9822001122',
          address: 'Station Road, Rajgurunagar',
          latitude: 18.8550,
          longitude: 73.8850,
        );

        SharedPreferences.setMockInitialValues({
          'forced_clean_transactions_v5': true,
          'app_sample_data_initialized_v1': true,
          'app_users_cache_v1': jsonEncode([
            superAdmin.toJson(),
            locationUser.toJson(),
          ]),
          'current_logged_in_user_id_v1': superAdmin.id,
          'app_routes_v1': [
            jsonEncode(routeChakan.toJson()),
            jsonEncode(routeRaj.toJson()),
          ],
          'app_shops_v1': [
            jsonEncode(shopAlpha.toJson()),
            jsonEncode(shopBeta.toJson()),
            jsonEncode(shopGamma.toJson()),
          ],
        });

        final auth = AuthProvider();
        final provider = CollectionProvider();
        await auth.initialize();
        await provider.initialize();
        addTearDown(auth.dispose);
        addTearDown(provider.dispose);
        provider.setCurrentUser(superAdmin);

        tester.view.physicalSize = const Size(430, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        // 1. Open AssignRoutesDialog as SuperAdmin for Location role
        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: auth),
              ChangeNotifierProvider.value(value: provider),
            ],
            child: MaterialApp(
              home: Builder(
                builder: (ctx) => Scaffold(
                  body: Center(
                    child: ElevatedButton(
                      key: const ValueKey('open_loc_assign'),
                      onPressed: () => AssignRoutesDialog.show(
                        ctx,
                        initialRole: UserRole.location,
                      ),
                      child: const Text('Open'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const ValueKey('open_loc_assign')));
        await tester.pumpAndSettle();

        expect(find.text('Assign Location Outlets'), findsOneWidget);
        // Chakan route is initially selected -> tick Alpha Kirana, leave Beta unticked
        expect(find.text('Alpha Kirana'), findsOneWidget);
        expect(find.text('Beta Unselected Store'), findsOneWidget);
        await tester.tap(
          find.byKey(const ValueKey('loc_outlet_check_shop_alpha')),
        );
        await tester.pumpAndSettle();

        // Switch route dropdown to Rajgurunagar -> tick Gamma Super Mart
        await tester.tap(find.byType(DropdownButtonFormField<String>).last);
        await tester.pumpAndSettle();
        await tester.tap(find.textContaining('Rajgurunagar').last);
        await tester.pumpAndSettle();
        expect(find.text('Gamma Super Mart'), findsOneWidget);
        await tester.tap(
          find.byKey(const ValueKey('loc_outlet_check_shop_gamma')),
        );
        await tester.pumpAndSettle();

        // Click Save Outlets button
        await tester.tap(find.text('Save Outlets'));
        await tester.pumpAndSettle();

        final savedLoc = auth.users.firstWhere((u) => u.id == locationUser.id);
        expect(
          savedLoc.assignedShopIds,
          unorderedEquals(['shop_alpha', 'shop_gamma']),
        );
        expect(
          savedLoc.assignedRouteIds,
          unorderedEquals(['r_chakan', 'r_raj']),
        );

        // 2. Log in as Location 1 and mount MainNavigationShell -> renders LocationDashboardScreen
        final loggedIn = await auth.login('location1', 'pass123');
        expect(loggedIn, isTrue);
        provider.setCurrentUser(auth.currentUser);

        // Place GPS ~15 m from Gamma Super Mart (far from Alpha Kirana)
        LocationTrackingService().setMockLivePosition(18.8551, 73.8851);

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: auth),
              ChangeNotifierProvider.value(value: provider),
            ],
            child: const MaterialApp(home: MainNavigationShell()),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(LocationDashboardScreen), findsOneWidget);

        // Shows ONLY selected outlets (Alpha & Gamma) + Mobile Nos + NOT unselected Beta
        expect(find.text('Alpha Kirana'), findsWidgets);
        expect(find.text('Gamma Super Mart'), findsWidgets);
        expect(find.text('Beta Unselected Store'), findsNothing);
        expect(find.text('9876543210'), findsOneWidget);
        expect(find.text('9822001122'), findsOneWidget);

        // Nearest banner shows Gamma Super Mart (within 50m)
        expect(
          find.byKey(const ValueKey('location_nearest_card')),
          findsOneWidget,
        );
        expect(find.textContaining('AT NEAREST OUTLET'), findsOneWidget);

        // Nearest outlet (Gamma, <= 50m) sorts ABOVE Alpha and highlights light green!
        final gammaTop = tester
            .getTopLeft(
              find.byKey(const ValueKey('location_outlet_card_shop_gamma')),
            )
            .dy;
        final alphaTop = tester
            .getTopLeft(
              find.byKey(const ValueKey('location_outlet_card_shop_alpha')),
            )
            .dy;
        expect(gammaTop, lessThan(alphaTop));

        final gammaBox = tester.widget<Container>(
          find.byKey(const ValueKey('location_outlet_card_shop_gamma')),
        );
        expect(
          (gammaBox.decoration as BoxDecoration).color,
          ShopProximityHelper.nearbyFillColor,
        );

        // Tap Open Location -> launches Google Maps externally
        await tester.tap(
          find.byKey(const ValueKey('location_open_map_shop_gamma')),
        );
        await tester.pumpAndSettle();
        expect(
          fakeLauncher.launchedUrls.any(
            (u) => u.contains('18.855') && u.contains('73.885'),
          ),
          isTrue,
        );

        // 3. Switch to Route Map -> shows ONLY selected outlets (Alpha & Gamma, NOT Beta)
        await tester.tap(find.byKey(const ValueKey('location_tab_map')));
        await tester.pumpAndSettle();

        expect(find.byType(FlutterMap), findsOneWidget);
        expect(
          find.byKey(const ValueKey('location_map_marker_shop_alpha')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('location_map_marker_shop_gamma')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('location_map_marker_shop_beta')),
          findsNothing,
        );

        // Open Location button on map opens Google Maps
        final prevCount = fakeLauncher.launchedUrls.length;
        await tester.tap(
          find.byKey(const ValueKey('location_map_open_btn')),
        );
        await tester.pumpAndSettle();
        expect(fakeLauncher.launchedUrls.length, greaterThan(prevCount));

        // 4. Tap Start Route -> draws route polylines + numbered store-by-store guidance
        await tester.tap(find.byKey(const ValueKey('start_route_toggle_btn')));
        await tester.pumpAndSettle();

        expect(find.byType(PolylineLayer), findsOneWidget);
        expect(
          find.byKey(const ValueKey('route_guidance_card')),
          findsOneWidget,
        );
        expect(find.text('STOP 1 OF 2'), findsOneWidget);
        expect(find.textContaining('Your Location'), findsWidgets);

        // Mark Done -> Next advances cleanly to STOP 2 OF 2 (Alpha Kirana)
        await tester.tap(find.byKey(const ValueKey('route_done_next_btn')));
        await tester.pumpAndSettle();
        expect(find.text('STOP 2 OF 2'), findsOneWidget);

        // Open step-by-step itinerary sheet
        await tester.tap(find.byKey(const ValueKey('route_steps_list_btn')));
        await tester.pumpAndSettle();
        expect(
          find.text('Open Full Route in Google Maps'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'Fixed-anchor map pins stay locked onto exact geographic coordinate across zooms',
      (tester) async {
        const targetPos = ll.LatLng(18.7600, 73.8600);
        final ctrl = MapController();
        addTearDown(ctrl.dispose);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 400,
                height: 400,
                child: FlutterMap(
                  mapController: ctrl,
                  options: const MapOptions(
                    initialCenter: targetPos,
                    initialZoom: 12.0,
                  ),
                  children: [
                    MarkerLayer(
                      markers: [
                        buildFixedOutletMarker(
                          point: targetPos,
                          name: 'Pinned Outlet',
                          tapKey: const ValueKey('fixed_pin_test'),
                          showLabel: true,
                          onTap: () {},
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        for (final z in [11.5, 14.5, 18.0]) {
          ctrl.move(targetPos, z);
          await tester.pumpAndSettle();
          final pinCenter = tester.getCenter(
            find.byKey(const ValueKey('fixed_pin_test')),
          );
          final expectedScreen = ctrl.camera.latLngToScreenOffset(targetPos);
          expect((pinCenter.dx - expectedScreen.dx).abs(), lessThan(0.5));
          expect((pinCenter.dy - expectedScreen.dy).abs(), lessThan(0.5));
        }
      },
    );

    test('RouteGuidanceHelper computes nearest-neighbor store sequence cleanly', () {
      ShopModel s(String id, String name, double lat, double lng) => ShopModel(
            id: id,
            name: name,
            routeId: 'r1',
            routeName: 'Chakan',
            mobileNumber: '',
            address: '',
            latitude: lat,
            longitude: lng,
          );

      final storeFar = s('far', 'Far Store', 18.85, 73.92);
      final storeNear = s('near', 'Near Store', 18.761, 73.861);
      final storeMid = s('mid', 'Mid Store', 18.78, 73.88);

      final plan = RouteGuidanceHelper.buildPlan(
        candidates: [storeFar, storeMid, storeNear],
        getCoords: (x) => ll.LatLng(x.latitude!, x.longitude!),
        livePosition: (latitude: 18.760, longitude: 73.860),
      );

      expect(plan.stops.map((e) => e.shop.id).toList(), ['near', 'mid', 'far']);
      expect(plan.stops[0].fromLabel, 'Your Location');
      expect(plan.stops[1].fromLabel, 'Near Store');
      expect(plan.stops[2].fromLabel, 'Mid Store');
      expect(
        RouteGuidanceHelper.buildPolylines(plan).length,
        greaterThanOrEqualTo(3),
      );
      final gUrl = RouteGuidanceHelper.buildFullRouteDirectionsUri(plan);
      expect(gUrl.toString(), contains('google.com/maps/dir/'));
    });
  });
}
