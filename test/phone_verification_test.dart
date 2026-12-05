import 'package:bagsak_ani/screens/auth/phone_otp_screen.dart';
import 'package:bagsak_ani/screens/auth/phone_verification_screen.dart';
import 'package:bagsak_ani/services/api_service.dart';
import 'package:bagsak_ani/services/firebase_auth_service.dart';
import 'package:bagsak_ani/services/phone_verification_controller.dart';
import 'package:bagsak_ani/theme/app_theme.dart';
import 'package:bagsak_ani/theme/theme_controller.dart';
import 'package:bagsak_ani/utils/ph_mobile.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/fake_phone_firebase.dart';

/// Firebase Phone Authentication: number format, error wording, linking the
/// phone to the signed-in Firebase account, resend limits and the screens.
/// Firebase itself is faked; no SMS is sent.

class _FakeUser implements User {
  _FakeUser({this.phone});

  String? phone;
  final List<String> calls = [];
  FirebaseAuthException? linkError;

  @override
  String? get phoneNumber => phone;

  @override
  Future<UserCredential> linkWithCredential(AuthCredential credential) async {
    calls.add('link');
    if (linkError != null) throw linkError!;
    phone = '+639171234567';
    return _FakeCredential(this);
  }

  @override
  Future<void> updatePhoneNumber(PhoneAuthCredential credential) async {
    calls.add('update');
    phone = '+639171234567';
  }

  @override
  Future<String?> getIdToken([bool forceRefresh = false]) async {
    calls.add(forceRefresh ? 'token:fresh' : 'token:cached');
    return 'id-token';
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeCredential implements UserCredential {
  _FakeCredential(this.user);

  @override
  final User? user;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeAuth implements FirebaseAuth {
  User? signedIn;
  int phoneRequests = 0;
  int signIns = 0;

  @override
  User? get currentUser => signedIn;

  @override
  Future<UserCredential> signInWithCredential(AuthCredential credential) async {
    signIns++;
    throw StateError('must not sign in as another user');
  }

  @override
  Future<void> verifyPhoneNumber({
    String? phoneNumber,
    PhoneMultiFactorInfo? multiFactorInfo,
    required PhoneVerificationCompleted verificationCompleted,
    required PhoneVerificationFailed verificationFailed,
    required PhoneCodeSent codeSent,
    required PhoneCodeAutoRetrievalTimeout codeAutoRetrievalTimeout,
    String? autoRetrievedSmsCodeForTesting,
    Duration timeout = const Duration(seconds: 30),
    int? forceResendingToken,
    MultiFactorSession? multiFactorSession,
  }) async {
    phoneRequests++;
    if (phoneNumber == '+639990000000') {
      verificationFailed(FirebaseAuthException(code: 'quota-exceeded'));
      return;
    }
    codeSent('vid', 7);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

PhoneAuthCredential _credential([String code = '123456']) =>
    PhoneAuthProvider.credential(verificationId: 'vid', smsCode: code);

Future<void> _pump(WidgetTester tester, Widget screen) async {
  tester.view.physicalSize = const Size(420, 2400);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    home: Builder(
      builder: (context) => Scaffold(
        body: TextButton(
          onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => screen)),
          child: const Text('open'),
        ),
      ),
    ),
  ));
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

void main() {
  group('Philippine mobile numbers', () {
    test('every accepted spelling becomes +639XXXXXXXXX', () {
      for (final input in [
        '09123456789',
        '09 123 456 789',
        '0912-345-6789',
        '+639123456789',
        '+63 912 345 6789',
        '639123456789',
        '9123456789',
        ' 0912 345 6789 ',
      ]) {
        expect(normalizePhMobile(input), '+639123456789', reason: input);
      }
    });

    test('anything else is refused', () {
      for (final input in [null, '', '12345', '08123456789', '091234567890', '+15551234567', '+6309123456789', 'abc']) {
        expect(normalizePhMobile(input), isNull, reason: '$input');
      }
    });

    test('masked for display', () {
      expect(maskPhMobile('0912 345 6789'), '+63 9•• ••• 6789');
      expect(maskPhMobile('nope'), '');
    });
  });

  group('error messages', () {
    test('Firebase phone codes read as plain sentences', () {
      String m(String code) => FirebaseAuthService.phoneMessageForCode(code);
      expect(m('invalid-phone-number'), 'Please enter a valid Philippine mobile number.');
      expect(m('missing-phone-number'), 'Please enter a valid Philippine mobile number.');
      expect(m('invalid-verification-code'), 'The verification code is incorrect.');
      expect(m('session-expired'), 'The code has expired. Please request a new code.');
      expect(m('too-many-requests'), 'Too many attempts. Please wait before trying again.');
      expect(m('quota-exceeded'), 'We cannot send more codes right now. Please try again later.');
      expect(m('invalid-verification-id'), 'This code is no longer valid. Please request a new code.');
      expect(FirebaseAuthService.phoneMessageForCode('network-request-failed', sending: true),
          'Unable to send the code. Please check your internet connection.');
      expect(m('credential-already-in-use'), 'This mobile number is already verified on another BagsakAni account.');
      // Never the raw code.
      expect(m('some-new-firebase-code'), isNot(contains('some-new')));
    });

    test('the login messages are unchanged', () {
      expect(FirebaseAuthService.messageForCode('too-many-requests'),
          'Too many login attempts. Please try again later.');
    });
  });

  group('FirebaseAuthService phone methods', () {
    test('links the phone to the signed-in account, never signs in as another user', () async {
      final user = _FakeUser();
      final auth = _FakeAuth()..signedIn = user;
      final token = await FirebaseAuthService(auth: auth).linkPhoneCredential(_credential());
      expect(token, 'id-token');
      expect(user.calls, ['link', 'token:fresh']);
      expect(auth.signIns, 0);
      expect(auth.currentUser, same(user));
    });

    test('a number already on the account is replaced', () async {
      final user = _FakeUser(phone: '+639180000000');
      final auth = _FakeAuth()..signedIn = user;
      await FirebaseAuthService(auth: auth).linkPhoneCredential(_credential());
      expect(user.calls, ['update', 'token:fresh']);
    });

    test('a phone linked meanwhile is replaced too', () async {
      final user = _FakeUser()..linkError = FirebaseAuthException(code: 'provider-already-linked');
      final auth = _FakeAuth()..signedIn = user;
      await FirebaseAuthService(auth: auth).linkPhoneCredential(_credential());
      expect(user.calls, ['link', 'update', 'token:fresh']);
    });

    test('a wrong code is reported in plain words', () async {
      final user = _FakeUser()..linkError = FirebaseAuthException(code: 'invalid-verification-code');
      final auth = _FakeAuth()..signedIn = user;
      await expectLater(
        FirebaseAuthService(auth: auth).linkPhoneCredential(_credential('000000')),
        throwsA(isA<FirebaseAuthServiceException>()
            .having((e) => e.message, 'message', 'The verification code is incorrect.')
            .having((e) => e.code, 'code', 'invalid-verification-code')),
      );
    });

    test('nothing is sent without a signed-in Firebase account', () async {
      final auth = _FakeAuth();
      FirebaseAuthServiceException? failure;
      await FirebaseAuthService(auth: auth).verifyPhoneNumber(
        phoneNumber: '+639171234567',
        onCodeSent: (_, _) => fail('no code expected'),
        onAutoVerified: (_) => fail('no verification expected'),
        onFailed: (e) => failure = e,
      );
      expect(auth.phoneRequests, 0);
      expect(failure?.code, 'no-current-user');
      expect(failure?.message, 'Please log out and log in again, then verify your phone number.');
    });

    test('Firebase failures come back as plain messages', () async {
      final auth = _FakeAuth()..signedIn = _FakeUser();
      FirebaseAuthServiceException? failure;
      String? verificationId;
      final service = FirebaseAuthService(auth: auth);
      await service.verifyPhoneNumber(
        phoneNumber: '+639171234567',
        onCodeSent: (id, _) => verificationId = id,
        onAutoVerified: (_) {},
        onFailed: (e) => failure = e,
      );
      expect(verificationId, 'vid');
      await service.verifyPhoneNumber(
        phoneNumber: '+639990000000',
        onCodeSent: (_, _) {},
        onAutoVerified: (_) {},
        onFailed: (e) => failure = e,
      );
      expect(failure?.message, 'We cannot send more codes right now. Please try again later.');
    });
  });

  group('PhoneVerificationController', () {
    test('verifies with Firebase, then lets the server record the number', () async {
      final firebase = FakePhoneFirebase();
      final tokens = <String>[];
      final controller = fakePhoneController(firebase, tokensSentToServer: tokens);
      addTearDown(controller.dispose);

      expect(await controller.sendCode('0917 123 4567'), PhoneCodeRequest.codeSent);
      expect(firebase.requestedNumbers, ['+639171234567']);
      expect(controller.maskedNumber, '+63 9•• ••• 4567');
      expect(await controller.verifyCode('12345'), isFalse);
      expect(controller.error, 'Please enter the 6-digit code.');
      expect(firebase.checkedCodes, isEmpty);
      expect(await controller.verifyCode('123456'), isTrue);
      expect(tokens, ['firebase-id-token']);
      expect(controller.verifiedNumber, '+639171234567');
    });

    test('resend waits for the countdown; the same number reuses the code just sent', () async {
      final firebase = FakePhoneFirebase();
      final controller = fakePhoneController(firebase);
      addTearDown(controller.dispose);

      await controller.sendCode('09171234567');
      expect(controller.resendIn, PhoneVerificationController.resendDelays.first);
      expect(controller.canResend, isFalse);
      expect(await controller.resendCode(), PhoneCodeRequest.failed);
      // Asking again for the same number reuses the code just sent.
      expect(await controller.sendCode('0917 123 4567'), PhoneCodeRequest.codeSent);
      expect(firebase.requestedNumbers, hasLength(1));
    });

    test('an expired code allows a new one right away', () async {
      final firebase = FakePhoneFirebase()..linkErrors.add('session-expired');
      final controller = fakePhoneController(firebase);
      addTearDown(controller.dispose);

      await controller.sendCode('09171234567');
      expect(await controller.verifyCode('123456'), isFalse);
      expect(controller.error, 'The code has expired. Please request a new code.');
      expect(controller.hasCode, isFalse);
      expect(controller.canResend, isTrue);
      expect(await controller.resendCode(), PhoneCodeRequest.codeSent);
      expect(firebase.resendTokens, [null, 1]);
    });

    test('offline after Firebase verified: retrying only resends to the server', () async {
      final firebase = FakePhoneFirebase();
      var attempts = 0;
      final controller = fakePhoneController(firebase, server: (token) async {
        attempts++;
        if (attempts == 1) throw NetworkException();
        return '+639171234567';
      });
      addTearDown(controller.dispose);

      await controller.sendCode('09171234567');
      expect(await controller.verifyCode('123456'), isFalse);
      expect(controller.error, contains('internet connection'));
      expect(await controller.verifyCode(''), isTrue);
      expect(firebase.linked, 1);
      expect(firebase.freshTokens, 1);
      expect(controller.isVerified, isTrue);
    });

    test('a server refusal is shown as the server worded it', () async {
      final controller = fakePhoneController(FakePhoneFirebase(), server: (token) async {
        throw ApiException('This phone verification belongs to a different sign-in. Please log out and log in again.',
            statusCode: 409, data: {'error_code': 'FIREBASE_ACCOUNT_MISMATCH'});
      });
      addTearDown(controller.dispose);
      await controller.sendCode('09171234567');
      expect(await controller.verifyCode('123456'), isFalse);
      expect(controller.error, startsWith('This phone verification belongs to a different sign-in.'));
      expect(controller.isVerified, isFalse);
    });

    test('code requests stop after the limit', () async {
      final firebase = FakePhoneFirebase();
      final controller = fakePhoneController(firebase);
      addTearDown(controller.dispose);
      await controller.sendCode('09171234567');
      // Pretend each countdown has run out.
      for (var i = 1; i < PhoneVerificationController.maxCodeRequests; i++) {
        controller.debugSkipCountdown();
        expect(await controller.resendCode(), PhoneCodeRequest.codeSent);
      }
      controller.debugSkipCountdown();
      expect(controller.canResend, isFalse);
      expect(await controller.resendCode(), PhoneCodeRequest.failed);
      expect(firebase.requestedNumbers, hasLength(PhoneVerificationController.maxCodeRequests));
      expect(controller.error, contains('several codes'));
    });
  });

  group('screens', () {
    testWidgets('code screen: masked number, countdown, then resend', (tester) async {
      final firebase = FakePhoneFirebase();
      final controller = fakePhoneController(firebase);
      await controller.sendCode('09171234567');
      await _pump(tester, PhoneOtpScreen(controller: controller, title: 'Verify phone'));

      expect(find.text('Verify your phone number'), findsOneWidget);
      expect(find.text('+63 9•• ••• 4567'), findsOneWidget);
      expect(find.text('Verify Code'), findsOneWidget);
      expect(find.textContaining('Resend Code in'), findsOneWidget);
      final resend = find.byKey(const ValueKey('resend_code'));
      expect(tester.widget<TextButton>(resend).onPressed, isNull);

      await tester.pump(const Duration(seconds: 31));
      expect(find.text('Resend Code'), findsOneWidget);
      await tester.tap(resend);
      await tester.pump();
      expect(firebase.requestedNumbers, hasLength(2));
      expect(find.text('We sent a new code to +63 9•• ••• 4567.'), findsOneWidget);
      expect(find.text('Resend Code in 60s'), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      controller.dispose();
    });

    testWidgets('an already verified number can be used without a new code', (tester) async {
      final firebase = FakePhoneFirebase();
      String? continuedWith;
      await _pump(tester, PhoneVerificationScreen(
        title: 'Verify phone',
        verifiedNumber: '+639171234567',
        createController: () => fakePhoneController(firebase),
        onVerified: (context, phone) async {
          continuedWith = phone;
          return null;
        },
      ));
      expect(find.text('Your phone number is verified'), findsOneWidget);
      expect(find.text('+63 9•• ••• 4567'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('continue_with_number')));
      await tester.pumpAndSettle();
      expect(continuedWith, '+639171234567');
      expect(firebase.requestedNumbers, isEmpty);

      await tester.tap(find.byKey(const ValueKey('use_different_number')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('mobile_number_field')), findsOneWidget);
      expect(find.text('Send Code'), findsOneWidget);
    });

    for (final dark in [false, true]) {
      testWidgets('code and number screens fit a 360dp phone (${dark ? 'dark' : 'light'})', (tester) async {
        SharedPreferences.setMockInitialValues({});
        await themeController.setDark(dark);
        addTearDown(() => themeController.setDark(false));
        final controller = fakePhoneController(FakePhoneFirebase());
          await controller.sendCode('09171234567');
        tester.view.physicalSize = const Size(360, 1400);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(MaterialApp(
          theme: AppTheme.light(),
          darkTheme: AppTheme.dark(),
          themeMode: dark ? ThemeMode.dark : ThemeMode.light,
          home: PhoneOtpScreen(controller: controller, title: 'Verify phone', step: 1),
        ));
        await tester.pump();
        expect(tester.takeException(), isNull);
        expect(find.text('Verify your phone number'), findsOneWidget);
        expect(find.text('Step 1 of 3'), findsOneWidget);

        await tester.pumpWidget(MaterialApp(
          theme: AppTheme.light(),
          darkTheme: AppTheme.dark(),
          themeMode: dark ? ThemeMode.dark : ThemeMode.light,
          home: PhoneVerificationScreen(
            title: 'Verify phone',
            createController: () => fakePhoneController(FakePhoneFirebase()),
            onVerified: (context, phone) async => null,
          ),
        ));
        await tester.pump();
        expect(tester.takeException(), isNull);
        expect(find.text('Send Code'), findsOneWidget);

        await tester.pumpWidget(const SizedBox());
        controller.dispose();
      });
    }
  });
}
