import 'package:flutter/material.dart';

import '../../../services/seller_verification_service.dart';
import '../../../theme/app_colors.dart';
import 'verification_widgets.dart';

import 'package:bagsak_ani/theme/app_tokens.dart';
/// Step 4: every automated check is done and the verification waits for an
/// admin. Passing the checks never makes the seller verified by itself.
class VerificationResultScreen extends StatelessWidget {
  final SellerVerificationState state;

  const VerificationResultScreen({super.key, required this.state});

  @override
  Widget build(BuildContext context) {
    final pending = state.isPending;
    return VerificationScaffold(
      title: 'Verification submitted',
      step: 3,
      bottom: VerificationPrimaryButton(
        key: const ValueKey('verification_done'),
        label: 'Done',
        onPressed: () => Navigator.pop(context),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: Container(
              width: 96,
              height: 96,
              decoration: BoxDecoration(color: AppColors.successSoft, shape: BoxShape.circle),
              child: Icon(
                pending ? Icons.hourglass_top_rounded : Icons.check_circle_rounded,
                size: 56,
                color: AppColors.success,
              ),
            ),
          ),
          const SizedBox(height: AppSpace.lg),
          Text(
            pending ? 'Thank you! Your verification is under review.' : 'Your verification was sent.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: AppTextSize.headline, fontWeight: FontWeight.bold, color: AppColors.primaryText),
          ),
          const SizedBox(height: AppSpace.sm),
          Text(
            'A BagsakAni admin will review your checks. We will send you a notification when they are done. '
            'You can keep selling in the meantime.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: AppTextSize.bodyLarge, color: AppColors.secondaryText, height: 1.45),
          ),
          const SizedBox(height: AppSpace.xl),
          VerificationChecklist(state: state),
        ],
      ),
    );
  }
}
