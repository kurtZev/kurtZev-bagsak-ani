import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../auth/forgot_password_screen.dart';
import '../auth/login_screen.dart';
import '../auth/logout_confirmation_screen.dart';
import '../../services/api_service.dart';
import '../../services/auth_provider.dart';
import '../../theme/app_colors.dart';
import '../../utils/password_rules.dart';
import '../../widgets/password_requirements.dart';
import '../../widgets/app_snackbar.dart';

import 'package:bagsak_ani/theme/app_tokens.dart';
/// Settings -> Security. Firebase owns the password, password reset and
/// email verification; this screen only calls [AuthProvider], which keeps
/// that logic in one place. Only controls that work for the signed-in
/// account are shown.
///
/// Not offered (see the project notes): signing out of all devices (Django
/// session tokens cannot be revoked yet) and deleting the account (needs a
/// data-retention decision for orders, reviews, chats and payments).
class SecurityScreen extends StatefulWidget {
  const SecurityScreen({super.key});

  @override
  State<SecurityScreen> createState() => _SecurityScreenState();
}

class _SecurityScreenState extends State<SecurityScreen> {
  bool _refreshing = false;
  bool _sendingVerification = false;

  @override
  void initState() {
    super.initState();
    // Show Firebase's real verification state, not a cached one.
    WidgetsBinding.instance.addPostFrameCallback((_) => _refresh(quiet: true));
  }

  bool get _busy => _refreshing || _sendingVerification;

  void _toast(String message, {bool error = false}) {
    ScaffoldMessenger.of(context).showAppSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: error ? AppColors.error : AppColors.primaryGreen,
      ),
    );
  }

  static String messageFor(Object e) {
    if (e is NetworkException) return 'Unable to connect. Please check your internet and try again.';
    if (e is ApiException) {
      if (e.statusCode == 429) return 'Too many attempts. Please wait a few minutes and try again.';
      return e.message;
    }
    return 'Something went wrong. Please try again.';
  }

  Future<void> _refresh({bool quiet = false}) async {
    if (_busy) return;
    setState(() => _refreshing = true);
    try {
      final status = await context.read<AuthProvider>().refreshSecurityStatus();
      if (!mounted || quiet) return;
      _toast(status.emailVerified ? 'Your email is verified.' : 'Your email is not verified yet.');
    } catch (e) {
      if (mounted && !quiet) _toast(messageFor(e), error: true);
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  Future<void> _resendVerification() async {
    if (_busy) return;
    setState(() => _sendingVerification = true);
    try {
      await context.read<AuthProvider>().resendVerificationEmail();
      if (mounted) _toast('Verification email sent. Check your inbox and spam folder.');
    } catch (e) {
      if (mounted) _toast(messageFor(e), error: true);
    } finally {
      if (mounted) setState(() => _sendingVerification = false);
    }
  }

  /// The same in-app code flow as "Forgot password?" on the login screen.
  /// A completed reset signs out every device, this one included, so it ends
  /// on the login screen with the email filled in.
  Future<void> _resetPassword(String email) async {
    if (_busy) return;
    final navigator = Navigator.of(context);
    final auth = context.read<AuthProvider>();
    final resetEmail = await navigator.push<String>(ForgotPasswordScreen.route(initialEmail: email));
    if (resetEmail == null || !mounted) return;
    await auth.logout();
    navigator.pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => LoginScreen(initialEmail: resetEmail)),
      (_) => false,
    );
  }

  Future<void> _changePassword() async {
    if (_busy) return;
    final changed = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const ChangePasswordDialog(),
    );
    if (changed == true && mounted) _toast('Your password has been changed successfully.');
  }

  void _signOut() {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const LogoutConfirmationScreen()),
    );
  }

  @override
  Widget build(BuildContext context) {
    final status = context.watch<AuthProvider>().securityStatus;

    return Scaffold(
      backgroundColor: AppColors.primaryBackground,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 600),
            child: Column(
              children: [
                // HEADER
                Container(
                  color: AppColors.surface,
                  padding: const EdgeInsets.fromLTRB(AppSpace.xs, AppSpace.sm, AppSpace.lg, AppSpace.sm),
                  child: Row(
                    children: [
                      IconButton(
                        onPressed: () => Navigator.maybePop(context),
                        icon: Icon(Icons.arrow_back_rounded, color: AppColors.primaryGreen, size: 26),
                        tooltip: 'Back',
                      ),
                      const SizedBox(width: AppSpace.xxs),
                      Expanded(
                        child: Text(
                          'Security',
                          style: context.text.titleLarge!.copyWith(color: AppColors.primaryGreen),
                        ),
                      ),
                      if (status.firebaseSession)
                        IconButton(
                          key: const Key('security_refresh'),
                          onPressed: _busy ? null : _refresh,
                          icon: _refreshing
                              ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                              : Icon(Icons.refresh_rounded, color: AppColors.primaryGreen),
                          tooltip: 'Refresh status',
                        ),
                    ],
                  ),
                ),

                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.lg, AppSpace.lg, AppSpace.xl),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _sectionTitle('Security status'),
                        _statusRow(Icons.alternate_email, 'Email', status.email ?? 'Not available'),
                        _statusRow(
                          status.emailVerified ? Icons.verified_outlined : Icons.error_outline,
                          'Email verification',
                          status.emailVerified ? 'Verified' : 'Not verified',
                          highlight: !status.emailVerified,
                        ),
                        _statusRow(
                          Icons.password_rounded,
                          'Password',
                          status.passwordSignIn ? 'Available' : 'Not applicable',
                        ),
                        _statusRow(
                          Icons.login_rounded,
                          'Sign-in method',
                          status.passwordSignIn ? 'Email & Password' : 'BagsakAni account',
                        ),

                        if (!status.firebaseSession) ...[
                          const SizedBox(height: AppSpace.md),
                          _note(
                            'To change your password or manage email verification here, '
                            'log out and log in again with your email and password.',
                          ),
                        ],

                        if (status.firebaseSession && !status.emailVerified) ...[
                          const SizedBox(height: AppSpace.xl),
                          _sectionTitle('Email verification'),
                          _note('Please verify your email before continuing. '
                              'Open the link we email you, then tap "Check verification".'),
                          const SizedBox(height: AppSpace.sm),
                          _actionItem(
                            key: const Key('security_resend_verification'),
                            icon: Icons.mark_email_unread_outlined,
                            title: 'Resend verification email',
                            busy: _sendingVerification,
                            onTap: _resendVerification,
                          ),
                          _actionItem(
                            key: const Key('security_check_verification'),
                            icon: Icons.verified_outlined,
                            title: 'Check verification',
                            busy: _refreshing,
                            onTap: _refresh,
                          ),
                        ],

                        if (status.passwordSignIn) ...[
                          const SizedBox(height: AppSpace.xl),
                          _sectionTitle('Password'),
                          _actionItem(
                            key: const Key('security_change_password'),
                            icon: Icons.lock_outline,
                            title: 'Change password',
                            onTap: _changePassword,
                          ),
                          _actionItem(
                            key: const Key('security_reset_password'),
                            icon: Icons.lock_reset_rounded,
                            title: 'Reset password by email',
                            onTap: () => _resetPassword(status.email!),
                          ),
                        ],

                        const SizedBox(height: AppSpace.xl),
                        _sectionTitle('Session'),
                        _actionItem(
                          key: const Key('security_sign_out'),
                          icon: Icons.logout,
                          title: 'Sign out',
                          onTap: _signOut,
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _sectionTitle(String title) {
    return Padding(
      padding: const EdgeInsets.only(left: AppSpace.xs, bottom: AppSpace.sm),
      child: Text(
        title,
        style: TextStyle(color: AppColors.secondaryText, fontSize: AppTextSize.body, fontWeight: FontWeight.w700),
      ),
    );
  }

  Widget _note(String text) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSpace.xs),
      child: Text(text, style: TextStyle(color: AppColors.secondaryText, fontSize: AppTextSize.body, height: 1.4)),
    );
  }

  Widget _statusRow(IconData icon, String label, String value, {bool highlight = false}) {
    return Container(
      color: AppColors.surface,
      child: Container(
        constraints: const BoxConstraints(minHeight: 56),
        padding: const EdgeInsets.symmetric(horizontal: AppSpace.md, vertical: AppSpace.sm),
        decoration: BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.border))),
        child: Row(
          children: [
            Icon(icon, color: highlight ? AppColors.error : AppColors.primaryGreen, size: 24),
            const SizedBox(width: AppSpace.lg),
            Expanded(
              child: Text(
                label,
                style: TextStyle(color: AppColors.primaryText, fontSize: AppTextSize.bodyLarge, fontWeight: FontWeight.w500),
              ),
            ),
            const SizedBox(width: AppSpace.sm),
            Flexible(
              child: Text(
                value,
                textAlign: TextAlign.end,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: highlight ? AppColors.error : AppColors.secondaryText,
                  fontSize: AppTextSize.body,
                  fontWeight: highlight ? FontWeight.w700 : FontWeight.w500,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _actionItem({
    required Key key,
    required IconData icon,
    required String title,
    required VoidCallback onTap,
    bool busy = false,
  }) {
    return Material(
      key: key,
      color: AppColors.surface,
      child: InkWell(
        onTap: _busy ? null : onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 56),
          padding: const EdgeInsets.symmetric(horizontal: AppSpace.md, vertical: AppSpace.sm),
          decoration: BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.border))),
          child: Row(
            children: [
              Icon(icon, color: AppColors.primaryGreen, size: 24),
              const SizedBox(width: AppSpace.lg),
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(color: AppColors.primaryText, fontSize: AppTextSize.bodyLarge, fontWeight: FontWeight.w500),
                ),
              ),
              busy
                  ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                  : Icon(Icons.chevron_right, color: AppColors.primaryGreen, size: 24),
            ],
          ),
        ),
      ),
    );
  }
}

/// Current password, new password, confirm. Pops `true` once Firebase has
/// changed the password. The fields are cleared and disposed on close; no
/// password leaves this dialog except to Firebase through [AuthProvider].
class ChangePasswordDialog extends StatefulWidget {
  const ChangePasswordDialog({super.key});

  /// The shared sign-up rules ([PasswordRules]), plus: not the current one.
  static String? newPasswordProblem(String value, {String current = '', String? email}) {
    final problem = PasswordRules.validate(value, email: email);
    if (problem != null) return problem;
    if (current.isNotEmpty && value == current) return 'Choose a password different from the current one';
    return null;
  }

  @override
  State<ChangePasswordDialog> createState() => _ChangePasswordDialogState();
}

class _ChangePasswordDialogState extends State<ChangePasswordDialog> {
  final _formKey = GlobalKey<FormState>();
  final _current = TextEditingController();
  final _newPassword = TextEditingController();
  final _confirm = TextEditingController();
  bool _saving = false;
  bool _obscure = true;
  String? _error;

  /// For the "does not contain your email name" rule.
  String? _email;

  @override
  void initState() {
    super.initState();
    _email = context.read<AuthProvider>().securityStatus.email;
  }

  @override
  void dispose() {
    _current.dispose();
    _newPassword.dispose();
    _confirm.dispose();
    super.dispose();
  }

  void _clear() {
    _current.clear();
    _newPassword.clear();
    _confirm.clear();
  }

  Future<void> _submit() async {
    if (_saving) return;
    setState(() => _error = null);
    if (!(_formKey.currentState?.validate() ?? false)) return;

    setState(() => _saving = true);
    try {
      await context.read<AuthProvider>().changePassword(
            currentPassword: _current.text,
            newPassword: _newPassword.text,
          );
      _clear();
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = _SecurityScreenState.messageFor(e));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  InputDecoration _decoration(String label) => InputDecoration(
        labelText: label,
        prefixIcon: const Icon(Icons.lock_outline),
        suffixIcon: IconButton(
          onPressed: () => setState(() => _obscure = !_obscure),
          icon: Icon(_obscure ? Icons.visibility_outlined : Icons.visibility_off_outlined),
          tooltip: _obscure ? 'Show passwords' : 'Hide passwords',
        ),
      );

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Change password'),
      content: SingleChildScrollView(
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                key: const Key('current_password_field'),
                controller: _current,
                obscureText: _obscure,
                enabled: !_saving,
                autofillHints: const [AutofillHints.password],
                decoration: _decoration('Current password'),
                validator: (v) => (v == null || v.isEmpty) ? 'Please enter your current password' : null,
              ),
              const SizedBox(height: AppSpace.md),
              TextFormField(
                key: const Key('new_password_field'),
                controller: _newPassword,
                obscureText: _obscure,
                enabled: !_saving,
                autofillHints: const [AutofillHints.newPassword],
                decoration: _decoration('New password'),
                validator: (v) =>
                    ChangePasswordDialog.newPasswordProblem(v ?? '', current: _current.text, email: _email),
              ),
              PasswordRequirements(password: _newPassword, email: _email),
              const SizedBox(height: AppSpace.md),
              TextFormField(
                key: const Key('confirm_password_field'),
                controller: _confirm,
                obscureText: _obscure,
                enabled: !_saving,
                decoration: _decoration('Confirm new password'),
                validator: (v) => PasswordRules.validateConfirmation(v, _newPassword.text),
                onFieldSubmitted: (_) => _submit(),
              ),
              if (_error != null) ...[
                const SizedBox(height: AppSpace.md),
                Text(
                  _error!,
                  key: const Key('change_password_error'),
                  style: TextStyle(color: AppColors.error, fontSize: AppTextSize.body),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving
              ? null
              : () {
                  _clear();
                  Navigator.pop(context, false);
                },
          child: const Text('Cancel'),
        ),
        ElevatedButton(
          key: const Key('change_password_submit'),
          onPressed: _saving ? null : _submit,
          child: _saving
              ? SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.onPrimary),
                )
              : const Text('Change password'),
        ),
      ],
    );
  }
}
