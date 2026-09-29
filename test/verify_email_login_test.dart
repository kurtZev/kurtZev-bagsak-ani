import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:bagsak_ani/screens/auth/verify_email_screen.dart';
import 'package:bagsak_ani/screens/home/home_screen.dart';
import 'package:bagsak_ani/services/api_service.dart';
import 'package:bagsak_ani/services/auth_provider.dart';
import 'package:bagsak_ani/services/cart_service.dart';
import 'package:bagsak_ani/services/notification_service.dart';
import 'package:bagsak_ani/theme/app_theme.dart';

import 'responsive_overflow_test.dart' show installFakeImageHttp, kTestWidths, pumpAtWidth;

const _code = '482913';

/// An existing account whose email is not verified: the right code verifies
/// it, and only then does the login succeed.
class _UnverifiedAccountAuth extends AuthProvider {
  bool verified = false;
  bool failNextLogin = false;
  final List<String> confirmedCodes = [];
  final List<String> loginPasswords = [];
  int codesSent = 0;

  @override
  Future<int> sendLoginVerificationCode(String email) async {
    codesSent++;
    return 60;
  }

  @override
  Future<void> confirmLoginVerificationCode({required String email, required String code}) async {
    confirmedCodes.add(code);
    if (code != _code) {
      throw ApiException('That code is not correct.', statusCode: 400,
          data: {'error_code': 'INVALID_CODE', 'attempts_remaining': 4});
    }
    verified = true;
  }

  @override
  Future<void> login({required String email, required String password}) async {
    loginPasswords.add(password);
    if (failNextLogin) {
      failNextLogin = false;
      throw NetworkException();
    }
    if (!verified) throw EmailVerificationRequired(email, verificationSent: true);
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

Widget _app(AuthProvider auth, {bool codeSent = true}) => MultiProvider(
      providers: [
        ChangeNotifierProvider<AuthProvider>.value(value: auth),
        ChangeNotifierProvider<CartService>.value(value: cartService),
        ChangeNotifierProvider<NotificationService>.value(value: notificationService),
      ],
      child: MaterialApp(
        theme: AppTheme.light(),
        home: VerifyEmailScreen.login(email: 'juan@example.com', password: 'Secret123!', codeSent: codeSent),
      ),
    );

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 150));
  }
}

Future<void> _enterCode(WidgetTester tester, String code) async {
  await tester.enterText(find.byKey(const Key('verification_code_field')), code);
  await _settle(tester);
}

void main() {
  installFakeImageHttp();

  testWidgets('verifies with the code, then logs in and opens the app', (tester) async {
    final auth = _UnverifiedAccountAuth();
    await pumpAtWidth(tester, _app(auth), width: 390);
    expect(find.text('juan@example.com'), findsOneWidget);
    expect(find.text('Back to login'), findsOneWidget);

    await _enterCode(tester, '000000');
    expect(find.text('That code is not correct. 4 attempts left.'), findsOneWidget);
    expect(auth.loginPasswords, isEmpty, reason: 'no login before the email is verified');

    await _enterCode(tester, _code);
    expect(auth.confirmedCodes, ['000000', _code]);
    expect(auth.loginPasswords, ['Secret123!']);
    expect(find.byType(HomeScreen), findsOneWidget);
  });

  testWidgets('a failed login after verifying retries the login only', (tester) async {
    final auth = _UnverifiedAccountAuth()..failNextLogin = true;
    await pumpAtWidth(tester, _app(auth), width: 390);

    await _enterCode(tester, _code);
    expect(find.textContaining('Your email is verified, but we could not log you in.'), findsOneWidget);
    expect(find.text('Log in'), findsOneWidget);

    await tester.tap(find.text('Log in'));
    await _settle(tester);
    expect(auth.confirmedCodes, [_code], reason: 'the spent code is not sent again');
    expect(auth.loginPasswords, hasLength(2));
    expect(find.byType(HomeScreen), findsOneWidget);
  });

  testWidgets('when no code could be sent, resend is offered at once', (tester) async {
    final auth = _UnverifiedAccountAuth();
    await pumpAtWidth(tester, _app(auth, codeSent: false), width: 390);
    expect(find.textContaining('could not send a code'), findsOneWidget);

    await tester.tap(find.text('Resend code'));
    await _settle(tester);
    expect(auth.codesSent, 1);
    expect(find.textContaining(RegExp(r'^Resend code \(\d+s\)$')), findsOneWidget);

    await _enterCode(tester, _code); // leave no timer running
  });

  testWidgets('fits every phone and tablet width', (tester) async {
    for (final width in kTestWidths) {
      await pumpAtWidth(tester, _app(_UnverifiedAccountAuth(), codeSent: false), width: width);
      expect(tester.takeException(), isNull, reason: 'overflow at $width');
    }
  });
}
