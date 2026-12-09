import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http show ClientException;
import 'package:supabase_flutter/supabase_flutter.dart';

import '../config/supabase_config.dart';
import 'package:bagsak_ani/localization/l10n.dart';

/// A sign-in failure, already turned into a message that is safe to show.
/// [code] is one of this service's own codes (see [SupabaseAuthService.codeFor]),
/// kept for logic and logging only -- never display it.
class AuthServiceException implements Exception {
  final String message;
  final String code;

  const AuthServiceException(this.message, {this.code = 'unknown'});

  @override
  String toString() => message;
}

/// What [SupabaseAuthService.registerWithEmailAndPassword] found.
class SignUpResult {
  const SignUpResult({required this.hasSession, this.alreadyRegistered = false});

  /// Signed in right away (email confirmation is off in Supabase).
  final bool hasSession;

  /// Supabase already has a confirmed account with this email. It answers a
  /// repeated sign-up with an empty user instead of an error, so the email
  /// is not revealed to strangers; the app treats it as "already registered".
  final bool alreadyRegistered;
}

/// BagsakAni accounts on Supabase Auth: email + password and Google, the
/// same code on web, Android and iOS. Supabase owns the password, the email
/// confirmation and the password reset; Django only ever sees the Supabase
/// access token (exchanged at `/api/auth/supabase/`). No password is kept or
/// logged here.
///
/// Supabase is initialized in `main.dart`. When it is not (no key in this
/// build, or tests), every action fails with `not-configured` instead of
/// crashing, and [isSignedIn] is false.
class SupabaseAuthService {
  SupabaseAuthService({GoTrueClient? client}) : _injected = client;

  final GoTrueClient? _injected;

  /// Set by `main.dart` once `Supabase.initialize` succeeded.
  static bool initialized = false;

  GoTrueClient? get _client {
    if (_injected != null) return _injected;
    if (!initialized) return null;
    try {
      return Supabase.instance.client.auth;
    } catch (_) {
      return null;
    }
  }

  GoTrueClient _requireClient() {
    final client = _client;
    if (client == null) {
      throw AuthServiceException(messageForCode('not-configured'), code: 'not-configured');
    }
    return client;
  }

  User? get _user => _client?.currentUser;

  bool get isConfigured => _client != null;

  bool get isSignedIn => _client?.currentSession != null;

  String? get currentEmail => _user?.email?.toLowerCase();

  /// The email was confirmed (always true for Google accounts).
  bool get isEmailVerified => _user?.emailConfirmedAt != null;

  /// What sign-up stored with the account (name, role, birth date).
  Map<String, dynamic> get userMetadata => _user?.userMetadata ?? const {};

  /// `email` (password) and/or `google`; empty when signed out.
  List<String> get signInProviders {
    final raw = _user?.appMetadata['providers'];
    if (raw is List) return raw.map((p) => p.toString()).toList();
    final single = _user?.appMetadata['provider'];
    return single == null ? const [] : [single.toString()];
  }

  bool get hasPasswordSignIn => signInProviders.contains('email');

  bool get hasGoogleSignIn => signInProviders.contains('google');

  /// Sign-in, sign-out, Google coming back, the email link and the password
  /// reset link all arrive here. Empty when Supabase is not set up.
  ///
  /// An event caused by the app's own sign-in call arrives before that call
  /// returns (so it can be told apart from Google or a link coming back). A
  /// new listener first gets the latest event again -- e.g. the reset link
  /// that opened the web app.
  Stream<AuthChangeEvent> get events =>
      _client?.onAuthStateChange.map((state) => state.event) ?? const Stream.empty();

  /// Supabase restores its saved session while it initializes, so this is
  /// already known at app start.
  Future<String?> restoredUserEmail() async => isSignedIn ? currentEmail : null;

  /// Creates the Supabase account. [data] (name, role, birth date) is kept on
  /// the account so the first sign-in -- possibly on another device, after
  /// the email link -- can create the BagsakAni profile.
  Future<SignUpResult> registerWithEmailAndPassword({
    required String email,
    required String password,
    Map<String, dynamic>? data,
  }) async {
    final client = _requireClient();
    final response = await _run(
      'register',
      () => client.signUp(
        email: _normalizeEmail(email),
        password: password,
        emailRedirectTo: SupabaseConfig.redirectUrl(),
        data: data,
      ),
    );
    final identities = response.user?.identities;
    if (response.session == null && identities != null && identities.isEmpty) {
      return const SignUpResult(hasSession: false, alreadyRegistered: true);
    }
    return SignUpResult(hasSession: response.session != null);
  }

  Future<void> loginWithEmailAndPassword({
    required String email,
    required String password,
  }) async {
    final client = _requireClient();
    await _run(
      'login',
      () => client.signInWithPassword(email: _normalizeEmail(email), password: password),
    );
  }

  /// Opens Google's sign-in. On the web the page goes to Google and comes
  /// back to the site; on a phone the browser opens and Google returns to
  /// [SupabaseConfig.mobileRedirect]. Either way the result arrives as a
  /// `signedIn` event on [events] (or, on the web, as the restored session
  /// when the app starts again).
  Future<void> signInWithGoogle() async {
    final client = _requireClient();
    await _run(
      'google',
      () => client.signInWithOAuth(
        OAuthProvider.google,
        redirectTo: SupabaseConfig.redirectUrl(),
        authScreenLaunchMode: kIsWeb ? LaunchMode.platformDefault : LaunchMode.externalApplication,
        queryParams: const {'prompt': 'select_account'},
      ),
    );
  }

  /// Signs out of Supabase on this device only. The Django tokens are
  /// cleared by [AuthProvider.logout].
  Future<void> logout() async {
    final client = _client;
    if (client == null) return;
    await _run('logout', () => client.signOut());
  }

  /// Proves the signed-in user still knows [currentPassword] by signing in
  /// with it again. Never kept or logged.
  Future<void> reauthenticateWithPassword(String currentPassword) async {
    final client = _requireClient();
    final email = currentEmail;
    if (email == null) {
      throw AuthServiceException(messageForCode('no-current-user'), code: 'no-current-user');
    }
    await _run('reauthenticate', () => client.signInWithPassword(email: email, password: currentPassword));
  }

  /// Sets a new password for the signed-in user (also used after the reset
  /// link signed them in).
  Future<void> updatePassword(String newPassword) async {
    final client = _requireClient();
    if (client.currentSession == null) {
      throw AuthServiceException(messageForCode('no-current-user'), code: 'no-current-user');
    }
    await _run('updatePassword', () => client.updateUser(UserAttributes(password: newPassword)));
  }

  /// Sends the sign-up confirmation email again.
  Future<void> resendVerificationEmail(String email) async {
    final client = _requireClient();
    await _run(
      'resend',
      () => client.resend(
        type: OtpType.signup,
        email: _normalizeEmail(email),
        emailRedirectTo: SupabaseConfig.redirectUrl(),
      ),
    );
  }

  /// Emails a link that opens the app on "set a new password". Completes
  /// normally whether or not [email] has an account.
  Future<void> sendPasswordResetEmail({required String email}) async {
    final client = _requireClient();
    await _run(
      'resetPassword',
      () => client.resetPasswordForEmail(_normalizeEmail(email), redirectTo: SupabaseConfig.redirectUrl()),
    );
  }

  /// The Supabase access token Django checks, or null when signed out.
  /// [forceRefresh] renews it first (it lasts about an hour).
  Future<String?> getAccessToken({bool forceRefresh = false}) async {
    final client = _client;
    if (client == null || client.currentSession == null) return null;
    if (forceRefresh || client.currentSession!.isExpired) {
      await _run('refresh', () => client.refreshSession());
    }
    return client.currentSession?.accessToken;
  }

  /// This service's code for a Supabase error.
  @visibleForTesting
  static String codeFor(Object error) {
    if (error is AuthServiceException) return error.code;
    if (error is AuthRetryableFetchException || error is http.ClientException || error is TimeoutException) {
      return 'network-request-failed';
    }
    if (error is AuthSessionMissingException) return 'no-current-user';
    if (error is AuthWeakPasswordException) return 'weak-password';
    if (error is AuthException) {
      switch (error.code) {
        case 'invalid_credentials':
          return 'invalid-credential';
        case 'email_not_confirmed':
          return 'email-not-confirmed';
        case 'user_already_exists':
        case 'email_exists':
          return 'email-already-in-use';
        case 'weak_password':
          return 'weak-password';
        case 'email_address_invalid':
        case 'validation_failed':
          return 'invalid-email';
        case 'over_request_rate_limit':
        case 'over_email_send_rate_limit':
          return 'too-many-requests';
        case 'user_banned':
          return 'user-disabled';
        case 'same_password':
          return 'same-password';
        case 'reauthentication_needed':
        case 'session_expired':
        case 'session_not_found':
        case 'refresh_token_not_found':
        case 'refresh_token_already_used':
        case 'bad_jwt':
          return 'session-expired';
        case 'signup_disabled':
        case 'email_provider_disabled':
        case 'provider_disabled':
          return 'operation-not-allowed';
      }
      if (error.statusCode == '429') return 'too-many-requests';
      final message = error.message.toLowerCase();
      if (message.contains('invalid login credentials')) return 'invalid-credential';
      if (message.contains('email not confirmed')) return 'email-not-confirmed';
      if (message.contains('already registered')) return 'email-already-in-use';
      return 'unknown';
    }
    return 'unknown';
  }

  /// User-facing text for one of this service's codes.
  @visibleForTesting
  static String messageForCode(String code) {
    switch (code) {
      case 'invalid-email':
        return l10n.pleaseEnterAValidEmailAddress;
      case 'weak-password':
        return l10n.passwordIsTooWeakPleaseChoose;
      case 'email-already-in-use':
        return l10n.anAccountWithThisEmailAlready;
      // One message, so a failed login never reveals whether the email is
      // registered.
      case 'invalid-credential':
        return l10n.incorrectEmailOrPassword;
      case 'email-not-confirmed':
        return l10n.yourEmailIsNotVerifiedYet;
      case 'user-disabled':
        return l10n.thisAccountHasBeenDisabledPlease;
      case 'too-many-requests':
        return l10n.tooManyLoginAttemptsPleaseTry;
      case 'network-request-failed':
        return l10n.networkErrorPleaseCheckYourConnection;
      case 'session-expired':
        return l10n.yourSessionHasExpiredPleaseLog;
      case 'same-password':
        return l10n.useANewPasswordNotYourOldOne;
      case 'operation-not-allowed':
      case 'not-configured':
        return l10n.thisSignInMethodIsCurrently;
      case 'no-current-user':
        return l10n.youAreNotSignedInPlease;
      default:
        return l10n.somethingWentWrongPleaseTryAgain;
    }
  }

  Future<T> _run<T>(String action, Future<T> Function() body) async {
    try {
      return await body();
    } on AuthServiceException {
      rethrow;
    } catch (e) {
      final code = codeFor(e);
      // Code only: Supabase messages can echo the email address.
      debugPrint('[SupabaseAuthService] $action failed: $code');
      throw AuthServiceException(messageForCode(code), code: code);
    }
  }

  // Django stores emails trimmed and lowercased; match it so the same
  // address maps to the same account on both sides.
  String _normalizeEmail(String email) => email.trim().toLowerCase();
}

final SupabaseAuthService supabaseAuthService = SupabaseAuthService();
