import 'package:flutter/material.dart';

import '../models/product.dart';
import 'subscription_widgets.dart';
import '../theme/app_colors.dart';

import 'package:bagsak_ani/theme/app_tokens.dart';
import 'package:bagsak_ani/utils/peso.dart';
import 'package:bagsak_ani/utils/dates.dart';
import 'package:bagsak_ani/localization/l10n.dart';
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
            if (product.isFeatured) ListingChip.featured(),
            if (product.isNewHarvest) ListingChip.newHarvest(),
            if (product.isPreorder) ListingChip.preorder(),
          ]),
          if (product.isPreorder) ...[
            const SizedBox(height: AppSpace.sm),
            Text(
              product.expectedHarvestDate == null
                  ? l10n.preOrderNowShipsAfterHarvest
                  : l10n.harvestOnShipsAfterHarvest(formatDate(product.expectedHarvestDate!)),
              style: context.text.bodyMedium,
            ),
            if (product.preorderQuantity != null)
              Text(l10n.leftToPreOrder(formatAmount(product.preorderQuantity!, unit)),
                  style: context.text.bodySmall),
          ],
          if (salePrice != null) ...[
            const SizedBox(height: AppSpace.sm),
            Text(
              product.hasRunningScheduledSale
                  ? l10n.onSaleNowWas(formatPesoPerUnit(salePrice, unit), formatPeso(product.price))
                  : l10n.upcomingSale(formatPesoPerUnit(salePrice, unit)),
              style: TextStyle(fontSize: AppTextSize.body, fontWeight: FontWeight.w700, color: AppColors.error),
            ),
          ],
          if (product.bulkPrices.isNotEmpty) ...[
            const SizedBox(height: AppSpace.md),
            Text(l10n.bulkPrices, style: TextStyle(fontSize: AppTextSize.body, fontWeight: FontWeight.w700, color: AppColors.primaryText)),
            const SizedBox(height: AppSpace.xs),
            _row(l10n.standard, formatPesoPerUnit(product.price, unit), null),
            for (final tier in product.bulkPrices)
              _row(
                l10n.orMore(formatAmount(tier.minQuantity, unit)),
                formatPesoPerUnit(tier.unitPrice, unit),
                l10n.save2(formatPesoPerUnit(product.price - tier.unitPrice, unit)),
              ),
            Text(l10n.bestPriceIsAppliedAtCheckout,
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
