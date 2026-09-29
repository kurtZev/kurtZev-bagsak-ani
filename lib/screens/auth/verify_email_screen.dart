import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import 'login_screen.dart';
import 'post_auth_navigation.dart';
import '../../services/address_service.dart';
import '../../services/api_service.dart';
import '../../services/auth_provider.dart';
import '../../services/cart_service.dart';
import '../../theme/app_colors.dart';
import '../../widgets/app_snackbar.dart';
import '../../widgets/motion.dart';

enum EmailCodePurpose { registration, login }

/// Enter the 6-digit code the backend emailed, to prove the email belongs to
/// the user.
///
/// * [VerifyEmailScreen.registration] -- during sign-up, before the account
///   exists. Pops with the proof token for [AuthProvider.registerAccount],
///   or with null when the user wants to change the email.
/// * [VerifyEmailScreen.login] -- an existing account whose email is not
///   verified yet. Verifies it, then finishes the login with [password]
///   (kept only in memory, as on the login screen).
class VerifyEmailScreen extends StatefulWidget {
  const VerifyEmailScreen.registration({
    super.key,
    required this.email,
    this.initialCooldown = 60,
  })  : purpose = EmailCodePurpose.registration,
        password = null,
        codeSent = true;

  const VerifyEmailScreen.login({
    super.key,
    required this.email,
    required String this.password,
    this.codeSent = true,
    this.initialCooldown = 60,
  }) : purpose = EmailCodePurpose.login;

  final String email;
  final EmailCodePurpose purpose;
  final String? password;

  /// False when the backend could not email a code; the user is offered to
  /// send one.
  final bool codeSent;

  /// Seconds before another code may be requested.
  final int initialCooldown;

  static const int codeLength = 6;

  @override
  State<VerifyEmailScreen> createState() => _VerifyEmailScreenState();
}

class _VerifyEmailScreenState extends State<VerifyEmailScreen> {
  final TextEditingController _codeController = TextEditingController();
  final FocusNode _codeFocus = FocusNode();

  bool _verifying = false;
  bool _resending = false;

  /// Login purpose: the code was accepted; only the login is left to retry.
  bool _emailVerified = false;

  int _cooldown = 0;
  Timer? _cooldownTimer;
  String? _error;
  late String _status;

  bool get _isRegistration => widget.purpose == EmailCodePurpose.registration;

  @override
  void initState() {
    super.initState();
    if (widget.codeSent) {
      _status = 'We sent a 6-digit code to';
      _cooldown = widget.initialCooldown;
      _runCooldownTimer();
    } else {
      _status = 'We could not send a code just now. Tap "Resend code" to get one at';
    }
  }

  @override
  void dispose() {
    _cooldownTimer?.cancel();
    _codeController.dispose();
    _codeFocus.dispose();
    super.dispose();
  }

  void _showMessage(String message, {bool error = false}) {
    ScaffoldMessenger.of(context).showAppSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: error ? AppColors.error : AppColors.primaryGreen,
        duration: const Duration(seconds: 3),
      ),
    );
  }

  /// A message for the user; never includes server internals.
  String _messageFor(Object e) {
    if (e is NetworkException) {
      return 'Network error. Please check your connection and try again.';
    }
    if (e is ApiException) {
      final data = e.data;
      switch (e.errorCode) {
        case 'INVALID_CODE':
          final left = data is Map ? data['attempts_remaining'] : null;
          return left is int
              ? 'That code is not correct. $left ${left == 1 ? 'attempt' : 'attempts'} left.'
              : 'That code is not correct. Please check it and try again.';
        case 'CODE_EXPIRED':
          return 'This code has expired. Tap "Resend code" to get a new one.';
        case 'TOO_MANY_ATTEMPTS':
          return 'Too many incorrect attempts. Tap "Resend code" to get a new one.';
        case 'EMAIL_DELIVERY_FAILED':
          return 'We could not send the email right now. Please try again in a few minutes.';
        case 'EMAIL_ALREADY_REGISTERED':
          return 'This email is already registered. Please log in or use a different email.';
      }
      if (e.statusCode == 429) return 'Too many requests. Please try again later.';
      return e.message;
    }
    return 'Something went wrong. Please try again.';
  }

  Future<void> _verify() async {
    final code = _codeController.text.trim();
    if (_verifying || _resending) return;
    if (!_emailVerified && code.length != VerifyEmailScreen.codeLength) {
      setState(() => _error = 'Enter the 6-digit code from the email.');
      return;
    }

    FocusScope.of(context).unfocus();
    setState(() {
      _verifying = true;
      _error = null;
    });
    final auth = context.read<AuthProvider>();

    try {
      if (_isRegistration) {
        final token = await auth.verifyRegistrationCode(email: widget.email, code: code);
        if (!mounted) return;
        Navigator.pop(context, token);
        return;
      }

      if (!_emailVerified) {
        await auth.confirmLoginVerificationCode(email: widget.email, code: code);
        _emailVerified = true;
      }
      await auth.login(email: widget.email, password: widget.password!);
      if (!mounted) return;

      try {
        context.read<CartService>().fetchCart();
        addressService.fetchAddresses();
      } catch (_) {}

      _showMessage('Email verified. Welcome to BagsakAni!');
      openAccountHome(Navigator.of(context), auth);
    } catch (e) {
      if (!mounted) return;
      final code = e is ApiException ? e.errorCode : null;
      setState(() {
        if (_emailVerified) {
          // Verified, but the login itself failed (e.g. offline).
          _error = 'Your email is verified, but we could not log you in. ${_messageFor(e)}';
        } else {
          _error = _messageFor(e);
          if (code == 'CODE_EXPIRED' || code == 'TOO_MANY_ATTEMPTS') _codeController.clear();
        }
      });
    } finally {
      if (mounted) setState(() => _verifying = false);
    }
  }

  Future<void> _resend() async {
    if (_verifying || _resending || _cooldown > 0) return;
    setState(() {
      _resending = true;
      _error = null;
    });
    final auth = context.read<AuthProvider>();
    try {
      final cooldown = _isRegistration
          ? await auth.sendRegistrationCode(widget.email)
          : await auth.sendLoginVerificationCode(widget.email);
      if (!mounted) return;
      _codeController.clear();
      setState(() => _status = 'We sent a new 6-digit code to');
      _startCooldown(cooldown);
      _showMessage('A new code is on its way. Check your inbox and spam folder.');
      _codeFocus.requestFocus();
    } catch (e) {
      if (!mounted) return;
      final data = e is ApiException ? e.data : null;
      if (e is ApiException && e.errorCode == 'RESEND_COOLDOWN' && data is Map) {
        final wait = data['retry_after'];
        _startCooldown(wait is int ? wait : 60);
      }
      setState(() => _error = e is ApiException && e.errorCode == 'RESEND_COOLDOWN'
          ? 'Please wait before requesting another code.'
          : _messageFor(e));
    } finally {
      if (mounted) setState(() => _resending = false);
    }
  }

  void _startCooldown(int seconds) {
    setState(() => _cooldown = seconds < 0 ? 0 : seconds);
    _runCooldownTimer();
  }

  void _runCooldownTimer() {
    _cooldownTimer?.cancel();
    if (_cooldown <= 0) return;
    _cooldownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted || _cooldown <= 1) {
        timer.cancel();
        if (mounted) setState(() => _cooldown = 0);
        return;
      }
      setState(() => _cooldown--);
    });
  }

  void _leave() {
    if (_isRegistration) {
      // Back to the form to change the email; nothing was created.
      Navigator.pop(context);
      return;
    }
    Navigator.pushAndRemoveUntil(
      context,
      FadeScalePageRoute(builder: (_) => LoginScreen(initialEmail: widget.email)),
      (route) => false,
    );
  }

  @override
  Widget build(BuildContext context) {
    final busy = _verifying || _resending;

    return Scaffold(
      backgroundColor: AppColors.primaryBackground,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 48, 16, 24),
              children: [
                Center(
                  child: Container(
                    width: 96,
                    height: 96,
                    decoration: BoxDecoration(
                      color: AppColors.elevatedSurface,
                      shape: BoxShape.circle,
                    ),
                    child: Icon(Icons.mark_email_unread_outlined, size: 52, color: AppColors.primaryGreen),
                  ),
                ),
                const SizedBox(height: 20),
                Text(
                  'Verify your email',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 24,
                    fontWeight: FontWeight.w800,
                    color: AppColors.primaryGreen,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  _status,
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 16, height: 1.4, color: AppColors.primaryText),
                ),
                Text(
                  widget.email,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 16,
                    height: 1.4,
                    fontWeight: FontWeight.w700,
                    color: AppColors.primaryText,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  _isRegistration
                      ? 'Enter it below to continue creating your account. It expires in 10 minutes.'
                      : 'Enter it below to verify your email and log in. It expires in 10 minutes.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 14, height: 1.4, color: AppColors.primaryText),
                ),
                const SizedBox(height: 24),
                TextField(
                  key: const Key('verification_code_field'),
                  controller: _codeController,
                  focusNode: _codeFocus,
                  enabled: !busy && !_emailVerified,
                  autofocus: widget.codeSent,
                  keyboardType: TextInputType.number,
                  textInputAction: TextInputAction.done,
                  autofillHints: const [AutofillHints.oneTimeCode],
                  inputFormatters: [
                    FilteringTextInputFormatter.digitsOnly,
                    LengthLimitingTextInputFormatter(VerifyEmailScreen.codeLength),
                  ],
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 28,
                    letterSpacing: 12,
                    fontWeight: FontWeight.w700,
                    color: AppColors.primaryText,
                  ),
                  decoration: InputDecoration(
                    labelText: 'Verification code',
                    hintText: '••••••',
                    counterText: '',
                    errorText: _error,
                    errorMaxLines: 3,
                  ),
                  onChanged: (value) {
                    if (_error != null) setState(() => _error = null);
                    if (value.length == VerifyEmailScreen.codeLength) _verify();
                  },
                  onSubmitted: (_) => _verify(),
                ),
                const SizedBox(height: 24),
                SizedBox(
                  width: double.infinity,
                  child: PressScale(
                    child: ElevatedButton.icon(
                      onPressed: busy ? null : _verify,
                      icon: _verifying
                          ? SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.onPrimary),
                            )
                          : const Icon(Icons.verified_outlined),
                      label: Text(_emailVerified ? 'Log in' : 'Verify'),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed: busy || _cooldown > 0 || _emailVerified ? null : _resend,
                    icon: _resending
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.refresh_rounded, size: 22),
                    label: Text(_cooldown > 0 ? 'Resend code (${_cooldown}s)' : 'Resend code'),
                    style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                  ),
                ),
                const SizedBox(height: 8),
                TextButton(
                  onPressed: busy ? null : _leave,
                  child: Text(_isRegistration ? 'Change email' : 'Back to login'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
