import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'forgot_password_screen.dart';
import 'login_screen.dart';
import 'post_auth_navigation.dart';
import 'verify_email_screen.dart';
import '../../services/address_service.dart';
import '../../services/api_service.dart';
import '../../services/auth_provider.dart';
import '../../services/cart_service.dart';
import 'package:bagsak_ani/widgets/app_snackbar.dart';
import '../../theme/app_colors.dart';
import '../../utils/password_rules.dart';
import '../../widgets/adult_terms_line.dart';
import '../../widgets/bagsakani_logo.dart';
import '../../widgets/google_sign_in_button.dart';
import '../../widgets/motion.dart';
import '../../widgets/password_requirements.dart';

import 'package:bagsak_ani/theme/app_tokens.dart';
import 'package:bagsak_ani/utils/error_text.dart';
import 'package:bagsak_ani/localization/l10n.dart';
/// Registration screen with real backend user persistence and password validation.
class RegisterScreen extends StatefulWidget {
  const RegisterScreen({super.key});

  @override
  State<RegisterScreen> createState() => _RegisterScreenState();
}

class _RegisterScreenState extends State<RegisterScreen> {
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();
  final TextEditingController _nameController = TextEditingController();
  final TextEditingController _emailController = TextEditingController();
  final TextEditingController _passwordController = TextEditingController();
  final TextEditingController _confirmPasswordController =
      TextEditingController();

  bool _obscurePassword = true;
  bool _obscureConfirmPassword = true;
  bool _isLoading = false;

  /// Bumped when validation fails, to give the form a short shake.
  int _shakeCount = 0;

  final FocusNode _emailFocus = FocusNode();

  @override
  void dispose() {
    _nameController.dispose();
    _emailController.dispose();
    _passwordController.dispose();
    _confirmPasswordController.dispose();
    _emailFocus.dispose();
    super.dispose();
  }

  // --- Validators ---------------------------------------------------

  String? _validateName(String? value) {
    if (value == null || value.trim().isEmpty) {
      return l10n.pleaseEnterYourName;
    }
    if (value.trim().length < 2) {
      return l10n.nameMustBeAtLeast2;
    }
    return null;
  }

  String? _validateEmail(String? value) {
    if (value == null || value.trim().isEmpty) {
      return l10n.pleaseEnterYourEmail2;
    }
    const emailPattern = r'^[a-zA-Z0-9._%+-]+@[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}$';
    final regExp = RegExp(emailPattern);
    if (!regExp.hasMatch(value.trim())) {
      return l10n.pleaseEnterAValidEmailAddress2;
    }
    return null;
  }

  String? _validatePassword(String? value) =>
      PasswordRules.validate(value, email: _emailController.text);

  String? _validateConfirmPassword(String? value) =>
      PasswordRules.validateConfirmation(value, _passwordController.text);

  /// Sign-up: Supabase creates the account and emails a confirmation link;
  /// the verification screen finishes once it was opened.
  Future<void> _submitForm() async {
    if (_isLoading) return;
    final isValid = _formKey.currentState?.validate() ?? false;
    if (!isValid) {
      setState(() => _shakeCount++);
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() => _isLoading = true);

    try {
      final name = _nameController.text.trim();
      final email = _emailController.text.trim().toLowerCase();
      final password = _passwordController.text;
      final passwordConfirm = _confirmPasswordController.text;

      final auth = context.read<AuthProvider>();
      final RegistrationOutcome outcome;
      try {
        await auth.checkEmailAvailable(email);
        outcome = await auth.registerAccount(
          name: name,
          email: email,
          password: password,
          passwordConfirm: passwordConfirm,
        );
      } on ApiException catch (e) {
        if (_isEmailTaken(e)) {
          if (mounted) _showEmailTakenDialog(email);
          return;
        }
        rethrow;
      }

      if (!mounted) return;

      if (outcome == RegistrationOutcome.verifyEmail) {
        // Nothing to go back to: the account exists and waits for the link.
        Navigator.pushAndRemoveUntil(
          context,
          FadeScalePageRoute(
            builder: (_) => VerifyEmailScreen(email: email, linkSent: auth.verificationEmailSent),
          ),
          (route) => false,
        );
        return;
      }

      if (outcome == RegistrationOutcome.signedIn) {
        try {
          context.read<CartService>().fetchCart();
          addressService.fetchAddresses();
        } catch (_) {}

        ScaffoldMessenger.of(context).showAppSnackBar(
          SnackBar(
            content: Text(l10n.accountCreatedWelcomeToBagsakani),
            backgroundColor: AppColors.primaryGreen,
            duration: const Duration(seconds: 4),
          ),
        );
        openAccountHome(Navigator.of(context), context.read<AuthProvider>());
        return;
      }

      ScaffoldMessenger.of(context).showAppSnackBar(
        SnackBar(
          content: Text(l10n.accountCreatedPleaseLogIn),
          backgroundColor: AppColors.primaryGreen,
          duration: const Duration(seconds: 3),
        ),
      );

      Navigator.pushReplacement(
        context,
        FadeScalePageRoute(builder: (context) => const LoginScreen()),
      );
    } catch (e) {
      if (!mounted) return;
      final errorMsg = e is NetworkException
          ? l10n.networkErrorPleaseCheckYourConnection
          : friendlyError(e, l10n.couldNotCreateYourAccountPlease);
      ScaffoldMessenger.of(context).showAppSnackBar(
        SnackBar(
          content: Text(errorMsg),
          backgroundColor: AppColors.error,
          duration: const Duration(seconds: 3),
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  static bool _isEmailTaken(ApiException e) {
    if (e.errorCode == 'EMAIL_ALREADY_REGISTERED') return true;
    final data = e.data;
    return e.statusCode == 400 && data is Map && '${data['email']}'.contains('already registered');
  }

  void _showEmailTakenDialog(String email) {
    showDialog<void>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        backgroundColor: AppColors.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.lg)),
        title: Text(
          l10n.emailAlreadyRegistered,
          style: TextStyle(fontWeight: FontWeight.bold, color: AppColors.primaryGreen),
        ),
        content: Text(
          l10n.errEmailAlreadyRegistered,
          style: context.text.bodyLarge,
        ),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.pop(dialogCtx);
              _emailFocus.requestFocus();
            },
            child: Text(l10n.useADifferentEmail),
          ),
          TextButton(
            onPressed: () async {
              Navigator.pop(dialogCtx);
              await _openForgotPassword(email);
            },
            child: Text(l10n.forgotPassword2),
          ),
          ElevatedButton(
            onPressed: () {
              Navigator.pop(dialogCtx);
              Navigator.pushReplacement(
                context,
                FadeScalePageRoute(builder: (_) => LoginScreen(initialEmail: email)),
              );
            },
            child: Text(l10n.logIn),
          ),
        ],
      ),
    );
  }

  /// "Forgot password" for [email]; the reset finishes from the emailed link.
  Future<void> _openForgotPassword(String email) async {
    await Navigator.of(context).push<String>(ForgotPasswordScreen.route(initialEmail: email));
  }

  bool _googleBusy = false;

  /// Continue with Google (see LoginScreen._continueWithGoogle).
  Future<void> _continueWithGoogle() async {
    if (_isLoading || _googleBusy) return;
    setState(() => _googleBusy = true);
    try {
      await context.read<AuthProvider>().signInWithGoogle();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showAppSnackBar(
        SnackBar(
          content: Text(friendlyError(e, l10n.couldNotCreateYourAccountPlease)),
          backgroundColor: AppColors.error,
        ),
      );
    } finally {
      if (mounted) setState(() => _googleBusy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.primaryBackground,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(AppSpace.xl, AppSpace.xxl, AppSpace.xl, AppSpace.xl),
              child: Shake(trigger: _shakeCount, child: Form(
                key: _formKey,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Logo
                    Entrance(offsetY: 12, child: Center(
                      child: SizedBox(
                        height: 90,
                        child: const BagsakAniLogo(height: 90, fallbackIcon: Icons.person_add),
                      ),
                    )),
                    const SizedBox(height: AppSpace.md),

                    // App name
                    Text(
                      'BagsakAni',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: AppTextSize.display,
                        fontWeight: FontWeight.w700,
                        color: AppColors.primaryGreen,
                      ),
                    ),
                    const SizedBox(height: AppSpace.md),

                    // Screen title
                    Text(
                      l10n.createAccount,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: AppTextSize.headline,
                        fontWeight: FontWeight.w700,
                        color: AppColors.primaryText,
                      ),
                    ),
                    const SizedBox(height: AppSpace.sm),
                    // The 18+ confirmation for both ways below (Google and
                    // the form): no date of birth is asked.
                    const AdultTermsLine(),
                    const SizedBox(height: AppSpace.xl),

                    // Google: name and email come from Google, so nothing
                    // else is asked.
                    GoogleSignInButton(
                      label: l10n.continueWithGoogle,
                      busy: _googleBusy,
                      onPressed: _isLoading ? null : _continueWithGoogle,
                    ),
                    const SizedBox(height: AppSpace.lg),
                    const OrDivider(),
                    const SizedBox(height: AppSpace.xl),

                    // Name
                    TextFormField(
                      controller: _nameController,
                      style: TextStyle(color: AppColors.primaryText),
                      decoration: InputDecoration(
                        labelText: l10n.name,
                        prefixIcon: Icon(
                          Icons.person_outline,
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
                          borderSide: BorderSide(color: AppColors.border),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(AppRadius.md),
                          borderSide: BorderSide(color: AppColors.border),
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
                          borderSide: BorderSide(color: AppColors.error),
                        ),
                        focusedErrorBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(AppRadius.md),
                          borderSide: BorderSide(
                            color: AppColors.error,
                            width: 2,
                          ),
                        ),
                        hintStyle: TextStyle(color: AppColors.secondaryText),
                      ),
                      validator: _validateName,
                    ),
                    const SizedBox(height: AppSpace.lg),

                    // Email
                    TextFormField(
                      controller: _emailController,
                      focusNode: _emailFocus,
                      keyboardType: TextInputType.emailAddress,
                      style: TextStyle(color: AppColors.primaryText),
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
                          borderSide: BorderSide(color: AppColors.border),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(AppRadius.md),
                          borderSide: BorderSide(color: AppColors.border),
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
                          borderSide: BorderSide(color: AppColors.error),
                        ),
                        focusedErrorBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(AppRadius.md),
                          borderSide: BorderSide(
                            color: AppColors.error,
                            width: 2,
                          ),
                        ),
                        hintStyle: TextStyle(color: AppColors.secondaryText),
                      ),
                      validator: _validateEmail,
                    ),
                    const SizedBox(height: AppSpace.lg),

                    // Password
                    TextFormField(
                      controller: _passwordController,
                      obscureText: _obscurePassword,
                      style: TextStyle(color: AppColors.primaryText),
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
                          onPressed: () => setState(
                            () => _obscurePassword = !_obscurePassword,
                          ),
                        ),
                        filled: true,
                        fillColor: AppColors.inputBackground,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: AppSpace.lg,
                          vertical: AppSpace.lg,
                        ),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(AppRadius.md),
                          borderSide: BorderSide(color: AppColors.border),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(AppRadius.md),
                          borderSide: BorderSide(color: AppColors.border),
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
                          borderSide: BorderSide(color: AppColors.error),
                        ),
                        focusedErrorBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(AppRadius.md),
                          borderSide: BorderSide(
                            color: AppColors.error,
                            width: 2,
                          ),
                        ),
                        hintStyle: TextStyle(color: AppColors.secondaryText),
                      ),
                      validator: _validatePassword,
                    ),
                    // Shown up front so the rules are not a surprise.
                    PasswordRequirements(
                      password: _passwordController,
                      emailController: _emailController,
                    ),
                    const SizedBox(height: AppSpace.lg),

                    // Confirm password
                    TextFormField(
                      controller: _confirmPasswordController,
                      obscureText: _obscureConfirmPassword,
                      style: TextStyle(color: AppColors.primaryText),
                      decoration: InputDecoration(
                        labelText: l10n.typePasswordAgain,
                        prefixIcon: Icon(
                          Icons.lock_outline,
                          color: AppColors.primaryGreen,
                        ),
                        suffixIcon: IconButton(
                          tooltip: _obscureConfirmPassword ? l10n.showPassword : l10n.hidePassword,
                          icon: Icon(
                            _obscureConfirmPassword
                                ? Icons.visibility_off_outlined
                                : Icons.visibility_outlined,
                            color: AppColors.primaryGreen,
                          ),
                          onPressed: () => setState(
                            () => _obscureConfirmPassword =
                                !_obscureConfirmPassword,
                          ),
                        ),
                        filled: true,
                        fillColor: AppColors.inputBackground,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: AppSpace.lg,
                          vertical: AppSpace.lg,
                        ),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(AppRadius.md),
                          borderSide: BorderSide(color: AppColors.border),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(AppRadius.md),
                          borderSide: BorderSide(color: AppColors.border),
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
                          borderSide: BorderSide(color: AppColors.error),
                        ),
                        focusedErrorBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(AppRadius.md),
                          borderSide: BorderSide(
                            color: AppColors.error,
                            width: 2,
                          ),
                        ),
                        hintStyle: TextStyle(color: AppColors.secondaryText),
                      ),
                      validator: _validateConfirmPassword,
                    ),
                    const SizedBox(height: AppSpace.xl),

                    // Register button
                    SizedBox(
                      child: PressScale(child: ElevatedButton(
                        onPressed: _isLoading ? null : _submitForm,
                        style: ElevatedButton.styleFrom(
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
                                l10n.createAccount,
                                style: TextStyle(
                                  fontSize: AppTextSize.title,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                      )),
                    ),
                    const SizedBox(height: AppSpace.lg),

                    // Bottom link back to Login
                    Wrap(
                      alignment: WrapAlignment.center,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          l10n.haveAnAccount,
                          style: context.text.bodyLarge,
                        ),
                        TextButton(
                          onPressed: () {
                            Navigator.pushReplacement(
                              context,
                              FadeScalePageRoute(
                                builder: (context) => const LoginScreen(),
                              ),
                            );
                          },
                          child: Text(
                            l10n.logIn,
                            style: TextStyle(
                              fontSize: AppTextSize.bodyLarge,
                              fontWeight: FontWeight.w700,
                              color: AppColors.primaryGreen,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              )),
            ),
          ),
        ),
      ),
    );
  }
}
