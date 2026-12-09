import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../services/auth_provider.dart';
import '../../../services/seller_verification_service.dart';
import '../../../theme/app_colors.dart';
import 'verification_result_screen.dart';
import 'verification_widgets.dart';

import 'package:bagsak_ani/theme/app_tokens.dart';
import 'package:bagsak_ani/localization/l10n.dart';

/// The seller's mobile number. Off for now: the backend only asks for it
/// when SELLER_VERIFICATION_MOBILE_STEP is on, so it has no step number.
///
/// No text message is sent (no paid SMS). The town agriculture office (MAO)
/// confirms the number when it checks the farmer; once the backend says it
/// is confirmed, this step uses that number.
class MobileVerificationScreen extends StatefulWidget {
  final VerificationFlow flow;
  final SellerVerificationState state;

  const MobileVerificationScreen({super.key, required this.flow, required this.state});

  @override
  State<MobileVerificationScreen> createState() => _MobileVerificationScreenState();
}

class _MobileVerificationScreenState extends State<MobileVerificationScreen> {
  bool _busy = false;
  String? _error;

  AuthProvider? get _auth {
    try {
      return Provider.of<AuthProvider>(context, listen: false);
    } on ProviderNotFoundException {
      return null;
    }
  }

  Future<void> _useConfirmedNumber() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final next = await widget.flow.service.confirmMobile();
      if (!mounted) return;
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(
          builder: (_) => screenForCurrentStep(next, widget.flow) ?? VerificationResultScreen(state: next),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      final code = verificationErrorCode(e);
      if (code == 'UNDER_REVIEW' || code == 'ALREADY_VERIFIED' || code == 'NOT_STARTED' ||
          code == 'VERIFICATION_REJECTED' || code == 'WRONG_STEP') {
        Navigator.pop(context);
        return;
      }
      setState(() => _error = verificationErrorMessage(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final auth = _auth;
    final confirmed = auth != null && auth.phoneVerified && auth.phone.isNotEmpty;
    return VerificationScaffold(
      title: l10n.mobileNumber,
      bottom: VerificationPrimaryButton(
        key: const ValueKey('mobile_use_confirmed'),
        label: l10n.continueLabel,
        onPressed: confirmed && !_busy ? _useConfirmedNumber : null,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (auth != null && auth.phone.isNotEmpty) ...[
            Text(
              auth.phone,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: AppTextSize.headline, fontWeight: FontWeight.w800, color: AppColors.primaryText),
            ),
            const SizedBox(height: AppSpace.sm),
            Text(
              confirmed ? l10n.verifiedMobileNumber : l10n.phoneNotCheckedYet,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: AppTextSize.bodyLarge,
                fontWeight: FontWeight.w700,
                color: confirmed ? AppColors.success : AppColors.secondaryText,
              ),
            ),
            const SizedBox(height: AppSpace.lg),
          ],
          VerificationNotice(
            icon: Icons.account_balance_outlined,
            title: l10n.mobileNumber,
            message: l10n.phoneCheckedByTownOffice,
          ),
          if (_error != null) ...[
            const SizedBox(height: AppSpace.md),
            Text(_error!, textAlign: TextAlign.center, style: TextStyle(color: AppColors.error)),
          ],
        ],
      ),
    );
  }
}
