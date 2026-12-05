import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:bagsak_ani/theme/app_colors.dart';
import 'package:bagsak_ani/theme/theme_controller.dart';
import 'package:bagsak_ani/widgets/skeleton/skeleton.dart';
import 'package:bagsak_ani/widgets/skeleton/skeleton_layouts.dart';

Widget _host(Widget child, {bool reduceMotion = false, double width = 390}) {
  return MaterialApp(
    home: MediaQuery(
      data: MediaQueryData(
        size: Size(width, 800),
        disableAnimations: reduceMotion,
      ),
      child: Scaffold(body: child),
    ),
  );
}

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await themeController.setDark(false);
  });

  tearDown(() => themeController.setDark(false));

  group('SkeletonColors', () {
    test('light mode: pale placeholder with a slightly darker sweep', () {
      expect(AppColors.isDark, isFalse);
      expect(
        SkeletonColors.highlight.computeLuminance(),
        lessThan(SkeletonColors.base.computeLuminance()),
      );
    });

    test('dark mode: muted placeholder with a slightly lighter sweep', () async {
      await themeController.setDark(true);
      expect(
        SkeletonColors.highlight.computeLuminance(),
        greaterThan(SkeletonColors.base.computeLuminance()),
      );
      // Still sits between the dark surface and the dark text: part of the
      // same palette, not a new color.
      expect(
        SkeletonColors.base.computeLuminance(),
        greaterThan(AppColors.surface.computeLuminance()),
      );
    });
  });

  group('SkeletonShimmer', () {
    testWidgets('a list of skeleton cards shares one shimmer', (tester) async {
      await tester.pumpWidget(_host(SkeletonList(
        itemCount: 5,
        semanticLabel: 'Loading orders',
        itemBuilder: (_, _) => const SkeletonOrderCard(),
      )));
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.byType(SkeletonOrderCard), findsWidgets);
      // Nested shimmers reuse the outer one: a single ticker for the list.
      expect(tester.binding.transientCallbackCount, 1);
      expect(find.bySemanticsLabel('Loading orders'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('stands still when the platform asks for reduced motion',
        (tester) async {
      await tester.pumpWidget(
        _host(const SkeletonProductDetailInfo(), reduceMotion: true),
      );
      // Nothing is ticking, so the tree settles immediately.
      await tester.pumpAndSettle();
      expect(tester.binding.transientCallbackCount, 0);
      expect(tester.takeException(), isNull);
    });

    testWidgets('is torn down cleanly once the real content replaces it',
        (tester) async {
      await tester.pumpWidget(_host(const SkeletonChatBubbles()));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpWidget(_host(const Text('Real content')));
      expect(find.byType(SkeletonShimmer), findsNothing);
      expect(find.text('Real content'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('renders in dark mode without errors', (tester) async {
      await themeController.setDark(true);
      await tester.pumpWidget(_host(const SingleChildScrollView(
        child: Column(
          children: [
            SkeletonShopHeader(),
            SkeletonProfile(),
            SkeletonDashboard(),
            SkeletonFreshnessResult(),
          ],
        ),
      )));
      await tester.pump(const Duration(milliseconds: 500));
      expect(tester.takeException(), isNull);
    });
  });

  group('shape sizing', () {
    testWidgets('fixed-size shapes keep their size in rows and columns',
        (tester) async {
      await tester.pumpWidget(_host(const SkeletonShimmer(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                SkeletonCircle(key: Key('circle'), size: 44),
                SkeletonBox(key: Key('thumb'), width: 76, height: 76),
                SkeletonText(key: Key('fixedText'), width: 40),
              ],
            ),
            // Only a height given: fills the width like an empty Container.
            SkeletonBox(key: Key('button'), height: 48),
          ],
        ),
      )));

      expect(tester.getSize(find.byKey(const Key('circle'))), const Size(44, 44));
      expect(tester.getSize(find.byKey(const Key('thumb'))), const Size(76, 76));
      expect(tester.getSize(find.byKey(const Key('fixedText'))).width, 40);
      expect(
        tester.getSize(find.byKey(const Key('button'))),
        Size(tester.getSize(find.byType(Scaffold)).width, 48),
      );
    });
  });

  group('skeletons never show data', () {
    testWidgets('no text is drawn by any skeleton', (tester) async {
      await tester.pumpWidget(_host(SingleChildScrollView(
        child: Column(
          children: [
            const SkeletonProductDetailInfo(),
            const SkeletonFreshnessResult(),
            const SkeletonCartItem(),
            const SkeletonOrderSummary(),
            const SkeletonNotificationTile(),
            const SkeletonMessageTile(),
            const SkeletonReviewTile(),
            const SkeletonListCard(),
            const SizedBox(height: 200, child: SkeletonMap()),
            SkeletonProductGrid(
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 2,
                childAspectRatio: 0.62,
              ),
              itemCount: 2,
            ),
          ],
        ),
      )));
      await tester.pump(const Duration(milliseconds: 200));
      // No placeholder numbers, names, scores or statuses.
      expect(find.byType(Text), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  group('product grid skeleton', () {
    for (final width in [320.0, 360.0, 412.0, 768.0]) {
      testWidgets('fits the product grid at ${width}px', (tester) async {
        tester.view.physicalSize = Size(width, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: SkeletonProductGrid(
                  gridDelegate: productGridDelegate(context),
                ),
              ),
            ),
          ),
        ));
        await tester.pump(const Duration(milliseconds: 200));
        expect(tester.takeException(), isNull);
      });
    }
  });

  group('skeletonImageFrameBuilder', () {
    testWidgets('shimmers until the first frame, then shows the image',
        (tester) async {
      late BuildContext ctx;
      await tester.pumpWidget(_host(Builder(builder: (c) {
        ctx = c;
        return const SizedBox();
      })));
      const image = SizedBox(width: 10, height: 10);

      final loading = skeletonImageFrameBuilder(ctx, image, null, false);
      expect(loading, isA<Stack>());
      expect((loading as Stack).fit, StackFit.passthrough);

      expect(identical(skeletonImageFrameBuilder(ctx, image, 0, false), image), isTrue);
      expect(identical(skeletonImageFrameBuilder(ctx, image, null, true), image), isTrue);
    });
  });
}
