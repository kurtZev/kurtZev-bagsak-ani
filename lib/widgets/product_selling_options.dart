import 'dart:convert';

import 'package:flutter/material.dart';

import '../models/product.dart';
import '../theme/app_colors.dart';

import 'package:bagsak_ani/theme/app_tokens.dart';
import 'package:bagsak_ani/utils/dates.dart';
import 'package:bagsak_ani/localization/l10n.dart';
/// Seller-entered selling options shared by Add and Edit Product:
/// New Harvest alert, pre-order for an upcoming harvest, and bulk / wholesale
/// price tiers. The backend validates every value and recalculates prices at
/// checkout, so nothing here decides what a buyer pays.
class SellingOptionsController {
  bool isNewHarvest = false;
  bool isPreorder = false;
  DateTime? expectedHarvestDate;
  final TextEditingController preorderQuantity = TextEditingController();
  final List<(TextEditingController, TextEditingController)> tiers = [];

  SellingOptionsController();

  factory SellingOptionsController.fromProduct(Product? product) {
    final c = SellingOptionsController();
    if (product == null) return c;
    c.isNewHarvest = product.isNewHarvest;
    c.isPreorder = product.isPreorder;
    c.expectedHarvestDate = product.expectedHarvestDate;
    if (product.preorderQuantity != null) {
      c.preorderQuantity.text = _trim(product.preorderQuantity!);
    }
    for (final tier in product.bulkPrices) {
      c.tiers.add((
        TextEditingController(text: _trim(tier.minQuantity)),
        TextEditingController(text: _trim(tier.unitPrice)),
      ));
    }
    return c;
  }

  static String _trim(double v) =>
      v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(2);

  void dispose() {
    preorderQuantity.dispose();
    for (final (a, b) in tiers) {
      a.dispose();
      b.dispose();
    }
  }

  /// Fields to send, or null after reporting the first problem to [onError].
  /// `bulk_prices` is a JSON string so it survives multipart uploads.
  Map<String, dynamic>? toPayload({
    required double standardPrice,
    required void Function(String) onError,
  }) {
    final payload = <String, dynamic>{
      'is_new_harvest': isNewHarvest,
      'is_preorder': isPreorder,
    };
    if (isPreorder) {
      final qty = double.tryParse(preorderQuantity.text.trim());
      if (expectedHarvestDate == null) {
        onError(l10n.setTheExpectedHarvestDateFor);
        return null;
      }
      if (qty == null || qty <= 0) {
        onError(l10n.setHowMuchBuyersCanPre);
        return null;
      }
      final d = expectedHarvestDate!;
      payload['expected_harvest_date'] =
          '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
      payload['preorder_quantity'] = qty.toStringAsFixed(2);
    }

    final parsed = <BulkPriceTier>[];
    for (final (minCtrl, priceCtrl) in tiers) {
      if (minCtrl.text.trim().isEmpty && priceCtrl.text.trim().isEmpty) {
        continue;
      }
      final min = double.tryParse(minCtrl.text.trim());
      final price = double.tryParse(priceCtrl.text.trim());
      if (min == null || min <= 1 || price == null || price <= 0) {
        onError(l10n.eachBulkTierNeedsAMinimum);
        return null;
      }
      parsed.add(BulkPriceTier(minQuantity: min, unitPrice: price));
    }
    parsed.sort((a, b) => a.minQuantity.compareTo(b.minQuantity));
    var previous = standardPrice;
    for (final tier in parsed) {
      if (tier.unitPrice >= previous) {
        onError(
          l10n.bulkPricesMustBeLowerThan,
        );
        return null;
      }
      previous = tier.unitPrice;
    }
    payload['bulk_prices'] = jsonEncode(parsed.map((t) => t.toJson()).toList());
    return payload;
  }
}

class ProductSellingOptions extends StatefulWidget {
  final SellingOptionsController controller;
  final String unit;

  const ProductSellingOptions({
    super.key,
    required this.controller,
    this.unit = 'kg',
  });

  @override
  State<ProductSellingOptions> createState() => _ProductSellingOptionsState();
}

class _ProductSellingOptionsState extends State<ProductSellingOptions> {
  SellingOptionsController get c => widget.controller;

  Future<void> _pickHarvestDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: clampDate(
        c.expectedHarvestDate ?? now.add(const Duration(days: 7)),
        DateTime(now.year, now.month, now.day),
        now.add(const Duration(days: 365)),
      ),
      firstDate: DateTime(now.year, now.month, now.day),
      lastDate: now.add(const Duration(days: 365)),
    );
    if (picked != null) setState(() => c.expectedHarvestDate = picked);
  }

  InputDecoration _input(String hint) => InputDecoration(
    hintText: hint,
    isDense: true,
    filled: true,
    fillColor: AppColors.inputBackground,
    contentPadding: const EdgeInsets.symmetric(horizontal: AppSpace.md, vertical: AppSpace.md),
    border: OutlineInputBorder(
      borderRadius: BorderRadius.circular(AppRadius.md),
      borderSide: BorderSide(color: AppColors.border),
    ),
    enabledBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(AppRadius.md),
      borderSide: BorderSide(color: AppColors.border),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final date = c.expectedHarvestDate;
    // Material (not a coloured Container) so the switch tiles' ink draws correctly.
    return Material(
      color: AppColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.md),
        side: BorderSide(color: AppColors.border),
      ),
      child: Padding(
        padding: const EdgeInsets.all(AppSpace.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              l10n.harvestPricingOptions,
              style: TextStyle(
                fontSize: AppTextSize.small,
                fontWeight: FontWeight.w700,
                color: AppColors.primaryText,
              ),
            ),
            SwitchListTile(
              key: const Key('newHarvestSwitch'),
              contentPadding: EdgeInsets.zero,
              activeThumbColor: AppColors.primaryGreen,
              title: Text(l10n.newHarvest, style: TextStyle(fontSize: AppTextSize.small)),
              subtitle: Text(
                l10n.alertNearbyBuyersWhenThisIs,
                style: TextStyle(fontSize: AppTextSize.caption),
              ),
              value: c.isNewHarvest,
              onChanged: (v) => setState(() => c.isNewHarvest = v),
            ),
            SwitchListTile(
              key: const Key('preorderSwitch'),
              contentPadding: EdgeInsets.zero,
              activeThumbColor: AppColors.primaryGreen,
              title: Text(
                l10n.preOrderUpcomingHarvest,
                style: TextStyle(fontSize: AppTextSize.small),
              ),
              subtitle: Text(
                l10n.buyersReserveNowYouFulfilAfter,
                style: TextStyle(fontSize: AppTextSize.caption),
              ),
              value: c.isPreorder,
              onChanged: (v) => setState(() => c.isPreorder = v),
            ),
            if (c.isPreorder) ...[
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _pickHarvestDate,
                      icon: const Icon(Icons.event, size: 16),
                      label: Text(
                        date == null
                            ? l10n.expectedHarvestDate
                            : l10n.harvest(formatDate(date)),
                      ),
                    ),
                  ),
                  const SizedBox(width: AppSpace.sm),
                  Expanded(
                    child: TextField(
                      controller: c.preorderQuantity,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: _input(l10n.preOrderQty(widget.unit)),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppSpace.sm),
            ],
            const SizedBox(height: AppSpace.xs),
            Text(
              l10n.bulkWholesalePricingPer(widget.unit),
              style: TextStyle(
                fontSize: AppTextSize.small,
                fontWeight: FontWeight.w600,
                color: AppColors.primaryText,
              ),
            ),
            Text(
              l10n.eG10At9050,
              style: TextStyle(fontSize: AppTextSize.caption, color: AppColors.secondaryText),
            ),
            const SizedBox(height: AppSpace.sm),
            for (var i = 0; i < c.tiers.length; i++)
              Padding(
                padding: const EdgeInsets.only(bottom: AppSpace.sm),
                child: Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: c.tiers[i].$1,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        decoration: _input(l10n.minQty),
                      ),
                    ),
                    const SizedBox(width: AppSpace.sm),
                    Expanded(
                      child: TextField(
                        controller: c.tiers[i].$2,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        decoration: _input(l10n.per(widget.unit)),
                      ),
                    ),
                    IconButton(
                      tooltip: l10n.removeTier,
                      icon: const Icon(Icons.close, size: 18),
                      onPressed: () => setState(() {
                        final removed = c.tiers.removeAt(i);
                        removed.$1.dispose();
                        removed.$2.dispose();
                      }),
                    ),
                  ],
                ),
              ),
            if (c.tiers.length < 5)
              TextButton.icon(
                onPressed: () => setState(
                  () => c.tiers.add((
                    TextEditingController(),
                    TextEditingController(),
                  )),
                ),
                icon: Icon(
                  Icons.add,
                  size: 16,
                  color: AppColors.primaryGreen,
                ),
                label: Text(
                  l10n.addBulkTier,
                  style: TextStyle(color: AppColors.primaryGreen),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
