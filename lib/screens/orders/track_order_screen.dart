import 'package:flutter/material.dart';

import '../../models/order.dart';
import '../../services/order_service.dart';
import '../../widgets/app_snackbar.dart';
import '../location/location_map_view_screen.dart';
import '../reviews/write_review_screen.dart';
import '../../theme/app_colors.dart';
import '../../widgets/skeleton/skeleton_layouts.dart';
import '../../widgets/skeleton/skeleton.dart';

import 'package:bagsak_ani/theme/app_tokens.dart';
import 'package:bagsak_ani/utils/peso.dart';
import 'package:bagsak_ani/widgets/confirm_dialog.dart';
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
        SnackBar(
          content: Text('Could not refresh the order.'),
          backgroundColor: AppColors.error,
        ),
      );
    }
  }

  bool _busy = false;

  Future<void> _receiveOrder(Order order) async {
    if (_busy) return;
    final confirmed = await confirmAction(
      context,
      title: 'Did you receive your order?',
      message: 'This completes the order and cannot be undone. '
          'Only confirm once you have the items in hand.',
      confirmLabel: 'Yes, I received it',
      cancelLabel: 'Not yet',
    );
    if (!confirmed || !mounted) return;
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
        SnackBar(
          content: Text('Could not update the order. Please try again.'),
          backgroundColor: AppColors.error,
        ),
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
      backgroundColor: AppColors.primaryBackground,
      appBar: _buildAppBar(),
      body: SafeArea(
        top: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 430),
            child: _loading
                ? SkeletonList(
                    padding: const EdgeInsets.all(AppSpace.lg),
                    itemCount: 5,
                    semanticLabel: 'Loading order tracking',
                    // The order card, then its status timeline.
                    itemBuilder: (_, index) => index == 0
                        ? const SkeletonOrderCard(showAction: false)
                        : const Padding(
                            padding: EdgeInsets.only(bottom: AppSpace.lg),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                SkeletonCircle(size: 28),
                                SizedBox(width: AppSpace.lg),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      SkeletonText(fontSize: AppTextSize.body, widthFactor: 0.55),
                                      SkeletonText(fontSize: AppTextSize.small, widthFactor: 0.35),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                  )
                : RefreshIndicator(
                    color: AppColors.primaryGreen,
                    backgroundColor: AppColors.surface,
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
      backgroundColor: AppColors.surface,
      surfaceTintColor: AppColors.surface,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      leading: IconButton(
        onPressed: () {
          Navigator.of(context).maybePop();
        },
        tooltip: 'Back',
        icon: Icon(
          Icons.arrow_back_rounded,
          color: AppColors.primaryGreen,
          size: 26,
        ),
      ),
      title: Text(
        'Track Order',
        style: context.text.titleLarge,
      ),
      bottom: PreferredSize(
        preferredSize: Size.fromHeight(1),
        child: Divider(height: 1, thickness: 1, color: AppColors.border),
      ),
    );
  }

  Widget _buildEmptyState() {
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(
        parent: BouncingScrollPhysics(),
      ),
      padding: const EdgeInsets.fromLTRB(AppSpace.xl, 45, AppSpace.xl, 40),
      children: [
        const SizedBox(height: AppSpace.xxl),

        Center(
          child: Container(
            width: 145,
            height: 145,
            decoration: BoxDecoration(
              color: AppColors.elevatedSurface,
              shape: BoxShape.circle,
            ),
            child: Icon(
              Icons.local_shipping_outlined,
              color: AppColors.primaryGreen,
              size: 65,
            ),
          ),
        ),

        const SizedBox(height: AppSpace.xxl),

        Text(
          'No orders yet',
          textAlign: TextAlign.center,
          style: TextStyle(
            color: AppColors.primaryText,
            fontSize: AppTextSize.headline,
            fontWeight: FontWeight.w800,
          ),
        ),

        const SizedBox(height: AppSpace.xxl),

        SizedBox(
          width: double.infinity,
          height: 50,
          child: ElevatedButton(
            onPressed: () {
              Navigator.of(context).maybePop();
            },
            style: ElevatedButton.styleFrom(
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AppRadius.lg),
              ),
            ),
            child: const Text(
              'Continue Shopping',
              style: TextStyle(fontSize: AppTextSize.bodyLarge, fontWeight: FontWeight.w700),
            ),
          ),
        ),

        const SizedBox(height: AppSpace.md),

        TextButton.icon(
          onPressed: _loading ? null : _refresh,
          icon: Icon(Icons.refresh_rounded, color: AppColors.primaryGreen),
          label: Text(
            'Refresh orders',
            style: TextStyle(color: AppColors.primaryGreen, fontWeight: FontWeight.w600),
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
      padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.lg, AppSpace.lg, AppSpace.xxl),
      children: [
        Text(
          'Order #${order.orderNumber}',
          style: TextStyle(
            color: AppColors.secondaryText,
            fontSize: AppTextSize.body,
            fontWeight: FontWeight.w600,
          ),
        ),

        const SizedBox(height: AppSpace.xs),

        Text(
          _statusTitle(order),
          style: TextStyle(
            color: AppColors.primaryText,
            fontSize: AppTextSize.headline,
            fontWeight: FontWeight.w800,
          ),
        ),

        const SizedBox(height: AppSpace.lg),

        _buildStatusCard(order),

        if (OrderProgress.canReceive(order)) ...[
          const SizedBox(height: AppSpace.lg),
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
          const SizedBox(height: AppSpace.lg),
          _buildDeliveryAddress(order),
        ],

        if (order.isMeetUp && order.meetupDetails.trim().isNotEmpty) ...[
          const SizedBox(height: AppSpace.lg),
          _buildMeetingPlace(order),
        ],

        const SizedBox(height: AppSpace.lg),

        _buildOrderInformation(order),
      ],
    );
  }

  /// What each step means to the buyer, index-aligned with
  /// [OrderProgress.stepsFor]. The third step depends on how the order is
  /// handed over.
  static List<String> _stepDetails(Order order) => [
        'Your order was placed',
        'The seller is preparing your order',
        switch (order.transactionMethod.toUpperCase()) {
          'DELIVERY' => 'The seller sent your order',
          'PICKUP' => 'Your order is ready to pick up',
          'MEET_UP' => 'Your order is ready to hand over where you agreed to meet',
          _ => 'Your order is ready',
        },
        'You received your order',
      ];

  Widget _buildStatusCard(Order order) {
    final isCancelled = order.status == OrderStatus.cancelled;
    final reached = OrderProgress.indexOf(order);
    final steps = OrderProgress.stepsFor(order.transactionMethod);
    final stepDetails = _stepDetails(order);

    return Container(
      padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.lg, AppSpace.lg, AppSpace.sm),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadius.xl),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        children: [
          // Steps up to the stored status are done; nothing past it is ticked.
          for (var i = 0; i < steps.length; i++)
            _timelineItem(
              title: steps[i],
              subtitle: i <= reached && !(isCancelled && i > 0)
                  ? stepDetails[i]
                  : 'Pending',
              completed: i <= reached,
              current: i == reached && !isCancelled,
              isLast: i == steps.length - 1,
            ),

          if (isCancelled)
            Container(
              margin: const EdgeInsets.only(top: AppSpace.xs, bottom: AppSpace.md),
              padding: const EdgeInsets.all(AppSpace.md),
              decoration: BoxDecoration(
                color: AppColors.errorSoft,
                borderRadius: BorderRadius.circular(AppRadius.md),
                border: Border.all(color: AppColors.error),
              ),
              child: Row(
                children: [
                  Icon(Icons.cancel_outlined, color: AppColors.error, size: 20),
                  SizedBox(width: AppSpace.sm),
                  Expanded(
                    child: Text(
                      'This order has been cancelled.',
                      style: TextStyle(
                        color: AppColors.error,
                        fontSize: AppTextSize.caption,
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
                    color: completed ? AppColors.primaryGreen : AppColors.surface,
                    border: Border.all(
                      color: completed || current ? AppColors.primaryGreen : AppColors.border,
                      width: 2,
                    ),
                  ),
                  child: completed
                      ? Icon(
                          Icons.check_rounded,
                          color: AppColors.onPrimary,
                          size: 15,
                        )
                      : current
                      ? Center(
                          child: Container(
                            width: 8,
                            height: 8,
                            decoration: BoxDecoration(
                              color: AppColors.primaryGreen,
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
                      color: completed ? AppColors.primaryGreen : AppColors.border,
                    ),
                  ),
              ],
            ),
          ),

          const SizedBox(width: AppSpace.sm),

          Expanded(
            child: Padding(
              padding: EdgeInsets.only(bottom: isLast ? AppSpace.sm : AppSpace.xl),
              child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    color: completed || current ? AppColors.primaryText : AppColors.secondaryText,
                    fontSize: AppTextSize.body,
                    fontWeight: FontWeight.w700,
                  ),
                ),

                const SizedBox(height: AppSpace.xs),

                Text(
                  subtitle,
                  style: TextStyle(
                    color: AppColors.secondaryText,
                    fontSize: AppTextSize.small,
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
      padding: const EdgeInsets.all(AppSpace.lg),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadius.xl),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _infoRow('Payment', order.paymentMethod),

          const SizedBox(height: AppSpace.md),

          _infoRow(
            order.items.length == 1 ? 'Items (1)' : 'Items (${order.items.length})',
            formatPeso(order.subtotal),
          ),

          if (order.shipping > 0) ...[
            const SizedBox(height: AppSpace.md),
            _infoRow('Delivery fee', formatPeso(order.shipping)),
          ],

          const SizedBox(height: AppSpace.md),

          Divider(height: 1, color: AppColors.border),

          const SizedBox(height: AppSpace.md),

          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Flexible(
                child: Text(
                  'Total',
                  style: context.text.titleLarge,
                ),
              ),
              Flexible(
                child: Text(
                  formatPeso(order.total),
                  style: TextStyle(
                    color: AppColors.primaryGreen,
                    fontSize: AppTextSize.title,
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
          child: Text(label, style: TextStyle(color: AppColors.secondaryText, fontSize: AppTextSize.body)),
        ),

        const SizedBox(width: AppSpace.xl),

        Flexible(
          child: Text(
            value,
            textAlign: TextAlign.right,
            style: context.text.titleSmall,
          ),
        ),
      ],
    );
  }

  Widget _buildDeliveryAddress(Order order) {
    final address = order.address;

    return Container(
      padding: const EdgeInsets.all(AppSpace.lg),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadius.xl),
        border: Border.all(color: AppColors.border),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              color: AppColors.elevatedSurface,
              shape: BoxShape.circle,
            ),
            child: Icon(
              Icons.location_on_outlined,
              color: AppColors.primaryGreen,
              size: 23,
            ),
          ),

          const SizedBox(width: AppSpace.md),

          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Delivery address',
                  style: context.text.titleMedium,
                ),

                if (address.fullName.isNotEmpty) ...[
                  const SizedBox(height: AppSpace.xs),
                  Text(
                    address.fullName,
                    style: context.text.titleSmall,
                  ),
                ],

                if (address.displayAddress.isNotEmpty) ...[
                  const SizedBox(height: AppSpace.xxs),
                  Text(
                    address.displayAddress,
                    style: TextStyle(
                      color: AppColors.primaryText,
                      fontSize: AppTextSize.body,
                      height: 1.4,
                    ),
                  ),
                ],

                if (order.hasDeliveryLocation) ...[
                  const SizedBox(height: AppSpace.md),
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
      padding: const EdgeInsets.all(AppSpace.lg),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadius.xl),
        border: Border.all(color: AppColors.border),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.handshake_outlined, color: AppColors.primaryGreen, size: 23),
          const SizedBox(width: AppSpace.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Meeting place',
                  style: context.text.titleMedium,
                ),
                const SizedBox(height: AppSpace.xs),
                Text(
                  order.meetupDetails.trim(),
                  style: TextStyle(color: AppColors.primaryText, fontSize: AppTextSize.body, height: 1.4),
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
        return switch (order.transactionMethod.toUpperCase()) {
          'DELIVERY' => 'Your order is on the way',
          'PICKUP' => 'Your order is ready for pickup',
          'MEET_UP' => 'Your order is ready to meet',
          _ => 'Your order is ready',
        };
      case OrderStatus.completed:
        return 'Order received';
      case OrderStatus.cancelled:
        return 'Order cancelled';
    }
  }
}
