import 'dart:async';

import 'package:bagsak_ani/services/supabase_auth_service.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show AuthChangeEvent;

/// Supabase Auth stand-in: accounts are email/password pairs, no network.
/// Each account can be unconfirmed (email link not opened yet), and Google
/// sign-in is simulated with [completeGoogle].
class FakeSupabaseAuth extends SupabaseAuthService {
  FakeSupabaseAuth() : super();

  final Map<String, String> accounts = {};
  final Set<String> unconfirmed = {};
  final Set<String> disabled = {};
  final Map<String, Map<String, dynamic>> metadata = {};

  /// Every sign-up asks for email confirmation (Supabase's default).
  bool confirmEmail = true;

  /// Makes the next sign-in calls fail with this code.
  String? loginErrorCode;
  String? resetErrorCode;
  String? updateErrorCode;

  String? _email;
  List<String> _providers = const [];
  int tokenCounter = 0;
  int registerCalls = 0;
  int logoutCalls = 0;
  int googleCalls = 0;
  bool? lastForceRefresh;
  final List<String> resetEmails = [];
  final List<String> resentTo = [];
  final List<String> passwordUpdates = [];

  final StreamController<AuthChangeEvent> _events = StreamController<AuthChangeEvent>.broadcast(sync: true);

  AuthServiceException error(String code) =>
      AuthServiceException(SupabaseAuthService.messageForCode(code), code: code);

  void _signIn(String email, List<String> providers) {
    _email = email;
    _providers = providers;
    _events.add(AuthChangeEvent.signedIn);
  }

  /// Google came back (or an email link was opened) for [email].
  void completeGoogle(String email, {Map<String, dynamic>? meta}) {
    final key = email.toLowerCase();
    if (meta != null) metadata[key] = meta;
    _signIn(key, const ['google']);
  }

  /// The password reset link was opened.
  void openRecoveryLink(String email) {
    _email = email.toLowerCase();
    _providers = const ['email'];
    _events.add(AuthChangeEvent.passwordRecovery);
  }

  @override
  bool get isConfigured => true;

  @override
  bool get isSignedIn => _email != null;

  @override
  String? get currentEmail => _email;

  @override
  bool get isEmailVerified => _email != null && !unconfirmed.contains(_email);

  @override
  Map<String, dynamic> get userMetadata => metadata[_email] ?? const {};

  @override
  List<String> get signInProviders => _email == null ? const [] : _providers;

  @override
  Stream<AuthChangeEvent> get events => _events.stream;

  @override
  Future<String?> restoredUserEmail() async => _email;

  @override
  Future<SignUpResult> registerWithEmailAndPassword({
    required String email,
    required String password,
    Map<String, dynamic>? data,
  }) async {
    registerCalls++;
    final key = email.trim().toLowerCase();
    if (accounts.containsKey(key)) return const SignUpResult(hasSession: false, alreadyRegistered: true);
    accounts[key] = password;
    if (data != null) metadata[key] = data;
    if (confirmEmail) {
      unconfirmed.add(key);
      return const SignUpResult(hasSession: false);
    }
    _signIn(key, const ['email']);
    return const SignUpResult(hasSession: true);
  }

  @override
  Future<void> loginWithEmailAndPassword({required String email, required String password}) async {
    if (loginErrorCode != null) throw error(loginErrorCode!);
    final key = email.trim().toLowerCase();
    if (disabled.contains(key)) throw error('user-disabled');
    if (accounts[key] != password) throw error('invalid-credential');
    if (unconfirmed.contains(key)) throw error('email-not-confirmed');
    _signIn(key, const ['email']);
  }

  @override
  Future<void> signInWithGoogle() async {
    googleCalls++;
  }

  @override
  Future<void> logout() async {
    logoutCalls++;
    _email = null;
    _providers = const [];
    _events.add(AuthChangeEvent.signedOut);
  }

  @override
  Future<void> reauthenticateWithPassword(String currentPassword) async {
    final email = _email;
    if (email == null) throw error('no-current-user');
    if (accounts[email] != currentPassword) throw error('invalid-credential');
  }

  @override
  Future<void> updatePassword(String newPassword) async {
    if (updateErrorCode != null) throw error(updateErrorCode!);
    final email = _email;
    if (email == null) throw error('no-current-user');
    if (accounts[email] == newPassword) throw error('same-password');
    accounts[email] = newPassword;
    passwordUpdates.add(email);
  }

  @override
  Future<void> resendVerificationEmail(String email) async {
    resentTo.add(email);
  }

  @override
  Future<void> sendPasswordResetEmail({required String email}) async {
    if (resetErrorCode != null) throw error(resetErrorCode!);
    resetEmails.add(email);
  }

  @override
  Future<String?> getAccessToken({bool forceRefresh = false}) async {
    lastForceRefresh = forceRefresh;
    if (_email == null) return null;
    tokenCounter++;
    return 'supabase-token-$_email';
  }
}
