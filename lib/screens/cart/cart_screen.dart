import 'package:bagsak_ani/widgets/farm_info_lines.dart';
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

import 'package:bagsak_ani/theme/app_tokens.dart';
import 'package:bagsak_ani/widgets/state_view.dart';
import 'package:bagsak_ani/widgets/app_snackbar.dart';
import 'package:bagsak_ani/utils/peso.dart';
import 'package:bagsak_ani/localization/l10n.dart';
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
                  padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.md, AppSpace.lg, AppSpace.md),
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
                        tooltip: l10n.back,
                      ),

                      Expanded(
                        child: Text(
                          l10n.cart2,
                          style: context.text.titleLarge!.copyWith(color: AppColors.primaryGreen),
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
                                padding: const EdgeInsets.all(AppSpace.lg),
                                child: Container(
                                  padding: const EdgeInsets.all(AppSpace.xl),
                                  decoration: BoxDecoration(
                                    color: AppColors.surface,
                                    borderRadius: BorderRadius.circular(AppRadius.lg),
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
                              padding: const EdgeInsets.all(AppSpace.lg),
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
        horizontal: AppSpace.lg,
        vertical: AppSpace.sm,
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
                l10n.selectAll(cart.count),
                style: context.text.titleSmall,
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
        padding: const EdgeInsets.symmetric(horizontal: AppSpace.lg, vertical: AppSpace.sm),
        itemCount: 3,
        semanticLabel: l10n.loadingCart,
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
                const SizedBox(height: 64),
                // A failed load is not an empty cart.
                if (cart.error != null)
                  StateView.offline(
                    title: l10n.couldNotLoadYourCart,
                    message: cart.error,
                    onAction: () => cart.fetchCart(),
                  )
                else
                StateView.empty(
                  title: l10n.yourCartIsEmpty,
                  message: l10n.productsYouAddWillShowUp,
                  icon: Icons.shopping_cart_outlined,
                ),
              ],
            )
          : ListView.builder(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.symmetric(horizontal: AppSpace.lg, vertical: AppSpace.sm),
              itemCount: cart.items.length,
              itemBuilder: (context, index) {
                final CartItem item = cart.items[index];
                final sellerId = item.product.sellerId;
                // Once per farm: the suki line above that farm's first item.
                final firstOfFarm = sellerId != null &&
                    sellerId > 0 &&
                    cart.items.indexWhere((i) => i.product.sellerId == sellerId) == index;
                return Entrance(
                  stagger: true,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (firstOfFarm)
                        SukiLine(
                          sellerId: sellerId,
                          padding: const EdgeInsets.only(top: AppSpace.sm, bottom: AppSpace.xs),
                        ),
                      CartItemCard(
                        item: item,
                        onRemove: () => _removeWithUndo(cart, item),
                      ),
                    ],
                  ),
                );
              },
            ),
    );
  }

  /// Removes a line at once and offers Undo, which puts the same product,
  /// option and quantity back.
  Future<void> _removeWithUndo(CartService cart, CartItem item) async {
    final messenger = ScaffoldMessenger.of(context);
    final removed = await cart.removeItem(item);
    if (!removed) return;
    messenger.showAppSnackBar(
      SnackBar(
        content: Text(l10n.removed(item.product.name)),
        action: SnackBarAction(
          label: l10n.undo,
          onPressed: () => cart.add(
            item.product,
            quantity: item.quantity,
            variant: item.variant,
          ),
        ),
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
                l10n.total,
                style: context.text.titleMedium,
              ),
            ),
            Flexible(
              child: Text(
                formatPeso(total),
                style: context.text.headlineSmall!.copyWith(
                  color: AppColors.primaryGreen,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ],
        ),
        Text(
          l10n.deliveryFeeIsAddedAtCheckout,
          style: context.text.bodySmall,
        ),
        const SizedBox(height: AppSpace.md),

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
              disabledBackgroundColor: AppColors.border,
              disabledForegroundColor: AppColors.secondaryText,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AppRadius.lg),
              ),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: AppSpace.lg),
              child: Text(
                cart.selectedCount == 0 ? l10n.selectItemsToCheckout : l10n.checkout,
                style: const TextStyle(
                  fontSize: AppTextSize.bodyLarge,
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
