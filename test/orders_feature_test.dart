import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:daily_collection_app/data/dabur_catalog_data.dart';
import 'package:daily_collection_app/data/manas_catalog_data.dart';
import 'package:daily_collection_app/data/purva_catalog_data.dart';
import 'package:daily_collection_app/models/collection_model.dart';
import 'package:daily_collection_app/models/erp_settings_model.dart';
import 'package:daily_collection_app/models/order_model.dart';
import 'package:daily_collection_app/models/route_model.dart';
import 'package:daily_collection_app/models/shop_model.dart';
import 'package:daily_collection_app/models/user_model.dart';
import 'package:daily_collection_app/providers/auth_provider.dart';
import 'package:daily_collection_app/providers/collection_provider.dart';
import 'package:daily_collection_app/screens/erp_settings_screen.dart';
import 'package:daily_collection_app/screens/office_billing_hub_screen.dart';
import 'package:daily_collection_app/screens/outlet_order_booking_screen.dart';
import 'package:daily_collection_app/services/godown_billing_pdf_service.dart';
import 'package:daily_collection_app/services/load_sheet_pdf_service.dart';
import 'package:daily_collection_app/services/order_catalog_service.dart';
import 'package:daily_collection_app/services/supabase_service.dart';
import 'package:daily_collection_app/widgets/erp_catalog_hierarchy_panel.dart';
import 'package:daily_collection_app/widgets/tally_voucher_widgets.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Order Catalog Structure Verification', () {
    test(
      'product search ranks the 12.1g Dairy Milk SKU for name and price queries',
      () {
        OrderCatalogService.setCustomProducts(const []);
        addTearDown(() => OrderCatalogService.setCustomProducts(const []));

        const targetId =
            'manas_cadbury_cadbury_dairy_milk_12_1g_15u_rs_10_cl600_new';
        final options = TallyStockItemOption.buildOptions(
          preferredFirm: OrderCatalogService.manas,
        );

        for (final query in ['dairy milk rs 10', 'dairy milk 12.1g 15u']) {
          final catalogResults = OrderCatalogService.getProducts(
            firm: OrderCatalogService.manas,
            company: 'Cadbury',
            query: query,
          );
          expect(catalogResults.first.id, targetId, reason: 'query: $query');

          final stockResults = TallyStockItemOption.filterAndSort(
            options: options,
            rawQuery: query,
            preferredFirm: OrderCatalogService.manas,
          );
          expect(
            stockResults.first.product.id,
            targetId,
            reason: 'query: $query',
          );
          expect(
            stockResults.first.variant,
            isNull,
            reason: 'flat Tally SKU, no pack variant for: $query',
          );
        }
      },
    );

    test(
      'product search ranks name matches above company-only matches and tolerates typos',
      () {
        OrderCatalogService.setCustomProducts(const []);
        addTearDown(() => OrderCatalogService.setCustomProducts(const []));

        final fenaResults = OrderCatalogService.getProducts(
          firm: OrderCatalogService.purva,
          query: 'fena',
        );
        final nipIndex = fenaResults.indexWhere(
          (product) => product.name.toLowerCase().startsWith('nip '),
        );
        final lastFenaNameIndex = fenaResults.lastIndexWhere(
          (product) => product.name.toLowerCase().contains('fena'),
        );
        expect(lastFenaNameIndex, greaterThanOrEqualTo(0));
        expect(nipIndex, greaterThan(lastFenaNameIndex));

        const powermaxId = 'purva_fena_detergents_wash_fena_powermax_detergent';
        final typoResults = OrderCatalogService.getProducts(
          firm: OrderCatalogService.purva,
          query: 'fenaa pwermax',
        );
        expect(typoResults.first.id, powermaxId);

        final stockOptions = TallyStockItemOption.buildOptions(
          preferredFirm: OrderCatalogService.purva,
        );
        final typoStockResults = TallyStockItemOption.filterAndSort(
          options: stockOptions,
          rawQuery: 'fenaa pwermax',
          preferredFirm: OrderCatalogService.purva,
        );
        expect(typoStockResults.first.product.id, powermaxId);

        const companyOnlyId = 'search_company_only_fena';
        const typoNameId = 'search_typo_name_fena';
        OrderCatalogService.setCustomProducts(const [
          CatalogProduct(
            id: companyOnlyId,
            name: 'Aardvark Cleaner',
            category: 'Home Care',
            company: 'Fenaa',
            firm: OrderCatalogService.purva,
            rate: 10,
          ),
          CatalogProduct(
            id: typoNameId,
            name: 'Zebra Fena Cleaner',
            category: 'Home Care',
            company: 'Other',
            firm: OrderCatalogService.purva,
            rate: 10,
          ),
        ]);
        final fuzzyStockResults = TallyStockItemOption.filterAndSort(
          options: TallyStockItemOption.buildOptions(
            preferredFirm: OrderCatalogService.purva,
          ),
          rawQuery: 'fenaa',
          preferredFirm: OrderCatalogService.purva,
        );
        final companyOnlyIndex = fuzzyStockResults.indexWhere(
          (option) => option.product.id == companyOnlyId,
        );
        final typoNameIndex = fuzzyStockResults.indexWhere(
          (option) => option.product.id == typoNameId,
        );
        expect(typoNameIndex, greaterThanOrEqualTo(0));
        expect(companyOnlyIndex, greaterThanOrEqualTo(0));
        expect(typoNameIndex, lessThan(companyOnlyIndex));
      },
    );

    test('Purva Enterprises companies match specifications', () {
      final purvaCompanies = OrderCatalogService.getCompanies(
        'Purva Enterprises',
      );
      expect(purvaCompanies, equals(['Wipro', 'Fena', 'Emami', 'Funfoods']));
    });

    test('Manas Sales companies match specifications', () {
      final manasCompanies = OrderCatalogService.getCompanies('Manas Sales');
      expect(
        manasCompanies,
        equals(['Cadbury', 'Dabur', 'Gowardhan', 'Reckitt', 'Maha Tea']),
      );
    });

    test(
      'Wipro under Purva contains Soap category and Handwash products when added',
      () {
        OrderCatalogService.addCustomProduct(
          const CatalogProduct(
            id: 'test-wip-1',
            name: 'Handwash (Santoor Pump)',
            category: 'Soap',
            company: 'Wipro',
            firm: 'Purva Enterprises',
            rate: 75.0,
          ),
        );
        OrderCatalogService.addCustomProduct(
          const CatalogProduct(
            id: 'test-wip-2',
            name: 'Handwash (Santoor Refill)',
            category: 'Soap',
            company: 'Wipro',
            firm: 'Purva Enterprises',
            rate: 45.0,
          ),
        );

        final categories = OrderCatalogService.getCategories(
          'Purva Enterprises',
          'Wipro',
        );
        expect(categories, contains('Soap'));

        final soapProducts = OrderCatalogService.getProducts(
          firm: 'Purva Enterprises',
          company: 'Wipro',
          category: 'Soap',
        );

        final hasHandwash = soapProducts.any(
          (p) => p.name.toLowerCase().contains('handwash'),
        );
        expect(hasHandwash, isTrue);
        expect(soapProducts.length, greaterThanOrEqualTo(2));
      },
    );

    test(
      'Reckitt under Manas contains Personal Hygiene and Handwash products',
      () {
        OrderCatalogService.addCustomProduct(
          const CatalogProduct(
            id: 'test-rkt-1',
            name: 'Dettol Handwash Test Pack',
            category: 'Personal Hygiene',
            company: 'Reckitt',
            firm: 'Manas Sales',
            rate: 85.0,
          ),
        );

        final reckittProducts = OrderCatalogService.getProducts(
          firm: 'Manas Sales',
          company: 'Reckitt',
        );
        final hasHandwash = reckittProducts.any(
          (p) => p.name.toLowerCase().contains('handwash'),
        );
        expect(hasHandwash, isTrue);
      },
    );
  });

  group('Sales Order Model & Calculation', () {
    test('OrderItem correctly computes subtotal and updates quantity', () {
      final item = OrderItem(
        productId: 'wip-soap-1',
        productName: 'Handwash (Santoor Pump)',
        company: 'Wipro',
        category: 'Soap',
        packing: '250ml Pump',
        rate: 75.0,
        quantity: 6,
      );

      expect(item.subtotal, equals(450.0));

      final updated = item.copyWith(quantity: 12);
      expect(updated.quantity, equals(12));
      expect(updated.subtotal, equals(900.0));
    });

    test('SalesOrderModel serializes and deserializes correctly', () {
      final order = SalesOrderModel(
        id: 'ord-test-1',
        orderNumber: 'ORD-261001-1001',
        firm: 'Purva Enterprises',
        routeId: 'route-chakan',
        routeName: 'Chakan',
        shopId: 'shop-ata-kirana',
        shopName: 'ATA Kirana',
        shopMobile: '9822012345',
        salesmanName: 'Akash',
        orderDate: DateTime(2026, 10, 1, 10, 0),
        items: [
          OrderItem(
            productId: 'wip-soap-1',
            productName: 'Handwash (Santoor Pump)',
            company: 'Wipro',
            category: 'Soap',
            packing: '250ml Pump',
            rate: 75.0,
            quantity: 4,
          ),
        ],
        totalAmount: 300.0,
        totalQuantity: 4,
        notes: 'Deliver early morning',
      );

      final json = order.toJson();
      final fromJson = SalesOrderModel.fromJson(json);

      expect(fromJson.id, equals('ord-test-1'));
      expect(fromJson.orderNumber, equals('ORD-261001-1001'));
      expect(fromJson.firm, equals('Purva Enterprises'));
      expect(fromJson.totalAmount, equals(300.0));
      expect(fromJson.notes, equals('Deliver early morning'));
    });

    test('OrderItem supports packaging units: Pcs, Outer, Box, Nodes', () {
      expect(
        OrderCatalogService.availableUnits,
        equals(['Pcs', 'Outer', 'Box', 'Nodes']),
      );

      final item = OrderItem(
        productId: 'prod-box-1',
        productName: 'Biscuits',
        company: 'Cadbury',
        category: 'Biscuits',
        packing: '120g Pack',
        rate: 150.0,
        quantity: 2,
        unit: 'Box',
      );

      expect(item.unit, equals('Box'));
      expect(item.total, equals(300.0));

      final updated = item.copyWith(unit: 'Outer', quantity: 3);
      expect(updated.unit, equals('Outer'));
      expect(updated.quantity, equals(3));
      expect(updated.total, equals(450.0));
    });
  });

  group('Catalog Custom Product Master & History', () {
    test('Dynamic custom products are incorporated into catalog lookups', () {
      const customProd = CatalogProduct(
        id: 'cust-test-1',
        name: 'New Herbal Soap',
        category: 'Herbal Care',
        company: 'Patanjali',
        firm: 'Purva Enterprises',
        packing: '100g Bar',
        mrp: 45.0,
        rate: 36.0,
        defaultUnit: 'Pcs',
      );

      OrderCatalogService.addCustomProduct(customProd);

      final companies = OrderCatalogService.getCompanies('Purva Enterprises');
      expect(companies, contains('Patanjali'));

      final categories = OrderCatalogService.getCategories(
        'Purva Enterprises',
        'Patanjali',
      );
      expect(categories, contains('Herbal Care'));

      final products = OrderCatalogService.getProducts(
        firm: 'Purva Enterprises',
        company: 'Patanjali',
        category: 'Herbal Care',
      );
      expect(products.map((p) => p.name), contains('New Herbal Soap'));
    });
  });

  group('Godown Billing PDF & Date Filtering Verification', () {
    test('Date filtering isolates orders for specific date', () {
      final today = DateTime.now();
      final yesterday = today.subtract(const Duration(days: 1));

      final orderToday = SalesOrderModel(
        id: 'ord-1',
        orderNumber: 'ORD-01',
        firm: 'Purva Enterprises',
        routeId: 'r1',
        routeName: 'Route 1',
        shopId: 's1',
        shopName: 'Shop 1',
        shopMobile: '9999999999',
        salesmanName: 'Salesman',
        orderDate: today,
        items: [],
        totalAmount: 100,
        totalQuantity: 1,
      );

      final orderYesterday = SalesOrderModel(
        id: 'ord-2',
        orderNumber: 'ORD-02',
        firm: 'Purva Enterprises',
        routeId: 'r1',
        routeName: 'Route 1',
        shopId: 's2',
        shopName: 'Shop 2',
        shopMobile: '9999999998',
        salesmanName: 'Salesman',
        orderDate: yesterday,
        items: [],
        totalAmount: 200,
        totalQuantity: 2,
      );

      final allOrders = [orderToday, orderYesterday];

      // Filter by today's date
      final filteredToday = allOrders
          .where(
            (o) =>
                o.orderDate.year == today.year &&
                o.orderDate.month == today.month &&
                o.orderDate.day == today.day,
          )
          .toList();

      expect(filteredToday.length, equals(1));
      expect(filteredToday.first.id, equals('ord-1'));
    });
  });

  group('Manas & Dabur Official Excel Catalog Verification', () {
    test(
      'Manas built-in catalog mirrors the Dec-26 StkSum: 469 flat SKUs, sale rate, GST/HSN, stock',
      () {
        expect(manasBuiltInCatalog.length, equals(469));
        expect(daburBuiltInCatalog.length, equals(73));
        final totalVariants = manasBuiltInCatalog.fold<int>(
          0,
          (sum, p) => sum + p.variants.length,
        );
        expect(totalVariants, equals(0));

        final daburVariants = daburBuiltInCatalog.fold<int>(
          0,
          (sum, p) => sum + p.variants.length,
        );
        expect(daburVariants, equals(533));

        final ids = <String>{};
        var hsnCount = 0;
        for (final p in manasBuiltInCatalog) {
          expect(p.firm, equals(OrderCatalogService.manas));
          expect(const {
            'Cadbury',
            'Dabur',
            'Gowardhan',
            'Reckitt',
            'Maha Tea',
          }, contains(p.company));
          expect(p.photoUrl, isNull);
          expect(ids.add(p.id), isTrue, reason: 'Duplicate id ${p.id}');
          expect(p.rate, greaterThanOrEqualTo(0));
          expect(p.stock, greaterThanOrEqualTo(0));
          expect(<double>{5.0, 18.0}, contains(p.gstPercent));
          if (p.hsnCode.isNotEmpty) hsnCount++;
        }
        // HSN/GST carried over from the earlier Manas tax master where the
        // Tally stock name matched it exactly; the rest default to 18%.
        expect(hsnCount, equals(428));
      },
    );

    test(
      'Dabur hierarchy under Manas Sales resolves Categories -> Subcategories -> flat Tally SKUs',
      () {
        OrderCatalogService.setCustomProducts(const []);
        final cats = OrderCatalogService.getCategories(
          OrderCatalogService.manas,
          'Dabur',
        );
        expect(cats, contains('Health & Personal Care'));
        expect(cats, isNot(contains('HC')));
        expect(cats, isNot(contains('PC')));

        final subs = OrderCatalogService.getSubcategories(
          OrderCatalogService.manas,
          'Dabur',
          'Health & Personal Care',
        );
        expect(subs, contains('General'));

        final products = OrderCatalogService.getProducts(
          firm: OrderCatalogService.manas,
          company: 'Dabur',
          category: 'Health & Personal Care',
          subcategory: 'General',
        );
        final amla = products.firstWhere(
          (p) => p.name == 'AMLA HAIR OIL 30ML CP Rs.10 CL432',
        );
        expect(amla.hasVariants, isFalse);
        expect(amla.unitsPerCase, equals(432));
        expect(amla.hsnCode, equals('33059011'));
        expect(amla.gstPercent, equals(5.0));

        final aliasSearch = OrderCatalogService.getProducts(
          firm: OrderCatalogService.manas,
          query: 'amla hair oil 30ml',
        );
        expect(aliasSearch.any((p) => p.id == amla.id), isTrue);
      },
    );
  });

  group('Purva Official Excel & Catalog Verification', () {
    test(
      'Purva catalog loads all 69 product families, 248 variants, 4 companies, 100 stock, HSN/GST & photos',
      () {
        OrderCatalogService.setCustomProducts(const []);
        expect(purvaBuiltInCatalog.length, equals(69));
        final totalVariants = purvaBuiltInCatalog.fold<int>(
          0,
          (sum, p) => sum + p.variants.length,
        );
        expect(totalVariants, equals(248));

        final cats = OrderCatalogService.getCategories(
          OrderCatalogService.purva,
        );
        expect(cats, isNot(contains('HC')));
        expect(cats, isNot(contains('PC')));
        expect(cats, isNot(contains('FC')));

        for (final p in purvaBuiltInCatalog) {
          expect(p.firm, equals(OrderCatalogService.purva));
          expect(const {
            'Wipro',
            'Fena',
            'Emami',
            'Funfoods',
          }, contains(p.company));
          expect(p.photoUrl, isNotNull);
          expect(p.photoUrl!.startsWith('asset:assets/images/purva/'), isTrue);
          final assetPath = p.photoUrl!.substring('asset:'.length);
          expect(
            File(assetPath).existsSync(),
            isTrue,
            reason: 'Missing asset: $assetPath',
          );

          expect(p.variants, isNotEmpty);
          final labels = <String>{};
          double prevMrp = -1;
          for (final v in p.variants) {
            // Every variant starts with clean 100 opening stock
            expect(v.stock, equals(100.0), reason: '${p.name} / ${v.label}');
            expect(v.mrp, greaterThan(0), reason: '${p.name} / ${v.label}');
            expect(
              v.hsnCode,
              isNotEmpty,
              reason: 'Missing HSN on ${p.name}/${v.label}',
            );
            // Variants must be sorted MRP-wise ascending and have unique labels
            expect(
              v.mrp >= prevMrp,
              isTrue,
              reason: 'Unsorted MRP in ${p.name}',
            );
            prevMrp = v.mrp;
            expect(
              labels.add(v.label),
              isTrue,
              reason: 'Duplicate variant ${v.label} in ${p.name}',
            );
          }
        }

        // ProductPackVariant.sortMrpWise sorts arbitrary variant order ascending by MRP
        final unsorted = [
          const ProductPackVariant(label: '500ml', unitsPerCase: 24, mrp: 199),
          const ProductPackVariant(label: '50ml', unitsPerCase: 72, mrp: 45),
          const ProductPackVariant(label: '100ml', unitsPerCase: 48, mrp: 89),
        ];
        final sorted = ProductPackVariant.sortMrpWise(unsorted);
        expect(sorted.map((v) => v.mrp).toList(), equals([45, 89, 199]));
        expect(
          sorted.first.dropdownDisplayLabel(),
          equals('MRP ₹45 • 50ml • 72/CS'),
        );
      },
    );
  });

  group('Supabase Egress Bloat Prevention Verification', () {
    test(
      'CollectionModel.toJson avoids duplicate photoBase64 and cloud JSON strips inline bytes when photoUrl set',
      () {
        final colWithInline = CollectionModel(
          id: 'col-inline',
          businessName: 'Purva Enterprises',
          shopId: 's1',
          shopName: 'Shop 1',
          routeId: 'r1',
          routeName: 'Route 1',
          billNumber: 'B-101',
          billAmount: 500,
          collectedAmount: 200,
          balanceRemaining: 300,
          paymentMode: PaymentMode.cash,
          photoBase64: 'YWJjMTIz',
        );
        final rawJson = colWithInline.toJson();
        expect(rawJson['photoBase64'], isNull);
        expect(rawJson['photosBase64'], equals(['YWJjMTIz']));

        final colWithUrl = colWithInline.copyWith(
          photoUrl:
              'https://example.supabase.co/storage/v1/object/public/product-images/receipts/col-inline.jpg',
        );
        final cloudJson = SupabaseService().collectionCloudJsonForTest(
          colWithUrl,
        );
        expect(cloudJson['photoBase64'], isNull);
        expect(cloudJson['photosBase64'], isEmpty);
        expect(cloudJson['photoUrl'], contains('receipts/col-inline.jpg'));

        final urlOnlyModel = CollectionModel.fromJson(cloudJson);
        expect(urlOnlyModel.hasPhoto, isTrue);
        expect(urlOnlyModel.allPhotoSources, equals([cloudJson['photoUrl']]));
      },
    );

    test(
      'SalesOrder cloud row builder strips bulky OrderItem.photoBase64 while retaining photoUrl and variantLabel',
      () {
        final order = SalesOrderModel(
          id: 'ord-compact',
          orderNumber: 'SO-99',
          firm: 'Manas Sales',
          routeId: 'r1',
          routeName: 'Route 1',
          shopId: 's1',
          shopName: 'Shop 1',
          shopMobile: '9999999999',
          salesmanName: 'Akash',
          orderDate: DateTime(2026, 11, 29),
          items: [
            OrderItem(
              productId: 'manas_dabur_dabur_amla_hair_oil',
              productName: 'Dabur Amla Hair Oil (₹10 • 30ML (432/CS))',
              company: 'Dabur',
              category: 'Hair Care',
              subcategory: 'Hair Oils',
              packing: '₹10 • 30ML (432/CS)',
              rate: 5.61,
              quantity: 432,
              cases: 1,
              unitsPerCase: 432,
              photoUrl: 'asset:assets/images/dabur/dabur_amla_hair_oil.jpg',
              photoBase64: 'LARGE_BASE64_SHOULD_BE_STRIPPED',
              variantLabel: '₹10 • 30ML (432/CS)',
            ),
          ],
          totalAmount: 2423.52,
          totalQuantity: 432,
        );

        final row = SupabaseService().salesOrderRowForTest(order);
        final decodedOrder =
            jsonDecode(row['password'] as String) as Map<String, dynamic>;
        final items = decodedOrder['items'] as List<dynamic>;
        final itemMap = items.first as Map<String, dynamic>;
        expect(itemMap['photoBase64'], isNull);
        expect(
          itemMap['photoUrl'],
          equals('asset:assets/images/dabur/dabur_amla_hair_oil.jpg'),
        );
        expect(itemMap['variantLabel'], equals('₹10 • 30ML (432/CS)'));
      },
    );

    test(
      'every built-in Manas SKU has a valid bundled photo asset and Manas override fallback preserves photos',
      () {
        OrderCatalogService.setCustomProducts(const []);
        addTearDown(() => OrderCatalogService.setCustomProducts(const []));

        expect(manasBuiltInCatalog, isNotEmpty);
        final missingPhotos = <String>[];
        final missingFiles = <String>[];
        final uncoveredFolders = <String>[];

        for (final sku in manasBuiltInCatalog) {
          final url = sku.photoUrl?.trim() ?? '';
          if (!url.startsWith('asset:')) {
            missingPhotos.add('${sku.id}: $url');
            continue;
          }
          final relPath = url.substring('asset:'.length);
          if (!relPath.startsWith('assets/images/manas/') &&
              !relPath.startsWith('assets/images/dabur/')) {
            uncoveredFolders.add('${sku.id}: $relPath');
          }
          if (!File(relPath).existsSync()) {
            missingFiles.add('${sku.id}: $relPath');
          }
        }

        expect(missingPhotos, isEmpty, reason: 'SKUs without asset photoUrl');
        expect(missingFiles, isEmpty, reason: 'Missing photo files on disk');
        expect(
          uncoveredFolders,
          isEmpty,
          reason: 'Asset paths outside pubspec manas/dabur folders',
        );

        final sampleManas = manasBuiltInCatalog.first;
        final overrideWithoutPhoto = sampleManas.copyWith(
          clearPhotoUrl: true,
          clearPhotoBase64: true,
          rate: sampleManas.rate + 1,
        );
        OrderCatalogService.setCustomProducts([overrideWithoutPhoto]);
        final resolved = OrderCatalogService.getProducts(
          firm: OrderCatalogService.manas,
        ).firstWhere((p) => p.id == sampleManas.id);
        expect(resolved.photoUrl, equals(sampleManas.photoUrl));
        expect(resolved.rate, equals(sampleManas.rate + 1));

        final samplePurva = purvaBuiltInCatalog.first;
        final purvaWithoutPhoto = samplePurva.copyWith(
          clearPhotoUrl: true,
          clearPhotoBase64: true,
        );
        OrderCatalogService.setCustomProducts([purvaWithoutPhoto]);
        final resolvedPurva = OrderCatalogService.getProducts(
          firm: OrderCatalogService.purva,
        ).firstWhere((p) => p.id == samplePurva.id);
        expect(resolvedPurva.photoUrl, isNull);
      },
    );
  });

  group('Order Dispatch Sheet PDF & Manas Pack Dropdown Grouping', () {
    test(
      'GodownBillingPdfService generates plain monochrome PDF without Item Summary, Order ID, Packing, or INR',
      () async {
        final order = SalesOrderModel(
          id: 'ord_pdf_1',
          orderNumber: 'ORD-261211-6524',
          firm: OrderCatalogService.purva,
          routeId: 'r_pabal',
          routeName: 'पाबळ रोड',
          shopId: 's_aniket',
          shopName: 'अनिकेत मेडिको',
          shopMobile: '9822001122',
          salesmanName: 'order2',
          orderDate: DateTime(2026, 12, 11, 14, 39),
          items: [
            OrderItem(
              productId: 'purva_emami_zandu_roll_on',
              productName: 'ZENDU ROLL ON 9ML Rs.40 CL96',
              company: 'Emami',
              category: 'Health & Wellness',
              subcategory: 'Balms',
              packing: '₹40 • 9 ml',
              rate: 26.0,
              gstPercent: 5.0,
              quantity: 2,
              cases: 0,
              units: 2,
              unitsPerCase: 96,
              unit: 'Pcs',
              variantLabel: '₹40 • 9 ml',
            ),
            OrderItem(
              productId: 'purva_fena_powermax',
              productName: 'FENA POWERMAX 80G (5.76KG) RS.10 CL72',
              company: 'Fena',
              category: 'Home Care',
              subcategory: 'Detergent',
              packing: '₹10 • 80 g (5.76 kg)',
              rate: 7.0,
              gstPercent: 18.0,
              quantity: 72,
              cases: 1,
              units: 0,
              unitsPerCase: 72,
              unit: 'Pcs',
              variantLabel: '₹10 • 80 g (5.76 kg)',
            ),
          ],
          totalAmount: 985.0,
          totalQuantity: 74,
        );

        final pdfBytes = await GodownBillingPdfService.generateGodownBillingPdf(
          orders: [order],
          salesmanName: 'order2',
          reportDate: DateTime(2026, 12, 11, 14, 59),
        );
        expect(String.fromCharCodes(pdfBytes.take(4)), equals('%PDF'));

        final pageStreams = StringBuffer();
        final streamMatches = RegExp(
          r'stream\r?\n([\s\S]*?)\r?\n?endstream',
        ).allMatches(latin1.decode(pdfBytes));
        for (final m in streamMatches) {
          final raw = latin1.encode(m.group(1)!);
          try {
            final bytes = zlib.decode(raw);
            // Skip embedded TrueType font binary streams.
            if (bytes.length >= 4 &&
                bytes[0] == 0x00 &&
                bytes[1] == 0x01 &&
                bytes[2] == 0x00 &&
                bytes[3] == 0x00) {
              continue;
            }
            pageStreams.writeln(latin1.decode(bytes));
          } catch (_) {
            final rawText = m.group(1)!;
            if (!rawText.startsWith('\x00')) {
              pageStreams.writeln(rawText);
            }
          }
        }
        final pageStream = pageStreams.toString();
        final tjArrays = RegExp(r'\[(.*?)\]TJ', dotAll: true)
            .allMatches(pageStream)
            .map(
              (arrMatch) => RegExp(r'\(([^()\\]*(?:\\.[^()\\]*)*)\)')
                  .allMatches(arrMatch.group(1)!)
                  .map(
                    (s) => s.group(1)!.replaceAll(r'\(', '(').replaceAll(r'\)', ')'),
                  )
                  .join(' '),
            )
            .join(' ');
        final compactText = tjArrays.replaceAll(RegExp(r'\s+'), '');

        expect(compactText, contains('SrNo'));
        expect(compactText, contains('ItemDescription'));
        expect(compactText, contains('Qty'));
        expect(compactText, contains('Unit'));
        expect(compactText, contains('Rate'));
        expect(compactText, contains('Disc%'));
        expect(compactText, contains('Total'));
        expect(compactText, contains('ShopTotal:985'));

        expect(compactText, isNot(contains('ITEMSUMMARY')));
        expect(compactText, isNot(contains('ShopsCount')));
        expect(compactText, isNot(contains('Packing')));
        expect(compactText, isNot(contains('ORD-261211-6524')));
        expect(tjArrays, isNot(contains('INR')));
        // Plain monochrome check: no indigo / colored fill operators.
        expect(
          RegExp(r'\b0\.[12]\d+\s+0\.[123]\d+\s+0\.[456]\d+\s+rg').hasMatch(
            pageStream,
          ),
          isFalse,
        );
      },
    );

    test(
      'OrderCatalogService.groupProductsForOrderBooking collapses similar Manas SKUs MRP-wise and leaves Purva unchanged',
      () {
        OrderCatalogService.setCustomProducts(const []);
        addTearDown(() => OrderCatalogService.setCustomProducts(const []));

        final manasProducts = OrderCatalogService.getProducts(
          firm: OrderCatalogService.manas,
        );
        final manasGroups = OrderCatalogService.groupProductsForOrderBooking(
          manasProducts,
        );
        expect(manasGroups.length, lessThan(manasProducts.length));

        final dairyMilkGroup = manasGroups.firstWhere(
          (g) => g.skus.any(
            (s) => s.id == 'manas_cadbury_cadbury_dairy_milk_6_6g_rs_5_cl1728_new',
          ),
        );
        expect(dairyMilkGroup.hasGroupedSkus, isTrue);
        expect(dairyMilkGroup.skus.length, equals(6));
        expect(
          dairyMilkGroup.skus.map((s) => s.mrp).toList(),
          equals([5.0, 10.0, 10.0, 20.0, 45.0, 100.0]),
        );

        final bournvilleGroup = manasGroups.firstWhere(
          (g) => g.skus.any(
            (s) => s.id == 'manas_cadbury_bournville_70_rich_cocoa_rs_150_cl60',
          ),
        );
        expect(bournvilleGroup.hasGroupedSkus, isTrue);
        expect(bournvilleGroup.skus.length, equals(3));

        final purvaProducts = OrderCatalogService.getProducts(
          firm: OrderCatalogService.purva,
        );
        final purvaGroups = OrderCatalogService.groupProductsForOrderBooking(
          purvaProducts,
        );
        expect(purvaGroups.length, equals(purvaProducts.length));
        expect(purvaGroups.every((g) => !g.hasGroupedSkus), isTrue);
      },
    );

    testWidgets(
      'OutletOrderBookingScreen groups Cadbury Dairy Milk packs into a dropdown like Purva and books multiple MRP packs',
      (tester) async {
        OrderCatalogService.setCustomProducts(const []);
        addTearDown(() => OrderCatalogService.setCustomProducts(const []));

        final route = RouteModel(id: 'r_chakan', name: 'Chakan');
        final shop = ShopModel(
          id: 's_nilesh',
          name: 'NILESH SUPER MARKET',
          address: 'Chakan',
          mobileNumber: '9822001122',
          routeId: route.id,
          routeName: route.name,
        );
        final user = UserModel(
          id: 'u_order1',
          phone: '9921977636',
          name: 'Order User',
          role: UserRole.salesman,
          password: 'p',
        );

        SharedPreferences.setMockInitialValues({
          'app_sample_data_initialized_v1': true,
          'app_users_cache_v1': jsonEncode([user.toJson()]),
          'current_logged_in_user_id_v1': user.id,
          'app_routes_v1': [jsonEncode(route.toJson())],
          'app_shops_v1': [jsonEncode(shop.toJson())],
        });

        final auth = AuthProvider();
        final collection = CollectionProvider();
        await auth.initialize();
        await collection.initialize();

        tester.view.physicalSize = const Size(412, 915);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: auth),
              ChangeNotifierProvider.value(value: collection),
            ],
            child: MaterialApp(
              home: OutletOrderBookingScreen(
                shop: shop,
                selectedDate: DateTime(2026, 12, 15),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Manas'));
        await tester.pumpAndSettle();

        await tester.tap(find.text('All Companies'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Cadbury').last);
        await tester.pumpAndSettle();

        await tester.tap(find.byIcon(Icons.search_rounded).first);
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byType(TextField).first,
          'CADBURY DAIRY MILK',
        );
        await tester.pumpAndSettle();

        // Starts on the lowest MRP (Rs.5) inside one grouped Dairy Milk card.
        expect(
          find.byKey(
            const ValueKey(
              'order_cs_input_manas_cadbury_cadbury_dairy_milk_6_6g_rs_5_cl1728_new',
            ),
          ),
          findsOneWidget,
        );
        await tester.enterText(
          find.byKey(
            const ValueKey(
              'order_cs_input_manas_cadbury_cadbury_dairy_milk_6_6g_rs_5_cl1728_new',
            ),
          ),
          '1',
        );
        await tester.pumpAndSettle();

        // Switch the card dropdown to Rs.10 (12.1G) and book 2 CS.
        await tester.tap(
          find.text('CADBURY DAIRY MILK 6.6G Rs.5 CL1728 NEW').last,
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.text('CADBURY DAIRY MILK 12.1G 15U Rs.10 CL600 New').last,
        );
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(
            const ValueKey(
              'order_cs_input_manas_cadbury_cadbury_dairy_milk_12_1g_15u_rs_10_cl600_new',
            ),
          ),
          '2',
        );
        await tester.pumpAndSettle();

        // Submit tab shows both distinct Tally packs booked from the single grouped card.
        await tester.tap(find.byTooltip('Review & Submit Order'));
        await tester.pumpAndSettle();
        expect(
          find.text('CADBURY DAIRY MILK 6.6G Rs.5 CL1728 NEW'),
          findsOneWidget,
        );
        expect(
          find.text('CADBURY DAIRY MILK 12.1G 15U Rs.10 CL600 New'),
          findsOneWidget,
        );

        // Save the order and verify the plain-text WhatsApp Share Order button appears.
        await tester.tap(
          find.widgetWithText(ElevatedButton, 'Submit Order'),
        );
        await tester.pumpAndSettle();
        expect(find.text('Order Booked!'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('share_saved_order_whatsapp_btn')),
          findsOneWidget,
        );
      },
    );

    test(
      'SalesOrderModel.toPlainShareText formats Outlet, Route, Address, Date, and firm-labeled items in clean plain text',
      () {
        final order = SalesOrderModel(
          id: 'ord_plain_1',
          orderNumber: 'ORD-261215-1001',
          firm: OrderCatalogService.manas,
          routeId: 'r_chakan',
          routeName: 'Chakan',
          shopId: 's_nilesh',
          shopName: 'NILESH SUPER MARKET',
          shopAddress: 'Main Road, Chakan',
          shopMobile: '9822001122',
          salesmanName: 'Akash',
          orderDate: DateTime(2026, 12, 15, 11, 40),
          items: [
            OrderItem(
              productId: 'manas_cadbury_cadbury_dairy_milk_6_6g_rs_5_cl1728_new',
              productName: 'CADBURY DAIRY MILK 6.6G Rs.5 CL1728 NEW',
              company: 'Cadbury',
              category: 'Chocolate & Confectionery',
              packing: '₹5',
              rate: 4.17,
              quantity: 1728,
              cases: 1,
              units: 0,
              unitsPerCase: 1728,
            ),
            OrderItem(
              productId: 'manas_dabur_amla_hair_oil_45ml_rs_20_cl240_new',
              productName: 'AMLA HAIR OIL 45ML Rs.20 CL240 NEW',
              company: 'Dabur',
              category: 'Health & Personal Care',
              packing: '₹20',
              rate: 16.5,
              quantity: 485,
              cases: 2,
              units: 5,
              unitsPerCase: 240,
            ),
          ],
          totalAmount: 15208.26,
          totalQuantity: 2213,
        );

        final text = order.toPlainShareText();
        expect(
          text,
          equals(
            'Outlet: NILESH SUPER MARKET\n'
            'Route: Chakan\n'
            'Address: Main Road, Chakan\n'
            'Date: 15 Dec 2026\n'
            '\n'
            'Manas Sales Order:\n'
            '1. CADBURY DAIRY MILK 6.6G Rs.5 CL1728 NEW - 1 CS\n'
            '2. AMLA HAIR OIL 45ML Rs.20 CL240 NEW - 2 CS 5 UT',
          ),
        );
        expect(text, isNot(contains('*')));
        expect(text, isNot(contains('ORD-261215-1001')));
      },
    );

    test(
      'SalesOrderModel.toPlainShareText separates Purva Enterprises and Manas Sales orders into distinct blocks (Purva first, Manas second)',
      () {
        final mixedOrder = SalesOrderModel(
          id: 'ord_mixed_1',
          orderNumber: 'ORD-261215-2002',
          firm: OrderCatalogService.manas,
          routeId: 'r_k',
          routeName: 'खाराबवाडी महाळुंगे',
          shopId: 's_shruti',
          shopName: 'श्रुती जनरल स्टोअर्स',
          shopAddress: 'महाळुंगे रोड',
          shopMobile: '9822001122',
          salesmanName: 'Akash',
          orderDate: DateTime(2026, 12, 15, 12, 20),
          items: [
            OrderItem(
              productId: 'manas_dabur_vatika_health_sham_4ml_green_rs_16_cl60_new',
              productName: 'VATIKA HEALTH SHAM 4ML GREEN Rs.16 CL60 NEW',
              company: 'Dabur',
              category: 'Health & Personal Care',
              packing: '₹16',
              rate: 12.0,
              quantity: 12,
              cases: 0,
              units: 12,
              unitsPerCase: 60,
            ),
            OrderItem(
              productId: 'purva_fena_soap',
              productName: 'FENA SOAP 210GM (12.60kg) RS.10 CL60',
              company: 'Fena',
              category: 'Home Care',
              packing: '₹10',
              rate: 7.49,
              quantity: 60,
              cases: 1,
              units: 0,
              unitsPerCase: 60,
            ),
            OrderItem(
              productId: 'purva_wipro_santoor_soap',
              productName: 'T SOAP ORG 44gx4 Rs.40 CL90 NEW GST',
              company: 'Wipro',
              category: 'Personal Care',
              packing: '₹40',
              rate: 30.0,
              quantity: 12,
              cases: 0,
              units: 12,
              unitsPerCase: 90,
            ),
            OrderItem(
              productId: 'manas_reckitt_hrp_pwr_org_200ml_rs_46_cl48',
              productName: 'HRP PWR ORG 200ML Rs.46 CL48',
              company: 'Reckitt',
              category: 'Home & Hygiene',
              packing: '₹46',
              rate: 38.0,
              quantity: 6,
              cases: 0,
              units: 6,
              unitsPerCase: 48,
            ),
          ],
          totalAmount: 1000.0,
          totalQuantity: 90,
        );

        final shared = mixedOrder.toPlainShareText(
          resolveCatalogFirm: (it) =>
              OrderCatalogService.findProductById(it.productId)?.firm,
        );
        expect(
          shared,
          equals(
            'Outlet: श्रुती जनरल स्टोअर्स\n'
            'Route: खाराबवाडी महाळुंगे\n'
            'Address: महाळुंगे रोड\n'
            'Date: 15 Dec 2026\n'
            '\n'
            'Purva Enterprises Order:\n'
            '1. FENA SOAP 210GM (12.60KG) RS.10 CL60 - 1 CS\n'
            '2. T SOAP ORG 44GX4 RS.40 CL90 GST New - 12 UT\n'
            '\n'
            'Manas Sales Order:\n'
            '1. VATIKA HEALTH SHAM 4ML GREEN Rs.16 CL60 NEW - 12 UT\n'
            '2. HRP PWR ORG 200ML Rs.46 CL48 - 6 UT',
          ),
        );
      },
    );

    test(
      'Manas product search finds abbreviated Tally StkSum SKUs for natural salesman queries',
      () {
        OrderCatalogService.setCustomProducts(const []);
        addTearDown(() => OrderCatalogService.setCustomProducts(const []));

        List<String> idsFor(String query) => OrderCatalogService.getProducts(
          firm: OrderCatalogService.manas,
          query: query,
        ).map((p) => p.id).toList();

        expect(
          idsFor('harpic original'),
          contains('manas_reckitt_hrp_pwr_org_200ml_rs_46_cl48'),
        );
        expect(
          idsFor('airwick'),
          contains('manas_reckitt_arw_fmr_ros_250ml_rs_330_cl12'),
        );
        expect(
          idsFor('colin'),
          contains('manas_reckitt_col_trg_reg_500ml_rs_120_cl25'),
        );
        expect(
          idsFor('lizol'),
          contains('manas_reckitt_lys_dfc_citrus_500ml_rs_129_cl24'),
        );
        expect(
          idsFor('brasso'),
          contains('manas_reckitt_brass_liq_100ml_rs_120_cl96'),
        );
        expect(
          idsFor('dairy milk silk'),
          contains('manas_cadbury_cdm_silk_bubbly_50g_rs_100_cl120_new'),
        );
        expect(
          idsFor('dettol handwash'),
          contains('manas_reckitt_dettol_lhw_org_200ml_rs_79_cl48'),
        );
        expect(
          idsFor('veet wax'),
          contains('manas_reckitt_veet_cws_normal_8s_nw_pro_rs_129_cl48'),
        );
        expect(
          idsFor('maha tea'),
          contains('manas_maha_tea_mts_maha_gold_tea_1kg_rs_570_cl30'),
        );
        expect(
          idsFor('moov spray'),
          contains('manas_reckitt_moov_spary_50g_rs_233_cl60'),
        );
        expect(
          idsFor('vatika shampoo'),
          contains('manas_dabur_vatika_health_sham_4ml_green_rs_16_cl60_new'),
        );
        expect(
          idsFor('chyawanprash'),
          contains('manas_dabur_chawanprash_awle_450g_rs_250_cl24'),
        );
      },
    );

    testWidgets(
      'OutletOrderBookingScreen punches Purva + Manas in one session, splits into separate ERP orders by firm, and shares one combined WhatsApp text',
      (tester) async {
        OrderCatalogService.setCustomProducts(const []);
        addTearDown(() => OrderCatalogService.setCustomProducts(const []));

        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final route = RouteModel(id: 'r_k', name: 'खाराबवाडी महाळुंगे');
        final shop = ShopModel(
          id: 's_shruti',
          name: 'SHRUTI GENERAL STORES',
          address: 'Main Road',
          mobileNumber: '9822001122',
          routeId: route.id,
          routeName: route.name,
        );
        SharedPreferences.setMockInitialValues({
          'app_sample_data_initialized_v1': true,
          'app_routes_v1': <String>[jsonEncode(route.toJson())],
          'app_shops_v1': <String>[jsonEncode(shop.toJson())],
        });

        final auth = AuthProvider();
        await auth.initialize();
        await auth.login('order1', 'pass123');
        final provider = CollectionProvider();
        await provider.initialize();
        addTearDown(provider.dispose);

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: auth),
              ChangeNotifierProvider.value(value: provider),
            ],
            child: MaterialApp(
              home: OutletOrderBookingScreen(
                shop: shop,
                selectedDate: DateTime(2026, 12, 15, 12, 10),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // 1. Add a Purva item in Purva tab
        await tester.enterText(
          find.byKey(const ValueKey('order_catalog_search_input')),
          'FENA SOAP',
        );
        await tester.pumpAndSettle();
        await tester.enterText(
          find
              .descendant(
                of: find.byType(ListView),
                matching: find.byType(TextField),
              )
              .first,
          '1',
        );
        await tester.pumpAndSettle();

        // 2. Switch toggle to Manas in the SAME booking session & add Harpic
        await tester.tap(find.text('Manas'));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('order_catalog_search_input')),
          'HRP PWR ORG 200ML',
        );
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(
            const ValueKey(
              'order_ut_input_manas_reckitt_hrp_pwr_org_200ml_rs_46_cl48',
            ),
          ),
          '6',
        );
        await tester.pumpAndSettle();

        // 3. Submit unified cart -> separates into Purva & Manas orders in ERP!
        await tester.tap(find.byTooltip('Review & Submit Order'));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(ElevatedButton, 'Submit Order'));
        await tester.pumpAndSettle();

        expect(find.text('Order Booked!'), findsOneWidget);
        expect(find.text('Split by Firm for Billing ERP:'), findsOneWidget);
        expect(find.textContaining('Purva: #ORD-'), findsOneWidget);
        expect(find.textContaining('Manas: #ORD-'), findsOneWidget);

        expect(provider.salesOrders.length, equals(2));
        final purvaOrd = provider.salesOrders.firstWhere(
          (o) => o.firm == OrderCatalogService.purva,
        );
        final manasOrd = provider.salesOrders.firstWhere(
          (o) => o.firm == OrderCatalogService.manas,
        );
        expect(purvaOrd.items.length, equals(1));
        expect(purvaOrd.items.single.company, equals('Fena'));
        expect(purvaOrd.orderNumber, endsWith('-P'));
        expect(manasOrd.items.length, equals(1));
        expect(
          manasOrd.items.single.productId,
          equals('manas_reckitt_hrp_pwr_org_200ml_rs_46_cl48'),
        );
        expect(manasOrd.orderNumber, endsWith('-M'));

        // Combined WhatsApp message: Outlet, Route, Address, Date at top,
        // then Purva Enterprises Order followed by Manas Sales Order.
        expect(purvaOrd.shopAddress, equals('Main Road'));
        expect(manasOrd.shopAddress, equals('Main Road'));
        final combinedMsg = SalesOrderModel.formatPlainShareTextForOrders(
          [manasOrd, purvaOrd],
          resolveCatalogFirm: (it) =>
              OrderCatalogService.findProductById(it.productId)?.firm,
        );
        expect(
          combinedMsg,
          contains(
            'Outlet: SHRUTI GENERAL STORES\n'
            'Route: खाराबवाडी महाळुंगे\n'
            'Address: Main Road\n'
            'Date: 15 Dec 2026\n'
            '\n'
            'Purva Enterprises Order:\n'
            '1. ',
          ),
        );
        expect(combinedMsg, contains('\n\nManas Sales Order:\n1. '));
        expect(
          combinedMsg.indexOf('Purva Enterprises Order:'),
          lessThan(combinedMsg.indexOf('Manas Sales Order:')),
        );
      },
    );

    testWidgets(
      'CollectionProvider auto-splits legacy mixed orders on load and OfficeBillingHubScreen shows separate Purva vs Manas orders',
      (tester) async {
        OrderCatalogService.setCustomProducts(const []);
        addTearDown(() => OrderCatalogService.setCustomProducts(const []));

        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final route = RouteModel(id: 'r_k', name: 'खाराबवाडी महाळुंगे');
        final shop = ShopModel(
          id: 's_shruti_leg',
          name: 'SHRUTI GENRAL STORES',
          address: 'Main Road',
          mobileNumber: '9822001122',
          routeId: route.id,
          routeName: route.name,
        );
        final fenaProd = OrderCatalogService.findProductById(
          'purva_fena_detergents_wash_fena_detergent_powder',
        )!;
        final hrpProd = OrderCatalogService.findProductById(
          'manas_reckitt_hrp_pwr_org_200ml_rs_46_cl48',
        )!;

        // Legacy mixed unbilled order like #ORD-261215-7875 saved under Manas
        final legacyMixed = SalesOrderModel(
          id: 'ord_legacy_7875',
          orderNumber: 'ORD-261215-7875',
          firm: OrderCatalogService.manas,
          routeId: route.id,
          routeName: route.name,
          shopId: shop.id,
          shopName: shop.name,
          shopMobile: shop.mobileNumber,
          salesmanName: 'order 1',
          orderDate: DateTime(2026, 12, 15, 12, 10),
          items: [
            OrderItem(
              productId: fenaProd.id,
              productName: fenaProd.name,
              company: fenaProd.company,
              category: fenaProd.category,
              subcategory: fenaProd.subcategory,
              packing: fenaProd.packing,
              rate: 100,
              quantity: 25,
              cases: 1,
              units: 0,
              unitsPerCase: fenaProd.unitsPerCase,
            ),
            OrderItem(
              productId: hrpProd.id,
              productName: hrpProd.name,
              company: hrpProd.company,
              category: hrpProd.category,
              subcategory: hrpProd.subcategory,
              packing: hrpProd.packing,
              rate: 38,
              quantity: 6,
              cases: 0,
              units: 6,
              unitsPerCase: hrpProd.unitsPerCase,
            ),
          ],
          totalAmount: 2728,
          totalQuantity: 31,
        );

        final adminUser = UserModel.getInitialUsers().firstWhere(
          (u) => u.isSuperAdmin,
        );
        SharedPreferences.setMockInitialValues({
          'app_sample_data_initialized_v1': true,
          'current_logged_in_user_id_v1': adminUser.id,
          'app_routes_v1': <String>[jsonEncode(route.toJson())],
          'app_shops_v1': <String>[jsonEncode(shop.toJson())],
          'app_sales_orders_v1': <String>[jsonEncode(legacyMixed.toJson())],
        });

        final auth = AuthProvider();
        await auth.initialize();
        final provider = CollectionProvider();
        await provider.initialize();
        addTearDown(provider.dispose);

        // Provider normalized the legacy mixed order into firm-pure ERP orders
        expect(provider.salesOrders.length, equals(2));
        final purvaSplit = provider.salesOrders.firstWhere(
          (o) => o.firm == OrderCatalogService.purva,
        );
        final manasSplit = provider.salesOrders.firstWhere(
          (o) => o.firm == OrderCatalogService.manas,
        );
        expect(purvaSplit.items.map((i) => i.productId), equals([fenaProd.id]));
        expect(manasSplit.items.map((i) => i.productId), equals([hrpProd.id]));
        expect(purvaSplit.orderNumber, equals('ORD-261215-7875-P'));
        expect(manasSplit.orderNumber, equals('ORD-261215-7875'));

        // OfficeBillingHubScreen shows Shruti's Purva items under Purva Enterprises
        // and Shruti's Manas items under Manas Sales separately!
        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: auth),
              ChangeNotifierProvider.value(value: provider),
            ],
            child: const MaterialApp(
              home: OfficeBillingHubScreen(initialTab: 0),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.textContaining('ORD-261215-7875-P'), findsOneWidget);
        expect(find.textContaining('1 SKUs • 1C 0U'), findsOneWidget);
        expect(find.textContaining('ORD-261215-7875 •'), findsNothing);

        // Switch firm dropdown in ERP to Manas Sales
        await tester.tap(
          find.byKey(const ValueKey('erp_active_firm_dropdown')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Manas Sales').last);
        await tester.pumpAndSettle();

        expect(find.textContaining('ORD-261215-7875'), findsOneWidget);
        expect(find.textContaining('1 SKUs • 0C 6U'), findsOneWidget);
        expect(find.textContaining('ORD-261215-7875-P'), findsNothing);
      },
    );

    test(
      'LoadSheetPdfService generates Loading Item Sheet and Loading Billing Sheet PDFs with accurate Carton/Loose totals',
      () async {
        final fenaProd = OrderCatalogService.findProductById(
          'purva_fena_detergents_wash_fena_detergent_powder',
        )!;
        final hrpProd = OrderCatalogService.findProductById(
          'manas_reckitt_hrp_pwr_org_200ml_rs_46_cl48',
        )!;
        final ord1 = SalesOrderModel(
          id: 'ls_ord_1',
          orderNumber: 'ORD-LS-1',
          firm: OrderCatalogService.purva,
          routeId: 'r_chakan',
          routeName: 'Chakan',
          shopId: 's_a',
          shopName: 'B G MART',
          shopMobile: '9822001100',
          salesmanName: 'Akash',
          orderDate: DateTime(2026, 12, 14),
          items: [
            OrderItem(
              productId: fenaProd.id,
              productName: 'FENA SOAP 240GM RS.10 CL60',
              company: 'Fena',
              category: fenaProd.category,
              subcategory: fenaProd.subcategory,
              packing: fenaProd.packing,
              rate: 10.0,
              quantity: 1320,
              cases: 22,
              units: 0,
              unitsPerCase: 60,
            ),
            OrderItem(
              productId: hrpProd.id,
              productName: hrpProd.name,
              company: hrpProd.company,
              category: hrpProd.category,
              subcategory: hrpProd.subcategory,
              packing: hrpProd.packing,
              rate: 38.0,
              quantity: 72,
              cases: 1,
              units: 24,
              unitsPerCase: 48,
            ),
          ],
          totalAmount: 15936.0,
          totalQuantity: 1392,
        );

        final itemRows = LoadSheetPdfService.aggregateItemRows(orders: [ord1]);
        expect(itemRows.length, equals(2));
        final fenaRow = itemRows.firstWhere(
          (r) => r.itemName.toUpperCase().contains('FENA'),
        );
        expect(fenaRow.totalCartoon, equals(22));
        expect(fenaRow.totalLoose, equals(0));
        expect(fenaRow.totalQuantity, equals(1320));
        final hrpRow = itemRows.firstWhere(
          (r) => r.itemName.toUpperCase().contains('HRP'),
        );
        expect(hrpRow.totalCartoon, equals(1));
        expect(hrpRow.totalLoose, equals(24));
        expect(hrpRow.totalQuantity, equals(72));

        // Generate multi-page PDF (>32 items) + Billing Sheet
        final manyItems = List<OrderItem>.generate(
          36,
          (i) => OrderItem(
            productId: 'purva_bulk_$i',
            productName: 'BULK TEST ITEM ${i + 1}',
            company: 'Fena',
            category: 'Home Care',
            subcategory: 'Detergents & Wash',
            packing: 'Rs.10',
            rate: 10.0,
            quantity: 15,
            cases: 0,
            units: 15,
            unitsPerCase: 10,
          ),
        );
        final multiOrd = ord1.copyWith(items: manyItems);
        final bytes = await LoadSheetPdfService.generateLoadSheetPdfBytes(
          firmName: OrderCatalogService.purva,
          orders: [multiOrd],
          includeItemSheet: true,
          includeBillingSheet: true,
          routeLabel: 'Chakan',
        );
        expect(String.fromCharCodes(bytes.take(4)), equals('%PDF'));
        expect(bytes.length, greaterThan(1500));
      },
    );

    test(
      'LoadSheetPdfService defaults to readable landscape 2-column and retains explicit portrait override',
      () async {
        final prevSettings = LoadSheetPdfService.settings;
        addTearDown(() => LoadSheetPdfService.settings = prevSettings);

        const defaults = ErpLoadSheetSettings();
        expect(defaults.landscape, isTrue);
        expect(defaults.columnsPerPage, equals(2));
        expect(defaults.combineOutletsInSecondColumn, isTrue);
        expect(defaults.fontSize, equals(10.5));
        expect(defaults.rowsPerColumn, equals(36));

        final parsed = ErpLoadSheetSettings.fromJson({
          ...defaults.toJson(),
          'fontSize': 11.5,
          'rowsPerColumn': 15,
          'landscape': true,
          'columnsPerPage': 2,
          'combineOutletsInSecondColumn': true,
        });
        expect(parsed.fontSize, equals(11.5));
        expect(parsed.rowsPerColumn, equals(15));
        expect(parsed.landscape, isTrue);
        expect(parsed.columnsPerPage, equals(2));
        expect(parsed.combineOutletsInSecondColumn, isTrue);

        // Stale pre-v2 saved settings without loadSheetVersion migrate cleanly
        final migrated = ErpLoadSheetSettings.fromJson(const {
          'landscape': true,
          'columnsPerPage': 2,
          'rowsPerColumn': 20,
        });
        expect(migrated.landscape, isTrue);
        expect(migrated.columnsPerPage, equals(2));
        expect(migrated.rowsPerColumn, equals(20));

        final fenaProd = OrderCatalogService.findProductById(
          'purva_fena_detergents_wash_fena_detergent_powder',
        )!;
        final shortOrd = SalesOrderModel(
          id: 'ls_short_1',
          orderNumber: 'ORD-LS-SHORT',
          firm: OrderCatalogService.purva,
          routeId: 'r_chakan',
          routeName: 'Chakan',
          shopId: 's_a',
          shopName: 'B G MART',
          shopMobile: '9822001100',
          salesmanName: 'Akash',
          orderDate: DateTime(2026, 12, 14),
          items: [
            OrderItem(
              productId: fenaProd.id,
              productName: 'FENA SOAP 240GM RS.10 CL60',
              company: 'Fena',
              category: fenaProd.category,
              subcategory: fenaProd.subcategory,
              packing: fenaProd.packing,
              rate: 10.0,
              quantity: 120,
              cases: 2,
              units: 0,
              unitsPerCase: 60,
            ),
          ],
          totalAmount: 1200.0,
          totalQuantity: 120,
        );

        // Explicit portrait override remains available without changing other settings.
        final portraitBytes =
            await LoadSheetPdfService.generateLoadSheetPdfBytes(
          firmName: OrderCatalogService.purva,
          orders: [shortOrd],
          includeItemSheet: true,
          includeBillingSheet: true,
          routeLabel: 'Chakan',
          settingsOverride: defaults.copyWith(landscape: false, columnsPerPage: 1),
        );
        final portraitPdfStr = latin1.decode(portraitBytes, allowInvalid: true);
        final portraitBoxes = RegExp(
          r'/MediaBox\s*\[\s*0(?:\.0+)?\s+0(?:\.0+)?\s+([\d.]+)\s+([\d.]+)\s*\]',
        ).allMatches(portraitPdfStr).toList();
        expect(portraitBoxes.length, equals(2));
        final pW = double.parse(portraitBoxes.first.group(1)!);
        final pH = double.parse(portraitBoxes.first.group(2)!);
        expect(pH, greaterThan(pW)); // Portrait tall A4 (~595 x ~841)

        // 25 items should fit onto a single full Portrait Item Sheet page (not cut off at 20!)
        final items25 = [
          for (int i = 1; i <= 25; i++)
            OrderItem(
              productId: 'p_full_$i',
              productName: 'PRODUCT ITEM $i RS 10 CL24',
              company: 'Fena',
              category: 'Cat',
              subcategory: 'Sub',
              packing: '24 PCS',
              rate: 10.0,
              quantity: 24 + i,
              cases: 1,
              units: i,
              unitsPerCase: 24,
            ),
        ];
        final ord25 = shortOrd.copyWith(items: items25);
        final fullPageBytes =
            await LoadSheetPdfService.generateLoadSheetPdfBytes(
          firmName: OrderCatalogService.purva,
          orders: [ord25],
          includeItemSheet: true,
          includeBillingSheet: true,
          routeLabel: 'Chakan, Balajinagar',
          settingsOverride: defaults.copyWith(landscape: false, columnsPerPage: 1),
        );
        final fullPageStr = latin1.decode(fullPageBytes, allowInvalid: true);
        final fullPageBoxes = RegExp(
          r'/MediaBox\s*\[\s*0(?:\.0+)?\s+0(?:\.0+)?\s+([\d.]+)\s+([\d.]+)\s*\]',
        ).allMatches(fullPageStr).toList();
        expect(fullPageBoxes.length, equals(2)); // 1 full Item page + 1 Billing page!

        // Landscape 2-column paired override still works if selected in Settings
        final pairedLandscapeBytes =
            await LoadSheetPdfService.generateLoadSheetPdfBytes(
          firmName: OrderCatalogService.purva,
          orders: [shortOrd],
          includeItemSheet: true,
          includeBillingSheet: true,
          routeLabel: 'Chakan',
          settingsOverride: defaults.copyWith(
            landscape: true,
            columnsPerPage: 2,
            combineOutletsInSecondColumn: true,
          ),
        );
        final pairedPdfStr = latin1.decode(
          pairedLandscapeBytes,
          allowInvalid: true,
        );
        final landscapeBoxes = RegExp(
          r'/MediaBox\s*\[\s*0(?:\.0+)?\s+0(?:\.0+)?\s+([\d.]+)\s+([\d.]+)\s*\]',
        ).allMatches(pairedPdfStr).toList();
        expect(landscapeBoxes.length, equals(1));
        final lW = double.parse(landscapeBoxes.first.group(1)!);
        final lH = double.parse(landscapeBoxes.first.group(2)!);
        expect(lW, greaterThan(lH)); // Landscape wide A4 (~841 x ~595)

        // Verify Load Sheet filename format: <Firm> <Route> <dd-MM-yyyy>.pdf
        expect(
          LoadSheetPdfService.buildLoadSheetFileName(
            firmName: OrderCatalogService.purva,
            orders: [shortOrd],
            routeLabel: 'Chakan',
            reportDate: DateTime(2026, 12, 21),
          ),
          equals('Purva Chakan 21-12-2026.pdf'),
        );
        expect(
          LoadSheetPdfService.buildLoadSheetFileName(
            firmName: OrderCatalogService.purva,
            reportDate: DateTime(2026, 12, 21),
          ),
          equals('Purva 21-12-2026.pdf'),
        );
      },
    );

    testWidgets(
      'ERP Settings LOAD SHEET tab updates and persists LoadSheetPdfService settings',
      (tester) async {
        final prevSettings = LoadSheetPdfService.settings;
        addTearDown(() => LoadSheetPdfService.settings = prevSettings);

        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        SharedPreferences.setMockInitialValues({});
        final auth = AuthProvider();
        await auth.initialize();
        final provider = CollectionProvider();
        await provider.initialize();
        addTearDown(provider.dispose);

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: auth),
              ChangeNotifierProvider.value(value: provider),
            ],
            child: const MaterialApp(
              home: ErpSettingsScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('LOAD SHEET'));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('load_sheet_cols_2')));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('load_sheet_font_11.5')));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('load_sheet_rows_inc')));
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('load_sheet_combine_outlets_switch')),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const ValueKey('erp_settings_save_btn')));
        await tester.pumpAndSettle();

        expect(provider.erpSettings.loadSheet.columnsPerPage, equals(2));
        expect(provider.erpSettings.loadSheet.fontSize, equals(11.5));
        expect(provider.erpSettings.loadSheet.rowsPerColumn, equals(37));
        expect(
          provider.erpSettings.loadSheet.combineOutletsInSecondColumn,
          isFalse,
        );
        expect(LoadSheetPdfService.settings.fontSize, equals(11.5));
        expect(
          LoadSheetPdfService.settings.combineOutletsInSecondColumn,
          isFalse,
        );
      },
    );

    testWidgets(
      'Order->Bill Generate Load Sheet saves reduced kami-jaste quantities onto orders and Carry-Forwards to Sales Bills & Sales Register',
      (tester) async {
        OrderCatalogService.setCustomProducts(const []);
        addTearDown(() => OrderCatalogService.setCustomProducts(const []));

        tester.view.physicalSize = const Size(1440, 920);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final cdm5 = OrderCatalogService.findProductById(
          'manas_cadbury_cadbury_dairy_milk_6_6g_rs_5_cl1728_new',
        )!;
        final route = RouteModel(id: 'r_ch', name: 'Chakan');
        final shopA = ShopModel(
          id: 's_shidhivinayak',
          name: 'SHIDHIVINAYAK TRADERS',
          address: 'Main Road',
          mobileNumber: '9822001001',
          routeId: route.id,
          routeName: route.name,
        );
        final shopB = ShopModel(
          id: 's_varsha',
          name: 'VARSHA MEDICAL',
          address: 'Station Road',
          mobileNumber: '9822001002',
          routeId: route.id,
          routeName: route.name,
        );

        final ordA = SalesOrderModel(
          id: 'ord_ls_a',
          orderNumber: 'ORD-LS-A',
          firm: OrderCatalogService.manas,
          routeId: route.id,
          routeName: route.name,
          shopId: shopA.id,
          shopName: shopA.name,
          shopMobile: shopA.mobileNumber,
          salesmanName: 'Akash',
          orderDate: DateTime(2026, 12, 15),
          items: [
            OrderItem(
              productId: cdm5.id,
              productName: cdm5.name,
              company: cdm5.company,
              category: cdm5.category,
              subcategory: cdm5.subcategory,
              packing: cdm5.packing,
              rate: cdm5.rate,
              gstPercent: cdm5.gstPercent,
              quantity: 40,
              cases: 0,
              units: 40,
              unitsPerCase: cdm5.unitsPerCase,
            ),
          ],
          totalAmount: 40 * cdm5.rate,
          totalQuantity: 40,
        );
        final ordB = SalesOrderModel(
          id: 'ord_ls_b',
          orderNumber: 'ORD-LS-B',
          firm: OrderCatalogService.manas,
          routeId: route.id,
          routeName: route.name,
          shopId: shopB.id,
          shopName: shopB.name,
          shopMobile: shopB.mobileNumber,
          salesmanName: 'Akash',
          orderDate: DateTime(2026, 12, 15),
          items: [
            OrderItem(
              productId: cdm5.id,
              productName: cdm5.name,
              company: cdm5.company,
              category: cdm5.category,
              subcategory: cdm5.subcategory,
              packing: cdm5.packing,
              rate: cdm5.rate,
              gstPercent: cdm5.gstPercent,
              quantity: 32,
              cases: 0,
              units: 32,
              unitsPerCase: cdm5.unitsPerCase,
            ),
          ],
          totalAmount: 32 * cdm5.rate,
          totalQuantity: 32,
        );

        final adminUser = UserModel.getInitialUsers().firstWhere(
          (u) => u.isSuperAdmin,
        );
        SharedPreferences.setMockInitialValues({
          'app_sample_data_initialized_v1': true,
          'current_logged_in_user_id_v1': adminUser.id,
          'app_routes_v1': <String>[jsonEncode(route.toJson())],
          'app_shops_v1': <String>[
            jsonEncode(shopA.toJson()),
            jsonEncode(shopB.toJson()),
          ],
          'app_sales_orders_v1': <String>[
            jsonEncode(ordA.toJson()),
            jsonEncode(ordB.toJson()),
          ],
        });

        final auth = AuthProvider();
        await auth.initialize();
        final provider = CollectionProvider();
        await provider.initialize();
        addTearDown(provider.dispose);

        // Total ordered = 72 pcs (40 + 32), available physical stock = 24 pcs!
        await provider.adjustProductVariantStock(
          productId: cdm5.id,
          newStockUnits: 24.0,
        );

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: auth),
              ChangeNotifierProvider.value(value: provider),
            ],
            child: const MaterialApp(
              home: OfficeBillingHubScreen(initialTab: 0),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Switch ERP to Manas Sales -> Order->Bill shows 2 Booked orders
        await tester.tap(
          find.byKey(const ValueKey('erp_active_firm_dropdown')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Manas Sales').last);
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const ValueKey('order_to_bill_load_sheet_btn')));
        await tester.pumpAndSettle();

        expect(
          find.textContaining('SFA AUTO ORDER BILLING & LOAD SHEET'),
          findsOneWidget,
        );
        expect(find.text('SHIDHIVINAYAK TRADERS'), findsOneWidget);

        // Move to View 2: Continue to Product(s)
        await tester.tap(find.byKey(const ValueKey('sfa_continue_products_btn')));
        await tester.pumpAndSettle();
        expect(find.text('72'), findsOneWidget); // combined 40 + 32 ordered
        expect(find.text('Auto Split Pro-Rata'), findsNothing);

        // Before item edits: Generate & Share are enabled, Save is disabled
        expect(
          tester
              .widget<ElevatedButton>(
                find.byKey(const ValueKey('sfa_generate_load_sheet_btn')),
              )
              .onPressed,
          isNotNull,
        );
        expect(
          tester
              .widget<ElevatedButton>(
                find.byKey(const ValueKey('sfa_save_edits_btn')),
              )
              .onPressed,
          isNull,
        );

        // Reduce ("kami jaste") Shop A 40 -> 14 and Shop B 32 -> 10 (total 24 = available stock!)
        final itemKey = ordA.items.single.cartKey;
        await tester.enterText(
          find.byKey(ValueKey('sfa_sku_qty_input_ord_ls_a__$itemKey')),
          '14',
        );
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(ValueKey('sfa_sku_qty_input_ord_ls_b__$itemKey')),
          '10',
        );
        await tester.pumpAndSettle();
        expect(find.text('24'), findsWidgets);

        // Verify Generate & Share buttons disable until Save is pressed!
        expect(find.text('Generate Load Sheet (PDF)'), findsOneWidget);
        expect(find.text('Share Load Sheet (PDF)'), findsOneWidget);
        expect(find.text('Save & Generate Load Sheet (PDF)'), findsNothing);
        expect(
          tester
              .widget<ElevatedButton>(
                find.byKey(const ValueKey('sfa_generate_load_sheet_btn')),
              )
              .onPressed,
          isNull,
        );
        expect(
          tester
              .widget<ElevatedButton>(
                find.byKey(const ValueKey('sfa_share_load_sheet_btn')),
              )
              .onPressed,
          isNull,
        );
        expect(
          tester
              .widget<ElevatedButton>(
                find.byKey(const ValueKey('sfa_save_edits_btn')),
              )
              .onPressed,
          isNotNull,
        );

        // Press Save -> persists reduced qty onto Booked orders and re-enables Generate & Share!
        await tester.tap(find.byKey(const ValueKey('sfa_save_edits_btn')));
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<ElevatedButton>(
                find.byKey(const ValueKey('sfa_generate_load_sheet_btn')),
              )
              .onPressed,
          isNotNull,
        );
        expect(
          tester
              .widget<ElevatedButton>(
                find.byKey(const ValueKey('sfa_share_load_sheet_btn')),
              )
              .onPressed,
          isNotNull,
        );

        await tester.tap(
          find.byKey(const ValueKey('sfa_generate_load_sheet_btn')),
        );
        await tester.pumpAndSettle();

        final savedA = provider.salesOrders.firstWhere((o) => o.id == 'ord_ls_a');
        final savedB = provider.salesOrders.firstWhere((o) => o.id == 'ord_ls_b');
        expect(savedA.status, equals('Booked'));
        expect(savedA.totalQuantity, equals(14));
        expect(savedB.totalQuantity, equals(10));

        // Open Stock Allocation (2) -> opens same 2-view table UI on Step 2 with proper columns & Company filter!
        await tester.tap(
          find.byKey(const ValueKey('order_to_bill_checkbox_ord_ls_a')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('order_to_bill_checkbox_ord_ls_b')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('order_to_bill_stock_allocation_btn')),
        );
        await tester.pumpAndSettle();

        expect(
          find.textContaining('SFA Stock Allocation & Batch Billing'),
          findsOneWidget,
        );
        expect(find.text('OrderQty (+ / -)'), findsNothing);
        expect(find.text('LiveStk'), findsOneWidget);
        expect(find.text('Rate'), findsWidgets);
        expect(find.text('Convert All (2) to Bills'), findsOneWidget);

        await tester.tap(
          find.byKey(const ValueKey('sfa_continue_to_billing_btn')),
        );
        await tester.pumpAndSettle();

        expect(provider.salesBills.length, equals(2));
        final billA = provider.salesBills.firstWhere(
          (b) => b.orderId == 'ord_ls_a',
        );
        final billB = provider.salesBills.firstWhere(
          (b) => b.orderId == 'ord_ls_b',
        );
        expect(billA.items.single.totalUnits, equals(14));
        expect(billB.items.single.totalUnits, equals(10));

        // Open Sales Register -> Select All -> Load Sheet (2) -> Full Editable Load Sheet Modal -> Edit qty -> Save -> Generate PDF
        await tester.tap(find.text('Register (2)'));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('sales_reg_select_all_checkbox')),
        );
        await tester.pumpAndSettle();
        expect(find.text('Load Sheet (2)'), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('sales_reg_load_sheet_btn')));
        await tester.pumpAndSettle();
        expect(
          find.textContaining('LOAD SHEET & BILL ADJUSTMENT'),
          findsOneWidget,
        );
        expect(find.byKey(const ValueKey('sfa_continue_to_billing_btn')), findsNothing);

        // Adjust billA qty 14 -> 12 in Step 2 -> verify auto-save on Generate Load Sheet updates bill AND restores 2 units to stock!
        final stockBeforeBillEdit = OrderCatalogService.getLiveStock(
          ordA.items.single.productId,
        );
        await tester.tap(find.byKey(const ValueKey('sfa_continue_products_btn')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(ValueKey('sfa_sku_qty_input_${billA.id}__$itemKey')),
          '12',
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const ValueKey('sfa_generate_load_sheet_btn')),
        );
        await tester.pumpAndSettle();
        final updatedBillA = provider.salesBills.firstWhere((b) => b.id == billA.id);
        expect(updatedBillA.totalUnits, equals(12));
        expect(
          OrderCatalogService.getLiveStock(ordA.items.single.productId),
          closeTo(stockBeforeBillEdit + 2.0, 0.001),
        );
      },
    );

    test(
      'CatalogProduct.orderGroup merges custom & auto groups, ungroups Manas SKUs, groups Purva SKUs, and matches search',
      () async {
        OrderCatalogService.setCustomProducts(const []);
        addTearDown(() => OrderCatalogService.setCustomProducts(const []));

        SharedPreferences.setMockInitialValues({
          'app_sample_data_initialized_v1': true,
        });
        final provider = CollectionProvider();
        await provider.initialize();
        addTearDown(provider.dispose);

        final hrpOrg200 = OrderCatalogService.findProductById(
          'manas_reckitt_hrp_pwr_org_200ml_rs_46_cl48',
        )!;
        final hrpLemon250 = OrderCatalogService.findProductById(
          'manas_reckitt_hrp_bcl_lemon_250ml_rs_63_cl48',
        )!;
        final hrpDrain50 = OrderCatalogService.findProductById(
          'manas_reckitt_hrp_pwd_drain_clen_50gm_rs_33_cl240',
        )!;

        // 1. Round-trip orderGroup serialization
        final serialized = CatalogProduct.fromJson(
          hrpDrain50.copyWith(orderGroup: 'HARPIC PWR ORIGINAL').toJson(),
        );
        expect(serialized.orderGroup, equals('HARPIC PWR ORIGINAL'));

        // 2. Drag/assign Drain Cleaner into existing auto-group HARPIC PWR ORIGINAL + ungroup Lemon 250ml
        await provider.assignProductsToOrderGroup(
          products: [hrpDrain50],
          targetGroupName: 'HARPIC PWR ORIGINAL',
        );
        await provider.assignProductsToOrderGroup(
          products: [hrpOrg200],
          targetGroupName: null, // explicitly standalone via marker
        );

        final reckittGroups = OrderCatalogService.groupProductsForOrderBooking(
          OrderCatalogService.getProducts(
            firm: OrderCatalogService.manas,
            company: 'Reckitt',
          ),
        );
        final harpicOrgGroup = reckittGroups.firstWhere(
          (g) => g.title == 'HARPIC PWR ORIGINAL',
        );
        expect(
          harpicOrgGroup.skus.any((s) => s.id == hrpDrain50.id),
          isTrue,
        );
        expect(
          harpicOrgGroup.skus.any((s) => s.id == hrpOrg200.id),
          isFalse,
        );
        // Pulled-out item stands alone!
        final standalone200 = reckittGroups.firstWhere(
          (g) => !g.hasGroupedSkus && g.primarySku.id == hrpOrg200.id,
        );
        expect(standalone200.skus.length, equals(1));

        // 3. Assign 2 flat Purva SKUs into a custom dropdown group & search by group name
        final purvaCustom1 = const CatalogProduct(
          id: 'purva_custom_grp_1',
          name: 'FENA ULTRA BAR 150G',
          category: 'Home Care',
          subcategory: 'Detergents & Wash',
          company: 'Fena',
          firm: OrderCatalogService.purva,
          mrp: 15.0,
          rate: 12.0,
          unitsPerCase: 48,
        );
        final purvaCustom2 = const CatalogProduct(
          id: 'purva_custom_grp_2',
          name: 'FENA ULTRA BAR 250G',
          category: 'Home Care',
          subcategory: 'Detergents & Wash',
          company: 'Fena',
          firm: OrderCatalogService.purva,
          mrp: 25.0,
          rate: 21.0,
          unitsPerCase: 24,
        );
        await provider.addCustomProduct(purvaCustom1);
        await provider.addCustomProduct(purvaCustom2);
        await provider.assignProductsToOrderGroup(
          products: [purvaCustom1, purvaCustom2],
          targetGroupName: 'FENA SUPER PACKS',
        );

        final searchMatched = OrderCatalogService.getProducts(
          firm: OrderCatalogService.purva,
          query: 'FENA SUPER PACKS',
        );
        expect(searchMatched.length, greaterThanOrEqualTo(2));
        final purvaGroups = OrderCatalogService.groupProductsForOrderBooking(
          searchMatched,
        );
        final fenaGroup = purvaGroups.firstWhere(
          (g) => g.title == 'FENA SUPER PACKS',
        );
        expect(fenaGroup.hasGroupedSkus, isTrue);
        expect(fenaGroup.skus.length, equals(2));
        expect(hrpLemon250.firm, equals(OrderCatalogService.manas));

        // 5. Flat Purva SKUs (like Wipro Softouch synced from ERP/Tally) auto-group like Manas
        final softouchBlue18 = CatalogProduct(
          id: 'test_purva_softouch_blue_18',
          name: 'SOFTOUCH BLUE FABCON 18ML Rs.4 CL840',
          category: 'Home Care',
          subcategory: 'Fabric Care',
          company: 'Wipro',
          firm: OrderCatalogService.purva,
          packing: 'CL840',
          mrp: 4,
          rate: 3.13,
          unitsPerCase: 840,
        );
        final softouchBlue210 = softouchBlue18.copyWith(
          id: 'test_purva_softouch_blue_210',
          name: 'SOFTOUCH BLUE FABCON 210+210ML Rs.105 CL20',
          packing: 'CL20',
          mrp: 105,
          rate: 82.39,
          unitsPerCase: 20,
        );
        final softouchBlue860 = softouchBlue18.copyWith(
          id: 'test_purva_softouch_blue_860',
          name: 'SOFTOUCH BLUE FABCON 860+220ML Rs.245 CL12 New',
          packing: 'CL12',
          mrp: 245,
          rate: 192.24,
          unitsPerCase: 12,
        );
        final softouchPink18 = softouchBlue18.copyWith(
          id: 'test_purva_softouch_pink_18',
          name: 'SOFTOUCH PINK FABCON 18ML Rs.4 CL840',
        );
        final softouchPink200 = softouchBlue18.copyWith(
          id: 'test_purva_softouch_pink_200',
          name: 'SOFTOUCH Pink FABCON 200+200ML Rs.105 CL20',
          packing: 'CL20',
          mrp: 105,
          rate: 82.39,
          unitsPerCase: 20,
        );
        final softouchGroups = OrderCatalogService.groupProductsForOrderBooking([
          softouchBlue18,
          softouchBlue210,
          softouchBlue860,
          softouchPink18,
          softouchPink200,
        ]);
        expect(softouchGroups.length, equals(2));
        final blueGrp = softouchGroups.firstWhere(
          (g) => g.title == 'SOFTOUCH BLUE FABCON',
        );
        final pinkGrp = softouchGroups.firstWhere(
          (g) => g.title == 'SOFTOUCH PINK FABCON',
        );
        expect(blueGrp.skus.length, equals(3));
        expect(pinkGrp.skus.length, equals(2));

        // Ungrouping a flat Purva SKU persists ungrouped marker so it does not snap back
        await provider.addCustomProduct(softouchBlue18);
        await provider.addCustomProduct(softouchBlue210);
        await provider.assignProductsToOrderGroup(
          products: [softouchBlue18],
          targetGroupName: null,
        );
        final ungroupedBlue = OrderCatalogService.findProductById(
          softouchBlue18.id,
        )!;
        expect(
          OrderCatalogService.effectiveOrderGroupTitle(ungroupedBlue),
          isNull,
        );

        // 6. Single-variant Purva split SKUs (variants.length == 1, like production Wipro T SOAP!)
        CatalogProduct singleVarPurva(String id, String name, double mrp, int upc) =>
            CatalogProduct(
              id: id,
              name: name,
              category: 'Personal Care',
              subcategory: 'Soaps',
              company: 'Wipro',
              firm: OrderCatalogService.purva,
              packing: 'CL$upc',
              mrp: mrp,
              rate: mrp * 0.8,
              unitsPerCase: upc,
              variants: [
                ProductPackVariant(
                  label: name,
                  unitsPerCase: upc,
                  rate: mrp * 0.8,
                  mrp: mrp,
                ),
              ],
            );

        final tSoapItems = [
          singleVarPurva('ts1', 'T SOAP WHITE 42gx4 Rs40 CL90 New', 40, 90),
          singleVarPurva('ts2', 'T SOAP WHITE 100G B4G1 RS130 CL30', 150, 30),
          singleVarPurva('ts3', 'T SOAP STR ORG 23g MRP 5 CL576', 5, 576),
          singleVarPurva('ts4', 'T SOAP ORG 68G RS.20 CL 240', 20, 240),
          singleVarPurva('ts5', 'T SOAP ORG 100G Rs.38 CL168', 130, 168),
          singleVarPurva('ts6', 'T SOAP ORG 44gx4 Rs.40 CL90 NEW GST', 40, 90),
          singleVarPurva('ts7', 'T SOAP ORG 68gx4 (4+1) Rs.100 CL50', 100, 50),
          singleVarPurva('ts8', 'T SOAP STR ORG 75gx4 Rs.110 CL30', 110, 30),
          singleVarPurva('ts9', 'T SOAP STR ORG 75gx4 Rs.115 CL30 New', 115, 30),
          singleVarPurva('ts10', 'T SOAP ORG 100gx4 PEN OFFER Rs.142 CL36', 142, 36),
          singleVarPurva('ts11', 'T SOAP WH 100gx4 HANDWASH OFFER Rs.150 CL36', 150, 36),
          singleVarPurva('ts12', 'Toilet Soap CHK 75g Rs.35 CL216', 35, 216),
          singleVarPurva('ts13', 'Toilet Soap CHK40*5g Rs.50 CL80', 50, 80),
        ];
        final tSoapGroups = OrderCatalogService.groupProductsForOrderBooking(
          tSoapItems,
        );
        expect(tSoapGroups.length, equals(3));
        expect(
          tSoapGroups
              .firstWhere((g) => g.title == 'T SOAP SANTOOR WHITE')
              .skus
              .length,
          equals(3),
        );
        expect(
          tSoapGroups
              .firstWhere((g) => g.title == 'T SOAP SANTOOR ORANGE')
              .skus
              .length,
          equals(8),
        );
        expect(
          tSoapGroups
              .firstWhere((g) => g.title == 'T SOAP CHANDRIKA')
              .skus
              .length,
          equals(2),
        );
        expect(tSoapGroups.every((g) => g.hasGroupedSkus), isTrue);

        // 7. All 9 Boroplus Antiseptic SKUs from Emami collapse into ONE "BOROPLUS ANTISEPTIC" group
        CatalogProduct emamiSku(String id, String name, double mrp, int upc) =>
            singleVarPurva(id, name, mrp, upc).copyWith(
              company: 'Emami',
              category: 'Skin & Antiseptic',
              subcategory: 'Boroplus',
            );
        final boroItems = [
          emamiSku('bp1', 'BOROPLUS ANTISEPTIC RS 5 CL1080', 5, 1080),
          emamiSku('bp2', 'BOROPLUS 19G RS.42 CL480', 42, 480),
          emamiSku('bp3', 'BOROPLUS 19G RS.42 CL480 NEW', 42, 480),
          emamiSku('bp4', 'BOROPLUS 19G RS.45 CL480', 45, 480),
          emamiSku('bp5', 'BOROPLUS 19G RS.45 CL480 NEW', 45, 480),
          emamiSku('bp6', 'BOROPLUS 40G RS.84 CL240 NEW', 84, 240),
          emamiSku('bp7', 'BOROPLUS 40G RS.85 CL240', 85, 240),
          emamiSku('bp8', 'BOROPLUS 40G RS.90 CL240', 90, 240),
          emamiSku('bp9', 'BOROPLUS ANTISEPTIC RS 480 CL20', 480, 20),
          emamiSku('bp_l1', 'BOROPLUS LOTION 100ML RS.90 CL96', 90, 96),
          emamiSku('bp_l2', 'BOROPLUS LOTION 300ML 1+1 RS.320 CL18', 320, 18),
        ];
        final boroGroups = OrderCatalogService.groupProductsForOrderBooking(
          boroItems,
        );
        expect(boroGroups.length, equals(2));
        expect(
          boroGroups
              .firstWhere((g) => g.title == 'BOROPLUS ANTISEPTIC')
              .skus
              .length,
          equals(9),
        );
        expect(
          boroGroups
              .firstWhere((g) => g.title == 'BOROPLUS LOTION')
              .skus
              .length,
          equals(2),
        );

        // Assigning custom group on single-variant Purva SKUs works too
        await provider.addCustomProduct(tSoapItems[0]);
        await provider.addCustomProduct(tSoapItems[1]);
        await provider.assignProductsToOrderGroup(
          products: [tSoapItems[0], tSoapItems[1]],
          targetGroupName: 'SANTOOR WHITE',
        );
        expect(
          OrderCatalogService.effectiveOrderGroupTitle(
            OrderCatalogService.findProductById('ts1')!,
          ),
          equals('SANTOOR WHITE'),
        );
      },
    );

    testWidgets(
      'ErpCatalogHierarchyPanel shows product dropdown groups, supports drag & drop into custom groups, and updates Order Booking dropdowns',
      (tester) async {
        OrderCatalogService.setCustomProducts(const []);
        addTearDown(() => OrderCatalogService.setCustomProducts(const []));

        final route = RouteModel(id: 'r_c', name: 'Chakan');
        final shop = ShopModel(
          id: 's_c',
          name: 'SUPER STORE',
          address: 'Main',
          mobileNumber: '9822001199',
          routeId: route.id,
          routeName: route.name,
        );
        final user = UserModel.getInitialUsers().firstWhere(
          (u) => u.isOffice,
        );

        SharedPreferences.setMockInitialValues({
          'app_sample_data_initialized_v1': true,
          'app_users_cache_v1': jsonEncode([user.toJson()]),
          'current_logged_in_user_id_v1': user.id,
          'app_routes_v1': [jsonEncode(route.toJson())],
          'app_shops_v1': [jsonEncode(shop.toJson())],
        });

        final auth = AuthProvider();
        final provider = CollectionProvider();
        await auth.initialize();
        await provider.initialize();
        addTearDown(provider.dispose);

        tester.view.physicalSize = const Size(1280, 860);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final firmNotifier = ValueNotifier<String>(OrderCatalogService.manas);
        addTearDown(firmNotifier.dispose);

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: auth),
              ChangeNotifierProvider.value(value: provider),
            ],
            child: MaterialApp(
              home: Scaffold(
                body: ErpCatalogHierarchyPanel(firmNotifier: firmNotifier),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Select Reckitt in Companies column, search "hrp", & collapse all for overview
        await tester.tap(find.text('Reckitt'));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('hierarchy_product_search')),
          'hrp',
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('hierarchy_toggle_collapse_all_btn')),
        );
        await tester.pumpAndSettle();

        // Category & Subcategory columns removed; Order dropdown groups appear in 2. Groups & 3. Products
        expect(find.textContaining('2. Categories'), findsNothing);
        expect(find.textContaining('3. Subcategories'), findsNothing);
        expect(find.textContaining('2. Groups ('), findsOneWidget);
        expect(find.text('HARPIC PWR ORIGINAL'), findsWidgets);

        // Expand HARPIC PWR ORIGINAL & drag 200ML onto pinned Drop-to-New-Group zone -> "HRP SPECIAL MIX"
        await tester.tap(
          find.byKey(const ValueKey('hierarchy_group_header_HARPIC PWR ORIGINAL')),
        );
        await tester.pumpAndSettle();
        final dragSrc200 = find.byKey(
          const ValueKey(
            'hierarchy_product_drag_manas_reckitt_hrp_pwr_org_200ml_rs_46_cl48',
          ),
        );
        final dropNewGroup = find.byKey(
          const ValueKey('hierarchy_drop_new_group_zone'),
        );
        await tester.ensureVisible(dragSrc200);
        await tester.pumpAndSettle();
        final g1 = await tester.startGesture(tester.getCenter(dragSrc200));
        await tester.pump(const Duration(milliseconds: 120));
        await g1.moveTo(tester.getCenter(dropNewGroup));
        await tester.pump();
        await g1.up();
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byType(TextField).last,
          'HRP SPECIAL MIX',
        );
        await tester.tap(find.text('Create Group'));
        await tester.pumpAndSettle();

        // Collapse HARPIC PWR ORIGINAL so top groups sit together, then scroll to HRP SPECIAL MIX
        await tester.tap(
          find.byKey(const ValueKey('hierarchy_group_header_HARPIC PWR ORIGINAL')),
        );
        await tester.pumpAndSettle();
        final productsScrollable = find.descendant(
          of: find.byKey(const ValueKey('hierarchy_products_listview')),
          matching: find.byType(Scrollable),
        );
        final dropCustomGrp = find.byKey(
          const ValueKey('hierarchy_group_drop_HRP SPECIAL MIX'),
        );
        await tester.scrollUntilVisible(
          dropCustomGrp,
          -250,
          scrollable: productsScrollable,
        );
        await tester.pumpAndSettle();
        expect(dropCustomGrp, findsOneWidget);
        await tester.tap(
          find.byKey(const ValueKey('hierarchy_group_header_HARPIC BCL LEMON')),
        );
        await tester.pumpAndSettle();
        final dragSrcLemon = find.byKey(
          const ValueKey(
            'hierarchy_product_drag_manas_reckitt_hrp_bcl_lemon_250ml_rs_63_cl48',
          ),
        );
        expect(dragSrcLemon, findsOneWidget);
        final g2 = await tester.startGesture(tester.getCenter(dragSrcLemon));
        await tester.pump(const Duration(milliseconds: 120));
        await g2.moveTo(tester.getCenter(dropCustomGrp));
        await tester.pump();
        await g2.up();
        await tester.pumpAndSettle();

        // Rename group directly from Column 2 ("2. Groups") sidebar pencil icon -> "HARPIC B"
        final sidebarRenameBtn = find.byKey(
          const ValueKey('hierarchy_sidebar_rename_group_HRP SPECIAL MIX'),
        );
        expect(sidebarRenameBtn, findsOneWidget);
        await tester.tap(sidebarRenameBtn);
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField).last, 'HARPIC B');
        await tester.tap(find.text('Rename'));
        await tester.pumpAndSettle();
        expect(find.text('HARPIC B'), findsWidgets);

        // Verify exact custom group name ranks #1 on top for "hrp b", "har b", "hb", "hrpb", and "HARPIC B"
        final hrpBResults = OrderCatalogService.groupProductsForOrderBooking(
          OrderCatalogService.getProducts(
            firm: OrderCatalogService.manas,
            query: 'hrp b',
          ),
        );
        expect(hrpBResults.first.title, 'HARPIC B');
        expect(hrpBResults.first.skus.length, 2);

        for (final q in ['har b', 'hb', 'hrpb', 'HARPIC B']) {
          final res = OrderCatalogService.groupProductsForOrderBooking(
            OrderCatalogService.getProducts(
              firm: OrderCatalogService.manas,
              query: q,
            ),
          );
          expect(
            res.first.title,
            'HARPIC B',
            reason: 'Expected HARPIC B on top for query "$q"',
          );
        }

        // Verify OutletOrderBookingScreen shows "HARPIC B" prominently on top when typing "hrp b"
        tester.view.physicalSize = const Size(412, 915);
        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: auth),
              ChangeNotifierProvider.value(value: provider),
            ],
            child: MaterialApp(
              home: OutletOrderBookingScreen(
                shop: shop,
                selectedDate: DateTime(2026, 12, 16),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Manas'));
        await tester.pumpAndSettle();
        await tester.tap(find.byIcon(Icons.search_rounded).first);
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField).first, 'hrp b');
        await tester.pumpAndSettle();

        final topCardTitle = tester.widget<Text>(
          find.byKey(const ValueKey('order_card_title_0')),
        );
        expect(topCardTitle.data, 'HARPIC B');
        expect(find.text('Group • 2 Items'), findsOneWidget);

        // Dropdown shows lowest MRP SKU (Rs.46) with Rs.63 Lemon 250ml in its pack dropdown
        expect(find.textContaining('200ML'), findsWidgets);
        await tester.tap(find.textContaining('200ML').last);
        await tester.pumpAndSettle();
        expect(find.textContaining('LEMON 250ML'), findsWidgets);
      },
    );

    testWidgets(
      'ErpCatalogHierarchyPanel shows Purva Boroplus & T Soap 1-variant split SKUs grouped in 2. Groups with drag handles',
      (tester) async {
        OrderCatalogService.setCustomProducts(const []);
        addTearDown(() => OrderCatalogService.setCustomProducts(const []));

        SharedPreferences.setMockInitialValues({
          'forced_clean_transactions_v5': true,
        });
        final provider = CollectionProvider();
        await provider.initialize();
        addTearDown(provider.dispose);

        // Hide built-in multi-variant catalog products so Purva has ONLY the 1-variant split SKUs (like production)
        OrderCatalogService.setHiddenProductIds(
          OrderCatalogService.catalog
              .where((p) => p.firm == OrderCatalogService.purva)
              .map((p) => p.id),
        );
        addTearDown(() => OrderCatalogService.setHiddenProductIds(const []));

        CatalogProduct splitPurvaSku(
          String id,
          String company,
          String name,
          double mrp,
          int upc,
        ) => CatalogProduct(
          id: id,
          name: name,
          category: 'Care',
          subcategory: company,
          company: company,
          firm: OrderCatalogService.purva,
          packing: 'CL$upc',
          mrp: mrp,
          rate: mrp * 0.8,
          unitsPerCase: upc,
          variants: [
            ProductPackVariant(
              label: name,
              unitsPerCase: upc,
              rate: mrp * 0.8,
              mrp: mrp,
            ),
          ],
        );

        await provider.addCustomProduct(
          splitPurvaSku('p_bp1', 'Emami', 'BOROPLUS ANTISEPTIC RS 5 CL1080', 5, 1080),
        );
        await provider.addCustomProduct(
          splitPurvaSku('p_bp2', 'Emami', 'BOROPLUS 19G RS.42 CL480', 42, 480),
        );
        await provider.addCustomProduct(
          splitPurvaSku('p_bp3', 'Emami', 'BOROPLUS 40G RS.90 CL240', 90, 240),
        );
        await provider.addCustomProduct(
          splitPurvaSku('p_ws1', 'Wipro', 'T SOAP STR ORG 75gx4 Rs.110 CL30', 110, 30),
        );
        await provider.addCustomProduct(
          splitPurvaSku('p_ws2', 'Wipro', 'T SOAP ORG 44gx4 Rs.40 CL90 NEW GST', 40, 90),
        );
        await provider.addCustomProduct(
          splitPurvaSku('p_ws3', 'Wipro', 'T SOAP WHITE 42gx4 Rs40 CL90 New', 40, 90),
        );
        await provider.addCustomProduct(
          splitPurvaSku('p_ws4', 'Wipro', 'T SOAP WH 100gx4 HANDWASH OFFER Rs.150 CL36', 150, 36),
        );

        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final firmNotifier = ValueNotifier<String>(OrderCatalogService.purva);
        addTearDown(firmNotifier.dispose);

        await tester.pumpWidget(
          ChangeNotifierProvider<CollectionProvider>.value(
            value: provider,
            child: MaterialApp(
              home: Scaffold(
                body: ErpCatalogHierarchyPanel(firmNotifier: firmNotifier),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Emami -> 2. Groups (1) showing BOROPLUS ANTISEPTIC + drag handle visible
        await tester.tap(find.text('Emami'));
        await tester.pumpAndSettle();
        expect(find.text('2. Groups (1)'), findsOneWidget);
        expect(find.text('BOROPLUS ANTISEPTIC'), findsWidgets);
        expect(find.byIcon(Icons.drag_indicator_rounded), findsWidgets);
        expect(
          find.byKey(const ValueKey('hierarchy_move_product_p_bp1')),
          findsOneWidget,
        );

        // Wipro -> 2. Groups (2) showing T SOAP SANTOOR ORANGE & T SOAP SANTOOR WHITE
        await tester.tap(find.text('Wipro'));
        await tester.pumpAndSettle();
        expect(find.text('2. Groups (2)'), findsOneWidget);
        expect(find.text('T SOAP SANTOOR ORANGE'), findsWidgets);
        expect(find.text('T SOAP SANTOOR WHITE'), findsWidgets);
      },
    );

    testWidgets(
      'ErpCatalogHierarchyPanel shows Purva multi-variant Order Screen dropdown groups (Fena, Funfoods, Emami) with drag handles on ALL variant rows and supports dragging a variant into a new group',
      (tester) async {
        OrderCatalogService.setCustomProducts(const []);
        OrderCatalogService.setHiddenProductIds(const []);
        addTearDown(() {
          OrderCatalogService.setCustomProducts(const []);
          OrderCatalogService.setHiddenProductIds(const []);
        });

        SharedPreferences.setMockInitialValues({
          'forced_clean_transactions_v5': true,
        });
        final provider = CollectionProvider();
        await provider.initialize();
        addTearDown(provider.dispose);

        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final firmNotifier = ValueNotifier<String>(OrderCatalogService.purva);
        addTearDown(firmNotifier.dispose);

        await tester.pumpWidget(
          ChangeNotifierProvider<CollectionProvider>.value(
            value: provider,
            child: MaterialApp(
              home: Scaffold(
                body: ErpCatalogHierarchyPanel(firmNotifier: firmNotifier),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Fena (Purva) -> 4 multi-variant Order Screen dropdown groups appear in 2. Groups
        await tester.tap(find.text('Fena'));
        await tester.pumpAndSettle();
        expect(find.text('2. Groups (4)'), findsOneWidget);
        expect(find.text('Fena Detergent Powder'), findsWidgets);
        expect(find.text('Fena Detergent Soap'), findsWidgets);
        expect(find.text('Nip Dishwash Bar'), findsWidgets);

        // Multi-variant Fena Detergent Soap variant 0 HAS BOTH drag handle & Move button
        final soapVar0Drag = find.byKey(
          const ValueKey(
            'hierarchy_product_drag_purva_fena_detergents_wash_fena_detergent_soap__0',
          ),
        );
        final soapVar0Move = find.byKey(
          const ValueKey(
            'hierarchy_move_product_purva_fena_detergents_wash_fena_detergent_soap__0',
          ),
        );
        await tester.scrollUntilVisible(
          soapVar0Drag,
          -200,
          scrollable: find.descendant(
            of: find.byKey(const ValueKey('hierarchy_products_listview')),
            matching: find.byType(Scrollable),
          ),
        );
        await tester.pumpAndSettle();
        expect(soapVar0Drag, findsOneWidget);
        expect(soapVar0Move, findsOneWidget);

        // Drag multi-variant Fena Soap variant 0 directly onto Drop-to-New-Group zone
        final dropNewGroup = find.byKey(
          const ValueKey('hierarchy_drop_new_group_zone'),
        );
        final g = await tester.startGesture(tester.getCenter(soapVar0Drag));
        await tester.pump(const Duration(milliseconds: 120));
        await g.moveTo(tester.getCenter(dropNewGroup));
        await tester.pump();
        await g.up();
        await tester.pumpAndSettle();

        await tester.enterText(find.byType(TextField).last, 'FENA MINI SOAP');
        await tester.tap(find.text('Create Group'));
        await tester.pumpAndSettle();

        // FENA MINI SOAP is created in 2. Groups (now 5 groups) while Fena Detergent Soap keeps remaining variants
        expect(find.text('2. Groups (5)'), findsOneWidget);
        expect(find.text('FENA MINI SOAP'), findsWidgets);
        final updatedFenaSoap = OrderCatalogService.findProductById(
          'purva_fena_detergents_wash_fena_detergent_soap',
        )!;
        expect(updatedFenaSoap.variants.length, equals(3));

        // Funfoods & Emami also expose their Order Screen dropdown groups (never 0!)
        await tester.tap(find.text('Funfoods'));
        await tester.pumpAndSettle();
        expect(find.text('2. Groups (11)'), findsOneWidget);
        expect(find.text('FunFoods Peanut Butter Crunchy'), findsWidgets);

        await tester.tap(find.text('Emami'));
        await tester.pumpAndSettle();
        expect(find.text('2. Groups (15)'), findsOneWidget);
        expect(find.text('Dermicool Regular Prickly Heat Powder'), findsWidgets);
      },
    );

    testWidgets(
      'In-group ranking via drag-and-drop and Set Rank dialog updates Order Screen dropdown order and cross-group sidebar drop works smoothly',
      (tester) async {
        OrderCatalogService.setCustomProducts(const []);
        OrderCatalogService.setHiddenProductIds(const []);
        addTearDown(() {
          OrderCatalogService.setCustomProducts(const []);
          OrderCatalogService.setHiddenProductIds(const []);
        });

        CatalogProduct wiproSku(String id, String name, double mrp, String grp) =>
            CatalogProduct(
              id: id,
              name: name,
              category: 'Personal Care',
              subcategory: 'Soap',
              company: 'Wipro',
              firm: OrderCatalogService.purva,
              mrp: mrp,
              rate: mrp * 0.8,
              unitsPerCase: 24,
              stock: 50,
              orderGroup: grp,
            );

        final s1 = wiproSku('w_s1', 'T SOAP STR ORG 23g MRP 5', 5, 'Santoor Orange');
        final s2 = wiproSku('w_s2', 'T SOAP ORG 68G RS.20', 20, 'Santoor Orange');
        final s3 = wiproSku('w_s3', 'T SOAP ORG 100G RS.38', 38, 'Santoor Orange');
        final w1 = wiproSku('w_w1', 'SANTOOR WHITE 100G RS.35', 35, 'Santoor White');

        SharedPreferences.setMockInitialValues({
          'forced_clean_transactions_v5': true,
          'app_custom_products_v1': [s1, s2, s3, w1]
              .map((p) => jsonEncode(p.toJson()))
              .toList(),
        });
        final provider = CollectionProvider();
        await provider.initialize();
        addTearDown(provider.dispose);

        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final firmNotifier = ValueNotifier<String>(OrderCatalogService.purva);
        addTearDown(firmNotifier.dispose);

        await tester.pumpWidget(
          ChangeNotifierProvider<CollectionProvider>.value(
            value: provider,
            child: MaterialApp(
              home: Scaffold(
                body: ErpCatalogHierarchyPanel(firmNotifier: firmNotifier),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Wipro').first);
        await tester.pumpAndSettle();

        // Filter to Santoor Orange so all 3 rank rows are clearly visible
        await tester.tap(
          find.byKey(const ValueKey('hierarchy_sidebar_group_SANTOOR ORANGE')),
        );
        await tester.pumpAndSettle();

        // Initially sorted MRP-wise: s1 (#1), s2 (#2), s3 (#3)
        expect(find.byKey(const ValueKey('hierarchy_rank_badge_w_s1')), findsOneWidget);
        expect(find.byKey(const ValueKey('hierarchy_rank_badge_w_s3')), findsOneWidget);

        // 1) Drag s3 (Rank #3) directly onto Rank #1 row (s1) to make s3 #1!
        final dragS3 = find.byKey(const ValueKey('hierarchy_grip_w_s3_'));
        final dropRank1 = find.byKey(const ValueKey('hierarchy_rank_drop_w_s1'));
        final targetSizeBeforeDrag = tester.getSize(dropRank1);
        final g1 = await tester.startGesture(tester.getCenter(dragS3));
        await tester.pump(const Duration(milliseconds: 120));
        await g1.moveTo(tester.getCenter(dropRank1));
        await tester.pump();
        expect(tester.getSize(dropRank1), targetSizeBeforeDrag,
            reason: 'Hover must not move the rows while choosing a drop position');
        await g1.up();
        await tester.pumpAndSettle();

        final afterDragGroups = OrderCatalogService.groupProductsForOrderBooking([
          OrderCatalogService.findProductById('w_s1')!,
          OrderCatalogService.findProductById('w_s2')!,
          OrderCatalogService.findProductById('w_s3')!,
        ]);
        expect(
          afterDragGroups.first.skus.map((e) => e.id).toList(),
          equals(['w_s3', 'w_s1', 'w_s2']),
        );

        // 2) Click Rank badge on w_s2 (#3) -> tap "Top (#1)" -> moves straight to #1!
        await tester.tap(find.byKey(const ValueKey('hierarchy_rank_badge_w_s2')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Top (#1)'));
        await tester.pumpAndSettle();

        final afterDialogGroups = OrderCatalogService.groupProductsForOrderBooking([
          OrderCatalogService.findProductById('w_s1')!,
          OrderCatalogService.findProductById('w_s2')!,
          OrderCatalogService.findProductById('w_s3')!,
        ]);
        expect(
          afterDialogGroups.first.skus.map((e) => e.id).toList(),
          equals(['w_s2', 'w_s3', 'w_s1']),
        );

        // 3) Drag w_s1 directly onto sidebar group "SANTOOR WHITE" -> moves groups immediately
        final dragS1 = find.byKey(const ValueKey('hierarchy_product_drag_w_s1'));
        final sidebarWhite = find.byKey(
          const ValueKey('hierarchy_sidebar_group_drop_SANTOOR WHITE'),
        );
        final g2 = await tester.startGesture(tester.getCenter(dragS1));
        await tester.pump(const Duration(milliseconds: 120));
        await g2.moveTo(tester.getCenter(sidebarWhite));
        await tester.pump();
        await g2.up();
        await tester.pumpAndSettle();

        expect(
          OrderCatalogService.effectiveOrderGroupTitle(
            OrderCatalogService.findProductById('w_s1')!,
          ),
          equals('Santoor White'),
        );

        // Switch Column 2 back to "All Groups" so both Santoor Orange and
        // Santoor White cards appear in the right pane for direct card-to-card drag.
        await tester.tap(find.textContaining('All Groups').first);
        await tester.pumpAndSettle();

        // 4) Drag w_s1 directly into another group card in the right pane -> moves groups cleanly
        final dragS1InWhite = find.byKey(
          const ValueKey('hierarchy_product_drag_w_s1'),
        );
        final dropBackOrange = find.byKey(
          const ValueKey('hierarchy_group_drop_SANTOOR ORANGE'),
        );
        final g3 = await tester.startGesture(tester.getCenter(dragS1InWhite));
        await tester.pump(const Duration(milliseconds: 120));
        await g3.moveTo(tester.getCenter(dropBackOrange));
        await tester.pump();
        await g3.up();
        await tester.pumpAndSettle();

        expect(
          OrderCatalogService.effectiveOrderGroupTitle(
            OrderCatalogService.findProductById('w_s1')!,
          ),
          equals('Santoor Orange'),
        );
      },
    );
  });
}
