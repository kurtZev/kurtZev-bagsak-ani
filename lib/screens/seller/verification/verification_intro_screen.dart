import 'package:flutter/material.dart';

import '../../../services/seller_verification_service.dart';
import '../../../theme/app_colors.dart';
import 'verification_widgets.dart';

import 'package:bagsak_ani/theme/app_tokens.dart';
import 'package:bagsak_ani/localization/l10n.dart';
/// What verification involves, what to have ready, and what BagsakAni keeps.
class VerificationIntroScreen extends StatefulWidget {
  final VerificationFlow flow;
  final SellerVerificationState state;

  const VerificationIntroScreen({super.key, required this.flow, required this.state});

  @override
  State<VerificationIntroScreen> createState() => _VerificationIntroScreenState();
}

class _VerificationIntroScreenState extends State<VerificationIntroScreen> {
  bool _starting = false;
  String? _error;

  Future<void> _begin() async {
    setState(() {
      _starting = true;
      _error = null;
    });
    try {
      final state = await widget.flow.service.start();
      if (!mounted) return;
      final next = screenForCurrentStep(state, widget.flow);
      if (next == null) {
        // Already submitted or verified elsewhere: show the status instead.
        Navigator.pop(context);
        return;
      }
      Navigator.pushReplacement(context, MaterialPageRoute(builder: (_) => next));
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _starting = false;
        _error = verificationErrorMessage(e);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final steps = [
      (Icons.badge_outlined, l10n.takeAPhotoOfYourGovernment),
      (Icons.face_retouching_natural_rounded, l10n.takeASelfieSoWeCan),
      (Icons.verified_user_outlined, l10n.aBagsakaniAdminReviewsAndApproves),
    ];
    return VerificationScaffold(
      title: l10n.sellerVerification,
      bottom: VerificationPrimaryButton(
        key: const ValueKey('begin_verification'),
        label: _starting ? l10n.starting : l10n.begin,
        icon: Icons.arrow_forward_rounded,
        onPressed: _starting ? null : _begin,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Center(
            child: Container(
              width: 84,
              height: 84,
              decoration: BoxDecoration(color: AppColors.elevatedSurface, shape: BoxShape.circle),
              child: Icon(Icons.verified_user_rounded, size: 46, color: AppColors.primaryGreen),
            ),
          ),
          const SizedBox(height: AppSpace.lg),
          Text(
            l10n.becomeAVerifiedSeller,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: AppTextSize.headline, fontWeight: FontWeight.bold, color: AppColors.primaryText),
          ),
          const SizedBox(height: AppSpace.sm),
          Text(
            l10n.showBuyersThatBagsakaniHasChecked,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: AppTextSize.bodyLarge, color: AppColors.secondaryText, height: 1.4),
          ),
          const SizedBox(height: AppSpace.xl),
          Text(l10n.howItWorks, style: context.text.titleMedium),
          const SizedBox(height: AppSpace.sm),
          for (var i = 0; i < steps.length; i++)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: AppSpace.sm),
              child: Row(
                children: [
                  CircleAvatar(
                    radius: 18,
                    backgroundColor: AppColors.elevatedSurface,
                    child: Icon(steps[i].$1, color: AppColors.primaryGreen, size: 20),
                  ),
                  const SizedBox(width: AppSpace.md),
                  Expanded(
                    child: Text(
                      '${i + 1}. ${steps[i].$2}',
                      style: TextStyle(fontSize: AppTextSize.bodyLarge, color: AppColors.primaryText, height: 1.35),
                    ),
                  ),
                ],
              ),
            ),
          const SizedBox(height: AppSpace.lg),
          VerificationNotice(
            icon: Icons.checklist_rounded,
            title: l10n.haveTheseReady,
            message: l10n.yourPhoneThatCanReceiveText,
          ),
          const SizedBox(height: AppSpace.md),
          VerificationNotice(
            icon: Icons.lock_outline_rounded,
            title: l10n.yourPrivacy,
            message: l10n.yourPhotosAreSentSecurelyTo,
          ),
          if (_error != null) ...[
            const SizedBox(height: AppSpace.md),
            VerificationNotice(icon: Icons.error_outline_rounded, title: _error!, tone: NoticeTone.error),
          ],
        ],
      ),
    );
  }
}
