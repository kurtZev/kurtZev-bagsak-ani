import 'dart:ui' show Tristate;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:bagsak_ani/screens/auth/login_screen.dart';
import 'package:bagsak_ani/screens/auth/register_screen.dart';
import 'package:bagsak_ani/screens/auth/verify_email_screen.dart';
import 'package:bagsak_ani/screens/home/home_screen.dart';
import 'package:bagsak_ani/screens/seller/become_a_seller_screen.dart';
import 'package:bagsak_ani/services/api_service.dart';
import 'package:bagsak_ani/services/auth_provider.dart';
import 'package:bagsak_ani/services/cart_service.dart';
import 'package:bagsak_ani/services/notification_service.dart';
import 'package:bagsak_ani/theme/app_theme.dart';

import 'responsive_overflow_test.dart' show installFakeImageHttp, kTestWidths, pumpAtWidth;

const _code = '482913';

/// Records the chosen role and answers like the backend would: a code is
/// "emailed", the right one yields a proof, and the signed-in user payload
/// carries the role that was stored.
class _RecordingAuth extends AuthProvider {
  _RecordingAuth({this.registeredEmails = const {}});

  final Set<String> registeredEmails;
  final List<String> roles = [];
  final List<String> codesSentTo = [];
  final List<String> proofs = [];

  @override
  Future<int> sendRegistrationCode(String email) async {
    if (registeredEmails.contains(email)) {
      throw ApiException(
        'This email is already registered. Please log in or use a different email.',
        statusCode: 409,
        data: {'error_code': 'EMAIL_ALREADY_REGISTERED'},
      );
    }
    codesSentTo.add(email);
    return 60;
  }

  @override
  Future<String> verifyRegistrationCode({required String email, required String code}) async {
    if (code != _code) {
      throw ApiException('That code is not correct.', statusCode: 400,
          data: {'error_code': 'INVALID_CODE', 'attempts_remaining': 4});
    }
    return 'proof|$email';
  }

  @override
  Future<RegistrationOutcome> registerAccount({
    required String name,
    required String email,
    required String password,
    required String passwordConfirm,
    required String role,
    required String emailVerificationToken,
  }) async {
    roles.add(role);
    proofs.add(emailVerificationToken);
    debugSeedUserData({
      'id': 7,
      'name': name,
      'email': email,
      'role': role,
      'is_seller': false,
      'has_seller_profile': false,
      'seller_status': 'NONE',
    });
    return RegistrationOutcome.signedIn;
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

Future<void> _fillAndSubmit(WidgetTester tester, {String email = 'juan@example.com'}) async {
  final fields = find.byType(TextFormField);
  await tester.enterText(fields.at(0), 'Juan Dela Cruz');
  await tester.enterText(fields.at(1), email);
  await tester.enterText(fields.at(2), 'Harvest2026x');
  await tester.enterText(fields.at(3), 'Harvest2026x');
  final submit = find.widgetWithText(ElevatedButton, 'Create account');
  await tester.ensureVisible(submit);
  await tester.tap(submit);
  await _settle(tester);
}

Future<void> _enterCode(WidgetTester tester, String code) async {
  await tester.enterText(find.byKey(const Key('verification_code_field')), code);
  await _settle(tester);
}

/// "Resend code (59s)" while the cooldown runs.
final _counting = RegExp(r'^Resend code \(\d+s\)$');

final _resendButton = find.ancestor(
  of: find.textContaining(RegExp(r'^Resend code')),
  matching: find.byWidgetPredicate((w) => w is OutlinedButton),
);

/// The whole sign-up: form, then the emailed code.
Future<void> _signUp(WidgetTester tester) async {
  await _fillAndSubmit(tester);
  await _enterCode(tester, _code);
}

/// Semantics flags are booleans or [Tristate]s depending on the SDK.
bool _on(Object? flag) => flag == true || flag == Tristate.isTrue;

bool _selected(WidgetTester tester, String type) => _on(
    tester.getSemantics(find.bySemanticsLabel(RegExp('^$type account'))).flagsCollection.isSelected);

void main() {
  installFakeImageHttp();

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
    await _signUp(tester);

    expect(auth.roles, [AccountRole.buyer]);
    expect(find.byType(HomeScreen), findsOneWidget);
    expect(find.byType(BecomeASellerScreen), findsNothing);
  });

  testWidgets('seller sign-up sends SELLER and opens the seller setup', (tester) async {
    final auth = _RecordingAuth();
    await pumpAtWidth(tester, _app(auth), width: 390);
    await tester.tap(find.text('Seller'));
    await tester.pump();
    await _signUp(tester);

    expect(auth.roles, [AccountRole.seller]);
    expect(find.byType(BecomeASellerScreen), findsOneWidget);

    // Leaving the setup lands on the buyer home, not a blank screen.
    final navigator = tester.state<NavigatorState>(find.byType(Navigator).first);
    navigator.pop();
    await _settle(tester);
    expect(find.byType(HomeScreen), findsOneWidget);
    expect(find.byType(RegisterScreen), findsNothing);
  });

  group('email ownership', () {
    testWidgets('no account until the emailed code is entered', (tester) async {
      final auth = _RecordingAuth();
      await pumpAtWidth(tester, _app(auth), width: 390);
      await _fillAndSubmit(tester, email: 'Juan@Example.com');

      expect(auth.codesSentTo, ['juan@example.com']);
      expect(auth.roles, isEmpty, reason: 'nothing is created before verification');
      expect(find.byType(VerifyEmailScreen), findsOneWidget);
      expect(find.text('juan@example.com'), findsOneWidget);
      expect(find.textContaining(_counting), findsOneWidget);

      await _enterCode(tester, _code);
      expect(auth.proofs, ['proof|juan@example.com']);
      expect(find.byType(HomeScreen), findsOneWidget);
    });

    testWidgets('a wrong code is explained and nothing is created', (tester) async {
      final auth = _RecordingAuth();
      await pumpAtWidth(tester, _app(auth), width: 390);
      await _fillAndSubmit(tester);
      await _enterCode(tester, '000000');

      expect(find.text('That code is not correct. 4 attempts left.'), findsOneWidget);
      expect(find.byType(VerifyEmailScreen), findsOneWidget);
      expect(auth.roles, isEmpty);

      await _enterCode(tester, _code);
      expect(auth.roles, [AccountRole.buyer]);
    });

    testWidgets('resend is disabled during the cooldown', (tester) async {
      final auth = _RecordingAuth();
      await pumpAtWidth(tester, _app(auth), width: 390);
      await _fillAndSubmit(tester);

      expect(find.textContaining(_counting), findsOneWidget);
      expect(tester.widget<ButtonStyleButton>(_resendButton).onPressed, isNull);
      await tester.pump(const Duration(seconds: 61));
      expect(find.text('Resend code'), findsOneWidget);
      expect(tester.widget<ButtonStyleButton>(_resendButton).onPressed, isNotNull);
      await tester.tap(_resendButton);
      await _settle(tester);
      expect(auth.codesSentTo, hasLength(2));
      expect(find.textContaining(_counting), findsOneWidget);

      await _enterCode(tester, _code); // leave no timer running
    });

    testWidgets('"Change email" returns to the form without creating anything', (tester) async {
      final auth = _RecordingAuth();
      await pumpAtWidth(tester, _app(auth), width: 390);
      await _fillAndSubmit(tester);
      await tester.tap(find.text('Change email'));
      await _settle(tester);

      expect(find.byType(VerifyEmailScreen), findsNothing);
      expect(find.byType(RegisterScreen), findsOneWidget);
      expect(auth.roles, isEmpty);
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
      expect(auth.roles, isEmpty);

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
