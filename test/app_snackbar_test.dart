import 'package:bagsak_ani/theme/app_colors.dart';
import 'package:bagsak_ani/widgets/app_snackbar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _appWith(SnackBar snackBar) {
  return MaterialApp(
    builder: (context, child) =>
        AppToastHost(child: child ?? const SizedBox.shrink()),
    home: Scaffold(
      body: Builder(
        builder: (context) => Center(
          child: ElevatedButton(
            onPressed: () =>
                ScaffoldMessenger.of(context).showAppSnackBar(snackBar),
            child: const Text('show'),
          ),
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('toast appears at the top of the screen', (tester) async {
    await tester.pumpWidget(
      _appWith(const SnackBar(content: Text('Order marked as completed'))),
    );

    await tester.tap(find.text('show'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    final toast = find.text('Order marked as completed');
    expect(toast, findsOneWidget);

    final screenHeight = tester.view.physicalSize.height / tester.view.devicePixelRatio;
    expect(tester.getCenter(toast).dy, lessThan(screenHeight / 4));
  });

  testWidgets('an untagged toast is a neutral notice, never a green success',
      (tester) async {
    await tester.pumpWidget(_appWith(const SnackBar(content: Text('Saved'))));

    await tester.tap(find.text('show'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    final material = tester.widget<Material>(
      find.ancestor(of: find.text('Saved'), matching: find.byType(Material)).first,
    );
    expect(material.color, AppColors.primaryText);
    expect(find.byIcon(Icons.info_outline), findsOneWidget);
    expect(find.byIcon(Icons.check_circle_outline), findsNothing);

    // Long enough to read, then it clears itself.
    await tester.pump(const Duration(milliseconds: 2000));
    expect(find.text('Saved'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 1200));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Saved'), findsNothing);
  });

  testWidgets('a confirmation tagged green shows the check icon', (tester) async {
    await tester.pumpWidget(_appWith(
        SnackBar(content: const Text('Order placed'), backgroundColor: AppColors.primaryGreen)));

    await tester.tap(find.text('show'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byIcon(Icons.check_circle_outline), findsOneWidget);
  });

  testWidgets('a failure stays on screen longer than a notice', (tester) async {
    await tester.pumpWidget(_appWith(
        SnackBar(content: const Text('Could not save'), backgroundColor: AppColors.error)));

    await tester.tap(find.text('show'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 4000));
    expect(find.text('Could not save'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 1500));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Could not save'), findsNothing);
  });

  testWidgets('error colour passed by the caller is kept', (tester) async {
    await tester.pumpWidget(
      _appWith(
        const SnackBar(content: Text('Failed'), backgroundColor: Colors.red),
      ),
    );

    await tester.tap(find.text('show'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    final material = tester.widget<Material>(
      find.ancestor(of: find.text('Failed'), matching: find.byType(Material)).first,
    );
    expect(material.color, Colors.red);
    expect(find.byIcon(Icons.error_outline), findsOneWidget);
  });
}
