import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'login_screen.dart';
import 'post_auth_navigation.dart';
import '../../services/address_service.dart';
import '../../services/api_service.dart';
import '../../services/auth_provider.dart';
import '../../services/cart_service.dart';
import '../../theme/app_colors.dart';
import '../../widgets/app_snackbar.dart';
import '../../widgets/motion.dart';

import 'package:bagsak_ani/theme/app_tokens.dart';
import 'package:bagsak_ani/localization/l10n.dart';
/// Waits for the user to open the verification link Firebase emailed, to
/// prove the email belongs to them. Shown after sign-up and when an
/// unverified account logs in; the app stays signed in to Firebase meanwhile.
///
/// "I've verified my email" checks Firebase and, once verified, finishes the
/// login ([AuthProvider.completeEmailVerification]); the account gets no
/// session before that.
class VerifyEmailScreen extends StatefulWidget {
  const VerifyEmailScreen({
    super.key,
    required this.email,
    this.linkSent = true,
    this.initialCooldown = 60,
  });

  final String email;

  /// False when the verification email could not be sent; the user is
  /// offered to send one.
  final bool linkSent;

  /// Seconds before another email may be requested.
  final int initialCooldown;

  @override
  State<VerifyEmailScreen> createState() => _VerifyEmailScreenState();
}

class _VerifyEmailScreenState extends State<VerifyEmailScreen> with WidgetsBindingObserver {
  bool _checking = false;
  bool _resending = false;

  int _cooldown = 0;
  Timer? _cooldownTimer;
  String? _error;
  late String _status;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (widget.linkSent) {
      _status = l10n.weSentAVerificationLinkTo;
      _cooldown = widget.initialCooldown;
      _runCooldownTimer();
    } else {
      _status = l10n.weCouldNotSendTheEmail;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _cooldownTimer?.cancel();
    super.dispose();
  }

  /// Coming back from the mail app: check quietly whether the link was opened.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _continue(quiet: true);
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

  /// A message for the user; never includes server internals.
  String _messageFor(Object e) {
    if (e is NetworkException) {
      return l10n.networkErrorPleaseCheckYourConnection;
    }
    if (e is EmailVerificationRequired) {
      return l10n.yourEmailIsNotVerifiedYet;
    }
    if (e is ApiException) {
      if (e.statusCode == 429) return l10n.tooManyRequestsPleaseWaitA2;
      return e.message;
    }
    return l10n.somethingWentWrongPleaseTryAgain;
  }

  /// [quiet]: an automatic check (app resumed) that shows nothing while the
  /// email is still unverified.
  Future<void> _continue({bool quiet = false}) async {
    if (_checking || _resending || !mounted) return;
    setState(() {
      _checking = true;
      if (!quiet) _error = null;
    });
    final auth = context.read<AuthProvider>();

    try {
      await auth.completeEmailVerification(widget.email);
      if (!mounted) return;

      try {
        context.read<CartService>().fetchCart();
        addressService.fetchAddresses();
      } catch (_) {}

      _showMessage(l10n.emailVerifiedWelcomeToBagsakani);
      openAccountHome(Navigator.of(context), auth);
    } catch (e) {
      if (!mounted) return;
      if (quiet && e is EmailVerificationRequired) return;
      setState(() => _error = _messageFor(e));
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  Future<void> _resend() async {
    if (_checking || _resending || _cooldown > 0) return;
    setState(() {
      _resending = true;
      _error = null;
    });
    try {
      await context.read<AuthProvider>().resendVerificationEmail();
      if (!mounted) return;
      setState(() => _status = l10n.weSentANewVerificationLink);
      _startCooldown(widget.initialCooldown);
      _showMessage(l10n.aNewLinkIsOnIts);
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = _messageFor(e));
    } finally {
      if (mounted) setState(() => _resending = false);
    }
  }

  void _startCooldown(int seconds) {
    setState(() => _cooldown = seconds < 0 ? 0 : seconds);
    _runCooldownTimer();
  }

  void _runCooldownTimer() {
    _cooldownTimer?.cancel();
    if (_cooldown <= 0) return;
    _cooldownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted || _cooldown <= 1) {
        timer.cancel();
        if (mounted) setState(() => _cooldown = 0);
        return;
      }
      setState(() => _cooldown--);
    });
  }

  Future<void> _leave() async {
    final navigator = Navigator.of(context);
    await context.read<AuthProvider>().cancelEmailVerification();
    navigator.pushAndRemoveUntil(
      FadeScalePageRoute(builder: (_) => LoginScreen(initialEmail: widget.email)),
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
              padding: const EdgeInsets.fromLTRB(AppSpace.lg, 48, AppSpace.lg, AppSpace.xl),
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
                const SizedBox(height: AppSpace.xl),
                Text(
                  l10n.verifyYourEmail,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: AppTextSize.headline,
                    fontWeight: FontWeight.w800,
                    color: AppColors.primaryGreen,
                  ),
                ),
                const SizedBox(height: AppSpace.sm),
                Text(
                  _status,
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: AppTextSize.bodyLarge, height: 1.4, color: AppColors.primaryText),
                ),
                Text(
                  widget.email,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: AppTextSize.bodyLarge,
                    height: 1.4,
                    fontWeight: FontWeight.w700,
                    color: AppColors.primaryText,
                  ),
                ),
                const SizedBox(height: AppSpace.sm),
                Text(
                  l10n.openTheLinkInThatEmail,
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: AppTextSize.body, height: 1.4, color: AppColors.primaryText),
                ),
                if (_error != null) ...[
                  const SizedBox(height: AppSpace.lg),
                  Text(
                    _error!,
                    key: const Key('verify_email_error'),
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: AppTextSize.body, height: 1.4, color: AppColors.error),
                  ),
                ],
                const SizedBox(height: AppSpace.xl),
                SizedBox(
                  width: double.infinity,
                  child: PressScale(
                    child: ElevatedButton.icon(
                      onPressed: busy ? null : _continue,
                      icon: _checking
                          ? SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.onPrimary),
                            )
                          : const Icon(Icons.verified_outlined),
                      label: Text(l10n.iVeVerifiedMyEmail),
                    ),
                  ),
                ),
                const SizedBox(height: AppSpace.md),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed: busy || _cooldown > 0 ? null : _resend,
                    icon: _resending
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.refresh_rounded, size: 22),
                    label: Text(_cooldown > 0 ? l10n.resendEmailS(_cooldown) : l10n.resendEmail),
                    style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                  ),
                ),
                const SizedBox(height: AppSpace.sm),
                TextButton(
                  onPressed: busy ? null : _leave,
                  child: Text(l10n.backToLogin),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
