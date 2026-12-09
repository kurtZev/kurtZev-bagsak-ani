import 'package:flutter/material.dart';

import '../config/feature_flags.dart';

import '../screens/seller/subscription_screen.dart';
import '../services/api_service.dart';
import '../utils/subscription_errors.dart';
import '../theme/app_colors.dart';

import 'package:bagsak_ani/theme/app_tokens.dart';
import 'package:bagsak_ani/localization/l10n.dart';
/// "Verified seller" — shown only when the backend reports the seller passed
/// admin verification. It never depends on the subscription plan.
class VerifiedSellerBadge extends StatelessWidget {
  final bool compact;
  const VerifiedSellerBadge({super.key, this.compact = false});

  @override
  Widget build(BuildContext context) {
    final icon = Icon(Icons.verified_rounded, size: compact ? 14 : 16, color: AppColors.brightAccent);
    if (compact) return Tooltip(message: l10n.verifiedSeller, child: icon);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        icon,
        const SizedBox(width: AppSpace.xs),
        Text(
          l10n.verified,
          style: TextStyle(fontSize: AppTextSize.caption, fontWeight: FontWeight.w700, color: AppColors.brightAccent),
        ),
      ],
    );
  }
}

/// Small chip such as "Featured", "Promoted", "Pre-order", "New Harvest".
class ListingChip extends StatelessWidget {
  final String label;
  final IconData icon;
  final _ChipTone _tone;

  const ListingChip({
    super.key,
    required this.label,
    required this.icon,
  }) : _tone = _ChipTone.warning;

  ListingChip.featured({super.key})
      : label = l10n.featured,
        icon = Icons.star_rounded,
        _tone = _ChipTone.warning;

  ListingChip.promoted({super.key})
      : label = l10n.promoted,
        icon = Icons.trending_up_rounded,
        _tone = _ChipTone.green;

  ListingChip.preorder({super.key})
      : label = l10n.preOrder,
        icon = Icons.event_available_rounded,
        _tone = _ChipTone.warning;

  ListingChip.newHarvest({super.key})
      : label = l10n.newHarvest2,
        icon = Icons.eco_rounded,
        _tone = _ChipTone.green;

  ListingChip.overLimit({super.key})
      : label = l10n.hiddenOverPlanLimit,
        icon = Icons.visibility_off_outlined,
        _tone = _ChipTone.error;

  @override
  Widget build(BuildContext context) {
    final (color, background) = switch (_tone) {
      _ChipTone.warning => (AppColors.warning, AppColors.warningSoft),
      _ChipTone.green => (AppColors.primaryGreen, AppColors.elevatedSurface),
      _ChipTone.error => (AppColors.error, AppColors.errorSoft),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: AppSpace.sm, vertical: AppSpace.xs),
      decoration: BoxDecoration(color: background, borderRadius: BorderRadius.circular(AppRadius.xl)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12, color: color),
          const SizedBox(width: AppSpace.xs),
          Flexible(
            child: Text(
              label,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: AppTextSize.caption, fontWeight: FontWeight.w700, color: color),
            ),
          ),
        ],
      ),
    );
  }
}

/// A "Products: 42 / 50" style usage row with a progress bar.
class UsageMeter extends StatelessWidget {
  final String label;
  final int used;
  final int limit;
  final String? suffix;

  const UsageMeter({super.key, required this.label, required this.used, required this.limit, this.suffix});

  @override
  Widget build(BuildContext context) {
    // Plan limits are hidden while paid plans are off.
    if (!FeatureFlags.subscriptions) return const SizedBox.shrink();
    final ratio = limit <= 0 ? 0.0 : (used / limit).clamp(0.0, 1.0);
    final full = limit > 0 && used >= limit;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpace.xs),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(label, style: TextStyle(fontSize: AppTextSize.small, color: AppColors.primaryText)),
              ),
              Text(
                limit <= 0 ? l10n.notIncluded : '$used / $limit${suffix == null ? '' : ' $suffix'}',
                style: TextStyle(
                  fontSize: AppTextSize.small,
                  fontWeight: FontWeight.w700,
                  color: full ? AppColors.error : AppColors.primaryText,
                ),
              ),
            ],
          ),
          if (limit > 0) ...[
            const SizedBox(height: AppSpace.xs),
            ClipRRect(
              borderRadius: BorderRadius.circular(AppRadius.xs),
              child: LinearProgressIndicator(
                value: ratio,
                minHeight: 6,
                backgroundColor: AppColors.border,
                color: full ? AppColors.error : AppColors.primaryGreen,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Shows the server's reason for refusing a gated action, with an upgrade
/// route when upgrading would help. Never shows raw server errors.
Future<void> showSubscriptionErrorDialog(BuildContext context, Object error, {String? title}) {
  final message = SubscriptionErrors.describe(error);
  final upgrade = SubscriptionErrors.suggestsUpgrade(error);
  final pending = error is ApiException && error.errorCode == SubscriptionErrors.pendingApproval;
  return showDialog<void>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      backgroundColor: AppColors.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.lg)),
      title: Text(
        pending ? l10n.awaitingApproval : (title ?? l10n.notAvailable),
        style: context.text.titleLarge!.copyWith(color: AppColors.primaryGreen),
      ),
      content: Text(message, style: context.text.bodyMedium),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext),
          child: Text(l10n.close, style: TextStyle(color: AppColors.secondaryText)),
        ),
        if (upgrade)
          ElevatedButton(
            onPressed: () {
              Navigator.pop(dialogContext);
              Navigator.push(context, MaterialPageRoute(builder: (_) => const SubscriptionScreen()));
            },
            style: ElevatedButton.styleFrom(foregroundColor: AppColors.onPrimary),
            child: Text(l10n.viewPlans),
          ),
      ],
    ),
  );
}

/// Inline locked-feature card used inside seller tools screens.
class LockedFeatureCard extends StatelessWidget {
  final String title;
  final String message;
  final String requiredPlan;

  const LockedFeatureCard({super.key, required this.title, required this.message, this.requiredPlan = 'Pro'});

  @override
  Widget build(BuildContext context) {
    // No upsell while paid plans are off.
    if (!FeatureFlags.subscriptions) return const SizedBox.shrink();
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(AppSpace.lg),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.lock_outline, size: 18, color: AppColors.secondaryText),
              const SizedBox(width: AppSpace.sm),
              Expanded(
                child: Text(title,
                    style: TextStyle(fontSize: AppTextSize.body, fontWeight: FontWeight.w700, color: AppColors.primaryText)),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: AppSpace.sm, vertical: AppSpace.xxs),
                decoration: BoxDecoration(color: AppColors.warningSoft, borderRadius: BorderRadius.circular(AppRadius.xl)),
                child: Text(requiredPlan.toUpperCase(),
                    style: TextStyle(fontSize: AppTextSize.caption, fontWeight: FontWeight.w800, color: AppColors.warning)),
              ),
            ],
          ),
          const SizedBox(height: AppSpace.sm),
          Text(message, style: TextStyle(fontSize: AppTextSize.small, color: AppColors.secondaryText, height: 1.4)),
          const SizedBox(height: AppSpace.md),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton(
              onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const SubscriptionScreen())),
              child: Text(l10n.upgradeTo(requiredPlan)),
            ),
          ),
        ],
      ),
    );
  }
}

enum _ChipTone { warning, green, error }
