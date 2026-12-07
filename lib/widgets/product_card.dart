import 'subscription_widgets.dart';
import 'package:flutter/material.dart';

import '../models/buyer_requirements.dart';
import '../models/product.dart';
import '../services/api_service.dart';
import 'freshness_badge.dart';
import 'product_options_sheet.dart';
import '../theme/app_colors.dart';
import 'motion.dart';
import 'skeleton/skeleton.dart';

import 'package:bagsak_ani/theme/app_tokens.dart';
import 'package:bagsak_ani/utils/peso.dart';
import 'package:bagsak_ani/localization/l10n.dart';
class ProductCard extends StatelessWidget {
  final Product product;

  /// When set, the photo flies into the product page's gallery on open. The
  /// screen that opens the page passes the same tag to [ProductDetailScreen];
  /// it must be unique on the screen (e.g. include the grid index).
  final Object? heroTag;

  const ProductCard({super.key, required this.product, this.heroTag});

  Widget _buildImage(String? imageSource) {
    if (imageSource == null || imageSource.trim().isEmpty) {
      return Center(
        child: Icon(Icons.image_outlined, size: 40, color: AppColors.secondaryText),
      );
    }

    final trimmed = imageSource.trim();

    // Check if network URL
    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(AppRadius.md),
        child: Image.network(
          trimmed,
          frameBuilder: skeletonImageFrameBuilder,
          fit: BoxFit.cover,
          errorBuilder: (context, error, stackTrace) => Center(
            child: Icon(Icons.image_outlined, size: 40, color: AppColors.secondaryText),
          ),
        ),
      );
    }

    // Check if backend media path e.g. /media/products/...
    if (trimmed.startsWith('/media/') || trimmed.startsWith('media/')) {
      final fullUrl = trimmed.startsWith('/')
          ? '${ApiService.baseUrl}$trimmed'
          : '${ApiService.baseUrl}/$trimmed';
      return ClipRRect(
        borderRadius: BorderRadius.circular(AppRadius.md),
        child: Image.network(
          fullUrl,
          frameBuilder: skeletonImageFrameBuilder,
          fit: BoxFit.cover,
          errorBuilder: (context, error, stackTrace) => Center(
            child: Icon(Icons.image_outlined, size: 40, color: AppColors.secondaryText),
          ),
        ),
      );
    }

    // Asset image
    return ClipRRect(
      borderRadius: BorderRadius.circular(AppRadius.md),
      child: Image.asset(
        trimmed,
        fit: BoxFit.cover,
        errorBuilder: (context, error, stackTrace) => Center(
          child: Icon(Icons.image_outlined, size: 40, color: AppColors.secondaryText),
        ),
      ),
    );
  }

  /// "Meets your needs" or "Partial: over budget", set only when the buyer
  /// stated requirements on the feed. Confirmed is shown only for the
  /// server's CONFIRMED; anything else is never labelled a match.
  Widget? _buildRequirementMatch() {
    final isConfirmed = product.requirementMatch == RequirementMatch.confirmed;
    if (!isConfirmed && product.requirementMatch != RequirementMatch.partial) return null;

    final color = isConfirmed ? AppColors.success : AppColors.warning;
    final label = isConfirmed
        ? l10n.matchConfirmed
        : l10n.matchPartial(product.unmetRequirements.map(unmetRequirementLabel).join(', '));
    return Tooltip(
      message: label,
      child: Row(
        key: Key(isConfirmed ? 'matchConfirmed' : 'matchPartial'),
        children: [
          Icon(isConfirmed ? Icons.check_circle : Icons.error_outline, size: 14, color: color),
          const SizedBox(width: AppSpace.xxs),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: color, fontSize: AppTextSize.caption, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final requirementMatch = _buildRequirementMatch();
    // Cards fade up into place when they first appear; cards that arrive
    // together (a page of results) follow each other by a few ms.
    return Entrance(
      stagger: true,
      child: Card(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.md)),
      elevation: 2,
      child: Padding(
        padding: const EdgeInsets.all(AppSpace.sm),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Container(
                width: double.infinity,
                decoration: BoxDecoration(
                  color: AppColors.inputBackground,
                  borderRadius: BorderRadius.circular(AppRadius.md),
                ),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (heroTag != null && !AppMotion.reduced(context))
                      Hero(tag: heroTag!, child: _buildImage(product.image))
                    else
                      _buildImage(product.image),
                    // Distance (bottom-left) and the freshness badge
                    // (bottom-right) share one row, so on a narrow card they
                    // shrink instead of overlapping.
                    if (product.formattedDistance != null || product.hasFreshnessBadge)
                      Positioned(
                        bottom: 6,
                        left: 6,
                        right: 6,
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          mainAxisAlignment: product.formattedDistance != null
                              ? MainAxisAlignment.spaceBetween
                              : MainAxisAlignment.end,
                          children: [
                            if (product.formattedDistance != null)
                              Flexible(
                                child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  alignment: Alignment.bottomLeft,
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(horizontal: AppSpace.sm, vertical: AppSpace.xs),
                                    decoration: BoxDecoration(
                                      color: AppColors.shadow.withAlpha(165),
                                      borderRadius: BorderRadius.circular(AppRadius.sm),
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(Icons.location_on, size: 13, color: AppColors.onPrimary),
                                        const SizedBox(width: AppSpace.xxs),
                                        Text(
                                          product.formattedDistance!,
                                          style: TextStyle(color: AppColors.onPrimary, fontSize: AppTextSize.caption, fontWeight: FontWeight.w600),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            // "75% Fresh" from the latest AI scan; nothing when unscanned.
                            if (product.hasFreshnessBadge)
                              Flexible(
                                child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  alignment: Alignment.bottomRight,
                                  child: FreshnessBadge.forProduct(product, size: FreshnessBadgeSize.compact),
                                ),
                              ),
                          ],
                        ),
                      ),
                    // 🔥 Bagsak Presyo flame badge (top-left)
                    if (product.hasActiveBagsakPresyo)
                      Positioned(
                        top: 6,
                        left: 6,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: AppSpace.sm, vertical: AppSpace.xxs),
                          decoration: BoxDecoration(
                            color: AppColors.warning,
                            borderRadius: BorderRadius.circular(AppRadius.sm),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.local_fire_department_rounded, size: 14, color: AppColors.onStatus),
                              const SizedBox(width: AppSpace.xxs),
                              Text(
                                product.discountPercentString,
                                style: TextStyle(
                                  color: AppColors.onStatus,
                                  fontSize: AppTextSize.caption,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    // Featured by a Pro/Premium seller (the server also ranks it first).
                    if (product.isFeatured)
                      Positioned(
                        top: 6,
                        right: 6,
                        child: ListingChip.featured(),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: AppSpace.sm),
            Text(
              product.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontWeight: FontWeight.w700,
                fontSize: AppTextSize.body,
                color: AppColors.primaryText,
              ),
            ),
            if (product.seller.isNotEmpty)
            Row(
              children: [
                Flexible(
                  child: Text(
                    product.seller,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: AppColors.secondaryText, fontSize: AppTextSize.caption),
                  ),
                ),
                if (product.sellerIsVerified) ...[
                  const SizedBox(width: AppSpace.xs),
                  const VerifiedSellerBadge(compact: true),
                ],
              ],
            ),
            // The match line takes the place of the listing tag, so a card
            // never grows a line taller than the grid allows.
            if (requirementMatch != null)
              requirementMatch
            else if (product.isPreorder || product.isNewHarvest || product.bulkPrices.isNotEmpty)
              Text(
                product.isPreorder
                    ? l10n.preOrder
                    : product.isNewHarvest
                        ? l10n.newHarvest
                        : l10n.bulkDiscount,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: AppColors.warning, fontSize: AppTextSize.caption, fontWeight: FontWeight.w700),
              ),
            const SizedBox(height: AppSpace.sm),
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                // Price — Bagsak price over the struck-through original when
                // active. Prices scale down rather than truncate: a clipped
                // amount is worse than a slightly smaller one.
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        // "₱45 / tali": the unit of sale is part of the
                        // price, and is left off only when the seller never
                        // set one. A deal is in Bagsak Presyo orange, the
                        // same as everywhere else, never error red.
                        child: Text.rich(
                          TextSpan(
                            text: formatPeso(product.currentEffectivePrice),
                            children: [
                              if ((product.unit ?? '').trim().isNotEmpty)
                                TextSpan(
                                  text: ' / ${product.unit!.trim()}',
                                  style: TextStyle(
                                    fontSize: AppTextSize.small,
                                    fontWeight: FontWeight.w500,
                                    color: AppColors.secondaryText,
                                  ),
                                ),
                            ],
                          ),
                          maxLines: 1,
                          style: TextStyle(
                            fontSize: AppTextSize.bodyLarge,
                            fontWeight: FontWeight.w800,
                            color: product.currentEffectivePrice < product.price
                                ? AppColors.warning
                                : AppColors.primaryText,
                          ),
                        ),
                      ),
                      if (product.currentEffectivePrice < product.price)
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Text(
                            formatPeso((product.originalPrice ?? product.price)),
                            maxLines: 1,
                            style: TextStyle(
                              fontSize: AppTextSize.caption,
                              color: AppColors.secondaryText,
                              decoration: TextDecoration.lineThrough,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: AppSpace.xs),
                // 🛒 Add to cart — the cart icon is familiar at a glance and
                // leaves room for the price on a narrow two-column grid.
                Semantics(
                  button: true,
                  label: l10n.addToCart(product.name),
                  excludeSemantics: true,
                  child: Tooltip(
                    message: l10n.addToCart2,
                    child: PressScale(
                      pressedScale: 0.9,
                      child: Material(
                      color: AppColors.primaryGreen,
                      borderRadius: BorderRadius.circular(AppRadius.md),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(AppRadius.md),
                        onTap: () => quickAddToCart(context, product),
                        child: SizedBox(
                          width: 48,
                          height: 48,
                          child: Icon(
                            Icons.add_shopping_cart_rounded,
                            color: AppColors.onPrimary,
                            size: 22,
                          ),
                        ),
                      ),
                    ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
      ),
    );
  }
}
