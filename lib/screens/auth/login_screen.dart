import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'forgot_password_screen.dart';
import 'auth_page.dart';
import 'post_auth_navigation.dart';
import '../../services/auth_provider.dart';
import '../../services/api_service.dart';
import '../../services/cart_service.dart';
import '../../services/address_service.dart';
import 'package:bagsak_ani/widgets/app_snackbar.dart';
import '../../theme/app_colors.dart';
import '../../widgets/motion.dart';

import 'package:bagsak_ani/theme/app_tokens.dart';
import 'package:bagsak_ani/localization/l10n.dart';
/// The authentication page opened on "Log in". Log in and Create account share
/// one split-screen page ([AuthPage]); this opens it on the log-in side.
class LoginScreen extends StatelessWidget {
  const LoginScreen({super.key, this.initialEmail});

  /// Prefills the email, e.g. when sign-up found the address registered.
  final String? initialEmail;

  @override
  Widget build(BuildContext context) =>
      AuthPage(initialMode: AuthMode.signIn, initialEmail: initialEmail);
}

/// The log-in form shown inside [AuthPage].
class LoginForm extends StatefulWidget {
  const LoginForm({super.key, this.initialEmail, required this.onCreateAccount});

  final String? initialEmail;

  /// Switches the page to the Create account form.
  final VoidCallback onCreateAccount;

  @override
  State<LoginForm> createState() => _LoginFormState();
}

class _LoginFormState extends State<LoginForm> {
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();
  final TextEditingController _emailController = TextEditingController();
  final TextEditingController _passwordController = TextEditingController();
  bool _obscurePassword = true;
  bool _isLoading = false;

  /// Bumped when validation fails, to give the form a short shake.
  int _shakeCount = 0;

  @override
  void initState() {
    super.initState();
    _emailController.text = widget.initialEmail ?? '';
  }

  @override
  void dispose() {
    _emailController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  /// Validates email format
  String? _validateEmail(String? value) {
    if (value == null || value.trim().isEmpty) {
      return l10n.pleaseEnterYourEmail;
    }

    final trimmedEmail = value.trim();

    // Regex pattern for valid email addresses
    const emailPattern = r'^[a-zA-Z0-9._%+-]+@[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}$';
    final regExp = RegExp(emailPattern);

    if (!regExp.hasMatch(trimmedEmail)) {
      return l10n.pleaseEnterAValidEmailAddress;
    }

    return null;
  }

  /// Validates password presence
  String? _validatePassword(String? value) {
    if (value == null || value.isEmpty) {
      return l10n.pleaseEnterYourPassword;
    }
    return null;
  }

  /// Opens the code-based reset flow, prefilled with a valid typed email.
  /// After a successful reset the flow returns the email, ready to log in.
  Future<void> _openForgotPassword() async {
    FocusScope.of(context).unfocus();
    final typed = _emailController.text.trim();
    final email = await Navigator.of(context).push<String>(
      ForgotPasswordScreen.route(initialEmail: _validateEmail(typed) == null ? typed : null),
    );
    if (!mounted || email == null) return;
    setState(() {
      _emailController.text = email;
      _passwordController.clear();
    });
    ScaffoldMessenger.of(context).showAppSnackBar(
      SnackBar(
        content: Text(l10n.logInWithYourNewPassword),
        backgroundColor: AppColors.primaryGreen,
        duration: Duration(seconds: 3),
      ),
    );
  }

  Future<void> _submitForm() async {
    final isValid = _formKey.currentState?.validate() ?? false;
    if (!isValid) {
      setState(() => _shakeCount++);
      return;
    }

    FocusScope.of(context).unfocus();
    setState(() => _isLoading = true);

    try {
      final email = _emailController.text.trim();
      final password = _passwordController.text;

      final auth = context.read<AuthProvider>();
      await auth.login(email: email, password: password);

      if (!mounted) return;

      // Refresh cart and address services for logged in user
      try {
        context.read<CartService>().fetchCart();
        addressService.fetchAddresses();
      } catch (_) {}

      ScaffoldMessenger.of(context).showAppSnackBar(
        SnackBar(
          content: Text(l10n.welcomeBack),
          backgroundColor: AppColors.primaryGreen,
          duration: Duration(seconds: 1),
        ),
      );

      // Open the experience for the account type the backend returned.
      openAccountHome(Navigator.of(context), auth);
    } catch (e) {
      if (!mounted) return;

      // Authentication failures (wrong email/password) return HTTP 400 or 401
      // from the backend. Show a clear dialog without revealing whether the
      // email or the password was the one that was wrong.
      final bool isAuthFailure = e is UnauthorizedException ||
          (e is ApiException && (e.statusCode == 400 || e.statusCode == 401));

      if (isAuthFailure) {
        _showLoginErrorDialog('Wrong email or password. Please try again.');
      } else {
        ScaffoldMessenger.of(context).showAppSnackBar(
          SnackBar(
            content: Text(
              e is ApiException
                  ? e.message
                  : l10n.couldNotLogInCheckYour,
            ),
            backgroundColor: AppColors.error,
            duration: const Duration(seconds: 3),
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  /// Shows a pop-up dialog for a failed login attempt. Stays on the login
  /// screen and leaves the entered email untouched so the user only needs
  /// to correct the password.
  void _showLoginErrorDialog(String message) {
    showDialog(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        backgroundColor: AppColors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.lg),
        ),
        title: Row(
          children: [
            Icon(Icons.error_outline, color: AppColors.error),
            SizedBox(width: AppSpace.md),
            Flexible(
              child: Text(
                l10n.couldNotLogIn,
                style: TextStyle(fontWeight: FontWeight.bold, color: AppColors.primaryGreen),
              ),
            ),
          ],
        ),
        content: Text(
          message,
          style: context.text.bodyLarge,
        ),
        actions: [
          PressScale(child: ElevatedButton(
            onPressed: () => Navigator.pop(dialogCtx),
            child: Text(l10n.ok),
          )),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
                  Entrance(delay: const Duration(milliseconds: 80), child: Shake(trigger: _shakeCount, child: Form(
                    key: _formKey,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        // Email Field
                        TextFormField(
                          controller: _emailController,
                          keyboardType: TextInputType.emailAddress,
                          decoration: InputDecoration(
                            labelText: l10n.email,
                            prefixIcon: Icon(
                              Icons.email_outlined,
                              color: AppColors.primaryGreen,
                            ),
                            filled: true,
                            fillColor: AppColors.inputBackground,
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: AppSpace.lg,
                              vertical: AppSpace.lg,
                            ),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(AppRadius.md),
                              borderSide: BorderSide(
                                color: AppColors.border,
                              ),
                            ),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(AppRadius.md),
                              borderSide: BorderSide(
                                color: AppColors.border,
                              ),
                            ),
                            focusedBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(AppRadius.md),
                              borderSide: BorderSide(
                                color: AppColors.primaryGreen,
                                width: 2,
                              ),
                            ),
                            errorBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(AppRadius.md),
                              borderSide: BorderSide(
                                color: AppColors.error,
                              ),
                            ),
                            hintStyle: TextStyle(
                              color: AppColors.secondaryText,
                            ),
                          ),
                          validator: _validateEmail,
                        ),
                        const SizedBox(height: AppSpace.lg),

                        // Password Field
                        TextFormField(
                          controller: _passwordController,
                          obscureText: _obscurePassword,
                          decoration: InputDecoration(
                            labelText: l10n.password,
                            prefixIcon: Icon(
                              Icons.lock_outline,
                              color: AppColors.primaryGreen,
                            ),
                            suffixIcon: IconButton(
                              tooltip: _obscurePassword ? l10n.showPassword : l10n.hidePassword,
                              icon: Icon(
                                _obscurePassword
                                    ? Icons.visibility_off_outlined
                                    : Icons.visibility_outlined,
                                color: AppColors.primaryGreen,
                              ),
                              onPressed: () {
                                setState(
                                  () => _obscurePassword = !_obscurePassword,
                                );
                              },
                            ),
                            filled: true,
                            fillColor: AppColors.inputBackground,
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: AppSpace.lg,
                              vertical: AppSpace.lg,
                            ),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(AppRadius.md),
                              borderSide: BorderSide(
                                color: AppColors.border,
                              ),
                            ),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(AppRadius.md),
                              borderSide: BorderSide(
                                color: AppColors.border,
                              ),
                            ),
                            focusedBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(AppRadius.md),
                              borderSide: BorderSide(
                                color: AppColors.primaryGreen,
                                width: 2,
                              ),
                            ),
                            errorBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(AppRadius.md),
                              borderSide: BorderSide(
                                color: AppColors.error,
                              ),
                            ),
                            hintStyle: TextStyle(
                              color: AppColors.secondaryText,
                            ),
                          ),
                          validator: _validatePassword,
                        ),
                        const SizedBox(height: AppSpace.md),

                        // Forgot Password Link
                        Align(
                          alignment: Alignment.centerRight,
                          child: TextButton(
                            onPressed: _isLoading ? null : _openForgotPassword,
                            style: TextButton.styleFrom(
                              padding: EdgeInsets.zero,
                            ),
                            child: Text(
                              l10n.forgotPassword,
                              style: TextStyle(
                                color: AppColors.primaryGreen,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: AppSpace.xl),

                        // Login Button
                        PressScale(child: ElevatedButton(
                          onPressed: _isLoading ? null : _submitForm,
                          style: ElevatedButton.styleFrom(
                            minimumSize: const Size.fromHeight(56),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(AppRadius.lg),
                            ),
                          ),
                          child: _isLoading
                              ? SizedBox(
                                  height: 20,
                                  width: 20,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    valueColor: AlwaysStoppedAnimation<Color>(
                                      AppColors.onPrimary,
                                    ),
                                  ),
                                )
                              : Text(
                                  l10n.logIn,
                                  style: TextStyle(
                                    fontSize: AppTextSize.title,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                        )),
                      ],
                    ),
                  ))),
                  const SizedBox(height: AppSpace.xl),

                  // Sign Up Link
                  Wrap(
                    alignment: WrapAlignment.center,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        l10n.noAccountYet,
                        style: context.text.bodyLarge,
                      ),
                      TextButton(
                        onPressed: _isLoading ? null : widget.onCreateAccount,
                        child: Text(
                          l10n.signUp,
                          style: TextStyle(
                            color: AppColors.primaryGreen,
                            fontWeight: FontWeight.w700,
                            fontSize: AppTextSize.bodyLarge,
                          ),
                        ),
                      ),
                    ],
                  ),
      ],
    );
  }
}
