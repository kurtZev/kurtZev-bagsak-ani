import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/cart_item.dart';
import '../services/api_service.dart';
import '../services/cart_service.dart';
import '../theme/app_colors.dart';
import 'skeleton/skeleton.dart';
import 'motion.dart';

import 'package:bagsak_ani/theme/app_tokens.dart';
import 'package:bagsak_ani/utils/peso.dart';
import 'package:bagsak_ani/localization/l10n.dart';
class CartItemCard extends StatelessWidget {
  final CartItem item;

  /// Removes the line from the cart. The button is hidden when null.
  final VoidCallback? onRemove;

  const CartItemCard({super.key, required this.item, this.onRemove});

  Widget _buildImage(String? imageSource) {
    if (imageSource == null || imageSource.trim().isEmpty) {
      return Center(
        child: Icon(Icons.image_outlined, size: 30, color: AppColors.secondaryText),
      );
    }

    final trimmed = imageSource.trim();

    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(AppRadius.sm),
        child: Image.network(
          trimmed,
          frameBuilder: skeletonImageFrameBuilder,
          fit: BoxFit.cover,
          errorBuilder: (c, e, s) => Center(
            child: Icon(Icons.image_outlined, size: 30, color: AppColors.secondaryText),
          ),
        ),
      );
    }

    if (trimmed.startsWith('/media/') || trimmed.startsWith('media/')) {
      final fullUrl = trimmed.startsWith('/')
          ? '${ApiService.baseUrl}$trimmed'
          : '${ApiService.baseUrl}/$trimmed';
      return ClipRRect(
        borderRadius: BorderRadius.circular(AppRadius.sm),
        child: Image.network(
          fullUrl,
          frameBuilder: skeletonImageFrameBuilder,
          fit: BoxFit.cover,
          errorBuilder: (c, e, s) => Center(
            child: Icon(Icons.image_outlined, size: 30, color: AppColors.secondaryText),
          ),
        ),
      );
    }

    return ClipRRect(
      borderRadius: BorderRadius.circular(AppRadius.sm),
      child: Image.asset(
        trimmed,
        fit: BoxFit.cover,
        errorBuilder: (c, e, s) => Center(
          child: Icon(Icons.image_outlined, size: 30, color: AppColors.secondaryText),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {

    final product = item.product;
    final itemSubtotal = item.unitPrice * item.quantity;
    final cart = context.read<CartService>();

    return Card(
      elevation: 0,
      color: AppColors.surface,
      margin: const EdgeInsets.only(bottom: AppSpace.md),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.lg),
        side: BorderSide(color: AppColors.border),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(AppSpace.xs, AppSpace.md, AppSpace.md, AppSpace.sm),
        child: Column(
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Checkbox(
                  value: item.isSelected,
                  onChanged: (_) => cart.toggleSelectedItem(item),
                  activeColor: AppColors.primaryGreen,
                ),
                SizedBox(
                  width: 64,
                  height: 64,
                  child: _buildImage(product.image),
                ),
                const SizedBox(width: AppSpace.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        product.name,
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: AppTextSize.body,
                          color: AppColors.primaryText,
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),

                      // Selected option (colour / size)
                      if (item.variantLabel.isNotEmpty)
                        Text(
                          item.variantLabel,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: AppTextSize.small,
                            color: AppColors.primaryGreen,
                            fontWeight: FontWeight.w600,
                          ),
                        ),

                      const SizedBox(height: AppSpace.xxs),

                      Text(
                        // Same as the product card: "P66 / kg", not "P66 each" for goods sold by weight.
                        (item.product.unit ?? '').trim().isNotEmpty
                            ? '${formatPeso(item.unitPrice)} / ${item.product.unit!.trim()}'
                            : l10n.each(formatPeso(item.unitPrice)),
                        style: context.text.bodySmall,
                      ),

                      FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text(
                          formatPeso(itemSubtotal),
                          maxLines: 1,
                          style: TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: AppTextSize.bodyLarge,
                            color: AppColors.primaryText,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),

            const SizedBox(height: AppSpace.sm),

            // 🗑️ Remove on the left, quantity on the right — kept apart so a
            // quantity tap never lands on Remove.
            Row(
              children: [
                Expanded(
                  child: onRemove == null
                      ? const SizedBox.shrink()
                      : Align(
                          alignment: Alignment.centerLeft,
                          // Shrinks on very narrow phones instead of breaking
                          // the word across two lines.
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: TextButton.icon(
                              onPressed: onRemove,
                              style: TextButton.styleFrom(
                                foregroundColor: AppColors.error,
                                padding: const EdgeInsets.symmetric(horizontal: AppSpace.md),
                              ),
                              icon: const Icon(Icons.delete_outline_rounded, size: 22),
                              label: Text(l10n.remove, maxLines: 1, softWrap: false),
                            ),
                          ),
                        ),
                ),
                _stepButton(
                  icon: Icons.remove_rounded,
                  label: l10n.decreaseQuantity,
                  onTap: () => cart.decreaseItem(item),
                ),
                SizedBox(
                  width: 44,
                  // A small pulse confirms each + / − tap.
                  child: PopOnChange(
                    value: item.quantity,
                    peak: 1.2,
                    child: Text(
                      item.quantity.toString(),
                      textAlign: TextAlign.center,
                      maxLines: 1,
                      style: context.text.titleMedium,
                    ),
                  ),
                ),
                _stepButton(
                  icon: Icons.add_rounded,
                  label: l10n.increaseQuantity,
                  onTap: () => cart.increaseItem(item),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _stepButton({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
  }) {
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      child: PressScale(pressedScale: 0.9, child: Material(
        color: AppColors.inputBackground,
        shape: CircleBorder(side: BorderSide(color: AppColors.border)),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: SizedBox(
            width: 48,
            height: 48,
            child: Icon(icon, size: 24, color: AppColors.primaryGreen),
          ),
        ),
      )),
    );
  }
}
