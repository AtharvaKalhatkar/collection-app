import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:daily_collection_app/data/dabur_catalog_data.dart';
import 'package:daily_collection_app/data/manas_catalog_data.dart';
import 'package:daily_collection_app/data/purva_catalog_data.dart';
import 'package:daily_collection_app/models/collection_model.dart';
import 'package:daily_collection_app/models/order_model.dart';
import 'package:daily_collection_app/services/order_catalog_service.dart';
import 'package:daily_collection_app/services/supabase_service.dart';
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
  });
}
