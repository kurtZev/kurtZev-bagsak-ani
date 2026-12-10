import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:bagsak_ani/screens/auth/login_screen.dart';
import 'package:bagsak_ani/screens/auth/register_screen.dart';
import 'package:bagsak_ani/screens/auth/verify_email_screen.dart';
import 'package:bagsak_ani/screens/simple/simple_home_screen.dart';
import 'package:bagsak_ani/screens/seller/become_a_seller_screen.dart';
import 'package:bagsak_ani/services/api_service.dart';
import 'package:bagsak_ani/services/auth_provider.dart';
import 'package:bagsak_ani/services/cart_service.dart';
import 'package:bagsak_ani/services/notification_service.dart';
import 'package:bagsak_ani/theme/app_theme.dart';
import 'package:bagsak_ani/widgets/adult_terms_line.dart';

import 'responsive_overflow_test.dart' show installFakeImageHttp, kTestWidths, pumpAtWidth;

/// Answers like the backend would: a registered email is refused (409);
/// otherwise the account is created unverified and Supabase emails a
/// confirmation link. Only after the link was opened does the verification
/// screen get a session. Every new account is a buyer (owner 2026-12-10:
/// no Buyer/Seller choice and no date of birth at sign-up).
class _RecordingAuth extends AuthProvider {
  _RecordingAuth({this.registeredEmails = const {}});

  final Set<String> registeredEmails;
  final List<String> names = [];
  final List<String?> proofs = [];
  String? _pendingEmail;
  String? _pendingName;
  bool linkOpened = false;
  int linksSent = 0;
  int cancels = 0;

  int emailChecks = 0;

  @override
  bool get verificationEmailSent => true;

  @override
  Future<void> checkEmailAvailable(String email) async {
    emailChecks++;
    if (registeredEmails.contains(email.trim().toLowerCase())) {
      throw ApiException(
        'This email is already registered. Please log in or use a different email.',
        statusCode: 409,
        data: {'error_code': 'EMAIL_ALREADY_REGISTERED'},
      );
    }
  }

  @override
  Future<RegistrationOutcome> registerAccount({
    required String name,
    required String email,
    required String password,
    required String passwordConfirm,
    String? emailVerificationToken,
  }) async {
    final key = email.trim().toLowerCase();
    if (registeredEmails.contains(key)) {
      throw ApiException(
        'This email is already registered. Please log in or use a different email.',
        statusCode: 409,
        data: {'error_code': 'EMAIL_ALREADY_REGISTERED'},
      );
    }
    names.add(name);
    proofs.add(emailVerificationToken);
    _pendingEmail = key;
    _pendingName = name;
    linksSent++;
    return RegistrationOutcome.verifyEmail;
  }

  @override
  Future<void> resendVerificationEmail() async => linksSent++;

  @override
  Future<void> cancelEmailVerification() async => cancels++;

  @override
  Future<void> completeEmailVerification(String email) async {
    if (!linkOpened) throw EmailVerificationRequired(email, verificationSent: true);
    debugSeedUserData({
      'id': 7,
      'name': _pendingName,
      'email': _pendingEmail,
      'role': AccountRole.buyer,
      'is_seller': false,
      'has_seller_profile': false,
      'seller_status': 'NONE',
    });
  }
}

Widget _app(AuthProvider auth) => MultiProvider(
      providers: [
        ChangeNotifierProvider<AuthProvider>.value(value: auth),
        ChangeNotifierProvider<CartService>.value(value: cartService),
        ChangeNotifierProvider<NotificationService>.value(value: notificationService),
      ],
      child: MaterialApp(
        theme: AppTheme.light(),
        builder: (context, app) => AppTheme.comfortText(context, app ?? const SizedBox.shrink()),
        home: const RegisterScreen(),
      ),
    );

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 150));
  }
}

Future<void> _fillAndSubmit(
  WidgetTester tester, {
  String email = 'juan@example.com',
}) async {
  final fields = find.byType(TextFormField);
  await tester.enterText(fields.at(0), 'Juan Dela Cruz');
  await tester.enterText(fields.at(1), email);
  await tester.enterText(fields.at(2), 'Harvest#2026x');
  await tester.enterText(fields.at(3), 'Harvest#2026x');
  final submit = find.widgetWithText(ElevatedButton, 'Create account');
  await tester.ensureVisible(submit);
  await tester.tap(submit);
  await _settle(tester);
}

final _verifiedButton = find.text("I've verified my email");

/// "Resend email (59s)" while the cooldown runs.
final _counting = RegExp(r'^Resend email \(\d+s\)$');

final _resendButton = find.ancestor(
  of: find.textContaining(RegExp(r'^Resend email')),
  matching: find.byWidgetPredicate((w) => w is OutlinedButton),
);

/// Lets the cooldown run out so no timer is left pending.
Future<void> _finishCooldown(WidgetTester tester) => tester.pump(const Duration(seconds: 61));

/// The whole sign-up: form, the user opens the link, then continues.
Future<void> _signUp(WidgetTester tester, _RecordingAuth auth) async {
  await _fillAndSubmit(tester);
  auth.linkOpened = true;
  await tester.tap(_verifiedButton);
  await _settle(tester);
  await _finishCooldown(tester);
}

void main() {
  installFakeImageHttp();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('one simple form: no Buyer/Seller choice and no date of birth', (tester) async {
    await pumpAtWidth(tester, _app(_RecordingAuth()), width: 390);

    // Name, email, password, confirm password. Nothing else to fill in.
    expect(find.byType(TextFormField), findsNWidgets(4));
    expect(find.text('I want to'), findsNothing);
    expect(find.text('Buyer'), findsNothing);
    expect(find.text('Seller'), findsNothing);
    expect(find.byKey(const ValueKey('register-birth-date')), findsNothing);
    expect(find.textContaining('birth'), findsNothing);

    // The 18+ rule is one plain line with the Terms and Privacy links.
    expect(find.byType(AdultTermsLine), findsOneWidget);
    expect(find.textContaining('18 or older', findRichText: true), findsOneWidget);
  });

  testWidgets('the 18+ line opens the Terms', (tester) async {
    await pumpAtWidth(tester, _app(_RecordingAuth()), width: 390);
    final line = tester.widget<Text>(find.byKey(const ValueKey('adult-terms-line')));
    final spans = <InlineSpan>[];
    line.textSpan!.visitChildren((span) {
      spans.add(span);
      return true;
    });
    final terms = spans.whereType<TextSpan>().firstWhere((s) => s.text == 'Terms');
    (terms.recognizer! as TapGestureRecognizer).onTap!();
    await _settle(tester);
    expect(find.byType(RegisterScreen), findsNothing, reason: 'the Terms page is on top');
  });

  testWidgets('sign-up creates a buyer and opens the one home', (tester) async {
    final auth = _RecordingAuth();
    await pumpAtWidth(tester, _app(auth), width: 390);
    await _signUp(tester, auth);

    expect(auth.names, ['Juan Dela Cruz']);
    expect(auth.accountRole, AccountRole.buyer);
    expect(find.byType(SimpleHomeScreen), findsOneWidget);
    expect(find.byType(BecomeASellerScreen), findsNothing);
  });

  testWidgets('a new account taps Sell and gets the seller setup', (tester) async {
    final auth = _RecordingAuth();
    await pumpAtWidth(tester, _app(auth), width: 390);
    await _signUp(tester, auth);

    final sell = find.text('Sell');
    await tester.ensureVisible(sell.first);
    await tester.tap(sell.first);
    await _settle(tester);
    expect(find.byType(BecomeASellerScreen), findsOneWidget);

    // Leaving the setup goes back to the home, not a blank screen.
    final navigator = tester.state<NavigatorState>(find.byType(Navigator).first);
    navigator.pop();
    await _settle(tester);
    expect(find.byType(SimpleHomeScreen), findsOneWidget);
    expect(find.byType(RegisterScreen), findsNothing);
  });

  group('email ownership (Supabase confirmation link)', () {
    testWidgets('no session until the emailed link is opened', (tester) async {
      final auth = _RecordingAuth();
      await pumpAtWidth(tester, _app(auth), width: 390);
      await _fillAndSubmit(tester, email: 'Juan@Example.com');

      // Sent without a code proof: the link is the proof.
      expect(auth.proofs, [null]);
      expect(auth.linksSent, 1);
      expect(find.byType(VerifyEmailScreen), findsOneWidget);
      expect(find.text('juan@example.com'), findsOneWidget);
      expect(find.text('We sent a verification link to'), findsOneWidget);
      expect(find.textContaining(_counting), findsOneWidget);
      expect(auth.isLoggedIn, isFalse);

      // Tapping on before opening the link explains what to do.
      await tester.tap(_verifiedButton);
      await _settle(tester);
      expect(find.textContaining('not verified yet'), findsOneWidget);
      expect(find.byType(VerifyEmailScreen), findsOneWidget);
      expect(find.byType(SimpleHomeScreen), findsNothing);

      auth.linkOpened = true;
      await tester.tap(_verifiedButton);
      await _settle(tester);
      expect(find.byType(SimpleHomeScreen), findsOneWidget);
      await _finishCooldown(tester);
    });

    testWidgets('resend is disabled during the cooldown', (tester) async {
      final auth = _RecordingAuth();
      await pumpAtWidth(tester, _app(auth), width: 390);
      await _fillAndSubmit(tester);

      expect(find.textContaining(_counting), findsOneWidget);
      expect(tester.widget<ButtonStyleButton>(_resendButton).onPressed, isNull);
      await _finishCooldown(tester);
      expect(find.text('Resend email'), findsOneWidget);
      expect(tester.widget<ButtonStyleButton>(_resendButton).onPressed, isNotNull);
      await tester.tap(_resendButton);
      await _settle(tester);
      expect(auth.linksSent, 2);
      expect(find.text('We sent a new verification link to'), findsOneWidget);
      expect(find.textContaining(_counting), findsOneWidget);
      await _finishCooldown(tester);
    });

    testWidgets('"Back to login" closes the pending sign-in and opens login', (tester) async {
      final auth = _RecordingAuth();
      await pumpAtWidth(tester, _app(auth), width: 390);
      await _fillAndSubmit(tester);
      await tester.tap(find.text('Back to login'));
      await _settle(tester);

      expect(auth.cancels, 1);
      expect(find.byType(VerifyEmailScreen), findsNothing);
      expect(find.byType(LoginScreen), findsOneWidget);
      expect(find.widgetWithText(TextFormField, 'juan@example.com'), findsOneWidget);
      await _finishCooldown(tester);
    });

    testWidgets('a registered email offers Log in and Forgot password', (tester) async {
      final auth = _RecordingAuth(registeredEmails: {'juan@example.com'});
      await pumpAtWidth(tester, _app(auth), width: 390);
      await _fillAndSubmit(tester);

      expect(find.text('Email already registered'), findsOneWidget);
      expect(find.text('This email is already registered. Please log in or use a different email.'),
          findsOneWidget);
      expect(find.text('Forgot password'), findsOneWidget);
      expect(find.text('Use a different email'), findsOneWidget);
      expect(find.byType(VerifyEmailScreen), findsNothing);
      expect(auth.emailChecks, 1);
      expect(auth.names, isEmpty, reason: 'stopped by the check, before creating anything');
      expect(auth.linksSent, 0);

      await tester.tap(find.widgetWithText(ElevatedButton, 'Log in'));
      await _settle(tester);
      expect(find.byType(LoginScreen), findsOneWidget);
      expect(find.widgetWithText(TextFormField, 'juan@example.com'), findsOneWidget);
    });
  });

  testWidgets('the sign-up form fits every phone and tablet width', (tester) async {
    for (final width in kTestWidths) {
      await pumpAtWidth(tester, _app(_RecordingAuth()), width: width);
      expect(tester.takeException(), isNull, reason: 'overflow at $width');
    }
  });
}
