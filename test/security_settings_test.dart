import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:firebase_auth/firebase_auth.dart' show User;
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:bagsak_ani/screens/auth/logout_confirmation_screen.dart';
import 'package:bagsak_ani/screens/profile/security_screen.dart';
import 'package:bagsak_ani/screens/profile/settings_screen.dart';
import 'package:bagsak_ani/services/api_service.dart';
import 'package:bagsak_ani/services/auth_provider.dart';
import 'package:bagsak_ani/services/cart_service.dart';
import 'package:bagsak_ani/services/firebase_auth_service.dart';
import 'package:bagsak_ani/services/notification_service.dart';
import 'package:bagsak_ani/theme/app_theme.dart';
import 'package:bagsak_ani/widgets/app_snackbar.dart';

import 'responsive_overflow_test.dart' show installFakeImageHttp, kTestWidths, pumpAtWidth;

// ---------------------------------------------------------------------------
// AuthProvider security logic against a Firebase stand-in
// ---------------------------------------------------------------------------

/// A signed-in Firebase user. Error codes can be injected per operation.
class _FakeFirebase extends FirebaseAuthService {
  _FakeFirebase() : super();

  bool signedIn = true;
  final String email = 'juan@example.com';
  String password = 'Harvest2026x';
  bool verified = true;
  bool _cachedVerified = true;
  List<String> providers = const ['password'];
  String? reauthError;
  String? updateError;
  String? resetError;
  final List<String> reauthAttempts = [];
  final List<String> resetEmailsTo = [];
  int verificationEmails = 0;
  int reloads = 0;

  FirebaseAuthServiceException _e(String code) =>
      FirebaseAuthServiceException(FirebaseAuthService.messageForCode(code), code: code);

  @override
  bool get isSignedIn => signedIn;
  @override
  bool get isEmailVerified => signedIn && _cachedVerified;
  @override
  String? get currentEmail => signedIn ? email : null;
  @override
  User? get currentUser => null;
  @override
  List<String> get signInProviders => signedIn ? providers : const [];

  void clickVerificationLink() => verified = true;

  @override
  Future<void> reauthenticateWithPassword(String currentPassword) async {
    reauthAttempts.add(currentPassword);
    if (!signedIn) throw _e('no-current-user');
    if (reauthError != null) throw _e(reauthError!);
    if (currentPassword != password) throw _e('invalid-credential');
  }

  @override
  Future<void> updatePassword(String newPassword) async {
    if (updateError != null) throw _e(updateError!);
    password = newPassword;
  }

  @override
  Future<void> sendPasswordResetEmail({required String email}) async {
    if (resetError != null) throw _e(resetError!);
    resetEmailsTo.add(email);
  }

  @override
  Future<void> sendEmailVerification() async {
    if (!signedIn) throw _e('no-current-user');
    verificationEmails++;
  }

  @override
  Future<User?> reloadUser() async {
    reloads++;
    _cachedVerified = verified;
    return null;
  }

  @override
  Future<String?> getIdToken({bool forceRefresh = false}) async =>
      signedIn ? 'fb|$email|${forceRefresh ? verified : _cachedVerified}' : null;

  @override
  Future<void> logout() async => signedIn = false;
}

Map<String, dynamic> _user({bool verified = true}) => {
      'id': 7,
      'name': 'Juan',
      'email': 'juan@example.com',
      'role': 'BUYER',
      'is_verified': verified,
      'is_seller': false,
      'has_seller_profile': false,
      'seller_status': 'NONE',
    };

// ---------------------------------------------------------------------------
// Security screen against a stand-in AuthProvider
// ---------------------------------------------------------------------------

class _FakeSecurityAuth extends AuthProvider {
  _FakeSecurityAuth(this.status);

  SecurityStatus status;
  Object? changeError;
  Object? resetError;
  Completer<void>? changeGate;
  final List<(String, String)> changes = [];
  int resets = 0;
  int resends = 0;
  int refreshes = 0;
  bool verifyOnRefresh = false;

  @override
  SecurityStatus get securityStatus => status;

  @override
  Future<SecurityStatus> refreshSecurityStatus() async {
    refreshes++;
    if (verifyOnRefresh) {
      status = SecurityStatus(
        email: status.email,
        emailVerified: true,
        firebaseSession: status.firebaseSession,
        passwordSignIn: status.passwordSignIn,
      );
      notifyListeners();
    }
    return status;
  }

  @override
  Future<void> changePassword({required String currentPassword, required String newPassword}) async {
    changes.add((currentPassword, newPassword));
    if (changeGate != null) await changeGate!.future;
    if (changeError != null) throw changeError!;
  }

  @override
  Future<String> sendPasswordResetToAccountEmail() async {
    if (resetError != null) throw resetError!;
    resets++;
    return status.email!;
  }

  @override
  Future<void> resendVerificationEmail() async => resends++;
}

const _verifiedPassword = SecurityStatus(
  email: 'juan@example.com',
  emailVerified: true,
  firebaseSession: true,
  passwordSignIn: true,
);

Widget _app(AuthProvider auth, {Widget home = const SecurityScreen()}) => MultiProvider(
      providers: [
        ChangeNotifierProvider<AuthProvider>.value(value: auth),
        ChangeNotifierProvider<CartService>.value(value: cartService),
        ChangeNotifierProvider<NotificationService>.value(value: notificationService),
      ],
      child: MaterialApp(
        theme: AppTheme.light(),
        builder: (context, child) => AppToastHost(child: child ?? const SizedBox.shrink()),
        home: home,
      ),
    );

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 150));
  }
}

/// Toasts clear themselves after a moment; let them go.
Future<void> _clearToasts(WidgetTester tester) => tester.pump(const Duration(seconds: 5));

Future<void> _openChangePassword(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('security_change_password')));
  await _settle(tester);
}

Future<void> _fillPasswords(WidgetTester tester, String current, String next, String confirm) async {
  await tester.enterText(find.byKey(const Key('current_password_field')), current);
  await tester.enterText(find.byKey(const Key('new_password_field')), next);
  await tester.enterText(find.byKey(const Key('confirm_password_field')), confirm);
  await tester.tap(find.byKey(const Key('change_password_submit')));
  await _settle(tester);
}

void main() {
  installFakeImageHttp();

  group('AuthProvider security', () {
    late _FakeFirebase firebase;
    late AuthProvider auth;
    late List<String> calls;

    late MockClient django;
    Future<T> backend<T>(Future<T> Function() body) => http.runWithClient(body, () => django);

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      firebase = _FakeFirebase();
      auth = AuthProvider(firebaseAuth: firebase)..debugSeedUserData(_user());
      calls = [];
      django = MockClient((request) async {
        calls.add(request.url.path);
        final verified = request.url.path == '/api/auth/firebase/'
            ? (jsonDecode(request.body)['id_token'] as String).endsWith('|true')
            : true;
        final body = request.url.path == '/api/users/me/'
            ? _user(verified: verified)
            : {'access': 'a', 'refresh': 'r', 'user': _user(verified: verified)};
        return http.Response(jsonEncode(body), 200, headers: {'content-type': 'application/json'});
      });
    });

    test('status of a verified email & password account', () {
      final s = auth.securityStatus;
      expect(s.email, 'juan@example.com');
      expect(s.emailVerified, isTrue);
      expect(s.firebaseSession, isTrue);
      expect(s.passwordSignIn, isTrue);
    });

    test('changes the password after re-authenticating; nothing goes to Django', () async {
      await backend(() => auth.changePassword(currentPassword: 'Harvest2026x', newPassword: 'NewHarvest2027'));
      expect(firebase.reauthAttempts, ['Harvest2026x']);
      expect(firebase.password, 'NewHarvest2027');
      expect(calls, isEmpty);
      final prefs = await SharedPreferences.getInstance();
      for (final key in prefs.getKeys()) {
        expect('${prefs.get(key)}', isNot(contains('NewHarvest2027')), reason: 'no password stored locally');
      }
    });

    test('an incorrect current password is reported and nothing changes', () async {
      await expectLater(
        auth.changePassword(currentPassword: 'wrong', newPassword: 'NewHarvest2027'),
        throwsA(isA<ApiException>()
            .having((e) => e.message, 'message', 'The current password is incorrect.')
            .having((e) => e.statusCode, 'status', 400)),
      );
      expect(firebase.password, 'Harvest2026x');
    });

    final failures = <String, Matcher>{
      'weak-password': isA<ApiException>().having((e) => e.message, 'message', contains('too weak')),
      'requires-recent-login': isA<ApiException>().having((e) => e.statusCode, 'status', 401),
      'network-request-failed': isA<NetworkException>(),
      'too-many-requests': isA<ApiException>().having((e) => e.statusCode, 'status', 429),
      'user-disabled': isA<ApiException>().having((e) => e.statusCode, 'status', 403),
    };
    failures.forEach((code, matcher) {
      test('password update failure "$code" becomes a readable error', () async {
        firebase.updateError = code;
        await expectLater(
          auth.changePassword(currentPassword: 'Harvest2026x', newPassword: 'NewHarvest2027'),
          throwsA(matcher),
        );
        expect(firebase.password, 'Harvest2026x');
      });
    });

    test('re-authentication failures are readable too', () async {
      firebase.reauthError = 'network-request-failed';
      await expectLater(
        auth.changePassword(currentPassword: 'Harvest2026x', newPassword: 'NewHarvest2027'),
        throwsA(isA<NetworkException>()),
      );
      firebase.reauthError = 'user-token-expired';
      await expectLater(
        auth.changePassword(currentPassword: 'Harvest2026x', newPassword: 'NewHarvest2027'),
        throwsA(isA<ApiException>().having((e) => e.statusCode, 'status', 401)),
      );
    });

    test('reset password goes to the account\'s own email', () async {
      expect(await auth.sendPasswordResetToAccountEmail(), 'juan@example.com');
      expect(firebase.resetEmailsTo, ['juan@example.com']);
    });

    test('reset password failure is readable', () async {
      firebase.resetError = 'too-many-requests';
      await expectLater(
        auth.sendPasswordResetToAccountEmail(),
        throwsA(isA<ApiException>().having((e) => e.statusCode, 'status', 429)),
      );
    });

    test('a sign-in method without a password offers no password controls', () async {
      firebase.providers = ['google.com'];
      expect(auth.securityStatus.passwordSignIn, isFalse);
      await expectLater(auth.sendPasswordResetToAccountEmail(), throwsA(isA<ApiException>()));
      await expectLater(
        auth.changePassword(currentPassword: 'x', newPassword: 'NewHarvest2027'),
        throwsA(isA<ApiException>()),
      );
      expect(firebase.resetEmailsTo, isEmpty);
      expect(firebase.reauthAttempts, isEmpty);
    });

    test('legacy session without Firebase: status from the account, no Firebase controls', () async {
      firebase.signedIn = false;
      auth.debugSeedUserData(_user(verified: false));
      final s = auth.securityStatus;
      expect(s.firebaseSession, isFalse);
      expect(s.passwordSignIn, isFalse);
      expect(s.email, 'juan@example.com');
      expect(s.emailVerified, isFalse);
      await expectLater(
        auth.changePassword(currentPassword: 'Harvest2026x', newPassword: 'NewHarvest2027'),
        throwsA(isA<ApiException>()),
      );
      await backend(auth.refreshSecurityStatus);
      expect(firebase.reloads, 0);
      expect(calls, isEmpty);
    });

    test('verification: resend, then the real Firebase state is checked and Django updated', () async {
      firebase
        ..verified = false
        .._cachedVerified = false;
      auth.debugSeedUserData(_user(verified: false));
      expect(auth.securityStatus.emailVerified, isFalse);

      await auth.resendVerificationEmail();
      expect(firebase.verificationEmails, 1);

      // Not opened yet: stays unverified; the backend is not asked.
      final before = await backend(auth.refreshSecurityStatus);
      expect(before.emailVerified, isFalse);
      expect(calls, isEmpty, reason: 'settings cannot bypass verification');

      firebase.clickVerificationLink();
      final after = await backend(auth.refreshSecurityStatus);
      expect(after.emailVerified, isTrue);
      expect(calls, containsAllInOrder(['/api/auth/firebase/', '/api/users/me/']));
      expect(auth.currentUser!['is_verified'], isTrue);
    });

    test('an already verified account is not re-synced', () async {
      await backend(auth.refreshSecurityStatus);
      expect(firebase.reloads, 1);
      expect(calls, isEmpty);
    });

    test('logout signs out of Firebase and clears the local session', () async {
      await ApiService().saveTokens(accessToken: 'a', refreshToken: 'r');
      await backend(auth.logout);
      expect(firebase.signedIn, isFalse);
      expect(auth.isLoggedIn, isFalse);
      expect(auth.currentUser, isNull);
      expect(await ApiService().getAccessToken(), isNull);
    });
  });

  group('Security screen', () {
    testWidgets('verified password account: status, password options, sign out', (tester) async {
      final auth = _FakeSecurityAuth(_verifiedPassword);
      await pumpAtWidth(tester, _app(auth), width: 390);
      await _settle(tester);

      expect(find.text('juan@example.com'), findsOneWidget);
      expect(find.text('Verified'), findsOneWidget);
      expect(find.text('Available'), findsOneWidget);
      expect(find.text('Email & Password'), findsOneWidget);
      expect(find.byKey(const Key('security_change_password')), findsOneWidget);
      expect(find.byKey(const Key('security_reset_password')), findsOneWidget);
      expect(find.byKey(const Key('security_resend_verification')), findsNothing);
      expect(find.byKey(const Key('security_sign_out')), findsOneWidget);
      // Unsupported features are not offered as buttons.
      expect(find.textContaining('Delete'), findsNothing);
      expect(find.textContaining('all devices'), findsNothing);
      expect(auth.refreshes, 1, reason: 'the real state is checked on open');
    });

    testWidgets('unverified: resend and check verification', (tester) async {
      final auth = _FakeSecurityAuth(const SecurityStatus(
        email: 'juan@example.com', emailVerified: false, firebaseSession: true, passwordSignIn: true,
      ));
      await pumpAtWidth(tester, _app(auth), width: 390);
      await _settle(tester);
      expect(find.text('Not verified'), findsOneWidget);
      expect(find.textContaining('Please verify your email before continuing.'), findsOneWidget);

      await tester.tap(find.byKey(const Key('security_resend_verification')));
      await _settle(tester);
      expect(auth.resends, 1);
      expect(find.textContaining('Verification email sent.'), findsOneWidget);
      await _clearToasts(tester);

      auth.verifyOnRefresh = true;
      await tester.tap(find.byKey(const Key('security_check_verification')));
      await _settle(tester);
      expect(find.text('Verified'), findsOneWidget);
      expect(find.byKey(const Key('security_resend_verification')), findsNothing);
      await _clearToasts(tester);
    });

    testWidgets('legacy session: explains, no Firebase controls', (tester) async {
      final auth = _FakeSecurityAuth(const SecurityStatus(
        email: 'juan@example.com', emailVerified: true, firebaseSession: false, passwordSignIn: false,
      ));
      await pumpAtWidth(tester, _app(auth), width: 390);
      await _settle(tester);
      expect(find.text('Not applicable'), findsOneWidget);
      expect(find.textContaining('log out and log in again'), findsOneWidget);
      expect(find.byKey(const Key('security_change_password')), findsNothing);
      expect(find.byKey(const Key('security_reset_password')), findsNothing);
      expect(find.byKey(const Key('security_refresh')), findsNothing);
      expect(find.byKey(const Key('security_sign_out')), findsOneWidget);
    });

    testWidgets('change password: validation before anything is sent', (tester) async {
      final auth = _FakeSecurityAuth(_verifiedPassword);
      await pumpAtWidth(tester, _app(auth), width: 390);
      await _openChangePassword(tester);

      await _fillPasswords(tester, 'Harvest2026x', 'NewHarvest2027', 'Different2027');
      expect(find.text('Passwords do not match'), findsOneWidget);
      await _fillPasswords(tester, 'Harvest2026x', 'short1', 'short1');
      expect(find.text('Password must be at least 8 characters'), findsOneWidget);
      await _fillPasswords(tester, 'Harvest2026x', 'lettersonly', 'lettersonly');
      expect(find.text('Use both letters and numbers'), findsOneWidget);
      await _fillPasswords(tester, 'Harvest2026x', 'Harvest2026x', 'Harvest2026x');
      expect(find.textContaining('different from the current'), findsOneWidget);
      await _fillPasswords(tester, '', 'NewHarvest2027', 'NewHarvest2027');
      expect(find.text('Please enter your current password'), findsOneWidget);
      expect(auth.changes, isEmpty);
    });

    testWidgets('change password: incorrect current password is shown in the dialog', (tester) async {
      final auth = _FakeSecurityAuth(_verifiedPassword)
        ..changeError = ApiException('The current password is incorrect.', statusCode: 400);
      await pumpAtWidth(tester, _app(auth), width: 390);
      await _openChangePassword(tester);
      await _fillPasswords(tester, 'wrong', 'NewHarvest2027', 'NewHarvest2027');
      expect(find.text('The current password is incorrect.'), findsOneWidget);
      expect(find.byType(ChangePasswordDialog), findsOneWidget);
    });

    testWidgets('change password: network error is readable', (tester) async {
      final auth = _FakeSecurityAuth(_verifiedPassword)..changeError = NetworkException();
      await pumpAtWidth(tester, _app(auth), width: 390);
      await _openChangePassword(tester);
      await _fillPasswords(tester, 'Harvest2026x', 'NewHarvest2027', 'NewHarvest2027');
      expect(find.textContaining('Unable to connect'), findsOneWidget);
    });

    testWidgets('change password: success, no double submit, fields cleared', (tester) async {
      final auth = _FakeSecurityAuth(_verifiedPassword)..changeGate = Completer<void>();
      await pumpAtWidth(tester, _app(auth), width: 390);
      await _openChangePassword(tester);
      await _fillPasswords(tester, 'Harvest2026x', 'NewHarvest2027', 'NewHarvest2027');
      // Still saving: the button is disabled, a second tap does nothing.
      expect(
        tester.widget<ElevatedButton>(find.byKey(const Key('change_password_submit'))).onPressed,
        isNull,
      );
      await tester.tap(find.byKey(const Key('change_password_submit')), warnIfMissed: false);
      auth.changeGate!.complete();
      await _settle(tester);

      expect(auth.changes, [('Harvest2026x', 'NewHarvest2027')]);
      expect(find.byType(ChangePasswordDialog), findsNothing);
      expect(find.text('Your password has been changed successfully.'), findsOneWidget);
      await _clearToasts(tester);

      // Reopened: empty fields.
      await _openChangePassword(tester);
      expect(find.text('Harvest2026x'), findsNothing);
      expect(find.text('NewHarvest2027'), findsNothing);
    });

    testWidgets('reset password: confirm, then sent to the account email', (tester) async {
      final auth = _FakeSecurityAuth(_verifiedPassword);
      await pumpAtWidth(tester, _app(auth), width: 390);
      await tester.tap(find.byKey(const Key('security_reset_password')));
      await _settle(tester);
      expect(find.textContaining('send a password reset link to juan@example.com'), findsOneWidget);

      await tester.tap(find.text('Cancel'));
      await _settle(tester);
      expect(auth.resets, 0);

      await tester.tap(find.byKey(const Key('security_reset_password')));
      await _settle(tester);
      await tester.tap(find.text('Send link'));
      await _settle(tester);
      expect(auth.resets, 1);
      expect(find.text('Password reset email sent to juan@example.com.'), findsOneWidget);
      await _clearToasts(tester);
    });

    testWidgets('reset password failure is shown', (tester) async {
      final auth = _FakeSecurityAuth(_verifiedPassword)
        ..resetError = ApiException('Too many requests', statusCode: 429);
      await pumpAtWidth(tester, _app(auth), width: 390);
      await tester.tap(find.byKey(const Key('security_reset_password')));
      await _settle(tester);
      await tester.tap(find.text('Send link'));
      await _settle(tester);
      expect(find.textContaining('Too many attempts'), findsOneWidget);
      await _clearToasts(tester);
    });

    testWidgets('sign out opens the existing logout confirmation', (tester) async {
      await pumpAtWidth(tester, _app(_FakeSecurityAuth(_verifiedPassword)), width: 390);
      await tester.tap(find.byKey(const Key('security_sign_out')));
      await _settle(tester);
      expect(find.byType(LogoutConfirmationScreen), findsOneWidget);
    });

    testWidgets('Settings -> Security opens the Security page', (tester) async {
      await pumpAtWidth(tester, _app(_FakeSecurityAuth(_verifiedPassword), home: const SettingsScreen()), width: 390);
      await tester.tap(find.text('Security'));
      await _settle(tester);
      expect(find.byType(SecurityScreen), findsOneWidget);
    });

    testWidgets('fits every phone and tablet width', (tester) async {
      for (final status in [
        _verifiedPassword,
        const SecurityStatus(email: 'a-very-long-address.name@example.com', emailVerified: false,
            firebaseSession: true, passwordSignIn: true),
      ]) {
        for (final width in kTestWidths) {
          await pumpAtWidth(tester, _app(_FakeSecurityAuth(status)), width: width);
          await _settle(tester);
          expect(tester.takeException(), isNull, reason: 'overflow at $width');
        }
      }
    });
  });
}
