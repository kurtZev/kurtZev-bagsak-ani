import '../../widgets/product_offers_panel.dart';
import '../../widgets/subscription_widgets.dart';
import 'package:flutter/material.dart';
import '../../models/geo_point.dart';
import '../../models/product.dart';
import '../../models/review.dart';
import '../../services/api_service.dart';
import '../../services/product_service.dart';
import 'seller_shop_screen.dart';
import '../cart/cart_screen.dart';
import '../chat/chat_with_seller_screen.dart';
import '../chekout/checkout_screen.dart';
import '../location/location_map_view_screen.dart';
import '../../widgets/freshness_badge.dart';
import '../../widgets/product_options_sheet.dart';
import '../../widgets/product_image_gallery_viewer.dart';
import '../../widgets/responsive_layout.dart';
import '../../widgets/seller_reviews_section.dart';
import '../../widgets/star_rating.dart';
import 'package:bagsak_ani/widgets/app_snackbar.dart';

class ProductDetailScreen extends StatefulWidget {
  final int? productId;
  final int? sellerId;
  final String productName;
  final String productPrice;
  final String productUnit;
  final String productImage;

  final String sellerName;
  final String sellerLocation;
  final String sellerRating;
  final String sellerImage;

  final String productDescription;
  final String stock;

  /// Full Product object — used to display Bagsak Presyo banner and additional info.
  final Product? product;

  const ProductDetailScreen({
    super.key,
    this.productId,
    this.sellerId,
    this.productName = '',
    this.productPrice = '',
    this.productUnit = '',
    this.productImage = '',
    this.sellerName = '',
    this.sellerLocation = '',
    this.sellerRating = '',
    this.sellerImage = '',
    this.productDescription = '',
    this.stock = '',
    this.product,
  });

  @override
  State<ProductDetailScreen> createState() => _ProductDetailScreenState();
}

class _ProductDetailScreenState extends State<ProductDetailScreen> {
  int quantity = 1;

  /// Live seller rating, filled in once the Buyer Reviews section loads it.
  /// Falls back to whatever rating the calling screen passed in.
  SellerRatingSummary? _sellerRating;

  static const Color darkGreen = Color(0xFF194D20);
  static const Color lightGreen = Color(0xFFF4F8F4);
  static const Color borderGreen = Color(0xFFDCE8DC);
  static const Color textDark = Color(0xFF1F2D21);
  static const Color textGrey = Color(0xFF718071);

  /// Full product record (variants, stock, seller delivery capability). The
  /// screen can be opened from cards that only pass display strings, so it is
  /// refreshed from the API whenever a product id is available.
  Product? _resolvedProduct;
  bool _isLoadingProduct = false;

  final PageController _galleryController = PageController();
  int _galleryIndex = 0;

  @override
  void initState() {
    super.initState();
    _resolvedProduct = widget.product;
    _loadFullProduct();
  }

  Future<void> _loadFullProduct() async {
    final id = widget.productId ?? widget.product?.id;
    if (id == null || id <= 0) return;

    setState(() => _isLoadingProduct = true);
    try {
      final fetched = await productService.getProductDetail(id);
      if (mounted) {
        setState(() {
          _resolvedProduct = fetched;
          _isLoadingProduct = false;
        });
      }
    } catch (_) {
      // Keep whatever we were given; the options sheet still works offline.
      if (mounted) setState(() => _isLoadingProduct = false);
    }
  }

  @override
  void dispose() {
    _galleryController.dispose();
    super.dispose();
  }

  /// FARM LOCATION
  ///
  /// Shows the shop's town and, once the seller has pinned their farm, a
  /// button onto the shared read-only map. Only the marketplace-level location
  /// is shown — nothing private about the seller, and never a buyer's pin.
  Widget _buildFarmLocation() {
    final point = _resolvedProduct?.sellerLocationPoint;
    final address = _farmAddress;

    if (address.isEmpty && point == null) return const SizedBox.shrink();

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: lightGreen,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: borderGreen),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Farm Location',
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w700,
              color: textDark,
            ),
          ),
          const SizedBox(height: 5),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('📍 ', style: TextStyle(fontSize: 13)),
              Expanded(
                child: Text(
                  address.isNotEmpty
                      ? address
                      : point!.formattedCoordinates,
                  style: const TextStyle(
                    fontSize: 12,
                    color: textGrey,
                    height: 1.35,
                  ),
                ),
              ),
            ],
          ),
          if (point != null) ...[
            const SizedBox(height: 8),
            SizedBox(
              height: 38,
              child: OutlinedButton.icon(
                onPressed: () => _viewFarmOnMap(point, address),
                icon: const Icon(Icons.map_outlined, size: 16),
                label: const Text(
                  'View on Map',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                ),
                style: OutlinedButton.styleFrom(
                  foregroundColor: darkGreen,
                  side: const BorderSide(color: darkGreen),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(11),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  String get _farmAddress {
    final resolved = _resolvedProduct;
    final candidates = [
      resolved?.sellerAddress ?? '',
      resolved?.sellerLocation ?? '',
      widget.sellerLocation,
    ];
    return candidates.firstWhere((value) => value.trim().isNotEmpty,
        orElse: () => '');
  }

  void _viewFarmOnMap(GeoPoint point, String address) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => LocationMapViewScreen(
          title: 'Farm Location',
          sellerLocation: point,
          sellerLabel: widget.sellerName.isNotEmpty
              ? widget.sellerName
              : (_resolvedProduct?.sellerName ?? 'Farm / Seller Location'),
          sellerAddress: address,
        ),
      ),
    );
  }

  /// Product used for purchasing — falls back to the display values passed in.
  Product get _purchasableProduct {
    final resolved = _resolvedProduct;
    if (resolved != null && resolved.id > 0) return resolved;

    final cleanPrice = widget.productPrice.replaceAll(RegExp(r'[^0-9.]'), '');
    return Product(
      id: widget.productId ?? 0,
      name: widget.productName,
      sellerName: widget.sellerName,
      sellerId: widget.sellerId,
      sellerLocation: widget.sellerLocation,
      sellerRating: widget.sellerRating,
      sellerImage: widget.sellerImage,
      category: 'Vegetables',
      image: widget.productImage,
      price: double.tryParse(cleanPrice) ?? 0.0,
      quantity: double.tryParse(
            widget.stock.replaceAll(RegExp(r'[^0-9.]'), ''),
          ) ??
          0.0,
      unit: widget.productUnit,
      description: widget.productDescription,
    );
  }

  void increaseQuantity() {
    setState(() {
      quantity++;
    });
  }

  void decreaseQuantity() {
    if (quantity > 1) {
      setState(() {
        quantity--;
      });
    }
  }

  // VISIT SELLER SHOP
  void _visitShop() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => SellerShopScreen(
          sellerId: widget.sellerId,
          sellerName: widget.sellerName,
          sellerLocation: widget.sellerLocation,
          sellerRating: widget.sellerRating,
          sellerImage: widget.sellerImage,
        ),
      ),
    );
  }

  // CHAT WITH SELLER
  void _chatWithSeller() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => ChatWithSellerScreen(
          sellerId: widget.sellerId,
          sellerName: widget.sellerName,
          shopName: widget.sellerName,
          sellerImage: widget.sellerImage,
          productId: widget.productId,
          productName: widget.productName,
          productPrice: widget.productPrice,
          productImage: widget.productImage,
        ),
      ),
    );
  }


  // PRODUCT IMAGE
  /// Resolves one photo URL/path the same way the rest of the app does
  /// (absolute URL, `/media/` relative path, or a bundled asset) into a
  /// widget. Shared by the single-photo fallback and every gallery page.
  Widget _resolveProductImage(String path) {
    if (path.isEmpty) {
      return const Center(
        child: Icon(Icons.image_outlined, size: 70, color: Color(0xFFB7C4B7)),
      );
    }

    final trimmed = path.trim();
    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      return Image.network(
        trimmed,
        width: double.infinity,
        height: double.infinity,
        fit: BoxFit.cover,
        errorBuilder: (c, e, s) => const Center(
          child: Icon(Icons.image_outlined, size: 70, color: Color(0xFFB7C4B7)),
        ),
      );
    }
    if (trimmed.startsWith('/media/') || trimmed.startsWith('media/')) {
      final url = trimmed.startsWith('/') ? '${ApiService.baseUrl}$trimmed' : '${ApiService.baseUrl}/$trimmed';
      return Image.network(
        url,
        width: double.infinity,
        height: double.infinity,
        fit: BoxFit.cover,
        errorBuilder: (c, e, s) => const Center(
          child: Icon(Icons.image_outlined, size: 70, color: Color(0xFFB7C4B7)),
        ),
      );
    }

    return Image.asset(
      trimmed,
      width: double.infinity,
      height: double.infinity,
      fit: BoxFit.cover,
      errorBuilder: (context, error, stackTrace) {
        return const Center(
          child: Icon(Icons.image_outlined, size: 70, color: Color(0xFFB7C4B7)),
        );
      },
    );
  }

  /// Swipeable gallery for every photo of the product, with a counter, a
  /// thumbnail strip, and a tap-to-zoom full-screen viewer. Falls back to a
  /// single photo (or the placeholder) for products with none.
  Widget _buildProductImageGallery() {
    final urls = _purchasableProduct.galleryImageUrls;

    if (urls.isEmpty) {
      return _resolveProductImage('');
    }

    if (_galleryIndex >= urls.length) _galleryIndex = 0;

    return Stack(
      fit: StackFit.expand,
      children: [
        PageView.builder(
          controller: _galleryController,
          itemCount: urls.length,
          onPageChanged: (index) => setState(() => _galleryIndex = index),
          itemBuilder: (context, index) {
            return GestureDetector(
              onTap: () => ProductImageGalleryViewer.open(
                context,
                imageUrls: urls,
                initialIndex: index,
              ),
              child: _resolveProductImage(urls[index]),
            );
          },
        ),
        if (urls.length > 1) ...[
          Positioned(
            top: 10,
            right: 10,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: Colors.black54,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                '${_galleryIndex + 1} / ${urls.length}',
                style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600),
              ),
            ),
          ),
          Positioned(
            bottom: 10,
            left: 0,
            right: 0,
            child: SizedBox(
              height: 46,
              child: ListView.builder(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                itemCount: urls.length,
                itemBuilder: (context, index) {
                  final bool isActive = index == _galleryIndex;
                  return GestureDetector(
                    onTap: () => _galleryController.animateToPage(
                      index,
                      duration: const Duration(milliseconds: 250),
                      curve: Curves.easeOut,
                    ),
                    child: Container(
                      width: 40,
                      margin: const EdgeInsets.symmetric(horizontal: 3),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: isActive ? Colors.white : Colors.white54, width: isActive ? 2 : 1),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: _resolveProductImage(urls[index]),
                    ),
                  );
                },
              ),
            ),
          ),
        ],
      ],
    );
  }

  // SELLER IMAGE
  Widget _buildSellerImage() {
    if (widget.sellerImage.isEmpty) {
      return const Icon(
        Icons.person_outline,
        size: 25,
        color: Color(0xFF76A77B),
      );
    }

    final trimmed = widget.sellerImage.trim();
    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      return ClipOval(
        child: Image.network(
          trimmed,
          width: 44,
          height: 44,
          fit: BoxFit.cover,
          errorBuilder: (c, e, s) => const Icon(
            Icons.person_outline,
            size: 25,
            color: Color(0xFF76A77B),
          ),
        ),
      );
    }

    return ClipOval(
      child: Image.asset(
        trimmed,
        width: 44,
        height: 44,
        fit: BoxFit.cover,
        errorBuilder: (context, error, stackTrace) {
          return const Icon(
            Icons.person_outline,
            size: 25,
            color: Color(0xFF76A77B),
          );
        },
      ),
    );
  }

  /// Opens the purchase options sheet (variants, quantity, Add to Cart / Buy Now).
  Future<void> _openPurchaseOptions() async {
    final product = _purchasableProduct;

    if (product.id <= 0) {
      _showMessage('This product is not available for purchase right now.');
      return;
    }
    if (!product.isAvailable) {
      _showMessage('This product is currently unavailable.');
      return;
    }

    final result = await ProductOptionsSheet.show(
      context,
      product,
      initialQuantity: quantity,
    );
    if (result == null || !mounted) return;

    if (result.action == ProductSheetAction.addToCart) {
      ScaffoldMessenger.of(context)
        ..hideAppSnackBar()
        ..showAppSnackBar(
          SnackBar(
            behavior: SnackBarBehavior.floating,
            content: Text('Added ${result.quantity} x ${product.name} to your cart'),
            action: SnackBarAction(
              label: 'View Cart',
              textColor: Colors.white,
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const CartScreen()),
              ),
            ),
          ),
        );
      return;
    }

    // Buy Now — go straight to checkout with a temporary selection that is
    // never written to the cart.
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => CheckoutScreen(directItems: [result.item]),
      ),
    );
  }

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideAppSnackBar()
      ..showAppSnackBar(
        SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
      );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.white,

      // BOTTOM BUTTONS (Shown on mobile or embedded in right column on desktop)
      bottomNavigationBar: Responsive.isDesktop(context)
          ? null
          : SafeArea(
              top: false,
              child: Container(
                padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
                decoration: const BoxDecoration(
                  color: Colors.white,
                  border: Border(top: BorderSide(color: Color(0xFFE7EDE7), width: 1)),
                ),
                child: _buildActionButtonsRow(),
              ),
            ),

      // BODY
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1150),
            child: Column(
              children: [
                // TOP BAR
                Container(
                  height: 58,
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(horizontal: 18),
                  decoration: const BoxDecoration(
                    color: Colors.white,
                    border: Border(
                      bottom: BorderSide(color: Color(0xFFE5EBE5), width: 1),
                    ),
                  ),
                  child: Row(
                    children: [
                      GestureDetector(
                        onTap: () {
                          Navigator.pop(context);
                        },
                        child: const Icon(
                          Icons.arrow_back_ios_new,
                          size: 18,
                          color: darkGreen,
                        ),
                      ),

                      const SizedBox(width: 18),

                      Flexible(
                        child: const Text(
                          'Product Details',
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                            color: darkGreen,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),

                // CONTENT
                Expanded(
                  child: SingleChildScrollView(
                    physics: const BouncingScrollPhysics(),
                    padding: Responsive.isDesktop(context)
                        ? const EdgeInsets.all(28)
                        : EdgeInsets.zero,
                    child: Responsive.isDesktop(context)
                        ? Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              // LEFT COLUMN: Product Image
                              Expanded(
                                flex: 5,
                                child: Container(
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFF2F5F2),
                                    borderRadius: BorderRadius.circular(16),
                                    border: Border.all(color: borderGreen),
                                  ),
                                  clipBehavior: Clip.antiAlias,
                                  child: AspectRatio(
                                    aspectRatio: 1.15,
                                    child: _buildProductImageGallery(),
                                  ),
                                ),
                              ),

                              const SizedBox(width: 32),

                              // RIGHT COLUMN: Details & Actions
                              Expanded(
                                flex: 6,
                                child: Container(
                                  padding: const EdgeInsets.all(24),
                                  decoration: BoxDecoration(
                                    color: Colors.white,
                                    borderRadius: BorderRadius.circular(16),
                                    border: Border.all(color: borderGreen),
                                    boxShadow: const [
                                      BoxShadow(
                                        color: Color(0x0A000000),
                                        blurRadius: 10,
                                        offset: Offset(0, 4),
                                      ),
                                    ],
                                  ),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      _buildProductInfoSection(),
                                      const SizedBox(height: 24),
                                      const Divider(height: 1, color: Color(0xFFE7EDE7)),
                                      const SizedBox(height: 24),
                                      _buildActionButtonsRow(),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          )
                        : Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              // PRODUCT IMAGE
                              AspectRatio(
                                aspectRatio: 1.35,
                                child: Container(
                                  width: double.infinity,
                                  color: const Color(0xFFF2F5F2),
                                  child: _buildProductImageGallery(),
                                ),
                              ),

                              Padding(
                                padding: const EdgeInsets.fromLTRB(16, 15, 16, 24),
                                child: _buildProductInfoSection(),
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

  Widget _buildActionButtonsRow() {
    return Row(
      children: [
        // CHAT WITH SELLER
        InkWell(
          onTap: _chatWithSeller,
          borderRadius: BorderRadius.circular(14),
          child: Container(
            height: 48,
            width: 48,
            margin: const EdgeInsets.only(right: 10),
            decoration: BoxDecoration(
              color: const Color(0xFFF0F6F1),
              border: Border.all(color: const Color(0xFFD9E5DC), width: 1.5),
              borderRadius: BorderRadius.circular(14),
            ),
            child: const Icon(
              Icons.chat_outlined,
              color: darkGreen,
              size: 20,
            ),
          ),
        ),

        Expanded(
          child: SizedBox(
            height: 48,
            child: OutlinedButton(
              onPressed: _isLoadingProduct ? null : _openPurchaseOptions,
              style: OutlinedButton.styleFrom(
                side: const BorderSide(color: darkGreen, width: 1.5),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
              child: const Text(
                'Add to Cart',
                style: TextStyle(
                  color: darkGreen,
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
        ),

        const SizedBox(width: 10),

        Expanded(
          child: SizedBox(
            height: 48,
            child: ElevatedButton(
              onPressed: _isLoadingProduct ? null : _openPurchaseOptions,
              style: ElevatedButton.styleFrom(
                backgroundColor: darkGreen,
                foregroundColor: Colors.white,
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
              child: _isLoadingProduct
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : const Text(
                      'Buy Now',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildProductInfoSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // PRODUCT NAME
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    widget.productName.isEmpty ? 'Product' : widget.productName,
                    style: const TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                      color: textDark,
                    ),
                  ),

                  const SizedBox(height: 7),

                  Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Flexible(
                        child: Text(
                          widget.productPrice.isEmpty ? '₱—' : widget.productPrice,
                          style: const TextStyle(
                            color: darkGreen,
                            fontSize: 19,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),

                      const SizedBox(width: 5),

                      Flexible(
                        child: Text(
                          widget.productUnit.isEmpty ? '' : '/ ${widget.productUnit}',
                          style: const TextStyle(
                            color: textGrey,
                            fontSize: 12,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),

            // SELLER RATING — live once the reviews section reports it
            _sellerRating != null
                ? RatingChip(summary: _sellerRating!, fontSize: 11)
                : Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF5F8F5),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.star,
                          size: 13,
                          color: Color(0xFFE7B93D),
                        ),
                        const SizedBox(width: 3),
                        Text(
                          widget.sellerRating.isEmpty ? '—' : widget.sellerRating,
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: textDark,
                          ),
                        ),
                      ],
                    ),
                  ),
          ],
        ),

        // ✓ AI FRESHNESS BADGE (only while the 24-hour verification is active)
        if (_resolvedProduct != null && _resolvedProduct!.hasActiveFreshVerification) ...[
          const SizedBox(height: 10),
          Row(
            children: [
              FreshnessBadge(product: _resolvedProduct!),
              const SizedBox(width: 8),
              const Flexible(
                child: Text(
                  'AI visual check · not a food-safety guarantee',
                  style: TextStyle(color: textGrey, fontSize: 10.5),
                ),
              ),
            ],
          ),
        ],

        const SizedBox(height: 13),

        // 🔥 BAGSAK PRESYO BANNER (only shown when active)
        if (widget.product != null && widget.product!.hasActiveBagsakPresyo)
          _buildBagsakPresyoBanner(widget.product!),

        // PRE-ORDER, NEW HARVEST, SCHEDULED SALE AND BULK PRICING
        if (_resolvedProduct != null) ProductOffersPanel(product: _resolvedProduct!),

        // SELLER CARD
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: borderGreen),
          ),
          child: Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: const BoxDecoration(
                  color: Color(0xFFEAF1EA),
                  shape: BoxShape.circle,
                ),
                child: _buildSellerImage(),
              ),

              const SizedBox(width: 10),

              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            widget.sellerName.isEmpty ? 'Seller' : widget.sellerName,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: textDark,
                            ),
                          ),
                        ),
                        // Admin-verified seller; independent of any plan.
                        if (_resolvedProduct?.sellerIsVerified ?? false) ...[
                          const SizedBox(width: 6),
                          const VerifiedSellerBadge(),
                        ],
                      ],
                    ),

                    const SizedBox(height: 3),

                    Text(
                      widget.sellerLocation.isEmpty
                          ? 'Benguet, Philippines'
                          : widget.sellerLocation,
                      style: const TextStyle(
                        fontSize: 11,
                        color: textGrey,
                      ),
                    ),
                  ],
                ),
              ),

              // VISIT SHOP
              GestureDetector(
                onTap: _visitShop,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 9,
                  ),
                  decoration: BoxDecoration(
                    color: lightGreen,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Text(
                    'Visit Shop',
                    style: TextStyle(
                      color: darkGreen,
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),

        const SizedBox(height: 12),

        // FARM LOCATION
        _buildFarmLocation(),

        const SizedBox(height: 14),

        // STOCK
        Row(
          children: [
            const Icon(
              Icons.inventory_2_outlined,
              size: 17,
              color: Color(0xFF9A7040),
            ),
            const SizedBox(width: 7),
            Text(
              widget.stock.isEmpty ? 'In stock' : widget.stock,
              style: const TextStyle(
                fontSize: 12,
                color: textGrey,
              ),
            ),
          ],
        ),

        const SizedBox(height: 15),

        // DESCRIPTION
        const Text(
          'Description',
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w700,
            color: textDark,
          ),
        ),

        const SizedBox(height: 7),

        Text(
          widget.productDescription.isEmpty
              ? 'Fresh harvest directly from local farmers.'
              : widget.productDescription,
          style: const TextStyle(
            fontSize: 12,
            height: 1.5,
            color: textGrey,
          ),
        ),

        const SizedBox(height: 17),

        // QUANTITY
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text(
              'Quantity',
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                color: textDark,
              ),
            ),

            Container(
              height: 34,
              padding: const EdgeInsets.symmetric(
                horizontal: 5,
              ),
              decoration: BoxDecoration(
                color: const Color(0xFFF5F8F5),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                children: [
                  GestureDetector(
                    onTap: decreaseQuantity,
                    child: const Icon(
                      Icons.remove,
                      size: 17,
                      color: darkGreen,
                    ),
                  ),

                  const SizedBox(width: 12),

                  Text(
                    '$quantity',
                    style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      color: textDark,
                    ),
                  ),

                  const SizedBox(width: 12),

                  GestureDetector(
                    onTap: increaseQuantity,
                    child: const Icon(
                      Icons.add,
                      size: 17,
                      color: darkGreen,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),

        // BUYER REVIEWS
        if (widget.sellerId != null && widget.sellerId! > 0) ...[
          const SizedBox(height: 22),
          const Divider(height: 1, color: Color(0xFFE7EDE7)),
          const SizedBox(height: 18),
          SellerReviewsSection(
            sellerId: widget.sellerId!,
            shopName: widget.sellerName,
            onSummaryLoaded: (summary) {
              if (mounted) setState(() => _sellerRating = summary);
            },
          ),
        ],
      ],
    );
  }

  Widget _buildBagsakPresyoBanner(Product product) {
    final unit = widget.productUnit.isNotEmpty ? widget.productUnit : 'kg';
    final origPrice = product.originalPrice ?? product.price;
    final bagsakPrice = product.bagsakPrice!;
    final discount = product.discountPercentString;
    final savings = product.savingsAmountString;
    final reason = product.bagsakReason;
    final expiresLabel = product.bagsakExpiresFormatted;

    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFFE65100), Color(0xFFFF8F00)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Text('🔥', style: TextStyle(fontSize: 18)),
              const SizedBox(width: 6),
              const Text(
                'BAGSAK PRESYO — SURPLUS OFFER',
                style: TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.bold,
                  fontSize: 12,
                  letterSpacing: 0.5,
                ),
              ),
              if (discount.isNotEmpty) ...[
                const Spacer(),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                  decoration: BoxDecoration(
                    color: Colors.white24,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    discount,
                    style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 11),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 10),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              // Bagsak Price
              Text(
                '₱${bagsakPrice.toStringAsFixed(0)}/$unit',
                style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w800),
              ),
              const SizedBox(width: 8),
              // Original Price (strikethrough)
              Padding(
                padding: const EdgeInsets.only(bottom: 2),
                child: Text(
                  '₱${origPrice.toStringAsFixed(0)}/$unit',
                  style: const TextStyle(
                    color: Colors.white70,
                    fontSize: 13,
                    decoration: TextDecoration.lineThrough,
                    decorationColor: Colors.white70,
                  ),
                ),
              ),
            ],
          ),
          if (savings.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              'You save $savings',
              style: const TextStyle(color: Colors.white, fontSize: 11),
            ),
          ],
          const SizedBox(height: 8),
          // Reason chip
          if (reason.isNotEmpty)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: Colors.white24,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                '📦 Reason: $reason',
                style: const TextStyle(color: Colors.white, fontSize: 11),
              ),
            ),
          if (expiresLabel != null) ...[
            const SizedBox(height: 6),
            Row(
              children: [
                const Icon(Icons.timer_outlined, size: 13, color: Colors.white70),
                const SizedBox(width: 4),
                Text(
                  expiresLabel,
                  style: const TextStyle(color: Colors.white70, fontSize: 11),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
