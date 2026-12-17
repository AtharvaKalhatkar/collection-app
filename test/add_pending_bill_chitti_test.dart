import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:daily_collection_app/providers/collection_provider.dart';
import 'package:daily_collection_app/screens/add_pending_bill_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<(CollectionProvider, String, String)> createProviderWithShop() async {
    SharedPreferences.setMockInitialValues({
      'forced_clean_transactions_v5': true,
    });
    final provider = CollectionProvider();
    await provider.initialize();
    final route = await provider.addRoute(name: 'Chakan');
    final shop = await provider.addShop(
      name: 'Samruddhi Mart',
      routeId: route.id,
      routeName: route.name,
      mobileNumber: '9876543210',
      address: 'Chakan',
    );
    return (provider, route.id, shop.id);
  }

  Future<void> pumpAddBillScreen(
    WidgetTester tester, {
    required CollectionProvider provider,
    required String routeId,
    required String shopId,
  }) async {
    await tester.pumpWidget(
      ChangeNotifierProvider<CollectionProvider>.value(
        value: provider,
        child: MaterialApp(
          home: AddPendingBillScreen(
            initialRouteId: routeId,
            initialShopId: shopId,
            initialInvoiceDate: DateTime(2026, 12, 17),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('Chitti amount sits above Total Bill Amount and adds live into Total', (
    tester,
  ) async {
    final (provider, routeId, shopId) = await createProviderWithShop();
    await pumpAddBillScreen(
      tester,
      provider: provider,
      routeId: routeId,
      shopId: shopId,
    );

    final billField = find.byKey(const Key('add_bill_amount_field'));
    final chittiField = find.byKey(const Key('add_bill_chitti_field'));
    final totalDisplay = find.byKey(const Key('add_bill_total_display'));

    expect(billField, findsOneWidget);
    expect(chittiField, findsOneWidget);
    expect(totalDisplay, findsOneWidget);

    // Chitti field is positioned strictly above the Total Bill Amount card.
    expect(
      tester.getTopLeft(chittiField).dy,
      lessThan(tester.getTopLeft(totalDisplay).dy),
    );

    await tester.ensureVisible(chittiField);
    await tester.enterText(billField, '1200');
    await tester.pump();
    expect(
      find.descendant(of: totalDisplay, matching: find.text('₹1,200')),
      findsOneWidget,
    );

    await tester.enterText(chittiField, '350.50');
    await tester.pump();
    expect(
      find.descendant(of: totalDisplay, matching: find.text('₹1,550.50')),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: totalDisplay,
        matching: find.text('Bill ₹1,200 + Chitti ₹350.50'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('Saving bill with Bill + Chitti persists combined totalAmount', (
    tester,
  ) async {
    final (provider, routeId, shopId) = await createProviderWithShop();
    await pumpAddBillScreen(
      tester,
      provider: provider,
      routeId: routeId,
      shopId: shopId,
    );

    final billNoField = find.widgetWithText(TextFormField, 'e.g. PE-5042');
    await tester.ensureVisible(billNoField);
    await tester.enterText(billNoField, 'PE-901');
    await tester.pump();

    final deliveryDateBtn = find.text('Delivery Date *');
    await tester.ensureVisible(deliveryDateBtn);
    await tester.tap(deliveryDateBtn);
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.byKey(const Key('add_bill_amount_field')));
    await tester.enterText(find.byKey(const Key('add_bill_amount_field')), '2000');
    await tester.enterText(find.byKey(const Key('add_bill_chitti_field')), '450');
    await tester.pump();

    final saveBtn = find.text('Save Pending Bill');
    await tester.ensureVisible(saveBtn);
    await tester.tap(saveBtn);
    await tester.pumpAndSettle();

    final saved = provider.allPendingBills.where((b) => b.billNumber == 'PE-901').toList();
    expect(saved, hasLength(1));
    expect(saved.first.totalAmount, 2450.0);
  });

  testWidgets('Saving Chitti-only rough bill with empty Bill Amount succeeds', (
    tester,
  ) async {
    final (provider, routeId, shopId) = await createProviderWithShop();
    await pumpAddBillScreen(
      tester,
      provider: provider,
      routeId: routeId,
      shopId: shopId,
    );

    final billNoField = find.widgetWithText(TextFormField, 'e.g. PE-5042');
    await tester.ensureVisible(billNoField);
    await tester.enterText(billNoField, 'CH-102');
    await tester.pump();

    final deliveryDateBtn = find.text('Delivery Date *');
    await tester.ensureVisible(deliveryDateBtn);
    await tester.tap(deliveryDateBtn);
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.byKey(const Key('add_bill_chitti_field')));
    await tester.enterText(find.byKey(const Key('add_bill_chitti_field')), '375');
    await tester.pump();

    final saveBtn = find.text('Save Pending Bill');
    await tester.ensureVisible(saveBtn);
    await tester.tap(saveBtn);
    await tester.pumpAndSettle();

    final saved = provider.allPendingBills.where((b) => b.billNumber == 'CH-102').toList();
    expect(saved, hasLength(1));
    expect(saved.first.totalAmount, 375.0);
  });

  testWidgets('Rejects negative or invalid Chitti amount on validation', (
    tester,
  ) async {
    final (provider, routeId, shopId) = await createProviderWithShop();
    await pumpAddBillScreen(
      tester,
      provider: provider,
      routeId: routeId,
      shopId: shopId,
    );

    await tester.ensureVisible(find.byKey(const Key('add_bill_chitti_field')));
    await tester.enterText(find.byKey(const Key('add_bill_amount_field')), '500');
    await tester.enterText(find.byKey(const Key('add_bill_chitti_field')), '-50');
    await tester.pump();

    final saveBtn = find.text('Save Pending Bill');
    await tester.ensureVisible(saveBtn);
    await tester.tap(saveBtn);
    await tester.pump();

    expect(find.text('Please enter a valid chitti amount'), findsOneWidget);
    expect(provider.allPendingBills, isEmpty);
  });
}
