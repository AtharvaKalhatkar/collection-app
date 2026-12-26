import 'package:daily_collection_app/utils/quick_alert.dart';
import 'package:daily_collection_app/utils/theme.dart';
import 'package:daily_collection_app/widgets/auto_dismiss_scaffold_messenger.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'SnackBar with SnackBarAction auto-dismisses inside AutoDismissScaffoldMessenger (does not persist forever)',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          builder: (context, child) => AutoDismissScaffoldMessenger(
            child: child ?? const SizedBox.shrink(),
          ),
          home: Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () {},
                child: const Text('ERP Home'),
              ),
            ),
          ),
        ),
      );

      final ctx = tester.element(find.text('ERP Home'));
      ScaffoldMessenger.of(ctx).showSnackBar(
        SnackBar(
          content: const Text(
            'Converted 8 order(s) to Sales Bills & updated stock!',
          ),
          backgroundColor: const Color(0xFF15803D),
          // Deliberately omit `persist: false` and `duration` to verify the
          // global wrapper prevents Flutter's `persist = action != null` trap.
          action: SnackBarAction(
            label: 'Load Sheet PDF',
            textColor: Colors.white,
            onPressed: () {},
          ),
        ),
      );

      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(
        find.text('Converted 8 order(s) to Sales Bills & updated stock!'),
        findsOneWidget,
      );
      expect(find.text('Load Sheet PDF'), findsOneWidget);
      // Standard action banner on desktop gets a compact centered width and a
      // one-click close button so desktop users are never trapped.
      expect(find.byIcon(Icons.close), findsOneWidget);

      // Must auto-dismiss after ~4 seconds + animation (never hang indefinitely).
      await tester.pump(const Duration(seconds: 4));
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();

      expect(
        find.text('Converted 8 order(s) to Sales Bills & updated stock!'),
        findsNothing,
      );
    },
  );

  testWidgets(
    'Sequential SnackBars clear previous queue and close icon dismisses immediately',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          builder: (context, child) => AutoDismissScaffoldMessenger(
            child: child ?? const SizedBox.shrink(),
          ),
          home: const Scaffold(
            body: Center(child: Text('Dispatch Screen')),
          ),
        ),
      );

      final ctx = tester.element(find.text('Dispatch Screen'));
      final messenger = ScaffoldMessenger.of(ctx);

      messenger.showSnackBar(
        SnackBar(
          content: const Text(
            'Converted 8 order(s) to Sales Bills & updated stock!',
          ),
          action: SnackBarAction(label: 'Load Sheet PDF', onPressed: () {}),
        ),
      );
      await tester.pumpAndSettle();

      messenger.showSnackBar(
        SnackBar(
          content: const Text(
            'Converted 10 order(s) to Sales Bills & updated stock!',
          ),
          action: SnackBarAction(label: 'Load Sheet PDF', onPressed: () {}),
        ),
      );
      await tester.pumpAndSettle();

      messenger.showSnackBar(
        const SnackBar(
          content: Text('Assigned 10 bill(s) to UMESH'),
        ),
      );
      await tester.pumpAndSettle();

      // The older notifications were cleared cleanly instead of replaying a
      // stuck queue one by one.
      expect(
        find.text('Converted 8 order(s) to Sales Bills & updated stock!'),
        findsNothing,
      );
      expect(
        find.text('Converted 10 order(s) to Sales Bills & updated stock!'),
        findsNothing,
      );
      expect(find.text('Assigned 10 bill(s) to UMESH'), findsOneWidget);

      // Clicking the close icon dismisses immediately.
      await tester.tap(find.byIcon(Icons.close));
      await tester.pumpAndSettle();
      expect(find.text('Assigned 10 bill(s) to UMESH'), findsNothing);
    },
  );

  testWidgets(
    'QuickAlert keeps compact centered toast without asserting on width vs margin',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          builder: (context, child) => AutoDismissScaffoldMessenger(
            child: child ?? const SizedBox.shrink(),
          ),
          home: const Scaffold(body: Center(child: Text('Home'))),
        ),
      );

      final ctx = tester.element(find.text('Home'));
      QuickAlert.success(ctx, 'Assigned 10 bill(s) to UMESH');
      await tester.pumpAndSettle();
      expect(find.text('Assigned 10 bill(s) to UMESH'), findsOneWidget);

      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(find.text('Assigned 10 bill(s) to UMESH'), findsNothing);
    },
  );
}
