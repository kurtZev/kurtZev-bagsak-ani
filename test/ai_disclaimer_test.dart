import 'package:bagsak_ani/models/freshness_check_result.dart';
import 'package:bagsak_ani/theme/app_colors.dart';
import 'package:bagsak_ani/widgets/ai_disclaimer.dart';
import 'package:bagsak_ani/widgets/freshness_check_panel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> _pump(WidgetTester tester, Widget child, {AppPalette palette = AppPalette.light}) async {
  AppColors.usePalette(palette);
  addTearDown(() => AppColors.usePalette(AppPalette.light));
  await tester.pumpWidget(MaterialApp(home: Scaffold(body: SingleChildScrollView(child: child))));
}

void main() {
  test('uses the exact required wording', () {
    expect(
      kAiAccuracyDisclaimer,
      'AI can make mistakes. Results are estimates and should be verified before making decisions.',
    );
  });

  for (final palette in [AppPalette.light, AppPalette.dark]) {
    testWidgets('renders in ${palette.brightness.name} mode with themed colors', (tester) async {
      await _pump(tester, const AiDisclaimer(detail: kFreshnessDisclaimer), palette: palette);
      expect(find.text(kAiAccuracyDisclaimer), findsOneWidget);
      expect(find.text(kFreshnessDisclaimer), findsOneWidget);
      expect(find.byIcon(Icons.info_outline_rounded), findsOneWidget);
      final box = tester.widget<Container>(find.byKey(const Key('aiDisclaimer')));
      expect((box.decoration! as BoxDecoration).color, palette.elevatedSurface);
    });
  }

  testWidgets('adds the percentage note only when a percentage is shown', (tester) async {
    await _pump(tester, const AiDisclaimer());
    expect(find.text(kAiFreshnessPercentageNote), findsNothing);
    await _pump(tester, const AiDisclaimer(showsPercentage: true));
    expect(find.text(kAiFreshnessPercentageNote), findsOneWidget);
  });

  testWidgets('wraps without overflow on a narrow phone with large text', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MediaQuery(
      data: const MediaQueryData(size: Size(320, 640), textScaler: TextScaler.linear(1.6)),
      child: MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: const AiDisclaimer(showsPercentage: true, detail: kFreshnessDisclaimer),
          ),
        ),
      ),
    ));
    expect(tester.takeException(), isNull);
  });

  testWidgets('shows once below a high-confidence scan result', (tester) async {
    final result = FreshnessCheckResult.fromJson({
      'freshness_status': 'FRESH',
      'freshness_result': 'fresh',
      'ai_confidence': 0.99,
      'freshness_percentage': 95,
      'freshness_label': 'Fresh',
      'freshness_level': 'fresh',
    });
    await _pump(
      tester,
      Column(children: [
        FreshnessScanResultView(result: result),
        AiDisclaimer(showsPercentage: result.freshnessPercentage != null, detail: kFreshnessDisclaimer),
      ]),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('aiDisclaimer')), findsOneWidget);
    expect(find.text(kAiFreshnessPercentageNote), findsOneWidget);
    final resultBottom = tester.getBottomLeft(find.byType(FreshnessScanResultView)).dy;
    final disclaimerTop = tester.getTopLeft(find.byKey(const Key('aiDisclaimer'))).dy;
    expect(disclaimerTop, greaterThanOrEqualTo(resultBottom));
  });
}
