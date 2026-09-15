import 'package:flutter/material.dart';

import '../../models/order.dart';
import '../../services/order_service.dart';
import '../../widgets/app_snackbar.dart';
import '../location/location_map_view_screen.dart';
import '../reviews/write_review_screen.dart';

class TrackOrderScreen extends StatefulWidget {
  const TrackOrderScreen({super.key, this.order});

  /// If an order is supplied, that exact order will be tracked.
  ///
  /// If null, the newest order from OrderService will be displayed.
  final Order? order;

  @override
  State<TrackOrderScreen> createState() => _TrackOrderScreenState();
}

class _TrackOrderScreenState extends State<TrackOrderScreen> {
  static const Color darkGreen = Color(0xFF175B2A);
  static const Color lightGreen = Color(0xFFEAF4EB);
  static const Color background = Color(0xFFF7FAF7);
  static const Color textDark = Color(0xFF26332A);
  static const Color textGrey = Color(0xFF68736C);
  static const Color borderColor = Color(0xFFDDE7DE);
  static const Color pendingColor = Color(0xFFD9E2DB);

  Order? _currentOrder;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _loadOrder();
  }

  void _loadOrder() {
    Order? loadedOrder;

    if (widget.order != null) {
      loadedOrder = widget.order;
    } else {
      loadedOrder = orderService.latestOrder;
    }

    if (!mounted) {
      return;
    }

    setState(() {
      _currentOrder = loadedOrder;
      _loading = false;
    });
  }

  /// Pull-to-refresh re-reads the order from the server, so the tracker shows
  /// whatever the seller has saved since this screen opened.
  Future<void> _refresh() async {
    final current = _currentOrder;
    if (current == null) {
      _loadOrder();
      return;
    }
    try {
      final fresh = await orderService.fetchOrder(current.id);
      if (mounted) setState(() => _currentOrder = fresh);
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showAppSnackBar(
        const SnackBar(content: Text('Could not refresh the order.')),
      );
    }
  }

  bool _busy = false;

  Future<void> _receiveOrder(Order order) async {
    if (_busy) return;
    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    try {
      final updated = await orderService.receiveOrder(order.id);
      if (!mounted) return;
      setState(() => _currentOrder = updated);
      if (updated.canReview) {
        await navigator.push(
          MaterialPageRoute(builder: (_) => WriteReviewScreen(order: updated)),
        );
      }
    } on OrderActionException catch (e) {
      if (!mounted) return;
      if (e.current != null) setState(() => _currentOrder = e.current);
      messenger.showAppSnackBar(SnackBar(content: Text(e.message)));
    } catch (_) {
      messenger.showAppSnackBar(
        const SnackBar(content: Text('Could not update the order. Please try again.')),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// The same read-only map the seller opens from their order details, on
  /// the drop-off point saved with this order.
  void _openDeliveryMap(Order order) {
    final delivery = order.deliveryLocation;
    if (delivery == null || _busy) return;
    final firstProduct = order.items.isNotEmpty ? order.items.first.product : null;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => LocationMapViewScreen(
          title: 'Delivery Location',
          deliveryLocation: delivery.point,
          deliveryAddress: delivery.displayLabel,
          deliveryInstructions: order.deliveryInstructions,
          sellerLocation: firstProduct?.sellerLocationPoint,
          sellerLabel: order.sellerName.isNotEmpty
              ? order.sellerName
              : 'Farm / Seller Location',
          sellerAddress: firstProduct?.sellerAddress ?? '',
          distanceKm: order.estimatedDistanceKm,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: background,
      appBar: _buildAppBar(),
      body: SafeArea(
        top: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 430),
            child: _loading
                ? const Center(
                    child: CircularProgressIndicator(color: darkGreen),
                  )
                : RefreshIndicator(
                    color: darkGreen,
                    backgroundColor: Colors.white,
                    onRefresh: _refresh,
                    child: _currentOrder == null
                        ? _buildEmptyState()
                        : _buildTrackingState(_currentOrder!),
                  ),
          ),
        ),
      ),
    );
  }

  PreferredSizeWidget _buildAppBar() {
    return AppBar(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.white,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      leading: IconButton(
        onPressed: () {
          Navigator.of(context).maybePop();
        },
        tooltip: 'Back',
        icon: const Icon(
          Icons.arrow_back_rounded,
          color: darkGreen,
          size: 26,
        ),
      ),
      title: const Text(
        'Track Order',
        style: TextStyle(
          color: textDark,
          fontSize: 20,
          fontWeight: FontWeight.w700,
        ),
      ),
      bottom: const PreferredSize(
        preferredSize: Size.fromHeight(1),
        child: Divider(height: 1, thickness: 1, color: borderColor),
      ),
    );
  }

  Widget _buildEmptyState() {
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(
        parent: BouncingScrollPhysics(),
      ),
      padding: const EdgeInsets.fromLTRB(24, 45, 24, 40),
      children: [
        const SizedBox(height: 30),

        Center(
          child: Container(
            width: 145,
            height: 145,
            decoration: const BoxDecoration(
              color: lightGreen,
              shape: BoxShape.circle,
            ),
            child: const Icon(
              Icons.local_shipping_outlined,
              color: darkGreen,
              size: 65,
            ),
          ),
        ),

        const SizedBox(height: 30),

        const Text(
          'No orders yet',
          textAlign: TextAlign.center,
          style: TextStyle(
            color: textDark,
            fontSize: 24,
            fontWeight: FontWeight.w800,
          ),
        ),

        const SizedBox(height: 30),

        SizedBox(
          width: double.infinity,
          height: 50,
          child: ElevatedButton(
            onPressed: () {
              Navigator.of(context).maybePop();
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: darkGreen,
              foregroundColor: Colors.white,
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ),
            child: const Text(
              'Continue Shopping',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
            ),
          ),
        ),

        const SizedBox(height: 10),

        TextButton.icon(
          onPressed: _loading ? null : _refresh,
          icon: const Icon(Icons.refresh_rounded, color: darkGreen),
          label: const Text(
            'Refresh orders',
            style: TextStyle(color: darkGreen, fontWeight: FontWeight.w600),
          ),
        ),
      ],
    );
  }

  Widget _buildTrackingState(Order order) {
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(
        parent: BouncingScrollPhysics(),
      ),
      padding: const EdgeInsets.fromLTRB(16, 18, 16, 35),
      children: [
        Text(
          'Order #${order.orderNumber}',
          style: const TextStyle(
            color: textGrey,
            fontSize: 14,
            fontWeight: FontWeight.w600,
          ),
        ),

        const SizedBox(height: 4),

        Text(
          _statusTitle(order),
          style: const TextStyle(
            color: textDark,
            fontSize: 22,
            fontWeight: FontWeight.w800,
          ),
        ),

        const SizedBox(height: 16),

        _buildStatusCard(order),

        if (OrderProgress.canReceive(order)) ...[
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: _busy ? null : () => _receiveOrder(order),
              icon: const Icon(Icons.inventory_2_outlined),
              label: const Text('Order Received'),
            ),
          ),
        ],

        if (order.isDelivery) ...[
          const SizedBox(height: 16),
          _buildDeliveryAddress(order),
        ],

        if (order.isMeetUp && order.meetupDetails.trim().isNotEmpty) ...[
          const SizedBox(height: 16),
          _buildMeetingPlace(order),
        ],

        const SizedBox(height: 16),

        _buildOrderInformation(order),
      ],
    );
  }

  /// What each step means to the buyer, index-aligned with
  /// [OrderProgress.steps].
  static const List<String> _stepDetails = [
    'Your order was placed',
    'The seller is preparing your order',
    'The seller has sent your order',
    'You received your order',
  ];

  Widget _buildStatusCard(Order order) {
    final isCancelled = order.status == OrderStatus.cancelled;
    final reached = OrderProgress.indexOf(order);
    const steps = OrderProgress.steps;

    return Container(
      padding: const EdgeInsets.fromLTRB(15, 18, 15, 8),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: borderColor),
      ),
      child: Column(
        children: [
          // Steps up to the stored status are done; nothing past it is ticked.
          for (var i = 0; i < steps.length; i++)
            _timelineItem(
              title: steps[i],
              subtitle: i <= reached && !(isCancelled && i > 0)
                  ? _stepDetails[i]
                  : 'Pending',
              completed: i <= reached,
              current: i == reached && !isCancelled,
              isLast: i == steps.length - 1,
            ),

          if (isCancelled)
            Container(
              margin: const EdgeInsets.only(top: 4, bottom: 10),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xFFFFF1F1),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFFF1CCCC)),
              ),
              child: const Row(
                children: [
                  Icon(Icons.cancel_outlined, color: Colors.red, size: 20),
                  SizedBox(width: 9),
                  Expanded(
                    child: Text(
                      'This order has been cancelled.',
                      style: TextStyle(
                        color: Color(0xFF9C3333),
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _timelineItem({
    required String title,
    required String subtitle,
    bool completed = false,
    bool current = false,
    required bool isLast,
  }) {
    // IntrinsicHeight lets a row grow when its text wraps, while the
    // connector line still stretches to meet the next step.
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: 34,
            child: Column(
              children: [
                Container(
                  width: 23,
                  height: 23,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: completed ? darkGreen : Colors.white,
                    border: Border.all(
                      color: completed || current ? darkGreen : pendingColor,
                      width: 2,
                    ),
                  ),
                  child: completed
                      ? const Icon(
                          Icons.check_rounded,
                          color: Colors.white,
                          size: 15,
                        )
                      : current
                      ? Center(
                          child: Container(
                            width: 8,
                            height: 8,
                            decoration: const BoxDecoration(
                              color: darkGreen,
                              shape: BoxShape.circle,
                            ),
                          ),
                        )
                      : null,
                ),

                if (!isLast)
                  Expanded(
                    child: Container(
                      width: 2,
                      color: completed ? darkGreen : const Color(0xFFE2E9E3),
                    ),
                  ),
              ],
            ),
          ),

          const SizedBox(width: 8),

          Expanded(
            child: Padding(
              padding: EdgeInsets.only(bottom: isLast ? 8 : 20),
              child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    color: completed || current ? textDark : textGrey,
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                  ),
                ),

                const SizedBox(height: 4),

                Text(
                  subtitle,
                  style: const TextStyle(
                    color: textGrey,
                    fontSize: 13,
                    height: 1.3,
                  ),
                ),
              ],
            ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildOrderInformation(Order order) {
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
          _infoRow('Payment', order.paymentMethod),

          const SizedBox(height: 10),

          _infoRow(
            order.items.length == 1 ? 'Items (1)' : 'Items (${order.items.length})',
            '₱${order.subtotal.toStringAsFixed(2)}',
          ),

          if (order.shipping > 0) ...[
            const SizedBox(height: 10),
            _infoRow('Delivery fee', '₱${order.shipping.toStringAsFixed(2)}'),
          ],

          const SizedBox(height: 12),

          const Divider(height: 1, color: borderColor),

          const SizedBox(height: 12),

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
              Flexible(
                child: Text(
                  '₱${order.total.toStringAsFixed(2)}',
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

  Widget _infoRow(String label, String value) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Flexible(
          child: Text(label, style: const TextStyle(color: textGrey, fontSize: 15)),
        ),

        const SizedBox(width: 20),

        Flexible(
          child: Text(
            value,
            textAlign: TextAlign.right,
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

  Widget _buildDeliveryAddress(Order order) {
    final address = order.address;

    return Container(
      padding: const EdgeInsets.all(15),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: borderColor),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 42,
            height: 42,
            decoration: const BoxDecoration(
              color: lightGreen,
              shape: BoxShape.circle,
            ),
            child: const Icon(
              Icons.location_on_outlined,
              color: darkGreen,
              size: 23,
            ),
          ),

          const SizedBox(width: 12),

          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Delivery address',
                  style: TextStyle(
                    color: textDark,
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),

                if (address.fullName.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    address.fullName,
                    style: const TextStyle(
                      color: textDark,
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],

                if (address.displayAddress.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    address.displayAddress,
                    style: const TextStyle(
                      color: textDark,
                      fontSize: 14,
                      height: 1.4,
                    ),
                  ),
                ],

                if (order.hasDeliveryLocation) ...[
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      onPressed: () => _openDeliveryMap(order),
                      icon: const Icon(Icons.map_outlined, size: 22),
                      label: const Text('View on map'),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// The meeting place agreed with the seller, as stored on the order.
  Widget _buildMeetingPlace(Order order) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(15),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: borderColor),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.handshake_outlined, color: darkGreen, size: 23),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Meeting place',
                  style: TextStyle(
                    color: textDark,
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  order.meetupDetails.trim(),
                  style: const TextStyle(color: textDark, fontSize: 14, height: 1.4),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  String _statusTitle(Order order) {
    if (order.awaitingHarvest) {
      return 'Waiting for the harvest';
    }

    switch (order.status) {
      case OrderStatus.toPay:
        return 'Order placed';
      case OrderStatus.toShip:
        return 'Your order is being prepared';
      case OrderStatus.toReceive:
        return 'Your order is on the way';
      case OrderStatus.completed:
        return 'Order received';
      case OrderStatus.cancelled:
        return 'Order cancelled';
    }
  }
}
