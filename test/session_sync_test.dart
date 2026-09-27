import 'dart:convert';

import 'package:bagsak_ani/services/api_service.dart';
import 'package:bagsak_ani/services/auth_provider.dart';
import 'package:bagsak_ani/services/firebase_auth_service.dart';
import 'package:bagsak_ani/services/notification_service.dart';
import 'package:firebase_auth/firebase_auth.dart' show User;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Shared, ordered record of what happened, across Firebase and Django.
final List<String> events = [];

class _FakeFirebase extends FirebaseAuthService {
  _FakeFirebase() : super();

  final Map<String, String> accounts = {};
  String? signedInAs;

  /// The cached ID token is past its one-hour life; only a forced refresh works.
  bool idTokenExpired = false;

  /// Firebase refuses to renew the session (revoked, disabled, deleted).
  String? refreshErrorCode;
  int idTokenRequests = 0;

  FirebaseAuthServiceException _error(String code) =>
      FirebaseAuthServiceException(FirebaseAuthService.messageForCode(code), code: code);

  @override
  bool get isSignedIn => signedInAs != null;
  @override
  String? get currentEmail => signedInAs;
  @override
  User? get currentUser => null;
  @override
  Future<String?> restoredUserEmail({Duration timeout = const Duration(seconds: 5)}) async => signedInAs;

  @override
  Future<User> loginWithEmailAndPassword({required String email, required String password}) async {
    if (accounts[email] != password) throw _error('invalid-credential');
    signedInAs = email;
    return _NoUser();
  }

  @override
  Future<String?> getIdToken({bool forceRefresh = false}) async {
    idTokenRequests++;
    if (signedInAs == null) return null;
    if (refreshErrorCode != null) throw _error(refreshErrorCode!);
    if (idTokenExpired && !forceRefresh) return 'expired-id-token';
    return 'id-token:$signedInAs';
  }

  @override
  Future<void> logout() async {
    events.add('firebase:signOut');
    signedInAs = null;
  }
}

class _NoUser implements User {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeDjango {
  final Map<String, Map<String, dynamic>> users = {
    'juan@example.com': {'id': 7, 'email': 'juan@example.com', 'name': 'Juan', 'is_seller': true, 'seller_status': 'APPROVED'},
    'maria@example.com': {'id': 8, 'email': 'maria@example.com', 'name': 'Maria', 'is_seller': false, 'seller_status': 'NONE'},
  };
  final Set<String> validAccess = {};
  final Set<String> validRefresh = {};
  final List<String> calls = [];
  bool networkDown = false;
  bool serverErrors = false;
  int _issued = 0;
  Map<String, dynamic>? exchangeError;

  http.Response _json(int status, Object body) =>
      http.Response(jsonEncode(body), status, headers: {'content-type': 'application/json'});

  Map<String, dynamic> _issue(String email) {
    _issued++;
    final access = 'access-$email-$_issued';
    final refresh = 'refresh-$email-$_issued';
    validAccess.add(access);
    validRefresh.add(refresh);
    return {'access': access, 'refresh': refresh, 'user': users[email]};
  }

  /// A session issued earlier, as if saved on the device before a restart.
  Map<String, dynamic> preissue(String email) => _issue(email);

  void expireAllAccessTokens() => validAccess.clear();
  void expireAllRefreshTokens() => validRefresh.clear();

  String? _userFor(http.Request r) {
    final header = r.headers['Authorization'] ?? '';
    final token = header.replaceFirst('Bearer ', '');
    if (!validAccess.contains(token)) return null;
    return token.split('-')[1];
  }

  late final MockClient client = MockClient((request) async {
    final path = request.url.path;
    calls.add('${request.method} $path');
    if (networkDown) throw http.ClientException('Connection refused');
    if (serverErrors && path == '/api/auth/token/refresh/') return _json(502, {'detail': 'Bad gateway'});

    switch (path) {
      case '/api/auth/firebase/':
        if (exchangeError != null) return _json(exchangeError!['status'] as int, exchangeError!['body'] as Object);
        final token = (jsonDecode(request.body) as Map)['id_token'] as String;
        if (!token.startsWith('id-token:')) return _json(401, {'detail': 'Your sign-in could not be verified.'});
        return _json(200, _issue(token.substring('id-token:'.length)));
      case '/api/auth/token/refresh/':
        final refresh = (jsonDecode(request.body) as Map)['refresh'] as String;
        if (!validRefresh.contains(refresh)) return _json(401, {'detail': 'Token is invalid or expired'});
        final email = refresh.split('-')[1];
        final access = 'access-$email-r${_issued++}';
        validAccess.add(access);
        return _json(200, {'access': access});
      case '/api/notifications/device-token/':
        final email = _userFor(request);
        if (email == null) return _json(401, {'detail': 'Not authenticated.'});
        events.add('django:${request.method == 'DELETE' ? 'unregisterFcm' : 'registerFcm'}:$email');
        return _json(request.method == 'DELETE' ? 204 : 201, {});
      case '/api/users/me/':
      case '/api/orders/':
        final email = _userFor(request);
        if (email == null) return _json(401, {'detail': 'Given token not valid for any token type'});
        return _json(200, path == '/api/users/me/' ? users[email]! : {'results': []});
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
    events.clear();
    SharedPreferences.setMockInitialValues({});
    firebase = _FakeFirebase()..accounts['juan@example.com'] = 'Secret123!';
    django = _FakeDjango();
    auth = AuthProvider(firebaseAuth: firebase);
    notificationService.debugFcmToken = 'device-fcm-token';
  });

  tearDown(() => notificationService.debugFcmToken = null);

  Future<T> backend<T>(Future<T> Function() body) => http.runWithClient(body, () => django.client);
  Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 50));
  /// Logs in, then lets the background FCM registration and notification
  /// fetch that login starts finish.
  Future<void> login() async {
    await backend(() => auth.login(email: 'juan@example.com', password: 'Secret123!'));
    await settle();
  }
  Future<String?> access() => ApiService().getAccessToken();
  Future<String?> refresh() => ApiService().getRefreshToken();

  /// A fresh app start: a new provider over the same saved preferences.
  Future<bool> restart() {
    auth = AuthProvider(firebaseAuth: firebase);
    return backend(auth.initSession);
  }

  /// Saves a Django session on the device, as a previous app run would have.
  Future<void> savedDjangoSession(String email) async {
    final issued = django.preissue(email);
    await ApiService().saveTokens(accessToken: issued['access'], refreshToken: issued['refresh']);
  }

  Future<void> flush() => settle();

  test('login: Django session stored and the FCM token registered with it', () async {
    await login();
    await flush();
    expect(auth.isLoggedIn, isTrue);
    expect(await access(), startsWith('access-juan@example.com-'));
    expect(events, contains('django:registerFcm:juan@example.com'));
  });

  test('app restart restores the saved session and seller mode, without Firebase', () async {
    await login();
    await backend(() => auth.switchMode('seller'));

    expect(await restart(), isTrue);
    expect(auth.isLoggedIn, isTrue);
    expect(auth.currentUser!['id'], 7);
    expect(auth.currentMode, 'seller');
    expect(django.calls.where((c) => c.endsWith('/api/auth/firebase/')), hasLength(1),
        reason: 'only the original login exchanged a Firebase token');
  });

  test('expired Django access token: refreshed with the Django refresh token', () async {
    await login();
    final before = await access();
    django.expireAllAccessTokens();

    await backend(() => ApiService().get('/api/orders/'));
    expect(await access(), isNot(before));
    expect(django.calls, contains('POST /api/auth/token/refresh/'));
    expect(django.calls.where((c) => c.endsWith('/api/auth/firebase/')), hasLength(1));
  });

  test('expired Django refresh token: rebuilt from the Firebase session, same user', () async {
    await login();
    django.expireAllAccessTokens();
    django.expireAllRefreshTokens();

    await backend(() => ApiService().get('/api/orders/'));
    expect(await access(), isNotNull);
    expect(await refresh(), isNotNull);
    expect(auth.currentUser!['id'], 7);
    expect(django.calls.where((c) => c.endsWith('/api/auth/firebase/')), hasLength(2));
  });

  test('expired Firebase ID token is renewed while rebuilding the session', () async {
    await login();
    firebase.idTokenExpired = true;
    django.expireAllAccessTokens();
    django.expireAllRefreshTokens();

    await backend(() => ApiService().get('/api/orders/'));
    expect(await access(), isNotNull);
  });

  test('Firebase session revoked too: logged out cleanly, no loop', () async {
    await login();
    firebase.refreshErrorCode = 'user-token-expired';
    django.expireAllAccessTokens();
    django.expireAllRefreshTokens();

    expect(await restart(), isFalse);
    expect(auth.isLoggedIn, isFalse);
    expect(firebase.isSignedIn, isFalse);
    expect(await access(), isNull);
    expect(firebase.idTokenRequests, lessThanOrEqualTo(2));
  });

  test('legacy session without Firebase: an expired refresh token logs out as before', () async {
    await savedDjangoSession('juan@example.com');
    django.expireAllAccessTokens();
    django.expireAllRefreshTokens();

    expect(await restart(), isFalse);
    expect(await access(), isNull);
    expect(django.calls.where((c) => c.endsWith('/api/auth/firebase/')), isEmpty);
  });

  test('a Firebase session for another account never replaces the Django one', () async {
    await login();
    firebase.accounts['maria@example.com'] = 'Other123!';
    firebase.signedInAs = 'maria@example.com';
    django.expireAllAccessTokens();
    django.expireAllRefreshTokens();

    await expectLater(
      backend(() => ApiService().get('/api/orders/')),
      throwsA(isA<UnauthorizedException>()),
    );
    expect(firebase.isSignedIn, isFalse);
    expect(await access(), isNull, reason: 'never switched to Maria');
  });

  test('at restart, a stale Firebase session for someone else is signed out', () async {
    await savedDjangoSession('juan@example.com');
    firebase.signedInAs = 'maria@example.com';

    expect(await restart(), isTrue);
    expect(auth.currentUser!['id'], 7);
    expect(firebase.isSignedIn, isFalse);
  });

  test('at restart, Firebase without a Django session rebuilds it', () async {
    firebase.signedInAs = 'juan@example.com';
    expect(await restart(), isTrue);
    expect(auth.currentUser!['id'], 7);
    expect(await access(), isNotNull);
  });

  test('at restart, Firebase without a Django session the backend refuses is ended', () async {
    firebase.signedInAs = 'juan@example.com';
    django.exchangeError = {
      'status': 403,
      'body': {'detail': 'Please verify your email.', 'error_code': 'EMAIL_NOT_VERIFIED'},
    };
    expect(await restart(), isFalse);
    expect(firebase.isSignedIn, isFalse);
  });

  test('network interruption never logs out: tokens kept, offline restore from cache', () async {
    await login();
    final saved = await access();
    django.expireAllAccessTokens();

    django.networkDown = true;
    await expectLater(backend(() => ApiService().get('/api/orders/')), throwsA(isA<NetworkException>()));
    expect(await access(), saved);

    expect(await restart(), isTrue, reason: 'cached profile while offline');
    expect(auth.isLoggedIn, isTrue);
    expect(await access(), saved);
    expect(firebase.isSignedIn, isTrue);
  });

  test('server errors during refresh (cold start) keep the session too', () async {
    await login();
    final saved = await refresh();
    django.expireAllAccessTokens();
    django.serverErrors = true;

    await expectLater(backend(() => ApiService().get('/api/orders/')), throwsA(isA<NetworkException>()));
    expect(await refresh(), saved);
  });

  test('when everything refuses, each request makes a bounded number of calls', () async {
    await login();
    django.expireAllAccessTokens();
    django.expireAllRefreshTokens();
    django.exchangeError = {'status': 401, 'body': {'detail': 'No.'}};
    django.calls.clear();

    await expectLater(backend(() => ApiService().get('/api/orders/')), throwsA(isA<UnauthorizedException>()));
    expect(django.calls.where((c) => c.endsWith('/api/auth/firebase/')), hasLength(1));
    expect(django.calls.length, lessThanOrEqualTo(4));
  });

  test('parallel expired requests share one session rebuild', () async {
    await login();
    django.expireAllAccessTokens();
    django.expireAllRefreshTokens();
    django.calls.clear();

    await backend(() => Future.wait([
          ApiService().get('/api/orders/'),
          ApiService().get('/api/orders/'),
          ApiService().get('/api/orders/'),
        ]));
    expect(django.calls.where((c) => c.endsWith('/api/auth/firebase/')), hasLength(1));
  });

  test('requests racing with a session rebuild never wipe the new session', () async {
    // Expire everything while login's background requests are still running.
    await backend(() => auth.login(email: 'juan@example.com', password: 'Secret123!'));
    django.expireAllAccessTokens();
    django.expireAllRefreshTokens();

    await backend(() => ApiService().get('/api/orders/'));
    await settle();
    expect(await access(), isNotNull);
    expect(await refresh(), isNotNull);
    expect(django.validAccess, contains(await access()));
  });

  test('logout: FCM unregistered with Django auth, then Firebase, then tokens cleared', () async {
    await login();
    await backend(() => auth.switchMode('seller'));
    events.clear();

    await backend(auth.logout);
    expect(events, ['django:unregisterFcm:juan@example.com', 'firebase:signOut']);
    expect(await access(), isNull);
    expect(await refresh(), isNull);
    expect(await ApiService().getUser(), isNull);
    expect(auth.isLoggedIn, isFalse);
    expect(auth.currentUser, isNull);
    expect(auth.currentMode, 'buyer');
  });

  test('logout with an expired Django access token still unregisters FCM first', () async {
    await login();
    django.expireAllAccessTokens();
    events.clear();

    await backend(auth.logout);
    expect(events.first, 'django:unregisterFcm:juan@example.com');
    expect(django.calls.where((c) => c.endsWith('/api/auth/firebase/')), hasLength(1),
        reason: 'logout never rebuilds the session');
  });

  test('FCM token: registered at login, unregistered at logout, registered again at re-login', () async {
    await login();
    await backend(auth.logout);
    await login();

    expect(events.where((e) => e.startsWith('django:')), [
      'django:registerFcm:juan@example.com',
      'django:unregisterFcm:juan@example.com',
      'django:registerFcm:juan@example.com',
    ]);
    // Firebase sign-out never touches the device's FCM token.
    expect(notificationService.fcmToken, 'device-fcm-token');
  });

  test('re-login after logout works and starts in buyer mode', () async {
    await login();
    await backend(() => auth.switchMode('seller'));
    await backend(auth.logout);

    await login();
    expect(auth.isLoggedIn, isTrue);
    expect(auth.currentUser!['id'], 7);
    expect(auth.currentMode, 'buyer');
    expect(firebase.isSignedIn, isTrue);
  });
}
