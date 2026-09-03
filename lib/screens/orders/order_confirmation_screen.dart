import 'package:flutter/material.dart';

import '../../models/order.dart';
import '../../models/cart_item.dart';
import 'track_order_screen.dart';
import '../home/home_screen.dart';

class OrderConfirmationScreen extends StatelessWidget {
  const OrderConfirmationScreen({
    super.key,
    required this.order,
    this.estimatedDelivery,
  });

  final Order order;
  final DateTime? estimatedDelivery;

  static const Color darkGreen = Color(0xFF175B2A);
  static const Color lightGreen = Color(0xFFEAF4EB);
  static const Color background = Color(0xFFF7F9F7);
  static const Color textDark = Color(0xFF26332A);
  static const Color textGrey = Color(0xFF68736C);
  static const Color borderColor = Color(0xFFDDE7DE);

  String _formatDate(DateTime date) {
    const months = [
      'January',
      'February',
      'March',
      'April',
      'May',
      'June',
      'July',
      'August',
      'September',
      'October',
      'November',
      'December',
    ];

    return '${months[date.month - 1]} ${date.day}, ${date.year}';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: background,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 390),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 30, 20, 30),
              children: [
                _buildSuccessIcon(),

                const SizedBox(height: 20),

                const Text(
                  'Order Placed Successfully!',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: darkGreen,
                    fontSize: 22,
                    fontWeight: FontWeight.w800,
                  ),
                ),

                const SizedBox(height: 8),

                Text(
                  order.id,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: textGrey,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),

                const SizedBox(height: 10),

                const Text(
                  'Thank you for your order. The farmer has received your order and will start preparing it soon.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: textGrey, fontSize: 13, height: 1.5),
                ),

                const SizedBox(height: 24),

                _buildEstimatedDelivery(),

                const SizedBox(height: 16),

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

  // ESTIMATED DELIVERY
  Widget _buildEstimatedDelivery() {
    return Container(
      padding: const EdgeInsets.all(15),
      decoration: BoxDecoration(
        color: lightGreen,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Icon(
              Icons.calendar_today_rounded,
              color: darkGreen,
              size: 19,
            ),
          ),

          const SizedBox(width: 12),

          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Estimated Delivery',
                  style: TextStyle(
                    color: darkGreen,
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),

                const SizedBox(height: 3),

                Text(
                  estimatedDelivery == null
                      ? 'Pending'
                      : _formatDate(estimatedDelivery!),
                  style: const TextStyle(
                    color: textDark,
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ],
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
            'Order Summary',
            style: TextStyle(
              color: textDark,
              fontSize: 16,
              fontWeight: FontWeight.w700,
            ),
          ),

          const SizedBox(height: 14),

          ...order.items.map(
            (item) => Padding(
              padding: const EdgeInsets.only(bottom: 14),
              child: _buildItem(item),
            ),
          ),

          const Divider(color: borderColor),

          const SizedBox(height: 10),

          _summaryRow('Merchandise', '₱${order.subtotal.toStringAsFixed(2)}'),

          const SizedBox(height: 7),

          _summaryRow('Shipping', '₱${order.shipping.toStringAsFixed(2)}'),

          const SizedBox(height: 10),

          const Divider(color: borderColor),

          const SizedBox(height: 10),

          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text(
                'Total Payment',
                style: TextStyle(
                  color: textDark,
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                ),
              ),
              Text(
                '₱${order.total.toStringAsFixed(2)}',
                style: const TextStyle(
                  color: darkGreen,
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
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
        ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: Container(
            width: 52,
            height: 52,
            color: lightGreen,
            child: product.image != null
                ? Image.asset(
                    product.image!,
                    fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) {
                      return const Icon(Icons.image_outlined, color: darkGreen);
                    },
                  )
                : const Icon(Icons.image_outlined, color: darkGreen),
          ),
        ),

        const SizedBox(width: 12),

        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                product.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: textDark,
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                ),
              ),

              const SizedBox(height: 3),

              Text(
                'Qty: ${item.quantity} ${product.unit ?? 'kg'}',
                style: const TextStyle(color: textGrey, fontSize: 12),
              ),
            ],
          ),
        ),

        const SizedBox(width: 8),

        Text(
          '₱${(product.price * item.quantity).toStringAsFixed(2)}',
          style: const TextStyle(
            color: textDark,
            fontSize: 13,
            fontWeight: FontWeight.w700,
          ),
        ),
      ],
    );
  }

  Widget _summaryRow(String title, String value) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(title, style: const TextStyle(color: textGrey, fontSize: 13)),
        Text(
          value,
          style: const TextStyle(
            color: textDark,
            fontSize: 13,
            fontWeight: FontWeight.w600,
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
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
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
          'Continue Shopping',
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
        ),
      ),
    );
  }
}
