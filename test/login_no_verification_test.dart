import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart' show User;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:bagsak_ani/screens/auth/forgot_password_screen.dart';
import 'package:bagsak_ani/screens/auth/login_screen.dart';
import 'package:bagsak_ani/screens/auth/verify_email_screen.dart';
import 'package:bagsak_ani/screens/home/home_screen.dart';
import 'package:bagsak_ani/screens/seller/seller_dashboard_screen.dart';
import 'package:bagsak_ani/services/api_service.dart';
import 'package:bagsak_ani/services/auth_provider.dart';
import 'package:bagsak_ani/services/cart_service.dart';
import 'package:bagsak_ani/services/firebase_auth_service.dart';
import 'package:bagsak_ani/services/notification_service.dart';
import 'package:bagsak_ani/theme/app_theme.dart';

import 'responsive_overflow_test.dart' show installFakeImageHttp, pumpAtWidth;

/// Login screen -> real AuthProvider -> Firebase stand-in + Django stand-in.
/// Neither account has a verified email; both must open the app directly.

class _FakeFirebase extends FirebaseAuthService {
  _FakeFirebase() : super();

  final Map<String, String> accounts = {'juan@example.com': 'Secret123!'};
  String? _current;
  int verificationEmails = 0;

  FirebaseAuthServiceException _error(String code) =>
      FirebaseAuthServiceException(FirebaseAuthService.messageForCode(code), code: code);

  @override
  bool get isSignedIn => _current != null;
  @override
  bool get isEmailVerified => false;
  @override
  User? get currentUser => null;

  @override
  Future<User> loginWithEmailAndPassword({required String email, required String password}) async {
    final key = email.trim().toLowerCase();
    if (accounts[key] != password) throw _error('invalid-credential');
    _current = key;
    return _NoUser();
  }

  @override
  Future<User> registerWithEmailAndPassword({required String email, required String password}) async {
    final key = email.trim().toLowerCase();
    if (accounts.containsKey(key)) throw _error('email-already-in-use');
    accounts[key] = password;
    _current = key;
    return _NoUser();
  }

  @override
  Future<String?> getIdToken({bool forceRefresh = false}) async => _current == null ? null : 'fb|$_current';

  @override
  Future<void> sendEmailVerification() async => verificationEmails++;

  @override
  Future<void> logout() async => _current = null;
}

class _NoUser implements User {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeDjango {
  // Juan: buyer, already linked to Firebase. Maria: approved seller from
  // before Firebase (Django password). Neither email is verified.
  final Map<String, Map<String, dynamic>> users = {
    'juan@example.com': {
      'id': 7, 'name': 'Juan', 'email': 'juan@example.com', 'role': 'BUYER', 'is_verified': false,
      'is_seller': false, 'has_seller_profile': false, 'seller_status': 'NONE',
    },
    'maria@example.com': {
      'id': 8, 'name': 'Maria', 'email': 'maria@example.com', 'role': 'SELLER', 'is_verified': false,
      'is_seller': true, 'has_seller_profile': true, 'seller_status': 'APPROVED',
    },
  };
  final Map<String, String> djangoPasswords = {'maria@example.com': 'Palay2026x'};
  final List<String> calls = [];

  http.Response _json(int status, Object body) =>
      http.Response(jsonEncode(body), status, headers: {'content-type': 'application/json'});

  http.Response _session(String email) {
    final user = users[email]!;
    return _json(200, {'access': 'access-${user['id']}', 'refresh': 'refresh-${user['id']}', 'user': user});
  }

  late final MockClient client = MockClient((request) async {
    final path = request.url.path;
    calls.add(path);
    switch (path) {
      case '/api/auth/login/':
        final body = jsonDecode(request.body) as Map;
        final email = body['email'];
        if (djangoPasswords[email] == null || djangoPasswords[email] != body['password']) {
          return _json(400, {'detail': 'No active account found with the given credentials.'});
        }
        return _session(email);
      case '/api/auth/firebase/':
        final email = (jsonDecode(request.body)['id_token'] as String).split('|')[1];
        return users.containsKey(email) ? _session(email) : _json(401, {'detail': 'x'});
      case '/api/users/me/':
        final header = request.headers['Authorization'] ?? '';
        final user = users.values.where((u) => header == 'Bearer access-${u['id']}').firstOrNull;
        return user == null ? _json(401, {'detail': 'x'}) : _json(200, user);
    }
    return _json(404, {'detail': 'Not found.'});
  });
}

void main() {
  installFakeImageHttp();

  late _FakeFirebase firebase;
  late _FakeDjango django;
  late AuthProvider auth;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    firebase = _FakeFirebase();
    django = _FakeDjango();
    auth = AuthProvider(firebaseAuth: firebase);
  });

  Widget app() => MultiProvider(
        providers: [
          ChangeNotifierProvider<AuthProvider>.value(value: auth),
          ChangeNotifierProvider<CartService>.value(value: cartService),
          ChangeNotifierProvider<NotificationService>.value(value: notificationService),
        ],
        child: MaterialApp(theme: AppTheme.light(), home: const LoginScreen()),
      );

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 150));
    }
  }

  Future<void> logIn(WidgetTester tester, String email, String password) async {
    await tester.enterText(find.byType(TextFormField).at(0), email);
    await tester.enterText(find.byType(TextFormField).at(1), password);
    await settle(tester);
    await tester.tap(find.widgetWithText(ElevatedButton, 'Log in'));
    await settle(tester);
  }

  Future<void> run(WidgetTester tester, Future<void> Function() body) =>
      http.runWithClient(body, () => django.client);

  testWidgets('unverified buyer (Firebase) opens the app directly', (tester) async {
    await run(tester, () async {
      await pumpAtWidth(tester, app(), width: 390);
      await logIn(tester, 'juan@example.com', 'Secret123!');

      expect(find.byType(VerifyEmailScreen), findsNothing);
      expect(find.byType(LoginScreen), findsNothing);
      expect(find.byType(HomeScreen), findsOneWidget);
      expect(auth.isLoggedIn, isTrue);
      expect(auth.currentUser!['id'], 7);
      expect(firebase.verificationEmails, 0);
      expect(django.calls, isNot(contains('/api/auth/login/')));
      expect(await apiService.getAccessToken(), 'access-7');
    });
  });

  testWidgets('unverified legacy seller (Django password) opens the app and moves to Firebase', (tester) async {
    await run(tester, () async {
      await pumpAtWidth(tester, app(), width: 390);
      await logIn(tester, 'maria@example.com', 'Palay2026x');

      expect(find.byType(VerifyEmailScreen), findsNothing);
      expect(find.byType(LoginScreen), findsNothing);
      expect(
        find.byType(HomeScreen).evaluate().isNotEmpty || find.byType(SellerDashboardScreen).evaluate().isNotEmpty,
        isTrue,
      );
      expect(auth.currentUser!['id'], 8);
      expect(auth.isSeller, isTrue);
      expect(firebase.verificationEmails, 0);
      expect(firebase.accounts['maria@example.com'], 'Palay2026x', reason: 'linked on the way');
    });
  });

  testWidgets('wrong password and unknown email show the login error, nothing else', (tester) async {
    await run(tester, () async {
      await pumpAtWidth(tester, app(), width: 390);
      for (final attempt in [('juan@example.com', 'Wrong2026x'), ('ghost@example.com', 'Secret123!')]) {
        await logIn(tester, attempt.$1, attempt.$2);
        expect(find.text('Wrong email or password. Please try again.'), findsOneWidget);
        expect(find.byType(VerifyEmailScreen), findsNothing);
        await tester.tap(find.widgetWithText(ElevatedButton, 'OK'));
        await settle(tester);
        expect(find.byType(LoginScreen), findsOneWidget);
      }
      expect(auth.isLoggedIn, isFalse);
      expect(firebase.isSignedIn, isFalse);
      expect(firebase.verificationEmails, 0);
    });
  });

  testWidgets('Forgot password still opens the reset flow', (tester) async {
    await pumpAtWidth(tester, app(), width: 390);
    await tester.tap(find.text('Forgot password?'));
    await settle(tester);
    expect(find.byType(ForgotPasswordScreen), findsOneWidget);
  });
}
