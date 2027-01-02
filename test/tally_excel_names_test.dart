import 'package:daily_collection_app/data/tally_company_wise_names_data.dart';
import 'package:daily_collection_app/models/erp_billing_models.dart';
import 'package:daily_collection_app/models/order_model.dart';
import 'package:daily_collection_app/services/order_catalog_service.dart';
import 'package:daily_collection_app/services/tally_integration_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xml/xml.dart';

void main() {
  setUp(() {
    OrderCatalogService.setCustomProducts([]);
    OrderCatalogService.setHiddenProductIds([]);
  });

  test(
    'all supplied Excel names remain verbatim despite internal pack labels',
    () {
      expect(tallyCompanyWiseMasterNames['Purva Enterprises'], hasLength(359));
      expect(tallyCompanyWiseMasterNames['Manas Sales'], hasLength(470));
      for (final names in tallyCompanyWiseMasterNames.values) {
        for (final name in names) {
          final item = ErpBillLineItem(
            productId: 'imported-sku',
            productName: name,
            variantLabel: '₹10 • Internal pack description',
            unitsPerCase: 72,
            mrp: 10,
          );
          expect(item.tallyBillDisplayName, name, reason: name);
        }
      }
    },
  );

  test('the five failed bill names resolve to the supplied Tally names', () {
    final examples = <(String, String, String?, String)>[
      (
        'purva_fena_detergents_wash_fena_detergent_soap',
        'Fena Detergent Soap (₹10 • 210 g (12.60 kg))',
        '₹10 • 210 g (12.60 kg)',
        'FENA SOAP 210GM (12.60kg) RS.10 CL60',
      ),
      (
        'purva_fena_detergents_wash_fena_detergent_powder',
        'Fena Detergent Powder (₹90 • 1 kg (25 kg))',
        '₹90 • 1 kg (25 kg)',
        'FENA POWDER 1KG (25KG) Rs.90 CL25',
      ),
      (
        'purva_wipro_cleaners_fabric_care_giffy_dishwash_gel',
        'Giffy Dishwash Gel (₹15 • YELLOW New)',
        '₹15 • YELLOW New',
        'GIFFY D.WASH YELLOW RS.15 CL36 New',
      ),
      (
        'purva_funfood_brownies_waffles_custard_kuppies_supreme_brownie',
        'Kuppies Supreme Brownie (₹10 • DARK CHOCO 30 g New)',
        '₹10 • DARK CHOCO 30 g New',
        'SUPREME BROWNIE DARK CHOCO 30G Rs.10 CL72 NEW',
      ),
      (
        'cust-1797665359160',
        'T SOAP ORG 44gx4 Rs.40 CL90 NEW GST',
        null,
        'T SOAP ORG 44GX4 RS.40 CL90 GST 44GX4 GST New',
      ),
    ];
    final items = <ErpBillLineItem>[];
    for (final (id, name, label, expected) in examples) {
      final item = ErpBillLineItem(
        productId: id,
        productName: name,
        variantLabel: label,
        packing: label ?? '',
        units: 6,
        unitsPerCase: 60,
        rate: 7.49,
        discountPercent: 5,
        gstPercent: 18,
      );
      final before = item.toJson();
      expect(item.tallyBillDisplayName, expected);
      expect(item.toJson(), before);
      items.add(item);
    }
    final bill = SalesBillModel(
      id: 'name-only-check',
      pendingBillId: 'pending-name-only-check',
      billNumber: 'TEST',
      firm: 'Purva Enterprises',
      routeId: 'route',
      routeName: 'Route',
      shopId: 'shop',
      shopName: 'Shop',
      billDate: DateTime(2026, 12, 26),
      items: items,
      subtotal: items.fold(0, (sum, item) => sum + item.taxableAmount),
      totalGst: items.fold(0, (sum, item) => sum + item.gstAmount),
      grandTotal: items.fold(0, (sum, item) => sum + item.lineTotal),
    );
    final before = bill.toJson();
    final xml = XmlDocument.parse(
      TallyIntegrationService.generateSalesBillsXml(
        bills: [bill],
        companyName: bill.firm,
      ),
    );
    expect(
      xml.findAllElements('STOCKITEMNAME').map((e) => e.innerText),
      examples.map((e) => e.$4),
    );
    expect(bill.toJson(), before);
    expect(
      xml.findAllElements('ACTUALQTY').map((e) => e.innerText),
      everyElement('6 Pcs'),
    );
  });

  test('Manas Excel names do not change current prices, stock or schemes', () {
    final original =
        OrderCatalogService.findProductById(
          'manas_dabur_dabur_red_paste_100g_rs_75_cl72',
        )!.copyWith(
          name: 'DABUR RED PASTE 100G Rs.78 CL72 New',
          customNameLock: true,
          mrp: 78,
          rate: 66.5,
          stock: 137,
          scheme: '11+1',
        );
    OrderCatalogService.setCustomProducts([original]);
    final before = original.toJson();
    expect(original.tallyDisplayName(), 'DABUR RED PASTE 100G Rs.75 CL72');
    expect(original.toJson(), before);
    expect(
      exactCompanyWiseTallyName('ODOMOS UNIVERSAL REFILL 45ML Rs.85 CL100'),
      'ODOMOS UNIVERSAL REFILL 45ML Rs.80 CL100',
    );
    expect(
      exactCompanyWiseTallyName(
        'DETTOL DISINFECTANT LIQUID COOL550ML Rs.313.39 CL30',
      ),
      'DETTOL DISINFECTANT LIQUID COOL550ML Rs.256.88 CL30',
    );
  });

  test(
    'a real custom rename is preserved and unknown packs are not guessed',
    () {
      const item = ErpBillLineItem(
        productId: 'purva_fena_detergents_wash_fena_detergent_soap',
        productName: 'MY SPECIAL SOAP',
      );
      expect(item.tallyBillDisplayName, 'MY SPECIAL SOAP');
      expect(
        exactCompanyWiseTallyName(
          'FUNFOODS CHOCOLATE MILK SPREAD 450G Rs.259 CL24',
        ),
        isNull,
      );
      expect(exactCompanyWiseTallyName('7 OILS IN 1 50ML Rs.35 CL72'), isNull);
    },
  );

  test(
    'a legacy suffix can use the saved packing after variant was resolved',
    () {
      const item = ErpBillLineItem(
        productId: 'purva_fena_dishwash_nip_dishwash_bar',
        productName: 'Nip Dishwash Bar (₹30 • 100x4 GREEN)',
        variantLabel: '₹30 • 100x4 GREEN New',
        packing: '₹30 • 100x4 GREEN',
      );
      expect(item.tallyBillDisplayName, 'NIP 100x4 Rs.30 GREEN CL24 New');
    },
  );

  test('free stock uses the same Tally item name and keeps zero amount', () {
    const item = ErpBillLineItem(
      productId: 'manas_dabur_gulabari_60ml_rs_30_cl96',
      productName: 'GULABARI 60ML Rs.32 CL96',
      units: 1,
      rate: 0,
      isSchemeFree: true,
    );
    final bill = SalesBillModel(
      id: 'free-name-test',
      pendingBillId: 'pending-free-name-test',
      billNumber: 'FREE-TEST',
      firm: 'Manas Sales',
      routeId: 'r',
      routeName: 'Route',
      shopId: 's',
      shopName: 'Shop',
      billDate: DateTime(2026, 12, 26),
      items: [item],
      subtotal: 0,
      totalGst: 0,
      grandTotal: 0,
    );
    final xml = XmlDocument.parse(
      TallyIntegrationService.generateSalesBillsXml(
        bills: [bill],
        companyName: bill.firm,
      ),
    );
    final entry = xml.findAllElements('ALLINVENTORYENTRIES.LIST').single;
    expect(
      entry.findElements('STOCKITEMNAME').single.innerText,
      item.tallyBillDisplayName,
    );
    expect(
      entry.findElements('AMOUNT').single.innerText,
      '0.00',
    );
    expect(item.tallyBillDisplayNameWithBatch, endsWith('(FREE)'));
  });

  test(
    'built-in families reduced to one live variant still print exact pack names on bills',
    () {
      final baseHandWash = OrderCatalogService.findProductById(
        'purva_wipro_hand_wash_santoor_hand_wash',
      )!;
      final baseGiffy = OrderCatalogService.findProductById(
        'purva_wipro_cleaners_fabric_care_giffy_dishwash_gel',
      )!;
      const flatSplitSoftouch = CatalogProduct(
        id: 'cust-1797665029593',
        name: 'SOFTOUCH PINK FABCON 200+200ML RS.105 CL20',
        category: 'Home Care',
        company: 'Wipro',
        firm: 'Purva Enterprises',
        packing: '₹105 • Pink FABCON 200+200 ml',
        mrp: 105,
        rate: 82.39,
        unitsPerCase: 20,
      );
      OrderCatalogService.setCustomProducts([
        baseHandWash.copyWith(
          variants: [baseHandWash.variants.first],
        ),
        baseGiffy.copyWith(
          variants: [
            baseGiffy.variants.last,
          ],
        ),
        flatSplitSoftouch,
      ]);

      final cases = <(String, String, String?, String)>[
        (
          baseHandWash.id,
          'Santoor Hand Wash (₹105 • CLASSIC 200 ml+200 ml)',
          '₹105 • CLASSIC 200 ml+200 ml',
          'H.WASH CLASSIC 200ml+200ml Rs.105 CL24',
        ),
        (
          baseHandWash.id,
          'Santoor Hand Wash (₹105 • MILD 200 ml+200 ml)',
          '₹105 • MILD 200 ml+200 ml',
          'H.WASH MILD 200ml+200ml Rs.105 CL24',
        ),
        (
          baseHandWash.id,
          'Santoor Hand Wash (₹80 • CLASSIC 180+180 ml)',
          '₹80 • CLASSIC 180+180 ml',
          'H.WASH CLASSIC 180+180ml Rs.80 CL24',
        ),
        (
          baseHandWash.id,
          'Santoor Hand Wash',
          '₹105 • CLASSIC 200 ml+200 ml',
          'H.WASH CLASSIC 200ml+200ml Rs.105 CL24',
        ),
        (
          baseGiffy.id,
          'Giffy Dishwash Gel (₹15 • YELLOW New)',
          '₹15 • YELLOW New',
          'GIFFY D.WASH YELLOW RS.15 CL36 New',
        ),
        (
          flatSplitSoftouch.id,
          flatSplitSoftouch.name,
          null,
          flatSplitSoftouch.name,
        ),
      ];

      for (final (pid, name, variantLabel, expected) in cases) {
        final item = ErpBillLineItem(
          productId: pid,
          productName: name,
          variantLabel: variantLabel,
          packing: variantLabel ?? flatSplitSoftouch.packing,
          units: 1,
          rate: 80.89,
        );
        expect(item.tallyBillDisplayName, expected, reason: '$name / $variantLabel');
      }
    },
  );
}
