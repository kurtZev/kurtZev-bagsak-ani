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
                              const Icon(Icons.near_me, size: 10, color: Colors.white),
                              const SizedBox(width: 3),
                              Text(
                                product.formattedDistance!,
                                style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w600),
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
                              const Text('🔥', style: TextStyle(fontSize: 9)),
                              const SizedBox(width: 2),
                              Text(
                                product.discountPercentString,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 9,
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
                    if (!product.isFeatured &&
                        !product.hasActiveBagsakPresyo &&
                        product.relevanceLabel.isNotEmpty &&
                        product.relevanceLabel != 'Relevant')
                      Positioned(
                        top: 6,
                        right: 6,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: const Color(0xFF175B2A),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            product.relevanceLabel,
                            style: const TextStyle(color: Colors.white, fontSize: 9, fontWeight: FontWeight.bold),
                          ),
                        ),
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
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 2),
            Row(
              children: [
                Expanded(
                  child: Text(
                    product.seller.isNotEmpty ? product.seller : 'Local Farmer',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Color(0xFF6B756E), fontSize: 11),
                  ),
                ),
                if (product.sellerIsVerified) ...[
                  const SizedBox(width: 2),
                  const VerifiedSellerBadge(compact: true),
                ],
                if (product.formattedDistance != null) ...[
                  const SizedBox(width: 4),
                  Flexible(
                    child: Text(
                      product.formattedDistance!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Color(0xFF175B2A), fontSize: 10, fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ],
            ),
            if (product.isPreorder || product.isNewHarvest || product.bulkPrices.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                product.isPreorder
                    ? 'Pre-order · harvest ${product.expectedHarvestDate == null ? 'soon' : '${product.expectedHarvestDate!.month}/${product.expectedHarvestDate!.day}'}'
                    : product.isNewHarvest
                        ? 'New harvest'
                        : 'Bulk discount available',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Color(0xFFB45309), fontSize: 10, fontWeight: FontWeight.w700),
              ),
            ],
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                // Price — strikethrough original + Bagsak price if active.
                // Prices scale down rather than truncate: a clipped amount is
                // worse than a slightly smaller one.
                Expanded(
                  child: product.currentEffectivePrice < product.price
                      ? Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerLeft,
                              child: Text(
                                '₱${(product.originalPrice ?? product.price).toStringAsFixed(0)}',
                                maxLines: 1,
                                style: const TextStyle(
                                  fontSize: 11,
                                  color: Colors.grey,
                                  decoration: TextDecoration.lineThrough,
                                ),
                              ),
                            ),
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerLeft,
                              child: Text(
                                '₱${product.currentEffectivePrice.toStringAsFixed(0)}',
                                maxLines: 1,
                                style: const TextStyle(
                                  fontWeight: FontWeight.bold,
                                  color: Color(0xFFD84315),
                                ),
                              ),
                            ),
                          ],
                        )
                      : FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Text(
                            '₱${product.price.toStringAsFixed(0)}',
                            maxLines: 1,
                            style: const TextStyle(fontWeight: FontWeight.bold),
                          ),
                        ),
                ),
                const SizedBox(width: 6),
                ElevatedButton(
                  onPressed: () => quickAddToCart(context, product),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: primary,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    minimumSize: Size.zero,
                    elevation: 2,
                  ),
                  child: const Text('+ Add'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
