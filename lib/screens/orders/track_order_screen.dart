import 'package:flutter/material.dart';

import '../../models/order.dart';
import '../../services/order_service.dart';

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

  Future<void> _refresh() async {
    if (mounted) {
      setState(() {
        _loading = true;
      });
    }

    await Future.delayed(const Duration(milliseconds: 350));

    if (!mounted) {
      return;
    }

    _loadOrder();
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
        icon: const Icon(
          Icons.arrow_back_ios_new_rounded,
          color: darkGreen,
          size: 20,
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

        const SizedBox(height: 10),

        const Text(
          'You don’t have any orders to track right now.',
          textAlign: TextAlign.center,
          style: TextStyle(color: textGrey, fontSize: 15, height: 1.5),
        ),

        const SizedBox(height: 8),

        const Text(
          'Once you place an order, its delivery status will appear here.',
          textAlign: TextAlign.center,
          style: TextStyle(color: textGrey, fontSize: 14, height: 1.5),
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
        const Text(
          'Order ID',
          style: TextStyle(
            color: textGrey,
            fontSize: 12,
            fontWeight: FontWeight.w500,
          ),
        ),

        const SizedBox(height: 4),

        Text(
          order.id,
          style: const TextStyle(
            color: textDark,
            fontSize: 15,
            fontWeight: FontWeight.w700,
          ),
        ),

        const SizedBox(height: 14),

        Text(
          _statusTitle(order.status),
          style: const TextStyle(
            color: textDark,
            fontSize: 22,
            fontWeight: FontWeight.w800,
          ),
        ),

        const SizedBox(height: 5),

        Text(
          _statusDescription(order.status),
          style: const TextStyle(color: textGrey, fontSize: 13, height: 1.45),
        ),

        const SizedBox(height: 20),

        _buildStatusCard(order),

        const SizedBox(height: 16),

        _buildOrderInformation(order),

        const SizedBox(height: 16),

        _buildDeliveryCard(order),

        const SizedBox(height: 16),

        _buildDeliveryAddress(order),

        const SizedBox(height: 16),

        _buildMapCard(),
      ],
    );
  }

  Widget _buildStatusCard(Order order) {
    final status = order.status;

    final bool isPreparing = status == OrderStatus.toShip;
    final bool isOutForDelivery = status == OrderStatus.toReceive;
    final bool isDelivered = status == OrderStatus.completed;
    final bool isCancelled = status == OrderStatus.cancelled;

    final bool prepared = isPreparing || isOutForDelivery || isDelivered;

    return Container(
      padding: const EdgeInsets.fromLTRB(15, 18, 15, 8),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: borderColor),
      ),
      child: Column(
        children: [
          _timelineItem(
            title: 'Order Confirmed',
            subtitle: 'Your order has been received',
            completed: true,
            isLast: false,
          ),

          _timelineItem(
            title: 'Being Prepared',
            subtitle: isPreparing
                ? 'Farmer is preparing your order'
                : isCancelled
                ? 'Preparation stopped'
                : 'Order preparation completed',
            completed: prepared,
            current: isPreparing,
            isLast: false,
          ),

          _timelineItem(
            title: 'Out for Delivery',
            subtitle: isOutForDelivery
                ? 'Your order is on the way'
                : isDelivered
                ? 'Order has been delivered'
                : 'Pending',
            completed: isOutForDelivery || isDelivered,
            current: isOutForDelivery,
            isLast: false,
          ),

          _timelineItem(
            title: 'Delivered',
            subtitle: isDelivered ? 'Order delivered successfully' : 'Pending',
            completed: isDelivered,
            isLast: true,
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
    return SizedBox(
      height: 76,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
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
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    color: completed || current ? textDark : textGrey,
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                  ),
                ),

                const SizedBox(height: 4),

                Text(
                  subtitle,
                  style: const TextStyle(
                    color: textGrey,
                    fontSize: 11,
                    height: 1.3,
                  ),
                ),
              ],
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
          const Text(
            'Order Information',
            style: TextStyle(
              color: textDark,
              fontSize: 15,
              fontWeight: FontWeight.w700,
            ),
          ),

          const SizedBox(height: 15),

          _infoRow('Items', '${order.items.length} item(s)'),

          const SizedBox(height: 10),

          _infoRow('Payment', order.paymentMethod),

          const SizedBox(height: 12),

          const Divider(height: 1, color: borderColor),

          const SizedBox(height: 12),

          _infoRow('Merchandise', '₱${order.subtotal.toStringAsFixed(2)}'),

          const SizedBox(height: 8),

          _infoRow('Shipping', '₱${order.shipping.toStringAsFixed(2)}'),

          const SizedBox(height: 12),

          const Divider(height: 1, color: borderColor),

          const SizedBox(height: 12),

          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Flexible(
                child: const Text(
                  'Total Payment',
                  style: TextStyle(
                    color: textDark,
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              Flexible(
                child: Text(
                  '₱${order.total.toStringAsFixed(2)}',
                  style: const TextStyle(
                    color: darkGreen,
                    fontSize: 16,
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
          child: Text(label, style: const TextStyle(color: textGrey, fontSize: 13)),
        ),

        const SizedBox(width: 20),

        Flexible(
          child: Text(
            value,
            textAlign: TextAlign.right,
            style: const TextStyle(
              color: textDark,
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildDeliveryCard(Order order) {
    final String arrival;

    if (order.status == OrderStatus.toShip) {
      arrival = 'Pending';
    } else if (order.status == OrderStatus.toReceive) {
      arrival = 'On the way';
    } else if (order.status == OrderStatus.completed) {
      arrival = 'Delivered';
    } else if (order.status == OrderStatus.cancelled) {
      arrival = 'Cancelled';
    } else {
      arrival = 'Pending';
    }

    return Container(
      padding: const EdgeInsets.all(15),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: borderColor),
      ),
      child: Column(
        children: [
          Row(
            children: [
              Container(
                width: 46,
                height: 46,
                decoration: const BoxDecoration(
                  color: lightGreen,
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.local_shipping_outlined,
                  color: darkGreen,
                  size: 25,
                ),
              ),

              const SizedBox(width: 12),

              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'BagsakAni Delivery',
                      style: TextStyle(
                        color: textDark,
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    SizedBox(height: 3),
                    Text(
                      'Your order will be delivered to you',
                      style: TextStyle(color: textGrey, fontSize: 11),
                    ),
                  ],
                ),
              ),
            ],
          ),

          const SizedBox(height: 13),

          const Divider(height: 1, color: borderColor),

          const SizedBox(height: 11),

          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Icon(Icons.access_time_rounded, color: darkGreen, size: 18),

              const SizedBox(width: 8),

              const Flexible(
                child: Text(
                  'Estimated Arrival',
                  style: TextStyle(color: textGrey, fontSize: 12),
                ),
              ),

              const SizedBox(width: 12),

              Flexible(
                child: Text(
                  arrival,
                  textAlign: TextAlign.end,
                  style: const TextStyle(
                    color: darkGreen,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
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
                  'Delivery Address',
                  style: TextStyle(
                    color: textDark,
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                  ),
                ),

                const SizedBox(height: 5),

                Text(
                  address.fullName,
                  style: const TextStyle(
                    color: textDark,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),

                const SizedBox(height: 3),

                Text(
                  '${address.street}, '
                  '${address.barangay}, '
                  '${address.city}, '
                  '${address.region}, '
                  '${address.postalCode}',
                  style: const TextStyle(
                    color: textGrey,
                    fontSize: 12,
                    height: 1.4,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMapCard() {
    return Container(
      height: 155,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: borderColor),
      ),
      child: Stack(
        children: [
          Positioned.fill(child: CustomPaint(painter: _SimpleMapPainter())),

          Positioned(
            top: 52,
            left: 0,
            right: 0,
            child: Center(
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 13,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: darkGreen,
                  borderRadius: BorderRadius.circular(20),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.15),
                      blurRadius: 8,
                      offset: const Offset(0, 3),
                    ),
                  ],
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.location_on_rounded,
                      color: Colors.white,
                      size: 15,
                    ),
                    SizedBox(width: 5),
                    Flexible(
                      child: Text(
                        'Delivery route',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  String _statusTitle(OrderStatus status) {
    if (status == OrderStatus.toShip) {
      return 'Your order is being prepared';
    }

    if (status == OrderStatus.toReceive) {
      return 'Your order is on the way';
    }

    if (status == OrderStatus.completed) {
      return 'Order delivered';
    }

    if (status == OrderStatus.cancelled) {
      return 'Order cancelled';
    }

    return 'Order status';
  }

  String _statusDescription(OrderStatus status) {
    if (status == OrderStatus.toShip) {
      return 'The seller is preparing your agricultural products.';
    }

    if (status == OrderStatus.toReceive) {
      return 'Your order has been handed to the delivery rider.';
    }

    if (status == OrderStatus.completed) {
      return 'Your order has been successfully delivered.';
    }

    if (status == OrderStatus.cancelled) {
      return 'This order has been cancelled.';
    }

    return 'Your order status will appear here.';
  }
}

class _SimpleMapPainter extends CustomPainter {
  static const Color darkGreen = Color(0xFF175B2A);
  static const Color darkerGreen = Color(0xFF124720);

  @override
  void paint(Canvas canvas, Size size) {
    final water = Paint()
      ..color = const Color(0xFFAED5E3)
      ..style = PaintingStyle.fill;

    canvas.drawRect(Offset.zero & size, water);

    final land = Paint()
      ..color = const Color(0xFFB8CDAE)
      ..style = PaintingStyle.fill;

    final leftLand = Path()
      ..moveTo(0, 0)
      ..lineTo(size.width * .40, 0)
      ..lineTo(size.width * .32, size.height * .35)
      ..lineTo(size.width * .40, size.height * .58)
      ..lineTo(size.width * .27, size.height)
      ..lineTo(0, size.height)
      ..close();

    canvas.drawPath(leftLand, land);

    final rightLand = Path()
      ..moveTo(size.width * .72, 0)
      ..lineTo(size.width, 0)
      ..lineTo(size.width, size.height)
      ..lineTo(size.width * .68, size.height)
      ..lineTo(size.width * .78, size.height * .55)
      ..close();

    canvas.drawPath(rightLand, land);

    final road = Paint()
      ..color = const Color(0xFF6B9990)
      ..strokeWidth = 3
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;

    final roadPath = Path()
      ..moveTo(0, size.height * .75)
      ..cubicTo(
        size.width * .20,
        size.height * .68,
        size.width * .27,
        size.height * .46,
        size.width * .48,
        size.height * .46,
      )
      ..cubicTo(
        size.width * .67,
        size.height * .46,
        size.width * .76,
        size.height * .29,
        size.width,
        size.height * .24,
      );

    canvas.drawPath(roadPath, road);

    final route = Paint()
      ..color = darkGreen
      ..strokeWidth = 4
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;

    final routePath = Path()
      ..moveTo(size.width * .08, size.height * .80)
      ..cubicTo(
        size.width * .25,
        size.height * .72,
        size.width * .29,
        size.height * .50,
        size.width * .48,
        size.height * .46,
      )
      ..cubicTo(
        size.width * .67,
        size.height * .43,
        size.width * .77,
        size.height * .29,
        size.width * .94,
        size.height * .25,
      );

    canvas.drawPath(routePath, route);

    canvas.drawCircle(
      Offset(size.width * .08, size.height * .80),
      7,
      Paint()..color = darkerGreen,
    );

    canvas.drawCircle(
      Offset(size.width * .94, size.height * .25),
      7,
      Paint()..color = const Color(0xFFD34B4B),
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) {
    return false;
  }
}
