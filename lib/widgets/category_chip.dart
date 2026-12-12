import 'package:flutter/material.dart';
import '../theme/app_colors.dart';

import 'package:bagsak_ani/theme/app_tokens.dart';

/// Maps a category name to a clean Material icon (never emoji).
IconData categoryIconFor(String name) {
  final n = name.trim().toLowerCase();
  if (n == 'all' || n == 'lahat' || n == 'tanan') return Icons.apps_rounded;
  if (n.contains('egg') || n.contains('poultry') || n.contains('chicken')) return Icons.egg_outlined;
  if (n.contains('fish') || n.contains('seafood') || n.contains('aqua')) return Icons.set_meal_outlined;
  if (n.contains('meat') || n.contains('livestock') || n.contains('pork') || n.contains('beef')) {
    return Icons.kebab_dining_outlined;
  }
  if (n.contains('dairy') || n.contains('milk')) return Icons.local_drink_outlined;
  if (n.contains('fruit')) return Icons.apple_rounded;
  if (n.contains('rice') || n.contains('grain') || n.contains('corn')) return Icons.grass_rounded;
  if (n.contains('herb') || n.contains('spice')) return Icons.spa_outlined;
  if (n.contains('root')) return Icons.agriculture_outlined;
  if (n.contains('organic')) return Icons.verified_outlined;
  if (n.contains('input') || n.contains('seed') || n.contains('fertilizer') || n.contains('feed')) {
    return Icons.inventory_2_outlined;
  }
  if (n.contains('flower') || n.contains('plant')) return Icons.local_florist_outlined;
  if (n.contains('processed') || n.contains('value')) return Icons.local_grocery_store_outlined;
  if (n.contains('vegetable') || n.contains('highland')) return Icons.eco_outlined;
  return Icons.shopping_basket_outlined;
}

class CategoryChip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  /// Optional leading icon, e.g. for the "More" chip that opens every category.
  final IconData? icon;

  const CategoryChip({
    super.key,
    required this.label,
    this.selected = false,
    required this.onTap,
    this.icon,
  });

  @override
  Widget build(BuildContext context) {
    final foreground = selected ? AppColors.onPrimary : AppColors.primaryText;

    return GestureDetector(
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 48),
        padding: const EdgeInsets.symmetric(horizontal: AppSpace.lg, vertical: AppSpace.sm),
        margin: const EdgeInsets.only(right: AppSpace.sm),
        decoration: BoxDecoration(
          color: selected ? AppColors.primaryGreen : AppColors.inputBackground,
          borderRadius: BorderRadius.circular(AppRadius.xl),
          border: Border.all(
            color: selected ? AppColors.primaryGreen : AppColors.border,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(icon, size: 18, color: selected ? AppColors.onPrimary : AppColors.primaryGreen),
              const SizedBox(width: AppSpace.sm),
            ],
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: AppTextSize.body,
                  color: foreground,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
