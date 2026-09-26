import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'login_screen.dart';
import '../home/home_screen.dart';
import '../seller/seller_dashboard_screen.dart';
import '../../services/address_service.dart';
import '../../services/api_service.dart';
import '../../services/auth_provider.dart';
import '../../services/cart_service.dart';
import '../../theme/app_colors.dart';
import '../../widgets/app_snackbar.dart';
import '../../widgets/motion.dart';

/// Shown after sign-up, or when a login needs the email verified first.
/// Firebase sends the link; this screen only resends it and checks whether
/// it was opened, then finishes the login.
class VerifyEmailScreen extends StatefulWidget {
  const VerifyEmailScreen({super.key, required this.email});

  final String email;

  @override
  State<VerifyEmailScreen> createState() => _VerifyEmailScreenState();
}

class _VerifyEmailScreenState extends State<VerifyEmailScreen> {
  static const int _resendCooldownSeconds = 30;

  bool _checking = false;
  bool _resending = false;
  int _cooldown = 0;
  Timer? _cooldownTimer;

  @override
  void dispose() {
    _cooldownTimer?.cancel();
    super.dispose();
  }

  void _showMessage(String message, {bool error = false}) {
    ScaffoldMessenger.of(context).showAppSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: error ? AppColors.error : AppColors.primaryGreen,
        duration: const Duration(seconds: 3),
      ),
    );
  }

  String _errorText(Object e) =>
      e is ApiException ? e.message : 'Something went wrong. Please try again.';

  Future<void> _checkVerified() async {
    setState(() => _checking = true);
    final auth = context.read<AuthProvider>();
    try {
      if (!await auth.refreshEmailVerification()) {
        if (mounted) {
          _showMessage(
            'Your email is not verified yet. Open the link we sent, then try again.',
            error: true,
          );
        }
        return;
      }
      await auth.completeEmailVerification();
      if (!mounted) return;

      try {
        context.read<CartService>().fetchCart();
        addressService.fetchAddresses();
      } catch (_) {}

      _showMessage('Email verified. Welcome to BagsakAni!');
      Navigator.pushAndRemoveUntil(
        context,
        FadeScalePageRoute(
          builder: (_) => auth.isSellerMode && auth.isSeller
              ? const SellerDashboardScreen()
              : const HomeScreen(),
        ),
        (route) => false,
      );
    } catch (e) {
      if (mounted) _showMessage(_errorText(e), error: true);
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  Future<void> _resend() async {
    setState(() => _resending = true);
    try {
      await context.read<AuthProvider>().resendVerificationEmail();
      if (!mounted) return;
      _showMessage('Verification email sent. Check your inbox and spam folder.');
      _startCooldown();
    } catch (e) {
      if (mounted) _showMessage(_errorText(e), error: true);
    } finally {
      if (mounted) setState(() => _resending = false);
    }
  }

  void _startCooldown() {
    _cooldownTimer?.cancel();
    setState(() => _cooldown = _resendCooldownSeconds);
    _cooldownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted || _cooldown <= 1) {
        timer.cancel();
        if (mounted) setState(() => _cooldown = 0);
        return;
      }
      setState(() => _cooldown--);
    });
  }

  Future<void> _backToLogin() async {
    await context.read<AuthProvider>().cancelEmailVerification();
    if (!mounted) return;
    Navigator.pushAndRemoveUntil(
      context,
      FadeScalePageRoute(builder: (_) => const LoginScreen()),
      (route) => false,
    );
  }

  @override
  Widget build(BuildContext context) {
    final busy = _checking || _resending;

    return Scaffold(
      backgroundColor: AppColors.primaryBackground,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 48, 16, 24),
              children: [
                Center(
                  child: Container(
                    width: 96,
                    height: 96,
                    decoration: BoxDecoration(
                      color: AppColors.elevatedSurface,
                      shape: BoxShape.circle,
                    ),
                    child: Icon(Icons.mark_email_unread_outlined, size: 52, color: AppColors.primaryGreen),
                  ),
                ),
                const SizedBox(height: 20),
                Text(
                  'Verify your email',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 24,
                    fontWeight: FontWeight.w800,
                    color: AppColors.primaryGreen,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  'We sent a verification link to',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 16, height: 1.4, color: AppColors.primaryText),
                ),
                Text(
                  widget.email,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 16,
                    height: 1.4,
                    fontWeight: FontWeight.w700,
                    color: AppColors.primaryText,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  'Open the link, then come back and tap the button below.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 14, height: 1.4, color: AppColors.primaryText),
                ),
                const SizedBox(height: 32),
                SizedBox(
                  width: double.infinity,
                  child: PressScale(
                    child: ElevatedButton.icon(
                      onPressed: busy ? null : _checkVerified,
                      icon: _checking
                          ? SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.onPrimary),
                            )
                          : const Icon(Icons.verified_outlined),
                      label: const Text("I've verified my email"),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed: busy || _cooldown > 0 ? null : _resend,
                    icon: const Icon(Icons.refresh_rounded, size: 22),
                    label: Text(
                      _cooldown > 0
                          ? 'Resend verification email (${_cooldown}s)'
                          : 'Resend verification email',
                    ),
                    style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                  ),
                ),
                const SizedBox(height: 8),
                TextButton(
                  onPressed: busy ? null : _backToLogin,
                  child: const Text('Back to login'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
