import 'dart:convert';

import 'package:daily_collection_app/models/erp_billing_models.dart';
import 'package:daily_collection_app/models/order_model.dart';
import 'package:daily_collection_app/providers/collection_provider.dart';
import 'package:daily_collection_app/services/order_catalog_service.dart';
import 'package:daily_collection_app/services/storage_service.dart';
import 'package:daily_collection_app/services/supabase_service.dart';
import 'package:daily_collection_app/widgets/divide_sales_bill_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late CollectionProvider provider;
  late SalesBillModel bill;

  setUp(() async {
    SharedPreferences.setMockInitialValues({
      'app_sample_data_initialized_v1': true,
    });
    SupabaseService.forceTestOffline = true;
    OrderCatalogService.setCustomProducts([]);
    OrderCatalogService.setReservedOrderStock([]);
    provider = CollectionProvider(autoInitialize: false);
    await provider.initialize();
    await provider.addCustomProduct(
      const CatalogProduct(
        id: 'split_santoor',
        name: 'Santoor',
        company: 'Wipro',
        category: 'Soap',
        firm: OrderCatalogService.purva,
        unitsPerCase: 1,
        rate: 10.25,
        stock: 100,
      ),
    );
    // Repeated product lines deliberately share an itemKey. Selection must
    // distinguish the specific lines instead of moving every matching SKU.
    final items = [
      const ErpBillLineItem(
        productId: 'split_santoor',
        productName: 'Santoor',
        company: 'Wipro',
        unitsPerCase: 1,
        units: 2,
        rate: 10.25,
        gstPercent: 18,
      ),
      const ErpBillLineItem(
        productId: 'split_santoor',
        productName: 'Santoor',
        company: 'Wipro',
        unitsPerCase: 1,
        units: 3,
        rate: 10.25,
        gstPercent: 18,
      ),
    ];
    final sub = items.fold<double>(0, (s, i) => s + i.taxableAmount);
    final tax = items.fold<double>(0, (s, i) => s + i.gstAmount);
    final total = (sub + tax).roundToDouble();
    bill = await provider.createSalesBill(
      SalesBillModel(
        id: 'split_original',
        billNumber: 'PE-SPLIT-1',
        firm: OrderCatalogService.purva,
        routeId: 'route',
        routeName: 'Route',
        shopId: 'om_sai',
        shopName: 'Om Sai',
        billDate: DateTime(2026, 12, 23),
        items: items,
        subtotal: sub,
        totalGst: tax,
        grandTotal: total,
        roundOff: total - sub - tax,
        pendingBillId: 'pending_original',
      ),
    );
  });

  tearDown(() {
    provider.dispose();
    OrderCatalogService.setCustomProducts([]);
    OrderCatalogService.setReservedOrderStock([]);
    SupabaseService.forceTestOffline = false;
  });

  test(
    'one line within one company moves; totals, stock and saved balances are preserved',
    () async {
      expect(OrderCatalogService.getBaseStock('split_santoor'), 95);
      final result = await provider.divideSalesBillByItems(
        originalBill: bill,
        lineIndicesToSplit: {1},
        newInvoiceNumber: 'PE-SPLIT-2',
      );
      expect(result.updatedOriginal.items.single.units, 2);
      expect(result.createdNew.items.single.units, 3);
      expect(
        result.updatedOriginal.grandTotal + result.createdNew.grandTotal,
        bill.grandTotal,
      );
      expect(
        result.updatedOriginal.totalGst + result.createdNew.totalGst,
        closeTo(bill.totalGst, 0.0001),
      );
      expect(OrderCatalogService.getBaseStock('split_santoor'), 95);
      final storedBills = await StorageService().loadSalesBills();
      expect(storedBills.length, 2);
      final pending = await StorageService().loadPendingBills();
      expect(pending.length, 2);
      expect(
        pending.fold<double>(0, (s, b) => s + b.totalAmount),
        bill.grandTotal,
      );
      expect(pending.every((p) => p.shopId == bill.shopId), isTrue);
      expect(
        jsonDecode(
          result.createdNew.toSupabaseRow()['password'],
        )['items'].length,
        1,
      );
      await provider.cancelSalesBill(result.createdNew.id);
      expect(OrderCatalogService.getBaseStock('split_santoor'), 98);
      await provider.cancelSalesBill(result.updatedOriginal.id);
      expect(OrderCatalogService.getBaseStock('split_santoor'), 100);
    },
  );

  test(
    'empty, all and invalid line selections leave both records unchanged',
    () async {
      for (final indices in [
        <int>{},
        {0, 1},
        {-1},
        {2},
      ]) {
        await expectLater(
          provider.divideSalesBillByItems(
            originalBill: bill,
            lineIndicesToSplit: indices,
          ),
          throwsArgumentError,
        );
        expect(provider.salesBills.length, 1);
        expect(provider.salesBills.single.toJson(), bill.toJson());
        expect(OrderCatalogService.getBaseStock('split_santoor'), 95);
        expect((await StorageService().loadPendingBills()).length, 1);
      }
    },
  );

  test(
    'duplicate invoice number cannot overwrite or create a second balance',
    () async {
      await expectLater(
        provider.divideSalesBillByItems(
          originalBill: bill,
          lineIndicesToSplit: {1},
          newInvoiceNumber: 'pe-split-1',
        ),
        throwsArgumentError,
      );
      expect(provider.salesBills.length, 1);
      expect(
        (await StorageService().loadPendingBills()).single.totalAmount,
        bill.grandTotal,
      );
    },
  );

  test(
    'already collected bill is rejected before its amounts change',
    () async {
      final pending = provider.getPendingBillById(bill.pendingBillId)!;
      await provider.updatePendingBill(
        pending.copyWith(collectedAmount: 5, status: 'partial'),
      );
      await expectLater(
        provider.divideSalesBillByItems(
          originalBill: bill,
          lineIndicesToSplit: {1},
        ),
        throwsStateError,
      );
      expect(provider.salesBills.single.toJson(), bill.toJson());
      expect(
        provider.getPendingBillById(bill.pendingBillId)!.collectedAmount,
        5,
      );
    },
  );

  test('stale bill and repeated split are rejected', () async {
    await provider.divideSalesBillByItems(
      originalBill: bill,
      lineIndicesToSplit: {1},
    );
    final saved = provider.salesBills.map((b) => b.toJson()).toList();
    await expectLater(
      provider.divideSalesBillByItems(
        originalBill: bill,
        lineIndicesToSplit: {0},
      ),
      throwsStateError,
    );
    expect(provider.salesBills.map((b) => b.toJson()).toList(), saved);
    expect(OrderCatalogService.getBaseStock('split_santoor'), 95);
  });

  test('cancelled invoice cannot be divided', () async {
    await provider.cancelSalesBill(bill.id);
    await expectLater(
      provider.divideSalesBillByItems(
        originalBill: provider.salesBills.single,
        lineIndicesToSplit: {1},
      ),
      throwsStateError,
    );
    expect(OrderCatalogService.getBaseStock('split_santoor'), 100);
  });

  testWidgets(
    'company expands, partial selection is shown, and a single-company bill can split',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1000, 1000));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: provider,
          child: MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () =>
                      DivideSalesBillDialog.show(context, bill: bill),
                  child: const Text('Divide'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Divide'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('divide_bill_line_1')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('divide_bill_expand_Wipro')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('divide_bill_line_1')));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<CheckboxListTile>(
              find.byKey(const ValueKey('divide_bill_company_Wipro')),
            )
            .value,
        isNull,
      );
      expect(
        tester
            .widget<FilledButton>(
              find.byKey(const ValueKey('divide_bill_create_btn')),
            )
            .onPressed,
        isNotNull,
      );
      await tester.tap(find.byKey(const ValueKey('divide_bill_company_Wipro')));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<FilledButton>(
              find.byKey(const ValueKey('divide_bill_create_btn')),
            )
            .onPressed,
        isNull,
      );
      await tester.tap(find.byKey(const ValueKey('divide_bill_line_0')));
      await tester.pumpAndSettle();
      // The shared fixture creates the provider before the widget fake clock.
      // Let its existing transaction future finish on the real async queue.
      await tester.runAsync(() async {
        await tester.tap(find.byKey(const ValueKey('divide_bill_create_btn')));
        for (var i = 0; i < 30 && provider.salesBills.length < 2; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
      });
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('divide_bill_error')),
        findsNothing,
        reason: find
            .byKey(const ValueKey('divide_bill_error'))
            .evaluate()
            .map((e) => (e.widget as Text).data)
            .join(),
      );
      expect(provider.salesBills.length, 2);
      expect(find.byType(DivideSalesBillDialog), findsNothing);
    },
  );
}
