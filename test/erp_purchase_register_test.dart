import 'package:daily_collection_app/models/erp_billing_models.dart';
import 'package:daily_collection_app/providers/auth_provider.dart';
import 'package:daily_collection_app/providers/collection_provider.dart';
import 'package:daily_collection_app/services/supabase_service.dart';
import 'package:daily_collection_app/services/tally_transfer_status_service.dart';
import 'package:daily_collection_app/utils/theme.dart';
import 'package:daily_collection_app/widgets/erp_purchase_bill_panel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'erp_receipt_collection_selection_test.dart' show TestReceiptAuth, admin;

void main() {
  testWidgets(
    'saved purchase stays visible with status and actions in register',
    (tester) async {
      SupabaseService.forceTestOffline = true;
      SharedPreferences.setMockInitialValues({
        'app_sample_data_initialized_v1': true,
        'forced_clean_transactions_v5': true,
      });
      TallyTransferStatusService.invalidate();
      final provider = CollectionProvider(autoInitialize: false);
      await provider.initialize();
      provider.setCurrentUser(admin);
      final auth = TestReceiptAuth();
      final firm = ValueNotifier('Manas Sales');
      addTearDown(() {
        provider.dispose();
        auth.dispose();
        firm.dispose();
        SupabaseService.forceTestOffline = null;
      });
      await provider.savePurchaseBill(
        PurchaseBillModel(
          id: 'saved-purchase',
          billNumber: 'PUR-001',
          firm: 'Manas Sales',
          supplierName: 'Test Supplier',
          purchaseDate: DateTime(2027, 1, 1),
          items: const [],
          subtotal: 7328,
          totalGst: 0,
          grandTotal: 7328,
        ),
      );
      tester.view.physicalSize = const Size(1400, 950);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<CollectionProvider>.value(value: provider),
            ChangeNotifierProvider<AuthProvider>.value(value: auth),
          ],
          child: MaterialApp(
            theme: AppTheme.lightTheme,
            home: Scaffold(body: ErpPurchaseBillPanel(firmNotifier: firm)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Register (1)'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('Test Supplier • #PUR-001'), findsOneWidget);
      expect(find.text('₹7,328'), findsWidgets);
      expect(
        find.byKey(const ValueKey('tally_transfer_saved-purchase')),
        findsOneWidget,
      );
      expect(find.text('Not sent to Tally'), findsOneWidget);
      for (final action in ['send', 'preview', 'print', 'edit', 'delete']) {
        expect(
          find
              .byKey(ValueKey('${action}_purchase_bill_saved-purchase'))
              .hitTestable(),
          findsOneWidget,
        );
      }
      await tester.tap(
        find.byKey(const ValueKey('purchase_reg_select_saved-purchase')),
      );
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<Checkbox>(
              find.byKey(const ValueKey('purchase_reg_select_saved-purchase')),
            )
            .value,
        isTrue,
      );
      expect(provider.purchaseBills.single.grandTotal, 7328);
      expect(tester.takeException(), isNull);
    },
  );
}
