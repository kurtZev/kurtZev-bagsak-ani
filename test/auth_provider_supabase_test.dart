import 'dart:async';
import 'dart:convert';

import 'package:bagsak_ani/services/api_service.dart';
import 'package:bagsak_ani/services/auth_provider.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/fake_supabase_auth.dart';

/// Django stand-in for the sign-in endpoints, with the real
/// /api/auth/supabase/ rules: a known email gets its session; an unknown
/// one needs a name and the 18+ confirmation (adult_confirmed, or a birth
/// date from older builds), else 400 PROFILE_REQUIRED and nothing is
/// created; the role defaults to BUYER. A token for an email Supabase has
/// not confirmed is refused.
class _FakeDjango {
  _FakeDjango(this.supabase);

  final FakeSupabaseAuth supabase;
  final Map<String, Map<String, dynamic>> users = {
    'juan@example.com': {
      'id': 7, 'name': 'Juan', 'email': 'juan@example.com', 'role': 'BUYER',
      'is_seller': false, 'seller_status': 'NONE',
    },
  };
  final Map<String, String> djangoPasswords = {};
  final List<Map<String, dynamic>> exchanges = [];
  final List<String> calls = [];
  Map<String, Object>? exchangeError;
  int _nextId = 20;

  http.Response _json(int status, Object body) =>
      http.Response(jsonEncode(body), status, headers: {'content-type': 'application/json'});

  http.Response _session(String email, {bool created = false}) {
    final user = users[email]!;
    return _json(200, {
      'access': 'django-access-${user['id']}',
      'refresh': 'django-refresh-${user['id']}',
      'user': user,
      'created': created,
      'needs_profile': false,
    });
  }

  late final MockClient client = MockClient((request) async {
    final path = request.url.path;
    calls.add(path);
    switch (path) {
      case '/api/auth/supabase/':
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        exchanges.add(body);
        if (exchangeError != null) {
          return _json(exchangeError!['status'] as int, exchangeError!['body'] as Object);
        }
        final email = (body['access_token'] as String).replaceFirst('supabase-token-', '');
        if (supabase.unconfirmed.contains(email)) {
          return _json(403, {'detail': 'Please confirm your email.', 'error_code': 'EMAIL_NOT_VERIFIED'});
        }
        if (users.containsKey(email)) return _session(email);
        final missing = [
          if ((body['name'] ?? '').toString().trim().length < 2) 'name',
          if ((body['birth_date'] ?? '').toString().isEmpty && body['adult_confirmed'] != true) ...[
            'adult_confirmed',
            'birth_date',
          ],
        ];
        if (missing.isNotEmpty) {
          return _json(400, {
            'detail': 'Please finish your profile.',
            'error_code': 'PROFILE_REQUIRED',
            'needs_profile': true,
            'missing': missing,
          });
        }
        users[email] = {
          'id': _nextId++, 'name': body['name'], 'email': email,
          'role': (body['role'] ?? '').toString().isEmpty ? 'BUYER' : body['role'],
          'is_seller': false, 'seller_status': 'NONE',
        };
        return _session(email, created: true);
      case '/api/auth/login/':
        final body = jsonDecode(request.body) as Map;
        final email = body['email'];
        if (djangoPasswords[email] == null || djangoPasswords[email] != body['password']) {
          return _json(401, {'detail': 'No active account found with the given credentials.'});
        }
        return _session(email);
      case '/api/users/me/':
        final header = request.headers['Authorization'] ?? '';
        final user = users.values.where((u) => header == 'Bearer django-access-${u['id']}').firstOrNull;
        return user == null ? _json(401, {'detail': 'x'}) : _json(200, user);
    }
    return _json(200, <String, dynamic>{});
  });
}

void main() {
  late FakeSupabaseAuth supabase;
  late _FakeDjango django;
  late AuthProvider auth;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    supabase = FakeSupabaseAuth()..accounts['juan@example.com'] = 'Secret123!';
    django = _FakeDjango(supabase);
    auth = AuthProvider(authService: supabase);
  });

  Future<T> withBackend<T>(Future<T> Function() body) => http.runWithClient(body, () => django.client);

  Future<void> login(String email, String password) =>
      withBackend(() => auth.login(email: email, password: password));

  Future<String?> storedAccess() => ApiService().getAccessToken();

  group('email + password login', () {
    test('Supabase sign-in, access token to Django, Django session stored', () async {
      await login(' Juan@Example.com ', 'Secret123!');

      expect(auth.isLoggedIn, isTrue);
      expect(auth.currentUser!['id'], 7);
      expect(django.calls, isNot(contains('/api/auth/login/')));
      expect(django.exchanges.single['access_token'], 'supabase-token-juan@example.com');
      // The Django token -- never the Supabase one -- is what gets stored.
      expect(await storedAccess(), 'django-access-7');
    });

    test('an account only in Django (staff) logs in with its Django password', () async {
      django.users['staff@example.com'] = {
        'id': 3, 'name': 'Staff', 'email': 'staff@example.com', 'role': 'ADMIN',
        'is_seller': false, 'seller_status': 'NONE',
      };
      django.djangoPasswords['staff@example.com'] = 'Admin#2026x';
      await login('staff@example.com', 'Admin#2026x');
      expect(auth.isLoggedIn, isTrue);
      expect(django.calls, contains('/api/auth/login/'));
      expect(django.exchanges, isEmpty);
    });

    test('wrong password and unknown email: 401, nothing stored', () async {
      for (final attempt in [('juan@example.com', 'wrong'), ('nobody@example.com', 'whatever1')]) {
        await expectLater(
          login(attempt.$1, attempt.$2),
          throwsA(isA<ApiException>().having((e) => e.statusCode, 'status', anyOf(400, 401))),
        );
        expect(auth.isLoggedIn, isFalse);
        expect(await storedAccess(), isNull);
      }
      expect(django.exchanges, isEmpty);
    });

    test('disabled, throttled and offline are refused without asking Django', () async {
      supabase.disabled.add('juan@example.com');
      await expectLater(login('juan@example.com', 'Secret123!'),
          throwsA(isA<ApiException>().having((e) => e.statusCode, 'status', 403)));
      supabase.disabled.clear();

      supabase.loginErrorCode = 'too-many-requests';
      await expectLater(login('juan@example.com', 'Secret123!'),
          throwsA(isA<ApiException>().having((e) => e.statusCode, 'status', 429)));

      supabase.loginErrorCode = 'network-request-failed';
      await expectLater(login('juan@example.com', 'Secret123!'), throwsA(isA<NetworkException>()));
      expect(django.calls, isEmpty);
    });

    test('an account linked to another sign-in: refused, Supabase signed out', () async {
      django.exchangeError = {
        'status': 409,
        'body': {'detail': 'Linked to a different sign-in.', 'error_code': 'SUPABASE_ACCOUNT_CONFLICT'},
      };
      await expectLater(login('juan@example.com', 'Secret123!'),
          throwsA(isA<ApiException>().having((e) => e.statusCode, 'status', 409)));
      expect(supabase.isSignedIn, isFalse);
      expect(auth.isLoggedIn, isFalse);
    });

    test('the password is never kept or logged', () async {
      final logs = <String>[];
      final original = debugPrint;
      debugPrint = (String? message, {int? wrapWidth}) => logs.add(message ?? '');
      try {
        await login('juan@example.com', 'Secret123!');
        await login('juan@example.com', 'wrong').catchError((_) {});
      } finally {
        debugPrint = original;
      }
      final prefs = await SharedPreferences.getInstance();
      for (final key in prefs.getKeys()) {
        expect(prefs.get(key).toString(), isNot(contains('Secret123!')), reason: key);
      }
      expect(logs.where((l) => l.contains('Secret123!') || l.contains('supabase-token')), isEmpty);
    });
  });

  group('sign-up', () {
    Future<RegistrationOutcome> register({String email = 'ana@example.com'}) =>
        withBackend(() => auth.registerAccount(
              name: 'Ana Reyes',
              email: email,
              password: 'Harvest2026x',
              passwordConfirm: 'Harvest2026x',
            ));

    test('email confirmation on: waits for the link, then the first sign-in creates the account', () async {
      expect(await register(), RegistrationOutcome.verifyEmail);
      expect(auth.isLoggedIn, isFalse);
      expect(auth.verificationEmailSent, isTrue);
      expect(supabase.metadata['ana@example.com'],
          {'name': 'Ana Reyes', 'adult_confirmed': true});
      expect(django.exchanges, isEmpty, reason: 'nothing in Django before the email is proven');

      // "I opened the link" before opening it: still waiting.
      await expectLater(withBackend(() => auth.completeEmailVerification('ana@example.com')),
          throwsA(isA<EmailVerificationRequired>()));

      supabase.unconfirmed.remove('ana@example.com');
      await withBackend(() => auth.completeEmailVerification('ana@example.com'));
      expect(auth.isLoggedIn, isTrue);
      // Every new account starts as a buyer; Sell starts the seller setup.
      expect(auth.currentUser!['role'], 'BUYER');
      // The profile came from what sign-up saved with the Supabase account.
      expect(django.exchanges.last, containsPair('name', 'Ana Reyes'));
      expect(django.exchanges.last, containsPair('adult_confirmed', true));
      expect(django.exchanges.last.containsKey('birth_date'), isFalse);
      expect(django.exchanges.last.containsKey('role'), isFalse);
    });

    test('email confirmation off: created and signed in at once', () async {
      supabase.confirmEmail = false;
      expect(await register(), RegistrationOutcome.signedIn);
      expect(auth.isLoggedIn, isTrue);
      expect(auth.currentUser!['role'], 'BUYER');
    });

    test('a registered email is refused as EMAIL_ALREADY_REGISTERED', () async {
      await expectLater(register(email: 'juan@example.com'),
          throwsA(isA<ApiException>().having((e) => e.errorCode, 'code', 'EMAIL_ALREADY_REGISTERED')));
      expect(auth.isLoggedIn, isFalse);
    });

    test('resend sends the confirmation again to the waiting email', () async {
      await register();
      await withBackend(auth.resendVerificationEmail);
      expect(supabase.resentTo, ['ana@example.com']);
    });

    test('logging in before the link was opened says to confirm the email', () async {
      await register();
      await expectLater(login('ana@example.com', 'Harvest2026x'), throwsA(isA<EmailVerificationRequired>()));
      expect(django.exchanges, isEmpty);
    });
  });

  group('Continue with Google (and email links) through Supabase events', () {
    Future<String?> externalSignIn(void Function() trigger) async {
      final done = Completer<String?>();
      auth.onExternalSignIn = (error) {
        if (!done.isCompleted) done.complete(error);
      };
      await withBackend(() async {
        await auth.initSession();
        auth.startListening();
      });
      trigger();
      return done.future.timeout(const Duration(seconds: 5));
    }

    test('the button only opens Google; nothing is signed in yet', () async {
      await withBackend(auth.signInWithGoogle);
      expect(supabase.googleCalls, 1);
      expect(auth.isLoggedIn, isFalse);
    });

    test('an existing account comes back from Google signed in', () async {
      final error = await externalSignIn(() => supabase.completeGoogle('juan@example.com'));
      expect(error, isNull);
      expect(auth.isLoggedIn, isTrue);
      expect(auth.currentUser!['id'], 7);
      expect(await storedAccess(), 'django-access-7');
    });

    test('a new Google account with a name is created at once, as a buyer', () async {
      final error = await externalSignIn(
          () => supabase.completeGoogle('pedro@gmail.com', meta: {'full_name': 'Pedro Santos'}));
      expect(error, isNull);
      expect(auth.profileRequired, isFalse, reason: 'no extra screen when Google gives the name');
      expect(auth.isLoggedIn, isTrue);
      expect(auth.currentUser!['email'], 'pedro@gmail.com');
      expect(auth.currentUser!['role'], 'BUYER');
      expect(django.exchanges.last, containsPair('name', 'Pedro Santos'));
      expect(django.exchanges.last, containsPair('adult_confirmed', true));
    });

    test('a new Google account without a name only asks for the name', () async {
      final error = await externalSignIn(() => supabase.completeGoogle('pedro@gmail.com'));
      expect(error, isNull);
      expect(auth.isLoggedIn, isFalse);
      expect(auth.profileRequired, isTrue);
      expect(auth.missingProfile, ['name']);
      expect(supabase.isSignedIn, isTrue, reason: 'kept for the finish-profile screen');

      await withBackend(() => auth.completeProfile(name: 'Pedro Santos'));
      expect(auth.isLoggedIn, isTrue);
      expect(auth.profileRequired, isFalse);
      expect(auth.currentUser!['role'], 'BUYER');
      expect(django.exchanges.last, containsPair('name', 'Pedro Santos'));
    });

    test('leaving the finish-profile screen signs out of Supabase', () async {
      await externalSignIn(() => supabase.completeGoogle('pedro@gmail.com'));
      await withBackend(auth.cancelProfile);
      expect(auth.profileRequired, isFalse);
      expect(supabase.isSignedIn, isFalse);
    });

    test('a refused sign-in is reported and Supabase is signed out', () async {
      django.exchangeError = {
        'status': 401,
        'body': {'detail': 'Your sign-in could not be verified. Please log in again.'},
      };
      final error = await externalSignIn(() => supabase.completeGoogle('juan@example.com'));
      expect(error, contains('could not be verified'));
      expect(auth.isLoggedIn, isFalse);
      expect(supabase.isSignedIn, isFalse);
    });

    test("the app's own password login is not handled twice", () async {
      await withBackend(() async {
        await auth.initSession();
        auth.startListening();
      });
      var external = 0;
      auth.onExternalSignIn = (_) => external++;
      await login('juan@example.com', 'Secret123!');
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(external, 0);
      expect(django.exchanges, hasLength(1));
    });
  });

  group('start-up and sign-out', () {
    test('Google (web) came back before start-up: the Django session is built', () async {
      supabase.completeGoogle('juan@example.com');
      final restored = await withBackend(auth.initSession);
      expect(restored, isTrue);
      expect(auth.isLoggedIn, isTrue);
      expect(django.exchanges, hasLength(1));
    });

    test('a new Google account at start-up waits on its profile', () async {
      supabase.completeGoogle('pedro@gmail.com');
      final restored = await withBackend(auth.initSession);
      expect(restored, isFalse);
      expect(auth.profileRequired, isTrue);
      expect(supabase.isSignedIn, isTrue);
    });

    test('logout signs out of Supabase and clears the Django session', () async {
      await login('juan@example.com', 'Secret123!');
      await withBackend(auth.logout);
      expect(auth.isLoggedIn, isFalse);
      expect(supabase.isSignedIn, isFalse);
      expect(await storedAccess(), isNull);
    });
  });

  group('forgot password', () {
    test('sends the reset link through Supabase, not Django', () async {
      await withBackend(() => auth.sendPasswordResetEmail('juan@example.com'));
      expect(supabase.resetEmails, ['juan@example.com']);
      expect(django.calls, isEmpty);
    });

    test('network failure and rate limits surface as before', () async {
      supabase.resetErrorCode = 'network-request-failed';
      await expectLater(withBackend(() => auth.sendPasswordResetEmail('juan@example.com')),
          throwsA(isA<NetworkException>()));
      supabase.resetErrorCode = 'too-many-requests';
      await expectLater(withBackend(() => auth.sendPasswordResetEmail('juan@example.com')),
          throwsA(isA<ApiException>().having((e) => e.statusCode, 'statusCode', 429)));
    });

    test('the link opens "set a new password"; saving it signs in', () async {
      var opened = 0;
      auth.onPasswordRecovery = () => opened++;
      await withBackend(() async {
        await auth.initSession();
        auth.startListening();
      });
      supabase.openRecoveryLink('juan@example.com');
      expect(auth.recoveringPassword, isTrue);
      expect(opened, 1);

      await withBackend(() => auth.setNewPassword('NewHarvest#2027'));
      expect(supabase.accounts['juan@example.com'], 'NewHarvest#2027');
      expect(auth.recoveringPassword, isFalse);
      expect(auth.isLoggedIn, isTrue);
    });
  });
}
