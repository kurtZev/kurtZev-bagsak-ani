import 'package:flutter/material.dart';

import '../models/review.dart';
import '../theme/app_colors.dart';

import 'package:bagsak_ani/theme/app_tokens.dart';
import 'package:bagsak_ani/localization/l10n.dart';

/// Shared palette for every rating surface, taken from the BagsakAni theme.

/// Read-only row of stars, used wherever a rating is displayed.
class StarRatingDisplay extends StatelessWidget {
  final double rating;
  final double size;
  final int starCount;

  const StarRatingDisplay({
    super.key,
    required this.rating,
    this.size = 14,
    this.starCount = 5,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: List.generate(starCount, (index) {
        final position = index + 1;
        final IconData icon;
        if (rating >= position) {
          icon = Icons.star_rounded;
        } else if (rating >= position - 0.5) {
          icon = Icons.star_half_rounded;
        } else {
          icon = Icons.star_border_rounded;
        }
        return Icon(
          icon,
          size: size,
          color: rating >= position - 0.5
              ? AppColors.warning
              : AppColors.border,
        );
      }),
    );
  }
}

/// Interactive 1-5 star selector. The chosen rating is highlighted and its
/// label ("Excellent") is shown underneath.
class StarRatingSelector extends StatelessWidget {
  final int rating;
  final ValueChanged<int> onChanged;
  final double size;
  final bool showLabel;
  final String? errorText;

  /// Star colors. Default to the gold used by [StarRatingDisplay]; the review
  /// form passes the brand green instead.
  final Color? activeColor;
  final Color? inactiveColor;

  const StarRatingSelector({
    super.key,
    required this.rating,
    required this.onChanged,
    this.size = 42,
    this.showLabel = true,
    this.errorText,
    this.activeColor,
    this.inactiveColor,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: List.generate(5, (index) {
            final star = index + 1;
            final selected = star <= rating;

            return Semantics(
              button: true,
              selected: selected,
              label:
                  l10n.text(star, kRatingLabels[star]),
              child: InkResponse(
                onTap: () => onChanged(star),
                radius: size * 0.6,
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: size * 0.06),
                  child: AnimatedScale(
                    duration: const Duration(milliseconds: 140),
                    scale: selected ? 1.0 : 0.92,
                    child: Icon(
                      selected ? Icons.star_rounded : Icons.star_border_rounded,
                      size: size,
                      color: selected
                          ? (activeColor ?? AppColors.warning)
                          : (inactiveColor ?? AppColors.border),
                    ),
                  ),
                ),
              ),
            );
          }),
        ),

        if (showLabel) ...[
          const SizedBox(height: AppSpace.sm),
          Text(
            rating == 0 ? l10n.tapAStarToRate : kRatingLabels[rating]!,
            style: TextStyle(
              fontSize: AppTextSize.bodyLarge,
              fontWeight: rating == 0 ? FontWeight.w500 : FontWeight.w700,
              color: rating == 0
                  ? AppColors.secondaryText
                  : AppColors.primaryGreen,
            ),
          ),
        ],

        if (errorText != null) ...[
          const SizedBox(height: AppSpace.sm),
          Text(
            errorText!,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: AppTextSize.body,
              color: AppColors.error,
            ),
          ),
        ],
      ],
    );
  }
}

/// Compact "⭐ 4.8 (24 reviews)" chip used on shop headers and product cards.
class RatingChip extends StatelessWidget {
  final SellerRatingSummary summary;
  final double fontSize;
  final bool showCount;
  final EdgeInsetsGeometry padding;

  const RatingChip({
    super.key,
    required this.summary,
    this.fontSize = 11,
    this.showCount = true,
    this.padding = const EdgeInsets.symmetric(
      horizontal: AppSpace.sm,
      vertical: AppSpace.xs,
    ),
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: AppColors.elevatedSurface,
        borderRadius: BorderRadius.circular(AppRadius.md),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.star_rounded,
            size: fontSize + 3,
            color: AppColors.warning,
          ),
          const SizedBox(width: AppSpace.xs),
          Text(
            summary.averageLabel,
            style: TextStyle(
              fontSize: fontSize,
              fontWeight: FontWeight.w700,
              color: AppColors.primaryGreen,
            ),
          ),
          if (showCount) ...[
            const SizedBox(width: AppSpace.xs),
            Text(
              summary.reviewCount == 0 ? '(0)' : '(${summary.reviewCount})',
              style: TextStyle(
                fontSize: fontSize - 1,
                color: AppColors.secondaryText,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Average score beside the 5-to-1 star distribution bars.
class RatingBreakdown extends StatelessWidget {
  final SellerRatingSummary summary;

  const RatingBreakdown({super.key, required this.summary});

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        // AVERAGE SCORE — shares the width with the bars, so a long
        // "12,345 reviews" wraps instead of squeezing the bars off-screen.
        Flexible(
          flex: 2,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                summary.averageLabel,
                style: TextStyle(
                  fontSize: AppTextSize.display,
                  fontWeight: FontWeight.w700,
                  color: AppColors.primaryText,
                  height: 1.1,
                ),
              ),
              const SizedBox(height: AppSpace.xs),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: StarRatingDisplay(
                  rating: summary.averageRating,
                  size: 18,
                ),
              ),
              const SizedBox(height: AppSpace.xs),
              Text(
                summary.countLabel,
                textAlign: TextAlign.center,
                style: context.text.bodySmall,
              ),
            ],
          ),
        ),

        const SizedBox(width: AppSpace.lg),

        // DISTRIBUTION BARS
        Expanded(
          flex: 3,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var star = 5; star >= 1; star--)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: AppSpace.xxs),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 14,
                        child: Text(
                          '$star',
                          style: TextStyle(
                            fontSize: AppTextSize.small,
                            fontWeight: FontWeight.w600,
                            color: AppColors.primaryText,
                          ),
                        ),
                      ),
                      Icon(
                        Icons.star_rounded,
                        size: 15,
                        color: AppColors.warning,
                      ),
                      const SizedBox(width: AppSpace.sm),
                      Expanded(
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(AppRadius.sm),
                          child: LinearProgressIndicator(
                            value: summary.fractionFor(star),
                            minHeight: 9,
                            backgroundColor: AppColors.inputBackground,
                            valueColor: AlwaysStoppedAnimation(
                              AppColors.warning,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: AppSpace.sm),
                      SizedBox(
                        width: 44,
                        child: Text(
                          '${summary.countFor(star)}',
                          textAlign: TextAlign.right,
                          maxLines: 1,
                          style: context.text.bodySmall,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
