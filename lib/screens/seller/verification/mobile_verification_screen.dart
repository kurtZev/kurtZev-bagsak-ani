import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../services/seller_verification_service.dart';
import '../../../theme/app_colors.dart';
import 'verification_result_screen.dart';
import 'verification_widgets.dart';

import 'package:bagsak_ani/theme/app_tokens.dart';
/// Step 3: the seller's mobile number, confirmed with a texted code.
///
/// A correct code shows the seller can receive texts on the number. It does
/// not prove who owns the SIM or the ID, and the screen says so.
class MobileVerificationScreen extends StatefulWidget {
  final VerificationFlow flow;
  final SellerVerificationState state;

  const MobileVerificationScreen({super.key, required this.flow, required this.state});

  @override
  State<MobileVerificationScreen> createState() => _MobileVerificationScreenState();
}

class _MobileVerificationScreenState extends State<MobileVerificationScreen> {
  final _numberController = TextEditingController();
  final _codeController = TextEditingController();
  late bool _codeSent = widget.state.verification?.codeSent ?? false;
  late String _maskedNumber = widget.state.verification?.mobileNumberMasked ?? '';
  bool _sending = false;
  bool _verifying = false;
  String? _error;
  String? _info;
  int _resendIn = 0;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    final resendAt = widget.state.verification?.resendAvailableAt;
    if (_codeSent && resendAt != null) {
      _startCountdown(resendAt.difference(DateTime.now()).inSeconds);
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _numberController.dispose();
    _codeController.dispose();
    super.dispose();
  }

  void _startCountdown(int seconds) {
    _timer?.cancel();
    _resendIn = seconds > 0 ? seconds : 0;
    if (_resendIn == 0) return;
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      setState(() => _resendIn--);
      if (_resendIn <= 0) timer.cancel();
    });
  }

  Future<void> _sendCode() async {
    final number = _numberController.text.trim();
    if (number.isEmpty) {
      setState(() => _error = 'Please enter your mobile number.');
      return;
    }
    setState(() {
      _sending = true;
      _error = null;
      _info = null;
    });
    try {
      final (state, resendIn) = await widget.flow.service.sendCode(number);
      if (!mounted) return;
      setState(() {
        _sending = false;
        _codeSent = true;
        _maskedNumber = state.verification?.mobileNumberMasked ?? '';
        _codeController.clear();
        _info = 'We sent a 6-digit code to $_maskedNumber.';
      });
      _startCountdown(resendIn);
    } catch (e) {
      if (!mounted) return;
      final retryAfter = verificationRetryAfter(e);
      setState(() {
        _sending = false;
        _error = verificationErrorMessage(e);
      });
      if (retryAfter != null) _startCountdown(retryAfter);
      _leaveIfFlowEnded(e);
    }
  }

  Future<void> _verifyCode() async {
    final code = _codeController.text.trim();
    if (code.length != 6) {
      setState(() => _error = 'Enter the 6-digit code from the text message.');
      return;
    }
    setState(() {
      _verifying = true;
      _error = null;
      _info = null;
    });
    try {
      final state = await widget.flow.service.verifyCode(code);
      if (!mounted) return;
      _timer?.cancel();
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(builder: (_) => VerificationResultScreen(state: state)),
      );
    } catch (e) {
      if (!mounted) return;
      final code = verificationErrorCode(e);
      setState(() {
        _verifying = false;
        _error = verificationErrorMessage(e);
        if (code == 'CODE_EXPIRED' || code == 'TOO_MANY_ATTEMPTS' || code == 'NO_CODE') {
          // This code can no longer be used: ask for a new one.
          _codeController.clear();
          _resendIn = 0;
          _timer?.cancel();
        }
      });
      _leaveIfFlowEnded(e);
    }
  }

  void _changeNumber() {
    _timer?.cancel();
    setState(() {
      _codeSent = false;
      _resendIn = 0;
      _error = null;
      _info = null;
      _codeController.clear();
    });
  }

  void _leaveIfFlowEnded(Object e) {
    final code = verificationErrorCode(e);
    if (code == 'UNDER_REVIEW' || code == 'ALREADY_VERIFIED' || code == 'NOT_STARTED' ||
        code == 'VERIFICATION_REJECTED' || code == 'WRONG_STEP') {
      Navigator.pop(context);
    }
  }

  InputDecoration _decoration(String hint, {String? prefix}) => InputDecoration(
        hintText: hint,
        prefixText: prefix,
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

  @override
  Widget build(BuildContext context) {
    if (_verifying) {
      return const VerificationScaffold(
        title: 'Mobile number',
        step: 3,
        child: VerificationProcessingView(
          title: 'Submitting your verification…',
          message: 'Checking your code and sending your verification for review.',
        ),
      );
    }

    return VerificationScaffold(
      title: 'Mobile number',
      step: 3,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Icon(Icons.sms_outlined, size: 56, color: AppColors.primaryGreen),
          const SizedBox(height: AppSpace.md),
          Text(
            _codeSent ? 'Enter the code' : 'Verify your mobile number',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: AppTextSize.headline, fontWeight: FontWeight.bold, color: AppColors.primaryText),
          ),
          const SizedBox(height: AppSpace.sm),
          Text(
            _codeSent
                ? 'Type the 6-digit code we texted to $_maskedNumber.'
                : 'We will text a 6-digit code to this number.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: AppTextSize.body, color: AppColors.secondaryText, height: 1.4),
          ),
          const SizedBox(height: AppSpace.lg),
          if (_error != null) ...[
            VerificationNotice(
              key: const ValueKey('mobile_error'),
              icon: Icons.error_outline_rounded,
              title: _error!,
              tone: NoticeTone.error,
            ),
            const SizedBox(height: AppSpace.md),
          ],
          if (_info != null) ...[
            VerificationNotice(icon: Icons.mark_email_read_outlined, title: _info!, tone: NoticeTone.success),
            const SizedBox(height: AppSpace.md),
          ],
          if (!_codeSent) ...[
            Text('Mobile number', style: context.text.titleSmall),
            const SizedBox(height: AppSpace.sm),
            TextField(
              key: const ValueKey('mobile_number_field'),
              controller: _numberController,
              keyboardType: TextInputType.phone,
              maxLength: 16,
              style: const TextStyle(fontSize: AppTextSize.title, letterSpacing: 1),
              inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9+ \-]'))],
              decoration: _decoration('0917 123 4567'),
              onSubmitted: (_) => _sendCode(),
            ),
            const SizedBox(height: AppSpace.lg),
            VerificationPrimaryButton(
              key: const ValueKey('send_code'),
              label: _sending ? 'Sending…' : 'Send code',
              icon: Icons.send_rounded,
              onPressed: _sending || _resendIn > 0 ? null : _sendCode,
            ),
            if (_resendIn > 0) ...[
              const SizedBox(height: AppSpace.sm),
              Text(
                'You can request a code in $_resendIn s.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: AppTextSize.body, color: AppColors.secondaryText),
              ),
            ],
          ] else ...[
            TextField(
              key: const ValueKey('otp_field'),
              controller: _codeController,
              keyboardType: TextInputType.number,
              maxLength: 6,
              textAlign: TextAlign.center,
              autofillHints: const [AutofillHints.oneTimeCode],
              style: const TextStyle(fontSize: AppTextSize.display, letterSpacing: 10, fontWeight: FontWeight.bold),
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              decoration: _decoration('••••••'),
              onChanged: (_) => setState(() {}),
              onSubmitted: (_) => _verifyCode(),
            ),
            const SizedBox(height: AppSpace.lg),
            VerificationPrimaryButton(
              key: const ValueKey('verify_code'),
              label: 'Verify',
              icon: Icons.check_rounded,
              onPressed: _codeController.text.trim().length == 6 ? _verifyCode : null,
            ),
            const SizedBox(height: AppSpace.md),
            // Wraps on narrow phones and with large text.
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 4,
              children: [
                TextButton(
                  key: const ValueKey('resend_code'),
                  onPressed: _resendIn > 0 || _sending ? null : () => setState(() => _codeSent = false),
                  child: Text(
                    _resendIn > 0 ? 'Resend code in $_resendIn s' : 'Resend code',
                    style: const TextStyle(fontSize: AppTextSize.body, fontWeight: FontWeight.w600),
                  ),
                ),
                TextButton(
                  onPressed: _changeNumber,
                  child: const Text('Change number', style: TextStyle(fontSize: AppTextSize.body)),
                ),
              ],
            ),
          ],
          const SizedBox(height: AppSpace.lg),
          const VerificationNotice(
            icon: Icons.info_outline_rounded,
            title: 'What this confirms',
            message: 'A correct code shows you can receive texts on this number. It does not prove who owns '
                'the SIM or your ID. Your identity is confirmed by the ID and selfie checks and an admin review.',
          ),
        ],
      ),
    );
  }
}
