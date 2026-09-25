import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../services/cart_service.dart';
import '../../widgets/cart_item_card.dart';
import '../../models/cart_item.dart';
import '../chekout/checkout_screen.dart';
import '../home/home_screen.dart';
import '../../widgets/responsive_layout.dart';
import '../../theme/app_colors.dart';
import '../../widgets/skeleton/skeleton_layouts.dart';
import '../../widgets/motion.dart';

class CartScreen extends StatefulWidget {
  const CartScreen({super.key});

  @override
  State<CartScreen> createState() => _CartScreenState();
}

class _CartScreenState extends State<CartScreen> {
  /// True until this screen's first cart fetch settles. Together with an empty
  /// cart it means "not known yet" rather than "empty", so the skeleton shows
  /// instead of a momentary "Your cart is empty".
  bool _awaitingFirstFetch = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      context.read<CartService>().fetchCart().whenComplete(() {
        if (mounted) setState(() => _awaitingFirstFetch = false);
      });
    });
  }

  /// Cold load only: items the shared cart already holds are shown straight
  /// away, and a pull-to-refresh keeps them on screen.
  bool _showSkeleton(CartService cart) =>
      (cart.isLoading || _awaitingFirstFetch) && cart.items.isEmpty;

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
      backgroundColor: AppColors.primaryBackground,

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
                        icon: Icon(
                          Icons.arrow_back_rounded,
                          color: AppColors.primaryGreen,
                          size: 26,
                        ),
                        tooltip: 'Back',
                      ),

                      Expanded(
                        child: Text(
                          'Cart',
                          style: TextStyle(
                            color: AppColors.primaryGreen,
                            fontSize: 20,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),

                Divider(height: 1, color: AppColors.border),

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
                                    color: AppColors.surface,
                                    borderRadius: BorderRadius.circular(16),
                                    border: Border.all(color: AppColors.border),
                                    boxShadow: [
                                      BoxShadow(
                                        color: AppColors.shadow.withValues(alpha: 0.04),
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
                              decoration: BoxDecoration(
                                color: AppColors.surface,
                                boxShadow: [
                                  BoxShadow(color: AppColors.shadow.withValues(alpha: 0.12), blurRadius: 6),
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
            activeColor: AppColors.primaryGreen,
          ),
          Flexible(
            child: GestureDetector(
              onTap: cart.items.isEmpty
                  ? null
                  : () => cart.selectAll(!cart.allSelected),
              child: Text(
                'Select all (${cart.count})',
                style: TextStyle(
                  color: AppColors.primaryText,
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCartItemsList(CartService cart) {
    if (_showSkeleton(cart)) {
      return SkeletonList(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        itemCount: 3,
        semanticLabel: 'Loading cart',
        itemBuilder: (_, _) => const SkeletonCartItem(),
      );
    }

    return RefreshIndicator(
      onRefresh: () => cart.fetchCart(),
      color: AppColors.primaryGreen,
      child: cart.items.isEmpty
          ? ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              children: [
                SizedBox(height: 100),
                Center(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        Icons.shopping_cart_outlined,
                        size: 72,
                        color: AppColors.secondaryText,
                      ),
                      SizedBox(height: 12),
                      Text(
                        'Your cart is empty',
                        style: TextStyle(
                          color: AppColors.primaryText,
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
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
                return Entrance(
                  stagger: true,
                  child: CartItemCard(
                    item: item,
                    onRemove: () => cart.removeItem(item),
                  ),
                );
              },
            ),
    );
  }

  Widget _buildCheckoutSummary(CartService cart, double total) {
    if (_showSkeleton(cart)) return const SkeletonOrderSummary(framed: false);

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // TOTAL — goods only; any delivery fee is added at checkout.
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Flexible(
              child: Text(
                'Total',
                style: TextStyle(
                  color: AppColors.primaryText,
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            Flexible(
              child: Text(
                '₱${total.toStringAsFixed(2)}',
                style: TextStyle(
                  color: AppColors.primaryGreen,
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ],
        ),
        Text(
          'Delivery fee is added at checkout',
          style: TextStyle(color: AppColors.secondaryText, fontSize: 13),
        ),
        const SizedBox(height: 12),

        // CHECKOUT BUTTON
        SizedBox(
          width: double.infinity,
          child: PressScale(child: ElevatedButton(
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
              backgroundColor: AppColors.primaryGreen,
              disabledBackgroundColor: AppColors.border,
              foregroundColor: AppColors.onPrimary,
              disabledForegroundColor: AppColors.secondaryText,
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 14),
              child: Text(
                cart.selectedCount == 0 ? 'Select items to checkout' : 'Checkout',
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          )),
        ),
      ],
    );
  }
}
