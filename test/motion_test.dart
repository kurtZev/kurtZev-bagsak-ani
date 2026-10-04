import 'package:bagsak_ani/theme/app_theme.dart';
import 'package:bagsak_ani/widgets/motion.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _app(Widget child, {bool reduceMotion = false}) => MaterialApp(
  theme: AppTheme.light(),
  home: Builder(
    builder: (context) => MediaQuery(
      data: MediaQuery.of(context).copyWith(disableAnimations: reduceMotion),
      child: Scaffold(body: Center(child: child)),
    ),
  ),
);

/// Counts how many times its state is created, to catch remounts.
class _Probe extends StatefulWidget {
  static int created = 0;
  const _Probe();
  @override
  State<_Probe> createState() => _ProbeState();
}

class _ProbeState extends State<_Probe> {
  @override
  void initState() {
    super.initState();
    _Probe.created++;
  }

  @override
  Widget build(BuildContext context) => const SizedBox(width: 40, height: 40);
}

ScaleTransition _scaleOf(WidgetTester tester) => tester.widget<ScaleTransition>(
  find.descendant(
    of: find.byType(PopOnChange),
    matching: find.byType(ScaleTransition),
  ),
);

void main() {
  testWidgets('PressScale shrinks while pressed and never blocks the tap', (
    tester,
  ) async {
    var taps = 0;
    await tester.pumpWidget(
      _app(
        PressScale(
          child: ElevatedButton(
            onPressed: () => taps++,
            child: const Text('Buy Now'),
          ),
        ),
      ),
    );

    final gesture = await tester.startGesture(
      tester.getCenter(find.text('Buy Now')),
    );
    await tester.pumpAndSettle();
    expect(
      tester.widget<AnimatedScale>(find.byType(AnimatedScale)).scale,
      0.97,
    );

    await gesture.up();
    await tester.pumpAndSettle();
    expect(taps, 1);
    expect(tester.widget<AnimatedScale>(find.byType(AnimatedScale)).scale, 1);
  });

  testWidgets('PressScale stays still on a disabled button', (tester) async {
    await tester.pumpWidget(
      _app(
        const PressScale(
          child: ElevatedButton(onPressed: null, child: Text('Checkout')),
        ),
      ),
    );
    final gesture = await tester.startGesture(
      tester.getCenter(find.text('Checkout')),
    );
    await tester.pumpAndSettle();
    expect(tester.widget<AnimatedScale>(find.byType(AnimatedScale)).scale, 1);
    await gesture.up();
  });

  testWidgets('Entrance fades in once and never remounts its child', (
    tester,
  ) async {
    _Probe.created = 0;
    await tester.pumpWidget(_app(const Entrance(child: _Probe())));
    expect(
      tester
          .widget<FadeTransition>(
            find.descendant(
              of: find.byType(Entrance),
              matching: find.byType(FadeTransition),
            ),
          )
          .opacity
          .value,
      lessThan(1),
    );

    await tester.pumpAndSettle();
    expect(
      tester
          .widget<FadeTransition>(
            find.descendant(
              of: find.byType(Entrance),
              matching: find.byType(FadeTransition),
            ),
          )
          .opacity
          .value,
      1,
    );

    // Rebuilding with new data neither replays nor rebuilds from scratch.
    await tester.pumpWidget(_app(const Entrance(child: _Probe())));
    await tester.pump();
    expect(_Probe.created, 1);
  });

  testWidgets(
    'Entrance leaves no timers or tickers behind when removed early',
    (tester) async {
      await tester.pumpWidget(
        _app(
          const Entrance(
            stagger: true,
            delay: Duration(milliseconds: 500),
            child: Text('card'),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pumpWidget(_app(const SizedBox()));
      // The test binding fails the test if a Timer or Ticker is still active.
    },
  );

  testWidgets('with reduce motion on, content shows immediately', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(const Entrance(child: Text('order')), reduceMotion: true),
    );
    expect(
      find.descendant(
        of: find.byType(Entrance),
        matching: find.byType(FadeTransition),
      ),
      findsNothing,
    );
    expect(find.text('order'), findsOneWidget);
  });

  testWidgets('PopOnChange pulses when the value changes, then settles', (
    tester,
  ) async {
    Widget badge(int count) =>
        _app(PopOnChange(value: count, child: Text('$count')));
    await tester.pumpWidget(badge(1));
    await tester.pumpAndSettle();

    await tester.pumpWidget(badge(2));
    await tester.pump(const Duration(milliseconds: 100));
    final mid = _scaleOf(tester);
    expect(mid.scale.value, greaterThan(1));

    await tester.pumpAndSettle();
    final end = _scaleOf(tester);
    expect(end.scale.value, 1);
  });

  testWidgets('Shake runs on a new trigger and returns to rest', (
    tester,
  ) async {
    await tester.pumpWidget(_app(const Shake(trigger: 0, child: Text('form'))));
    await tester.pumpWidget(_app(const Shake(trigger: 1, child: Text('form'))));
    await tester.pump(const Duration(milliseconds: 60));
    expect(tester.getCenter(find.text('form')).dx, isNot(closeTo(400, 0.01)));
    await tester.pumpAndSettle();
    expect(tester.getCenter(find.text('form')).dx, closeTo(400, 0.01));
  });

  testWidgets('page transitions still navigate forward and back', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => const Scaffold(body: Text('Details')),
                ),
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(find.text('Details'), findsOneWidget);

    tester.state<NavigatorState>(find.byType(Navigator)).pop();
    await tester.pumpAndSettle();
    expect(find.text('Details'), findsNothing);
    expect(find.text('Open'), findsOneWidget);
  });

  testWidgets('a lazy list animates its first rows, not rows scrolled back', (
    tester,
  ) async {
    final gate = EntranceGate();
    final controller = ScrollController();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListView.builder(
            controller: controller,
            itemCount: 60,
            itemBuilder: (context, index) => Entrance(
              animate: gate.animate,
              child: SizedBox(height: 80, child: Text('Row $index')),
            ),
          ),
        ),
      ),
    );

    Finder fadeOf(String text) => find.descendant(
      of: find.ancestor(of: find.text(text), matching: find.byType(Entrance)),
      matching: find.byType(FadeTransition),
    );

    // First load: the visible rows fade in.
    expect(fadeOf('Row 0'), findsOneWidget);
    await tester.pumpAndSettle();

    // Scroll far enough that Row 0 is thrown away, then come back.
    controller.jumpTo(3000);
    await tester.pumpAndSettle();
    expect(find.text('Row 0'), findsNothing);
    controller.jumpTo(0);
    await tester.pump();

    // Rebuilt rows show straight away instead of replaying the entrance.
    expect(find.text('Row 0'), findsOneWidget);
    expect(fadeOf('Row 0'), findsNothing);
  });
}
