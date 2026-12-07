import 'package:bagsak_ani/theme/app_theme.dart';
import 'package:bagsak_ani/widgets/bagsakani_logo.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('the animated logo builds itself and ends as the full logo', (tester) async {
    final controller = AnimationController(vsync: tester, duration: const Duration(seconds: 1));
    addTearDown(controller.dispose);
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light(),
      home: Center(child: AnimatedBagsakAniLogo(progress: controller, height: 145)),
    ));

    // Nothing is drawn before it starts.
    expect(find.byType(Image), findsNothing);

    // Part-way: the outline is being swept in, the plant has not grown yet.
    controller.value = 0.3;
    await tester.pump();
    expect(find.byType(ShaderMask), findsOneWidget);
    expect(find.byType(Image), findsOneWidget);

    // Finished: both layers shown plainly, at full size and upright.
    controller.value = 1;
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.byType(ShaderMask), findsNothing);
    expect(find.byType(Image), findsNWidgets(2));
    final scale = tester.widget<Transform>(
      find.ancestor(of: find.byType(Image).last, matching: find.byType(Transform)).first,
    );
    expect(scale.transform.getMaxScaleOnAxis(), closeTo(1, 0.001));

    // Keeps the official proportions.
    final size = tester.getSize(find.byType(AnimatedBagsakAniLogo));
    expect(size.height, 145);
    expect(size.width, closeTo(145 * 719 / 828, 0.01));
  });
}
