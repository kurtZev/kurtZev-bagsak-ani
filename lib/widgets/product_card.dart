import 'subscription_widgets.dart';
import 'package:flutter/material.dart';

import '../models/product.dart';
import '../services/api_service.dart';
import 'freshness_badge.dart';
import 'product_options_sheet.dart';

class ProductCard extends StatelessWidget {
  final Product product;

  const ProductCard({super.key, required this.product});

  Widget _buildImage(String? imageSource) {
    if (imageSource == null || imageSource.trim().isEmpty) {
      return const Center(
        child: Icon(Icons.image_outlined, size: 40, color: Color(0xFFB8C2B8)),
      );
    }

    final trimmed = imageSource.trim();

    // Check if network URL
    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: Image.network(
          trimmed,
          fit: BoxFit.cover,
          errorBuilder: (context, error, stackTrace) => const Center(
            child: Icon(Icons.image_outlined, size: 40, color: Color(0xFFB8C2B8)),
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
        borderRadius: BorderRadius.circular(10),
        child: Image.network(
          fullUrl,
          fit: BoxFit.cover,
          errorBuilder: (context, error, stackTrace) => const Center(
            child: Icon(Icons.image_outlined, size: 40, color: Color(0xFFB8C2B8)),
          ),
        ),
      );
    }

    // Asset image
    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: Image.asset(
        trimmed,
        fit: BoxFit.cover,
        errorBuilder: (context, error, stackTrace) => const Center(
          child: Icon(Icons.image_outlined, size: 40, color: Color(0xFFB8C2B8)),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    const primary = Color(0xFF175B2A);
    return Card(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      elevation: 2,
      child: Padding(
        padding: const EdgeInsets.all(8.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Container(
                width: double.infinity,
                decoration: BoxDecoration(
                  color: const Color(0xFFF3F8F4),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    _buildImage(product.image),
                    if (product.formattedDistance != null)
                      Positioned(
                        bottom: 6,
                        left: 6,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                          decoration: BoxDecoration(
                            color: Colors.black.withAlpha(165),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.location_on, size: 13, color: Colors.white),
                              const SizedBox(width: 2),
                              Text(
                                product.formattedDistance!,
                                style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w600),
                              ),
                            ],
                          ),
                        ),
                      ),
                    // 🔥 Bagsak Presyo flame badge (top-left)
                    if (product.hasActiveBagsakPresyo)
                      Positioned(
                        top: 6,
                        left: 6,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: const Color(0xFFD84315),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Text('🔥', style: TextStyle(fontSize: 11)),
                              const SizedBox(width: 2),
                              Text(
                                product.discountPercentString,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 11,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    // AI freshness badge — only while the verification is active.
                    if (product.hasActiveFreshVerification)
                      Positioned(
                        bottom: 6,
                        right: 6,
                        child: FreshnessBadge(product: product, compact: true),
                      ),
                    // Featured by a Pro/Premium seller (the server also ranks it first).
                    if (product.isFeatured)
                      const Positioned(
                        top: 6,
                        right: 6,
                        child: ListingChip.featured(),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              product.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontWeight: FontWeight.w700,
                fontSize: 14,
                color: Color(0xFF26352B),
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
                    style: const TextStyle(color: Color(0xFF5C665F), fontSize: 12),
                  ),
                ),
                if (product.sellerIsVerified) ...[
                  const SizedBox(width: 3),
                  const VerifiedSellerBadge(compact: true),
                ],
              ],
            ),
            if (product.isPreorder || product.isNewHarvest || product.bulkPrices.isNotEmpty)
              Text(
                product.isPreorder
                    ? 'Pre-order'
                    : product.isNewHarvest
                        ? 'New harvest'
                        : 'Bulk discount',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Color(0xFFA84300), fontSize: 12, fontWeight: FontWeight.w700),
              ),
            const SizedBox(height: 6),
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
                        child: Text(
                          '₱${product.currentEffectivePrice.toStringAsFixed(0)}',
                          maxLines: 1,
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                            color: product.currentEffectivePrice < product.price
                                ? const Color(0xFFC13B0D)
                                : const Color(0xFF26352B),
                          ),
                        ),
                      ),
                      if (product.currentEffectivePrice < product.price)
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Text(
                            '₱${(product.originalPrice ?? product.price).toStringAsFixed(0)}',
                            maxLines: 1,
                            style: const TextStyle(
                              fontSize: 11,
                              color: Color(0xFF6B756E),
                              decoration: TextDecoration.lineThrough,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 4),
                // 🛒 Add to cart — the cart icon is familiar at a glance and
                // leaves room for the price on a narrow two-column grid.
                Semantics(
                  button: true,
                  label: 'Add ${product.name} to cart',
                  excludeSemantics: true,
                  child: Tooltip(
                    message: 'Add to cart',
                    child: Material(
                      color: primary,
                      borderRadius: BorderRadius.circular(12),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(12),
                        onTap: () => quickAddToCart(context, product),
                        child: const SizedBox(
                          width: 44,
                          height: 44,
                          child: Icon(
                            Icons.add_shopping_cart_rounded,
                            color: Colors.white,
                            size: 22,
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
    );
  }
}
