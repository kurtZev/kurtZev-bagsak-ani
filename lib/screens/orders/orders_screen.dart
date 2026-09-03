import 'package:flutter/material.dart';

import '../../models/order.dart';
import '../../services/cart_service.dart';
import '../../services/order_service.dart';
import '../cart/cart_screen.dart';
import 'track_order_screen.dart';
import 'order_details_screen.dart';

class OrdersScreen extends StatefulWidget {
  const OrdersScreen({super.key});

  @override
  State<OrdersScreen> createState() => _OrdersScreenState();
}

class _OrdersScreenState extends State<OrdersScreen> {
  // ORDER FILTERS
  final List<String> filters = [
    'All',
    'To Pay',
    'To Ship',
    'To Receive',
    'Completed',
    'Cancelled',
  ];

  String selectedFilter = 'All';

  // GET FILTERED ORDERS
  List<Order> get filteredOrders {
    final items = orderService.orders;

    // New user / new buyer with no orders
    if (items.isEmpty) {
      return [];
    }

    // Show all orders
    if (selectedFilter == 'All') {
      return items;
    }

    // Show orders according to selected status
    return items.where((order) {
      return order.status.label == selectedFilter;
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    const darkGreen = Color(0xFF175B2A);
    const softText = Color(0xFF6B756E);
    const softBorder = Color(0xFFD9E5DC);
    const lightGreen = Color(0xFFF3F8F4);

    final orders = filteredOrders;

    return Scaffold(
      backgroundColor: const Color(0xFFF7F9F7),

      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 390),

            child: Column(
              children: [
                // HEADER
                Container(
                  color: Colors.white,
                  padding: const EdgeInsets.fromLTRB(4, 8, 14, 8),
                  child: Row(
                    children: [
                      IconButton(
                        onPressed: () {
                          if (Navigator.canPop(context)) {
                            Navigator.pop(context);
                          }
                        },
                        icon: const Icon(
                          Icons.arrow_back_ios_new_rounded,
                          color: darkGreen,
                          size: 20,
                        ),
                      ),

                      const SizedBox(width: 2),

                      const Text(
                        'My Orders',
                        style: TextStyle(
                          color: darkGreen,
                          fontSize: 19,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),

                // FILTERS
                Container(
                  color: Colors.white,
                  padding: const EdgeInsets.fromLTRB(14, 4, 14, 12),
                  child: SizedBox(
                    height: 38,

                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: filters.length,

                      itemBuilder: (context, index) {
                        final label = filters[index];

                        final selected = label == selectedFilter;

                        return GestureDetector(
                          onTap: () {
                            setState(() {
                              selectedFilter = label;
                            });
                          },

                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 8,
                            ),

                            decoration: BoxDecoration(
                              color: selected ? lightGreen : Colors.white,

                              borderRadius: BorderRadius.circular(20),

                              border: Border.all(
                                color: selected ? darkGreen : softBorder,
                              ),
                            ),

                            child: Center(
                              child: Text(
                                label,

                                style: TextStyle(
                                  color: selected ? darkGreen : softText,

                                  fontWeight: FontWeight.w600,

                                  fontSize: 12,
                                ),
                              ),
                            ),
                          ),
                        );
                      },

                      separatorBuilder: (_, __) => const SizedBox(width: 8),
                    ),
                  ),
                ),

                // EMPTY ORDERS OR ORDERS LIST
                Expanded(
                  child: orders.isEmpty
                      ? _buildEmptyOrders(
                          context,
                          darkGreen,
                          softText,
                          lightGreen,
                        )
                      : _buildOrdersList(
                          context,
                          orders,
                          darkGreen,
                          softText,
                          softBorder,
                          lightGreen,
                        ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // EMPTY ORDERS SCREEN
  Widget _buildEmptyOrders(
    BuildContext context,
    Color darkGreen,
    Color softText,
    Color lightGreen,
  ) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 30, vertical: 20),

        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            // ORDER ICON
            Container(
              width: 90,
              height: 90,

              decoration: BoxDecoration(
                color: lightGreen,
                shape: BoxShape.circle,
              ),

              child: const Icon(
                Icons.receipt_long_outlined,
                size: 45,
                color: Color(0xFF175B2A),
              ),
            ),

            const SizedBox(height: 20),

            // TITLE
            const Text(
              'No Orders Yet',
              textAlign: TextAlign.center,

              style: TextStyle(
                color: Color(0xFF26352B),
                fontSize: 20,
                fontWeight: FontWeight.w700,
              ),
            ),

            const SizedBox(height: 8),

            // DESCRIPTION
            Text(
              'You haven’t placed any orders yet.',
              textAlign: TextAlign.center,

              style: TextStyle(color: softText, fontSize: 13, height: 1.4),
            ),

            const SizedBox(height: 6),

            Text(
              'Start shopping for fresh produce and your orders will appear here.',
              textAlign: TextAlign.center,

              style: TextStyle(color: softText, fontSize: 12, height: 1.4),
            ),

            const SizedBox(height: 24),

            // START SHOPPING BUTTON
            SizedBox(
              width: 150,
              height: 44,

              child: ElevatedButton(
                onPressed: () {
                  if (Navigator.canPop(context)) {
                    Navigator.pop(context);
                  }
                },

                style: ElevatedButton.styleFrom(
                  backgroundColor: darkGreen,
                  foregroundColor: Colors.white,
                  elevation: 0,

                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),

                child: const Text(
                  'Start Shopping',

                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ORDERS LIST
  Widget _buildOrdersList(
    BuildContext context,
    List<Order> orders,
    Color darkGreen,
    Color softText,
    Color softBorder,
    Color lightGreen,
  ) {
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 16),

      itemCount: orders.length,

      itemBuilder: (context, index) {
        final order = orders[index];

        // Safety check
        if (order.items.isEmpty) {
          return const SizedBox.shrink();
        }

        final product = order.items.first.product;

        final statusColor = _statusColor(order.status);

        final actionText = order.status == OrderStatus.completed
            ? 'Buy Again'
            : 'Track Order';

        return InkWell(
          onTap: () {
            Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => OrderDetailsScreen(order: order),
              ),
            );
          },

          borderRadius: BorderRadius.circular(16),

          child: Container(
            margin: const EdgeInsets.only(bottom: 12),

            padding: const EdgeInsets.all(10),

            decoration: BoxDecoration(
              color: Colors.white,

              borderRadius: BorderRadius.circular(16),

              border: Border.all(color: softBorder),

              boxShadow: const [
                BoxShadow(
                  color: Color(0x0F000000),
                  blurRadius: 8,
                  offset: Offset(0, 2),
                ),
              ],
            ),

            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,

              children: [
                // PRODUCT IMAGE
                ClipRRect(
                  borderRadius: BorderRadius.circular(12),

                  child: SizedBox(
                    width: 82,
                    height: 82,

                    child: product.image != null
                        ? Image.asset(
                            product.image!,
                            fit: BoxFit.cover,

                            errorBuilder: (context, error, stackTrace) {
                              return Container(
                                color: lightGreen,

                                child: const Icon(
                                  Icons.image,
                                  size: 32,
                                  color: Color(0xFF26352B),
                                ),
                              );
                            },
                          )
                        : Container(
                            color: lightGreen,

                            child: const Icon(
                              Icons.image,
                              size: 32,
                              color: Color(0xFF26352B),
                            ),
                          ),
                  ),
                ),

                const SizedBox(width: 12),

                // ORDER INFORMATION
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,

                    children: [
                      // PRODUCT NAME
                      Text(
                        product.name,

                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,

                        style: const TextStyle(
                          fontWeight: FontWeight.w700,

                          fontSize: 14,

                          color: Color(0xFF26352B),
                        ),
                      ),

                      const SizedBox(height: 4),

                      // SELLER
                      Text(
                        product.seller,

                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,

                        style: TextStyle(color: softText, fontSize: 11),
                      ),

                      const SizedBox(height: 4),

                      // PRICE + QUANTITY
                      Row(
                        children: [
                          Text(
                            '₱${product.price.toStringAsFixed(0)}/${product.unit ?? 'kg'}',

                            style: const TextStyle(
                              color: Color(0xFF26352B),

                              fontWeight: FontWeight.w600,

                              fontSize: 12,
                            ),
                          ),

                          const SizedBox(width: 8),

                          Text(
                            'Qty: ${order.items.fold<int>(0, (sum, item) => sum + item.quantity)}',

                            style: TextStyle(color: softText, fontSize: 11),
                          ),
                        ],
                      ),

                      const SizedBox(height: 8),

                      // STATUS
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 5,
                        ),

                        decoration: BoxDecoration(
                          color: statusColor,

                          borderRadius: BorderRadius.circular(12),
                        ),

                        child: Text(
                          order.status.label,

                          style: const TextStyle(
                            fontSize: 10,

                            fontWeight: FontWeight.w700,

                            color: Color(0xFF26352B),
                          ),
                        ),
                      ),

                      const SizedBox(height: 8),

                      // ORDER TOTAL
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,

                        children: [
                          Text(
                            'Order Total:',

                            style: TextStyle(color: softText, fontSize: 12),
                          ),

                          Text(
                            '₱${order.total.toStringAsFixed(0)}',

                            style: const TextStyle(
                              color: Color(0xFF26352B),

                              fontWeight: FontWeight.w700,

                              fontSize: 12,
                            ),
                          ),
                        ],
                      ),

                      const SizedBox(height: 10),

                      // ACTION BUTTON
                      Align(
                        alignment: Alignment.centerRight,

                        child: TextButton(
                          onPressed: () {
                            // BUY AGAIN
                            if (order.status == OrderStatus.completed) {
                              for (final item in order.items) {
                                for (var i = 0; i < item.quantity; i++) {
                                  cartService.add(item.product);
                                }
                              }

                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text('Items added back to cart'),
                                ),
                              );

                              Navigator.push(
                                context,

                                MaterialPageRoute(
                                  builder: (_) => const CartScreen(),
                                ),
                              );

                              return;
                            }

                            // TRACK ORDER
                            Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) => TrackOrderScreen(order: order),
                              ),
                            );
                          },

                          style: TextButton.styleFrom(
                            side: const BorderSide(color: Color(0xFF26352B)),

                            foregroundColor: darkGreen,

                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),

                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 8,
                            ),
                          ),

                          child: Text(
                            actionText,
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  // STATUS COLORS
  Color _statusColor(OrderStatus status) {
    switch (status) {
      case OrderStatus.toPay:
        return const Color(0xFFFFE8C2);

      case OrderStatus.toShip:
        return const Color(0xFFFFF1B8);

      case OrderStatus.toReceive:
        return const Color(0xFFDDEEFF);

      case OrderStatus.completed:
        return const Color(0xFFDFF5E4);

      case OrderStatus.cancelled:
        return const Color(0xFFF9D7D7);
    }
  }
}
