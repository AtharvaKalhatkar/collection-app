import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:daily_collection_app/models/erp_billing_models.dart';
import 'package:daily_collection_app/models/user_model.dart';
import 'package:daily_collection_app/providers/auth_provider.dart';
import 'package:daily_collection_app/providers/collection_provider.dart';
import 'package:daily_collection_app/services/order_catalog_service.dart';
import 'package:daily_collection_app/services/purchase_bill_ai_service.dart';
import 'package:daily_collection_app/widgets/add_party_dialog.dart';
import 'package:daily_collection_app/widgets/erp_purchase_ai_scan_panel.dart';
import 'package:daily_collection_app/widgets/erp_purchase_bill_panel.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<({AuthProvider auth, CollectionProvider provider})>
  seedProviders() async {
    final office = UserModel.getInitialUsers().firstWhere(
      (u) => u.isOffice || u.isSuperAdmin,
    );
    SharedPreferences.setMockInitialValues({
      'app_sample_data_initialized_v1': true,
      'app_users_cache_v1': jsonEncode([office.toJson()]),
      'current_logged_in_user_id_v1': office.id,
    });
    OrderCatalogService.setCustomProducts(const []);
    final auth = AuthProvider();
    await auth.initialize();

    final provider = CollectionProvider();
    await provider.initialize();
    provider.setCurrentUser(office);
    return (auth: auth, provider: provider);
  }

  group('Purchase party per-firm isolation & firm selection', () {
    test(
      'CollectionProvider scopes purchase parties, bills, and creditor ledgers strictly per firm',
      () async {
        final seeded = await seedProviders();
        final auth = seeded.auth;
        final provider = seeded.provider;
        addTearDown(provider.dispose);
        addTearDown(auth.dispose);

        await provider.addPurchaseParty(
          name: 'Purva Only Distributor',
          firm: OrderCatalogService.purva,
          gstin: '27AAAAA1111A1Z1',
        );
        await provider.addPurchaseParty(
          name: 'Manas Only Agency',
          firm: OrderCatalogService.manas,
          gstin: '27BBBBB2222B1Z2',
        );
        // Same supplier name under both firms should remain distinct per firm
        await provider.addPurchaseParty(
          name: 'Common Name Traders',
          firm: OrderCatalogService.purva,
          gstin: '27CCCCC3333C1Z3',
        );
        await provider.addPurchaseParty(
          name: 'Common Name Traders',
          firm: OrderCatalogService.manas,
          gstin: '27DDDDD4444D1Z4',
        );

        await provider.addTallyLedger(
          TallyLedgerModel(
            id: 'cred_purva_led',
            name: 'Purva Creditor Ledger',
            firm: OrderCatalogService.purva,
            groupName: TallyLedgerGroups.sundryCreditors,
          ),
        );
        await provider.addTallyLedger(
          TallyLedgerModel(
            id: 'cred_manas_led',
            name: 'Manas Creditor Ledger',
            firm: OrderCatalogService.manas,
            groupName: TallyLedgerGroups.sundryCreditors,
          ),
        );

        await provider.savePurchaseBill(
          PurchaseBillModel(
            id: 'pb_hist_manas',
            billNumber: 'INV-M-1',
            firm: OrderCatalogService.manas,
            supplierName: 'Historical Manas Supplier',
            purchaseDate: DateTime(2026, 12, 10),
            items: const [],
            subtotal: 0,
            totalGst: 0,
            grandTotal: 0,
          ),
        );

        final purvaNames = provider
            .allKnownPurchasePartiesForFirm(OrderCatalogService.purva)
            .map((p) => p.name)
            .toList();
        final manasNames = provider
            .allKnownPurchasePartiesForFirm(OrderCatalogService.manas)
            .map((p) => p.name)
            .toList();

        expect(
          purvaNames,
          containsAll([
            'Purva Only Distributor',
            'Common Name Traders',
            'Purva Creditor Ledger',
          ]),
        );
        expect(purvaNames, isNot(contains('Manas Only Agency')));
        expect(purvaNames, isNot(contains('Manas Creditor Ledger')));
        expect(purvaNames, isNot(contains('Historical Manas Supplier')));

        expect(
          manasNames,
          containsAll([
            'Manas Only Agency',
            'Common Name Traders',
            'Manas Creditor Ledger',
            'Historical Manas Supplier',
          ]),
        );
        expect(manasNames, isNot(contains('Purva Only Distributor')));
        expect(manasNames, isNot(contains('Purva Creditor Ledger')));

        final purvaCommon = provider
            .allKnownPurchasePartiesForFirm(OrderCatalogService.purva)
            .firstWhere((p) => p.name == 'Common Name Traders');
        final manasCommon = provider
            .allKnownPurchasePartiesForFirm(OrderCatalogService.manas)
            .firstWhere((p) => p.name == 'Common Name Traders');
        expect(purvaCommon.gstin, equals('27CCCCC3333C1Z3'));
        expect(manasCommon.gstin, equals('27DDDDD4444D1Z4'));
      },
    );

    testWidgets(
      'AddPartyDialog shows Purva/Manas option for purchase parties and saves selected firm without breaking keyboard focus',
      (tester) async {
        final seeded = await seedProviders();
        final auth = seeded.auth;
        final provider = seeded.provider;
        addTearDown(provider.dispose);
        addTearDown(auth.dispose);

        tester.view.physicalSize = const Size(1280, 820);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: auth),
              ChangeNotifierProvider.value(value: provider),
            ],
            child: MaterialApp(
              home: Builder(
                builder: (ctx) => Scaffold(
                  body: Center(
                    child: ElevatedButton(
                      onPressed: () => AddPartyDialog.show(
                        ctx,
                        initialType: PartyCreationType.purchaseSupplier,
                        initialFirm: OrderCatalogService.purva,
                        allowTypeSwitch: false,
                      ),
                      child: const Text('New Supplier'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('New Supplier'));
        await tester.pumpAndSettle();

        // Purva Enterprises & Manas Sales radio options are visibly present
        final purvaBtn = find.byKey(const ValueKey('add_party_firm_purva_btn'));
        final manasBtn = find.byKey(const ValueKey('add_party_firm_manas_btn'));
        expect(purvaBtn, findsOneWidget);
        expect(manasBtn, findsOneWidget);

        // Switch firm inside dialog from default Purva Enterprises to Manas Sales
        await tester.tap(manasBtn);
        await tester.pumpAndSettle();
        expect(find.textContaining('MANAS SALES'), findsWidgets);

        await tester.enterText(
          find.byKey(const ValueKey('add_party_name_field')),
          'Cadbury Depot Pune',
        );
        // Enter from Name -> alias -> Under still works identically
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        final groupBox = find.byKey(const ValueKey('add_party_group_selector'));
        final groupFocused = tester
            .widgetList<Focus>(
              find.descendant(of: groupBox, matching: find.byType(Focus)),
            )
            .any((f) => f.focusNode?.hasFocus == true);
        expect(groupFocused, isTrue);

        await tester.tap(find.byKey(const ValueKey('add_party_save_btn')));
        await tester.pumpAndSettle();

        final savedParty = provider.purchaseParties
            .where((p) => p.name == 'Cadbury Depot Pune')
            .firstOrNull;
        expect(savedParty, isNotNull);
        expect(savedParty!.firm, equals(OrderCatalogService.manas));

        final savedLedger = provider.tallyLedgers
            .where((l) => l.name == 'Cadbury Depot Pune')
            .firstOrNull;
        expect(savedLedger, isNotNull);
        expect(savedLedger!.firm, equals(OrderCatalogService.manas));
      },
    );

    testWidgets(
      'F9 Purchase and AI Scan strictly filter suppliers by firm, clear stale opposite-firm supplier on switch, and sync firm from + Party',
      (tester) async {
        final seeded = await seedProviders();
        final auth = seeded.auth;
        final provider = seeded.provider;
        addTearDown(provider.dispose);
        addTearDown(auth.dispose);
        addTearDown(() => PurchaseBillAiService.clearSavedItemChoicesForTest());

        await provider.addPurchaseParty(
          name: 'Wipro Purva Factory',
          firm: OrderCatalogService.purva,
          gstin: '27WIPRO1111A1Z1',
        );
        await provider.addPurchaseParty(
          name: 'Dabur Manas Depot',
          firm: OrderCatalogService.manas,
          gstin: '27DABUR2222B1Z2',
        );

        tester.view.physicalSize = const Size(1380, 860);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final firmNotifier = ValueNotifier<String>(OrderCatalogService.purva);
        addTearDown(firmNotifier.dispose);

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: auth),
              ChangeNotifierProvider.value(value: provider),
            ],
            child: MaterialApp(
              home: Scaffold(
                body: ErpPurchaseBillPanel(firmNotifier: firmNotifier),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Focus Party A/c / Supplier under Purva Enterprises
        final supplierFieldFinder = find.byKey(
          const ValueKey('purchase_supplier_field'),
        );
        await tester.tap(supplierFieldFinder);
        await tester.pumpAndSettle();

        // Only Purva supplier appears; Manas supplier does NOT appear
        expect(find.text('Wipro Purva Factory'), findsWidgets);
        expect(find.text('Dabur Manas Depot'), findsNothing);

        // Select Purva supplier cleanly
        await tester.tap(find.text('Wipro Purva Factory').last);
        await tester.pumpAndSettle();
        final supplierCtrl = tester
            .widget<TextField>(supplierFieldFinder)
            .controller!;
        expect(supplierCtrl.text, equals('Wipro Purva Factory'));

        // Switch Billing Firm to Manas Sales
        firmNotifier.value = OrderCatalogService.manas;
        await tester.pumpAndSettle();

        // Opposite-firm stale supplier text is cleared automatically
        expect(supplierCtrl.text, isEmpty);

        // Open supplier list under Manas Sales -> only Manas supplier appears
        await tester.tap(supplierFieldFinder);
        await tester.pumpAndSettle();
        expect(find.text('Dabur Manas Depot'), findsWidgets);
        expect(find.text('Wipro Purva Factory'), findsNothing);

        // Tap + Party while in Manas, choose Purva inside dialog, save -> panel switches firm & selects created party
        await tester.tap(
          find.byKey(const ValueKey('purchase_add_supplier_btn')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('add_party_firm_purva_btn')),
        );
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('add_party_name_field')),
          'Emami Purva Branch',
        );
        await tester.tap(find.byKey(const ValueKey('add_party_save_btn')));
        await tester.pumpAndSettle();

        expect(firmNotifier.value, equals(OrderCatalogService.purva));
        expect(supplierCtrl.text, equals('Emami Purva Branch'));
        expect(
          provider
              .allKnownPurchasePartiesForFirm(OrderCatalogService.purva)
              .any((p) => p.name == 'Emami Purva Branch'),
          isTrue,
        );
        expect(
          provider
              .allKnownPurchasePartiesForFirm(OrderCatalogService.manas)
              .any((p) => p.name == 'Emami Purva Branch'),
          isFalse,
        );

        // Verify AI Scan panel also scopes supplier autocomplete strictly by active firm
        ErpPurchaseAiScanPanel.testFilePickerOverride = () async => (
          bytes: Uint8List.fromList([1, 2, 3, 4]),
          fileName: 'manas_bill.pdf',
          mimeType: 'application/pdf',
        );
        PurchaseBillAiService.testExtractor =
            ({
              required Uint8List bytes,
              required String fileName,
              required String mimeType,
              String? preferredFirm,
            }) async => PurchaseBillAiService.parseAndMatchStructuredJson(
              preferredFirm: preferredFirm,
              rawJsonText: jsonEncode({
                'bill_number': 'AI-MANAS-1',
                'bill_date': '2026-12-10',
                'supplier_name': '',
                'supplier_gstin': '',
                'firm_hint': OrderCatalogService.manas,
                'grand_total': 100.0,
                'items': [
                  {
                    'raw_name': 'Harpic Power Plus',
                    'hsn_code': '3402',
                    'cases': 1,
                    'loose_units': 0,
                    'total_units': 10,
                    'purchase_rate': 10.0,
                    'rate_is_per_case': false,
                    'discount_percent': 0.0,
                    'mrp': 20.0,
                    'gst_percent': 18.0,
                    'line_total': 100.0,
                  },
                ],
              }),
            );
        addTearDown(() {
          ErpPurchaseAiScanPanel.testFilePickerOverride = null;
          PurchaseBillAiService.testExtractor = null;
        });

        final aiFirmNotifier = ValueNotifier<String>(OrderCatalogService.manas);
        addTearDown(aiFirmNotifier.dispose);

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: auth),
              ChangeNotifierProvider.value(value: provider),
            ],
            child: MaterialApp(
              home: Scaffold(
                body: ErpPurchaseAiScanPanel(
                  defaultFirm: OrderCatalogService.manas,
                  firmNotifier: aiFirmNotifier,
                  onSavedToRegister: () {},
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
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const ValueKey('purchase_ai_upload_btn')));
        await tester.pumpAndSettle();

        final aiSupplierFinder = find.widgetWithText(
          TextField,
          'Supplier Party',
        );
        expect(aiSupplierFinder, findsOneWidget);
        await tester.tap(aiSupplierFinder);
        await tester.pumpAndSettle();
        expect(find.text('Dabur Manas Depot'), findsWidgets);
        expect(find.text('Emami Purva Branch'), findsNothing);
        expect(find.text('Wipro Purva Factory'), findsNothing);
      },
    );
  });
}
