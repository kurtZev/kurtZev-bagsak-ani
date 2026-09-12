import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../services/cart_service.dart';
import '../../widgets/cart_item_card.dart';
import '../../models/cart_item.dart';
import '../chekout/checkout_screen.dart';
import '../home/home_screen.dart';
import '../../widgets/responsive_layout.dart';

class CartScreen extends StatefulWidget {
  const CartScreen({super.key});

  @override
  State<CartScreen> createState() => _CartScreenState();
}

class _CartScreenState extends State<CartScreen> {
  static const Color darkGreen = Color(0xFF175B2A);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      context.read<CartService>().fetchCart();
    });
  }

  // BACK BUTTON

  void _goBack() {
    if (Navigator.canPop(context)) {
      Navigator.pop(context);
    } else {
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(builder: (_) => const HomeScreen()),
      );
    }
  }

  // BUILD

  @override
  Widget build(BuildContext context) {
    final cart = Provider.of<CartService>(context);

    // Any delivery fee depends on the transaction method the buyer picks at
    // checkout (meet up and pickup are free), so the cart shows goods only.
    final double total = cart.selectedSubtotal;

    return Scaffold(
      backgroundColor: const Color(0xFFF7F9F7),

      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1100),
            child: Column(
              children: [
                // HEADER
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
                  child: Row(
                    children: [
                      // BACK BUTTON
                      IconButton(
                        onPressed: _goBack,
                        icon: const Icon(
                          Icons.arrow_back_ios_new_rounded,
                          color: darkGreen,
                          size: 20,
                        ),
                        splashRadius: 20,
                        tooltip: 'Back',
                      ),

                      const Expanded(
                        child: Text(
                          'My Cart',
                          style: TextStyle(
                            color: darkGreen,
                            fontSize: 20,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),

                const Divider(height: 1, color: Color(0xFFE1E8E2)),

                // CONTENT
                Expanded(
                  child: Responsive.isDesktop(context)
                      ? Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            // LEFT: Items List
                            Expanded(
                              flex: 6,
                              child: Column(
                                children: [
                                  _buildSelectAllBar(cart),
                                  Expanded(child: _buildCartItemsList(cart)),
                                ],
                              ),
                            ),

                            // RIGHT: Order Summary Card
                            Expanded(
                              flex: 4,
                              child: Padding(
                                padding: const EdgeInsets.all(16),
                                child: Container(
                                  padding: const EdgeInsets.all(20),
                                  decoration: BoxDecoration(
                                    color: Colors.white,
                                    borderRadius: BorderRadius.circular(16),
                                    border: Border.all(color: const Color(0xFFE1E8E2)),
                                    boxShadow: const [
                                      BoxShadow(
                                        color: Color(0x0A000000),
                                        blurRadius: 10,
                                        offset: Offset(0, 4),
                                      ),
                                    ],
                                  ),
                                  child: _buildCheckoutSummary(cart, total),
                                ),
                              ),
                            ),
                          ],
                        )
                      : Column(
                          children: [
                            _buildSelectAllBar(cart),
                            Expanded(child: _buildCartItemsList(cart)),
                            Container(
                              width: double.infinity,
                              padding: const EdgeInsets.all(16),
                              decoration: const BoxDecoration(
                                color: Colors.white,
                                boxShadow: [
                                  BoxShadow(color: Colors.black12, blurRadius: 6),
                                ],
                              ),
                              child: _buildCheckoutSummary(cart, total),
                            ),
                          ],
                        ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSelectAllBar(CartService cart) {
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: 16,
        vertical: 6,
      ),
      child: Row(
        children: [
          Checkbox(
            value: cart.items.isNotEmpty && cart.allSelected,
            onChanged: cart.items.isEmpty
                ? null
                : (value) {
                    cart.selectAll(value ?? false);
                  },
            activeColor: darkGreen,
          ),
          Flexible(
            child: Text(
              'Select All (${cart.count} items)',
              style: const TextStyle(
                color: Color(0xFF26352B),
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCartItemsList(CartService cart) {
    return RefreshIndicator(
      onRefresh: () => cart.fetchCart(),
      color: darkGreen,
      child: cart.items.isEmpty
          ? ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              children: const [
                SizedBox(height: 100),
                Center(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        Icons.shopping_cart_outlined,
                        size: 65,
                        color: Color(0xFFB8C7BA),
                      ),
                      SizedBox(height: 12),
                      Text(
                        'Your cart is empty',
                        style: TextStyle(
                          color: Color(0xFF26352B),
                          fontSize: 17,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      SizedBox(height: 5),
                      Padding(
                        padding: EdgeInsets.symmetric(horizontal: 20),
                        child: Text(
                          'Add products to your cart to see them here.',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: Color(0xFF7A857C),
                            fontSize: 13,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            )
          : ListView.builder(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              itemCount: cart.items.length,
              itemBuilder: (context, index) {
                final CartItem item = cart.items[index];
                return Column(
                  children: [
                    CartItemCard(item: item),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        TextButton(
                          onPressed: () => cart.removeItem(item),
                          child: const Text(
                            'Remove',
                            style: TextStyle(
                              color: Color(0xFF2E7D4F),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                      ],
                    ),
                  ],
                );
              },
            ),
    );
  }

  Widget _buildCheckoutSummary(CartService cart, double total) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Order Summary',
          style: TextStyle(
            color: Color(0xFF26352B),
            fontSize: 16,
            fontWeight: FontWeight.bold,
          ),
        ),
        const SizedBox(height: 12),
        // SUBTOTAL
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Flexible(
              child: const Text(
                'Subtotal',
                style: TextStyle(color: Color(0xFF667067)),
              ),
            ),
            Flexible(
              child: Text(
                '₱${cart.selectedSubtotal.toStringAsFixed(2)}',
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),

        // DELIVERY FEE NOTE
        const Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Flexible(
              child: Text(
                'Delivery Fee',
                style: TextStyle(color: Color(0xFF667067)),
              ),
            ),
            Flexible(
              child: Text(
                'At checkout',
                style: TextStyle(
                  color: Color(0xFF667067),
                  fontSize: 12.5,
                ),
              ),
            ),
          ],
        ),
        const Divider(height: 20),

        // TOTAL
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Flexible(
              child: const Text(
                'Total',
                style: TextStyle(
                  color: darkGreen,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            Flexible(
              child: Text(
                '₱${total.toStringAsFixed(2)}',
                style: const TextStyle(
                  color: darkGreen,
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),

        // CHECKOUT BUTTON
        SizedBox(
          width: double.infinity,
          child: ElevatedButton(
            onPressed: cart.selectedCount == 0
                ? null
                : () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => ChangeNotifierProvider.value(
                          value: cart,
                          child: const CheckoutScreen(),
                        ),
                      ),
                    );
                  },
            style: ElevatedButton.styleFrom(
              backgroundColor: darkGreen,
              disabledBackgroundColor: Colors.grey.shade300,
              foregroundColor: Colors.white,
              disabledForegroundColor: Colors.grey.shade600,
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ),
            child: const Padding(
              padding: EdgeInsets.symmetric(vertical: 14),
              child: Text(
                'Checkout',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
