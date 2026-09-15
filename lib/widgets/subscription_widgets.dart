import 'package:flutter/material.dart';

import '../screens/seller/subscription_screen.dart';
import '../services/api_service.dart';
import '../utils/subscription_errors.dart';

/// BagSakAni palette used by the subscription UI.
class PlanColors {
  const PlanColors._();
  static const Color darkGreen = Color(0xFF175B2A);
  static const Color lightGreen = Color(0xFFEAF4EB);
  static const Color textDark = Color(0xFF26352B);
  static const Color softText = Color(0xFF6B756E);
  static const Color border = Color(0xFFD9E5DC);
  static const Color gold = Color(0xFF8A6A12);
  static const Color goldBg = Color(0xFFFDF3D6);
  static const Color amber = Color(0xFFB45309);
  static const Color amberBg = Color(0xFFFFF7ED);
}

/// "Verified seller" — shown only when the backend reports the seller passed
/// admin verification. It never depends on the subscription plan.
class VerifiedSellerBadge extends StatelessWidget {
  final bool compact;
  const VerifiedSellerBadge({super.key, this.compact = false});

  @override
  Widget build(BuildContext context) {
    final icon = Icon(Icons.verified_rounded, size: compact ? 14 : 16, color: const Color(0xFF1E88E5));
    if (compact) return Tooltip(message: 'Verified seller', child: icon);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        icon,
        const SizedBox(width: 3),
        const Text(
          'Verified',
          style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFF1E88E5)),
        ),
      ],
    );
  }
}

/// Small chip such as "Featured", "Promoted", "Pre-order", "New Harvest".
class ListingChip extends StatelessWidget {
  final String label;
  final IconData icon;
  final Color color;
  final Color background;

  const ListingChip({
    super.key,
    required this.label,
    required this.icon,
    this.color = PlanColors.gold,
    this.background = PlanColors.goldBg,
  });

  const ListingChip.featured({super.key})
      : label = 'Featured',
        icon = Icons.star_rounded,
        color = PlanColors.gold,
        background = PlanColors.goldBg;

  const ListingChip.promoted({super.key})
      : label = 'Promoted',
        icon = Icons.trending_up_rounded,
        color = PlanColors.darkGreen,
        background = PlanColors.lightGreen;

  const ListingChip.preorder({super.key})
      : label = 'Pre-order',
        icon = Icons.event_available_rounded,
        color = PlanColors.amber,
        background = PlanColors.amberBg;

  const ListingChip.newHarvest({super.key})
      : label = 'New Harvest',
        icon = Icons.eco_rounded,
        color = PlanColors.darkGreen,
        background = PlanColors.lightGreen;

  const ListingChip.overLimit({super.key})
      : label = 'Hidden: over plan limit',
        icon = Icons.visibility_off_outlined,
        color = const Color(0xFFB91C1C),
        background = const Color(0xFFFEF2F2);

  @override
  Widget build(BuildContext context) {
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
              style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: color),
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
                child: Text(label, style: const TextStyle(fontSize: 12.5, color: PlanColors.textDark)),
              ),
              Text(
                limit <= 0 ? 'Not included' : '$used / $limit${suffix == null ? '' : ' $suffix'}',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: full ? const Color(0xFFB91C1C) : PlanColors.textDark,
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
                backgroundColor: PlanColors.border,
                color: full ? const Color(0xFFB91C1C) : PlanColors.darkGreen,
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
      backgroundColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      title: Text(
        pending ? 'Awaiting approval' : title,
        style: const TextStyle(color: PlanColors.darkGreen, fontWeight: FontWeight.bold, fontSize: 18),
      ),
      content: Text(message, style: const TextStyle(color: PlanColors.textDark, fontSize: 14)),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext),
          child: const Text('Close', style: TextStyle(color: PlanColors.softText)),
        ),
        if (upgrade)
          ElevatedButton(
            onPressed: () {
              Navigator.pop(dialogContext);
              Navigator.push(context, MaterialPageRoute(builder: (_) => const SubscriptionScreen()));
            },
            style: ElevatedButton.styleFrom(backgroundColor: PlanColors.darkGreen, foregroundColor: Colors.white),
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
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: PlanColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.lock_outline, size: 18, color: PlanColors.softText),
              const SizedBox(width: 6),
              Expanded(
                child: Text(title,
                    style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: PlanColors.textDark)),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(color: PlanColors.goldBg, borderRadius: BorderRadius.circular(20)),
                child: Text(requiredPlan.toUpperCase(),
                    style: const TextStyle(fontSize: 9.5, fontWeight: FontWeight.w800, color: PlanColors.gold)),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(message, style: const TextStyle(fontSize: 13, color: PlanColors.softText, height: 1.4)),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton(
              onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const SubscriptionScreen())),
              style: ElevatedButton.styleFrom(
                backgroundColor: PlanColors.darkGreen,
                foregroundColor: Colors.white,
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
