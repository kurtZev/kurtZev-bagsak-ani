import 'dart:convert';

import 'package:bagsak_ani/services/api_service.dart';
import 'package:bagsak_ani/services/auth_provider.dart';
import 'package:bagsak_ani/services/firebase_auth_service.dart';
import 'package:firebase_auth/firebase_auth.dart' show User;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FirebaseAccount {
  _FirebaseAccount(this.password);
  String password;
  bool verified = false;
  String? name;
}

/// Firebase stand-in with email verification. The signed-in user's
/// `emailVerified` only changes on sign-in or reload, like the real SDK.
class _FakeFirebase extends FirebaseAuthService {
  _FakeFirebase() : super();

  final Map<String, _FirebaseAccount> accounts = {};
  String? _current;
  bool _cachedVerified = false;
  int verificationEmailsSent = 0;
  int reloads = 0;
  String? registerErrorCode;
  String? sendErrorCode;

  FirebaseAuthServiceException _error(String code) =>
      FirebaseAuthServiceException(FirebaseAuthService.messageForCode(code), code: code);

  /// The user opens the link in the email.
  void clickVerificationLink(String email) => accounts[email]!.verified = true;

  @override
  bool get isSignedIn => _current != null;
  @override
  bool get isEmailVerified => _current != null && _cachedVerified;
  @override
  String? get currentEmail => _current;
  @override
  User? get currentUser => null;

  @override
  Future<User> loginWithEmailAndPassword({required String email, required String password}) async {
    final account = accounts[email.trim().toLowerCase()];
    if (account == null || account.password != password) throw _error('invalid-credential');
    _current = email.trim().toLowerCase();
    _cachedVerified = account.verified;
    return _NoUser();
  }

  @override
  Future<User> registerWithEmailAndPassword({required String email, required String password}) async {
    if (registerErrorCode != null) throw _error(registerErrorCode!);
    final key = email.trim().toLowerCase();
    if (accounts.containsKey(key)) throw _error('email-already-in-use');
    accounts[key] = _FirebaseAccount(password);
    _current = key;
    _cachedVerified = false;
    return _NoUser();
  }

  @override
  Future<void> updateDisplayName(String name) async => accounts[_current]!.name = name;

  @override
  Future<void> sendEmailVerification() async {
    if (_current == null) throw _error('no-current-user');
    if (sendErrorCode != null) throw _error(sendErrorCode!);
    verificationEmailsSent++;
  }

  @override
  Future<User?> reloadUser() async {
    reloads++;
    if (_current != null) _cachedVerified = accounts[_current]!.verified;
    return null;
  }

  /// `fb|email|verified|name` -- read by the fake backend like real claims.
  @override
  Future<String?> getIdToken({bool forceRefresh = false}) async {
    if (_current == null) return null;
    final account = accounts[_current]!;
    final verified = forceRefresh ? account.verified : _cachedVerified;
    return 'fb|$_current|$verified|${account.name ?? ''}';
  }

  @override
  Future<void> logout() async => _current = null;
}

class _NoUser implements User {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _DjangoUser {
  _DjangoUser(this.id, this.email, this.name, {this.password});
  final int id;
  final String email;
  final String name;
  final String? password;
  bool linked = false;
  Map<String, dynamic> get json => {'id': id, 'email': email, 'name': name, 'is_seller': false};
}

/// Django stand-in applying the real /api/auth/firebase/ rules: a linked
/// account signs in by UID; an unlinked existing account needs a verified
/// email or its own Django access token; a new account needs a verified email.
class _FakeDjango {
  final Map<String, _DjangoUser> users = {};
  final List<String> calls = [];
  int _nextId = 100;

  _DjangoUser addUser(String email, {String? password, bool linked = false}) =>
      users[email] = _DjangoUser(_nextId++, email, 'Existing User', password: password)..linked = linked;

  http.Response _json(int status, Object body) =>
      http.Response(jsonEncode(body), status, headers: {'content-type': 'application/json'});

  http.Response _session(_DjangoUser u) => _json(200, {
        'access': 'django-access-${u.id}',
        'refresh': 'django-refresh-${u.id}',
        'user': u.json,
      });

  _DjangoUser? _bearer(http.Request r) {
    final header = r.headers['Authorization'] ?? '';
    return users.values.where((u) => header == 'Bearer django-access-${u.id}').firstOrNull;
  }

  late final MockClient client = MockClient((request) async {
    final path = request.url.path;
    calls.add(path);
    switch (path) {
      case '/api/auth/login/':
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        final user = users[body['email']];
        if (user == null || user.password == null || user.password != body['password']) {
          return _json(401, {'detail': 'No active account found with the given credentials.'});
        }
        return _session(user);
      case '/api/auth/register/':
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        addUser(body['email'], password: body['password']);
        return _json(201, {'message': 'User registered successfully.'});
      case '/api/auth/firebase/':
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        // Only the verified token counts; anything else the app sends is ignored.
        final parts = (body['id_token'] as String).split('|');
        final email = parts[1];
        final verified = parts[2] == 'true';
        final existing = users[email];
        if (existing != null) {
          final proven = _bearer(request)?.email == email;
          if (!existing.linked && !(verified || proven)) {
            return _json(403, {'detail': 'Please verify your email.', 'error_code': 'EMAIL_NOT_VERIFIED'});
          }
          existing.linked = true;
          return _session(existing);
        }
        if (!verified) {
          return _json(403, {'detail': 'Please verify your email.', 'error_code': 'EMAIL_NOT_VERIFIED'});
        }
        final created = users[email] = _DjangoUser(_nextId++, email, parts[3])..linked = true;
        return _session(created);
      case '/api/users/me/':
        final user = _bearer(request);
        return user == null ? _json(401, {'detail': 'Not authenticated.'}) : _json(200, user.json);
      default:
        return _json(200, <String, dynamic>{});
    }
  });
}

void main() {
  late _FakeFirebase firebase;
  late _FakeDjango django;
  late AuthProvider auth;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    firebase = _FakeFirebase();
    django = _FakeDjango();
    auth = AuthProvider(firebaseAuth: firebase);
  });

  Future<T> backend<T>(Future<T> Function() body) => http.runWithClient(body, () => django.client);

  Future<bool> register(String email, {String name = 'Ana Reyes', String password = 'Secret123!'}) =>
      backend(() => auth.registerAccount(
            name: name,
            email: email,
            password: password,
            passwordConfirm: password,
          ));

  Future<String?> storedAccess() => ApiService().getAccessToken();

  group('registration', () {
    test('creates the Firebase account and sends the verification email', () async {
      expect(await register('ana@example.com'), isTrue);

      expect(firebase.accounts['ana@example.com']!.name, 'Ana Reyes');
      expect(firebase.verificationEmailsSent, 1);
      expect(auth.pendingVerificationEmail, 'ana@example.com');
      // No Django account and no session until the email is verified.
      expect(django.users, isEmpty);
      expect(auth.isLoggedIn, isFalse);
      expect(await storedAccess(), isNull);
    });

    test('an email already in Firebase is refused with a friendly message', () async {
      firebase.accounts['ana@example.com'] = _FirebaseAccount('x');
      await expectLater(
        register('ana@example.com'),
        throwsA(isA<ApiException>()
            .having((e) => e.statusCode, 'status', 409)
            .having((e) => e.message, 'message', contains('already exists'))),
      );
      expect(firebase.verificationEmailsSent, 0);
    });

    test('a weak password is refused with a friendly message', () async {
      firebase.registerErrorCode = 'weak-password';
      await expectLater(
        register('ana@example.com'),
        throwsA(isA<ApiException>().having((e) => e.message, 'message', contains('too weak'))),
      );
    });

    test('when Firebase sign-up is unusable, the previous Django sign-up is used', () async {
      firebase.registerErrorCode = 'operation-not-allowed';
      expect(await register('ana@example.com'), isFalse);
      expect(django.calls, contains('/api/auth/register/'));
      expect(django.users.keys, ['ana@example.com']);
    });
  });

  group('verification screen actions', () {
    setUp(() async => register('ana@example.com'));

    test('resend sends another email', () async {
      await backend(auth.resendVerificationEmail);
      expect(firebase.verificationEmailsSent, 2);
    });

    test('resending too often gives a friendly message', () async {
      firebase.sendErrorCode = 'too-many-requests';
      await expectLater(
        backend(auth.resendVerificationEmail),
        throwsA(isA<ApiException>()
            .having((e) => e.statusCode, 'status', 429)
            .having((e) => e.message, 'message', 'Too many login attempts. Please try again later.')),
      );
    });

    test('verification state refreshes from Firebase', () async {
      expect(await backend(auth.refreshEmailVerification), isFalse);
      firebase.clickVerificationLink('ana@example.com');
      expect(await backend(auth.refreshEmailVerification), isTrue);
      expect(firebase.reloads, 2);
    });

    test('an unverified user cannot finish and gets the verification state', () async {
      await expectLater(
        backend(auth.completeEmailVerification),
        throwsA(isA<EmailVerificationRequired>()),
      );
      expect(auth.isLoggedIn, isFalse);
      expect(django.calls, isNot(contains('/api/auth/firebase/')));
      expect(await storedAccess(), isNull);
    });

    test('a verified user proceeds: Django account created, session stored', () async {
      firebase.clickVerificationLink('ana@example.com');
      await backend(auth.completeEmailVerification);

      final created = django.users['ana@example.com']!;
      expect(created.name, 'Ana Reyes');
      expect(auth.isLoggedIn, isTrue);
      expect(auth.currentUser!['id'], created.id);
      expect(await storedAccess(), 'django-access-${created.id}');
    });

    test('back to login signs out of Firebase', () async {
      await backend(auth.cancelEmailVerification);
      expect(firebase.isSignedIn, isFalse);
      expect(auth.pendingVerificationEmail, isNull);
    });
  });

  group('login and verification', () {
    Future<void> login(String email, String password) =>
        backend(() => auth.login(email: email, password: password));

    test('an unverified new account is sent to the verification screen', () async {
      await register('ana@example.com');
      await backend(auth.cancelEmailVerification); // e.g. the app was closed

      await expectLater(
        login('ana@example.com', 'Secret123!'),
        throwsA(isA<EmailVerificationRequired>().having((e) => e.email, 'email', 'ana@example.com')),
      );
      expect(auth.isLoggedIn, isFalse);
      expect(await storedAccess(), isNull);
      // Still signed in to Firebase, so the screen can resend and check.
      expect(auth.pendingVerificationEmail, 'ana@example.com');
    });

    test('once verified, logging in works normally', () async {
      await register('ana@example.com');
      firebase.clickVerificationLink('ana@example.com');
      await backend(auth.cancelEmailVerification);

      await login('ana@example.com', 'Secret123!');
      expect(auth.isLoggedIn, isTrue);
      expect(django.users['ana@example.com']!.linked, isTrue);
    });

    test('an already migrated user with an unverified email is not locked out', () async {
      final juan = django.addUser('juan@example.com', password: 'Secret123!', linked: true);
      firebase.accounts['juan@example.com'] = _FirebaseAccount('Secret123!');

      await login('juan@example.com', 'Secret123!');
      expect(auth.isLoggedIn, isTrue);
      expect(auth.currentUser!['id'], juan.id);
      expect(firebase.verificationEmailsSent, 0);
      expect(django.calls, isNot(contains('/api/auth/login/')));
    });

    test('an existing Django account is migrated without a verification step', () async {
      final juan = django.addUser('juan@example.com', password: 'Secret123!');

      await login('juan@example.com', 'Secret123!');
      expect(auth.isLoggedIn, isTrue);
      expect(auth.currentUser!['id'], juan.id);
      expect(juan.linked, isTrue);
      expect(firebase.accounts['juan@example.com']!.verified, isFalse);
      expect(firebase.verificationEmailsSent, 0);
    });

    test('an unlinked Firebase account with the Django password still gets in', () async {
      final juan = django.addUser('juan@example.com', password: 'Secret123!');
      firebase.accounts['juan@example.com'] = _FirebaseAccount('Secret123!');

      await login('juan@example.com', 'Secret123!');
      expect(auth.isLoggedIn, isTrue);
      expect(auth.currentUser!['id'], juan.id);
      expect(juan.linked, isTrue);
    });

    test('a wrong password is still a wrong password, not a verification prompt', () async {
      await register('ana@example.com');
      await backend(auth.cancelEmailVerification);
      await expectLater(
        login('ana@example.com', 'wrong-password'),
        throwsA(isA<ApiException>()
            .having((e) => e, 'type', isNot(isA<EmailVerificationRequired>()))
            .having((e) => e.statusCode, 'status', anyOf(400, 401))),
      );
    });
  });
}
