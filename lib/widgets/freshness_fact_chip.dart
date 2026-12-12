import 'package:flutter/material.dart';

import '../localization/l10n.dart';
import '../models/product.dart';

/// "Harvested yesterday" / "Caught 4 hours ago": the freshness fact a buyer
/// can trust, from the date the seller gave (not from an AI guess).
/// Null when the listing has no such date, or the date is in the future
/// (a pre-order shows its own label).
String? freshnessFactText(Product p, {DateTime? now}) {
  final at = now ?? DateTime.now();
  final caught = p.caughtAt ?? (p.freshnessFact == 'CATCH_TIME' ? p.harvestedAt : null);
  if (caught != null) {
    final local = caught.toLocal();
    if (local.isAfter(at.add(const Duration(minutes: 5)))) return null;
    final hours = at.difference(local).inHours;
    if (hours < 1) return l10n.freshCaughtJustNow;
    if (hours < 24) return l10n.freshCaughtHoursAgo(hours);
    return l10n.freshCaughtDaysAgo(hours ~/ 24);
  }
  if (p.freshnessFact == 'LIVE_ANIMAL') return null;
  final harvested = (p.harvestedAt ?? p.harvestDate)?.toLocal();
  if (harvested == null) return null;
  final today = DateTime(at.year, at.month, at.day);
  final day = DateTime(harvested.year, harvested.month, harvested.day);
  final days = today.difference(day).inDays;
  if (days < 0) return null;
  if (days == 0) return l10n.freshHarvestedToday;
  if (days == 1) return l10n.freshHarvestedYesterday;
  return l10n.freshHarvestedDaysAgo(days);
}

/// The big freshness line on product cards and the product page.
class FreshnessFactChip extends StatelessWidget {
  const FreshnessFactChip({super.key, required this.product, this.now, this.large = false});

  final Product product;
  final DateTime? now;
  final bool large;

  @override
  Widget build(BuildContext context) {
    final text = freshnessFactText(product, now: now);
    if (text == null) return const SizedBox.shrink();
    final isFish = product.caughtAt != null || product.freshnessFact == 'CATCH_TIME';
    final color = Theme.of(context).colorScheme.primary;
    return Container(
      key: const ValueKey('freshness-fact'),
      padding: EdgeInsets.symmetric(horizontal: large ? 12 : 8, vertical: large ? 6 : 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(isFish ? Icons.set_meal_rounded : Icons.eco_rounded, size: large ? 20 : 15, color: color),
          const SizedBox(width: 4),
          Flexible(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                text,
                maxLines: 1,
                softWrap: false,
                style: TextStyle(
                  fontWeight: FontWeight.w700,
                  fontSize: large ? 16 : 12,
                  color: color,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
