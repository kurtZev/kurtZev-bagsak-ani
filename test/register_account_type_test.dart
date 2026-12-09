import 'dart:ui' show Tristate;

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
import 'package:bagsak_ani/utils/age_gate.dart';

import 'responsive_overflow_test.dart' show installFakeImageHttp, kTestWidths, pumpAtWidth;

/// Records the chosen role and answers like the backend would: a registered
/// email is refused (409); otherwise the account is created unverified and
/// Firebase "emails" a verification link. Only after the link was opened
/// does the verification screen get a session, whose user payload carries
/// the role that was stored.
class _RecordingAuth extends AuthProvider {
  _RecordingAuth({this.registeredEmails = const {}});

  final Set<String> registeredEmails;
  final List<String> roles = [];
  final List<String?> proofs = [];
  final List<String> birthDates = [];
  String? _pendingEmail;
  String? _pendingRole;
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
    required String role,
    required String birthDate,
    String? emailVerificationToken,
  }) async {
    birthDates.add(birthDate);
    final key = email.trim().toLowerCase();
    if (registeredEmails.contains(key)) {
      throw ApiException(
        'This email is already registered. Please log in or use a different email.',
        statusCode: 409,
        data: {'error_code': 'EMAIL_ALREADY_REGISTERED'},
      );
    }
    roles.add(role);
    proofs.add(emailVerificationToken);
    _pendingEmail = key;
    _pendingRole = role;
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
      'role': _pendingRole,
      'is_seller': false,
      'has_seller_profile': false,
      'seller_status': 'NONE',
    });
  }
}

/// The backend refusing the birth date as under 18.
class _UnderageAuth extends _RecordingAuth {
  @override
  Future<RegistrationOutcome> registerAccount({
    required String name,
    required String email,
    required String password,
    required String passwordConfirm,
    required String role,
    required String birthDate,
    String? emailVerificationToken,
  }) async {
    throw ApiException(
      'You must be at least 18 years old to create a BagsakAni account.',
      statusCode: 403,
      data: {'error_code': 'UNDERAGE'},
    );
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
  String birthDate = '1990-05-17',
}) async {
  final fields = find.byType(TextFormField);
  await tester.enterText(fields.at(0), 'Juan Dela Cruz');
  await tester.enterText(fields.at(1), birthDate);
  await tester.enterText(fields.at(2), email);
  await tester.enterText(fields.at(3), 'Harvest#2026x');
  await tester.enterText(fields.at(4), 'Harvest#2026x');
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

/// Semantics flags are booleans or [Tristate]s depending on the SDK.
bool _on(Object? flag) => flag == true || flag == Tristate.isTrue;

bool _selected(WidgetTester tester, String type) => _on(
    tester.getSemantics(find.bySemanticsLabel(RegExp('^$type account'))).flagsCollection.isSelected);

void main() {
  installFakeImageHttp();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('18+ age gate', () {
    String yearsAgo(int years, {int plusDays = 0}) {
      final now = DateTime.now();
      return AgeGate.apiDate(DateTime(now.year - years, now.month, now.day + plusDays));
    }

    testWidgets('an adult birth date is sent with the sign-up', (tester) async {
      final auth = _RecordingAuth();
      await pumpAtWidth(tester, _app(auth), width: 390);
      await _fillAndSubmit(tester, birthDate: yearsAgo(18));
      expect(auth.birthDates, [yearsAgo(18)]);
    });

    testWidgets('under 18 creates nothing and stays blocked on this device', (tester) async {
      final auth = _RecordingAuth();
      await pumpAtWidth(tester, _app(auth), width: 390);
      await _fillAndSubmit(tester, birthDate: yearsAgo(18, plusDays: 1));

      expect(auth.birthDates, isEmpty);
      expect(find.byKey(const ValueKey('register-age-blocked')), findsOneWidget);
      // The cutoff is never shown on the form itself.
      expect(find.textContaining('18'), findsNothing);
      expect(await AgeGate.isBlocked(), isTrue);

      // Opening sign-up again (another date would be the next try) stays blocked.
      await tester.pumpWidget(const SizedBox());
      await pumpAtWidth(tester, _app(_RecordingAuth()), width: 390);
      await _settle(tester);
      expect(find.byKey(const ValueKey('register-age-blocked')), findsOneWidget);
      expect(find.byType(TextFormField), findsNothing);
    });

    testWidgets('a server UNDERAGE refusal also blocks the device', (tester) async {
      final auth = _UnderageAuth();
      await pumpAtWidth(tester, _app(auth), width: 390);
      await _fillAndSubmit(tester);
      expect(find.byKey(const ValueKey('register-age-blocked')), findsOneWidget);
      expect(await AgeGate.isBlocked(), isTrue);
    });

    testWidgets('an empty or impossible birth date is refused by the form', (tester) async {
      final auth = _RecordingAuth();
      await pumpAtWidth(tester, _app(auth), width: 390);
      await _fillAndSubmit(tester, birthDate: '2001-02-30');
      expect(find.text('Enter a valid date as YYYY-MM-DD'), findsOneWidget);
      expect(auth.birthDates, isEmpty);
      expect(await AgeGate.isBlocked(), isFalse);
    });
  });

  testWidgets('shows both account types with Buyer selected by default', (tester) async {
    await pumpAtWidth(tester, _app(_RecordingAuth()), width: 390);

    expect(find.text('I want to'), findsOneWidget);
    expect(find.text('Buyer'), findsOneWidget);
    expect(find.text('Buy products from local sellers'), findsOneWidget);
    expect(find.text('Seller'), findsOneWidget);
    expect(find.text('Sell your products on BagsakAni'), findsOneWidget);

    expect(_selected(tester, 'Buyer'), isTrue);
    expect(_selected(tester, 'Seller'), isFalse);
    final buyer = tester.getSemantics(find.bySemanticsLabel(RegExp('^Buyer account')));
    expect(_on(buyer.flagsCollection.isInMutuallyExclusiveGroup), isTrue);
  });

  testWidgets('only one type can be selected at a time', (tester) async {
    await pumpAtWidth(tester, _app(_RecordingAuth()), width: 390);

    await tester.tap(find.text('Seller'));
    await tester.pump();
    expect(_selected(tester, 'Seller'), isTrue);
    expect(_selected(tester, 'Buyer'), isFalse);
    expect(find.textContaining('farm or shop details'), findsOneWidget);

    await tester.tap(find.text('Buyer'));
    await tester.pump();
    expect(_selected(tester, 'Buyer'), isTrue);
    expect(_selected(tester, 'Seller'), isFalse);
    expect(find.textContaining('farm or shop details'), findsNothing);
  });

  testWidgets('buyer sign-up sends BUYER and opens the buyer home', (tester) async {
    final auth = _RecordingAuth();
    await pumpAtWidth(tester, _app(auth), width: 390);
    await _signUp(tester, auth);

    expect(auth.roles, [AccountRole.buyer]);
    expect(find.byType(SimpleHomeScreen), findsOneWidget);
    expect(find.byType(BecomeASellerScreen), findsNothing);
  });

  testWidgets('seller sign-up sends SELLER and opens the seller setup', (tester) async {
    final auth = _RecordingAuth();
    await pumpAtWidth(tester, _app(auth), width: 390);
    await tester.tap(find.text('Seller'));
    await tester.pump();
    await _signUp(tester, auth);

    expect(auth.roles, [AccountRole.seller]);
    expect(find.byType(BecomeASellerScreen), findsOneWidget);

    // Leaving the setup lands on the buyer home, not a blank screen.
    final navigator = tester.state<NavigatorState>(find.byType(Navigator).first);
    navigator.pop();
    await _settle(tester);
    expect(find.byType(SimpleHomeScreen), findsOneWidget);
    expect(find.byType(RegisterScreen), findsNothing);
  });

  group('email ownership (Firebase verification link)', () {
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
      expect(auth.roles, isEmpty, reason: 'stopped by the check, before creating anything');
      expect(auth.linksSent, 0);

      await tester.tap(find.widgetWithText(ElevatedButton, 'Log in'));
      await _settle(tester);
      expect(find.byType(LoginScreen), findsOneWidget);
      expect(find.widgetWithText(TextFormField, 'juan@example.com'), findsOneWidget);
    });
  });

  testWidgets('the account type section fits every phone and tablet width', (tester) async {
    for (final width in kTestWidths) {
      await pumpAtWidth(tester, _app(_RecordingAuth()), width: width);
      expect(tester.takeException(), isNull, reason: 'overflow at $width');
    }
  });
}
