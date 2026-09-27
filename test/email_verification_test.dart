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
  _FirebaseAccount(this.password, {this.name});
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
    final key = email.trim().toLowerCase();
    if (accounts.containsKey(key)) throw _error('email-already-in-use');
    accounts[key] = _FirebaseAccount(password);
    _current = key;
    _cachedVerified = false;
    return _NoUser();
  }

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
  bool hasSellerApplication = false;
  Map<String, dynamic> get json => {
        'id': id,
        'email': email,
        'name': name,
        'is_seller': false,
        'seller_status': hasSellerApplication ? 'PENDING' : 'NONE',
      };
}

/// Django stand-in applying the real rules:
/// * /api/auth/firebase/register/ validates like /api/auth/register/, then
///   creates the Firebase account and a linked Django user without a password.
/// * /api/auth/firebase/ signs in a linked account; an unlinked existing one
///   needs a verified email or its own Django access token; a new one needs
///   a verified email.
class _FakeDjango {
  _FakeDjango(this.firebase);

  final _FakeFirebase firebase;
  final Map<String, _DjangoUser> users = {};
  final List<String> calls = [];
  int? registerStatusOverride;
  int? exchangeStatusOverride;
  int _nextId = 100;

  _DjangoUser addUser(String email, {String? password, bool linked = false, String name = 'Existing User'}) =>
      users[email] = _DjangoUser(_nextId++, email, name, password: password)..linked = linked;

  http.Response _json(int status, Object body) =>
      http.Response(jsonEncode(body), status, headers: {'content-type': 'application/json'});

  http.Response _session(_DjangoUser u) => _json(200, {
        'access': 'django-access-${u.id}',
        'refresh': 'django-refresh-${u.id}',
        'user': u.json,
      });

  _DjangoUser? _bearer(http.BaseRequest r) {
    final header = r.headers['Authorization'] ?? '';
    return users.values.where((u) => header == 'Bearer django-access-${u.id}').firstOrNull;
  }

  Map<String, List<String>>? _validateRegistration(Map<String, dynamic> body) {
    final email = (body['email'] as String).trim().toLowerCase();
    final password = body['password'] as String;
    if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(email)) {
      return {'email': ['Enter a valid email address.']};
    }
    if (users.containsKey(email)) return {'email': ['A user with this email already exists.']};
    if (password.length < 8 || !RegExp(r'\d').hasMatch(password)) {
      return {'password': ['This password is too short. It must contain at least 8 characters.']};
    }
    if (password != body['password_confirm']) return {'password_confirm': ['Passwords do not match.']};
    return null;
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
        final errors = _validateRegistration(body);
        if (errors != null) return _json(400, errors);
        addUser(body['email'], password: body['password'], name: body['name']);
        return _json(201, {'message': 'User registered successfully.'});
      case '/api/auth/firebase/register/':
        if (registerStatusOverride != null) return _json(registerStatusOverride!, {'detail': 'Unavailable.'});
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        final errors = _validateRegistration(body);
        if (errors != null) return _json(400, errors);
        final email = body['email'] as String;
        firebase.accounts[email] = _FirebaseAccount(body['password'], name: body['name']);
        final created = addUser(email, name: body['name'], linked: true);
        return _json(201, {'message': 'Account created.', 'user': created.json});
      case '/api/auth/firebase/':
        if (exchangeStatusOverride != null) return _json(exchangeStatusOverride!, {'detail': 'Error.'});
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        // Only the verified token counts; anything else the app sends is ignored.
        final parts = (body['id_token'] as String).split('|');
        final email = parts[1];
        final verified = parts[2] == 'true';
        final existing = users[email];
        if (existing != null) {
          final password = body['password'];
          final proven = password != null && existing.password != null && password == existing.password;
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
      case '/api/seller/apply/':
        final user = _bearer(request);
        if (user == null) return _json(401, {'detail': 'Not authenticated.'});
        user.hasSellerApplication = true;
        return _json(201, {
          'seller': {'status': 'PENDING', 'shop_name': 'Reyes Family Farm'},
          'user': user.json,
        });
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
    django = _FakeDjango(firebase);
    auth = AuthProvider(firebaseAuth: firebase);
  });

  Future<T> backend<T>(Future<T> Function() body) => http.runWithClient(body, () => django.client);

  Future<RegistrationOutcome> register(
    String email, {
    String name = 'Ana Reyes',
    String password = 'Harvest2026x',
    String? confirm,
  }) =>
      backend(() => auth.registerAccount(
            name: name,
            email: email,
            password: password,
            passwordConfirm: confirm ?? password,
          ));

  Future<String?> storedAccess() => ApiService().getAccessToken();

  /// A Firebase account with no Django user, as the previous app version's
  /// sign-up left behind, signed in on the verification screen.
  Future<void> signedInUnlinkedFirebaseAccount(String email) async {
    firebase.accounts[email] = _FirebaseAccount('Harvest2026x', name: 'Ana Reyes');
    await firebase.loginWithEmailAndPassword(email: email, password: 'Harvest2026x');
  }

  group('buyer registration', () {
    test('creates the linked accounts, sends verification and signs in', () async {
      expect(await register('Ana@Example.com'), RegistrationOutcome.signedIn);

      final ana = django.users['ana@example.com']!;
      expect(ana.linked, isTrue);
      expect(ana.password, isNull, reason: 'Django keeps no password');
      expect(firebase.accounts['ana@example.com']!.name, 'Ana Reyes');
      expect(firebase.verificationEmailsSent, 1);

      expect(auth.isLoggedIn, isTrue);
      expect(auth.currentUser!['id'], ana.id);
      expect(auth.isBuyerMode, isTrue);
      expect(await storedAccess(), 'django-access-${ana.id}');
      expect(django.calls, containsAllInOrder(['/api/auth/firebase/register/', '/api/auth/firebase/']));
      expect(django.calls, isNot(contains('/api/auth/login/')));
      expect(django.calls, isNot(contains('/api/auth/register/')));
    });

    test('duplicate email keeps the existing message and creates nothing', () async {
      django.addUser('ana@example.com', password: 'Harvest2026x');
      await expectLater(
        register('ana@example.com'),
        throwsA(isA<ApiException>()
            .having((e) => e.statusCode, 'status', 400)
            .having((e) => e.message, 'message', contains('already exists'))),
      );
      expect(firebase.accounts, isEmpty);
      expect(firebase.verificationEmailsSent, 0);
      expect(auth.isLoggedIn, isFalse);
    });

    test('invalid password is refused with the existing message', () async {
      await expectLater(
        register('ana@example.com', password: 'short'),
        throwsA(isA<ApiException>()
            .having((e) => e.statusCode, 'status', 400)
            .having((e) => e.message, 'message', contains('too short'))),
      );
      await expectLater(
        register('ana@example.com', confirm: 'Different2026x'),
        throwsA(isA<ApiException>().having((e) => e.message, 'message', contains('do not match'))),
      );
      expect(django.users, isEmpty);
      expect(firebase.accounts, isEmpty);
    });

    test('invalid email is refused', () async {
      await expectLater(
        register('not-an-email'),
        throwsA(isA<ApiException>().having((e) => e.statusCode, 'status', 400)),
      );
      expect(django.users, isEmpty);
    });

    test('a failed verification email never blocks the new account', () async {
      firebase.sendErrorCode = 'too-many-requests';
      expect(await register('ana@example.com'), RegistrationOutcome.signedIn);
      expect(auth.isLoggedIn, isTrue);
    });

    for (final status in [404, 503]) {
      test('server without Firebase sign-up ($status): previous sign-up, then log in', () async {
        django.registerStatusOverride = status;
        expect(await register('ana@example.com'), RegistrationOutcome.logInToContinue);
        expect(django.users['ana@example.com']!.password, 'Harvest2026x');
        expect(firebase.accounts, isEmpty);
        expect(auth.isLoggedIn, isFalse);
      });
    }

    test('if signing in right after fails, the account exists and login is asked', () async {
      django.exchangeStatusOverride = 500;
      expect(await register('ana@example.com'), RegistrationOutcome.logInToContinue);
      expect(django.users['ana@example.com'], isNotNull);
      expect(auth.isLoggedIn, isFalse);
      expect(firebase.isSignedIn, isFalse);
      expect(await storedAccess(), isNull);

      django.exchangeStatusOverride = null;
      await backend(() => auth.login(email: 'ana@example.com', password: 'Harvest2026x'));
      expect(auth.currentUser!['id'], django.users['ana@example.com']!.id);
    });

    test('logging in later uses the same account', () async {
      await register('ana@example.com');
      final id = auth.currentUser!['id'];
      await backend(auth.logout);

      await backend(() => auth.login(email: 'ana@example.com', password: 'Harvest2026x'));
      expect(auth.currentUser!['id'], id);
      expect(django.users, hasLength(1));
      expect(django.calls, isNot(contains('/api/auth/login/')));
    });

    test('the new buyer can apply to become a seller on the same account', () async {
      await register('ana@example.com');
      final ana = django.users['ana@example.com']!;

      await backend(() => auth.registerSeller(fields: {'shop_name': 'Reyes Family Farm'}));
      expect(ana.hasSellerApplication, isTrue);
      expect(auth.sellerStatus, 'PENDING');
      expect(auth.isSeller, isFalse);
      expect(auth.currentMode, 'buyer');
      expect(django.users, hasLength(1), reason: 'no separate seller account');
    });
  });

  group('verification screen actions', () {
    setUp(() => signedInUnlinkedFirebaseAccount('ana@example.com'));

    test('resend sends the email', () async {
      await backend(auth.resendVerificationEmail);
      expect(firebase.verificationEmailsSent, 1);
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

    test('an unverified, unlinked Firebase account is sent to the verification screen', () async {
      firebase.accounts['ana@example.com'] = _FirebaseAccount('Harvest2026x', name: 'Ana Reyes');

      await expectLater(
        login('ana@example.com', 'Harvest2026x'),
        throwsA(isA<EmailVerificationRequired>().having((e) => e.email, 'email', 'ana@example.com')),
      );
      expect(auth.isLoggedIn, isFalse);
      expect(await storedAccess(), isNull);
      // Still signed in to Firebase, so the screen can resend and check.
      expect(auth.pendingVerificationEmail, 'ana@example.com');
    });

    test('once verified, logging in works normally', () async {
      firebase.accounts['ana@example.com'] = _FirebaseAccount('Harvest2026x', name: 'Ana Reyes');
      firebase.clickVerificationLink('ana@example.com');

      await login('ana@example.com', 'Harvest2026x');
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
      firebase.accounts['ana@example.com'] = _FirebaseAccount('Harvest2026x');
      await expectLater(
        login('ana@example.com', 'wrong-password'),
        throwsA(isA<ApiException>()
            .having((e) => e, 'type', isNot(isA<EmailVerificationRequired>()))
            .having((e) => e.statusCode, 'status', anyOf(400, 401))),
      );
    });
  });
}
