import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:bagsak_ani/screens/auth/forgot_password_screen.dart';
import 'package:bagsak_ani/screens/auth/login_screen.dart';
import 'package:bagsak_ani/screens/auth/verify_email_screen.dart';
import 'package:bagsak_ani/screens/simple/simple_home_screen.dart';
import 'package:bagsak_ani/services/api_service.dart';
import 'package:bagsak_ani/services/auth_provider.dart';
import 'package:bagsak_ani/services/cart_service.dart';
import 'package:bagsak_ani/services/notification_service.dart';
import 'package:bagsak_ani/theme/app_theme.dart';

import 'helpers/fake_supabase_auth.dart';
import 'responsive_overflow_test.dart' show installFakeImageHttp, pumpAtWidth;

/// Login screen -> real AuthProvider -> Supabase stand-in + Django stand-in.

class _FakeDjango {
  // Juan: buyer with a Supabase account. Maria: approved seller only in
  // Django (password checked by /api/auth/login/), like the staff admin.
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
      case '/api/auth/supabase/':
        final email = (jsonDecode(request.body)['access_token'] as String).replaceFirst('supabase-token-', '');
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

  late FakeSupabaseAuth supabase;
  late _FakeDjango django;
  late AuthProvider auth;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    supabase = FakeSupabaseAuth()..accounts['juan@example.com'] = 'Secret123!';
    django = _FakeDjango();
    auth = AuthProvider(authService: supabase);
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

  testWidgets('a Supabase account opens the app directly', (tester) async {
    await run(tester, () async {
      await pumpAtWidth(tester, app(), width: 390);
      await logIn(tester, 'juan@example.com', 'Secret123!');

      expect(find.byType(VerifyEmailScreen), findsNothing);
      expect(find.byType(LoginScreen), findsNothing);
      expect(find.byType(SimpleHomeScreen), findsOneWidget);
      expect(auth.isLoggedIn, isTrue);
      expect(auth.currentUser!['id'], 7);
      expect(django.calls, contains('/api/auth/supabase/'));
      expect(django.calls, isNot(contains('/api/auth/login/')));
      expect(await apiService.getAccessToken(), 'access-7');
    });
  });

  testWidgets('an account only in Django (password) still logs in', (tester) async {
    await run(tester, () async {
      await pumpAtWidth(tester, app(), width: 390);
      await logIn(tester, 'maria@example.com', 'Palay2026x');

      expect(find.byType(LoginScreen), findsNothing);
      expect(find.byType(SimpleHomeScreen).evaluate().isNotEmpty, isTrue);
      expect(auth.currentUser!['id'], 8);
      expect(auth.isSeller, isTrue);
      expect(django.calls, contains('/api/auth/login/'));
    });
  });

  testWidgets('an email whose link was never opened goes to Verify your email', (tester) async {
    supabase
      ..accounts['ana@example.com'] = 'Harvest2026x'
      ..unconfirmed.add('ana@example.com');
    await run(tester, () async {
      await pumpAtWidth(tester, app(), width: 390);
      await logIn(tester, 'ana@example.com', 'Harvest2026x');
      expect(find.byType(VerifyEmailScreen), findsOneWidget);
      expect(auth.isLoggedIn, isFalse);
      expect(django.calls, isNot(contains('/api/auth/supabase/')));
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
      expect(supabase.isSignedIn, isFalse);
    });
  });

  testWidgets('Continue with Google is offered and opens Google', (tester) async {
    await pumpAtWidth(tester, app(), width: 390);
    expect(find.text('Continue with Google'), findsOneWidget);
    await tester.tap(find.byKey(const Key('google_sign_in_button')));
    await settle(tester);
    expect(supabase.googleCalls, 1);
  });

  testWidgets('Forgot password still opens the reset flow', (tester) async {
    await pumpAtWidth(tester, app(), width: 390);
    await tester.ensureVisible(find.text('Forgot password?'));
    await tester.tap(find.text('Forgot password?'));
    await settle(tester);
    expect(find.byType(ForgotPasswordScreen), findsOneWidget);
  });
}
