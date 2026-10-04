import 'package:flutter/material.dart';

import '../models/product.dart';
import '../theme/app_colors.dart';

import 'package:bagsak_ani/theme/app_tokens.dart';
/// Small "✓ Fresh & Verified" chip for buyers.
///
/// Renders nothing unless [Product.hasActiveFreshVerification] is true right
/// now — so REVIEW, NOT_FRESH, INVALID_IMAGE, EXPIRED and PENDING products,
/// and any verification past its 24-hour window, never show it.
class FreshnessBadge extends StatelessWidget {
  final Product product;

  /// Tighter padding and font for product cards.
  final bool compact;

  const FreshnessBadge({super.key, required this.product, this.compact = false});


  @override
  Widget build(BuildContext context) {
    if (!product.hasActiveFreshVerification) return const SizedBox.shrink();

    return Tooltip(
      message: 'AI check of visible appearance, valid for 24 hours. Not a food-safety guarantee.',
      child: Container(
        padding: compact
            ? const EdgeInsets.symmetric(horizontal: AppSpace.sm, vertical: AppSpace.xxs)
            : const EdgeInsets.symmetric(horizontal: AppSpace.sm, vertical: AppSpace.xs),
        decoration: BoxDecoration(
          color: AppColors.primaryGreen,
          borderRadius: BorderRadius.circular(compact ? 6 : 8),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.verified, size: compact ? 12 : 16, color: AppColors.onPrimary),
            SizedBox(width: compact ? 3 : 4),
            Text(
              'Fresh & Verified',
              style: TextStyle(
                color: AppColors.onPrimary,
                fontSize: compact ? 11 : 13,
                fontWeight: FontWeight.bold,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
