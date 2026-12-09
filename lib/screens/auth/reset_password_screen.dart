import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../services/api_service.dart';
import '../../services/auth_provider.dart';
import '../../theme/app_colors.dart';
import '../../utils/password_rules.dart';
import '../../widgets/motion.dart';
import '../../widgets/password_requirements.dart';
import 'login_screen.dart';
import 'password_reset_common.dart';
import 'post_auth_navigation.dart';

import 'package:bagsak_ani/theme/app_tokens.dart';
import 'package:bagsak_ani/localization/l10n.dart';
/// "Set a new password", opened by the password reset link (which already
/// signed this device in to Supabase). The new password goes to Supabase
/// only; then the user continues into the app.
class ResetPasswordScreen extends StatefulWidget {
  const ResetPasswordScreen({super.key});

  static Route<void> route() => FadeScalePageRoute<void>(
        settings: const RouteSettings(name: setNewPasswordRouteName),
        builder: (_) => const ResetPasswordScreen(),
      );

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
  String? _error;

  late final String _email = context.read<AuthProvider>().securityStatus.email ?? '';

  @override
  void initState() {
    super.initState();
    // The button and the mismatch line follow every keystroke.
    _passwordController.addListener(_onChanged);
    _confirmController.addListener(_onChanged);
  }

  void _onChanged() => setState(() {});

  bool get _passwordValid => PasswordRules.isValid(_passwordController.text, email: _email);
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
      await context.read<AuthProvider>().setNewPassword(_passwordController.text);
      if (!mounted) return;
      _passwordController.clear();
      _confirmController.clear();
      setState(() => _done = true);
    } catch (e) {
      if (!mounted) return;
      // AuthProvider's own sentences (old password, too weak, session
      // ended) are already written for people; others get the general text.
      setState(() => _error = e is ApiException && e is! NetworkException && e.errorCode == null && e.message.isNotEmpty
          ? e.message
          : passwordResetErrorMessage(e));
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  /// Leaves without changing the password.
  void _leave() {
    context.read<AuthProvider>().cancelPasswordRecovery();
    _continue();
  }

  /// Into the app when signed in, otherwise to the login screen.
  void _continue() {
    final navigator = Navigator.of(context);
    final auth = context.read<AuthProvider>();
    if (auth.isLoggedIn || auth.profileRequired) {
      openAfterSignIn(navigator, auth);
    } else {
      navigator.pushAndRemoveUntil(
        FadeScalePageRoute(builder: (_) => LoginScreen(initialEmail: _email.isEmpty ? null : _email)),
        (route) => false,
      );
    }
  }

  InputDecoration _passwordDecoration(String label, bool obscured, VoidCallback toggle) {
    return InputDecoration(
      labelText: label,
      prefixIcon: Icon(Icons.lock_outline, color: AppColors.primaryGreen),
      suffixIcon: IconButton(
        tooltip: obscured ? l10n.showPassword : l10n.hidePassword,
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
          title: l10n.setANewPassword,
          message: l10n.setANewPasswordHint,
          email: _email.isEmpty ? null : maskEmail(_email),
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
                    l10n.newPassword,
                    _obscurePassword,
                    () => setState(() => _obscurePassword = !_obscurePassword),
                  ),
                  validator: (v) => PasswordRules.validate(v, email: _email),
                ),
                PasswordRequirements(password: _passwordController, email: _email),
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
                    l10n.confirmNewPassword,
                    _obscureConfirm,
                    () => setState(() => _obscureConfirm = !_obscureConfirm),
                  ).copyWith(
                    // Live, before any submit: the button stays off meanwhile.
                    errorText: _confirmController.text.isNotEmpty && !_confirmMatches
                        ? l10n.passwordsDoNotMatch2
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
        PressScale(
          child: PasswordResetButton(
            key: const Key('reset_password_button'),
            label: l10n.resetPassword,
            busy: _submitting,
            onPressed: _canSubmit ? _submit : null,
          ),
        ),
        const SizedBox(height: AppSpace.sm),
        TextButton(
          key: const Key('reset_back_to_login'),
          onPressed: _submitting ? null : _leave,
          child: Text(l10n.backToLogIn),
        ),
      ],
    );
  }

  Widget _buildSuccess() {
    return PopScope(
      // The link is spent: going back would only show a dead step.
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _continue();
      },
      child: PasswordResetScaffold(
        canGoBack: false,
        children: [
          const SizedBox(height: AppSpace.xl),
          PasswordResetHeader(
            icon: Icons.check_circle_outline_rounded,
            title: l10n.passwordUpdated,
            message: l10n.passwordUpdatedYouCanNowLog,
          ),
          const SizedBox(height: AppSpace.xl),
          PressScale(
            child: PasswordResetButton(
              key: const Key('back_to_login_button'),
              label: l10n.continueLabel,
              onPressed: _continue,
            ),
          ),
        ],
      ),
    );
  }
}
