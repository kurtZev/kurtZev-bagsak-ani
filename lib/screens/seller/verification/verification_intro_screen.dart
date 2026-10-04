import 'package:flutter/material.dart';

import '../../../services/seller_verification_service.dart';
import '../../../theme/app_colors.dart';
import 'verification_widgets.dart';

import 'package:bagsak_ani/theme/app_tokens.dart';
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
    const steps = [
      (Icons.badge_outlined, 'Take a photo of your government ID'),
      (Icons.face_retouching_natural_rounded, 'Take a selfie so we can match it to your ID'),
      (Icons.sms_outlined, 'Enter the code we text to your mobile number'),
      (Icons.verified_user_outlined, 'A BagsakAni admin reviews and approves'),
    ];
    return VerificationScaffold(
      title: 'Seller Verification',
      bottom: VerificationPrimaryButton(
        key: const ValueKey('begin_verification'),
        label: _starting ? 'Starting…' : 'Begin',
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
            'Become a Verified Seller',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: AppTextSize.headline, fontWeight: FontWeight.bold, color: AppColors.primaryText),
          ),
          const SizedBox(height: AppSpace.sm),
          Text(
            'Show buyers that BagsakAni has checked who you are. It takes about 5 minutes.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: AppTextSize.bodyLarge, color: AppColors.secondaryText, height: 1.4),
          ),
          const SizedBox(height: AppSpace.xl),
          Text('How it works', style: context.text.titleMedium),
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
          const VerificationNotice(
            icon: Icons.checklist_rounded,
            title: 'Have these ready',
            message: '• A valid Philippine government ID (not expired)\n'
                '• A bright place to take photos\n'
                '• Your phone that can receive text messages',
          ),
          const SizedBox(height: AppSpace.md),
          const VerificationNotice(
            icon: Icons.lock_outline_rounded,
            title: 'Your privacy',
            message: 'Your photos are sent securely to BagsakAni and checked by our ID verification partner. '
                'BagsakAni deletes your ID photo once your selfie has been compared and does not keep your '
                'selfie. We keep only the results.',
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
