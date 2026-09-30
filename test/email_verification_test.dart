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
        'is_verified': verified,
        'is_seller': approved,
        'has_seller_profile': hasSellerApplication,
        'seller_status': approved ? 'APPROVED' : (hasSellerApplication ? 'PENDING' : 'NONE'),
      };
}

/// Django stand-in applying the real rules:
/// * /api/auth/firebase/register/: 409 EMAIL_ALREADY_REGISTERED for a
///   registered email; without a code proof it creates the Firebase account
///   and the linked Django user both unverified (an invalid proof is
///   refused). /api/auth/register/ (previous sign-up) needs a code proof.
/// * /api/auth/firebase/ signs in a linked, verified account; a verified
///   Firebase token verifies it. An unlinked existing one needs a verified
///   email or its Django password; a new one needs a verified email. No
///   session for an unverified account (linked: `verification_method`
///   firebase_link).
/// * /api/auth/login/ refuses linked accounts, and unverified ones with
///   EMAIL_NOT_VERIFIED. Django never emails anything here.
class _FakeDjango {
  _FakeDjango(this.firebase);

  final _FakeFirebase firebase;
  final Map<String, _DjangoUser> users = {};
  final List<String> calls = [];
  int? registerStatusOverride;
  int? exchangeStatusOverride;
  int? emailCheckStatusOverride;
  /// Stores this role instead of the requested one (a misbehaving server).
  String? storedRoleOverride;
  final List<Map<String, dynamic>> registerBodies = [];
  int _nextId = 100;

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

  static final _linkRequired = {
    'detail': 'Please verify your email address, then log in again.',
    'error_code': 'EMAIL_NOT_VERIFIED',
    'verification_method': 'firebase_link',
  };
  static final _unproven = {'detail': 'Please verify your email.', 'error_code': 'EMAIL_NOT_VERIFIED'};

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

  /// As UserRegistrationSerializer / FirebaseRegistrationSerializer.
  http.Response? _registrationError(Map<String, dynamic> body, {required bool proofRequired}) {
    final email = (body['email'] as String).trim().toLowerCase();
    final password = body['password'] as String;
    if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(email)) {
      return _json(400, {'email': ['Enter a valid email address.']});
    }
    if (users.containsKey(email)) {
      return proofRequired
          ? _json(400, {'email': ['This email is already registered. Please log in or use a different email.']})
          : _taken(users[email]!);
    }
    if (password.length < 8 || !RegExp(r'\d').hasMatch(password)) {
      return _json(400, {'password': ['This password is too short. It must contain at least 8 characters.']});
    }
    if (password != body['password_confirm']) return _json(400, {'password_confirm': ['Passwords do not match.']});
    final role = (body['role'] ?? '').toString().trim().toUpperCase();
    if (role.isEmpty) return _json(400, {'role': ['Please choose an account type: Buyer or Seller.']});
    if (role != 'BUYER' && role != 'SELLER') {
      return _json(400, {'role': ['Invalid role selected. Must be BUYER or SELLER.']});
    }
    final proof = body['email_verification_token'];
    if ((proofRequired || proof != null) && proof != 'proof|$email') {
      return _json(400, {
        'detail': 'Please verify your email address before creating your account.',
        'error_code': 'EMAIL_VERIFICATION_REQUIRED',
      });
    }
    return null;
  }

  /// As refuse_registered_email: pending accounts are told apart.
  http.Response _taken(_DjangoUser u) => u.verified
      ? _json(409, {
          'detail': 'This email is already registered. Please log in or use a different email.',
          'error_code': 'EMAIL_ALREADY_REGISTERED',
        })
      : _json(409, {
          'detail': 'An account using this email is waiting for verification.',
          'error_code': 'EMAIL_PENDING_VERIFICATION',
        });

  String _storedRole(Map<String, dynamic> body) =>
      storedRoleOverride ?? body['role'].toString().trim().toUpperCase();

  late final MockClient client = MockClient((request) async {
    final path = request.url.path;
    calls.add(path);
    switch (path) {
      case '/api/auth/check-email/':
        if (emailCheckStatusOverride != null) return http.Response('<h1>Not Found</h1>', emailCheckStatusOverride!);
        final email = ((jsonDecode(request.body) as Map)['email'] as String).trim().toLowerCase();
        if (users.containsKey(email)) return _taken(users[email]!);
        return _json(200, {'available': true});
      case '/api/auth/login/':
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        final user = users[body['email']];
        if (user == null || user.linked || user.password == null || user.password != body['password']) {
          return _json(401, {'detail': 'No active account found with the given credentials.'});
        }
        if (!user.verified) return _json(403, _linkRequired);
        return _session(user);
      case '/api/auth/register/':
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        registerBodies.add(body);
        final error = _registrationError(body, proofRequired: true);
        if (error != null) return error;
        final created = addUser(body['email'], password: body['password'], name: body['name'],
            role: _storedRole(body), verified: true);
        return _json(201, {'message': 'User registered successfully.', 'user': created.json});
      case '/api/auth/firebase/register/':
        if (registerStatusOverride != null) return _json(registerStatusOverride!, {'detail': 'Unavailable.'});
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        registerBodies.add(body);
        final error = _registrationError(body, proofRequired: false);
        if (error != null) return error;
        final email = (body['email'] as String).trim().toLowerCase();
        final verified = body['email_verification_token'] != null;
        firebase.accounts[email] = _FirebaseAccount(body['password'], name: body['name'])..verified = verified;
        final created = addUser(email, name: body['name'], linked: true, role: _storedRole(body), verified: verified);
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
          if (!existing.linked && !(verified || proven)) return _json(403, _unproven);
          existing.linked = true;
          if (verified) existing.verified = true;
          if (!existing.verified) return _json(403, _linkRequired);
          return _session(existing);
        }
        if (!verified) return _json(403, _unproven);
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

  Future<RegistrationOutcome> createAccount(
    String email, {
    String name = 'Ana Reyes',
    String password = 'Harvest2026x',
    String? confirm,
    String role = AccountRole.buyer,
    String? proof,
  }) =>
      backend(() => auth.registerAccount(
            name: name,
            email: email,
            password: password,
            passwordConfirm: confirm ?? password,
            role: role,
            emailVerificationToken: proof,
          ));

  /// The sign-up screen's whole sequence: create the account, open the
  /// Firebase link from the email, tap "I've verified my email".
  Future<RegistrationOutcome> register(
    String email, {
    String name = 'Ana Reyes',
    String password = 'Harvest2026x',
    String? confirm,
    String role = AccountRole.buyer,
  }) async {
    final outcome = await createAccount(email, name: name, password: password, confirm: confirm, role: role);
    if (outcome == RegistrationOutcome.verifyEmail) {
      final key = email.trim().toLowerCase();
      firebase.clickVerificationLink(key);
      await backend(() => auth.completeEmailVerification(key));
    }
    return outcome;
  }

  Future<String?> storedAccess() => ApiService().getAccessToken();

  group('buyer registration', () {
    test('creates unverified linked accounts, emails the Firebase link, signs in once opened', () async {
      expect(await createAccount('Ana@Example.com'), RegistrationOutcome.verifyEmail);

      final ana = django.users['ana@example.com']!;
      expect(ana.linked, isTrue);
      expect(ana.verified, isFalse);
      expect(ana.password, isNull, reason: 'Django keeps no password');
      expect(firebase.accounts['ana@example.com']!.name, 'Ana Reyes');
      expect(firebase.accounts['ana@example.com']!.verified, isFalse);
      expect(firebase.verificationEmailsSent, 1);
      expect(auth.verificationEmailSent, isTrue);
      expect(firebase.isSignedIn, isTrue, reason: 'kept for the verification screen');
      expect(django.registerBodies.single.containsKey('email_verification_token'), isFalse);

      // No Django session before the link was opened.
      expect(auth.isLoggedIn, isFalse);
      expect(await storedAccess(), isNull);
      await expectLater(
        backend(() => auth.completeEmailVerification('ana@example.com')),
        throwsA(isA<EmailVerificationRequired>()),
      );
      expect(auth.isLoggedIn, isFalse);

      firebase.clickVerificationLink('ana@example.com');
      await backend(() => auth.completeEmailVerification('ana@example.com'));
      expect(ana.verified, isTrue);
      expect(auth.isLoggedIn, isTrue);
      expect(auth.currentUser!['id'], ana.id);
      expect(auth.isBuyerMode, isTrue);
      expect(await storedAccess(), 'django-access-${ana.id}');
      expect(django.calls, isNot(contains('/api/auth/login/')));
      expect(django.calls, isNot(contains('/api/auth/register/')));
    });

    test('a registered email is refused and nothing is created', () async {
      django.addUser('ana@example.com', password: 'Harvest2026x', verified: true);
      await expectLater(
        register('ANA@example.com'),
        throwsA(isA<ApiException>()
            .having((e) => e.statusCode, 'status', 409)
            .having((e) => e.errorCode, 'errorCode', 'EMAIL_ALREADY_REGISTERED')
            .having((e) => e.message, 'message', contains('already registered'))),
      );
      expect(firebase.accounts, isEmpty);
      expect(firebase.verificationEmailsSent, 0);
      expect(django.users, hasLength(1));
      expect(auth.isLoggedIn, isFalse);
    });

    test('the email check refuses a registered address and passes a free one', () async {
      django.addUser('ana@example.com', password: 'Harvest2026x', verified: true);
      await expectLater(
        backend(() => auth.checkEmailAvailable(' ANA@example.com')),
        throwsA(isA<ApiException>()
            .having((e) => e.statusCode, 'status', 409)
            .having((e) => e.errorCode, 'errorCode', 'EMAIL_ALREADY_REGISTERED')),
      );
      await backend(() => auth.checkEmailAvailable('new@example.com'));
      expect(django.users, hasLength(1), reason: 'checking creates nothing');
    });

    test('a server without the email check does not block sign-up', () async {
      django.emailCheckStatusOverride = 404;
      await backend(() => auth.checkEmailAvailable('ana@example.com'));
      expect(await createAccount('ana@example.com'), RegistrationOutcome.verifyEmail);
    });

    test('an invalid email proof is refused', () async {
      for (final proof in ['proof|someone-else@example.com', 'forged']) {
        await expectLater(
          createAccount('ana@example.com', proof: proof),
          throwsA(isA<ApiException>().having((e) => e.errorCode, 'errorCode', 'EMAIL_VERIFICATION_REQUIRED')),
        );
      }
      expect(django.users, isEmpty);
      expect(firebase.accounts, isEmpty);
    });

    test('with a valid code proof the account is verified and signed in at once', () async {
      expect(await createAccount('ana@example.com', proof: 'proof|ana@example.com'), RegistrationOutcome.signedIn);
      expect(django.users['ana@example.com']!.verified, isTrue);
      expect(firebase.verificationEmailsSent, 0);
      expect(auth.isLoggedIn, isTrue);
    });

    test('when the verification email cannot be sent, the screen is told', () async {
      firebase.sendErrorCode = 'too-many-requests';
      expect(await createAccount('ana@example.com'), RegistrationOutcome.verifyEmail);
      expect(auth.verificationEmailSent, isFalse);

      firebase.sendErrorCode = 'too-many-requests';
      await expectLater(
        auth.resendVerificationEmail(),
        throwsA(isA<ApiException>().having((e) => e.statusCode, 'status', 429)),
      );
      firebase.sendErrorCode = null;
      await auth.resendVerificationEmail();
      expect(firebase.verificationEmailsSent, 1);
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
      expect(firebase.accounts, isEmpty);
    });

    for (final status in [404, 503]) {
      test('server without Firebase sign-up ($status): refused, nothing created', () async {
        django.registerStatusOverride = status;
        await expectLater(
          register('ana@example.com'),
          throwsA(isA<ApiException>().having((e) => e.statusCode, 'status', status)),
        );
        expect(django.users, isEmpty);
        expect(django.calls, isNot(contains('/api/auth/register/')));
        expect(auth.isLoggedIn, isFalse);
      });
    }

    test('if signing in after verifying fails, logging in later works', () async {
      expect(await createAccount('ana@example.com'), RegistrationOutcome.verifyEmail);
      firebase.clickVerificationLink('ana@example.com');
      django.exchangeStatusOverride = 500;
      await expectLater(
        backend(() => auth.completeEmailVerification('ana@example.com')),
        throwsA(isA<ApiException>()),
      );
      expect(auth.isLoggedIn, isFalse);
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

  group('pending (unverified) account at sign-up', () {
    /// Someone created the account and never opened the link; this app
    /// session starts fresh.
    Future<_DjangoUser> pendingAccount({String password = 'Harvest2026x'}) async {
      await createAccount('ana@example.com', password: password, role: AccountRole.seller);
      await auth.cancelEmailVerification();
      auth = AuthProvider(firebaseAuth: firebase);
      firebase.verificationEmailsSent = 0;
      return django.users['ana@example.com']!;
    }

    Matcher pending() => throwsA(isA<ApiException>()
        .having((e) => e.statusCode, 'status', 409)
        .having((e) => e.errorCode, 'errorCode', 'EMAIL_PENDING_VERIFICATION')
        .having((e) => e.message, 'message', 'An account using this email is waiting for verification.'));

    test('the email check and sign-up say the account is waiting for verification', () async {
      final ana = await pendingAccount();
      await expectLater(backend(() => auth.checkEmailAvailable('ANA@example.com')), pending());
      await expectLater(createAccount('ana@example.com', password: 'Other2026x', name: 'Mallory Cruz'), pending());
      // Nothing created, replaced or handed over.
      expect(django.users, hasLength(1));
      expect(django.users['ana@example.com'], same(ana));
      expect(ana.role, 'SELLER');
      expect(firebase.accounts['ana@example.com']!.password, 'Harvest2026x');
      expect(firebase.verificationEmailsSent, 0);
    });

    test('resend with the account password emails a new link and keeps Firebase for the screen', () async {
      await pendingAccount();
      await expectLater(
        backend(() => auth.continuePendingVerification(
            email: 'ana@example.com', password: 'Harvest2026x', resend: true)),
        throwsA(isA<EmailVerificationRequired>().having((e) => e.verificationSent, 'sent', isTrue)),
      );
      expect(firebase.verificationEmailsSent, 1);
      expect(firebase.isSignedIn, isTrue);
      expect(auth.isLoggedIn, isFalse);
    });

    test('check without opening the link sends nothing and signs Firebase out', () async {
      await pendingAccount();
      await expectLater(
        backend(() => auth.continuePendingVerification(
            email: 'ana@example.com', password: 'Harvest2026x', resend: false)),
        throwsA(isA<EmailVerificationRequired>().having((e) => e.verificationSent, 'sent', isFalse)),
      );
      expect(firebase.verificationEmailsSent, 0);
      expect(firebase.isSignedIn, isFalse);
      expect(auth.isLoggedIn, isFalse);
    });

    test('check after opening the link signs in to the same account', () async {
      final ana = await pendingAccount();
      firebase.clickVerificationLink('ana@example.com');
      await backend(() => auth.continuePendingVerification(
          email: 'ana@example.com', password: 'Harvest2026x', resend: false));
      expect(auth.isLoggedIn, isTrue);
      expect(auth.currentUser!['id'], ana.id);
      expect(auth.accountRole, 'SELLER');
      expect(ana.verified, isTrue);
    });

    test('someone who only knows the email cannot continue or take it over', () async {
      final ana = await pendingAccount();
      for (final resend in [true, false]) {
        await expectLater(
          backend(() => auth.continuePendingVerification(
              email: 'ana@example.com', password: 'Mallory2026x', resend: resend)),
          throwsA(isA<ApiException>()
              .having((e) => e, 'type', isNot(isA<EmailVerificationRequired>()))
              .having((e) => e.statusCode, 'status', anyOf(400, 401))),
        );
      }
      expect(firebase.verificationEmailsSent, 0);
      expect(firebase.isSignedIn, isFalse);
      expect(firebase.accounts['ana@example.com']!.password, 'Harvest2026x');
      expect(ana.verified, isFalse);
      expect(django.users, hasLength(1));
    });

    test('an active account still answers "already registered"', () async {
      django.addUser('ana@example.com', password: 'Harvest2026x', verified: true);
      await expectLater(
        backend(() => auth.checkEmailAvailable('ana@example.com')),
        throwsA(isA<ApiException>().having((e) => e.errorCode, 'errorCode', 'EMAIL_ALREADY_REGISTERED')),
      );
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
      expect(await register('ana@example.com'), RegistrationOutcome.verifyEmail);
      expect(django.registerBodies.single['role'], 'BUYER');
      expect(django.users['ana@example.com']!.role, 'BUYER');
      expect(auth.accountRole, 'BUYER');
      expect(auth.registeredAsSeller, isFalse);
      expect(auth.needsSellerOnboarding, isFalse);
      expect(auth.isBuyerMode, isTrue);
    });

    test('seller: stored as SELLER, seller setup is next, no selling yet', () async {
      expect(await register('ana@example.com', role: AccountRole.seller), RegistrationOutcome.verifyEmail);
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
      expect(firebase.verificationEmailsSent, 0);
    });

    test('the previous sign-up endpoint (with a code proof) also receives the chosen role', () async {
      django.registerStatusOverride = 503;
      expect(
        await createAccount('ana@example.com', role: AccountRole.seller, proof: 'proof|ana@example.com'),
        RegistrationOutcome.logInToContinue,
      );
      expect(django.users['ana@example.com']!.role, 'SELLER');
      await login('ana@example.com');
      expect(auth.needsSellerOnboarding, isTrue);
    });

    test('duplicate email with a seller role creates nothing', () async {
      django.addUser('ana@example.com', password: 'Harvest2026x', verified: true);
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

    test('verified existing account: normal login, no verification email', () async {
      final juan = django.addUser('juan@example.com', password: 'Secret123!', verified: true);
      await login('juan@example.com', 'Secret123!');
      expect(auth.isLoggedIn, isTrue);
      expect(auth.currentUser!['id'], juan.id);
      expect(firebase.verificationEmailsSent, 0);
    });

    test('unverified existing account: Firebase link, then login succeeds on the same account', () async {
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
      // A Firebase account with the same password now exists and got the link.
      expect(firebase.accounts['juan@example.com']!.password, 'Secret123!');
      expect(firebase.verificationEmailsSent, 1);
      expect(firebase.isSignedIn, isTrue);

      firebase.clickVerificationLink('juan@example.com');
      await backend(() => auth.completeEmailVerification('juan@example.com'));
      expect(auth.isLoggedIn, isTrue);
      expect(auth.currentUser!['id'], juan.id, reason: 'same Django user id, same data');
      expect(juan.linked, isTrue);
      expect(juan.verified, isTrue);
    });

    test('without opening the link the account stays locked', () async {
      django.addUser('juan@example.com', password: 'Secret123!');
      await expectLater(login('juan@example.com', 'Secret123!'), throwsA(isA<EmailVerificationRequired>()));
      await expectLater(
        backend(() => auth.completeEmailVerification('juan@example.com')),
        throwsA(isA<EmailVerificationRequired>()),
      );
      await expectLater(login('juan@example.com', 'Secret123!'), throwsA(isA<EmailVerificationRequired>()));
      expect(auth.isLoggedIn, isFalse);
    });

    test('resend sends another Firebase verification email', () async {
      django.addUser('juan@example.com', password: 'Secret123!');
      await expectLater(login('juan@example.com', 'Secret123!'), throwsA(isA<EmailVerificationRequired>()));
      await auth.resendVerificationEmail();
      expect(firebase.verificationEmailsSent, 2);
    });

    test('resend without a pending sign-in asks to log in again', () async {
      await expectLater(
        auth.resendVerificationEmail(),
        throwsA(isA<ApiException>().having((e) => e.statusCode, 'status', 401)),
      );
    });

    test('cancelling verification closes the Firebase session', () async {
      django.addUser('juan@example.com', password: 'Secret123!');
      await expectLater(login('juan@example.com', 'Secret123!'), throwsA(isA<EmailVerificationRequired>()));
      await auth.cancelEmailVerification();
      expect(firebase.isSignedIn, isFalse);
    });

    test('linked account with an unverified email gets the Firebase link', () async {
      final juan = django.addUser('juan@example.com', password: 'Secret123!', linked: true);
      firebase.accounts['juan@example.com'] = _FirebaseAccount('Secret123!');

      await expectLater(
        login('juan@example.com', 'Secret123!'),
        throwsA(isA<EmailVerificationRequired>().having((e) => e.verificationSent, 'sent', isTrue)),
      );
      expect(auth.isLoggedIn, isFalse);
      expect(firebase.isSignedIn, isTrue);
      expect(firebase.verificationEmailsSent, 1);
      expect(django.calls, isNot(contains('/api/auth/login/')), reason: 'no password fallback for linked accounts');

      firebase.clickVerificationLink('juan@example.com');
      await backend(() => auth.completeEmailVerification('juan@example.com'));
      expect(auth.currentUser!['id'], juan.id);
    });

    test('a failed verification email is reported, not hidden', () async {
      django.addUser('juan@example.com', password: 'Secret123!', linked: true);
      firebase.accounts['juan@example.com'] = _FirebaseAccount('Secret123!');
      firebase.sendErrorCode = 'too-many-requests';
      await expectLater(
        login('juan@example.com', 'Secret123!'),
        throwsA(isA<EmailVerificationRequired>().having((e) => e.verificationSent, 'sent', isFalse)),
      );
    });

    test('verified Django account is migrated without a verification step', () async {
      final juan = django.addUser('juan@example.com', password: 'Secret123!', verified: true);

      await login('juan@example.com', 'Secret123!');
      expect(auth.isLoggedIn, isTrue);
      expect(auth.currentUser!['id'], juan.id);
      expect(juan.linked, isTrue);
      expect(firebase.verificationEmailsSent, 0);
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
      expect(firebase.verificationEmailsSent, 0);
    });
  });
}
