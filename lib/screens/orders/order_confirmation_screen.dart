import 'package:flutter/material.dart';

import '../../models/order.dart';
import '../../models/cart_item.dart';
import '../../widgets/safe_network_image.dart';
import 'track_order_screen.dart';
import '../home/home_screen.dart';

class OrderConfirmationScreen extends StatelessWidget {
  const OrderConfirmationScreen({
    super.key,
    required this.order,
  });

  final Order order;

  static const Color darkGreen = Color(0xFF175B2A);
  static const Color lightGreen = Color(0xFFEAF4EB);
  static const Color background = Color(0xFFF7F9F7);
  static const Color textDark = Color(0xFF26332A);
  static const Color textGrey = Color(0xFF68736C);
  static const Color borderColor = Color(0xFFDDE7DE);

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: background,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 30, 16, 30),
              children: [
                _buildSuccessIcon(),

                const SizedBox(height: 20),

                const Text(
                  'Order placed!',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: darkGreen,
                    fontSize: 26,
                    fontWeight: FontWeight.w800,
                  ),
                ),

                const SizedBox(height: 6),

                Text(
                  'Order #${order.orderNumber}',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: textGrey,
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),

                const SizedBox(height: 8),

                const Text(
                  'The seller will prepare it soon.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: textDark, fontSize: 16, height: 1.4),
                ),

                const SizedBox(height: 24),

                _buildOrderSummary(),

                const SizedBox(height: 24),

                _buildTrackButton(context),

                const SizedBox(height: 12),

                _buildHomeButton(context),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // SUCCESS ICON
  Widget _buildSuccessIcon() {
    return Center(
      child: Container(
        width: 88,
        height: 88,
        decoration: const BoxDecoration(
          color: lightGreen,
          shape: BoxShape.circle,
        ),
        child: const Icon(Icons.check_rounded, color: darkGreen, size: 48),
      ),
    );
  }

  // ORDER SUMMARY
  Widget _buildOrderSummary() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: borderColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Items',
            style: TextStyle(
              color: textDark,
              fontSize: 17,
              fontWeight: FontWeight.w700,
            ),
          ),

          const SizedBox(height: 12),

          ...order.items.map(
            (item) => Padding(
              padding: const EdgeInsets.only(bottom: 14),
              child: _buildItem(item),
            ),
          ),

          const Divider(color: borderColor),

          const SizedBox(height: 10),

          if (order.shipping > 0) ...[
            _summaryRow('Items', '₱${order.subtotal.toStringAsFixed(2)}'),

            const SizedBox(height: 7),

            _summaryRow('Delivery fee', '₱${order.shipping.toStringAsFixed(2)}'),

            const SizedBox(height: 10),
          ],

          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Flexible(
                child: Text(
                  'Total',
                  style: TextStyle(
                    color: textDark,
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Flexible(
                child: Text(
                  '₱${order.total.toStringAsFixed(2)}',
                  textAlign: TextAlign.end,
                  style: const TextStyle(
                    color: darkGreen,
                    fontSize: 20,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildItem(CartItem item) {
    final product = item.product;

    return Row(
      children: [
        // A remote `image_url`, not a bundled asset.
        SafeNetworkImage(
          source: product.image,
          width: 52,
          height: 52,
          borderRadius: BorderRadius.circular(10),
          placeholderIconSize: 24,
        ),

        const SizedBox(width: 12),

        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                product.name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: textDark,
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                ),
              ),

              Text(
                '${item.quantity} ${product.unit ?? 'kg'}',
                style: const TextStyle(color: textGrey, fontSize: 14),
              ),

              Text(
                '₱${(product.price * item.quantity).toStringAsFixed(2)}',
                style: const TextStyle(
                  color: textDark,
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _summaryRow(String title, String value) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Flexible(
          child: Text(title, style: const TextStyle(color: textGrey, fontSize: 15)),
        ),
        const SizedBox(width: 12),
        Flexible(
          child: Text(
            value,
            textAlign: TextAlign.end,
            style: const TextStyle(
              color: textDark,
              fontSize: 15,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ],
    );
  }

  // TRACK ORDER
  Widget _buildTrackButton(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      height: 52,
      child: ElevatedButton(
        onPressed: () {
          Navigator.of(context).pushReplacement(
            MaterialPageRoute(builder: (_) => TrackOrderScreen(order: order)),
          );
        },
        style: ElevatedButton.styleFrom(
          backgroundColor: darkGreen,
          foregroundColor: Colors.white,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(15),
          ),
        ),
        child: const Text(
          'Track Order',
          style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
        ),
      ),
    );
  }

  // HOME
  Widget _buildHomeButton(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      height: 52,
      child: OutlinedButton(
        onPressed: () {
          Navigator.of(context).pushAndRemoveUntil(
            MaterialPageRoute(builder: (_) => const HomeScreen()),
            (route) => false,
          );
        },
        style: OutlinedButton.styleFrom(
          foregroundColor: darkGreen,
          side: const BorderSide(color: darkGreen, width: 1.3),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(15),
          ),
        ),
        child: const Text(
          'Back to Home',
          style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
        ),
      ),
    );
  }
}
