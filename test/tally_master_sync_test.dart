import 'dart:async';

import 'package:daily_collection_app/models/erp_billing_models.dart';
import 'package:daily_collection_app/models/order_model.dart';
import 'package:daily_collection_app/services/tally_integration_service.dart';
import 'package:daily_collection_app/services/tally_ledger_mapping_service.dart';
import 'package:daily_collection_app/services/tally_master_sync_service.dart';
import 'package:daily_collection_app/widgets/tally_master_review_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xml/xml.dart';

const firm = 'Purva Enterprises';
const company = 'PURVA ENTERPRISES';
const success =
    '<RESPONSE><CREATED>1</CREATED><ALTERED>0</ALTERED><ERRORS>0</ERRORS><IGNORED>0</IGNORED></RESPONSE>';
SalesBillModel bill({
  String business = firm,
  String id = 'one',
  String unit = 'Pcs',
}) => SalesBillModel(
  id: id,
  billNumber: 'P-$id',
  firm: business,
  routeId: 'r',
  routeName: 'Chakan',
  shopId: 'shop',
  shopName: 'New & Sons',
  shopAddress: 'Road <1>',
  shopMobile: '9999999999',
  billDate: DateTime(2026, 12, 29),
  items: [
    ErpBillLineItem(
      productId: 'item',
      productName: 'New Soap',
      company: 'Brand',
      unit: unit,
      units: 2,
      rate: 100,
      mrp: 120,
      gstPercent: 18,
      hsnCode: '3401',
      unitsPerCase: 24,
    ),
  ],
  subtotal: 200,
  totalGst: 36,
  grandTotal: 236,
  pendingBillId: 'p',
);

class MasterTally {
  final entries = <String, List<String>>{
    'Ledger': ['<LEDGER NAME="Cash"><PARENT>Cash-in-Hand</PARENT></LEDGER>'],
    'StockItem': [],
    'StockGroup': [],
    'Unit': [],
    'Voucher': [],
  };
  final writes = <String>[];
  String? reject, loseResponse, invisible, malformed;
  Future<String> call(String body, bool readOnly) async {
    final doc = TallyMasterSyncService.document(body);
    if (readOnly) {
      final types = doc
          .findAllElements('TYPE')
          .map((e) => e.innerText)
          .toList();
      if (types.contains('Company')) {
        return '<ENVELOPE><COLLECTION><COMPANY NAME="$company"/></COLLECTION></ENVELOPE>';
      }
      expect(doc.findAllElements('SVCURRENTCOMPANY').single.innerText, company);
      final type = entries.keys.firstWhere(types.contains);
      if (type == malformed) return '<RESPONSE>unavailable</RESPONSE>';
      return '<ENVELOPE><COLLECTION>${entries[type]!.join()}</COLLECTION></ENVELOPE>';
    }
    expect(doc.findAllElements('SVCURRENTCOMPANY').single.innerText, company);
    final master = doc
        .findAllElements('TALLYMESSAGE')
        .single
        .childElements
        .single;
    final type = entries.keys.firstWhere(
      (t) => t.toUpperCase() == master.name.local,
    );
    writes.add(body);
    if (type == reject) {
      return '<RESPONSE><CREATED>0</CREATED><ERRORS>1</ERRORS><LINEERROR>Invalid $type details</LINEERROR></RESPONSE>';
    }
    if (type != invisible) entries[type]!.add(master.toXmlString());
    if (type == loseResponse) throw TimeoutException('Connection lost');
    return success;
  }
}

Future<TallyMasterPlan> prepare(
  MasterTally fake, {
  List<SalesBillModel>? bills,
  List<CatalogProduct> products = const [],
}) async {
  final service = TallyMasterSyncService(transport: fake.call);
  final plan = await service.plan(
    bills: bills ?? [bill()],
    firm: firm,
    company: company,
    snapshot: await service.load(company),
    products: products,
  );
  for (final p in plan.parties) {
    p.draft.state = 'Maharashtra';
    p.reviewed = true;
  }
  for (final p in plan.items) {
    p.reviewed = true;
  }
  return plan;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test(
    'creates dependencies then masters, verifies and sends mapped bill once',
    () async {
      final fake = MasterTally();
      final service = TallyMasterSyncService(transport: fake.call);
      final plan = await prepare(fake);
      plan.items.single.draft.name = 'Tally Soap & Bar';
      plan.items.single.draft.alternateUnit = 'Case';
      plan.items.single.draft.conversion = 24;
      await service.createAndVerify(plan);
      final tags = fake.writes
          .map(
            (s) => TallyMasterSyncService.document(s)
                .findAllElements('TALLYMESSAGE')
                .single
                .childElements
                .single
                .name
                .local,
          )
          .toList();
      expect(tags, ['LEDGER', 'UNIT', 'UNIT', 'STOCKGROUP', 'STOCKITEM']);
      final all = fake.writes.join();
      expect(all, isNot(contains('OPENINGBALANCE')));
      expect(all, isNot(contains('OPENINGVALUE')));
      expect(all, isNot(contains('ACTION="Alter"')));
      expect(all, contains('<ISBILLWISEON>Yes</ISBILLWISEON>'));
      expect(all, contains('<HSNCODE>3401</HSNCODE>'));
      expect(all, contains('<GSTRATE>18.0</GSTRATE>'));
      expect(all, contains('<CONVERSION>24.0</CONVERSION>'));
      expect(all, contains('<MRPRATE>120.00</MRPRATE>'));
      final results = await TallyLedgerMappingService(transport: fake.call)
          .sendReviewed(
            bills: [bill()],
            firm: firm,
            company: company,
            ledgerByBill: plan.ledgerByBill,
            stockNameOverrides: plan.stockNames,
          );
      expect(results.single.status, 'sent');
      final sent = TallyMasterSyncService.document(fake.writes.last);
      expect(
        sent.findAllElements('STOCKITEMNAME').single.innerText,
        'Tally Soap & Bar',
      );
      expect(
        sent.findAllElements('PARTYLEDGERNAME').single.innerText,
        'New & Sons',
      );
      expect(sent.findAllElements('ACTUALQTY').single.innerText, '2 Pcs');
      final again = await service.plan(
        bills: [bill()],
        firm: firm,
        company: company,
        snapshot: await service.load(company),
        ledgerByBill: plan.ledgerByBill,
      );
      expect(again.missingCount, 0);
      await service.createAndVerify(again);
      expect(fake.writes.length, 6);
      final duplicate = await TallyLedgerMappingService(transport: fake.call)
          .sendReviewed(
            bills: [bill()],
            firm: firm,
            company: company,
            ledgerByBill: plan.ledgerByBill,
            stockNameOverrides: plan.stockNames,
          );
      expect(duplicate.single.status, 'existing');
      expect(fake.writes.length, 6);
    },
  );

  test('fresh company check fails closed without writing', () async {
    final fake = MasterTally();
    final service = TallyMasterSyncService(transport: fake.call);
    await expectLater(service.load('MANAS SALES'), throwsStateError);
    expect(fake.writes, isEmpty);
    fake.malformed = 'StockItem';
    await expectLater(service.load(company), throwsStateError);
    expect(fake.writes, isEmpty);
  });

  test('requires review and missing tax details before ANY write', () async {
    final fake = MasterTally();
    final service = TallyMasterSyncService(transport: fake.call);
    final plan = await prepare(fake);
    plan.items.single.reviewed = false;
    await expectLater(service.createAndVerify(plan), throwsStateError);
    expect(fake.writes, isEmpty);
    plan.items.single.reviewed = true;
    plan.items.single.draft.hsn = '';
    await expectLater(service.createAndVerify(plan), throwsStateError);
    expect(fake.writes, isEmpty);
    expect(
      TallyNewLedger(
        name: 'A',
        registration: 'Regular',
        state: 'Maharashtra',
      ).errors.join(),
      contains('GSTIN'),
    );
  });

  test(
    'master rejection identifies exact master and stops before bill',
    () async {
      final fake = MasterTally()..reject = 'StockItem';
      final plan = await prepare(fake);
      await expectLater(
        TallyMasterSyncService(transport: fake.call).createAndVerify(plan),
        throwsA(
          predicate(
            (e) =>
                '$e'.contains('Invalid StockItem details') &&
                '$e'.contains('No bills sent'),
          ),
        ),
      );
      expect(fake.entries['Voucher'], isEmpty);
      expect(fake.entries['StockItem'], isEmpty);
    },
  );

  test(
    'lost response is not retried blindly; reload discovers created master',
    () async {
      final fake = MasterTally()..loseResponse = 'StockItem';
      final service = TallyMasterSyncService(transport: fake.call);
      final plan = await prepare(fake);
      await expectLater(service.createAndVerify(plan), throwsStateError);
      expect(fake.entries['StockItem'], hasLength(1));
      final writes = fake.writes.length;
      fake.loseResponse = null;
      final reloaded = await prepare(fake);
      expect(reloaded.missingCount, 0);
      await service.createAndVerify(reloaded);
      expect(fake.writes.length, writes);
    },
  );

  test('false import success is rejected by read-back', () async {
    final fake = MasterTally()..invisible = 'Ledger';
    final plan = await prepare(fake);
    await expectLater(
      TallyMasterSyncService(transport: fake.call).createAndVerify(plan),
      throwsA(predicate((e) => '$e'.contains('read-back'))),
    );
    expect(fake.writes, hasLength(1));
  });

  test(
    'creation never overwrites a master that appeared after review',
    () async {
      final fake = MasterTally();
      final plan = await prepare(fake);
      fake.entries['Ledger']!.add('<LEDGER NAME="New &amp; Sons"/>');
      await expectLater(
        TallyMasterSyncService(transport: fake.call).createAndVerify(plan),
        throwsA(predicate((e) => '$e'.contains('already exists'))),
      );
      expect(fake.writes, isEmpty);
    },
  );

  test('unit mismatch blocks creation under an existing stock name', () async {
    final fake = MasterTally();
    final name = TallyIntegrationService.xmlEscape(
      bill().items.single.tallyBillDisplayName,
    );
    fake.entries['StockItem']!.add(
      '<STOCKITEM NAME="$name"><BASEUNITS>Kg</BASEUNITS></STOCKITEM>',
    );
    final plan = await prepare(fake);
    expect(plan.items.single.selected, isNull);
    await expectLater(
      TallyMasterSyncService(transport: fake.call).createAndVerify(plan),
      throwsStateError,
    );
    expect(fake.writes, isEmpty);
  });

  test('existing item matches Tally PCS and ERP Pcs units case-insensitively', () {
    const item = TallyStockMaster('B WASH SANDAL 125ML Rs.50 CL96', 'PCS', '');
    expect(item.acceptsUnit('Pcs'), isTrue);
    expect(item.acceptsUnit(' pcs '), isTrue);
  });

  test(
    'existing item mapping persists only within firm and Tally company',
    () async {
      final fake = MasterTally();
      fake.entries['StockItem']!.add(
        '<STOCKITEM NAME="Existing Soap"><BASEUNITS>Pcs</BASEUNITS></STOCKITEM>',
      );
      final service = TallyMasterSyncService(transport: fake.call);
      final plan = await prepare(fake);
      plan.items.single.selected = 'Existing Soap';
      await service.saveItemMappings(plan);
      final snap = await service.load(company);
      expect(
        (await service.plan(
          bills: [bill()],
          firm: firm,
          company: company,
          snapshot: snap,
        )).items.single.selected,
        'Existing Soap',
      );
      expect(
        (await service.plan(
          bills: [bill(business: 'Manas Sales')],
          firm: 'Manas Sales',
          company: company,
          snapshot: snap,
        )).items.single.selected,
        isNull,
      );
      expect(
        (await service.plan(
          bills: [bill()],
          firm: firm,
          company: 'Other',
          snapshot: snap,
        )).items.single.selected,
        isNull,
      );
    },
  );

  test('cannot create cross-firm masters from mixed selected bills', () async {
    final fake = MasterTally();
    await expectLater(
      prepare(
        fake,
        bills: [
          bill(),
          bill(business: 'Manas Sales', id: 'two'),
        ],
      ),
      throwsStateError,
    );
    expect(fake.writes, isEmpty);
  });

  test(
    'zero price free lines do not overwrite catalog standard price',
    () async {
      final fake = MasterTally();
      final b = bill();
      final plan = await prepare(
        fake,
        bills: [
          b.copyWith(
            items: [
              b.items.single.copyWith(
                rate: 0,
                gstPercent: 0,
                isSchemeFree: true,
              ),
            ],
          ),
        ],
        products: [
          const CatalogProduct(
            id: 'item',
            name: 'Soap',
            category: 'Soap',
            company: 'Brand',
            rate: 100,
            purchaseRate: 80,
            mrp: 120,
            gstPercent: 18,
            hsnCode: '3401',
            stock: 999,
          ),
        ],
      );
      expect(plan.items.single.draft.saleRate, 100);
      expect(plan.items.single.draft.gst, 18);
      expect(plan.items.single.draft.purchaseRate, 80);
      final xml = TallyMasterSyncService.envelope(
        company,
        TallyMasterSyncService.missingMasters(
          plan,
          plan.snapshot,
        ).map((m) => m.xml).toList(),
      );
      expect(
        TallyMasterSyncService.document(
          xml,
        ).findAllElements('STOCKITEM').single.toXmlString(),
        isNot(contains('999')),
      );
      expect(
        TallyMasterSyncService.document(xml).findAllElements('STOCKITEM'),
        hasLength(1),
      );
    },
  );

  test(
    'duplicate item lines create one master and dependencies only once',
    () async {
      final fake = MasterTally();
      final b = bill();
      final plan = await prepare(
        fake,
        bills: [
          b.copyWith(
            items: [
              b.items.single,
              b.items.single.copyWith(isSchemeFree: true, rate: 0),
            ],
          ),
        ],
      );
      expect(plan.items, hasLength(1));
      await TallyMasterSyncService(transport: fake.call).createAndVerify(plan);
      expect(fake.entries['StockItem'], hasLength(1));
      expect(fake.entries['Unit'], hasLength(1));
    },
  );

  test('new names are escaped and do not change ERP item names', () {
    final b = bill();
    final original = b.items.single.tallyBillDisplayName;
    final xml = TallyIntegrationService.generateSalesBillsXml(
      bills: [b],
      companyName: company,
      stockNameOverrides: {original: 'Soap <A> & "B"'},
      partyNameOverridesByBillId: {b.id: 'Shop & A'},
    );
    final doc = XmlDocument.parse(xml);
    expect(
      doc.findAllElements('STOCKITEMNAME').single.innerText,
      'Soap <A> & "B"',
    );
    expect(b.items.single.tallyBillDisplayName, original);
  });

  for (final width in [390.0, 1200.0]) {
    testWidgets('master review is usable at width $width', (tester) async {
      tester.view.physicalSize = Size(width, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final fake = MasterTally();
      final plan = await prepare(fake);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TallyMasterReviewDialog(
              plan: plan,
              service: TallyMasterSyncService(transport: fake.call),
              live: true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Create missing masters & continue'), findsOneWidget);
      await tester.tap(find.text('Review new master').first);
      await tester.pumpAndSettle();
      expect(find.text('New customer ledger'), findsOneWidget);
      expect(find.text('State — exact Tally state name'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('Cancel').last);
      await tester.pumpAndSettle();
      expect(fake.writes, isEmpty);
      expect(tester.takeException(), isNull);
    });
  }
}
