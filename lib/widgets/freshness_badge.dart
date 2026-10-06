import 'package:flutter/material.dart';

import '../models/product.dart';
import '../theme/app_colors.dart';
import 'motion.dart';
import '../utils/dates.dart';

import 'package:bagsak_ani/theme/app_tokens.dart';

/// How much room a [FreshnessBadge] has.
enum FreshnessBadgeSize {
  /// Stacked "75%" over "Fresh", for the corner of a product photo.
  compact,

  /// One line, "75% Fresh", for list rows and small cards.
  regular,

  /// One larger line, for the product page and the scan result.
  large,
}

/// Background and text color for a freshness level from the backend
/// (`very_fresh` … `not_fresh`). The thresholds live in the backend
/// (`products/freshness_levels.py`); the app only colors the level it is given.
({Color background, Color foreground}) freshnessTone(String? level) {
  switch (level) {
    case 'moderately_fresh':
    case 'less_fresh':
      return (background: AppColors.warning, foreground: AppColors.onStatus);
    case 'not_fresh':
      return (background: AppColors.error, foreground: AppColors.onStatus);
    default: // very_fresh, fresh
      return (background: AppColors.success, foreground: AppColors.onStatus);
  }
}

/// The one freshness badge used on every screen: "75% Fresh", the AI scan's
/// freshness percentage with the backend's label.
///
/// Build it from a product with [FreshnessBadge.forProduct], which renders
/// nothing for a product without a current scan — an unscanned product is
/// never shown as 0% or "Not Fresh". Sellers see [FreshnessNotScannedChip]
/// in that case instead.
class FreshnessBadge extends StatelessWidget {
  final int percentage;
  final String label;
  final String? level;

  /// The scan also earned the 24-hour "Fresh & Verified" status: the AI icon
  /// becomes a verified check.
  final bool verified;

  final FreshnessBadgeSize size;

  /// Scale and fade in once, the label just after the number. Used where a
  /// scan has just finished; lists and the feed show it static.
  final bool animate;

  const FreshnessBadge({
    super.key,
    required this.percentage,
    required this.label,
    this.level,
    this.verified = false,
    this.size = FreshnessBadgeSize.regular,
    this.animate = false,
  });

  /// The badge for [product], or nothing when it has no current scan.
  static Widget forProduct(
    Product product, {
    Key? key,
    FreshnessBadgeSize size = FreshnessBadgeSize.regular,
    bool animate = false,
  }) {
    if (!product.hasFreshnessBadge) return const SizedBox.shrink();
    return FreshnessBadge(
      key: key,
      percentage: product.freshnessPercentage!,
      label: product.freshnessLabel!,
      level: product.freshnessLevel,
      verified: product.hasActiveFreshVerification,
      size: size,
      animate: animate,
    );
  }

  @override
  Widget build(BuildContext context) {
    final tone = freshnessTone(level);
    final (double iconSize, double numberSize, double labelSize, EdgeInsets padding, double radius) =
        switch (size) {
      FreshnessBadgeSize.compact => (
          11.0, 14.0, 10.0,
          const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
          AppRadius.sm,
        ),
      FreshnessBadgeSize.regular => (
          13.0, AppTextSize.small, AppTextSize.caption,
          const EdgeInsets.symmetric(horizontal: AppSpace.sm, vertical: 3),
          AppRadius.sm,
        ),
      FreshnessBadgeSize.large => (
          18.0, 20.0, AppTextSize.body,
          const EdgeInsets.symmetric(horizontal: AppSpace.md, vertical: AppSpace.xs + 2),
          AppRadius.md,
        ),
    };
    final icon = Icon(
      verified ? Icons.verified : Icons.document_scanner_outlined,
      size: iconSize,
      color: tone.foreground,
    );
    final number = Text(
      '$percentage%',
      style: TextStyle(
        color: tone.foreground,
        fontSize: numberSize,
        fontWeight: FontWeight.w800,
        height: 1.1,
      ),
    );

    Widget build(double labelOpacity) {
      final labelText = Opacity(
        opacity: labelOpacity,
        child: Text(
          label,
          maxLines: 1,
          softWrap: false,
          style: TextStyle(
            color: tone.foreground,
            fontSize: labelSize,
            fontWeight: FontWeight.w600,
            height: 1.1,
          ),
        ),
      );
      final content = size == FreshnessBadgeSize.compact
          ? Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Row(mainAxisSize: MainAxisSize.min, children: [icon, const SizedBox(width: 3), number]),
                labelText,
              ],
            )
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                icon,
                SizedBox(width: size == FreshnessBadgeSize.large ? 6 : 4),
                number,
                SizedBox(width: size == FreshnessBadgeSize.large ? 6 : 4),
                labelText,
              ],
            );
      return Container(
        padding: padding,
        decoration: BoxDecoration(
          color: tone.background,
          borderRadius: BorderRadius.circular(radius),
        ),
        child: content,
      );
    }

    final Widget badge = animate && !AppMotion.reduced(context)
        ? TweenAnimationBuilder<double>(
            tween: Tween(begin: 0, end: 1),
            duration: const Duration(milliseconds: 520),
            builder: (context, t, _) {
              final pop = AppMotion.ease.transform((t / 0.6).clamp(0.0, 1.0));
              final labelIn = Curves.easeOut.transform(((t - 0.45) / 0.55).clamp(0.0, 1.0));
              return Opacity(
                opacity: pop,
                child: Transform.scale(scale: 0.85 + 0.15 * pop, child: build(labelIn)),
              );
            },
          )
        : build(1);

    return Semantics(
      label: '$percentage% $label. AI freshness assessment'
          '${verified ? ', Fresh and Verified' : ''}.',
      excludeSemantics: true,
      child: Tooltip(
        message: 'AI check of the photo\'s visible freshness. Not a food-safety guarantee.',
        child: badge,
      ),
    );
  }
}

/// Seller-only marker for a product without a current freshness scan.
/// Buyers simply see no badge.
class FreshnessNotScannedChip extends StatelessWidget {
  const FreshnessNotScannedChip({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: AppSpace.sm, vertical: 3),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(AppRadius.sm),
        border: Border.all(color: AppColors.inputBorder),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.document_scanner_outlined, size: 13, color: AppColors.secondaryText),
          const SizedBox(width: AppSpace.xs),
          Text(
            'Not scanned',
            style: TextStyle(
              color: AppColors.secondaryText,
              fontSize: AppTextSize.caption,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

/// "Freshness Assessment" panel for the product page: the percentage, a
/// meter, a plain-language sentence and when the scan was made. Renders
/// nothing for a product without a current scan.
class FreshnessAssessmentCard extends StatelessWidget {
  final Product product;

  const FreshnessAssessmentCard({super.key, required this.product});

  @override
  Widget build(BuildContext context) {
    if (!product.hasFreshnessBadge) return const SizedBox.shrink();
    final percentage = product.freshnessPercentage!;
    final label = product.freshnessLabel!;
    final tone = freshnessTone(product.freshnessLevel);
    final scannedAt = product.freshnessScannedAt;

    return Container(
      key: const Key('freshnessAssessmentCard'),
      width: double.infinity,
      padding: const EdgeInsets.all(AppSpace.md),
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
              Icon(Icons.document_scanner_outlined, size: 18, color: AppColors.primaryGreen),
              const SizedBox(width: AppSpace.sm),
              Text(
                'Freshness Assessment',
                style: TextStyle(
                  fontSize: AppTextSize.body,
                  fontWeight: FontWeight.w700,
                  color: AppColors.primaryText,
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpace.md),
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Text(
                '$percentage%',
                style: TextStyle(
                  fontSize: 28,
                  fontWeight: FontWeight.w800,
                  color: AppColors.primaryText,
                  height: 1,
                ),
              ),
              const SizedBox(width: AppSpace.md),
              Expanded(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(AppRadius.pill),
                  child: LinearProgressIndicator(
                    value: percentage / 100,
                    minHeight: 8,
                    color: tone.background,
                    backgroundColor: AppColors.elevatedSurface,
                    semanticsLabel: 'Freshness',
                    semanticsValue: '$percentage%',
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpace.sm),
          Text(
            'This product was assessed as $label based on the latest AI freshness scan of its photo.',
            style: TextStyle(fontSize: AppTextSize.small, color: AppColors.primaryText),
          ),
          if (product.hasActiveFreshVerification) ...[
            const SizedBox(height: AppSpace.xs),
            Row(
              children: [
                Icon(Icons.verified, size: 15, color: AppColors.success),
                const SizedBox(width: AppSpace.xs),
                Flexible(
                  child: Text(
                    'Fresh & Verified',
                    style: TextStyle(
                      fontSize: AppTextSize.small,
                      fontWeight: FontWeight.w700,
                      color: AppColors.success,
                    ),
                  ),
                ),
              ],
            ),
          ],
          if (scannedAt != null) ...[
            const SizedBox(height: AppSpace.xs),
            Text(
              'Scanned on: ${formatDateTime(scannedAt)}',
              key: const Key('freshnessScannedOn'),
              style: TextStyle(fontSize: AppTextSize.caption, color: AppColors.secondaryText),
            ),
          ],
          const SizedBox(height: AppSpace.xs),
          Text(
            'Based on the photo\'s visible appearance only. Not a food-safety guarantee.',
            style: TextStyle(fontSize: AppTextSize.caption, color: AppColors.secondaryText),
          ),
        ],
      ),
    );
  }
}
