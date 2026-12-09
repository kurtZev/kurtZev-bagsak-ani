import 'package:flutter/material.dart';

import '../localization/l10n.dart';
import '../theme/app_colors.dart';
import '../theme/app_tokens.dart';

const _weightUnits = <String>{
  'kg',
  'kilo',
  'kilos',
  'kilogram',
  'kilograms',
  'kl',
  'kls',
  'g',
  'gm',
  'gms',
  'gram',
  'grams',
  'lb',
  'lbs',
  'pound',
  'pounds',
};

/// Returns true when [unit] is priced by weight (e.g. "kg", "per kg", "g").
bool isWeightUnit(String? unit) {
  var cleaned = (unit ?? '').trim().toLowerCase();
  if (cleaned.startsWith('per ')) {
    cleaned = cleaned.substring(4).trim();
  }
  return _weightUnits.contains(cleaned);
}

/// Plain-language notice for weight-priced items: the final price is set after
/// the farmer weighs the goods on the scale.
class PricedByWeightNotice extends StatelessWidget {
  const PricedByWeightNotice({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const ValueKey('priced-by-weight-notice'),
      width: double.infinity,
      padding: const EdgeInsets.all(AppSpace.md),
      decoration: BoxDecoration(
        color: AppColors.elevatedSurface,
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: AppColors.border),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.scale_outlined, size: 20, color: AppColors.primaryGreen),
          const SizedBox(width: AppSpace.sm),
          Expanded(
            child: Text(
              l10n.pricedByWeightNotice,
              style: TextStyle(fontSize: AppTextSize.body, color: AppColors.primaryText),
            ),
          ),
        ],
      ),
    );
  }
}
