import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../services/auth_provider.dart';
import '../../services/phone_verification_controller.dart';
import '../../theme/app_colors.dart';
import '../../utils/ph_mobile.dart';
import '../seller/verification/verification_widgets.dart';
import 'phone_otp_screen.dart';

import 'package:bagsak_ani/theme/app_tokens.dart';

/// Called once the number is verified and saved by BagsakAni. Moves on and
/// returns null, or returns a message to show (the user can try again).
typedef PhoneVerifiedCallback = Future<String?> Function(BuildContext context, String phoneNumber);

/// Enter a Philippine mobile number and tap "Send Code"; Firebase Phone
/// Authentication texts a code, checked on [PhoneOtpScreen].
///
/// Used by the seller verification (its first step) and by the profile.
/// When the account's number is already verified ([verifiedNumber], as the
/// backend reported it) the screen offers to continue with it instead.
class PhoneVerificationScreen extends StatefulWidget {
  final String title;
  final int? step;
  final String? initialNumber;
  final String? verifiedNumber;
  final PhoneVerifiedCallback onVerified;
  final String continueLabel;
  final Widget? footer;

  /// Tests pass a controller with a fake Firebase; by default it talks to
  /// Firebase and confirms through [AuthProvider.confirmFirebasePhone].
  final PhoneVerificationController Function()? createController;

  const PhoneVerificationScreen({
    super.key,
    required this.title,
    required this.onVerified,
    this.step,
    this.initialNumber,
    this.verifiedNumber,
    this.continueLabel = 'Continue',
    this.footer,
    this.createController,
  });

  @override
  State<PhoneVerificationScreen> createState() => _PhoneVerificationScreenState();
}

class _PhoneVerificationScreenState extends State<PhoneVerificationScreen> {
  late final PhoneVerificationController _phone;
  late final TextEditingController _numberController;
  late String? _verified = normalizePhMobile(widget.verifiedNumber);
  bool _changing = false;
  bool _continuing = false;
  String? _continueError;

  @override
  void initState() {
    super.initState();
    _phone = widget.createController?.call() ??
        PhoneVerificationController(confirmWithServer: context.read<AuthProvider>().confirmFirebasePhone);
    _phone.addListener(_onChange);
    _numberController = TextEditingController(text: _displayNumber(widget.initialNumber));
  }

  @override
  void dispose() {
    _phone.removeListener(_onChange);
    _phone.dispose();
    _numberController.dispose();
    super.dispose();
  }

  void _onChange() {
    if (mounted) setState(() {});
  }

  /// `0917 123 4567` for a Philippine mobile number; anything else as is.
  static String _displayNumber(String? number) {
    final normalized = normalizePhMobile(number);
    if (normalized == null) return (number ?? '').trim();
    final local = '0${normalized.substring(3)}';
    return '${local.substring(0, 4)} ${local.substring(4, 7)} ${local.substring(7)}';
  }

  Future<void> _sendCode() async {
    if (_phone.isBusy) return;
    FocusScope.of(context).unfocus();
    final result = await _phone.sendCode(_numberController.text);
    if (!mounted) return;
    switch (result) {
      case PhoneCodeRequest.failed:
        return;
      case PhoneCodeRequest.verified:
        await _finish();
      case PhoneCodeRequest.codeSent:
        final verified = await Navigator.push<bool>(
          context,
          MaterialPageRoute(
            builder: (_) => PhoneOtpScreen(controller: _phone, title: widget.title, step: widget.step),
          ),
        );
        if (!mounted) return;
        // Also covers Android confirming the number after the code screen closed.
        if (verified == true || _phone.isVerified) await _finish();
    }
  }

  Future<void> _finish() async {
    setState(() {
      _verified = _phone.verifiedNumber;
      _changing = false;
    });
    await _continue();
  }

  Future<void> _continue() async {
    final number = _verified;
    if (number == null || _continuing) return;
    setState(() {
      _continuing = true;
      _continueError = null;
    });
    final error = await widget.onVerified(context, number);
    if (!mounted) return;
    setState(() {
      _continuing = false;
      _continueError = error;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_continuing) {
      return VerificationScaffold(
        title: widget.title,
        step: widget.step,
        child: const VerificationProcessingView(
          title: 'Saving your verified number…',
          message: 'Your phone number is verified. We are saving it to your BagsakAni account.',
        ),
      );
    }
    final verified = _verified;
    return VerificationScaffold(
      title: widget.title,
      step: widget.step,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (verified != null && !_changing) ..._verifiedView(verified) else ..._entryView(),
          if (widget.footer != null) ...[
            const SizedBox(height: AppSpace.lg),
            widget.footer!,
          ],
        ],
      ),
    );
  }

  List<Widget> _verifiedView(String number) => [
        Icon(Icons.verified_rounded, size: 56, color: AppColors.success),
        const SizedBox(height: AppSpace.md),
        Text(
          'Your phone number is verified',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: AppTextSize.headline, fontWeight: FontWeight.bold, color: AppColors.primaryText),
        ),
        const SizedBox(height: AppSpace.sm),
        Text(
          maskPhMobile(number),
          key: const ValueKey('verified_number'),
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: AppTextSize.title, fontWeight: FontWeight.w700, color: AppColors.primaryText),
        ),
        const SizedBox(height: AppSpace.lg),
        if (_continueError != null) ...[
          VerificationNotice(
            key: const ValueKey('phone_continue_error'),
            icon: Icons.error_outline_rounded,
            title: _continueError!,
            tone: NoticeTone.error,
          ),
          const SizedBox(height: AppSpace.md),
        ],
        VerificationPrimaryButton(
          key: const ValueKey('continue_with_number'),
          label: widget.continueLabel,
          icon: Icons.arrow_forward_rounded,
          onPressed: _continue,
        ),
        const SizedBox(height: AppSpace.md),
        VerificationSecondaryButton(
          key: const ValueKey('use_different_number'),
          label: 'Use a different number',
          onPressed: () => setState(() {
            _changing = true;
            _continueError = null;
            _numberController.clear();
          }),
        ),
      ];

  List<Widget> _entryView() {
    final sending = _phone.isSending;
    return [
      Icon(Icons.sms_outlined, size: 56, color: AppColors.primaryGreen),
      const SizedBox(height: AppSpace.md),
      Text(
        'Verify your phone number',
        textAlign: TextAlign.center,
        style: TextStyle(fontSize: AppTextSize.headline, fontWeight: FontWeight.bold, color: AppColors.primaryText),
      ),
      const SizedBox(height: AppSpace.sm),
      Text(
        'We will text a 6-digit code to your mobile number.',
        textAlign: TextAlign.center,
        style: TextStyle(fontSize: AppTextSize.body, color: AppColors.secondaryText, height: 1.4),
      ),
      const SizedBox(height: AppSpace.lg),
      if (_phone.error != null) ...[
        VerificationNotice(
          key: const ValueKey('phone_error'),
          icon: Icons.error_outline_rounded,
          title: _phone.error!,
          tone: NoticeTone.error,
        ),
        const SizedBox(height: AppSpace.md),
      ],
      Text('Mobile number', style: context.text.titleSmall),
      const SizedBox(height: AppSpace.sm),
      TextField(
        key: const ValueKey('mobile_number_field'),
        controller: _numberController,
        enabled: !sending,
        keyboardType: TextInputType.phone,
        maxLength: 16,
        autofillHints: const [AutofillHints.telephoneNumber],
        style: const TextStyle(fontSize: AppTextSize.title, letterSpacing: 1),
        inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9+ \-]'))],
        decoration: phoneInputDecoration('0917 123 4567'),
        onChanged: (_) => _phone.clearError(),
        onSubmitted: (_) => _sendCode(),
      ),
      const SizedBox(height: AppSpace.xs),
      Text(
        'Philippine mobile numbers only, for example 0917 123 4567.',
        style: TextStyle(fontSize: AppTextSize.small, color: AppColors.secondaryText),
      ),
      const SizedBox(height: AppSpace.lg),
      VerificationPrimaryButton(
        key: const ValueKey('send_code'),
        label: sending ? 'Sending…' : 'Send Code',
        icon: Icons.send_rounded,
        onPressed: sending ? null : _sendCode,
      ),
      if (_changing) ...[
        const SizedBox(height: AppSpace.sm),
        TextButton(
          onPressed: sending ? null : () => setState(() => _changing = false),
          child: const Text('Keep my verified number', style: TextStyle(fontSize: AppTextSize.body)),
        ),
      ],
    ];
  }
}
