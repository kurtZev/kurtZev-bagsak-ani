import 'package:flutter/material.dart';

import '../localization/l10n.dart';
import '../services/api_service.dart';
import '../theme/app_colors.dart';
import '../theme/app_tokens.dart';
import '../utils/peso.dart';

/// One line returned in a 409 `PRICE_CHANGED` response or in `price_savings`.
class PriceChangeLine {
  final int? productId;
  final int? variantId;
  final int? offerId;
  final String product;
  final String unit;
  final double oldUnitPrice;
  final double newUnitPrice;
  final String rawNewUnitPrice;

  const PriceChangeLine({
    this.productId,
    this.variantId,
    this.offerId,
    required this.product,
    required this.unit,
    required this.oldUnitPrice,
    required this.newUnitPrice,
    required this.rawNewUnitPrice,
  });

  factory PriceChangeLine.fromJson(Map<String, dynamic> json) {
    final rawNew = (json['new_unit_price'] ?? '0').toString();
    return PriceChangeLine(
      productId: int.tryParse('${json['product_id'] ?? ''}'),
      variantId: int.tryParse('${json['variant_id'] ?? ''}'),
      offerId: int.tryParse('${json['offer_id'] ?? ''}'),
      product: (json['product'] ?? '').toString(),
      unit: (json['unit'] ?? '').toString(),
      oldUnitPrice: double.tryParse('${json['old_unit_price'] ?? '0'}') ?? 0,
      newUnitPrice: double.tryParse(rawNew) ?? 0,
      rawNewUnitPrice: rawNew,
    );
  }

  /// Parses a 409 `PRICE_CHANGED` error into its changed lines, or null if
  /// this exception is not a price-change refusal.
  static List<PriceChangeLine>? fromApiException(ApiException error) {
    if (error.statusCode != 409 || error.errorCode != 'PRICE_CHANGED') {
      return null;
    }
    final data = error.data;
    if (data is! Map) return null;
    final lines = fromJsonList(data['lines']);
    return lines.isEmpty ? null : lines;
  }

  static List<PriceChangeLine> fromJsonList(dynamic raw) {
    if (raw is! List) return const [];
    return [
      for (final entry in raw)
        if (entry is Map)
          PriceChangeLine.fromJson(Map<String, dynamic>.from(entry)),
    ];
  }

  /// Key matching a checkout item (product + optional variant).
  String get itemKey => '${productId ?? 0}:${variantId ?? ''}';

  String formatLine() => l10n.priceChangedLine(
        product,
        formatPeso(oldUnitPrice),
        formatPeso(newUnitPrice),
        unit,
      );
}

/// Asks the buyer to confirm after the farmer raised the price of one or more
/// items. Returns true only when the buyer taps Continue.
Future<bool> showPriceChangeDialog(
  BuildContext context,
  List<PriceChangeLine> lines,
) async {
  final result = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (dialogContext) => AlertDialog(
      title: Row(
        children: [
          Icon(Icons.price_change_outlined, color: AppColors.warning),
          const SizedBox(width: AppSpace.sm),
          Expanded(child: Text(l10n.priceChangedTitle)),
        ],
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(l10n.priceChangedPrompt),
          const SizedBox(height: AppSpace.md),
          for (final line in lines)
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpace.xs),
              child: Text(
                line.formatLine(),
                style: TextStyle(
                  fontWeight: FontWeight.w700,
                  color: AppColors.primaryText,
                ),
              ),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: Text(l10n.cancel),
        ),
        FilledButton(
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: Text(l10n.priceChangedContinue),
        ),
      ],
    ),
  );
  return result == true;
}

/// Shown when one or more items got cheaper between cart/offer and checkout.
class PriceSavingsBanner extends StatelessWidget {
  const PriceSavingsBanner({super.key, required this.lines});

  final List<PriceChangeLine> lines;

  @override
  Widget build(BuildContext context) {
    if (lines.isEmpty) return const SizedBox.shrink();
    return Container(
      key: const ValueKey('price-savings-banner'),
      width: double.infinity,
      padding: const EdgeInsets.all(AppSpace.md),
      decoration: BoxDecoration(
        color: AppColors.primaryGreen.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: AppColors.primaryGreen.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.savings_outlined, color: AppColors.primaryGreen, size: 22),
              const SizedBox(width: AppSpace.sm),
              Expanded(
                child: Text(
                  l10n.priceSavingsTitle,
                  style: context.text.titleSmall!.copyWith(
                    color: AppColors.primaryGreen,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpace.xs),
          for (final line in lines)
            Padding(
              padding: const EdgeInsets.only(top: AppSpace.xxs),
              child: Text(
                line.formatLine(),
                style: context.text.bodyMedium,
              ),
            ),
        ],
      ),
    );
  }
}
