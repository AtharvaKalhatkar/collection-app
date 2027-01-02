import 'package:daily_collection_app/models/erp_billing_models.dart';
import 'package:daily_collection_app/models/pending_bill_model.dart';
import 'package:daily_collection_app/models/user_model.dart';
import 'package:daily_collection_app/providers/collection_provider.dart';
import 'package:daily_collection_app/widgets/erp_debit_credit_note_panel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({});

  testWidgets('credit note invoice selector shows outstanding bills only', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final provider = CollectionProvider(autoInitialize: false);
    addTearDown(provider.dispose);
    await provider.initialize();
    final route = await provider.addRoute(name: 'Test Route');
    final shop = await provider.addShop(
      name: 'Test Outlet',
      routeId: route.id,
      routeName: route.name,
      mobileNumber: '9822000001',
      address: 'Test address',
    );

    Future<void> addSalesBill({
      required String billNumber,
      required String pendingBillId,
      required String status,
      required double collectedAmount,
    }) async {
      final date = DateTime(2026, 12, 1);
      final bill = SalesBillModel(
        id: 'sb_$pendingBillId',
        billNumber: billNumber,
        firm: 'Purva Enterprises',
        routeId: route.id,
        routeName: route.name,
        shopId: shop.id,
        shopName: shop.name,
        billDate: date,
        items: const [],
        subtotal: 1000,
        totalGst: 0,
        grandTotal: 1000,
        pendingBillId: pendingBillId,
      );
      await provider.createSalesBill(bill, deductStock: false);
      await provider.addPendingBill(
        PendingBillModel(
          id: pendingBillId,
          businessName: bill.firm,
          routeId: route.id,
          routeName: route.name,
          shopId: shop.id,
          shopName: shop.name,
          invoiceDate: date,
          deliveryDate: date,
          billNumber: billNumber,
          totalAmount: 1000,
          collectedAmount: collectedAmount,
          status: status,
        ),
      );
      if (status == 'pending') {
        final pending = provider.allPendingBills.firstWhere(
          (bill) => bill.id == pendingBillId,
        );
        final driver = UserModel(
          id: 'test-driver',
          phone: 'driver',
          name: 'Test Driver',
          role: UserRole.driver,
          password: 'test',
        );
        await provider.dispatchBillsToDriver(bills: [pending], driver: driver);
        await provider.markDeliveryPending(bill: pending, driver: driver);
      }
    }

    await addSalesBill(
      billNumber: 'INV-PENDING',
      pendingBillId: 'pb-pending',
      status: 'pending',
      collectedAmount: 0,
    );
    await addSalesBill(
      billNumber: 'INV-PAID',
      pendingBillId: 'pb-paid',
      status: 'paid',
      collectedAmount: 1000,
    );

    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: provider,
        child: const MaterialApp(
          home: Scaffold(
            body: SizedBox(height: 1100, child: ErpDebitCreditNotePanel()),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('note_party_field')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Test Outlet').last);
    await tester.pumpAndSettle();

    expect(find.text('INV-PENDING'), findsOneWidget);
    expect(find.text('INV-PAID'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('note_ref_type_field')));
    await tester.pumpAndSettle();
    expect(find.text('With Ref'), findsWidgets);
    expect(find.text('Without Ref'), findsWidgets);
  });
}
