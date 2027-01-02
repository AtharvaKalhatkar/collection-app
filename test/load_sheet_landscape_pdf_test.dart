import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:daily_collection_app/models/erp_billing_models.dart';
import 'package:daily_collection_app/models/erp_settings_model.dart';
import 'package:daily_collection_app/services/load_sheet_pdf_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'old saved settings migrate only layout and readability; current choices roundtrip',
    () {
      final old = const ErpLoadSheetSettings(
        landscape: false,
        columnsPerPage: 1,
        fontSize: 8,
        rowsPerColumn: 28,
        combineOutletsInSecondColumn: true,
        showCartoonFormula: false,
        includeBillingSheetByDefault: false,
      ).toJson()..['loadSheetVersion'] = 2;
      final updated = ErpLoadSheetSettings.fromJson(old);
      expect(updated.landscape, isTrue);
      expect(updated.columnsPerPage, 2);
      expect(updated.fontSize, 10.5);
      expect(updated.rowsPerColumn, 28);
      expect(updated.combineOutletsInSecondColumn, isTrue);
      expect(updated.showCartoonFormula, isFalse);
      expect(updated.includeBillingSheetByDefault, isFalse);
      expect(
        ErpLoadSheetSettings.fromJson(updated.toJson()).toJson(),
        updated.toJson(),
      );
    },
  );
  test(
    'v3 settings enable spare-column billing without changing other choices',
    () {
      final previous = const ErpLoadSheetSettings(
        combineOutletsInSecondColumn: false,
        fontSize: 11.5,
        rowsPerColumn: 30,
        showCartoonFormula: false,
      ).toJson()..['loadSheetVersion'] = 3;
      final updated = ErpLoadSheetSettings.fromJson(previous);
      expect(updated.combineOutletsInSecondColumn, isTrue);
      expect(updated.fontSize, 11.5);
      expect(updated.rowsPerColumn, 30);
      expect(updated.showCartoonFormula, isFalse);
    },
  );
  test(
    'short load sheet pairs eight items with eight outlets on one page',
    () async {
      final output = Platform.environment['LOAD_SHEET_PDF_EVIDENCE'];
      final dir = output == null
          ? await Directory.systemTemp.createTemp('loadsheet-fit-')
          : await Directory(output).create(recursive: true);
      try {
        for (final firm in ['Purva Enterprises', 'Manas Sales']) {
          final bills = List.generate(
            8,
            (i) => SalesBillModel(
              id: 'short-$i',
              billNumber: 'P26270715$i',
              firm: firm,
              routeId: 'route',
              routeName: 'Wada Road',
              shopId: 'shop-$i',
              shopName: [
                'Natwarlal & Company',
                'Siddheshwar Super Market',
                'Manoj Trading Company',
                'Momin Provision Stores',
                'C. P. Oswal',
                'Shreekrishna Provision',
                'Pramod Provision Stores',
                'Matoshri Mini Market',
              ][i],
              billDate: DateTime(2027, 1, 2),
              subtotal: 2000 + i.toDouble(),
              totalGst: 0,
              grandTotal: 2000 + i.toDouble(),
              pendingBillId: 'pending-$i',
              items: [
                ErpBillLineItem(
                  productId: 'short-item-$i',
                  productName: 'PRODUCT-$i FENA SOAP 210GM Rs.10 CL60',
                  unitsPerCase: 60,
                  cases: i + 1,
                  units: 3,
                  rate: 10,
                ),
              ],
            ),
          );
          final settings = ErpLoadSheetSettings.fromJson({
            ...const ErpLoadSheetSettings().toJson(),
            'loadSheetVersion': 3,
            'combineOutletsInSecondColumn': false,
          });
          final bytes = await LoadSheetPdfService.generateLoadSheetPdfBytes(
            firmName: firm,
            bills: bills,
            routeLabel: 'Wada Road',
            settingsOverride: settings,
          );
          final path =
              '${dir.path}/${firm.startsWith('Purva') ? 'purva' : 'manas'}-short.pdf';
          await File(path).writeAsBytes(bytes);
          if (Platform.isLinux) {
            final info = await Process.run('pdfinfo', [path]);
            expect(info.exitCode, 0);
            expect(info.stdout, matches(RegExp(r'Pages:\s+1\b')));
            final extracted = await Process.run('pdftotext', [
              '-layout',
              path,
              '-',
            ]);
            for (var i = 0; i < 8; i++) {
              expect(extracted.stdout, contains('PRODUCT-$i'));
              expect(extracted.stdout, contains('P26270715$i'));
            }
            expect(extracted.stdout, contains('16,028.00'));
            final bbox = await Process.run('pdftotext', ['-bbox', path, '-']);
            final x = RegExp(
              r'<word xMin="([\d.]+)"[^>]*>P262707150</word>',
            ).firstMatch(bbox.stdout as String);
            expect(x, isNotNull);
            expect(double.parse(x![1]!), greaterThan(420));
          }
        }
      } finally {
        if (output == null) await dir.delete(recursive: true);
      }
    },
  );
  test(
    'landscape PDF contains every product and quantity across two columns for both firms',
    () async {
      final output = Platform.environment['LOAD_SHEET_PDF_EVIDENCE'];
      final dir = output == null
          ? await Directory.systemTemp.createTemp('loadsheet-layout-')
          : await Directory(output).create(recursive: true);
      try {
        for (final firm in ['Purva Enterprises', 'Manas Sales']) {
          final bill = SalesBillModel(
            id: 'sample',
            billNumber: 'BILL-001',
            firm: firm,
            routeId: 'route',
            routeName: 'Chakan',
            shopId: 'shop',
            shopName: 'Sample General Stores',
            billDate: DateTime(2027, 1, 2),
            subtotal: 12345,
            totalGst: 0,
            grandTotal: 12345,
            pendingBillId: 'pending',
            items: List.generate(
              60,
              (i) => ErpBillLineItem(
                productId: 'layout-$i',
                productName:
                    'ITEM${i.toString().padLeft(3, '0')} ${i % 3 == 0 ? 'FENA DETERGENT POWDER 5KG Rs.545 CL6 EXTRA FRESH' : 'DETTOL ORIGINAL SOAP Rs.40 CL120'}',
                unitsPerCase: 12,
                cases: 2,
                units: 3,
                rate: 10,
              ),
            ),
          );
          final bytes = await LoadSheetPdfService.generateLoadSheetPdfBytes(
            firmName: firm,
            bills: [bill],
            routeLabel: 'Chakan',
            settingsOverride: const ErpLoadSheetSettings(),
          );
          final path =
              '${dir.path}/${firm.startsWith('Purva') ? 'purva' : 'manas'}-loadsheet.pdf';
          await File(path).writeAsBytes(bytes);
          if (Platform.isLinux) {
            final info = await Process.run('pdfinfo', [path]);
            expect(info.exitCode, 0);
            expect(info.stdout, contains('841.89 x 595.276 pts (A4)'));
            final extracted = await Process.run('pdftotext', [
              '-layout',
              path,
              '-',
            ]);
            expect(extracted.exitCode, 0);
            final text = extracted.stdout as String;
            for (var i = 0; i < 60; i++) {
              expect(
                RegExp(
                  'ITEM${i.toString().padLeft(3, '0')}',
                ).allMatches(text).length,
                1,
              );
            }
            expect(text, contains('1,620 PCS'));
            expect(text, contains('12,345.00'));
            final bbox = await Process.run('pdftotext', [
              '-f',
              '1',
              '-l',
              '1',
              '-bbox',
              path,
              '-',
            ]);
            final starts = RegExp(r'<word xMin="([\d.]+)"[^>]*>ITEM')
                .allMatches(bbox.stdout as String)
                .map((m) => double.parse(m[1]!))
                .toList();
            expect(starts.any((x) => x < 400), isTrue);
            expect(starts.any((x) => x > 420), isTrue);
          }
        }
      } finally {
        if (output == null) await dir.delete(recursive: true);
      }
    },
  );
}
