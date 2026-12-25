import 'package:bagsak_ani/utils/reorder.dart';
import 'package:bagsak_ani/widgets/buyer_protection_line.dart';
import 'package:bagsak_ani/widgets/goods_photos_card.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../models/address.dart';
import '../../models/order.dart';
import '../../models/review.dart';
import '../../services/meetup_location_service.dart';
import '../../services/order_service.dart';
import '../../services/review_service.dart';
import '../../widgets/app_snackbar.dart';
import '../../widgets/meeting_place_dialog.dart';
import '../../widgets/meetup_location_section.dart';
import '../../widgets/order_delivery_card.dart';
import '../../widgets/order_timeline_card.dart';
import '../../widgets/review_card.dart';
import '../../widgets/safe_network_image.dart';
import '../location/location_map_view_screen.dart';
import '../reviews/write_review_screen.dart';
import 'track_order_screen.dart';
import '../../theme/app_colors.dart';

import 'package:bagsak_ani/theme/app_tokens.dart';
import 'package:bagsak_ani/utils/peso.dart';
import 'package:bagsak_ani/utils/error_text.dart';
import 'package:bagsak_ani/utils/dates.dart';
import 'package:bagsak_ani/widgets/confirm_dialog.dart';
import 'package:bagsak_ani/localization/l10n.dart';
import '../../widgets/app_back_button.dart';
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
      _stopLiveSharingIfEnded();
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
        title: Text(l10n.cancelThisOrder),
        content: Text(
          l10n.theSellerWillSeeThatYou,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(l10n.keepOrder),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            style: TextButton.styleFrom(foregroundColor: AppColors.error),
            child: Text(l10n.cancelOrder),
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
      _stopLiveSharingIfEnded();
      messenger.showAppSnackBar(SnackBar(content: Text(l10n.orderCancelled)));
    } on OrderActionException catch (e) {
      // e.g. the seller shipped while the dialog was open.
      if (!mounted) return;
      if (e.current != null) setState(() => _order = e.current!);
      messenger.showAppSnackBar(SnackBar(content: Text(e.message)));
    } catch (_) {
      messenger.showAppSnackBar(
        SnackBar(
          content: Text(l10n.couldNotCancelTheOrderPlease),
          backgroundColor: AppColors.error,
        ),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _receiveOrder() async {
    if (_busy) return;
    final confirmed = await confirmAction(
      context,
      title: l10n.didYouReceiveYourOrder,
      message: l10n.thisCompletesTheOrderAndCannot,
      confirmLabel: l10n.yesIReceivedIt,
      cancelLabel: l10n.notYet,
    );
    if (!confirmed || !mounted) return;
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
      _stopLiveSharingIfEnded();
      if (updated.canReview) await _openReviewScreen();
    } on OrderActionException catch (e) {
      if (!mounted) return;
      if (e.current != null) setState(() => _order = e.current!);
      messenger.showAppSnackBar(SnackBar(content: Text(e.message)));
    } catch (_) {
      messenger.showAppSnackBar(
        SnackBar(
          content: Text(l10n.couldNotUpdateTheOrderPlease),
          backgroundColor: AppColors.error,
        ),
      );
    } finally {
      if (mounted && _busy) setState(() => _busy = false);
    }
  }

  bool get _isActive =>
      order.status != OrderStatus.completed && order.status != OrderStatus.cancelled;

  /// A completed or cancelled order never keeps sending the buyer's location
  /// (the server refuses it too).
  void _stopLiveSharingIfEnded() {
    final id = int.tryParse(order.id);
    if (!_isActive && id != null && meetupLiveSharing.isSharing(id)) {
      meetupLiveSharing.stopAll();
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
      messenger.showAppSnackBar(SnackBar(content: Text(l10n.meetingPlaceSaved)));
    } catch (e) {
      messenger.showAppSnackBar(SnackBar(
        content: Text(friendlyError(
            e, l10n.couldNotSaveTheMeetingPlace)),
        backgroundColor: AppColors.error,
      ));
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
          title: l10n.deliveryLocation,
          deliveryLocation: delivery.point,
          deliveryAddress: delivery.displayLabel,
          deliveryInstructions: order.deliveryInstructions,
          sellerLocation: sellerPoint,
          sellerLabel: order.sellerName.isNotEmpty
              ? order.sellerName
              : l10n.farmSellerLocation,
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

    final address = order.address;
    final orderStatus = order.status;
    final allStages = OrderProgress.stepsFor(order.transactionMethod);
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
                    horizontal: AppSpace.lg,
                    vertical: AppSpace.sm,
                  ),
                  child: Row(
                    children: [
                      const AppBackButton(),
                      Expanded(
                        child: Text(
                          l10n.orderDetails,
                          style: context.text.titleLarge!.copyWith(color: AppColors.primaryGreen),
                        ),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(AppSpace.lg),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          l10n.order(order.orderNumber),
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: AppTextSize.body,
                            color: AppColors.primaryText,
                          ),
                        ),
                        const SizedBox(height: AppSpace.sm),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: AppSpace.md,
                            vertical: AppSpace.sm,
                          ),
                          decoration: BoxDecoration(
                            color: orderStatus == OrderStatus.cancelled
                                ? AppColors.errorSoft
                                : AppColors.warningSoft,
                            borderRadius: BorderRadius.circular(AppRadius.md),
                          ),
                          child: Text(
                            order.statusLabel,
                            style: TextStyle(
                              color: AppColors.primaryText,
                              fontWeight: FontWeight.w700,
                              fontSize: AppTextSize.body,
                            ),
                          ),
                        ),
                        // Confirm first: each farm's delivery, Pay now, pick up instead.
                        if (order.isDelivery || orderStatus == OrderStatus.toPay) ...[
                          const SizedBox(height: AppSpace.md),
                          OrderDeliveryCard(orderId: order.id),
                        ],
                        if (order.events.isNotEmpty) ...[
                          const SizedBox(height: AppSpace.md),
                          OrderTimelineCard(events: order.events),
                        ],
                        const SizedBox(height: AppSpace.lg),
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
                                                  ? AppColors.primaryGreen
                                                  : AppColors.surface,
                                              shape: BoxShape.circle,
                                              border: Border.all(
                                                color: isCompleted
                                                    ? AppColors.primaryGreen
                                                    : AppColors.secondaryText,
                                              ),
                                            ),
                                            child: isCompleted
                                                ? Icon(
                                                    Icons.check,
                                                    size: 18,
                                                    color: AppColors.onPrimary,
                                                  )
                                                : (isCurrent
                                                      ? Icon(
                                                          Icons.circle,
                                                          size: 10,
                                                          color: AppColors.primaryGreen,
                                                        )
                                                      : null),
                                          ),
                                          const SizedBox(height: AppSpace.sm),
                                          // Wraps to a second line rather than shrinking, so the label
                                          // keeps the phone's text size.
                                          Text(
                                              allStages[index],
                                              maxLines: 2,
                                              textAlign: TextAlign.center,
                                              style: TextStyle(
                                                fontSize: AppTextSize.caption,
                                                color: isCompleted
                                                    ? AppColors.primaryGreen
                                                    : AppColors.secondaryText,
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
                                              ? AppColors.primaryGreen
                                              : AppColors.border,
                                        ),
                                      ),
                                  ],
                                ),
                              );
                            }),
                          ),
                        ),
                        const SizedBox(height: AppSpace.lg),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(AppSpace.lg),
                          decoration: BoxDecoration(
                            color: AppColors.elevatedSurface,
                            borderRadius: BorderRadius.circular(AppRadius.lg),
                            border: Border.all(color: AppColors.border),
                          ),
                          child: order.isDelivery
                              ? _buildDeliveryInfo(order, address)
                              : _buildHandoverInfo(order),
                        ),
                        // The farmer's number comes with the order; before an
                        // order buyers use the in-app chat (owner 2026-12-10).
                        if (_farmerPhone(order).isNotEmpty) ...[
                          const SizedBox(height: AppSpace.md),
                          _buildFarmerContact(order, _farmerPhone(order)),
                        ],
                        // The rider's photos of the goods (pickup, hand-over).
                        if (order.isDelivery && int.tryParse(order.id) != null) ...[
                          const SizedBox(height: AppSpace.lg),
                          GoodsPhotosCard(
                            key: ValueKey('goods-photos-${order.id}'),
                            orderId: int.parse(order.id),
                          ),
                        ],
                        // MEET-UP LOCATION — "Ready for Meet-Up" and live
                        // location sharing, for active meet-up orders.
                        if (order.isMeetUp &&
                            _isActive &&
                            int.tryParse(order.id) != null) ...[
                          const SizedBox(height: AppSpace.lg),
                          MeetupLocationSection(
                            key: ValueKey('meetup-location-${order.id}'),
                            orderId: int.parse(order.id),
                            isSeller: false,
                          ),
                        ],
                        const SizedBox(height: AppSpace.lg),
                        Text(
                          l10n.items2,
                          style: context.text.titleMedium,
                        ),
                        const SizedBox(height: AppSpace.md),
                        ...order.items.map(
                          (item) => Container(
                            margin: const EdgeInsets.only(bottom: AppSpace.md),
                            padding: const EdgeInsets.all(AppSpace.md),
                            decoration: BoxDecoration(
                              color: AppColors.surface,
                              borderRadius: BorderRadius.circular(AppRadius.md),
                              border: Border.all(color: AppColors.border),
                            ),
                            child: Row(
                              children: [
                                // Order items carry a remote `image_url`, not a
                                // bundled asset path.
                                SafeNetworkImage(
                                  source: item.product.image,
                                  width: 58,
                                  height: 58,
                                  borderRadius: BorderRadius.circular(AppRadius.md),
                                  placeholderIconSize: 28,
                                ),
                                const SizedBox(width: AppSpace.md),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        item.product.name,
                                        style: TextStyle(
                                          fontWeight: FontWeight.w700,
                                          fontSize: AppTextSize.body,
                                          color: AppColors.primaryText,
                                        ),
                                      ),
                                      if (item.product.seller.isNotEmpty)
                                        Text(
                                          item.product.seller,
                                          style: context.text.bodySmall,
                                        ),
                                      const SizedBox(height: AppSpace.xs),
                                      Text(
                                        '${item.quantity} × ${formatPesoPerUnit(item.product.price, item.product.unit)}',
                                        style: context.text.titleSmall,
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: AppSpace.lg),
                        Container(
                          padding: const EdgeInsets.all(AppSpace.md),
                          decoration: BoxDecoration(
                            color: AppColors.surface,
                            borderRadius: BorderRadius.circular(AppRadius.md),
                            border: Border.all(color: AppColors.border),
                          ),
                          child: Column(
                            children: [
                              _summaryRow(
                                l10n.items2,
                                formatPeso(order.subtotal),
                              ),
                              if (order.shipping > 0) ...[
                                const SizedBox(height: AppSpace.sm),
                                _summaryRow(
                                  l10n.deliveryFee,
                                  formatPeso(order.shipping),
                                ),
                              ],
                              const SizedBox(height: AppSpace.sm),
                              _summaryRow(l10n.payment, order.paymentMethod),
                              const SizedBox(height: AppSpace.sm),
                              _summaryRow(
                                l10n.ordered,
                                '${formatDate(order.createdAt)}, ${_formatTime(order.createdAt)}',
                              ),
                              const Divider(height: 22),
                              _summaryRow(
                                l10n.total,
                                formatPeso(order.total),
                                isBold: true,
                              ),
                            ],
                          ),
                        ),
                        // What protects this order (only what is true for it).
                        const SizedBox(height: AppSpace.md),
                        BuyerProtectionLine(
                          paymentCode: order.paymentMethodCode,
                          isDelivery: order.isDelivery,
                          paid: order.status != OrderStatus.toPay && order.status != OrderStatus.cancelled,
                        ),
                        // BUYER REVIEW — completed transactions only
                        if (order.status == OrderStatus.completed) ...[
                          const SizedBox(height: AppSpace.lg),
                          _buildReviewSection(),
                          const SizedBox(height: AppSpace.md),
                          SizedBox(
                            width: double.infinity,
                            child: ElevatedButton.icon(
                              key: const ValueKey('reorder'),
                              onPressed: () => reorderToCart(context, order),
                              icon: const Icon(Icons.replay_rounded),
                              label: Text(l10n.reorder),
                            ),
                          ),
                        ],

                        // TRACK ORDER — opens the real tracking screen (the
                        // old button showed a fixed, made-up status list).
                        if (orderStatus != OrderStatus.completed &&
                            orderStatus != OrderStatus.cancelled) ...[
                          const SizedBox(height: AppSpace.xl),
                          SizedBox(
                            width: double.infinity,
                            child: ElevatedButton.icon(
                              onPressed: _busy ? null : _openTrackOrder,
                              icon: const Icon(Icons.local_shipping_outlined),
                              label: Text(l10n.trackOrder),
                            ),
                          ),
                        ],

                        // ORDER RECEIVED — once the seller has shipped.
                        if (OrderProgress.canReceive(order)) ...[
                          const SizedBox(height: AppSpace.md),
                          SizedBox(
                            width: double.infinity,
                            child: ElevatedButton.icon(
                              onPressed: _busy ? null : _receiveOrder,
                              icon: const Icon(Icons.inventory_2_outlined),
                              label: Text(l10n.orderReceived),
                            ),
                          ),
                        ],

                        // CANCEL ORDER — only until the seller ships.
                        if (OrderProgress.canCancel(order)) ...[
                          const SizedBox(height: AppSpace.md),
                          SizedBox(
                            width: double.infinity,
                            child: OutlinedButton.icon(
                              onPressed: _busy ? null : _cancelOrder,
                              style: OutlinedButton.styleFrom(
                                foregroundColor: AppColors.error,
                                side: BorderSide(color: AppColors.error),
                                minimumSize: const Size.fromHeight(48),
                              ),
                              icon: const Icon(Icons.cancel_outlined),
                              label: Text(l10n.cancelOrder2),
                            ),
                          ),
                        ],
                        const SizedBox(height: AppSpace.lg),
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
      return Padding(
        padding: EdgeInsets.symmetric(vertical: AppSpace.lg),
        child: Center(
          child: SizedBox(
            width: 22,
            height: 22,
            child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.primaryGreen),
          ),
        ),
      );
    }

    if (_reviewStatus.canReview) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.all(AppSpace.lg),
        decoration: BoxDecoration(
          color: AppColors.elevatedSurface,
          borderRadius: BorderRadius.circular(AppRadius.lg),
          border: Border.all(color: AppColors.border),
        ),
        child: Column(
          children: [
            Text(
              l10n.howWasYourOrder,
              style: context.text.titleMedium,
            ),
            const SizedBox(height: AppSpace.md),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                onPressed: () => _openReviewScreen(),
                icon: Icon(Icons.star_rounded, size: 24, color: AppColors.warning),
                label: Text(l10n.writeAReview),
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
              Icon(Icons.check_circle_rounded, size: 22, color: AppColors.primaryGreen),
              const SizedBox(width: AppSpace.sm),
              Text(
                l10n.yourReview,
                style: TextStyle(
                  fontSize: AppTextSize.bodyLarge,
                  fontWeight: FontWeight.w700,
                  color: AppColors.primaryGreen,
                ),
              ),
              const Spacer(),
              if (_reviewStatus.reviews.first.isEditable)
                TextButton.icon(
                  onPressed: () => _openReviewScreen(existing: _reviewStatus.reviews.first),
                  icon: const Icon(Icons.edit_outlined, size: 20),
                  label: Text(l10n.edit),
                ),
            ],
          ),
          const SizedBox(height: AppSpace.md),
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
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(Icons.local_shipping_outlined, size: 22, color: AppColors.primaryGreen),
            SizedBox(width: AppSpace.sm),
            Text(
              l10n.delivery,
              style: context.text.titleMedium,
            ),
          ],
        ),
        const SizedBox(height: AppSpace.sm),
        if (address.fullName.isNotEmpty || address.phone.isNotEmpty)
          Text(
            [address.fullName, address.phone].where((s) => s.isNotEmpty).join(' · '),
            style: context.text.titleSmall,
          ),
        if (address.displayAddress.isNotEmpty) ...[
          const SizedBox(height: AppSpace.xs),
          Text(
            address.displayAddress,
            style: TextStyle(color: AppColors.primaryText, fontSize: AppTextSize.body, height: 1.35),
          ),
        ],
        if (order.deliveryInstructions.trim().isNotEmpty) ...[
          const SizedBox(height: AppSpace.xs),
          Text(
            l10n.note(order.deliveryInstructions.trim()),
            style: TextStyle(color: AppColors.secondaryText, fontSize: AppTextSize.body),
          ),
        ],

        // The exact drop-off pinned at checkout. Absent on orders placed
        // before the map feature.
        if (order.hasDeliveryLocation) ...[
          const SizedBox(height: AppSpace.md),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: () => _viewDeliveryLocation(context, order),
              icon: const Icon(Icons.map_outlined, size: 22),
              label: Text(l10n.viewOnMap),
            ),
          ),
        ],
      ],
    );
  }

  String _farmerPhone(Order order) {
    for (final item in order.items) {
      final phone = item.product.sellerPhone.trim();
      if (phone.isNotEmpty) return phone;
    }
    return '';
  }

  /// Opens the phone's own dialer (no SMS service, no cost to BagsakAni).
  Future<void> _callFarmer(String phone) async {
    final messenger = ScaffoldMessenger.of(context);
    var opened = false;
    try {
      opened = await launchUrl(Uri(scheme: 'tel', path: phone));
    } catch (_) {
      opened = false;
    }
    if (!opened && mounted) {
      messenger.showAppSnackBar(SnackBar(content: Text(l10n.couldNotOpenThePhoneApp)));
    }
  }

  Widget _buildFarmerContact(Order order, String phone) {
    return Container(
      key: const ValueKey('order-farmer-phone'),
      width: double.infinity,
      padding: const EdgeInsets.all(AppSpace.md),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            order.sellerName.isNotEmpty ? order.sellerName : l10n.farmSellerLocation,
            style: context.text.titleMedium,
          ),
          const SizedBox(height: AppSpace.xs),
          Text(
            phone,
            style: TextStyle(color: AppColors.secondaryText, fontSize: AppTextSize.body),
          ),
          const SizedBox(height: AppSpace.sm),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: () => _callFarmer(phone),
              icon: const Icon(Icons.call_outlined, size: 22),
              label: Text(l10n.callTheFarmer),
            ),
          ),
        ],
      ),
    );
  }

  /// Meet-up and pickup orders have no delivery address to show.
  Widget _buildHandoverInfo(Order order) {
    final isPickup = order.isPickup;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(
              isPickup ? Icons.storefront_outlined : Icons.handshake_outlined,
              size: 22,
              color: AppColors.primaryGreen,
            ),
            const SizedBox(width: AppSpace.sm),
            Flexible(
              child: Text(
                isPickup ? l10n.pickUpAtStore : l10n.meetUpWithSeller2,
                style: context.text.titleMedium,
              ),
            ),
          ],
        ),
        if (order.meetupDetails.trim().isNotEmpty) ...[
          const SizedBox(height: AppSpace.sm),
          Text(
            order.meetupDetails.trim(),
            style: TextStyle(color: AppColors.primaryText, fontSize: AppTextSize.body, height: 1.35),
          ),
        ],
        // The meeting place is shared with the seller; either side may set it
        // while the order is still active.
        if (order.isMeetUp &&
            order.status != OrderStatus.completed &&
            order.status != OrderStatus.cancelled) ...[
          const SizedBox(height: AppSpace.sm),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: _busy ? null : _editMeetingPlace,
              icon: const Icon(Icons.edit_location_alt_outlined, size: 22),
              label: Text(
                order.meetupDetails.trim().isEmpty
                    ? l10n.setMeetingPlace
                    : l10n.changeMeetingPlace,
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
              color: isBold ? AppColors.primaryText : AppColors.secondaryText,
              fontSize: isBold ? 18 : 15,
              fontWeight: isBold ? FontWeight.w700 : FontWeight.w500,
            ),
          ),
        ),
        const SizedBox(width: AppSpace.md),
        Flexible(
          child: Text(
            value,
            textAlign: TextAlign.end,
            style: TextStyle(
              color: isBold ? AppColors.primaryGreen : AppColors.primaryText,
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
    final suffix = hour >= 12 ? l10n.timePm : l10n.timeAm;
    final hour12 = hour % 12 == 0 ? 12 : hour % 12;
    return '$hour12:$minute $suffix';
  }
}
