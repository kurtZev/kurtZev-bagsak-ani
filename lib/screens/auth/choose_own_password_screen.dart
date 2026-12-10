import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'login_screen.dart';
import 'post_auth_navigation.dart';
import '../../services/api_service.dart';
import '../../services/auth_provider.dart';
import '../../theme/app_colors.dart';
import '../../utils/password_rules.dart';
import '../../widgets/app_snackbar.dart';
import '../../widgets/bagsakani_logo.dart';
import '../../widgets/motion.dart';
import '../../widgets/password_requirements.dart';

import 'package:bagsak_ani/theme/app_tokens.dart';
import 'package:bagsak_ani/localization/l10n.dart';

/// "Choose your own password": the account signed in with a temporary
/// password the owner set (`must_change_password`), and the server refuses
/// everything else until it is changed. Opened alone on the stack right
/// after sign-in (see [openAccountHome]); there is no way back, only
/// [AuthProvider.chooseOwnPassword] or signing out. On success the app
/// continues as after any sign-in.
///
/// The passwords stay in this screen's fields and go only to the server's
/// password change; they are cleared once sent or when leaving.
class ChooseOwnPasswordScreen extends StatefulWidget {
  const ChooseOwnPasswordScreen({super.key});

  @override
  State<ChooseOwnPasswordScreen> createState() => _ChooseOwnPasswordScreenState();
}

class _ChooseOwnPasswordScreenState extends State<ChooseOwnPasswordScreen> {
  final _formKey = GlobalKey<FormState>();
  final _temporary = TextEditingController();
  final _newPassword = TextEditingController();
  final _confirm = TextEditingController();
  bool _saving = false;
  bool _obscure = true;
  String? _error;
  /// For the "does not contain your email name" rule, and shown so the
  /// person knows which account this is.
  late final String _email;

  @override
  void initState() {
    super.initState();
    _email = context.read<AuthProvider>().email;
  }

  @override
  void dispose() {
    _clear();
    _temporary.dispose();
    _newPassword.dispose();
    _confirm.dispose();
    super.dispose();
  }

  void _clear() {
    _temporary.clear();
    _newPassword.clear();
    _confirm.clear();
  }

  static String _messageFor(Object e) {
    if (e is NetworkException) return l10n.unableToConnectPleaseCheckYour2;
    if (e is ApiException) {
      if (e.statusCode == 429) return l10n.tooManyAttemptsPleaseWaitA2;
      return e.message;
    }
    return l10n.somethingWentWrongPleaseTryAgain;
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() => _error = null);
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final auth = context.read<AuthProvider>();
    FocusScope.of(context).unfocus();
    setState(() => _saving = true);
    try {
      await auth.chooseOwnPassword(temporaryPassword: _temporary.text, newPassword: _newPassword.text);
      _clear();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showAppSnackBar(
        SnackBar(
          content: Text(l10n.yourPasswordHasBeenChangedSuccessfully),
          backgroundColor: AppColors.primaryGreen,
        ),
      );
      openAccountHome(Navigator.of(context), auth);
    } catch (e) {
      if (mounted) setState(() => _error = _messageFor(e));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _signOut() async {
    final navigator = Navigator.of(context);
    _clear();
    await context.read<AuthProvider>().logout();
    navigator.pushAndRemoveUntil(
      FadeScalePageRoute(builder: (_) => const LoginScreen()),
      (route) => false,
    );
  }

  InputDecoration _decoration(String label) => InputDecoration(
        labelText: label,
        prefixIcon: Icon(Icons.lock_outline, color: AppColors.primaryGreen),
        suffixIcon: IconButton(
          onPressed: () => setState(() => _obscure = !_obscure),
          icon: Icon(_obscure ? Icons.visibility_outlined : Icons.visibility_off_outlined),
          tooltip: _obscure ? l10n.showPasswords : l10n.hidePasswords,
        ),
      );

  @override
  Widget build(BuildContext context) {
    // No back arrow and no system back: the only ways on are a new password or signing out.
    return PopScope(
      canPop: false,
      child: Scaffold(
        backgroundColor: AppColors.primaryBackground,
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(AppSpace.xl, AppSpace.xxl, AppSpace.xl, AppSpace.xl),
                child: _form(),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _form() {
    return Form(
      key: _formKey,
      child: AutofillGroup(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Center(child: BagsakAniLogo(height: 72, fallbackIcon: Icons.lock_reset_rounded)),
            const SizedBox(height: AppSpace.lg),
            Text(
              l10n.chooseYourOwnPassword,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: AppTextSize.headline,
                fontWeight: FontWeight.w800,
                color: AppColors.primaryGreen,
              ),
            ),
            const SizedBox(height: AppSpace.sm),
            Text(
              l10n.chooseOwnPasswordIntro,
              key: const Key('choose_password_intro'),
              textAlign: TextAlign.center,
              style: TextStyle(color: AppColors.secondaryText, fontSize: AppTextSize.body, height: 1.4),
            ),
            if (_email.isNotEmpty) ...[
              const SizedBox(height: AppSpace.sm),
              Text(
                _email,
                textAlign: TextAlign.center,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: AppColors.primaryText, fontSize: AppTextSize.body, fontWeight: FontWeight.w600),
              ),
            ],
            const SizedBox(height: AppSpace.xl),
            TextFormField(
              key: const Key('choose_password_temporary'),
              controller: _temporary,
              obscureText: _obscure,
              enabled: !_saving,
              autofillHints: const [AutofillHints.password],
              style: TextStyle(color: AppColors.primaryText),
              decoration: _decoration(l10n.temporaryPassword),
              validator: (v) => (v == null || v.isEmpty) ? l10n.pleaseEnterTheTemporaryPassword : null,
            ),
            const SizedBox(height: AppSpace.md),
            TextFormField(
              key: const Key('choose_password_new'),
              controller: _newPassword,
              obscureText: _obscure,
              enabled: !_saving,
              autofillHints: const [AutofillHints.newPassword],
              style: TextStyle(color: AppColors.primaryText),
              decoration: _decoration(l10n.newPassword2),
              validator: (v) {
                final value = v ?? '';
                final problem = PasswordRules.validate(value, email: _email);
                if (problem != null) return problem;
                if (value == _temporary.text) return l10n.chooseAPasswordDifferentFromThe;
                return null;
              },
            ),
            PasswordRequirements(password: _newPassword, email: _email),
            const SizedBox(height: AppSpace.md),
            TextFormField(
              key: const Key('choose_password_confirm'),
              controller: _confirm,
              obscureText: _obscure,
              enabled: !_saving,
              autofillHints: const [AutofillHints.newPassword],
              style: TextStyle(color: AppColors.primaryText),
              decoration: _decoration(l10n.confirmNewPassword2),
              validator: (v) => PasswordRules.validateConfirmation(v, _newPassword.text),
              onFieldSubmitted: (_) => _save(),
            ),
            if (_error != null) ...[
              const SizedBox(height: AppSpace.md),
              Text(
                _error!,
                key: const Key('choose_password_error'),
                style: TextStyle(color: AppColors.error, fontSize: AppTextSize.body),
              ),
            ],
            const SizedBox(height: AppSpace.xl),
            PressScale(
              child: ElevatedButton(
                key: const Key('choose_password_save'),
                onPressed: _saving ? null : _save,
                style: ElevatedButton.styleFrom(
                  minimumSize: const Size.fromHeight(56),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.lg)),
                ),
                child: _saving
                    ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))
                    : Text(
                        l10n.saveAndContinue,
                        style: const TextStyle(fontSize: AppTextSize.title, fontWeight: FontWeight.w700),
                      ),
              ),
            ),
            const SizedBox(height: AppSpace.md),
            TextButton(
              key: const Key('choose_password_sign_out'),
              onPressed: _saving ? null : _signOut,
              child: Text(l10n.signOut, style: const TextStyle(fontSize: AppTextSize.bodyLarge)),
            ),
          ],
        ),
      ),
    );
  }
}
