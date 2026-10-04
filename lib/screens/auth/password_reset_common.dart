import 'package:flutter/material.dart';

import '../../services/api_service.dart';
import '../../theme/app_colors.dart';

import 'package:bagsak_ani/theme/app_tokens.dart';
/// Pieces shared by the forgot-password screens:
/// ForgotPasswordScreen -> VerifyResetCodeScreen -> ResetPasswordScreen.

/// Name of the ForgotPasswordScreen route, so later steps can return to it.
const String forgotPasswordRouteName = '/forgot-password';

final RegExp _emailPattern = RegExp(r'^[a-zA-Z0-9._%+-]+@[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}$');

String? validateResetEmail(String? value) {
  final email = value?.trim() ?? '';
  if (email.isEmpty) return 'Please enter your email.';
  if (!_emailPattern.hasMatch(email)) return 'Please enter a valid email address.';
  return null;
}

/// [email] with the middle of its name hidden, e.g. `ze*******54@gmail.com`.
String maskEmail(String email) {
  final at = email.indexOf('@');
  if (at <= 0) return email;
  final name = email.substring(0, at);
  final domain = email.substring(at);
  if (name.length <= 4) return '${name[0]}${'*' * (name.length - 1).clamp(1, 4)}$domain';
  return '${name.substring(0, 2)}${'*' * (name.length - 4)}${name.substring(name.length - 2)}$domain';
}

/// The step-1 confirmation. The same words whether or not the email has an
/// account, so the screen never tells who is registered.
const String neutralResetSentMessage = 'If an account exists for this email, a 6-digit code has been sent.';

/// Seconds from a `RESEND_COOLDOWN` refusal, if that is what [e] is.
int? resendRetryAfter(Object e) {
  if (e is ApiException && e.errorCode == 'RESEND_COOLDOWN') {
    final data = e.data;
    final wait = data is Map ? data['retry_after'] : null;
    return wait is num ? wait.toInt() : int.tryParse('$wait');
  }
  return null;
}

/// A message the user can act on; never server internals.
String passwordResetErrorMessage(Object e) {
  if (e is NetworkException) {
    return 'Network error. Please check your connection and try again.';
  }
  if (e is! ApiException) return 'Something went wrong. Please try again.';

  switch (e.errorCode) {
    case 'EMAIL_DELIVERY_FAILED':
      return 'We could not send the verification code right now. Please try again in a few minutes.';
    case 'INVALID_CODE':
      final data = e.data;
      final left = data is Map ? data['attempts_remaining'] : null;
      return left is num
          ? 'That code is not correct. ${left.toInt()} ${left == 1 ? 'try' : 'tries'} left.'
          : 'That code is not correct. Please check it and try again.';
    case 'CODE_EXPIRED':
      return 'This code has expired. Please request a new one.';
    case 'TOO_MANY_ATTEMPTS':
      return 'Too many incorrect attempts. Please request a new code.';
    case 'RESEND_COOLDOWN':
      final wait = resendRetryAfter(e);
      return wait != null
          ? 'Please wait $wait seconds before requesting another code.'
          : 'Please wait a moment before requesting another code.';
    case 'RESET_SESSION_EXPIRED':
      return 'This reset has expired or was already used. Please request a new code.';
    case 'PASSWORDS_DO_NOT_MATCH':
      return 'Passwords do not match.';
    case 'WEAK_PASSWORD':
      // Django's password validators: plain sentences meant for users.
      return e.message.isNotEmpty ? e.message : 'Password is too weak. Please choose a stronger one.';
    case 'PASSWORD_RESET_FAILED':
      return 'We could not reset your password right now. Please try again in a few minutes.';
  }
  final status = e.statusCode ?? 0;
  if (status == 429) return 'Too many requests. Please wait a while and try again.';
  if (status == 400) return 'Please check the information you entered and try again.';
  if (status >= 500 || status == 404) {
    return 'The service is unavailable right now. Please try again later.';
  }
  return 'Something went wrong. Please try again.';
}

/// Goes back to ForgotPasswordScreen, or to the first screen when the flow
/// was opened some other way. Returns true when ForgotPasswordScreen is now
/// on top.
bool popToForgotPassword(NavigatorState navigator) {
  var found = false;
  navigator.popUntil((route) {
    if (route.settings.name == forgotPasswordRouteName) {
      found = true;
      return true;
    }
    return route.isFirst;
  });
  return found;
}

/// Ends the flow: back to the screen that opened ForgotPasswordScreen (the
/// login screen), which receives [email] to prefill.
void finishPasswordReset(NavigatorState navigator, String email) {
  if (popToForgotPassword(navigator)) navigator.pop(email);
}

/// Icon, title and explanation at the top of each step.
class PasswordResetHeader extends StatelessWidget {
  const PasswordResetHeader({
    super.key,
    required this.icon,
    required this.title,
    required this.message,
    this.email,
  });

  final IconData icon;
  final String title;
  final String message;

  /// Shown in bold under [message], e.g. the address the code went to.
  final String? email;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Center(
          child: Container(
            width: 88,
            height: 88,
            decoration: BoxDecoration(color: AppColors.elevatedSurface, shape: BoxShape.circle),
            child: Icon(icon, size: 46, color: AppColors.primaryGreen),
          ),
        ),
        const SizedBox(height: AppSpace.xl),
        Text(
          title,
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: AppTextSize.headline, fontWeight: FontWeight.w800, color: AppColors.primaryGreen),
        ),
        const SizedBox(height: AppSpace.sm),
        Text(
          message,
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: AppTextSize.bodyLarge, height: 1.4, color: AppColors.primaryText),
        ),
        if (email != null)
          Text(
            email!,
            key: const Key('reset_email_label'),
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: AppTextSize.bodyLarge,
              height: 1.4,
              fontWeight: FontWeight.w700,
              color: AppColors.primaryText,
            ),
          ),
      ],
    );
  }
}

/// Inline error under a form, in the error color.
class PasswordResetError extends StatelessWidget {
  const PasswordResetError(this.message, {super.key});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: AppSpace.lg),
      child: Text(
        message,
        key: const Key('password_reset_error'),
        textAlign: TextAlign.center,
        style: TextStyle(fontSize: AppTextSize.body, height: 1.4, color: AppColors.error),
      ),
    );
  }
}

/// A full-width primary button with a spinner while [busy].
class PasswordResetButton extends StatelessWidget {
  const PasswordResetButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.busy = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    return ElevatedButton(
      onPressed: busy ? null : onPressed,
      style: ElevatedButton.styleFrom(minimumSize: const Size.fromHeight(56)),
      child: busy
          ? SizedBox(
              width: 20,
              height: 20,
              child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.onPrimary),
            )
          : Text(label, style: const TextStyle(fontSize: AppTextSize.bodyLarge, fontWeight: FontWeight.w700)),
    );
  }
}

/// The scrolling, width-limited page every step uses, with a back button.
class PasswordResetScaffold extends StatelessWidget {
  const PasswordResetScaffold({super.key, required this.children, this.canGoBack = true});

  final List<Widget> children;
  final bool canGoBack;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.primaryBackground,
      appBar: AppBar(
        backgroundColor: AppColors.primaryBackground,
        foregroundColor: AppColors.primaryGreen,
        elevation: 0,
        scrolledUnderElevation: 0,
        automaticallyImplyLeading: canGoBack,
      ),
      body: SafeArea(
        top: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.sm, AppSpace.lg, AppSpace.xl),
              children: children,
            ),
          ),
        ),
      ),
    );
  }
}
