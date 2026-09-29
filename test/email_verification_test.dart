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
  _DjangoUser(this.id, this.email, this.name, {this.password, this.role = 'BUYER', this.verified = false});
  final int id;
  final String email;
  final String name;
  final String? password;
  String role;
  bool verified;
  bool linked = false;
  bool hasSellerApplication = false;
  bool approved = false;
  Map<String, dynamic> get json => {
        'id': id,
        'email': email,
        'name': name,
        'role': role,
        'is_seller': approved,
        'has_seller_profile': hasSellerApplication,
        'seller_status': approved ? 'APPROVED' : (hasSellerApplication ? 'PENDING' : 'NONE'),
      };
}

/// Django stand-in applying the real rules:
/// * sign-up: send-code (409 for a registered email) -> verify-code (returns
///   a proof) -> /api/auth/register/ or /api/auth/firebase/register/, which
///   require the proof and create verified accounts.
/// * /api/auth/firebase/ signs in a linked account; an unlinked existing one
///   needs a verified email or its Django password; a new one needs a
///   verified email. No session for an unverified account.
/// * /api/auth/login/ refuses linked accounts, and unverified ones with
///   EMAIL_NOT_VERIFIED after emailing a code.
/// * resend-verification / verify-email: codes for existing accounts.
class _FakeDjango {
  _FakeDjango(this.firebase);

  final _FakeFirebase firebase;
  final Map<String, _DjangoUser> users = {};
  final List<String> calls = [];
  int? registerStatusOverride;
  int? exchangeStatusOverride;
  /// Stores this role instead of the requested one (a misbehaving server).
  String? storedRoleOverride;
  final List<Map<String, dynamic>> registerBodies = [];
  int _nextId = 100;

  /// The code last emailed to each address ("the user's inbox").
  final Map<String, String> inbox = {};
  int codesSent = 0;
  int _nextCode = 482913;

  _DjangoUser addUser(
    String email, {
    String? password,
    bool linked = false,
    bool verified = false,
    String name = 'Existing User',
    String role = 'BUYER',
  }) =>
      users[email] = _DjangoUser(_nextId++, email, name, password: password, role: role, verified: verified)
        ..linked = linked;

  void _emailCode(String email) {
    inbox[email] = '${_nextCode++}';
    codesSent++;
  }

  http.Response _notVerified(_DjangoUser u) {
    _emailCode(u.email);
    return _json(403, {
      'detail': 'Please verify your email address, then log in again.',
      'error_code': 'EMAIL_NOT_VERIFIED',
      'verification_sent': true,
    });
  }

  static const _codeSent = {'message': 'Code sent.', 'expires_in': 600, 'resend_cooldown': 60};
  static final _invalidCode = {'detail': 'That code is not correct.', 'error_code': 'INVALID_CODE', 'attempts_remaining': 4};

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
    if (users.containsKey(email)) {
      return {'email': ['This email is already registered. Please log in or use a different email.']};
    }
    if (password.length < 8 || !RegExp(r'\d').hasMatch(password)) {
      return {'password': ['This password is too short. It must contain at least 8 characters.']};
    }
    if (password != body['password_confirm']) return {'password_confirm': ['Passwords do not match.']};
    // As UserRegistrationSerializer: required, BUYER or SELLER only.
    final role = (body['role'] ?? '').toString().trim().toUpperCase();
    if (role.isEmpty) return {'role': ['Please choose an account type: Buyer or Seller.']};
    if (role != 'BUYER' && role != 'SELLER') {
      return {'role': ['Invalid role selected. Must be BUYER or SELLER.']};
    }
    if (body['email_verification_token'] != 'proof|$email') {
      return {
        'detail': ['Please verify your email address before creating your account.'],
        'error_code': ['EMAIL_VERIFICATION_REQUIRED'],
      };
    }
    return null;
  }

  http.Response? _registrationError(Map<String, dynamic> body) {
    final errors = _validateRegistration(body);
    if (errors == null) return null;
    if (errors.containsKey('error_code')) {
      return _json(400, {'detail': errors['detail']!.first, 'error_code': errors['error_code']!.first});
    }
    return _json(400, errors);
  }

  String _storedRole(Map<String, dynamic> body) =>
      storedRoleOverride ?? body['role'].toString().trim().toUpperCase();

  late final MockClient client = MockClient((request) async {
    final path = request.url.path;
    calls.add(path);
    switch (path) {
      case '/api/auth/login/':
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        final user = users[body['email']];
        if (user == null || user.linked || user.password == null || user.password != body['password']) {
          return _json(401, {'detail': 'No active account found with the given credentials.'});
        }
        if (!user.verified) return _notVerified(user);
        return _session(user);
      case '/api/auth/register/send-code/':
        final email = ((jsonDecode(request.body) as Map)['email'] as String).trim().toLowerCase();
        if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(email)) {
          return _json(400, {'email': ['Enter a valid email address.']});
        }
        if (users.containsKey(email)) {
          return _json(409, {
            'detail': 'This email is already registered. Please log in or use a different email.',
            'error_code': 'EMAIL_ALREADY_REGISTERED',
          });
        }
        _emailCode(email);
        return _json(200, _codeSent);
      case '/api/auth/register/verify-code/':
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        final email = body['email'] as String;
        if (inbox[email] == null || inbox[email] != body['code']) return _json(400, _invalidCode);
        inbox.remove(email);
        return _json(200, {'email_verification_token': 'proof|$email', 'expires_in': 1800});
      case '/api/auth/resend-verification/':
        final email = (jsonDecode(request.body) as Map)['email'] as String;
        final user = users[email];
        if (user != null && !user.verified) _emailCode(email);
        return _json(200, _codeSent);
      case '/api/auth/verify-email/':
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        final email = body['email'] as String;
        if (inbox[email] == null || inbox[email] != body['code'] || users[email] == null) {
          return _json(400, _invalidCode);
        }
        inbox.remove(email);
        users[email]!.verified = true;
        if (users[email]!.linked) firebase.accounts[email]?.verified = true;
        return _json(200, {'message': 'Email verified successfully.', 'user': {'email': email, 'is_verified': true}});
      case '/api/auth/register/':
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        registerBodies.add(body);
        final error = _registrationError(body);
        if (error != null) return error;
        final created = addUser(body['email'], password: body['password'], name: body['name'],
            role: _storedRole(body), verified: true);
        return _json(201, {'message': 'User registered successfully.', 'user': created.json});
      case '/api/auth/firebase/register/':
        if (registerStatusOverride != null) return _json(registerStatusOverride!, {'detail': 'Unavailable.'});
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        registerBodies.add(body);
        final error = _registrationError(body);
        if (error != null) return error;
        final email = body['email'] as String;
        firebase.accounts[email] = _FirebaseAccount(body['password'], name: body['name'])..verified = true;
        final created = addUser(email, name: body['name'], linked: true, role: _storedRole(body), verified: true);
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
          if (verified) existing.verified = true;
          if (!existing.verified) return _notVerified(existing);
          return _session(existing);
        }
        if (!verified) {
          return _json(403, {'detail': 'Please verify your email.', 'error_code': 'EMAIL_NOT_VERIFIED'});
        }
        final created = users[email] = _DjangoUser(_nextId++, email, parts[3], verified: true)..linked = true;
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

  /// The sign-up screen's sequence: code to the email, the user types it,
  /// then the account is created with the proof.
  Future<RegistrationOutcome> register(
    String email, {
    String name = 'Ana Reyes',
    String password = 'Harvest2026x',
    String? confirm,
    String role = AccountRole.buyer,
  }) =>
      backend(() async {
        final key = email.trim().toLowerCase();
        await auth.sendRegistrationCode(key);
        final proof = await auth.verifyRegistrationCode(email: key, code: django.inbox[key]!);
        return auth.registerAccount(
          name: name,
          email: email,
          password: password,
          passwordConfirm: confirm ?? password,
          role: role,
          emailVerificationToken: proof,
        );
      });

  Future<String?> storedAccess() => ApiService().getAccessToken();

  group('buyer registration', () {
    test('verifies the email first, then creates verified linked accounts and signs in', () async {
      expect(await register('Ana@Example.com'), RegistrationOutcome.signedIn);

      final ana = django.users['ana@example.com']!;
      expect(ana.linked, isTrue);
      expect(ana.verified, isTrue);
      expect(ana.password, isNull, reason: 'Django keeps no password');
      expect(firebase.accounts['ana@example.com']!.name, 'Ana Reyes');
      expect(django.codesSent, 1);
      // No Firebase link email: the code already proved the address.
      expect(firebase.verificationEmailsSent, 0);

      expect(auth.isLoggedIn, isTrue);
      expect(auth.currentUser!['id'], ana.id);
      expect(auth.isBuyerMode, isTrue);
      expect(await storedAccess(), 'django-access-${ana.id}');
      expect(django.calls, containsAllInOrder([
        '/api/auth/register/send-code/',
        '/api/auth/register/verify-code/',
        '/api/auth/firebase/register/',
        '/api/auth/firebase/',
      ]));
      expect(django.calls, isNot(contains('/api/auth/login/')));
      expect(django.calls, isNot(contains('/api/auth/register/')));
    });

    test('a registered email is stopped before any code is sent', () async {
      django.addUser('ana@example.com', password: 'Harvest2026x');
      await expectLater(
        register('ANA@example.com'),
        throwsA(isA<ApiException>()
            .having((e) => e.statusCode, 'status', 409)
            .having((e) => e.errorCode, 'errorCode', 'EMAIL_ALREADY_REGISTERED')
            .having((e) => e.message, 'message', contains('already registered'))),
      );
      expect(django.codesSent, 0);
      expect(firebase.accounts, isEmpty);
      expect(django.users, hasLength(1));
      expect(auth.isLoggedIn, isFalse);
    });

    test('the backend refuses an account without an email proof', () async {
      for (final proof in ['', 'proof|someone-else@example.com', 'forged']) {
        await expectLater(
          backend(() => auth.registerAccount(
                name: 'Ana Reyes',
                email: 'ana@example.com',
                password: 'Harvest2026x',
                passwordConfirm: 'Harvest2026x',
                role: AccountRole.buyer,
                emailVerificationToken: proof,
              )),
          throwsA(isA<ApiException>().having((e) => e.errorCode, 'errorCode', 'EMAIL_VERIFICATION_REQUIRED')),
        );
      }
      expect(django.users, isEmpty);
      expect(firebase.accounts, isEmpty);
    });

    test('a wrong code gives no proof', () async {
      await backend(() => auth.sendRegistrationCode('ana@example.com'));
      await expectLater(
        backend(() => auth.verifyRegistrationCode(email: 'ana@example.com', code: '000000')),
        throwsA(isA<ApiException>().having((e) => e.errorCode, 'errorCode', 'INVALID_CODE')),
      );
      expect(django.users, isEmpty);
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
      expect(django.codesSent, 0);
    });

    for (final status in [404, 503]) {
      test('server without Firebase sign-up ($status): previous sign-up, then log in', () async {
        django.registerStatusOverride = status;
        expect(await register('ana@example.com'), RegistrationOutcome.logInToContinue);
        expect(django.users['ana@example.com']!.password, 'Harvest2026x');
        expect(django.users['ana@example.com']!.verified, isTrue);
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

  group('account type (buyer / seller) at sign-up', () {
    Future<void> login(String email) =>
        backend(() => auth.login(email: email, password: 'Harvest2026x'));

    /// A cold app start with whatever session is stored on the device.
    Future<AuthProvider> restartApp() async {
      final restarted = AuthProvider(firebaseAuth: firebase);
      await backend(restarted.initSession);
      return restarted;
    }

    test('buyer: role is sent, stored and read back from the server', () async {
      expect(await register('ana@example.com'), RegistrationOutcome.signedIn);
      expect(django.registerBodies.single['role'], 'BUYER');
      expect(django.users['ana@example.com']!.role, 'BUYER');
      expect(auth.accountRole, 'BUYER');
      expect(auth.registeredAsSeller, isFalse);
      expect(auth.needsSellerOnboarding, isFalse);
      expect(auth.isBuyerMode, isTrue);
    });

    test('seller: stored as SELLER, seller setup is next, no selling yet', () async {
      expect(await register('ana@example.com', role: AccountRole.seller), RegistrationOutcome.signedIn);
      expect(django.registerBodies.single['role'], 'SELLER');
      expect(django.users['ana@example.com']!.role, 'SELLER');

      expect(auth.accountRole, 'SELLER');
      expect(auth.registeredAsSeller, isTrue);
      expect(auth.needsSellerOnboarding, isTrue);
      expect(auth.isSeller, isFalse, reason: 'selling needs an approved application');
      expect(auth.isBuyerMode, isTrue);
      expect(await backend(() => auth.switchMode('seller')), isFalse);
    });

    test('seller role survives logout, login and an app restart', () async {
      await register('ana@example.com', role: AccountRole.seller);
      await backend(auth.logout);
      expect(auth.currentUser, isNull);

      await login('ana@example.com');
      expect(auth.accountRole, 'SELLER');
      expect(auth.needsSellerOnboarding, isTrue);

      final restarted = await restartApp();
      expect(restarted.isLoggedIn, isTrue);
      expect(restarted.accountRole, 'SELLER');
      expect(restarted.needsSellerOnboarding, isTrue);
    });

    test('the server is the source of truth, not the local cache', () async {
      await register('ana@example.com', role: AccountRole.seller);
      // Tampering with the cached user on the device changes nothing: the
      // next start reads the role from /api/users/me/.
      final prefs = await SharedPreferences.getInstance();
      var tampered = false;
      for (final key in prefs.getKeys()) {
        final value = prefs.get(key);
        if (value is String && value.contains('"role":"SELLER"')) {
          await prefs.setString(key, value.replaceAll('"role":"SELLER"', '"role":"ADMIN"'));
          tampered = true;
        }
      }
      expect(tampered, isTrue, reason: 'the user payload is cached locally');
      final restarted = await restartApp();
      expect(restarted.accountRole, 'SELLER');
    });

    test('after the seller application, setup is no longer shown', () async {
      await register('ana@example.com', role: AccountRole.seller);
      await backend(() => auth.registerSeller(fields: {'shop_name': 'Reyes Family Farm'}));
      expect(auth.sellerStatus, 'PENDING');
      expect(auth.needsSellerOnboarding, isFalse);
      expect(auth.isBuyerMode, isTrue);
    });

    test('approved seller who signed up as seller opens in Seller Mode', () async {
      await register('ana@example.com', role: AccountRole.seller);
      await backend(auth.logout);
      django.users['ana@example.com']!
        ..hasSellerApplication = true
        ..approved = true;

      await login('ana@example.com');
      expect(auth.isSeller, isTrue);
      expect(auth.isSellerMode, isTrue);

      // A mode the user picked is kept across restarts.
      expect(await backend(() => auth.switchMode('buyer')), isTrue);
      expect((await restartApp()).isBuyerMode, isTrue);
    });

    test('existing buyer and approved seller accounts log in as before', () async {
      django.addUser('old-buyer@example.com', password: 'Harvest2026x', verified: true);
      await login('old-buyer@example.com');
      expect(auth.accountRole, 'BUYER');
      expect(auth.isBuyerMode, isTrue);
      expect(auth.needsSellerOnboarding, isFalse);
      await backend(auth.logout);

      django.addUser('old-seller@example.com', password: 'Harvest2026x', role: 'SELLER', verified: true)
        ..hasSellerApplication = true
        ..approved = true;
      await login('old-seller@example.com');
      expect(auth.isSeller, isTrue);
      expect(auth.isSellerMode, isTrue);
      expect(auth.needsSellerOnboarding, isFalse);
      expect(django.calls, isNot(contains('/api/auth/register/')));
    });

    for (final bad in ['', 'ADMIN', 'admin', 'moderator']) {
      test('role "$bad" is refused before anything is created', () async {
        await expectLater(
          register('ana@example.com', role: bad),
          throwsA(isA<ApiException>()
              .having((e) => e.statusCode, 'status', 400)
              .having((e) => e.message, 'message', contains('account type'))),
        );
        expect(django.calls, isNot(contains('/api/auth/firebase/register/')));
        expect(django.calls, isNot(contains('/api/auth/register/')));
        expect(django.users, isEmpty);
        expect(firebase.accounts, isEmpty);
        expect(auth.isLoggedIn, isFalse);
      });
    }

    test('a server that stores another role is reported, not ignored', () async {
      django.storedRoleOverride = 'BUYER';
      await expectLater(
        register('ana@example.com', role: AccountRole.seller),
        throwsA(isA<ApiException>().having((e) => e.statusCode, 'status', 409)),
      );
      expect(auth.isLoggedIn, isFalse);
      expect(await storedAccess(), isNull);
    });

    test('the previous sign-up endpoint also receives the chosen role', () async {
      django.registerStatusOverride = 503;
      expect(await register('ana@example.com', role: AccountRole.seller), RegistrationOutcome.logInToContinue);
      expect(django.users['ana@example.com']!.role, 'SELLER');
      await login('ana@example.com');
      expect(auth.needsSellerOnboarding, isTrue);
    });

    test('duplicate email with a seller role creates nothing', () async {
      django.addUser('ana@example.com', password: 'Harvest2026x');
      await expectLater(
        register('ana@example.com', role: AccountRole.seller),
        throwsA(isA<ApiException>().having((e) => e.message, 'message', contains('already registered'))),
      );
      expect(django.users['ana@example.com']!.role, 'BUYER');
      expect(firebase.accounts, isEmpty);
    });
  });

  group('login and verification', () {
    Future<void> login(String email, String password) =>
        backend(() => auth.login(email: email, password: password));

    test('verified existing account: normal login, no code', () async {
      final juan = django.addUser('juan@example.com', password: 'Secret123!', verified: true);
      await login('juan@example.com', 'Secret123!');
      expect(auth.isLoggedIn, isTrue);
      expect(auth.currentUser!['id'], juan.id);
      expect(django.codesSent, 0);
    });

    test('unverified existing account: code, verify, then login succeeds', () async {
      final juan = django.addUser('juan@example.com', password: 'Secret123!');

      await expectLater(
        login('juan@example.com', 'Secret123!'),
        throwsA(isA<EmailVerificationRequired>()
            .having((e) => e.email, 'email', 'juan@example.com')
            .having((e) => e.verificationSent, 'verificationSent', isTrue)),
      );
      expect(auth.isLoggedIn, isFalse);
      expect(await storedAccess(), isNull);
      expect(juan.linked, isFalse, reason: 'nothing changes before the email is proven');

      await backend(() => auth.confirmLoginVerificationCode(
            email: 'juan@example.com',
            code: django.inbox['juan@example.com']!,
          ));
      await login('juan@example.com', 'Secret123!');
      expect(auth.isLoggedIn, isTrue);
      expect(auth.currentUser!['id'], juan.id);
      expect(juan.linked, isTrue, reason: 'moved to Firebase on the way, as before');
    });

    test('a wrong code keeps the account locked', () async {
      django.addUser('juan@example.com', password: 'Secret123!');
      await expectLater(login('juan@example.com', 'Secret123!'), throwsA(isA<EmailVerificationRequired>()));
      await expectLater(
        backend(() => auth.confirmLoginVerificationCode(email: 'juan@example.com', code: '000000')),
        throwsA(isA<ApiException>().having((e) => e.errorCode, 'errorCode', 'INVALID_CODE')),
      );
      await expectLater(login('juan@example.com', 'Secret123!'), throwsA(isA<EmailVerificationRequired>()));
      expect(auth.isLoggedIn, isFalse);
    });

    test('resend sends a new code', () async {
      django.addUser('juan@example.com', password: 'Secret123!');
      expect(await backend(() => auth.sendLoginVerificationCode('juan@example.com')), 60);
      expect(django.codesSent, 1);
    });

    test('migrated (linked) account with an unverified email needs the code', () async {
      final juan = django.addUser('juan@example.com', password: 'Secret123!', linked: true);
      firebase.accounts['juan@example.com'] = _FirebaseAccount('Secret123!');

      await expectLater(
        login('juan@example.com', 'Secret123!'),
        throwsA(isA<EmailVerificationRequired>().having((e) => e.verificationSent, 'sent', isTrue)),
      );
      expect(auth.isLoggedIn, isFalse);
      expect(firebase.isSignedIn, isFalse, reason: 'the code screen does not use Firebase');

      await backend(() => auth.confirmLoginVerificationCode(
            email: 'juan@example.com',
            code: django.inbox['juan@example.com']!,
          ));
      expect(firebase.accounts['juan@example.com']!.verified, isTrue, reason: 'kept in sync');
      await login('juan@example.com', 'Secret123!');
      expect(auth.currentUser!['id'], juan.id);
    });

    test('verified Django account is migrated without a verification step', () async {
      final juan = django.addUser('juan@example.com', password: 'Secret123!', verified: true);

      await login('juan@example.com', 'Secret123!');
      expect(auth.isLoggedIn, isTrue);
      expect(auth.currentUser!['id'], juan.id);
      expect(juan.linked, isTrue);
      expect(django.codesSent, 0);
    });

    test('an unlinked Firebase account with the Django password still gets in', () async {
      final juan = django.addUser('juan@example.com', password: 'Secret123!', verified: true);
      firebase.accounts['juan@example.com'] = _FirebaseAccount('Secret123!');

      await login('juan@example.com', 'Secret123!');
      expect(auth.isLoggedIn, isTrue);
      expect(auth.currentUser!['id'], juan.id);
      expect(juan.linked, isTrue);
    });

    test('a Firebase account without a Django account is not sent to verify', () async {
      // Left by an unfinished sign-up: signing up again takes it over.
      firebase.accounts['ana@example.com'] = _FirebaseAccount('Harvest2026x', name: 'Ana Reyes');
      await expectLater(
        login('ana@example.com', 'Harvest2026x'),
        throwsA(isA<ApiException>()
            .having((e) => e, 'type', isNot(isA<EmailVerificationRequired>()))
            .having((e) => e.statusCode, 'status', anyOf(400, 401))),
      );
      expect(firebase.isSignedIn, isFalse);
      expect(django.users, isEmpty);
    });

    test('a verified Firebase email with no Django account creates it', () async {
      firebase.accounts['ana@example.com'] = _FirebaseAccount('Harvest2026x', name: 'Ana Reyes');
      firebase.clickVerificationLink('ana@example.com');

      await login('ana@example.com', 'Harvest2026x');
      expect(auth.isLoggedIn, isTrue);
      expect(django.users['ana@example.com']!.linked, isTrue);
    });

    test('a wrong password is still a wrong password, not a verification prompt', () async {
      django.addUser('ana@example.com', password: 'Harvest2026x');
      firebase.accounts['ana@example.com'] = _FirebaseAccount('Harvest2026x');
      await expectLater(
        login('ana@example.com', 'wrong-password'),
        throwsA(isA<ApiException>()
            .having((e) => e, 'type', isNot(isA<EmailVerificationRequired>()))
            .having((e) => e.statusCode, 'status', anyOf(400, 401))),
      );
      expect(django.codesSent, 0);
    });
  });
}
