import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:daily_collection_app/providers/collection_provider.dart';
import 'package:daily_collection_app/services/document_scanner.dart';
import 'package:daily_collection_app/services/purchase_bill_ai_service.dart';
import 'package:daily_collection_app/services/supabase_service.dart';
import 'package:daily_collection_app/widgets/erp_purchase_ai_scan_panel.dart';

void main() {
  test(
    'unsupported desktop explains upload fallback without starting processes',
    () async {
      if (Platform.isWindows) return;
      expect(supportsDocumentScanner, false);
      await expectLater(scanDocument(), throwsA(isA<DocumentScanException>()));
    },
  );
  testWidgets(
    'scanner preview requires confirmation before AI; upload remains available',
    (tester) async {
      SupabaseService.forceTestOffline = true;
      SharedPreferences.setMockInitialValues({
        'app_sample_data_initialized_v1': true,
        'forced_clean_transactions_v5': true,
      });
      final provider = CollectionProvider(autoInitialize: false);
      await provider.initialize();
      var extracts = 0;
      ErpPurchaseAiScanPanel.testScannerOverride = () async => (
        bytes: base64Decode(
          'iVBORw0KGgoAAAANSUhEUgAAABQAAAAUCAIAAAAC64paAAAAHUlEQVR4nGP8//8/A7mAiWydo5pHNY9qHtVMFc0AnKADJXYG/XsAAAAASUVORK5CYII=',
        ),
        fileName: 'scan.png',
        mimeType: 'image/png',
      );
      PurchaseBillAiService.testMultiExtractor =
          ({required files, preferredFirm}) async {
            extracts++;
            return const PurchaseBillAiResult(
              success: true,
              supplierName: 'Supplier',
            );
          };
      addTearDown(() {
        provider.dispose();
        SupabaseService.forceTestOffline = null;
        ErpPurchaseAiScanPanel.testScannerOverride = null;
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
                onLoadIntoManual:
                    ({
                      required firm,
                      required billNumber,
                      invoiceDate,
                      required supplierName,
                      required supplierGstin,
                      required purchaseLedger,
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
      await tester.tap(
        find.byKey(const ValueKey('purchase_hardware_scan_btn')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Review scanned bill'), findsOneWidget);
      expect(extracts, 0);
      await tester.tap(find.text('Discard'));
      await tester.pumpAndSettle();
      expect(extracts, 0);
      await tester.tap(
        find.byKey(const ValueKey('purchase_hardware_scan_btn')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Read this bill'));
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 150));
      });
      await tester.pumpAndSettle();
      expect(extracts, 1);
      expect(
        find.byKey(const ValueKey('purchase_ai_upload_btn')),
        findsOneWidget,
      );
      expect(provider.purchaseBills, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );
}
