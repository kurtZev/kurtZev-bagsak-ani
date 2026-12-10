import '../../widgets/no_break_text.dart';
import '../../widgets/freshness_fact_chip.dart';
import '../../repositories/women_repository.dart';
import '../../repositories/delivery_repository.dart';
import '../../widgets/order_delivery_card.dart' show deliveredByText;
import 'package:flutter/material.dart';
import 'package:bagsak_ani/widgets/buyer_protection_line.dart';
import 'package:provider/provider.dart';

import '../../services/api_service.dart';
import '../../services/cart_service.dart';
import '../../services/address_service.dart';
import '../../services/order_service.dart';

import '../../models/cart_item.dart';
import '../../models/geo_point.dart';

import 'select_address_screen.dart';
import '../location/location_picker_screen.dart';
import '../chat/chat_with_seller_screen.dart';
import '../orders/order_confirmation_screen.dart';
import '../../widgets/responsive_layout.dart';
import 'package:bagsak_ani/widgets/app_snackbar.dart';
import '../../theme/app_colors.dart';
import '../../widgets/skeleton/skeleton.dart';
import '../../widgets/motion.dart';
import '../../widgets/price_change_dialog.dart';
import '../../widgets/priced_by_weight_notice.dart';
import '../../repositories/payment_repository.dart';
import '../payments/pay_to_account_screen.dart';

import 'package:bagsak_ani/theme/app_tokens.dart';
import 'package:bagsak_ani/utils/peso.dart';
import 'package:bagsak_ani/localization/l10n.dart';
class CheckoutScreen extends StatefulWidget {
  /// Items to check out directly (Buy Now). When null the screen uses the
  /// buyer's currently selected cart items.
  final List<CartItem>? directItems;

  /// For tests: replaces the delivery price lookup and pre-pins the place.
  final DeliveryRepository? deliveryRepository;
  final ResolvedLocation? initialDeliveryLocation;

  const CheckoutScreen({super.key, this.directItems, this.deliveryRepository, this.initialDeliveryLocation});

  @override
  State<CheckoutScreen> createState() => _CheckoutScreenState();
}

class _CheckoutScreenState extends State<CheckoutScreen> {
  // CHECKOUT STATE
  /// Cash, or pay to account when the server offers it.
  String payment = PaymentMethod.cod;

  /// Where pay-to-account money goes (null: only cash is offered).
  Map<String, dynamic>? _payTo;

  /// "I checked my order" - fresh goods are picked for the buyer.
  bool _reviewed = false;

  /// SmartPath Women member discount (0 when not an active member). The
  /// server takes it off each farm's order; this only shows it before paying.
  double _memberPct = 0;

  @override
  void initState() {
    super.initState();
    _deliveryLocation = widget.initialDeliveryLocation;
    paymentRepository.methods().then((m) {
      if (!mounted || m == null || m['online_available'] != true || m['pay_to'] is! Map) return;
      setState(() => _payTo = Map<String, dynamic>.from(m['pay_to'] as Map));
    });
    womenRepository.discountPercent().then((p) {
      if (mounted && p > 0) setState(() => _memberPct = p);
    });
  }

  /// The member discount as the server works it out: per farm, rounded to the centavo.
  double _memberDiscountFor(List<CartItem> items) {
    if (_memberPct <= 0) return 0;
    final perFarm = <Object?, double>{};
    for (final i in items) {
      perFarm.update(i.product.sellerId, (v) => v + i.unitPrice * i.quantity, ifAbsent: () => i.unitPrice * i.quantity);
    }
    return perFarm.values.fold<double>(0, (t, sub) => t + (sub * _memberPct).round() / 100);
  }

  /// How the buyer receives the goods — separate from the payment method.
  String transactionMethod = TransactionMethod.meetUp;

  final TextEditingController _deliveryNotesController = TextEditingController();
  final TextEditingController _meetupDetailsController = TextEditingController();

  /// The exact drop-off point the buyer pinned on the map. Required before a
  /// delivery order can be placed — the backend rejects one without it.
  ResolvedLocation? _deliveryLocation;

  /// Each farm's delivery price from BagsakAni Delivery, for the pinned place
  /// (owner 2026-12-10: every trip has its computed price; only pick up is free).
  List<FarmDeliveryOptions>? _farmOptions;
  bool _loadingFarmOptions = false;

  /// seller id -> 'pickup' | 'asap' | 'day:' + slot start | 'farmer'
  final Map<int, String> _farmChoice = {};

  Future<void> _loadFarmOptions(List<CartItem> items) async {
    final pin = _deliveryLocation;
    if (pin == null || items.isEmpty) return;
    setState(() => _loadingFarmOptions = true);
    final opts = await (widget.deliveryRepository ?? deliveryRepository).options([
      for (final i in items)
        {'product_id': i.product.id, if (i.variant != null) 'variant_id': i.variant!.id, 'quantity': i.quantity},
    ], pin.latitude, pin.longitude);
    if (!mounted) return;
    setState(() {
      _loadingFarmOptions = false;
      _farmOptions = opts;
      for (final f in opts ?? const <FarmDeliveryOptions>[]) {
        final keep = _farmChoice[f.sellerId];
        final stillThere = keep == 'pickup' ||
            (keep == 'asap' && f.asapFee != null) ||
            (keep == 'farmer' && f.farmerFee != null) ||
            (keep != null && keep.startsWith('day:') && f.slots.any((s) => 'day:${s.from}' == keep));
        if (!stillThere) {
          _farmChoice[f.sellerId] = f.asapFee != null ? 'asap' : (f.farmerFee != null ? 'farmer' : 'pickup');
        }
      }
    });
  }

  double _feeFor(FarmDeliveryOptions f) {
    final c = _farmChoice[f.sellerId] ?? 'pickup';
    if (c == 'asap') return f.asapFee ?? 0;
    if (c == 'farmer') return f.farmerFee ?? 0;
    if (c.startsWith('day:')) return f.dayFee ?? 0;
    return 0;
  }

  double get _farmShipping =>
      (_farmOptions ?? const <FarmDeliveryOptions>[]).fold<double>(0, (t, f) => t + _feeFor(f));

  bool _isPlacingOrder = false;

  @override
  void dispose() {
    _deliveryNotesController.dispose();
    _meetupDetailsController.dispose();
    super.dispose();
  }

  /// Items being checked out — Buy Now selection or the selected cart lines.
  List<CartItem> _itemsFor(CartService cart) =>
      widget.directItems ?? cart.selectedItems;

  double _subtotalFor(List<CartItem> items) => items.fold<double>(
        0.0,
        (total, item) => total + (item.unitPrice * item.quantity),
      );

  bool get _isDelivery => transactionMethod == TransactionMethod.delivery;

  // BUILD
  @override
  Widget build(BuildContext context) {
    final cart = Provider.of<CartService>(context);
    final addresses = addressService;

    final selectedItems = _itemsFor(cart);
    final subtotal = _subtotalFor(selectedItems);
    final shipping = _isDelivery ? _farmShipping : 0.0;
    final memberDiscount = _memberDiscountFor(selectedItems);
    final total = subtotal - memberDiscount + shipping;

    final isDesktop = Responsive.isDesktop(context);
    // Pinned on a phone, except with large text: there the tick and button
    // would cover half the screen, so they end the page instead.
    final pinButton = !isDesktop && MediaQuery.textScalerOf(context).scale(10) <= 13;

    // While the order is being placed, Back waits: leaving mid-request would
    // place the order without ever showing its confirmation.
    return PopScope(
      canPop: !_isPlacingOrder,
      child: Scaffold(
      backgroundColor: AppColors.primaryBackground,
      // On phones Place Order stays pinned at the bottom, always in reach.
      bottomNavigationBar: !pinButton
          ? null
          : SafeArea(
              top: false,
              child: Container(
                padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.md, AppSpace.lg, AppSpace.md),
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  border: Border(top: BorderSide(color: AppColors.border)),
                ),
                child: _buildPlaceOrderButton(context, cart, addresses),
              ),
            ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1000),
            child: Column(
              children: [
                // HEADER
                _buildHeader(context),

                // CONTENT
                Expanded(
                  child: SingleChildScrollView(
                    padding: EdgeInsets.symmetric(
                      horizontal: Responsive.value(
                        context: context,
                        mobile: 12.0,
                        tablet: 20.0,
                        desktop: 24.0,
                      ),
                      vertical: Responsive.value(
                        context: context,
                        mobile: 16.0,
                        tablet: 20.0,
                        desktop: 28.0,
                      ),
                    ),
                    child: isDesktop
                        ? Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              // Left column (Transaction, Address & Order Items)
                              Expanded(
                                flex: 6,
                                child: Column(
                                  children: [
                                    _buildTransactionMethodCard(selectedItems),
                                    const SizedBox(height: AppSpace.lg),
                                    if (_isDelivery) ...[
                                      _buildAddressCard(context, addresses),
                                      const SizedBox(height: AppSpace.lg),
                                      _buildDeliveryLocationCard(addresses),
                                      const SizedBox(height: AppSpace.lg),
                                      _buildFarmDeliveryCard(selectedItems),
                                      const SizedBox(height: AppSpace.lg),
                                    ],
                                    _buildOrderSummary(selectedItems, subtotal),
                                  ],
                                ),
                              ),
                              const SizedBox(width: AppSpace.xl),
                              // Right column (Payment, Payment summary & Place order)
                              Expanded(
                                flex: 4,
                                child: Column(
                                  children: [
                                    _buildBeforeYouOrder(context),
                                    const SizedBox(height: AppSpace.md),
                              _buildPaymentSummary(
                                      subtotal: subtotal,
                                      memberDiscount: memberDiscount,
                                      shipping: shipping,
                                      total: total,
                                      hasWeightedItems: selectedItems.any((i) => isWeightUnit(i.product.unit)),
                                    ),
                                    const SizedBox(height: AppSpace.xl),
                                    _buildPlaceOrderButton(context, cart, addresses),
                                  ],
                                ),
                              ),
                            ],
                          )
                        : Column(
                            children: [
                              // How the buyer receives the order
                              _buildTransactionMethodCard(selectedItems),

                              const SizedBox(height: AppSpace.md),

                              // Delivery address — only for delivery orders
                              if (_isDelivery) ...[
                                _buildAddressCard(context, addresses),
                                const SizedBox(height: AppSpace.md),
                                _buildDeliveryLocationCard(addresses),
                                const SizedBox(height: AppSpace.md),
                                _buildFarmDeliveryCard(selectedItems),
                                const SizedBox(height: AppSpace.md),
                              ],

                              // Items
                              _buildOrderSummary(selectedItems, subtotal),

                              const SizedBox(height: AppSpace.md),

                              _buildBeforeYouOrder(context),
                              const SizedBox(height: AppSpace.md),
                              // Payment and total
                              _buildPaymentSummary(
                                subtotal: subtotal,
                                memberDiscount: memberDiscount,
                                shipping: shipping,
                                total: total,
                                hasWeightedItems: selectedItems.any((i) => isWeightUnit(i.product.unit)),
                              ),
                              if (!pinButton) ...[
                                const SizedBox(height: AppSpace.lg),
                                _buildPlaceOrderButton(context, cart, addresses),
                              ],
                            ],
                          ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ));
  }

  // HEADER
  Widget _buildHeader(BuildContext context) {
    return Container(
      width: double.infinity,
      height: 62,
      decoration: BoxDecoration(
        color: AppColors.surface,
        border: Border(bottom: BorderSide(color: AppColors.border, width: 1)),
      ),
      child: Row(
        children: [
          IconButton(
            onPressed: _isPlacingOrder
                ? null
                : () {
                    Navigator.maybePop(context);
                  },
            tooltip: l10n.back,
            icon: Icon(
              Icons.arrow_back_rounded,
              color: AppColors.primaryGreen,
              size: 26,
            ),
          ),

          const SizedBox(width: AppSpace.xxs),

          Text(
            l10n.checkout,
            style: context.text.titleLarge!.copyWith(color: AppColors.primaryGreen),
          ),
        ],
      ),
    );
  }

  // TRANSACTION METHOD (how the buyer receives the order)
  Widget _buildTransactionMethodCard(List<CartItem> items) {

    return Card(
      elevation: 0,
      color: AppColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.lg),
        side: BorderSide(color: AppColors.border),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(AppSpace.md, AppSpace.md, AppSpace.md, AppSpace.sm),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              l10n.howWillYouGetYourOrder,
              style: context.text.titleMedium,
            ),
            const SizedBox(height: AppSpace.xs),

            RadioGroup<String>(
              groupValue: transactionMethod,
              onChanged: (selected) {
                if (selected == null || _isPlacingOrder) return;
                setState(() {
                  transactionMethod = selected;
                  // The saved address already has a pin: price from it at once
                  // (the buyer can still move it with Choose on map).
                  final saved = addressService.selected;
                  if (selected == TransactionMethod.delivery && _deliveryLocation == null && saved?.location != null) {
                    _deliveryLocation = ResolvedLocation(point: saved!.location!, address: saved.formattedAddress);
                  }
                });
                if (selected == TransactionMethod.delivery && _farmOptions == null) {
                  _loadFarmOptions(_itemsFor(Provider.of<CartService>(context, listen: false)));
                }
              },
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            _transactionOption(
              value: TransactionMethod.meetUp,
              icon: Icons.handshake_outlined,
              title: l10n.meetUpWithSeller2,
              subtitle: l10n.agreeOnAPlaceInChat,
              enabled: true,
            ),

            _transactionOption(
              value: TransactionMethod.pickup,
              icon: Icons.storefront_outlined,
              title: l10n.pickUpAtStore,
              subtitle: l10n.getItAtTheSellerS,
              enabled: true,
            ),

            _transactionOption(
              value: TransactionMethod.delivery,
              icon: Icons.local_shipping_outlined,
              title: l10n.cfDeliveryOption,
              subtitle: l10n.cfDeliverySubtitle,
              enabled: true,
            ),
              ]),
            ),

            // Extra details for the chosen method
            if (transactionMethod == TransactionMethod.meetUp)
              _buildMeetUpDetails(items),
            if (transactionMethod == TransactionMethod.pickup)
              _buildPickupDetails(items),

            const SizedBox(height: AppSpace.sm),
          ],
        ),
      ),
    );
  }

  Widget _transactionOption({
    required String value,
    required IconData icon,
    required String title,
    required String subtitle,
    required bool enabled,
  }) {
    final isSelected = transactionMethod == value;

    return Opacity(
      opacity: enabled ? 1 : 0.55,
      child: Padding(
        padding: const EdgeInsets.only(top: AppSpace.sm),
        // Material (not a decorated Container) so the tap ripple shows.
        child: Material(
        color: isSelected ? AppColors.elevatedSurface : AppColors.surface,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.md),
          side: BorderSide(
            color: isSelected ? AppColors.primaryGreen : AppColors.border,
            width: isSelected ? 1.5 : 1,
          ),
        ),
        child: RadioListTile<String>(
          value: value,
          enabled: enabled && !_isPlacingOrder,
          contentPadding: const EdgeInsets.only(left: AppSpace.xs, right: AppSpace.md),
          activeColor: AppColors.primaryGreen,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.md)),
          secondary: Icon(icon, color: AppColors.primaryGreen, size: 26),
          title: Text(
            title,
            style: TextStyle(
              fontSize: AppTextSize.body,
              fontWeight: isSelected ? FontWeight.w700 : FontWeight.w600,
              color: AppColors.primaryText,
            ),
          ),
          subtitle: Text(
            subtitle,
            style: context.text.bodySmall,
          ),
        ),
        ),
      ),
    );
  }

  Widget _buildMeetUpDetails(List<CartItem> items) {
    return Padding(
      padding: const EdgeInsets.only(top: AppSpace.md, bottom: AppSpace.xs),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: _meetupDetailsController,
            enabled: !_isPlacingOrder,
            maxLines: 2,
            style: const TextStyle(fontSize: AppTextSize.body),
            decoration: InputDecoration(
              hintText: l10n.meetingPlaceOrTimeOptional,
            ),
          ),
          const SizedBox(height: AppSpace.md),
          SizedBox(
            width: double.infinity,
            child: PressScale(child: OutlinedButton.icon(
              onPressed: _isPlacingOrder ? null : () => _messageSeller(items),
              icon: const Icon(Icons.chat_bubble_outline, size: 22),
              label: Text(l10n.chatWithSeller),
            )),
          ),
        ],
      ),
    );
  }

  Widget _buildPickupDetails(List<CartItem> items) {
    final product = items.isNotEmpty ? items.first.product : null;
    final shop = product?.sellerName ?? '';
    final address = product?.sellerAddress ?? '';
    final phone = product?.sellerPhone ?? '';

    if (shop.isEmpty && address.isEmpty) return const SizedBox.shrink();

    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(top: AppSpace.md, bottom: AppSpace.xs),
      padding: const EdgeInsets.all(AppSpace.md),
      decoration: BoxDecoration(
        color: AppColors.inputBackground,
        borderRadius: BorderRadius.circular(AppRadius.md),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (shop.isNotEmpty)
            Text(
              shop,
              style: TextStyle(
                fontSize: AppTextSize.body,
                fontWeight: FontWeight.w700,
                color: AppColors.primaryText,
              ),
            ),
          if (address.isNotEmpty) ...[
            const SizedBox(height: AppSpace.xs),
            _iconLine(Icons.location_on_outlined, address),
          ],
          if (phone.isNotEmpty) ...[
            const SizedBox(height: AppSpace.xs),
            _iconLine(Icons.phone_outlined, phone),
          ],
        ],
      ),
    );
  }

  Widget _iconLine(IconData icon, String text) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 20, color: AppColors.primaryGreen),
        const SizedBox(width: AppSpace.sm),
        Expanded(
          child: Text(text, style: context.text.bodyMedium),
        ),
      ],
    );
  }

  /// Opens the existing BagsakAni chat with the seller of the first item.
  void _messageSeller(List<CartItem> items) {
    if (items.isEmpty) return;
    final product = items.first.product;

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ChatWithSellerScreen(
          sellerId: product.sellerId,
          sellerName: product.sellerName,
          shopName: product.sellerName,
          sellerImage: product.sellerImage,
          productId: product.id > 0 ? product.id : null,
          productName: product.name,
          productPrice: formatPeso(product.price),
          productImage: product.imageUrl,
        ),
      ),
    );
  }

  // ADDRESS CARD
  Widget _buildAddressCard(BuildContext context, dynamic addresses) {
    final selected = addresses.selected;

    return Card(
      elevation: 0,
      color: AppColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.lg),
        side: BorderSide(color: AppColors.border),
      ),
      child: Padding(
        padding: const EdgeInsets.all(AppSpace.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: AppColors.elevatedSurface,
                shape: BoxShape.circle,
              ),
              child: Icon(
                Icons.location_on_rounded,
                color: AppColors.primaryGreen,
                size: 21,
              ),
            ),

            const SizedBox(width: AppSpace.md),

            Expanded(
              child: selected == null
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          l10n.deliveryAddress,
                          style: context.text.titleMedium,
                        ),
                        SizedBox(height: AppSpace.xs),
                        Text(
                          l10n.noAddressYet,
                          style: TextStyle(fontSize: AppTextSize.body, color: AppColors.secondaryText),
                        ),
                      ],
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          l10n.deliveryAddress,
                          style: context.text.titleMedium,
                        ),

                        const SizedBox(height: AppSpace.xs),

                        Text(
                          selected.fullName,
                          style: context.text.titleSmall,
                        ),

                        const SizedBox(height: AppSpace.xxs),

                        Text(
                          selected.displayAddress,
                          style: TextStyle(
                            fontSize: AppTextSize.body,
                            color: AppColors.primaryText,
                            height: 1.35,
                          ),
                        ),
                      ],
                    ),
            ),

            const SizedBox(width: AppSpace.xs),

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
                padding: const EdgeInsets.symmetric(horizontal: AppSpace.md),
              ),
              child: Text(
                selected == null ? l10n.add : l10n.change,
                style: const TextStyle(fontSize: AppTextSize.body, fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ),


          ],
        ),
      ),
    );
  }

  // DELIVERY LOCATION (exact drop-off point on the map)
  Widget _buildDeliveryLocationCard(dynamic addresses) {
    final location = _deliveryLocation;

    return Card(
      elevation: 0,
      color: AppColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.lg),
        side: BorderSide(color: AppColors.border),
      ),
      child: Padding(
        padding: const EdgeInsets.all(AppSpace.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              l10n.dropOffSpotOnTheMap,
              style: context.text.titleMedium,
            ),
            const SizedBox(height: AppSpace.sm),

            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(AppSpace.md),
              decoration: BoxDecoration(
                color: location == null ? AppColors.warningSoft : AppColors.inputBackground,
                borderRadius: BorderRadius.circular(AppRadius.md),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    location == null ? Icons.info_outline : Icons.location_on,
                    size: 22,
                    color: location == null ? AppColors.warning : AppColors.primaryGreen,
                  ),
                  const SizedBox(width: AppSpace.sm),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          location == null ? l10n.notChosenYet : location.displayLabel,
                          style: TextStyle(
                            fontSize: AppTextSize.body,
                            color: AppColors.primaryText,
                            height: 1.35,
                          ),
                        ),
                        // The landmark note is written on the map screen,
                        // next to the pin, and shown here to check.
                        if (_deliveryNotesController.text.trim().isNotEmpty) ...[
                          const SizedBox(height: AppSpace.xs),
                          Text(
                            l10n.note(_deliveryNotesController.text.trim()),
                            style: TextStyle(fontSize: AppTextSize.body, color: AppColors.secondaryText),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),

            const SizedBox(height: AppSpace.md),

            SizedBox(
              width: double.infinity,
              child: PressScale(child: OutlinedButton.icon(
                onPressed:
                    _isPlacingOrder ? null : () => _selectDeliveryLocation(addresses),
                icon: const Icon(Icons.map_outlined, size: 22),
                label: Text(location == null ? l10n.chooseOnMap : l10n.changeOnMap),
              )),
            ),
          ],
        ),
      ),
    );
  }

  /// Opens the shared map picker. It starts from the pin already chosen, then
  /// the saved address's own coordinates, so the buyer rarely starts blind.
  Future<void> _selectDeliveryLocation(dynamic addresses) async {
    final savedAddress = addresses.selected;
    final GeoPoint? startingPoint =
        _deliveryLocation?.point ?? savedAddress?.location as GeoPoint?;

    final result = await Navigator.push<LocationPickerResult>(
      context,
      MaterialPageRoute(
        builder: (_) => LocationPickerScreen(
          title: l10n.selectDeliveryLocation,
          markerLabel: l10n.deliveryLocation,
          confirmLabel: l10n.confirmLocation,
          initialLocation: startingPoint,
          initialSelection: _deliveryLocation,
          // The picker collects the instructions so the buyer writes them
          // while looking at the pin; they land in the same notes field.
          collectInstructions: true,
          initialInstructions: _deliveryNotesController.text,
        ),
      ),
    );

    if (result == null || !mounted) return;

    setState(() {
      _deliveryLocation = result.location;
      _deliveryNotesController.text = result.instructions;
    });
    // The price depends on the pin: ask again.
    _loadFarmOptions(_itemsFor(Provider.of<CartService>(context, listen: false)));
  }

  // EACH FARM: PICK UP (FREE) OR DELIVER AT ITS COMPUTED PRICE
  Widget _buildFarmDeliveryCard(List<CartItem> items) {
    Widget body;
    if (_deliveryLocation == null) {
      body = Text(l10n.cfPinFirst, style: context.text.bodyMedium);
    } else if (_loadingFarmOptions) {
      body = Text(l10n.cfLoadingPrices, style: context.text.bodyMedium);
    } else if (_farmOptions == null) {
      body = Text(l10n.cfNoDelivery, style: context.text.bodyMedium);
    } else {
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final f in _farmOptions!) ...[
            const SizedBox(height: AppSpace.sm),
            Text(f.shopName, style: context.text.titleSmall),
            RadioGroup<String>(
              groupValue: _farmChoice[f.sellerId] ?? 'pickup',
              onChanged: (v) {
                if (!_isPlacingOrder) setState(() => _farmChoice[f.sellerId] = v ?? 'pickup');
              },
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                _farmRadio(f, 'pickup', l10n.cfPickupFree),
                if (f.asapFee != null) _farmRadio(f, 'asap', l10n.cfAsap(formatPeso(f.asapFee!))),
                if (f.dayFee != null)
                  for (final slot in f.slots.take(3))
                    _farmRadio(f, 'day:${slot.from}', l10n.cfDeliveryDay(slot.label, formatPeso(f.dayFee!))),
                if (f.asapFee == null && f.farmerFee != null)
                  _farmRadio(f, 'farmer', l10n.cfFarmerDelivery(formatPeso(f.farmerFee!))),
              ]),
            ),
            if (f.asapFee != null)
              Padding(
                padding: const EdgeInsets.only(left: AppSpace.md),
                child: Text(deliveredByText(f.deliveredBy), style: context.text.bodySmall),
              ),
            if (!f.canDeliver)
              Padding(
                padding: const EdgeInsets.only(left: AppSpace.md),
                child: Text(l10n.cfNoDelivery, style: context.text.bodySmall),
              ),
          ],
          const SizedBox(height: AppSpace.sm),
          Text(l10n.cfPriceNote, style: context.text.bodySmall?.copyWith(color: AppColors.secondaryText)),
        ],
      );
    }
    return Card(
      key: const Key('farm-delivery-card'),
      elevation: 0,
      color: AppColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.lg),
        side: BorderSide(color: AppColors.border),
      ),
      child: Padding(
        padding: const EdgeInsets.all(AppSpace.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [Text(l10n.cfHowEachFarmComes, style: context.text.titleMedium), body],
        ),
      ),
    );
  }

  Widget _farmRadio(FarmDeliveryOptions f, String value, String label) {
    return RadioListTile<String>(
      key: Key('farm-${f.sellerId}-$value'),
      dense: true,
      contentPadding: EdgeInsets.zero,
      value: value,
      enabled: !_isPlacingOrder,
      activeColor: AppColors.primaryGreen,
      title: Text(label, style: context.text.bodyMedium),
    );
  }

  // ORDER SUMMARY
  Widget _buildOrderSummary(List<CartItem> items, double subtotal) {
    return Card(
      elevation: 0,
      color: AppColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.lg),
        side: BorderSide(color: AppColors.border),
      ),
      child: Padding(
        padding: const EdgeInsets.all(AppSpace.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              items.length == 1 ? l10n.item : l10n.items(items.length),
              style: context.text.titleMedium,
            ),

            const SizedBox(height: AppSpace.xs),

            if (items.isEmpty)
              Padding(
                padding: EdgeInsets.symmetric(vertical: AppSpace.md),
                child: Center(
                  child: Text(
                    l10n.noItemsSelected,
                    style: TextStyle(color: AppColors.secondaryText, fontSize: AppTextSize.body),
                  ),
                ),
              )
            else
              ...items.map((item) => _buildOrderItem(item)),
          ],
        ),
      ),
    );
  }

  // INDIVIDUAL ORDER ITEM
  Widget _buildOrderItem(CartItem item) {
    final product = item.product;

    final itemTotal = item.unitPrice * item.quantity;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpace.sm),
      child: Row(
        children: [
          // Product image
          ClipRRect(
            borderRadius: BorderRadius.circular(AppRadius.md),
            child: SizedBox(
              width: 56,
              height: 56,
              child: _buildItemImage(product.imageUrl),
            ),
          ),

          const SizedBox(width: AppSpace.md),

          // Product information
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

                // Selected option (colour / size)
                if (item.variantLabel.isNotEmpty)
                  Text(
                    item.variantLabel,
                    style: TextStyle(
                      fontSize: AppTextSize.small,
                      color: AppColors.primaryGreen,
                      fontWeight: FontWeight.w600,
                    ),
                  ),

                Text(
                  '${formatAmount(item.quantity, product.unit)} × ${formatPeso(item.unitPrice)}',
                  style: context.text.bodySmall,
                ),
                // What the buyer must know before fresh goods are picked for her.
                if (freshnessFactText(product) != null) ...[
                  const SizedBox(height: AppSpace.xxs),
                  FreshnessFactChip(product: product),
                ],
                if (product.conditionNote.trim().isNotEmpty)
                  Text(
                    l10n.farmerNote(product.conditionNote.trim()),
                    style: context.text.bodySmall?.copyWith(fontStyle: FontStyle.italic),
                  ),
              ],
            ),
          ),

          const SizedBox(width: AppSpace.sm),

          Text(
            formatPeso(itemTotal),
            style: TextStyle(
              color: AppColors.primaryText,
              fontSize: AppTextSize.body,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }

  /// Renders product images from the backend (absolute or /media/ URLs) and
  /// falls back to bundled assets for seeded demo data.
  Widget _buildItemImage(String source) {
    final trimmed = source.trim();
    if (trimmed.isEmpty) return _imagePlaceholder();

    String url = trimmed;
    if (trimmed.startsWith('/media/') || trimmed.startsWith('media/')) {
      url = trimmed.startsWith('/')
          ? '${ApiService.baseUrl}$trimmed'
          : '${ApiService.baseUrl}/$trimmed';
    }

    if (url.startsWith('http://') || url.startsWith('https://')) {
      return Image.network(
        url,
        frameBuilder: skeletonImageFrameBuilder,
        fit: BoxFit.cover,
        errorBuilder: (context, error, stackTrace) => _imagePlaceholder(),
      );
    }

    return Image.asset(
      url,
      fit: BoxFit.cover,
      errorBuilder: (context, error, stackTrace) => _imagePlaceholder(),
    );
  }

  Widget _imagePlaceholder() {
    return Container(
      color: AppColors.elevatedSurface,
      alignment: Alignment.center,
      child: Icon(Icons.eco_outlined, color: AppColors.primaryGreen, size: 23),
    );
  }

  // PAYMENT SUMMARY
  Widget _buildPaymentSummary({
    required double subtotal,
    double memberDiscount = 0,
    required double shipping,
    required double total,
    bool hasWeightedItems = false,
  }) {
    return Container(
      padding: const EdgeInsets.all(AppSpace.lg),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _summaryLine(l10n.checkoutGoods, formatPeso(subtotal)),
          if (memberDiscount > 0) ...[
            const SizedBox(height: AppSpace.sm),
            KeyedSubtree(
              key: const ValueKey('checkout-member-discount'),
              child: _summaryLine(
                l10n.checkoutMemberDiscount(_memberPct == _memberPct.roundToDouble()
                    ? _memberPct.toStringAsFixed(0)
                    : _memberPct.toString()),
                '-${formatPeso(memberDiscount)}',
              ),
            ),
          ],

          if (_isDelivery) ...[
            const SizedBox(height: AppSpace.sm),
            // Not priced yet: never show P0, which reads as free delivery.
            KeyedSubtree(
              key: const ValueKey('checkout-delivery-line'),
              child: _summaryLine(
                l10n.checkoutDeliveryLine,
                _farmOptions == null ? l10n.checkoutDeliveryNotPriced : formatPeso(shipping),
              ),
            ),
            const SizedBox(height: AppSpace.xs),
            Text(
              l10n.receiptDeliveryCollectedOnBehalf,
              style: context.text.bodySmall?.copyWith(
                color: AppColors.secondaryText,
                fontStyle: FontStyle.italic,
              ),
            ),
          ],

          const SizedBox(height: AppSpace.sm),

          if (_payTo == null)
            _summaryLine(l10n.payment, l10n.cashOnDelivery)
          else ...[
            Text(l10n.payment, style: TextStyle(color: AppColors.secondaryText, fontSize: AppTextSize.body)),
            RadioGroup<String>(
              groupValue: payment,
              onChanged: (v) => setState(() => payment = v ?? PaymentMethod.cod),
              child: Column(children: [
                RadioListTile<String>(
                  key: const ValueKey('pay-cash'),
                  value: PaymentMethod.cod,
                  contentPadding: EdgeInsets.zero,
                  title: Text(l10n.cashOnDelivery),
                ),
                RadioListTile<String>(
                  key: const ValueKey('pay-account'),
                  value: PaymentMethod.online,
                  contentPadding: EdgeInsets.zero,
                  title: Text(l10n.payToAccount),
                  subtitle: Text('${_payTo!['collected_by'] ?? ''}'),
                ),
              ]),
            ),
          ],
          if (hasWeightedItems) ...[
            const SizedBox(height: AppSpace.sm),
            const PricedByWeightNotice(),
          ],
          // Only what is true for this order: money held for ONLINE payments,
          // rider photos for deliveries.
          const SizedBox(height: AppSpace.sm),
          BuyerProtectionLine(paymentCode: payment, isDelivery: _isDelivery),

          Padding(
            padding: EdgeInsets.symmetric(vertical: AppSpace.md),
            child: Divider(color: AppColors.border, height: 1),
          ),

          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Flexible(
                child: NoBreakText(
                  l10n.total,
                  style: context.text.titleLarge,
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
        ],
      ),
    );
  }

  Widget _summaryLine(String label, String value) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Flexible(
          child: NoBreakText(label, maxLines: 3, style: TextStyle(color: AppColors.secondaryText, fontSize: AppTextSize.body)),
        ),
        const SizedBox(width: AppSpace.md),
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

  /// The few rules a buyer reads before fresh goods are picked for her
  /// (owner 2026-12-09: fewer refunds). In the page, not pinned with the button.
  Widget _buildBeforeYouOrder(BuildContext context) {
    final text = context.text;
    return Container(
      key: const ValueKey('before-you-order'),
      width: double.infinity,
      padding: const EdgeInsets.all(AppSpace.md),
      decoration: BoxDecoration(
        color: AppColors.elevatedSurface,
        borderRadius: BorderRadius.circular(AppRadius.md),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(l10n.beforeYouOrderTitle, style: text.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
        const SizedBox(height: AppSpace.xs),
        for (final rule in [
          l10n.beforeYouOrderFresh,
          l10n.beforeYouOrderReport('24'),
          l10n.beforeYouOrderNoChange,
        ])
          Padding(
            padding: const EdgeInsets.only(top: AppSpace.xxs),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('•  '),
              Expanded(child: Text(rule, style: text.bodyMedium)),
            ]),
          ),
      ]),
    );
  }

  // PLACE ORDER BUTTON
  Widget _buildPlaceOrderButton(
    BuildContext context,
    CartService cart,
    dynamic addresses,
  ) {
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
      Material(
        type: MaterialType.transparency,
        child: CheckboxListTile(
          key: const ValueKey('checkout-reviewed'),
          value: _reviewed,
          onChanged: (v) => setState(() => _reviewed = v ?? false),
          controlAffinity: ListTileControlAffinity.leading,
          contentPadding: EdgeInsets.zero,
          title: Text(l10n.checkoutReviewedTick, style: context.text.bodyMedium),
        ),
      ),
      SizedBox(
      width: double.infinity,
      child: PressScale(child: ElevatedButton(
        onPressed: _isPlacingOrder || !_reviewed
            ? null
            : () => _placeOrder(cart, addresses),
        style: ElevatedButton.styleFrom(
          disabledBackgroundColor: AppColors.primaryGreen.withValues(alpha: 0.55),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadius.lg),
          ),
        ),
        child: _isPlacingOrder
            ? SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(
                  strokeWidth: 2.5,
                  color: AppColors.onPrimary,
                ),
              )
            : Text(l10n.placeOrder),
      )),
    ),
    ]);
  }

  // PLACE ORDER
  Future<void> _placeOrder(
    CartService cart,
    dynamic addresses,
  ) async {
    // Prevent duplicate orders
    if (_isPlacingOrder) {
      return;
    }

    final items = _itemsFor(cart);

    // Validate selection
    if (items.isEmpty) {
      _showMessage(l10n.noItemsSelected2);
      return;
    }

    // Validate quantities against the stock we know about
    for (final item in items) {
      if (item.quantity < 1) {
        _showMessage(l10n.pleaseChooseAValidQuantityFor(item.product.name));
        return;
      }
    }


    // Delivery orders need an address
    if (_isDelivery && addresses.selected == null) {
      _showMessage(l10n.pleaseSelectADeliveryAddress);
      return;
    }

    // ...and an exact drop-off pin. The backend enforces this too.
    if (_isDelivery && _deliveryLocation == null) {
      _showMessage(l10n.pleaseChooseYourDropOffSpot);
      return;
    }

    // Each farm: pick up or deliver at the price shown (the server prices it again).
    Map<String, String>? farmDelivery;
    Map<String, String>? farmSlot;
    if (_isDelivery) {
      if (_farmOptions == null) {
        _showMessage(l10n.cfLoadingPrices);
        _loadFarmOptions(items);
        return;
      }
      farmDelivery = {};
      farmSlot = {};
      for (final f in _farmOptions!) {
        final c = _farmChoice[f.sellerId] ?? 'pickup';
        if (c == 'pickup') {
          farmDelivery['${f.sellerId}'] = 'pickup';
        } else if (c == 'farmer') {
          farmDelivery['${f.sellerId}'] = 'farmer';
        } else {
          farmDelivery['${f.sellerId}'] = 'deliver';
          if (c.startsWith('day:')) farmSlot['${f.sellerId}'] = c.substring(4);
        }
      }
    }

    // Start loading
    setState(() {
      _isPlacingOrder = true;
    });

    final seenUnitPrices = <String, String>{};

    while (true) {
      try {
        final selectedAddress = addresses.selected;
        final formattedAddress = selectedAddress == null
            ? ''
            : (selectedAddress.formattedAddress.isNotEmpty
                ? selectedAddress.formattedAddress
                : selectedAddress.street);

        // The backend validates everything again, prices the order from the
        // database, reserves stock and clears the purchased cart lines.
        final savedOrder = await orderService.placeOrder(
          items: items,
          transactionMethod: transactionMethod,
          paymentMethod: payment,
          recipientName: _isDelivery ? (selectedAddress?.fullName ?? '') : '',
          recipientPhone: _isDelivery ? (selectedAddress?.phone ?? '') : '',
          deliveryAddress: _isDelivery ? formattedAddress : '',
          deliveryNotes: _isDelivery ? _deliveryNotesController.text.trim() : '',
          deliveryLocation: _isDelivery ? _deliveryLocation : null,
          meetupDetails: _meetupDetailsController.text.trim(),
          seenUnitPrices: seenUnitPrices.isEmpty ? null : seenUnitPrices,
          reviewed: _reviewed,
          farmDelivery: farmDelivery,
          farmSlot: farmSlot,
        );
        final savings = orderService.lastPriceSavings;

        // Only now is the order real — refresh the cart so the purchased lines
        // (cleared server-side) disappear while unrelated items remain.
        await cart.fetchCart();

        if (!mounted) return;

        final pay = orderService.lastPayment;
        if (payment == PaymentMethod.online && pay != null && pay['pay_to'] is Map) {
          Navigator.of(context).pushReplacement(
            MaterialPageRoute(builder: (_) => PayToAccountScreen(payment: pay)),
          );
          return;
        }

        Navigator.of(context).pushReplacement(
          MaterialPageRoute(
            builder: (_) => OrderConfirmationScreen(
              order: savedOrder,
              priceSavings: savings,
            ),
          ),
        );
        return;
      } on ApiException catch (e) {
        final changedLines = PriceChangeLine.fromApiException(e);
        if (changedLines != null && mounted) {
          setState(() => _isPlacingOrder = false);
          final confirmed = await showPriceChangeDialog(context, changedLines);
          if (!mounted) return;
          if (!confirmed) {
            await cart.fetchCart();
            return;
          }
          for (final line in changedLines) {
            seenUnitPrices[line.itemKey] = line.rawNewUnitPrice;
          }
          setState(() => _isPlacingOrder = true);
          continue;
        }
        if (!mounted) return;
        setState(() => _isPlacingOrder = false);
        _showMessage(_friendlyError(e));
        return;
      } catch (e) {
        if (!mounted) return;
        setState(() => _isPlacingOrder = false);
        _showMessage(_friendlyError(e));
        return;
      }
    }
  }

  /// Turns backend/network failures into something a buyer can act on.
  String _friendlyError(Object error) {
    if (error is UnauthorizedException) {
      return l10n.yourSessionExpiredPleaseLogIn;
    }
    if (error is NetworkException) {
      return l10n.noConnectionToTheServerPlease;
    }
    if (error is ApiException) {
      switch (error.statusCode) {
        case 400:
          // Validation messages from Django are already buyer-friendly.
          return error.message;
        case 403:
          return l10n.youAreNotAllowedToPlace;
        case 404:
          return l10n.oneOfTheProductsIsNo;
        case 500:
          return l10n.somethingWentWrongOnOurSide;
        default:
          return error.message;
      }
    }
    return l10n.unableToPlaceYourOrderPlease;
  }

  // MESSAGE
  void _showMessage(String message) {
    if (!mounted) return;

    ScaffoldMessenger.of(context)
      ..hideAppSnackBar()
      ..showAppSnackBar(
        SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
      );
  }
}
