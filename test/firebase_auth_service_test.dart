import 'package:bagsak_ani/services/firebase_auth_service.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_test/flutter_test.dart';

/// Stand-ins for the Firebase classes. Only the members the service uses are
/// implemented; anything else would fail loudly through noSuchMethod.
class _FakeUser implements User {
  @override
  bool emailVerified = false;
  int verificationEmailsSent = 0;
  int reloads = 0;

  @override
  Future<void> sendEmailVerification([ActionCodeSettings? settings]) async {
    verificationEmailsSent++;
  }

  @override
  Future<void> reload() async => reloads++;

  @override
  Future<String?> getIdToken([bool forceRefresh = false]) async =>
      forceRefresh ? 'fresh-token' : 'cached-token';

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeCredential implements UserCredential {
  _FakeCredential(this.user);

  @override
  final User? user;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeAuth implements FirebaseAuth {
  User? signedIn;
  FirebaseAuthException? error;
  String? lastEmail;

  @override
  User? get currentUser => signedIn;

  Future<UserCredential> _signIn(String email) async {
    lastEmail = email;
    if (error != null) throw error!;
    signedIn = _FakeUser();
    return _FakeCredential(signedIn);
  }

  @override
  Future<UserCredential> signInWithEmailAndPassword({
    required String email,
    required String password,
  }) =>
      _signIn(email);

  @override
  Future<UserCredential> createUserWithEmailAndPassword({
    required String email,
    required String password,
  }) =>
      _signIn(email);

  @override
  Future<void> signOut() async => signedIn = null;

  @override
  Future<void> sendPasswordResetEmail({
    required String email,
    ActionCodeSettings? actionCodeSettings,
  }) async {
    lastEmail = email;
    if (error != null) throw error!;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late _FakeAuth auth;
  late FirebaseAuthService service;

  setUp(() {
    auth = _FakeAuth();
    service = FirebaseAuthService(auth: auth);
  });

  group('sign in state', () {
    test('login signs in and normalizes the email like Django does', () async {
      expect(service.isSignedIn, isFalse);
      final user = await service.loginWithEmailAndPassword(
        email: '  Buyer@Example.COM ',
        password: 'secret123',
      );
      expect(user, same(service.currentUser));
      expect(service.isSignedIn, isTrue);
      expect(auth.lastEmail, 'buyer@example.com');
    });

    test('register signs in', () async {
      await service.registerWithEmailAndPassword(
        email: 'new@example.com',
        password: 'secret123',
      );
      expect(service.isSignedIn, isTrue);
    });

    test('logout signs out', () async {
      await service.loginWithEmailAndPassword(email: 'a@b.com', password: 'x');
      await service.logout();
      expect(service.isSignedIn, isFalse);
      expect(service.currentUser, isNull);
    });
  });

  group('error messages', () {
    Future<String> loginError(String code) async {
      auth.error = FirebaseAuthException(code: code, message: 'raw a@b.com');
      try {
        await service.loginWithEmailAndPassword(email: 'a@b.com', password: 'x');
      } on FirebaseAuthServiceException catch (e) {
        expect(e.code, code);
        expect(e.message, isNot(contains('a@b.com')));
        return e.message;
      }
      fail('expected FirebaseAuthServiceException');
    }

    test('wrong password and unknown user read the same', () async {
      final wrong = await loginError('wrong-password');
      expect(await loginError('user-not-found'), wrong);
      expect(await loginError('invalid-credential'), wrong);
      expect(wrong, 'Incorrect email or password.');
    });

    test('each supported case has a friendly message', () async {
      for (final code in [
        'invalid-email',
        'weak-password',
        'email-already-in-use',
        'too-many-requests',
        'user-disabled',
        'network-request-failed',
      ]) {
        final message = await loginError(code);
        expect(message, isNot(FirebaseAuthService.messageForCode('unknown')),
            reason: code);
        expect(message, isNot(contains(code)), reason: code);
      }
    });

    test('unknown codes fall back to a generic message', () async {
      expect(await loginError('internal-error'),
          'Something went wrong. Please try again.');
    });
  });

  group('password reset', () {
    test('does not reveal whether the email exists', () async {
      auth.error = FirebaseAuthException(code: 'user-not-found');
      await service.sendPasswordResetEmail(email: 'ghost@example.com');

      auth.error = null;
      await service.sendPasswordResetEmail(email: 'real@example.com');
      // Both calls completed normally: the caller cannot tell them apart.
    });

    test('still reports a malformed email', () async {
      auth.error = FirebaseAuthException(code: 'invalid-email');
      expect(
        () => service.sendPasswordResetEmail(email: 'not-an-email'),
        throwsA(isA<FirebaseAuthServiceException>()
            .having((e) => e.code, 'code', 'invalid-email')),
      );
    });
  });

  group('signed-in user', () {
    test('getIdToken is null when signed out and passes forceRefresh', () async {
      expect(await service.getIdToken(), isNull);
      auth.signedIn = _FakeUser();
      expect(await service.getIdToken(), 'cached-token');
      expect(await service.getIdToken(forceRefresh: true), 'fresh-token');
    });

    test('sendEmailVerification skips verified users', () async {
      final user = _FakeUser();
      auth.signedIn = user;
      await service.sendEmailVerification();
      expect(user.verificationEmailsSent, 1);

      user.emailVerified = true;
      await service.sendEmailVerification();
      expect(user.verificationEmailsSent, 1);
    });

    test('sendEmailVerification without a user throws a friendly error', () {
      expect(
        () => service.sendEmailVerification(),
        throwsA(isA<FirebaseAuthServiceException>()
            .having((e) => e.code, 'code', 'no-current-user')),
      );
    });

    test('reloadUser refreshes the user, or returns null when signed out',
        () async {
      expect(await service.reloadUser(), isNull);
      final user = _FakeUser();
      auth.signedIn = user;
      expect(await service.reloadUser(), same(user));
      expect(user.reloads, 1);
    });
  });
}
