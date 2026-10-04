import 'package:flutter/material.dart';

import '../models/product.dart';
import 'subscription_widgets.dart';
import '../theme/app_colors.dart';

import 'package:bagsak_ani/theme/app_tokens.dart';
import 'package:bagsak_ani/utils/peso.dart';
import 'package:bagsak_ani/utils/dates.dart';
/// Buyer-facing offer details for a product: pre-order, new harvest,
/// scheduled sale and bulk / wholesale tiers with savings. Display only — the
/// server recalculates the price of every order.
class ProductOffersPanel extends StatelessWidget {
  final Product product;

  const ProductOffersPanel({super.key, required this.product});


  @override
  Widget build(BuildContext context) {
    final unit = product.unit;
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
      margin: const EdgeInsets.only(bottom: AppSpace.md),
      padding: const EdgeInsets.all(AppSpace.md),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: AppColors.border),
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
            const SizedBox(height: AppSpace.sm),
            Text(
              product.expectedHarvestDate == null
                  ? 'Pre-order now. Ships after harvest.'
                  : 'Harvest on ${formatDate(product.expectedHarvestDate!)}. Ships after harvest.',
              style: context.text.bodyMedium,
            ),
            if (product.preorderQuantity != null)
              Text('${formatAmount(product.preorderQuantity!, unit)} left to pre-order',
                  style: context.text.bodySmall),
          ],
          if (salePrice != null) ...[
            const SizedBox(height: AppSpace.sm),
            Text(
              product.hasRunningScheduledSale
                  ? 'On sale now: ${formatPesoPerUnit(salePrice, unit)} (was ${formatPeso(product.price)})'
                  : 'Upcoming sale: ${formatPesoPerUnit(salePrice, unit)}',
              style: TextStyle(fontSize: AppTextSize.body, fontWeight: FontWeight.w700, color: AppColors.error),
            ),
          ],
          if (product.bulkPrices.isNotEmpty) ...[
            const SizedBox(height: AppSpace.md),
            Text('Bulk prices', style: TextStyle(fontSize: AppTextSize.body, fontWeight: FontWeight.w700, color: AppColors.primaryText)),
            const SizedBox(height: AppSpace.xs),
            _row('Standard', formatPesoPerUnit(product.price, unit), null),
            for (final tier in product.bulkPrices)
              _row(
                '${formatAmount(tier.minQuantity, unit)} or more',
                formatPesoPerUnit(tier.unitPrice, unit),
                'Save ${formatPesoPerUnit(product.price - tier.unitPrice, unit)}',
              ),
            Text('Best price is applied at checkout.',
                style: context.text.bodySmall),
          ],
        ],
      ),
    );
  }

  Widget _row(String qty, String price, String? savings) => Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpace.xxs),
        child: Row(children: [
          Expanded(child: Text(qty, style: const TextStyle(fontSize: AppTextSize.body))),
          Text(price, style: const TextStyle(fontSize: AppTextSize.body, fontWeight: FontWeight.w700)),
          if (savings != null) ...[
            const SizedBox(width: AppSpace.sm),
            Text(savings, style: TextStyle(fontSize: AppTextSize.caption, color: AppColors.primaryGreen)),
          ],
        ]),
      );
}
