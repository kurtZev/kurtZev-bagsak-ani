import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';

/// A Firebase Authentication failure, already turned into a message that is
/// safe to show the user. [code] is the raw Firebase code, kept for logic and
/// logging only -- never display it.
class FirebaseAuthServiceException implements Exception {
  final String message;
  final String code;

  const FirebaseAuthServiceException(this.message, {this.code = 'unknown'});

  @override
  String toString() => message;
}

/// Thin wrapper around [FirebaseAuth] for email/password accounts, plus
/// phone-number verification for the signed-in account.
///
/// Firebase is already initialized in `main.dart` with the existing
/// `firebase_options.dart`, so this service does not initialize anything and
/// never touches Firebase Cloud Messaging.
///
/// It stands alone for now: the Django SimpleJWT login in [ApiService] and
/// [AuthProvider] is still the session the app uses. A later phase sends
/// [getIdToken] to Django, which links it to the existing Django user.
class FirebaseAuthService {
  FirebaseAuthService({FirebaseAuth? auth}) : _injectedAuth = auth;

  final FirebaseAuth? _injectedAuth;

  // Resolved lazily so that constructing the service (e.g. the global below)
  // never requires Firebase to be initialized yet.
  FirebaseAuth get _auth => _injectedAuth ?? FirebaseAuth.instance;

  User? get currentUser => _auth.currentUser;

  bool get isSignedIn => _auth.currentUser != null;

  /// As of the last sign-in or [reloadUser]; false when nobody is signed in.
  bool get isEmailVerified => _auth.currentUser?.emailVerified ?? false;

  String? get currentEmail => _auth.currentUser?.email;

  /// The signed-in user's email once Firebase has restored its persisted
  /// session (at app start `currentUser` can still be null for a moment,
  /// notably on web). Null when nobody is signed in or restoring takes
  /// longer than [timeout].
  Future<String?> restoredUserEmail({Duration timeout = const Duration(seconds: 5)}) async {
    try {
      final user = await _auth.authStateChanges().first.timeout(timeout);
      return user?.email;
    } catch (_) {
      return _auth.currentUser?.email;
    }
  }

  /// Creates a Firebase account. Does not send the verification email; call
  /// [sendEmailVerification] when the flow wants it.
  Future<User> registerWithEmailAndPassword({
    required String email,
    required String password,
  }) async {
    final credential = await _run(
      'register',
      () => _auth.createUserWithEmailAndPassword(
        email: _normalizeEmail(email),
        password: password,
      ),
    );
    return _requireUser(credential.user);
  }

  Future<User> loginWithEmailAndPassword({
    required String email,
    required String password,
  }) async {
    final credential = await _run(
      'login',
      () => _auth.signInWithEmailAndPassword(
        email: _normalizeEmail(email),
        password: password,
      ),
    );
    return _requireUser(credential.user);
  }

  /// Signs out of Firebase only. The Django tokens and the FCM device token
  /// are handled by [AuthProvider.logout] as before.
  Future<void> logout() => _run('logout', () => _auth.signOut());

  /// Sign-in methods of the signed-in user (`password` for email and
  /// password); empty when nobody is signed in.
  List<String> get signInProviders =>
      _auth.currentUser?.providerData.map((p) => p.providerId).toList() ?? const [];

  /// Proves the signed-in user still knows [currentPassword]; Firebase
  /// requires a recent sign-in before a password change. The password goes
  /// only to Firebase and is never kept or logged.
  Future<void> reauthenticateWithPassword(String currentPassword) async {
    final user = _requireUser(_auth.currentUser);
    final email = user.email;
    if (email == null) {
      throw FirebaseAuthServiceException(messageForCode('no-current-user'), code: 'no-current-user');
    }
    await _run(
      'reauthenticate',
      () => user.reauthenticateWithCredential(
        EmailAuthProvider.credential(email: email, password: currentPassword),
      ),
    );
  }

  /// Sets a new password for the signed-in user (after
  /// [reauthenticateWithPassword]).
  Future<void> updatePassword(String newPassword) async {
    final user = _requireUser(_auth.currentUser);
    await _run('updatePassword', () => user.updatePassword(newPassword));
  }

  /// Sends the verification email to the signed-in user. Does nothing if the
  /// address is already verified.
  Future<void> sendEmailVerification() async {
    final user = _requireUser(_auth.currentUser);
    if (user.emailVerified) return;
    await _run('sendEmailVerification', () => user.sendEmailVerification());
  }

  /// Refreshes the signed-in user from Firebase (e.g. to pick up
  /// `emailVerified` after the user clicked the link). Returns null when
  /// nobody is signed in.
  Future<User?> reloadUser() async {
    final user = _auth.currentUser;
    if (user == null) return null;
    await _run('reloadUser', () => user.reload());
    return _auth.currentUser;
  }

  /// Always completes normally for a well-formed address, whether or not an
  /// account exists, so this cannot be used to check which emails are
  /// registered.
  Future<void> sendPasswordResetEmail({required String email}) async {
    try {
      await _run(
        'sendPasswordResetEmail',
        () => _auth.sendPasswordResetEmail(email: _normalizeEmail(email)),
      );
    } on FirebaseAuthServiceException catch (e) {
      if (e.code == 'user-not-found' || e.code == 'user-disabled') return;
      rethrow;
    }
  }

  /// The Firebase ID token for the signed-in user, or null when nobody is
  /// signed in. This is what Django will verify in the next phase.
  Future<String?> getIdToken({bool forceRefresh = false}) async {
    final user = _auth.currentUser;
    if (user == null) return null;
    return _run('getIdToken', () => user.getIdToken(forceRefresh));
  }

  // ── Phone number (Firebase Phone Authentication) ─────────────────────

  /// Asks Firebase to text a verification code to [phoneNumber] (E.164,
  /// `+639XXXXXXXXX`). Firebase sends and checks the code; BagsakAni never
  /// sees or stores it. One of [onCodeSent], [onAutoVerified] or [onFailed]
  /// reports the outcome, though Android may still call [onAutoVerified]
  /// after [onCodeSent] when it reads the SMS by itself.
  ///
  /// Needs the signed-in Firebase account, since [linkPhoneCredential] adds
  /// the number to it: no code is sent when nobody is signed in.
  Future<void> verifyPhoneNumber({
    required String phoneNumber,
    int? forceResendingToken,
    Duration timeout = const Duration(seconds: 60),
    required void Function(String verificationId, int? resendToken) onCodeSent,
    required void Function(PhoneAuthCredential credential) onAutoVerified,
    required void Function(FirebaseAuthServiceException error) onFailed,
  }) async {
    FirebaseAuthServiceException failure(String code) {
      // Code only: never the number, the verification ID or the SMS code.
      debugPrint('[FirebaseAuthService] verifyPhoneNumber failed: $code');
      return FirebaseAuthServiceException(phoneMessageForCode(code, sending: true), code: code);
    }

    if (_auth.currentUser == null) {
      onFailed(failure('no-current-user'));
      return;
    }
    try {
      await _auth.verifyPhoneNumber(
        phoneNumber: phoneNumber,
        forceResendingToken: forceResendingToken,
        timeout: timeout,
        verificationCompleted: onAutoVerified,
        verificationFailed: (e) => onFailed(failure(e.code)),
        codeSent: onCodeSent,
        // Nothing to do: typing the code by hand keeps working.
        codeAutoRetrievalTimeout: (_) {},
      );
    } on FirebaseAuthException catch (e) {
      onFailed(failure(e.code));
    } catch (e) {
      onFailed(failure('unknown'));
    }
  }

  /// Adds the verified phone number to the signed-in Firebase account -- the
  /// one already linked to the BagsakAni account -- and returns a fresh ID
  /// token that now carries the `phone_number` claim for Django to check.
  ///
  /// Never signs in as another Firebase user: that would replace the email
  /// session BagsakAni's login relies on. A number already on the account is
  /// replaced. A wrong or expired SMS code is reported from here.
  Future<String> linkPhoneCredential(PhoneAuthCredential credential) async {
    final user = _auth.currentUser;
    if (user == null) {
      throw FirebaseAuthServiceException(phoneMessageForCode('no-current-user'), code: 'no-current-user');
    }
    final hasPhone = (user.phoneNumber ?? '').isNotEmpty;
    await _run('linkPhone', () async {
      try {
        if (hasPhone) {
          await user.updatePhoneNumber(credential);
        } else {
          await user.linkWithCredential(credential);
        }
      } on FirebaseAuthException catch (e) {
        // A phone was linked meanwhile (e.g. on another device): replace it.
        if (e.code != 'provider-already-linked') rethrow;
        await user.updatePhoneNumber(credential);
      }
    }, messages: phoneMessageForCode);
    return freshIdTokenForPhone();
  }

  /// A fresh ID token for the signed-in user, to send a phone number that
  /// [linkPhoneCredential] already linked to Django (again).
  Future<String> freshIdTokenForPhone() async {
    final user = _auth.currentUser;
    if (user == null) {
      throw FirebaseAuthServiceException(phoneMessageForCode('no-current-user'), code: 'no-current-user');
    }
    final token = await _run('getIdToken', () => user.getIdToken(true), messages: phoneMessageForCode);
    if (token == null || token.isEmpty) {
      throw FirebaseAuthServiceException(phoneMessageForCode('unknown'));
    }
    return token;
  }

  /// User-facing text for a Firebase Phone Authentication error code.
  /// [sending]: the code was being requested rather than checked.
  @visibleForTesting
  static String phoneMessageForCode(String code, {bool sending = false}) {
    switch (code) {
      case 'invalid-phone-number':
      case 'missing-phone-number':
        return 'Please enter a valid Philippine mobile number.';
      case 'invalid-verification-code':
        return 'The verification code is incorrect.';
      case 'missing-verification-code':
        return 'Please enter the 6-digit code.';
      case 'session-expired':
      case 'code-expired':
        return 'The code has expired. Please request a new code.';
      case 'invalid-verification-id':
      case 'missing-verification-id':
        return 'This code is no longer valid. Please request a new code.';
      case 'too-many-requests':
        return 'Too many attempts. Please wait before trying again.';
      case 'quota-exceeded':
        return 'We cannot send more codes right now. Please try again later.';
      case 'network-request-failed':
        return sending
            ? 'Unable to send the code. Please check your internet connection.'
            : 'Unable to check the code. Please check your internet connection.';
      case 'credential-already-in-use':
      case 'account-exists-with-different-credential':
        return 'This mobile number is already verified on another BagsakAni account.';
      case 'no-current-user':
      case 'user-not-found':
      case 'user-disabled':
      case 'user-token-expired':
      case 'requires-recent-login':
        return 'Please log out and log in again, then verify your phone number.';
      case 'operation-not-allowed':
        return 'Phone verification is not available right now. Please try again later.';
      case 'app-not-authorized':
      case 'invalid-app-credential':
      case 'missing-app-credential':
      case 'missing-client-identifier':
      case 'captcha-check-failed':
      case 'web-context-cancelled':
        return 'We could not check this device for phone verification. Please try again later.';
      default:
        return sending
            ? 'Unable to send the code. Please try again.'
            : 'We could not verify your phone number. Please try again.';
    }
  }

  /// User-facing text for a Firebase Auth error code.
  @visibleForTesting
  static String messageForCode(String code) {
    switch (code) {
      case 'invalid-email':
        return 'Please enter a valid email address.';
      case 'weak-password':
        return 'Password is too weak. Please choose a stronger password.';
      case 'email-already-in-use':
        return 'An account with this email already exists. Try logging in instead.';
      // One message for all of these, so a failed login never reveals
      // whether the email is registered. Newer Firebase projects already
      // report every case as invalid-credential.
      case 'wrong-password':
      case 'user-not-found':
      case 'invalid-credential':
      case 'INVALID_LOGIN_CREDENTIALS':
        return 'Incorrect email or password.';
      case 'user-disabled':
        return 'This account has been disabled. Please contact support.';
      case 'too-many-requests':
        return 'Too many login attempts. Please try again later.';
      case 'network-request-failed':
        return 'Network error. Please check your connection and try again.';
      case 'requires-recent-login':
      case 'user-token-expired':
        return 'Your session has expired. Please log in again.';
      case 'operation-not-allowed':
        return 'This sign-in method is currently unavailable. Please try again later.';
      case 'no-current-user':
        return 'You are not signed in. Please log in again.';
      default:
        return 'Something went wrong. Please try again.';
    }
  }

  Future<T> _run<T>(
    String action,
    Future<T> Function() body, {
    String Function(String code) messages = messageForCode,
  }) async {
    try {
      return await body();
    } on FirebaseAuthException catch (e) {
      // Code only: messages can echo the email address or phone number.
      debugPrint('[FirebaseAuthService] $action failed: ${e.code}');
      throw FirebaseAuthServiceException(messages(e.code), code: e.code);
    } on FirebaseAuthServiceException {
      rethrow;
    } catch (e) {
      debugPrint('[FirebaseAuthService] $action failed: ${e.runtimeType}');
      throw FirebaseAuthServiceException(messages('unknown'));
    }
  }

  User _requireUser(User? user) {
    if (user == null) {
      throw FirebaseAuthServiceException(
        messageForCode('no-current-user'),
        code: 'no-current-user',
      );
    }
    return user;
  }

  // Django stores emails trimmed and lowercased; match it so the same
  // address maps to the same account on both sides.
  String _normalizeEmail(String email) => email.trim().toLowerCase();
}

final FirebaseAuthService firebaseAuthService = FirebaseAuthService();
