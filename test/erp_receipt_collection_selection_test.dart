import 'package:daily_collection_app/models/collection_model.dart';
import 'package:daily_collection_app/models/pending_bill_model.dart';
import 'package:daily_collection_app/models/user_model.dart';
import 'package:daily_collection_app/providers/auth_provider.dart';
import 'package:daily_collection_app/providers/collection_provider.dart';
import 'package:daily_collection_app/services/supabase_service.dart';
import 'package:daily_collection_app/widgets/erp_receipt_collection_panel.dart';
import 'package:daily_collection_app/utils/theme.dart';
import 'package:daily_collection_app/widgets/tally_receipt_sync_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

final admin = UserModel(
  id: 'admin',
  name: 'Admin',
  phone: '9000000001',
  password: 'test',
  role: UserRole.superAdmin,
);

class TestReceiptAuth extends AuthProvider {
  @override
  Future<void> initialize() async {}
  @override
  UserModel? get currentUser => admin;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late CollectionProvider provider;
  late TestReceiptAuth auth;
  setUp(() async {
    SupabaseService.forceTestOffline = true;
    SharedPreferences.setMockInitialValues({
      'app_sample_data_initialized_v1': true,
      'forced_clean_transactions_v5': true,
    });
    provider = CollectionProvider(autoInitialize: false);
    await provider.initialize();
    provider.setCurrentUser(admin);
    auth = TestReceiptAuth();
    for (final id in ['1', '2']) {
      await provider.addPendingBill(
        PendingBillModel(
          id: id,
          businessName: 'Purva Enterprises',
          shopId: 'shop-$id',
          shopName: 'Outlet $id',
          routeId: 'route',
          routeName: 'Chakan',
          billNumber: 'P-$id',
          totalAmount: 5000,
          invoiceDate: DateTime.now(),
          deliveryDate: DateTime.now(),
        ),
      );
      await provider.recordPaymentForBills(
        receiptId: 'receipt-$id',
        receivingFirm: 'Manas Sales',
        amount: 2000,
        allocations: {id: 2000},
        paymentMode: PaymentMode.upi,
        bankName: 'CC Bank',
        collectionDate: DateTime.now(),
      );
    }
  });
  tearDown(() {
    auth.dispose();
    provider.dispose();
    SupabaseService.forceTestOffline = null;
  });
  for (final width in [390.0, 1400.0]) {
    for (final selectedFirm in ['Manas Sales', 'Purva Enterprises']) {
      testWidgets(
        'panel sends original cross-firm receipt from $selectedFirm at $width',
        (tester) async {
          tester.view.physicalSize = Size(width, 950);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          final firm = ValueNotifier(selectedFirm);
          addTearDown(firm.dispose);
          await tester.pumpWidget(
            MultiProvider(
              providers: [
                ChangeNotifierProvider<CollectionProvider>.value(
                  value: provider,
                ),
                ChangeNotifierProvider<AuthProvider>.value(value: auth),
              ],
              child: MaterialApp(
                theme: AppTheme.lightTheme,
                home: Scaffold(
                  body: ErpReceiptCollectionPanel(firmNotifier: firm),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          if (width < 800) {
            await tester.tap(find.byKey(const ValueKey('erp_receipt_filters')));
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);
            await tester.tap(find.byKey(const ValueKey('erp_receipt_filters')));
            await tester.pumpAndSettle();
          }
          await tester.tap(
            find.byKey(const ValueKey('erp_receipt_register_toggle_btn')),
          );
          await tester.pumpAndSettle();
          if (selectedFirm == 'Purva Enterprises') {
            expect(
              find.text('Received by Manas Sales · linked settlement'),
              findsNWidgets(2),
            );
            final total = find
                .ancestor(
                  of: find.text('Online / UPI: '),
                  matching: find.byType(Row),
                )
                .first;
            expect(
              find.descendant(of: total, matching: find.text('₹0')),
              findsOneWidget,
            );
            expect(
              provider.collections.every(
                (r) => r.forBusiness('Purva Enterprises') == null,
              ),
              isTrue,
            );
          }
          final button = find.byKey(const ValueKey('erp_send_receipts_tally'));
          expect(tester.widget<FilledButton>(button).onPressed, isNull);
          await tester.tap(
            find.byKey(const ValueKey('receipt_register_select_receipt-1')),
          );
          await tester.pump();
          await tester.tap(button);
          await tester.pump();
          final dialog = tester.widget<TallyReceiptSyncDialog>(
            find.byType(TallyReceiptSyncDialog),
          );
          expect(dialog.receipts.map((r) => r.id), ['receipt-1']);
          expect(dialog.initialSelectedReceiptIds, {'receipt-1'});
          expect(dialog.initialFirm, selectedFirm);
          // The bank receipt and linked journals must remain attached to the original.
          expect(dialog.receipts.single.businessName, 'Manas Sales');
          expect(dialog.receipts.single.interFirmJournals, isNotEmpty);
          expect(
            dialog.receipts.single,
            same(provider.collections.firstWhere((r) => r.id == 'receipt-1')),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox());
        },
      );
    }
  }
}
