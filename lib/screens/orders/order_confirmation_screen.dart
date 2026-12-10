import 'package:flutter/material.dart';

import '../../models/order.dart';
import '../../models/cart_item.dart';
import '../../models/product.dart';
import '../chat/chat_with_seller_screen.dart';
import '../../widgets/safe_network_image.dart';
import 'track_order_screen.dart';
import '../home/home_screen.dart';
import '../../theme/app_colors.dart';
import '../../widgets/motion.dart';
import '../../widgets/price_change_dialog.dart';
import '../../widgets/order_delivery_card.dart';

import 'package:bagsak_ani/theme/app_tokens.dart';
import 'package:bagsak_ani/utils/peso.dart';
import 'package:bagsak_ani/localization/l10n.dart';
class OrderConfirmationScreen extends StatelessWidget {
  const OrderConfirmationScreen({
    super.key,
    required this.order,
    this.priceSavings = const [],
  });

  final Order order;
  final List<PriceChangeLine> priceSavings;


  @override
  Widget build(BuildContext context) {
    // Back from a placed order goes Home, not back into checkout or the
    // product page where the same order could be placed again by mistake.
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        Navigator.of(context).pushAndRemoveUntil(
          MaterialPageRoute(builder: (_) => const HomeScreen()),
          (route) => false,
        );
      },
      child: _buildScaffold(context),
    );
  }

  Widget _buildScaffold(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.primaryBackground,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.xxl, AppSpace.lg, AppSpace.xxl),
              children: [
                _buildSuccessIcon(),

                const SizedBox(height: AppSpace.xl),

                Text(
                  l10n.orderPlaced,
                  textAlign: TextAlign.center,
                  style: context.text.displaySmall!.copyWith(
                    color: AppColors.primaryGreen,
                    fontWeight: FontWeight.w800,
                  ),
                ),

                const SizedBox(height: AppSpace.sm),

                Text(
                  l10n.order(order.orderNumber),
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: AppColors.secondaryText,
                    fontSize: AppTextSize.body,
                    fontWeight: FontWeight.w600,
                  ),
                ),

                // Confirm first: waiting for the delivery, then Pay now.
                if (order.isDelivery) ...[
                  const SizedBox(height: AppSpace.md),
                  OrderDeliveryCard(orderId: order.id),
                ],

                const SizedBox(height: AppSpace.sm),

                const SizedBox(height: AppSpace.lg),

                if (priceSavings.isNotEmpty) ...[
                  PriceSavingsBanner(lines: priceSavings),
                  const SizedBox(height: AppSpace.lg),
                ],

                // What happens next, in the order it will happen, for how
                // this order is handed over. The one thing a buyer needs
                // after paying nothing yet and waiting on a farmer.
                Entrance(
                  delay: const Duration(milliseconds: 80),
                  child: _buildNextSteps(context),
                ),

                const SizedBox(height: AppSpace.lg),

                Entrance(
                  delay: const Duration(milliseconds: 150),
                  child: _buildOrderSummary(context),
                ),

                const SizedBox(height: AppSpace.xl),

                Entrance(
                  delay: const Duration(milliseconds: 230),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _buildTrackButton(context),

                      const SizedBox(height: AppSpace.md),

                      _buildHomeButton(context),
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

  // SUCCESS ICON — a one-time celebration: it's fully visible within the
  // first ~150ms, and only the scale carries the slight overshoot as it
  // settles.
  static const Curve _successFade = Interval(0, 0.36, curve: Curves.easeOut);

  Widget _buildNextSteps(BuildContext context) {
    final total = formatPeso(order.total);
    final method = order.paymentMethod.trim();
    // Decide on the code, not the label: "Pay to account (GCash)" contains
    // "cash" and used to tell an online payer to have cash ready.
    final code = order.paymentMethodCode.trim().toUpperCase();
    final pay = code == 'ONLINE'
        ? l10n.payOnlineWhenAccepted(total)
        : code == 'COD' || (code.isEmpty && method.toLowerCase().contains('cash on'))
            ? l10n.haveReadyInCashWhenYou(total)
            : method.isEmpty
                ? l10n.payWhenYouGetYourOrder(total)
                : l10n.payWhenYouGetYourOrder2(total, method);
    final meetup = order.meetupDetails.trim();

    final steps = <String>[
      l10n.theSellerAcceptsYourOrderAnd,
      if (order.isMeetUp)
        meetup.isEmpty
            ? l10n.agreeOnWhereAndWhenTo
            : l10n.meetAt(meetup),
      if (order.isPickup) l10n.pickItUpAtTheSeller,
      if (order.isDelivery) l10n.theSellerBringsItToYour,
      pay,
    ];

    final seller = _singleSeller();

    return Container(
      padding: const EdgeInsets.all(AppSpace.lg),
      decoration: BoxDecoration(
        color: AppColors.elevatedSurface,
        borderRadius: BorderRadius.circular(AppRadius.lg),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(l10n.whatHappensNext, style: context.text.titleMedium),
          const SizedBox(height: AppSpace.md),
          for (var i = 0; i < steps.length; i++) ...[
            if (i > 0) const SizedBox(height: AppSpace.md),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 28,
                  height: 28,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: AppColors.primaryGreen,
                    shape: BoxShape.circle,
                  ),
                  child: Text(
                    '${i + 1}',
                    style: context.text.labelMedium!.copyWith(color: AppColors.onPrimary),
                  ),
                ),
                const SizedBox(width: AppSpace.md),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(top: AppSpace.xxs),
                    child: Text(steps[i], style: context.text.bodyMedium),
                  ),
                ),
              ],
            ),
          ],
          if (order.isMeetUp && seller != null) ...[
            const SizedBox(height: AppSpace.lg),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => ChatWithSellerScreen(
                      sellerId: seller.sellerId,
                      sellerName: seller.sellerName.isNotEmpty ? seller.sellerName : l10n.seller,
                      shopName: seller.sellerName,
                      sellerImage: seller.sellerImage.isNotEmpty ? seller.sellerImage : null,
                    ),
                  ),
                ),
                icon: const Icon(Icons.chat_bubble_outline_rounded),
                label: Text(l10n.messageTheSeller),
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// The one seller this order is from, or null if it mixes sellers or the
  /// seller is not known (then no chat button is offered rather than one
  /// that opens the wrong conversation).
  Product? _singleSeller() {
    final ids = order.items.map((i) => i.product.sellerId).toSet();
    if (ids.length != 1 || ids.first == null) return null;
    return order.items.first.product;
  }

  Widget _buildSuccessIcon() {
    return Center(
      child: Builder(
        builder: (context) => TweenAnimationBuilder<double>(
          tween: Tween(begin: 0, end: 1),
          duration: AppMotion.reduced(context)
              ? Duration.zero
              : const Duration(milliseconds: 420),
          curve: Curves.linear,
          builder: (context, t, child) => Opacity(
            opacity: _successFade.transform(t),
            child: Transform.scale(
              scale: 0.8 + 0.2 * Curves.easeOutBack.transform(t),
              child: child,
            ),
          ),
          child: Container(
            width: 88,
            height: 88,
            decoration: BoxDecoration(
              color: AppColors.elevatedSurface,
              shape: BoxShape.circle,
            ),
            child: Icon(Icons.check_rounded, color: AppColors.primaryGreen, size: 48),
          ),
        ),
      ),
    );
  }

  // ORDER SUMMARY
  Widget _buildOrderSummary(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(AppSpace.lg),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadius.xl),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            l10n.items2,
            style: context.text.titleMedium,
          ),

          SizedBox(height: AppSpace.md),

          ...order.items.map(
            (item) => Padding(
              padding: const EdgeInsets.only(bottom: AppSpace.lg),
              child: _buildItem(context, item),
            ),
          ),

          Divider(color: AppColors.border),

          SizedBox(height: AppSpace.md),

          if (order.shipping > 0) ...[
            _summaryRow(context, l10n.checkoutGoods, formatPeso(order.subtotal)),

            SizedBox(height: AppSpace.sm),

            // One delivery line: the trip's price as BagsakAni Delivery computed it.
            _summaryRow(
              context,
              l10n.checkoutDeliveryLine,
              formatPeso(order.shipping),
            ),

            SizedBox(height: AppSpace.xs),

            Text(
              l10n.receiptDeliveryCollectedOnBehalf,
              style: context.text.bodySmall?.copyWith(
                color: AppColors.secondaryText,
                fontStyle: FontStyle.italic,
              ),
            ),

            SizedBox(height: AppSpace.md),
          ],

          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Flexible(
                child: Text(
                  l10n.total,
                  style: context.text.titleLarge,
                ),
              ),
              SizedBox(width: AppSpace.md),
              Flexible(
                child: Text(
                  formatPeso(order.total),
                  textAlign: TextAlign.end,
                  style: context.text.headlineSmall!.copyWith(
                    color: AppColors.primaryGreen,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildItem(BuildContext context, CartItem item) {
    final product = item.product;

    return Row(
      children: [
        // A remote `image_url`, not a bundled asset.
        SafeNetworkImage(
          source: product.image,
          width: 52,
          height: 52,
          borderRadius: BorderRadius.circular(AppRadius.md),
          placeholderIconSize: 24,
        ),

        SizedBox(width: AppSpace.md),

        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                product.name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: AppColors.primaryText,
                  fontSize: AppTextSize.body,
                  fontWeight: FontWeight.w700,
                ),
              ),

              Text(
                formatAmount(item.quantity, product.unit),
                style: TextStyle(color: AppColors.secondaryText, fontSize: AppTextSize.body),
              ),

              Text(
                formatPeso((product.price * item.quantity)),
                style: TextStyle(
                  color: AppColors.primaryText,
                  fontSize: AppTextSize.body,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _summaryRow(BuildContext context, String title, String value) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Flexible(
          child: Text(title, style: TextStyle(color: AppColors.secondaryText, fontSize: AppTextSize.body)),
        ),
        SizedBox(width: AppSpace.md),
        Flexible(
          child: Text(
            value,
            textAlign: TextAlign.end,
            style: context.text.titleSmall,
          ),
        ),
      ],
    );
  }

  // TRACK ORDER
  Widget _buildTrackButton(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      child: PressScale(child: ElevatedButton(
        onPressed: () {
          Navigator.of(context).pushReplacement(
            MaterialPageRoute(builder: (_) => TrackOrderScreen(order: order)),
          );
        },
        style: ElevatedButton.styleFrom(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadius.lg),
          ),
        ),
        child: Text(
          l10n.trackOrder,
          style: TextStyle(fontSize: AppTextSize.bodyLarge, fontWeight: FontWeight.w700),
        ),
      )),
    );
  }

  // HOME
  Widget _buildHomeButton(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      child: PressScale(child: OutlinedButton(
        onPressed: () {
          Navigator.of(context).pushAndRemoveUntil(
            MaterialPageRoute(builder: (_) => const HomeScreen()),
            (route) => false,
          );
        },
        style: OutlinedButton.styleFrom(
          side: BorderSide(color: AppColors.primaryGreen, width: 1.3),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadius.lg),
          ),
        ),
        child: Text(
          l10n.backToHome,
          style: TextStyle(fontSize: AppTextSize.bodyLarge, fontWeight: FontWeight.w700),
        ),
      )),
    );
  }
}
