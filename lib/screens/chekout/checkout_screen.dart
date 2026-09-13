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

class CheckoutScreen extends StatefulWidget {
  /// Items to check out directly (Buy Now). When null the screen uses the
  /// buyer's currently selected cart items.
  final List<CartItem>? directItems;

  const CheckoutScreen({super.key, this.directItems});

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

    return Scaffold(
      backgroundColor: background,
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
                    child: Responsive.isDesktop(context)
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
                                    _buildPaymentCard(),
                                    const SizedBox(height: 16),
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

                              // Order summary
                              _buildOrderSummary(selectedItems, subtotal),

                              const SizedBox(height: 12),

                              // Payment
                              _buildPaymentCard(),

                              const SizedBox(height: 12),

                              // Payment total
                              _buildPaymentSummary(
                                subtotal: subtotal,
                                shipping: shipping,
                                total: total,
                              ),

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

  // TRANSACTION METHOD (how the buyer receives the order)
  Widget _buildTransactionMethodCard(List<CartItem> items) {
    final canDeliver = _allSellersDeliver(items);
    final blockedSellers = _nonDeliveringSellers(items);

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
              'Transaction Method',
              style: TextStyle(
                fontWeight: FontWeight.w700,
                color: textDark,
                fontSize: 15,
              ),
            ),
            const SizedBox(height: 2),
            const Text(
              'Choose how you want to receive your order.',
              style: TextStyle(fontSize: 11.5, color: softText),
            ),
            const SizedBox(height: 5),

            _transactionOption(
              value: TransactionMethod.meetUp,
              title: 'Meet Up with Seller',
              subtitle: 'Agree on a meeting place with the seller through chat.',
              enabled: true,
            ),

            _transactionOption(
              value: TransactionMethod.pickup,
              title: 'Pick Up at Store',
              subtitle: _pickupSubtitle(items),
              enabled: true,
            ),

            _transactionOption(
              value: TransactionMethod.delivery,
              title: 'Delivery',
              subtitle: canDeliver
                  ? 'The seller delivers your order for ₱${deliveryFee.toStringAsFixed(2)}.'
                  : 'Delivery unavailable from ${blockedSellers.join(', ')}.',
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

  String _pickupSubtitle(List<CartItem> items) {
    final address = items
        .map((i) => i.product.sellerAddress)
        .firstWhere((a) => a.isNotEmpty, orElse: () => '');
    return address.isNotEmpty
        ? 'Collect your order at $address.'
        : 'Collect your order at the seller\'s store.';
  }

  Widget _transactionOption({
    required String value,
    required String title,
    required String subtitle,
    required bool enabled,
  }) {
    final isSelected = transactionMethod == value;

    return Opacity(
      opacity: enabled ? 1 : 0.55,
      child: RadioListTile<String>(
        value: value,
        groupValue: transactionMethod,
        contentPadding: EdgeInsets.zero,
        activeColor: darkGreen,
        dense: true,
        onChanged: (!enabled || _isPlacingOrder)
            ? null
            : (selected) {
                if (selected == null) return;
                setState(() => transactionMethod = selected);
              },
        title: Row(
          children: [
            Flexible(
              child: Text(
                title,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: isSelected ? FontWeight.w700 : FontWeight.w600,
                  color: textDark,
                ),
              ),
            ),
            if (!enabled) ...[
              const SizedBox(width: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: const Color(0xFFF1F1F1),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: const Text(
                  'Unavailable',
                  style: TextStyle(fontSize: 9.5, color: softText),
                ),
              ),
            ],
          ],
        ),
        subtitle: Text(
          subtitle,
          style: const TextStyle(fontSize: 11, color: softText),
        ),
      ),
    );
  }

  Widget _buildMeetUpDetails(List<CartItem> items) {
    return Padding(
      padding: const EdgeInsets.only(left: 4, right: 4, bottom: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: _meetupDetailsController,
            enabled: !_isPlacingOrder,
            maxLines: 2,
            style: const TextStyle(fontSize: 13),
            decoration: const InputDecoration(
              hintText: 'Preferred meeting place or time (optional)',
              hintStyle: TextStyle(fontSize: 12, color: softText),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              const Icon(Icons.chat_outlined, size: 15, color: darkGreen),
              const SizedBox(width: 6),
              const Expanded(
                child: Text(
                  'Coordinate the exact place and time with the seller in chat.',
                  style: TextStyle(fontSize: 11, color: softText),
                ),
              ),
              TextButton(
                onPressed: _isPlacingOrder ? null : () => _messageSeller(items),
                style: TextButton.styleFrom(
                  foregroundColor: darkGreen,
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: const Text(
                  'Message Seller',
                  style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700),
                ),
              ),
            ],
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
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: lightGreen,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Pickup Location',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: darkGreen,
            ),
          ),
          const SizedBox(height: 3),
          if (shop.isNotEmpty)
            Text(shop, style: const TextStyle(fontSize: 12, color: textDark)),
          if (address.isNotEmpty)
            Text(address, style: const TextStyle(fontSize: 11.5, color: softText)),
          if (phone.isNotEmpty)
            Text('Contact: $phone',
                style: const TextStyle(fontSize: 11.5, color: softText)),
        ],
      ),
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
            Row(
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

            // Delivery instructions — only collected for delivery orders.
            const SizedBox(height: 6),
            TextField(
              controller: _deliveryNotesController,
              enabled: !_isPlacingOrder,
              maxLines: 2,
              style: const TextStyle(fontSize: 13),
              decoration: const InputDecoration(
                hintText: 'Delivery notes / landmark (optional)',
                hintStyle: TextStyle(fontSize: 12, color: softText),
              ),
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
              'Delivery Location',
              style: TextStyle(
                fontWeight: FontWeight.w700,
                color: textDark,
                fontSize: 14,
              ),
            ),
            const SizedBox(height: 2),
            const Text(
              'Pin the exact drop-off point so the seller can find you.',
              style: TextStyle(fontSize: 11.5, color: softText),
            ),
            const SizedBox(height: 8),

            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: lightGreen,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('📍 ', style: TextStyle(fontSize: 14)),
                  Expanded(
                    child: location == null
                        ? const Text(
                            'No delivery location selected',
                            style: TextStyle(fontSize: 12.5, color: softText),
                          )
                        : Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                location.displayLabel,
                                style: const TextStyle(
                                  fontSize: 13,
                                  color: textDark,
                                  height: 1.35,
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                location.point.formattedCoordinates,
                                style: const TextStyle(
                                  fontSize: 11.5,
                                  color: softText,
                                ),
                              ),
                            ],
                          ),
                  ),
                ],
              ),
            ),

            const SizedBox(height: 10),

            SizedBox(
              width: double.infinity,
              height: 44,
              child: OutlinedButton.icon(
                onPressed:
                    _isPlacingOrder ? null : () => _selectDeliveryLocation(addresses),
                icon: const Icon(Icons.map_outlined, size: 18),
                label: Text(
                  location == null ? 'Select on Map' : 'Change Location',
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                style: OutlinedButton.styleFrom(
                  foregroundColor: darkGreen,
                  side: const BorderSide(color: darkGreen),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(13),
                  ),
                ),
              ),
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
                Flexible(
                  child: const Text(
                    'Merchandise Subtotal',
                    style: TextStyle(color: softText, fontSize: 13),
                  ),
                ),
                Flexible(
                  child: Text(
                    '₱${subtotal.toStringAsFixed(2)}',
                    style: const TextStyle(
                      color: textDark,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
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

    final itemTotal = item.unitPrice * item.quantity;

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
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: textDark,
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),

                if (product.sellerName.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    product.sellerName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: softText, fontSize: 11),
                  ),
                ],

                // Selected option (colour / size)
                if (item.variantLabel.isNotEmpty) ...[
                  const SizedBox(height: 3),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: lightGreen,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      item.variantLabel,
                      style: const TextStyle(
                        fontSize: 10.5,
                        color: darkGreen,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],

                const SizedBox(height: 3),

                Text(
                  'Qty: ${item.quantity} $unit  ·  ₱${item.unitPrice.toStringAsFixed(2)} each',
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

            // COD — the only supported method for now.
            RadioListTile<String>(
              value: PaymentMethod.cod,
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
                'Pay in cash when the transaction is completed.',
                style: TextStyle(fontSize: 11, color: softText),
              ),
            ),

            const Padding(
              padding: EdgeInsets.only(left: 2, bottom: 8),
              child: Text(
                'More payment options are coming soon.',
                style: TextStyle(fontSize: 10.5, color: softText),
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
    required double shipping,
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
              Flexible(
                child: const Text(
                  'Merchandise Subtotal',
                  style: TextStyle(color: softText, fontSize: 13),
                ),
              ),
              Flexible(
                child: Text(
                  '₱${subtotal.toStringAsFixed(2)}',
                  style: const TextStyle(color: textDark, fontSize: 13),
                ),
              ),
            ],
          ),

          const SizedBox(height: 7),

          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Flexible(
                child: Text(
                  _isDelivery ? 'Delivery Fee' : 'Delivery Fee (not applicable)',
                  style: const TextStyle(color: softText, fontSize: 13),
                ),
              ),
              Flexible(
                child: Text(
                  shipping > 0 ? '₱${shipping.toStringAsFixed(2)}' : '₱0.00',
                  style: const TextStyle(color: textDark, fontSize: 13),
                ),
              ),
            ],
          ),

          const SizedBox(height: 7),

          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Flexible(
                child: const Text(
                  'Transaction Method',
                  style: TextStyle(color: softText, fontSize: 13),
                ),
              ),
              Flexible(
                child: Text(
                  TransactionMethod.label(transactionMethod),
                  style: const TextStyle(
                    color: textDark,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),

          const Padding(
            padding: EdgeInsets.symmetric(vertical: 8),
            child: Divider(color: softBorder),
          ),

          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Flexible(
                child: const Text(
                  'Total Payment',
                  style: TextStyle(
                    color: textDark,
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              Flexible(
                child: Text(
                  '₱${total.toStringAsFixed(2)}',
                  style: const TextStyle(
                    color: darkGreen,
                    fontSize: 17,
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
            : () => _placeOrder(cart, addresses),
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
        'Delivery is unavailable from ${_nonDeliveringSellers(items).join(', ')}. '
        'Please choose meet up or store pickup.',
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
      _showMessage('Please select your delivery location before placing your order.');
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

      final estimatedDelivery = DateTime.now().add(const Duration(days: 2));

      Navigator.of(context).pushReplacement(
        MaterialPageRoute(
          builder: (_) => OrderConfirmationScreen(
            order: savedOrder,
            estimatedDelivery: estimatedDelivery,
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
