import 'package:flutter/material.dart';

import '../../services/api_service.dart';
import '../../theme/app_colors.dart';
import '../../widgets/motion.dart';
import 'password_reset_common.dart';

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
  void dispose() {
    _passwordController.dispose();
    _confirmController.dispose();
    super.dispose();
  }

  String? _validateConfirm(String? value) {
    if (value == null || value.isEmpty) return 'Please confirm your new password.';
    if (value != _passwordController.text) return 'Passwords do not match.';
    return null;
  }

  Future<void> _submit() async {
    if (_submitting) return;
    setState(() => _error = null);
    if (!(_formKey.currentState?.validate() ?? false)) return;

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
          title: 'Create a new password',
          message: 'Choose a new password for',
          email: widget.email,
        ),
        const SizedBox(height: 8),
        Text(
          'At least 8 characters, with both letters and numbers.',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 14, height: 1.4, color: AppColors.secondaryText),
        ),
        const SizedBox(height: 24),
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
                  validator: validateNewPassword,
                ),
                const SizedBox(height: 16),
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
                  ),
                  validator: _validateConfirm,
                  onFieldSubmitted: (_) => _submit(),
                ),
              ],
            ),
          ),
        ),
        if (_error != null) PasswordResetError(_error!),
        const SizedBox(height: 24),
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
              onPressed: _submit,
            ),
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
          const SizedBox(height: 24),
          const PasswordResetHeader(
            icon: Icons.check_circle_outline_rounded,
            title: 'Password reset',
            message: 'Your password has been reset successfully.',
          ),
          const SizedBox(height: 8),
          Text(
            'For your security, you were signed out on all devices. Log in with your new password.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 14, height: 1.4, color: AppColors.secondaryText),
          ),
          const SizedBox(height: 28),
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
