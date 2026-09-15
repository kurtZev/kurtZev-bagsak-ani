import 'package:flutter/material.dart';

import '../../models/geo_point.dart';
import '../../widgets/responsive_layout.dart';
import '../../widgets/safe_network_image.dart';
import '../location/location_map_view_screen.dart';

/// ---------------------------------------------------------------------------
/// STATUS MODEL
/// One enum drives everything that changes between "screens" (badge color,
/// stepper progress, footer). Add to this enum as your backend adds statuses.
/// ---------------------------------------------------------------------------
enum OrderStatus { pending, confirmed, preparing, shipped, delivered, rejected }

extension OrderStatusX on OrderStatus {
  String get label {
    switch (this) {
      case OrderStatus.pending:
        return 'Pending';
      case OrderStatus.confirmed:
        return 'Confirmed';
      case OrderStatus.preparing:
        return 'Preparing';
      case OrderStatus.shipped:
        return 'Shipped';
      case OrderStatus.delivered:
        return 'Delivered';
      case OrderStatus.rejected:
        return 'Rejected';
    }
  }

  Color get badgeBg {
    switch (this) {
      case OrderStatus.pending:
        return const Color(0xFFFFF3CD);
      case OrderStatus.rejected:
        return const Color(0xFFFBDCDF);
      default:
        return const Color(0xFFD9EAFB);
    }
  }

  Color get badgeText {
    switch (this) {
      case OrderStatus.pending:
        return const Color(0xFF8A6D1D);
      case OrderStatus.rejected:
        return const Color(0xFFC0324B);
      default:
        return const Color(0xFF2F6FDB);
    }
  }

  /// How many of the 5 stepper nodes are "reached" (filled/checked).
  /// Rejected freezes progress at step 1 (Ordered) and paints it red.
  int get stepIndex {
    switch (this) {
      case OrderStatus.pending:
        return 0;
      case OrderStatus.confirmed:
        return 1;
      case OrderStatus.preparing:
        return 2;
      case OrderStatus.shipped:
        return 3;
      case OrderStatus.delivered:
        return 4;
      case OrderStatus.rejected:
        return 0;
    }
  }

  bool get isRejected => this == OrderStatus.rejected;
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

  /// When the order was placed; null only if the backend did not say.
  final DateTime? date;
  final OrderStatus status;
  final String buyerName;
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

  const SellerOrder({
    required this.orderId,
    required this.date,
    required this.status,
    required this.buyerName,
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
  });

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
class SellerOrderDetailScreen extends StatelessWidget {
  final SellerOrder order;
  final VoidCallback? onAccept;
  final VoidCallback? onReject;
  final VoidCallback? onShipOut;

  const SellerOrderDetailScreen({
    super.key,
    required this.order,
    this.onAccept,
    this.onReject,
    this.onShipOut,
  });

  @override
  Widget build(BuildContext context) {
    final status = order.status;

    return Scaffold(
      backgroundColor: const Color(0xFFF3F3F3),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 960),
            child: Column(
              children: [
                _AppBar(status: status),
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
                        const SizedBox(height: 12),
                        _StatusStepper(status: status),
                        const SizedBox(height: 16),
                        if (order.buyerName.trim().isNotEmpty ||
                            order.buyerAddress.trim().isNotEmpty)
                          _InfoCard(
                            title: 'Buyer',
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                if (order.buyerName.trim().isNotEmpty)
                                  Text(
                                    order.buyerName,
                                    style: const TextStyle(
                                      color: Colors.black87,
                                      fontSize: 16,
                                      fontWeight: FontWeight.w600,
                                      height: 1.4,
                                    ),
                                  ),
                                if (order.buyerAddress.trim().isNotEmpty)
                                  Text(
                                    order.buyerAddress,
                                    style: const TextStyle(
                                      color: Colors.black87,
                                      fontSize: 15,
                                      height: 1.4,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        if (order.hasDeliveryLocation) ...[
                          const SizedBox(height: 12),
                          _DeliveryLocationCard(order: order),
                        ],
                        const SizedBox(height: 12),
                        _InfoCard(
                          title: 'Items',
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
                        const SizedBox(height: 12),
                        _PaymentSummary(order: order),
                      ],
                    ),
                  ),
                ),
                _Footer(
                  status: status,
                  onAccept: onAccept,
                  onReject: onReject,
                  onShipOut: onShipOut,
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
  final OrderStatus status;
  const _AppBar({required this.status});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 8, 12, 8),
      child: Row(
        children: [
          IconButton(
            tooltip: 'Back',
            icon: const Icon(Icons.arrow_back_rounded, color: Color(0xFF1B4332), size: 26),
            onPressed: () => Navigator.maybePop(context),
          ),
          const Expanded(
            child: Text(
              'Order Details',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.bold,
                color: Color(0xFF1B4332),
              ),
            ),
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: status.badgeBg,
                borderRadius: BorderRadius.circular(20),
              ),
              child: Text(
                status.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: status.badgeText,
                  fontWeight: FontWeight.w700,
                  fontSize: 15,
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
          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
        ),
        if (order.date != null)
          Text(
            '${order.date!.month}/${order.date!.day}/${order.date!.year}',
            style: const TextStyle(color: Color(0xFF5C665F), fontSize: 14),
          ),
      ],
    );
  }
}

/// --- 5-step progress tracker ------------------------------------------------
class _StatusStepper extends StatelessWidget {
  final OrderStatus status;
  const _StatusStepper({required this.status});

  static const _labels = [
    'Ordered',
    'Confirmed',
    'Preparing',
    'Shipped',
    'Delivered',
  ];

  @override
  Widget build(BuildContext context) {
    final activeColor = status.isRejected
        ? Colors.red
        : const Color(0xFF1B4332);
    final reached = status.stepIndex;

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
                  padding: EdgeInsets.only(top: circle / 2 - 1),
                  child: Container(
                    height: 2,
                    color: filled ? activeColor : Colors.grey.shade300,
                  ),
                ),
              );
            }
            final stepIdx = i ~/ 2;
            final isReached = stepIdx <= reached;
            final isRejectedNode = status.isRejected && stepIdx == 0;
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
                          ? Colors.red
                          : (isReached ? activeColor : Colors.grey.shade300),
                    ),
                    child: Icon(
                      isRejectedNode ? Icons.close : Icons.check,
                      size: circle * 0.64,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(height: 4),
                  // One line always: shrinks rather than splitting a word.
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      _labels[stepIdx],
                      maxLines: 1,
                      softWrap: false,
                      style: TextStyle(
                        fontSize: labelSize,
                        color: isRejectedNode
                            ? Colors.red
                            : (isReached ? Colors.black87 : Colors.black38),
                      ),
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
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (title.isNotEmpty) ...[
            Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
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

  static const Color _soft = Colors.black54;

  @override
  Widget build(BuildContext context) {
    final subtitle = [item.sellerName, item.location]
        .map((part) => part.trim())
        .where((part) => part.isNotEmpty)
        .join(' • ');
    final quantity = '${item.qty} ${item.unit}';
    final unitPrice = '₱${item.pricePerUnit.toStringAsFixed(2)}/${item.unit}';
    final subtotal = '₱${(item.pricePerUnit * item.qty).toStringAsFixed(2)}';

    return Padding(
      padding: EdgeInsets.only(bottom: isLast ? 0 : 14),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final wide = constraints.maxWidth >= 420;
          final thumbSize = wide ? 64.0 : 52.0;

          final heading = <Widget>[
            Text(
              item.name,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
            ),
            if (subtitle.isNotEmpty) ...[
              const SizedBox(height: 2),
              Text(
                subtitle,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 13, color: _soft),
              ),
            ],
          ];

          final thumb = SafeNetworkImage(
            source: item.imageUrl,
            width: thumbSize,
            height: thumbSize,
            borderRadius: BorderRadius.circular(8),
            placeholderIconSize: thumbSize * 0.45,
          );

          if (wide) {
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                thumb,
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: heading,
                  ),
                ),
                const SizedBox(width: 12),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 150),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        'Qty: $quantity',
                        textAlign: TextAlign.end,
                        style: const TextStyle(fontSize: 14, color: _soft),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        unitPrice,
                        textAlign: TextAlign.end,
                        style: const TextStyle(fontSize: 13, color: _soft),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtotal,
                        textAlign: TextAlign.end,
                        style: const TextStyle(
                          fontSize: 14,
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
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ...heading,
                    const SizedBox(height: 6),
                    _figure('Qty', quantity),
                    _figure('Unit price', unitPrice),
                    _figure('Subtotal', subtotal, emphasised: true),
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
      padding: const EdgeInsets.only(top: 2),
      child: LabelValueRow(
        label: Text(
          label,
          style: const TextStyle(fontSize: 14, color: _soft),
        ),
        value: Text(
          value,
          textAlign: TextAlign.end,
          style: TextStyle(
            fontSize: emphasised ? 15 : 14,
            fontWeight: emphasised ? FontWeight.w700 : FontWeight.w500,
            color: emphasised ? Colors.black87 : _soft,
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
          _row('Items', '₱${order.subtotal.toStringAsFixed(2)}'),
          if (order.deliveryFee > 0)
            _row('Delivery fee', '₱${order.deliveryFee.toStringAsFixed(2)}'),
          if (order.paymentMethod.isNotEmpty) _row('Payment', order.paymentMethod),
          const Divider(),
          _row(
            'Total',
            '₱${order.total.toStringAsFixed(2)}',
            bold: true,
          ),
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
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: LabelValueRow(
        label: Text(label, style: style),
        value: Text(value, textAlign: TextAlign.end, style: style),
      ),
    );
  }
}

/// --- Footer: buttons vs banner, switched on status ---------------------------
class _Footer extends StatelessWidget {
  final OrderStatus status;
  final VoidCallback? onAccept;
  final VoidCallback? onReject;
  final VoidCallback? onShipOut;

  const _Footer({
    required this.status,
    this.onAccept,
    this.onReject,
    this.onShipOut,
  });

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
        padding: EdgeInsets.fromLTRB(horizontal, 12, horizontal, 12),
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
    final darkGreen = const Color(0xFF1B4332);

    switch (status) {
      case OrderStatus.pending:
        return _shell(
          context,
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: darkGreen,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                  onPressed: onAccept,
                  child: const Text(
                    'Accept Order',
                    style: TextStyle(color: Colors.white, fontSize: 17),
                  ),
                ),
              ),
              // Only offered when a caller actually handles rejection, so the
              // button never does nothing.
              if (onReject != null) ...[
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      side: BorderSide(color: darkGreen),
                    ),
                    onPressed: onReject,
                    child: Text(
                      'Reject Order',
                      style: TextStyle(color: darkGreen, fontSize: 16),
                    ),
                  ),
                ),
              ],
            ],
          ),
        );

      case OrderStatus.confirmed:
      case OrderStatus.preparing:
        return _shell(
          context,
          SizedBox(
            width: double.infinity,
            child: ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: darkGreen,
                padding: const EdgeInsets.symmetric(vertical: 14),
              ),
              onPressed: onShipOut,
              child: const Text(
                'Ship Out',
                style: TextStyle(color: Colors.white, fontSize: 17),
              ),
            ),
          ),
        );

      case OrderStatus.rejected:
        return _shell(
          context,
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(vertical: 14),
            decoration: BoxDecoration(
              color: const Color(0xFFFBDCDF),
              borderRadius: BorderRadius.circular(8),
            ),
            alignment: Alignment.center,
            child: const Text(
              'Order Rejected',
              style: TextStyle(
                color: Color(0xFFC0324B),
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        );

      case OrderStatus.shipped:
      case OrderStatus.delivered:
        return const SizedBox.shrink(); // no action needed, or add "Delivered" banner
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

  static const Color softText = Color(0xFF6B756E);

  void _openMap(BuildContext context) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => LocationMapViewScreen(
          title: 'Delivery Location',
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
      title: 'Delivery Location',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (address.isNotEmpty)
            Text(
              address,
              style: const TextStyle(color: Colors.black87, fontSize: 15, height: 1.4),
            ),
          if (order.deliveryInstructions.trim().isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              'Note: ${order.deliveryInstructions.trim()}',
              style: const TextStyle(
                color: softText,
                fontSize: 15,
                height: 1.35,
              ),
            ),
          ],
          if (order.distanceKm != null) ...[
            const SizedBox(height: 6),
            Text(
              'About ${formatDistanceKm(order.distanceKm)} away (straight line)',
              style: const TextStyle(color: softText, fontSize: 14),
            ),
          ],
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: () => _openMap(context),
              icon: const Icon(Icons.map_outlined, size: 22),
              label: const Text('View on map'),
            ),
          ),
        ],
      ),
    );
  }
}
