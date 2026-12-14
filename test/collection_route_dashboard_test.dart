import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:daily_collection_app/models/collection_model.dart';
import 'package:daily_collection_app/models/pending_bill_model.dart';
import 'package:daily_collection_app/models/route_model.dart';
import 'package:daily_collection_app/models/shop_model.dart';
import 'package:daily_collection_app/models/user_model.dart';
import 'package:daily_collection_app/providers/auth_provider.dart';
import 'package:daily_collection_app/providers/collection_provider.dart';
import 'package:daily_collection_app/screens/routes_shops_screen.dart';
import 'package:daily_collection_app/widgets/collection_outlet_map_card.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test(
    'unassigned collection user gets no out-of-route financial data',
    () async {
      final provider = CollectionProvider();
      await provider.initialize();
      final route = await provider.addRoute(name: 'Chakan');
      final shop = await provider.addShop(
        name: 'Chakan Market',
        routeId: route.id,
        routeName: route.name,
        mobileNumber: '',
        address: '',
      );
      await provider.addCollection(
        _collection(shop: shop, route: route, amount: 1250),
      );
      await provider.addPendingBill(
        _pendingBill(shop: shop, route: route, amount: 500),
      );

      provider.setCurrentUser(_collectionUser());

      expect(provider.shops, isEmpty);
      expect(provider.collections, isEmpty);
      expect(provider.pendingBills, isEmpty);
      expect(provider.getFilteredCollections(), isEmpty);
      expect(provider.getAllBillSummaries(), isEmpty);
      expect(provider.getBillSummary(shop.id, 'INV-1'), isNull);
      expect(provider.totalCollection, 0);
      expect(provider.totalBillAmount, 0);
      expect(provider.totalCash, 0);
      expect(provider.getPendingBalanceForBusiness('All'), 0);
    },
  );

  test(
    'collection totals and pending balances stay within assigned routes',
    () async {
      final provider = CollectionProvider();
      await provider.initialize();
      final assignedRoute = await provider.addRoute(name: 'Chakan');
      final otherRoute = await provider.addRoute(name: 'Bhosari');
      final assignedShop = await provider.addShop(
        name: 'Chakan Market',
        routeId: assignedRoute.id,
        routeName: assignedRoute.name,
        mobileNumber: '',
        address: '',
      );
      final otherShop = await provider.addShop(
        name: 'Bhosari Market',
        routeId: otherRoute.id,
        routeName: otherRoute.name,
        mobileNumber: '',
        address: '',
      );
      await provider.addCollection(
        _collection(shop: assignedShop, route: assignedRoute, amount: 1250),
      );
      await provider.addCollection(
        _collection(shop: otherShop, route: otherRoute, amount: 4750),
      );
      await provider.addCollection(
        _collection(
          shop: assignedShop,
          route: otherRoute,
          amount: 4750,
          id: 'out_of_route_installment',
          collectedAt: DateTime.now().subtract(const Duration(days: 1)),
        ),
      );
      await provider.addPendingBill(
        _pendingBill(shop: assignedShop, route: assignedRoute, amount: 500),
      );
      await provider.addPendingBill(
        _pendingBill(shop: otherShop, route: otherRoute, amount: 900),
      );

      provider.setCurrentUser(
        _collectionUser(assignedRouteIds: [assignedRoute.id]),
      );

      expect(provider.shops.map((shop) => shop.id), [assignedShop.id]);
      expect(provider.collections.map((collection) => collection.routeId), [
        assignedRoute.id,
      ]);
      expect(provider.getFilteredCollections(), hasLength(1));
      expect(provider.totalCollection, 1250);
      expect(provider.getPendingBalanceForBusiness('All'), 500);
      expect(
        provider.getAllBillSummaries().every(
          (summary) => summary.routeId == assignedRoute.id,
        ),
        isTrue,
      );
      final sharedInvoiceSummary = provider.getAllBillSummaries().firstWhere(
        (summary) => summary.billNumber == 'INV-1',
      );
      expect(sharedInvoiceSummary.totalCollected, 1250);
      expect(
        sharedInvoiceSummary.collections.every(
          (collection) => collection.routeId == assignedRoute.id,
        ),
        isTrue,
      );
    },
  );

  testWidgets('outlet map renders markers only for assigned routes', (
    tester,
  ) async {
    final provider = CollectionProvider();
    await provider.initialize();
    final assignedRoute = RouteModel(id: 'route_assigned', name: 'Chakan');
    final otherRoute = RouteModel(id: 'route_other', name: 'Bhosari');
    provider.setCurrentUser(
      _collectionUser(assignedRouteIds: [assignedRoute.id]),
    );

    final assignedShop = ShopModel(
      id: 'shop_assigned',
      name: 'Assigned Outlet',
      routeId: assignedRoute.id,
      routeName: assignedRoute.name,
      mobileNumber: '',
      address: '',
      latitude: 18.7,
      longitude: 73.8,
    );
    final otherShop = ShopModel(
      id: 'shop_other',
      name: 'Other Outlet',
      routeId: otherRoute.id,
      routeName: otherRoute.name,
      mobileNumber: '',
      address: '',
      latitude: 18.8,
      longitude: 73.9,
    );
    final settledShop = ShopModel(
      id: 'shop_settled',
      name: 'Settled Outlet',
      routeId: assignedRoute.id,
      routeName: assignedRoute.name,
      mobileNumber: '',
      address: '',
      latitude: 18.6,
      longitude: 73.7,
    );
    final noLocationShop = ShopModel(
      id: 'shop_no_location',
      name: 'No GPS Outlet',
      routeId: assignedRoute.id,
      routeName: assignedRoute.name,
      mobileNumber: '',
      address: '',
    );
    await provider.addShopsBulk([
      assignedShop,
      otherShop,
      settledShop,
      noLocationShop,
    ]);
    await provider.addPendingBill(
      _pendingBill(shop: assignedShop, route: assignedRoute, amount: 1000),
    );
    await provider.addPendingBill(
      _pendingBill(shop: otherShop, route: otherRoute, amount: 900),
    );
    await provider.addPendingBill(
      _pendingBill(
        shop: settledShop,
        route: assignedRoute,
        amount: 500,
        collectedAmount: 500,
        status: 'paid',
      ),
    );
    await provider.addPendingBill(
      _pendingBill(shop: noLocationShop, route: assignedRoute, amount: 250),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CollectionOutletMapCard(
            provider: provider,
            assignedRouteIds: [assignedRoute.id],
          ),
        ),
      ),
    );
    await tester.pump();

    final markerLayer = tester.widget<MarkerLayer>(find.byType(MarkerLayer));
    expect(markerLayer.markers, hasLength(1));
    expect(
      find.byKey(const ValueKey('collection_outlet_shop_assigned')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('collection_outlet_shop_other')),
      findsNothing,
    );
    expect(find.text('1 on map'), findsOneWidget);
    expect(find.textContaining('No GPS Outlet'), findsOneWidget);

    await tester.tap(
      find.byKey(const ValueKey('collection_outlet_shop_assigned')),
    );
    await tester.pumpAndSettle();
    expect(find.text('Assigned Outlet'), findsOneWidget);
    expect(find.textContaining('₹1,000'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(
            find.byKey(const ValueKey('navigate_to_collection_outlet')),
          )
          .onPressed,
      isNotNull,
    );

    await tester.tap(find.textContaining('No GPS Outlet'));
    await tester.pumpAndSettle();
    expect(find.text('No location saved'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(
            find.byKey(const ValueKey('navigate_to_collection_outlet')),
          )
          .onPressed,
      isNull,
    );
    expect(
      find.textContaining('Navigation is unavailable until coordinates'),
      findsOneWidget,
    );
  });

  testWidgets(
    'full-screen map selects assigned routes and adapts its split layout',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1100, 900);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final provider = CollectionProvider();
      await provider.initialize();
      final routeA = await provider.addRoute(name: 'Route A');
      final routeB = await provider.addRoute(name: 'Route B');
      final outsideRoute = await provider.addRoute(name: 'Outside Route');
      final shopA = await provider.addShop(
        name: 'Outlet A',
        routeId: routeA.id,
        routeName: routeA.name,
        mobileNumber: '',
        address: '',
        latitude: 18.7,
        longitude: 73.8,
      );
      final shopB = await provider.addShop(
        name: 'Outlet B',
        routeId: routeB.id,
        routeName: routeB.name,
        mobileNumber: '',
        address: '',
        latitude: 18.8,
        longitude: 73.9,
      );
      final outsideShop = await provider.addShop(
        name: 'Outside Outlet',
        routeId: outsideRoute.id,
        routeName: outsideRoute.name,
        mobileNumber: '',
        address: '',
        latitude: 18.9,
        longitude: 74,
      );
      await provider.addPendingBill(
        _pendingBill(shop: shopA, route: routeA, amount: 100),
      );
      await provider.addPendingBill(
        _pendingBill(shop: shopB, route: routeB, amount: 200),
      );
      await provider.addPendingBill(
        _pendingBill(shop: outsideShop, route: outsideRoute, amount: 300),
      );
      provider.setCurrentUser(
        _collectionUser(assignedRouteIds: [routeA.id, routeB.id]),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CollectionOutletMapCard(
              provider: provider,
              assignedRouteIds: [routeA.id, routeB.id],
            ),
          ),
        ),
      );
      await tester.tap(
        find.byKey(const ValueKey('expand_collection_outlet_map')),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('collection_fullscreen_split_layout')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('collection_fullscreen_route_sidebar')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('collection_fullscreen_map')),
        findsOneWidget,
      );
      expect(
        find.byKey(ValueKey('collection_map_route_${routeA.id}')),
        findsOneWidget,
      );
      expect(
        find.byKey(ValueKey('collection_map_route_${routeB.id}')),
        findsOneWidget,
      );
      expect(
        find.byKey(ValueKey('collection_map_route_${outsideRoute.id}')),
        findsNothing,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('collection_fullscreen_map')),
          matching: find.byKey(ValueKey('collection_outlet_${shopA.id}')),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('collection_fullscreen_map')),
          matching: find.byKey(ValueKey('collection_outlet_${shopB.id}')),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('collection_fullscreen_map')),
          matching: find.byKey(ValueKey('collection_outlet_${outsideShop.id}')),
        ),
        findsNothing,
      );

      await tester.tap(
        find.byKey(ValueKey('collection_map_route_${routeB.id}')),
      );
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('collection_fullscreen_map')),
          matching: find.byKey(ValueKey('collection_outlet_${shopA.id}')),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('collection_fullscreen_map')),
          matching: find.byKey(ValueKey('collection_outlet_${shopB.id}')),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('collection_fullscreen_map')),
          matching: find.byKey(ValueKey('collection_outlet_${outsideShop.id}')),
        ),
        findsNothing,
      );
      await tester.tap(
        find.descendant(
          of: find.byKey(const ValueKey('collection_fullscreen_map')),
          matching: find.byKey(ValueKey('collection_outlet_${shopB.id}')),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Outlet B'), findsOneWidget);
      expect(
        tester
            .widget<FilledButton>(
              find.byKey(const ValueKey('navigate_to_collection_outlet')),
            )
            .onPressed,
        isNotNull,
      );

      await tester.tap(find.byTooltip('Close outlet details'));
      await tester.pumpAndSettle();
      tester.view.physicalSize = const Size(390, 844);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('collection_fullscreen_mobile_split_layout')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('collection_fullscreen_split_layout')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('collection_fullscreen_route_sidebar')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('collection_fullscreen_map')),
        findsOneWidget,
      );
      final phoneSidebarRect = tester.getRect(
        find.byKey(const ValueKey('collection_fullscreen_route_sidebar')),
      );
      final phoneMapRect = tester.getRect(
        find.byKey(const ValueKey('collection_fullscreen_map')),
      );
      expect(phoneMapRect.left, greaterThan(phoneSidebarRect.left));
      expect(phoneMapRect.width, greaterThan(phoneSidebarRect.width));
      expect(phoneMapRect.height, greaterThan(300));
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('collection_fullscreen_route_sidebar')),
          matching: find.text('Route A'),
        ),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('collection_fullscreen_map_style_control')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('collection_fullscreen_map_zoom_controls')),
        findsOneWidget,
      );

      await tester.tap(
        find.byKey(ValueKey('collection_map_route_${routeA.id}')),
      );
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('collection_fullscreen_map')),
          matching: find.byKey(ValueKey('collection_outlet_${shopA.id}')),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('collection_fullscreen_map')),
          matching: find.byKey(ValueKey('collection_outlet_${shopB.id}')),
        ),
        findsNothing,
      );
    },
  );

  test('directions use only saved coordinates or a saved Maps link', () {
    final coordinatesShop = ShopModel(
      id: 'coordinates',
      name: 'Coordinates',
      routeId: 'route',
      routeName: 'Route',
      mobileNumber: '',
      address: '',
      latitude: 18.7,
      longitude: 73.8,
    );
    final mapsLinkShop = ShopModel(
      id: 'maps_link',
      name: 'Maps Link',
      routeId: 'route',
      routeName: 'Route',
      mobileNumber: '',
      address: '',
      locationUrl: 'https://maps.google.com/?q=saved-location',
    );
    final noLocationShop = ShopModel(
      id: 'no_location',
      name: 'No Location',
      routeId: 'route',
      routeName: 'Route',
      mobileNumber: '',
      address: '',
    );

    expect(
      buildCollectionOutletDirectionsUri(
        coordinatesShop,
      )?.queryParameters['destination'],
      '18.7,73.8',
    );
    expect(
      buildCollectionOutletDirectionsUri(
        mapsLinkShop,
      )?.queryParameters['destination'],
      'https://maps.google.com/?q=saved-location',
    );
    expect(buildCollectionOutletDirectionsUri(noLocationShop), isNull);
  });

  testWidgets(
    'collection login separates Outlets and pending-only Maps options cleanly',
    (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(420, 860);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final route = RouteModel(id: 'r_chakan', name: 'Chakan');
      final collectionUser = _collectionUser(assignedRouteIds: [route.id]);
      final dueMappedShop = ShopModel(
        id: 'shop_due_map',
        name: 'Omkar Super Market',
        routeId: route.id,
        routeName: route.name,
        mobileNumber: '9822001122',
        address: 'Market Yard Chakan',
        latitude: 18.76,
        longitude: 73.86,
      );
      final dueNoGpsShop = ShopModel(
        id: 'shop_due_nogps',
        name: 'Sai Kirana',
        routeId: route.id,
        routeName: route.name,
        mobileNumber: '9822001133',
        address: 'Chakan Road',
      );
      final paidShop = ShopModel(
        id: 'shop_paid_map',
        name: 'Settled Mart',
        routeId: route.id,
        routeName: route.name,
        mobileNumber: '9822001144',
        address: 'Station Road',
        latitude: 18.77,
        longitude: 73.87,
      );

      SharedPreferences.setMockInitialValues({
        'app_sample_data_initialized_v1': true,
        'app_users_cache_v1': jsonEncode([collectionUser.toJson()]),
        'current_logged_in_user_id_v1': collectionUser.id,
        'app_routes_v1': [jsonEncode(route.toJson())],
        'app_shops_v1': [
          jsonEncode(dueMappedShop.toJson()),
          jsonEncode(dueNoGpsShop.toJson()),
          jsonEncode(paidShop.toJson()),
        ],
      });

      final auth = AuthProvider();
      final provider = CollectionProvider();
      await auth.initialize();
      await provider.initialize();
      addTearDown(provider.dispose);
      provider.setCurrentUser(collectionUser);

      await provider.addPendingBill(
        _pendingBill(shop: dueMappedShop, route: route, amount: 1500),
      );
      await provider.addPendingBill(
        _pendingBill(shop: dueNoGpsShop, route: route, amount: 700),
      );
      await provider.addPendingBill(
        _pendingBill(
          shop: paidShop,
          route: route,
          amount: 500,
          collectedAmount: 500,
          status: 'paid',
        ),
      );

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: auth),
            ChangeNotifierProvider.value(value: provider),
          ],
          child: const MaterialApp(home: RoutesShopsScreen()),
        ),
      );
      await tester.pumpAndSettle();

      // Separate Outlets & Maps options shown; defaults to Outlets without inline map clutter
      expect(
        find.byKey(const ValueKey('collection_view_outlets_btn')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('collection_view_maps_btn')),
        findsOneWidget,
      );
      expect(find.text('Outlets (3)'), findsOneWidget);
      expect(find.text('Maps (2 Due)'), findsOneWidget);
      expect(find.byType(FlutterMap), findsNothing);
      expect(find.text('Omkar Super Market'), findsWidgets);
      expect(find.text('Settled Mart'), findsWidgets);

      // Pending Due filter inside Outlets narrows list to due outlets only
      await tester.tap(
        find.byKey(const ValueKey('collection_outlets_pending_filter')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Omkar Super Market'), findsWidgets);
      expect(find.text('Settled Mart'), findsNothing);

      // Switch to Maps tab -> dedicated map showing ONLY pending collection outlets
      await tester.tap(find.byKey(const ValueKey('collection_view_maps_btn')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('collection_maps_tab_view')),
        findsOneWidget,
      );
      expect(find.byType(FlutterMap), findsOneWidget);
      expect(
        find.byKey(ValueKey('collection_outlet_${dueMappedShop.id}')),
        findsOneWidget,
      );
      expect(
        find.byKey(ValueKey('collection_outlet_${paidShop.id}')),
        findsNothing,
      );
      expect(find.text('1 on map'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('collection_unmapped_due_btn')),
        findsOneWidget,
      );

      // Tapping map pin opens floating details with Navigate, Collect, Remind & Call
      await tester.tap(
        find.byKey(ValueKey('collection_outlet_${dueMappedShop.id}')),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('collection_outlet_details')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('navigate_to_collection_outlet')),
        findsOneWidget,
      );
      expect(
        find.byKey(ValueKey('collect_from_map_${dueMappedShop.id}')),
        findsOneWidget,
      );
      expect(find.text('Collect'), findsOneWidget);

      // Tapping No GPS pill lists only unmapped pending outlets cleanly
      await tester.tap(
        find.byKey(const ValueKey('collection_unmapped_due_btn')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Pending Outlets Without GPS (1)'), findsOneWidget);
      expect(find.text('Sai Kirana'), findsOneWidget);
    },
  );
}

UserModel _collectionUser({List<String> assignedRouteIds = const []}) =>
    UserModel(
      id: 'collection_staff',
      phone: '9000000001',
      name: 'Collector',
      role: UserRole.collection,
      password: 'pass123',
      assignedRouteIds: assignedRouteIds,
    );

CollectionModel _collection({
  required ShopModel shop,
  required RouteModel route,
  required double amount,
  String? id,
  DateTime? collectedAt,
}) => CollectionModel(
  id: id ?? 'collection_${shop.id}',
  businessName: 'Purva Enterprises',
  shopId: shop.id,
  shopName: shop.name,
  routeId: route.id,
  routeName: route.name,
  billNumber: 'INV-1',
  billAmount: amount,
  collectedAmount: amount,
  paymentMode: PaymentMode.cash,
  salesmanName: 'Collector',
  collectedAt: collectedAt ?? DateTime.now(),
);

PendingBillModel _pendingBill({
  required ShopModel shop,
  required RouteModel route,
  required double amount,
  double collectedAmount = 0,
  String status = 'pending',
}) => PendingBillModel(
  id: 'bill_${shop.id}',
  businessName: 'Purva Enterprises',
  routeId: route.id,
  routeName: route.name,
  shopId: shop.id,
  shopName: shop.name,
  invoiceDate: DateTime.now(),
  deliveryDate: DateTime.now(),
  billNumber: 'PEND-1',
  totalAmount: amount,
  collectedAmount: collectedAmount,
  status: status,
);
