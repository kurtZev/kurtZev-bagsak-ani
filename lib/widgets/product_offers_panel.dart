import 'package:flutter/material.dart';

import '../models/product.dart';
import 'subscription_widgets.dart';

/// Buyer-facing offer details for a product: pre-order, new harvest,
/// scheduled sale and bulk / wholesale tiers with savings. Display only — the
/// server recalculates the price of every order.
class ProductOffersPanel extends StatelessWidget {
  final Product product;

  const ProductOffersPanel({super.key, required this.product});

  static String _qty(double v) => v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(2);

  @override
  Widget build(BuildContext context) {
    final unit = product.unit ?? 'kg';
    final salePrice = product.scheduledSalePrice;
    final hasAnything = product.isPreorder ||
        product.isNewHarvest ||
        product.isFeatured ||
        product.bulkPrices.isNotEmpty ||
        salePrice != null;
    if (!hasAnything) return const SizedBox.shrink();

    return Container(
      key: const Key('productOffersPanel'),
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 13),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: PlanColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(spacing: 6, runSpacing: 4, children: [
            if (product.isFeatured) const ListingChip.featured(),
            if (product.isNewHarvest) const ListingChip.newHarvest(),
            if (product.isPreorder) const ListingChip.preorder(),
          ]),
          if (product.isPreorder) ...[
            const SizedBox(height: 8),
            Text(
              product.expectedHarvestDate == null
                  ? 'Pre-order now. Ships after harvest.'
                  : 'Harvest on ${product.expectedHarvestDate!.month}/${product.expectedHarvestDate!.day}/${product.expectedHarvestDate!.year}. Ships after harvest.',
              style: const TextStyle(fontSize: 14, color: PlanColors.textDark),
            ),
            if (product.preorderQuantity != null)
              Text('${_qty(product.preorderQuantity!)} $unit left to pre-order',
                  style: const TextStyle(fontSize: 13, color: PlanColors.softText)),
          ],
          if (salePrice != null) ...[
            const SizedBox(height: 8),
            Text(
              product.hasRunningScheduledSale
                  ? 'On sale now: ₱${salePrice.toStringAsFixed(2)}/$unit (was ₱${product.price.toStringAsFixed(2)})'
                  : 'Upcoming sale: ₱${salePrice.toStringAsFixed(2)}/$unit',
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: Color(0xFFC13B0D)),
            ),
          ],
          if (product.bulkPrices.isNotEmpty) ...[
            const SizedBox(height: 10),
            const Text('Bulk prices', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: PlanColors.textDark)),
            const SizedBox(height: 4),
            _row('Standard', '₱${product.price.toStringAsFixed(2)}/$unit', null),
            for (final tier in product.bulkPrices)
              _row(
                '${_qty(tier.minQuantity)}+ $unit',
                '₱${tier.unitPrice.toStringAsFixed(2)}/$unit',
                'Save ₱${(product.price - tier.unitPrice).toStringAsFixed(2)}/$unit',
              ),
            const Text('Best price is applied at checkout.',
                style: TextStyle(fontSize: 13, color: PlanColors.softText)),
          ],
        ],
      ),
    );
  }

  Widget _row(String qty, String price, String? savings) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(children: [
          Expanded(child: Text(qty, style: const TextStyle(fontSize: 14))),
          Text(price, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
          if (savings != null) ...[
            const SizedBox(width: 8),
            Text(savings, style: const TextStyle(fontSize: 12, color: PlanColors.darkGreen)),
          ],
        ]),
      );
}
