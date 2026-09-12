import 'package:flutter/material.dart';

import '../../models/order.dart';
import '../../models/review.dart';
import '../../services/review_service.dart';
import '../../widgets/review_card.dart';
import '../../widgets/safe_network_image.dart';
import '../../widgets/star_rating.dart';
import '../location/location_map_view_screen.dart';
import '../reviews/write_review_screen.dart';

class OrderDetailsScreen extends StatefulWidget {
  final Order order;

  const OrderDetailsScreen({super.key, required this.order});

  @override
  State<OrderDetailsScreen> createState() => _OrderDetailsScreenState();
}

class _OrderDetailsScreenState extends State<OrderDetailsScreen> {
  Order get order => widget.order;

  /// Review state for this transaction, refreshed from the backend so the
  /// screen never shows a stale "Leave a Review" prompt.
  OrderReviewStatus _reviewStatus = const OrderReviewStatus();
  bool _isLoadingReview = true;

  @override
  void initState() {
    super.initState();
    _reviewStatus = order.reviewStatus;
    _loadReviewStatus();
  }

  Future<void> _loadReviewStatus() async {
    final orderId = int.tryParse(order.id);
    if (orderId == null || orderId <= 0) {
      setState(() => _isLoadingReview = false);
      return;
    }

    try {
      final status = await reviewService.getOrderReviewStatus(orderId);
      if (!mounted) return;
      setState(() {
        _reviewStatus = status;
        order.reviewStatus = status;
        _isLoadingReview = false;
      });
    } catch (_) {
      // Falls back to whatever the order list already told us.
      if (mounted) setState(() => _isLoadingReview = false);
    }
  }

  Future<void> _openReviewScreen({Review? existing}) async {
    final result = await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => WriteReviewScreen(order: order, existingReview: existing),
      ),
    );
    if (result != null) {
      await _loadReviewStatus();
    }
  }

  /// Opens the shared read-only map on this order's drop-off point, with the
  /// farm alongside it when the seller has pinned one.
  void _viewDeliveryLocation(BuildContext context, Order order) {
    final delivery = order.deliveryLocation;
    if (delivery == null) return;

    final sellerPoint = order.items.isNotEmpty
        ? order.items.first.product.sellerLocationPoint
        : null;

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => LocationMapViewScreen(
          title: 'Delivery Location',
          deliveryLocation: delivery.point,
          deliveryAddress: delivery.displayLabel,
          deliveryInstructions: order.deliveryInstructions,
          sellerLocation: sellerPoint,
          sellerLabel: order.sellerName.isNotEmpty
              ? order.sellerName
              : 'Farm / Seller Location',
          sellerAddress: order.items.isNotEmpty
              ? order.items.first.product.sellerAddress
              : '',
          distanceKm: order.estimatedDistanceKm,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    const darkGreen = Color(0xFF175B2A);
    const softText = Color(0xFF6B756E);
    const softBorder = Color(0xFFD9E5DC);
    const lightGreen = Color(0xFFE8F2EC);

    final address = order.address;
    final orderStatus = order.status;
    final allStages = ['Ordered', 'Packed', 'Shipped', 'Delivered'];

    final currentIndex = switch (orderStatus) {
      OrderStatus.toPay => 0,
      OrderStatus.toShip => 2,
      OrderStatus.toReceive => 3,
      OrderStatus.completed => 3,
      OrderStatus.cancelled => 0,
    };

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 960),
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 8,
                  ),
                  child: Row(
                    children: [
                      IconButton(
                        onPressed: () => Navigator.pop(context),
                        icon: const Icon(
                          Icons.arrow_back_ios_new_rounded,
                          color: darkGreen,
                        ),
                        splashRadius: 20,
                      ),
                      const Expanded(
                        child: Text(
                          'Order Details',
                          style: TextStyle(
                            color: darkGreen,
                            fontSize: 19,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            Flexible(
                              child: Text(
                                'Order ID: ${order.id}',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 14,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 8,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xFFFFF1B8),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Text(
                            'Status: ${order.status.label}',
                            style: const TextStyle(
                              color: darkGreen,
                              fontWeight: FontWeight.w700,
                              fontSize: 12,
                            ),
                          ),
                        ),
                        const SizedBox(height: 18),
                        // Grows past 54px when a stage label needs two lines on
                        // a narrow screen, instead of clipping the tracker.
                        ConstrainedBox(
                          constraints: const BoxConstraints(minHeight: 54),
                          child: Row(
                            children: List.generate(allStages.length, (index) {
                              final isCompleted = index <= currentIndex;
                              final isCurrent = index == currentIndex;
                              return Expanded(
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Column(
                                        children: [
                                          Container(
                                            width: 20,
                                            height: 20,
                                            decoration: BoxDecoration(
                                              color: isCompleted
                                                  ? darkGreen
                                                  : Colors.white,
                                              shape: BoxShape.circle,
                                              border: Border.all(
                                                color: isCompleted
                                                    ? darkGreen
                                                    : const Color(0xFFBFC9C3),
                                              ),
                                            ),
                                            child: isCompleted
                                                ? const Icon(
                                                    Icons.check,
                                                    size: 14,
                                                    color: Colors.white,
                                                  )
                                                : (isCurrent
                                                      ? const Icon(
                                                          Icons.circle,
                                                          size: 10,
                                                          color: darkGreen,
                                                        )
                                                      : null),
                                          ),
                                          const SizedBox(height: 6),
                                          Text(
                                            allStages[index],
                                            textAlign: TextAlign.center,
                                            style: TextStyle(
                                              fontSize: 9,
                                              color: isCompleted
                                                  ? darkGreen
                                                  : softText,
                                              fontWeight: isCurrent
                                                  ? FontWeight.w700
                                                  : FontWeight.w500,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    if (index < allStages.length - 1)
                                      Expanded(
                                        child: Container(
                                          height: 2,
                                          color: index < currentIndex
                                              ? darkGreen
                                              : const Color(0xFFDBE4E0),
                                        ),
                                      ),
                                  ],
                                ),
                              );
                            }),
                          ),
                        ),
                        const SizedBox(height: 18),
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: lightGreen,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: softBorder),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'Delivery Address',
                                style: TextStyle(
                                  fontWeight: FontWeight.w700,
                                  color: Color(0xFF26352B),
                                ),
                              ),
                              const SizedBox(height: 8),
                              Text(
                                '${address.fullName} | ${address.phone}',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                  color: Color(0xFF26352B),
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                '${address.street}, ${address.barangay}, ${address.city}, ${address.region}, ${address.postalCode}',
                                style: const TextStyle(
                                  color: Color(0xFF6B756E),
                                  fontSize: 12,
                                ),
                              ),

                              // The exact drop-off pinned at checkout. Absent
                              // on meet-up / pickup orders and on orders
                              // placed before the map feature.
                              if (order.hasDeliveryLocation) ...[
                                const SizedBox(height: 10),
                                const Text(
                                  'Delivery Location',
                                  style: TextStyle(
                                    fontWeight: FontWeight.w700,
                                    color: Color(0xFF26352B),
                                    fontSize: 13,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  '📍 ${order.deliveryLocation!.displayLabel}',
                                  style: const TextStyle(
                                    color: Color(0xFF6B756E),
                                    fontSize: 12,
                                    height: 1.35,
                                  ),
                                ),
                                if (order.deliveryInstructions.trim().isNotEmpty) ...[
                                  const SizedBox(height: 4),
                                  Text(
                                    order.deliveryInstructions.trim(),
                                    style: const TextStyle(
                                      color: Color(0xFF6B756E),
                                      fontSize: 11.5,
                                      fontStyle: FontStyle.italic,
                                    ),
                                  ),
                                ],
                                const SizedBox(height: 6),
                                SizedBox(
                                  height: 38,
                                  child: OutlinedButton.icon(
                                    onPressed: () =>
                                        _viewDeliveryLocation(context, order),
                                    icon: const Icon(Icons.map_outlined, size: 16),
                                    label: const Text(
                                      'View Delivery Location',
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                    style: OutlinedButton.styleFrom(
                                      foregroundColor: darkGreen,
                                      side: const BorderSide(color: darkGreen),
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(11),
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                        const SizedBox(height: 18),
                        const Text(
                          'Items Ordered',
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 15,
                          ),
                        ),
                        const SizedBox(height: 10),
                        ...order.items.map(
                          (item) => Container(
                            margin: const EdgeInsets.only(bottom: 12),
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: softBorder),
                            ),
                            child: Row(
                              children: [
                                // Order items carry a remote `image_url`, not a
                                // bundled asset path.
                                SafeNetworkImage(
                                  source: item.product.image,
                                  width: 58,
                                  height: 58,
                                  borderRadius: BorderRadius.circular(10),
                                  placeholderIconSize: 28,
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        item.product.name,
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w700,
                                          color: Color(0xFF26352B),
                                        ),
                                      ),
                                      const SizedBox(height: 4),
                                      Text(
                                        item.product.seller,
                                        style: const TextStyle(
                                          color: softText,
                                          fontSize: 11,
                                        ),
                                      ),
                                      const SizedBox(height: 6),
                                      Row(
                                        mainAxisAlignment:
                                            MainAxisAlignment.spaceBetween,
                                        children: [
                                          Flexible(
                                            child: Text(
                                              '₱${item.product.price.toStringAsFixed(0)}/${item.product.unit ?? 'kg'}',
                                              style: const TextStyle(
                                                color: Color(0xFF26352B),
                                                fontWeight: FontWeight.w600,
                                                fontSize: 12,
                                              ),
                                            ),
                                          ),
                                          Flexible(
                                            child: Text(
                                              'Qty: ${item.quantity}',
                                              style: const TextStyle(
                                                color: softText,
                                                fontSize: 12,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 18),
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: softBorder),
                          ),
                          child: Column(
                            children: [
                              _summaryRow(
                                'Subtotal',
                                '₱${order.subtotal.toStringAsFixed(2)}',
                              ),
                              const SizedBox(height: 8),
                              _summaryRow(
                                'Shipping Fee',
                                '₱${order.shipping.toStringAsFixed(2)}',
                              ),
                              const Divider(height: 18),
                              _summaryRow(
                                'Total Payment',
                                '₱${order.total.toStringAsFixed(2)}',
                                isBold: true,
                              ),
                              const SizedBox(height: 12),
                              Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  Flexible(
                                    child: const Text(
                                      'Payment Method:',
                                      style: TextStyle(color: softText),
                                    ),
                                  ),
                                  Flexible(
                                    child: Text(
                                      order.paymentMethod,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w600,
                                        color: Color(0xFF26352B),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 8),
                              Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  Flexible(
                                    child: const Text(
                                      'Order Date:',
                                      style: TextStyle(color: softText),
                                    ),
                                  ),
                                  Flexible(
                                    child: Text(
                                      '${order.createdAt.day}/${order.createdAt.month}/${order.createdAt.year} ${_formatTime(order.createdAt)}',
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w600,
                                        color: Color(0xFF26352B),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                        // BUYER REVIEW — completed transactions only
                        if (order.status == OrderStatus.completed) ...[
                          const SizedBox(height: 18),
                          _buildReviewSection(),
                        ],

                        const SizedBox(height: 20),
                        SizedBox(
                          width: double.infinity,
                          child: ElevatedButton(
                            onPressed: () {
                              showDialog(
                                context: context,
                                builder: (_) => AlertDialog(
                                  title: const Text('Order Status'),
                                  content: const Text(
                                    '✓ Order Placed\n✓ Order Packed\n● Order Shipped\n○ Order Delivered',
                                  ),
                                  actions: [
                                    TextButton(
                                      onPressed: () => Navigator.pop(context),
                                      child: const Text('Close'),
                                    ),
                                  ],
                                ),
                              );
                            },
                            style: ElevatedButton.styleFrom(
                              backgroundColor: darkGreen,
                              foregroundColor: Colors.white,
                              minimumSize: const Size.fromHeight(48),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                            child: const Text('Track Order'),
                          ),
                        ),
                        const SizedBox(height: 16),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// "How was your purchase?" prompt, or the review the buyer already left.
  Widget _buildReviewSection() {
    if (_isLoadingReview) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 16),
        child: Center(
          child: SizedBox(
            width: 22,
            height: 22,
            child: CircularProgressIndicator(strokeWidth: 2, color: kReviewDarkGreen),
          ),
        ),
      );
    }

    if (_reviewStatus.canReview) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: kReviewLightGreen,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: kReviewBorder),
        ),
        child: Column(
          children: [
            const Text(
              'How was your purchase?',
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                color: kReviewTextDark,
              ),
            ),
            const SizedBox(height: 4),
            const Text(
              'Rate the seller and help other buyers shop with confidence.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 11.5, color: kReviewSoftText, height: 1.4),
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                onPressed: () => _openReviewScreen(),
                icon: const Icon(Icons.star_rounded, size: 18, color: kStarColor),
                label: const Text(
                  'Leave a Review',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: kReviewDarkGreen,
                  foregroundColor: Colors.white,
                  minimumSize: const Size.fromHeight(46),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
              ),
            ),
          ],
        ),
      );
    }

    if (_reviewStatus.reviews.isNotEmpty) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.check_circle_rounded, size: 17, color: kReviewDarkGreen),
              const SizedBox(width: 6),
              const Text(
                'Reviewed',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: kReviewDarkGreen,
                ),
              ),
              const Spacer(),
              if (_reviewStatus.reviews.first.isEditable)
                TextButton(
                  onPressed: () => _openReviewScreen(existing: _reviewStatus.reviews.first),
                  style: TextButton.styleFrom(
                    foregroundColor: kReviewDarkGreen,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                  ),
                  child: const Text(
                    'Edit',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),
          ..._reviewStatus.reviews.map(
            (review) => ReviewCard(review: review, showSellerName: true),
          ),
        ],
      );
    }

    return const SizedBox.shrink();
  }

  Widget _summaryRow(String label, String value, {bool isBold = false}) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Flexible(
          child: Text(
            label,
            style: TextStyle(
              color: const Color(0xFF26352B),
              fontWeight: isBold ? FontWeight.w700 : FontWeight.w500,
            ),
          ),
        ),
        Flexible(
          child: Text(
            value,
            style: TextStyle(
              color: const Color(0xFF26352B),
              fontWeight: isBold ? FontWeight.w700 : FontWeight.w500,
            ),
          ),
        ),
      ],
    );
  }

  String _formatTime(DateTime dateTime) {
    final hour = dateTime.hour;
    final minute = dateTime.minute.toString().padLeft(2, '0');
    final suffix = hour >= 12 ? 'PM' : 'AM';
    final hour12 = hour % 12 == 0 ? 12 : hour % 12;
    return '$hour12:$minute $suffix';
  }
}
