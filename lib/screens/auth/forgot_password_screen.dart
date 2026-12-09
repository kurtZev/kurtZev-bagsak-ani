import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../services/auth_provider.dart';
import '../../theme/app_colors.dart';
import '../../widgets/motion.dart';
import 'password_reset_common.dart';

import 'package:bagsak_ani/theme/app_tokens.dart';
import 'package:bagsak_ani/localization/l10n.dart';

/// Forgot password: the account's email. Supabase emails a link (the same
/// answer whether or not the email has an account); opening it on this
/// phone signs in and opens "set a new password" (ResetPasswordScreen).
///
/// Open it with [ForgotPasswordScreen.route]. It pops back with nothing:
/// the reset itself finishes from the link.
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
  static const int _cooldownSeconds = 60;

  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _emailController =
      TextEditingController(text: widget.initialEmail?.trim() ?? '');
  bool _sending = false;
  bool _sent = false;
  int _cooldown = 0;
  Timer? _timer;
  String? _error;

  @override
  void dispose() {
    _timer?.cancel();
    _emailController.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    if (_sending || _cooldown > 0) return;
    setState(() => _error = null);
    if (!(_formKey.currentState?.validate() ?? false)) return;

    FocusScope.of(context).unfocus();
    final email = _emailController.text.trim().toLowerCase();
    setState(() => _sending = true);
    try {
      await context.read<AuthProvider>().sendPasswordResetEmail(email);
      if (!mounted) return;
      setState(() => _sent = true);
      _startCooldown();
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = passwordResetErrorMessage(e));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  void _startCooldown() {
    _timer?.cancel();
    setState(() => _cooldown = _cooldownSeconds);
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted || _cooldown <= 1) {
        timer.cancel();
        if (mounted) setState(() => _cooldown = 0);
        return;
      }
      setState(() => _cooldown--);
    });
  }

  @override
  Widget build(BuildContext context) {
    final sendLabel = _sent ? l10n.sendTheLinkAgain : l10n.sendResetLink;
    return PasswordResetScaffold(
      children: [
        PasswordResetHeader(
          icon: _sent ? Icons.mark_email_read_outlined : Icons.lock_reset_rounded,
          title: _sent ? l10n.checkYourEmail : l10n.forgotPassword,
          message: _sent ? l10n.resetLinkSentMessage : l10n.enterTheEmailOfYourBagsakani,
          email: _sent ? maskEmail(_emailController.text.trim().toLowerCase()) : null,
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
              labelText: l10n.email,
              prefixIcon: Icon(Icons.email_outlined, color: AppColors.primaryGreen),
            ),
            validator: validateResetEmail,
            onFieldSubmitted: (_) => _send(),
          ),
        ),
        if (_error != null) PasswordResetError(_error!),
        const SizedBox(height: AppSpace.xl),
        PressScale(
          child: PasswordResetButton(
            key: const Key('send_reset_code_button'),
            label: _cooldown > 0 ? '$sendLabel ($_cooldown)' : sendLabel,
            busy: _sending,
            onPressed: _cooldown > 0 ? null : _send,
          ),
        ),
        const SizedBox(height: AppSpace.sm),
        TextButton(
          onPressed: _sending ? null : () => Navigator.of(context).pop(),
          child: Text(l10n.backToLogin),
        ),
      ],
    );
  }
}
