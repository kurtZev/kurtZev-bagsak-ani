import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/cart_item.dart';
import '../services/api_service.dart';
import '../services/cart_service.dart';

class CartItemCard extends StatelessWidget {
  final CartItem item;

  /// Removes the line from the cart. The button is hidden when null.
  final VoidCallback? onRemove;

  const CartItemCard({super.key, required this.item, this.onRemove});

  Widget _buildImage(String? imageSource) {
    if (imageSource == null || imageSource.trim().isEmpty) {
      return const Center(
        child: Icon(Icons.image_outlined, size: 30, color: Color(0xFFB8C2B8)),
      );
    }

    final trimmed = imageSource.trim();

    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: Image.network(
          trimmed,
          fit: BoxFit.cover,
          errorBuilder: (c, e, s) => const Center(
            child: Icon(Icons.image_outlined, size: 30, color: Color(0xFFB8C2B8)),
          ),
        ),
      );
    }

    if (trimmed.startsWith('/media/') || trimmed.startsWith('media/')) {
      final fullUrl = trimmed.startsWith('/')
          ? '${ApiService.baseUrl}$trimmed'
          : '${ApiService.baseUrl}/$trimmed';
      return ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: Image.network(
          fullUrl,
          fit: BoxFit.cover,
          errorBuilder: (c, e, s) => const Center(
            child: Icon(Icons.image_outlined, size: 30, color: Color(0xFFB8C2B8)),
          ),
        ),
      );
    }

    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: Image.asset(
        trimmed,
        fit: BoxFit.cover,
        errorBuilder: (c, e, s) => const Center(
          child: Icon(Icons.image_outlined, size: 30, color: Color(0xFFB8C2B8)),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    const primary = Color(0xFF175B2A);
    const textDark = Color(0xFF26352B);
    const softText = Color(0xFF5C665F);

    final product = item.product;
    final itemSubtotal = item.unitPrice * item.quantity;
    final cart = context.read<CartService>();

    return Card(
      elevation: 0,
      color: Colors.white,
      margin: const EdgeInsets.only(bottom: 12),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: Color(0xFFD9E5DC)),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(4, 12, 12, 8),
        child: Column(
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Checkbox(
                  value: item.isSelected,
                  onChanged: (_) => cart.toggleSelectedItem(item),
                  activeColor: primary,
                ),
                SizedBox(
                  width: 64,
                  height: 64,
                  child: _buildImage(product.image),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        product.name,
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 15,
                          color: textDark,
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
                          style: const TextStyle(
                            fontSize: 13,
                            color: primary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),

                      const SizedBox(height: 2),

                      Text(
                        '₱${item.unitPrice.toStringAsFixed(2)} each',
                        style: const TextStyle(color: softText, fontSize: 13),
                      ),

                      FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text(
                          '₱${itemSubtotal.toStringAsFixed(2)}',
                          maxLines: 1,
                          style: const TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 16,
                            color: textDark,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),

            const SizedBox(height: 6),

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
                                foregroundColor: const Color(0xFFB3261E),
                                padding: const EdgeInsets.symmetric(horizontal: 10),
                              ),
                              icon: const Icon(Icons.delete_outline_rounded, size: 22),
                              label: const Text('Remove', maxLines: 1, softWrap: false),
                            ),
                          ),
                        ),
                ),
                _stepButton(
                  icon: Icons.remove_rounded,
                  label: 'Decrease quantity',
                  onTap: () => cart.decreaseItem(item),
                ),
                SizedBox(
                  width: 44,
                  child: Text(
                    item.quantity.toString(),
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                      color: textDark,
                    ),
                  ),
                ),
                _stepButton(
                  icon: Icons.add_rounded,
                  label: 'Increase quantity',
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
      child: Material(
        color: const Color(0xFFF3F8F4),
        shape: const CircleBorder(side: BorderSide(color: Color(0xFFD9E5DC))),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: SizedBox(
            width: 44,
            height: 44,
            child: Icon(icon, size: 24, color: const Color(0xFF175B2A)),
          ),
        ),
      ),
    );
  }
}
