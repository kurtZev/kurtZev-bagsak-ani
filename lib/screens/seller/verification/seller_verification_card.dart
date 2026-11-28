import 'package:flutter/material.dart';

import '../../../services/seller_verification_service.dart';
import '../../../theme/app_colors.dart';
import 'seller_verification_status_screen.dart';
import 'verification_widgets.dart';

import 'package:bagsak_ani/theme/app_tokens.dart';
import 'package:bagsak_ani/localization/l10n.dart';
/// The Seller Verification section of the seller's profile: the current
/// state in one line, opening the verification status page.
class SellerVerificationCard extends StatefulWidget {
  final VerificationFlow? flow;

  const SellerVerificationCard({super.key, this.flow});

  @override
  State<SellerVerificationCard> createState() => _SellerVerificationCardState();
}

class _SellerVerificationCardState extends State<SellerVerificationCard> {
  late final VerificationFlow _flow = widget.flow ?? VerificationFlow.standard();
  SellerVerificationState? _state;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final state = await _flow.service.loadStatus();
      if (mounted) {
        setState(() {
          _state = state;
          _failed = false;
        });
      }
    } catch (_) {
      // Shown as "tap to check", never as a guessed status.
      if (mounted) setState(() => _failed = true);
    }
  }

  Future<void> _open() async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => SellerVerificationStatusScreen(flow: _flow)),
    );
    if (mounted) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final state = _state;
    final (IconData icon, String line, Color color) = state == null
        ? (
            Icons.shield_outlined,
            _failed ? l10n.tapToCheckYourVerification : l10n.checking,
            AppColors.secondaryText,
          )
        : switch (state.status) {
            SellerVerificationState.approved => (Icons.verified_rounded, l10n.verifiedSeller2, AppColors.success),
            SellerVerificationState.pendingReview => (
                Icons.hourglass_top_rounded,
                l10n.pendingAdminReview,
                AppColors.warning,
              ),
            SellerVerificationState.inProgress => (
                Icons.pending_actions_rounded,
                l10n.verificationInProgressTapToContinue,
                AppColors.primaryGreen,
              ),
            SellerVerificationState.resubmissionRequired => (
                Icons.restart_alt_rounded,
                l10n.resubmissionRequired,
                AppColors.warning,
              ),
            SellerVerificationState.rejected => (Icons.cancel_outlined, l10n.notApproved, AppColors.error),
            _ => (Icons.shield_outlined, l10n.notVerifiedTapToStart, AppColors.secondaryText),
          };

    return Material(
      color: AppColors.surface,
      borderRadius: BorderRadius.circular(AppRadius.lg),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: const ValueKey('seller_verification_card'),
        onTap: _open,
        child: Padding(
          padding: const EdgeInsets.all(AppSpace.lg),
          child: Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(color: AppColors.elevatedSurface, shape: BoxShape.circle),
                child: Icon(icon, color: color, size: 22),
              ),
              const SizedBox(width: AppSpace.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      l10n.sellerVerification,
                      style: TextStyle(fontSize: AppTextSize.bodyLarge, fontWeight: FontWeight.bold, color: AppColors.primaryGreen),
                    ),
                    const SizedBox(height: AppSpace.xs),
                    Text(
                      line,
                      key: const ValueKey('seller_verification_card_status'),
                      style: TextStyle(fontSize: AppTextSize.body, fontWeight: FontWeight.w600, color: color),
                    ),
                  ],
                ),
              ),
              Icon(Icons.chevron_right, color: AppColors.primaryGreen),
            ],
          ),
        ),
      ),
    );
  }
}
