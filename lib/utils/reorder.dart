import 'package:flutter/material.dart';

import '../localization/l10n.dart';
import '../models/order.dart';
import '../screens/cart/cart_screen.dart';
import '../services/cart_service.dart';
import '../theme/app_colors.dart';
import '../widgets/app_snackbar.dart';

bool _busy = false;

/// One-tap Reorder of a completed order: every line goes back into the cart
/// with the same option and quantity, the result is said honestly, and the
/// cart opens. Prices are the farm's current prices (the cart shows them).
Future<void> reorderToCart(BuildContext context, Order order) async {
  if (_busy) return;
  _busy = true;
  final messenger = ScaffoldMessenger.of(context);
  final navigator = Navigator.of(context);
  var added = 0;
  try {
    for (final item in order.items) {
      final ok = await cartService.add(item.product, quantity: item.quantity, variant: item.variant);
      if (ok) added++;
    }
  } finally {
    _busy = false;
  }
  if (added == 0) {
    messenger.showAppSnackBar(SnackBar(
      content: Text(cartService.error ?? l10n.couldNotAddTheseItemsTo),
      backgroundColor: AppColors.error,
    ));
    return;
  }
  messenger.showAppSnackBar(SnackBar(
    content: Text(added == order.items.length
        ? l10n.addedToCart
        : l10n.addedOfItemsSomeAreNo(added, order.items.length)),
    backgroundColor: added == order.items.length ? AppColors.primaryGreen : AppColors.warning,
  ));
  navigator.push(MaterialPageRoute(builder: (_) => const CartScreen()));
}
