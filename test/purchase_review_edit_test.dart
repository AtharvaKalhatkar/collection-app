import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:daily_collection_app/models/erp_billing_models.dart';
import 'package:daily_collection_app/models/order_model.dart';
import 'package:daily_collection_app/providers/collection_provider.dart';
import 'package:daily_collection_app/services/order_catalog_service.dart';
import 'package:daily_collection_app/services/purchase_bill_ai_service.dart';
import 'package:daily_collection_app/services/supabase_service.dart';
import 'package:daily_collection_app/widgets/erp_purchase_ai_scan_panel.dart';

const product = CatalogProduct(
  id: 'review-soap',
  name: 'Review Fena Soap',
  category: 'Soap',
  company: 'Fena',
  firm: 'Purva Enterprises',
  unitsPerCase: 12,
  rate: 999,
  gstPercent: 18,
  mrp: 150,
);
void main() {
  testWidgets(
    'review converts PCS/CV quantity and rate, amount discount; remapping retains edited values',
    (tester) async {
      if (Platform.environment['PURCHASE_REVIEW_SCREENSHOT'] != null) {
      final loader = FontLoader('PurchasePreview')..addFont(rootBundle.load('assets/fonts/NotoSansDevanagari.ttf'));
      await loader.load();
    }
    SupabaseService.forceTestOffline = true;
      SharedPreferences.setMockInitialValues({
        'app_sample_data_initialized_v1': true,
        'forced_clean_transactions_v5': true,
      });
      final provider = CollectionProvider(autoInitialize: false);
      await provider.initialize();
      OrderCatalogService.setCustomProducts([
        product,
        product.copyWith(
          id: 'review-second',
          name: 'Review Second Soap',
          unitsPerCase: 24,
          rate: 4321,
        ),
      ]);
      List<ErpBillLineItem>? loaded;
      double? extra;
      ErpPurchaseAiScanPanel.testMultiFilePickerOverride = () async => [
        (
          bytes: base64Decode(
            'iVBORw0KGgoAAAANSUhEUgAAABQAAAAUCAIAAAAC64paAAAAHUlEQVR4nGP8//8/A7mAiWydo5pHNY9qHtVMFc0AnKADJXYG/XsAAAAASUVORK5CYII=',
          ),
          fileName: 'fena.png',
          mimeType: 'image/png',
        ),
      ];
      late AiExtractedPurchaseItem source;
      PurchaseBillAiService.testMultiExtractor =
          ({required files, preferredFirm}) async {
            final result = PurchaseBillAiService.parseAndMatchStructuredJson(
              rawJsonText: jsonEncode({
                'supplier_name': 'Fena Supplier',
                'bill_number': 'FENA-TEST',
                'bill_date': '2027-01-01',
                'firm_hint': 'Purva Enterprises',
                'grand_total': 2544,
                'additional_discount': 4.8,
                'items': [
                  {
                    'raw_name': 'Review Fena Soap',
                    'cases': 2,
                    'purchase_rate': 1200,
                    'rate_basis': 'per_case',
                    'discount_amount': 240,
                    'gst_percent': 18,
                    'source_columns': {'Rate/CV': '1200', 'Disc ₹': '240'},
                  },
                ],
              }),
              preferredFirm: preferredFirm,
            );
            source = result.items.single;
            return result;
          };
      addTearDown(() {
        provider.dispose();
        OrderCatalogService.setCustomProducts([]);
        SupabaseService.forceTestOffline = null;
        ErpPurchaseAiScanPanel.testMultiFilePickerOverride = null;
        PurchaseBillAiService.testMultiExtractor = null;
      });
      tester.view.physicalSize = const Size(1600, 1100);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final capture = GlobalKey();
      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: provider,
          child: RepaintBoundary(
            key: capture,
            child: MaterialApp(
                  theme: ThemeData(fontFamily: 'PurchasePreview'),
              home: Scaffold(
                body: ErpPurchaseAiScanPanel(
                  defaultFirm: 'Purva Enterprises',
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
                      }) {
                        loaded = items;
                        extra = additionalDiscount;
                      },
                  onSavedToRegister: () {},
                ),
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
      Future<void> openEditor() async {
        final pencil = find.byKey(ValueKey('ai_row_edit_${source.id}'));
        await tester.ensureVisible(pencil);
        await tester.tap(pencil);
        await tester.pumpAndSettle();
      }

      Future<void> select(String key, String option) async {
        await tester.tap(find.byKey(ValueKey(key)));
        await tester.pumpAndSettle();
        await tester.tap(find.text(option).last);
        await tester.pumpAndSettle();
      }

      await openEditor();
      expect(
        find.textContaining('Net purchase / PCS ₹90.0000'),
        findsOneWidget,
      );
      await select('ai_edit_unit', 'CV');
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('ai_edit_quantity')))
            .controller!
            .text,
        '2',
      );
      await select('ai_edit_rate_unit', 'Rate / CV');
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('ai_edit_rate')))
            .controller!
            .text,
        '1200',
      );
      await tester.enterText(
        find.byKey(const ValueKey('ai_edit_quantity')),
        '3',
      );
      await tester.enterText(find.byKey(const ValueKey('ai_edit_rate')), '600');
      await select('ai_edit_discount_unit', '₹');
      await tester.enterText(
        find.byKey(const ValueKey('ai_edit_discount')),
        '180',
      );
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Net purchase / PCS ₹45.0000'),
        findsOneWidget,
      );
      await tester.tap(find.text('Original bill values'));
      await tester.pumpAndSettle();
      expect(find.text('Rate/CV'), findsOneWidget);
      final output = Platform.environment['PURCHASE_REVIEW_SCREENSHOT'];
      if (output != null) {
        await tester.runAsync(() async {
          final b =
              capture.currentContext!.findRenderObject()
                  as RenderRepaintBoundary;
          final image = await b.toImage();
          final data = await image.toByteData(format: ui.ImageByteFormat.png);
          await File(output).writeAsBytes(data!.buffer.asUint8List());
          image.dispose();
        });
      }
      await tester.tap(find.byKey(const ValueKey('ai_edit_apply')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byTooltip('Change SKU'));
      await tester.tap(find.byTooltip('Change SKU'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('ai_picker_create_product')),
        findsOneWidget,
      );
      final pickerSearch = find
          .descendant(
            of: find.byType(AlertDialog),
            matching: find.byType(TextField),
          )
          .first;
      await tester.enterText(pickerSearch, 'Review Second Soap');
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('REVIEW SECOND SOAP').last);
      await tester.pumpAndSettle();
      await openEditor();
      expect(
        find.textContaining('Net purchase / PCS ₹45.0000'),
        findsOneWidget,
      );
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('ai_edit_quantity')))
            .controller!
            .text,
        '36',
      );
      await tester.tap(find.text('Cancel').last);
      await tester.pumpAndSettle();
      await tester.ensureVisible(
        find.byKey(const ValueKey('ai_additional_discount')),
      );
      await tester.enterText(
        find.byKey(const ValueKey('ai_additional_discount')),
        '12.25',
      );
      await tester.pumpAndSettle();
      final load = find.byKey(const ValueKey('ai_purchase_to_manual_btn'));
      await tester.ensureVisible(load);
      await tester.tap(load);
      await tester.pumpAndSettle();
      expect(loaded, hasLength(1));
      final line = loaded!.single;
      expect(line.productId, 'review-second');
      expect(line.totalUnits, 36);
      expect(line.rate, 50);
      expect(line.discountPercent, 10);
      expect(line.taxableAmount, 1620);
      expect(line.gstAmount, closeTo(291.6, 0.00001));
      expect(extra, 12.25);
      expect(provider.purchaseBills, isEmpty);
      expect(tester.takeException(), isNull);
      await tester.enterText(
        find.byKey(const ValueKey('ai_additional_discount')),
        '999999',
      );
      loaded = null;
      await tester.tap(load);
      await tester.pumpAndSettle();
      expect(loaded, isNull);
      expect(
        find.textContaining('Additional discount must be between'),
        findsOneWidget,
      );
    },
  );
}
