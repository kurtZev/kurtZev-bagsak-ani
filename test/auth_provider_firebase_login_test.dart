import 'dart:convert';

import 'package:bagsak_ani/services/api_service.dart';
import 'package:bagsak_ani/services/auth_provider.dart';
import 'package:bagsak_ani/services/firebase_auth_service.dart';
import 'package:firebase_auth/firebase_auth.dart' show User;
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Firebase stand-in: each account is an email/password pair; no network.
class _FakeFirebase extends FirebaseAuthService {
  _FakeFirebase() : super();

  final Map<String, String> accounts = {};
  final Set<String> disabled = {};
  String? loginErrorCode;
  bool _signedIn = false;
  int registerCalls = 0;
  int logoutCalls = 0;
  bool? lastForceRefresh;

  FirebaseAuthServiceException _error(String code) => FirebaseAuthServiceException(
        FirebaseAuthService.messageForCode(code),
        code: code,
      );

  @override
  bool get isSignedIn => _signedIn;

  @override
  User? get currentUser => null;

  @override
  Future<User> loginWithEmailAndPassword({required String email, required String password}) async {
    if (loginErrorCode != null) throw _error(loginErrorCode!);
    final key = email.trim().toLowerCase();
    if (disabled.contains(key)) throw _error('user-disabled');
    if (accounts[key] != password) throw _error('invalid-credential');
    _signedIn = true;
    return _NoUser();
  }

  @override
  Future<User> registerWithEmailAndPassword({required String email, required String password}) async {
    registerCalls++;
    final key = email.trim().toLowerCase();
    if (accounts.containsKey(key)) throw _error('email-already-in-use');
    accounts[key] = password;
    _signedIn = true;
    return _NoUser();
  }

  @override
  Future<String?> getIdToken({bool forceRefresh = false}) async {
    lastForceRefresh = forceRefresh;
    return _signedIn ? 'firebase-id-token' : null;
  }

  @override
  Future<void> logout() async {
    logoutCalls++;
    _signedIn = false;
  }

  final List<String> resetEmails = [];
  String? resetErrorCode;

  @override
  Future<void> sendPasswordResetEmail({required String email}) async {
    if (resetErrorCode != null) throw _error(resetErrorCode!);
    resetEmails.add(email);
  }
}

class _NoUser implements User {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Django stand-in for the endpoints login touches.
class _FakeDjango {
  final Map<String, String> passwords = {'juan@example.com': 'Secret123!'};
  final Map<String, Object> firebaseResponse = {};
  int firebaseStatus = 200;
  final List<http.Request> firebaseRequests = [];
  final List<http.Request> loginRequests = [];
  final List<http.Request> meRequests = [];
  Map<String, dynamic> user = {
    'id': 7,
    'name': 'Juan Dela Cruz',
    'email': 'juan@example.com',
    'is_seller': false,
    'seller_status': 'NONE',
  };

  http.Response _json(int status, Object body) => http.Response(
        jsonEncode(body),
        status,
        headers: {'content-type': 'application/json'},
      );

  late final MockClient client = MockClient((request) async {
    switch (request.url.path) {
      case '/api/auth/firebase/':
        firebaseRequests.add(request);
        if (firebaseStatus != 200) return _json(firebaseStatus, firebaseResponse);
        return _json(200, {'access': 'django-access-fb', 'refresh': 'django-refresh-fb', 'user': user});
      case '/api/auth/login/':
        loginRequests.add(request);
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        if (passwords[body['email']] != body['password']) {
          return _json(401, {'detail': 'No active account found with the given credentials.'});
        }
        return _json(200, {'access': 'django-access-pw', 'refresh': 'django-refresh-pw', 'user': user});
      case '/api/users/me/':
        meRequests.add(request);
        return _json(200, user);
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

  Future<T> withBackend<T>(Future<T> Function() body) => http.runWithClient(body, () => django.client);

  Future<void> login(String email, String password) =>
      withBackend(() => auth.login(email: email, password: password));

  Future<String?> storedAccess() => ApiService().getAccessToken();

  group('migrated account (normal path)', () {
    setUp(() => firebase.accounts['juan@example.com'] = 'Secret123!');

    test('Firebase sign-in, ID token to Django, Django session stored', () async {
      await login(' Juan@Example.com ', 'Secret123!');

      expect(auth.isLoggedIn, isTrue);
      expect(auth.currentUser!['id'], 7);
      expect(django.loginRequests, isEmpty);
      expect(firebase.lastForceRefresh, isTrue);

      final exchange = django.firebaseRequests.single;
      expect(jsonDecode(exchange.body), {'id_token': 'firebase-id-token'});

      // The Django token -- never the Firebase one -- is what gets stored and used.
      expect(await storedAccess(), 'django-access-fb');
      expect(await ApiService().getRefreshToken(), 'django-refresh-fb');
      expect(django.meRequests.single.headers['Authorization'], 'Bearer django-access-fb');
    });

    test('restores seller mode like before', () async {
      SharedPreferences.setMockInitialValues({'bagsakani_current_mode': 'seller'});
      django.user = {...django.user, 'is_seller': true, 'seller_status': 'APPROVED'};
      await login('juan@example.com', 'Secret123!');
      expect(auth.isSeller, isTrue);
      expect(auth.currentMode, 'seller');
    });
  });

  group('account not in Firebase yet', () {
    test('Django checks the password, then the account is brought to Firebase', () async {
      await login('juan@example.com', 'Secret123!');

      expect(auth.isLoggedIn, isTrue);
      expect(django.loginRequests, hasLength(1));
      expect(firebase.registerCalls, 1);
      expect(firebase.accounts['juan@example.com'], 'Secret123!');

      // Linked with the password Django just accepted as proof of ownership...
      final link = django.firebaseRequests.single;
      expect(jsonDecode(link.body), {'id_token': 'firebase-id-token', 'password': 'Secret123!'});
      // ...while the password login's session stays the one in use.
      expect(await storedAccess(), 'django-access-pw');
    });

    test('the password goes only into the one-time link, and is never kept or logged', () async {
      final logs = <String>[];
      final original = debugPrint;
      debugPrint = (String? message, {int? wrapWidth}) => logs.add(message ?? '');
      try {
        await login('juan@example.com', 'Secret123!');
        await withBackend(auth.logout);
        await login('juan@example.com', 'Secret123!'); // normal path now
      } finally {
        debugPrint = original;
      }

      final exchanges = django.firebaseRequests.map((r) => jsonDecode(r.body) as Map).toList();
      expect(exchanges.where((b) => b.containsKey('password')), hasLength(1));
      expect(exchanges.last.containsKey('password'), isFalse, reason: 'linked logins send no password');

      final prefs = await SharedPreferences.getInstance();
      for (final key in prefs.getKeys()) {
        expect(prefs.get(key).toString(), isNot(contains('Secret123!')), reason: key);
      }
      expect(logs.where((l) => l.contains('Secret123!') || l.contains('firebase-id-token')), isEmpty);
    });

    test('next login takes the normal path', () async {
      await login('juan@example.com', 'Secret123!');
      django.loginRequests.clear();
      django.firebaseRequests.clear();

      await login('juan@example.com', 'Secret123!');
      expect(django.loginRequests, isEmpty);
      expect(firebase.registerCalls, 1);
      expect(await storedAccess(), 'django-access-fb');
    });

    test('a failed link never undoes the login', () async {
      firebase.accounts['juan@example.com'] = 'an older password';
      await login('juan@example.com', 'Secret123!');
      expect(auth.isLoggedIn, isTrue);
      expect(await storedAccess(), 'django-access-pw');
      expect(django.firebaseRequests, isEmpty);
    });
  });

  group('rejected logins', () {
    Future<Object> failedLogin(String email, String password) async {
      try {
        await login(email, password);
      } catch (e) {
        expect(auth.isLoggedIn, isFalse);
        expect(await storedAccess(), isNull, reason: 'no Django JWT may be stored');
        return e;
      }
      fail('login should have failed');
    }

    test('wrong password: the existing wrong-password dialog case, nothing issued', () async {
      firebase.accounts['juan@example.com'] = 'Secret123!';
      final e = await failedLogin('juan@example.com', 'wrong');
      // The login screen shows its "Wrong email or password" dialog for these.
      expect(e, isA<ApiException>().having((e) => e.statusCode, 'status', anyOf(400, 401)));
      expect(firebase.registerCalls, 0);
      expect(django.firebaseRequests, isEmpty);
    });

    test('unknown email: fails cleanly and creates no account anywhere', () async {
      final e = await failedLogin('nobody@example.com', 'whatever1');
      expect(e, isA<ApiException>().having((e) => e.statusCode, 'status', anyOf(400, 401)));
      expect(firebase.registerCalls, 0);
      expect(firebase.accounts, isEmpty);
      expect(django.firebaseRequests, isEmpty);
    });

    test('disabled Firebase account is refused without asking Django', () async {
      firebase.accounts['juan@example.com'] = 'Secret123!';
      firebase.disabled.add('juan@example.com');
      final e = await failedLogin('juan@example.com', 'Secret123!');
      expect(e, isA<ApiException>()
          .having((e) => e.statusCode, 'status', 403)
          .having((e) => e.message, 'message', contains('disabled')));
      expect(django.loginRequests, isEmpty);
    });

    test('too many attempts and network errors show friendly messages', () async {
      firebase.loginErrorCode = 'too-many-requests';
      final throttled = await failedLogin('juan@example.com', 'Secret123!');
      expect(throttled, isA<ApiException>()
          .having((e) => e.statusCode, 'status', 429)
          .having((e) => e.message, 'message', 'Too many login attempts. Please try again later.'));

      firebase.loginErrorCode = 'network-request-failed';
      final offline = await failedLogin('juan@example.com', 'Secret123!');
      expect(offline, isA<NetworkException>().having(
          (e) => e.message, 'message', 'Network error. Please check your connection and try again.'));
      expect(django.loginRequests, isEmpty);
    });

    test('account linked to another Firebase sign-in: refused, Firebase signed out', () async {
      firebase.accounts['juan@example.com'] = 'Secret123!';
      django.firebaseStatus = 409;
      django.firebaseResponse.addAll({
        'detail': 'This account is linked to a different sign-in. Please contact support.',
        'error_code': 'FIREBASE_ACCOUNT_CONFLICT',
      });
      final e = await failedLogin('juan@example.com', 'Secret123!');
      expect(e, isA<ApiException>().having((e) => e.statusCode, 'status', 409));
      expect(firebase.isSignedIn, isFalse);
      expect(django.loginRequests, isEmpty);
    });
  });

  group('Django endpoint not usable: falls back to the password login', () {
    setUp(() => firebase.accounts['juan@example.com'] = 'Secret123!');

    for (final (status, reason) in [
      (403, 'EMAIL_NOT_VERIFIED -- existing account not linked yet'),
      (404, 'backend without the Firebase endpoint'),
      (503, 'Firebase verification unavailable on the server'),
    ]) {
      test('$status: $reason', () async {
        django.firebaseStatus = status;
        await login('juan@example.com', 'Secret123!');
        expect(auth.isLoggedIn, isTrue);
        expect(django.loginRequests, hasLength(1));
        expect(await storedAccess(), 'django-access-pw');
        expect(firebase.registerCalls, 0, reason: 'the Firebase account already exists');
      });
    }
  });

  group('session handling', () {
    test('logout signs out of Firebase and clears the Django session', () async {
      firebase.accounts['juan@example.com'] = 'Secret123!';
      await login('juan@example.com', 'Secret123!');
      await withBackend(auth.logout);
      expect(auth.isLoggedIn, isFalse);
      expect(firebase.isSignedIn, isFalse);
      expect(firebase.logoutCalls, greaterThanOrEqualTo(1));
      expect(await storedAccess(), isNull);
    });

    test('saved Django session is restored without Firebase', () async {
      SharedPreferences.setMockInitialValues({
        'auth_access_token': 'saved-django-access',
        'auth_refresh_token': 'saved-django-refresh',
      });
      final restored = await withBackend(auth.initSession);
      expect(restored, isTrue);
      expect(auth.isLoggedIn, isTrue);
      expect(django.meRequests.single.headers['Authorization'], 'Bearer saved-django-access');
      expect(firebase.lastForceRefresh, isNull);
      expect(firebase.logoutCalls, 0);
    });
  });

  group('forgot password', () {
    test('sends the reset email through Firebase, not Django', () async {
      await withBackend(() => auth.sendPasswordResetEmail('juan@example.com'));
      expect(firebase.resetEmails, ['juan@example.com']);
      expect(django.loginRequests, isEmpty);
    });

    test('network failure surfaces as NetworkException', () async {
      firebase.resetErrorCode = 'network-request-failed';
      await expectLater(
        withBackend(() => auth.sendPasswordResetEmail('juan@example.com')),
        throwsA(isA<NetworkException>()),
      );
    });

    test('rate limiting surfaces as a 429 ApiException', () async {
      firebase.resetErrorCode = 'too-many-requests';
      await expectLater(
        withBackend(() => auth.sendPasswordResetEmail('juan@example.com')),
        throwsA(isA<ApiException>().having((e) => e.statusCode, 'statusCode', 429)),
      );
    });
  });
}
