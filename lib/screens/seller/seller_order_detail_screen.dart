import 'package:flutter/material.dart';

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
  final DateTime date;
  final OrderStatus status;
  final String buyerName;
  final String buyerAddress;
  final List<OrderItem> items;
  final double deliveryFee;
  final String paymentMethod;

  const SellerOrder({
    required this.orderId,
    required this.date,
    required this.status,
    required this.buyerName,
    required this.buyerAddress,
    required this.items,
    required this.deliveryFee,
    required this.paymentMethod,
  });

  double get subtotal =>
      items.fold(0, (sum, i) => sum + i.pricePerUnit * i.qty);
  double get total => subtotal + deliveryFee;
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
        child: Column(
          children: [
            _AppBar(status: status),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _OrderHeader(order: order),
                    const SizedBox(height: 12),
                    _StatusStepper(status: status),
                    const SizedBox(height: 16),
                    _InfoCard(
                      title: 'Buyer Information',
                      child: Text(
                        '${order.buyerName}\n${order.buyerAddress}',
                        style: const TextStyle(
                          color: Colors.black87,
                          height: 1.4,
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    _InfoCard(
                      title: 'Items Ordered',
                      child: Column(
                        children: order.items
                            .map((item) => _ItemRow(item: item))
                            .toList(),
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
      padding: const EdgeInsets.fromLTRB(8, 8, 16, 8),
      child: Row(
        children: [
          IconButton(
            icon: const Icon(Icons.arrow_back, color: Colors.black87),
            onPressed: () => Navigator.maybePop(context),
          ),
          const Text(
            'Order Details',
            style: TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.bold,
              color: Color(0xFF1B4332),
            ),
          ),
          const Spacer(),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              color: status.badgeBg,
              borderRadius: BorderRadius.circular(20),
            ),
            child: Text(
              status.label,
              style: TextStyle(
                color: status.badgeText,
                fontWeight: FontWeight.w600,
                fontSize: 13,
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
          '#${order.orderId}',
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
        ),
        Text(
          '${order.date.month}/${order.date.day}/${order.date.year}',
          style: const TextStyle(color: Colors.black54, fontSize: 12),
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

    return Row(
      children: List.generate(_labels.length * 2 - 1, (i) {
        if (i.isOdd) {
          // connector line
          final segmentIndex = i ~/ 2;
          final filled = segmentIndex < reached;
          return Expanded(
            child: Container(
              height: 2,
              color: filled ? activeColor : Colors.grey.shade300,
            ),
          );
        }
        final stepIdx = i ~/ 2;
        final isReached = stepIdx <= reached;
        final isRejectedNode = status.isRejected && stepIdx == 0;
        return Column(
          children: [
            Container(
              width: 22,
              height: 22,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: isRejectedNode
                    ? Colors.red
                    : (isReached ? activeColor : Colors.grey.shade300),
              ),
              child: Icon(
                isRejectedNode ? Icons.close : Icons.check,
                size: 14,
                color: Colors.white,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              _labels[stepIdx],
              style: TextStyle(
                fontSize: 10,
                color: isRejectedNode
                    ? Colors.red
                    : (isReached ? Colors.black87 : Colors.black38),
              ),
            ),
          ],
        );
      }),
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
          Text(title, style: const TextStyle(fontWeight: FontWeight.bold)),
          const SizedBox(height: 8),
          child,
        ],
      ),
    );
  }
}

class _ItemRow extends StatelessWidget {
  final OrderItem item;
  const _ItemRow({required this.item});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: Image.network(
            item.imageUrl,
            width: 48,
            height: 48,
            fit: BoxFit.cover,
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                item.name,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              Text(
                '${item.sellerName} • ${item.location}',
                style: const TextStyle(fontSize: 12, color: Colors.black54),
              ),
              Text(
                '₱${item.pricePerUnit.toStringAsFixed(0)}/${item.unit}',
                style: const TextStyle(fontSize: 12, color: Colors.black54),
              ),
            ],
          ),
        ),
        Text('Qty: ${item.qty}', style: const TextStyle(fontSize: 12)),
      ],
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
          _row('Subtotal', '₱${order.subtotal.toStringAsFixed(2)}'),
          _row('Delivery Fee', '₱${order.deliveryFee.toStringAsFixed(2)}'),
          const Divider(),
          _row(
            'Total Payment',
            '₱${order.total.toStringAsFixed(2)}',
            bold: true,
          ),
          _row('Payment Method:', order.paymentMethod),
        ],
      ),
    );
  }

  Widget _row(String label, String value, {bool bold = false}) {
    final style = TextStyle(
      fontWeight: bold ? FontWeight.bold : FontWeight.normal,
      fontSize: bold ? 15 : 13,
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: style),
          Text(value, style: style),
        ],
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

  @override
  Widget build(BuildContext context) {
    final darkGreen = const Color(0xFF1B4332);

    switch (status) {
      case OrderStatus.pending:
        return Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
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
                    style: TextStyle(color: Colors.white),
                  ),
                ),
              ),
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
                    style: TextStyle(color: darkGreen),
                  ),
                ),
              ),
            ],
          ),
        );

      case OrderStatus.confirmed:
      case OrderStatus.preparing:
        return Padding(
          padding: const EdgeInsets.all(16),
          child: SizedBox(
            width: double.infinity,
            child: ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: darkGreen,
                padding: const EdgeInsets.symmetric(vertical: 14),
              ),
              onPressed: onShipOut,
              child: const Text(
                'Ship Out',
                style: TextStyle(color: Colors.white),
              ),
            ),
          ),
        );

      case OrderStatus.rejected:
        return Padding(
          padding: const EdgeInsets.all(16),
          child: Container(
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
