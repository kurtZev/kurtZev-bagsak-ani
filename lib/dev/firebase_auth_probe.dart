// TEMPORARY DEVELOPMENT-ONLY FIREBASE AUTH PROBE -- NOT PART OF THE APP.
//
// Delete this file (and lib/dev/) when the check is done. Nothing in the app
// imports it: it has its own main(), so it is only ever built when it is
// named as the entrypoint:
//
//   flutter run -t lib/dev/firebase_auth_probe.dart -d chrome
//
// It exercises ONLY lib/services/firebase_auth_service.dart. It never touches
// ApiService, AuthProvider, the Django backend, the database, or Firebase
// Cloud Messaging.
//
// Credentials are never stored here: a throwaway address and a random
// password are generated at run time, and the account is deleted again in the
// cleanup step, so the Firebase project is left as it was found.
import 'dart:math';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';

import '../firebase_options.dart';
import '../services/firebase_auth_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
  runApp(const _ProbeApp());
}

/// One checked step of the probe.
class ProbeStep {
  final String name;
  final bool passed;
  final String detail;

  const ProbeStep(this.name, {required this.passed, required this.detail});
}

class _ProbeApp extends StatelessWidget {
  const _ProbeApp();

  @override
  Widget build(BuildContext context) {
    return const MaterialApp(
      debugShowCheckedModeBanner: false,
      home: _ProbeScreen(),
    );
  }
}

class _ProbeScreen extends StatefulWidget {
  const _ProbeScreen();

  @override
  State<_ProbeScreen> createState() => _ProbeScreenState();
}

class _ProbeScreenState extends State<_ProbeScreen> {
  final FirebaseAuthService _service = FirebaseAuthService();
  final List<ProbeStep> _steps = [];
  bool _running = true;
  String _account = '';

  @override
  void initState() {
    super.initState();
    _run();
  }

  void _record(String name, {required bool passed, required String detail}) {
    debugPrint('PROBE|${passed ? 'PASS' : 'FAIL'}|$name|$detail');
    if (mounted) {
      setState(() => _steps.add(ProbeStep(name, passed: passed, detail: detail)));
    }
  }

  /// Runs [body] and records pass/fail with the Firebase code on failure.
  Future<T?> _step<T>(String name, Future<T> Function() body,
      {String Function(T value)? describe}) async {
    try {
      final value = await body();
      _record(name,
          passed: true, detail: describe != null ? describe(value) : 'ok');
      return value;
    } on FirebaseAuthServiceException catch (e) {
      _record(name,
          passed: false,
          detail: 'FirebaseAuthException code=${e.code} :: ${e.message}');
    } catch (e) {
      _record(name, passed: false, detail: '${e.runtimeType}: $e');
    }
    return null;
  }

  Future<void> _run() async {
    // A throwaway account, generated now -- never written to source.
    final stamp = DateTime.now().millisecondsSinceEpoch;
    final random = Random.secure();
    final suffix =
        List.generate(6, (_) => random.nextInt(36).toRadixString(36)).join();
    final email = 'bagsakani.authprobe.$stamp.$suffix@example.com';
    // 0x3fffffff, not 1 << 32: on the web an int is a JS double and
    // 1 << 32 wraps to 0, which Random.nextInt rejects.
    final password =
        'Pb!${random.nextInt(0x3fffffff).toRadixString(36)}Aa9${random.nextInt(0x3fffffff).toRadixString(36)}';
    setState(() => _account = email);
    debugPrint('PROBE|INFO|account|$email');

    // 1. Registration
    final registered = await _step<User>(
      '1. register (email/password)',
      () =>
          _service.registerWithEmailAndPassword(email: email, password: password),
      describe: (user) => 'uid=${user.uid} emailVerified=${user.emailVerified}',
    );

    // 2. currentUser right after registration
    _record('2. currentUser after register',
        passed: registered != null && _service.currentUser?.uid == registered.uid,
        detail:
            'currentUser=${_service.currentUser?.email ?? 'null'} isSignedIn=${_service.isSignedIn}');

    // 3. ID token
    await _step<String?>(
      '3. getIdToken',
      () => _service.getIdToken(forceRefresh: true),
      describe: (token) => token == null
          ? 'null token'
          : 'JWT received, ${token.length} chars, segments=${token.split('.').length}',
    );

    // 4. Email verification request
    await _step<void>(
      '4. sendEmailVerification',
      () => _service.sendEmailVerification(),
      describe: (_) => 'verification email requested',
    );

    // 5. Logout
    await _step<void>('5. logout', () => _service.logout(),
        describe: (_) => 'signed out');
    _record('5b. currentUser after logout',
        passed: _service.currentUser == null,
        detail:
            'currentUser=${_service.currentUser?.email ?? 'null'} isSignedIn=${_service.isSignedIn}');

    // 6. Login with the same credentials
    final loggedIn = await _step<User>(
      '6. login (email/password)',
      () => _service.loginWithEmailAndPassword(email: email, password: password),
      describe: (user) => 'uid=${user.uid}',
    );
    _record('6b. currentUser after login',
        passed: loggedIn != null && _service.currentUser?.uid == loggedIn.uid,
        detail: 'currentUser=${_service.currentUser?.email ?? 'null'}');

    // 7. Password reset request
    await _step<void>(
      '7. sendPasswordResetEmail',
      () => _service.sendPasswordResetEmail(email: email),
      describe: (_) => 'reset email requested',
    );

    // Cleanup: remove the throwaway account so the project is left as found.
    try {
      final user = FirebaseAuth.instance.currentUser;
      if (user == null) {
        _record('8. cleanup (delete probe account)',
            passed: false,
            detail: 'no signed-in user to delete -- delete the account by hand');
      } else {
        await user.delete();
        _record('8. cleanup (delete probe account)',
            passed: true, detail: 'probe account deleted from Firebase');
      }
    } catch (e) {
      _record('8. cleanup (delete probe account)',
          passed: false, detail: 'could not delete the probe account: $e');
    }

    if (mounted) setState(() => _running = false);
    debugPrint('PROBE|DONE');
  }

  @override
  Widget build(BuildContext context) {
    final passed = _steps.where((s) => s.passed).length;
    return Scaffold(
      appBar: AppBar(title: const Text('Firebase Auth Probe (dev only)')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          SelectableText('account: $_account'),
          SelectableText(_running
              ? 'STATUS: running'
              : 'STATUS: done $passed/${_steps.length} passed'),
          const Divider(),
          for (final step in _steps)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: SelectableText(
                '${step.passed ? 'PASS' : 'FAIL'}  ${step.name}\n      ${step.detail}',
                style: TextStyle(
                  fontFamily: 'monospace',
                  color: step.passed
                      ? const Color(0xFF1B5E20)
                      : const Color(0xFFC62828),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
