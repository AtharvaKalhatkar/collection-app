import 'package:daily_collection_app/models/erp_billing_models.dart';
import 'package:daily_collection_app/providers/auth_provider.dart';
import 'package:daily_collection_app/providers/collection_provider.dart';
import 'package:daily_collection_app/services/tally_integration_service.dart';
import 'package:daily_collection_app/widgets/erp_sales_invoice_builder.dart';
import 'package:daily_collection_app/widgets/tally_ledger_browser_panel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({});

  testWidgets('route filter limits the outlet ledger list', (tester) async {
    final provider = CollectionProvider(autoInitialize: false);
    addTearDown(provider.dispose);
    await provider.initialize();
    final north = await provider.addRoute(name: 'North Route');
    final south = await provider.addRoute(name: 'South Route');
    await provider.addShop(
      name: 'North Outlet',
      routeId: north.id,
      routeName: north.name,
      mobileNumber: '9822000001',
      address: 'North address',
    );
    await provider.addShop(
      name: 'South Outlet',
      routeId: south.id,
      routeName: south.name,
      mobileNumber: '9822000002',
      address: 'South address',
    );

    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: provider,
        child: const MaterialApp(
          home: Scaffold(body: TallyLedgerBrowserPanel()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byType(DropdownButton<String>).at(1));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sundry Debtors').last);
    await tester.pumpAndSettle();

    final routeFilter = find.byKey(
      const ValueKey('ledger_browser_route_filter'),
    );
    expect(routeFilter, findsOneWidget);
    await tester.tap(routeFilter);
    await tester.pumpAndSettle();
    await tester.tap(find.text('North Route').last);
    await tester.pumpAndSettle();

    expect(find.text('North Outlet'), findsOneWidget);
    expect(find.text('South Outlet'), findsNothing);
  });

  testWidgets(
    'Unlinked Sundry Debtors ledger appears in Sales Billing search, auto-links on bill save, and deleteShop cleans up linked ledger',
    (tester) async {
      final provider = CollectionProvider(autoInitialize: false);
      final auth = AuthProvider();
      addTearDown(provider.dispose);
      addTearDown(auth.dispose);
      await auth.initialize();
      await provider.initialize();

      final route = await provider.addRoute(name: 'Wasuli Phata');
      // Add 45 unrelated Kirana outlets first so old .take(40) would miss ATA Kirana
      for (int i = 0; i < 45; i++) {
        await provider.addShop(
          name: 'Sample Kirana $i',
          routeId: route.id,
          routeName: route.name,
          mobileNumber: '98000000$i',
          address: 'Line $i',
        );
      }

      // Add ATA Kirana directly as an unlinked Sundry Debtors ledger (simulating missing shop)
      await provider.addTallyLedger(
        TallyLedgerModel(
          id: 'tled_ata_test',
          name: 'ATA Kirana',
          alias: '0',
          firm: 'Purva Enterprises',
          groupName: TallyLedgerGroups.sundryDebtors,
          linkedShopId: 'missing_shop_id',
          routeId: route.id,
          routeName: route.name,
          mobileNumber: '1234567890',
          address: 'Bangla Vasti, Wasuli Phata',
        ),
      );

      expect(
        provider.allShops.any((s) => s.name == 'ATA Kirana'),
        isFalse,
      );
      expect(
        provider.allBillingCustomers.any((s) => s.name == 'ATA Kirana'),
        isTrue,
      );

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
          child: const MaterialApp(
            home: Scaffold(body: ErpSalesInvoiceBuilder()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final partyField = find.byKey(const ValueKey('sales_party_autocomplete'));
      expect(partyField, findsOneWidget);
      await tester.tap(partyField);
      await tester.enterText(partyField, 'Bangla Vasti');
      await tester.pumpAndSettle();
      expect(find.text('ATA Kirana'), findsAtLeastNWidgets(1));
      expect(find.textContaining('Bangla Vasti, Wasuli Phata'), findsAtLeastNWidgets(1));

      await tester.enterText(partyField, 'ATA kirana');
      await tester.pumpAndSettle();

      expect(find.text('ATA Kirana'), findsAtLeastNWidgets(1));

      // Saving a bill for that ledger ensures a ShopModel exists and links back cleanly.
      final ataBillingCustomer = provider.allBillingCustomers.firstWhere(
        (s) => s.name == 'ATA Kirana',
      );
      final bill = await provider.createSalesBill(
        SalesBillModel(
          id: 'sb_ata_1',
          billNumber: 'PE-2612-888',
          firm: 'Purva Enterprises',
          routeId: ataBillingCustomer.routeId,
          routeName: ataBillingCustomer.routeName,
          shopId: ataBillingCustomer.id,
          shopName: ataBillingCustomer.name,
          billDate: DateTime(2026, 12, 18),
          items: const [
            ErpBillLineItem(
              productId: 'sku_1',
              productName: 'Test Item',
              unit: 'Pcs',
              unitsPerCase: 1,
              cases: 1,
              rate: 100,
              gstPercent: 5,
            ),
          ],
          subtotal: 100,
          totalGst: 5,
          grandTotal: 105,
          pendingBillId: 'pb_ata_1',
        ),
        deductStock: false,
      );
      expect(provider.allShops.any((s) => s.id == bill.shopId), isTrue);

      // Explicit Tally party override flows cleanly into Tally XML generation.
      await provider.saveEnglishNameOverride(
        sourceName: 'ATA Kirana',
        englishName: 'ATA KIRANA WASULI',
      );
      final overrides = provider.buildSalesTallyPartyNameOverrides([bill]);
      expect(overrides[bill.id], 'ATA KIRANA WASULI');
      final xml = TallyIntegrationService.generateSalesBillsXml(
        bills: [bill],
        companyName: 'Purva Enterprises',
        partyNameOverridesByBillId: overrides,
      );
      expect(xml, contains('<PARTYLEDGERNAME>ATA KIRANA WASULI</PARTYLEDGERNAME>'));

      // Deleting the shop removes its linked Sundry Debtors ledger so no ghost remains.
      await provider.deleteShop(bill.shopId);
      expect(provider.allShops.any((s) => s.id == bill.shopId), isFalse);
      expect(
        provider.tallyLedgers.any((l) => l.linkedShopId == bill.shopId),
        isFalse,
      );
    },
  );
}
