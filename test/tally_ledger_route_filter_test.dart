import 'package:daily_collection_app/providers/collection_provider.dart';
import 'package:daily_collection_app/widgets/tally_ledger_browser_panel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({});

  testWidgets('route filter limits the outlet ledger list', (tester) async {
    final provider = CollectionProvider(autoInitialize: false);
    addTearDown(provider.dispose);
    await provider.initialize();
    final north = await provider.addRoute(name: 'North Route');
    final south = await provider.addRoute(name: 'South Route');
    await provider.addShop(
      name: 'North Outlet',
      routeId: north.id,
      routeName: north.name,
      mobileNumber: '9822000001',
      address: 'North address',
    );
    await provider.addShop(
      name: 'South Outlet',
      routeId: south.id,
      routeName: south.name,
      mobileNumber: '9822000002',
      address: 'South address',
    );

    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: provider,
        child: const MaterialApp(
          home: Scaffold(body: TallyLedgerBrowserPanel()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byType(DropdownButton<String>).at(1));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sundry Debtors').last);
    await tester.pumpAndSettle();

    final routeFilter = find.byKey(
      const ValueKey('ledger_browser_route_filter'),
    );
    expect(routeFilter, findsOneWidget);
    await tester.tap(routeFilter);
    await tester.pumpAndSettle();
    await tester.tap(find.text('North Route').last);
    await tester.pumpAndSettle();

    expect(find.text('North Outlet'), findsOneWidget);
    expect(find.text('South Outlet'), findsNothing);
  });
}
