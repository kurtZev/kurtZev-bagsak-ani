import 'package:flutter/material.dart';

import '../localization/l10n.dart';
import '../theme/app_colors.dart';
import '../theme/app_tokens.dart';

/// What protects the buyer on this order, and only what is true for it:
/// - paid online through BagsakAni (ONLINE): the money is held until the
///   buyer receives the goods (escrow);
/// - delivered through BagsakAni Delivery: photos at pickup and hand-over.
/// A cash pickup or meet-up order shows nothing.
class BuyerProtectionLine extends StatelessWidget {
  const BuyerProtectionLine({super.key, required this.paymentCode, required this.isDelivery, this.paid = false});

  /// Raw backend payment method, e.g. ONLINE or COD.
  final String paymentCode;
  final bool isDelivery;

  /// False at checkout and while the order waits for payment: the line then
  /// says what happens once she pays, never that her money is already held.
  final bool paid;

  static bool heldPayment(String paymentCode) => paymentCode.toUpperCase() == 'ONLINE';

  @override
  Widget build(BuildContext context) {
    final parts = [
      if (heldPayment(paymentCode)) paid ? l10n.protectionMoneyHeld : l10n.protectionMoneyHeldOncePaid,
      if (isDelivery) l10n.protectionPhotos,
    ];
    if (parts.isEmpty) return const SizedBox.shrink();
    return Container(
      key: const ValueKey('buyer-protection'),
      width: double.infinity,
      padding: const EdgeInsets.all(AppSpace.md),
      decoration: BoxDecoration(
        color: AppColors.primaryGreen.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(AppRadius.md),
      ),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(Icons.shield_outlined, size: 20, color: AppColors.primaryGreen),
        const SizedBox(width: AppSpace.sm),
        Expanded(
          child: Text(
            parts.join(' '),
            style: TextStyle(fontSize: AppTextSize.body, color: AppColors.primaryText),
          ),
        ),
      ]),
    );
  }
}
