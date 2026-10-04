import 'package:flutter/material.dart';

import '../../services/api_service.dart';
import '../../theme/app_colors.dart';
import '../../widgets/motion.dart';
import 'password_reset_common.dart';
import 'verify_reset_code_screen.dart';

import 'package:bagsak_ani/theme/app_tokens.dart';
/// Forgot password, step 1: the account's email. The backend emails a
/// 6-digit code when the email has an account and answers the same either
/// way; then [VerifyResetCodeScreen].
///
/// Open it with [ForgotPasswordScreen.route]: the flow pops back with the
/// email once the password was reset, so the login screen can prefill it.
class ForgotPasswordScreen extends StatefulWidget {
  const ForgotPasswordScreen({super.key, this.initialEmail});

  final String? initialEmail;

  static Route<String> route({String? initialEmail}) => FadeScalePageRoute<String>(
        settings: const RouteSettings(name: forgotPasswordRouteName),
        builder: (_) => ForgotPasswordScreen(initialEmail: initialEmail),
      );

  @override
  State<ForgotPasswordScreen> createState() => _ForgotPasswordScreenState();
}

class _ForgotPasswordScreenState extends State<ForgotPasswordScreen> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _emailController =
      TextEditingController(text: widget.initialEmail?.trim() ?? '');
  bool _sending = false;
  String? _error;

  @override
  void dispose() {
    _emailController.dispose();
    super.dispose();
  }

  Future<void> _sendCode() async {
    if (_sending) return;
    setState(() => _error = null);
    if (!(_formKey.currentState?.validate() ?? false)) return;

    FocusScope.of(context).unfocus();
    final email = _emailController.text.trim().toLowerCase();
    setState(() => _sending = true);
    try {
      final sent = await apiService.requestPasswordResetCode(email);
      if (!mounted) return;
      _openVerification(email, cooldown: _seconds(sent['resend_cooldown'], 60),
          expiresIn: _seconds(sent['expires_in'], 600));
    } catch (e) {
      if (!mounted) return;
      // A code was already sent moments ago: it is still valid, go enter it.
      final wait = resendRetryAfter(e);
      if (wait != null) {
        _openVerification(email, cooldown: wait, expiresIn: null);
        return;
      }
      setState(() => _error = passwordResetErrorMessage(e));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  static int _seconds(Object? value, int fallback) =>
      value is num ? value.toInt() : int.tryParse('$value') ?? fallback;

  void _openVerification(String email, {required int cooldown, required int? expiresIn}) {
    Navigator.of(context).push(FadeScalePageRoute<void>(
      builder: (_) => VerifyResetCodeScreen(
        email: email,
        initialCooldown: cooldown,
        expiresInSeconds: expiresIn,
      ),
    ));
  }

  @override
  Widget build(BuildContext context) {
    return PasswordResetScaffold(
      children: [
        const PasswordResetHeader(
          icon: Icons.lock_reset_rounded,
          title: 'Forgot password?',
          message: 'Enter the email of your BagsakAni account. We will send you a 6-digit code to reset your password.',
        ),
        const SizedBox(height: AppSpace.xl),
        Form(
          key: _formKey,
          child: TextFormField(
            key: const Key('forgot_password_email'),
            controller: _emailController,
            keyboardType: TextInputType.emailAddress,
            autofillHints: const [AutofillHints.email],
            textInputAction: TextInputAction.send,
            enabled: !_sending,
            style: TextStyle(color: AppColors.primaryText),
            decoration: InputDecoration(
              labelText: 'Email',
              prefixIcon: Icon(Icons.email_outlined, color: AppColors.primaryGreen),
            ),
            validator: validateResetEmail,
            onFieldSubmitted: (_) => _sendCode(),
          ),
        ),
        if (_error != null) PasswordResetError(_error!),
        const SizedBox(height: AppSpace.xl),
        PressScale(
          child: PasswordResetButton(
            key: const Key('send_reset_code_button'),
            label: 'Send Code',
            busy: _sending,
            onPressed: _sendCode,
          ),
        ),
        const SizedBox(height: AppSpace.sm),
        TextButton(
          onPressed: _sending ? null : () => Navigator.of(context).pop(),
          child: const Text('Back to login'),
        ),
      ],
    );
  }
}
