import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../services/phone_verification_controller.dart';
import '../../theme/app_colors.dart';
import '../seller/verification/verification_widgets.dart';

import 'package:bagsak_ani/theme/app_tokens.dart';

/// "Verify your phone number": the 6-digit code Firebase texted.
///
/// Pops with `true` once Firebase accepted the code and BagsakAni recorded
/// the number -- also when Android confirmed it automatically while this
/// screen was open. Pops with `false` for "Change number".
class PhoneOtpScreen extends StatefulWidget {
  final PhoneVerificationController controller;
  final String title;
  final int? step;

  const PhoneOtpScreen({super.key, required this.controller, required this.title, this.step});

  @override
  State<PhoneOtpScreen> createState() => _PhoneOtpScreenState();
}

class _PhoneOtpScreenState extends State<PhoneOtpScreen> {
  final _codeController = TextEditingController();
  String? _info;
  bool _closed = false;

  PhoneVerificationController get _phone => widget.controller;

  @override
  void initState() {
    super.initState();
    _phone.addListener(_onChange);
  }

  @override
  void dispose() {
    _phone.removeListener(_onChange);
    _codeController.dispose();
    super.dispose();
  }

  void _onChange() {
    if (!mounted) return;
    if (_phone.isVerified && !_closed) {
      _closed = true;
      Navigator.pop(context, true);
      return;
    }
    setState(() {});
  }

  Future<void> _verify() async {
    if (_phone.isBusy) return;
    FocusScope.of(context).unfocus();
    setState(() => _info = null);
    final ok = await _phone.verifyCode(_codeController.text);
    if (!mounted || ok) return;
    if (!_phone.hasCode) _codeController.clear();
  }

  Future<void> _resend() async {
    setState(() => _info = null);
    _codeController.clear();
    final result = await _phone.resendCode();
    if (!mounted) return;
    if (result == PhoneCodeRequest.codeSent) {
      setState(() => _info = 'We sent a new code to ${_phone.maskedNumber}.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final verifying = _phone.isVerifying;
    final codeComplete = _codeController.text.trim().length == 6;
    final resendLabel = _phone.resendIn > 0 ? 'Resend Code in ${_phone.resendIn}s' : 'Resend Code';

    return VerificationScaffold(
      title: widget.title,
      step: widget.step,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Icon(Icons.sms_outlined, size: 56, color: AppColors.primaryGreen),
          const SizedBox(height: AppSpace.md),
          Text(
            'Verify your phone number',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: AppTextSize.headline, fontWeight: FontWeight.bold, color: AppColors.primaryText),
          ),
          const SizedBox(height: AppSpace.sm),
          Text(
            'We sent a 6-digit verification code to',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: AppTextSize.body, color: AppColors.secondaryText, height: 1.4),
          ),
          const SizedBox(height: AppSpace.xs),
          Text(
            _phone.maskedNumber,
            key: const ValueKey('otp_masked_number'),
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: AppTextSize.title, fontWeight: FontWeight.w700, color: AppColors.primaryText),
          ),
          const SizedBox(height: AppSpace.lg),
          if (_phone.error != null) ...[
            VerificationNotice(
              key: const ValueKey('otp_error'),
              icon: Icons.error_outline_rounded,
              title: _phone.error!,
              tone: NoticeTone.error,
            ),
            const SizedBox(height: AppSpace.md),
          ] else if (_info != null) ...[
            VerificationNotice(icon: Icons.mark_chat_read_outlined, title: _info!, tone: NoticeTone.success),
            const SizedBox(height: AppSpace.md),
          ],
          TextField(
            key: const ValueKey('otp_field'),
            controller: _codeController,
            enabled: !verifying,
            autofocus: true,
            keyboardType: TextInputType.number,
            maxLength: 6,
            textAlign: TextAlign.center,
            autofillHints: const [AutofillHints.oneTimeCode],
            style: const TextStyle(fontSize: AppTextSize.display, letterSpacing: 10, fontWeight: FontWeight.bold),
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            decoration: phoneInputDecoration('••••••'),
            onChanged: (value) {
              if (_phone.error != null) _phone.clearError();
              setState(() {});
              // Six digits typed (or filled from the SMS): check right away.
              if (value.trim().length == 6) _verify();
            },
            onSubmitted: (_) => _verify(),
          ),
          const SizedBox(height: AppSpace.lg),
          VerificationPrimaryButton(
            key: const ValueKey('verify_code'),
            label: verifying ? 'Verifying…' : 'Verify Code',
            icon: Icons.check_rounded,
            onPressed: verifying || !codeComplete ? null : _verify,
          ),
          if (verifying) ...[
            const SizedBox(height: AppSpace.md),
            LinearProgressIndicator(minHeight: 4, color: AppColors.primaryGreen, backgroundColor: AppColors.border),
          ],
          const SizedBox(height: AppSpace.md),
          // Wraps on narrow phones and with large text.
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 4,
            children: [
              TextButton(
                key: const ValueKey('resend_code'),
                onPressed: _phone.canResend ? _resend : null,
                child: Text(resendLabel, style: const TextStyle(fontSize: AppTextSize.body, fontWeight: FontWeight.w600)),
              ),
              TextButton(
                key: const ValueKey('change_number'),
                onPressed: verifying ? null : () => Navigator.pop(context, false),
                child: const Text('Change number', style: TextStyle(fontSize: AppTextSize.body)),
              ),
            ],
          ),
          if (_phone.resendLimitReached && _phone.resendIn == 0)
            Text(
              'You have asked for several codes. If none arrived, please try again later.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: AppTextSize.small, color: AppColors.secondaryText),
            ),
        ],
      ),
    );
  }
}

/// The verification screens' filled, rounded input.
InputDecoration phoneInputDecoration(String hint) => InputDecoration(
      hintText: hint,
      counterText: '',
      filled: true,
      fillColor: AppColors.inputBackground,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppRadius.md),
        borderSide: BorderSide(color: AppColors.border),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppRadius.md),
        borderSide: BorderSide(color: AppColors.border),
      ),
    );
