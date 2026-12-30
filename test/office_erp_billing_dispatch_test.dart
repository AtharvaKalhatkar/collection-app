import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:excel/excel.dart' as xl;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xml/xml.dart' as xml;

import 'package:daily_collection_app/data/purva_catalog_data.dart';
import 'package:daily_collection_app/models/collection_model.dart';
import 'package:daily_collection_app/models/erp_billing_models.dart';
import 'package:daily_collection_app/models/location_timeline_entry.dart';
import 'package:daily_collection_app/models/order_model.dart';
import 'package:daily_collection_app/models/pending_bill_model.dart';
import 'package:daily_collection_app/models/purchase_order_model.dart';
import 'package:daily_collection_app/models/route_model.dart';
import 'package:daily_collection_app/models/shop_model.dart';
import 'package:daily_collection_app/models/user_model.dart';
import 'package:daily_collection_app/providers/auth_provider.dart';
import 'package:daily_collection_app/providers/collection_provider.dart';
import 'package:daily_collection_app/screens/collections_list_screen.dart';
import 'package:daily_collection_app/screens/driver_dashboard_screen.dart';
import 'package:daily_collection_app/screens/home_dashboard_screen.dart';
import 'package:daily_collection_app/screens/main_navigation_shell.dart';
import 'package:daily_collection_app/screens/office_billing_hub_screen.dart';
import 'package:daily_collection_app/screens/order_dashboard_screen.dart';
import 'package:daily_collection_app/screens/outlet_order_booking_screen.dart';
import 'package:daily_collection_app/screens/pending_bills_list_screen.dart';
import 'package:daily_collection_app/screens/routes_shops_screen.dart';
import 'package:daily_collection_app/services/auth_service.dart';
import 'package:daily_collection_app/services/bill_ocr_service.dart';
import 'package:daily_collection_app/services/erp_display_scale_service.dart';
import 'package:daily_collection_app/services/order_catalog_service.dart';
import 'package:daily_collection_app/services/purchase_bill_ai_service.dart';
import 'package:daily_collection_app/services/purchase_bill_ocr_parser.dart';
import 'package:daily_collection_app/services/supabase_service.dart';
import 'package:daily_collection_app/utils/image_compress_helper.dart';
import 'package:daily_collection_app/utils/marathi_search_helper.dart';
import 'package:daily_collection_app/utils/pdf_devanagari_renderer.dart';
import 'package:daily_collection_app/services/sales_invoice_pdf_service.dart';
import 'package:daily_collection_app/services/storage_service.dart';
import 'package:daily_collection_app/services/tally_integration_service.dart';
import 'package:daily_collection_app/utils/currency_formatter.dart';
import 'package:daily_collection_app/utils/firm_details.dart';
import 'package:daily_collection_app/utils/timeline_segment_builder.dart';
import 'package:daily_collection_app/widgets/add_party_dialog.dart';
import 'package:daily_collection_app/widgets/add_product_dialog.dart';
import 'package:daily_collection_app/widgets/erp_catalog_browser_pane.dart';
import 'package:daily_collection_app/widgets/erp_purchase_ai_scan_panel.dart';
import 'package:daily_collection_app/widgets/erp_sales_invoice_builder.dart';
import 'package:daily_collection_app/widgets/payment_qr_dialog.dart';
import 'package:daily_collection_app/widgets/tally_voucher_widgets.dart';
import 'package:image/image.dart' as img;

/// Test fixture: the old Manas Dabur Amla product with its pack variants.
/// The shipped Manas catalog is now one flat SKU per Tally stock item, so
/// variant-flow tests seed this product as a custom Manas item instead.
CatalogProduct _legacyAmlaProduct() => CatalogProduct(
  id: 'manas_dabur_dabur_amla_hair_oil',
  name: 'Dabur Amla Hair Oil QA',
  category: 'Hair Care',
  subcategory: 'Hair Oils',
  company: 'Dabur',
  firm: OrderCatalogService.manas,
  packing: '₹10 • 30ML (432/CS)',
  mrp: 10.0,
  rate: 5.61,
  purchaseRate: 5.61,
  gstPercent: 5.0,
  hsnCode: '33059011',
  unitsPerCase: 432,
  stock: 100.0,
  variants: const [
    ProductPackVariant(
      label: '₹10 • 30ML (432/CS)',
      unitsPerCase: 432,
      rate: 5.61,
      purchaseRate: 5.61,
      mrp: 10.0,
      gstPercent: 5.0,
      hsnCode: '33059011',
      stock: 100.0,
    ),
    ProductPackVariant(
      label: '₹20 • 45ML (216/CS)',
      unitsPerCase: 216,
      rate: 12.03,
      purchaseRate: 12.03,
      mrp: 20.0,
      gstPercent: 18.0,
      hsnCode: '33059011',
      stock: 100.0,
    ),
    ProductPackVariant(
      label: '₹35 • 100ML (96/CS)',
      unitsPerCase: 96,
      rate: 26.85,
      purchaseRate: 26.85,
      mrp: 35.0,
      gstPercent: 18.0,
      hsnCode: '33059011',
      stock: 100.0,
    ),
    ProductPackVariant(
      label: '₹65 • 200ML (48/CS)',
      unitsPerCase: 48,
      rate: 51.15,
      purchaseRate: 51.15,
      mrp: 65.0,
      gstPercent: 18.0,
      hsnCode: '33059011',
      stock: 100.0,
    ),
    ProductPackVariant(
      label: '₹92 • 180ML New (48/CS)',
      unitsPerCase: 48,
      rate: 71.42,
      purchaseRate: 71.42,
      mrp: 92.0,
      gstPercent: 18.0,
      hsnCode: '33059011',
      stock: 100.0,
    ),
  ],
);

Future<void> _seedLegacyAmla(CollectionProvider provider) =>
    provider.addCustomProduct(_legacyAmlaProduct());

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<void> switchErpFirm(WidgetTester tester, String firm) async {
    await tester.tap(find.byKey(const ValueKey('erp_active_firm_dropdown')));
    await tester.pumpAndSettle();
    await tester.tap(find.text(firm).last);
    await tester.pumpAndSettle();
  }

  tearDown(() {
    OrderCatalogService.setCustomProducts(const []);
    OrderCatalogService.setReservedOrderStock(const []);
    OrderCatalogService.setTaxonomyOverrides();
  });

  test(
    '25 + 2 sales scheme bills free units at zero and deducts their stock',
    () async {
      expect(FreeQuantityScheme.freeUnitsFor('25 + 2', 50), 4);
      expect(FreeQuantityScheme.maxPaidUnitsForStock('25 + 2', 26), 24);
      expect(FreeQuantityScheme.maxPaidUnitsForStock('25 + 2', 27), 25);
      expect(FreeQuantityScheme.freeUnitsFor('5%', 25), 0);

      SharedPreferences.setMockInitialValues({
        'app_sample_data_initialized_v1': true,
      });
      final provider = CollectionProvider();
      await provider.initialize();
      addTearDown(provider.dispose);

      const productId = 'scheme_free_stock_test';
      OrderCatalogService.addCustomProduct(
        const CatalogProduct(
          id: productId,
          name: 'Wipro Bulb Scheme Test',
          category: 'Lighting',
          company: 'Wipro',
          firm: OrderCatalogService.purva,
          rate: 10,
          stock: 27,
          unitsPerCase: 1,
          scheme: '25 + 2',
        ),
      );
      final paidLine = ErpBillLineItem(
        productId: productId,
        productName: 'Wipro Bulb Scheme Test',
        company: 'Wipro',
        category: 'Lighting',
        packing: 'Pcs',
        unit: 'Pcs',
        unitsPerCase: 1,
        units: 25,
        rate: 10,
        schemeOffer: '25 + 2',
      );
      final billItems = FreeQuantityScheme.expandLineItem(paidLine);

      expect(billItems, hasLength(2));
      expect(billItems.first.totalUnits, 25);
      expect(billItems.last.totalUnits, 2);
      expect(billItems.last.isSchemeFree, isTrue);
      expect(billItems.last.rate, 0);
      expect(billItems.last.gstPercent, 0);
      expect(
        ErpBillLineItem.fromJson(billItems.last.toJson()).isSchemeFree,
        isTrue,
      );

      final bill = await provider.createSalesBill(
        SalesBillModel(
          id: 'sb_scheme_free_test',
          billNumber: 'SCHEME-FREE-001',
          firm: OrderCatalogService.purva,
          routeId: 'route-scheme-test',
          routeName: 'Scheme Test',
          shopId: 'shop-scheme-test',
          shopName: 'Scheme Test Outlet',
          billDate: DateTime(2026, 6, 1),
          items: billItems,
          subtotal: 250,
          totalGst: 0,
          grandTotal: 250,
          pendingBillId: 'pb_scheme_free_test',
        ),
      );

      expect(bill.totalUnits, 27);
      expect(OrderCatalogService.getLiveStock(productId), 0);
      final pdf = await SalesInvoicePdfService.generateSalesInvoicePdfBytes(
        bill,
      );
      expect(pdf.take(4).toList(), [37, 80, 68, 70]);
    },
  );

  group('Office Laptop ERP: Purchase, Stock Allocation & Billing Conversion', () {
    test(
      'Purchase Bill adds stock + updates rates across Dabur pack variants, and edits adjust net delta',
      () async {
        SharedPreferences.setMockInitialValues({
          'app_sample_data_initialized_v1': true,
        });
        final provider = CollectionProvider();
        await provider.initialize();
        await _seedLegacyAmla(provider);
        addTearDown(provider.dispose);

        // Start variant stock at 0 to verify Purchase Inward addition accurately
        await provider.adjustProductVariantStock(
          productId: 'manas_dabur_dabur_amla_hair_oil',
          variantLabel: '₹10 • 30ML (432/CS)',
          newStockUnits: 0.0,
        );
        expect(
          OrderCatalogService.getLiveStock(
            'manas_dabur_dabur_amla_hair_oil',
            variantLabel: '₹10 • 30ML (432/CS)',
          ),
          equals(0.0),
        );

        final purchase = PurchaseBillModel(
          id: 'pur_test_1',
          billNumber: 'INV-PUR-001',
          firm: OrderCatalogService.manas,
          supplierName: 'Dabur India Ltd',
          purchaseDate: DateTime(2026, 11, 13),
          items: const [
            ErpBillLineItem(
              productId: 'manas_dabur_dabur_amla_hair_oil',
              productName: 'Dabur Amla Hair Oil',
              variantLabel: '₹10 • 30ML (432/CS)',
              company: 'Dabur',
              category: 'Hair Care',
              subcategory: 'Hair Oils',
              packing: '₹10 • 30ML (432/CS)',
              unit: 'Pcs',
              unitsPerCase: 432,
              cases: 1,
              units: 18, // 432 + 18 = 450 units
              mrp: 35.0,
              rate: 22.0,
              gstPercent: 18.0,
            ),
          ],
          subtotal: 450 * 22.0,
          totalGst: 450 * 22.0 * 0.18,
          grandTotal: 450 * 22.0 * 1.18,
        );

        await provider.savePurchaseBill(
          purchase,
          saleRateOverridesByItemKey: {
            'manas_dabur_dabur_amla_hair_oil__₹10 • 30ML (432/CS)': 28.0,
          },
        );

        expect(provider.purchaseBills.length, 1);
        expect(
          OrderCatalogService.getLiveStock(
            'manas_dabur_dabur_amla_hair_oil',
            variantLabel: '₹10 • 30ML (432/CS)',
          ),
          equals(450.0),
        );
        final pricing = OrderCatalogService.getLivePricing(
          'manas_dabur_dabur_amla_hair_oil',
          variantLabel: '₹10 • 30ML (432/CS)',
        );
        expect(pricing.purchaseRate, equals(22.0));
        expect(pricing.rate, equals(28.0));
        expect(pricing.mrp, equals(35.0));
        expect(pricing.gstPercent, equals(18.0));

        // Edit same Purchase Bill from 450 -> 500 units: delta must be +50 (total 500, NOT 950)
        await provider.savePurchaseBill(
          purchase.copyWith(
            items: const [
              ErpBillLineItem(
                productId: 'manas_dabur_dabur_amla_hair_oil',
                productName: 'Dabur Amla Hair Oil',
                variantLabel: '₹10 • 30ML (432/CS)',
                company: 'Dabur',
                category: 'Hair Care',
                subcategory: 'Hair Oils',
                packing: '₹10 • 30ML (432/CS)',
                unit: 'Pcs',
                unitsPerCase: 432,
                cases: 1,
                units: 68, // 500 units
                mrp: 35.0,
                rate: 22.0,
                gstPercent: 18.0,
              ),
            ],
          ),
        );
        expect(
          OrderCatalogService.getLiveStock(
            'manas_dabur_dabur_amla_hair_oil',
            variantLabel: '₹10 • 30ML (432/CS)',
          ),
          equals(500.0),
        );

        // Delete & reverse stock -> returns cleanly to 0
        await provider.deletePurchaseBill('pur_test_1', reverseStock: true);
        expect(provider.purchaseBills, isEmpty);
        expect(
          OrderCatalogService.getLiveStock(
            'manas_dabur_dabur_amla_hair_oil',
            variantLabel: '₹10 • 30ML (432/CS)',
          ),
          equals(0.0),
        );
      },
    );

    test(
      'Remove Zeros + 1000 vs 1200 Shortage Allocation + Batch Bill Conversion + GST PDF generation',
      () async {
        SharedPreferences.setMockInitialValues({
          'app_sample_data_initialized_v1': true,
        });
        final provider = CollectionProvider();
        await provider.initialize();
        await _seedLegacyAmla(provider);
        addTearDown(provider.dispose);

        // Stock: 180ML has 1000 units @ Rs.50 GST 12%; 30ML has 0 stock
        await provider.adjustProductVariantStock(
          productId: 'manas_dabur_dabur_amla_hair_oil',
          variantLabel: '₹10 • 30ML (432/CS)',
          newStockUnits: 0,
        );
        await provider.adjustProductVariantStock(
          productId: 'manas_dabur_dabur_amla_hair_oil',
          variantLabel: '₹92 • 180ML New (48/CS)',
          newStockUnits: 1000,
          saleRate: 50.0,
          mrp: 65.0,
          gstPercent: 12.0,
        );

        final ordA = SalesOrderModel(
          id: 'ord_A',
          orderNumber: 'ORD-A',
          firm: OrderCatalogService.manas,
          routeId: 'r1',
          routeName: 'Chakan',
          shopId: 'sA',
          shopName: 'Shop Alpha',
          shopMobile: '9999900001',
          salesmanName: 'Akash',
          orderDate: DateTime(2026, 11, 13),
          items: [
            OrderItem(
              productId: 'manas_dabur_dabur_amla_hair_oil',
              productName: 'Dabur Amla Hair Oil (₹92 • 180ML New (48/CS))',
              company: 'Dabur',
              category: 'Hair Care',
              subcategory: 'Hair Oils',
              packing: '₹92 • 180ML New (48/CS)',
              rate: 50,
              quantity: 500,
              cases: 10,
              units: 20,
              unitsPerCase: 48,
              variantLabel: '₹92 • 180ML New (48/CS)',
            ),
            OrderItem(
              productId: 'manas_dabur_dabur_amla_hair_oil',
              productName: 'Dabur Amla Hair Oil (₹10 • 30ML (432/CS))',
              company: 'Dabur',
              category: 'Hair Care',
              subcategory: 'Hair Oils',
              packing: '₹10 • 30ML (432/CS)',
              rate: 28,
              quantity: 10,
              cases: 0,
              units: 10,
              unitsPerCase: 432,
              variantLabel: '₹10 • 30ML (432/CS)', // 0 stock!
            ),
          ],
          totalAmount: 25280,
          totalQuantity: 510,
        );
        final ordB = SalesOrderModel(
          id: 'ord_B',
          orderNumber: 'ORD-B',
          firm: OrderCatalogService.manas,
          routeId: 'r1',
          routeName: 'Chakan',
          shopId: 'sB',
          shopName: 'Shop Beta',
          shopMobile: '9999900002',
          salesmanName: 'Akash',
          orderDate: DateTime(2026, 11, 13),
          items: [
            OrderItem(
              productId: 'manas_dabur_dabur_amla_hair_oil',
              productName: 'Dabur Amla Hair Oil (₹92 • 180ML New (48/CS))',
              company: 'Dabur',
              category: 'Hair Care',
              subcategory: 'Hair Oils',
              packing: '₹92 • 180ML New (48/CS)',
              rate: 50,
              quantity: 400,
              cases: 8,
              units: 16,
              unitsPerCase: 48,
              variantLabel: '₹92 • 180ML New (48/CS)',
            ),
          ],
          totalAmount: 20000,
          totalQuantity: 400,
        );
        final ordC = SalesOrderModel(
          id: 'ord_C',
          orderNumber: 'ORD-C',
          firm: OrderCatalogService.manas,
          routeId: 'r1',
          routeName: 'Chakan',
          shopId: 'sC',
          shopName: 'Shop Gamma',
          shopMobile: '9999900003',
          salesmanName: 'Akash',
          orderDate: DateTime(2026, 11, 13),
          items: [
            OrderItem(
              productId: 'manas_dabur_dabur_amla_hair_oil',
              productName: 'Dabur Amla Hair Oil (₹92 • 180ML New (48/CS))',
              company: 'Dabur',
              category: 'Hair Care',
              subcategory: 'Hair Oils',
              packing: '₹92 • 180ML New (48/CS)',
              rate: 50,
              quantity: 300,
              cases: 6,
              units: 12,
              unitsPerCase: 48,
              variantLabel: '₹92 • 180ML New (48/CS)',
            ),
          ],
          totalAmount: 15000,
          totalQuantity: 300,
        );

        await provider.addSalesOrder(ordA);
        await provider.addSalesOrder(ordB);
        await provider.addSalesOrder(ordC);

        // 1. Remove Zeros strips the out-of-stock 30ML item from ordA
        final removedCount = await provider.removeZeroStockItemsFromOrders([
          'ord_A',
          'ord_B',
          'ord_C',
        ]);
        expect(removedCount, equals(1));
        final updatedOrdA = provider.salesOrders.firstWhere(
          (o) => o.id == 'ord_A',
        );
        expect(updatedOrdA.items.length, equals(1));
        expect(
          updatedOrdA.items.first.variantLabel,
          equals('₹92 • 180ML New (48/CS)'),
        );

        // 2. Allocate 1000 stock across 1200 demand -> 400 / 350 / 250
        final createdBills = await provider.convertOrdersBatchToBills(
          orders: [
            provider.salesOrders.firstWhere((o) => o.id == 'ord_A'),
            ordB,
            ordC,
          ],
          allocatedUnitsByOrderAndItemKey: {
            'ord_A': {
              'manas_dabur_dabur_amla_hair_oil__₹92 • 180ML New (48/CS)': 400,
            },
            'ord_B': {
              'manas_dabur_dabur_amla_hair_oil__₹92 • 180ML New (48/CS)': 350,
            },
            'ord_C': {
              'manas_dabur_dabur_amla_hair_oil__₹92 • 180ML New (48/CS)': 250,
            },
          },
        );

        expect(createdBills.length, equals(3));
        expect(provider.salesBills.length, equals(3));
        expect(provider.allPendingBills.length, equals(3));
        // Source orders marked Billed
        for (final id in ['ord_A', 'ord_B', 'ord_C']) {
          expect(
            provider.salesOrders.firstWhere((o) => o.id == id).status,
            equals('Billed'),
          );
        }
        // Total stock 1000 deducted cleanly to 0
        expect(
          OrderCatalogService.getLiveStock(
            'manas_dabur_dabur_amla_hair_oil',
            variantLabel: '₹92 • 180ML New (48/CS)',
          ),
          equals(0.0),
        );
        // Shop A invoice: 400 * 50 = 20000 taxable + 12% GST = 22400
        final billA = createdBills.firstWhere((b) => b.shopId == 'sA');
        expect(billA.subtotal, closeTo(20000.0, 0.01));
        expect(billA.totalGst, closeTo(2400.0, 0.01));
        expect(billA.grandTotal, closeTo(22400.0, 0.01));

        // Verify GST Invoice PDF bytes generate offline cleanly
        final pdfBytes =
            await SalesInvoicePdfService.generateSalesInvoicePdfBytes(billA);
        expect(pdfBytes.length, greaterThan(500));
        expect(utf8.decode(pdfBytes.sublist(0, 4)), equals('%PDF'));
      },
    );

    test(
      'AuthService filters out ERP document prefixes pbill_, sbill_, disp_',
      () async {
        final office = UserModel(
          id: 'user_office_1',
          phone: '7620995547',
          name: 'Office Staff 1',
          role: UserRole.office,
          password: 'pass',
        );
        final fakeErpDoc = UserModel(
          id: 'pbill_123',
          phone: 'PUR-001',
          name: 'Dabur India',
          role: UserRole.salesman,
          password: '{}',
        );
        final fakeDispDoc = UserModel(
          id: 'disp_pb_1',
          phone: 'user1',
          name: 'Shop 1',
          role: UserRole.salesman,
          password: '{}',
        );
        final leakedCreditNoteRow = <String, dynamic>{
          'id': 'cnote_cn_1',
          'name': 'सतिश प्रोव्हिजन स्टोअर्स',
          'role': 'credit_note',
          'phone': 'CN-001',
          'password': '{"id":"cn_1","partyName":"सतिश प्रोव्हिजन स्टोअर्स"}',
          'isActive': true,
        };
        final leakedDebitNoteRow = <String, dynamic>{
          'id': 'dnote_dn_1',
          'name': 'Supplier Agency',
          'role': 'debit_note',
          'phone': 'DN-001',
          'password': '{"id":"dn_1"}',
          'isActive': true,
        };
        final leakedUnknownRoleRow = <String, dynamic>{
          'id': 'legacy_doc_99',
          'name': 'Other Party Store',
          'role': 'credit_note',
          'phone': '9999999999',
          'password': '{"foo":"bar"}',
          'isActive': true,
        };

        SharedPreferences.setMockInitialValues({
          'app_users_cache_v1': jsonEncode([
            office.toJson(),
            fakeErpDoc.toJson(),
            fakeDispDoc.toJson(),
            leakedCreditNoteRow,
            leakedDebitNoteRow,
            leakedUnknownRoleRow,
          ]),
        });

        final loaded = await AuthService().loadUsers();
        expect(loaded.length, equals(1));
        expect(loaded.first.id, equals('user_office_1'));
        expect(SupabaseService.isStaffUserMap(leakedCreditNoteRow), isFalse);
        expect(SupabaseService.isStaffUserMap(leakedDebitNoteRow), isFalse);
        expect(SupabaseService.isStaffUserMap(leakedUnknownRoleRow), isFalse);
        expect(SupabaseService.isStaffUserMap(office.toJson()), isTrue);
      },
    );
  });

  group('Delivery Dispatch & Driver Strict Ticked-Bills + Paid/Pending Flow', () {
    testWidgets(
      'Driver ONLY sees ticked dispatched bills & outlets on screen and can mark Paid vs Pending',
      (tester) async {
        final route = RouteModel(id: 'r_chakan', name: 'Chakan');
        final shopA = ShopModel(
          id: 's_ticked',
          name: 'Omkar Super Market',
          address: 'Chakan Chowk',
          mobileNumber: '9800000001',
          routeId: route.id,
          routeName: route.name,
          latitude: 18.7565,
          longitude: 73.8550,
        );
        final shopB = ShopModel(
          id: 's_unticked',
          name: 'Unassigned Unticked Store',
          address: 'Far End',
          mobileNumber: '9800000002',
          routeId: route.id,
          routeName: route.name,
          latitude: 18.7600,
          longitude: 73.8600,
        );
        final billTicked = PendingBillModel(
          id: 'pb_tick_1',
          businessName: OrderCatalogService.purva,
          routeId: route.id,
          routeName: route.name,
          shopId: shopA.id,
          shopName: shopA.name,
          invoiceDate: DateTime(2026, 11, 13),
          deliveryDate: DateTime(2026, 11, 13),
          billNumber: 'PE-1301',
          totalAmount: 1500,
        );
        final billUnticked = PendingBillModel(
          id: 'pb_untick_2',
          businessName: OrderCatalogService.purva,
          routeId: route.id,
          routeName: route.name,
          shopId: shopB.id,
          shopName: shopB.name,
          invoiceDate: DateTime(2026, 11, 13),
          deliveryDate: DateTime(2026, 11, 13),
          billNumber: 'PE-1302',
          totalAmount: 2500,
        );
        // Even though route IS assigned, Driver strictly sees ONLY ticked/dispatched bills!
        final driver = UserModel(
          id: 'user_driver_user1',
          phone: 'user1',
          name: 'Driver',
          role: UserRole.driver,
          password: 'p',
          assignedRouteIds: [route.id],
        );

        SharedPreferences.setMockInitialValues({
          'app_sample_data_initialized_v1': true,
          'app_users_cache_v1': jsonEncode([driver.toJson()]),
          'current_logged_in_user_id_v1': driver.id,
          'app_routes_v1': [jsonEncode(route.toJson())],
          'app_shops_v1': [
            jsonEncode(shopA.toJson()),
            jsonEncode(shopB.toJson()),
          ],
          'app_pending_bills_v1': [
            jsonEncode(billTicked.toJson()),
            jsonEncode(billUnticked.toJson()),
          ],
        });

        final auth = AuthProvider();
        final collection = CollectionProvider();
        await auth.initialize();
        await collection.initialize();
        addTearDown(collection.dispose);
        collection.setCurrentUser(driver);

        // Dispatch ONLY billTicked to driver
        await collection.dispatchBillsToDriver(
          bills: [billTicked],
          driver: driver,
          dispatchDate: DateTime(2026, 11, 13),
        );

        expect(
          collection.getDispatchedBillsForDriver(driver).map((b) => b.id),
          equals(['pb_tick_1']),
        );
        expect(
          collection.getDispatchedShopsForDriver(driver).map((s) => s.id),
          equals(['s_ticked']),
        );

        // Verify Trip Sheet PDF generates cleanly for ticked bills
        final tripPdf =
            await SalesInvoicePdfService.generateDriverTripSheetPdfBytes(
              driverName: driver.plainName,
              dispatchDate: DateTime(2026, 11, 13),
              bills: [billTicked],
              shops: [shopA],
            );
        expect(utf8.decode(tripPdf.sublist(0, 4)), equals('%PDF'));

        tester.view.physicalSize = const Size(412, 892);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: auth),
              ChangeNotifierProvider.value(value: collection),
            ],
            child: const MaterialApp(home: DriverDashboardScreen()),
          ),
        );
        await tester.pumpAndSettle();

        // Only ticked Shop A bill appears; unticked Shop B is hidden!
        expect(find.text('Omkar Super Market'), findsOneWidget);
        expect(find.text('Unassigned Unticked Store'), findsNothing);
        expect(find.text('Paid'), findsOneWidget);
        expect(find.text('Pending'), findsOneWidget);

        // Tap Pending -> Confirm -> bill remains in pending_bills for Collection, dispatch completed
        await tester.tap(find.text('Pending'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Mark Pending for Collection'));
        await tester.pumpAndSettle();

        expect(
          collection.allPendingBills
              .firstWhere((b) => b.id == 'pb_tick_1')
              .isPaid,
          isFalse,
        );
        expect(
          collection.getDispatchForBill('pb_tick_1')?.status,
          equals('delivered_pending'),
        );
        expect(collection.getDispatchedBillsForDriver(driver), isEmpty);
      },
    );

    testWidgets(
      'Office Staff opens directly into Laptop Billing ERP inside desktop NavigationRail without overflow',
      (tester) async {
        final office = UserModel.getInitialUsers().firstWhere(
          (u) => u.isOffice,
        );
        final route = RouteModel(id: 'r1', name: 'Chakan');
        final shop = ShopModel(
          id: 's1',
          name: 'Omkar Mart',
          address: 'Chakan',
          mobileNumber: '9822001122',
          routeId: route.id,
          routeName: route.name,
        );

        SharedPreferences.setMockInitialValues({
          'app_sample_data_initialized_v1': true,
          'app_users_cache_v1': jsonEncode([office.toJson()]),
          'current_logged_in_user_id_v1': office.id,
          'app_routes_v1': [jsonEncode(route.toJson())],
          'app_shops_v1': [jsonEncode(shop.toJson())],
        });

        final auth = AuthProvider();
        final collection = CollectionProvider();
        await auth.initialize();
        await collection.initialize();
        addTearDown(collection.dispose);
        collection.setCurrentUser(office);

        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: auth),
              ChangeNotifierProvider.value(value: collection),
            ],
            child: const MaterialApp(home: MainNavigationShell()),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(NavigationRail), findsOneWidget);
        expect(find.byType(OfficeBillingHubScreen), findsOneWidget);
        expect(find.text('Accounting & Billing ERP'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('erp_active_firm_dropdown')),
          findsOneWidget,
        );
        expect(find.text('Purchase (0)'), findsOneWidget);
        expect(find.text('Delivery Dispatch (0 Active)'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('outlet_language_toggle_button')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'Office Laptop ERP Tabs render Sales (Order->Bill & Manual Catalog), Purchase (Manual & Import), & Dispatch on 1280x800',
      (tester) async {
        final office = UserModel.getInitialUsers().firstWhere(
          (u) => u.isOffice,
        );
        final driver = UserModel.getInitialUsers().firstWhere(
          (u) => u.isDriver,
        );
        final route = RouteModel(id: 'r1', name: 'Chakan');
        final shop = ShopModel(
          id: 's1',
          name: 'Omkar Mart',
          address: 'Chakan',
          mobileNumber: '9822001122',
          routeId: route.id,
          routeName: route.name,
        );
        final bill = PendingBillModel(
          id: 'pb_disp_1',
          businessName: OrderCatalogService.manas,
          routeId: route.id,
          routeName: route.name,
          shopId: shop.id,
          shopName: shop.name,
          invoiceDate: DateTime.now(),
          deliveryDate: DateTime.now(),
          billNumber: 'MS-2611-001',
          totalAmount: 1200,
          status: 'awaiting_delivery',
        );
        final order = SalesOrderModel(
          id: 'ord_erp_ui',
          orderNumber: 'ORD-ERP-1',
          firm: OrderCatalogService.manas,
          routeId: route.id,
          routeName: route.name,
          shopId: shop.id,
          shopName: shop.name,
          shopMobile: shop.mobileNumber,
          salesmanName: 'Akash',
          orderDate: DateTime.now(),
          items: [
            OrderItem(
              productId: 'manas_dabur_dabur_amla_hair_oil',
              productName: 'Dabur Amla Hair Oil (₹92 • 180ML New (48/CS))',
              company: 'Dabur',
              category: 'Hair Care',
              subcategory: 'Hair Oils',
              packing: '₹92 • 180ML New (48/CS)',
              rate: 50,
              quantity: 48,
              cases: 1,
              units: 0,
              unitsPerCase: 48,
              variantLabel: '₹92 • 180ML New (48/CS)',
            ),
          ],
          totalAmount: 1800,
          totalQuantity: 36,
        );

        SharedPreferences.setMockInitialValues({
          'app_sample_data_initialized_v1': true,
          'app_users_cache_v1': jsonEncode([office.toJson(), driver.toJson()]),
          'current_logged_in_user_id_v1': office.id,
          'app_routes_v1': [jsonEncode(route.toJson())],
          'app_shops_v1': [jsonEncode(shop.toJson())],
          'app_pending_bills_v1': [jsonEncode(bill.toJson())],
          'app_sales_orders_v1': [jsonEncode(order.toJson())],
        });

        final auth = AuthProvider();
        final collection = CollectionProvider();
        await auth.initialize();
        await collection.initialize();
        addTearDown(collection.dispose);
        collection.setCurrentUser(office);

        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: auth),
              ChangeNotifierProvider.value(value: collection),
            ],
            child: const MaterialApp(home: OfficeBillingHubScreen()),
          ),
        );
        await tester.pumpAndSettle();
        await switchErpFirm(tester, OrderCatalogService.manas);

        // Tab 0: Sales Billing -> Order -> Bill (no per-row Convert Order to Bill; top select-then-convert button)
        expect(find.text('Convert Order to Bill'), findsNothing);
        expect(
          find.byKey(const ValueKey('order_to_bill_select_all_checkbox')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('order_to_bill_convert_selected_btn')),
          findsOneWidget,
        );

        // Switch Sales inner mode to Manual Sales Bill -> docked Product Catalog & List of Stock Items removed; Alt+S opens complete Stock List with single search bar!
        await tester.tap(find.text('Manual Sales Bill').last);
        await tester.pumpAndSettle();
        expect(find.byType(ErpCatalogBrowserPane), findsNothing);
        expect(find.text('List of Stock Items'), findsNothing);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyS);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('alt_s_stock_search_field')),
          findsOneWidget,
        );
        await tester.enterText(
          find.byKey(const ValueKey('alt_s_stock_search_field')),
          'Fena Detergent Powder',
        );
        await tester.pumpAndSettle();
        expect(find.textContaining('Fena Detergent Powder'), findsWidgets);
        await tester.enterText(
          find.byKey(const ValueKey('alt_s_stock_search_field')),
          'Dabur Amla Hair Oil',
        );
        await tester.pumpAndSettle();
        expect(find.textContaining('Dabur Amla Hair Oil'), findsWidgets);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();

        // Tab 1: Purchase (Manual & Import Excel) — also clean without docked catalog/stock list
        await tester.tap(find.text('Purchase (0)'));
        await tester.pumpAndSettle();
        expect(find.text('Purchase Invoice Entry (Manual)'), findsOneWidget);
        expect(find.byType(ErpCatalogBrowserPane), findsNothing);
        expect(find.text('List of Stock Items'), findsNothing);
        await tester.tap(find.text('Import Excel'));
        await tester.pumpAndSettle();
        expect(
          find.text('Bulk Import Purchase Register (.xlsx)'),
          findsOneWidget,
        );

        // Tab 2: Delivery Dispatch (1 Ready) -> tick & Assign -> Assigned Popup opens
        await tester.tap(find.text('Delivery Dispatch (1 Ready)'));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('dispatch_assign_btn')),
          findsOneWidget,
        );
        expect(find.text('Assign'), findsOneWidget);
        expect(find.text('Omkar Mart'), findsOneWidget);

        await tester.tap(find.text('Omkar Mart'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('dispatch_assign_btn')));
        await tester.pumpAndSettle();

        // Popup window automatically shows assigned bills per driver & allows deleting back to Assign queue
        expect(find.text('Assigned Delivery Bills'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('assigned_vehicle_filter_dropdown')),
          findsOneWidget,
        );
        await tester.tap(
          find.byKey(const ValueKey('assigned_vehicle_filter_dropdown')),
        );
        await tester.pumpAndSettle();
        expect(find.textContaining('All Vehicles'), findsWidgets);
        expect(find.textContaining('MH 14'), findsWidgets);
        await tester.tap(find.textContaining('MH 14').last);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('popup_unassign_dispatch_pb_disp_1')),
          findsOneWidget,
        );
        expect(
          collection.getDispatchedBillsForDriver(driver).map((b) => b.id),
          equals(['pb_disp_1']),
        );

        // Delete inside popup -> asks second confirmation, then returns bill to Unassigned queue
        await tester.tap(
          find.byKey(const ValueKey('popup_unassign_dispatch_pb_disp_1')),
        );
        await tester.pumpAndSettle();
        expect(find.text('Remove from Driver?'), findsOneWidget);
        expect(
          collection.getDispatchedBillsForDriver(driver).map((b) => b.id),
          equals(['pb_disp_1']),
        );
        await tester.tap(find.byKey(const ValueKey('confirm_delete_ok_btn')));
        await tester.pumpAndSettle();
        expect(collection.getDispatchedBillsForDriver(driver), isEmpty);
        await tester.tap(find.text('Done'));
        await tester.pumpAndSettle();
        expect(find.text('Omkar Mart'), findsOneWidget);

        // Re-assign so final dispatched expectation stands
        await tester.tap(find.text('Omkar Mart'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('dispatch_assign_btn')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Done'));
        await tester.pumpAndSettle();

        expect(
          collection.getDispatchedBillsForDriver(driver).map((b) => b.id),
          equals(['pb_disp_1']),
        );
      },
    );

    test(
      'Real Purchase-with-2026.xlsx parses 14 vouchers / 350 rows / 133 new SKUs & posts batch stock',
      () async {
        final sampleFile = File(
          '/home/aathu/Documents/Purva Enterprises/resource/Purchase-with-2026.xlsx',
        );
        expect(sampleFile.existsSync(), isTrue);

        SharedPreferences.setMockInitialValues({
          'app_sample_data_initialized_v1': true,
        });
        final provider = CollectionProvider();
        await provider.initialize();
        addTearDown(provider.dispose);

        final parsed = TallyIntegrationService.parsePurchaseBillsFromExcel(
          bytes: sampleFile.readAsBytesSync(),
          defaultFirm: OrderCatalogService.purva,
        );

        expect(parsed.success, isTrue, reason: parsed.message);
        expect(parsed.bills.length, equals(14));
        expect(parsed.totalRowsParsed, equals(350));
        expect(parsed.newCreatedSkus, equals(133));

        final imported = await provider.importPurchaseVouchersBatch(
          bills: parsed.bills,
          newCatalogProducts: parsed.newProducts,
          defaultSaleMarkupPercent: 10.0,
        );

        expect(imported.length, equals(14));
        expect(provider.purchaseBills.length, equals(14));
        final companies = OrderCatalogService.getCompanies();
        expect(companies, containsAll(['Suhana', 'Dabur']));
        // Verify stock posted on a known imported SKU
        final suhanaSku = parsed.newProducts.first;
        expect(OrderCatalogService.getLiveStock(suhanaSku.id), greaterThan(0));
      },
    );

    testWidgets(
      'Zero-rupee Sales Bill stays Dispatch-ready and appears in Delivery Dispatch tab',
      (tester) async {
        final office = UserModel.getInitialUsers().firstWhere(
          (u) => u.isOffice,
        );
        final route = RouteModel(id: 'r1', name: 'चाकण');
        final shop = ShopModel(
          id: 's1',
          name: 'तुषार प्रोव्हिजन स्टोअर्स',
          address: 'चाकण',
          mobileNumber: '9921976285',
          routeId: route.id,
          routeName: route.name,
        );

        SharedPreferences.setMockInitialValues({
          'app_sample_data_initialized_v1': true,
          'app_users_cache_v1': jsonEncode([office.toJson()]),
          'current_logged_in_user_id_v1': office.id,
          'app_routes_v1': [jsonEncode(route.toJson())],
          'app_shops_v1': [jsonEncode(shop.toJson())],
        });

        final auth = AuthProvider();
        final provider = CollectionProvider();
        await auth.initialize();
        await provider.initialize();
        addTearDown(provider.dispose);
        provider.setCurrentUser(office);

        await provider.createSalesBill(
          SalesBillModel(
            id: 'sb_zero_1',
            billNumber: 'MS-2611-001',
            firm: OrderCatalogService.manas,
            routeId: route.id,
            routeName: route.name,
            shopId: shop.id,
            shopName: shop.name,
            billDate: DateTime.now(),
            items: const [
              ErpBillLineItem(
                productId: 'manas_dabur_dabur_amla_hair_oil',
                productName: 'Dabur Amla Hair Oil',
                variantLabel: '₹10 • 30ML (432/CS)',
                unitsPerCase: 432,
                cases: 1,
                rate: 0.0,
              ),
            ],
            subtotal: 0.0,
            totalGst: 0.0,
            grandTotal: 0.0,
            pendingBillId: 'pb_zero_1',
          ),
          deductStock: false,
        );

        final linkedPending = provider.allPendingBills.firstWhere(
          (b) => b.id == 'pb_zero_1',
        );
        expect(linkedPending.isPaid, isFalse);

        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: auth),
              ChangeNotifierProvider.value(value: provider),
            ],
            child: const MaterialApp(home: OfficeBillingHubScreen()),
          ),
        );
        await tester.pumpAndSettle();
        await switchErpFirm(tester, OrderCatalogService.manas);

        expect(find.text('Delivery Dispatch (1 Ready)'), findsOneWidget);
        await tester.tap(find.text('Delivery Dispatch (1 Ready)'));
        await tester.pumpAndSettle();
        expect(find.text('Tushar Provision Stores'), findsOneWidget);
        expect(find.textContaining('Route: Chakan'), findsOneWidget);
        expect(find.textContaining('Bill #MS-2611-001'), findsOneWidget);
      },
    );

    testWidgets(
      'Corner EN/MR toggle converts ONLY Marathi outlet names to English across RoutesShopsScreen',
      (tester) async {
        final office = UserModel.getInitialUsers().firstWhere(
          (u) => u.isOffice,
        );
        final route = RouteModel(id: 'r_chakan', name: 'चाकण');
        final shops = [
          ShopModel(
            id: 's_1',
            name: 'तुषार प्रोव्हिजन स्टोअर्स',
            address: 'मार्केट यार्ड चाकण',
            mobileNumber: '9921976285',
            routeId: route.id,
            routeName: route.name,
          ),
          ShopModel(
            id: 's_2',
            name: 'राहुल प्रोव्हिजन स्टोअर्स',
            address: 'मार्केट यार्ड चाकण',
            mobileNumber: '8975780504',
            routeId: route.id,
            routeName: route.name,
          ),
          ShopModel(
            id: 's_3',
            name: 'निलेश सुपर मार्केट',
            address: 'मार्केट यार्ड चाकण',
            mobileNumber: '9822533499',
            routeId: route.id,
            routeName: route.name,
          ),
          ShopModel(
            id: 's_4',
            name: 'हरी ओम ट्रेडर्स',
            address: 'चाकण',
            mobileNumber: '9921089092',
            routeId: route.id,
            routeName: route.name,
          ),
          ShopModel(
            id: 's_5',
            name: 'जावेद किराणा स्टोअर्स',
            address: 'राक्षेवाडी रोड चाकण',
            mobileNumber: '9665787881',
            routeId: route.id,
            routeName: route.name,
          ),
        ];

        SharedPreferences.setMockInitialValues({
          'app_sample_data_initialized_v1': true,
          'app_users_cache_v1': jsonEncode([office.toJson()]),
          'current_logged_in_user_id_v1': office.id,
          'app_routes_v1': [jsonEncode(route.toJson())],
          'app_shops_v1': shops.map((s) => jsonEncode(s.toJson())).toList(),
        });

        final auth = AuthProvider();
        final provider = CollectionProvider();
        await auth.initialize();
        await provider.initialize();
        addTearDown(provider.dispose);
        provider.setCurrentUser(office);

        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: auth),
              ChangeNotifierProvider.value(value: provider),
            ],
            child: const MaterialApp(home: RoutesShopsScreen()),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('तुषार प्रोव्हिजन स्टोअर्स'), findsOneWidget);
        await tester.tap(
          find.byKey(const ValueKey('outlet_language_toggle_button')),
        );
        await tester.pumpAndSettle();

        expect(find.text('Tushar Provision Stores'), findsOneWidget);
        expect(find.text('Rahul Provision Stores'), findsOneWidget);
        expect(find.text('Nilesh Super Market'), findsOneWidget);
        expect(find.text('Hari Om Traders'), findsOneWidget);
        expect(find.text('Javed Kirana Stores'), findsOneWidget);
        // Route & address stay in original Marathi while outlet names convert cleanly
        expect(find.text('मार्केट यार्ड चाकण'), findsWidgets);
        // Underlying model stays untouched in DB
        expect(
          provider.allShops.first.name,
          equals('तुषार प्रोव्हिजन स्टोअर्स'),
        );

        // Toggle back to Marathi
        await tester.tap(
          find.byKey(const ValueKey('outlet_language_toggle_button')),
        );
        await tester.pumpAndSettle();
        expect(find.text('तुषार प्रोव्हिजन स्टोअर्स'), findsOneWidget);
      },
    );

    testWidgets(
      'Undelivered Sales Bills stay out of Pending Bills / Collection until Driver marks Pending, and cancellation restores stock without deleting history',
      (tester) async {
        final office = UserModel.getInitialUsers().firstWhere(
          (u) => u.isOffice,
        );
        final driver = UserModel.getInitialUsers().firstWhere(
          (u) => u.isDriver,
        );
        final route = RouteModel(id: 'r_chakan', name: 'चाकण');
        final shop = ShopModel(
          id: 's_rahul',
          name: 'राहुल प्रोव्हिजन स्टोअर्स',
          address: 'चाकण',
          mobileNumber: '8975780504',
          routeId: route.id,
          routeName: route.name,
        );

        SharedPreferences.setMockInitialValues({
          'app_sample_data_initialized_v1': true,
          'app_users_cache_v1': jsonEncode([office.toJson(), driver.toJson()]),
          'current_logged_in_user_id_v1': office.id,
          'app_routes_v1': [jsonEncode(route.toJson())],
          'app_shops_v1': [jsonEncode(shop.toJson())],
        });

        final auth = AuthProvider();
        final provider = CollectionProvider();
        await auth.initialize();
        await _seedLegacyAmla(provider);
        await provider.initialize();
        addTearDown(provider.dispose);
        provider.setCurrentUser(office);

        // Seed 0 stock -> Purchase inward 50 units -> Sales Bill 20 units -> delete restores stock
        await provider.adjustProductVariantStock(
          productId: 'manas_dabur_dabur_amla_hair_oil',
          variantLabel: '₹10 • 30ML (432/CS)',
          newStockUnits: 0.0,
        );
        await provider.savePurchaseBill(
          PurchaseBillModel(
            id: 'pur_gate_1',
            billNumber: 'PUR-GATE-1',
            firm: OrderCatalogService.manas,
            supplierName: 'Dabur',
            purchaseDate: DateTime.now(),
            items: const [
              ErpBillLineItem(
                productId: 'manas_dabur_dabur_amla_hair_oil',
                productName: 'Dabur Amla Hair Oil',
                variantLabel: '₹10 • 30ML (432/CS)',
                unitsPerCase: 432,
                units: 50,
                rate: 25.0,
              ),
            ],
            subtotal: 1250,
            totalGst: 0,
            grandTotal: 1250,
          ),
        );

        // Create Sales Bill (MS-GATE-001 for ₹1000) -> status starts as awaiting_delivery
        final sb = await provider.createSalesBill(
          SalesBillModel(
            id: 'sb_gate_1',
            billNumber: 'MS-GATE-001',
            firm: OrderCatalogService.manas,
            routeId: route.id,
            routeName: route.name,
            shopId: shop.id,
            shopName: shop.name,
            billDate: DateTime.now(),
            items: const [
              ErpBillLineItem(
                productId: 'manas_dabur_dabur_amla_hair_oil',
                productName: 'Dabur Amla Hair Oil',
                variantLabel: '₹10 • 30ML (432/CS)',
                unitsPerCase: 432,
                units: 20,
                rate: 50.0,
              ),
            ],
            subtotal: 1000,
            totalGst: 0,
            grandTotal: 1000,
            pendingBillId: 'pb_sb_gate_1',
          ),
        );
        expect(
          OrderCatalogService.getLiveStock(
            'manas_dabur_dabur_amla_hair_oil',
            variantLabel: '₹10 • 30ML (432/CS)',
          ),
          equals(30.0),
        );

        // Before delivery: NOT in collection getters or PendingBillsListScreen!
        expect(provider.pendingBills, isEmpty);
        expect(provider.getTotalBalanceForShop(shop.id), equals(0.0));
        expect(
          provider.getPendingBalanceForBusiness(OrderCatalogService.manas),
          equals(0.0),
        );
        expect(provider.getAllBillSummaries(), isEmpty);

        // Visible in Dispatch (allPendingBills)
        expect(
          provider.allPendingBills.map((b) => b.billNumber),
          equals(['MS-GATE-001']),
        );

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: auth),
              ChangeNotifierProvider.value(value: provider),
            ],
            child: const MaterialApp(
              home: PendingBillsListScreen(initialFirm: 'Manas Sales'),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.textContaining('MS-GATE-001'), findsNothing);

        // Assign to Driver & Driver clicks PENDING -> NOW promotes into Collection!
        final dispatchBill = provider.allPendingBills.first;
        await provider.dispatchBillsToDriver(
          bills: [dispatchBill],
          driver: driver,
        );
        await provider.markDeliveryPending(bill: dispatchBill, driver: driver);
        await tester.pumpAndSettle();

        expect(
          provider.pendingBills.map((b) => b.billNumber),
          equals(['MS-GATE-001']),
        );
        expect(provider.getTotalBalanceForShop(shop.id), equals(1000.0));
        expect(
          provider.getAllBillSummaries().map((b) => b.billNumber),
          equals(['MS-GATE-001']),
        );
        expect(find.textContaining('MS-GATE-001'), findsOneWidget);

        // Cancellation restores stock, keeps the invoice number/history, and does not restore twice.
        expect(
          await provider.cancelSalesBill(sb.id),
          SalesCancellationResult.cancelled,
        );
        expect(
          OrderCatalogService.getLiveStock(
            'manas_dabur_dabur_amla_hair_oil',
            variantLabel: '₹10 • 30ML (432/CS)',
          ),
          equals(50.0),
        );
        expect(provider.pendingBills, isEmpty);
        expect(provider.allPendingBills, isEmpty);
        expect(provider.salesBills.single.status, equals('Cancelled'));
        expect(provider.salesBills.single.billNumber, equals('MS-GATE-001'));
        expect(
          await provider.cancelSalesBill(sb.id),
          SalesCancellationResult.alreadyCancelled,
        );
        expect(
          OrderCatalogService.getLiveStock(
            'manas_dabur_dabur_amla_hair_oil',
            variantLabel: '₹10 • 30ML (432/CS)',
          ),
          equals(50.0),
        );

        final paidBill = await provider.createSalesBill(
          SalesBillModel(
            id: 'sb_payment_guard',
            billNumber: 'MS-PAYMENT-GUARD',
            firm: OrderCatalogService.manas,
            routeId: route.id,
            routeName: route.name,
            shopId: shop.id,
            shopName: shop.name,
            billDate: DateTime.now(),
            items: const [
              ErpBillLineItem(
                productId: 'manas_dabur_dabur_amla_hair_oil',
                productName: 'Dabur Amla Hair Oil',
                variantLabel: '₹10 • 30ML (432/CS)',
                unitsPerCase: 432,
                units: 5,
                rate: 10.0,
              ),
            ],
            subtotal: 50.0,
            totalGst: 0.0,
            grandTotal: 50.0,
            pendingBillId: 'pb_payment_guard',
          ),
        );
        final paidPending = provider.allPendingBills.singleWhere(
          (bill) => bill.id == paidBill.pendingBillId,
        );
        await provider.recordCollectionForPendingBill(
          pendingBill: paidPending,
          collectedAmount: 5.0,
          paymentMode: PaymentMode.cash,
          collectionDate: DateTime.now(),
        );
        expect(
          await provider.cancelSalesBill(paidBill.id),
          SalesCancellationResult.paymentReceived,
        );
        expect(
          provider.salesBills
              .singleWhere((bill) => bill.id == paidBill.id)
              .status,
          equals('Billed'),
        );
        expect(
          OrderCatalogService.getLiveStock(
            'manas_dabur_dabur_amla_hair_oil',
            variantLabel: '₹10 • 30ML (432/CS)',
          ),
          equals(45.0),
        );
      },
    );

    testWidgets(
      'Sales & Purchase Registers show Edit, Cancel, and Date Filters, and updateSalesBill adjusts net stock',
      (tester) async {
        final office = UserModel.getInitialUsers().firstWhere(
          (u) => u.isOffice,
        );
        final route = RouteModel(id: 'r1', name: 'चाकण');
        final shop = ShopModel(
          id: 's_edit',
          name: 'तुषार प्रोव्हिजन स्टोअर्स',
          address: 'चाकण',
          mobileNumber: '9921976285',
          routeId: route.id,
          routeName: route.name,
        );

        SharedPreferences.setMockInitialValues({
          'app_sample_data_initialized_v1': true,
          'app_users_cache_v1': jsonEncode([office.toJson()]),
          'current_logged_in_user_id_v1': office.id,
          'app_routes_v1': [jsonEncode(route.toJson())],
          'app_shops_v1': [jsonEncode(shop.toJson())],
        });

        final auth = AuthProvider();
        final provider = CollectionProvider();
        await auth.initialize();
        await provider.initialize();
        await _seedLegacyAmla(provider);
        addTearDown(provider.dispose);
        provider.setCurrentUser(office);

        await provider.adjustProductVariantStock(
          productId: 'manas_dabur_dabur_amla_hair_oil',
          variantLabel: '₹10 • 30ML (432/CS)',
          newStockUnits: 0.0,
        );
        await provider.savePurchaseBill(
          PurchaseBillModel(
            id: 'pur_edit_1',
            billNumber: 'PUR-ED-1',
            firm: OrderCatalogService.manas,
            supplierName: 'Dabur',
            purchaseDate: DateTime(2026, 11, 29),
            items: const [
              ErpBillLineItem(
                productId: 'manas_dabur_dabur_amla_hair_oil',
                productName: 'Dabur Amla Hair Oil',
                variantLabel: '₹10 • 30ML (432/CS)',
                unitsPerCase: 432,
                units: 100,
                rate: 20.0,
              ),
            ],
            subtotal: 2000,
            totalGst: 0,
            grandTotal: 2000,
          ),
        );

        final sb = await provider.createSalesBill(
          SalesBillModel(
            id: 'sb_edit_1',
            billNumber: 'MS-ED-001',
            firm: OrderCatalogService.manas,
            routeId: route.id,
            routeName: route.name,
            shopId: shop.id,
            shopName: shop.name,
            billDate: DateTime(2026, 11, 30),
            items: const [
              ErpBillLineItem(
                productId: 'manas_dabur_dabur_amla_hair_oil',
                productName: 'Dabur Amla Hair Oil',
                variantLabel: '₹10 • 30ML (432/CS)',
                unitsPerCase: 432,
                units: 30,
                rate: 40.0,
              ),
            ],
            subtotal: 1200,
            totalGst: 0,
            grandTotal: 1200,
            pendingBillId: 'pb_sb_edit_1',
          ),
        );
        expect(
          OrderCatalogService.getLiveStock(
            'manas_dabur_dabur_amla_hair_oil',
            variantLabel: '₹10 • 30ML (432/CS)',
          ),
          equals(70.0),
        );

        // Edit Sales Bill from 30 units -> 10 units (should restore +20 units => 90 live stock)
        final updatedSb = await provider.updateSalesBill(
          existingBill: sb,
          updatedDraft: sb.copyWith(
            billNumber: 'MS-ED-001A',
            items: const [
              ErpBillLineItem(
                productId: 'manas_dabur_dabur_amla_hair_oil',
                productName: 'Dabur Amla Hair Oil',
                variantLabel: '₹10 • 30ML (432/CS)',
                unitsPerCase: 432,
                units: 10,
                rate: 45.0,
              ),
            ],
            subtotal: 450,
            totalGst: 0,
            grandTotal: 450,
          ),
        );
        expect(
          OrderCatalogService.getLiveStock(
            'manas_dabur_dabur_amla_hair_oil',
            variantLabel: '₹10 • 30ML (432/CS)',
          ),
          equals(90.0),
        );
        expect(
          provider.allPendingBills
              .firstWhere((b) => b.id == 'pb_sb_edit_1')
              .totalAmount,
          equals(450.0),
        );
        expect(
          provider.allPendingBills
              .firstWhere((b) => b.id == 'pb_sb_edit_1')
              .billNumber,
          equals('MS-ED-001A'),
        );
        expect(
          provider.allPendingBills
              .firstWhere((b) => b.id == 'pb_sb_edit_1')
              .isAwaitingDelivery,
          isTrue,
        );

        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: auth),
              ChangeNotifierProvider.value(value: provider),
            ],
            child: const MaterialApp(home: OfficeBillingHubScreen()),
          ),
        );
        await tester.pumpAndSettle();
        await switchErpFirm(tester, OrderCatalogService.manas);

        // Open Sales Register -> verify Date filter, Edit button, and Cancel button
        await tester.tap(find.text('Register (1)'));
        await tester.pumpAndSettle();
        expect(find.text('Pick Date'), findsOneWidget);
        expect(
          find.byKey(ValueKey('edit_sales_bill_${updatedSb.id}')),
          findsOneWidget,
        );
        expect(
          find.byKey(ValueKey('cancel_sales_bill_${updatedSb.id}')),
          findsOneWidget,
        );

        // Tap Edit Sales Bill -> dialog opens prefilled with MS-ED-001A
        await tester.tap(
          find.byKey(ValueKey('edit_sales_bill_${updatedSb.id}')),
        );
        await tester.pumpAndSettle();
        expect(find.text('Edit Sales Bill #MS-ED-001A'), findsOneWidget);
        expect(find.text('Update'), findsOneWidget);
        await tester.tap(find.byIcon(Icons.close));
        await tester.pumpAndSettle();

        // Open Purchase -> Register -> verify Date filter, Edit button & Delete button
        await tester.tap(find.text('Purchase (1)'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Register (1)').last);
        await tester.pumpAndSettle();
        expect(find.text('Pick Date'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('edit_purchase_bill_pur_edit_1')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('delete_purchase_bill_pur_edit_1')),
          findsOneWidget,
        );
      },
    );
  });

  group('Tally Prime Billing Mode, XML/Excel Exports, Day Book & Stock Summary', () {
    test(
      'CurrencyFormatter.toIndianWords converts INR Crores/Lakhs/Thousands & Paise cleanly',
      () {
        expect(CurrencyFormatter.toIndianWords(0), equals('INR Zero Only'));
        expect(
          CurrencyFormatter.toIndianWords(1250),
          equals('INR One Thousand Two Hundred Fifty Only'),
        );
        expect(
          CurrencyFormatter.toIndianWords(123456),
          equals(
            'INR One Lakh Twenty Three Thousand Four Hundred Fifty Six Only',
          ),
        );
        expect(
          CurrencyFormatter.toIndianWords(10000000),
          equals('INR One Crore Only'),
        );
        expect(
          CurrencyFormatter.toIndianWords(150.50),
          equals('INR One Hundred Fifty and Fifty Paise Only'),
        );
        expect(
          CurrencyFormatter.toIndianWords(-500),
          equals('Minus INR Five Hundred Only'),
        );
      },
    );

    test(
      'TallyIntegrationService generates valid Sales/Purchase XML & 12-col Excel register',
      () {
        final salesBill = SalesBillModel(
          id: 'sb_xml_1',
          billNumber: 'PE-2611-001',
          firm: 'Purva Enterprises',
          routeId: 'r_ckn',
          routeName: 'चाकण',
          shopId: 's_rahul',
          shopName: 'राहुल प्रोव्हिजन स्टोअर्स',
          billDate: DateTime(2026, 11, 30),
          items: const [
            ErpBillLineItem(
              productId: 'manas_dabur_dabur_amla_hair_oil',
              productName: 'Dabur Amla Hair Oil',
              variantLabel: '₹10 • 30ML (432/CS)',
              unit: 'Pcs',
              unitsPerCase: 24,
              cases: 1,
              units: 0,
              rate: 100.0,
              gstPercent: 18.0,
            ),
          ],
          subtotal: 2400.0,
          totalGst: 432.0,
          roundOff: 0.0,
          grandTotal: 2832.0,
          pendingBillId: 'pb_xml_1',
        );

        final purchaseBill = PurchaseBillModel(
          id: 'pb_xml_1',
          billNumber: 'PUR-001',
          firm: 'Purva Enterprises',
          supplierName: 'Dabur India Ltd',
          purchaseDate: DateTime(2026, 11, 29),
          items: const [
            ErpBillLineItem(
              productId: 'manas_dabur_dabur_amla_hair_oil',
              productName: 'Dabur Amla Hair Oil',
              variantLabel: '₹10 • 30ML (432/CS)',
              unit: 'Pcs',
              unitsPerCase: 24,
              cases: 2,
              units: 0,
              rate: 80.0,
              gstPercent: 18.0,
            ),
          ],
          subtotal: 3840.0,
          totalGst: 691.2,
          roundOff: -0.2,
          grandTotal: 4531.0,
        );

        final salesXml = TallyIntegrationService.generateSalesBillsXml(
          bills: [salesBill],
          companyName: 'Purva Enterprises',
        );
        final salesDoc = xml.XmlDocument.parse(salesXml);
        expect(
          salesDoc.findAllElements('VOUCHER').first.getAttribute('VCHTYPE'),
          equals('Sales'),
        );
        expect(salesXml, contains('<LEDGERNAME>CGST</LEDGERNAME>'));
        expect(salesXml, contains('<LEDGERNAME>SGST</LEDGERNAME>'));
        expect(salesXml, contains('<LEDGERNAME>SALES</LEDGERNAME>'));
        expect(salesXml, contains('<AMOUNT>-2832.00</AMOUNT>'));

        final purchaseXml = TallyIntegrationService.generatePurchaseBillsXml(
          bills: [purchaseBill],
          companyName: 'Purva Enterprises',
        );
        final purchaseDoc = xml.XmlDocument.parse(purchaseXml);
        expect(
          purchaseDoc.findAllElements('VOUCHER').first.getAttribute('VCHTYPE'),
          equals('Purchase'),
        );
        expect(purchaseXml, contains('<LEDGERNAME>CGST</LEDGERNAME>'));
        expect(purchaseXml, contains('<LEDGERNAME>SGST</LEDGERNAME>'));
        expect(
          purchaseXml,
          contains('<LEDGERNAME>PURCHASE</LEDGERNAME>'),
        );
        expect(purchaseXml, contains('<LEDGERNAME>ROUNDING OFF</LEDGERNAME>'));

        final excelBytes =
            TallyIntegrationService.buildSalesAndPurchaseRegisterExcelBytes(
              salesBills: [salesBill],
              purchaseBills: [purchaseBill],
              sheetTitle: 'Day_Book',
            );
        final decoded = xl.Excel.decodeBytes(excelBytes);
        final rows = decoded['Day_Book'].rows;
        expect(
          rows.length,
          equals(4),
        ); // Header + Sales + Purchase + Purchase Round Off (-0.2)
        expect(rows[0][0]?.value.toString(), equals('INVOICE DATE'));
        expect(rows[0][11]?.value.toString(), equals('Total Amt'));
        expect(rows[1][1]?.value.toString(), equals('PE-2611-001'));
        expect(rows[2][1]?.value.toString(), equals('PUR-001'));
        expect(rows[3][4]?.value.toString(), equals('Round Off'));
        expect(rows[3][11]?.value.toString(), equals('-0.2'));
      },
    );

    testWidgets(
      'OfficeBillingHubScreen renders Tally Gateway Keys, F8 Item Autocomplete, Day Book (F10) & Stock Summary',
      (tester) async {
        final office = UserModel.getInitialUsers().firstWhere(
          (u) => u.isOffice,
        );
        final route = RouteModel(id: 'r_ckn', name: 'चाकण');
        final shop = ShopModel(
          id: 's_rahul',
          name: 'राहुल प्रोव्हिजन स्टोअर्स',
          address: 'चाकण',
          mobileNumber: '9999999999',
          routeId: route.id,
          routeName: route.name,
        );
        final existingBalBill = PendingBillModel(
          id: 'pb_open_bal',
          businessName: 'Purva Enterprises',
          routeId: route.id,
          routeName: route.name,
          shopId: shop.id,
          shopName: shop.name,
          invoiceDate: DateTime(2026, 11, 25),
          deliveryDate: DateTime(2026, 11, 26),
          billNumber: 'PE-OPEN-1',
          totalAmount: 2500.0,
          collectedAmount: 0.0,
          status: 'pending',
        );

        SharedPreferences.setMockInitialValues({
          'app_sample_data_initialized_v1': true,
          'app_users_cache_v1': jsonEncode([office.toJson()]),
          'current_logged_in_user_id_v1': office.id,
          'app_routes_v1': [jsonEncode(route.toJson())],
          'app_shops_v1': [jsonEncode(shop.toJson())],
          'app_pending_bills_v1': [jsonEncode(existingBalBill.toJson())],
        });

        final auth = AuthProvider();
        final provider = CollectionProvider();
        await auth.initialize();
        await provider.initialize();
        await _seedLegacyAmla(provider);
        addTearDown(provider.dispose);
        provider.setCurrentUser(office);

        await provider.savePurchaseBill(
          PurchaseBillModel(
            id: 'pb_tally_1',
            billNumber: 'PUR-T1',
            firm: OrderCatalogService.manas,
            supplierName: 'Dabur Depot',
            purchaseDate: DateTime(2026, 11, 29),
            items: const [
              ErpBillLineItem(
                productId: 'manas_dabur_dabur_amla_hair_oil',
                productName: 'Dabur Amla Hair Oil',
                variantLabel: '₹10 • 30ML (432/CS)',
                unitsPerCase: 432,
                units: 100,
                rate: 38.0,
                gstPercent: 18.0,
              ),
            ],
            subtotal: 3800,
            totalGst: 684,
            grandTotal: 4484,
          ),
        );

        await provider.createSalesBill(
          SalesBillModel(
            id: 'sb_tally_1',
            billNumber: 'PE-T1',
            firm: OrderCatalogService.manas,
            routeId: route.id,
            routeName: route.name,
            shopId: shop.id,
            shopName: shop.name,
            billDate: DateTime(2026, 11, 30),
            items: const [
              ErpBillLineItem(
                productId: 'manas_dabur_dabur_amla_hair_oil',
                productName: 'Dabur Amla Hair Oil',
                variantLabel: '₹10 • 30ML (432/CS)',
                unitsPerCase: 432,
                units: 20,
                rate: 45.0,
                gstPercent: 18.0,
              ),
            ],
            subtotal: 900,
            totalGst: 162,
            grandTotal: 1062,
            pendingBillId: 'pb_sb_tally_1',
          ),
        );

        await provider.addCollection(
          CollectionModel(
            id: 'col_tally_1',
            businessName: OrderCatalogService.manas,
            shopId: shop.id,
            shopName: shop.name,
            routeId: route.id,
            routeName: route.name,
            billNumber: 'PE-OLD-1',
            billAmount: 500,
            collectedAmount: 500,
            paymentMode: PaymentMode.cash,
            salesmanName: 'Akash',
            collectedAt: DateTime(2026, 11, 30),
          ),
        );

        OrderCatalogService.applyStockAndRates(
          productId: 'manas_dabur_dabur_amla_hair_oil',
          variantLabel: '₹10 • 30ML (432/CS)',
          absoluteStockUnits: 80,
          purchaseRate: 38.0,
          saleRate: 45.0,
        );

        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: auth),
              ChangeNotifierProvider.value(value: provider),
            ],
            child: const MaterialApp(home: OfficeBillingHubScreen()),
          ),
        );
        await tester.pumpAndSettle();
        await switchErpFirm(tester, OrderCatalogService.manas);

        // Verify Tally Gateway Key strip & Day Book tab exist cleanly
        expect(find.text('GATEWAY:'), findsOneWidget);
        expect(find.text('Day Book (F10)'), findsOneWidget);

        // Switch to Manual Sales Bill (F8)
        await tester.tap(find.text('Manual Sales Bill').last);
        await tester.pumpAndSettle();
        expect(find.text('F8 : SALES'), findsOneWidget);
        expect(find.textContaining('Cur Bal: ₹2,500'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('tally_sales_item_search')),
          findsOneWidget,
        );

        // Type stock item into Tally inline autocomplete and select from overlay
        await tester.enterText(
          find.byKey(const ValueKey('tally_sales_item_search')),
          'Dabur Amla Hair Oil QA 30ML',
        );
        await tester.pumpAndSettle();
        await tester.tap(find.textContaining('QA').last);
        await tester.pumpAndSettle();

        // Confirm Allocation Popup cleanly via entering CS (> 0) + confirm button
        expect(find.byKey(const ValueKey('alloc_confirm_btn')), findsOneWidget);
        await tester.enterText(
          find.byKey(const ValueKey('alloc_cs_field')),
          '1',
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('alloc_confirm_btn')));
        await tester.pumpAndSettle();

        // Line should be added with live units & Indian words footer updated
        expect(find.text('432'), findsOneWidget);
        expect(find.textContaining('INR '), findsWidgets);

        // Open Tally Day Book (F10) — Bills only (no F6 Receipt payment collections)
        await tester.ensureVisible(find.text('Day Book (F10)'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Day Book (F10)'));
        await tester.pumpAndSettle();
        expect(find.text('F10 : DAY BOOK'), findsOneWidget);
        expect(find.text('All Bills (Sales F8 • Purchase F9)'), findsOneWidget);
        expect(find.textContaining('Total Sales (Dr): ₹1,062'), findsOneWidget);
        expect(
          find.textContaining('Total Purchase (Cr): ₹4,484'),
          findsOneWidget,
        );
        expect(find.text('F8 Sales'), findsOneWidget);
        expect(find.text('F9 Purchase'), findsOneWidget);
        expect(find.text('F6 Receipt'), findsNothing);
        expect(find.text('Receipt (F6)'), findsNothing);
        expect(find.textContaining('PE-OLD-1'), findsNothing);

        // Open Stock Summary tab
        await tester.ensureVisible(find.text('Stock & Catalog'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Stock & Catalog'));
        await tester.pumpAndSettle();
        expect(find.textContaining('Stock Summary •'), findsOneWidget);
        await tester.enterText(
          find.widgetWithText(TextField, 'Search SKU stock & rates...'),
          '₹10 • 30ML',
        );
        await tester.pumpAndSettle();
        expect(find.textContaining('In 100 | Out 20'), findsOneWidget);

        await switchErpFirm(tester, OrderCatalogService.purva);
        await tester.enterText(
          find.widgetWithText(TextField, 'Search SKU stock & rates...'),
          'fena rs 90',
        );
        await tester.pumpAndSettle();
        final stockList = find.byType(ListView).last;
        final firstStockLabel = tester
            .widgetList<Text>(
              find.descendant(of: stockList, matching: find.byType(Text)),
            )
            .first
            .data;
        expect(firstStockLabel?.toUpperCase(), contains('RS.90 CL25'));
        expect(find.textContaining('RS.10 CL72'), findsNothing);
        expect(find.textContaining('(1/1)'), findsOneWidget);
      },
    );

    testWidgets(
      'Collection-only August bills stay out of Delivery Dispatch while ERP Sales Bills dispatch & unassign cleanly',
      (tester) async {
        final office = UserModel.getInitialUsers().firstWhere(
          (u) => u.isOffice,
        );
        final driver = UserModel.getInitialUsers().firstWhere(
          (u) => u.isDriver,
        );
        final route = RouteModel(id: 'r_dawadi', name: 'दावडी निमगाव');
        final augShop = ShopModel(
          id: 's_chaudhary',
          name: 'Chaudhary Traders',
          address: 'Dawadi Nimgaon',
          mobileNumber: '9800000111',
          routeId: route.id,
          routeName: route.name,
        );
        final erpShop = ShopModel(
          id: 's_omkar',
          name: 'Omkar Super Store',
          address: 'Chakan',
          mobileNumber: '9800000222',
          routeId: route.id,
          routeName: route.name,
        );
        final augCollectionOnlyBill = PendingBillModel(
          id: 'pb_aug_col_only',
          businessName: 'Purva Enterprises',
          routeId: route.id,
          routeName: route.name,
          shopId: augShop.id,
          shopName: augShop.name,
          invoiceDate: DateTime(2026, 8, 18),
          deliveryDate: DateTime(2026, 8, 18),
          billNumber: 'P262703966',
          totalAmount: 2767.0,
          status: 'pending',
        );

        SharedPreferences.setMockInitialValues({
          'app_sample_data_initialized_v1': true,
          'app_users_cache_v1': jsonEncode([office.toJson(), driver.toJson()]),
          'current_logged_in_user_id_v1': office.id,
          'app_routes_v1': [jsonEncode(route.toJson())],
          'app_shops_v1': [
            jsonEncode(augShop.toJson()),
            jsonEncode(erpShop.toJson()),
          ],
          'app_pending_bills_v1': [jsonEncode(augCollectionOnlyBill.toJson())],
        });

        final auth = AuthProvider();
        final provider = CollectionProvider();
        await auth.initialize();
        await provider.initialize();
        addTearDown(provider.dispose);
        provider.setCurrentUser(office);

        // Create an ERP Sales Bill that SHOULD appear in Delivery Dispatch
        final sb = await provider.createSalesBill(
          SalesBillModel(
            id: 'sb_dispatch_only_1',
            billNumber: 'PE-2611-009',
            firm: 'Purva Enterprises',
            routeId: route.id,
            routeName: route.name,
            shopId: erpShop.id,
            shopName: erpShop.name,
            billDate: DateTime(2026, 11, 30),
            items: const [
              ErpBillLineItem(
                productId: 'manas_dabur_dabur_amla_hair_oil',
                productName: 'Dabur Amla Hair Oil',
                variantLabel: '₹10 • 30ML (432/CS)',
                unitsPerCase: 432,
                units: 10,
                rate: 150.0,
              ),
            ],
            subtotal: 1500,
            totalGst: 0,
            grandTotal: 1500,
            pendingBillId: 'pb_sb_dispatch_only_1',
          ),
          deductStock: false,
        );

        final erpPending = provider.allPendingBills.firstWhere(
          (b) => b.id == sb.pendingBillId,
        );

        // Assert strict separation between Collection-only bills and Delivery Dispatch bills
        expect(
          provider.isBillForDeliveryDispatch(augCollectionOnlyBill),
          isFalse,
        );
        expect(provider.isBillForDeliveryDispatch(erpPending), isTrue);
        expect(
          provider.pendingBills.map((b) => b.id),
          equals(['pb_aug_col_only']),
        );

        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: auth),
              ChangeNotifierProvider.value(value: provider),
            ],
            child: const MaterialApp(home: OfficeBillingHubScreen()),
          ),
        );
        await tester.pumpAndSettle();

        // Only the 1 ERP Sales Bill should count as Ready for Dispatch (NOT Chaudhary Traders!)
        expect(find.text('Delivery Dispatch (1 Ready)'), findsOneWidget);
        await tester.tap(find.text('Delivery Dispatch (1 Ready)'));
        await tester.pumpAndSettle();

        expect(find.text('Omkar Super Store'), findsOneWidget);
        expect(find.textContaining('Bill #PE-2611-009'), findsOneWidget);
        expect(find.text('Chaudhary Traders'), findsNothing);
        expect(find.textContaining('P262703966'), findsNothing);

        // Dispatch ERP Sales Bill -> mark Delivered Pending -> then unassign -> reverts to awaiting_delivery cleanly
        await provider.dispatchBillsToDriver(
          bills: [erpPending],
          driver: driver,
        );
        await provider.markDeliveryPending(bill: erpPending, driver: driver);
        expect(
          provider.allPendingBills
              .firstWhere((b) => b.id == sb.pendingBillId)
              .isAwaitingDelivery,
          isFalse,
        );
        await provider.unassignDispatch(sb.pendingBillId);
        expect(
          provider.allPendingBills
              .firstWhere((b) => b.id == sb.pendingBillId)
              .isAwaitingDelivery,
          isTrue,
        );
      },
    );

    testWidgets(
      'Billing ERP provides Add Party (Outlet & Purchase Supplier) and dedicated Add Item buttons across F8 Sales, F9 Purchase & Stock',
      (tester) async {
        final office = UserModel.getInitialUsers().firstWhere(
          (u) => u.isOffice,
        );
        final route = RouteModel(id: 'r_chakan', name: 'चाकण');

        SharedPreferences.setMockInitialValues({
          'app_sample_data_initialized_v1': true,
          'app_users_cache_v1': jsonEncode([office.toJson()]),
          'current_logged_in_user_id_v1': office.id,
          'app_routes_v1': [jsonEncode(route.toJson())],
        });

        final auth = AuthProvider();
        final provider = CollectionProvider();
        await auth.initialize();
        await provider.initialize();
        addTearDown(provider.dispose);
        provider.setCurrentUser(office);

        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: auth),
              ChangeNotifierProvider.value(value: provider),
            ],
            child: const MaterialApp(home: OfficeBillingHubScreen()),
          ),
        );
        await tester.pumpAndSettle();

        // 1. From Gateway Bar: tap Add Party -> create Sundry Creditors Supplier master in Tally format
        expect(find.byKey(const ValueKey('erp_add_party_btn')), findsOneWidget);
        expect(find.byKey(const ValueKey('erp_add_item_btn')), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('erp_add_party_btn')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Sundry Creditors').last);
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('add_party_name_field')),
          'Balaji Distributors',
        );
        await tester.enterText(
          find.byKey(const ValueKey('add_party_gstin_field')),
          '27balaj1234f1z2',
        );
        await tester.tap(find.byKey(const ValueKey('add_party_save_btn')));
        await tester.pumpAndSettle();

        expect(
          provider.purchaseParties.any(
            (p) =>
                p.name == 'Balaji Distributors' && p.gstin == '27BALAJ1234F1Z2',
          ),
          isTrue,
        );

        // 2. Switch to Manual Sales Bill -> test inline + Outlet & dedicated + Add Item
        await tester.tap(find.text('Manual Sales Bill').last);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('sales_add_outlet_btn')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('add_party_name_field')),
          'Shree Laxmi Mart',
        );
        await tester.tap(find.byKey(const ValueKey('add_party_save_btn')));
        await tester.pumpAndSettle();

        expect(
          provider.allShops.any((s) => s.name == 'Shree Laxmi Mart'),
          isTrue,
        );
        expect(find.textContaining('Shree Laxmi Mart'), findsWidgets);

        // Tap dedicated + Add Item inside Sales Voucher
        await tester.tap(find.byKey(const ValueKey('sales_add_item_btn')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('add_prod_name_field')),
          'Dabur Protein Bar',
        );
        await tester.enterText(
          find.byKey(const ValueKey('add_prod_pur_rate')),
          '40',
        );
        await tester.enterText(
          find.byKey(const ValueKey('add_prod_sale_rate')),
          '55',
        );
        await tester.tap(find.byKey(const ValueKey('add_prod_save_btn')));
        await tester.pumpAndSettle();

        expect(
          OrderCatalogService.allProducts.any(
            (p) => p.name == 'Dabur Protein Bar',
          ),
          isTrue,
        );
        // Verify newly created item auto-added to Sales Voucher lines!
        expect(find.textContaining('Dabur Protein Bar'), findsWidgets);

        // 3. Switch to Purchase tab -> test inline + Party & dedicated + Add Item presence
        await tester.tap(find.text('Purchase (0)'));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('purchase_add_supplier_btn')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('purchase_add_item_btn')),
          findsOneWidget,
        );

        await tester.tap(
          find.byKey(const ValueKey('purchase_add_supplier_btn')),
        );
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('add_party_name_field')),
          'Suhana Spices Agency',
        );
        await tester.tap(find.byKey(const ValueKey('add_party_save_btn')));
        await tester.pumpAndSettle();
        expect(
          provider.purchaseParties.any((p) => p.name == 'Suhana Spices Agency'),
          isTrue,
        );

        // 4. Stock & Catalog tab also exposes dedicated Add New Item button
        await tester.ensureVisible(find.text('Stock & Catalog'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Stock & Catalog'));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('stock_tab_add_item_btn')),
          findsOneWidget,
        );

        // 5. Cross-login persistence check: item added by Super Admin syncs into fresh Office login
        final superAdmin = UserModel.getInitialUsers().firstWhere(
          (u) => u.isSuperAdmin,
        );
        provider.setCurrentUser(superAdmin);
        await provider.addCustomProduct(
          const CatalogProduct(
            id: 'cust_superadmin_sync_1',
            name: 'SuperAdmin Mango Juice 1L',
            company: 'Funfoods',
            category: 'Sauces & Spreads',
            subcategory: 'Mayo',
            firm: OrderCatalogService.purva,
            purchaseRate: 72.0,
            rate: 88.0,
            mrp: 110.0,
            gstPercent: 12.0,
            stock: 60.0,
            defaultUnit: 'Pcs',
            unitsPerCase: 12,
          ),
        );

        // Simulate fresh provider session initialized as Office Staff
        OrderCatalogService.setCustomProducts(const []);
        final officeProvider = CollectionProvider();
        await officeProvider.initialize();
        addTearDown(officeProvider.dispose);
        officeProvider.setCurrentUser(office);

        expect(
          OrderCatalogService.allProducts.any(
            (p) => p.name == 'SuperAdmin Mango Juice 1L',
          ),
          isTrue,
        );
        final syncedPricing = OrderCatalogService.getLivePricing(
          'cust_superadmin_sync_1',
        );
        expect(syncedPricing.purchaseRate, equals(72.0));
        expect(syncedPricing.rate, equals(88.0));
        expect(syncedPricing.gstPercent, equals(12.0));
        expect(
          OrderCatalogService.getLiveStock('cust_superadmin_sync_1'),
          equals(60.0),
        );
        expect(
          officeProvider.purchaseParties.any(
            (p) => p.name == 'Balaji Distributors',
          ),
          isTrue,
        );
      },
    );

    testWidgets(
      'Paise-settled PARTIAL bill heals to PAID on initialize, Overview Laptop shows All Firms & Pending Due without CollectionsListScreen hijack',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final office = UserModel.getInitialUsers().firstWhere(
          (u) => u.isOffice,
        );
        SharedPreferences.setMockInitialValues({
          'app_sample_data_initialized_v1': true,
          'app_users_cache_v1': jsonEncode([office.toJson()]),
          'current_logged_in_user_id_v1': office.id,
        });
        final storage = StorageService();
        await storage.saveRoutes([RouteModel(id: 'r_chakan', name: 'Chakan')]);
        await storage.saveShops([
          ShopModel(
            id: 's_rahul',
            name: 'Rahul Provision Stores',
            address: 'Chakan',
            mobileNumber: '9999999901',
            routeId: 'r_chakan',
            routeName: 'Chakan',
          ),
          ShopModel(
            id: 's_purva_due',
            name: 'Balaji Super Market',
            address: 'Chakan',
            mobileNumber: '9999999902',
            routeId: 'r_chakan',
            routeName: 'Chakan',
          ),
        ]);
        await storage.savePendingBills([
          // Bug reproduction: 17400.40 total vs 17400 collected -> <= ₹0.50 residual stuck as 'partial'
          PendingBillModel(
            id: 'pb_ms_003',
            businessName: OrderCatalogService.manas,
            shopId: 's_rahul',
            shopName: 'Rahul Provision Stores',
            routeId: 'r_chakan',
            routeName: 'Chakan',
            billNumber: 'MS-2611-003',
            invoiceDate: DateTime(2026, 11, 30),
            deliveryDate: DateTime(2026, 11, 30),
            totalAmount: 17400.40,
            collectedAmount: 17400.0,
            status: 'partial',
          ),
          PendingBillModel(
            id: 'pb_purva_due',
            businessName: OrderCatalogService.purva,
            shopId: 's_purva_due',
            shopName: 'Balaji Super Market',
            routeId: 'r_chakan',
            routeName: 'Chakan',
            billNumber: 'PE-2611-010',
            invoiceDate: DateTime(2026, 11, 30),
            deliveryDate: DateTime(2026, 11, 30),
            totalAmount: 5000.0,
            collectedAmount: 0.0,
            status: 'pending',
          ),
        ]);
        await storage.saveCollections([
          CollectionModel(
            id: 'col_ms_003',
            businessName: OrderCatalogService.manas,
            shopId: 's_rahul',
            shopName: 'Rahul Provision Stores',
            routeId: 'r_chakan',
            routeName: 'Chakan',
            billNumber: 'MS-2611-003',
            billAmount: 17400.40,
            collectedAmount: 17400.0,
            balanceRemaining: 0.40,
            paymentMode: PaymentMode.upi,
            salesmanName: 'Office Staff 1',
            collectedAt: DateTime.now(),
            billDate: DateTime(2026, 11, 30),
          ),
          CollectionModel(
            id: 'col_ms_001',
            businessName: OrderCatalogService.manas,
            shopId: 's_rahul',
            shopName: 'Rahul Provision Stores',
            routeId: 'r_chakan',
            routeName: 'Chakan',
            billNumber: 'MS-2611-001',
            billAmount: 2.0,
            collectedAmount: 2.0,
            balanceRemaining: 0.0,
            paymentMode: PaymentMode.cash,
            salesmanName: 'Driver',
            collectedAt: DateTime.now(),
            billDate: DateTime(2026, 11, 30),
          ),
        ]);

        final provider = CollectionProvider();
        await provider.initialize();
        addTearDown(provider.dispose);
        final authProvider = AuthProvider();
        await authProvider.initialize();
        provider.setCurrentUser(office);

        // 1. MS-2611-003 automatically healed to PAID on startup!
        final healed = provider.getPendingBillById('pb_ms_003')!;
        expect(healed.isPaid, isTrue);
        expect(healed.isPartial, isFalse);
        expect(healed.status, equals('paid'));

        // 2. Mount CollectionsListScreen alongside HomeDashboardScreen (like NavigationShell)
        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: authProvider),
              ChangeNotifierProvider.value(value: provider),
            ],
            child: MaterialApp(
              home: IndexedStack(
                index: 0,
                children: [
                  HomeDashboardScreen(
                    onNavigateToRoutes: () {},
                    onNavigateToCollections: () {},
                  ),
                  const CollectionsListScreen(),
                  const PendingBillsListScreen(),
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // CollectionsListScreen MUST NOT hijack filterBusiness away from null (All Firms)
        expect(provider.filterBusiness, isNull);
        // Overview shows total across All firms (₹17,402), non-zero Pending Due (₹5,000), & both cards
        expect(find.textContaining('TOTAL COLLECTION TODAY'), findsOneWidget);
        expect(find.textContaining('17,402'), findsWidgets);
        expect(find.textContaining('5,000'), findsWidgets);
        expect(find.text('PURVA'), findsWidgets);
        expect(find.text('MANAS'), findsWidgets);
        expect(find.text('OPERATIONS & MODULES'), findsOneWidget);

        // 3. PendingBillsListScreen defaults to Pending Only: MS-2611-003 hidden, PE-2611-010 visible
        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: authProvider),
              ChangeNotifierProvider.value(value: provider),
            ],
            child: const MaterialApp(home: PendingBillsListScreen()),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.textContaining('PE-2611-010'), findsOneWidget);
        expect(find.textContaining('MS-2611-003'), findsNothing);
      },
    );

    testWidgets(
      'Tally / Marg Enter-key chain in F8 Sales selects item & advances CS -> UT -> Rate -> Disc -> Search',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final office = UserModel.getInitialUsers().firstWhere(
          (u) => u.isOffice,
        );
        final route = RouteModel(id: 'r_key', name: 'Route K');
        final shop = ShopModel(
          id: 's_key',
          name: 'Sharma Store',
          address: 'Main Market',
          mobileNumber: '9888888888',
          routeId: 'r_key',
          routeName: 'Route K',
        );
        SharedPreferences.setMockInitialValues({
          'app_sample_data_initialized_v1': true,
          'app_users_cache_v1': jsonEncode([office.toJson()]),
          'current_logged_in_user_id_v1': office.id,
          'app_routes_v1': [jsonEncode(route.toJson())],
          'app_shops_v1': [jsonEncode(shop.toJson())],
        });
        final provider = CollectionProvider();
        await provider.initialize();
        addTearDown(provider.dispose);
        final authProvider = AuthProvider();
        await authProvider.initialize();
        provider.setCurrentUser(office);

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: authProvider),
              ChangeNotifierProvider.value(value: provider),
            ],
            child: const MaterialApp(home: OfficeBillingHubScreen()),
          ),
        );
        await tester.pumpAndSettle();
        await switchErpFirm(tester, OrderCatalogService.manas);

        // Switch to Manual Sales Bill workspace
        await tester.tap(find.text('Manual Sales Bill').last);
        await tester.pumpAndSettle();

        // Type 'Dabur Amla' in F8 Item Entry and press Enter -> opens Tally Item Allocation Popup!
        final searchFinder = find.byKey(
          const ValueKey('tally_sales_item_search'),
        );
        await tester.tap(searchFinder);
        await tester.enterText(searchFinder, 'Dabur Amla');
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey('alloc_confirm_btn')), findsOneWidget);
        expect(find.textContaining('AMLA HAIR OIL'), findsWidgets);
        await tester.enterText(
          find.byKey(const ValueKey('alloc_cs_field')),
          '1',
        );
        await tester.pumpAndSettle();

        // Step via Enter across Allocation Popup (CS -> UT -> Rate -> Disc -> Submit & refocus Item Search)
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey('alloc_confirm_btn')), findsNothing);
        expect(find.text('UT'), findsWidgets);

        // Search box regains primary focus ready for next item entry
        final searchEditable = tester.widget<EditableText>(
          find.descendant(
            of: searchFinder,
            matching: find.byType(EditableText),
          ),
        );
        expect(searchEditable.focusNode.hasFocus, isTrue);
      },
    );

    testWidgets(
      'QR uses Current A/c without QR 1/QR 2, Office sees Assign Routes, Order hides Add Item & date arrows',
      (tester) async {
        // 1. FirmDetailsHelper & PaymentQrDialog show Current A/c cleanly without QR 1 / QR 2
        expect(
          FirmDetailsHelper.manasCurrent.accountType,
          equals('Current A/c'),
        );
        expect(FirmDetailsHelper.manasCurrent.gstin, equals('27AMMPJ7659L1Z7'));
        expect(
          FirmDetailsHelper.manasCurrent.fssaiNumbers,
          contains('21521189001081'),
        );

        await tester.pumpWidget(
          const MaterialApp(
            home: Scaffold(body: PaymentQrDialog(initialFirm: 'Manas Sales')),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('CC A/c'), findsWidgets);
        expect(find.text('Current A/c'), findsOneWidget);
        expect(find.textContaining('QR 1'), findsNothing);
        expect(find.textContaining('QR 2'), findsNothing);
        expect(find.textContaining('Central A/c'), findsNothing);

        // 2. Office Billing ERP shows Assign Routes button; OrderDashboard locks to today & hides Add Item for Order role
        final office = UserModel.getInitialUsers().firstWhere(
          (u) => u.isOffice,
        );
        final orderUser = UserModel.getInitialUsers().firstWhere(
          (u) => u.isOrder,
        );
        final route = RouteModel(id: 'r_ch', name: 'Chakan');
        final shop = ShopModel(
          id: 's_ash',
          name: 'Shree Ashapura Traders',
          address: 'Kadachiwadi',
          mobileNumber: '9888888888',
          routeId: 'r_ch',
          routeName: 'Chakan',
        );
        SharedPreferences.setMockInitialValues({
          'app_sample_data_initialized_v1': true,
          'app_users_cache_v1': jsonEncode([
            office.toJson(),
            orderUser.toJson(),
          ]),
          'current_logged_in_user_id_v1': office.id,
          'app_routes_v1': [jsonEncode(route.toJson())],
          'app_shops_v1': [jsonEncode(shop.toJson())],
        });
        final provider = CollectionProvider();
        await provider.initialize();
        addTearDown(provider.dispose);
        final authProvider = AuthProvider();
        await authProvider.initialize();
        provider.setCurrentUser(office);

        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: authProvider),
              ChangeNotifierProvider.value(value: provider),
            ],
            child: const MaterialApp(home: OfficeBillingHubScreen()),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('erp_assign_routes_btn')),
          findsOneWidget,
        );

        // Switch to dedicated Order login -> OrderDashboard hides Add Item & date arrows
        await authProvider.logout();
        SharedPreferences.setMockInitialValues({
          'app_sample_data_initialized_v1': true,
          'app_users_cache_v1': jsonEncode([orderUser.toJson()]),
          'current_logged_in_user_id_v1': orderUser.id,
          'app_routes_v1': [jsonEncode(route.toJson())],
          'app_shops_v1': [jsonEncode(shop.toJson())],
        });
        await authProvider.initialize();
        provider.setCurrentUser(orderUser);

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: authProvider),
              ChangeNotifierProvider.value(value: provider),
            ],
            child: const MaterialApp(home: OrderDashboardScreen()),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byIcon(Icons.add_box_outlined), findsNothing);
        expect(find.byIcon(Icons.chevron_left_rounded), findsNothing);
        expect(find.byIcon(Icons.chevron_right_rounded), findsNothing);
      },
    );

    testWidgets(
      'Timeline shows Store Name for GPS stops near shop, Notification Bell clears to 0 on click, and Outlet Info accordion shows itemized table',
      (tester) async {
        // 1. Timeline spatial shop resolution overrides road names cleanly
        final ashapura = ShopModel(
          id: 's_ashapura',
          name: 'Shree Ashapura Traders',
          address: 'Kadachiwadi',
          mobileNumber: '9888888881',
          routeId: 'r_ch',
          routeName: 'Chakan',
          latitude: 18.7510,
          longitude: 73.8510,
        );
        final pingAtShop = LocationTimelineEntry(
          id: 'tl_gps_1',
          userId: 'u_akash',
          staffName: 'Akash',
          staffRole: 'salesman',
          timestamp: DateTime(2026, 12, 2, 10, 15),
          latitude: 18.7515, // ~55m from shop!
          longitude: 73.8512,
          landmark: 'Kharphodi Road, Pune',
          eventType: 'gpsPing',
          details: 'Active in Beat',
        );
        final summary = TimelineSegmentBuilder.build(
          [pingAtShop],
          shops: [ashapura],
        );
        expect(summary.stops.length, equals(1));
        expect(
          summary.stops.first.placeTitle,
          equals('Shree Ashapura Traders'),
        );
        expect(summary.stops.first.shopName, equals('Shree Ashapura Traders'));

        // 2. Notification Alert Bell resets counter to 0 cleanly on click + starts fresh on subsequent collections
        final superAdmin = UserModel.getInitialUsers().firstWhere(
          (u) => u.isSuperAdmin,
        );
        SharedPreferences.setMockInitialValues({
          'app_sample_data_initialized_v1': true,
          'app_users_cache_v1': jsonEncode([superAdmin.toJson()]),
          'current_logged_in_user_id_v1': superAdmin.id,
          'app_routes_v1': [
            jsonEncode(RouteModel(id: 'r_ch', name: 'Chakan').toJson()),
          ],
          'app_shops_v1': [jsonEncode(ashapura.toJson())],
        });
        final provider = CollectionProvider();
        await provider.initialize();
        addTearDown(provider.dispose);
        final authProvider = AuthProvider();
        await authProvider.initialize();
        provider.setCurrentUser(superAdmin);

        await provider.addCollection(
          CollectionModel(
            id: 'c_bell_1',
            businessName: OrderCatalogService.manas,
            shopId: ashapura.id,
            shopName: ashapura.name,
            routeId: 'r_ch',
            routeName: 'Chakan',
            billNumber: 'M262706056',
            billAmount: 4316.0,
            collectedAmount: 4316.0,
            balanceRemaining: 0.0,
            paymentMode: PaymentMode.cash,
            salesmanName: 'Akash',
            collectedAt: DateTime.now(),
          ),
        );

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: authProvider),
              ChangeNotifierProvider.value(value: provider),
            ],
            child: MaterialApp(
              home: HomeDashboardScreen(
                onNavigateToRoutes: () {},
                onNavigateToCollections: () {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byIcon(Icons.notifications_active_rounded), findsOneWidget);
        await tester.tap(find.byIcon(Icons.notifications_active_rounded));
        await tester.pumpAndSettle();
        // Close sheet and confirm bell counter reset to 0!
        await tester.tap(find.byIcon(Icons.close));
        await tester.pumpAndSettle();
        expect(find.byIcon(Icons.notifications_outlined), findsOneWidget);
        expect(find.byIcon(Icons.notifications_active_rounded), findsNothing);

        // 3. Outlet Info Activity Log accordion renders filter pills & itemized order table
        final orderUser = UserModel.getInitialUsers().firstWhere(
          (u) => u.isOrder,
        );
        provider.setCurrentUser(orderUser);
        await authProvider.logout();
        SharedPreferences.setMockInitialValues({
          'app_sample_data_initialized_v1': true,
          'app_users_cache_v1': jsonEncode([orderUser.toJson()]),
          'current_logged_in_user_id_v1': orderUser.id,
        });
        await authProvider.initialize();

        await provider.addSalesOrder(
          SalesOrderModel(
            id: 'ord_hist_1',
            orderNumber: 'ORD-261118-01',
            routeId: 'r_ch',
            routeName: 'Chakan',
            shopId: ashapura.id,
            shopName: ashapura.name,
            shopMobile: ashapura.mobileNumber,
            salesmanName: 'Akash',
            firm: OrderCatalogService.manas,
            orderDate: DateTime(2026, 11, 18, 9, 42),
            status: 'Billed',
            totalQuantity: 112,
            items: [
              OrderItem(
                productId: 'cadbury_dm_10',
                productName: 'CADBURY DAIRY MILK 13.2G Rs.10',
                company: 'Cadbury',
                category: 'Chocolate',
                packing: '24 PCS',
                rate: 8.65,
                quantity: 112,
                unit: 'Pcs',
                cases: 3,
                units: 40,
                unitsPerCase: 24,
              ),
            ],
            totalAmount: 968.80,
          ),
        );

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: authProvider),
              ChangeNotifierProvider.value(value: provider),
            ],
            child: MaterialApp(
              home: OutletOrderBookingScreen(
                shop: ashapura,
                selectedDate: DateTime.now(),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        // Outlet Info tab should show filter chips, collapsible date arrow & itemized table!
        await tester.tap(find.text('Outlet Info'));
        await tester.pumpAndSettle();
        expect(find.text('All'), findsOneWidget);
        expect(find.text('Order'), findsWidgets);
        expect(find.text('Rs'), findsOneWidget);
        // Scroll/expand the 2026-11-18 accordion arrow to reveal its SKU item table
        final oldDateArrow = find.byKey(
          const ValueKey('outlet_date_arrow_2026-11-18'),
        );
        await tester.ensureVisible(oldDateArrow);
        await tester.tap(oldDateArrow);
        await tester.pumpAndSettle();
        expect(find.text('Sku Name'), findsOneWidget);
        expect(
          find.textContaining('CADBURY DAIRY MILK 13.2G Rs.10'),
          findsOneWidget,
        );
        expect(find.text('Fulfilled'), findsOneWidget);
      },
    );

    test(
      'Zero-rupee collected bill MS-2611-001 counts as PAID and 2-Up Tally Tax Invoice PDF renders cleanly',
      () async {
        // 1. Zero-rupee bill with collected payment counts as paid (exits Delivery Dispatch!)
        final settledZero = PendingBillModel(
          id: 'pb_sb_ms001',
          businessName: OrderCatalogService.manas,
          routeId: 'r1',
          routeName: 'Chakan',
          shopId: 's1',
          shopName: 'Tushar Provision',
          invoiceDate: DateTime(2026, 11, 30),
          deliveryDate: DateTime(2026, 11, 30),
          billNumber: 'MS-2611-001',
          totalAmount: 0.0,
          collectedAmount: 1.0,
          status: 'awaiting_delivery',
        );
        expect(settledZero.isPaid, isTrue);

        // 2. Authentic Tally Prime 2-Up Landscape Tax Invoice PDF (Screenshot #5 exact math)
        final sampleBill = SalesBillModel(
          id: 'sb_m262706056',
          billNumber: 'M262706056',
          firm: OrderCatalogService.manas,
          routeId: 'r1',
          routeName: 'Kadachiwadi',
          shopId: 's1',
          shopName: 'SHREE ASHAPURA TRADERS',
          shopAddress: 'KADACHIWADI',
          billDate: DateTime(2026, 10, 27),
          subtotal: 4110.52,
          totalGst: 205.54,
          roundOff: -0.06,
          grandTotal: 4316.0,
          pendingBillId: 'pb_sb_m262706056',
          items: const [
            ErpBillLineItem(
              productId: 'cad10',
              productName: 'CADBURY DAIRY MILK 13.2G Rs.10',
              hsnCode: '18063200',
              gstPercent: 5,
              unitsPerCase: 24,
              cases: 4,
              units: 16,
              rate: 8.65,
              unit: 'PCS',
            ),
            ErpBillLineItem(
              productId: 'perk5',
              productName: 'PERK 12G 96X10U Rs.5',
              hsnCode: '19053211',
              gstPercent: 5,
              unitsPerCase: 96,
              cases: 1,
              units: 0,
              rate: 4.32,
              unit: 'PCS',
            ),
          ],
        );
        final pdfBytes =
            await SalesInvoicePdfService.generateSalesInvoicePdfBytes(
              sampleBill,
              twoUpLandscape: true,
            );
        expect(pdfBytes.length, greaterThan(500));
        expect(String.fromCharCodes(pdfBytes.take(4)), equals('%PDF'));
      },
    );

    testWidgets(
      'Select All in Order->Bill, bilingual Tax Invoice PDF & Preview Dialog, Register Preview/Print/Edit/Cancel, Tally Empty-Enter Accept & Hidden Catalog Delete Sync',
      (tester) async {
        // 1. Marathi outlet/address/route transliteration for billing PDFs
        expect(
          MarathiSearchHelper.toEnglishDisplay('राहुल प्रोव्हिजन स्टोअर्स'),
          equals('Rahul Provision Stores'),
        );
        expect(
          MarathiSearchHelper.toEnglishDisplay('राजगुरुनगर वाडा चाकण'),
          equals('Rajgurunagar Wada Chakan'),
        );

        final mrBill = SalesBillModel(
          id: 'sb_mr_pdf',
          billNumber: 'MS-2612-002',
          firm: OrderCatalogService.manas,
          routeId: 'r_ch',
          routeName: 'चाकण',
          shopId: 's_rahul',
          shopName: 'राहुल प्रोव्हिजन स्टोअर्स',
          shopAddress: 'राजगुरुनगर वाडा चाकण',
          billDate: DateTime(2026, 12, 2),
          subtotal: 2066.40,
          totalGst: 103.32,
          roundOff: 0.28,
          grandTotal: 2170.0,
          pendingBillId: 'pb_sb_mr_pdf',
          items: const [
            ErpBillLineItem(
              productId: 'db_amla_35',
              productName: 'Dabur Badam Amla Hair Oil (35 ml)',
              gstPercent: 5,
              unitsPerCase: 24,
              cases: 10,
              units: 0,
              rate: 8.61,
              unit: 'PCS',
            ),
          ],
        );
        // 2. Setup ERP Office workspace with Booked Orders + Sales Bill
        final office = UserModel.getInitialUsers().firstWhere(
          (u) => u.isOffice,
        );
        final route = RouteModel(id: 'r_ch', name: 'चाकण');
        final shop = ShopModel(
          id: 's_rahul',
          name: 'राहुल प्रोव्हिजन स्टोअर्स',
          address: 'राजगुरुनगर वाडा चाकण',
          mobileNumber: '9876543210',
          routeId: route.id,
          routeName: route.name,
        );
        final bookedOrder1 = SalesOrderModel(
          id: 'ord_sel_1',
          orderNumber: 'ORD-001',
          firm: OrderCatalogService.manas,
          routeId: route.id,
          routeName: route.name,
          shopId: shop.id,
          shopName: shop.name,
          shopMobile: shop.mobileNumber,
          orderDate: DateTime.now(),
          salesmanName: 'Akash',
          items: const [],
          totalAmount: 1000,
          totalQuantity: 24,
          status: 'Booked',
        );
        final bookedOrder2 = SalesOrderModel(
          id: 'ord_sel_2',
          orderNumber: 'ORD-002',
          firm: OrderCatalogService.manas,
          routeId: route.id,
          routeName: route.name,
          shopId: shop.id,
          shopName: shop.name,
          shopMobile: shop.mobileNumber,
          orderDate: DateTime.now(),
          salesmanName: 'Akash',
          items: const [],
          totalAmount: 500,
          totalQuantity: 12,
          status: 'Booked',
        );

        SharedPreferences.setMockInitialValues({
          'app_sample_data_initialized_v1': true,
          'app_users_cache_v1': jsonEncode([office.toJson()]),
          'current_logged_in_user_id_v1': office.id,
          'app_routes_v1': [jsonEncode(route.toJson())],
          'app_shops_v1': [jsonEncode(shop.toJson())],
          'app_english_name_aliases_v1': jsonEncode({
            MarathiSearchHelper.normalizeDisplayNameKey(shop.name):
                'Rahul Provision Stores',
          }),
          'app_sales_orders_v1': [
            jsonEncode(bookedOrder1.toJson()),
            jsonEncode(bookedOrder2.toJson()),
          ],
          'app_sales_bills_v1': [jsonEncode(mrBill.toJson())],
        });
        final provider = CollectionProvider();
        await provider.initialize();
        addTearDown(provider.dispose);
        expect(
          MarathiSearchHelper.toEnglishDisplay(shop.name),
          'Rahul Provision Stores',
        );
        final mrPdf = await SalesInvoicePdfService.generateSalesInvoicePdfBytes(
          mrBill,
        );
        expect(mrPdf.length, greaterThan(500));
        expect(String.fromCharCodes(mrPdf.take(4)), equals('%PDF'));
        final authProvider = AuthProvider();
        await authProvider.initialize();
        provider.setCurrentUser(office);

        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: authProvider),
              ChangeNotifierProvider.value(value: provider),
            ],
            child: const MaterialApp(home: OfficeBillingHubScreen()),
          ),
        );
        await tester.pumpAndSettle();
        await switchErpFirm(tester, OrderCatalogService.manas);

        // Verify Select All checkbox in Order -> Bill
        final selectAllFinder = find.byKey(
          const ValueKey('order_to_bill_select_all_checkbox'),
        );
        expect(selectAllFinder, findsOneWidget);
        await tester.tap(selectAllFinder);
        await tester.pumpAndSettle();
        expect(find.textContaining('2 Selected'), findsOneWidget);

        // Verify Gateway Bar Tally sequence (F8 Sales before Alt+P Add Party)
        expect(find.text('Alt+P'), findsOneWidget);
        expect(find.text('Alt+I'), findsOneWidget);

        // Verify Register has Preview, Print, Edit & Cancel and Preview shows English name
        await tester.tap(find.text('Register (1)'));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('preview_sales_bill_sb_mr_pdf')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('print_sales_bill_sb_mr_pdf')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('edit_sales_bill_sb_mr_pdf')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('cancel_sales_bill_sb_mr_pdf')),
          findsOneWidget,
        );

        await tester.tap(
          find.byKey(const ValueKey('preview_sales_bill_sb_mr_pdf')),
        );
        await tester.pumpAndSettle();
        expect(
          find.textContaining(
            'Tax Invoice Preview • #MS-2612-002 • राहुल प्रोव्हिजन स्टोअर्स • RAHUL PROVISION STORES',
          ),
          findsOneWidget,
        );
        expect(
          find.textContaining(
            'Buyer (Bill to): राहुल प्रोव्हिजन स्टोअर्स • RAHUL PROVISION STORES',
          ),
          findsOneWidget,
        );
        await tester.tap(find.byIcon(Icons.close));
        await tester.pumpAndSettle();

        // Switch to Manual Sales Bill -> add item via Allocation Popup -> Empty Enter -> Save / Save & Print!
        await tester.tap(find.text('Manual Sales Bill').last);
        await tester.pumpAndSettle();
        final itemSearch = find.byKey(
          const ValueKey('tally_sales_item_search'),
        );
        await tester.enterText(itemSearch, 'Dabur Amla');
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('alloc_cs_field')),
          '1',
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('alloc_confirm_btn')));
        await tester.pumpAndSettle();

        // Item search already holds focus with popup closed -> Empty Enter opens Accept Sales Voucher?
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();
        expect(find.text('Accept Sales Voucher?'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('accept_voucher_save_btn')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('accept_voucher_save_print_btn')),
          findsOneWidget,
        );
        await tester.tap(find.byKey(const ValueKey('accept_voucher_save_btn')));
        await tester.pumpAndSettle();
        if (find.text('Save ₹0 Bill').evaluate().isNotEmpty) {
          await tester.tap(find.text('Save ₹0 Bill'));
          await tester.pumpAndSettle();
        }
        expect(provider.salesBills.length, equals(2));
        expect(find.text('No items added'), findsOneWidget);

        // Verify deleting a built-in catalog item hides it cleanly & can be restored
        final builtInSample = OrderCatalogService.catalog.first;
        expect(
          OrderCatalogService.allProducts.any((p) => p.id == builtInSample.id),
          isTrue,
        );
        await provider.deleteCustomProduct(builtInSample.id);
        expect(
          OrderCatalogService.allProducts.any((p) => p.id == builtInSample.id),
          isFalse,
        );
        OrderCatalogService.setHiddenProductIds(const []);
        expect(
          OrderCatalogService.allProducts.any((p) => p.id == builtInSample.id),
          isTrue,
        );
      },
    );

    testWidgets(
      'Short Save/No-items labels, Register Select-All Download/Print/Cancel, and Driver tap inline bill sheet',
      (WidgetTester tester) async {
        OrderCatalogService.setHiddenProductIds(const []);

        final office = UserModel.getInitialUsers().firstWhere(
          (u) => u.isOffice,
        );
        final driver = UserModel.getInitialUsers().firstWhere(
          (u) => u.isDriver,
        );
        final route = RouteModel(id: 'r_inline', name: 'Chakan Route');
        final shop = ShopModel(
          id: 's_inline_1',
          name: 'राहुल प्रोव्हिजन स्टोअर्स',
          routeId: 'r_inline',
          routeName: 'Chakan Route',
          mobileNumber: '9876500111',
          address: 'Main Market, Chakan',
        );

        SharedPreferences.setMockInitialValues({
          'app_sample_data_initialized_v1': true,
          'app_users_cache_v1': jsonEncode([office.toJson(), driver.toJson()]),
          'current_logged_in_user_id_v1': office.id,
          'app_routes_v1': [jsonEncode(route.toJson())],
          'app_shops_v1': [jsonEncode(shop.toJson())],
        });

        final auth = AuthProvider();
        await auth.initialize();

        final provider = CollectionProvider();
        await provider.initialize();
        provider.setCurrentUser(office);
        addTearDown(provider.dispose);

        final sb = SalesBillModel(
          id: 'sb_inline_1',
          billNumber: 'MS-2612-099',
          firm: OrderCatalogService.manas,
          routeId: 'r_inline',
          routeName: 'Chakan Route',
          shopId: 's_inline_1',
          shopName: 'राहुल प्रोव्हिजन स्टोअर्स',
          billDate: DateTime(2026, 12, 2),
          items: const [
            ErpBillLineItem(
              productId: 'p_amla',
              productName: 'Dabur Amla Hair Oil',
              variantLabel: '100 ml',
              packing: '24 UT/CS',
              unit: 'UT',
              unitsPerCase: 24,
              cases: 2,
              units: 0,
              mrp: 50,
              rate: 40,
              gstPercent: 18,
              hsnCode: '33059011',
            ),
          ],
          subtotal: 1920,
          totalGst: 345.6,
          roundOff: 0.4,
          grandTotal: 2266,
          pendingBillId: 'pb_sb_inline_1',
        );
        await provider.createSalesBill(sb);

        final purBill = PurchaseBillModel(
          id: 'pb_pur_reg_1',
          billNumber: 'PUR-REG-01',
          firm: OrderCatalogService.manas,
          supplierName: 'Dabur India Ltd',
          purchaseDate: DateTime(2026, 12, 2),
          items: const [
            ErpBillLineItem(
              productId: 'p_amla',
              productName: 'Dabur Amla Hair Oil',
              packing: '24 UT/CS',
              unitsPerCase: 24,
              cases: 1,
              units: 0,
              rate: 30,
              mrp: 50,
              gstPercent: 18,
            ),
          ],
          subtotal: 720,
          totalGst: 129.6,
          grandTotal: 850,
        );
        await provider.savePurchaseBill(purBill);

        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: auth),
              ChangeNotifierProvider.value(value: provider),
            ],
            child: const MaterialApp(home: OfficeBillingHubScreen()),
          ),
        );
        await tester.pumpAndSettle();
        await switchErpFirm(tester, OrderCatalogService.manas);

        // 1. Short labels on Manual Sales Bill
        await tester.tap(find.text('Manual Sales Bill').last);
        await tester.pumpAndSettle();
        expect(find.text('No items added'), findsOneWidget);
        expect(find.text('Auto Print'), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('save_sales_bill_button')),
            matching: find.text('Save'),
          ),
          findsOneWidget,
        );

        // 2. Sales Register Select All + Download/Print/Cancel batch bar
        await tester.tap(find.text('Register (1)'));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('sales_reg_select_all_checkbox')),
          findsOneWidget,
        );
        await tester.tap(
          find.byKey(const ValueKey('sales_reg_select_all_checkbox')),
        );
        await tester.pumpAndSettle();
        expect(find.text('Download (1)'), findsOneWidget);
        expect(find.text('Print (1)'), findsOneWidget);
        expect(find.text('Cancel (1)'), findsOneWidget);

        // 3. Purchase short labels + Purchase Register Select All batch delete
        await tester.tap(find.text('Purchase (1)'));
        await tester.pumpAndSettle();
        expect(find.text('No items added'), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('save_purchase_bill_button')),
            matching: find.text('Save'),
          ),
          findsOneWidget,
        );
        await tester.tap(find.text('Register (1)').last);
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('purchase_reg_select_all_checkbox')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('purchase_reg_bulk_delete_btn')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Delete (1)').last);
        await tester.pumpAndSettle();
        expect(provider.purchaseBills, isEmpty);

        // 4. Dispatch Sales Bill -> Driver Login inline bill tap opens itemized bill without PDF
        final pending = provider.allPendingBills.firstWhere(
          (b) => b.id == 'pb_sb_inline_1',
        );
        await provider.dispatchBillsToDriver(
          bills: [pending],
          driver: driver,
          dispatchDate: DateTime(2026, 12, 2),
        );
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString('current_logged_in_user_id_v1', driver.id);
        await auth.initialize();
        provider.setCurrentUser(driver);

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: auth),
              ChangeNotifierProvider.value(value: provider),
            ],
            child: const MaterialApp(home: DriverDashboardScreen()),
          ),
        );
        await tester.pumpAndSettle();

        final billCard = find.byKey(
          const ValueKey('driver_bill_card_pb_sb_inline_1'),
        );
        expect(billCard, findsOneWidget);
        await tester.tap(billCard);
        await tester.pumpAndSettle();

        // Inline sheet displays full itemized bill right in the screen
        expect(find.text('Items (1 SKUs • 48 UT)'), findsOneWidget);
        expect(
          find.textContaining('DABUR AMLA HAIR OIL 100ML Rs.50 CL24'),
          findsWidgets,
        );
        expect(find.text('Taxable Subtotal'), findsOneWidget);
        expect(find.text('Grand Total'), findsOneWidget);
      },
    );

    testWidgets(
      'Multi-Company Tick-Box bill filtering, 12-Col GST PDF, Catalog Hierarchy CRUD, Delivery Process, Route Collections & Mixed Split Cash+Online+Pending',
      (WidgetTester tester) async {
        OrderCatalogService.setHiddenProductIds(const []);
        OrderCatalogService.setTaxonomyOverrides();

        final office = UserModel.getInitialUsers().firstWhere(
          (u) => u.isOffice,
        );
        final driver = UserModel.getInitialUsers().firstWhere(
          (u) => u.isDriver,
        );
        final route = RouteModel(id: 'r_split', name: 'Chakan Route');
        final shop = ShopModel(
          id: 's_split_1',
          name: 'Shree Sai Super Market',
          routeId: route.id,
          routeName: route.name,
          mobileNumber: '9822011223',
          address: 'Main Road Chakan',
        );
        final otherRoute = RouteModel(id: 'r_other', name: 'Other Route');
        final otherShop = ShopModel(
          id: 's_other_route',
          name: 'Other Route Outlet',
          routeId: otherRoute.id,
          routeName: otherRoute.name,
          mobileNumber: '9000000000',
          address: 'Other Road',
        );

        final today = DateTime.now();
        final multiOrder = SalesOrderModel(
          id: 'ord_multi_co',
          orderNumber: 'ORD-MC-01',
          firm: OrderCatalogService.purva,
          routeId: route.id,
          routeName: route.name,
          shopId: shop.id,
          shopName: shop.name,
          shopMobile: shop.mobileNumber,
          orderDate: today,
          salesmanName: 'Akash',
          items: [
            OrderItem(
              productId: 'p_dabur_1',
              productName: 'Dabur Amla 100ml',
              company: 'Dabur',
              category: 'Hair Care',
              subcategory: 'Hair Oils',
              packing: 'Pcs',
              quantity: 10,
              unitsPerCase: 10,
              cases: 1,
              rate: 100,
            ),
            OrderItem(
              productId: 'p_wipro_1',
              productName: 'Santoor Soap 100g',
              company: 'Wipro',
              category: 'PC',
              subcategory: 'Soap',
              packing: 'Pcs',
              quantity: 10,
              unitsPerCase: 10,
              cases: 1,
              rate: 50,
            ),
          ],
          totalAmount: 1500,
          totalQuantity: 20,
        );

        // Older unpaid pending bill on driver's route for Route Pending test
        final oldPendingBill = PendingBillModel(
          id: 'pb_route_old',
          businessName: OrderCatalogService.purva,
          routeId: route.id,
          routeName: route.name,
          shopId: shop.id,
          shopName: shop.name,
          invoiceDate: today.subtract(const Duration(days: 2)),
          deliveryDate: today.subtract(const Duration(days: 2)),
          billNumber: 'PE-OLD-001',
          totalAmount: 10000,
          status: 'pending',
        );
        final otherRouteBill = PendingBillModel(
          id: 'pb_other_route',
          businessName: OrderCatalogService.purva,
          routeId: otherRoute.id,
          routeName: otherRoute.name,
          shopId: otherShop.id,
          shopName: otherShop.name,
          invoiceDate: today.subtract(const Duration(days: 1)),
          deliveryDate: today.subtract(const Duration(days: 1)),
          billNumber: 'PE-OTHER-001',
          totalAmount: 2500,
          status: 'pending',
        );

        final driverWithRoute = UserModel(
          id: driver.id,
          phone: driver.phone,
          name: driver.name,
          role: UserRole.driver,
          password: driver.password,
          assignedRouteIds: [route.id],
          isActive: true,
        );

        SharedPreferences.setMockInitialValues({
          'app_sample_data_initialized_v1': true,
          'app_users_cache_v1': jsonEncode([
            office.toJson(),
            driverWithRoute.toJson(),
          ]),
          'current_logged_in_user_id_v1': office.id,
          'app_routes_v1': [
            jsonEncode(route.toJson()),
            jsonEncode(otherRoute.toJson()),
          ],
          'app_shops_v1': [
            jsonEncode(shop.toJson()),
            jsonEncode(otherShop.toJson()),
          ],
          'app_sales_orders_v1': [jsonEncode(multiOrder.toJson())],
          'app_pending_bills_v1': [
            jsonEncode(oldPendingBill.toJson()),
            jsonEncode(otherRouteBill.toJson()),
          ],
        });

        final auth = AuthProvider();
        await auth.initialize();
        final provider = CollectionProvider();
        await provider.initialize();
        provider.setCurrentUser(office);
        addTearDown(provider.dispose);

        // 1. 12-column GST PDF generates validly
        final sampleSb = SalesBillModel(
          id: 'sb_pdf_12',
          billNumber: 'PE-2612-100',
          firm: OrderCatalogService.purva,
          routeId: route.id,
          routeName: route.name,
          shopId: shop.id,
          shopName: shop.name,
          billDate: today,
          items: const [
            ErpBillLineItem(
              productId: 'p_dabur_1',
              productName: 'Dabur Amla 100ml',
              gstPercent: 18,
              unitsPerCase: 10,
              cases: 1,
              rate: 100,
              unit: 'PCS',
            ),
          ],
          subtotal: 1000,
          totalGst: 180,
          roundOff: 0,
          grandTotal: 1180,
          pendingBillId: 'pb_sb_pdf_12',
        );
        final pdfBytes =
            await SalesInvoicePdfService.generateSalesInvoicePdfBytes(sampleSb);
        expect(utf8.decode(pdfBytes.sublist(0, 4)), equals('%PDF'));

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
            child: const MaterialApp(home: OfficeBillingHubScreen()),
          ),
        );
        await tester.pumpAndSettle();

        // 2. Select order checkbox then Convert Selected to Bill -> test Multi-Company Tick Boxes
        expect(find.text('Convert Order to Bill'), findsNothing);
        await tester.tap(
          find.byKey(const ValueKey('order_to_bill_select_all_checkbox')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('order_to_bill_convert_selected_btn')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('sales_bill_company_tick_Dabur')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('sales_bill_company_tick_Wipro')),
          findsOneWidget,
        );

        // Untick Wipro -> only Dabur product stays visible & billed (1000 vs 1500)
        await tester.tap(
          find.byKey(const ValueKey('sales_bill_company_tick_Wipro')),
        );
        await tester.pumpAndSettle();
        expect(find.textContaining('Dabur Amla 100ml'), findsWidgets);
        expect(
          find.byKey(const ValueKey('save_sales_bill_button')),
          findsOneWidget,
        );
        await tester.tap(find.byIcon(Icons.close));
        await tester.pumpAndSettle();

        // 3. Dedicated Stock & Catalog Hierarchy (Add Company & Category)
        await tester.ensureVisible(find.text('Stock & Catalog'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Stock & Catalog'));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('stock_view_hierarchy_chip')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('hierarchy_add_company_btn')),
          findsOneWidget,
        );
        await tester.tap(
          find.byKey(const ValueKey('hierarchy_add_company_btn')),
        );
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField).last, 'Britannia');
        await tester.tap(find.text('Add Company'));
        await tester.pumpAndSettle();
        expect(OrderCatalogService.getCompanies(), contains('Britannia'));

        // 4. Receipt Collection F6 workspace: mixed ₹3,000 Cash + ₹5,000 UPI -> ₹2,000 Remaining Pending!
        await tester.ensureVisible(find.text('Receipt Collection'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Receipt Collection'));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('erp_receipt_bill_pb_route_old')),
          findsOneWidget,
        );
        await tester.tap(
          find.byKey(const ValueKey('erp_receipt_bill_pb_route_old')),
        );
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('split_cash_input')),
          '3000',
        );
        await tester.enterText(
          find.byKey(const ValueKey('split_upi_input')),
          '5000',
        );
        await tester.pumpAndSettle();
        expect(find.text('₹8,000'), findsWidgets);
        expect(find.text('₹2,000'), findsWidgets);
        await tester.ensureVisible(
          find.byKey(const ValueKey('split_payment_submit_btn')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('split_payment_submit_btn')),
        );
        await tester.pumpAndSettle();

        final updatedOldBill = provider.getPendingBillById('pb_route_old')!;
        expect(updatedOldBill.collectedAmount, equals(8000));
        expect(updatedOldBill.balanceDue, equals(2000));
        expect(updatedOldBill.status, equals('partial'));
        expect(
          provider.collections
              .where((c) => c.paymentMode == PaymentMode.cash)
              .first
              .collectedAmount,
          equals(3000),
        );
        expect(
          provider.collections
              .where((c) => c.paymentMode == PaymentMode.upi)
              .first
              .collectedAmount,
          equals(5000),
        );

        // 5. Delivery Process tab: tracks Delivered / Pending / Cancelled & moves Pending back to Assign with Pending tag
        final sb2 = await provider.createSalesBill(
          SalesBillModel(
            id: 'sb_proc_1',
            billNumber: 'PE-PROC-1',
            firm: OrderCatalogService.purva,
            routeId: route.id,
            routeName: route.name,
            shopId: shop.id,
            shopName: shop.name,
            billDate: today,
            items: sampleSb.items,
            subtotal: 1000,
            totalGst: 180,
            roundOff: 0,
            grandTotal: 1180,
            pendingBillId: 'pb_proc_1',
          ),
          deductStock: false,
        );
        final pbProc = provider.getPendingBillById(sb2.pendingBillId)!;
        await provider.dispatchBillsToDriver(
          bills: [pbProc],
          driver: driverWithRoute,
          dispatchDate: today,
          vehicleNo: 'MH 14 GD 6212',
        );
        await tester.ensureVisible(find.text('Delivery Process'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Delivery Process'));
        await tester.pumpAndSettle();
        expect(find.textContaining('MH 14 GD 6212'), findsWidgets);
        final deliveryHeader = find.byKey(
          const ValueKey('delivery_process_table_header'),
        );
        expect(deliveryHeader, findsOneWidget);
        for (final title in [
          'Date',
          'Invoice No.',
          'Outlet Name',
          'Amount',
          'Status',
          'Vehicle No.',
        ]) {
          expect(
            find.descendant(of: deliveryHeader, matching: find.text(title)),
            findsOneWidget,
          );
        }
        expect(find.text('Out / Re-assign'), findsNothing);
        expect(find.text('Returned'), findsNothing);
        expect(find.text('0%'), findsNothing);
        await tester.tap(find.byKey(const ValueKey('dp_reassign_pb_proc_1')));
        await tester.pumpAndSettle();
        expect(
          provider.getDispatchForBill('pb_proc_1')?.isPendingReassign,
          isTrue,
        );

        // Switch to Delivery Dispatch -> Pending bill appears in Assign list with Pending • Date tag
        await tester.ensureVisible(find.text('Delivery Dispatch (1 Ready)'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Delivery Dispatch (1 Ready)'));
        await tester.pumpAndSettle();
        expect(find.textContaining('Pending • '), findsOneWidget);

        // 6. Driver Login: delivery and assigned-route collection bills are separate tabs.
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(
          'current_logged_in_user_id_v1',
          driverWithRoute.id,
        );
        await auth.initialize();
        provider.setCurrentUser(driverWithRoute);
        await provider.dispatchBillsToDriver(
          bills: [pbProc],
          driver: driverWithRoute,
          dispatchDate: today,
          vehicleNo: 'MH 14 GD 6212',
        );

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: auth),
              ChangeNotifierProvider.value(value: provider),
            ],
            child: const MaterialApp(home: DriverDashboardScreen()),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('driver_delivered_btn_pb_proc_1')),
          findsOneWidget,
        );
        await tester.tap(
          find.byKey(const ValueKey('driver_subtab_route_pending')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('driver_bill_card_pb_route_old')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('driver_paid_btn_pb_route_old')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('driver_delivered_btn_pb_route_old')),
          findsNothing,
        );
        expect(find.text('Other Route Outlet'), findsNothing);
      },
    );

    testWidgets(
      'Single-rate Cadbury stock, no batch controls, and AI No-BG Image Cutout',
      (tester) async {
        // 1. Verify transparent PNG cutout background removal preserves product core while clearing outer background
        final synthetic = img.Image(width: 40, height: 40);
        img.fill(
          synthetic,
          color: img.ColorRgb8(255, 255, 255),
        ); // Pure white studio bg
        img.fillRect(
          synthetic,
          x1: 10,
          y1: 10,
          x2: 30,
          y2: 30,
          color: img.ColorRgb8(102, 45, 145), // Purple Cadbury pack center
        );
        // White inner label text inside purple wrapper (must STAY opaque!)
        img.fillRect(
          synthetic,
          x1: 16,
          y1: 16,
          x2: 24,
          y2: 24,
          color: img.ColorRgb8(255, 255, 255),
        );
        final rawPng = Uint8List.fromList(img.encodePng(synthetic));
        final cutoutBytes =
            ImageCompressHelper.removeBackgroundToTransparentPng(rawPng);
        final decodedCutout = img.decodePng(cutoutBytes)!;
        expect(
          decodedCutout.getPixel(1, 1).a.toInt(),
          equals(0),
        ); // Outer border transparent
        expect(
          decodedCutout.getPixel(12, 12).a.toInt(),
          equals(255),
        ); // Pack opaque
        expect(
          decodedCutout.getPixel(20, 20).a.toInt(),
          equals(255),
        ); // Inner white text opaque!

        // 2. Setup ERP with Office user + Cadbury 10 Rs initially at ₹9.00 (20 UT)
        final office = UserModel.getInitialUsers().firstWhere(
          (u) => u.isOffice,
        );
        final route = RouteModel(id: 'r_chakan', name: 'Chakan');
        final shop = ShopModel(
          id: 's_cad_shop',
          name: 'Ganesh Stores',
          address: 'Main Road',
          mobileNumber: '9876500001',
          routeId: route.id,
          routeName: route.name,
        );
        const cadburyInit = CatalogProduct(
          id: 'p_cad_10',
          name: 'Cadbury Dairy Milk 10 Rs',
          company: 'Cadbury',
          category: 'FC',
          subcategory: 'Chocolate',
          firm: OrderCatalogService.manas,
          purchaseRate: 8.20,
          rate: 9.00,
          mrp: 10.0,
          gstPercent: 18.0,
          stock: 20.0,
          defaultUnit: 'Pcs',
          unitsPerCase: 24,
        );

        SharedPreferences.setMockInitialValues({
          'app_sample_data_initialized_v1': true,
          'current_logged_in_user_id_v1': office.id,
          'app_routes_v1': [jsonEncode(route.toJson())],
          'app_shops_v1': [jsonEncode(shop.toJson())],
          'app_custom_products_v1': [jsonEncode(cadburyInit.toJson())],
        });

        final auth = AuthProvider();
        final provider = CollectionProvider();
        await auth.initialize();
        await provider.initialize();
        addTearDown(provider.dispose);
        // The one-time Manas reset clears stored custom Manas items; re-add
        // this fixture afterwards so the purchase/stock assertions below hold.
        await provider.addCustomProduct(cadburyInit);

        // Purchases update one product rate and add to the same stock balance.
        await provider.savePurchaseBill(
          PurchaseBillModel(
            id: 'pur_cad_930',
            billNumber: 'PUR-CAD-01',
            firm: OrderCatalogService.manas,
            supplierName: 'Mondelez Depot',
            purchaseDate: DateTime.now(),
            items: const [
              ErpBillLineItem(
                productId: 'p_cad_10',
                productName: 'Cadbury Dairy Milk 10 Rs',
                company: 'Cadbury',
                category: 'FC',
                subcategory: 'Chocolate',
                packing: 'Pcs',
                unit: 'Pcs',
                unitsPerCase: 24,
                cases: 1,
                units: 6, // 30 UT
                mrp: 10.0,
                rate: 8.50,
                gstPercent: 18.0,
              ),
            ],
            subtotal: 255.0,
            totalGst: 45.9,
            grandTotal: 300.9,
          ),
          saleRateOverridesByItemKey: {OrderItem.cartKeyFor('p_cad_10'): 9.30},
        );

        // The latest purchase rate becomes the single product rate.
        await provider.savePurchaseBill(
          PurchaseBillModel(
            id: 'pur_cad_700',
            billNumber: 'PUR-CAD-02',
            firm: OrderCatalogService.manas,
            supplierName: 'Scheme Clearance',
            purchaseDate: DateTime.now(),
            items: const [
              ErpBillLineItem(
                productId: 'p_cad_10',
                productName: 'Cadbury Dairy Milk 10 Rs',
                company: 'Cadbury',
                category: 'FC',
                subcategory: 'Chocolate',
                packing: 'Pcs',
                unit: 'Pcs',
                unitsPerCase: 24,
                cases: 0,
                units: 10,
                mrp: 10.0,
                rate: 6.40,
                gstPercent: 18.0,
              ),
            ],
            subtotal: 64.0,
            totalGst: 11.52,
            grandTotal: 75.52,
          ),
          saleRateOverridesByItemKey: {OrderItem.cartKeyFor('p_cad_10'): 7.00},
        );

        final multiBatchProd = OrderCatalogService.findProductById('p_cad_10')!;
        expect(multiBatchProd.batches, isEmpty);
        expect(multiBatchProd.maintainInBatches, isFalse);
        expect(multiBatchProd.stock, equals(60.0));
        expect(multiBatchProd.rate, equals(7.00));
        expect(multiBatchProd.purchaseRate, equals(6.40));

        // 4. Stock and sales screens no longer expose batch controls.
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
            child: const MaterialApp(home: OfficeBillingHubScreen()),
          ),
        );
        await tester.pumpAndSettle();
        await switchErpFirm(tester, OrderCatalogService.manas);

        // Stock & Catalog keeps the product, without batch controls.
        await tester.ensureVisible(find.text('Stock & Catalog'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Stock & Catalog'));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('stock_manage_batches_p_cad_10')),
          findsNothing,
        );

        // Sales Billing adds and deducts stock against the product balance.
        await tester.ensureVisible(find.text('Sales Billing (0)'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Sales Billing (0)'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Manual Sales Bill').last);
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const ValueKey('tally_sales_item_search')),
          'Cadbury Dairy Milk 10 Rs',
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.textContaining('CADBURY DAIRY MILK 10 RS Rs.10 CL24').last,
        );
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('alloc_cs_field')),
          '1',
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('alloc_confirm_btn')));
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey('sales_row_batch_0')), findsNothing);

        expect(
          find.byKey(const ValueKey('save_sales_bill_button')),
          findsOneWidget,
        );
        await tester.tap(find.byKey(const ValueKey('save_sales_bill_button')));
        await tester.pumpAndSettle();
        // Print popup -> Choose No (New Bill)
        if (find.text('No (New Bill)').evaluate().isNotEmpty) {
          await tester.tap(find.text('No (New Bill)'));
          await tester.pumpAndSettle();
        }

        // The sale reduces the consolidated balance, without changing its rate.
        final afterSale = OrderCatalogService.findProductById('p_cad_10')!;
        expect(afterSale.batches, isEmpty);
        expect(afterSale.stock, equals(36.0));
        expect(afterSale.rate, equals(7.00));
        expect(provider.salesBills.length, equals(1));
        expect(provider.salesBills.first.items.first.batchNo, isNull);
        final pdfBytes =
            await SalesInvoicePdfService.generateSalesInvoicePdfBytes(
              provider.salesBills.first,
            );
        expect(pdfBytes.length, greaterThan(500));

        // 5. Verify AddProductDialog removes AI Cutout options and keeps clean Gallery/URL manual upload
        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: auth),
              ChangeNotifierProvider.value(value: provider),
            ],
            child: const MaterialApp(
              home: Scaffold(
                body: AddProductDialog(enableSchemeAndStock: true),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('AI Cutout (No BG)'), findsNothing);
        expect(find.text('AI Key'), findsNothing);
        expect(find.text('Gallery'), findsOneWidget);
        expect(find.text('URL'), findsOneWidget);

        await tester.enterText(
          find.byKey(const ValueKey('add_prod_name_field')),
          'Cadbury Shots 2 Rs',
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('add_prod_save_btn')));
        await tester.pumpAndSettle();

        final savedProd = OrderCatalogService.allProducts
            .where((p) => p.name == 'Cadbury Shots 2 Rs')
            .firstOrNull;
        expect(savedProd, isNotNull);
        expect(ImageCompressHelper.isPngBytes(cutoutBytes), isTrue);
      },
    );

    testWidgets(
      'Order Login shows GST-added Sale Rate (no Purchase Price/Margin), converts numeric Scheme to %, calculates net GST totals, and carries Scheme into Bill Disc% & PDF (1 cv)',
      (tester) async {
        final route = RouteModel(id: 'r_chakan', name: 'Chakan');
        final shop = ShopModel(
          id: 's_anbik',
          name: 'ANBIK TRADERS',
          address: 'Chakan',
          mobileNumber: '9822001122',
          routeId: route.id,
          routeName: route.name,
        );
        const fenaProd = CatalogProduct(
          id: 'cust_fena_scheme_test',
          name: 'Fena Scheme Test Pack',
          company: 'Fena',
          category: 'Home Care',
          subcategory: 'Detergent',
          firm: OrderCatalogService.purva,
          packing: '24/CS',
          mrp: 15.0,
          rate: 10.0,
          purchaseRate: 8.5,
          gstPercent: 18.0,
          hsnCode: '34029099',
          unitsPerCase: 24,
          stock: 100.0,
          margin: '15%',
        );
        final orderUser = UserModel(
          id: 'u_order_scheme',
          phone: 'order_sch',
          name: 'Order User',
          role: UserRole.order,
          password: 'p',
          assignedRouteIds: [route.id],
        );

        SharedPreferences.setMockInitialValues({
          'app_sample_data_initialized_v1': true,
          'app_users_cache_v1': jsonEncode([orderUser.toJson()]),
          'current_logged_in_user_id_v1': orderUser.id,
          'app_routes_v1': [jsonEncode(route.toJson())],
          'app_shops_v1': [jsonEncode(shop.toJson())],
          'app_custom_products_v1': [jsonEncode(fenaProd.toJson())],
        });

        final auth = AuthProvider();
        final provider = CollectionProvider();
        await auth.initialize();
        await provider.initialize();
        provider.setCurrentUser(auth.currentUser);

        tester.view.physicalSize = const Size(480, 900);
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
              home: OutletOrderBookingScreen(
                shop: shop,
                selectedDate: DateTime(2026, 12, 6),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // A misspelling still finds the intended order-entry product.
        await tester.tap(find.byTooltip('Search SKU'));
        await tester.pumpAndSettle();
        final orderSearch = find.widgetWithText(
          TextField,
          'Search SKU / Product name...',
        );
        await tester.enterText(orderSearch, 'fena rs 90');
        await tester.pumpAndSettle();
        expect(
          find.byWidgetPredicate(
            (widget) =>
                widget is Text &&
                (widget.data ?? '').toUpperCase().contains('RS.90 CL25'),
          ),
          findsWidgets,
        );
        expect(find.textContaining('RS.10 CL72'), findsNothing);

        await tester.enterText(orderSearch, 'Fena Scheme Tesst Pack');
        await tester.pumpAndSettle();

        // Shows GST-inclusive Sale Rate 11.80 (10 * 1.18) + Stock: 100; hides GST% badge, Purchase Price, Unit Price & Margin
        expect(find.text('Sale Rate 11.80'), findsOneWidget);
        expect(find.textContaining('Net Rate'), findsNothing);
        expect(find.text('GST 18%'), findsNothing);
        expect(find.text('Stock: 100'), findsOneWidget);
        expect(find.textContaining('Purchase Price'), findsNothing);
        expect(find.textContaining('Unit Price'), findsNothing);
        expect(find.textContaining('Margin'), findsNothing);

        // Enter Scheme % BEFORE quantity: 5 -> treated as 5%, then CS = 1
        // 24 UT * Rs 10 = Rs 240 base; -5% = Rs 228 taxable; +18% GST = Rs 269.04 net bill!
        final cardSchemeField = find.byKey(
          const ValueKey('order_scheme_input_cust_fena_scheme_test'),
        );
        final cardCsField = find.byKey(
          const ValueKey('order_cs_input_cust_fena_scheme_test'),
        );
        await tester.enterText(cardSchemeField, '5');
        await tester.pumpAndSettle();
        expect(find.text('Net Rate 11.21'), findsOneWidget);
        await tester.enterText(cardCsField, '1');
        await tester.pumpAndSettle();

        // Live footer updates to GST-inclusive net total 269
        expect(find.text('Total: 269', findRichText: true), findsOneWidget);

        // Go to Submit Order tab & check Sale Rate, Scheme 5%, Amount 269.04
        await tester.tap(find.byTooltip('Review & Submit Order'));
        await tester.pumpAndSettle();
        expect(find.text('Sale Rate'), findsOneWidget);
        expect(find.text('11.80'), findsOneWidget);
        expect(find.text('Scheme'), findsOneWidget);
        expect(find.text('5%'), findsOneWidget);
        expect(find.text('269.04'), findsWidgets);

        // Submit the order & verify persisted SalesOrderModel + LIVE STOCK deduction (100 -> 76)
        await tester.tap(find.widgetWithText(ElevatedButton, 'Submit Order'));
        await tester.pumpAndSettle();

        final bookedOrder = provider.salesOrders.firstWhere(
          (o) => o.shopId == shop.id,
        );
        expect(bookedOrder.salesmanPhone, orderUser.phone);
        expect(bookedOrder.items.single.discountPercent, equals(5.0));
        expect(bookedOrder.items.single.gstPercent, equals(18.0));
        expect(bookedOrder.items.single.grossSubtotal, equals(240.0));
        expect(bookedOrder.items.single.taxableSubtotal, closeTo(228.0, 0.01));
        expect(bookedOrder.items.single.subtotal, closeTo(269.04, 0.01));
        expect(bookedOrder.totalAmount, closeTo(269.04, 0.01));

        // Live stock reduced from 100 -> 76 immediately after order booking!
        expect(
          OrderCatalogService.getLiveStock('cust_fena_scheme_test'),
          equals(76.0),
        );
        expect(
          OrderCatalogService.getBaseStock('cust_fena_scheme_test'),
          equals(100.0),
        );

        // Convert Order to Sales Bill -> carries discountPercent into Disc% & taxable/GST/HSN calculations
        final billItems = provider.buildBillItemsFromOrder(bookedOrder);
        expect(billItems.single.discountPercent, equals(5.0));
        expect(billItems.single.gstPercent, equals(18.0));
        expect(billItems.single.hsnCode, equals('34029099'));
        expect(billItems.single.taxableAmount, closeTo(228.0, 0.01));
        expect(billItems.single.gstAmount, closeTo(41.04, 0.01));

        final bill = await provider.convertOrderToBill(
          order: bookedOrder,
          items: billItems,
          invoiceNumber: 'INV-SCH-01',
          billDate: DateTime(2026, 12, 6),
        );
        expect(bill.salesmanPhone, orderUser.phone);
        expect(bill.items.single.discountPercent, equals(5.0));
        expect(bill.subtotal, closeTo(228.0, 0.01));
        // After converting to Billed invoice, stock remains 76 (no double deduction!)
        expect(
          OrderCatalogService.getLiveStock('cust_fena_scheme_test'),
          equals(76.0),
        );

        // Verify Bill Builder opens with Disc% prefilled to 5 and PDF Tax Invoice renders cleanly
        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: auth),
              ChangeNotifierProvider.value(value: provider),
            ],
            child: MaterialApp(
              home: Scaffold(body: ErpSalesInvoiceBuilder(existingBill: bill)),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('5'), findsWidgets);

        final pdfBytes =
            await SalesInvoicePdfService.generateSalesInvoicePdfBytes(bill);
        expect(pdfBytes, isNotEmpty);
        final xml = TallyIntegrationService.generateSalesBillsXml(
          bills: [bill],
          companyName: OrderCatalogService.purva,
        );
        expect(xml, contains('<DISCOUNT>5.00</DISCOUNT>'));
      },
    );

    test(
      'Live Order Stock Deduction drops 150 -> 0 immediately on booking, avoids self-block on bill convert, and restores on delete',
      () async {
        SharedPreferences.setMockInitialValues({
          'app_sample_data_initialized_v1': true,
        });
        final provider = CollectionProvider();
        await provider.initialize();
        addTearDown(provider.dispose);

        const nipId = 'purva_fena_dishwash_nip_dishwash_bar';
        final nipProd = OrderCatalogService.findProductById(nipId)!;
        final nipVar = nipProd.variants.first;
        await provider.adjustProductVariantStock(
          productId: nipId,
          variantLabel: nipVar.label,
          newStockUnits: 150.0,
        );
        expect(
          OrderCatalogService.getLiveStock(nipId, variantLabel: nipVar.label),
          equals(150.0),
        );

        final ord = SalesOrderModel(
          id: 'ord_live_150',
          orderNumber: 'ORD-LIVE-150',
          firm: OrderCatalogService.purva,
          routeId: 'r1',
          routeName: 'Chakan',
          shopId: 's1',
          shopName: 'Anbik Traders',
          shopMobile: '9822001122',
          salesmanName: 'Akash',
          orderDate: DateTime(2026, 12, 6),
          items: [
            OrderItem(
              productId: nipId,
              productName: '${nipProd.name} (${nipVar.label})',
              company: 'Fena',
              category: nipProd.category,
              subcategory: nipProd.subcategory,
              packing: nipVar.label,
              rate: nipVar.rate,
              gstPercent: nipVar.gstPercent,
              quantity: 150,
              cases: 150 ~/ nipVar.unitsPerCase,
              units: 150 % nipVar.unitsPerCase,
              unitsPerCase: nipVar.unitsPerCase,
              variantLabel: nipVar.label,
            ),
          ],
          totalAmount: 150 * nipVar.saleRateWithGst,
          totalQuantity: 150,
        );
        await provider.addSalesOrder(ord);

        // Immediately drops live available stock 150 -> 0 while physical godown stock stays 150
        expect(
          OrderCatalogService.getLiveStock(nipId, variantLabel: nipVar.label),
          equals(0.0),
        );
        expect(
          OrderCatalogService.getLiveStock(
            nipId,
            variantLabel: nipVar.label,
            excludingOrderId: ord.id,
          ),
          equals(150.0),
        );
        // Converting this same order still builds bill lines (no self-block)
        expect(
          provider.buildBillItemsFromOrder(ord, removeZeros: true).length,
          equals(1),
        );

        // Canceling unbilled order preserves it while releasing its reservation.
        expect(
          await provider.cancelSalesOrder(ord.id),
          SalesCancellationResult.cancelled,
        );
        expect(
          OrderCatalogService.getLiveStock(nipId, variantLabel: nipVar.label),
          equals(150.0),
        );
        expect(
          provider.salesOrders.firstWhere((o) => o.id == ord.id).status,
          equals('Cancelled'),
        );
      },
    );

    test(
      'Firm-scoped companies never leak across Purva & Manas, and invoice PDF shows both contact numbers',
      () async {
        SharedPreferences.setMockInitialValues({
          'app_sample_data_initialized_v1': true,
        });
        final provider = CollectionProvider();
        await provider.initialize();
        addTearDown(provider.dispose);

        await provider.addCatalogCompany(
          'PurvaOnlyCo',
          firm: OrderCatalogService.purva,
        );
        expect(
          OrderCatalogService.getCompanies(OrderCatalogService.purva),
          contains('PurvaOnlyCo'),
        );
        expect(
          OrderCatalogService.getCompanies(OrderCatalogService.manas),
          isNot(contains('PurvaOnlyCo')),
        );
        expect(
          OrderCatalogService.getCompanies(OrderCatalogService.purva),
          isNot(contains('Dabur')),
        );
        expect(
          OrderCatalogService.getCompanies(OrderCatalogService.manas),
          isNot(contains('Emami')),
        );

        // 70 Pcs case bill -> generates valid PDF cleanly with (1 cv) formatter support
        final bill70 = SalesBillModel(
          id: 'sb_cv_70',
          billNumber: 'PE-CV-70',
          firm: OrderCatalogService.purva,
          routeId: 'r1',
          routeName: 'Chakan',
          shopId: 's1',
          shopName: 'Anbik Traders',
          salesmanName: 'Akash',
          salesmanPhone: '9876543210',
          billDate: DateTime(2026, 12, 6),
          items: const [
            ErpBillLineItem(
              productId: 'cust_70_case',
              productName:
                  'FENA DISHWASH BAR 70 PCS LONG DESCRIPTION FOR ADAPTIVE A4 COLUMN WIDTH',
              company: 'Fena',
              category: 'Home Care',
              subcategory: 'Detergents',
              unit: 'Pcs',
              unitsPerCase: 70,
              cases: 1,
              units: 0,
              rate: 10.0,
              discountPercent: 2.0,
              gstPercent: 18.0,
              hsnCode: '34029099',
            ),
          ],
          subtotal: 686.0,
          totalGst: 123.48,
          grandTotal: 809.48,
          pendingBillId: 'pb_cv_70',
        );
        final savedOrder = SalesOrderModel(
          id: 'ord_phone_roundtrip',
          orderNumber: 'ORD-PHONE',
          firm: OrderCatalogService.purva,
          routeId: 'r1',
          routeName: 'Chakan',
          shopId: 's1',
          shopName: 'Anbik Traders',
          shopMobile: '',
          salesmanName: 'Akash',
          salesmanPhone: '9876543210',
          orderDate: DateTime(2026, 12, 6),
          items: const [],
          totalAmount: 0,
          totalQuantity: 0,
        );
        expect(
          SalesOrderModel.fromJson(savedOrder.toJson()).salesmanPhone,
          '9876543210',
        );
        expect(
          SalesBillModel.fromJson(bill70.toJson()).salesmanPhone,
          '9876543210',
        );
        final pdfBytes =
            await SalesInvoicePdfService.generateSalesInvoicePdfBytes(bill70);
        expect(utf8.decode(pdfBytes.sublist(0, 4)), equals('%PDF'));

        // Decompress FlateDecode PDF streams to verify "70 Pcs" + "(1 cv)" text rendered
        final rawLatin1 = latin1.decode(pdfBytes);
        final streamBuffer = StringBuffer();
        for (final m in RegExp(
          r'stream\r?\n([\s\S]*?)\r?\nendstream',
        ).allMatches(rawLatin1)) {
          final rawChunk = latin1.encode(m.group(1)!);
          try {
            streamBuffer.write(latin1.decode(zlib.decode(rawChunk)));
          } catch (_) {
            streamBuffer.write(m.group(1)!);
          }
        }
        final pdfText = RegExp(r'\[\(((?:\\.|[^)\\])*)\)\]TJ')
            .allMatches(streamBuffer.toString())
            .map(
              (m) => m.group(1)!.replaceAll(r'\(', '(').replaceAll(r'\)', ')'),
            )
            .join(' ');
        expect(pdfText, contains('70 PCS'));
        expect(pdfText, contains('(1 cv)'));
        expect(pdfText, contains('FENA DISHWASH BAR 70 PCS'));
        expect(pdfText, contains('8459671694'));
        expect(pdfText, contains('9876543210'));
        final twoUpPdfBytes =
            await SalesInvoicePdfService.generateSalesInvoicePdfBytes(
              bill70,
              twoUpLandscape: true,
            );
        expect(utf8.decode(twoUpPdfBytes.sublist(0, 4)), equals('%PDF'));
      },
    );

    testWidgets(
      'Order Login Scheme ₹ mode sets target selling price per Case (e.g. ₹500/CS), converts to exact Disc%, and prints only % in Bill Disc col',
      (tester) async {
        final route = RouteModel(id: 'r1', name: 'Chakan');
        final shop = ShopModel(
          id: 's_amt_sch',
          name: 'Nilesh Super Market',
          address: 'Chakan',
          mobileNumber: '9988776655',
          routeId: route.id,
          routeName: route.name,
        );
        // Sale Rate incl 18% GST = 26.67; 24/CS = 640.08/CS -> target Rs 500/CS = 21.8848% disc
        const baseRate = 26.67 / 1.18;
        const custProd = CatalogProduct(
          id: 'cust_nip_case_rate',
          name: 'Nip Case Rate Test Bar',
          company: 'Fena',
          firm: OrderCatalogService.purva,
          category: 'Home Care',
          subcategory: 'Dishwash',
          packing: '₹30 • 24/CS',
          mrp: 30.0,
          rate: baseRate,
          purchaseRate: 19.0,
          gstPercent: 18.0,
          hsnCode: '34029099',
          unitsPerCase: 24,
          stock: 500.0,
        );
        final orderUser = UserModel(
          id: 'u_order_amt_sch',
          phone: 'order_amt_sch',
          name: 'Order User',
          role: UserRole.order,
          password: 'p',
          assignedRouteIds: [route.id],
        );

        SharedPreferences.setMockInitialValues({
          'app_sample_data_initialized_v1': true,
          'app_users_cache_v1': jsonEncode([orderUser.toJson()]),
          'current_logged_in_user_id_v1': orderUser.id,
          'app_routes_v1': [jsonEncode(route.toJson())],
          'app_shops_v1': [jsonEncode(shop.toJson())],
          'app_custom_products_v1': [jsonEncode(custProd.toJson())],
        });

        final auth = AuthProvider();
        final provider = CollectionProvider();
        await auth.initialize();
        await provider.initialize();
        provider.setCurrentUser(auth.currentUser);
        addTearDown(auth.dispose);
        addTearDown(provider.dispose);

        tester.view.physicalSize = const Size(360, 820);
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
              home: OutletOrderBookingScreen(
                shop: shop,
                selectedDate: DateTime(2026, 12, 6),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byTooltip('Search SKU'));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.widgetWithText(TextField, 'Search SKU / Product name...'),
          'Nip Case Rate Test Bar',
        );
        await tester.pumpAndSettle();

        // Switch Scheme field from % -> ₹/CS mode using the enlarged mobile-friendly toggle
        final amtToggleFinder = find.byKey(
          const ValueKey('order_scheme_mode_amt_cust_nip_case_rate'),
        );
        final toggleSize = tester.getSize(amtToggleFinder);
        expect(toggleSize.height, greaterThanOrEqualTo(32.0));
        expect(toggleSize.width, greaterThanOrEqualTo(44.0));
        await tester.tap(amtToggleFinder);
        await tester.pumpAndSettle();

        // Enter ₹500 per case (sell 24 UT case for ₹500 instead of ₹640.08 -> 21.88% disc!)
        final schField = find.byKey(
          const ValueKey('order_scheme_input_cust_nip_case_rate'),
        );
        final csField = find.byKey(
          const ValueKey('order_cs_input_cust_nip_case_rate'),
        );
        await tester.enterText(schField, '500');
        await tester.pumpAndSettle();
        expect(find.text('Net Rate 20.83'), findsOneWidget);
        await tester.enterText(csField, '1');
        await tester.pumpAndSettle();

        expect(find.text('Case ₹500/CS • Disc 21.88%'), findsOneWidget);
        expect(find.textContaining('500', findRichText: true), findsWidgets);

        // Increase to 2 CS -> 2 cases * ₹500 = ₹1,000 exact!
        await tester.enterText(csField, '2');
        await tester.pumpAndSettle();
        expect(find.textContaining('1000', findRichText: true), findsOneWidget);

        // Toggle ₹ -> % converts 500/640.08 -> 21.88% in input box, then back to ₹/CS with 500
        await tester.tap(
          find.byKey(
            const ValueKey('order_scheme_mode_pct_cust_nip_case_rate'),
          ),
        );
        await tester.pumpAndSettle();
        final pctText = tester.widget<TextField>(schField).controller!.text;
        expect(pctText, equals('21.88'));

        await tester.tap(
          find.byKey(
            const ValueKey('order_scheme_mode_amt_cust_nip_case_rate'),
          ),
        );
        await tester.pumpAndSettle();
        await tester.enterText(schField, '500');
        await tester.enterText(csField, '1');
        await tester.pumpAndSettle();

        // Review & Submit -> Scheme column shows ONLY percent (21.88%), never ₹500/cs!
        await tester.tap(find.byTooltip('Review & Submit Order'));
        await tester.pumpAndSettle();
        expect(find.text('21.88%'), findsOneWidget);
        expect(find.textContaining('500/cs'), findsNothing);
        expect(find.text('500.00'), findsWidgets);

        await tester.tap(find.widgetWithText(ElevatedButton, 'Submit Order'));
        await tester.pumpAndSettle();

        final bookedOrder = provider.salesOrders.firstWhere(
          (o) => o.shopId == shop.id,
        );
        expect(bookedOrder.items.single.schemePerCase, equals(500.0));
        expect(
          bookedOrder.items.single.discountPercent,
          closeTo(21.8848, 0.001),
        );
        expect(bookedOrder.totalAmount, closeTo(500.0, 0.01));

        // Edit saved order restores ₹/CS mode with 500
        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: auth),
              ChangeNotifierProvider.value(value: provider),
            ],
            child: MaterialApp(
              key: const ValueKey('edit_amt_order_app'),
              home: OutletOrderBookingScreen(
                key: const ValueKey('edit_amt_order_screen'),
                shop: shop,
                selectedDate: DateTime(2026, 12, 6),
                existingOrder: bookedOrder,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Search SKU'));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.widgetWithText(TextField, 'Search SKU / Product name...'),
          'Nip Case Rate Test Bar',
        );
        await tester.pumpAndSettle();
        expect(
          tester.widget<TextField>(schField).controller!.text,
          equals('500'),
        );
        expect(find.text('Case ₹500/CS • Disc 21.88%'), findsOneWidget);

        // Convert to Tax Invoice PDF -> Disc% prints ONLY 21.88% (never 500 in Disc), Total Amt = 500.00
        final billItems = provider.buildBillItemsFromOrder(bookedOrder);
        final bill = await provider.convertOrderToBill(
          order: bookedOrder,
          items: billItems,
          invoiceNumber: 'PE-AMT-SCH-01',
          billDate: DateTime(2026, 12, 6),
        );
        final pdfBytes =
            await SalesInvoicePdfService.generateSalesInvoicePdfBytes(bill);
        final rawLatin1 = latin1.decode(pdfBytes);
        final streamBuffer = StringBuffer();
        for (final m in RegExp(
          r'stream\r?\n([\s\S]*?)\r?\nendstream',
        ).allMatches(rawLatin1)) {
          try {
            streamBuffer.write(
              latin1.decode(zlib.decode(latin1.encode(m.group(1)!))),
            );
          } catch (_) {
            streamBuffer.write(m.group(1)!);
          }
        }
        final pdfText = RegExp(r'\[\(((?:\\.|[^)\\])*)\)\]TJ')
            .allMatches(streamBuffer.toString())
            .map(
              (m) => m.group(1)!.replaceAll(r'\(', '(').replaceAll(r'\)', ')'),
            )
            .join(' ');
        expect(pdfText, contains('21.88%'));
        expect(pdfText, contains('24 PCS'));
        expect(pdfText, contains('(1 cv)'));
        expect(pdfText, contains('500.00'));
      },
    );

    test(
      'TallyDateParser parses standard Indian/Tally keyboard date formats & rejects invalid calendar dates',
      () {
        expect(TallyDateParser.parse('06-12-2026'), DateTime(2026, 12, 6));
        expect(TallyDateParser.parse('6/12/26'), DateTime(2026, 12, 6));
        expect(TallyDateParser.parse('06122026'), DateTime(2026, 12, 6));
        expect(TallyDateParser.parse('061226'), DateTime(2026, 12, 6));
        expect(TallyDateParser.parse('06-Dec-2026'), DateTime(2026, 12, 6));
        expect(TallyDateParser.parse('31-02-2026'), isNull);
        expect(TallyDateParser.parse(''), isNull);
      },
    );

    testWidgets(
      'Tally Prime Ledger Creation & Alteration: GSTIN Fetch, 34 Accounting Groups, Tally Ledgers Browser & Persistence',
      (tester) async {
        final office = UserModel.getInitialUsers().firstWhere(
          (u) => u.isOffice,
        );
        final route = RouteModel(id: 'r_chakan', name: 'Chakan');

        SharedPreferences.setMockInitialValues({
          'app_sample_data_initialized_v1': true,
          'app_users_cache_v1': jsonEncode([office.toJson()]),
          'current_logged_in_user_id_v1': office.id,
          'app_routes_v1': [jsonEncode(route.toJson())],
        });

        final auth = AuthProvider();
        await auth.initialize();
        final provider = CollectionProvider();
        await provider.initialize();
        addTearDown(provider.dispose);
        addTearDown(auth.dispose);
        addTearDown(() => PurchaseBillAiService.clearSavedItemChoicesForTest());

        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: auth),
              ChangeNotifierProvider.value(value: provider),
            ],
            child: const MaterialApp(home: OfficeBillingHubScreen()),
          ),
        );
        await tester.pumpAndSettle();

        // 1. Open Tally Ledger Creation via Gateway Alt+P button
        await tester.tap(find.byKey(const ValueKey('erp_add_party_btn')));
        await tester.pumpAndSettle();
        expect(find.text('Ledger Creation (Secondary)'), findsOneWidget);
        expect(find.text('List of Groups'), findsOneWidget);
        expect(find.text('Mailing Details'), findsOneWidget);
        expect(find.text('Banking Details'), findsOneWidget);
        expect(find.text('Tax Registration Details'), findsOneWidget);

        // Pick Sundry Creditors from List of Groups
        await tester.tap(find.text('Sundry Creditors').last);
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('add_party_name_field')),
          'Shree Sai Enterprises',
        );
        await tester.enterText(
          find.byKey(const ValueKey('add_party_gstin_field')),
          '27BDSPJ7659L1Z3',
        );
        await tester.tap(
          find.byKey(const ValueKey('add_party_fetch_gstin_btn')),
        );
        await tester.pumpAndSettle();

        // L: Fetch populates PAN & State automatically from GSTIN
        expect(find.textContaining('BDSPJ7659L'), findsWidgets);
        expect(find.text('Maharashtra'), findsWidgets);

        await tester.enterText(
          find.byKey(const ValueKey('add_party_opening_bal_field')),
          '15000',
        );
        await tester.tap(find.byKey(const ValueKey('add_party_save_btn')));
        await tester.pumpAndSettle();

        final savedCreditor = provider.tallyLedgers
            .where((l) => l.name == 'Shree Sai Enterprises')
            .firstOrNull;
        expect(savedCreditor, isNotNull);
        expect(savedCreditor!.groupName, TallyLedgerGroups.sundryCreditors);
        expect(savedCreditor.panNo, 'BDSPJ7659L');
        expect(savedCreditor.openingBalance, 15000.0);
        expect(savedCreditor.openingBalanceDrCr, 'Cr');
        expect(
          provider.purchaseParties.any(
            (p) => p.name == 'Shree Sai Enterprises',
          ),
          isTrue,
        );

        // 2. Open Stock & Catalog -> Tally Ledgers & Groups -> Create Capital Account Ledger & Alter it
        await tester.ensureVisible(find.text('Stock & Catalog'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Stock & Catalog'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('stock_view_ledgers_chip')));
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const ValueKey('ledger_browser_create_btn')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Capital Account').last);
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('add_party_name_field')),
          'Purva Capital A/c',
        );
        await tester.tap(find.byKey(const ValueKey('add_party_save_btn')));
        await tester.pumpAndSettle();

        expect(find.text('Purva Capital A/c'), findsOneWidget);

        // Alter Purva Capital A/c
        await tester.tap(find.text('Purva Capital A/c'));
        await tester.pumpAndSettle();
        expect(find.text('Ledger Alteration'), findsOneWidget);
        await tester.enterText(
          find.byKey(const ValueKey('add_party_alias_field')),
          'CAP-01',
        );
        await tester.tap(find.byKey(const ValueKey('add_party_save_btn')));
        await tester.pumpAndSettle();

        final reloadedLedgers = await StorageService().loadTallyLedgers();
        expect(
          reloadedLedgers.any(
            (l) =>
                l.name == 'Purva Capital A/c' &&
                l.alias == 'CAP-01' &&
                l.groupName == 'Capital Account',
          ),
          isTrue,
        );
      },
    );

    testWidgets(
      'Tally Prime Stock Item Creation: 1 CV = 60 PCS, HSN/SAC, 18% GST, Opening Balance auto-Value & Firm switch',
      (tester) async {
        final office = UserModel.getInitialUsers().firstWhere(
          (u) => u.isOffice,
        );
        SharedPreferences.setMockInitialValues({
          'app_sample_data_initialized_v1': true,
          'app_users_cache_v1': jsonEncode([office.toJson()]),
          'current_logged_in_user_id_v1': office.id,
        });

        final auth = AuthProvider();
        await auth.initialize();
        final provider = CollectionProvider();
        await provider.initialize();
        addTearDown(provider.dispose);
        addTearDown(auth.dispose);
        addTearDown(() => PurchaseBillAiService.clearSavedItemChoicesForTest());

        tester.view.physicalSize = const Size(1280, 800);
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
              home: Scaffold(
                body: AddProductDialog(enableSchemeAndStock: true),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Stock Item Creation'), findsOneWidget);
        expect(find.text('Statutory Details'), findsOneWidget);
        expect(find.text('HSN/SAC & Related Details'), findsOneWidget);
        expect(find.text('GST Rate & Related Details'), findsOneWidget);
        expect(find.text('Opening Balance'), findsOneWidget);

        await tester.enterText(
          find.byKey(const ValueKey('add_prod_name_field')),
          'REFRESHING BABY SOAP 125G Rs.100 CL60',
        );
        await tester.enterText(
          find.byKey(const ValueKey('add_prod_alias_field')),
          'CL60',
        );
        await tester.enterText(
          find.byKey(const ValueKey('add_prod_upc_field')),
          '60',
        );
        await tester.enterText(
          find.byKey(const ValueKey('add_prod_hsn_field')),
          '34011110',
        );
        // Select 18 % GST slab from contextual GST panel
        await tester.tap(find.byKey(const ValueKey('add_prod_gst_selector')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('18 %').last);
        await tester.pumpAndSettle();

        // Enter Opening Balance 120 PCS -> displays (2 CV) and auto-computes Value = 6645.60
        await tester.enterText(
          find.byKey(const ValueKey('add_prod_stock_field')),
          '120',
        );
        await tester.enterText(
          find.byKey(const ValueKey('add_prod_pur_rate')),
          '55.38',
        );
        await tester.pumpAndSettle();
        expect(find.text('(2 CV)'), findsOneWidget);
        final valField = tester.widget<TextFormField>(
          find.byKey(const ValueKey('add_prod_opening_val')),
        );
        expect(valField.controller!.text, '6645.60');

        // Toggle Firm to MANAS SALES & Save via A: Accept
        await tester.tap(find.byKey(const ValueKey('add_prod_firm_toggle')));
        await tester.pumpAndSettle();
        expect(find.textContaining('MANAS SALES'), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('add_prod_save_btn')));
        await tester.pumpAndSettle();

        final saved = provider.customProducts
            .where((p) => p.name == 'REFRESHING BABY SOAP 125G Rs.100 CL60')
            .firstOrNull;
        expect(saved, isNotNull);
        expect(saved!.firm, OrderCatalogService.manas);
        expect(saved.code, 'CL60');
        expect(saved.unitsPerCase, 60);
        expect(saved.alternateUnit, 'CV');
        expect(saved.hsnCode, '34011110');
        expect(saved.gstPercent, 18.0);
        expect(saved.stock, 120.0);
        expect(saved.purchaseRate, 55.38);
      },
    );

    testWidgets(
      'Purchase Inv No and Invoice Date start blank, block save until entered manually, parse typed keyboard date, and Day Book hides Payment Receipts',
      (tester) async {
        final office = UserModel.getInitialUsers().firstWhere(
          (u) => u.isOffice,
        );
        final route = RouteModel(id: 'r_wada', name: 'Wada Road');
        final shop = ShopModel(
          id: 's_smart',
          name: 'S Mart',
          address: 'Wada Road',
          mobileNumber: '9800011223',
          routeId: route.id,
          routeName: route.name,
        );

        SharedPreferences.setMockInitialValues({
          'app_sample_data_initialized_v1': true,
          'app_users_cache_v1': jsonEncode([office.toJson()]),
          'current_logged_in_user_id_v1': office.id,
          'app_routes_v1': [jsonEncode(route.toJson())],
          'app_shops_v1': [jsonEncode(shop.toJson())],
        });

        final auth = AuthProvider();
        await auth.initialize();
        final provider = CollectionProvider();
        await provider.initialize();
        addTearDown(provider.dispose);
        addTearDown(auth.dispose);
        addTearDown(() => PurchaseBillAiService.clearSavedItemChoicesForTest());

        // Seed 1 Sales Bill + 1 F6 Receipt collection
        await provider.createSalesBill(
          SalesBillModel(
            id: 'sb_daybook_only',
            billNumber: 'MS-BILL-001',
            firm: OrderCatalogService.manas,
            routeId: route.id,
            routeName: route.name,
            shopId: shop.id,
            shopName: shop.name,
            billDate: DateTime(2026, 12, 2),
            items: [
              ErpBillLineItem(
                productId: 'p1',
                productName: 'Dabur Honey',
                company: 'Dabur',
                category: 'Food',
                unit: 'Pcs',
                unitsPerCase: 24,
                cases: 1,
                units: 0,
                rate: 100.0,
              ),
            ],
            subtotal: 2400,
            totalGst: 0,
            grandTotal: 2400,
            pendingBillId: 'pb_daybook_1',
          ),
        );
        await provider.addCollection(
          CollectionModel(
            id: 'col_hidden_from_daybook',
            businessName: OrderCatalogService.manas,
            shopId: shop.id,
            shopName: shop.name,
            routeId: route.id,
            routeName: route.name,
            billNumber: 'RCPT-HIDE-999',
            billAmount: 2400,
            collectedAmount: 1500,
            paymentMode: PaymentMode.upi,
            salesmanName: 'Akash',
            collectedAt: DateTime(2026, 12, 6),
          ),
        );

        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: auth),
              ChangeNotifierProvider.value(value: provider),
            ],
            child: const MaterialApp(home: OfficeBillingHubScreen()),
          ),
        );
        await tester.pumpAndSettle();
        await switchErpFirm(tester, OrderCatalogService.manas);

        // 1. Switch to F9 Purchase: Purchase Inv No & Invoice Date MUST start completely empty
        await tester.tap(find.text('Purchase (0)'));
        await tester.pumpAndSettle();

        final billNoField = tester.widget<TextField>(
          find.byKey(const ValueKey('purchase_invoice_no_field')),
        );
        expect(billNoField.controller!.text, isEmpty);
        final dateField = tester.widget<TextField>(
          find.byKey(const ValueKey('purchase_invoice_date_field')),
        );
        expect(dateField.controller!.text, isEmpty);
        expect(find.text('Enter Invoice Date'), findsOneWidget);

        // Add item via F9 keyboard autocomplete
        await tester.enterText(
          find.byKey(const ValueKey('tally_purchase_item_search')),
          'Dabur Amla Hair Oil 30ML',
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.textContaining('AMLA HAIR OIL 30ML CP Rs.10 CL432').last,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('alloc_confirm_btn')));
        await tester.pumpAndSettle();

        // Saving without Purchase Inv No or Invoice Date must be blocked
        await tester.ensureVisible(
          find.byKey(const ValueKey('save_purchase_bill_button')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('save_purchase_bill_button')),
        );
        await tester.pumpAndSettle();
        expect(provider.purchaseBills, isEmpty);

        // Enter Date only -> still blocked while Purchase Inv No is empty
        await tester.ensureVisible(
          find.byKey(const ValueKey('purchase_invoice_date_field')),
        );
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('purchase_invoice_date_field')),
          '06-12-2026',
        );
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();
        expect(dateField.controller!.text, '06-Dec-2026');

        await tester.tap(
          find.byKey(const ValueKey('save_purchase_bill_button')),
        );
        await tester.pumpAndSettle();
        expect(provider.purchaseBills, isEmpty);

        // Enter Purchase Inv No manually, then press Empty Enter on item search -> Accept -> Save
        await tester.enterText(
          find.byKey(const ValueKey('purchase_invoice_no_field')),
          'SUP-8842',
        );
        await tester.pumpAndSettle();

        final purSearchBar = find.byKey(
          const ValueKey('tally_purchase_item_search'),
        );
        await tester.ensureVisible(purSearchBar);
        await tester.pumpAndSettle();
        tester.widget<TextField>(purSearchBar).focusNode!.requestFocus();
        await tester.pumpAndSettle();
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();
        expect(find.text('Accept Purchase Voucher?'), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('accept_voucher_save_btn')));
        await tester.pumpAndSettle();

        expect(provider.purchaseBills.length, 1);
        expect(provider.purchaseBills.first.billNumber, 'SUP-8842');
        expect(
          provider.purchaseBills.first.purchaseDate,
          DateTime(2026, 12, 6),
        );
        // After save, Purchase Inv No clears back to empty for the next supplier bill
        expect(billNoField.controller!.text, isEmpty);
        // After save, Invoice Date resets back to empty for the next bill
        expect(dateField.controller!.text, isEmpty);

        // 2. Switch to Day Book (F10): ONLY Bills (Sales + Purchase) shown, NO RCPT-HIDE-999 collection!
        await tester.ensureVisible(find.text('Day Book (F10)'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Day Book (F10)'));
        await tester.pumpAndSettle();
        expect(find.text('All Bills (Sales F8 • Purchase F9)'), findsOneWidget);
        expect(find.text('F8 Sales'), findsOneWidget);
        expect(find.text('F9 Purchase'), findsOneWidget);
        expect(find.text('F6 Receipt'), findsNothing);
        expect(find.textContaining('RCPT-HIDE-999'), findsNothing);
      },
    );

    testWidgets(
      'Purchase Bill offers Manual, Import Excel & AI Bill Scan: auto-matches clear SKUs, flags confusing items for user action, then processes bill',
      (tester) async {
        final office = UserModel.getInitialUsers().firstWhere(
          (u) => u.isOffice,
        );
        SharedPreferences.setMockInitialValues({
          'app_sample_data_initialized_v1': true,
          'app_users_cache_v1': jsonEncode([office.toJson()]),
          'current_logged_in_user_id_v1': office.id,
        });

        final auth = AuthProvider();
        await auth.initialize();
        final provider = CollectionProvider();
        await provider.initialize();
        addTearDown(provider.dispose);
        addTearDown(auth.dispose);
        addTearDown(() => PurchaseBillAiService.clearSavedItemChoicesForTest());

        OrderCatalogService.setCustomProducts([
          const CatalogProduct(
            id: 'ai_clear_nip',
            name: 'Nip Dishwash Bar 100x4',
            category: 'HC',
            company: 'Fena',
            firm: OrderCatalogService.purva,
            packing: 'Pcs',
            defaultUnit: 'Pcs',
            unitsPerCase: 24,
            rate: 26.67,
            purchaseRate: 24.0,
            mrp: 30.0,
            gstPercent: 18.0,
            hsnCode: '34025000',
            stock: 10.0,
          ),
          const CatalogProduct(
            id: 'ai_ambig_1',
            name: 'Santoor Soap Classic',
            category: 'PC',
            company: 'Wipro',
            firm: OrderCatalogService.purva,
            packing: 'Pcs',
            defaultUnit: 'Pcs',
            unitsPerCase: 24,
            rate: 32.0,
            purchaseRate: 28.0,
            mrp: 36.0,
            gstPercent: 18.0,
            stock: 5.0,
          ),
          const CatalogProduct(
            id: 'ai_ambig_2',
            name: 'Santoor Soap Sandal',
            category: 'PC',
            company: 'Wipro',
            firm: OrderCatalogService.purva,
            packing: 'Pcs',
            defaultUnit: 'Pcs',
            unitsPerCase: 24,
            rate: 34.0,
            purchaseRate: 30.0,
            mrp: 38.0,
            gstPercent: 18.0,
            stock: 5.0,
          ),
        ]);

        // Deterministic unit test on catalog matching clarity
        final matchedCheck = PurchaseBillAiService.matchLineToCatalog(
          rawName: 'Nip Dishwash Bar 100x4',
          hsnCode: '34025000',
          mrp: 30.0,
        );
        expect(matchedCheck.status, AiPurchaseMatchStatus.matched);
        expect(matchedCheck.bestMatch?.product.id, 'ai_clear_nip');

        final confusingCheck = PurchaseBillAiService.matchLineToCatalog(
          rawName: 'Santoor Soap Special Offer',
        );
        expect(confusingCheck.status, AiPurchaseMatchStatus.confusing);
        expect(confusingCheck.candidates.length, greaterThanOrEqualTo(2));

        ErpPurchaseAiScanPanel.testFilePickerOverride = () async => (
          bytes: Uint8List.fromList([1, 2, 3, 4]),
          fileName: 'supplier_invoice_dec6.pdf',
          mimeType: 'application/pdf',
        );
        final scanGate = Completer<void>();
        PurchaseBillAiService.testExtractor =
            ({
              required Uint8List bytes,
              required String fileName,
              required String mimeType,
              String? preferredFirm,
            }) async {
              await scanGate.future;
              return PurchaseBillAiService.parseAndMatchStructuredJson(
                preferredFirm: preferredFirm,
                rawJsonText: jsonEncode({
                  'bill_number': 'SUP-AI-2026',
                  'bill_date': '2026-12-06',
                  'supplier_name': 'Fena Distributors',
                  'supplier_gstin': '27AAAAA1234A1Z5',
                  'firm_hint': 'Purva Enterprises',
                  'grand_total': 1612.80,
                  'items': [
                    {
                      'raw_name': 'Nip Dishwash Bar 100x4',
                      'hsn_code': '34025000',
                      'cases': 1,
                      'loose_units': 0,
                      'total_units': 24,
                      'purchase_rate': 24.0,
                      'rate_is_per_case': false,
                      'discount_percent': 10.0,
                      'mrp': 30.0,
                      'gst_percent': 18.0,
                      'line_total': 679.68,
                    },
                    {
                      'raw_name': 'Santoor Soap Special Offer',
                      'hsn_code': '3401',
                      'cases': 1,
                      'loose_units': 0,
                      'total_units': 24,
                      'purchase_rate': 28.0,
                      'rate_is_per_case': false,
                      'mrp': 36.0,
                      'gst_percent': 18.0,
                      'line_total': 792.96,
                    },
                  ],
                }),
              );
            };
        addTearDown(() {
          ErpPurchaseAiScanPanel.testFilePickerOverride = null;
          PurchaseBillAiService.testExtractor = null;
        });

        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: auth),
              ChangeNotifierProvider.value(value: provider),
            ],
            child: const MaterialApp(home: OfficeBillingHubScreen()),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Purchase (0)'));
        await tester.pumpAndSettle();

        // All 3 Purchase Entry options exist side-by-side
        expect(find.text('Manual Entry'), findsOneWidget);
        expect(find.text('Import Excel'), findsOneWidget);
        expect(find.text('AI Bill Scan'), findsOneWidget);

        await tester.tap(find.text('AI Bill Scan'));
        await tester.pumpAndSettle();

        // Upload bill (PDF / Photo) -> shows live percentage + progress bar while scanning!
        await tester.tap(find.byKey(const ValueKey('purchase_ai_upload_btn')));
        await tester.pump();
        expect(
          find.byKey(const ValueKey('purchase_ocr_progress_pct')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('purchase_ocr_progress_bar')),
          findsOneWidget,
        );
        expect(find.text('50%'), findsOneWidget);
        expect(find.text('Scanning AI 50%...'), findsOneWidget);
        scanGate.complete();
        await tester.pumpAndSettle();

        // 1 clear item matched automatically, 1 confusing item left for user action, Disc % col visible
        expect(find.text('Matched: 1'), findsOneWidget);
        expect(find.text('Confusing / Action Needed: 1'), findsOneWidget);
        expect(find.text('All Items (2)'), findsOneWidget);
        expect(find.text('Action Needed (1)'), findsOneWidget);
        expect(find.text('Verified (1)'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('ai_purchase_accept_all_btn')),
          findsOneWidget,
        );
        expect(find.text('Disc %'), findsOneWidget);
        expect(find.text('NIP DISHWASH BAR 100X4 Rs.30 CL24'), findsOneWidget);
        expect(find.text('Santoor Soap Special Offer'), findsOneWidget);

        // Premature Process click while confusing item remains must block save
        await tester.tap(find.byKey(const ValueKey('ai_purchase_save_btn')));
        await tester.pumpAndSettle();
        expect(provider.purchaseBills, isEmpty);
        ScaffoldMessenger.of(
          tester.element(find.byKey(const ValueKey('ai_purchase_save_btn'))),
        ).clearSnackBars();
        await tester.pumpAndSettle();

        // User picks candidate chip to resolve confusing SKU
        final candChip = find.textContaining(
          'Use: SANTOOR SOAP CLASSIC Rs.36 CL24',
        );
        await tester.ensureVisible(candChip);
        await tester.pumpAndSettle();
        await tester.tap(candChip);
        await tester.pumpAndSettle();
        expect(find.text('All Items Verified'), findsOneWidget);
        expect(find.text('Verify & Process Bill'), findsOneWidget);

        // Check & process bill -> saves PurchaseBillModel + updates stock
        await tester.tap(find.byKey(const ValueKey('ai_purchase_save_btn')));
        await tester.pumpAndSettle();
        expect(find.text('Confirm & Save AI Purchase Bill?'), findsOneWidget);
        await tester.tap(find.text('Yes, Post Stock & Save'));
        await tester.pumpAndSettle();
        expect(find.text('Print Purchase Voucher?'), findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyN);
        await tester.pumpAndSettle();

        expect(provider.purchaseBills.length, 1);
        final saved = provider.purchaseBills.first;
        expect(saved.billNumber, 'SUP-AI-2026');
        expect(saved.purchaseDate, DateTime(2026, 12, 6));
        expect(saved.items.length, 2);
        expect(saved.items.first.discountPercent, 10.0);
        expect(OrderCatalogService.getLiveStock('ai_clear_nip'), 34.0);
        expect(OrderCatalogService.getLiveStock('ai_ambig_1'), 29.0);
      },
    );

    testWidgets(
      'AI Purchase Bill Scan saves selected suggestion choices and auto-applies them on future bills across restarts',
      (tester) async {
        final office = UserModel.getInitialUsers().firstWhere(
          (u) => u.isOffice,
        );
        SharedPreferences.setMockInitialValues({
          'app_sample_data_initialized_v1': true,
          'app_users_cache_v1': jsonEncode([office.toJson()]),
          'current_logged_in_user_id_v1': office.id,
        });
        await PurchaseBillAiService.clearSavedItemChoicesForTest();
        addTearDown(() => PurchaseBillAiService.clearSavedItemChoicesForTest());

        final auth = AuthProvider();
        await auth.initialize();
        final provider = CollectionProvider();
        await provider.initialize();
        addTearDown(provider.dispose);
        addTearDown(auth.dispose);

        OrderCatalogService.setCustomProducts([
          const CatalogProduct(
            id: 'ai_save_classic',
            name: 'Santoor Soap Classic',
            category: 'PC',
            company: 'Wipro',
            firm: OrderCatalogService.purva,
            packing: 'Pcs',
            defaultUnit: 'Pcs',
            unitsPerCase: 24,
            rate: 32.0,
            purchaseRate: 28.0,
            mrp: 36.0,
            gstPercent: 18.0,
            stock: 5.0,
          ),
          const CatalogProduct(
            id: 'ai_save_sandal',
            name: 'Santoor Soap Sandal',
            category: 'PC',
            company: 'Wipro',
            firm: OrderCatalogService.purva,
            packing: 'Pcs',
            defaultUnit: 'Pcs',
            unitsPerCase: 24,
            rate: 34.0,
            purchaseRate: 30.0,
            mrp: 38.0,
            gstPercent: 18.0,
            stock: 5.0,
          ),
        ]);

        // Initially confusing without a saved choice
        final beforeSave = PurchaseBillAiService.matchLineToCatalog(
          rawName: 'Santoor Soap Special Offer',
          brandHint: 'Wipro',
          preferredFirm: OrderCatalogService.purva,
        );
        expect(beforeSave.status, AiPurchaseMatchStatus.confusing);

        ErpPurchaseAiScanPanel.testFilePickerOverride = () async => (
          bytes: Uint8List.fromList([1, 2, 3, 4]),
          fileName: 'wipro_bill_1.jpg',
          mimeType: 'image/jpeg',
        );
        PurchaseBillAiService.testExtractor = ({
          required Uint8List bytes,
          required String fileName,
          required String mimeType,
          String? preferredFirm,
        }) async {
          return PurchaseBillAiService.parseAndMatchStructuredJson(
            preferredFirm: preferredFirm,
            rawJsonText: jsonEncode({
              'bill_number': 'SUP-REM-101',
              'bill_date': '2026-12-30',
              'supplier_name': 'Wipro Consumer Care',
              'firm_hint': OrderCatalogService.purva,
              'grand_total': 672.0,
              'items': [
                {
                  'raw_name': 'Santoor Soap Special Offer',
                  'brand_hint': 'Wipro',
                  'cases': 1,
                  'loose_units': 0,
                  'total_units': 24,
                  'purchase_rate': 28.0,
                  'gst_percent': 18.0,
                  'mrp': 36.0,
                  'line_total': 672.0,
                },
              ],
            }),
          );
        };
        addTearDown(() {
          ErpPurchaseAiScanPanel.testFilePickerOverride = null;
          PurchaseBillAiService.testExtractor = null;
        });

        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: auth),
              ChangeNotifierProvider.value(value: provider),
            ],
            child: const MaterialApp(home: OfficeBillingHubScreen()),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Purchase (0)'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('AI Bill Scan'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('purchase_ai_upload_btn')));
        await tester.pumpAndSettle();

        expect(find.text('Action Needed (1)'), findsOneWidget);
        final candChip = find.textContaining(
          'Use: SANTOOR SOAP CLASSIC Rs.36 CL24',
        );
        await tester.ensureVisible(candChip);
        await tester.pumpAndSettle();
        await tester.tap(candChip);
        await tester.pumpAndSettle();

        expect(find.text('All Items Verified'), findsOneWidget);
        // Verify SharedPreferences stored the selected mapping
        final prefs = await SharedPreferences.getInstance();
        expect(
          prefs.getString('app_purchase_ai_item_mappings_v1'),
          contains('ai_save_classic'),
        );

        // Scan a second bill with the same raw name -> auto-matched immediately via saved choice!
        await tester.tap(find.text('Scan Another Bill'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('purchase_ai_upload_btn')));
        await tester.pumpAndSettle();

        expect(find.text('All Items Verified'), findsOneWidget);
        expect(find.text('Action Needed (0)'), findsOneWidget);
        expect(
          find.textContaining('Santoor Soap Special Offer • Saved'),
          findsOneWidget,
        );

        final afterSave = PurchaseBillAiService.matchLineToCatalog(
          rawName: 'Santoor Soap Special Offer',
          preferredFirm: OrderCatalogService.purva,
        );
        expect(afterSave.status, AiPurchaseMatchStatus.matched);
        expect(afterSave.bestMatch?.product.id, 'ai_save_classic');
        expect(afterSave.bestMatch?.reason, 'Saved choice');

        // Overwrite with Santoor Soap Sandal -> subsequent match resolves to the new choice!
        await PurchaseBillAiService.saveItemChoice(
          rawName: 'Santoor Soap Special Offer',
          firm: OrderCatalogService.purva,
          product: OrderCatalogService.allProducts.firstWhere(
            (p) => p.id == 'ai_save_sandal',
          ),
        );
        final updatedMatch = PurchaseBillAiService.matchLineToCatalog(
          rawName: 'Santoor Soap Special Offer',
          preferredFirm: OrderCatalogService.purva,
        );
        expect(updatedMatch.status, AiPurchaseMatchStatus.matched);
        expect(updatedMatch.bestMatch?.product.id, 'ai_save_sandal');

        // Verify Manual Purchase Map & Save Bill Name works for completely different names across Manual, Excel, and AI!
        await tester.tap(find.text('Manual Entry'));
        await tester.pumpAndSettle();
        final purSearchBar = find.byKey(
          const ValueKey('tally_purchase_item_search'),
        );
        await tester.ensureVisible(purSearchBar);
        await tester.pumpAndSettle();
        await tester.enterText(purSearchBar, 'WPR X9 PROMO BUNDLE 24');
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('tally_map_bill_name_btn')),
          findsOneWidget,
        );
        await tester.tap(find.byKey(const ValueKey('tally_map_bill_name_btn')));
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const ValueKey('map_bill_sku_search_field')),
          'Santoor Soap Classic',
        );
        await tester.pumpAndSettle();
        await tester.tap(find.textContaining('SANTOOR SOAP CLASSIC').last);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('alloc_confirm_btn')));
        await tester.pumpAndSettle();

        // 1) Autocomplete search now finds Santoor Soap Classic when searching the unrelated bill alias
        final manualAliasHits = TallyStockItemOption.filterAndSort(
          options: TallyStockItemOption.buildOptions(
            preferredFirm: OrderCatalogService.purva,
          ),
          rawQuery: 'WPR X9 PROMO',
          preferredFirm: OrderCatalogService.purva,
        );
        expect(manualAliasHits, isNotEmpty);
        expect(manualAliasHits.first.product.id, 'ai_save_classic');

        // 2) AI Bill Scan matches 'WPR X9 PROMO BUNDLE 24' to ai_save_classic
        final aiAliasHit = PurchaseBillAiService.matchLineToCatalog(
          rawName: 'WPR X9 PROMO BUNDLE 24',
          preferredFirm: OrderCatalogService.purva,
        );
        expect(aiAliasHit.status, AiPurchaseMatchStatus.matched);
        expect(aiAliasHit.bestMatch?.product.id, 'ai_save_classic');

        // 3) Purchase Excel Import reuses the saved alias without creating a duplicate new SKU
        final wb = xl.Excel.createExcel();
        final sheet = wb['Purchase'];
        sheet.appendRow([
          xl.TextCellValue('INVOICE DATE'),
          xl.TextCellValue('Voucher No'),
          xl.TextCellValue('PARTY A/C NAME'),
          xl.TextCellValue('NAME OF ITEM'),
          xl.TextCellValue('QUANTITY'),
          xl.TextCellValue('RATE'),
        ]);
        sheet.appendRow([
          xl.TextCellValue('30-12-2026'),
          xl.TextCellValue('EXCEL-ALIAS-1'),
          xl.TextCellValue('Wipro Care'),
          xl.TextCellValue('WPR X9 PROMO BUNDLE 24'),
          xl.IntCellValue(24),
          xl.DoubleCellValue(28.0),
        ]);
        final excelBytes = Uint8List.fromList(wb.encode()!);
        final excelRes = TallyIntegrationService.parsePurchaseBillsFromExcel(
          bytes: excelBytes,
          defaultFirm: OrderCatalogService.purva,
          createdBy: 'Office Staff',
        );
        expect(excelRes.success, isTrue);
        expect(excelRes.newCreatedSkus, 0);
        expect(excelRes.matchedExistingSkus, 1);
        expect(excelRes.bills.first.items.first.productId, 'ai_save_classic');
      },
    );

    testWidgets(
      'Tally Ledger Creation (AddPartyDialog): Enter and ArrowUp/ArrowDown navigate every field, cycle right selection panel, and save on Accept',
      (tester) async {
        SharedPreferences.setMockInitialValues({
          'app_sample_data_initialized_v1': true,
        });

        final auth = AuthProvider();
        await auth.initialize();
        final provider = CollectionProvider();
        await provider.initialize();
        addTearDown(provider.dispose);
        addTearDown(auth.dispose);
        addTearDown(() => PurchaseBillAiService.clearSavedItemChoicesForTest());

        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        bool descendantHasFocus(Finder ancestor) {
          final matches = tester
              .widgetList<Focus>(
                find.descendant(of: ancestor, matching: find.byType(Focus)),
              )
              .where((f) => f.focusNode?.hasFocus == true);
          return matches.isNotEmpty;
        }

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
                      ),
                      child: const Text('Open Party'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Open Party'));
        await tester.pumpAndSettle();
        expect(find.text('Ledger Creation (Secondary)'), findsOneWidget);

        // Name field is autofocused -> enter Name and press Enter to go to (alias)
        final nameFinder = find.byKey(const ValueKey('add_party_name_field'));
        final aliasFinder = find.byKey(const ValueKey('add_party_alias_field'));
        final groupFinder = find.byKey(
          const ValueKey('add_party_group_selector'),
        );
        expect(descendantHasFocus(nameFinder), isTrue);

        await tester.enterText(nameFinder, 'SHREE KEYBOARD TRADERS');
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(descendantHasFocus(aliasFinder), isTrue);

        // Enter on (alias) -> moves to Under selector and opens List of Groups
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(descendantHasFocus(groupFinder), isTrue);
        expect(find.text('List of Groups'), findsOneWidget);
        expect(
          find.descendant(
            of: groupFinder,
            matching: find.text('Sundry Creditors'),
          ),
          findsOneWidget,
        );

        // ArrowDown steps in List of Groups; ArrowUp restores Sundry Creditors
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
        expect(
          find.descendant(
            of: groupFinder,
            matching: find.text('Sundry Creditors'),
          ),
          findsNothing,
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
        await tester.pumpAndSettle();
        expect(
          find.descendant(
            of: groupFinder,
            matching: find.text('Sundry Creditors'),
          ),
          findsOneWidget,
        );

        // ArrowDown on single-line alias text field advances -> ArrowUp returns to Name!
        await tester.tap(aliasFinder);
        await tester.pumpAndSettle();
        expect(descendantHasFocus(aliasFinder), isTrue);
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
        await tester.pumpAndSettle();
        expect(descendantHasFocus(nameFinder), isTrue);

        // Step from GSTIN -> Set/Alter GST -> A: Accept via Enter, then save with Enter
        final addressFinder = find.byKey(
          const ValueKey('add_party_address_field'),
        );
        final stateFinder = find.byKey(
          const ValueKey('add_party_state_selector'),
        );
        await tester.tap(addressFinder);
        await tester.pumpAndSettle();
        await tester.enterText(addressFinder, 'Chakan MIDC');
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(descendantHasFocus(stateFinder), isTrue);

        // ArrowDown on State changes from Maharashtra to next state, then back with ArrowUp
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
        expect(
          find.descendant(of: stateFinder, matching: find.text('Maharashtra')),
          findsNothing,
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
        await tester.pumpAndSettle();
        expect(
          find.descendant(of: stateFinder, matching: find.text('Maharashtra')),
          findsOneWidget,
        );

        // Continue Enter -> Country -> Pincode -> Bank Details -> PAN -> RegType -> GSTIN -> Set/Alter -> Accept
        for (int i = 0; i < 8; i++) {
          await tester.sendKeyEvent(LogicalKeyboardKey.enter);
          await tester.pumpAndSettle();
        }
        // Pressing Enter on A: Accept saves ledger and closes dialog
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();

        expect(find.text('Ledger Creation (Secondary)'), findsNothing);
        expect(
          provider.purchaseParties.any(
            (p) => p.name == 'SHREE KEYBOARD TRADERS',
          ),
          isTrue,
        );
      },
    );

    testWidgets(
      'Tally Stock Item Creation (AddProductDialog): Enter & ArrowUp/ArrowDown navigate fields and step GST% before saving',
      (tester) async {
        SharedPreferences.setMockInitialValues({
          'app_sample_data_initialized_v1': true,
        });

        final auth = AuthProvider();
        await auth.initialize();
        final provider = CollectionProvider();
        await provider.initialize();
        addTearDown(provider.dispose);
        addTearDown(auth.dispose);
        addTearDown(() => PurchaseBillAiService.clearSavedItemChoicesForTest());

        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        bool descendantHasFocus(Finder ancestor) {
          final matches = tester
              .widgetList<Focus>(
                find.descendant(of: ancestor, matching: find.byType(Focus)),
              )
              .where((f) => f.focusNode?.hasFocus == true);
          return matches.isNotEmpty;
        }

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
                      onPressed: () => showDialog<void>(
                        context: ctx,
                        builder: (_) =>
                            const AddProductDialog(enableSchemeAndStock: true),
                      ),
                      child: const Text('Open Stock'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Open Stock'));
        await tester.pumpAndSettle();
        expect(find.text('Stock Item Creation'), findsOneWidget);

        final nameFinder = find.byKey(const ValueKey('add_prod_name_field'));
        final aliasFinder = find.byKey(const ValueKey('add_prod_alias_field'));
        final companyFinder = find.byKey(
          const ValueKey('add_prod_company_selector'),
        );
        final gstFinder = find.byKey(const ValueKey('add_prod_gst_selector'));
        final stockFinder = find.byKey(const ValueKey('add_prod_stock_field'));
        final purRateFinder = find.byKey(const ValueKey('add_prod_pur_rate'));
        final openingValFinder = find.byKey(
          const ValueKey('add_prod_opening_val'),
        );

        expect(descendantHasFocus(nameFinder), isTrue);
        await tester.enterText(nameFinder, 'KEYBOARD TEST SOAP 100G');
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(descendantHasFocus(aliasFinder), isTrue);

        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(descendantHasFocus(companyFinder), isTrue);
        expect(find.text('List of Groups'), findsOneWidget);

        // Step company down and up
        final initialComp = tester
            .widget<Text>(
              find.descendant(of: companyFinder, matching: find.byType(Text)),
            )
            .data;
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
        final steppedComp = tester
            .widget<Text>(
              find.descendant(of: companyFinder, matching: find.byType(Text)),
            )
            .data;
        expect(steppedComp, isNot(initialComp));

        // Focus GST Rate selector and cycle slabs via ArrowDown: 0 % -> 5 % -> 12 %
        await tester.tap(gstFinder);
        await tester.pumpAndSettle();
        expect(descendantHasFocus(gstFinder), isTrue);
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
        expect(
          find.descendant(of: gstFinder, matching: find.text('5 %')),
          findsOneWidget,
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
        expect(
          find.descendant(of: gstFinder, matching: find.text('12 %')),
          findsOneWidget,
        );

        // Navigate across Opening Balance strip via Enter and save on A: Accept
        await tester.ensureVisible(stockFinder);
        await tester.pumpAndSettle();
        await tester.tap(stockFinder);
        await tester.pumpAndSettle();
        await tester.enterText(stockFinder, '50');
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(descendantHasFocus(purRateFinder), isTrue);

        await tester.enterText(purRateFinder, '20');
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(descendantHasFocus(openingValFinder), isTrue);

        // Enter on Opening Value moves to A: Accept, then Enter saves & closes dialog
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();

        expect(find.text('Stock Item Creation'), findsNothing);
        expect(
          provider.customProducts.any(
            (p) => p.name == 'KEYBOARD TEST SOAP 100G' && p.gstPercent == 12.0,
          ),
          isTrue,
        );
      },
    );

    testWidgets(
      'F9 Purchase & F8 Sales TallyKeyboardDropdown supports ArrowDown/Up cycling and Enter focus advance + Office Hub global shortcuts',
      (tester) async {
        final office = UserModel(
          id: 'u_off_kbd',
          phone: '9999900001',
          name: 'Office Admin',
          role: UserRole.office,
          password: '123',
        );
        final route = RouteModel(id: 'r_kbd', name: 'Chakan Route');
        final shop = ShopModel(
          id: 's_kbd',
          name: 'Kulkarni Kirana',
          routeId: route.id,
          routeName: route.name,
          mobileNumber: '9888877777',
          address: 'Main Road',
        );
        SharedPreferences.setMockInitialValues({
          'app_sample_data_initialized_v1': true,
          'app_users_cache_v1': jsonEncode([office.toJson()]),
          'current_logged_in_user_id_v1': office.id,
          'app_routes_v1': [jsonEncode(route.toJson())],
          'app_shops_v1': [jsonEncode(shop.toJson())],
        });

        final auth = AuthProvider();
        await auth.initialize();
        final provider = CollectionProvider();
        await provider.initialize();
        addTearDown(provider.dispose);
        addTearDown(auth.dispose);
        addTearDown(() => PurchaseBillAiService.clearSavedItemChoicesForTest());

        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        bool descendantHasFocus(Finder ancestor) {
          final matches = tester
              .widgetList<Focus>(
                find.descendant(of: ancestor, matching: find.byType(Focus)),
              )
              .where((f) => f.focusNode?.hasFocus == true);
          return matches.isNotEmpty;
        }

        // 1. OfficeBillingHubScreen global F9 works immediately without prior click
        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: auth),
              ChangeNotifierProvider.value(value: provider),
            ],
            child: const MaterialApp(home: OfficeBillingHubScreen()),
          ),
        );
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.f9);
        await tester.pumpAndSettle();
        expect(find.text('F9 : PURCHASE'), findsOneWidget);

        // 2. Test F9 Purchase header TallyKeyboardDropdown (Billing Firm -> Invoice No -> Date -> Purchase Ledger -> Supplier)
        final purFirmFinder = find.byKey(
          const ValueKey('pur_firm_Purva Enterprises'),
        );
        final purFirmFocus = tester.widget<Focus>(
          find.ancestor(of: purFirmFinder, matching: find.byType(Focus)).first,
        );
        purFirmFocus.focusNode!.requestFocus();
        await tester.pumpAndSettle();
        expect(purFirmFocus.focusNode!.hasFocus, isTrue);

        // ArrowDown changes Billing Firm from Purva Enterprises -> Manas Sales while staying focused
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('pur_firm_Manas Sales')),
          findsOneWidget,
        );

        // Enter advances from Billing Firm -> Purchase Invoice No -> Invoice Date -> Purchase Ledger
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        // Enter on Purchase Invoice No -> Date
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        // Enter valid date on blank Purchase Date first, then Enter -> Purchase Ledger
        final dateField = find.byKey(
          const ValueKey('purchase_invoice_date_field'),
        );
        expect(descendantHasFocus(dateField), isTrue);
        await tester.enterText(dateField, '07-12-2026');
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();

        final purLedgerFinder = find.byKey(
          const ValueKey('pur_ledger_Auto (Item-wise GST)'),
        );
        expect(purLedgerFinder, findsOneWidget);
        // ArrowDown cycles Purchase Ledger to Purchase @ 5%
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('pur_ledger_Purchases GST 5 %')),
          findsOneWidget,
        );
        // Enter advances to Party A/c / Supplier
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(
          descendantHasFocus(
            find.byKey(const ValueKey('purchase_supplier_field')),
          ),
          isTrue,
        );

        // 3. Switch via F8 to Sales Billing and test Sales Ledger TallyKeyboardDropdown
        await tester.sendKeyEvent(LogicalKeyboardKey.f8);
        await tester.pumpAndSettle();
        expect(find.text('F8 : SALES'), findsOneWidget);

        final salesLedgerFinder = find.byKey(
          const ValueKey('sales_ledger_Auto (Item-wise GST)'),
        );
        final salesLedgerFocus = tester.widget<Focus>(
          find
              .ancestor(of: salesLedgerFinder, matching: find.byType(Focus))
              .first,
        );
        salesLedgerFocus.focusNode!.requestFocus();
        await tester.pumpAndSettle();

        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('sales_ledger_Sales GST 5%')),
          findsOneWidget,
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();

        // Enter advances from Sales Ledger -> Route / Beat -> ArrowDown selects Chakan Route -> Enter advances to Party A/c
        final routeFinder = find.byKey(const ValueKey('sales_route_all'));
        expect(routeFinder, findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('sales_route_r_kbd')), findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(
          descendantHasFocus(
            find.byKey(const ValueKey('sales_party_autocomplete')),
          ),
          isTrue,
        );

        // Verify no TallyPrime / SILVER branding appears in AddPartyDialog / AddProductDialog
        await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyP);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
        await tester.pumpAndSettle();
        expect(find.text('Purva & Manas'), findsOneWidget);
        expect(find.text('BILLING ERP'), findsOneWidget);
        expect(find.text('TallyPrime'), findsNothing);
        expect(find.text('SILVER'), findsNothing);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
      },
    );

    test(
      'PurchaseBillAiService translates multi-company invoice formats (Fena Case+Sch+Free+CGST/SGST, Dozen+Incl-GST, FMCG shorthand) into normalized ERP rows',
      () {
        final fenaStyleJson = jsonEncode({
          'detected_company_format':
              'Fena / Nip Distributor Invoice — Case Rate + 2% Sch + CGST/SGST',
          'extraction_notes':
              'Converted case rates (72/CS) and merged free bonus pcs into net UT cost.',
          'bill_number': 'FNA-2026-991',
          'bill_date': '2026-12-07',
          'supplier_name': 'Fena Agencies Pune',
          'supplier_gstin': '27AAACF1234A1Z5',
          'firm_hint': 'Purva Enterprises',
          'grand_total': 1520.0,
          'items': [
            {
              'raw_name': 'FNA DET PWDR 110G MRP 10',
              'brand_hint': 'Fena',
              'cases': 2,
              'loose_units': 0,
              'free_units': 6,
              'billed_unit_type': 'cs',
              'pack_units_hint': 72,
              'total_units': 150,
              'purchase_rate': 512.64,
              'rate_basis': 'per_case',
              'rate_includes_gst': false,
              'discount_percent': 2,
              'cgst_percent': 9,
              'sgst_percent': 9,
              'taxable_amount': 1004.77,
              'mrp': 10,
              'line_total': 1185.63,
            },
            {
              'raw_name': 'DBR AMLA OIL 30ML',
              'brand_hint': 'Dabur',
              'cases': 0,
              'loose_units': 3,
              'free_units': 0,
              'billed_unit_type': 'doz',
              'total_units': 36,
              'purchase_rate': 112.0,
              'rate_basis': 'per_dozen',
              'rate_includes_gst': true,
              'gst_percent': 12,
              'mrp': 10,
              'line_total': 336.0,
            },
          ],
        });

        final parsed = PurchaseBillAiService.parseAndMatchStructuredJson(
          rawJsonText: fenaStyleJson,
          formatProfile: AiCompanyBillFormat.fena,
        );

        expect(parsed.success, isTrue);
        expect(parsed.detectedFormat, contains('Fena'));
        expect(parsed.items.length, 2);

        final fenaRow = parsed.items[0];
        expect(fenaRow.gstPercent, 18.0);
        expect(fenaRow.totalUnits, 150);
        expect(fenaRow.freeUnits, 6);
        expect(fenaRow.rateBasis, 'per_case');
        expect(fenaRow.discountPercent, 2.0);
        expect(fenaRow.grossUnitRate, closeTo(6.84, 0.05));
        expect(fenaRow.purchaseRate, closeTo(6.70, 0.05));
        expect(fenaRow.conversionNote, contains('/CS'));

        final dozRow = parsed.items[1];
        expect(dozRow.totalUnits, 36);
        expect(dozRow.rateBasis, 'per_dozen');
        // 112/doz = 9.3333 incl 12% GST -> 9.3333 / 1.12 = 8.33 excl GST
        expect(dozRow.purchaseRate, closeTo(8.33, 0.05));
        expect(dozRow.conversionNote, contains('/Doz'));
      },
    );

    testWidgets(
      'F8 Sales & F9 Purchase render docked contextual Right Panel & F-Key Rail and support full keyboard grid + ArrowUp/Down row nav + Narration accept',
      (tester) async {
        final office = UserModel(
          id: 'u_off_vch',
          phone: '9999900011',
          name: 'Office Admin',
          role: UserRole.office,
          password: '123',
        );
        final route = RouteModel(id: 'r_vch', name: 'Chakan Route');
        final shop = ShopModel(
          id: 's_vch',
          name: 'Mahalaxmi Stores',
          routeId: route.id,
          routeName: route.name,
          mobileNumber: '9888866666',
          address: 'Bazar Peth',
        );
        SharedPreferences.setMockInitialValues({
          'app_sample_data_initialized_v1': true,
          'app_users_cache_v1': jsonEncode([office.toJson()]),
          'current_logged_in_user_id_v1': office.id,
          'app_routes_v1': [jsonEncode(route.toJson())],
          'app_shops_v1': [jsonEncode(shop.toJson())],
        });

        final auth = AuthProvider();
        await auth.initialize();
        final provider = CollectionProvider();
        await provider.initialize();
        addTearDown(provider.dispose);
        addTearDown(auth.dispose);
        addTearDown(() => PurchaseBillAiService.clearSavedItemChoicesForTest());

        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: auth),
              ChangeNotifierProvider.value(value: provider),
            ],
            child: const MaterialApp(home: OfficeBillingHubScreen()),
          ),
        );
        await tester.pumpAndSettle();

        // Open Manual Sales Voucher (F8)
        await tester.tap(find.text('Manual Sales Bill').last);
        await tester.pumpAndSettle();

        // Docked List of Stock Items & Product Catalog are removed; Alt+S opens full Stock List on demand
        expect(find.text('List of Stock Items'), findsNothing);
        expect(find.byType(ErpCatalogBrowserPane), findsNothing);
        expect(find.textContaining('Alt+S:'), findsOneWidget);
        expect(find.text('Narration :'), findsOneWidget);
        expect(find.textContaining('F5:'), findsOneWidget);
        expect(find.text('TallyPrime'), findsNothing);

        // Press F5 -> jumps to Party A/c Name & switches Right List to List of Ledger Accounts!
        await tester.sendKeyEvent(LogicalKeyboardKey.f5);
        await tester.pumpAndSettle();
        expect(find.text('List of Ledger Accounts'), findsOneWidget);

        // Press F6 -> jumps to Name of Item (no docked List of Stock Items; Alt+S opens Stock List!)
        await tester.sendKeyEvent(LogicalKeyboardKey.f6);
        await tester.pumpAndSettle();
        expect(find.text('List of Stock Items'), findsNothing);

        // Add two items strictly by typing & pressing Enter
        final salesSearch = find.byKey(
          const ValueKey('tally_sales_item_search'),
        );
        await tester.enterText(salesSearch, 'Nip');
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();

        // Physical Enter steps CS ('1') -> UT -> Rate -> Disc -> ItemSearch!
        await tester.enterText(
          find.byKey(const ValueKey('alloc_cs_field')),
          '1',
        );
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();

        // Add second item & enter '1' CS then confirm Allocation Popup via 4 Enters
        await tester.enterText(salesSearch, 'Fena');
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('alloc_cs_field')),
          '1',
        );
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();

        // Both rows exist; focus Row 2 CS then ArrowUp moves up into Row 1 CS!
        expect(find.byType(TallyGridNumField), findsNWidgets(8));
        await tester.tap(find.byType(TallyGridNumField).at(4));
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
        await tester.pumpAndSettle();

        // Enter Narration and press Enter -> triggers Accept Sales Voucher?
        final narrationFinder = find.byKey(
          const ValueKey('sales_narration_field'),
        );
        await tester.ensureVisible(narrationFinder);
        await tester.pumpAndSettle();
        await tester.tap(narrationFinder);
        await tester.pumpAndSettle();
        await tester.enterText(narrationFinder, 'Dispatched via Tempo');
        await tester.pumpAndSettle();
        expect(
          tester.widget<TextField>(narrationFinder).focusNode?.hasFocus,
          isTrue,
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(find.text('Accept Sales Voucher?'), findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();

        // Switch via F9 to Purchase Voucher -> no docked Stock List, Disc % column & Narration
        await tester.sendKeyEvent(LogicalKeyboardKey.f9);
        await tester.pumpAndSettle();
        expect(find.text('F9 : PURCHASE'), findsOneWidget);
        expect(find.text('List of Stock Items'), findsNothing);
        expect(find.byType(ErpCatalogBrowserPane), findsNothing);
        final purSearch = find.byKey(
          const ValueKey('tally_purchase_item_search'),
        );
        await tester.enterText(purSearch, 'Nip');
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('alloc_confirm_btn')));
        await tester.pumpAndSettle();
        expect(find.text('Disc %'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('purchase_narration_field')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'AI Purchase Bill Scan accepts multiple bill photos at once and supports + Add Photos to combine pages cleanly',
      (tester) async {
        final office = UserModel(
          id: 'u_off_multi_ai',
          phone: '9999900077',
          name: 'Office Multi AI',
          role: UserRole.office,
          password: '123',
        );
        SharedPreferences.setMockInitialValues({
          'app_sample_data_initialized_v1': true,
          'app_users_cache_v1': jsonEncode([office.toJson()]),
          'current_logged_in_user_id_v1': office.id,
        });

        final auth = AuthProvider();
        await auth.initialize();
        final provider = CollectionProvider();
        await provider.initialize();
        addTearDown(provider.dispose);
        addTearDown(auth.dispose);
        addTearDown(() => PurchaseBillAiService.clearSavedItemChoicesForTest());

        OrderCatalogService.setCustomProducts(const [
          CatalogProduct(
            id: 'multi_ai_nip',
            name: 'Nip Dishwash Bar 100x4',
            company: 'Fena',
            category: 'Home Care',
            subcategory: 'Dishwash',
            packing: '100g x 4',
            firm: OrderCatalogService.purva,
            defaultUnit: 'Pcs',
            unitsPerCase: 24,
            mrp: 30,
            purchaseRate: 24,
            rate: 27,
            gstPercent: 18,
            hsnCode: '34025000',
            stock: 10,
          ),
        ]);

        int pickStage = 0;
        final capturedFileCounts = <int>[];
        ErpPurchaseAiScanPanel.testMultiFilePickerOverride = () async {
          pickStage++;
          if (pickStage == 1) {
            return [
              (
                bytes: Uint8List.fromList([1, 2, 3]),
                fileName: 'bill_page_1.jpg',
                mimeType: 'image/jpeg',
              ),
              (
                bytes: Uint8List.fromList([4, 5, 6]),
                fileName: 'bill_page_2.jpg',
                mimeType: 'image/jpeg',
              ),
            ];
          }
          return [
            (
              bytes: Uint8List.fromList([7, 8, 9]),
              fileName: 'bill_page_3.png',
              mimeType: 'image/png',
            ),
          ];
        };
        PurchaseBillAiService.testMultiExtractor =
            ({required files, preferredFirm}) async {
              capturedFileCounts.add(files.length);
              return PurchaseBillAiService.parseAndMatchStructuredJson(
                preferredFirm: preferredFirm,
                rawJsonText: jsonEncode({
                  'detected_company_format':
                      'Multi-Page Box + Disc% (${files.length} pages)',
                  'bill_number': 'MULTI-2026-01',
                  'bill_date': '2026-12-07',
                  'supplier_name': 'Lunawat Distributors',
                  'grand_total': 1612.80,
                  'items': [
                    {
                      'raw_name': 'Nip Dishwash Bar 100x4',
                      'hsn_code': '34025000',
                      'cases': files.length,
                      'loose_units': 0,
                      'total_units': 24 * files.length,
                      'purchase_rate': 24.0,
                      'discount_percent': 10.0,
                      'mrp': 30.0,
                      'gst_percent': 18.0,
                    },
                  ],
                }),
              );
            };
        addTearDown(() {
          ErpPurchaseAiScanPanel.testMultiFilePickerOverride = null;
          PurchaseBillAiService.testMultiExtractor = null;
        });

        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: auth),
              ChangeNotifierProvider.value(value: provider),
            ],
            child: const MaterialApp(home: OfficeBillingHubScreen()),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Purchase (0)'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('AI Bill Scan'));
        await tester.pumpAndSettle();

        // Pick 2 bill photos at once
        await tester.tap(find.byKey(const ValueKey('purchase_ai_upload_btn')));
        await tester.pumpAndSettle();

        expect(capturedFileCounts, [2]);
        expect(find.text('2 files (bill_page_1.jpg +1)'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('purchase_ai_add_more_btn')),
          findsOneWidget,
        );

        // Append a 3rd page photo -> rescans all 3 pages combined
        await tester.tap(
          find.byKey(const ValueKey('purchase_ai_add_more_btn')),
        );
        await tester.pumpAndSettle();

        expect(capturedFileCounts, [2, 3]);
        expect(find.text('3 files (bill_page_1.jpg +2)'), findsOneWidget);
        expect(find.text('P1'), findsWidgets);
        expect(find.text('P3'), findsWidgets);

        // Switch away to Stock & Catalog and return to Purchase -> AI scan items & files stay intact!
        await tester.ensureVisible(find.text('Stock & Catalog'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Stock & Catalog'));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('stock_view_hierarchy_chip')),
          findsOneWidget,
        );

        await tester.ensureVisible(find.text('Purchase (0)'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Purchase (0)'));
        await tester.pumpAndSettle();
        expect(find.text('3 files (bill_page_1.jpg +2)'), findsOneWidget);
        expect(
          find.text('NIP DISHWASH BAR 100X4 100G X 4 Rs.30 CL24'),
          findsOneWidget,
        );

        // Toggle Manual Entry -> add item -> switch to Stock & Catalog -> return -> Manual draft stays intact too!
        await tester.tap(find.text('Manual Entry'));
        await tester.pumpAndSettle();
        final purSearch = find.byKey(
          const ValueKey('tally_purchase_item_search'),
        );
        await tester.enterText(purSearch, 'Nip');
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('alloc_confirm_btn')));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('Stock & Catalog'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Stock & Catalog'));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('Purchase (0)'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Purchase (0)'));
        await tester.pumpAndSettle();
        expect(find.text('Disc %'), findsOneWidget);
        expect(
          find.textContaining('NIP DISHWASH BAR 100X4 100G X 4 Rs.30 CL24'),
          findsWidgets,
        );
      },
    );

    test(
      'Multi-variant Purchase inward preserves sibling stock without rate lots',
      () async {
        SharedPreferences.setMockInitialValues({
          'app_sample_data_initialized_v1': true,
        });
        final provider = CollectionProvider();
        await provider.initialize();
        addTearDown(provider.dispose);

        await provider.addCustomProduct(
          const CatalogProduct(
            id: 'multi_var_dabur_oil',
            name: 'Dabur Test Multi Oil',
            company: 'Dabur',
            category: 'Hair Care',
            subcategory: 'Hair Oils',
            packing: '50ML / 100ML',
            firm: OrderCatalogService.manas,
            defaultUnit: 'Pcs',
            unitsPerCase: 24,
            mrp: 50,
            purchaseRate: 35,
            rate: 42,
            gstPercent: 18,
            stock: 30,
            variants: [
              ProductPackVariant(
                label: '50ML',
                mrp: 30,
                purchaseRate: 20,
                rate: 25,
                gstPercent: 18,
                unitsPerCase: 24,
                stock: 10,
              ),
              ProductPackVariant(
                label: '100ML',
                mrp: 55,
                purchaseRate: 38,
                rate: 46,
                gstPercent: 18,
                unitsPerCase: 12,
                stock: 20,
              ),
            ],
          ),
        );

        // Purchase 1: +24 Pcs into 50ML at Purchase Rate 22 -> 50ML = 34, sibling 100ML stays 20!
        await provider.savePurchaseBill(
          PurchaseBillModel(
            id: 'mv_pur_1',
            billNumber: 'MV-001',
            firm: OrderCatalogService.manas,
            supplierName: 'Dabur Depot',
            purchaseDate: DateTime(2026, 12, 7),
            items: const [
              ErpBillLineItem(
                productId: 'multi_var_dabur_oil',
                productName: 'Dabur Test Multi Oil',
                variantLabel: ' 50ML ',
                company: 'Dabur',
                category: 'Hair Care',
                subcategory: 'Hair Oils',
                packing: '50ML',
                unit: 'Pcs',
                unitsPerCase: 24,
                cases: 1,
                units: 0,
                mrp: 30,
                rate: 22,
                gstPercent: 18,
              ),
            ],
            subtotal: 24 * 22.0,
            totalGst: 24 * 22.0 * 0.18,
            grandTotal: 24 * 22.0 * 1.18,
          ),
        );

        expect(
          OrderCatalogService.getLiveStock(
            'multi_var_dabur_oil',
            variantLabel: '50ML',
          ),
          equals(34.0),
        );
        expect(
          OrderCatalogService.getLiveStock(
            'multi_var_dabur_oil',
            variantLabel: '100ML',
          ),
          equals(20.0),
        );

        // Purchase 2: +12 Pcs into 50ML at paid rate 24, without a separate lot.
        await provider.savePurchaseBill(
          PurchaseBillModel(
            id: 'mv_pur_2',
            billNumber: 'MV-002',
            firm: OrderCatalogService.manas,
            supplierName: 'Dabur Depot',
            purchaseDate: DateTime(2026, 12, 7),
            items: const [
              ErpBillLineItem(
                productId: 'multi_var_dabur_oil',
                productName: 'Dabur Test Multi Oil',
                variantLabel: '50ML',
                company: 'Dabur',
                category: 'Hair Care',
                subcategory: 'Hair Oils',
                packing: '50ML',
                unit: 'Pcs',
                unitsPerCase: 24,
                cases: 0,
                units: 12,
                mrp: 30,
                rate: 24,
                gstPercent: 18,
              ),
            ],
            subtotal: 12 * 24.0,
            totalGst: 12 * 24.0 * 0.18,
            grandTotal: 12 * 24.0 * 1.18,
          ),
        );

        expect(
          OrderCatalogService.getLiveStock(
            'multi_var_dabur_oil',
            variantLabel: '50ML',
          ),
          equals(46.0),
        );
        final updatedProd = OrderCatalogService.findProductById(
          'multi_var_dabur_oil',
        )!;
        expect(updatedProd.batches, isEmpty);
        expect(
          updatedProd.variants.firstWhere((v) => v.label == '50ML').stock,
          46.0,
        );

        // Direct Stock Master adjustment on batch-tracked variant must persist (not revert to batch sum)
        await provider.adjustProductVariantStock(
          productId: 'multi_var_dabur_oil',
          variantLabel: '50ML',
          newStockUnits: 40.0,
        );
        expect(
          OrderCatalogService.getLiveStock(
            'multi_var_dabur_oil',
            variantLabel: '50ML',
          ),
          equals(40.0),
        );

        // Excel Stock Summary import on variant name must update that exact variant cleanly
        final impRes = await provider.importTallyStock(const [
          TallyStockItemRow(
            name: 'Dabur Test Multi Oil 100ML',
            closingQty: 55.0,
            unit: 'Pcs',
            company: 'Dabur',
            category: 'Hair Care',
            subcategory: 'Hair Oils',
            scheme: '',
            firm: OrderCatalogService.manas,
            unitsPerCase: 12,
          ),
        ], defaultFirm: OrderCatalogService.manas);
        expect(impRes.updatedCount, equals(1));
        expect(
          OrderCatalogService.getLiveStock(
            'multi_var_dabur_oil',
            variantLabel: '100ML',
          ),
          equals(55.0),
        );
      },
    );

    testWidgets(
      'Sales Bill deduction, Order conversion no-double-deduction, cancellation restore, and Outlet Order Login zero-stock red sync',
      (tester) async {
        final salesman = UserModel(
          id: 'u_sm_sync_1',
          phone: '9999900088',
          name: 'Salesman Sync',
          role: UserRole.salesman,
          password: '123',
        );
        final office = UserModel(
          id: 'u_off_sync_1',
          phone: '9999900089',
          name: 'Office Sync',
          role: UserRole.office,
          password: '123',
        );
        SharedPreferences.setMockInitialValues({
          'app_sample_data_initialized_v1': true,
          'app_users_cache_v1': jsonEncode([
            salesman.toJson(),
            office.toJson(),
          ]),
          'current_logged_in_user_id_v1': salesman.id,
        });

        final auth = AuthProvider();
        await auth.initialize();
        final provider = CollectionProvider();
        await provider.initialize();
        addTearDown(provider.dispose);
        addTearDown(auth.dispose);
        addTearDown(() => PurchaseBillAiService.clearSavedItemChoicesForTest());

        final route = await provider.addRoute(name: 'Sync Market');
        final shop = await provider.addShop(
          name: 'Sync Kirana Store',
          routeId: route.id,
          routeName: route.name,
          mobileNumber: '9888877777',
          address: 'Market Road',
        );
        await provider.addCustomProduct(
          const CatalogProduct(
            id: 'sync_test_soap',
            name: 'Sync Chandrika Soap Test',
            company: 'Wipro',
            category: 'Personal Care',
            subcategory: 'Soaps',
            packing: '75 g',
            firm: OrderCatalogService.purva,
            defaultUnit: 'Pcs',
            unitsPerCase: 24,
            mrp: 40,
            purchaseRate: 28,
            rate: 32,
            gstPercent: 18,
            stock: 30,
          ),
        );

        // Book Sales Order for 10 units -> available stock with reservations = 20
        final order = SalesOrderModel(
          id: 'ord_sync_1',
          orderNumber: 'ORD-SYNC-1',
          firm: OrderCatalogService.purva,
          routeId: route.id,
          routeName: route.name,
          shopId: shop.id,
          shopName: shop.name,
          shopMobile: shop.mobileNumber,
          salesmanName: salesman.name,
          orderDate: DateTime(2026, 12, 7),
          items: [
            OrderItem(
              productId: 'sync_test_soap',
              productName: 'Sync Chandrika Soap Test',
              company: 'Wipro',
              category: 'Personal Care',
              subcategory: 'Soaps',
              packing: '75 g',
              rate: 32,
              quantity: 10,
              cases: 0,
              units: 10,
              unitsPerCase: 24,
            ),
          ],
          totalAmount: 320,
          totalQuantity: 10,
        );
        await provider.addSalesOrder(order);
        expect(
          OrderCatalogService.getLiveStock(
            'sync_test_soap',
            includeOrderReservations: true,
          ),
          equals(20.0),
        );

        // Convert Order to Bill -> NO double deduction (physical & reserved both = 20)!
        await provider.convertOrderToBill(
          order: order,
          items: const [
            ErpBillLineItem(
              productId: 'sync_test_soap',
              productName: 'Sync Chandrika Soap Test',
              company: 'Wipro',
              category: 'Personal Care',
              subcategory: 'Soaps',
              packing: '75 g',
              unit: 'Pcs',
              unitsPerCase: 24,
              cases: 0,
              units: 10,
              mrp: 40,
              rate: 32,
              gstPercent: 18,
            ),
          ],
          invoiceNumber: 'INV-SYNC-1',
        );
        expect(
          OrderCatalogService.getLiveStock(
            'sync_test_soap',
            includeOrderReservations: false,
          ),
          equals(20.0),
        );
        expect(
          OrderCatalogService.getLiveStock(
            'sync_test_soap',
            includeOrderReservations: true,
          ),
          equals(20.0),
        );

        // Manual Sales Bill deducts remaining 20 units -> physical & order stock = 0
        final manualBill = await provider.createSalesBill(
          SalesBillModel(
            id: 'sb_sync_2',
            billNumber: 'INV-SYNC-2',
            pendingBillId: 'pb_sb_sync_2',
            firm: OrderCatalogService.purva,
            shopId: shop.id,
            shopName: shop.name,
            shopMobile: shop.mobileNumber,
            routeId: route.id,
            routeName: route.name,
            billDate: DateTime(2026, 12, 7),
            items: const [
              ErpBillLineItem(
                productId: 'sync_test_soap',
                productName: 'Sync Chandrika Soap Test',
                company: 'Wipro',
                category: 'Personal Care',
                subcategory: 'Soaps',
                packing: '75 g',
                unit: 'Pcs',
                unitsPerCase: 24,
                cases: 0,
                units: 20,
                mrp: 40,
                rate: 32,
                gstPercent: 18,
              ),
            ],
            subtotal: 640,
            totalGst: 115.2,
            grandTotal: 755.2,
          ),
        );
        expect(OrderCatalogService.getLiveStock('sync_test_soap'), equals(0.0));

        // Open OutletOrderBookingScreen in Order Login -> deducted-to-zero SKU MUST show red "Stock: 0 Pcs" (not disappear!)
        tester.view.physicalSize = const Size(1280, 800);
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
              home: OutletOrderBookingScreen(
                shop: shop,
                selectedDate: DateTime(2026, 12, 7),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final searchField = find.byType(TextField).first;
        await tester.enterText(searchField, 'Sync Chandrika Soap Test');
        await tester.pumpAndSettle();
        expect(
          find.text('SYNC CHANDRIKA SOAP TEST 75G Rs.40 CL24'),
          findsWidgets,
        );
        expect(find.text('Stock: 0'), findsWidgets);

        // Cancel manual bill via markDeliveryCancelled -> restores 20 units & removes uncollected awaiting_delivery pending bill!
        final pb = provider.allPendingBills.firstWhere(
          (p) => p.id == manualBill.pendingBillId,
        );
        await provider.markDeliveryCancelled(
          bill: pb,
          actor: office,
          note: 'Shop closed',
        );
        expect(
          OrderCatalogService.getLiveStock('sync_test_soap'),
          equals(20.0),
        );
        expect(
          provider.allPendingBills.any((p) => p.id == manualBill.pendingBillId),
          isFalse,
        );
        expect(
          provider.salesBills.firstWhere((b) => b.id == manualBill.id).status,
          equals('Cancelled'),
        );
      },
    );

    testWidgets(
      'Alt+S opens complete Stock List popup with single search bar, highlights Out-of-Stock items in RED, and adds selected SKU to Sales & Purchase vouchers',
      (tester) async {
        final office = UserModel(
          id: 'u_off_alts_1',
          phone: '9999900090',
          name: 'Office AltS',
          role: UserRole.office,
          password: '123',
        );
        SharedPreferences.setMockInitialValues({
          'app_sample_data_initialized_v1': true,
          'app_users_cache_v1': jsonEncode([office.toJson()]),
          'current_logged_in_user_id_v1': office.id,
        });

        final auth = AuthProvider();
        await auth.initialize();
        final provider = CollectionProvider();
        await provider.initialize();
        addTearDown(provider.dispose);
        addTearDown(auth.dispose);
        addTearDown(() => PurchaseBillAiService.clearSavedItemChoicesForTest());

        await provider.addCustomProduct(
          const CatalogProduct(
            id: 'alts_in_stock',
            name: 'AltS Active Soap',
            company: 'Wipro',
            category: 'Personal Care',
            subcategory: 'Soaps',
            packing: '100g',
            firm: OrderCatalogService.purva,
            defaultUnit: 'Pcs',
            unitsPerCase: 24,
            mrp: 35,
            purchaseRate: 25,
            rate: 29,
            gstPercent: 18,
            stock: 18,
          ),
        );
        await provider.addCustomProduct(
          const CatalogProduct(
            id: 'alts_out_stock',
            name: 'AltS Dry Balm',
            company: 'Emami',
            category: 'Health',
            subcategory: 'Balm',
            packing: '10g',
            firm: OrderCatalogService.purva,
            defaultUnit: 'Pcs',
            unitsPerCase: 12,
            mrp: 45,
            purchaseRate: 30,
            rate: 36,
            gstPercent: 12,
            stock: 0,
            availability: 'Out of Stock',
          ),
        );

        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: auth),
              ChangeNotifierProvider.value(value: provider),
            ],
            child: const MaterialApp(home: OfficeBillingHubScreen()),
          ),
        );
        await tester.pumpAndSettle();

        // F8 Sales Voucher: docked stock panels are absent
        await tester.tap(find.text('Manual Sales Bill').last);
        await tester.pumpAndSettle();
        expect(find.text('List of Stock Items'), findsNothing);
        expect(find.byType(ErpCatalogBrowserPane), findsNothing);

        // Press Alt+S -> TallyStockListDialog opens with ONE search bar and complete stock
        await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyS);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('alt_s_stock_search_field')),
          findsOneWidget,
        );
        expect(find.text('ALTS ACTIVE SOAP 100G Rs.35 CL24'), findsOneWidget);
        expect(find.text('ALTS DRY BALM 10G Rs.45 CL12'), findsOneWidget);

        // Verify Out of Stock row has red 'OUT OF STOCK (0)' badge with #DC2626 color & #FEF2F2 container
        final outBadge = find.text('OUT OF STOCK (0)');
        expect(outBadge, findsWidgets);
        final outText = tester.widget<Text>(outBadge.first);
        expect(outText.style?.color, equals(const Color(0xFFDC2626)));

        // Filter via single search bar for AltS Active Soap and press Enter to add to Sales bill
        await tester.enterText(
          find.byKey(const ValueKey('alt_s_stock_search_field')),
          'AltS Active Soap',
        );
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('alloc_cs_field')),
          '1',
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('alloc_confirm_btn')));
        await tester.pumpAndSettle();

        // Dialog dismissed & item added to Sales Voucher grid
        expect(
          find.byKey(const ValueKey('alt_s_stock_search_field')),
          findsNothing,
        );
        expect(
          find.textContaining('ALTS ACTIVE SOAP 100G Rs.35 CL24'),
          findsWidgets,
        );

        // Switch to F9 Purchase Voucher & press Alt+S -> opens Purchase stock list (Pur Rate column) & picks Out-of-Stock SKU for inward
        await tester.sendKeyEvent(LogicalKeyboardKey.f9);
        await tester.pumpAndSettle();
        expect(find.text('F9 : PURCHASE'), findsOneWidget);

        await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyS);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
        await tester.pumpAndSettle();

        expect(find.text('Pur Rate'), findsOneWidget);
        await tester.enterText(
          find.byKey(const ValueKey('alt_s_stock_search_field')),
          'AltS Dry Balm',
        );
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('alloc_confirm_btn')));
        await tester.pumpAndSettle();

        expect(
          find.textContaining('ALTS DRY BALM 10G Rs.45 CL12'),
          findsWidgets,
        );
      },
    );

    testWidgets(
      'MarathiSearchHelper produces clean proper English names and Billing ERP follows corner EN/MR toggle while Tally XML always exports English',
      (tester) async {
        expect(
          MarathiSearchHelper.toEnglishDisplay(
            'संभाजी किराणा आणि प्रोव्हिजन्स',
          ),
          equals('Sambhaji Kirana & Provisions'),
        );
        expect(
          MarathiSearchHelper.toEnglishDisplay('प्रांजल सुपरमार्केट'),
          equals('Pranjal Supermarket'),
        );
        expect(
          MarathiSearchHelper.toEnglishDisplay('साईकृपा स्टोअर्स'),
          equals('Saikrupa Stores'),
        );
        expect(
          MarathiSearchHelper.toEnglishDisplay('रामकिराणा जनरल स्टोअर्स'),
          equals('Ram Kirana General Stores'),
        );
        expect(
          MarathiSearchHelper.toEnglishDisplay('आदित्य हॅप्पी कॉर्नर'),
          equals('Aditya Happy Corner'),
        );
        expect(
          MarathiSearchHelper.toEnglishDisplay(
            'चऱ्होली आंबेठाण राजगुरुनगर मेदनकरवाडी म्हाळुंगे',
          ),
          equals('Charholi Ambethan Rajgurunagar Medankarwadi Mhalunge'),
        );
        expect(
          MarathiSearchHelper.toEnglishDisplay('शिवशंभो मेडिकल अँड बेकरी'),
          equals('Shivshambho Medical & Bakery'),
        );
        expect(
          MarathiSearchHelper.toEnglishDisplay('दुर्गा माता सुविधा केंद्र'),
          equals('Durga Mata Suvidha Kendra'),
        );
        expect(
          MarathiSearchHelper.toEnglishDisplay('राधा कृष्ण डेअरी'),
          equals('Radha Krishna Dairy'),
        );
        expect(
          MarathiSearchHelper.toEnglishDisplay('कुरूळी निघोजे चिंबळी'),
          equals('Kuruli Nighoje Chimbali'),
        );
        expect(
          MarathiSearchHelper.toEnglishDisplay('चंदन मेडिकल अँड मार्ट'),
          equals('Chandan Medical & Mart'),
        );
        expect(
          MarathiSearchHelper.toEnglishDisplay('ज्ञानेश्वर सुपर मार्केट'),
          equals('Dnyaneshwar Super Market'),
        );

        final office = UserModel.getInitialUsers().firstWhere(
          (u) => u.isOffice,
        );
        final route = RouteModel(id: 'r_mr_amb', name: 'आंबेठाण');
        final shop = ShopModel(
          id: 's_mr_sambhaji',
          name: 'संभाजी किराणा आणि प्रोव्हिजन्स',
          address: 'चऱ्होली रोड',
          mobileNumber: '9822001122',
          routeId: route.id,
          routeName: route.name,
        );
        final shopNoAlias = ShopModel(
          id: 's_mr_aditya',
          name: 'आदित्य सुपर मार्केट',
          address: 'बालाजीनगर',
          mobileNumber: '9763621762',
          routeId: route.id,
          routeName: 'बालाजीनगर',
        );

        SharedPreferences.setMockInitialValues({
          'app_sample_data_initialized_v1': true,
          'app_prefer_english_outlets_v1': false,
          'app_users_cache_v1': jsonEncode([office.toJson()]),
          'current_logged_in_user_id_v1': office.id,
          'app_routes_v1': [jsonEncode(route.toJson())],
          'app_shops_v1': [
            jsonEncode(shop.toJson()),
            jsonEncode(shopNoAlias.toJson()),
          ],
        });

        final auth = AuthProvider();
        await auth.initialize();
        final provider = CollectionProvider();
        await provider.initialize();
        addTearDown(provider.dispose);
        addTearDown(auth.dispose);
        addTearDown(() => PurchaseBillAiService.clearSavedItemChoicesForTest());
        provider.setCurrentUser(office);
        await provider.saveEnglishNameOverride(
          sourceName: route.name,
          englishName: 'Ambethan',
        );
        await provider.saveEnglishNameOverride(
          sourceName: shop.name,
          englishName: 'Sambhaji Kirana & Provisions',
        );
        await provider.saveEnglishNameOverride(
          sourceName: 'साईकृपा ट्रेडर्स',
          englishName: 'Saikrupa Traders',
        );

        // With EN toggle OFF, UI stays in Marathi cleanly
        expect(provider.preferEnglishOutlets, isFalse);

        final ord = SalesOrderModel(
          id: 'ord_en_chk_1',
          orderNumber: 'ORD-EN-1',
          firm: OrderCatalogService.purva,
          routeId: route.id,
          routeName: route.name,
          shopId: shop.id,
          shopName: shop.name,
          shopMobile: shop.mobileNumber,
          salesmanName: 'राहुल',
          orderDate: DateTime(2026, 12, 7),
          items: const [],
          totalAmount: 1000,
          totalQuantity: 10,
        );
        await provider.addSalesOrder(ord);

        await provider.savePurchaseBill(
          PurchaseBillModel(
            id: 'pb_mr_sup_1',
            billNumber: 'PUR-EN-1',
            firm: OrderCatalogService.purva,
            supplierName: 'साईकृपा ट्रेडर्स',
            purchaseDate: DateTime(2026, 12, 7),
            items: const [],
            subtotal: 500,
            totalGst: 90,
            grandTotal: 590,
          ),
        );

        await provider.createSalesBill(
          SalesBillModel(
            id: 'sb_en_chk_1',
            billNumber: 'INV-EN-1',
            firm: OrderCatalogService.purva,
            routeId: route.id,
            routeName: route.name,
            shopId: shop.id,
            shopName: shop.name,
            billDate: DateTime(2026, 12, 7),
            items: const [],
            subtotal: 800,
            totalGst: 144,
            grandTotal: 944,
            pendingBillId: 'pb_sb_en_chk_1',
          ),
          deductStock: false,
        );

        // Tally XML export of Sales Bills STILL always converts party & route to English
        final salesXml = TallyIntegrationService.generateSalesBillsXml(
          bills: provider.salesBills,
          companyName: 'Purva Enterprises',
        );
        expect(salesXml, contains('Sambhaji Kirana &amp; Provisions'));
        expect(salesXml, contains('Route: Ambethan'));
        expect(RegExp(r'[\u0900-\u097F]').hasMatch(salesXml), isFalse);

        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: auth),
              ChangeNotifierProvider.value(value: provider),
            ],
            child: const MaterialApp(home: OfficeBillingHubScreen()),
          ),
        );
        await tester.pumpAndSettle();

        // In Marathi mode (toggle OFF), Billing Hub displays Marathi names even when explicit alias exists
        expect(
          find.textContaining('संभाजी किराणा आणि प्रोव्हिजन्स'),
          findsWidgets,
        );
        expect(find.textContaining('Route: आंबेठाण'), findsWidgets);

        // Tap EN toggle button -> Billing Hub MUST convert ALL outlets/routes/ledgers to English (with or without explicit alias!)
        await tester.tap(
          find.byKey(const ValueKey('outlet_language_toggle_button')),
        );
        await tester.pumpAndSettle();
        expect(provider.preferEnglishOutlets, isTrue);

        // Order -> Bill renders outlet name, route & staff in English
        expect(
          find.textContaining('Sambhaji Kirana & Provisions'),
          findsWidgets,
        );
        expect(find.textContaining('Route: Ambethan'), findsWidgets);
        expect(find.textContaining('संभाजी'), findsNothing);
        expect(find.textContaining('आंबेठाण'), findsNothing);

        // F8 Manual Sales renders route dropdown & party autocomplete in English
        await tester.tap(find.text('Manual Sales Bill').last);
        await tester.pumpAndSettle();
        expect(find.text('Sambhaji Kirana & Provisions'), findsWidgets);
        await tester.sendKeyEvent(LogicalKeyboardKey.f5);
        await tester.pumpAndSettle();
        expect(find.text('Sambhaji Kirana & Provisions'), findsWidgets);

        // Day Book (F10) renders Sales outlet/route & Purchase supplier in English
        await tester.ensureVisible(find.text('Day Book (F10)'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Day Book (F10)'));
        await tester.pumpAndSettle();
        expect(
          find.textContaining('Sambhaji Kirana & Provisions'),
          findsWidgets,
        );
        expect(find.textContaining('Ambethan'), findsWidgets);
        expect(find.textContaining('Saikrupa Traders'), findsWidgets);
        expect(find.textContaining('साईकृपा'), findsNothing);

        // Ledger (F7) renders ALL Sundry Debtors & Routes in English (including shops with NO explicit alias!)
        await tester.ensureVisible(find.text('Ledger').last);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Ledger').last);
        await tester.pumpAndSettle();
        expect(find.text('Sambhaji Kirana & Provisions'), findsWidgets);
        expect(find.text('Aditya Super Market'), findsWidgets);
        expect(find.textContaining('Balajinagar'), findsWidgets);
        expect(find.textContaining('आदित्य'), findsNothing);
        expect(find.textContaining('बालाजीनगर'), findsNothing);

        // Toggle back to Marathi -> Ledger switches cleanly back to Marathi
        await tester.tap(
          find.byKey(const ValueKey('outlet_language_toggle_button')),
        );
        await tester.pumpAndSettle();
        expect(provider.preferEnglishOutlets, isFalse);
        expect(find.text('आदित्य सुपर मार्केट'), findsWidgets);
        expect(find.text('संभाजी किराणा आणि प्रोव्हिजन्स'), findsWidgets);
        expect(find.text('Aditya Super Market'), findsNothing);
      },
    );

    test(
      'route and outlet displays support EN/MR switching, persist explicit English aliases, and reverse-map to Marathi',
      () async {
        final route = RouteModel(id: 'r_bilingual', name: 'शिवाजीनगर बीट');
        final shop = ShopModel(
          id: 's_bilingual',
          name: 'साईकृपा किराणा',
          address: '',
          mobileNumber: '',
          routeId: route.id,
          routeName: route.name,
        );
        SharedPreferences.setMockInitialValues({
          'app_sample_data_initialized_v1': true,
          'app_routes_v1': [jsonEncode(route.toJson())],
          'app_shops_v1': [jsonEncode(shop.toJson())],
        });

        final provider = CollectionProvider();
        await provider.initialize();
        addTearDown(provider.dispose);

        // Marathi mode (default false) shows Marathi
        expect(provider.formatBillingDisplay(route.name), route.name);
        expect(provider.formatBillingDisplay(shop.name), shop.name);

        await provider.saveEnglishNameOverride(
          sourceName: route.name,
          englishName: 'Shivajinagar Beat',
        );
        await provider.saveEnglishNameOverride(
          sourceName: shop.name,
          englishName: 'Saikrupa Kirana',
        );
        await provider.saveEnglishNameOverride(
          sourceName: 'साईकृपा\u200D किराणा',
          englishName: 'Saikrupa Kirana',
        );

        // Marathi mode STILL keeps clean Marathi even with English alias saved, and reverse-maps English Tally alias back to Marathi
        expect(provider.formatBillingDisplay(route.name), route.name);
        expect(provider.formatBillingDisplay('Shivajinagar Beat'), route.name);

        // Switch to English mode -> shows explicit English overrides + transliterated names cleanly
        await provider.setPreferEnglishOutlets(true);
        expect(provider.formatBillingDisplay(route.name), 'Shivajinagar Beat');
        expect(provider.formatBillingDisplay(shop.name), 'Saikrupa Kirana');
        expect(
          MarathiSearchHelper.toEnglishDisplay('साईकृपा\u200C किराणा'),
          'Saikrupa Kirana',
        );

        final preferences = await SharedPreferences.getInstance();
        final savedAliases =
            jsonDecode(preferences.getString('app_english_name_aliases_v1')!)
                as Map<String, dynamic>;
        expect(
          savedAliases[MarathiSearchHelper.normalizeDisplayNameKey(route.name)],
          'Shivajinagar Beat',
        );
        expect(
          savedAliases[MarathiSearchHelper.normalizeDisplayNameKey(shop.name)],
          'Saikrupa Kirana',
        );

        final reloadedProvider = CollectionProvider();
        await reloadedProvider.initialize();
        addTearDown(reloadedProvider.dispose);
        expect(reloadedProvider.preferEnglishOutlets, isTrue);
        expect(
          reloadedProvider.formatBillingDisplay(route.name),
          'Shivajinagar Beat',
        );
      },
    );

    test(
      'Product search supports shorthand, spacing, rs/MRP tokens, ranks exact 500ML ₹129 DFC Citrus #1 in Manas Sales, and strictly isolates Purva vs Manas',
      () async {
        SharedPreferences.setMockInitialValues({
          'app_sample_data_initialized_v1': true,
        });
        final provider = CollectionProvider();
        await provider.initialize();
        addTearDown(provider.dispose);

        final manasOptions = TallyStockItemOption.buildOptions(
          preferredFirm: OrderCatalogService.manas,
        );
        expect(
          manasOptions.every(
            (o) => o.product.firm == OrderCatalogService.manas,
          ),
          isTrue,
        );

        for (final query in ['DFC Citrus 500ml rs 129', 'DFC citrus 129']) {
          final results = TallyStockItemOption.filterAndSort(
            options: manasOptions,
            rawQuery: query,
            preferredFirm: OrderCatalogService.manas,
          );
          expect(results, isNotEmpty, reason: 'Expected match for "$query"');
          final top = results.first;
          expect(
            top.product.name,
            'LYS DFC CITRUS 500ML Rs.129 CL24',
            reason: 'Expected DFC Citrus 500ML #1 for "$query"',
          );
          expect(top.mrp, 129.0, reason: 'Expected MRP 129 #1 for "$query"');
          expect(
            top.variant,
            isNull,
            reason: 'Flat Tally SKU, no pack variant for "$query"',
          );
          expect(
            (top.variant?.label ?? '').toUpperCase(),
            isNot(contains('JASMIN')),
            reason:
                'Expected base 500ML variant ahead of JASMIN #2 for "$query"',
          );
          expect(
            results.any((o) => (o.variant?.label ?? '').contains('1129')),
            isFalse,
            reason: 'Token "129" should not false-match ₹1129 for "$query"',
          );

          final catalogMatches = OrderCatalogService.getProducts(query: query);
          expect(catalogMatches, isNotEmpty);
          expect(
            catalogMatches.first.id,
            'manas_reckitt_lys_dfc_citrus_500ml_rs_129_cl24',
            reason: 'OrderCatalogService.getProducts failed for "$query"',
          );
        }

        // Numeric boundary check: standalone "129" must not false-match ₹1129 5LTR.
        final mrp129Results = TallyStockItemOption.filterAndSort(
          options: manasOptions,
          rawQuery: '129',
          preferredFirm: OrderCatalogService.manas,
        );
        expect(
          mrp129Results.any(
            (o) =>
                o.product.id ==
                    'manas_reckitt_lys_dfc_citrus_500ml_rs_129_cl24' &&
                o.mrp == 129.0,
          ),
          isTrue,
        );
        expect(
          mrp129Results.any((o) => (o.variant?.label ?? '').contains('1129')),
          isFalse,
        );

        // Strict firm isolation: Purva options must NEVER include Manas SKUs (Harpic / Lizol).
        final purvaOptions = TallyStockItemOption.buildOptions(
          preferredFirm: OrderCatalogService.purva,
        );
        expect(
          purvaOptions.every(
            (o) => o.product.firm == OrderCatalogService.purva,
          ),
          isTrue,
        );
        for (final manasQuery in [
          'har',
          'harpic',
          'DFC Citrus 500ml rs 129',
          'Lizol',
        ]) {
          final purvaHits = TallyStockItemOption.filterAndSort(
            options: purvaOptions,
            rawQuery: manasQuery,
            preferredFirm: OrderCatalogService.purva,
          );
          expect(
            purvaHits.any((o) => o.product.firm != OrderCatalogService.purva),
            isFalse,
            reason: 'Purva search "$manasQuery" leaked non-Purva product',
          );
        }
      },
    );

    testWidgets(
      'Manual Sales Bill (F8) and Stock List dialog strictly isolate Purva vs Manas products and find Lizol DFC Citrus 500ml ₹129 under Manas Sales',
      (tester) async {
        final office = UserModel.getInitialUsers().firstWhere(
          (u) => u.isOffice,
        );
        SharedPreferences.setMockInitialValues({
          'app_sample_data_initialized_v1': true,
          'app_users_cache_v1': jsonEncode([office.toJson()]),
          'current_logged_in_user_id_v1': office.id,
        });

        final auth = AuthProvider();
        await auth.initialize();
        final provider = CollectionProvider();
        await provider.initialize();
        addTearDown(provider.dispose);
        addTearDown(auth.dispose);
        addTearDown(() => PurchaseBillAiService.clearSavedItemChoicesForTest());
        provider.setCurrentUser(office);

        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: auth),
              ChangeNotifierProvider.value(value: provider),
            ],
            child: const MaterialApp(home: OfficeBillingHubScreen()),
          ),
        );
        await tester.pumpAndSettle();

        // Open F8 Manual Sales Bill under default Purva Enterprises -> Manas Harpic / Lizol must NOT appear
        await tester.tap(find.text('Manual Sales Bill').last);
        await tester.pumpAndSettle();

        final salesSearch = find.byKey(
          const ValueKey('tally_sales_item_search'),
        );
        await tester.tap(salesSearch);
        await tester.enterText(salesSearch, 'har');
        await tester.pumpAndSettle();
        expect(find.textContaining('HARPIC'), findsNothing);

        await tester.enterText(salesSearch, 'DFC citrus 129');
        await tester.pumpAndSettle();
        expect(find.textContaining('LYS DFC CITRUS'), findsNothing);
        await tester.enterText(salesSearch, '');
        await tester.pumpAndSettle();

        // Switch top active firm to Manas Sales -> Harpic and DFC Citrus appear
        await switchErpFirm(tester, OrderCatalogService.manas);
        await tester.tap(salesSearch);
        await tester.enterText(salesSearch, 'har');
        await tester.pumpAndSettle();
        expect(find.textContaining('HARPIC'), findsWidgets);

        await tester.enterText(salesSearch, 'DFC citrus 129');
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();

        expect(
          find.textContaining('LYS DFC CITRUS 500ML Rs.129 CL24'),
          findsWidgets,
        );

        // Verify TallyStockListDialog (Alt+S) under Purva excludes Lizol/Harpic
        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: auth),
              ChangeNotifierProvider.value(value: provider),
            ],
            child: const MaterialApp(
              home: Scaffold(
                body: TallyStockListDialog(
                  preferredFirm: OrderCatalogService.purva,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.enterText(
          find.descendant(
            of: find.byType(TallyStockListDialog),
            matching: find.byType(TextField),
          ).first,
          'har',
        );
        await tester.pumpAndSettle();
        expect(find.textContaining('HARPIC'), findsNothing);

        // Verify TallyStockListDialog (Alt+S) under Manas finds Lizol DFC Citrus 500ml ₹129
        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: auth),
              ChangeNotifierProvider.value(value: provider),
            ],
            child: const MaterialApp(
              home: Scaffold(
                body: TallyStockListDialog(
                  preferredFirm: OrderCatalogService.manas,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final dialogSearch = find.descendant(
          of: find.byType(TallyStockListDialog),
          matching: find.byType(TextField),
        );
        await tester.enterText(
          dialogSearch.first,
          'Lizol DFC Citrus 500ml rs 129',
        );
        await tester.pumpAndSettle();

        expect(
          find.textContaining('LYS DFC CITRUS 500ML Rs.129 CL24'),
          findsWidgets,
        );
        expect(find.textContaining('5LTR'), findsNothing);
      },
    );

    testWidgets(
      'F8 Manual Sales keyboard flow controls Accept Sales Voucher dialog with Arrows, Preview (Esc), Back (Esc), and Enter save',
      (tester) async {
        final office = UserModel.getInitialUsers().firstWhere(
          (u) => u.isOffice,
        );
        final route = RouteModel(id: 'r_kbd_test', name: 'Market Route');
        final shop = ShopModel(
          id: 's_kbd_test',
          name: 'A T A Kirana',
          address: 'Main Road',
          mobileNumber: '9822001100',
          routeId: route.id,
          routeName: route.name,
        );
        SharedPreferences.setMockInitialValues({
          'app_sample_data_initialized_v1': true,
          'app_users_cache_v1': jsonEncode([office.toJson()]),
          'current_logged_in_user_id_v1': office.id,
          'app_routes_v1': [jsonEncode(route.toJson())],
          'app_shops_v1': [jsonEncode(shop.toJson())],
        });

        final auth = AuthProvider();
        await auth.initialize();
        final provider = CollectionProvider();
        await provider.initialize();
        addTearDown(provider.dispose);
        addTearDown(auth.dispose);
        addTearDown(() => PurchaseBillAiService.clearSavedItemChoicesForTest());
        provider.setCurrentUser(office);

        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: auth),
              ChangeNotifierProvider.value(value: provider),
            ],
            child: const MaterialApp(home: OfficeBillingHubScreen()),
          ),
        );
        await tester.pumpAndSettle();
        await switchErpFirm(tester, OrderCatalogService.manas);

        // Tap SegmentedButton 'Manual Sales Bill' -> focus moves inside F8 voucher
        await tester.tap(find.text('Manual Sales Bill').last);
        await tester.pumpAndSettle();
        expect(find.text('F8 : SALES'), findsOneWidget);

        final rateModeChip = find.byKey(const ValueKey('sales_rate_mode_chip'));
        expect(tester.widget<FilterChip>(rateModeChip).selected, isFalse);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyI);
        await tester.pumpAndSettle();
        expect(tester.widget<FilterChip>(rateModeChip).selected, isFalse);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyG);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
        await tester.pumpAndSettle();
        expect(tester.widget<FilterChip>(rateModeChip).selected, isTrue);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyG);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
        await tester.pumpAndSettle();
        expect(tester.widget<FilterChip>(rateModeChip).selected, isFalse);

        // Pressing F5 must go to Party A/c inside F8 (not jump to Stock & Catalog tab)
        await tester.sendKeyEvent(LogicalKeyboardKey.f5);
        await tester.pumpAndSettle();
        expect(find.text('List of Ledger Accounts'), findsOneWidget);
        expect(find.text('F8 : SALES'), findsOneWidget);

        final partyField = find.byKey(
          const ValueKey('sales_party_autocomplete'),
        );
        expect(tester.widget<FilterChip>(rateModeChip).selected, isFalse);
        await tester.enterText(partyField, 'Tushar I Store');
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.keyI);
        await tester.pumpAndSettle();
        expect(tester.widget<FilterChip>(rateModeChip).selected, isFalse);

        // Press F6 -> Item Entry, add 1 item & advance back to Item Search
        await tester.sendKeyEvent(LogicalKeyboardKey.f6);
        await tester.pumpAndSettle();
        final salesSearch = find.byKey(
          const ValueKey('tally_sales_item_search'),
        );
        await tester.enterText(salesSearch, 'DFC citrus 129');
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        // Enter '1' CS then step CS -> UT -> Rate -> Disc -> ItemSearch via Enter
        await tester.enterText(
          find.byKey(const ValueKey('alloc_cs_field')),
          '1',
        );
        await tester.pumpAndSettle();
        for (var i = 0; i < 4; i++) {
          await tester.sendKeyEvent(LogicalKeyboardKey.enter);
          await tester.pumpAndSettle();
        }
        expect(
          tester.widget<TextField>(salesSearch).focusNode?.hasFocus,
          isTrue,
        );

        // Empty Enter opens Accept Sales Voucher?
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(find.text('Accept Sales Voucher?'), findsOneWidget);

        // ArrowLeft -> highlights Preview, Enter opens Tax Invoice Preview, Esc closes Preview
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(find.textContaining('Tax Invoice Preview'), findsOneWidget);

        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.textContaining('Tax Invoice Preview'), findsNothing);
        expect(provider.salesBills, isEmpty);

        // Re-open Accept dialog (focus returned cleanly to item search), test ArrowLeft x2 + Enter = Back without saving
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(find.text('Accept Sales Voucher?'), findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(find.text('Accept Sales Voucher?'), findsNothing);
        expect(provider.salesBills, isEmpty);

        // Re-open Accept dialog and press Enter (default Yes, Save) -> saves bill cleanly!
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(find.text('Accept Sales Voucher?'), findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(provider.salesBills.length, 1);

        // Dismiss Print prompt with Esc
        if (find.text('Print Tax Invoice?').evaluate().isNotEmpty) {
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await tester.pumpAndSettle();
        }
      },
    );

    test(
      'PurchaseBillAiService retries HTTP 503 overload across backup Gemini models and reports helpful message when all overloaded',
      () async {
        SharedPreferences.setMockInitialValues({
          'app_sample_data_initialized_v1': true,
          'gemini_api_key_v1': 'test-gemini-key',
        });
        await BillOcrService.saveApiKey('test-gemini-key');

        // Case 1: Primary fast model (gemini-2.5-flash) sends thinkingBudget=0, returns 503 twice -> backup model succeeds cleanly
        var calls = 0;
        Object? primaryThinkingBudget;
        final recoveringClient = MockClient((req) async {
          calls++;
          final bodyMap = jsonDecode(req.body) as Map<String, dynamic>;
          final genCfg = bodyMap['generationConfig'] as Map<String, dynamic>?;
          if (req.url.path.contains('gemini-2.5-flash') && calls <= 2) {
            primaryThinkingBudget =
                (genCfg?['thinkingConfig']
                    as Map<String, dynamic>?)?['thinkingBudget'];
            return http.Response('{"error":{"message":"overloaded"}}', 503);
          }
          return http.Response(
            jsonEncode({
              'candidates': [
                {
                  'content': {
                    'parts': [
                      {
                        'text': jsonEncode({
                          'detected_company_format': 'Fena Bill',
                          'bill_number': 'FEN-503',
                          'bill_date': '2026-12-07',
                          'supplier_name': 'Fena Pvt Ltd',
                          'firm_hint': 'Purva Enterprises',
                          'grand_total': 1000,
                          'items': [
                            {
                              'raw_name': 'NIP DISHWASH BAR 100X4',
                              'catalog_match_hint': 'Nip Dishwash Bar',
                              'brand_hint': 'Fena',
                              'cases': 1,
                              'loose_units': 0,
                              'purchase_rate': 500,
                              'rate_basis': 'per_case',
                              'gst_percent': 18,
                              'line_total': 1000,
                            },
                          ],
                        }),
                      },
                    ],
                  },
                },
              ],
            }),
            200,
          );
        });

        final recovered =
            await PurchaseBillAiService.extractAndMatchPurchaseBillFiles(
              files: [
                (
                  bytes: Uint8List.fromList([1, 2, 3, 4]),
                  mimeType: 'image/jpeg',
                  fileName: 'bill.jpg',
                ),
              ],
              httpClient: recoveringClient,
            );
        expect(calls, 3);
        expect(primaryThinkingBudget, 0);
        expect(recovered.success, isTrue);
        expect(recovered.billNumber, 'FEN-503');
        expect(recovered.items, isNotEmpty);

        // Case 2: All models persistently 503 -> Gemini 2.5 gets thinkingBudget=0 (no hidden hang) + friendly retry hint
        final seen25Budgets = <Object?>[];
        final overloadedClient = MockClient((req) async {
          if (req.url.path.contains('gemini-2.5-')) {
            final bodyMap = jsonDecode(req.body) as Map<String, dynamic>;
            final tc =
                (bodyMap['generationConfig']
                        as Map<String, dynamic>?)?['thinkingConfig']
                    as Map<String, dynamic>?;
            seen25Budgets.add(tc?['thinkingBudget']);
          }
          return http.Response('{"error":{"message":"busy"}}', 503);
        });
        final failed =
            await PurchaseBillAiService.extractAndMatchPurchaseBillFiles(
              files: [
                (
                  bytes: Uint8List.fromList([1, 2, 3, 4]),
                  mimeType: 'image/jpeg',
                  fileName: 'bill2.jpg',
                ),
              ],
              httpClient: overloadedClient,
            );
        expect(failed.success, isFalse);
        expect(failed.errorMessage, contains('temporarily busy'));
        expect(failed.errorMessage, contains('503'));
        expect(seen25Budgets, isNotEmpty);
        expect(seen25Budgets, everyElement(0));

        // Case 3: HTTP 400 Unknown thinkingConfig auto-heals, thought part[0] skipped, and truncated JSON recovers items cleanly!
        var healCalls = 0;
        final healingClient = MockClient((req) async {
          healCalls++;
          final bodyMap = jsonDecode(req.body) as Map<String, dynamic>;
          final genCfg = bodyMap['generationConfig'] as Map<String, dynamic>?;
          if (healCalls == 1 && genCfg?['thinkingConfig'] != null) {
            return http.Response(
              '{"error":{"message":"Unknown name thinkingConfig"}}',
              400,
            );
          }
          return http.Response(
            jsonEncode({
              'candidates': [
                {
                  'content': {
                    'parts': [
                      {'thought': true, 'text': 'internal reasoning'},
                      {
                        'text':
                            'Here is bill JSON:\n{"bill_number":"HEAL-99","items":[{"raw_name":"NIP BAR","cases":2,"purchase_rate":450,"rate_basis":"per_case","gst_percent":18,}, {"raw_name":"BROKEN',
                      },
                    ],
                  },
                },
              ],
            }),
            200,
          );
        });
        final healed =
            await PurchaseBillAiService.extractAndMatchPurchaseBillFiles(
              files: [
                (
                  bytes: Uint8List.fromList([1, 2, 3, 4]),
                  mimeType: 'image/jpeg',
                  fileName: 'bill_heal.jpg',
                ),
              ],
              httpClient: healingClient,
            );
        expect(healCalls, 2);
        expect(healed.success, isTrue);
        expect(healed.billNumber, equals('HEAL-99'));
        expect(healed.items.length, equals(1));

        // Case 4: Barcode/EAN noise tokens don't penalize matching, and total_units/cases never double-counts CS+UT
        OrderCatalogService.setCustomProducts([
          const CatalogProduct(
            id: 'ff_tandoori_100',
            name: 'FunFoods Tandoori Mayonnaise',
            company: 'FunFoods',
            firm: OrderCatalogService.purva,
            category: 'Sauces',
            subcategory: 'Mayo',
            packing: '100 g',
            defaultUnit: 'Pcs',
            unitsPerCase: 60,
            mrp: 49,
            rate: 42,
            purchaseRate: 36.96,
            gstPercent: 5,
            stock: 0,
          ),
        ]);
        final oetker = PurchaseBillAiService.parseAndMatchStructuredJson(
          preferredFirm: OrderCatalogService.purva,
          rawJsonText: jsonEncode({
            'bill_number': 'MH2INV2603545',
            'grand_total': 4656.96,
            'items': [
              {
                'raw_name':
                    'Veg Mayonnaise Tandoori Masala 100g EAN #8906002008827',
                'brand_hint': 'FunFoods',
                'cases': 2,
                'loose_units': 72,
                'total_units': 120,
                'purchase_rate': 36.96,
                'mrp': 49,
                'gst_percent': 5,
                'line_total': 4656.96,
              },
            ],
          }),
        );
        expect(oetker.success, isTrue);
        expect(oetker.items.length, 1);
        final oetkerItem = oetker.items.first;
        expect(oetkerItem.status, AiPurchaseMatchStatus.matched);
        expect(oetkerItem.bestMatch?.product.id, 'ff_tandoori_100');
        expect(oetkerItem.cases, 2);
        expect(oetkerItem.looseUnits, 0);
        expect(oetkerItem.totalUnits, 120);
      },
    );

    testWidgets('F8 Manual Sales blocks adding and saving 0 UT out-of-stock items', (
      tester,
    ) async {
      final office = UserModel.getInitialUsers().firstWhere((u) => u.isOffice);
      final route = RouteModel(id: 'r_zero_blk', name: 'Chakan');
      final shop = ShopModel(
        id: 's_zero_blk',
        name: 'Shree Traders',
        address: 'Midc',
        mobileNumber: '9811223344',
        routeId: route.id,
        routeName: route.name,
      );
      SharedPreferences.setMockInitialValues({
        'app_sample_data_initialized_v1': true,
        'app_users_cache_v1': jsonEncode([office.toJson()]),
        'current_logged_in_user_id_v1': office.id,
        'app_routes_v1': [jsonEncode(route.toJson())],
        'app_shops_v1': [jsonEncode(shop.toJson())],
      });

      final auth = AuthProvider();
      await auth.initialize();
      final provider = CollectionProvider();
      await provider.initialize();
      addTearDown(provider.dispose);
      addTearDown(auth.dispose);
      provider.setCurrentUser(office);

      await provider.addCustomProduct(
        const CatalogProduct(
          id: 'zero_blk_fena_test',
          name: 'Zero Stock Fena Soap Test',
          company: 'Fena',
          category: 'Home Care',
          subcategory: 'Detergents',
          packing: '240 g',
          firm: OrderCatalogService.purva,
          defaultUnit: 'Pcs',
          unitsPerCase: 60,
          mrp: 10,
          purchaseRate: 6.0,
          rate: 6.64,
          gstPercent: 18,
          stock: 0,
          availability: 'Out of Stock',
        ),
      );

      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: auth),
            ChangeNotifierProvider.value(value: provider),
          ],
          child: const MaterialApp(home: OfficeBillingHubScreen()),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Manual Sales Bill').last);
      await tester.pumpAndSettle();

      // Try adding zero-stock SKU from item search bar -> blocked with message, no row added
      final salesSearch = find.byKey(const ValueKey('tally_sales_item_search'));
      await tester.enterText(salesSearch, 'Zero Stock Fena Soap Test');
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();

      expect(find.text('No items added'), findsOneWidget);
      expect(find.textContaining('Live Stock is 0'), findsOneWidget);

      // Try picking zero-stock SKU from Alt+S Stock List in Sales mode -> stays blocked in dialog
      await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyS);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('alt_s_stock_search_field')),
        'Zero Stock Fena Soap Test',
      );
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('alt_s_stock_search_field')),
        findsOneWidget,
      );
      expect(
        find.textContaining(
          'Out of Stock (0 Pcs) — record Purchase Inward first',
        ),
        findsOneWidget,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      // Even if an existing order carries a 0-stock row into billing, Save is blocked until Remove Zeros
      final zeroOrder = SalesOrderModel(
        id: 'ord_zero_blk_1',
        orderNumber: 'ORD-ZERO-1',
        firm: OrderCatalogService.purva,
        routeId: route.id,
        routeName: route.name,
        shopId: shop.id,
        shopName: shop.name,
        shopMobile: shop.mobileNumber,
        salesmanName: 'Office',
        orderDate: DateTime(2026, 12, 7),
        items: [
          OrderItem(
            productId: 'zero_blk_fena_test',
            productName: 'Zero Stock Fena Soap Test',
            company: 'Fena',
            category: 'Home Care',
            subcategory: 'Detergents',
            packing: '240 g',
            rate: 6.64,
            quantity: 60,
            cases: 1,
            units: 0,
            unitsPerCase: 60,
          ),
        ],
        totalAmount: 470,
        totalQuantity: 60,
      );
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: auth),
            ChangeNotifierProvider.value(value: provider),
          ],
          child: MaterialApp(
            key: const ValueKey('zero_blk_order_app'),
            home: Scaffold(
              body: ErpSalesInvoiceBuilder(sourceOrder: zeroOrder),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('save_sales_bill_button')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('save_sales_bill_button')));
      await tester.pumpAndSettle();

      expect(provider.salesBills, isEmpty);
      expect(find.textContaining('Out of Stock (0 UT)'), findsWidgets);
    });

    testWidgets(
      'Gateway Sales (F8), Purchase (F9) & Receipt (F6) menus operate via Arrows/Enter, Item popup stays closed on focus, and Route->Outlet->Item->Save/Save&Print works smoothly',
      (tester) async {
        final office = UserModel.getInitialUsers().firstWhere(
          (u) => u.isOffice,
        );
        final route = RouteModel(id: 'r_chakan', name: 'Chakan');
        final shop = ShopModel(
          id: 's_chakan_1',
          name: 'Sai Super Market',
          address: 'Main Road',
          mobileNumber: '9822110099',
          routeId: route.id,
          routeName: route.name,
        );
        SharedPreferences.setMockInitialValues({
          'app_sample_data_initialized_v1': true,
          'app_users_cache_v1': jsonEncode([office.toJson()]),
          'current_logged_in_user_id_v1': office.id,
          'app_routes_v1': [jsonEncode(route.toJson())],
          'app_shops_v1': [jsonEncode(shop.toJson())],
        });
        final auth = AuthProvider();
        final provider = CollectionProvider();
        await auth.initialize();
        await provider.initialize();
        addTearDown(provider.dispose);
        addTearDown(auth.dispose);
        addTearDown(() => PurchaseBillAiService.clearSavedItemChoicesForTest());
        provider.setCurrentUser(office);
        await provider.addCustomProduct(
          const CatalogProduct(
            id: 'menu_flow_sku',
            name: 'Menu Flow Biscuit',
            company: 'Cadbury',
            category: 'Chocolates',
            subcategory: 'Biscuits',
            packing: '10 Pcs',
            rate: 20.0,
            purchaseRate: 16.0,
            mrp: 25.0,
            gstPercent: 5.0,
            unitsPerCase: 10,
            stock: 60.0,
          ),
        );

        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: auth),
              ChangeNotifierProvider.value(value: provider),
            ],
            child: const MaterialApp(home: OfficeBillingHubScreen()),
          ),
        );
        await tester.pumpAndSettle();

        // 1. Tap F8 Sales Gateway pill -> shows New Bill / Register / Order->Bill menu
        await tester.tap(find.text('Sales').first);
        await tester.pumpAndSettle();
        expect(find.text('F8 : SALES MENU'), findsOneWidget);
        expect(find.text('1. New Bill'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('sales_inline_menu_reg')),
          findsOneWidget,
        );

        // Press Enter on '1. New Bill' -> opens F8 SALES starting at Route (All Routes popup open, Item dropdown CLOSED!)
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(find.text('F8 : SALES'), findsOneWidget);
        expect(find.textContaining('Matching Stock Items'), findsNothing);
        expect(find.textContaining('All Routes'), findsWidgets);

        // Press Enter on Route -> focuses Party Outlet; press Enter -> focuses quiet Item Search
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(find.textContaining('Matching Stock Items'), findsNothing);

        // Enter item query -> opens dropdown -> Enter picks item into Allocation Popup -> Enter x4 adds row!
        final itemSearch = find.byKey(
          const ValueKey('tally_sales_item_search'),
        );
        await tester.enterText(itemSearch, 'Menu Flow Biscuit');
        await tester.pumpAndSettle();
        expect(find.textContaining('Matching Stock Items'), findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('alloc_confirm_btn')), findsOneWidget);
        await tester.enterText(
          find.byKey(const ValueKey('alloc_cs_field')),
          '1',
        );
        await tester.pumpAndSettle();
        for (int i = 0; i < 4; i++) {
          await tester.sendKeyEvent(LogicalKeyboardKey.enter);
          await tester.pumpAndSettle();
        }
        expect(find.byKey(const ValueKey('alloc_confirm_btn')), findsNothing);
        expect(
          find.textContaining('MENU FLOW BISCUIT Rs.25 CL10'),
          findsWidgets,
        );

        // Empty Enter opens Accept Sales Voucher with Save & Save & Print
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();
        expect(find.text('Accept Sales Voucher?'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('accept_voucher_save_btn')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('accept_voucher_save_print_btn')),
          findsOneWidget,
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('accept_voucher_save_btn')));
        await tester.pumpAndSettle();
        expect(provider.salesBills.length, equals(1));

        // 2. Tap F6 Receipt Gateway pill -> New Receipt / Receipt Register menu
        await tester.tap(find.text('Receipt').first);
        await tester.pumpAndSettle();
        expect(find.text('Receipt Collection (F6)'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('mode_menu_option_new')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('mode_menu_option_register')),
          findsOneWidget,
        );
        await tester.tap(
          find.byKey(const ValueKey('mode_menu_option_register')),
        );
        await tester.pumpAndSettle();
        expect(find.textContaining('Receipt Register'), findsOneWidget);
      },
    );

    testWidgets(
      'End-to-End Stock Cycle & Master Hub Price Sync + 2-Day-Later Bill Edit Stock Revert & Divide Bill by Company',
      (tester) async {
        final office = UserModel.getInitialUsers().firstWhere(
          (u) => u.isOffice,
        );
        final route = RouteModel(id: 'r_khed', name: 'Khed');
        final shop = ShopModel(
          id: 's_khed_1',
          name: 'Mahalaxmi Mart',
          address: 'Bazar Peth',
          mobileNumber: '9822334455',
          routeId: route.id,
          routeName: route.name,
        );
        SharedPreferences.setMockInitialValues({
          'app_sample_data_initialized_v1': true,
          'app_users_cache_v1': jsonEncode([office.toJson()]),
          'current_logged_in_user_id_v1': office.id,
          'app_routes_v1': [jsonEncode(route.toJson())],
          'app_shops_v1': [jsonEncode(shop.toJson())],
        });
        final auth = AuthProvider();
        final provider = CollectionProvider();
        await auth.initialize();
        await provider.initialize();
        addTearDown(provider.dispose);
        addTearDown(auth.dispose);
        addTearDown(() => PurchaseBillAiService.clearSavedItemChoicesForTest());
        provider.setCurrentUser(office);

        await provider.addCustomProduct(
          const CatalogProduct(
            id: 'cycle_cadbury',
            name: 'Cycle Dairy Milk',
            company: 'Cadbury',
            category: 'Chocolates',
            subcategory: 'Bars',
            packing: '10 Pcs',
            rate: 10.0,
            purchaseRate: 8.0,
            mrp: 12.0,
            gstPercent: 5.0,
            unitsPerCase: 10,
            stock: 0.0,
          ),
        );
        await provider.addCustomProduct(
          const CatalogProduct(
            id: 'cycle_fena',
            name: 'Cycle Fena Bar',
            company: 'Fena',
            category: 'Detergent',
            subcategory: 'Bars',
            packing: '10 Pcs',
            rate: 15.0,
            purchaseRate: 12.0,
            mrp: 18.0,
            gstPercent: 18.0,
            unitsPerCase: 10,
            stock: 50.0,
          ),
        );

        // 1. Purchase Bill adds +100 UT to Cycle Dairy Milk
        await provider.savePurchaseBill(
          PurchaseBillModel(
            id: 'pur_cycle_1',
            billNumber: 'PUR-CYC-1',
            firm: 'Purva Enterprises',
            supplierName: 'Mondelez Dist',
            purchaseDate: DateTime(2026, 12, 1),
            items: const [
              ErpBillLineItem(
                productId: 'cycle_cadbury',
                productName: 'Cycle Dairy Milk',
                company: 'Cadbury',
                unit: 'Pcs',
                unitsPerCase: 10,
                cases: 10,
                units: 0,
                rate: 8.0,
                gstPercent: 5.0,
              ),
            ],
            subtotal: 800,
            totalGst: 40,
            roundOff: 0,
            grandTotal: 840,
          ),
        );
        expect(
          OrderCatalogService.getLiveStock('cycle_cadbury'),
          equals(100.0),
        );

        // 2. Salesman Booked Order reserves -20 UT -> Order Login available becomes 80 UT
        await provider.addSalesOrder(
          SalesOrderModel(
            id: 'ord_cycle_1',
            orderNumber: 'ORD-CYC-1',
            firm: 'Purva Enterprises',
            routeId: route.id,
            routeName: route.name,
            shopId: shop.id,
            shopName: shop.name,
            shopMobile: shop.mobileNumber,
            salesmanName: 'Akash',
            orderDate: DateTime(2026, 12, 2),
            items: [
              OrderItem(
                productId: 'cycle_cadbury',
                productName: 'Cycle Dairy Milk',
                company: 'Cadbury',
                category: 'Chocolates',
                subcategory: 'Bars',
                packing: '10 Pcs',
                rate: 10.0,
                quantity: 20,
                cases: 2,
                units: 0,
                unitsPerCase: 10,
              ),
            ],
            totalAmount: 200,
            totalQuantity: 20,
          ),
        );
        expect(OrderCatalogService.getLiveStock('cycle_cadbury'), equals(80.0));

        // 3. Create Combined Sales Bill (Cadbury 30 UT + Fena 10 UT) -> Dairy Milk available becomes 50 UT, Fena 40 UT
        await provider.createSalesBill(
          SalesBillModel(
            id: 'sb_comb_1',
            billNumber: 'PE-COMB-1',
            firm: 'Purva Enterprises',
            routeId: route.id,
            routeName: route.name,
            shopId: shop.id,
            shopName: shop.name,
            billDate: DateTime(2026, 12, 3),
            items: const [
              ErpBillLineItem(
                productId: 'cycle_cadbury',
                productName: 'Cycle Dairy Milk',
                company: 'Cadbury',
                unit: 'Pcs',
                unitsPerCase: 10,
                cases: 3,
                units: 0,
                mrp: 12,
                rate: 10.0,
                gstPercent: 5.0,
              ),
              ErpBillLineItem(
                productId: 'cycle_fena',
                productName: 'Cycle Fena Bar',
                company: 'Fena',
                unit: 'Pcs',
                unitsPerCase: 10,
                cases: 1,
                units: 0,
                mrp: 18,
                rate: 15.0,
                gstPercent: 18.0,
              ),
            ],
            subtotal: 450,
            totalGst: 42,
            roundOff: 0,
            grandTotal: 492,
            pendingBillId: 'pb_sb_comb_1',
          ),
        );
        expect(OrderCatalogService.getLiveStock('cycle_cadbury'), equals(50.0));
        expect(OrderCatalogService.getLiveStock('cycle_fena'), equals(40.0));

        // 4. Master Stock Hub price edit: keeps existing Booked Order rate (₹10) & existing batch price unchanged, updates Master SKU rate!
        await provider.adjustProductVariantStock(
          productId: 'cycle_fena',
          newStockUnits: 40.0,
          saleRate: 17.0,
          purchaseRate: 13.5,
          mrp: 20.0,
          gstPercent: 18.0,
          scheme: '1 Free / 2 CS',
        );
        expect(
          OrderCatalogService.findProductById('cycle_fena')!.rate,
          equals(17.0),
        );
        expect(
          OrderCatalogService.findProductById('cycle_fena')!.scheme,
          equals('1 Free / 2 CS'),
        );
        expect(provider.salesOrders.first.items.first.rate, equals(10.0));

        // 5. Divide combined Khed bill by Company via UI 3-dots menu -> split 'Cadbury' into new Invoice without altering stock!
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: auth),
              ChangeNotifierProvider.value(value: provider),
            ],
            child: const MaterialApp(home: OfficeBillingHubScreen()),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Register (1)'));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('more_sales_bill_sb_comb_1')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('divide_sales_bill_sb_comb_1')),
        );
        await tester.pumpAndSettle();

        expect(find.textContaining('Divide Bill #PE-COMB-1'), findsOneWidget);
        await tester.tap(
          find.byKey(const ValueKey('divide_bill_company_Cadbury')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('divide_bill_create_btn')));
        await tester.pumpAndSettle();

        expect(provider.salesBills.length, equals(2));
        final origAfter = provider.salesBills.firstWhere(
          (b) => b.id == 'sb_comb_1',
        );
        final splitNew = provider.salesBills.firstWhere(
          (b) => b.id != 'sb_comb_1',
        );
        expect(origAfter.items.length, equals(1));
        expect(origAfter.items.first.company, equals('Fena'));
        expect(splitNew.items.length, equals(1));
        expect(splitNew.items.first.company, equals('Cadbury'));
        // Zero stock drift during split!
        expect(OrderCatalogService.getLiveStock('cycle_cadbury'), equals(50.0));
        expect(OrderCatalogService.getLiveStock('cycle_fena'), equals(40.0));

        // 6. Cancel the split Cadbury bill -> +30 UT returns to available stock while invoice history remains.
        await provider.cancelSalesBill(splitNew.id);
        expect(OrderCatalogService.getLiveStock('cycle_cadbury'), equals(80.0));
        expect(OrderCatalogService.getLiveStock('cycle_fena'), equals(40.0));
        expect(
          provider.salesBills.firstWhere((b) => b.id == splitNew.id).status,
          equals('Cancelled'),
        );
      },
    );

    testWidgets(
      'New Receipt keyboard flow auto-focuses Bill No / Store search, Tally smart date auto-slashes (01/5/26 -> 01-May-2026), prefills Amount, steps Mode via Enter & saves',
      (tester) async {
        final office = UserModel.getInitialUsers().firstWhere(
          (u) => u.isOffice,
        );
        final route = RouteModel(id: 'r_rcp_kbd', name: 'Chakan');
        final shop = ShopModel(
          id: 's_rcp_kbd',
          name: 'Ganesh Kirana Store',
          address: 'Chakan Chowk',
          mobileNumber: '9822998877',
          routeId: route.id,
          routeName: route.name,
        );
        final pending = PendingBillModel(
          id: 'pb_rcp_kbd_1',
          businessName: OrderCatalogService.purva,
          routeId: route.id,
          routeName: route.name,
          shopId: shop.id,
          shopName: shop.name,
          invoiceDate: DateTime(2026, 5, 1),
          deliveryDate: DateTime(2026, 5, 1),
          billNumber: 'PE-2605-009',
          totalAmount: 1250.0,
          collectedAmount: 0.0,
          status: 'pending',
          createdAt: DateTime(2026, 5, 1),
        );
        final otherFirmDispatched = PendingBillModel(
          id: 'pb_sb_rcp_other_firm',
          businessName: OrderCatalogService.manas,
          routeId: route.id,
          routeName: route.name,
          shopId: shop.id,
          shopName: shop.name,
          invoiceDate: DateTime(2026, 5, 1),
          deliveryDate: DateTime(2026, 5, 1),
          billNumber: 'MS-CROSS-FIRM',
          totalAmount: 400.0,
          status: 'awaiting_delivery',
          createdAt: DateTime(2026, 5, 1),
        );
        SharedPreferences.setMockInitialValues({
          'app_sample_data_initialized_v1': true,
          'app_users_cache_v1': jsonEncode([office.toJson()]),
          'current_logged_in_user_id_v1': office.id,
          'app_routes_v1': [jsonEncode(route.toJson())],
          'app_shops_v1': [jsonEncode(shop.toJson())],
          'app_pending_bills_v1': [
            jsonEncode(pending.toJson()),
            jsonEncode(otherFirmDispatched.toJson()),
          ],
        });

        final auth = AuthProvider();
        final provider = CollectionProvider();
        await auth.initialize();
        await provider.initialize();
        addTearDown(provider.dispose);
        addTearDown(auth.dispose);
        addTearDown(() => PurchaseBillAiService.clearSavedItemChoicesForTest());
        provider.setCurrentUser(office);

        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: auth),
              ChangeNotifierProvider.value(value: provider),
            ],
            child: const MaterialApp(home: OfficeBillingHubScreen()),
          ),
        );
        await tester.pumpAndSettle();

        // Open Receipt -> 1. New Receipt via Gateway F6
        await tester.tap(find.text('Receipt').first);
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();

        // 1st focused box is Bill No / Store search
        final billSearch = find.byKey(
          const ValueKey('receipt_wizard_bill_search'),
        );
        expect(billSearch, findsOneWidget);
        expect(
          tester.widget<TextField>(billSearch).focusNode?.hasFocus,
          isTrue,
        );

        await tester.enterText(billSearch, 'MS-CROSS');
        await tester.pumpAndSettle();
        expect(find.textContaining('#MS-CROSS-FIRM'), findsNothing);

        // Search by bill number -> press Enter -> moves to Receipt Date with default amount 1250 populated
        await tester.enterText(billSearch, '2605-009');
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();

        final amtField = find.byKey(
          const ValueKey('receipt_wizard_amount_field'),
        );
        expect(tester.widget<TextField>(amtField).controller?.text, '1250');

        // Type Tally smart date character-by-character: '0','1' -> '01/' -> '5' -> '01/05/' -> '2','6' -> '01-May-2026'
        final dateFinder = find.byKey(
          const ValueKey('receipt_wizard_date_field'),
        );
        final dateField = tester.widget<TextField>(dateFinder);
        expect(dateField.focusNode?.hasFocus, isTrue);
        dateField.controller!.clear();
        for (final ch in ['0', '1', '5', '2', '6']) {
          final cur = dateField.controller!.text;
          final next = dateField.inputFormatters!.first.formatEditUpdate(
            TextEditingValue(
              text: cur,
              selection: TextSelection.collapsed(offset: cur.length),
            ),
            TextEditingValue(
              text: '$cur$ch',
              selection: TextSelection.collapsed(offset: cur.length + 1),
            ),
          );
          dateField.controller!.value = next;
          if (ch == '1') expect(dateField.controller!.text, '01/');
          if (ch == '5') expect(dateField.controller!.text, '01/05/');
        }
        expect(dateField.controller!.text, '01-May-2026');
        await tester.pumpAndSettle();

        // Enter on Date -> moves focus to Amount field; change to 400 -> Enter moves to Payment Mode!
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(tester.widget<TextField>(amtField).focusNode?.hasFocus, isTrue);
        await tester.enterText(amtField, '400');
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();

        // ArrowDown selects UPI in Payment Mode -> Enter moves to Receiving Firm -> Bank Ledger -> Ref -> Accept Receipt Voucher? -> Enter saves!
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(find.text('Accept Receipt Voucher?'), findsOneWidget);
        expect(find.textContaining('01-May-2026'), findsWidgets);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();

        expect(provider.collections.length, equals(1));
        expect(provider.collections.first.collectedAmount, equals(400.0));
        expect(provider.collections.first.paymentMode, equals(PaymentMode.upi));
        expect(provider.collections.first.bankName, equals('Union Bank'));
        expect(provider.collections.first.collectedAt.year, equals(2026));
        expect(provider.collections.first.collectedAt.month, equals(5));
        expect(provider.collections.first.collectedAt.day, equals(1));
      },
    );

    testWidgets(
      'Order->Bill multi-select conversion, empty Sales CS input, compact centered single-symbol Scheme box, and minimalist Order Booked (Edit/Save) popup',
      (tester) async {
        final office = UserModel.getInitialUsers().firstWhere(
          (u) => u.isOffice,
        );
        final route = RouteModel(id: 'r_ux', name: 'Chakan');
        final shop = ShopModel(
          id: 's_ux',
          name: 'जावेद किराणा स्टोअर्स',
          address: 'Bazar Peth',
          mobileNumber: '9822334455',
          routeId: route.id,
          routeName: route.name,
        );
        SharedPreferences.setMockInitialValues({
          'app_sample_data_initialized_v1': true,
          'app_users_cache_v1': jsonEncode([office.toJson()]),
          'current_logged_in_user_id_v1': office.id,
          'app_routes_v1': [jsonEncode(route.toJson())],
          'app_shops_v1': [jsonEncode(shop.toJson())],
        });
        final auth = AuthProvider();
        final provider = CollectionProvider();
        await auth.initialize();
        await provider.initialize();
        addTearDown(provider.dispose);
        addTearDown(auth.dispose);
        addTearDown(() => PurchaseBillAiService.clearSavedItemChoicesForTest());
        provider.setCurrentUser(office);

        await provider.addCustomProduct(
          const CatalogProduct(
            id: 'ux_prod_1',
            name: 'UX Test Biscuits',
            company: 'Britannia',
            category: 'Biscuits',
            subcategory: 'Cookies',
            packing: '100 g',
            mrp: 20,
            rate: 16,
            purchaseRate: 14,
            gstPercent: 5,
            unitsPerCase: 12,
            stock: 120,
          ),
        );

        final ord1 = SalesOrderModel(
          id: 'ord_ux_1',
          orderNumber: 'ORD-UX-1',
          firm: OrderCatalogService.purva,
          routeId: route.id,
          routeName: route.name,
          shopId: shop.id,
          shopName: shop.name,
          shopMobile: shop.mobileNumber,
          salesmanName: 'Akash',
          orderDate: DateTime(2026, 12, 8),
          items: [
            OrderItem(
              productId: 'ux_prod_1',
              productName: 'UX Test Biscuits',
              company: 'Britannia',
              category: 'Biscuits',
              packing: '100 g',
              rate: 16,
              gstPercent: 5,
              quantity: 12,
              unit: 'Pcs',
              cases: 1,
              units: 0,
              unitsPerCase: 12,
            ),
          ],
          totalAmount: 201.6,
          totalQuantity: 12,
        );
        final ord2 = SalesOrderModel(
          id: 'ord_ux_2',
          orderNumber: 'ORD-UX-2',
          firm: OrderCatalogService.purva,
          routeId: route.id,
          routeName: route.name,
          shopId: shop.id,
          shopName: shop.name,
          shopMobile: shop.mobileNumber,
          salesmanName: 'Akash',
          orderDate: DateTime(2026, 12, 8),
          items: [
            OrderItem(
              productId: 'ux_prod_1',
              productName: 'UX Test Biscuits',
              company: 'Britannia',
              category: 'Biscuits',
              packing: '100 g',
              rate: 16,
              gstPercent: 5,
              quantity: 12,
              unit: 'Pcs',
              cases: 1,
              units: 0,
              unitsPerCase: 12,
            ),
          ],
          totalAmount: 201.6,
          totalQuantity: 12,
        );
        await provider.addSalesOrder(ord1);
        await provider.addSalesOrder(ord2);

        // 1. Order -> Bill: no per-row Convert Order to Bill; select multiple checkboxes then convert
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
            child: const MaterialApp(home: OfficeBillingHubScreen()),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Convert Order to Bill'), findsNothing);
        final convertTopBtn = find.byKey(
          const ValueKey('order_to_bill_convert_selected_btn'),
        );
        expect(convertTopBtn, findsOneWidget);
        expect(tester.widget<ElevatedButton>(convertTopBtn).onPressed, isNull);

        await tester.tap(
          find.byKey(const ValueKey('order_to_bill_checkbox_ord_ux_1')),
        );
        await tester.pumpAndSettle();
        expect(find.text('Convert Selected to Bill (1)'), findsOneWidget);
        expect(
          tester.widget<ElevatedButton>(convertTopBtn).onPressed,
          isNotNull,
        );

        await tester.tap(
          find.byKey(const ValueKey('order_to_bill_checkbox_ord_ux_2')),
        );
        await tester.pumpAndSettle();
        expect(
          find.textContaining('Convert Selected to Bill (2)'),
          findsOneWidget,
        );
        await tester.tap(convertTopBtn);
        await tester.pumpAndSettle();
        // Multi-select opens Stock Allocation & Batch Billing dialog for both selected orders
        expect(find.textContaining('Batch'), findsWidgets);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();

        // 2. Sales F8 item allocation starts with empty CS (not 1) & validates > 0
        await tester.tap(find.text('Manual Sales Bill').last);
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('tally_sales_item_search')),
          'UX Test Biscuits',
        );
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        final allocCs = tester.widget<TextField>(
          find.byKey(const ValueKey('alloc_cs_field')),
        );
        expect(allocCs.controller!.text, isEmpty);
        await tester.tap(find.byKey(const ValueKey('alloc_confirm_btn')));
        await tester.pumpAndSettle();
        expect(find.text('Enter Cases or Units (> 0).'), findsOneWidget);

        await tester.enterText(
          find.byKey(const ValueKey('alloc_cs_field')),
          '2',
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('alloc_confirm_btn')));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('alloc_confirm_btn')), findsNothing);
        expect(find.text('24'), findsWidgets);

        // 3. Mobile OutletOrderBookingScreen: compact centered single-symbol Scheme box + Order Booked (Edit/Save) popup
        tester.view.physicalSize = const Size(390, 844);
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
                      onPressed: () {
                        Navigator.of(ctx).push(
                          MaterialPageRoute(
                            builder: (_) => OutletOrderBookingScreen(
                              shop: shop,
                              selectedDate: DateTime(2026, 12, 8),
                            ),
                          ),
                        );
                      },
                      child: const Text('Open Booking'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Open Booking'));
        await tester.pumpAndSettle();

        await tester.tap(find.byTooltip('Search SKU'));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.widgetWithText(TextField, 'Search SKU / Product name...'),
          'UX Test Biscuits',
        );
        await tester.pumpAndSettle();

        final schemeFieldFinder = find.byKey(
          const ValueKey('order_scheme_input_ux_prod_1'),
        );
        expect(schemeFieldFinder, findsOneWidget);
        final schemeSize = tester.getSize(schemeFieldFinder);
        expect(schemeSize.width, lessThanOrEqualTo(165.0));

        // Only ONE symbol (%) is shown inside the box initially; badge stays compact (44px) so editable text area stays wide & unobscured
        final switchToAmtFinder = find.byKey(
          const ValueKey('order_scheme_mode_amt_ux_prod_1'),
        );
        expect(switchToAmtFinder, findsOneWidget);
        expect(
          find.byKey(const ValueKey('order_scheme_mode_pct_ux_prod_1')),
          findsNothing,
        );
        final toggleRect = tester.getRect(switchToAmtFinder);
        final fieldRect = tester.getRect(schemeFieldFinder);
        expect(toggleRect.width, lessThanOrEqualTo(46.0));
        expect(toggleRect.left - fieldRect.left, greaterThanOrEqualTo(95.0));
        await tester.tap(switchToAmtFinder);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('order_scheme_mode_pct_ux_prod_1')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('order_scheme_mode_amt_ux_prod_1')),
          findsNothing,
        );
        await tester.tap(
          find.byKey(const ValueKey('order_scheme_mode_pct_ux_prod_1')),
        );
        await tester.pumpAndSettle();

        // Add 1 CS -> Review & Submit -> Submit Order -> verify minimal Order Booked! popup
        await tester.enterText(
          find.byKey(const ValueKey('order_cs_input_ux_prod_1')),
          '1',
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Review & Submit Order'));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(ElevatedButton, 'Submit Order'));
        await tester.pumpAndSettle();

        expect(find.text('Order Booked!'), findsOneWidget);
        expect(find.textContaining('Order #ORD-'), findsOneWidget);
        expect(find.textContaining('Outlet: '), findsOneWidget);
        expect(find.text('Godown Slip'), findsNothing);
        expect(find.text('WhatsApp'), findsNothing);
        expect(find.text('Done / Back to Outlets'), findsNothing);
        expect(find.textContaining('Total Amount:'), findsNothing);
        expect(find.text('Edit'), findsOneWidget);
        expect(find.text('Save'), findsOneWidget);

        // Tap Edit -> returns right into the booking screen in edit mode for the just-booked order
        await tester.tap(find.text('Edit'));
        await tester.pumpAndSettle();
        expect(find.text('Order Booked!'), findsNothing);
        expect(find.textContaining('Editing Order: ORD-'), findsOneWidget);

        // Re-submit -> Review tab -> Submit Order -> shows Order Updated! -> tap Save -> pops back to caller screen
        await tester.tap(find.byTooltip('Review & Submit Order'));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(ElevatedButton, 'Submit Order'));
        await tester.pumpAndSettle();
        expect(find.text('Order Updated!'), findsOneWidget);
        await tester.tap(find.text('Save'));
        await tester.pumpAndSettle();
        expect(find.text('Open Booking'), findsOneWidget);
      },
    );

    testWidgets(
      'F6 Receipt Statement selects Purva/Manas via Enter, filters by Single Date or Date Range, and searches by Outlet Name or Bill No',
      (tester) async {
        final office = UserModel.getInitialUsers().firstWhere(
          (u) => u.isOffice,
        );
        final route = RouteModel(id: 'r_stmt', name: 'Chakan');
        final shop1 = ShopModel(
          id: 's_stmt_1',
          name: 'जावेद किराणा स्टोअर्स',
          address: 'Main Road',
          mobileNumber: '9811112222',
          routeId: route.id,
          routeName: route.name,
        );
        final shop2 = ShopModel(
          id: 's_stmt_2',
          name: 'Ambika Super Market',
          address: 'Market Yard',
          mobileNumber: '9833334444',
          routeId: route.id,
          routeName: route.name,
        );
        final col1 = CollectionModel(
          id: 'col_stmt_1',
          businessName: OrderCatalogService.purva,
          shopId: shop1.id,
          shopName: shop1.name,
          routeId: route.id,
          routeName: route.name,
          billNumber: 'PE-STMT-101',
          billAmount: 500,
          collectedAmount: 500,
          balanceRemaining: 0,
          paymentMode: PaymentMode.cash,
          collectedAt: DateTime(2026, 5, 1, 10, 30),
          billDate: DateTime(2026, 5, 1),
        );
        final col2 = CollectionModel(
          id: 'col_stmt_2',
          businessName: OrderCatalogService.purva,
          shopId: shop2.id,
          shopName: shop2.name,
          routeId: route.id,
          routeName: route.name,
          billNumber: 'PE-STMT-102',
          billAmount: 800,
          collectedAmount: 800,
          balanceRemaining: 0,
          paymentMode: PaymentMode.upi,
          collectedAt: DateTime(2026, 5, 5, 14, 15),
          billDate: DateTime(2026, 5, 5),
        );
        final col3 = CollectionModel(
          id: 'col_stmt_3',
          businessName: OrderCatalogService.manas,
          shopId: shop2.id,
          shopName: shop2.name,
          routeId: route.id,
          routeName: route.name,
          billNumber: 'MS-STMT-201',
          billAmount: 1200,
          collectedAmount: 1200,
          balanceRemaining: 0,
          paymentMode: PaymentMode.cheque,
          collectedAt: DateTime(2026, 5, 1, 16, 0),
          billDate: DateTime(2026, 5, 1),
        );

        SharedPreferences.setMockInitialValues({
          'app_sample_data_initialized_v1': true,
          'app_users_cache_v1': jsonEncode([office.toJson()]),
          'current_logged_in_user_id_v1': office.id,
          'app_routes_v1': [jsonEncode(route.toJson())],
          'app_shops_v1': [
            jsonEncode(shop1.toJson()),
            jsonEncode(shop2.toJson()),
          ],
          'app_collections_v1': [
            jsonEncode(col1.toJson()),
            jsonEncode(col2.toJson()),
            jsonEncode(col3.toJson()),
          ],
        });

        final auth = AuthProvider();
        final provider = CollectionProvider();
        await auth.initialize();
        await provider.initialize();
        addTearDown(provider.dispose);
        addTearDown(auth.dispose);
        addTearDown(() => PurchaseBillAiService.clearSavedItemChoicesForTest());
        provider.setCurrentUser(office);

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
            child: const MaterialApp(home: OfficeBillingHubScreen()),
          ),
        );
        await tester.pumpAndSettle();

        // 1. Tap F6 Receipt pill -> pick 3. Statement (Purva / Manas) via ArrowDown x2 + Enter
        await tester.tap(find.text('Receipt').first);
        await tester.pumpAndSettle();
        expect(find.text('Receipt Collection (F6)'), findsOneWidget);
        expect(
          find.textContaining('Statement (Purva / Manas)'),
          findsOneWidget,
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();

        expect(find.text('F6 STATEMENT'), findsOneWidget);

        // 2. Press Enter on Firm selector (Purva default) -> focuses From Date
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        final fromFieldFinder = find.byKey(
          const ValueKey('erp_stmt_from_date'),
        );
        final toFieldFinder = find.byKey(const ValueKey('erp_stmt_to_date'));
        final searchFieldFinder = find.byKey(
          const ValueKey('erp_stmt_search_field'),
        );
        expect(
          tester.widget<TextField>(fromFieldFinder).focusNode?.hasFocus,
          isTrue,
        );

        // Enter Single Date 01-May-2026 via smart auto-slash (01/5/26 -> 01-May-2026) -> Enter -> To Date
        final fromTf = tester.widget<TextField>(fromFieldFinder);
        fromTf.controller!.clear();
        for (final ch in ['0', '1', '5', '2', '6']) {
          final cur = fromTf.controller!.text;
          final next = fromTf.inputFormatters!.first.formatEditUpdate(
            TextEditingValue(
              text: cur,
              selection: TextSelection.collapsed(offset: cur.length),
            ),
            TextEditingValue(
              text: '$cur$ch',
              selection: TextSelection.collapsed(offset: cur.length + 1),
            ),
          );
          fromTf.controller!.value = next;
        }
        expect(fromTf.controller!.text, '01-May-2026');
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(
          tester.widget<TextField>(toFieldFinder).focusNode?.hasFocus,
          isTrue,
        );

        // Leave To Date empty (Single Date!) -> Enter -> focuses Search; shows ONLY PE-STMT-101!
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(
          tester.widget<TextField>(searchFieldFinder).focusNode?.hasFocus,
          isTrue,
        );
        expect(
          find.byKey(const ValueKey('erp_stmt_row_col_stmt_1')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('erp_stmt_row_col_stmt_2')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('erp_stmt_row_col_stmt_3')),
          findsNothing,
        );

        // 3. Add To Date 05-May-2026 -> Enter -> Range shows BOTH Purva PE-STMT-101 & PE-STMT-102 (not Manas!)
        await tester.tap(toFieldFinder);
        await tester.pumpAndSettle();
        final toTf = tester.widget<TextField>(toFieldFinder);
        toTf.controller!.clear();
        for (final ch in ['0', '5', '5', '2', '6']) {
          final cur = toTf.controller!.text;
          final next = toTf.inputFormatters!.first.formatEditUpdate(
            TextEditingValue(
              text: cur,
              selection: TextSelection.collapsed(offset: cur.length),
            ),
            TextEditingValue(
              text: '$cur$ch',
              selection: TextSelection.collapsed(offset: cur.length + 1),
            ),
          );
          toTf.controller!.value = next;
        }
        expect(toTf.controller!.text, '05-May-2026');
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('erp_stmt_row_col_stmt_1')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('erp_stmt_row_col_stmt_2')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('erp_stmt_row_col_stmt_3')),
          findsNothing,
        );

        final modeDropdown = find.byKey(
          const ValueKey('erp_stmt_mode_dropdown'),
        );
        expect(modeDropdown, findsOneWidget);
        await tester.tap(modeDropdown);
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('erp_stmt_mode_option_upi')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('erp_stmt_row_col_stmt_1')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('erp_stmt_row_col_stmt_2')),
          findsOneWidget,
        );

        await tester.tap(modeDropdown);
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('erp_stmt_mode_option_all')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('erp_stmt_row_col_stmt_1')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('erp_stmt_row_col_stmt_2')),
          findsOneWidget,
        );

        // 4. Live Search by Outlet Name & Bill No
        await tester.enterText(searchFieldFinder, 'Javed');
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('erp_stmt_row_col_stmt_1')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('erp_stmt_row_col_stmt_2')),
          findsNothing,
        );

        await tester.enterText(searchFieldFinder, 'PE-STMT-102');
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('erp_stmt_row_col_stmt_1')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('erp_stmt_row_col_stmt_2')),
          findsOneWidget,
        );

        // 5. Clear Search & switch Firm to Manas -> displays Manas collection col_stmt_3!
        await tester.tap(
          find.byKey(const ValueKey('erp_stmt_search_clear_btn')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('erp_stmt_firm_manas')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('erp_stmt_row_col_stmt_3')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('erp_stmt_row_col_stmt_1')),
          findsNothing,
        );
      },
    );

    test(
      'PurchaseBillOcrParser extracts exact invoice header, Dabur 3-18 Box + stacked Free, Case rate, Disc%, CGST/SGST & HSN GST without AI',
      () async {
        SharedPreferences.setMockInitialValues({
          'app_sample_data_initialized_v1': true,
        });
        final provider = CollectionProvider();
        await provider.initialize();
        addTearDown(provider.dispose);

        const daburOil = CatalogProduct(
          id: 'ocr_dabur_amla',
          name: 'Dabur Amla Hair Oil 100ml',
          company: 'Dabur',
          category: 'Hair Care',
          subcategory: 'Hair Oil',
          packing: '100 ml',
          mrp: 52,
          rate: 42,
          purchaseRate: 34,
          gstPercent: 18,
          unitsPerCase: 48,
          hsnCode: '3305',
          stock: 0,
        );
        const fenaBar = CatalogProduct(
          id: 'ocr_fena_bar',
          name: 'Fena Detergent Bar 250g',
          company: 'Fena',
          category: 'Detergent',
          subcategory: 'Bars',
          packing: '250 g',
          mrp: 20,
          rate: 16,
          purchaseRate: 14,
          gstPercent: 18,
          unitsPerCase: 60,
          hsnCode: '3402',
          stock: 0,
        );
        await provider.addCustomProduct(daburOil);
        await provider.addCustomProduct(fenaBar);

        const daburOcrText = '''
SHREE BALAJI DISTRIBUTORS PVT LTD
GSTIN: 27AAACB1234D1Z5
Tax Invoice
Invoice No: DAB/26-27/0841  |  Dated: 05-Dec-2026
Buyer: M/s Manas Sales  |  GSTIN: 27AAAAM9999M1Z1
Sr | Description of Goods | HSN | Qty | Rate | Disc% | CGST | SGST | Taxable | Amount
1 | DBR AMLA HR OIL 100ML | 3305 | 1-0 Box | 34.00 | 5.0% | 9% | 9% | 1550.40 | 1829.47
2-0 Box
=== PAGE BREAK ===
2 | FNA DTG BAR 250G | 3402 | 2 CS | 840.00 | 10% | | | 1512.00 | 1784.16
HSN Summary: 3402  1512.00  9%  136.08  9%  136.08
Grand Total: 3613.63
''';

        final result = PurchaseBillOcrParser.parse(
          rawOcrText: daburOcrText,
          formatProfile: AiCompanyBillFormat.autoDetect,
        );

        expect(result.success, isTrue);
        expect(result.billNumber, equals('DAB/26-27/0841'));
        expect(result.billDate, equals(DateTime(2026, 12, 5)));
        expect(result.supplierGstin, equals('27AAACB1234D1Z5'));
        expect(result.supplierName, contains('BALAJI DISTRIBUTORS'));
        expect(result.firmHint, equals(OrderCatalogService.manas));
        expect(result.printedGrandTotal, closeTo(3613.63, 0.01));
        expect(result.items.length, equals(2));

        // Item 1: 1-0 Box paid + 2-0 Box actual = 48 paid + 48 free = 96 units (2 CS 0 UT), GST 18%, Disc 5%
        final item1 = result.items[0];
        expect(item1.bestMatch?.product.id, equals('ocr_dabur_amla'));
        expect(item1.freeUnits, equals(48));
        expect(item1.totalUnits, equals(96));
        expect(item1.cases, equals(2));
        expect(item1.looseUnits, equals(0));
        expect(item1.discountPercent, closeTo(5.0, 0.01));
        expect(item1.gstPercent, equals(18.0));

        // Item 2: Fena 2 CS (2*60=120 UT) @ ₹840/CS -10% disc, HSN 3402 GST 18% from summary -> net 1512/120 = 12.60/UT
        final item2 = result.items[1];
        expect(item2.bestMatch?.product.id, equals('ocr_fena_bar'));
        expect(item2.cases, equals(2));
        expect(item2.totalUnits, equals(120));
        expect(item2.rateBasis, equals('per_case'));
        expect(item2.gstPercent, equals(18.0));
        expect(item2.purchaseRate, closeTo(12.60, 0.01));
      },
    );

    test(
      'Tally exact stock item names format bills, Sales PDFs, Tally XML, search & AI matching',
      () async {
        const fenaLine = ErpBillLineItem(
          productId: 'purva_fena_detergents_wash_fena_detergent_powder',
          productName: 'Fena Detergent Powder',
          variantLabel: '₹42 • 500 g New',
          packing: '500 g',
          unitsPerCase: 51,
          cases: 1,
          units: 0,
          mrp: 42.0,
          rate: 31.78,
          gstPercent: 18.0,
          hsnCode: '34029011',
        );
        expect(
          fenaLine.tallyBillDisplayName,
          equals('FENA POWDER 500G Rs.42 CL51 New'),
        );

        const fahLine = ErpBillLineItem(
          productId:
              'purva_imami_face_grooming_care_fair_handsome_fairness_cream',
          productName: 'Fair & Handsome Fairness Cream',
          variantLabel: '₹10 • 8 g',
          packing: '8 g',
          unitsPerCase: 432,
          cases: 0,
          units: 13,
          mrp: 10.0,
          rate: 7.77,
          gstPercent: 18.0,
          hsnCode: '33049910',
        );
        expect(
          fahLine.tallyBillDisplayName,
          equals('FAIR AND HANDSOME 8GM Rs.10 CL432'),
        );

        const boroLine = ErpBillLineItem(
          productId:
              'purva_imami_skin_antiseptic_care_boroplus_antiseptic_cream',
          productName: 'Boroplus Antiseptic Cream',
          variantLabel: '₹5 • Standard Pack',
          unitsPerCase: 1080,
          cases: 0,
          units: 36,
          mrp: 5.0,
          rate: 4.36,
          gstPercent: 5.0,
          hsnCode: '30049011',
        );
        expect(
          boroLine.tallyBillDisplayName,
          equals('BOROPLUS ANTISEPTIC RS 5 CL1080'),
        );

        const customLine = ErpBillLineItem(
          productId: 'custom_dabur_10',
          productName: 'Dabur Amla Hair Oil',
          variantLabel: '₹10 • 30 ml',
          unitsPerCase: 432,
          cases: 1,
          units: 0,
          mrp: 10.0,
          rate: 8.10,
          gstPercent: 18.0,
        );
        expect(
          customLine.tallyBillDisplayName,
          equals('DABUR AMLA HAIR OIL 30ML Rs.10 CL432'),
        );

        const bareMockLine = ErpBillLineItem(
          productId: 'custom_goodday',
          productName: 'Good Day Butter',
          units: 12,
          rate: 18.0,
        );
        expect(bareMockLine.tallyBillDisplayName, equals('Good Day Butter'));

        final bill = SalesBillModel(
          id: 'sb_tally_fmt_1',
          billNumber: 'P262706673',
          firm: OrderCatalogService.purva,
          routeId: 'r1',
          routeName: 'Talegaon Chawk',
          shopId: 's1',
          shopName: 'Sai Vishal Super Market',
          billDate: DateTime(2026, 12, 8),
          items: const [fahLine, boroLine],
          subtotal: 257.97,
          totalGst: 26.02,
          roundOff: 0.01,
          grandTotal: 284.0,
          pendingBillId: 'pb_tally_fmt_1',
        );

        final pdfBytes =
            await SalesInvoicePdfService.generateSalesInvoicePdfBytes(bill);
        expect(pdfBytes, isNotEmpty);

        final salesXml = TallyIntegrationService.generateSalesBillsXml(
          bills: [bill],
          companyName: 'Purva Enterprises',
        );
        expect(
          salesXml,
          contains(
            '<STOCKITEMNAME>FAIR AND HANDSOME 8GM Rs.10 CL432</STOCKITEMNAME>',
          ),
        );
        expect(
          salesXml,
          contains(
            '<STOCKITEMNAME>BOROPLUS ANTISEPTIC RS 5 CL1080</STOCKITEMNAME>',
          ),
        );

        final aiMatch = PurchaseBillAiService.matchLineToCatalog(
          rawName: 'FAIR AND HANDSOME 8GM Rs.10 CL468 New',
          preferredFirm: OrderCatalogService.purva,
        );
        expect(aiMatch.status, equals(AiPurchaseMatchStatus.matched));
        expect(
          aiMatch.bestMatch?.product.id,
          equals('purva_imami_face_grooming_care_fair_handsome_fairness_cream'),
        );
        expect(aiMatch.bestMatch?.variant?.label, equals('₹10 • 8 g New'));

        final clSearch = OrderCatalogService.getProducts(
          firm: OrderCatalogService.purva,
          query: 'CL468',
        );
        expect(
          clSearch.any(
            (p) =>
                p.id ==
                'purva_imami_face_grooming_care_fair_handsome_fairness_cream',
          ),
          isTrue,
        );

        final opts = TallyStockItemOption.buildOptions(
          preferredFirm: OrderCatalogService.purva,
        );
        final boroSearch = TallyStockItemOption.filterAndSort(
          options: opts,
          rawQuery: 'BOROPLUS ANTISEPTIC RS 5 CL1080',
          preferredFirm: OrderCatalogService.purva,
        );
        expect(boroSearch, isNotEmpty);
        expect(
          boroSearch.first.product.id,
          equals('purva_imami_skin_antiseptic_care_boroplus_antiseptic_cream'),
        );
      },
    );

    testWidgets(
      'AI Bill Scan review allows deleting verified and action-needed items and recalculates totals',
      (tester) async {
        final office = UserModel.getInitialUsers().firstWhere(
          (u) => u.isOffice,
        );
        SharedPreferences.setMockInitialValues({
          'app_sample_data_initialized_v1': true,
          'app_users_cache_v1': jsonEncode([office.toJson()]),
          'current_logged_in_user_id_v1': office.id,
        });

        final auth = AuthProvider();
        await auth.initialize();
        final provider = CollectionProvider();
        await provider.initialize();
        addTearDown(provider.dispose);
        addTearDown(auth.dispose);
        addTearDown(() => PurchaseBillAiService.clearSavedItemChoicesForTest());

        OrderCatalogService.setCustomProducts([
          const CatalogProduct(
            id: 'del_clear_nip',
            name: 'Nip Dishwash Bar 100x4',
            category: 'HC',
            company: 'Fena',
            firm: OrderCatalogService.purva,
            packing: 'Pcs',
            defaultUnit: 'Pcs',
            unitsPerCase: 24,
            rate: 26.67,
            purchaseRate: 24.0,
            mrp: 30.0,
            gstPercent: 18.0,
            hsnCode: '34025000',
            stock: 10.0,
          ),
          const CatalogProduct(
            id: 'del_clear_tea',
            name: 'Maha Tea Gold',
            category: 'Bev',
            company: 'Maha Tea',
            firm: OrderCatalogService.purva,
            packing: 'Pcs',
            defaultUnit: 'Pcs',
            unitsPerCase: 20,
            rate: 110.0,
            purchaseRate: 100.0,
            mrp: 120.0,
            gstPercent: 5.0,
            hsnCode: '0902',
            stock: 10.0,
          ),
          const CatalogProduct(
            id: 'del_ambig_1',
            name: 'Santoor Soap Classic',
            category: 'PC',
            company: 'Wipro',
            firm: OrderCatalogService.purva,
            packing: 'Pcs',
            defaultUnit: 'Pcs',
            unitsPerCase: 24,
            rate: 32.0,
            purchaseRate: 28.0,
            mrp: 36.0,
            gstPercent: 18.0,
            stock: 5.0,
          ),
          const CatalogProduct(
            id: 'del_ambig_2',
            name: 'Santoor Soap Sandal',
            category: 'PC',
            company: 'Wipro',
            firm: OrderCatalogService.purva,
            packing: 'Pcs',
            defaultUnit: 'Pcs',
            unitsPerCase: 24,
            rate: 34.0,
            purchaseRate: 30.0,
            mrp: 38.0,
            gstPercent: 18.0,
            stock: 5.0,
          ),
        ]);

        PurchaseBillAiResult? scanned;
        ErpPurchaseAiScanPanel.testFilePickerOverride = () async => (
          bytes: Uint8List.fromList([1, 2, 3, 4]),
          fileName: 'delete_test_bill.pdf',
          mimeType: 'application/pdf',
        );
        PurchaseBillAiService.testExtractor =
            ({
              required Uint8List bytes,
              required String fileName,
              required String mimeType,
              String? preferredFirm,
            }) async {
              scanned = PurchaseBillAiService.parseAndMatchStructuredJson(
                preferredFirm: preferredFirm,
                rawJsonText: jsonEncode({
                  'bill_number': 'SUP-DEL-001',
                  'bill_date': '2026-12-08',
                  'supplier_name': 'Fena Distributors',
                  'firm_hint': 'Purva Enterprises',
                  'grand_total': 2711.71,
                  'items': [
                    {
                      'raw_name': 'Nip Dishwash Bar 100x4',
                      'hsn_code': '34025000',
                      'cases': 1,
                      'loose_units': 0,
                      'total_units': 24,
                      'purchase_rate': 24.0,
                      'rate_is_per_case': false,
                      'discount_percent': 10.0,
                      'mrp': 30.0,
                      'gst_percent': 18.0,
                      'line_total': 611.71,
                    },
                    {
                      'raw_name': 'Maha Tea Gold',
                      'hsn_code': '0902',
                      'cases': 1,
                      'loose_units': 0,
                      'total_units': 20,
                      'purchase_rate': 100.0,
                      'rate_is_per_case': false,
                      'discount_percent': 0.0,
                      'mrp': 120.0,
                      'gst_percent': 5.0,
                      'line_total': 2100.00,
                    },
                    {
                      'raw_name': 'Santoor Soap Special Offer',
                      'hsn_code': '3401',
                      'cases': 1,
                      'loose_units': 0,
                      'total_units': 24,
                      'purchase_rate': 28.0,
                      'rate_is_per_case': false,
                      'discount_percent': 0.0,
                      'mrp': 36.0,
                      'gst_percent': 18.0,
                      'line_total': 792.96,
                    },
                  ],
                }),
              );
              return scanned!;
            };
        addTearDown(() {
          ErpPurchaseAiScanPanel.testFilePickerOverride = null;
          PurchaseBillAiService.testExtractor = null;
        });

        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: auth),
              ChangeNotifierProvider.value(value: provider),
            ],
            child: const MaterialApp(home: OfficeBillingHubScreen()),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Purchase (0)'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('AI Bill Scan'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('purchase_ai_upload_btn')));
        await tester.pumpAndSettle();

        expect(scanned, isNotNull);
        expect(scanned!.items.length, equals(3));
        expect(find.text('Verified (2)'), findsOneWidget);
        expect(find.text('Action Needed (1)'), findsOneWidget);

        // Delete the confusing item from Action Needed -> immediately unlocks processing
        final delActionBtn = find.byKey(
          ValueKey('ai_row_delete_${scanned!.items[2].id}'),
        );
        await tester.ensureVisible(delActionBtn);
        await tester.pumpAndSettle();
        await tester.tap(delActionBtn);
        await tester.pumpAndSettle();

        expect(find.text('Santoor Soap Special Offer'), findsNothing);
        expect(find.text('Action Needed (0)'), findsOneWidget);
        expect(find.text('Verify & Process Bill'), findsOneWidget);

        // Delete the first verified row -> Verified (1) remains, total updates to Maha Tea only
        final delVerifiedBtn = find.byKey(
          ValueKey('ai_row_delete_${scanned!.items[0].id}'),
        );
        await tester.ensureVisible(delVerifiedBtn);
        await tester.pumpAndSettle();
        await tester.tap(delVerifiedBtn);
        await tester.pumpAndSettle();

        expect(find.text('Verified (1)'), findsOneWidget);
        expect(find.text('All Items (1)'), findsOneWidget);
        expect(find.text('NIP DISHWASH BAR 100X4 Rs.30 CL24'), findsNothing);
        expect(find.text('MAHA TEA GOLD Rs.120 CL20'), findsOneWidget);
      },
    );

    testWidgets(
      'Top Billing Firm Switcher strictly isolates Purva Enterprises and Manas Sales across all ERP tabs with no All Firms view',
      (tester) async {
        final office = UserModel.getInitialUsers().firstWhere(
          (u) => u.isOffice,
        );
        final driver = UserModel.getInitialUsers().firstWhere(
          (u) => u.isDriver,
        );
        final route = RouteModel(id: 'r_sep', name: 'Chakan');
        final purvaShop = ShopModel(
          id: 's_purva_sep',
          name: 'Purva Super Bazar',
          address: 'Chakan',
          mobileNumber: '9822001101',
          routeId: route.id,
          routeName: route.name,
        );
        final manasShop = ShopModel(
          id: 's_manas_sep',
          name: 'Manas Kirana Agency',
          address: 'Chakan',
          mobileNumber: '9822001102',
          routeId: route.id,
          routeName: route.name,
        );

        final purvaOrder = SalesOrderModel(
          id: 'ord_sep_p1',
          orderNumber: 'ORD-P-101',
          firm: OrderCatalogService.purva,
          routeId: route.id,
          routeName: route.name,
          shopId: purvaShop.id,
          shopName: purvaShop.name,
          shopMobile: purvaShop.mobileNumber,
          salesmanName: 'Akash',
          orderDate: DateTime(2026, 12, 8),
          items: [
            OrderItem(
              productId: 'purva_fena_detergent_powder_2kg',
              productName: 'FENA POWDER 2KG (20KG) Rs.130 CL10',
              company: 'Fena',
              category: 'Home Care',
              subcategory: 'Detergents',
              packing: '₹130 • 2 kg (10/CS)',
              rate: 100,
              quantity: 10,
              cases: 1,
              units: 0,
              unitsPerCase: 10,
              variantLabel: '₹130 • 2 kg (10/CS)',
            ),
          ],
          totalAmount: 1000,
          totalQuantity: 10,
        );
        final manasOrder = SalesOrderModel(
          id: 'ord_sep_m1',
          orderNumber: 'ORD-M-201',
          firm: OrderCatalogService.manas,
          routeId: route.id,
          routeName: route.name,
          shopId: manasShop.id,
          shopName: manasShop.name,
          shopMobile: manasShop.mobileNumber,
          salesmanName: 'Akash',
          orderDate: DateTime(2026, 12, 8),
          items: [
            OrderItem(
              productId: 'manas_dabur_dabur_amla_hair_oil',
              productName: 'AMLA HAIR OIL 30ML CP Rs.10 CL432',
              company: 'Dabur',
              category: 'Hair Care',
              subcategory: 'Hair Oils',
              packing: '₹10 • 30ML (432/CS)',
              rate: 50,
              quantity: 10,
              cases: 0,
              units: 10,
              unitsPerCase: 432,
              variantLabel: '₹10 • 30ML (432/CS)',
            ),
          ],
          totalAmount: 500,
          totalQuantity: 10,
        );

        SharedPreferences.setMockInitialValues({
          'app_sample_data_initialized_v1': true,
          'app_users_cache_v1': jsonEncode([office.toJson(), driver.toJson()]),
          'current_logged_in_user_id_v1': office.id,
          'app_routes_v1': [jsonEncode(route.toJson())],
          'app_shops_v1': [
            jsonEncode(purvaShop.toJson()),
            jsonEncode(manasShop.toJson()),
          ],
          'app_sales_orders_v1': [
            jsonEncode(purvaOrder.toJson()),
            jsonEncode(manasOrder.toJson()),
          ],
        });

        final auth = AuthProvider();
        final provider = CollectionProvider();
        await auth.initialize();
        await provider.initialize();
        addTearDown(provider.dispose);
        provider.setCurrentUser(office);

        await provider.savePurchaseBill(
          PurchaseBillModel(
            id: 'pb_sep_p1',
            billNumber: 'PUR-P-001',
            firm: OrderCatalogService.purva,
            supplierName: 'Fena Depot',
            purchaseDate: DateTime(2026, 12, 7),
            items: const [
              ErpBillLineItem(
                productId: 'purva_fena_detergent_powder_2kg',
                productName: 'FENA POWDER 2KG (20KG) Rs.130 CL10',
                company: 'Fena',
                unitsPerCase: 10,
                units: 20,
                rate: 90,
              ),
            ],
            subtotal: 1800,
            totalGst: 0,
            grandTotal: 1800,
          ),
        );
        await provider.savePurchaseBill(
          PurchaseBillModel(
            id: 'pb_sep_m1',
            billNumber: 'PUR-M-001',
            firm: OrderCatalogService.manas,
            supplierName: 'Dabur Agency',
            purchaseDate: DateTime(2026, 12, 7),
            items: const [
              ErpBillLineItem(
                productId: 'manas_dabur_dabur_amla_hair_oil',
                productName: 'AMLA HAIR OIL 30ML CP Rs.10 CL432',
                company: 'Dabur',
                unitsPerCase: 432,
                units: 40,
                rate: 40,
              ),
            ],
            subtotal: 1600,
            totalGst: 0,
            grandTotal: 1600,
          ),
        );

        await provider.createSalesBill(
          SalesBillModel(
            id: 'sb_sep_p1',
            billNumber: 'PE-SEP-001',
            firm: OrderCatalogService.purva,
            routeId: route.id,
            routeName: route.name,
            shopId: purvaShop.id,
            shopName: purvaShop.name,
            billDate: DateTime(2026, 12, 8),
            items: const [
              ErpBillLineItem(
                productId: 'purva_fena_detergent_powder_2kg',
                productName: 'FENA POWDER 2KG (20KG) Rs.130 CL10',
                company: 'Fena',
                unitsPerCase: 10,
                units: 5,
                rate: 100,
              ),
            ],
            subtotal: 500,
            totalGst: 0,
            grandTotal: 500,
            pendingBillId: 'pend_sep_p1',
          ),
          deductStock: false,
        );
        await provider.createSalesBill(
          SalesBillModel(
            id: 'sb_sep_m1',
            billNumber: 'MS-SEP-001',
            firm: OrderCatalogService.manas,
            routeId: route.id,
            routeName: route.name,
            shopId: manasShop.id,
            shopName: manasShop.name,
            billDate: DateTime(2026, 12, 8),
            items: const [
              ErpBillLineItem(
                productId: 'manas_dabur_dabur_amla_hair_oil',
                productName: 'AMLA HAIR OIL 30ML CP Rs.10 CL432',
                company: 'Dabur',
                unitsPerCase: 432,
                units: 10,
                rate: 50,
              ),
            ],
            subtotal: 500,
            totalGst: 0,
            grandTotal: 500,
            pendingBillId: 'pend_sep_m1',
          ),
          deductStock: false,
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
            child: const MaterialApp(home: OfficeBillingHubScreen()),
          ),
        );
        await tester.pumpAndSettle();

        // Top Firm dropdown defaults to Purva Enterprises; NO All Firms chip anywhere
        expect(
          find.byKey(const ValueKey('erp_active_firm_dropdown')),
          findsOneWidget,
        );
        expect(find.text('All Firms'), findsNothing);
        expect(find.textContaining('Purva Super Bazar'), findsOneWidget);
        expect(find.textContaining('Manas Kirana Agency'), findsNothing);

        // Purva Sales Register renders TallyPrime List of All Sales Vouchers and only shows PE-SEP-001
        await tester.tap(find.text('Register (1)'));
        await tester.pumpAndSettle();
        expect(find.text('All Firms'), findsNothing);
        expect(find.text('List of All Sales Vouchers'), findsOneWidget);
        expect(find.text('PURVA ENTERPRISES'), findsOneWidget);
        expect(
          find.byWidgetPredicate(
            (widget) =>
                widget is Text &&
                (widget.data ?? '').contains('Active •') &&
                widget.style?.color == const Color(0xFF15803D),
          ),
          findsNothing,
        );
        expect(find.text('Particulars'), findsOneWidget);
        expect(find.text('Vch Type'), findsOneWidget);
        expect(find.text('Vch No.'), findsOneWidget);
        expect(find.text('Debit Amount'), findsOneWidget);
        expect(find.text('Total :'), findsOneWidget);
        expect(find.text('Add Sales (A)'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('export_sales_tally_xml_btn')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('send_sales_tally_btn')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('export_sales_excel_btn')),
          findsOneWidget,
        );
        expect(find.textContaining('PE-SEP-001'), findsWidgets);
        expect(find.textContaining('MS-SEP-001'), findsNothing);
        await tester.tap(find.byKey(const ValueKey('send_sales_tally_btn')));
        await tester.pumpAndSettle();
        expect(find.text('Match Tally Ledgers'), findsOneWidget);
        expect(find.text('Purva Enterprises • 1 bills • 1 outlet ledgers'), findsOneWidget);
        expect(find.textContaining('Manas Kirana Agency'), findsNothing);
        await tester.tap(find.text('Close'));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Peek Items (I)').first);
        await tester.pumpAndSettle();
        expect(find.textContaining('FENA POWDER 2KG'), findsWidgets);

        // Purva Delivery Dispatch only shows Purva Super Bazar
        await tester.tap(find.text('Delivery Dispatch (1 Ready)'));
        await tester.pumpAndSettle();
        expect(find.text('All Firms'), findsNothing);
        expect(find.textContaining('Purva Super Bazar'), findsOneWidget);
        expect(find.textContaining('Manas Kirana Agency'), findsNothing);

        // Purva Day Book only shows Purva Sales/Purchase
        await tester.tap(find.text('Day Book (F10)'));
        await tester.pumpAndSettle();
        expect(find.text('All Firms'), findsNothing);
        expect(find.textContaining('PE-SEP-001'), findsWidgets);
        expect(find.textContaining('PUR-P-001'), findsWidgets);
        expect(find.textContaining('MS-SEP-001'), findsNothing);
        expect(find.textContaining('PUR-M-001'), findsNothing);

        // Switch Top Firm Dropdown to Manas Sales -> all views immediately flip to Manas only!
        await switchErpFirm(tester, OrderCatalogService.manas);
        expect(find.textContaining('MS-SEP-001'), findsWidgets);
        expect(find.textContaining('PUR-M-001'), findsWidgets);
        expect(find.textContaining('PE-SEP-001'), findsNothing);
        expect(find.textContaining('PUR-P-001'), findsNothing);

        await tester.ensureVisible(find.text('Purchase (1)'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Purchase (1)'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Register (1)').last);
        await tester.pumpAndSettle();
        expect(find.text('All Firms'), findsNothing);
        expect(find.textContaining('PUR-M-001'), findsWidgets);
        expect(find.textContaining('PUR-P-001'), findsNothing);

        await tester.ensureVisible(find.text('Stock & Catalog'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Stock & Catalog'));
        await tester.pumpAndSettle();
        expect(find.text('All Firms'), findsNothing);
        expect(find.textContaining('Stock Summary •'), findsOneWidget);
      },
    );

    test(
      'Purva StkSum rate sync preserves products, variants, and quantities',
      () async {
        expect(purvaBuiltInCatalog.length, equals(69));
        final totalVariants = purvaBuiltInCatalog.fold<int>(
          0,
          (sum, p) => sum + p.variants.length,
        );
        expect(totalVariants, equals(248));

        final ids = purvaBuiltInCatalog.map((p) => p.id).toSet();
        expect(
          ids,
          isNot(contains('purva_fena_perfume_soaps_famus_perfume_soap')),
        );
        expect(
          ids,
          isNot(contains('purva_fena_detergents_wash_impact_detergent_powder')),
        );
        expect(
          ids,
          isNot(contains('purva_wipro_soaps_hygienix_germ_protection_soap')),
        );

        final boro = purvaBuiltInCatalog.firstWhere(
          (p) =>
              p.id ==
              'purva_imami_skin_antiseptic_care_boroplus_antiseptic_cream',
        );
        expect(
          boro.variants.firstWhere((v) => v.label == '₹5 • Standard Pack').rate,
          equals(4.36),
        );
        final zandu = purvaBuiltInCatalog.firstWhere(
          (p) => p.id == 'purva_imami_zandu_relief_honey_zandu_balm',
        );
        expect(
          zandu.variants.firstWhere((v) => v.label == '₹2 • 0.9 ml').rate,
          equals(1.7),
        );
        final bulb = purvaBuiltInCatalog.firstWhere(
          (p) => p.id == 'purva_wipro_led_bulbs_wipro_garnet_led_bulb',
        );
        expect(
          bulb.variants
              .firstWhere(
                (v) => v.label == '₹225 • 7W LED BULB 6500K (SOAP OFFER)',
              )
              .rate,
          equals(80.5),
        );
        final fena = purvaBuiltInCatalog.firstWhere(
          (p) => p.id == 'purva_fena_detergents_wash_fena_detergent_powder',
        );
        expect(
          fena.variants.firstWhere((v) => v.label == '₹535 • 5 kg').rate,
          equals(368.95),
        );
        final santoorTalc = purvaBuiltInCatalog.firstWhere(
          (p) =>
              p.id == 'purva_wipro_body_wash_lotion_talc_santoor_perfumed_talc',
        );
        expect(santoorTalc.hsnCode, equals('33049120'));
        final santoorLotion = purvaBuiltInCatalog.firstWhere(
          (p) =>
              p.id == 'purva_wipro_body_wash_lotion_talc_santoor_body_lotion',
        );
        expect(santoorLotion.hsnCode, equals('33049930'));
        final santoorHw = purvaBuiltInCatalog.firstWhere(
          (p) => p.id == 'purva_wipro_hand_wash_santoor_hand_wash',
        );
        expect(
          santoorHw.variants
              .firstWhere((v) => v.label == '₹99 • CLASSIC 200 ml+200 ml New')
              .hsnCode,
          equals('34013090'),
        );
        expect(
          santoorHw.variants
              .firstWhere((v) => v.label == '₹99 • MILD 200 ml+200 ml New')
              .hsnCode,
          equals('34011190'),
        );
        expect(
          santoorHw.variants
              .firstWhere((v) => v.label == '₹99 • MILD 650 ml')
              .hsnCode,
          equals('34013090'),
        );

        final obsoletePurva = CatalogProduct(
          id: 'purva_fena_perfume_soaps_famus_perfume_soap',
          name: 'Famus Perfume Soap',
          category: 'Personal Care',
          company: 'Fena',
          firm: OrderCatalogService.purva,
          packing: '₹36 • 100 g',
          mrp: 36.0,
          rate: 28.0,
          stock: 15.0,
          maintainInBatches: true,
          batches: [
            ProductBatch(
              id: 'legacy-famus-batch',
              batchNo: 'FAMUS-OLD',
              stock: 15,
              saleRate: 28,
            ),
          ],
        );
        final staleBoroOverride = CatalogProduct(
          id: 'purva_imami_skin_antiseptic_care_boroplus_antiseptic_cream',
          name: 'Boroplus Antiseptic Cream',
          category: 'Personal Care',
          subcategory: 'Skin & Antiseptic Care',
          company: 'Emami',
          firm: OrderCatalogService.purva,
          packing: '₹5 • Standard Pack',
          mrp: 5.0,
          rate: 3.5,
          stock: 24.0,
          variants: [
            ProductPackVariant(
              label: '₹5 • Standard Pack',
              unitsPerCase: 1080,
              rate: 3.5,
              purchaseRate: 3.1,
              mrp: 5.0,
              gstPercent: 5.0,
              hsnCode: '30049011',
              stock: 24.0,
            ),
            ProductPackVariant(
              label: '₹999 • Obsolete Pack',
              unitsPerCase: 12,
              rate: 700.0,
              mrp: 999.0,
              stock: 5.0,
            ),
          ],
          maintainInBatches: true,
          batches: [
            ProductBatch(
              id: 'legacy-boro-batch',
              batchNo: 'BORO-OLD',
              stock: 24,
              saleRate: 3.5,
            ),
          ],
        );
        final unrelatedManas = CatalogProduct(
          id: 'manas_test_item',
          name: 'Manas Custom Test',
          category: 'Chocolate',
          company: 'Cadbury',
          firm: OrderCatalogService.manas,
          packing: '₹10 • 12 g',
          mrp: 10.0,
          rate: 8.5,
          stock: 40.0,
          maintainInBatches: true,
          batches: [
            ProductBatch(
              id: 'legacy-manas-batch-a',
              batchNo: 'MANAS-A',
              stock: 25,
              saleRate: 9,
            ),
            ProductBatch(
              id: 'legacy-manas-batch-b',
              batchNo: 'MANAS-B',
              stock: 15,
              saleRate: 8.5,
            ),
          ],
        );
        const fenaRateConflict = CatalogProduct(
          id: 'purva_fena_detergents_wash_fena_detergent_powder',
          name: 'Fena Detergent Powder',
          category: 'Home Care',
          company: 'Fena',
          firm: OrderCatalogService.purva,
          packing: '₹535 • 5 kg',
          rate: 7.49,
          purchaseRate: 368.95,
          stock: 41,
          variants: [
            ProductPackVariant(
              label: '₹535 • 5 kg',
              unitsPerCase: 6,
              rate: 7.49,
              purchaseRate: 368.95,
              mrp: 535,
              stock: 41,
            ),
          ],
        );

        SharedPreferences.setMockInitialValues({
          'app_sample_data_initialized_v1': true,
          'app_custom_products_v1': [
            jsonEncode(obsoletePurva.toJson()),
            jsonEncode(staleBoroOverride.toJson()),
            jsonEncode(unrelatedManas.toJson()),
            jsonEncode(fenaRateConflict.toJson()),
          ],
        });

        final provider = CollectionProvider();
        await provider.initialize();
        addTearDown(provider.dispose);
        // The one-time Manas reset runs during initialize; re-add the custom
        // test item afterwards so the migration itself is what gets tested.
        await provider.addCustomProduct(unrelatedManas);

        final purvaAfter = OrderCatalogService.getProducts(
          firm: OrderCatalogService.purva,
        );
        expect(
          purvaAfter.any(
            (p) => p.id == 'purva_fena_perfume_soaps_famus_perfume_soap',
          ),
          isTrue,
        );
        expect(
          purvaAfter
              .firstWhere(
                (p) => p.id == 'purva_fena_perfume_soaps_famus_perfume_soap',
              )
              .stock,
          equals(15.0),
        );
        expect(
          purvaAfter
              .firstWhere(
                (p) => p.id == 'purva_fena_perfume_soaps_famus_perfume_soap',
              )
              .batches,
          isEmpty,
        );
        final migratedBoro = purvaAfter.firstWhere(
          (p) =>
              p.id ==
              'purva_imami_skin_antiseptic_care_boroplus_antiseptic_cream',
        );
        final obsoleteVariant = migratedBoro.variants.firstWhere(
          (v) => v.label == '₹999 • Obsolete Pack',
        );
        expect(obsoleteVariant.stock, equals(5.0));
        final migratedRs5 = migratedBoro.variants.firstWhere(
          (v) => v.label == '₹5 • Standard Pack',
        );
        expect(migratedRs5.rate, equals(4.36));
        expect(migratedRs5.stock, equals(24.0));
        expect(migratedBoro.stock, equals(24.0));
        expect(migratedBoro.batches, isEmpty);
        expect(migratedBoro.maintainInBatches, isFalse);
        final fenaAfter = purvaAfter.firstWhere(
          (p) => p.id == 'purva_fena_detergents_wash_fena_detergent_powder',
        );
        expect(fenaAfter.variants.single.rate, equals(7.49));
        expect(fenaAfter.variants.single.stock, equals(41.0));

        final manasAfter = OrderCatalogService.getProducts(
          firm: OrderCatalogService.manas,
        );
        final migratedManas = manasAfter.firstWhere(
          (p) => p.id == 'manas_test_item',
        );
        expect(migratedManas.stock, equals(40.0));
        expect(migratedManas.rate, equals(8.5));
        expect(migratedManas.batches, isEmpty);
        expect(migratedManas.maintainInBatches, isFalse);
      },
    );

    test(
      'Marathi shop name with pre-base matra (हॉटेल विसावा) renders shaped PNG image in Tax Invoice PDF',
      () async {
        final shaped = await PdfDevanagariTextRenderer.prerenderAll([
          (
            text: 'हॉटेल विसावा',
            fontSize: 5.5,
            fontWeight: FontWeight.w700,
            color: Colors.black,
            maxWidthPt: 195.0,
          ),
        ]);
        expect(shaped, isNotEmpty);
        final imgEntry = shaped.values.first;
        expect(imgEntry.widthPt, greaterThan(10));
        expect(imgEntry.heightPt, greaterThan(4));

        final visavaBill = SalesBillModel(
          id: 'sb_visava_test',
          billNumber: 'MS-2612-005',
          firm: OrderCatalogService.manas,
          routeId: 'r1',
          routeName: 'दावडी निमगाव',
          shopId: 's_visava',
          shopName: 'हॉटेल विसावा',
          shopAddress: 'NIMGAON',
          shopMobile: '9623988525',
          billDate: DateTime(2026, 12, 9),
          subtotal: 1000.0,
          totalGst: 50.0,
          grandTotal: 1050.0,
          pendingBillId: 'pb_visava_test',
          items: const [
            ErpBillLineItem(
              productId: 'cad10',
              productName: 'CADBURY DAIRY MILK 13.2G Rs.10',
              hsnCode: '18063200',
              gstPercent: 5,
              unitsPerCase: 24,
              cases: 1,
              units: 0,
              rate: 8.65,
              unit: 'PCS',
            ),
          ],
        );
        final pdfBytes =
            await SalesInvoicePdfService.generateSalesInvoicePdfBytes(
              visavaBill,
            );
        final pdfAscii = latin1.decode(pdfBytes);
        expect(String.fromCharCodes(pdfBytes.take(4)), equals('%PDF'));
        expect(pdfAscii, contains('/Subtype/Image'));
      },
    );

    test(
      'Tax Invoice PDF fits 5-digit grand total (₹ 15,303.00), taxable, and Qty units cleanly on single line in both 1-Up and 2-Up layouts without clipping',
      () async {
        final highValueBill = SalesBillModel(
          id: 'sb_shah_general_test',
          billNumber: 'MS-2612-004',
          firm: OrderCatalogService.manas,
          routeId: 'r_chakan',
          routeName: 'Chakan',
          shopId: 's_shah',
          shopName: 'Shah General',
          shopAddress: 'Chakan Market',
          shopMobile: '9822001122',
          billDate: DateTime(2026, 12, 22),
          subtotal: 13181.20,
          totalGst: 2122.26,
          grandTotal: 15303.00,
          pendingBillId: 'pb_shah_test',
          items: const [
            ErpBillLineItem(
              productId: 'cad_long_sku',
              productName:
                  'CADBURY DAIRY MILK SILK ROAST ALMOND FAMILY PACK EXTRA LONG SKU DESCRIPTION',
              hsnCode: '18063200',
              gstPercent: 18,
              unitsPerCase: 24,
              cases: 5,
              units: 4,
              rate: 106.30,
              unit: 'PCS',
            ),
          ],
        );

        for (final twoUp in const [false, true]) {
          final bytes = await SalesInvoicePdfService.generateSalesInvoicePdfBytes(
            highValueBill,
            twoUpLandscape: twoUp,
          );
          final ascii = latin1.decode(bytes);
          expect(String.fromCharCodes(bytes.take(4)), equals('%PDF'));
          expect(ascii, isNot(contains('NaN')));

          // Decompress page content stream(s) to inspect exact PDF text & layout operators
          final buffer = StringBuffer();
          for (final m in RegExp(
            r'stream\r?\n([\s\S]*?)\r?\nendstream',
          ).allMatches(ascii)) {
            final raw = latin1.encode(m.group(1)!);
            try {
              buffer.writeln(latin1.decode(zlib.decode(raw)));
            } catch (_) {}
          }
          final content = buffer.toString();
          expect(content, contains('(15,303.00)'));
          expect(content, contains('(13,181.20)'));
          expect(content, contains('(124)'));
          expect(content, contains('(PCS)'));
        }
      },
    );

    testWidgets(
      'Delete buttons appear alongside Cancel on Sales Register, Day Book, Order->Bill, Debit/Credit Notes & POs and delete permanently without double-restoring cancelled stock',
      (tester) async {
        final office = UserModel.getInitialUsers().firstWhere(
          (u) => u.isOffice,
        );
        final driver = UserModel.getInitialUsers().firstWhere(
          (u) => u.isDriver,
        );
        final route = RouteModel(id: 'r_del', name: 'Delete Route');
        final shop = ShopModel(
          id: 's_del',
          name: 'Delete Test Kirana',
          address: 'Main Road',
          mobileNumber: '9822001199',
          routeId: route.id,
          routeName: route.name,
        );
        SharedPreferences.setMockInitialValues({
          'app_sample_data_initialized_v1': true,
          'app_users_cache_v1': jsonEncode([office.toJson(), driver.toJson()]),
          'current_logged_in_user_id_v1': office.id,
          'app_routes_v1': [jsonEncode(route.toJson())],
          'app_shops_v1': [jsonEncode(shop.toJson())],
        });

        final auth = AuthProvider();
        await auth.initialize();
        final provider = CollectionProvider();
        await provider.initialize();
        addTearDown(provider.dispose);
        addTearDown(auth.dispose);
        addTearDown(() => PurchaseBillAiService.clearSavedItemChoicesForTest());
        provider.setCurrentUser(office);

        const delProd = CatalogProduct(
          id: 'del_test_sku',
          name: 'Del Test Soap 100g',
          company: 'Fena',
          category: 'Bath',
          firm: OrderCatalogService.purva,
          packing: 'Pcs',
          unitsPerCase: 10,
          rate: 20,
          mrp: 25,
          gstPercent: 5,
          stock: 100,
        );
        await provider.addCustomProduct(delProd);

        final ord = SalesOrderModel(
          id: 'ord_del_1',
          orderNumber: 'ORD-DEL-1',
          firm: OrderCatalogService.purva,
          routeId: route.id,
          routeName: route.name,
          shopId: shop.id,
          shopName: shop.name,
          shopMobile: shop.mobileNumber,
          salesmanName: 'Akash',
          orderDate: DateTime.now(),
          status: 'Booked',
          items: [
            OrderItem(
              productId: 'del_test_sku',
              productName: 'Del Test Soap 100g',
              company: 'Fena',
              category: 'Bath',
              packing: 'Pcs',
              unitsPerCase: 10,
              quantity: 10,
              cases: 1,
              units: 0,
              rate: 20,
            ),
          ],
          totalQuantity: 10,
          totalAmount: 200,
        );
        await provider.addSalesOrder(ord);

        // Create Sales Bill 1 (active, 20 UT) & Sales Bill 2 (cancelled, 10 UT)
        final sb1 = await provider.createSalesBill(
          SalesBillModel(
            id: 'sb_del_1',
            billNumber: 'PE-DEL-001',
            firm: OrderCatalogService.purva,
            routeId: route.id,
            routeName: route.name,
            shopId: shop.id,
            shopName: shop.name,
            billDate: DateTime.now(),
            pendingBillId: 'pb_del_1',
            items: const [
              ErpBillLineItem(
                productId: 'del_test_sku',
                productName: 'Del Test Soap 100g',
                company: 'Fena',
                unitsPerCase: 10,
                cases: 2,
                units: 0,
                rate: 20,
                gstPercent: 5,
              ),
            ],
            subtotal: 400,
            totalGst: 20,
            grandTotal: 420,
          ),
        );
        await provider.createSalesBill(
          SalesBillModel(
            id: 'sb_del_2',
            billNumber: 'PE-DEL-002',
            firm: OrderCatalogService.purva,
            routeId: route.id,
            routeName: route.name,
            shopId: shop.id,
            shopName: shop.name,
            billDate: DateTime.now(),
            pendingBillId: 'pb_del_2',
            items: const [
              ErpBillLineItem(
                productId: 'del_test_sku',
                productName: 'Del Test Soap 100g',
                company: 'Fena',
                unitsPerCase: 10,
                cases: 1,
                units: 0,
                rate: 20,
                gstPercent: 5,
              ),
            ],
            subtotal: 200,
            totalGst: 10,
            grandTotal: 210,
          ),
        );
        // Stock after 10 UT reserved by Booked order + 20 (sb1) + 10 (sb2) = 60
        expect(OrderCatalogService.getLiveStock('del_test_sku'), equals(60.0));
        // Cancel sb2 -> stock restores +10 -> 70 UT
        expect(
          await provider.cancelSalesBill('sb_del_2'),
          SalesCancellationResult.cancelled,
        );
        expect(OrderCatalogService.getLiveStock('del_test_sku'), equals(70.0));

        // Add Credit Note & Purchase Order to verify delete methods
        final cnote = await provider.addCreditNote(
          firm: OrderCatalogService.purva,
          partyId: shop.id,
          partyName: shop.name,
          referencePendingBillId: null,
          referenceBillNumber: null,
          items: const [
            ErpBillLineItem(
              productId: 'del_test_sku',
              productName: 'Del Test Soap 100g',
              company: 'Fena',
              unitsPerCase: 10,
              cases: 0,
              units: 5,
              rate: 20,
              gstPercent: 5,
            ),
          ],
          subtotal: 100,
          totalGst: 5,
          roundOff: 0,
          grandTotal: 105,
        );
        expect(OrderCatalogService.getLiveStock('del_test_sku'), equals(75.0));
        expect(await provider.deleteDebitCreditNote(cnote.id), isTrue);
        expect(OrderCatalogService.getLiveStock('del_test_sku'), equals(70.0));
        expect(provider.creditNotes, isEmpty);

        final po = await provider.savePurchaseOrder(
          firm: OrderCatalogService.purva,
          poDate: DateTime.now(),
          items: const [
            PurchaseOrderItem(
              productId: 'del_test_sku',
              productName: 'Del Test Soap 100g',
              packing: 'Pcs',
              orderCases: 1,
              orderUnits: 0,
              unitsPerCase: 10,
              rate: 18,
              gstPercent: 5,
            ),
          ],
        );
        expect(provider.purchaseOrders.length, 1);
        expect(await provider.deletePurchaseOrder(po.id), isTrue);
        expect(provider.purchaseOrders, isEmpty);

        // Verify UI Delete buttons on Order->Bill and Sales Register & Day Book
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
            child: const MaterialApp(home: OfficeBillingHubScreen()),
          ),
        );
        await tester.pumpAndSettle();

        // Order -> Bill has Delete next to Cancel
        expect(
          find.byKey(const ValueKey('order_to_bill_cancel_ord_del_1')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('order_to_bill_delete_ord_del_1')),
          findsOneWidget,
        );
        await tester.tap(
          find.byKey(const ValueKey('order_to_bill_delete_ord_del_1')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Delete Order'));
        await tester.pumpAndSettle();
        expect(provider.salesOrders, isEmpty);

        // Open Sales Register -> both active (sb1) and cancelled (sb2) have Delete icon
        await tester.tap(find.textContaining('Register').first);
        await tester.pumpAndSettle();
        expect(
          find.byKey(ValueKey('cancel_sales_bill_${sb1.id}')),
          findsOneWidget,
        );
        expect(
          find.byKey(ValueKey('delete_sales_bill_${sb1.id}')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('delete_sales_bill_sb_del_2')),
          findsOneWidget,
        );

        // Delete cancelled sb2 -> no double stock restore (remains 80.0)!
        await tester.tap(
          find.byKey(const ValueKey('delete_sales_bill_sb_del_2')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Delete').last);
        await tester.pumpAndSettle();
        expect(provider.salesBills.any((b) => b.id == 'sb_del_2'), isFalse);
        expect(OrderCatalogService.getLiveStock('del_test_sku'), equals(80.0));

        // Check Day Book -> active sb1 shows BOTH Cancel & Delete
        await tester.tap(find.text('Day Book (F10)'));
        await tester.pumpAndSettle();
        expect(
          find.byKey(ValueKey('daybook_delete_sales_bill_${sb1.id}')),
          findsOneWidget,
        );
        await tester.tap(
          find.byKey(ValueKey('daybook_delete_sales_bill_${sb1.id}')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Delete').last);
        await tester.pumpAndSettle();

        expect(provider.salesBills, isEmpty);
        expect(provider.pendingBills, isEmpty);
        // Deleting active sb1 restored its 20 UT -> 100.0
        expect(OrderCatalogService.getLiveStock('del_test_sku'), equals(100.0));
      },
    );

    testWidgets(
      'Laptop 1093x614 ERP billing keeps header on 1 row, prevents date clipping, expands with F12, and scales overlays cleanly at 85%',
      (WidgetTester tester) async {
        // 1366x768 Windows laptop at 125% OS scaling -> 1093x614 logical viewport.
        tester.view.physicalSize = const Size(1093, 614);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          ErpDisplayScaleService().scaleNotifier.value =
              ErpDisplayScaleService.platformDefaultScale;
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final office = UserModel.getInitialUsers().firstWhere(
          (u) => u.isOffice,
        );
        final route = RouteModel(id: 'r_lap', name: 'Laptop Route');
        final shop = ShopModel(
          id: 's_lap',
          name: 'Laptop Kirana Store',
          address: 'Main Road',
          mobileNumber: '9822001199',
          routeId: route.id,
          routeName: route.name,
        );
        SharedPreferences.setMockInitialValues({
          'app_sample_data_initialized_v1': true,
          'app_users_cache_v1': jsonEncode([office.toJson()]),
          'current_logged_in_user_id_v1': office.id,
          'app_routes_v1': [jsonEncode(route.toJson())],
          'app_shops_v1': [jsonEncode(shop.toJson())],
        });

        await ErpDisplayScaleService().setScale(0.85);

        final auth = AuthProvider();
        await auth.initialize();
        final provider = CollectionProvider();
        await provider.initialize();
        addTearDown(provider.dispose);
        addTearDown(auth.dispose);
        addTearDown(() => PurchaseBillAiService.clearSavedItemChoicesForTest());
        provider.setCurrentUser(office);

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: auth),
              ChangeNotifierProvider.value(value: provider),
            ],
            child: ValueListenableBuilder<double>(
              valueListenable: ErpDisplayScaleService().scaleNotifier,
              builder: (context, uiScale, _) {
                return MaterialApp(
                  builder: (context, child) {
                    final mq = MediaQuery.of(context);
                    return LayoutBuilder(
                      builder: (context, c) {
                        final scaledSize = Size(
                          c.maxWidth / uiScale,
                          c.maxHeight / uiScale,
                        );
                        return SizedBox(
                          width: c.maxWidth,
                          height: c.maxHeight,
                          child: OverflowBox(
                            alignment: Alignment.topLeft,
                            minWidth: scaledSize.width,
                            maxWidth: scaledSize.width,
                            minHeight: scaledSize.height,
                            maxHeight: scaledSize.height,
                            child: Transform.scale(
                              scale: uiScale,
                              alignment: Alignment.topLeft,
                              child: MediaQuery(
                                data: mq.copyWith(size: scaledSize),
                                child: child ?? const SizedBox.shrink(),
                              ),
                            ),
                          ),
                        );
                      },
                    );
                  },
                  home: const OfficeBillingHubScreen(isEmbedded: true),
                );
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Enter F8 Manual Sales Bill.
        await tester.tap(find.text('Manual Sales Bill').last);
        await tester.pumpAndSettle();
        expect(find.text('F8 : SALES'), findsOneWidget);
        // Expect no uncaught overflow/exceptions automatically at end of pump.

        // Date field (116 logical px * 0.85 scale = ~98.6px on screen) must not clip
        // and Cur Bal stays on the SAME row.
        final dateBox = tester.getRect(
          find.byKey(const ValueKey('sales_invoice_date_field')),
        );
        final curBalBox = tester.getRect(find.textContaining('Cur Bal:').first);
        expect(dateBox.width, greaterThanOrEqualTo(98));
        expect(
          (curBalBox.center.dy - dateBox.center.dy).abs(),
          lessThan(14),
        );

        // Opening item autocomplete overlay at 85% scale must align cleanly.
        await tester.tap(find.byKey(const ValueKey('tally_sales_item_search')));
        await tester.pumpAndSettle();
        expect(find.textContaining('Matching Stock Items'), findsOneWidget);
        // Expect no uncaught overflow/exceptions automatically at end of pump.

        // Measure grid area before & after toggling F12 Full Billing View.
        await tester.tap(find.byKey(const ValueKey('tally_sales_item_search')));
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();

        final emptyAreaBefore = tester.getSize(
          find.text('No items added').evaluate().first.widget is Text
              ? find.ancestor(
                  of: find.text('No items added'),
                  matching: find.byType(Center),
                ).first
              : find.text('No items added'),
        );

        await tester.tap(
          find.byKey(const ValueKey('sales_expand_billing_btn')),
        );
        await tester.pumpAndSettle();
        expect(find.text('Exit Full (F12)'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('erp_exit_full_billing_chip')),
          findsOneWidget,
        );

        final emptyAreaExpanded = tester.getSize(
          find.ancestor(
            of: find.text('No items added'),
            matching: find.byType(Center),
          ).first,
        );
        expect(
          emptyAreaExpanded.height,
          greaterThan(emptyAreaBefore.height + 90),
        );

        // Zoom selector works (85% -> 100%) and still keeps Cur Bal on Row 1.
        await tester.tap(
          find.byKey(const ValueKey('erp_exit_full_billing_chip')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('erp_zoom_scale_btn')));
        await tester.pumpAndSettle();
        await tester.tap(find.textContaining('100%').last);
        await tester.pumpAndSettle();
        expect(ErpDisplayScaleService().currentScale, equals(1.0));

        final dateBoxNative = tester.getRect(
          find.byKey(const ValueKey('sales_invoice_date_field')),
        );
        final curBalNative = tester.getRect(
          find.textContaining('Cur Bal:').first,
        );
        expect(dateBoxNative.width, greaterThanOrEqualTo(116));
        expect(
          (curBalNative.center.dy - dateBoxNative.center.dy).abs(),
          lessThan(14),
        );

        // Verify F9 Purchase on 1093x614 laptop viewport keeps single-row header & expands cleanly.
        await tester.tap(find.textContaining('Purchase (').first);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Manual Entry').first);
        await tester.pumpAndSettle();
        expect(find.text('F9 : PURCHASE'), findsOneWidget);
        final purDateBox = tester.getRect(
          find.byKey(const ValueKey('purchase_invoice_date_field')),
        );
        expect(purDateBox.width, greaterThanOrEqualTo(116));

        await tester.tap(
          find.byKey(const ValueKey('purchase_expand_billing_btn')),
        );
        await tester.pumpAndSettle();
        expect(find.text('Exit Full (F12)'), findsOneWidget);
        await tester.tap(
          find.byKey(const ValueKey('erp_exit_full_billing_chip')),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );
  });
}
