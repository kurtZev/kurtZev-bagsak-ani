import 'package:bagsak_ani/widgets/goods_photos_card.dart';
import 'package:flutter/material.dart';

import '../../models/geo_point.dart';
import '../../models/order.dart' show OrderProgress;
import '../../services/order_service.dart';
import '../../widgets/app_snackbar.dart';
import '../../widgets/meeting_place_dialog.dart';
import '../../widgets/meetup_location_section.dart';
import '../../widgets/responsive_layout.dart';
import '../../widgets/safe_network_image.dart';
import '../location/location_map_view_screen.dart';
import '../../theme/app_colors.dart';

import 'package:bagsak_ani/theme/app_tokens.dart';
import 'package:bagsak_ani/utils/peso.dart';
import 'package:bagsak_ani/utils/error_text.dart';
import 'package:bagsak_ani/utils/dates.dart';
import 'package:bagsak_ani/localization/l10n.dart';
/// ---------------------------------------------------------------------------
/// STATUS
/// The order's stored backend status ("TO_SHIP", ...). Labels and stepper
/// progress come from [OrderProgress], the same track the buyer sees.
/// ---------------------------------------------------------------------------
class SellerOrderStatus {
  SellerOrderStatus._();

  static bool isCancelled(String status) => status.toUpperCase() == 'CANCELLED';

  static Color badgeBg(String status) {
    switch (status.toUpperCase()) {
      case 'CANCELLED':
        return AppColors.errorSoft;
      case 'COMPLETED':
        return AppColors.elevatedSurface;
      case 'TO_SHIP':
      case 'TO_RECEIVE':
        return AppColors.elevatedSurface;
      default:
        return AppColors.warningSoft;
    }
  }

  static Color badgeText(String status) {
    switch (status.toUpperCase()) {
      case 'CANCELLED':
        return AppColors.error;
      case 'COMPLETED':
        return AppColors.primaryGreen;
      case 'TO_SHIP':
      case 'TO_RECEIVE':
        return AppColors.brightAccent;
      default:
        return AppColors.warning;
    }
  }
}

/// ---------------------------------------------------------------------------
/// DATA MODELS — replace with your real order model / API response
/// ---------------------------------------------------------------------------
class OrderItem {
  final String name;
  final String sellerName;
  final String location;
  final double pricePerUnit;
  final String unit;
  final int qty;
  final String imageUrl;

  const OrderItem({
    required this.name,
    required this.sellerName,
    required this.location,
    required this.pricePerUnit,
    required this.unit,
    required this.qty,
    required this.imageUrl,
  });
}

class SellerOrder {
  final String orderId;

  /// The database id used by the order endpoints; null when unknown.
  final int? rawId;

  /// When the order was placed; null only if the backend did not say.
  final DateTime? date;

  /// Stored backend status, e.g. "TO_SHIP".
  final String status;
  final String buyerName;

  /// MEET_UP / PICKUP / DELIVERY, and the meeting place agreed for meet-ups.
  final String transactionMethod;
  final String meetupDetails;
  final String buyerAddress;

  /// The buyer's exact drop-off point, when they pinned one at checkout.
  /// Null for meet-up / pickup orders and for orders placed before the map
  /// feature — the card is simply not shown then.
  final GeoPoint? deliveryLocation;
  final String deliveryAddress;
  final String deliveryInstructions;

  /// This shop's own pin, drawn alongside the drop-off for context.
  final GeoPoint? sellerLocation;
  final String sellerAddress;

  /// Straight-line distance from the backend — never a driving distance.
  final double? distanceKm;
  final List<OrderItem> items;
  final double deliveryFee;
  final String paymentMethod;

  /// The order total as stored by the backend. When given it is shown as-is
  /// instead of being rebuilt from the item lines.
  final double? totalOverride;

  /// This farm's own money in the order, from the backend's `seller_summary`:
  /// {sale, commission, you_receive, rate, suki}. Null on old orders.
  final Map<String, dynamic>? sellerSummary;

  const SellerOrder({
    required this.orderId,
    this.rawId,
    required this.date,
    required this.status,
    required this.buyerName,
    this.transactionMethod = '',
    this.meetupDetails = '',
    required this.buyerAddress,
    this.deliveryLocation,
    this.deliveryAddress = '',
    this.deliveryInstructions = '',
    this.sellerLocation,
    this.sellerAddress = '',
    this.distanceKm,
    required this.items,
    required this.deliveryFee,
    required this.paymentMethod,
    this.totalOverride,
    this.sellerSummary,
  });

  double? _money(String key) => double.tryParse(sellerSummary?[key]?.toString() ?? '');

  /// What the farmer gets after the BagsakAni fee; null when not known.
  double? get youReceive => _money('you_receive');
  double? get feeAmount => _money('commission');

  /// "5%", "3%"; null when not known.
  String? get feePercent {
    final rate = double.tryParse(sellerSummary?['rate']?.toString() ?? '');
    if (rate == null) return null;
    return rate == rate.roundToDouble() ? '${rate.round()}%' : '${rate.toStringAsFixed(1)}%';
  }

  /// The buyer was this farm's suki, so the lower fee applied.
  bool get isSuki => sellerSummary?['suki'] == true;

  /// True once the buyer has pinned a drop-off the seller can navigate to.
  bool get hasDeliveryLocation => deliveryLocation != null;

  double get subtotal =>
      items.fold(0, (sum, i) => sum + i.pricePerUnit * i.qty);
  double get total => totalOverride ?? subtotal + deliveryFee;
}

/// ---------------------------------------------------------------------------
/// SCREEN
/// One screen. Status comes in as data — no swiping/sliding between states.
/// ---------------------------------------------------------------------------
class SellerOrderDetailScreen extends StatefulWidget {
  final SellerOrder order;
  final VoidCallback? onAccept;
  final VoidCallback? onReject;
  final VoidCallback? onShipOut;

  /// Marks a shipped order completed when the buyer has not confirmed it.
  final VoidCallback? onComplete;

  const SellerOrderDetailScreen({
    super.key,
    required this.order,
    this.onAccept,
    this.onReject,
    this.onShipOut,
    this.onComplete,
  });

  @override
  State<SellerOrderDetailScreen> createState() => _SellerOrderDetailScreenState();
}

class _SellerOrderDetailScreenState extends State<SellerOrderDetailScreen> {
  /// The meeting place as last saved on the server.
  late String _meetupDetails = widget.order.meetupDetails;
  bool _savingMeetup = false;

  Future<void> _editMeetingPlace() async {
    final orderId = widget.order.rawId;
    if (orderId == null || _savingMeetup) return;
    final text = await showMeetingPlaceDialog(context, initial: _meetupDetails);
    if (text == null || !mounted) return;
    setState(() => _savingMeetup = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final saved = await orderService.updateMeetupDetails('$orderId', text);
      if (!mounted) return;
      setState(() => _meetupDetails = saved);
      messenger.showAppSnackBar(SnackBar(content: Text(l10n.meetingPlaceSaved)));
    } catch (e) {
      messenger.showAppSnackBar(SnackBar(
        content: Text(friendlyError(
            e, l10n.couldNotSaveTheMeetingPlace)),
        backgroundColor: AppColors.error,
      ));
    } finally {
      if (mounted) setState(() => _savingMeetup = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final order = widget.order;
    final status = order.status;
    final upper = status.toUpperCase();
    final isMeetUp = order.transactionMethod.toUpperCase() == 'MEET_UP';
    final canEditMeetup = isMeetUp &&
        order.rawId != null &&
        upper != 'COMPLETED' &&
        upper != 'CANCELLED';

    return Scaffold(
      backgroundColor: AppColors.primaryBackground,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 960),
            child: Column(
              children: [
                _AppBar(status: status, transactionMethod: order.transactionMethod),
                Expanded(
                  child: SingleChildScrollView(
                    padding: EdgeInsets.all(
                      Responsive.value(
                        context: context,
                        mobile: 12,
                        tablet: 16,
                        desktop: 20,
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _OrderHeader(order: order),
                        const SizedBox(height: AppSpace.md),
                        _StatusStepper(
                          status: status,
                          transactionMethod: order.transactionMethod,
                        ),
                        const SizedBox(height: AppSpace.lg),
                        if (order.buyerName.trim().isNotEmpty ||
                            order.buyerAddress.trim().isNotEmpty)
                          _InfoCard(
                            title: l10n.buyer,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                if (order.buyerName.trim().isNotEmpty)
                                  Text(
                                    order.buyerName,
                                    style: TextStyle(
                                      color: AppColors.primaryText,
                                      fontSize: AppTextSize.bodyLarge,
                                      fontWeight: FontWeight.w600,
                                      height: 1.4,
                                    ),
                                  ),
                                if (order.buyerAddress.trim().isNotEmpty)
                                  Text(
                                    order.buyerAddress,
                                    style: TextStyle(
                                      color: AppColors.primaryText,
                                      fontSize: AppTextSize.body,
                                      height: 1.4,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        if (order.hasDeliveryLocation) ...[
                          const SizedBox(height: AppSpace.md),
                          _DeliveryLocationCard(order: order),
                        ],
                        // The rider's photos of the goods (pickup, hand-over).
                        if (order.transactionMethod.toUpperCase() == 'DELIVERY' && order.rawId != null) ...[
                          const SizedBox(height: AppSpace.md),
                          GoodsPhotosCard(key: ValueKey('goods-photos-${order.rawId}'), orderId: order.rawId!),
                        ],
                        if (isMeetUp &&
                            (_meetupDetails.trim().isNotEmpty || canEditMeetup)) ...[
                          const SizedBox(height: AppSpace.md),
                          _InfoCard(
                            title: l10n.meetingPlace,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                if (_meetupDetails.trim().isNotEmpty)
                                  Text(
                                    _meetupDetails.trim(),
                                    style: TextStyle(
                                      color: AppColors.primaryText,
                                      fontSize: AppTextSize.body,
                                      height: 1.4,
                                    ),
                                  ),
                                if (canEditMeetup) ...[
                                  const SizedBox(height: AppSpace.md),
                                  SizedBox(
                                    width: double.infinity,
                                    child: OutlinedButton.icon(
                                      onPressed: _savingMeetup ? null : _editMeetingPlace,
                                      icon: const Icon(Icons.edit_location_alt_outlined, size: 22),
                                      label: Text(
                                        _meetupDetails.trim().isEmpty
                                            ? l10n.setMeetingPlace
                                            : l10n.changeMeetingPlace,
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ],
                        // The buyer's shared meet-up / live location. The
                        // server only returns it to this order's seller.
                        if (canEditMeetup) ...[
                          const SizedBox(height: AppSpace.md),
                          MeetupLocationSection(
                            key: ValueKey('meetup-location-${order.rawId}'),
                            orderId: order.rawId!,
                            isSeller: true,
                            buyerName: order.buyerName,
                            storeLocation: order.sellerLocation,
                          ),
                        ],
                        const SizedBox(height: AppSpace.md),
                        _InfoCard(
                          title: l10n.items2,
                          child: Column(
                            children: [
                              for (int i = 0; i < order.items.length; i++)
                                _OrderItemCard(
                                  item: order.items[i],
                                  isLast: i == order.items.length - 1,
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(height: AppSpace.md),
                        _PaymentSummary(order: order),
                      ],
                    ),
                  ),
                ),
                _Footer(
                  status: status,
                  transactionMethod: order.transactionMethod,
                  onAccept: widget.onAccept,
                  onReject: widget.onReject,
                  onShipOut: widget.onShipOut,
                  onComplete: widget.onComplete,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// --- App bar with title + status badge -------------------------------------
class _AppBar extends StatelessWidget {
  final String status;
  final String transactionMethod;
  const _AppBar({required this.status, this.transactionMethod = ''});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(AppSpace.xs, AppSpace.sm, AppSpace.md, AppSpace.sm),
      child: Row(
        children: [
          IconButton(
            tooltip: l10n.back,
            icon: Icon(Icons.arrow_back_rounded, color: AppColors.primaryGreen, size: 26),
            onPressed: () => Navigator.maybePop(context),
          ),
          Expanded(
            child: Text(
              l10n.orderDetails,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: context.text.titleLarge!.copyWith(color: AppColors.primaryGreen),
            ),
          ),
          const SizedBox(width: AppSpace.sm),
          Flexible(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: AppSpace.md, vertical: AppSpace.sm),
              decoration: BoxDecoration(
                color: SellerOrderStatus.badgeBg(status),
                borderRadius: BorderRadius.circular(AppRadius.xl),
              ),
              child: Text(
                OrderProgress.sellerLabel(
                  status,
                  transactionMethod: transactionMethod,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: SellerOrderStatus.badgeText(status),
                  fontWeight: FontWeight.w700,
                  fontSize: AppTextSize.body,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// --- Order id + date --------------------------------------------------------
class _OrderHeader extends StatelessWidget {
  final SellerOrder order;
  const _OrderHeader({required this.order});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          order.orderId.startsWith('#') ? order.orderId : '#${order.orderId}',
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: AppTextSize.bodyLarge, fontWeight: FontWeight.bold),
        ),
        if (order.date != null)
          Text(
            formatDate(order.date!),
            style: TextStyle(color: AppColors.secondaryText, fontSize: AppTextSize.body),
          ),
      ],
    );
  }
}

/// --- Progress tracker: the shared [OrderProgress] steps -------------------
class _StatusStepper extends StatelessWidget {
  final String status;
  final String transactionMethod;
  const _StatusStepper({required this.status, this.transactionMethod = ''});

  List<String> get _labels => OrderProgress.stepsFor(transactionMethod);

  @override
  Widget build(BuildContext context) {
    final isCancelled = SellerOrderStatus.isCancelled(status);
    final activeColor = isCancelled
        ? AppColors.error
        : AppColors.primaryGreen;
    final reached = OrderProgress.indexOfRaw(status);

    // Every node and connector is flex-sized, so the tracker rescales to the
    // available width instead of pushing past it on a narrow phone.
    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < 360;
        final circle = compact ? 22.0 : 26.0;
        final labelSize = compact ? 11.0 : 12.0;

        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: List.generate(_labels.length * 2 - 1, (i) {
            if (i.isOdd) {
              final segmentIndex = i ~/ 2;
              final filled = segmentIndex < reached;
              return Expanded(
                flex: 1,
                child: Padding(
                  padding: EdgeInsets.only(top: circle / AppSpace.xxs - 1),
                  child: Container(
                    height: 2,
                    color: filled ? activeColor : AppColors.border,
                  ),
                ),
              );
            }
            final stepIdx = i ~/ 2;
            final isReached = stepIdx <= reached;
            final isRejectedNode = isCancelled && stepIdx == 0;
            return Expanded(
              flex: 3,
              child: Column(
                children: [
                  Container(
                    width: circle,
                    height: circle,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: isRejectedNode
                          ? AppColors.error
                          : (isReached ? activeColor : AppColors.border),
                    ),
                    child: Icon(
                      isRejectedNode ? Icons.close : Icons.check,
                      size: circle * 0.64,
                      color: AppColors.onPrimary,
                    ),
                  ),
                  const SizedBox(height: AppSpace.xs),
                  // Wraps to a second line rather than shrinking, so the label
                  // keeps the phone's text size.
                  Text(
                      _labels[stepIdx],
                      maxLines: 2,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: labelSize,
                        color: isRejectedNode
                            ? AppColors.error
                            : (isReached ? AppColors.primaryText : AppColors.secondaryText),
                      ),
                    ),
                ],
              ),
            );
          }),
        );
      },
    );
  }
}

/// --- Reusable white card -----------------------------------------------------
class _InfoCard extends StatelessWidget {
  final String title;
  final Widget child;
  const _InfoCard({required this.title, required this.child});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(AppSpace.lg),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadius.md),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (title.isNotEmpty) ...[
            Text(title, style: const TextStyle(fontSize: AppTextSize.bodyLarge, fontWeight: FontWeight.bold)),
            const SizedBox(height: AppSpace.sm),
          ],
          child,
        ],
      ),
    );
  }
}

/// One ordered line: the photo, what it is, who sells it, and the money.
///
/// Two shapes, picked from the width actually available rather than from the
/// device: narrow stacks the figures under the product text, wide moves them
/// into their own column beside it. Both are built entirely from flexible
/// children, so no product name, unit or price can push the row off-screen.
class _OrderItemCard extends StatelessWidget {
  final OrderItem item;
  final bool isLast;

  const _OrderItemCard({required this.item, required this.isLast});


  @override
  Widget build(BuildContext context) {
    final subtitle = [item.sellerName, item.location]
        .map((part) => part.trim())
        .where((part) => part.isNotEmpty)
        .join(' • ');
    final quantity = '${item.qty} ${item.unit}';
    final unitPrice = '${formatPeso(item.pricePerUnit)}/${item.unit}';
    final subtotal = formatPeso((item.pricePerUnit * item.qty));

    return Padding(
      padding: EdgeInsets.only(bottom: isLast ? 0 : AppSpace.lg),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final wide = constraints.maxWidth >= 420;
          final thumbSize = wide ? 64.0 : 52.0;

          final heading = <Widget>[
            Text(
              item.name,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: AppTextSize.bodyLarge, fontWeight: FontWeight.w600),
            ),
            if (subtitle.isNotEmpty) ...[
              const SizedBox(height: AppSpace.xxs),
              Text(
                subtitle,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: context.text.bodySmall,
              ),
            ],
          ];

          final thumb = SafeNetworkImage(
            source: item.imageUrl,
            width: thumbSize,
            height: thumbSize,
            borderRadius: BorderRadius.circular(AppRadius.sm),
            placeholderIconSize: thumbSize * 0.45,
          );

          if (wide) {
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                thumb,
                const SizedBox(width: AppSpace.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: heading,
                  ),
                ),
                const SizedBox(width: AppSpace.md),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 150),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        l10n.qty(quantity),
                        textAlign: TextAlign.end,
                        style: TextStyle(fontSize: AppTextSize.body, color: AppColors.secondaryText),
                      ),
                      const SizedBox(height: AppSpace.xxs),
                      Text(
                        unitPrice,
                        textAlign: TextAlign.end,
                        style: context.text.bodySmall,
                      ),
                      const SizedBox(height: AppSpace.xxs),
                      Text(
                        subtotal,
                        textAlign: TextAlign.end,
                        style: const TextStyle(
                          fontSize: AppTextSize.body,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            );
          }

          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              thumb,
              const SizedBox(width: AppSpace.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ...heading,
                    const SizedBox(height: AppSpace.sm),
                    _figure(l10n.qty2, quantity),
                    _figure(l10n.unitPrice, unitPrice),
                    _figure(l10n.subtotal, subtotal, emphasised: true),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _figure(String label, String value, {bool emphasised = false}) {
    return Padding(
      padding: const EdgeInsets.only(top: AppSpace.xxs),
      child: LabelValueRow(
        label: Text(
          label,
          style: TextStyle(fontSize: AppTextSize.body, color: AppColors.secondaryText),
        ),
        value: Text(
          value,
          textAlign: TextAlign.end,
          style: TextStyle(
            fontSize: emphasised ? 15 : 14,
            fontWeight: emphasised ? FontWeight.w700 : FontWeight.w500,
            color: emphasised ? AppColors.primaryText : AppColors.secondaryText,
          ),
        ),
      ),
    );
  }
}

/// --- Subtotal / delivery fee / total / payment method -----------------------
class _PaymentSummary extends StatelessWidget {
  final SellerOrder order;
  const _PaymentSummary({required this.order});

  @override
  Widget build(BuildContext context) {
    return _InfoCard(
      title: '',
      child: Column(
        children: [
          _row(l10n.items2, formatPeso(order.subtotal)),
          if (order.deliveryFee > 0)
            _row(l10n.deliveryFee, formatPeso(order.deliveryFee)),
          if (order.paymentMethod.isNotEmpty) _row(l10n.payment, order.paymentMethod),
          const Divider(),
          _row(
            l10n.total,
            formatPeso(order.total),
            bold: true,
          ),
          // The farmer's own money: the fee and what they keep, in pesos.
          if (order.youReceive != null) ...[
            const Divider(),
            if (order.isSuki && order.feePercent != null)
              Padding(
                padding: const EdgeInsets.only(bottom: AppSpace.xs),
                child: Row(
                  children: [
                    Icon(Icons.handshake_outlined, size: 20, color: AppColors.primaryGreen),
                    const SizedBox(width: AppSpace.sm),
                    Expanded(
                      child: Text(
                        l10n.sukiOrderLine(order.feePercent!.replaceAll('%', '')),
                        style: TextStyle(fontWeight: FontWeight.w700, color: AppColors.primaryGreen),
                      ),
                    ),
                  ],
                ),
              ),
            if (order.feeAmount != null && order.feePercent != null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: AppSpace.xs),
                child: Text(
                  l10n.quickSellCommission(order.feePercent!, formatPeso(order.feeAmount!)),
                  style: TextStyle(fontSize: 15, color: AppColors.secondaryText),
                ),
              ),
            Align(
              alignment: Alignment.centerLeft,
              child: Text(
                l10n.quickSellYouReceive(formatPeso(order.youReceive!)),
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: AppColors.primaryGreen),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _row(String label, String value, {bool bold = false}) {
    final style = TextStyle(
      fontWeight: bold ? FontWeight.bold : FontWeight.normal,
      fontSize: bold ? 18 : 15,
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpace.xs),
      child: LabelValueRow(
        label: Text(label, style: style),
        value: Text(value, textAlign: TextAlign.end, style: style),
      ),
    );
  }
}

/// --- Footer: buttons vs banner, switched on status ---------------------------
class _Footer extends StatelessWidget {
  final String status;

  /// MEET_UP / PICKUP / DELIVERY: words the ready step and its button.
  final String transactionMethod;
  final VoidCallback? onAccept;
  final VoidCallback? onReject;
  final VoidCallback? onShipOut;
  final VoidCallback? onComplete;

  const _Footer({
    required this.status,
    this.transactionMethod = '',
    this.onAccept,
    this.onReject,
    this.onShipOut,
    this.onComplete,
  });

  Widget _banner(BuildContext context, String text, Color bg, Color fg) {
    return _shell(
      context,
      Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(vertical: AppSpace.lg, horizontal: AppSpace.md),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(AppRadius.sm),
        ),
        alignment: Alignment.center,
        child: Text(
          text,
          textAlign: TextAlign.center,
          style: TextStyle(color: fg, fontWeight: FontWeight.w600),
        ),
      ),
    );
  }

  /// Keeps every footer variant inside the safe area, off the screen edges on
  /// a small phone, and from stretching across a desktop window.
  Widget _shell(BuildContext context, Widget child) {
    final horizontal = Responsive.value(
      context: context,
      mobile: 12,
      tablet: 16,
      desktop: 20,
    );
    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.fromLTRB(horizontal, AppSpace.md, horizontal, AppSpace.md),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: child,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {

    switch (status.toUpperCase()) {
      case 'TO_PAY':
        return _banner(context, l10n.sellerWaitingForPaymentHelp, AppColors.warningSoft, AppColors.primaryText);

      case 'TO_SHIP':
        // Marks the order ready (TO_RECEIVE): sent out, or ready to meet /
        // pick up. The buyer then confirms receipt, which completes it.
        return _shell(
          context,
          SizedBox(
            width: double.infinity,
            child: ElevatedButton(
              style: ElevatedButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: AppSpace.lg),
              ),
              onPressed: onShipOut,
              child: Text(
                OrderProgress.readyAction(transactionMethod),
                style: TextStyle(color: AppColors.onPrimary, fontSize: AppTextSize.bodyLarge),
              ),
            ),
          ),
        );

      case 'TO_RECEIVE':
        return _shell(
          context,
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                l10n.waitingForTheBuyerToConfirm(OrderProgress.readyLabel(transactionMethod)),
                textAlign: TextAlign.center,
                style: TextStyle(color: AppColors.brightAccent, fontWeight: FontWeight.w600),
              ),
              if (onComplete != null) ...[
                const SizedBox(height: AppSpace.md),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: AppSpace.lg),
                      side: BorderSide(color: AppColors.primaryGreen),
                    ),
                    onPressed: onComplete,
                    child: Text(
                      l10n.markAsCompleted,
                      style: TextStyle(color: AppColors.primaryGreen, fontSize: AppTextSize.bodyLarge),
                    ),
                  ),
                ),
              ],
            ],
          ),
        );

      case 'CANCELLED':
        return _banner(
          context,
          l10n.cancelledByTheBuyer,
          AppColors.errorSoft,
          AppColors.error,
        );

      case 'COMPLETED':
        return const SizedBox.shrink();

      default:
        // PREORDER / TO_PAY: waiting for the seller to accept.
        return _shell(
          context,
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: AppSpace.lg),
                  ),
                  onPressed: onAccept,
                  child: Text(
                    l10n.acceptOrder,
                    style: TextStyle(color: AppColors.onPrimary, fontSize: AppTextSize.bodyLarge),
                  ),
                ),
              ),
              // Only offered when a caller actually handles rejection, so the
              // button never does nothing.
              if (onReject != null) ...[
                const SizedBox(height: AppSpace.md),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: AppSpace.lg),
                      side: BorderSide(color: AppColors.primaryGreen),
                    ),
                    onPressed: onReject,
                    child: Text(
                      l10n.rejectOrder,
                      style: TextStyle(color: AppColors.primaryGreen, fontSize: AppTextSize.bodyLarge),
                    ),
                  ),
                ),
              ],
            ],
          ),
        );
    }
  }
}

/// --- Buyer's drop-off point, for the seller fulfilling the order ----------
///
/// Read-only: the existing order workflow lets a seller advance status, never
/// edit the buyer's saved coordinates.
class _DeliveryLocationCard extends StatelessWidget {
  final SellerOrder order;

  const _DeliveryLocationCard({required this.order});


  void _openMap(BuildContext context) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => LocationMapViewScreen(
          title: l10n.deliveryLocation,
          deliveryLocation: order.deliveryLocation,
          deliveryAddress: order.deliveryAddress.isNotEmpty
              ? order.deliveryAddress
              : order.buyerAddress,
          deliveryInstructions: order.deliveryInstructions,
          sellerLocation: order.sellerLocation,
          sellerAddress: order.sellerAddress,
          distanceKm: order.distanceKm,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final address = order.deliveryAddress.isNotEmpty
        ? order.deliveryAddress
        : order.buyerAddress;

    return _InfoCard(
      title: l10n.deliveryLocation,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (address.isNotEmpty)
            Text(
              address,
              style: TextStyle(color: AppColors.primaryText, fontSize: AppTextSize.body, height: 1.4),
            ),
          if (order.deliveryInstructions.trim().isNotEmpty) ...[
            const SizedBox(height: AppSpace.sm),
            Text(
              l10n.note(order.deliveryInstructions.trim()),
              style: TextStyle(
                color: AppColors.secondaryText,
                fontSize: AppTextSize.body,
                height: 1.35,
              ),
            ),
          ],
          if (order.distanceKm != null) ...[
            const SizedBox(height: AppSpace.sm),
            Text(
              l10n.aboutAwayStraightLine(formatDistanceKm(order.distanceKm)),
              style: TextStyle(color: AppColors.secondaryText, fontSize: AppTextSize.body),
            ),
          ],
          const SizedBox(height: AppSpace.md),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: () => _openMap(context),
              icon: const Icon(Icons.map_outlined, size: 22),
              label: Text(l10n.viewOnMap),
            ),
          ),
        ],
      ),
    );
  }
}
