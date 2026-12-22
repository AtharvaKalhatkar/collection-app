import 'package:daily_collection_app/models/collection_model.dart';
import 'package:daily_collection_app/providers/collection_provider.dart';
import 'package:daily_collection_app/screens/statement_screen.dart';
import 'package:daily_collection_app/services/supabase_service.dart';
import 'package:daily_collection_app/widgets/erp_receipt_statement_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

CollectionModel receipt(String id, DateTime date) => CollectionModel(
  id: id,
  businessName: 'Purva Enterprises',
  shopId: 's',
  shopName: 'Super Bazar',
  routeId: 'r',
  routeName: 'Main',
  billNumber: 'INV-1, INV-2',
  billAmount: 45000,
  collectedAmount: 40000,
  balanceRemaining: 5000,
  paymentMode: PaymentMode.cash,
  collectedAt: date,
  billDate: DateTime(2026, 10, 24),
  billAllocations: [
    BillPaymentAllocation(
      pendingBillId: '1',
      businessName: 'Purva Enterprises',
      billNumber: 'INV-1',
      billAmount: 20000,
      amount: 20000,
      balanceRemaining: 0,
      billDate: DateTime(2026, 10, 24),
    ),
    BillPaymentAllocation(
      pendingBillId: '2',
      businessName: 'Manas Sales',
      billNumber: 'INV-2',
      billAmount: 25000,
      amount: 20000,
      balanceRemaining: 5000,
      billDate: DateTime(2026, 10, 25),
    ),
  ],
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final day = DateTime(2026, 12, 22);
  late CollectionProvider provider;
  setUp(() async {
    SupabaseService.forceTestOffline = true;
    SharedPreferences.setMockInitialValues({
      'app_sample_data_initialized_v1': true,
      'forced_clean_transactions_v5': true,
    });
    provider = CollectionProvider(autoInitialize: false);
    await provider.initialize();
  });
  tearDown(() => provider.dispose());

  test(
    'recorded calendar day survives cloud suffix and includes final microsecond',
    () {
      for (final timestamp in [
        '2026-12-22T00:00:00',
        '2026-12-22T18:30:00Z',
        '2026-12-22T23:59:59.999999Z',
      ]) {
        final record = CollectionModel.fromJson({
          ...receipt('r', day).toSupabaseJson(),
          'collectedAt': timestamp,
        });
        expect(
          record.isCollectedInDateRange(day, day),
          isTrue,
          reason: timestamp,
        );
        expect(
          record.isCollectedInDateRange(
            DateTime(2026, 12, 23),
            DateTime(2026, 12, 23),
          ),
          isFalse,
        );
        expect(
          record.forBusiness('Manas Sales')!.isCollectedInDateRange(day, day),
          isTrue,
        );
        expect(
          CollectionModel.fromJson(record.toJson()).collectedAt,
          record.collectedAt,
        );
      }
      expect(
        receipt(
          'previous',
          DateTime(2026, 12, 21, 23, 59),
        ).isCollectedInDateRange(day, day),
        isFalse,
      );
      expect(
        receipt(
          'next',
          DateTime(2026, 12, 23),
        ).isCollectedInDateRange(day, day),
        isFalse,
      );
      expect(
        receipt(
          'new-year',
          DateTime.utc(2027, 1, 1, 23, 59),
        ).isCollectedInDateRange(DateTime(2026, 12, 31), DateTime(2027, 1, 1)),
        isTrue,
      );
    },
  );

  for (final desktop in [false, true]) {
    testWidgets(
      '${desktop ? 'ERP' : 'Mobile'} statement includes UTC-marked 22 Dec receipt only on 22 Dec',
      (tester) async {
        await tester.runAsync(() async {
          await provider.addCollection(
            receipt('saved-22-dec', DateTime.utc(2026, 12, 22, 18, 30)),
            syncPendingBill: false,
            sendAutoWhatsApp: false,
          );
          await provider.addCollection(
            receipt('next-day', DateTime.utc(2026, 12, 23)),
            syncPendingBill: false,
            sendAutoWhatsApp: false,
          );
        });
        tester.view.physicalSize = desktop
            ? const Size(1500, 1100)
            : const Size(390, 1000);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        for (final date in [day, DateTime(2026, 12, 23)]) {
          await tester.pumpWidget(
            ChangeNotifierProvider.value(
              value: provider,
              child: MaterialApp(
                home: desktop
                    ? Scaffold(
                        body: ErpReceiptStatementDialog(
                          key: ValueKey(date),
                          initialDate: date,
                          initialFirm: 'ALL',
                        ),
                      )
                    : StatementScreen(
                        key: ValueKey(date),
                        initialDate: date,
                        initialMode: PaymentMode.cash,
                      ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          final prefix = desktop ? 'erp_stmt_row_' : 'statement_receipt_';
          final expected = date.day == 22 ? 'saved-22-dec' : 'next-day';
          final hidden = date.day == 22 ? 'next-day' : 'saved-22-dec';
          await tester.scrollUntilVisible(
            find.byKey(ValueKey('$prefix$expected')),
            200,
            scrollable: find.byType(Scrollable).last,
          );
          expect(find.byKey(ValueKey('$prefix$expected')), findsOneWidget);
          expect(find.byKey(ValueKey('$prefix$hidden')), findsNothing);
          expect(tester.takeException(), isNull);
        }
      },
    );
  }
}
