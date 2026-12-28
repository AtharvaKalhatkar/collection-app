import 'package:daily_collection_app/utils/theme.dart';
import 'package:daily_collection_app/widgets/clean_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Smooth page & tab transitions', () {
    test('AppTheme uses SmoothSlideFadePageTransitionsBuilder on mobile & desktop targets', () {
      final builders = AppTheme.lightTheme.pageTransitionsTheme.builders;
      expect(
        builders[TargetPlatform.android],
        isA<SmoothSlideFadePageTransitionsBuilder>(),
      );
      expect(
        builders[TargetPlatform.linux],
        isA<SmoothSlideFadePageTransitionsBuilder>(),
      );
      expect(
        builders[TargetPlatform.windows],
        isA<SmoothSlideFadePageTransitionsBuilder>(),
      );
    });

    testWidgets(
      'SmoothTabStack lazy-builds unvisited tabs, preserves visited state, and animates smoothly',
      (tester) async {
        final builds = <int, int>{};
        int idx = 0;
        late StateSetter outerSetState;

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.lightTheme,
            home: StatefulBuilder(
              builder: (context, setState) {
                outerSetState = setState;
                return Scaffold(
                  body: SmoothTabStack(
                    index: idx,
                    builders: [
                      (_) {
                        builds[0] = (builds[0] ?? 0) + 1;
                        return const Text('Tab Zero Content');
                      },
                      (_) {
                        builds[1] = (builds[1] ?? 0) + 1;
                        return const _CounterTabProbe();
                      },
                    ],
                  ),
                );
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Tab Zero Content'), findsOneWidget);
        expect(builds[1], isNull); // unvisited tab not built at startup

        // Switch to tab 1 -> lazy built & counter incremented
        outerSetState(() => idx = 1);
        await tester.pump(const Duration(milliseconds: 80));
        expect(find.byType(FadeTransition), findsWidgets);
        await tester.pumpAndSettle();
        expect(builds[1], greaterThanOrEqualTo(1));
        await tester.tap(find.byKey(const ValueKey('probe_inc_btn')));
        await tester.pumpAndSettle();
        expect(find.text('Count: 1'), findsOneWidget);

        // Switch back to tab 0, then return to tab 1 -> state preserved!
        outerSetState(() => idx = 0);
        await tester.pumpAndSettle();
        outerSetState(() => idx = 1);
        await tester.pumpAndSettle();
        expect(find.text('Count: 1'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'MaterialPageRoute pushes with SmoothSlideFadePageTransitionsBuilder and defers runAfterRouteTransition until completed',
      (tester) async {
        bool deferredRan = false;
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.lightTheme,
            home: Builder(
              builder: (ctx) => Scaffold(
                body: Center(
                  child: ElevatedButton(
                    onPressed: () {
                      Navigator.of(ctx).push(
                        MaterialPageRoute<void>(
                          builder: (_) => _DeferredSyncProbe(
                            onDeferred: () => deferredRan = true,
                          ),
                        ),
                      );
                    },
                    child: const Text('Push Page'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Push Page'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 60));
        expect(deferredRan, isFalse);

        await tester.pumpAndSettle();
        expect(deferredRan, isTrue);
        expect(tester.takeException(), isNull);
      },
    );
  });
}

class _CounterTabProbe extends StatefulWidget {
  const _CounterTabProbe();

  @override
  State<_CounterTabProbe> createState() => _CounterTabProbeState();
}

class _CounterTabProbeState extends State<_CounterTabProbe> {
  int _count = 0;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Text('Count: $_count'),
        ElevatedButton(
          key: const ValueKey('probe_inc_btn'),
          onPressed: () => setState(() => _count++),
          child: const Text('Inc'),
        ),
      ],
    );
  }
}

class _DeferredSyncProbe extends StatefulWidget {
  final VoidCallback onDeferred;
  const _DeferredSyncProbe({required this.onDeferred});

  @override
  State<_DeferredSyncProbe> createState() => _DeferredSyncProbeState();
}

class _DeferredSyncProbeState extends State<_DeferredSyncProbe> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      runAfterRouteTransition(context, widget.onDeferred);
    });
  }

  @override
  Widget build(BuildContext context) =>
      const Scaffold(body: Center(child: Text('Second Page')));
}
