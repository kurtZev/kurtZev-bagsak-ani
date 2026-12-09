import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:bagsak_ani/screens/auth/forgot_password_screen.dart';
import 'package:bagsak_ani/screens/auth/login_screen.dart';
import 'package:bagsak_ani/screens/auth/reset_password_screen.dart';
import 'package:bagsak_ani/services/auth_provider.dart';
import 'package:bagsak_ani/services/cart_service.dart';
import 'package:bagsak_ani/services/notification_service.dart';
import 'package:bagsak_ani/theme/app_colors.dart';
import 'package:bagsak_ani/theme/app_theme.dart';

import 'helpers/fake_supabase_auth.dart';
import 'responsive_overflow_test.dart' show installFakeImageHttp, pumpAtWidth;

const _email = 'juan@example.com';
const _newPassword = 'Palay#2027new';

/// Forgot password with Supabase: the email gets a link; the link opens
/// "Set a new password" (ResetPasswordScreen) already signed in.
Widget _app(Widget home, AuthProvider auth, {bool dark = false}) {
  AppColors.usePalette(dark ? AppPalette.dark : AppPalette.light);
  return MultiProvider(
    providers: [
      ChangeNotifierProvider<AuthProvider>.value(value: auth),
      ChangeNotifierProvider<CartService>.value(value: cartService),
      ChangeNotifierProvider<NotificationService>.value(value: notificationService),
    ],
    child: MaterialApp(theme: dark ? AppTheme.dark() : AppTheme.light(), home: home),
  );
}

ElevatedButton _button(WidgetTester tester, String key) => tester.widget<ElevatedButton>(find.descendant(
    of: find.byKey(Key(key)), matching: find.byType(ElevatedButton)));

ElevatedButton _resetButton(WidgetTester tester) => _button(tester, 'reset_password_button');

ElevatedButton _sendButton(WidgetTester tester) => _button(tester, 'send_reset_code_button');

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  installFakeImageHttp();

  late FakeSupabaseAuth supabase;
  late AuthProvider auth;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    supabase = FakeSupabaseAuth()..accounts[_email] = 'Harvest2026x';
    auth = AuthProvider(authService: supabase);
  });
  tearDown(() => AppColors.usePalette(AppPalette.light));

  Future<void> tapKey(WidgetTester tester, String key) async {
    await _settle(tester);
    await tester.ensureVisible(find.byKey(Key(key)));
    await tester.tap(find.byKey(Key(key)));
    await _settle(tester);
  }

  testWidgets('login -> forgot password -> link sent, same answer for any email', (tester) async {
    await pumpAtWidth(tester, _app(const LoginScreen(), auth), width: 390);
    await tester.enterText(find.byType(TextFormField).first, _email);
    await tester.ensureVisible(find.text('Forgot password?'));
    await tester.tap(find.text('Forgot password?'));
    await _settle(tester);
    expect(find.byType(ForgotPasswordScreen), findsOneWidget);

    final field = tester.widget<TextFormField>(find.byKey(const Key('forgot_password_email')));
    expect(field.controller!.text, _email);
    await tapKey(tester, 'send_reset_code_button');
    expect(supabase.resetEmails, [_email]);
    expect(find.text('Check your email'), findsOneWidget);
    expect(find.textContaining('Open the link on this phone'), findsOneWidget);
    // Sending again waits for the countdown.
    expect(_sendButton(tester).onPressed, isNull);
    await tester.pump(const Duration(seconds: 61));
    await _settle(tester);
    expect(_sendButton(tester).onPressed, isNotNull);
  });

  testWidgets('invalid emails never reach Supabase', (tester) async {
    await pumpAtWidth(tester, _app(const ForgotPasswordScreen(), auth), width: 390);
    for (final bad in ['', 'juan', 'juan@']) {
      await tester.enterText(find.byKey(const Key('forgot_password_email')), bad);
      await tapKey(tester, 'send_reset_code_button');
    }
    expect(supabase.resetEmails, isEmpty);
  });

  testWidgets('network errors and rate limits are explained', (tester) async {
    supabase.resetErrorCode = 'network-request-failed';
    await pumpAtWidth(tester, _app(const ForgotPasswordScreen(initialEmail: _email), auth), width: 390);
    await tapKey(tester, 'send_reset_code_button');
    expect(find.byKey(const Key('password_reset_error')), findsOneWidget);
    expect(find.textContaining('connection'), findsOneWidget);

    supabase.resetErrorCode = 'too-many-requests';
    await tapKey(tester, 'send_reset_code_button');
    expect(find.byKey(const Key('password_reset_error')), findsOneWidget);
  });

  test('the reset link raises the recovery event; the app asks for a new password', () async {
    // Before start-up the splash screen reads the flag; afterwards the
    // callback opens the screen.
    var opened = 0;
    auth.onPasswordRecovery = () => opened++;
    auth.startListening();
    supabase.openRecoveryLink(_email);
    expect(auth.recoveringPassword, isTrue);
    expect(opened, 0, reason: 'not started yet: the splash screen handles it');
  });

  testWidgets('set a new password from the link, then continue', (tester) async {
    supabase.openRecoveryLink(_email);
    await pumpAtWidth(tester, _app(const ResetPasswordScreen(), auth), width: 390);
    expect(find.text('Set a new password'), findsOneWidget);
    expect(find.text('j***@example.com'), findsOneWidget);

    await tester.enterText(find.byKey(const Key('new_password_field')), _newPassword);
    await tester.enterText(find.byKey(const Key('confirm_new_password_field')), _newPassword);
    await tester.pump();
    expect(_resetButton(tester).onPressed, isNotNull);
    await tapKey(tester, 'reset_password_button');

    expect(supabase.accounts[_email], _newPassword);
    expect(find.text('Password updated'), findsOneWidget);
    await tapKey(tester, 'back_to_login_button');
    expect(find.byType(LoginScreen), findsOneWidget, reason: 'no Django account in this test: log in');
  });

  testWidgets('the old password is refused with a plain sentence', (tester) async {
    supabase.accounts[_email] = 'Old#Harvest2026';
    supabase.openRecoveryLink(_email);
    await pumpAtWidth(tester, _app(const ResetPasswordScreen(), auth), width: 390);
    await tester.enterText(find.byKey(const Key('new_password_field')), 'Old#Harvest2026');
    await tester.enterText(find.byKey(const Key('confirm_new_password_field')), 'Old#Harvest2026');
    await tapKey(tester, 'reset_password_button');
    expect(find.text('Use a new password, not your old one.'), findsOneWidget);
  });

  testWidgets('the checklist and strength follow the typing', (tester) async {
    supabase.openRecoveryLink('zenaida54@gmail.com');
    await pumpAtWidth(tester, _app(const ResetPasswordScreen(), auth), width: 390);
    expect(find.text('ze*****54@gmail.com'), findsOneWidget);
    Future<void> type(String value) async {
      await tester.enterText(find.byKey(const Key('new_password_field')), value);
      await tester.pump();
    }

    bool met(String rule) => find.byKey(Key('password_rule_${rule}_met')).evaluate().isNotEmpty;

    await type('abc');
    expect(met('lowercase'), isTrue);
    expect(met('uppercase'), isFalse);
    expect(find.text('Weak'), findsOneWidget);

    await type('Zenaida54#x');
    expect(met('notEmailName'), isFalse, reason: 'contains "zenaida54"');

    await type('Kalabasa#2027');
    expect(find.text('Strong'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('confirm_new_password_field')), 'Kalabasa#2027');
    await tester.pump();
    expect(_resetButton(tester).onPressed, isNotNull);
  });

  testWidgets('password visibility toggles', (tester) async {
    await pumpAtWidth(tester, _app(const ResetPasswordScreen(), auth), width: 390);
    EditableText field(String key) => tester.widget<EditableText>(
        find.descendant(of: find.byKey(Key(key)), matching: find.byType(EditableText)));
    expect(field('new_password_field').obscureText, isTrue);
    await tester.tap(find.byTooltip('Show password').first);
    await tester.tap(find.byTooltip('Show password').last);
    await tester.pump();
    expect(field('new_password_field').obscureText, isFalse);
    expect(field('confirm_new_password_field').obscureText, isFalse);
  });

  for (final dark in [false, true]) {
    testWidgets('both screens render in ${dark ? 'dark' : 'light'} mode at phone and tablet widths', (tester) async {
      for (final width in [320.0, 390.0, 768.0]) {
        for (final screen in <Widget>[
          const ForgotPasswordScreen(initialEmail: _email),
          const ResetPasswordScreen(),
        ]) {
          await pumpAtWidth(tester, _app(screen, auth, dark: dark), width: width);
          expect(tester.takeException(), isNull, reason: '${screen.runtimeType} at $width');
          final scaffold = tester.widget<Scaffold>(find.byType(Scaffold).first);
          expect(scaffold.backgroundColor, AppColors.primaryBackground);
          await tester.pumpWidget(const SizedBox());
        }
      }
    });
  }
}
