import 'package:flutter/material.dart';

import '../models/review.dart';

/// Shared palette for every rating surface, taken from the BagSakAni theme.
const Color kStarColor = Color(0xFFE6B84A);
const Color kStarEmptyColor = Color(0xFFD9E5DC);
const Color kReviewDarkGreen = Color(0xFF175B2A);
const Color kReviewTextDark = Color(0xFF26352B);
const Color kReviewSoftText = Color(0xFF6B756E);
const Color kReviewBorder = Color(0xFFD9E5DC);
const Color kReviewLightGreen = Color(0xFFE8F2EC);
const Color kReviewVeryLight = Color(0xFFF3F8F4);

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
          color: rating >= position - 0.5 ? kStarColor : kStarEmptyColor,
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

  const StarRatingSelector({
    super.key,
    required this.rating,
    required this.onChanged,
    this.size = 42,
    this.showLabel = true,
    this.errorText,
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
              label: '$star star${star == 1 ? '' : 's'} — ${kRatingLabels[star]}',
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
                      color: selected ? kStarColor : kStarEmptyColor,
                    ),
                  ),
                ),
              ),
            );
          }),
        ),

        if (showLabel) ...[
          const SizedBox(height: 8),
          Text(
            rating == 0 ? 'Tap a star to rate' : kRatingLabels[rating]!,
            style: TextStyle(
              fontSize: 16,
              fontWeight: rating == 0 ? FontWeight.w500 : FontWeight.w700,
              color: rating == 0 ? kReviewSoftText : kReviewDarkGreen,
            ),
          ),
        ],

        if (errorText != null) ...[
          const SizedBox(height: 6),
          Text(
            errorText!,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 14, color: Color(0xFFB3261E)),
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
    this.padding = const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: const Color(0xFFF2F6E8),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.star_rounded, size: fontSize + 3, color: kStarColor),
          const SizedBox(width: 3),
          Text(
            summary.averageLabel,
            style: TextStyle(
              fontSize: fontSize,
              fontWeight: FontWeight.w700,
              color: const Color(0xFF4A5E46),
            ),
          ),
          if (showCount) ...[
            const SizedBox(width: 4),
            Text(
              summary.reviewCount == 0 ? '(0)' : '(${summary.reviewCount})',
              style: TextStyle(
                fontSize: fontSize - 1,
                color: const Color(0xFF6A756A),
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
                style: const TextStyle(
                  fontSize: 32,
                  fontWeight: FontWeight.w700,
                  color: kReviewTextDark,
                  height: 1.1,
                ),
              ),
              const SizedBox(height: 4),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: StarRatingDisplay(rating: summary.averageRating, size: 18),
              ),
              const SizedBox(height: 4),
              Text(
                summary.countLabel,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 13, color: kReviewSoftText),
              ),
            ],
          ),
        ),

        const SizedBox(width: 14),

        // DISTRIBUTION BARS
        Expanded(
          flex: 3,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var star = 5; star >= 1; star--)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 14,
                        child: Text(
                          '$star',
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: kReviewTextDark,
                          ),
                        ),
                      ),
                      const Icon(Icons.star_rounded, size: 15, color: kStarColor),
                      const SizedBox(width: 6),
                      Expanded(
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(6),
                          child: LinearProgressIndicator(
                            value: summary.fractionFor(star),
                            minHeight: 9,
                            backgroundColor: kReviewVeryLight,
                            valueColor: const AlwaysStoppedAnimation(kStarColor),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      SizedBox(
                        width: 44,
                        child: Text(
                          '${summary.countFor(star)}',
                          textAlign: TextAlign.right,
                          maxLines: 1,
                          style: const TextStyle(fontSize: 13, color: kReviewSoftText),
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
