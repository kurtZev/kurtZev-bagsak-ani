import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/cart_item.dart';
import '../services/api_service.dart';
import '../services/cart_service.dart';

class CartItemCard extends StatelessWidget {
  final CartItem item;

  const CartItemCard({super.key, required this.item});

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
    final product = item.product;
    final itemSubtotal = item.subtotal > 0 ? item.subtotal : (product.price * item.quantity);

    return Card(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          children: [
            Checkbox(
              value: item.isSelected,
              onChanged: (_) =>
                  context.read<CartService>().toggleSelected(product.name),
              activeColor: const Color(0xFF175B2A),
            ),
            SizedBox(
              width: 60,
              height: 60,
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
                      fontWeight: FontWeight.bold,
                      fontSize: 14,
                    ),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    product.seller.isNotEmpty ? product.seller : 'Local Farmer',
                    style: const TextStyle(
                      color: Color(0xFF6B756E),
                      fontSize: 11,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 8),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        '₱${itemSubtotal.toStringAsFixed(0)}',
                        style: const TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 13,
                        ),
                      ),
                      Row(
                        children: [
                          IconButton(
                            onPressed: () =>
                                context.read<CartService>().decrease(product),
                            icon: const Icon(
                              Icons.remove_circle_outline,
                              size: 20,
                            ),
                            splashRadius: 16,
                          ),
                          Text(
                            item.quantity.toString(),
                            style: const TextStyle(fontSize: 12),
                          ),
                          IconButton(
                            onPressed: () =>
                                context.read<CartService>().increase(product),
                            icon: const Icon(
                              Icons.add_circle_outline,
                              size: 20,
                            ),
                            splashRadius: 16,
                          ),
                        ],
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
