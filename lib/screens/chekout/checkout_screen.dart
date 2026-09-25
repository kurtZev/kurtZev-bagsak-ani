import 'package:flutter/material.dart';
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

class CheckoutScreen extends StatefulWidget {
  /// Items to check out directly (Buy Now). When null the screen uses the
  /// buyer's currently selected cart items.
  final List<CartItem>? directItems;

  const CheckoutScreen({super.key, this.directItems});

  @override
  State<CheckoutScreen> createState() => _CheckoutScreenState();
}

class _CheckoutScreenState extends State<CheckoutScreen> {
  // CHECKOUT STATE
  /// Cash on Delivery is the only supported payment method for now.
  String payment = PaymentMethod.cod;

  /// How the buyer receives the goods — separate from the payment method.
  String transactionMethod = TransactionMethod.meetUp;

  final TextEditingController _deliveryNotesController = TextEditingController();
  final TextEditingController _meetupDetailsController = TextEditingController();

  /// The exact drop-off point the buyer pinned on the map. Required before a
  /// delivery order can be placed — the backend rejects one without it.
  ResolvedLocation? _deliveryLocation;

  /// Delivery is the only method that carries a shipping fee. Mirrors
  /// DELIVERY_SHIPPING_FEE on the Django side; the backend remains authoritative.
  static const double deliveryFee = 45.0;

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

  /// Delivery may only be offered when every seller in the order supports it.
  bool _allSellersDeliver(List<CartItem> items) {
    if (items.isEmpty) return false;
    return items.every((item) => item.product.sellerDeliveryEnabled);
  }

  List<String> _nonDeliveringSellers(List<CartItem> items) {
    final names = <String>[];
    for (final item in items) {
      if (!item.product.sellerDeliveryEnabled) {
        final name = item.product.sellerName.isNotEmpty
            ? item.product.sellerName
            : 'This seller';
        if (!names.contains(name)) names.add(name);
      }
    }
    return names;
  }

  bool get _isDelivery => transactionMethod == TransactionMethod.delivery;

  // BUILD
  @override
  Widget build(BuildContext context) {
    final cart = Provider.of<CartService>(context);
    final addresses = addressService;

    final selectedItems = _itemsFor(cart);
    final subtotal = _subtotalFor(selectedItems);
    final shipping = _isDelivery ? deliveryFee : 0.0;
    final total = subtotal + shipping;

    final isDesktop = Responsive.isDesktop(context);

    return Scaffold(
      backgroundColor: AppColors.primaryBackground,
      // On phones Place Order stays pinned at the bottom, always in reach.
      bottomNavigationBar: isDesktop
          ? null
          : SafeArea(
              top: false,
              child: Container(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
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
                                    const SizedBox(height: 16),
                                    if (_isDelivery) ...[
                                      _buildAddressCard(context, addresses),
                                      const SizedBox(height: 16),
                                      _buildDeliveryLocationCard(addresses),
                                      const SizedBox(height: 16),
                                    ],
                                    _buildOrderSummary(selectedItems, subtotal),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 24),
                              // Right column (Payment, Payment summary & Place order)
                              Expanded(
                                flex: 4,
                                child: Column(
                                  children: [
                                    _buildPaymentSummary(
                                      subtotal: subtotal,
                                      shipping: shipping,
                                      total: total,
                                    ),
                                    const SizedBox(height: 20),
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

                              const SizedBox(height: 12),

                              // Delivery address — only for delivery orders
                              if (_isDelivery) ...[
                                _buildAddressCard(context, addresses),
                                const SizedBox(height: 12),
                                _buildDeliveryLocationCard(addresses),
                                const SizedBox(height: 12),
                              ],

                              // Items
                              _buildOrderSummary(selectedItems, subtotal),

                              const SizedBox(height: 12),

                              // Payment and total
                              _buildPaymentSummary(
                                subtotal: subtotal,
                                shipping: shipping,
                                total: total,
                              ),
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
            tooltip: 'Back',
            icon: Icon(
              Icons.arrow_back_rounded,
              color: AppColors.primaryGreen,
              size: 26,
            ),
          ),

          const SizedBox(width: 2),

          Text(
            'Checkout',
            style: TextStyle(
              color: AppColors.primaryGreen,
              fontSize: 20,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }

  // TRANSACTION METHOD (how the buyer receives the order)
  Widget _buildTransactionMethodCard(List<CartItem> items) {
    final canDeliver = _allSellersDeliver(items);
    final blockedSellers = _nonDeliveringSellers(items);

    return Card(
      elevation: 0,
      color: AppColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: AppColors.border),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(13, 13, 13, 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'How will you get your order?',
              style: TextStyle(
                fontWeight: FontWeight.w700,
                color: AppColors.primaryText,
                fontSize: 17,
              ),
            ),
            const SizedBox(height: 4),

            _transactionOption(
              value: TransactionMethod.meetUp,
              icon: Icons.handshake_outlined,
              title: 'Meet up with seller',
              subtitle: 'Agree on a place in chat',
              enabled: true,
            ),

            _transactionOption(
              value: TransactionMethod.pickup,
              icon: Icons.storefront_outlined,
              title: 'Pick up at store',
              subtitle: 'Get it at the seller\'s store',
              enabled: true,
            ),

            _transactionOption(
              value: TransactionMethod.delivery,
              icon: Icons.local_shipping_outlined,
              title: 'Delivery',
              subtitle: canDeliver
                  ? 'Fee: ₱${deliveryFee.toStringAsFixed(2)}'
                  : 'Not available from ${blockedSellers.join(', ')}',
              enabled: canDeliver,
            ),

            // Extra details for the chosen method
            if (transactionMethod == TransactionMethod.meetUp)
              _buildMeetUpDetails(items),
            if (transactionMethod == TransactionMethod.pickup)
              _buildPickupDetails(items),

            const SizedBox(height: 6),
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
        padding: const EdgeInsets.only(top: 8),
        // Material (not a decorated Container) so the tap ripple shows.
        child: Material(
        color: isSelected ? AppColors.elevatedSurface : AppColors.surface,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(
            color: isSelected ? AppColors.primaryGreen : AppColors.border,
            width: isSelected ? 1.5 : 1,
          ),
        ),
        child: RadioListTile<String>(
          value: value,
          groupValue: transactionMethod,
          contentPadding: const EdgeInsets.only(left: 4, right: 12),
          activeColor: AppColors.primaryGreen,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          onChanged: (!enabled || _isPlacingOrder)
              ? null
              : (selected) {
                  if (selected == null) return;
                  setState(() => transactionMethod = selected);
                },
          secondary: Icon(icon, color: AppColors.primaryGreen, size: 26),
          title: Text(
            title,
            style: TextStyle(
              fontSize: 15,
              fontWeight: isSelected ? FontWeight.w700 : FontWeight.w600,
              color: AppColors.primaryText,
            ),
          ),
          subtitle: Text(
            subtitle,
            style: TextStyle(fontSize: 13, color: AppColors.secondaryText),
          ),
        ),
        ),
      ),
    );
  }

  Widget _buildMeetUpDetails(List<CartItem> items) {
    return Padding(
      padding: const EdgeInsets.only(top: 12, bottom: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: _meetupDetailsController,
            enabled: !_isPlacingOrder,
            maxLines: 2,
            style: const TextStyle(fontSize: 15),
            decoration: const InputDecoration(
              hintText: 'Meeting place or time (optional)',
            ),
          ),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: PressScale(child: OutlinedButton.icon(
              onPressed: _isPlacingOrder ? null : () => _messageSeller(items),
              icon: const Icon(Icons.chat_bubble_outline, size: 22),
              label: const Text('Chat with seller'),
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
      margin: const EdgeInsets.only(top: 10, bottom: 4),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.inputBackground,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (shop.isNotEmpty)
            Text(
              shop,
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                color: AppColors.primaryText,
              ),
            ),
          if (address.isNotEmpty) ...[
            const SizedBox(height: 4),
            _iconLine(Icons.location_on_outlined, address),
          ],
          if (phone.isNotEmpty) ...[
            const SizedBox(height: 4),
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
        const SizedBox(width: 6),
        Expanded(
          child: Text(text, style: TextStyle(fontSize: 14, color: AppColors.primaryText)),
        ),
      ],
    );
  }

  /// Opens the existing BagSakAni chat with the seller of the first item.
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
          productPrice: '₱${product.price.toStringAsFixed(2)}',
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
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: AppColors.border),
      ),
      child: Padding(
        padding: const EdgeInsets.all(13),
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

            const SizedBox(width: 10),

            Expanded(
              child: selected == null
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Delivery address',
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            color: AppColors.primaryText,
                            fontSize: 16,
                          ),
                        ),
                        SizedBox(height: 4),
                        Text(
                          'No address yet',
                          style: TextStyle(fontSize: 14, color: AppColors.secondaryText),
                        ),
                      ],
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Delivery address',
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            color: AppColors.primaryText,
                            fontSize: 16,
                          ),
                        ),

                        const SizedBox(height: 4),

                        Text(
                          selected.fullName,
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                            color: AppColors.primaryText,
                          ),
                        ),

                        const SizedBox(height: 2),

                        Text(
                          selected.displayAddress,
                          style: TextStyle(
                            fontSize: 14,
                            color: AppColors.primaryText,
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
                foregroundColor: AppColors.primaryGreen,
                padding: const EdgeInsets.symmetric(horizontal: 10),
              ),
              child: Text(
                selected == null ? 'Add' : 'Change',
                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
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
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: AppColors.border),
      ),
      child: Padding(
        padding: const EdgeInsets.all(13),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Drop-off spot on the map',
              style: TextStyle(
                fontWeight: FontWeight.w700,
                color: AppColors.primaryText,
                fontSize: 16,
              ),
            ),
            const SizedBox(height: 8),

            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: location == null ? AppColors.warningSoft : AppColors.inputBackground,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    location == null ? Icons.info_outline : Icons.location_on,
                    size: 22,
                    color: location == null ? AppColors.warning : AppColors.primaryGreen,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          location == null ? 'Not chosen yet' : location.displayLabel,
                          style: TextStyle(
                            fontSize: 14,
                            color: AppColors.primaryText,
                            height: 1.35,
                          ),
                        ),
                        // The landmark note is written on the map screen,
                        // next to the pin, and shown here to check.
                        if (_deliveryNotesController.text.trim().isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Text(
                            'Note: ${_deliveryNotesController.text.trim()}',
                            style: TextStyle(fontSize: 14, color: AppColors.secondaryText),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),

            const SizedBox(height: 10),

            SizedBox(
              width: double.infinity,
              child: PressScale(child: OutlinedButton.icon(
                onPressed:
                    _isPlacingOrder ? null : () => _selectDeliveryLocation(addresses),
                icon: const Icon(Icons.map_outlined, size: 22),
                label: Text(location == null ? 'Choose on map' : 'Change on map'),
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
          title: 'Select Delivery Location',
          markerLabel: 'Delivery Location',
          confirmLabel: 'Confirm Location',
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
  }

  // ORDER SUMMARY
  Widget _buildOrderSummary(List<CartItem> items, double subtotal) {
    return Card(
      elevation: 0,
      color: AppColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: AppColors.border),
      ),
      child: Padding(
        padding: const EdgeInsets.all(13),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              items.length == 1 ? 'Item' : 'Items (${items.length})',
              style: TextStyle(
                fontWeight: FontWeight.w700,
                color: AppColors.primaryText,
                fontSize: 17,
              ),
            ),

            const SizedBox(height: 4),

            if (items.isEmpty)
              Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: Center(
                  child: Text(
                    'No items selected',
                    style: TextStyle(color: AppColors.secondaryText, fontSize: 15),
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

    final unit = product.unit ?? 'kg';

    final itemTotal = item.unitPrice * item.quantity;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(
        children: [
          // Product image
          ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: SizedBox(
              width: 56,
              height: 56,
              child: _buildItemImage(product.imageUrl),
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
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: AppColors.primaryText,
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                  ),
                ),

                // Selected option (colour / size)
                if (item.variantLabel.isNotEmpty)
                  Text(
                    item.variantLabel,
                    style: TextStyle(
                      fontSize: 13,
                      color: AppColors.primaryGreen,
                      fontWeight: FontWeight.w600,
                    ),
                  ),

                Text(
                  '${item.quantity} $unit × ₱${item.unitPrice.toStringAsFixed(2)}',
                  style: TextStyle(color: AppColors.secondaryText, fontSize: 13),
                ),
              ],
            ),
          ),

          const SizedBox(width: 8),

          Text(
            '₱${itemTotal.toStringAsFixed(2)}',
            style: TextStyle(
              color: AppColors.primaryText,
              fontSize: 15,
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
    required double shipping,
    required double total,
  }) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        children: [
          _summaryLine('Items', '₱${subtotal.toStringAsFixed(2)}'),

          if (_isDelivery) ...[
            const SizedBox(height: 8),
            _summaryLine('Delivery fee', '₱${shipping.toStringAsFixed(2)}'),
          ],

          const SizedBox(height: 8),

          // Cash on Delivery is the only payment method for now.
          _summaryLine('Payment', 'Cash on delivery'),

          Padding(
            padding: EdgeInsets.symmetric(vertical: 10),
            child: Divider(color: AppColors.border, height: 1),
          ),

          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Flexible(
                child: Text(
                  'Total',
                  style: TextStyle(
                    color: AppColors.primaryText,
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              Flexible(
                child: Text(
                  '₱${total.toStringAsFixed(2)}',
                  style: TextStyle(
                    color: AppColors.primaryGreen,
                    fontSize: 22,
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
          child: Text(label, style: TextStyle(color: AppColors.secondaryText, fontSize: 15)),
        ),
        const SizedBox(width: 12),
        Flexible(
          child: Text(
            value,
            textAlign: TextAlign.end,
            style: TextStyle(
              color: AppColors.primaryText,
              fontSize: 15,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ],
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
      height: 56,
      child: PressScale(child: ElevatedButton(
        onPressed: _isPlacingOrder
            ? null
            : () => _placeOrder(cart, addresses),
        style: ElevatedButton.styleFrom(
          backgroundColor: AppColors.primaryGreen,
          disabledBackgroundColor: AppColors.primaryGreen.withValues(alpha: 0.55),
          foregroundColor: AppColors.onPrimary,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(15),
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
            : const Text(
                'Place Order',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
              ),
      )),
    );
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
      _showMessage('No items selected.');
      return;
    }

    // Validate quantities against the stock we know about
    for (final item in items) {
      if (item.quantity < 1) {
        _showMessage('Please choose a valid quantity for ${item.product.name}.');
        return;
      }
    }

    // Delivery is only allowed when every seller supports it
    if (_isDelivery && !_allSellersDeliver(items)) {
      _showMessage(
        'Delivery is not available from ${_nonDeliveringSellers(items).join(', ')}. '
        'Please choose meet up or pick up.',
      );
      return;
    }

    // Delivery orders need an address
    if (_isDelivery && addresses.selected == null) {
      _showMessage('Please select a delivery address.');
      return;
    }

    // ...and an exact drop-off pin. The backend enforces this too.
    if (_isDelivery && _deliveryLocation == null) {
      _showMessage('Please choose your drop-off spot on the map.');
      return;
    }

    // Start loading
    setState(() {
      _isPlacingOrder = true;
    });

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
      );

      // Only now is the order real — refresh the cart so the purchased lines
      // (cleared server-side) disappear while unrelated items remain.
      await cart.fetchCart();

      if (!mounted) return;

      Navigator.of(context).pushReplacement(
        MaterialPageRoute(
          builder: (_) => OrderConfirmationScreen(
            order: savedOrder,
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;

      setState(() {
        _isPlacingOrder = false;
      });

      _showMessage(_friendlyError(e));
    }
  }

  /// Turns backend/network failures into something a buyer can act on.
  String _friendlyError(Object error) {
    if (error is UnauthorizedException) {
      return 'Your session expired. Please log in again to place this order.';
    }
    if (error is NetworkException) {
      return 'No connection to the server. Please check your internet and try again.';
    }
    if (error is ApiException) {
      switch (error.statusCode) {
        case 400:
          // Validation messages from Django are already buyer-friendly.
          return error.message;
        case 403:
          return 'You are not allowed to place this order.';
        case 404:
          return 'One of the products is no longer available.';
        case 500:
          return 'Something went wrong on our side. Please try again shortly.';
        default:
          return error.message;
      }
    }
    return 'Unable to place your order. Please try again.';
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
