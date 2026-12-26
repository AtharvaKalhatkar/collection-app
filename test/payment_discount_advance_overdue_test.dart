import 'package:daily_collection_app/models/collection_model.dart';
import 'package:daily_collection_app/models/erp_billing_models.dart';
import 'package:daily_collection_app/models/pending_bill_model.dart';
import 'package:daily_collection_app/providers/auth_provider.dart';
import 'package:daily_collection_app/providers/collection_provider.dart';
import 'package:daily_collection_app/screens/collections_list_screen.dart';
import 'package:daily_collection_app/screens/make_collection_screen.dart';
import 'package:daily_collection_app/services/sales_invoice_pdf_service.dart';
import 'package:daily_collection_app/services/supabase_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const String _purva = 'Purva Enterprises';
const String _manas = 'Manas Sales';

Future<CollectionProvider> _initProvider() async {
  SupabaseService.forceTestOffline = true;
  SharedPreferences.setMockInitialValues({
    'app_sample_data_initialized_v1': true,
    'forced_clean_transactions_v5': true,
  });
  final provider = CollectionProvider(autoInitialize: false);
  await provider.initialize();
  return provider;
}

PendingBillModel _pb({
  required String id,
  required String billNumber,
  required double totalAmount,
  String firm = _purva,
  String shopId = 'shop_1',
  String shopName = 'Kailash Kirana',
  DateTime? invoiceDate,
  DateTime? deliveryDate,
  String status = 'pending',
}) {
  final inv = invoiceDate ?? DateTime(2026, 12, 10);
  final del = deliveryDate ?? inv;
  return PendingBillModel(
    id: id,
    businessName: firm,
    routeId: 'route_1',
    routeName: 'Main Road',
    shopId: shopId,
    shopName: shopName,
    invoiceDate: inv,
    deliveryDate: del,
    billNumber: billNumber,
    totalAmount: totalAmount,
    status: status,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('shortfall discount settles bill cleanly and survives cloud serialization', () async {
    final provider = await _initProvider();
    addTearDown(provider.dispose);

    final bill = _pb(id: 'pb_dis_1', billNumber: 'P2627010', totalAmount: 500);
    await provider.addPendingBill(bill);

    await provider.recordCollectionForPendingBill(
      pendingBill: provider.getPendingBillById('pb_dis_1')!,
      collectedAmount: 490,
      discountAmount: 10,
      paymentMode: PaymentMode.cash,
      collectionDate: DateTime(2026, 12, 20),
      cashDenominations: {100: 4, 50: 1, 20: 2},
    );

    final updatedBill = provider.getPendingBillById('pb_dis_1')!;
    expect(updatedBill.isPaid, true);
    expect(updatedBill.balanceDue, 0);
    expect(updatedBill.collectedAmount, 490);
    expect(updatedBill.discountAdjustment, 10);

    final savedCol = provider.collections.single;
    expect(savedCol.collectedAmount, 490);
    expect(savedCol.discountAmount, 10);
    expect(savedCol.cashCountedTotal, 490);

    final roundtrip = CollectionModel.fromJson(savedCol.toSupabaseJson());
    expect(roundtrip.discountAmount, 10);
    expect(roundtrip.collectedAmount, 490);

    final summary = provider.getBillSummary('shop_1', 'P2627010', businessName: _purva)!;
    expect(summary.totalCollected, 490);
    expect(summary.discountAmount, 10);
    expect(summary.balanceDue, 0);
    expect(summary.isPaid, true);

    await provider.deleteCollection(savedCol.id);
    expect(provider.getPendingBillById('pb_dis_1')!.balanceDue, 500);
  });

  test('overpayment advance auto-deducts from next bill and restores on bill cancel', () async {
    final provider = await _initProvider();
    addTearDown(provider.dispose);

    final route = await provider.addRoute(name: 'Main Road');
    final shop = await provider.addShop(
      name: 'Kailash Kirana',
      routeId: route.id,
      routeName: route.name,
      mobileNumber: '9999999999',
      address: 'Market',
    );

    await provider.addPendingBill(
      _pb(
        id: 'pb_1',
        billNumber: 'P2627001',
        totalAmount: 500,
        shopId: shop.id,
        shopName: shop.name,
      ),
    );
    await provider.recordCollectionForPendingBill(
      pendingBill: provider.getPendingBillById('pb_1')!,
      collectedAmount: 520,
      advanceCredited: 20,
      paymentMode: PaymentMode.cash,
      collectionDate: DateTime(2026, 12, 20),
      cashDenominations: {500: 1, 20: 1},
    );

    expect(provider.getPendingBillById('pb_1')!.isPaid, true);
    expect(provider.getPendingBillById('pb_1')!.balanceDue, 0);
    expect(provider.collections.single.collectedAmount, 520);
    expect(provider.collections.single.advanceCredited, 20);
    expect(provider.getAvailableAdvanceForShop(shop.id, firm: _purva), 20);
    expect(provider.getAvailableAdvanceForShop(shop.id, firm: _manas), 0);

    // Creating a second bill for Purva automatically deducts the ₹20 advance.
    final nextSalesBill = await provider.createSalesBill(
      SalesBillModel(
        id: 'sb_next_1',
        billNumber: 'P2627002',
        firm: _purva,
        routeId: route.id,
        routeName: route.name,
        shopId: shop.id,
        shopName: shop.name,
        billDate: DateTime(2026, 12, 23),
        items: const [
          ErpBillLineItem(
            productId: 'p1',
            productName: 'Test Item',
            company: 'Wipro',
            category: 'Lighting',
            packing: '1x10',
            unit: 'PCS',
            unitsPerCase: 10,
            cases: 1,
            units: 0,
            mrp: 120,
            rate: 100,
            gstPercent: 0,
          ),
        ],
        subtotal: 1000,
        totalGst: 0,
        roundOff: 0,
        grandTotal: 1000,
        pendingBillId: 'pb_sb_next_1',
      ),
      deductStock: false,
    );

    final linkedPb = provider.getPendingBillById(nextSalesBill.pendingBillId)!;
    expect(linkedPb.advanceAdjustment, 20);
    expect(linkedPb.balanceDue, 980);
    expect(provider.getAvailableAdvanceForShop(shop.id, firm: _purva), 0);

    // Cancelling the second sales bill returns the ₹20 advance cleanly.
    final cancelRes = await provider.cancelSalesBill(nextSalesBill.id);
    expect(cancelRes, SalesCancellationResult.cancelled);
    expect(provider.getAvailableAdvanceForShop(shop.id, firm: _purva), 20);

    // Adding a tiny ₹12 pending bill consumes ₹12 and leaves ₹8 for the next bill.
    await provider.addPendingBill(
      _pb(
        id: 'pb_small',
        billNumber: 'P2627003',
        totalAmount: 12,
        shopId: shop.id,
        shopName: shop.name,
      ),
    );
    expect(provider.getPendingBillById('pb_small')!.balanceDue, 0);
    expect(provider.getPendingBillById('pb_small')!.isPaid, true);
    expect(provider.getAvailableAdvanceForShop(shop.id, firm: _purva), 8);
  });

  test('Sales invoice PDF includes compact previous due bill info and generates cleanly', () async {
    final provider = await _initProvider();
    addTearDown(provider.dispose);

    await provider.addPendingBill(
      _pb(
        id: 'pb_prev_2500',
        billNumber: 'P2627001',
        totalAmount: 2500,
        invoiceDate: DateTime(2026, 12, 10),
        deliveryDate: DateTime(2026, 12, 11),
      ),
    );

    final currentBill = SalesBillModel(
      id: 'sb_curr',
      billNumber: 'P2627002',
      firm: _purva,
      routeId: 'route_1',
      routeName: 'Main Road',
      shopId: 'shop_1',
      shopName: 'Kailash Kirana',
      billDate: DateTime(2026, 12, 23),
      items: const [
        ErpBillLineItem(
          productId: 'p1',
          productName: 'LED Bulb',
          company: 'Wipro',
          category: 'Lighting',
          packing: '1x10',
          unit: 'PCS',
          unitsPerCase: 10,
          cases: 1,
          units: 0,
          mrp: 100,
          rate: 50,
          gstPercent: 18,
        ),
      ],
      subtotal: 500,
      totalGst: 90,
      roundOff: 0,
      grandTotal: 590,
      pendingBillId: 'pb_sb_curr',
    );

    final prevDues = provider.getPreviousDueBillsForSalesBill(currentBill);
    expect(prevDues.length, 1);
    expect(prevDues.single.billNumber, 'P2627001');
    expect(prevDues.single.balanceDue, 2500);
    expect(
      SalesInvoicePdfService.formatPreviousDueLine(prevDues),
      'Prev Due: due ₹2,500 #P2627001',
    );

    final a4Bytes = await SalesInvoicePdfService.generateSalesInvoicePdfBytes(
      currentBill,
      previousDues: prevDues,
    );
    final twoUpBytes = await SalesInvoicePdfService.generateSalesInvoicePdfBytes(
      currentBill,
      twoUpLandscape: true,
      previousDues: prevDues,
    );
    expect(a4Bytes, isNotEmpty);
    expect(twoUpBytes, isNotEmpty);
  });

  testWidgets('MakeCollectionScreen supports Dis (shortfall) and Advance (excess)', (tester) async {
    final provider = await _initProvider();
    addTearDown(provider.dispose);
    final auth = AuthProvider();
    await auth.initialize();

    final route = await provider.addRoute(name: 'Main Road');
    final shop = await provider.addShop(
      name: 'Kailash Kirana',
      routeId: route.id,
      routeName: route.name,
      mobileNumber: '9999999999',
      address: 'Market',
    );
    await provider.addPendingBill(
      PendingBillModel(
        id: 'pb_ui_1',
        businessName: _purva,
        routeId: route.id,
        routeName: route.name,
        shopId: shop.id,
        shopName: shop.name,
        invoiceDate: DateTime(2026, 12, 10),
        deliveryDate: DateTime(2026, 12, 10),
        billNumber: 'P2627099',
        totalAmount: 500,
      ),
    );

    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: provider),
          ChangeNotifierProvider.value(value: auth),
        ],
        child: MaterialApp(
          home: MakeCollectionScreen(
            initialBusiness: _purva,
            initialRouteId: route.id,
            initialPendingBillId: 'pb_ui_1',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Shortfall: enter ₹490 and tap Dis (₹10) -> remaining due becomes ₹0.
    await tester.ensureVisible(
      find.byKey(const ValueKey('make_coll_amount_input')),
    );
    await tester.enterText(
      find.byKey(const ValueKey('make_coll_amount_input')),
      '490',
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('payment_adj_dis_chip')), findsOneWidget);
    expect(find.byKey(const ValueKey('payment_adj_advance_chip')), findsOneWidget);
    await tester.ensureVisible(
      find.byKey(const ValueKey('payment_adj_dis_chip')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('payment_adj_dis_chip')));
    await tester.pumpAndSettle();
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('make_coll_remaining_due_text'))).data,
      '₹0',
    );

    // Excess: enter ₹520 -> Advance (+₹20) activates cleanly.
    await tester.ensureVisible(
      find.byKey(const ValueKey('make_coll_amount_input')),
    );
    await tester.enterText(
      find.byKey(const ValueKey('make_coll_amount_input')),
      '520',
    );
    await tester.pumpAndSettle();
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('make_coll_remaining_due_text'))).data,
      '+₹20',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('Ledger Invoices filters by exceeded delivery due days', (tester) async {
    final provider = await _initProvider();
    addTearDown(provider.dispose);
    final auth = AuthProvider();
    await auth.initialize();

    final now = DateTime.now();
    await provider.addPendingBill(
      _pb(
        id: 'pb_old',
        billNumber: 'P-OLD-10',
        totalAmount: 1500,
        invoiceDate: now.subtract(const Duration(days: 11)),
        deliveryDate: now.subtract(const Duration(days: 10)),
      ),
    );
    await provider.addPendingBill(
      _pb(
        id: 'pb_recent',
        billNumber: 'P-NEW-3',
        totalAmount: 900,
        invoiceDate: now.subtract(const Duration(days: 4)),
        deliveryDate: now.subtract(const Duration(days: 3)),
      ),
    );

    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: provider),
          ChangeNotifierProvider.value(value: auth),
        ],
        child: const MaterialApp(
          home: CollectionsListScreen(initialTabIndex: 1),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Bill #P-OLD-10'), findsOneWidget);
    expect(find.text('Bill #P-NEW-3'), findsOneWidget);
    expect(find.text('10 d due'), findsOneWidget);
    expect(find.text('3 d due'), findsOneWidget);

    await tester.enterText(
      find.byKey(const ValueKey('ledger_invoice_overdue_days_input')),
      '7',
    );
    await tester.pumpAndSettle();

    expect(find.text('Bill #P-OLD-10'), findsOneWidget);
    expect(find.text('Bill #P-NEW-3'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
