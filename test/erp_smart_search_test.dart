import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:daily_collection_app/utils/marathi_search_helper.dart';
import 'package:daily_collection_app/services/order_catalog_service.dart';
import 'package:daily_collection_app/widgets/tally_voucher_widgets.dart';

void main() {
  setUp(() => MarathiSearchHelper.setExplicitDisplayNames({}));
  tearDown(() => MarathiSearchHelper.setExplicitDisplayNames({}));

  test('words can be reordered and matched across outlet, route and bill', () {
    final query = MarathiSearchHelper.prepareQuery('2612 ganesh chakan');
    expect(
      query.matchesFields(['श्री गणेश किराणा', 'चाकण', 'PE-2612-025']),
      isTrue,
    );
    expect(
      query.matchesFields(['श्री गणेश किराणा', 'आळंदी', 'PE-2612-025']),
      isFalse,
    );
    expect(
      MarathiSearchHelper.matches('Om Sai Super Market', 'market sai'),
      isTrue,
    );
    expect(
      MarathiSearchHelper.matches('Om Sai Super Market', 'sup sai'),
      isTrue,
    );
  });

  test(
    'bill separators, whitespace, case and native digits are normalized',
    () {
      for (final q in ['pe2612025', 'PE / 2612 / 025', ' pe  २६१२ ०२५ ']) {
        expect(
          MarathiSearchHelper.matches('PE-2612-025', q),
          isTrue,
          reason: q,
        );
      }
      expect(MarathiSearchHelper.matches('PE-2612-025', 'PE2612026'), isFalse);
      expect(
        MarathiSearchHelper.prepareQuery(
          '98765 sai',
        ).matchesFields(['Om Sai', '+91 98765 43210']),
        isTrue,
      );
    },
  );

  test(
    'Marathi query cannot match every unrelated English or Marathi name',
    () {
      expect(MarathiSearchHelper.matches('Hanuman Traders', 'गणेश'), isFalse);
      expect(MarathiSearchHelper.matches('हनुमान ट्रेडर्स', 'गणेश'), isFalse);
      expect(MarathiSearchHelper.matches('Ganesh Kirana', 'गणेश'), isTrue);
      expect(MarathiSearchHelper.matches('गणेश किराणा', 'ganesh'), isTrue);
      expect(MarathiSearchHelper.matches('Any store', '---'), isFalse);
      expect(MarathiSearchHelper.matches('Any store', '   '), isTrue);
    },
  );

  test('updated English aliases invalidate cached search and display text', () {
    MarathiSearchHelper.setExplicitDisplayNames({
      'श्री किराणा': 'Unique Outlet',
    });
    expect(MarathiSearchHelper.matches('श्री किराणा', 'unique'), isTrue);
    expect(
      MarathiSearchHelper.toEnglishDisplay('श्री किराणा'),
      'Unique Outlet',
    );
    expect(MarathiSearchHelper.matches('Unique Outlet', 'श्री'), isTrue);
    MarathiSearchHelper.setExplicitDisplayNames({
      'श्री किराणा': 'Revised Outlet',
    });
    expect(
      MarathiSearchHelper.toEnglishDisplay('श्री किराणा'),
      'Revised Outlet',
    );
    expect(MarathiSearchHelper.matches('श्री किराणा', 'revised'), isTrue);
    expect(MarathiSearchHelper.matches('श्री किराणा', 'unique'), isFalse);
    expect(MarathiSearchHelper.matches('Unique Outlet', 'श्री'), isFalse);
  });

  test('exact names and prefixes rank before word-only matches', () {
    final q = MarathiSearchHelper.prepareQuery('sai');
    expect(q.rankFields(['Sai']), 0);
    expect(q.rankFields(['Sai Super Market']), 1);
    expect(q.rankFields(['Om Sai Super Market']), 2);
    expect(q.rankFields(['Hanuman Traders']), isNull);
    expect(
      MarathiSearchHelper.prepareQuery(
        'market sai',
      ).rankFields(['Sai Super Market']),
      3,
    );
  });

  test('Marathi product query is selective and preserves firm restriction', () {
    final options = TallyStockItemOption.buildOptions(
      preferredFirm: 'Purva Enterprises',
    );
    final matches = TallyStockItemOption.filterAndSort(
      options: options,
      rawQuery: 'संतूर',
      preferredFirm: 'Purva Enterprises',
    );
    expect(matches, isNotEmpty);
    expect(matches.length, lessThan(options.length));
    expect(matches.every((m) => m.product.firm == 'Purva Enterprises'), isTrue);
    expect(matches.first.product.name.toLowerCase(), contains('santoor'));
    expect(
      OrderCatalogService.getProducts(query: 'कुठलेहीनसलेलेउत्पादन'),
      isEmpty,
    );
  });

  testWidgets(
    'keyboard selection uses refreshed autocomplete data after an item rename',
    (tester) async {
      final controller = TextEditingController();
      final focus = FocusNode();
      addTearDown(controller.dispose);
      addTearDown(focus.dispose);
      var names = ['Soap Original'];
      String? selected;
      late StateSetter refresh;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) {
                refresh = setState;
                return TallyAutoDropdownAutocomplete<String>(
                  controller: controller,
                  focusNode: focus,
                  labelText: 'Item',
                  optionsBuilder: (q) => names
                      .where((n) => MarathiSearchHelper.matches(n, q))
                      .toList(),
                  displayStringForOption: (s) => s,
                  itemBuilder: (context, value, highlighted) => Text(value),
                  onSelected: (s) => selected = s,
                );
              },
            ),
          ),
        ),
      );
      await tester.tap(find.byType(TextField));
      await tester.enterText(find.byType(TextField), 'soap');
      await tester.pumpAndSettle();
      expect(find.text('Soap Original'), findsOneWidget);
      refresh(() => names = ['Soap Renamed']);
      await tester.pumpAndSettle();
      expect(find.text('Soap Original'), findsNothing);
      expect(find.text('Soap Renamed'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(selected, 'Soap Renamed');
      expect(controller.text, 'Soap Renamed');
      expect(tester.takeException(), isNull);
    },
  );
}
