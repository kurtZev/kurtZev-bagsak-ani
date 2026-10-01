import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:bagsak_ani/screens/auth/forgot_password_screen.dart';
import 'package:bagsak_ani/screens/auth/login_screen.dart';
import 'package:bagsak_ani/screens/auth/reset_password_screen.dart';
import 'package:bagsak_ani/screens/auth/verify_reset_code_screen.dart';
import 'package:bagsak_ani/services/auth_provider.dart';
import 'package:bagsak_ani/services/cart_service.dart';
import 'package:bagsak_ani/services/notification_service.dart';
import 'package:bagsak_ani/theme/app_colors.dart';
import 'package:bagsak_ani/theme/app_theme.dart';

import 'responsive_overflow_test.dart' show installFakeImageHttp, pumpAtWidth;

const _email = 'juan@example.com';
const _newPassword = 'Palay#2027new';

/// Django stand-in for /api/auth/password-reset/*, with the real rules:
/// unknown email -> the same 200 as a known one (or, with [legacyNotFound],
/// the old backend's 404 EMAIL_NOT_FOUND); a 60 s resend cooldown; wrong
/// codes count down to TOO_MANY_ATTEMPTS; the reset token is single use.
class _FakeResetBackend {
  final Set<String> accounts = {_email};
  final List<String> calls = [];
  String code = '123456';
  int attemptsLeft = 5;
  bool codeExpired = false;
  bool cooldownActive = false;
  bool tokenUsed = false;
  bool offline = false;
  bool legacyNotFound = false;
  String? password;

  late final MockClient client = MockClient((request) async {
    if (offline) throw http.ClientException('offline');
    final path = request.url.path;
    calls.add(path);
    final body = request.body.isEmpty ? <String, dynamic>{} : jsonDecode(request.body) as Map<String, dynamic>;

    http.Response json(int status, Map<String, dynamic> data) =>
        http.Response(jsonEncode(data), status, headers: {'content-type': 'application/json'});

    switch (path) {
      case '/api/auth/password-reset/request/':
        if (legacyNotFound && !accounts.contains(body['email'])) {
          return json(404, {'detail': 'We could not find a BagsakAni account with this email.', 'error_code': 'EMAIL_NOT_FOUND'});
        }
        if (cooldownActive) {
          return json(429, {'detail': 'Please wait 42 seconds.', 'error_code': 'RESEND_COOLDOWN', 'retry_after': 42});
        }
        cooldownActive = true;
        attemptsLeft = 5;
        codeExpired = false;
        tokenUsed = false;
        return json(200, {'message': 'sent', 'expires_in': 600, 'resend_cooldown': 60});
      case '/api/auth/password-reset/verify/':
        if (attemptsLeft <= 0) {
          return json(429, {'detail': 'x', 'error_code': 'TOO_MANY_ATTEMPTS'});
        }
        if (codeExpired) return json(400, {'detail': 'x', 'error_code': 'CODE_EXPIRED'});
        if (body['code'] != code || body['email'] != _email) {
          attemptsLeft--;
          if (attemptsLeft <= 0) return json(429, {'detail': 'x', 'error_code': 'TOO_MANY_ATTEMPTS'});
          return json(400, {'detail': 'x', 'error_code': 'INVALID_CODE', 'attempts_remaining': attemptsLeft});
        }
        return json(200, {'reset_token': 'proof-1', 'expires_in': 900});
      case '/api/auth/password-reset/confirm/':
        if (tokenUsed || body['reset_token'] != 'proof-1') {
          return json(400, {'detail': 'x', 'error_code': 'RESET_SESSION_EXPIRED'});
        }
        if (body['new_password'] == 'Password#123') {
          return json(400, {'detail': 'This password is too common.', 'error_code': 'WEAK_PASSWORD'});
        }
        tokenUsed = true;
        password = body['new_password'] as String;
        return json(200, {'message': 'Your password has been reset successfully.'});
    }
    return http.Response('not found', 404);
  });
}

Widget _app(Widget home, {bool dark = false}) {
  AppColors.usePalette(dark ? AppPalette.dark : AppPalette.light);
  return MultiProvider(
    providers: [
      ChangeNotifierProvider<AuthProvider>(create: (_) => AuthProvider()),
      ChangeNotifierProvider<CartService>.value(value: cartService),
      ChangeNotifierProvider<NotificationService>.value(value: notificationService),
    ],
    child: MaterialApp(theme: dark ? AppTheme.dark() : AppTheme.light(), home: home),
  );
}

ElevatedButton _resetButton(WidgetTester tester) => tester.widget<ElevatedButton>(find.descendant(
    of: find.byKey(const Key('reset_password_button')), matching: find.byType(ElevatedButton)));

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  installFakeImageHttp();

  late _FakeResetBackend backend;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    backend = _FakeResetBackend();
  });
  tearDown(() => AppColors.usePalette(AppPalette.light));

  Future<void> run(WidgetTester tester, Future<void> Function() body) =>
      http.runWithClient(body, () => backend.client);

  // Settles first: typing scrolls the caret into view, and a scrolling list
  // ignores taps until it stops.
  Future<void> tapKey(WidgetTester tester, String key) async {
    await _settle(tester);
    await tester.ensureVisible(find.byKey(Key(key)));
    await tester.tap(find.byKey(Key(key)));
    await _settle(tester);
  }

  testWidgets('login -> email -> code -> new password -> back to login', (tester) async {
    await run(tester, () async {
      await pumpAtWidth(tester, _app(const LoginScreen()), width: 390);

      await tester.tap(find.text('Forgot password?'));
      await _settle(tester);
      expect(find.byType(ForgotPasswordScreen), findsOneWidget);

      await tester.enterText(find.byKey(const Key('forgot_password_email')), 'Juan@Example.com ');
      await tapKey(tester, 'send_reset_code_button');
      expect(backend.calls, ['/api/auth/password-reset/request/']);

      expect(find.byType(VerifyResetCodeScreen), findsOneWidget);
      expect(find.text(_email), findsOneWidget);
      expect(find.textContaining(RegExp(r'^Resend Code \(\d+s\)$')), findsOneWidget);

      await tester.enterText(find.byKey(const Key('reset_code_field')), '123456');
      await tapKey(tester, 'verify_reset_code_button');
      expect(find.byType(ResetPasswordScreen), findsOneWidget);

      // Mismatch and weak passwords never reach the backend: the button
      // stays off until both are right.
      await tester.enterText(find.byKey(const Key('new_password_field')), _newPassword);
      await tester.enterText(find.byKey(const Key('confirm_new_password_field')), 'Different#2027');
      await _settle(tester);
      expect(find.text('Passwords do not match'), findsOneWidget);
      expect(_resetButton(tester).onPressed, isNull);
      await tester.enterText(find.byKey(const Key('new_password_field')), 'short');
      await tester.enterText(find.byKey(const Key('confirm_new_password_field')), 'short');
      await tapKey(tester, 'reset_password_button');
      expect(_resetButton(tester).onPressed, isNull);
      expect(find.byKey(const Key('password_rule_length_unmet')), findsOneWidget);
      expect(backend.calls.where((c) => c.endsWith('/confirm/')), isEmpty);

      await tester.enterText(find.byKey(const Key('new_password_field')), _newPassword);
      await tester.enterText(find.byKey(const Key('confirm_new_password_field')), _newPassword);
      await tapKey(tester, 'reset_password_button');
      expect(backend.password, _newPassword);
      expect(find.text('Password updated. You can now log in with your new password.'), findsOneWidget);

      await tapKey(tester, 'back_to_login_button');
      expect(find.byType(LoginScreen), findsOneWidget);
      expect(find.byType(ForgotPasswordScreen), findsNothing);
      final emailField = tester.widget<TextFormField>(find.byType(TextFormField).first);
      expect(emailField.controller!.text, _email);
    });
  });

  testWidgets('invalid and unknown emails', (tester) async {
    await run(tester, () async {
      await pumpAtWidth(tester, _app(const ForgotPasswordScreen()), width: 390);
      await tester.enterText(find.byKey(const Key('forgot_password_email')), 'not-an-email');
      await tapKey(tester, 'send_reset_code_button');
      expect(find.text('Please enter a valid email address.'), findsOneWidget);
      expect(backend.calls, isEmpty);

      // Unknown: exactly what a registered email sees.
      await tester.enterText(find.byKey(const Key('forgot_password_email')), 'nobody@example.com');
      await tapKey(tester, 'send_reset_code_button');
      expect(find.byType(VerifyResetCodeScreen), findsOneWidget);
      expect(find.text('If an account exists for this email, a 6-digit code has been sent.'), findsOneWidget);
      expect(find.byKey(const Key('password_reset_error')), findsNothing);
      await tester.pump(const Duration(seconds: 61));
    });
  });

  testWidgets("the old backend's EMAIL_NOT_FOUND is not shown either", (tester) async {
    backend.legacyNotFound = true;
    await run(tester, () async {
      await pumpAtWidth(tester, _app(const ForgotPasswordScreen()), width: 390);
      await tester.enterText(find.byKey(const Key('forgot_password_email')), 'nobody@example.com');
      await tapKey(tester, 'send_reset_code_button');
      expect(find.byType(VerifyResetCodeScreen), findsOneWidget);
      expect(find.textContaining('could not find'), findsNothing);
      expect(find.textContaining(RegExp(r'^Resend Code \(\d+s\)$')), findsOneWidget);
      await tester.pump(const Duration(seconds: 61));
    });
  });

  testWidgets('the checklist and strength follow the typing', (tester) async {
    await pumpAtWidth(tester, _app(const ResetPasswordScreen(email: 'zenaida54@gmail.com', resetToken: 't')), width: 390);
    expect(find.text('ze*****54@gmail.com'), findsOneWidget);
    Future<void> type(String value) async {
      await tester.enterText(find.byKey(const Key('new_password_field')), value);
      await tester.pump();
    }

    bool met(String rule) => find.byKey(Key('password_rule_${rule}_met')).evaluate().isNotEmpty;

    await type('abc');
    expect(met('lowercase'), isTrue);
    expect(met('uppercase'), isFalse);
    expect(met('length'), isFalse);
    expect(find.text('Weak'), findsOneWidget);

    await type('Zenaida54#x');
    expect(met('notEmailName'), isFalse, reason: 'contains "zenaida54"');

    await type('Kalabasa#2027');
    for (final rule in ['length', 'uppercase', 'lowercase', 'number', 'special', 'noEdgeSpaces', 'notEmailName']) {
      expect(met(rule), isTrue, reason: rule);
    }
    expect(find.text('Strong'), findsOneWidget);
    await type('Kalab#27x');
    expect(find.text('Fair'), findsOneWidget);
    await type(' Kalab#27x');
    expect(met('noEdgeSpaces'), isFalse);

    // Valid and matching: the button turns on.
    await type('Kalabasa#2027');
    await tester.enterText(find.byKey(const Key('confirm_new_password_field')), 'Kalabasa#2027');
    await tester.pump();
    expect(find.text('Passwords do not match'), findsNothing);
    expect(_resetButton(tester).onPressed, isNotNull);
  });

  testWidgets('network errors are explained', (tester) async {
    backend.offline = true;
    await run(tester, () async {
      await pumpAtWidth(tester, _app(const ForgotPasswordScreen(initialEmail: _email)), width: 390);
      await tapKey(tester, 'send_reset_code_button');
      expect(find.byKey(const Key('password_reset_error')), findsOneWidget);
      expect(find.textContaining('connection'), findsOneWidget);
    });
  });

  testWidgets('wrong, over-guessed and expired codes', (tester) async {
    await run(tester, () async {
      await pumpAtWidth(tester, _app(const VerifyResetCodeScreen(email: _email)), width: 390);
      final verify = find.byKey(const Key('verify_reset_code_button'));

      await tester.enterText(find.byKey(const Key('reset_code_field')), '12345');
      await _settle(tester);
      expect(tester.widget<ElevatedButton>(find.descendant(of: verify, matching: find.byType(ElevatedButton))).onPressed, isNull);

      await tester.enterText(find.byKey(const Key('reset_code_field')), '000000');
      await tapKey(tester, 'verify_reset_code_button');
      for (final t in tester.widgetList<Text>(find.byType(Text))) { debugPrint('TEXT ${t.data}'); }
      expect(find.text('That code is not correct. 4 tries left.'), findsOneWidget);

      backend.attemptsLeft = 1;
      await tester.enterText(find.byKey(const Key('reset_code_field')), '000000');
      await tapKey(tester, 'verify_reset_code_button');
      expect(find.text('Too many incorrect attempts. Please request a new code.'), findsOneWidget);

      backend.attemptsLeft = 5;
      backend.codeExpired = true;
      await tester.enterText(find.byKey(const Key('reset_code_field')), '123456');
      await tapKey(tester, 'verify_reset_code_button');
      expect(find.text('This code has expired. Please request a new one.'), findsOneWidget);
      expect(find.byType(ResetPasswordScreen), findsNothing);
    });
  });

  testWidgets('resend waits for the countdown and respects the server cooldown', (tester) async {
    await run(tester, () async {
      await pumpAtWidth(tester, _app(const VerifyResetCodeScreen(email: _email, initialCooldown: 3)), width: 390);
      expect(find.text('Resend Code (3s)'), findsOneWidget);
      await tester.tap(find.byKey(const Key('resend_reset_code_button')));
      await _settle(tester);
      expect(backend.calls, isEmpty);

      await tester.pump(const Duration(seconds: 3));
      expect(find.text('Resend Code'), findsOneWidget);
      await tapKey(tester, 'resend_reset_code_button');
      expect(backend.calls, ['/api/auth/password-reset/request/']);
      expect(find.textContaining(RegExp(r'^Resend Code \(59s\)$')), findsOneWidget);

      // Server still in its cooldown (e.g. another device asked): its wait wins.
      await tester.pump(const Duration(seconds: 61));
      await tapKey(tester, 'resend_reset_code_button');
      expect(find.text('Please wait 42 seconds before requesting another code.'), findsOneWidget);
      expect(find.textContaining('Resend Code (4'), findsOneWidget);
      await tester.pump(const Duration(seconds: 43));
    });
  });

  testWidgets('a spent or expired reset offers a new code; server refusals are explained', (tester) async {
    await run(tester, () async {
      await pumpAtWidth(tester, _app(const ResetPasswordScreen(email: _email, resetToken: 'proof-1')), width: 390);
      // Passes the app's rules but the backend refuses it.
      await tester.enterText(find.byKey(const Key('new_password_field')), 'Password#123');
      await tester.enterText(find.byKey(const Key('confirm_new_password_field')), 'Password#123');
      await tapKey(tester, 'reset_password_button');
      expect(find.text('This password is too common.'), findsOneWidget);

      backend.tokenUsed = true;
      await tester.enterText(find.byKey(const Key('new_password_field')), _newPassword);
      await tester.enterText(find.byKey(const Key('confirm_new_password_field')), _newPassword);
      await tapKey(tester, 'reset_password_button');
      expect(find.text('This reset has expired or was already used. Please request a new code.'), findsOneWidget);
      expect(find.byKey(const Key('restart_reset_button')), findsOneWidget);
    });
  });

  testWidgets('password visibility toggles', (tester) async {
    await pumpAtWidth(tester, _app(const ResetPasswordScreen(email: _email, resetToken: 't')), width: 390);
    EditableText field(String key) => tester.widget<EditableText>(
        find.descendant(of: find.byKey(Key(key)), matching: find.byType(EditableText)));
    expect(field('new_password_field').obscureText, isTrue);
    expect(field('confirm_new_password_field').obscureText, isTrue);
    await tester.tap(find.byTooltip('Show password').first);
    await tester.tap(find.byTooltip('Show password').last);
    await tester.pump();
    expect(field('new_password_field').obscureText, isFalse);
    expect(field('confirm_new_password_field').obscureText, isFalse);
  });

  for (final dark in [false, true]) {
    testWidgets('every step renders in ${dark ? 'dark' : 'light'} mode at phone and tablet widths', (tester) async {
      for (final width in [320.0, 390.0, 768.0]) {
        for (final screen in <Widget>[
          const ForgotPasswordScreen(initialEmail: _email),
          const VerifyResetCodeScreen(email: 'a.very.long.address.for.testing@bagsakani-cooperative.example.com'),
          const ResetPasswordScreen(email: _email, resetToken: 't'),
        ]) {
          await pumpAtWidth(tester, _app(screen, dark: dark), width: width);
          expect(tester.takeException(), isNull, reason: '${screen.runtimeType} at $width');
          final scaffold = tester.widget<Scaffold>(find.byType(Scaffold).first);
          expect(scaffold.backgroundColor, AppColors.primaryBackground);
          await tester.pumpWidget(const SizedBox());
          await tester.pump(const Duration(seconds: 61));
        }
      }
    });
  }
}
