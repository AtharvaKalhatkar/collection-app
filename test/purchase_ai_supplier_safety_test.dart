import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:daily_collection_app/providers/collection_provider.dart';
import 'package:daily_collection_app/services/purchase_bill_ai_service.dart';
import 'package:daily_collection_app/services/supabase_service.dart';
import 'package:daily_collection_app/widgets/erp_purchase_ai_scan_panel.dart';

void main() {
  test('missing buyer does not pretend preferred firm was detected', () {
    final result = PurchaseBillAiService.parseAndMatchStructuredJson(
      rawJsonText: '{"supplier_name":"ABC","items":[]}',
      preferredFirm: 'Manas Sales',
    );
    expect(result.firmHint, isNull);
  });
  testWidgets(
    'wrong buyer firm warns, keeps selected firm and creates no party on scan',
    (tester) async {
      SupabaseService.forceTestOffline = true;
      SharedPreferences.setMockInitialValues({
        'app_sample_data_initialized_v1': true,
        'forced_clean_transactions_v5': true,
      });
      final provider = CollectionProvider(autoInitialize: false);
      await provider.initialize();
      final firm = ValueNotifier('Manas Sales');
      ErpPurchaseAiScanPanel.testMultiFilePickerOverride = () async => [
        (
          bytes: base64Decode(
            'iVBORw0KGgoAAAANSUhEUgAAABQAAAAUCAIAAAAC64paAAAAHUlEQVR4nGP8//8/A7mAiWydo5pHNY9qHtVMFc0AnKADJXYG/XsAAAAASUVORK5CYII=',
          ),
          fileName: 'bill.jpg',
          mimeType: 'image/jpeg',
        ),
      ];
      PurchaseBillAiService.testMultiExtractor =
          ({required files, preferredFirm}) async => const PurchaseBillAiResult(
            success: true,
            firmHint: 'Purva Enterprises',
            supplierName: 'New Supplier',
            billNumber: 'INV1',
            items: [
              AiExtractedPurchaseItem(
                id: 'one',
                rawName: 'Product',
                status: AiPurchaseMatchStatus.unmatched,
              ),
            ],
          );
      addTearDown(() {
        provider.dispose();
        firm.dispose();
        SupabaseService.forceTestOffline = null;
        ErpPurchaseAiScanPanel.testMultiFilePickerOverride = null;
        PurchaseBillAiService.testMultiExtractor = null;
      });
      tester.view.physicalSize = const Size(1400, 950);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: provider,
          child: MaterialApp(
            home: Scaffold(
              body: ErpPurchaseAiScanPanel(
                defaultFirm: 'Manas Sales',
                firmNotifier: firm,
                onLoadIntoManual:
                    ({
                      required firm,
                      required billNumber,
                      invoiceDate,
                      required supplierName,
                      required supplierGstin,
                      required purchaseLedger,
                      required additionalDiscount,
                      required items,
                      required saleRateOverrides,
                      required mrpOverrides,
                    }) {},
                onSavedToRegister: () {},
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.byKey(const ValueKey('purchase_ai_upload_btn')));
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 150));
      });
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('purchase_wrong_firm_warning')),
        findsOneWidget,
      );
      expect(firm.value, 'Manas Sales');
      expect(provider.purchaseParties, isEmpty);
      expect(provider.purchaseBills, isEmpty);
      expect(
        find.byKey(const ValueKey('purchase_hardware_scan_btn')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('purchase_ai_new_supplier')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );
}
