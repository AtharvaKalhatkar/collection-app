import 'package:daily_collection_app/widgets/desktop_keyboard_workspace.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> shortcut(
  WidgetTester tester,
  LogicalKeyboardKey key, {
  bool ctrl = false,
}) async {
  if (ctrl) await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
  await tester.sendKeyEvent(key);
  if (ctrl) await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
  await tester.pumpAndSettle();
}

Widget app(Widget body) => MaterialApp(
  builder: (_, child) => DesktopKeyboardWorkspace(child: child!),
  home: Scaffold(body: body),
);

void main() {
  testWidgets('dropdown can be reached and operated entirely by keyboard', (
    tester,
  ) async {
    var selected = 'Cash';
    await tester.pumpWidget(
      app(
        StatefulBuilder(
          builder: (_, update) => DropdownButtonFormField<String>(
            initialValue: selected,
            decoration: const InputDecoration(labelText: 'Payment mode'),
            items: const [
              DropdownMenuItem(value: 'Cash', child: Text('Cash')),
              DropdownMenuItem(value: 'UPI', child: Text('UPI')),
            ],
            onChanged: (value) => update(() => selected = value!),
          ),
        ),
      ),
    );
    await shortcut(tester, LogicalKeyboardKey.keyK, ctrl: true);
    await tester.enterText(find.byType(TextField).last, 'payment mode');
    await shortcut(tester, LogicalKeyboardKey.enter);
    await shortcut(tester, LogicalKeyboardKey.enter);
    await shortcut(tester, LogicalKeyboardKey.arrowDown);
    await shortcut(tester, LogicalKeyboardKey.enter);
    expect(selected, 'UPI');
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'save, print, new and export reuse enabled callbacks without repeating',
    (tester) async {
      final calls = <String>[];
      await tester.pumpWidget(
        app(
          Column(
            children: [
              FilledButton(
                onPressed: () => calls.add('save'),
                child: const Text('Save receipt'),
              ),
              TextButton(
                onPressed: () => calls.add('print'),
                child: const Text('Print'),
              ),
              TextButton(
                onPressed: () => calls.add('new'),
                child: const Text('New receipt'),
              ),
              TextButton(
                onPressed: () => calls.add('export'),
                child: const Text('Export CSV'),
              ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();
      await shortcut(tester, LogicalKeyboardKey.keyS, ctrl: true);
      await shortcut(tester, LogicalKeyboardKey.keyP, ctrl: true);
      await shortcut(tester, LogicalKeyboardKey.keyN, ctrl: true);
      await shortcut(tester, LogicalKeyboardKey.keyE, ctrl: true);
      expect(calls, ['save', 'print', 'new', 'export']);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.keyS);
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.keyS);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.keyS);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      expect(calls.where((c) => c == 'save').length, 2);
    },
  );

  testWidgets('search focus, typing P and select-all remain text operations', (
    tester,
  ) async {
    final controller = TextEditingController();
    final focus = FocusNode();
    addTearDown(controller.dispose);
    addTearDown(focus.dispose);
    var prints = 0;
    await tester.pumpWidget(
      app(
        Column(
          children: [
            TextField(
              controller: controller,
              focusNode: focus,
              decoration: const InputDecoration(
                hintText: 'Search party / bill',
              ),
            ),
            TextButton(onPressed: () => prints++, child: const Text('Print')),
          ],
        ),
      ),
    );
    await shortcut(tester, LogicalKeyboardKey.keyF, ctrl: true);
    expect(focus.hasFocus, isTrue);
    await tester.enterText(find.byType(TextField), 'Purva');
    await shortcut(tester, LogicalKeyboardKey.keyP);
    expect(prints, 0);
    await shortcut(tester, LogicalKeyboardKey.keyA, ctrl: true);
    expect(
      controller.selection,
      const TextSelection(baseOffset: 0, extentOffset: 5),
    );
    await shortcut(tester, LogicalKeyboardKey.keyP, ctrl: true);
    expect(prints, 1);
  });

  testWidgets('palette runs a searched action using Enter and restores focus', (
    tester,
  ) async {
    var opened = 0;
    final focus = FocusNode();
    addTearDown(focus.dispose);
    await tester.pumpWidget(
      app(
        Column(
          children: [
            TextField(focusNode: focus),
            TextButton(
              onPressed: () => opened++,
              child: const Text('Bank details'),
            ),
          ],
        ),
      ),
    );
    focus.requestFocus();
    await tester.pump();
    await shortcut(tester, LogicalKeyboardKey.keyK, ctrl: true);
    expect(find.text('Actions on this screen'), findsOneWidget);
    await tester.enterText(find.byType(TextField).last, 'bank details');
    await shortcut(tester, LogicalKeyboardKey.enter);
    expect(opened, 1);
    expect(focus.hasFocus, isTrue);
  });

  testWidgets('ambiguous shortcut offers a choice instead of guessing', (
    tester,
  ) async {
    final calls = <String>[];
    await tester.pumpWidget(
      app(
        Column(
          children: [
            TextButton(
              onPressed: () => calls.add('invoice'),
              child: const Text('Print invoice'),
            ),
            TextButton(
              onPressed: () => calls.add('register'),
              child: const Text('Print register'),
            ),
          ],
        ),
      ),
    );
    await shortcut(tester, LogicalKeyboardKey.keyP, ctrl: true);
    expect(calls, isEmpty);
    await shortcut(tester, LogicalKeyboardKey.arrowDown);
    await shortcut(tester, LogicalKeyboardKey.enter);
    expect(calls, ['register']);
  });

  testWidgets(
    'modal shortcuts cannot save the underlying page; Esc closes one layer',
    (tester) async {
      var pageSaves = 0;
      var dialogSaves = 0;
      await tester.pumpWidget(
        app(
          Builder(
            builder: (context) => Column(
              children: [
                TextButton(
                  onPressed: () => pageSaves++,
                  child: const Text('Save page'),
                ),
                TextButton(
                  child: const Text('Open dialog'),
                  onPressed: () => showDialog<void>(
                    context: context,
                    builder: (_) => AlertDialog(
                      title: const Text('Edit receipt'),
                      actions: [
                        TextButton(
                          onPressed: () => dialogSaves++,
                          child: const Text('Save receipt'),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open dialog'));
      await tester.pumpAndSettle();
      await shortcut(tester, LogicalKeyboardKey.keyS, ctrl: true);
      expect(dialogSaves, 1);
      expect(pageSaves, 0);
      await shortcut(tester, LogicalKeyboardKey.keyK, ctrl: true);
      expect(
        find.text('Save page'),
        findsOneWidget,
      ); // Page itself, no palette entry.
      await shortcut(tester, LogicalKeyboardKey.escape);
      expect(find.text('Edit receipt'), findsOneWidget);
      await shortcut(tester, LogicalKeyboardKey.escape);
      expect(find.text('Edit receipt'), findsNothing);
      await shortcut(tester, LogicalKeyboardKey.keyS, ctrl: true);
      expect(pageSaves, 1);
    },
  );

  testWidgets('disabled and inactive-tab actions cannot be run', (
    tester,
  ) async {
    var saves = 0;
    await tester.pumpWidget(
      app(
        Column(
          children: [
            const TextButton(onPressed: null, child: Text('Save disabled')),
            Offstage(
              offstage: true,
              child: TextButton(
                onPressed: () => saves++,
                child: const Text('Save hidden'),
              ),
            ),
            TickerMode(
              enabled: false,
              child: TextButton(
                onPressed: () => saves++,
                child: const Text('Save inactive'),
              ),
            ),
            TextButton(
              onPressed: () => saves++,
              child: const Text('Save current'),
            ),
          ],
        ),
      ),
    );
    await shortcut(tester, LogicalKeyboardKey.keyS, ctrl: true);
    expect(saves, 1);
    expect(find.byType(Dialog), findsNothing);
  });

  testWidgets(
    'actions disabled while palette is open are rechecked before execution',
    (tester) async {
      var enabled = true;
      var saved = false;
      late StateSetter update;
      await tester.pumpWidget(
        app(
          StatefulBuilder(
            builder: (_, setState) {
              update = setState;
              return TextButton(
                onPressed: enabled ? () => saved = true : null,
                child: const Text('Save'),
              );
            },
          ),
        ),
      );
      await shortcut(tester, LogicalKeyboardKey.keyK, ctrl: true);
      update(() => enabled = false);
      await tester.pump();
      await shortcut(tester, LogicalKeyboardKey.enter);
      expect(saved, isFalse);
    },
  );

  testWidgets('Esc returns from a pushed page and honours PopScope', (
    tester,
  ) async {
    var prevented = 0;
    await tester.pumpWidget(
      app(
        Builder(
          builder: (context) => TextButton(
            child: const Text('Open'),
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute<void>(
                builder: (_) => PopScope(
                  canPop: false,
                  onPopInvokedWithResult: (didPop, _) {
                    if (!didPop) prevented++;
                  },
                  child: const Scaffold(body: Text('Protected draft')),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await shortcut(tester, LogicalKeyboardKey.escape);
    expect(prevented, 1);
    expect(find.text('Protected draft'), findsOneWidget);
  });

  testWidgets('local voucher save shortcut keeps precedence', (tester) async {
    var local = 0;
    var fallback = 0;
    await tester.pumpWidget(
      app(
        CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.keyS, control: true): () =>
                local++,
          },
          child: Focus(
            autofocus: true,
            child: TextButton(
              onPressed: () => fallback++,
              child: const Text('Save'),
            ),
          ),
        ),
      ),
    );
    await shortcut(tester, LogicalKeyboardKey.keyS, ctrl: true);
    expect(local, 1);
    expect(fallback, 0);
  });
}
