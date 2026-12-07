import 'package:bagsak_ani/screens/auth/login_screen.dart';
import 'package:bagsak_ani/screens/auth/register_screen.dart';
import 'package:bagsak_ani/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> _pump(WidgetTester tester, Widget home, Size size) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(theme: AppTheme.light(), home: home));
  await tester.pumpAndSettle();
}

/// The tabs may have scrolled out of view after typing further down.
Future<void> _tapTab(WidgetTester tester, String mode) async {
  final tab = find.byKey(ValueKey('auth-tab-$mode'));
  await tester.ensureVisible(tab);
  await tester.tap(tab);
  await tester.pumpAndSettle();
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('switching tabs swaps the form in place and keeps what was typed', (tester) async {
    await _pump(tester, const LoginScreen(), const Size(390, 900));

    expect(find.byType(LoginForm), findsOneWidget);
    expect(find.byType(RegisterForm), findsNothing);
    await tester.enterText(find.byType(TextFormField).first, 'juan@example.com');

    await _tapTab(tester, 'createAccount');
    expect(find.byType(LoginScreen), findsOneWidget, reason: 'no navigation');
    expect(find.text('I want to'), findsOneWidget);
    expect(find.text('Forgot password?'), findsNothing);
    await tester.enterText(find.byType(TextFormField).first, 'Juan Dela Cruz');

    await _tapTab(tester, 'signIn');
    expect(find.text('Forgot password?'), findsOneWidget);
    expect(find.text('juan@example.com'), findsOneWidget);

    await _tapTab(tester, 'createAccount');
    expect(find.text('Juan Dela Cruz'), findsOneWidget);
  });

  testWidgets('the links under each form switch sides too', (tester) async {
    await _pump(tester, const RegisterScreen(), const Size(390, 900));

    final logIn = find.widgetWithText(TextButton, 'Log in');
    await tester.ensureVisible(logIn);
    await tester.tap(logIn);
    await tester.pumpAndSettle();
    expect(find.text('Forgot password?'), findsOneWidget);

    await tester.tap(find.widgetWithText(TextButton, 'Sign up'));
    await tester.pumpAndSettle();
    expect(find.text('I want to'), findsOneWidget);
  });

  for (final size in const [Size(320, 640), Size(768, 1024), Size(1024, 768), Size(1440, 900)]) {
    testWidgets('both sides lay out without overflow at ${size.width.toInt()}px', (tester) async {
      await _pump(tester, const LoginScreen(), size);
      expect(tester.takeException(), isNull);
      // Wide screens show the panel beside the card, narrow ones above it.
      final brand = tester.getRect(find.text('BagsakAni'));
      final tabs = tester.getRect(find.byKey(const ValueKey('auth-tab-signIn')));
      if (size.width >= 900) {
        expect(brand.right, lessThan(size.width / 2));
        expect(tabs.left, greaterThan(size.width / 2));
      } else {
        expect(brand.bottom, lessThan(tabs.top));
      }

      await _tapTab(tester, 'createAccount');
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('with reduced motion the switch is immediate', (tester) async {
    tester.view.physicalSize = const Size(390, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light(),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(disableAnimations: true),
        child: child!,
      ),
      home: const LoginScreen(),
    ));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('auth-tab-createAccount')));
    await tester.pump();
    expect(find.text('I want to'), findsOneWidget);
    // Fully shown on the very next frame: no fade or slide in progress.
    final fades = tester.widgetList<FadeTransition>(
      find.ancestor(of: find.text('I want to'), matching: find.byType(FadeTransition)),
    );
    expect(fades.every((fade) => fade.opacity.value == 1), isTrue);
  });
}
