import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'login_screen.dart';
import 'post_auth_navigation.dart';
import 'verify_email_screen.dart';
import '../../services/address_service.dart';
import '../../services/api_service.dart';
import '../../services/auth_provider.dart';
import '../../services/cart_service.dart';
import 'package:bagsak_ani/widgets/app_snackbar.dart';
import '../../theme/app_colors.dart';
import '../../widgets/motion.dart';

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

  /// The account type to create: [AccountRole.buyer] or [AccountRole.seller].
  /// Buyer is preselected, as every account could buy before this choice.
  String _role = AccountRole.buyer;

  /// Bumped when validation fails, to give the form a short shake.
  int _shakeCount = 0;

  final FocusNode _emailFocus = FocusNode();

  // Brand colors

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
      return 'Please enter your name';
    }
    if (value.trim().length < 2) {
      return 'Name must be at least 2 characters long';
    }
    return null;
  }

  String? _validateEmail(String? value) {
    if (value == null || value.trim().isEmpty) {
      return 'Please enter your email';
    }
    const emailPattern = r'^[a-zA-Z0-9._%+-]+@[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}$';
    final regExp = RegExp(emailPattern);
    if (!regExp.hasMatch(value.trim())) {
      return 'Please enter a valid email address';
    }
    return null;
  }

  String? _validatePassword(String? value) {
    if (value == null || value.trim().isEmpty) {
      return 'Password is required';
    }
    if (value.length < 8) {
      return 'Password must be at least 8 characters';
    }
    if (!RegExp(r'[A-Za-z]').hasMatch(value) || !RegExp(r'\d').hasMatch(value)) {
      return 'Password must contain both letters and numbers';
    }
    return null;
  }

  String? _validateConfirmPassword(String? value) {
    if (value == null || value.trim().isEmpty) {
      return 'Please confirm your password';
    }
    if (value != _passwordController.text) {
      return 'Passwords do not match';
    }
    return null;
  }

  /// Sign-up: the backend refuses a registered email and creates the account
  /// unverified; Firebase then emails a verification link, and the account
  /// gets no session until it was opened (the verification screen).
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
          role: _role,
        );
      } on ApiException catch (e) {
        if (e.errorCode == 'EMAIL_PENDING_VERIFICATION') {
          if (mounted) _showPendingVerificationDialog(email, password);
          return;
        }
        if (_isEmailTaken(e)) {
          if (mounted) _showEmailTakenDialog(email);
          return;
        }
        rethrow;
      }

      if (!mounted) return;
      final bool asSeller = _role == AccountRole.seller;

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
            content: Text(
              asSeller
                  ? 'Account created! Next, set up your shop.'
                  : 'Account created! Welcome to BagsakAni.',
            ),
            backgroundColor: AppColors.primaryGreen,
            duration: const Duration(seconds: 4),
          ),
        );
        // Routed from the role the backend returned, not from _role.
        openAccountHome(Navigator.of(context), context.read<AuthProvider>());
        return;
      }

      ScaffoldMessenger.of(context).showAppSnackBar(
        SnackBar(
          content: Text(
            asSeller
                ? 'Account created. Please log in to set up your shop.'
                : 'Account created. Please log in.',
          ),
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
      String errorMsg = e is NetworkException
          ? 'Network error. Please check your connection and try again.'
          : e.toString();
      if (errorMsg.contains('ApiException:')) {
        errorMsg = errorMsg.replaceAll('ApiException:', '').trim();
      }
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

  /// The email's account exists but is waiting for verification. Resend and
  /// Check continue it with the password typed on this form, which must be
  /// that account's; Forgot password proves the inbox instead. Nothing is
  /// created, deleted or handed over from here.
  void _showPendingVerificationDialog(String email, String password) {
    showDialog<void>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        backgroundColor: AppColors.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(
          'Waiting for verification',
          style: TextStyle(fontWeight: FontWeight.bold, color: AppColors.primaryGreen),
        ),
        content: Text(
          'An account using this email is waiting for verification. '
          'If it is yours, resend the verification email or check whether it is already verified. '
          'Forgot your password? Reset it from the email inbox.',
          style: TextStyle(color: AppColors.primaryText, fontSize: 16),
        ),
        actionsOverflowButtonSpacing: 4,
        actions: [
          TextButton(
            onPressed: () async {
              Navigator.pop(dialogCtx);
              await _sendPasswordReset(email);
            },
            child: const Text('Forgot password'),
          ),
          TextButton(
            onPressed: () {
              Navigator.pop(dialogCtx);
              _continuePendingAccount(email, password, resend: false);
            },
            child: const Text('Check verification'),
          ),
          ElevatedButton(
            onPressed: () {
              Navigator.pop(dialogCtx);
              _continuePendingAccount(email, password, resend: true);
            },
            child: const Text('Resend verification'),
          ),
        ],
      ),
    );
  }

  Future<void> _continuePendingAccount(String email, String password, {required bool resend}) async {
    if (_isLoading) return;
    setState(() => _isLoading = true);
    final auth = context.read<AuthProvider>();
    try {
      await auth.continuePendingVerification(email: email, password: password, resend: resend);
      if (!mounted) return;
      // Verified meanwhile: signed in to the existing account.
      try {
        context.read<CartService>().fetchCart();
        addressService.fetchAddresses();
      } catch (_) {}
      ScaffoldMessenger.of(context).showAppSnackBar(
        SnackBar(
          content: const Text('Email verified. Welcome to BagsakAni!'),
          backgroundColor: AppColors.primaryGreen,
        ),
      );
      openAccountHome(Navigator.of(context), auth);
    } on EmailVerificationRequired catch (e) {
      if (!mounted) return;
      if (resend) {
        Navigator.pushAndRemoveUntil(
          context,
          FadeScalePageRoute(builder: (_) => VerifyEmailScreen(email: e.email, linkSent: e.verificationSent)),
          (route) => false,
        );
      } else {
        _showPendingResult(
          'Not verified yet',
          'Your email is not verified yet. Open the link in the verification email, '
              'or choose "Resend verification".',
        );
      }
    } catch (e) {
      if (!mounted) return;
      final wrongPassword = e is UnauthorizedException ||
          (e is ApiException && (e.statusCode == 400 || e.statusCode == 401));
      _showPendingResult(
        'Could not continue',
        e is NetworkException
            ? 'Unable to connect to the server. Please try again.'
            : wrongPassword
                ? 'The password does not match the account waiting for verification. '
                    'If this is your email, use "Forgot password".'
                : e is ApiException && e.statusCode == 429
                    ? 'Too many attempts. Please wait a few minutes and try again.'
                    : e is ApiException
                        ? e.message
                        : 'Something went wrong. Please try again.',
      );
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  /// A dialog rather than a toast: these messages need reading.
  void _showPendingResult(String title, String message) {
    showDialog<void>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        backgroundColor: AppColors.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(title, style: TextStyle(fontWeight: FontWeight.bold, color: AppColors.primaryGreen)),
        content: Text(message, style: TextStyle(color: AppColors.primaryText, fontSize: 16)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogCtx), child: const Text('OK')),
        ],
      ),
    );
  }

  void _showEmailTakenDialog(String email) {
    showDialog<void>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        backgroundColor: AppColors.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(
          'Email already registered',
          style: TextStyle(fontWeight: FontWeight.bold, color: AppColors.primaryGreen),
        ),
        content: Text(
          'This email is already registered. Please log in or use a different email.',
          style: TextStyle(color: AppColors.primaryText, fontSize: 16),
        ),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.pop(dialogCtx);
              _emailFocus.requestFocus();
            },
            child: const Text('Use a different email'),
          ),
          TextButton(
            onPressed: () async {
              Navigator.pop(dialogCtx);
              await _sendPasswordReset(email);
            },
            child: const Text('Forgot password'),
          ),
          ElevatedButton(
            onPressed: () {
              Navigator.pop(dialogCtx);
              Navigator.pushReplacement(
                context,
                FadeScalePageRoute(builder: (_) => LoginScreen(initialEmail: email)),
              );
            },
            child: const Text('Log in'),
          ),
        ],
      ),
    );
  }

  Future<void> _sendPasswordReset(String email) async {
    setState(() => _isLoading = true);
    try {
      await context.read<AuthProvider>().sendPasswordResetEmail(email);
      if (!mounted) return;
      // Same message whether or not the address has an account.
      ScaffoldMessenger.of(context).showAppSnackBar(
        SnackBar(
          content: const Text(
            'If an account exists for this email, a password reset link has '
            'been sent. No email? Please contact support.',
          ),
          backgroundColor: AppColors.primaryGreen,
          duration: const Duration(seconds: 5),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showAppSnackBar(
        SnackBar(
          content: Text(
            e is ApiException ? e.message : 'Could not send the reset email. Please try again.',
          ),
          backgroundColor: AppColors.error,
        ),
      );
    } finally {
      if (mounted) setState(() => _isLoading = false);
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
              padding: const EdgeInsets.fromLTRB(24, 32, 24, 24),
              child: Shake(trigger: _shakeCount, child: Form(
                key: _formKey,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Logo
                    Entrance(offsetY: 12, child: Center(
                      child: SizedBox(
                        height: 90,
                        child: Image.asset(
                          'assets/images/logo.png',
                          fit: BoxFit.contain,
                          errorBuilder: (c, e, s) => Icon(
                            Icons.person_add,
                            size: 64,
                            color: AppColors.primaryGreen,
                          ),
                        ),
                      ),
                    )),
                    const SizedBox(height: 12),

                    // App name
                    Text(
                      'BagsakAni',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 30,
                        fontWeight: FontWeight.w700,
                        color: AppColors.primaryGreen,
                      ),
                    ),
                    const SizedBox(height: 10),

                    // Screen title
                    Text(
                      'Create account',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w700,
                        color: AppColors.primaryText,
                      ),
                    ),
                    const SizedBox(height: 24),

                    // Account type
                    _AccountTypeSelector(
                      selected: _role,
                      enabled: !_isLoading,
                      onChanged: (role) => setState(() => _role = role),
                    ),
                    const SizedBox(height: 20),

                    // Name
                    TextFormField(
                      controller: _nameController,
                      style: TextStyle(color: AppColors.primaryText),
                      decoration: InputDecoration(
                        labelText: 'Name',
                        prefixIcon: Icon(
                          Icons.person_outline,
                          color: AppColors.primaryGreen,
                        ),
                        filled: true,
                        fillColor: AppColors.inputBackground,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 14,
                        ),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: BorderSide(color: AppColors.border),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: BorderSide(color: AppColors.border),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: BorderSide(
                            color: AppColors.primaryGreen,
                            width: 2,
                          ),
                        ),
                        errorBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: BorderSide(color: AppColors.error),
                        ),
                        focusedErrorBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: BorderSide(
                            color: AppColors.error,
                            width: 2,
                          ),
                        ),
                        hintStyle: TextStyle(color: AppColors.secondaryText),
                      ),
                      validator: _validateName,
                    ),
                    const SizedBox(height: 16),

                    // Email
                    TextFormField(
                      controller: _emailController,
                      focusNode: _emailFocus,
                      keyboardType: TextInputType.emailAddress,
                      style: TextStyle(color: AppColors.primaryText),
                      decoration: InputDecoration(
                        labelText: 'Email',
                        prefixIcon: Icon(
                          Icons.email_outlined,
                          color: AppColors.primaryGreen,
                        ),
                        filled: true,
                        fillColor: AppColors.inputBackground,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 14,
                        ),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: BorderSide(color: AppColors.border),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: BorderSide(color: AppColors.border),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: BorderSide(
                            color: AppColors.primaryGreen,
                            width: 2,
                          ),
                        ),
                        errorBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: BorderSide(color: AppColors.error),
                        ),
                        focusedErrorBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: BorderSide(
                            color: AppColors.error,
                            width: 2,
                          ),
                        ),
                        hintStyle: TextStyle(color: AppColors.secondaryText),
                      ),
                      validator: _validateEmail,
                    ),
                    const SizedBox(height: 16),

                    // Password
                    TextFormField(
                      controller: _passwordController,
                      obscureText: _obscurePassword,
                      style: TextStyle(color: AppColors.primaryText),
                      decoration: InputDecoration(
                        labelText: 'Password',
                        // Shown up front so the rule is not a surprise.
                        helperText: 'At least 8 characters, letters and numbers',
                        helperStyle: TextStyle(fontSize: 13, color: AppColors.secondaryText),
                        prefixIcon: Icon(
                          Icons.lock_outline,
                          color: AppColors.primaryGreen,
                        ),
                        suffixIcon: IconButton(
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
                          horizontal: 16,
                          vertical: 14,
                        ),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: BorderSide(color: AppColors.border),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: BorderSide(color: AppColors.border),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: BorderSide(
                            color: AppColors.primaryGreen,
                            width: 2,
                          ),
                        ),
                        errorBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: BorderSide(color: AppColors.error),
                        ),
                        focusedErrorBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: BorderSide(
                            color: AppColors.error,
                            width: 2,
                          ),
                        ),
                        hintStyle: TextStyle(color: AppColors.secondaryText),
                      ),
                      validator: _validatePassword,
                    ),
                    const SizedBox(height: 16),

                    // Confirm password
                    TextFormField(
                      controller: _confirmPasswordController,
                      obscureText: _obscureConfirmPassword,
                      style: TextStyle(color: AppColors.primaryText),
                      decoration: InputDecoration(
                        labelText: 'Type password again',
                        prefixIcon: Icon(
                          Icons.lock_outline,
                          color: AppColors.primaryGreen,
                        ),
                        suffixIcon: IconButton(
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
                          horizontal: 16,
                          vertical: 14,
                        ),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: BorderSide(color: AppColors.border),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: BorderSide(color: AppColors.border),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: BorderSide(
                            color: AppColors.primaryGreen,
                            width: 2,
                          ),
                        ),
                        errorBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: BorderSide(color: AppColors.error),
                        ),
                        focusedErrorBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: BorderSide(
                            color: AppColors.error,
                            width: 2,
                          ),
                        ),
                        hintStyle: TextStyle(color: AppColors.secondaryText),
                      ),
                      validator: _validateConfirmPassword,
                    ),
                    const SizedBox(height: 26),

                    // Register button
                    SizedBox(
                      height: 56,
                      child: PressScale(child: ElevatedButton(
                        onPressed: _isLoading ? null : _submitForm,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.primaryGreen,
                          foregroundColor: AppColors.onPrimary,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                          elevation: 0,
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
                            : const Text(
                                'Create account',
                                style: TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                      )),
                    ),
                    const SizedBox(height: 18),

                    // Bottom link back to Login
                    Wrap(
                      alignment: WrapAlignment.center,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          'Have an account?',
                          style: TextStyle(fontSize: 16, color: AppColors.primaryText),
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
                            'Log in',
                            style: TextStyle(
                              fontSize: 16,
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

/// "I want to" choice between a Buyer and a Seller account. Two large cards
/// (one tap each) with an icon, a name and a short line of text; the selected
/// one gets a green border, tint and check mark, and screen readers hear it
/// as the selected option of a single-choice group.
class _AccountTypeSelector extends StatelessWidget {
  const _AccountTypeSelector({
    required this.selected,
    required this.onChanged,
    this.enabled = true,
  });

  final String selected;
  final ValueChanged<String> onChanged;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final buyer = _AccountTypeCard(
      icon: Icons.shopping_cart_outlined,
      title: 'Buyer',
      description: 'Buy products from local sellers',
      selected: selected == AccountRole.buyer,
      onTap: enabled ? () => onChanged(AccountRole.buyer) : null,
    );
    final seller = _AccountTypeCard(
      icon: Icons.storefront_outlined,
      title: 'Seller',
      description: 'Sell your products on BagsakAni',
      selected: selected == AccountRole.seller,
      onTap: enabled ? () => onChanged(AccountRole.seller) : null,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          header: true,
          child: Text(
            'I want to',
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w700,
              color: AppColors.primaryText,
            ),
          ),
        ),
        const SizedBox(height: 10),
        LayoutBuilder(
          builder: (context, constraints) {
            // Side by side when there is room; stacked on narrow phones or
            // with large text, so the descriptions never get squeezed.
            final textScale = MediaQuery.textScalerOf(context).scale(1);
            if (constraints.maxWidth < 340 || textScale > 1.3) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [buyer, const SizedBox(height: 12), seller],
              );
            }
            return IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(child: buyer),
                  const SizedBox(width: 12),
                  Expanded(child: seller),
                ],
              ),
            );
          },
        ),
        if (selected == AccountRole.seller) ...[
          const SizedBox(height: 10),
          Text(
            'After signing up, you will add your farm or shop details for '
            'verification before you can start selling.',
            style: TextStyle(fontSize: 14, color: AppColors.secondaryText, height: 1.35),
          ),
        ],
      ],
    );
  }
}

class _AccountTypeCard extends StatelessWidget {
  const _AccountTypeCard({
    required this.icon,
    required this.title,
    required this.description,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String description;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final Color accent = selected ? AppColors.primaryGreen : AppColors.secondaryText;
    return Semantics(
      button: true,
      inMutuallyExclusiveGroup: true,
      checked: selected,
      selected: selected,
      label: '$title account. $description',
      excludeSemantics: true,
      child: Material(
        color: selected
            ? AppColors.primaryGreen.withValues(alpha: 0.10)
            : AppColors.inputBackground,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(
            color: selected ? AppColors.primaryGreen : AppColors.border,
            width: selected ? 2 : 1,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 96),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 14, 12, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(icon, size: 30, color: accent),
                      const Spacer(),
                      Icon(
                        selected ? Icons.check_circle : Icons.radio_button_unchecked,
                        size: 24,
                        color: accent,
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                      color: selected ? AppColors.primaryGreen : AppColors.primaryText,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    description,
                    style: TextStyle(fontSize: 14, color: AppColors.secondaryText, height: 1.3),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
