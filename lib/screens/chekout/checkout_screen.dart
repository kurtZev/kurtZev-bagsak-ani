import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../services/cart_service.dart';
import '../../services/address_service.dart';
import '../../services/order_service.dart';

import '../../models/order.dart';
import '../../models/cart_item.dart';

import 'select_address_screen.dart';
import '../orders/order_confirmation_screen.dart';

class CheckoutScreen extends StatefulWidget {
  const CheckoutScreen({super.key});

  @override
  State<CheckoutScreen> createState() => _CheckoutScreenState();
}

class _CheckoutScreenState extends State<CheckoutScreen> {
  // COLORS
  static const Color darkGreen = Color(0xFF175B2A);
  static const Color lightGreen = Color(0xFFEAF4EB);
  static const Color background = Color(0xFFF8FAF8);
  static const Color textDark = Color(0xFF26352B);
  static const Color softText = Color(0xFF6B756E);
  static const Color softBorder = Color(0xFFD9E5DC);

  // CHECKOUT STATE
  String payment = 'cod';

  static const double shipping = 45.0;

  bool _isPlacingOrder = false;

  // BUILD
  @override
  Widget build(BuildContext context) {
    final cart = Provider.of<CartService>(context);
    final addresses = addressService;

    final selectedItems = cart.selectedItems;
    final subtotal = cart.selectedSubtotal;
    final total = subtotal + shipping;

    return Scaffold(
      backgroundColor: background,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 390),
            child: Column(
              children: [
                // HEADER
                _buildHeader(context),

                // CONTENT
                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
                    child: Column(
                      children: [
                        // Delivery address
                        _buildAddressCard(context, addresses),

                        const SizedBox(height: 12),

                        // Order summary
                        _buildOrderSummary(selectedItems, subtotal),

                        const SizedBox(height: 12),

                        // Payment
                        _buildPaymentCard(),

                        const SizedBox(height: 12),

                        // Payment total
                        _buildPaymentSummary(subtotal: subtotal, total: total),

                        const SizedBox(height: 16),

                        // Place order button
                        _buildPlaceOrderButton(context, cart, addresses),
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

  // HEADER
  Widget _buildHeader(BuildContext context) {
    return Container(
      width: double.infinity,
      height: 62,
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(bottom: BorderSide(color: softBorder, width: 1)),
      ),
      child: Row(
        children: [
          IconButton(
            onPressed: _isPlacingOrder
                ? null
                : () {
                    Navigator.maybePop(context);
                  },
            splashRadius: 22,
            icon: const Icon(
              Icons.arrow_back_ios_new_rounded,
              color: darkGreen,
              size: 20,
            ),
          ),

          const SizedBox(width: 2),

          const Text(
            'Checkout',
            style: TextStyle(
              color: darkGreen,
              fontSize: 20,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }

  // ADDRESS CARD
  Widget _buildAddressCard(BuildContext context, dynamic addresses) {
    final selected = addresses.selected;

    return Card(
      elevation: 0,
      color: Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: softBorder),
      ),
      child: Padding(
        padding: const EdgeInsets.all(13),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: const BoxDecoration(
                color: lightGreen,
                shape: BoxShape.circle,
              ),
              child: const Icon(
                Icons.location_on_rounded,
                color: darkGreen,
                size: 21,
              ),
            ),

            const SizedBox(width: 10),

            Expanded(
              child: selected == null
                  ? const Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Delivery Address',
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            color: textDark,
                            fontSize: 14,
                          ),
                        ),
                        SizedBox(height: 6),
                        Text(
                          'No delivery address selected.',
                          style: TextStyle(fontSize: 12, color: softText),
                        ),
                      ],
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Delivery Address',
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            color: textDark,
                            fontSize: 14,
                          ),
                        ),

                        const SizedBox(height: 6),

                        Text(
                          selected.fullName,
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: textDark,
                          ),
                        ),

                        const SizedBox(height: 3),

                        Text(
                          '${selected.street}, '
                          '${selected.barangay}, '
                          '${selected.city}, '
                          '${selected.region}, '
                          '${selected.postalCode}',
                          style: const TextStyle(
                            fontSize: 12,
                            color: softText,
                            height: 1.35,
                          ),
                        ),
                      ],
                    ),
            ),

            const SizedBox(width: 4),

            TextButton(
              onPressed: _isPlacingOrder
                  ? null
                  : () async {
                      await Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => const SelectAddressScreen(),
                        ),
                      );

                      // Rebuild after returning from address selection.
                      if (mounted) {
                        setState(() {});
                      }
                    },
              style: TextButton.styleFrom(
                foregroundColor: darkGreen,
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
              ),
              child: const Text(
                'Change',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ORDER SUMMARY
  Widget _buildOrderSummary(List<CartItem> items, double subtotal) {
    return Card(
      elevation: 0,
      color: Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: softBorder),
      ),
      child: Padding(
        padding: const EdgeInsets.all(13),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Order Summary',
              style: TextStyle(
                fontWeight: FontWeight.w700,
                color: textDark,
                fontSize: 15,
              ),
            ),

            const SizedBox(height: 10),

            if (items.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: Center(
                  child: Text(
                    'No items selected.',
                    style: TextStyle(color: softText, fontSize: 13),
                  ),
                ),
              )
            else
              ...items.map((item) => _buildOrderItem(item)),

            const SizedBox(height: 4),

            const Divider(color: softBorder),

            const SizedBox(height: 4),

            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text(
                  'Merchandise Subtotal',
                  style: TextStyle(color: softText, fontSize: 13),
                ),
                Text(
                  '₱${subtotal.toStringAsFixed(2)}',
                  style: const TextStyle(
                    color: textDark,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  // INDIVIDUAL ORDER ITEM
  Widget _buildOrderItem(CartItem item) {
    final product = item.product;

    final unit = product.unit ?? 'kg';

    final itemTotal = product.price * item.quantity;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(
        children: [
          // Product image
          ClipRRect(
            borderRadius: BorderRadius.circular(9),
            child: SizedBox(
              width: 48,
              height: 48,
              child: product.image != null
                  ? Image.asset(
                      product.image!,
                      fit: BoxFit.cover,
                      errorBuilder: (context, error, stackTrace) {
                        return _imagePlaceholder();
                      },
                    )
                  : _imagePlaceholder(),
            ),
          ),

          const SizedBox(width: 10),

          // Product information
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  product.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: textDark,
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),

                const SizedBox(height: 3),

                Text(
                  'Qty: ${item.quantity} $unit',
                  style: const TextStyle(color: softText, fontSize: 11.5),
                ),
              ],
            ),
          ),

          const SizedBox(width: 8),

          Text(
            '₱${itemTotal.toStringAsFixed(2)}',
            style: const TextStyle(
              color: textDark,
              fontSize: 13,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }

  Widget _imagePlaceholder() {
    return Container(
      color: lightGreen,
      alignment: Alignment.center,
      child: const Icon(Icons.eco_outlined, color: darkGreen, size: 23),
    );
  }

  // PAYMENT METHOD
  Widget _buildPaymentCard() {
    return Card(
      elevation: 0,
      color: Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: softBorder),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(13, 13, 13, 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Payment Method',
              style: TextStyle(
                fontWeight: FontWeight.w700,
                color: textDark,
                fontSize: 15,
              ),
            ),

            const SizedBox(height: 5),

            // COD
            RadioListTile<String>(
              value: 'cod',
              groupValue: payment,
              contentPadding: EdgeInsets.zero,
              activeColor: darkGreen,
              dense: true,
              onChanged: _isPlacingOrder
                  ? null
                  : (value) {
                      if (value == null) return;

                      setState(() {
                        payment = value;
                      });
                    },
              title: const Text(
                'Cash on Delivery',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
              ),
              subtitle: const Text(
                'Pay when your order arrives',
                style: TextStyle(fontSize: 11, color: softText),
              ),
            ),

            // GCash
            RadioListTile<String>(
              value: 'gcash',
              groupValue: payment,
              contentPadding: EdgeInsets.zero,
              activeColor: darkGreen,
              dense: true,
              onChanged: _isPlacingOrder
                  ? null
                  : (value) {
                      if (value == null) return;

                      setState(() {
                        payment = value;
                      });
                    },
              title: const Text(
                'GCash',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
              ),
              subtitle: const Text(
                'Pay using your GCash account',
                style: TextStyle(fontSize: 11, color: softText),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // PAYMENT SUMMARY
  Widget _buildPaymentSummary({
    required double subtotal,
    required double total,
  }) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: softBorder),
      ),
      child: Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text(
                'Merchandise Subtotal',
                style: TextStyle(color: softText, fontSize: 13),
              ),
              Text(
                '₱${subtotal.toStringAsFixed(2)}',
                style: const TextStyle(color: textDark, fontSize: 13),
              ),
            ],
          ),

          const SizedBox(height: 7),

          const Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Shipping Fee',
                style: TextStyle(color: softText, fontSize: 13),
              ),
              Text('₱45.00', style: TextStyle(color: textDark, fontSize: 13)),
            ],
          ),

          const Padding(
            padding: EdgeInsets.symmetric(vertical: 8),
            child: Divider(color: softBorder),
          ),

          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text(
                'Total Payment',
                style: TextStyle(
                  color: textDark,
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                ),
              ),
              Text(
                '₱${total.toStringAsFixed(2)}',
                style: const TextStyle(
                  color: darkGreen,
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // PLACE ORDER BUTTON
  Widget _buildPlaceOrderButton(
    BuildContext context,
    CartService cart,
    dynamic addresses,
  ) {
    return SizedBox(
      width: double.infinity,
      height: 52,
      child: ElevatedButton(
        onPressed: _isPlacingOrder
            ? null
            : () => _placeOrder(context, cart, addresses),
        style: ElevatedButton.styleFrom(
          backgroundColor: darkGreen,
          disabledBackgroundColor: darkGreen.withValues(alpha: 0.55),
          foregroundColor: Colors.white,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(15),
          ),
        ),
        child: _isPlacingOrder
            ? const SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(
                  strokeWidth: 2.5,
                  color: Colors.white,
                ),
              )
            : const Text(
                'Place Order',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
              ),
      ),
    );
  }

  // PLACE ORDER
  Future<void> _placeOrder(
    BuildContext context,
    CartService cart,
    dynamic addresses,
  ) async {
    // Prevent duplicate orders
    if (_isPlacingOrder) {
      return;
    }

    // Validate cart
    if (cart.selectedItems.isEmpty) {
      _showMessage('No items selected.');
      return;
    }

    // Validate address
    if (addresses.selected == null) {
      _showMessage('Please select a delivery address.');
      return;
    }

    // Start loading
    setState(() {
      _isPlacingOrder = true;
    });

    try {
      // Generate order ID

      final now = DateTime.now();

      final datePart =
          '${now.year}'
          '${now.month.toString().padLeft(2, '0')}'
          '${now.day.toString().padLeft(2, '0')}';

      final uniquePart = now.millisecondsSinceEpoch.toString().substring(7);

      final orderId = '#BSA-$datePart-$uniquePart';

      final orderItems = cart.selectedItems
          .map(
            (item) => CartItem(product: item.product, quantity: item.quantity),
          )
          .toList();

      // Create Order

      final order = Order(
        id: orderId,

        items: orderItems,

        address: addresses.selected!,

        paymentMethod: payment == 'cod' ? 'Cash on Delivery' : 'GCash',

        subtotal: cart.selectedSubtotal,

        shipping: shipping,

        total: cart.selectedSubtotal + shipping,

        // New order starts as "To Ship".
        status: OrderStatus.toShip,
      );

      orderService.addOrder(order);

      // Clear selected cart items
      cart.clearSelected();

      if (!mounted) return;

      // Estimated delivery
      //
      // You can later replace this with the actual delivery estimate
      // returned by Firebase/backend.

      final estimatedDelivery = DateTime.now().add(const Duration(days: 2));

      Navigator.of(context).pushReplacement(
        MaterialPageRoute(
          builder: (_) => OrderConfirmationScreen(
            order: order,
            estimatedDelivery: estimatedDelivery,
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;

      setState(() {
        _isPlacingOrder = false;
      });

      _showMessage('Unable to place order: $e');
    }
  }

  // MESSAGE
  void _showMessage(String message) {
    if (!mounted) return;

    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
      );
  }
}
