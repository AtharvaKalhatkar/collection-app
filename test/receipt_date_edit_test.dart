import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:daily_collection_app/models/collection_model.dart';
import 'package:daily_collection_app/models/pending_bill_model.dart';
import 'package:daily_collection_app/models/user_model.dart';
import 'package:daily_collection_app/providers/collection_provider.dart';
import 'package:daily_collection_app/screens/collection_details_dialog.dart';
import 'package:daily_collection_app/services/receipt_accounting_service.dart';
import 'package:daily_collection_app/services/storage_service.dart';
import 'package:daily_collection_app/services/supabase_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late CollectionProvider provider;
  late CollectionModel receipt;
  final oldDate = DateTime(2026, 12, 25, 14, 52, 33);
  final newDate = DateTime(2026, 12, 24, 14, 52, 33);
  UserModel user(UserRole role) => UserModel(
    id: 'admin',
    name: 'Admin',
    phone: '9000000001',
    password: 'test',
    role: role,
  );

  setUp(() async {
    SupabaseService.forceTestOffline = true;
    SharedPreferences.setMockInitialValues({
      'app_sample_data_initialized_v1': true,
      'forced_clean_transactions_v5': true,
    });
    provider = CollectionProvider(autoInitialize: false);
    await provider.initialize();
    provider.setCurrentUser(user(UserRole.superAdmin));
    await provider.addPendingBill(
      PendingBillModel(
        id: 'P',
        businessName: 'Purva Enterprises',
        shopId: 'shop',
        shopName: 'V Mart',
        routeId: 'route',
        routeName: 'Chakan',
        billNumber: 'P-123',
        totalAmount: 5000,
        invoiceDate: DateTime(2026, 12, 15),
        deliveryDate: DateTime(2026, 12, 15),
      ),
    );
    receipt = await provider.recordPaymentForBills(
      receiptId: 'receipt-date',
      receivingFirm: 'Manas Sales',
      amount: 2000,
      allocations: {'P': 2000},
      paymentMode: PaymentMode.upi,
      bankName: 'CC Bank',
      collectionDate: oldDate,
    );
  });
  tearDown(() {
    provider.dispose();
    SupabaseService.forceTestOffline = null;
  });

  test(
    'date correction keeps receipt identity, balances, allocation and proof; persists paired postings',
    () async {
      final original = jsonEncode(receipt.toJson());
      final billBefore = jsonEncode(provider.getPendingBillById('P')!.toJson());
      await provider.updateReceiptPaymentDate(receipt.id, newDate);
      final updated = provider.collections.single;
      expect(updated.collectedAt, newDate);
      expect(updated.interFirmJournals.single.date, newDate);
      expect(updated.billEntries.single.collectedAt, newDate);
      expect(updated.isCollectedInDateRange(newDate, newDate), isTrue);
      expect(updated.isCollectedInDateRange(oldDate, oldDate), isFalse);
      final before = jsonDecode(original) as Map<String, dynamic>;
      final after = updated.toJson();
      before.remove('collectedAt');
      after.remove('collectedAt');
      before.remove('interFirmJournals');
      after.remove('interFirmJournals');
      expect(after, before);
      expect(
        jsonEncode(provider.getPendingBillById('P')!.toJson()),
        billBefore,
      );
      final vouchers = ReceiptAccountingService.vouchers(updated);
      expect(vouchers.length, 3);
      expect(vouchers.every((v) => v.date == newDate && v.isBalanced), isTrue);
      final stored = (await StorageService().loadCollections()).single;
      expect(stored.toJson(), updated.toJson());
      expect(
        (await SharedPreferences.getInstance()).getStringList(
          'dirty_collection_ids_v1',
        ),
        contains(receipt.id),
      );
    },
  );

  test(
    'invalid invoice date and missing receipt leave saved data unchanged',
    () async {
      final before = jsonEncode(provider.collections.single.toJson());
      await expectLater(
        provider.updateReceiptPaymentDate(receipt.id, DateTime(2026, 12, 1)),
        throwsStateError,
      );
      await expectLater(
        provider.updateReceiptPaymentDate('missing', newDate),
        throwsStateError,
      );
      expect(jsonEncode(provider.collections.single.toJson()), before);
    },
  );

  test('unauthorized and signed-out users cannot edit dates', () async {
    provider.setCurrentUser(user(UserRole.office));
    await expectLater(
      provider.updateReceiptPaymentDate(receipt.id, newDate),
      throwsStateError,
    );
    provider.setCurrentUser(null);
    await expectLater(
      provider.updateReceiptPaymentDate(receipt.id, newDate),
      throwsStateError,
    );
    expect(provider.collections.single.collectedAt, oldDate);
  });

  testWidgets(
    'combined receipt offers Edit Payment Date and saves chosen day',
    (tester) async {
      tester.view.physicalSize = const Size(1000, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: provider,
          child: MaterialApp(
            home: Scaffold(body: CollectionDetailsDialog(collection: receipt)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final edit = find.byKey(const ValueKey('edit_receipt_payment_date'));
      await tester.ensureVisible(edit);
      await tester.tap(edit);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('receipt_date_picker')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('24').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(find.text('24 Dec 2026'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('save_receipt_date')));
      // The queued durable transaction can finish without scheduling a frame.
      for (
        var i = 0;
        i < 100 && provider.collections.single.collectedAt != newDate;
        i++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 50));
      }
      await tester.pumpAndSettle();
      expect(provider.collections.single.collectedAt, newDate);
      expect(find.text('Payment date updated'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
