import 'package:flutter/material.dart';

import '../screens/seller/subscription_screen.dart';
import '../services/api_service.dart';
import '../utils/subscription_errors.dart';
import '../theme/app_colors.dart';

/// "Verified seller" — shown only when the backend reports the seller passed
/// admin verification. It never depends on the subscription plan.
class VerifiedSellerBadge extends StatelessWidget {
  final bool compact;
  const VerifiedSellerBadge({super.key, this.compact = false});

  @override
  Widget build(BuildContext context) {
    final icon = Icon(Icons.verified_rounded, size: compact ? 14 : 16, color: AppColors.brightAccent);
    if (compact) return Tooltip(message: 'Verified seller', child: icon);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        icon,
        const SizedBox(width: 3),
        Text(
          'Verified',
          style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: AppColors.brightAccent),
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

  const ListingChip.featured({super.key})
      : label = 'Featured',
        icon = Icons.star_rounded,
        _tone = _ChipTone.warning;

  const ListingChip.promoted({super.key})
      : label = 'Promoted',
        icon = Icons.trending_up_rounded,
        _tone = _ChipTone.green;

  const ListingChip.preorder({super.key})
      : label = 'Pre-order',
        icon = Icons.event_available_rounded,
        _tone = _ChipTone.warning;

  const ListingChip.newHarvest({super.key})
      : label = 'New Harvest',
        icon = Icons.eco_rounded,
        _tone = _ChipTone.green;

  const ListingChip.overLimit({super.key})
      : label = 'Hidden: over plan limit',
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
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(color: background, borderRadius: BorderRadius.circular(20)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12, color: color),
          const SizedBox(width: 3),
          Flexible(
            child: Text(
              label,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: color),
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
    final ratio = limit <= 0 ? 0.0 : (used / limit).clamp(0.0, 1.0);
    final full = limit > 0 && used >= limit;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(label, style: TextStyle(fontSize: 12.5, color: AppColors.primaryText)),
              ),
              Text(
                limit <= 0 ? 'Not included' : '$used / $limit${suffix == null ? '' : ' $suffix'}',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: full ? AppColors.error : AppColors.primaryText,
                ),
              ),
            ],
          ),
          if (limit > 0) ...[
            const SizedBox(height: 4),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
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
Future<void> showSubscriptionErrorDialog(BuildContext context, Object error, {String title = 'Not available'}) {
  final message = SubscriptionErrors.describe(error);
  final upgrade = SubscriptionErrors.suggestsUpgrade(error);
  final pending = error is ApiException && error.errorCode == SubscriptionErrors.pendingApproval;
  return showDialog<void>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      backgroundColor: AppColors.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      title: Text(
        pending ? 'Awaiting approval' : title,
        style: TextStyle(color: AppColors.primaryGreen, fontWeight: FontWeight.bold, fontSize: 18),
      ),
      content: Text(message, style: TextStyle(color: AppColors.primaryText, fontSize: 14)),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext),
          child: Text('Close', style: TextStyle(color: AppColors.secondaryText)),
        ),
        if (upgrade)
          ElevatedButton(
            onPressed: () {
              Navigator.pop(dialogContext);
              Navigator.push(context, MaterialPageRoute(builder: (_) => const SubscriptionScreen()));
            },
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.primaryGreen, foregroundColor: AppColors.onPrimary),
            child: const Text('View plans'),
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
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.lock_outline, size: 18, color: AppColors.secondaryText),
              const SizedBox(width: 6),
              Expanded(
                child: Text(title,
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.primaryText)),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(color: AppColors.warningSoft, borderRadius: BorderRadius.circular(20)),
                child: Text(requiredPlan.toUpperCase(),
                    style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: AppColors.warning)),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(message, style: TextStyle(fontSize: 13, color: AppColors.secondaryText, height: 1.4)),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton(
              onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const SubscriptionScreen())),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.primaryGreen,
                foregroundColor: AppColors.onPrimary,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
              child: Text('Upgrade to $requiredPlan'),
            ),
          ),
        ],
      ),
    );
  }
}

enum _ChipTone { warning, green, error }
