import 'package:flutter/material.dart';

import '../../services/api_service.dart';
import '../../theme/app_colors.dart';
import '../../utils/password_rules.dart';
import '../../widgets/motion.dart';
import '../../widgets/password_requirements.dart';
import 'password_reset_common.dart';

import 'package:bagsak_ani/theme/app_tokens.dart';
/// Forgot password, step 3: the new password, sent with the one-time
/// [resetToken] from the verified code. On success every device is signed
/// out and the user goes back to the login screen to log in with it -- no
/// automatic login.
class ResetPasswordScreen extends StatefulWidget {
  const ResetPasswordScreen({super.key, required this.email, required this.resetToken});

  final String email;
  final String resetToken;

  @override
  State<ResetPasswordScreen> createState() => _ResetPasswordScreenState();
}

class _ResetPasswordScreenState extends State<ResetPasswordScreen> {
  final _formKey = GlobalKey<FormState>();
  final _passwordController = TextEditingController();
  final _confirmController = TextEditingController();
  bool _obscurePassword = true;
  bool _obscureConfirm = true;
  bool _submitting = false;
  bool _done = false;
  bool _resetExpired = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    // The button and the mismatch line follow every keystroke.
    _passwordController.addListener(_onChanged);
    _confirmController.addListener(_onChanged);
  }

  void _onChanged() => setState(() {});

  bool get _passwordValid => PasswordRules.isValid(_passwordController.text, email: widget.email);
  bool get _confirmMatches =>
      _confirmController.text.isNotEmpty && _confirmController.text == _passwordController.text;
  bool get _canSubmit => _passwordValid && _confirmMatches && !_submitting;

  @override
  void dispose() {
    _passwordController.dispose();
    _confirmController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_submitting) return;
    setState(() => _error = null);
    // Everything again, right before it goes out.
    if (!(_formKey.currentState?.validate() ?? false) || !_passwordValid || !_confirmMatches) return;

    FocusScope.of(context).unfocus();
    setState(() => _submitting = true);
    try {
      await apiService.confirmPasswordReset(
        email: widget.email,
        resetToken: widget.resetToken,
        newPassword: _passwordController.text,
        newPasswordConfirm: _confirmController.text,
      );
      if (!mounted) return;
      _passwordController.clear();
      _confirmController.clear();
      setState(() => _done = true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = passwordResetErrorMessage(e);
        _resetExpired = e is ApiException && e.errorCode == 'RESET_SESSION_EXPIRED';
      });
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  /// Leaves without a reset: no email comes back, so the login screen does
  /// not announce a new password.
  void _backToLogin() {
    final navigator = Navigator.of(context);
    if (popToForgotPassword(navigator)) navigator.pop();
  }

  InputDecoration _passwordDecoration(String label, bool obscured, VoidCallback toggle) {
    return InputDecoration(
      labelText: label,
      prefixIcon: Icon(Icons.lock_outline, color: AppColors.primaryGreen),
      suffixIcon: IconButton(
        tooltip: obscured ? 'Show password' : 'Hide password',
        icon: Icon(
          obscured ? Icons.visibility_off_outlined : Icons.visibility_outlined,
          color: AppColors.primaryGreen,
        ),
        onPressed: toggle,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_done) return _buildSuccess();

    return PasswordResetScaffold(
      children: [
        PasswordResetHeader(
          icon: Icons.password_rounded,
          title: 'Reset your password',
          message: 'Choose a new password for',
          email: maskEmail(widget.email),
        ),
        const SizedBox(height: AppSpace.xl),
        Form(
          key: _formKey,
          child: AutofillGroup(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextFormField(
                  key: const Key('new_password_field'),
                  controller: _passwordController,
                  obscureText: _obscurePassword,
                  enabled: !_submitting,
                  autofillHints: const [AutofillHints.newPassword],
                  textInputAction: TextInputAction.next,
                  style: TextStyle(color: AppColors.primaryText),
                  decoration: _passwordDecoration(
                    'New Password',
                    _obscurePassword,
                    () => setState(() => _obscurePassword = !_obscurePassword),
                  ),
                  validator: (v) => PasswordRules.validate(v, email: widget.email),
                ),
                PasswordRequirements(password: _passwordController, email: widget.email),
                const SizedBox(height: AppSpace.lg),
                TextFormField(
                  key: const Key('confirm_new_password_field'),
                  controller: _confirmController,
                  obscureText: _obscureConfirm,
                  enabled: !_submitting,
                  autofillHints: const [AutofillHints.newPassword],
                  textInputAction: TextInputAction.done,
                  style: TextStyle(color: AppColors.primaryText),
                  decoration: _passwordDecoration(
                    'Confirm New Password',
                    _obscureConfirm,
                    () => setState(() => _obscureConfirm = !_obscureConfirm),
                  ).copyWith(
                    // Live, before any submit: the button stays off meanwhile.
                    errorText: _confirmController.text.isNotEmpty && !_confirmMatches
                        ? 'Passwords do not match'
                        : null,
                  ),
                  validator: (v) => PasswordRules.validateConfirmation(v, _passwordController.text),
                  onFieldSubmitted: (_) => _submit(),
                ),
              ],
            ),
          ),
        ),
        if (_error != null) PasswordResetError(_error!),
        const SizedBox(height: AppSpace.xl),
        if (_resetExpired)
          PasswordResetButton(
            key: const Key('restart_reset_button'),
            label: 'Request a new code',
            onPressed: () => popToForgotPassword(Navigator.of(context)),
          )
        else
          PressScale(
            child: PasswordResetButton(
              key: const Key('reset_password_button'),
              label: 'Reset Password',
              busy: _submitting,
              onPressed: _canSubmit ? _submit : null,
            ),
          ),
        const SizedBox(height: AppSpace.sm),
        TextButton(
          key: const Key('reset_back_to_login'),
          onPressed: _submitting ? null : _backToLogin,
          child: const Text('Back to Log in'),
        ),
      ],
    );
  }

  Widget _buildSuccess() {
    return PopScope(
      // The code is spent: going back would only show a dead step.
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) finishPasswordReset(Navigator.of(context), widget.email);
      },
      child: PasswordResetScaffold(
        canGoBack: false,
        children: [
          const SizedBox(height: AppSpace.xl),
          const PasswordResetHeader(
            icon: Icons.check_circle_outline_rounded,
            title: 'Password updated',
            message: 'Password updated. You can now log in with your new password.',
          ),
          const SizedBox(height: AppSpace.sm),
          Text(
            'For your security, you were signed out on all devices. Log in with your new password.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: AppTextSize.body, height: 1.4, color: AppColors.secondaryText),
          ),
          const SizedBox(height: AppSpace.xl),
          PressScale(
            child: PasswordResetButton(
              key: const Key('back_to_login_button'),
              label: 'Back to Login',
              onPressed: () => finishPasswordReset(Navigator.of(context), widget.email),
            ),
          ),
        ],
      ),
    );
  }
}
