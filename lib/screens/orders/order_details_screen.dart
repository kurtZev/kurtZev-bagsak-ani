import 'package:flutter/material.dart';

import '../../models/address.dart';
import '../../models/order.dart';
import '../../models/review.dart';
import '../../services/order_service.dart';
import '../../services/review_service.dart';
import '../../widgets/app_snackbar.dart';
import '../../widgets/meeting_place_dialog.dart';
import '../../widgets/review_card.dart';
import '../../widgets/safe_network_image.dart';
import '../../widgets/star_rating.dart';
import '../location/location_map_view_screen.dart';
import '../reviews/write_review_screen.dart';
import 'track_order_screen.dart';

class OrderDetailsScreen extends StatefulWidget {
  final Order order;

  const OrderDetailsScreen({super.key, required this.order});

  @override
  State<OrderDetailsScreen> createState() => _OrderDetailsScreenState();
}

class _OrderDetailsScreenState extends State<OrderDetailsScreen> {
  /// The order as last confirmed by the server; replaced after every action.
  late Order _order = widget.order;
  Order get order => _order;

  /// Review state for this transaction, refreshed from the backend so the
  /// screen never shows a stale "Leave a Review" prompt.
  OrderReviewStatus _reviewStatus = const OrderReviewStatus();
  bool _isLoadingReview = true;

  /// Blocks a second tap while a push or a server action is still running.
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _reviewStatus = order.reviewStatus;
    _loadReviewStatus();
  }

  /// Re-reads the order so the status, buttons and tracker follow what the
  /// seller has actually saved.
  Future<void> _refreshOrder() async {
    try {
      final fresh = await orderService.fetchOrder(order.id);
      if (!mounted) return;
      setState(() => _order = fresh);
      if (fresh.status == OrderStatus.completed) await _loadReviewStatus();
    } catch (_) {
      // Keeps the last known order rather than guessing a status.
    }
  }

  Future<void> _openTrackOrder() async {
    if (_busy) return;
    _busy = true;
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => TrackOrderScreen(order: order)),
    );
    _busy = false;
    await _refreshOrder();
  }

  Future<void> _cancelOrder() async {
    if (_busy) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Cancel this order?'),
        content: const Text(
          'The seller will see that you cancelled. This cannot be undone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Keep order'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            style: TextButton.styleFrom(foregroundColor: const Color(0xFFC62828)),
            child: const Text('Cancel order'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final updated = await orderService.cancelOrder(order.id);
      if (!mounted) return;
      setState(() => _order = updated);
      messenger.showAppSnackBar(const SnackBar(content: Text('Order cancelled')));
    } on OrderActionException catch (e) {
      // e.g. the seller shipped while the dialog was open.
      if (!mounted) return;
      if (e.current != null) setState(() => _order = e.current!);
      messenger.showAppSnackBar(SnackBar(content: Text(e.message)));
    } catch (_) {
      messenger.showAppSnackBar(
        const SnackBar(content: Text('Could not cancel the order. Please try again.')),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _receiveOrder() async {
    if (_busy) return;
    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final updated = await orderService.receiveOrder(order.id);
      if (!mounted) return;
      setState(() {
        _order = updated;
        _reviewStatus = updated.reviewStatus;
        _isLoadingReview = false;
        _busy = false;
      });
      if (updated.canReview) await _openReviewScreen();
    } on OrderActionException catch (e) {
      if (!mounted) return;
      if (e.current != null) setState(() => _order = e.current!);
      messenger.showAppSnackBar(SnackBar(content: Text(e.message)));
    } catch (_) {
      messenger.showAppSnackBar(
        const SnackBar(content: Text('Could not update the order. Please try again.')),
      );
    } finally {
      if (mounted && _busy) setState(() => _busy = false);
    }
  }

  Future<void> _editMeetingPlace() async {
    if (_busy) return;
    final text = await showMeetingPlaceDialog(context, initial: order.meetupDetails);
    if (text == null || !mounted) return;
    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await orderService.updateMeetupDetails(order.id, text);
      await _refreshOrder();
      messenger.showAppSnackBar(const SnackBar(content: Text('Meeting place saved')));
    } catch (e) {
      messenger.showAppSnackBar(SnackBar(content: Text(e.toString())));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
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
    if (_busy) return;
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
    const allStages = OrderProgress.steps;
    final currentIndex = OrderProgress.indexOf(order);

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
                        tooltip: 'Back',
                        icon: const Icon(
                          Icons.arrow_back_rounded,
                          color: darkGreen,
                          size: 26,
                        ),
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
                        Text(
                          'Order #${order.orderNumber}',
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 15,
                            color: Color(0xFF26352B),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 8,
                          ),
                          decoration: BoxDecoration(
                            color: orderStatus == OrderStatus.cancelled
                                ? const Color(0xFFF9D7D7)
                                : const Color(0xFFFFF1B8),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Text(
                            order.statusLabel,
                            style: const TextStyle(
                              color: Color(0xFF26352B),
                              fontWeight: FontWeight.w700,
                              fontSize: 15,
                            ),
                          ),
                        ),
                        const SizedBox(height: 18),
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
                                      flex: 2,
                                      child: Column(
                                        children: [
                                          Container(
                                            width: 26,
                                            height: 26,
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
                                                    size: 18,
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
                                          // One line always: shrinks on narrow
                                          // phones rather than splitting a word.
                                          FittedBox(
                                            fit: BoxFit.scaleDown,
                                            child: Text(
                                              allStages[index],
                                              maxLines: 1,
                                              softWrap: false,
                                              style: TextStyle(
                                                fontSize: 12,
                                                color: isCompleted
                                                    ? darkGreen
                                                    : softText,
                                                fontWeight: isCurrent
                                                    ? FontWeight.w700
                                                    : FontWeight.w500,
                                              ),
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
                          width: double.infinity,
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: lightGreen,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: softBorder),
                          ),
                          child: order.isDelivery
                              ? _buildDeliveryInfo(order, address)
                              : _buildHandoverInfo(order),
                        ),
                        const SizedBox(height: 18),
                        const Text(
                          'Items',
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 17,
                            color: Color(0xFF26352B),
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
                                          fontSize: 15,
                                          color: Color(0xFF26352B),
                                        ),
                                      ),
                                      if (item.product.seller.isNotEmpty)
                                        Text(
                                          item.product.seller,
                                          style: const TextStyle(
                                            color: softText,
                                            fontSize: 13,
                                          ),
                                        ),
                                      const SizedBox(height: 4),
                                      Text(
                                        '${item.quantity} × ₱${item.product.price.toStringAsFixed(0)}/${item.product.unit ?? 'kg'}',
                                        style: const TextStyle(
                                          color: Color(0xFF26352B),
                                          fontWeight: FontWeight.w600,
                                          fontSize: 14,
                                        ),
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
                                'Items',
                                '₱${order.subtotal.toStringAsFixed(2)}',
                              ),
                              if (order.shipping > 0) ...[
                                const SizedBox(height: 8),
                                _summaryRow(
                                  'Delivery fee',
                                  '₱${order.shipping.toStringAsFixed(2)}',
                                ),
                              ],
                              const SizedBox(height: 8),
                              _summaryRow('Payment', order.paymentMethod),
                              const SizedBox(height: 8),
                              _summaryRow(
                                'Ordered',
                                '${order.createdAt.day}/${order.createdAt.month}/${order.createdAt.year} ${_formatTime(order.createdAt)}',
                              ),
                              const Divider(height: 22),
                              _summaryRow(
                                'Total',
                                '₱${order.total.toStringAsFixed(2)}',
                                isBold: true,
                              ),
                            ],
                          ),
                        ),
                        // BUYER REVIEW — completed transactions only
                        if (order.status == OrderStatus.completed) ...[
                          const SizedBox(height: 18),
                          _buildReviewSection(),
                        ],

                        // TRACK ORDER — opens the real tracking screen (the
                        // old button showed a fixed, made-up status list).
                        if (orderStatus != OrderStatus.completed &&
                            orderStatus != OrderStatus.cancelled) ...[
                          const SizedBox(height: 20),
                          SizedBox(
                            width: double.infinity,
                            child: ElevatedButton.icon(
                              onPressed: _busy ? null : _openTrackOrder,
                              icon: const Icon(Icons.local_shipping_outlined),
                              label: const Text('Track Order'),
                            ),
                          ),
                        ],

                        // ORDER RECEIVED — once the seller has shipped.
                        if (OrderProgress.canReceive(order)) ...[
                          const SizedBox(height: 12),
                          SizedBox(
                            width: double.infinity,
                            child: ElevatedButton.icon(
                              onPressed: _busy ? null : _receiveOrder,
                              icon: const Icon(Icons.inventory_2_outlined),
                              label: const Text('Order Received'),
                            ),
                          ),
                        ],

                        // CANCEL ORDER — only until the seller ships.
                        if (OrderProgress.canCancel(order)) ...[
                          const SizedBox(height: 12),
                          SizedBox(
                            width: double.infinity,
                            child: OutlinedButton.icon(
                              onPressed: _busy ? null : _cancelOrder,
                              style: OutlinedButton.styleFrom(
                                foregroundColor: const Color(0xFFC62828),
                                side: const BorderSide(color: Color(0xFFC62828)),
                                minimumSize: const Size.fromHeight(48),
                              ),
                              icon: const Icon(Icons.cancel_outlined),
                              label: const Text('Cancel Order'),
                            ),
                          ),
                        ],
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
              'How was your order?',
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w700,
                color: kReviewTextDark,
              ),
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                onPressed: () => _openReviewScreen(),
                icon: const Icon(Icons.star_rounded, size: 24, color: kStarColor),
                label: const Text('Write a review'),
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
              const Icon(Icons.check_circle_rounded, size: 22, color: kReviewDarkGreen),
              const SizedBox(width: 6),
              const Text(
                'Your review',
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                  color: kReviewDarkGreen,
                ),
              ),
              const Spacer(),
              if (_reviewStatus.reviews.first.isEditable)
                TextButton.icon(
                  onPressed: () => _openReviewScreen(existing: _reviewStatus.reviews.first),
                  icon: const Icon(Icons.edit_outlined, size: 20),
                  label: const Text('Edit'),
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

  /// Where the order goes: the delivery address and drop-off pin.
  Widget _buildDeliveryInfo(Order order, Address address) {
    const textDark = Color(0xFF26352B);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Row(
          children: [
            Icon(Icons.local_shipping_outlined, size: 22, color: Color(0xFF175B2A)),
            SizedBox(width: 8),
            Text(
              'Delivery',
              style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16, color: textDark),
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (address.fullName.isNotEmpty || address.phone.isNotEmpty)
          Text(
            [address.fullName, address.phone].where((s) => s.isNotEmpty).join(' · '),
            style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15, color: textDark),
          ),
        if (address.displayAddress.isNotEmpty) ...[
          const SizedBox(height: 4),
          Text(
            address.displayAddress,
            style: const TextStyle(color: textDark, fontSize: 14, height: 1.35),
          ),
        ],
        if (order.deliveryInstructions.trim().isNotEmpty) ...[
          const SizedBox(height: 4),
          Text(
            'Note: ${order.deliveryInstructions.trim()}',
            style: const TextStyle(color: Color(0xFF5C665F), fontSize: 14),
          ),
        ],

        // The exact drop-off pinned at checkout. Absent on orders placed
        // before the map feature.
        if (order.hasDeliveryLocation) ...[
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: () => _viewDeliveryLocation(context, order),
              icon: const Icon(Icons.map_outlined, size: 22),
              label: const Text('View on map'),
            ),
          ),
        ],
      ],
    );
  }

  /// Meet-up and pickup orders have no delivery address to show.
  Widget _buildHandoverInfo(Order order) {
    const textDark = Color(0xFF26352B);
    final isPickup = order.isPickup;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(
              isPickup ? Icons.storefront_outlined : Icons.handshake_outlined,
              size: 22,
              color: const Color(0xFF175B2A),
            ),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                isPickup ? 'Pick up at store' : 'Meet up with seller',
                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16, color: textDark),
              ),
            ),
          ],
        ),
        if (order.meetupDetails.trim().isNotEmpty) ...[
          const SizedBox(height: 6),
          Text(
            order.meetupDetails.trim(),
            style: const TextStyle(color: textDark, fontSize: 14, height: 1.35),
          ),
        ],
        // The meeting place is shared with the seller; either side may set it
        // while the order is still active.
        if (order.isMeetUp &&
            order.status != OrderStatus.completed &&
            order.status != OrderStatus.cancelled) ...[
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: _busy ? null : _editMeetingPlace,
              icon: const Icon(Icons.edit_location_alt_outlined, size: 22),
              label: Text(
                order.meetupDetails.trim().isEmpty
                    ? 'Set meeting place'
                    : 'Change meeting place',
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _summaryRow(String label, String value, {bool isBold = false}) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Flexible(
          child: Text(
            label,
            style: TextStyle(
              color: isBold ? const Color(0xFF26352B) : const Color(0xFF5C665F),
              fontSize: isBold ? 18 : 15,
              fontWeight: isBold ? FontWeight.w700 : FontWeight.w500,
            ),
          ),
        ),
        const SizedBox(width: 12),
        Flexible(
          child: Text(
            value,
            textAlign: TextAlign.end,
            style: TextStyle(
              color: isBold ? const Color(0xFF175B2A) : const Color(0xFF26352B),
              fontSize: isBold ? 20 : 15,
              fontWeight: isBold ? FontWeight.w800 : FontWeight.w600,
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
