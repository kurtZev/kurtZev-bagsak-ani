import 'package:flutter/material.dart';

import '../../models/order.dart';

class OrderDetailsScreen extends StatelessWidget {
  final Order order;

  const OrderDetailsScreen({super.key, required this.order});

  @override
  Widget build(BuildContext context) {
    const darkGreen = Color(0xFF175B2A);
    const softText = Color(0xFF6B756E);
    const softBorder = Color(0xFFD9E5DC);
    const lightGreen = Color(0xFFE8F2EC);
    const veryLight = Color(0xFFF3F8F4);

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
            constraints: const BoxConstraints(maxWidth: 390),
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
                            Text(
                              'Order ID: ${order.id}',
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 14,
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
                        SizedBox(
                          height: 54,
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
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(10),
                                  child: SizedBox(
                                    width: 58,
                                    height: 58,
                                    child: item.product.image != null
                                        ? Image.asset(
                                            item.product.image!,
                                            fit: BoxFit.cover,
                                            errorBuilder: (context, _, _) =>
                                                const Icon(
                                                  Icons.image,
                                                  size: 28,
                                                ),
                                          )
                                        : Container(
                                            color: veryLight,
                                            child: const Icon(
                                              Icons.image,
                                              size: 28,
                                              color: darkGreen,
                                            ),
                                          ),
                                  ),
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
                                          Text(
                                            '₱${item.product.price.toStringAsFixed(0)}/${item.product.unit ?? 'kg'}',
                                            style: const TextStyle(
                                              color: Color(0xFF26352B),
                                              fontWeight: FontWeight.w600,
                                              fontSize: 12,
                                            ),
                                          ),
                                          Text(
                                            'Qty: ${item.quantity}',
                                            style: const TextStyle(
                                              color: softText,
                                              fontSize: 12,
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
                                  const Text(
                                    'Payment Method:',
                                    style: TextStyle(color: softText),
                                  ),
                                  Text(
                                    order.paymentMethod,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w600,
                                      color: Color(0xFF26352B),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 8),
                              Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  const Text(
                                    'Order Date:',
                                    style: TextStyle(color: softText),
                                  ),
                                  Text(
                                    '${order.createdAt.day}/${order.createdAt.month}/${order.createdAt.year} ${_formatTime(order.createdAt)}',
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w600,
                                      color: Color(0xFF26352B),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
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

  Widget _summaryRow(String label, String value, {bool isBold = false}) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(
          label,
          style: TextStyle(
            color: const Color(0xFF26352B),
            fontWeight: isBold ? FontWeight.w700 : FontWeight.w500,
          ),
        ),
        Text(
          value,
          style: TextStyle(
            color: const Color(0xFF26352B),
            fontWeight: isBold ? FontWeight.w700 : FontWeight.w500,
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
