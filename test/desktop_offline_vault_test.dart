import 'dart:convert';
import 'dart:io';

import 'package:daily_collection_app/models/collection_model.dart';
import 'package:daily_collection_app/models/erp_billing_models.dart';
import 'package:daily_collection_app/models/erp_settings_model.dart';
import 'package:daily_collection_app/models/order_model.dart';
import 'package:daily_collection_app/models/pending_bill_model.dart';
import 'package:daily_collection_app/models/purchase_order_model.dart';
import 'package:daily_collection_app/models/route_model.dart';
import 'package:daily_collection_app/models/shop_model.dart';
import 'package:daily_collection_app/models/user_model.dart';
import 'package:daily_collection_app/providers/auth_provider.dart';
import 'package:daily_collection_app/providers/collection_provider.dart';
import 'package:daily_collection_app/screens/office_billing_hub_screen.dart';
import 'package:daily_collection_app/services/desktop_offline_store.dart';
import 'package:daily_collection_app/services/order_catalog_service.dart';
import 'package:daily_collection_app/services/supabase_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempVaultDir;

  setUp(() async {
    OrderCatalogService.setCustomProducts(const []);
    OrderCatalogService.setHiddenProductIds(const []);
    SupabaseService.forceTestOffline = true;
    tempVaultDir = await Directory.systemTemp.createTemp('purva_vault_test_');
    final store = desktopOfflineStore;
    store.resetForTesting();
    store.testVaultDirectoryPathOverride = tempVaultDir.path;
    store.testLegacyPrefsFilePathOverride = null;
    SharedPreferences.setMockInitialValues({});
  });

  tearDown(() async {
    SupabaseService.forceTestOffline = null;
    final store = desktopOfflineStore;
    store.resetForTesting();
    store.testVaultDirectoryPathOverride = null;
    store.testLegacyPrefsFilePathOverride = null;
    if (await tempVaultDir.exists()) {
      await tempVaultDir.delete(recursive: true);
    }
  });

  test(
    'DesktopOfflineStore persists all ERP entities & outboxes offline and recovers from vault and .bak',
    () async {
      final p1 = CollectionProvider(autoInitialize: false);
      await p1.initialize();
      addTearDown(p1.dispose);

      final route = await p1.addRoute(name: 'Chakan Route');
      final shop = await p1.addShop(
        name: 'Shree Sai Kirana',
        routeId: route.id,
        routeName: route.name,
        mobileNumber: '9822001122',
        address: 'Main Market Yard',
      );
      await p1.addCustomProduct(
        const CatalogProduct(
          id: 'cust_offline_sku_1',
          name: 'Offline Test Soap 100g',
          category: 'Personal Care',
          company: 'Wipro',
          firm: 'Purva Enterprises',
          rate: 32.5,
          mrp: 40.0,
          gstPercent: 5.0,
          unitsPerCase: 24,
          stock: 100,
        ),
      );

      final sb = SalesBillModel(
        id: 'sb_off_1',
        billNumber: 'PE-2612-777',
        firm: 'Purva Enterprises',
        routeId: route.id,
        routeName: route.name,
        shopId: shop.id,
        shopName: shop.name,
        billDate: DateTime(2026, 12, 17),
        items: const [
          ErpBillLineItem(
            productId: 'cust_offline_sku_1',
            productName: 'Offline Test Soap 100g',
            unit: 'Pcs',
            unitsPerCase: 24,
            cases: 2,
            rate: 32.5,
            gstPercent: 5.0,
          ),
        ],
        subtotal: 1560.0,
        totalGst: 78.0,
        grandTotal: 1638.0,
        pendingBillId: 'pb_off_1',
      );
      await p1.createSalesBill(sb);

      final pb = PurchaseBillModel(
        id: 'pbill_off_1',
        billNumber: 'PUR-901',
        firm: 'Purva Enterprises',
        supplierName: 'Wipro Consumer Supplier',
        purchaseDate: DateTime(2026, 12, 17),
        items: const [
          ErpBillLineItem(
            productId: 'cust_offline_sku_1',
            productName: 'Offline Test Soap 100g',
            unit: 'Pcs',
            unitsPerCase: 24,
            cases: 1,
            rate: 28.0,
            gstPercent: 5.0,
          ),
        ],
        subtotal: 672.0,
        totalGst: 33.6,
        grandTotal: 706.0,
      );
      await p1.savePurchaseBill(pb);

      await p1.addCreditNote(
        partyId: shop.id,
        partyName: shop.name,
        referencePendingBillId: sb.pendingBillId,
        referenceBillNumber: sb.billNumber,
        items: const [],
        subtotal: 100.0,
        totalGst: 5.0,
        roundOff: 0.0,
        grandTotal: 105.0,
      );
      await p1.savePurchaseOrder(
        firm: 'Purva Enterprises',
        poDate: DateTime(2026, 12, 17),
        items: const [
          PurchaseOrderItem(
            productId: 'cust_offline_sku_1',
            productName: 'Offline Test Soap 100g',
            orderCases: 5,
            unitsPerCase: 24,
            rate: 28.0,
          ),
        ],
      );
      await p1.setPoThreshold('Purva Enterprises|cust_offline_sku_1|', 10);
      await p1.updateErpSettings(
        ErpSettings.defaults.copyWith(
          print: ErpSettings.defaults.print.copyWith(
            declarationText: 'Offline persisted declaration',
          ),
        ),
      );
      await p1.flushDesktopOfflineVaultNow();

      final vaultFile = File('${tempVaultDir.path}/purva_erp_vault.json');
      expect(vaultFile.existsSync(), isTrue);

      // Trigger a second atomic flush so purva_erp_vault.json.bak is created.
      await p1.addCollection(
        CollectionModel(
          id: 'col_off_1',
          businessName: 'Purva Enterprises',
          shopId: shop.id,
          shopName: shop.name,
          routeId: route.id,
          routeName: route.name,
          billNumber: sb.billNumber,
          billAmount: 1638.0,
          collectedAmount: 500.0,
          paymentMode: PaymentMode.cash,
          collectedAt: DateTime(2026, 12, 17),
        ),
      );
      await p1.flushDesktopOfflineVaultNow();
      final bakFile = File('${tempVaultDir.path}/purva_erp_vault.json.bak');
      expect(bakFile.existsSync(), isTrue);

      // Simulate wiped/reset SharedPreferences (fresh app launch recovering from disk vault).
      SharedPreferences.setMockInitialValues({});
      desktopOfflineStore.resetForTesting();
      desktopOfflineStore.testVaultDirectoryPathOverride = tempVaultDir.path;

      final p2 = CollectionProvider(autoInitialize: false);
      await p2.initialize();
      addTearDown(p2.dispose);

      expect(p2.routes.map((r) => r.name), ['Chakan Route']);
      expect(p2.allShops.map((s) => s.name), ['Shree Sai Kirana']);
      expect(p2.salesBills.map((b) => b.billNumber), ['PE-2612-777']);
      expect(p2.purchaseBills.map((b) => b.billNumber), ['PUR-901']);
      expect(p2.creditNotes.length, 1);
      expect(p2.purchaseOrders.length, 1);
      expect(p2.collections.length, 1);
      expect(
        p2.poThresholds['Purva Enterprises|cust_offline_sku_1|'],
        10,
      );
      expect(
        p2.erpSettings.print.declarationText,
        'Offline persisted declaration',
      );
      expect(p2.hasPendingCloudWrites, isTrue);

      // Now corrupt the primary vault file and verify automatic .bak fallback recovery.
      await vaultFile.writeAsString('{broken_json_after_power_cut');
      SharedPreferences.setMockInitialValues({});
      desktopOfflineStore.resetForTesting();
      desktopOfflineStore.testVaultDirectoryPathOverride = tempVaultDir.path;

      final p3 = CollectionProvider(autoInitialize: false);
      await p3.initialize();
      addTearDown(p3.dispose);
      expect(p3.salesBills.map((b) => b.billNumber), ['PE-2612-777']);
      expect(p3.purchaseBills.map((b) => b.billNumber), ['PUR-901']);
    },
  );

  test(
    'DesktopOfflineStore migrates legacy com.distributor shared_preferences.json automatically',
    () async {
      final legacyFile = File('${tempVaultDir.path}/legacy_shared_prefs.json');
      await legacyFile.writeAsString(
        jsonEncode({
          'flutter.app_sample_data_initialized_v1': true,
          'flutter.app_routes_v1': [
            jsonEncode(RouteModel(id: 'r_leg', name: 'Rajgurunagar', priority: 1).toJson()),
          ],
          'flutter.app_shops_v1': [
            jsonEncode(
              ShopModel(
                id: 's_leg',
                name: 'Legacy Outlet',
                routeId: 'r_leg',
                routeName: 'Rajgurunagar',
                mobileNumber: '9900112233',
                address: 'Main Road',
              ).toJson(),
            ),
          ],
          'flutter.app_pending_bills_v1': [
            jsonEncode(
              PendingBillModel(
                id: 'pb_leg',
                businessName: 'Purva Enterprises',
                shopId: 's_leg',
                shopName: 'Legacy Outlet',
                routeId: 'r_leg',
                routeName: 'Rajgurunagar',
                billNumber: 'OLD-101',
                totalAmount: 950.0,
                invoiceDate: DateTime(2026, 12, 10),
                deliveryDate: DateTime(2026, 12, 10),
                status: 'pending',
              ).toJson(),
            ),
          ],
        }),
      );
      desktopOfflineStore.testLegacyPrefsFilePathOverride = legacyFile.path;

      final p = CollectionProvider(autoInitialize: false);
      await p.initialize();
      addTearDown(p.dispose);

      expect(p.routes.map((r) => r.name), ['Rajgurunagar']);
      expect(p.allShops.map((s) => s.name), ['Legacy Outlet']);
      expect(p.allPendingBills.map((b) => b.billNumber), ['OLD-101']);
      expect(
        File('${tempVaultDir.path}/purva_erp_vault.json').existsSync(),
        isTrue,
      );
    },
  );

  test(
    'Portable JSON backup export and restore reloads all offline data in live provider',
    () async {
      final p1 = CollectionProvider(autoInitialize: false);
      await p1.initialize();
      addTearDown(p1.dispose);

      final route = await p1.addRoute(name: 'Manchar');
      await p1.addShop(
        name: 'Ganesh Stores',
        routeId: route.id,
        routeName: route.name,
        mobileNumber: '9881002200',
        address: 'Main Bazaar',
      );
      final bytes = await p1.buildOfflineDatabaseBackupBytes();

      // Switch to fresh device/storage state
      SharedPreferences.setMockInitialValues({});
      final freshVault = await tempVaultDir.createTemp('fresh_');
      desktopOfflineStore.resetForTesting();
      desktopOfflineStore.testVaultDirectoryPathOverride = freshVault.path;

      final p2 = CollectionProvider(autoInitialize: false);
      await p2.initialize();
      addTearDown(p2.dispose);
      expect(p2.allShops, isEmpty);

      p2.setCurrentUser(UserModel.getInitialUsers().firstWhere((u) => u.isSuperAdmin));
      final summary = await p2.restoreOfflineDatabaseBackup(bytes);
      expect(summary.restoredKeys, greaterThan(0));
      expect(p2.routes.map((r) => r.name), ['Manchar']);
      expect(p2.allShops.map((s) => s.name), ['Ganesh Stores']);
    },
  );

  testWidgets(
    'OfficeBillingHubScreen shows Saved Offline status chip and opens OfflineStorageBackupDialog without overflow',
    (tester) async {
      // Widget tests run in FakeAsync: disable real OS disk mirroring during frames.
      desktopOfflineStore.resetForTesting();
      desktopOfflineStore.testVaultDirectoryPathOverride = null;
      final office = UserModel.getInitialUsers().firstWhere((u) => u.isOffice);
      SharedPreferences.setMockInitialValues({
        'app_sample_data_initialized_v1': true,
        'app_users_cache_v1': jsonEncode([office.toJson()]),
        'current_logged_in_user_id_v1': office.id,
      });
      final auth = AuthProvider();
      final collection = CollectionProvider(autoInitialize: false);
      await auth.initialize();
      await collection.initialize();
      addTearDown(auth.dispose);
      addTearDown(collection.dispose);

      tester.view.physicalSize = const Size(1280, 820);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: auth),
            ChangeNotifierProvider.value(value: collection),
          ],
          child: const MaterialApp(
            home: OfficeBillingHubScreen(isEmbedded: true),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final statusChip = find.byKey(const ValueKey('erp_offline_status_chip'));
      expect(statusChip, findsOneWidget);

      await tester.tap(statusChip);
      await tester.pumpAndSettle();

      expect(find.text('Offline Storage & PC Backup'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('offline_save_backup_btn')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('offline_restore_backup_btn')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('offline_flush_vault_btn')),
        findsOneWidget,
      );
    },
  );

  test(
    'DesktopOfflineStore auto-archives bills by Year/Month/InvoiceNo and writes Tally-style Daily/Snapshot backups including custom folder',
    () async {
      final p1 = CollectionProvider(autoInitialize: false);
      await p1.initialize();
      addTearDown(p1.dispose);

      final route = await p1.addRoute(name: 'Rajgurunagar');
      final shop = await p1.addShop(
        name: 'Mahalaxmi Stores',
        routeId: route.id,
        routeName: route.name,
        mobileNumber: '9822334455',
        address: 'Main Road',
      );
      await p1.addCustomProduct(
        const CatalogProduct(
          id: 'arch_sku_1',
          name: 'Dabur Honey 100g',
          category: 'Honey',
          company: 'Dabur',
          firm: 'Purva Enterprises',
          rate: 55.0,
          mrp: 65.0,
          gstPercent: 5.0,
          unitsPerCase: 12,
          stock: 120,
        ),
      );

      final salesBill = SalesBillModel(
        id: 'sb_arch_1',
        billNumber: 'PE/26-27/045',
        firm: 'Purva Enterprises',
        routeId: route.id,
        routeName: route.name,
        shopId: shop.id,
        shopName: shop.name,
        billDate: DateTime(2026, 12, 18),
        items: const [
          ErpBillLineItem(
            productId: 'arch_sku_1',
            productName: 'Dabur Honey 100g',
            unit: 'Pcs',
            unitsPerCase: 12,
            cases: 1,
            rate: 55.0,
            gstPercent: 5.0,
          ),
        ],
        subtotal: 660.0,
        totalGst: 33.0,
        grandTotal: 693.0,
        pendingBillId: 'pb_arch_1',
      );
      await p1.createSalesBill(salesBill);

      final purchaseBill = PurchaseBillModel(
        id: 'pb_arch_1',
        billNumber: 'SUP-2026-19',
        firm: 'Purva Enterprises',
        supplierName: 'Dabur India Ltd',
        purchaseDate: DateTime(2026, 11, 25),
        items: const [
          ErpBillLineItem(
            productId: 'arch_sku_1',
            productName: 'Dabur Honey 100g',
            unit: 'Pcs',
            unitsPerCase: 12,
            cases: 2,
            rate: 48.0,
            gstPercent: 5.0,
          ),
        ],
        subtotal: 1152.0,
        totalGst: 57.6,
        grandTotal: 1209.6,
      );
      await p1.savePurchaseBill(purchaseBill);

      // Default archive root is tempVaultDir in test mode.
      final salesJson = File(
        '${tempVaultDir.path}/Bills/2026/12-December/PE_26-27_045 - Purva.json',
      );
      final salesPdf = File(
        '${tempVaultDir.path}/Bills/2026/12-December/PE_26-27_045 - Purva.pdf',
      );
      final purchaseJson = File(
        '${tempVaultDir.path}/Purchases/2026/11-November/SUP-2026-19 - Purva.json',
      );
      final purchasePdf = File(
        '${tempVaultDir.path}/Purchases/2026/11-November/SUP-2026-19 - Purva.pdf',
      );
      expect(await salesJson.exists(), isTrue);
      expect(await salesPdf.exists(), isTrue);
      expect(await salesPdf.length(), greaterThan(500));
      expect(await purchaseJson.exists(), isTrue);
      expect(await purchasePdf.exists(), isTrue);
      expect(await purchasePdf.length(), greaterThan(500));

      final latestBackup = File(
        '${tempVaultDir.path}/Backups/PurvaERP_LatestBackup.json',
      );
      expect(await latestBackup.exists(), isTrue);
      final dailyDir = Directory('${tempVaultDir.path}/Backups/Daily');
      expect(await dailyDir.exists(), isTrue);
      expect(
        dailyDir.listSync().whereType<File>().where(
          (f) => f.path.endsWith('.json'),
        ),
        isNotEmpty,
      );

      // Verify custom Tally-style backup folder gets populated immediately.
      final customBackupDir = await tempVaultDir.createTemp('custom_tally_');
      await p1.setDesktopCustomBackupDirectoryPath(customBackupDir.path);

      expect(p1.desktopBackupRootDirectoryPath, customBackupDir.path);
      expect(
        await File(
          '${customBackupDir.path}/Bills/2026/12-December/PE_26-27_045 - Purva.pdf',
        ).exists(),
        isTrue,
      );
      expect(
        await File(
          '${customBackupDir.path}/Backups/PurvaERP_LatestBackup.json',
        ).exists(),
        isTrue,
      );
      final snapsDir = Directory('${customBackupDir.path}/Backups/Snapshots');
      expect(await snapsDir.exists(), isTrue);
      expect(
        snapsDir.listSync().whereType<File>().where(
          (f) => f.path.endsWith('.json'),
        ),
        isNotEmpty,
      );
    },
  );
}
