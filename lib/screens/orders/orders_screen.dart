import 'package:flutter/material.dart';

import '../../models/order.dart';
import '../../services/cart_service.dart';
import '../../services/order_service.dart';
import '../../widgets/safe_network_image.dart';
import '../cart/cart_screen.dart';
import 'track_order_screen.dart';
import 'order_details_screen.dart';
import 'package:bagsak_ani/widgets/app_snackbar.dart';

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

  bool _loading = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  /// Loads the buyer's orders from the server, so statuses the seller changed
  /// (shipped, completed) and orders from other sessions always show.
  Future<void> _load() async {
    setState(() => _loading = true);
    await orderService.fetchOrders();
    if (mounted) setState(() => _loading = false);
  }

  /// True while an order screen is being opened, so a quick double tap on a
  /// card or its button pushes exactly one screen.
  bool _opening = false;

  Future<void> _open(Widget screen) async {
    if (_opening) return;
    _opening = true;
    await Navigator.push(context, MaterialPageRoute(builder: (_) => screen));
    _opening = false;
    // A cancellation or receipt made inside is already in the shared cache.
    if (mounted) setState(() {});
  }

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
            constraints: const BoxConstraints(maxWidth: 720),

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
                        tooltip: 'Back',
                        icon: const Icon(
                          Icons.arrow_back_rounded,
                          color: darkGreen,
                          size: 26,
                        ),
                      ),

                      const SizedBox(width: 2),

                      const Text(
                        'My Orders',
                        style: TextStyle(
                          color: darkGreen,
                          fontSize: 20,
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
                    height: 46,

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
                              horizontal: 16,
                              vertical: 8,
                            ),

                            decoration: BoxDecoration(
                              color: selected ? darkGreen : Colors.white,

                              borderRadius: BorderRadius.circular(20),

                              border: Border.all(
                                color: selected ? darkGreen : softBorder,
                              ),
                            ),

                            child: Center(
                              child: Text(
                                label,

                                style: TextStyle(
                                  color: selected ? Colors.white : const Color(0xFF26352B),

                                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,

                                  fontSize: 14,
                                ),
                              ),
                            ),
                          ),
                        );
                      },

                      separatorBuilder: (_, _) => const SizedBox(width: 8),
                    ),
                  ),
                ),

                // EMPTY ORDERS OR ORDERS LIST
                Expanded(
                  child: _loading && orders.isEmpty
                      ? const Center(child: CircularProgressIndicator(color: darkGreen))
                      : RefreshIndicator(
                          color: darkGreen,
                          onRefresh: _load,
                          child: orders.isEmpty
                              ? LayoutBuilder(
                                  // Scrollable so pull-to-refresh works when empty.
                                  builder: (context, constraints) => SingleChildScrollView(
                                    physics: const AlwaysScrollableScrollPhysics(),
                                    child: ConstrainedBox(
                                      constraints: BoxConstraints(minHeight: constraints.maxHeight),
                                      child: _buildEmptyOrders(
                                        context,
                                        darkGreen,
                                        softText,
                                        lightGreen,
                                      ),
                                    ),
                                  ),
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

            const SizedBox(height: 24),

            // START SHOPPING BUTTON
            SizedBox(
              width: 220,
              height: 52,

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
                  'Start shopping',

                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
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
          onTap: () => _open(OrderDetailsScreen(order: order)),

          borderRadius: BorderRadius.circular(16),

          child: Container(
            margin: const EdgeInsets.only(bottom: 12),

            padding: const EdgeInsets.all(12),

            decoration: BoxDecoration(
              color: Colors.white,

              borderRadius: BorderRadius.circular(16),

              border: Border.all(color: softBorder),


            ),

            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,

              children: [
                // PRODUCT IMAGE — a remote `image_url`, not a bundled asset.
                SafeNetworkImage(
                  source: product.image,
                  width: 76,
                  height: 76,
                  borderRadius: BorderRadius.circular(12),
                  placeholderIconSize: 32,
                ),

                const SizedBox(width: 12),

                // ORDER INFORMATION
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,

                    children: [
                      // PRODUCT NAME (+ how many more items)
                      Text(
                        order.items.length > 1
                            ? '${product.name} +${order.items.length - 1} more'
                            : product.name,

                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,

                        style: const TextStyle(
                          fontWeight: FontWeight.w700,

                          fontSize: 15,

                          color: Color(0xFF26352B),
                        ),
                      ),

                      // SELLER
                      if (product.seller.isNotEmpty)
                        Text(
                          product.seller,

                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,

                          style: const TextStyle(color: Color(0xFF5C665F), fontSize: 13),
                        ),

                      const SizedBox(height: 8),

                      // STATUS
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 5,
                        ),

                        decoration: BoxDecoration(
                          color: statusColor,

                          borderRadius: BorderRadius.circular(12),
                        ),

                        child: Text(
                          order.statusLabel,

                          style: const TextStyle(
                            fontSize: 13,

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
                          const Text(
                            'Total',

                            style: TextStyle(color: Color(0xFF5C665F), fontSize: 14),
                          ),

                          Flexible(
                            child: Text(
                              '₱${order.total.toStringAsFixed(0)}',

                              style: const TextStyle(
                                color: Color(0xFF26352B),

                                fontWeight: FontWeight.w800,

                                fontSize: 17,
                              ),
                            ),
                          ),
                        ],
                      ),

                      const SizedBox(height: 8),

                      // ACTION BUTTON
                      Align(
                        alignment: Alignment.centerRight,

                        child: OutlinedButton(
                          onPressed: () {
                            // BUY AGAIN
                            if (order.status == OrderStatus.completed) {
                              for (final item in order.items) {
                                for (var i = 0; i < item.quantity; i++) {
                                  cartService.add(item.product);
                                }
                              }

                              ScaffoldMessenger.of(context).showAppSnackBar(
                                const SnackBar(
                                  content: Text('Added to cart'),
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
                            _open(TrackOrderScreen(order: order));
                          },

                          style: OutlinedButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 16),
                          ),

                          child: Text(
                            actionText,
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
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
