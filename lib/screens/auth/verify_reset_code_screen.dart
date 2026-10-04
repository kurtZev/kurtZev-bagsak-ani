import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../services/api_service.dart';
import '../../theme/app_colors.dart';
import '../../widgets/app_snackbar.dart';
import '../../widgets/motion.dart';
import 'password_reset_common.dart';
import 'reset_password_screen.dart';

import 'package:bagsak_ani/theme/app_tokens.dart';
/// Forgot password, step 2: the 6-digit code from the email. The backend
/// checks it (right, not expired, for this email, unused, not over-guessed)
/// and answers with a one-time reset token for [ResetPasswordScreen].
class VerifyResetCodeScreen extends StatefulWidget {
  const VerifyResetCodeScreen({
    super.key,
    required this.email,
    this.initialCooldown = 60,
    this.expiresInSeconds = 600,
  });

  final String email;

  /// Seconds before another code may be requested.
  final int initialCooldown;

  /// How long the emailed code lasts; null when unknown (an earlier code).
  final int? expiresInSeconds;

  @override
  State<VerifyResetCodeScreen> createState() => _VerifyResetCodeScreenState();
}

class _VerifyResetCodeScreenState extends State<VerifyResetCodeScreen> {
  static const int _codeLength = 6;

  final TextEditingController _codeController = TextEditingController();
  bool _verifying = false;
  bool _resending = false;
  String? _error;
  int _cooldown = 0;
  Timer? _cooldownTimer;
  late int? _expiresIn = widget.expiresInSeconds;

  @override
  void initState() {
    super.initState();
    _codeController.addListener(() => setState(() {}));
    _startCooldown(widget.initialCooldown);
  }

  @override
  void dispose() {
    _cooldownTimer?.cancel();
    _codeController.dispose();
    super.dispose();
  }

  bool get _busy => _verifying || _resending;
  bool get _codeComplete => _codeController.text.length == _codeLength;

  void _startCooldown(int seconds) {
    _cooldownTimer?.cancel();
    setState(() => _cooldown = seconds < 0 ? 0 : seconds);
    if (_cooldown == 0) return;
    _cooldownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted || _cooldown <= 1) {
        timer.cancel();
        if (mounted) setState(() => _cooldown = 0);
        return;
      }
      setState(() => _cooldown--);
    });
  }

  Future<void> _verify() async {
    if (_busy || !_codeComplete) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _verifying = true;
      _error = null;
    });
    try {
      final resetToken = await apiService.verifyPasswordResetCode(
        email: widget.email,
        code: _codeController.text,
      );
      if (!mounted) return;
      await Navigator.of(context).push(FadeScalePageRoute<void>(
        builder: (_) => ResetPasswordScreen(email: widget.email, resetToken: resetToken),
      ));
      // Back here only if the user left step 3: that code is spent.
      if (mounted) _codeController.clear();
    } catch (e) {
      if (!mounted) return;
      final code = e is ApiException ? e.errorCode : null;
      setState(() {
        _error = passwordResetErrorMessage(e);
        // These codes cannot be used again: make room for the new one.
        if (code == 'CODE_EXPIRED' || code == 'TOO_MANY_ATTEMPTS') _codeController.clear();
      });
    } finally {
      if (mounted) setState(() => _verifying = false);
    }
  }

  Future<void> _resend() async {
    if (_busy || _cooldown > 0) return;
    setState(() {
      _resending = true;
      _error = null;
    });
    try {
      final sent = await apiService.requestPasswordResetCode(widget.email);
      if (!mounted) return;
      _codeController.clear();
      final cooldown = sent['resend_cooldown'];
      final expires = sent['expires_in'];
      setState(() => _expiresIn = expires is num ? expires.toInt() : _expiresIn);
      _startCooldown(cooldown is num ? cooldown.toInt() : widget.initialCooldown);
      ScaffoldMessenger.of(context).showAppSnackBar(
        SnackBar(
          content: const Text('A new code is on its way. Check your inbox and spam folder.'),
          backgroundColor: AppColors.primaryGreen,
          duration: const Duration(seconds: 3),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      final wait = resendRetryAfter(e);
      if (wait != null) _startCooldown(wait);
      setState(() => _error = passwordResetErrorMessage(e));
    } finally {
      if (mounted) setState(() => _resending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final expiresIn = _expiresIn;
    final minutes = expiresIn == null ? null : (expiresIn / 60).ceil();

    return PasswordResetScaffold(
      children: [
        PasswordResetHeader(
          icon: Icons.mark_email_read_outlined,
          title: 'Enter the code',
          message: neutralResetSentMessage,
          email: widget.email,
        ),
        const SizedBox(height: AppSpace.sm),
        Text(
          minutes == null
              ? 'Check your spam folder if you don\'t see it.'
              : 'The code expires in $minutes minutes. Check your spam folder if you don\'t see it.',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: AppTextSize.body, height: 1.4, color: AppColors.secondaryText),
        ),
        const SizedBox(height: AppSpace.xl),
        TextField(
          key: const Key('reset_code_field'),
          controller: _codeController,
          enabled: !_verifying,
          autofocus: true,
          keyboardType: TextInputType.number,
          textAlign: TextAlign.center,
          autofillHints: const [AutofillHints.oneTimeCode],
          maxLength: _codeLength,
          inputFormatters: [
            FilteringTextInputFormatter.digitsOnly,
            LengthLimitingTextInputFormatter(_codeLength),
          ],
          style: TextStyle(
            fontSize: AppTextSize.display,
            fontWeight: FontWeight.w700,
            letterSpacing: 12,
            color: AppColors.primaryText,
          ),
          decoration: const InputDecoration(
            hintText: '······',
            counterText: '',
            labelText: '6-digit code',
            floatingLabelAlignment: FloatingLabelAlignment.center,
          ),
          onSubmitted: (_) => _verify(),
        ),
        if (_error != null) PasswordResetError(_error!),
        const SizedBox(height: AppSpace.xl),
        PressScale(
          child: PasswordResetButton(
            key: const Key('verify_reset_code_button'),
            label: 'Verify Code',
            busy: _verifying,
            onPressed: _codeComplete ? _verify : null,
          ),
        ),
        const SizedBox(height: AppSpace.md),
        OutlinedButton.icon(
          key: const Key('resend_reset_code_button'),
          onPressed: _busy || _cooldown > 0 ? null : _resend,
          icon: _resending
              ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
              : const Icon(Icons.refresh_rounded, size: 22),
          label: Text(_cooldown > 0 ? 'Resend Code (${_cooldown}s)' : 'Resend Code'),
          style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(52)),
        ),
        const SizedBox(height: AppSpace.sm),
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(),
          child: const Text('Use a different email'),
        ),
      ],
    );
  }
}
