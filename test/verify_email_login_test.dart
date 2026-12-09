import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:bagsak_ani/screens/auth/login_screen.dart';
import 'package:bagsak_ani/screens/auth/verify_email_screen.dart';
import 'package:bagsak_ani/screens/simple/simple_home_screen.dart';
import 'package:bagsak_ani/services/api_service.dart';
import 'package:bagsak_ani/services/auth_provider.dart';
import 'package:bagsak_ani/services/cart_service.dart';
import 'package:bagsak_ani/services/notification_service.dart';
import 'package:bagsak_ani/theme/app_theme.dart';

import 'responsive_overflow_test.dart' show installFakeImageHttp, kTestWidths, pumpAtWidth;

/// An existing account whose email is not verified: Firebase emailed a link;
/// only after it was opened does "I've verified my email" log in.
class _UnverifiedAccountAuth extends AuthProvider {
  bool linkOpened = false;
  bool failNextCompletion = false;
  int completions = 0;
  int linksSent = 0;
  int cancels = 0;

  @override
  Future<void> resendVerificationEmail() async => linksSent++;

  @override
  Future<void> cancelEmailVerification() async => cancels++;

  @override
  Future<void> completeEmailVerification(String email) async {
    completions++;
    if (failNextCompletion) {
      failNextCompletion = false;
      throw NetworkException();
    }
    if (!linkOpened) throw EmailVerificationRequired(email, verificationSent: true);
    debugSeedUserData({
      'id': 7,
      'name': 'Juan',
      'email': email,
      'role': 'BUYER',
      'is_seller': false,
      'has_seller_profile': false,
      'seller_status': 'NONE',
    });
  }
}

Widget _app(AuthProvider auth, {bool linkSent = true}) => MultiProvider(
      providers: [
        ChangeNotifierProvider<AuthProvider>.value(value: auth),
        ChangeNotifierProvider<CartService>.value(value: cartService),
        ChangeNotifierProvider<NotificationService>.value(value: notificationService),
      ],
      child: MaterialApp(
        theme: AppTheme.light(),
        home: VerifyEmailScreen(email: 'juan@example.com', linkSent: linkSent),
      ),
    );

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 150));
  }
}

final _verifiedButton = find.text("I've verified my email");

Future<void> _finishCooldown(WidgetTester tester) => tester.pump(const Duration(seconds: 61));

void main() {
  installFakeImageHttp();

  testWidgets('logs in only after the link was opened', (tester) async {
    final auth = _UnverifiedAccountAuth();
    await pumpAtWidth(tester, _app(auth), width: 390);
    expect(find.text('juan@example.com'), findsOneWidget);
    expect(find.text('Back to login'), findsOneWidget);
    expect(find.textContaining('code'), findsNothing, reason: 'no code to type');

    await tester.tap(_verifiedButton);
    await _settle(tester);
    expect(find.textContaining('not verified yet'), findsOneWidget);
    expect(find.byType(SimpleHomeScreen), findsNothing);

    auth.linkOpened = true;
    await tester.tap(_verifiedButton);
    await _settle(tester);
    expect(auth.completions, 2);
    expect(find.byType(SimpleHomeScreen), findsOneWidget);
    await _finishCooldown(tester);
  });

  testWidgets('returning to the app checks quietly and continues once verified', (tester) async {
    final auth = _UnverifiedAccountAuth();
    await pumpAtWidth(tester, _app(auth), width: 390);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await _settle(tester);
    expect(find.textContaining('not verified yet'), findsNothing, reason: 'quiet while unverified');
    expect(find.byType(VerifyEmailScreen), findsOneWidget);

    auth.linkOpened = true;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await _settle(tester);
    expect(find.byType(SimpleHomeScreen), findsOneWidget);
    await _finishCooldown(tester);
  });

  testWidgets('a network error is explained and can be retried', (tester) async {
    final auth = _UnverifiedAccountAuth()
      ..linkOpened = true
      ..failNextCompletion = true;
    await pumpAtWidth(tester, _app(auth), width: 390);

    await tester.tap(_verifiedButton);
    await _settle(tester);
    expect(find.textContaining('Network error'), findsOneWidget);

    await tester.tap(_verifiedButton);
    await _settle(tester);
    expect(find.byType(SimpleHomeScreen), findsOneWidget);
    await _finishCooldown(tester);
  });

  testWidgets('when no email could be sent, resend is offered at once', (tester) async {
    final auth = _UnverifiedAccountAuth();
    await pumpAtWidth(tester, _app(auth, linkSent: false), width: 390);
    expect(find.textContaining('could not send the email'), findsOneWidget);

    await tester.tap(find.text('Resend email'));
    await _settle(tester);
    expect(auth.linksSent, 1);
    expect(find.textContaining(RegExp(r'^Resend email \(\d+s\)$')), findsOneWidget);
    await _finishCooldown(tester);
  });

  testWidgets('"Back to login" closes the pending Firebase sign-in', (tester) async {
    final auth = _UnverifiedAccountAuth();
    await pumpAtWidth(tester, _app(auth), width: 390);
    await tester.tap(find.text('Back to login'));
    await _settle(tester);
    expect(auth.cancels, 1);
    expect(find.byType(LoginScreen), findsOneWidget);
    await _finishCooldown(tester);
  });

  testWidgets('fits every phone and tablet width', (tester) async {
    for (final width in kTestWidths) {
      await pumpAtWidth(tester, _app(_UnverifiedAccountAuth(), linkSent: false), width: width);
      expect(tester.takeException(), isNull, reason: 'overflow at $width');
    }
  });
}
