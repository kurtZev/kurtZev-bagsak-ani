import 'package:flutter/material.dart';

import '../../models/order.dart';
import '../../models/cart_item.dart';
import '../../widgets/safe_network_image.dart';
import 'track_order_screen.dart';
import '../home/home_screen.dart';
import '../../theme/app_colors.dart';
import '../../widgets/motion.dart';

class OrderConfirmationScreen extends StatelessWidget {
  const OrderConfirmationScreen({
    super.key,
    required this.order,
  });

  final Order order;


  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.primaryBackground,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 30, 16, 30),
              children: [
                _buildSuccessIcon(),

                const SizedBox(height: 20),

                Text(
                  'Order placed!',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: AppColors.primaryGreen,
                    fontSize: 26,
                    fontWeight: FontWeight.w800,
                  ),
                ),

                const SizedBox(height: 6),

                Text(
                  'Order #${order.orderNumber}',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: AppColors.secondaryText,
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),

                const SizedBox(height: 8),

                Text(
                  'The seller will prepare it soon.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: AppColors.primaryText, fontSize: 16, height: 1.4),
                ),

                const SizedBox(height: 24),

                Entrance(
                  delay: const Duration(milliseconds: 150),
                  child: _buildOrderSummary(),
                ),

                const SizedBox(height: 24),

                Entrance(
                  delay: const Duration(milliseconds: 230),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _buildTrackButton(context),

                      const SizedBox(height: 12),

                      _buildHomeButton(context),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // SUCCESS ICON — a one-time celebration: it's fully visible within the
  // first ~150ms, and only the scale carries the slight overshoot as it
  // settles.
  static const Curve _successFade = Interval(0, 0.36, curve: Curves.easeOut);

  Widget _buildSuccessIcon() {
    return Center(
      child: Builder(
        builder: (context) => TweenAnimationBuilder<double>(
          tween: Tween(begin: 0, end: 1),
          duration: AppMotion.reduced(context)
              ? Duration.zero
              : const Duration(milliseconds: 420),
          curve: Curves.linear,
          builder: (context, t, child) => Opacity(
            opacity: _successFade.transform(t),
            child: Transform.scale(
              scale: 0.8 + 0.2 * Curves.easeOutBack.transform(t),
              child: child,
            ),
          ),
          child: Container(
            width: 88,
            height: 88,
            decoration: BoxDecoration(
              color: AppColors.elevatedSurface,
              shape: BoxShape.circle,
            ),
            child: Icon(Icons.check_rounded, color: AppColors.primaryGreen, size: 48),
          ),
        ),
      ),
    );
  }

  // ORDER SUMMARY
  Widget _buildOrderSummary() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Items',
            style: TextStyle(
              color: AppColors.primaryText,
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

          Divider(color: AppColors.border),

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
              Flexible(
                child: Text(
                  'Total',
                  style: TextStyle(
                    color: AppColors.primaryText,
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
                  style: TextStyle(
                    color: AppColors.primaryGreen,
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
                style: TextStyle(
                  color: AppColors.primaryText,
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                ),
              ),

              Text(
                '${item.quantity} ${product.unit ?? 'kg'}',
                style: TextStyle(color: AppColors.secondaryText, fontSize: 14),
              ),

              Text(
                '₱${(product.price * item.quantity).toStringAsFixed(2)}',
                style: TextStyle(
                  color: AppColors.primaryText,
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
          child: Text(title, style: TextStyle(color: AppColors.secondaryText, fontSize: 15)),
        ),
        const SizedBox(width: 12),
        Flexible(
          child: Text(
            value,
            textAlign: TextAlign.end,
            style: TextStyle(
              color: AppColors.primaryText,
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
      child: PressScale(child: ElevatedButton(
        onPressed: () {
          Navigator.of(context).pushReplacement(
            MaterialPageRoute(builder: (_) => TrackOrderScreen(order: order)),
          );
        },
        style: ElevatedButton.styleFrom(
          backgroundColor: AppColors.primaryGreen,
          foregroundColor: AppColors.onPrimary,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(15),
          ),
        ),
        child: const Text(
          'Track Order',
          style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
        ),
      )),
    );
  }

  // HOME
  Widget _buildHomeButton(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      height: 52,
      child: PressScale(child: OutlinedButton(
        onPressed: () {
          Navigator.of(context).pushAndRemoveUntil(
            MaterialPageRoute(builder: (_) => const HomeScreen()),
            (route) => false,
          );
        },
        style: OutlinedButton.styleFrom(
          foregroundColor: AppColors.primaryGreen,
          side: BorderSide(color: AppColors.primaryGreen, width: 1.3),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(15),
          ),
        ),
        child: const Text(
          'Back to Home',
          style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
        ),
      )),
    );
  }
}
