import 'dart:convert';
import 'dart:async';
import 'package:daily_collection_app/widgets/purchase_scan_pages_dialog.dart';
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
    'multiple scanner pages preserve order, removal, cancellation and errors before one extraction',
    (tester) async {
      SupabaseService.forceTestOffline = true;
      SharedPreferences.setMockInitialValues({
        'app_sample_data_initialized_v1': true,
        'forced_clean_transactions_v5': true,
      });
      final provider = CollectionProvider(autoInitialize: false);
      await provider.initialize();
      var extracts = 0;
      var captures = 0;
      List<String> extractedFiles = [];
      ErpPurchaseAiScanPanel.testScannerOverride = () async {
        captures++;
        if (captures == 5) {
          throw const DocumentScanException('Scanner disconnected');
        }
        if (captures == 6) return null;
        return (
          bytes: base64Decode(
            'iVBORw0KGgoAAAANSUhEUgAAABQAAAAUCAIAAAAC64paAAAAHUlEQVR4nGP8//8/A7mAiWydo5pHNY9qHtVMFc0AnKADJXYG/XsAAAAASUVORK5CYII=',
          ),
          fileName: 'scan$captures.png',
          mimeType: 'image/png',
        );
      };
      PurchaseBillAiService.testMultiExtractor =
          ({required files, preferredFirm}) async {
            extracts++;
            extractedFiles = files.map((f) => f.fileName).toList();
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
      for (var i = 0; i < 2; i++) {
        await tester.tap(find.byKey(const ValueKey('scan_add_page')));
        await tester.pumpAndSettle();
      }
      expect(find.text('Page 3 of 3'), findsOneWidget);
      expect(extracts, 0);
      await tester.tap(find.byKey(const ValueKey('scan_previous_page')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('scan_remove_page')));
      await tester.pumpAndSettle();
      expect(find.text('Page 2 of 2'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('scan_add_page')));
      await tester.pumpAndSettle();
      expect(find.textContaining('Scanner disconnected'), findsOneWidget);
      expect(find.text('Page 2 of 2'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('scan_add_page')));
      await tester.pumpAndSettle();
      expect(find.text('Page 2 of 2'), findsOneWidget);
      await tester.tap(find.text('Read all pages (2)'));
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 150));
      });
      await tester.pumpAndSettle();
      expect(extracts, 1);
      expect(extractedFiles, ['scan2.png', 'scan4.png']);
      expect(
        find.byKey(const ValueKey('purchase_ai_upload_btn')),
        findsOneWidget,
      );
      expect(provider.purchaseBills, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'empty pages cannot submit and active capture prevents duplicate reads at narrow width',
    (tester) async {
      final page = (
        bytes: base64Decode(
          'iVBORw0KGgoAAAANSUhEUgAAABQAAAAUCAIAAAAC64paAAAAHUlEQVR4nGP8//8/A7mAiWydo5pHNY9qHtVMFc0AnKADJXYG/XsAAAAASUVORK5CYII=',
        ),
        fileName: 'page.png',
        mimeType: 'image/png',
      );
      final pending = Completer<ScannedDocument?>();
      var calls = 0;
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          home: PurchaseScanPagesDialog(
            firstPage: page,
            capturePage: () {
              calls++;
              return pending.future;
            },
          ),
        ),
      );
      await tester.tap(find.byKey(const ValueKey('scan_remove_page')));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<FilledButton>(find.byKey(const ValueKey('scan_read_all')))
            .onPressed,
        isNull,
      );
      await tester.tap(find.byKey(const ValueKey('scan_add_page')));
      await tester.pump();
      expect(calls, 1);
      expect(
        tester
            .widget<OutlinedButton>(find.byKey(const ValueKey('scan_add_page')))
            .onPressed,
        isNull,
      );
      expect(
        tester
            .widget<FilledButton>(find.byKey(const ValueKey('scan_read_all')))
            .onPressed,
        isNull,
      );
      pending.complete(page);
      await tester.pumpAndSettle();
      expect(find.text('Page 1 of 1'), findsOneWidget);
      expect(
        tester
            .widget<FilledButton>(find.byKey(const ValueKey('scan_read_all')))
            .onPressed,
        isNotNull,
      );
      expect(tester.takeException(), isNull);
    },
  );
}
