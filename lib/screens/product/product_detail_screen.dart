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
import '../../theme/app_colors.dart';
import '../../widgets/skeleton/skeleton.dart';
import '../../widgets/skeleton/skeleton_layouts.dart';
import '../../widgets/motion.dart';
import '../../utils/peso.dart';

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

  /// Matches the [ProductCard.heroTag] this page was opened from, so the
  /// card's photo flies into the first gallery photo.
  final Object? heroTag;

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
    this.heroTag,
  });

  @override
  State<ProductDetailScreen> createState() => _ProductDetailScreenState();
}

class _ProductDetailScreenState extends State<ProductDetailScreen> {

  /// Live seller rating, filled in once the Buyer Reviews section loads it.
  /// Falls back to whatever rating the calling screen passed in.
  SellerRatingSummary? _sellerRating;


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

  /// Opened with nothing but an id (e.g. from a notification) and the record
  /// is still on its way: show the page's skeleton rather than empty fields.
  /// Screens that open this page from a product card pass its data along, so
  /// they render straight away and never see the skeleton.
  bool get _showDetailSkeleton =>
      _isLoadingProduct &&
      _resolvedProduct == null &&
      widget.productName.isEmpty;

  /// Opened with nothing but an id and the record could not be fetched, so
  /// there is nothing true to show yet.
  bool get _showLoadError =>
      _loadFailed && _resolvedProduct == null && widget.productName.isEmpty;

  bool _loadFailed = false;

  // Display values. A notification opens this page with only an id, so every
  // field falls back to the fetched record; price, unit and stock prefer the
  // fetched record because it is the live one.
  String get _name => widget.productName.isNotEmpty
      ? widget.productName
      : (_resolvedProduct?.name ?? '');

  String get _unit {
    final live = _resolvedProduct?.unit?.trim() ?? '';
    return live.isNotEmpty ? live : widget.productUnit.trim();
  }

  String get _price {
    final resolved = _resolvedProduct;
    if (resolved != null && resolved.id > 0) {
      return formatPeso(resolved.currentEffectivePrice);
    }
    return widget.productPrice;
  }

  String get _stock {
    final resolved = _resolvedProduct;
    if (resolved != null && resolved.id > 0) {
      final qty = formatQuantity(resolved.quantity);
      return _unit.isEmpty ? '$qty in stock' : '$qty $_unit in stock';
    }
    return widget.stock;
  }

  int? get _sellerId => widget.sellerId ?? _resolvedProduct?.sellerId;

  String get _sellerName => widget.sellerName.isNotEmpty
      ? widget.sellerName
      : (_resolvedProduct?.sellerName ?? '');

  String get _sellerImage => widget.sellerImage.isNotEmpty
      ? widget.sellerImage
      : (_resolvedProduct?.sellerImage ?? '');

  String get _sellerLocation => widget.sellerLocation.isNotEmpty
      ? widget.sellerLocation
      : (_resolvedProduct?.sellerLocation ?? '');

  String get _sellerRatingText => widget.sellerRating.isNotEmpty
      ? widget.sellerRating
      : (_resolvedProduct?.sellerRating ?? '');

  String get _description => widget.productDescription.trim().isNotEmpty
      ? widget.productDescription
      : (_resolvedProduct?.description ?? '');

  Future<void> _loadFullProduct() async {
    final id = widget.productId ?? widget.product?.id;
    if (id == null || id <= 0) return;

    setState(() {
      _isLoadingProduct = true;
      _loadFailed = false;
    });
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
      if (mounted) {
        setState(() {
          _isLoadingProduct = false;
          _loadFailed = true;
        });
      }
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

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Divider(height: 22, color: AppColors.border),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: EdgeInsets.only(top: 1),
              child: Icon(Icons.location_on_outlined, size: 22, color: AppColors.primaryGreen),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                address.isNotEmpty ? address : 'Farm location',
                style: TextStyle(
                  fontSize: 14,
                  color: AppColors.primaryText,
                  height: 1.35,
                ),
              ),
            ),
          ],
        ),
        if (point != null) ...[
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: PressScale(child: OutlinedButton.icon(
              onPressed: () => _viewFarmOnMap(point, address),
              icon: const Icon(Icons.map_outlined, size: 22),
              label: const Text('View on map'),
            )),
          ),
        ],
      ],
    );
  }

  String get _farmAddress {
    final resolved = _resolvedProduct;
    final candidates = [
      resolved?.sellerAddress ?? '',
      resolved?.sellerLocation ?? '',
      _sellerLocation,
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
          sellerLabel:
              _sellerName.isNotEmpty ? _sellerName : 'Farm / Seller Location',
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
      category: '',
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

  // VISIT SELLER SHOP
  void _visitShop() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => SellerShopScreen(
          sellerId: _sellerId,
          sellerName: _sellerName,
          sellerLocation: _sellerLocation,
          sellerRating: _sellerRatingText,
          sellerImage: _sellerImage,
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
          sellerId: _sellerId,
          sellerName: _sellerName,
          shopName: _sellerName,
          sellerImage: _sellerImage,
          productId: widget.productId ?? _resolvedProduct?.id,
          productName: _name,
          productPrice: _price,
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
      return Center(
        child: Icon(Icons.image_outlined, size: 70, color: AppColors.secondaryText),
      );
    }

    final trimmed = path.trim();
    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      return Image.network(
        trimmed,
        frameBuilder: skeletonImageFrameBuilder,
        width: double.infinity,
        height: double.infinity,
        fit: BoxFit.cover,
        errorBuilder: (c, e, s) => Center(
          child: Icon(Icons.image_outlined, size: 70, color: AppColors.secondaryText),
        ),
      );
    }
    if (trimmed.startsWith('/media/') || trimmed.startsWith('media/')) {
      final url = trimmed.startsWith('/') ? '${ApiService.baseUrl}$trimmed' : '${ApiService.baseUrl}/$trimmed';
      return Image.network(
        url,
        frameBuilder: skeletonImageFrameBuilder,
        width: double.infinity,
        height: double.infinity,
        fit: BoxFit.cover,
        errorBuilder: (c, e, s) => Center(
          child: Icon(Icons.image_outlined, size: 70, color: AppColors.secondaryText),
        ),
      );
    }

    return Image.asset(
      trimmed,
      width: double.infinity,
      height: double.infinity,
      fit: BoxFit.cover,
      errorBuilder: (context, error, stackTrace) {
        return Center(
          child: Icon(Icons.image_outlined, size: 70, color: AppColors.secondaryText),
        );
      },
    );
  }

  /// Swipeable gallery for every photo of the product, with a counter, a
  /// thumbnail strip, and a tap-to-zoom full-screen viewer. Falls back to a
  /// single photo (or the placeholder) for products with none.
  Widget _buildProductImageGallery() {
    if (_showDetailSkeleton) return const SkeletonImage();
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
              child: index == 0 && widget.heroTag != null
                  ? Hero(
                      tag: widget.heroTag!,
                      child: _resolveProductImage(urls[index]),
                    )
                  : _resolveProductImage(urls[index]),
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
                color: AppColors.shadow.withValues(alpha: 0.54),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                '${_galleryIndex + 1} / ${urls.length}',
                style: TextStyle(color: AppColors.onPrimary, fontSize: 12, fontWeight: FontWeight.w600),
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
                        border: Border.all(color: isActive ? AppColors.surface : AppColors.onPrimary.withValues(alpha: 0.54), width: isActive ? 2 : 1),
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
    if (_sellerImage.isEmpty) {
      return Icon(
        Icons.person_outline,
        size: 25,
        color: AppColors.lightAccent,
      );
    }

    final trimmed = _sellerImage.trim();
    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      return ClipOval(
        child: Image.network(
          trimmed,
          frameBuilder: skeletonImageFrameBuilder,
          width: 44,
          height: 44,
          fit: BoxFit.cover,
          errorBuilder: (c, e, s) => Icon(
            Icons.person_outline,
            size: 25,
            color: AppColors.lightAccent,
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
          return Icon(
            Icons.person_outline,
            size: 25,
            color: AppColors.lightAccent,
          );
        },
      ),
    );
  }

  /// Opens the purchase options sheet (variants, quantity, Add to Cart / Buy Now).
  Future<void> _openPurchaseOptions() async {
    final product = _purchasableProduct;

    if (product.id <= 0) {
      _showMessage('This product is not for sale right now.');
      return;
    }
    if (!product.isAvailable) {
      _showMessage('This product is not available.');
      return;
    }

    final result = await ProductOptionsSheet.show(
      context,
      product,
    );
    if (result == null || !mounted) return;

    if (result.action == ProductSheetAction.addToCart) {
      ScaffoldMessenger.of(context)
        ..hideAppSnackBar()
        ..showAppSnackBar(
          SnackBar(
            behavior: SnackBarBehavior.floating,
            content: const Text('Added to cart'),
            action: SnackBarAction(
              label: 'View cart',
              textColor: AppColors.onPrimary,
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
      backgroundColor: AppColors.primaryBackground,

      // BOTTOM BUTTONS (Shown on mobile or embedded in right column on desktop)
      bottomNavigationBar: Responsive.isDesktop(context)
          ? null
          : SafeArea(
              top: false,
              child: Container(
                padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  border: Border(top: BorderSide(color: AppColors.border, width: 1)),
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
                  height: 60,
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    border: Border(
                      bottom: BorderSide(color: AppColors.border, width: 1),
                    ),
                  ),
                  child: Row(
                    children: [
                      IconButton(
                        onPressed: () => Navigator.pop(context),
                        tooltip: 'Back',
                        icon: Icon(
                          Icons.arrow_back_rounded,
                          size: 26,
                          color: AppColors.primaryGreen,
                        ),
                      ),

                      const SizedBox(width: 4),

                      Flexible(
                        child: Text(
                          'Product',
                          style: TextStyle(
                            fontSize: 19,
                            fontWeight: FontWeight.w700,
                            color: AppColors.primaryGreen,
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
                                    color: AppColors.elevatedSurface,
                                    borderRadius: BorderRadius.circular(16),
                                    border: Border.all(color: AppColors.border),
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
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      _buildProductInfoSection(),
                                      const SizedBox(height: 24),
                                      Divider(height: 1, color: AppColors.border),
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
                                  color: AppColors.elevatedSurface,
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
    if (_showDetailSkeleton) return const SkeletonActionButtons();
    if (_showLoadError) return const SizedBox.shrink();
    return Row(
      children: [
        // 💬 CHAT WITH SELLER — icon with a label so it is never a guess.
        Semantics(
          button: true,
          label: 'Chat with seller',
          excludeSemantics: true,
          child: InkWell(
            onTap: _chatWithSeller,
            borderRadius: BorderRadius.circular(14),
            child: Container(
              height: 52,
              width: 56,
              margin: const EdgeInsets.only(right: 8),
              decoration: BoxDecoration(
                color: AppColors.elevatedSurface,
                border: Border.all(color: AppColors.border, width: 1.5),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.chat_bubble_outline, color: AppColors.primaryGreen, size: 22),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      'Chat',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: AppColors.primaryGreen,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),

        Expanded(
          child: SizedBox(
            height: 52,
            child: PressScale(child: OutlinedButton(
              onPressed: _isLoadingProduct ? null : _openPurchaseOptions,
              style: OutlinedButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                side: BorderSide(color: AppColors.primaryGreen, width: 1.5),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  'Add to Cart',
                  style: TextStyle(
                    color: AppColors.primaryGreen,
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            )),
          ),
        ),

        const SizedBox(width: 8),

        Expanded(
          child: SizedBox(
            height: 52,
            child: PressScale(child: ElevatedButton(
              onPressed: _isLoadingProduct ? null : _openPurchaseOptions,
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.primaryGreen,
                foregroundColor: AppColors.onPrimary,
                elevation: 0,
                padding: const EdgeInsets.symmetric(horizontal: 6),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
              child: _isLoadingProduct
                  ? SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: AppColors.onPrimary,
                      ),
                    )
                  : const FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        'Buy Now',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
            )),
          ),
        ),
      ],
    );
  }

  Widget _buildProductInfoSection() {
    if (_showDetailSkeleton) return const SkeletonProductDetailInfo();
    if (_showLoadError) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 24),
        child: Column(
          children: [
            Icon(Icons.wifi_off_rounded, color: AppColors.warning, size: 40),
            const SizedBox(height: 8),
            Text(
              'Could not load this product.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 16, color: AppColors.primaryText),
            ),
            const SizedBox(height: 4),
            Text(
              'Check your connection, then try again.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 14, color: AppColors.secondaryText),
            ),
            const SizedBox(height: 12),
            ElevatedButton.icon(
              onPressed: _loadFullProduct,
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('Try again'),
            ),
          ],
        ),
      );
    }
    return Entrance(child: Column(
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
                    _name,
                    style: TextStyle(
                      fontSize: 21,
                      fontWeight: FontWeight.w700,
                      color: AppColors.primaryText,
                    ),
                  ),

                  const SizedBox(height: 6),

                  Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Flexible(
                        child: Text(
                          _price,
                          style: TextStyle(
                            color: AppColors.primaryGreen,
                            fontSize: 22,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),

                      const SizedBox(width: 5),

                      Flexible(
                        child: Padding(
                          padding: const EdgeInsets.only(bottom: 2),
                          child: Text(
                            _unit.isEmpty ? '' : '/ $_unit',
                            style: TextStyle(
                              color: AppColors.secondaryText,
                              fontSize: 14,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),

            // SELLER RATING — live once the reviews section reports it; before
            // that only a real rating passed in, and nothing when there is none.
            if (_sellerRating != null && _sellerRating!.hasReviews)
              RatingChip(summary: _sellerRating!, fontSize: 14)
            else if (_sellerRating == null && _sellerRatingText.isNotEmpty)
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  color: AppColors.elevatedSurface,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.star,
                      size: 17,
                      color: AppColors.warning,
                    ),
                    const SizedBox(width: 3),
                    Text(
                      _sellerRatingText,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: AppColors.primaryText,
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
          Wrap(
            spacing: 8,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              FreshnessBadge(product: _resolvedProduct!),
              Text(
                'AI photo check, not a safety guarantee',
                style: TextStyle(color: AppColors.secondaryText, fontSize: 12),
              ),
            ],
          ),
        ],

        const SizedBox(height: 13),

        // 🔥 BAGSAK PRESYO BANNER (only shown when active)
        if (_resolvedProduct != null && _resolvedProduct!.hasActiveBagsakPresyo)
          _buildBagsakPresyoBanner(_resolvedProduct!),

        // PRE-ORDER, NEW HARVEST, SCHEDULED SALE AND BULK PRICING
        if (_resolvedProduct != null) ProductOffersPanel(product: _resolvedProduct!),

        // SELLER CARD — who sells it, where the farm is, and the shop link.
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: AppColors.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 48,
                    height: 48,
                    decoration: BoxDecoration(
                      color: AppColors.elevatedSurface,
                      shape: BoxShape.circle,
                    ),
                    child: _buildSellerImage(),
                  ),

                  const SizedBox(width: 10),

                  Expanded(
                    child: Row(
                      children: [
                        Flexible(
                          child: Text(
                            _sellerName.isEmpty ? 'Seller' : _sellerName,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                              color: AppColors.primaryText,
                            ),
                          ),
                        ),
                        // Admin-verified seller; independent of any plan.
                        if (_resolvedProduct?.sellerIsVerified ?? false) ...[
                          const SizedBox(width: 6),
                          const VerifiedSellerBadge(compact: true),
                        ],
                      ],
                    ),
                  ),

                  const SizedBox(width: 8),

                  // 🏪 VISIT SHOP
                  PressScale(child: TextButton.icon(
                    onPressed: _visitShop,
                    style: TextButton.styleFrom(
                      backgroundColor: AppColors.primaryBackground,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    icon: const Icon(Icons.storefront_outlined, size: 20),
                    label: const Text('Shop'),
                  )),
                ],
              ),

              // FARM LOCATION
              _buildFarmLocation(),
            ],
          ),
        ),

        const SizedBox(height: 16),

        // STOCK — only when the seller's real stock is known.
        if (_stock.isNotEmpty) Row(
          children: [
            Icon(
              Icons.inventory_2_outlined,
              size: 22,
              color: AppColors.warning,
            ),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                _stock,
                style: TextStyle(
                  fontSize: 14,
                  color: AppColors.primaryText,
                ),
              ),
            ),
          ],
        ),

        // DESCRIPTION
        if (_description.trim().isNotEmpty) ...[
          const SizedBox(height: 18),

          Text(
            'About this product',
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w700,
              color: AppColors.primaryText,
            ),
          ),

          const SizedBox(height: 6),

          Text(
            _description,
            style: TextStyle(
              fontSize: 15,
              height: 1.5,
              color: AppColors.primaryText,
            ),
          ),
        ],

        // BUYER REVIEWS
        if (_sellerId != null && _sellerId! > 0) ...[
          const SizedBox(height: 22),
          Divider(height: 1, color: AppColors.border),
          const SizedBox(height: 18),
          SellerReviewsSection(
            sellerId: _sellerId!,
            shopName: _sellerName,
            onSummaryLoaded: (summary) {
              if (mounted) setState(() => _sellerRating = summary);
            },
          ),
        ],
      ],
    ));
  }

  Widget _buildBagsakPresyoBanner(Product product) {
    final unit = _unit;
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
        // Solid deep orange keeps white text readable (the old light-orange
        // gradient end was too pale for small text).
        color: AppColors.warning,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '🔥 Bagsak Presyo',
                  style: TextStyle(
                    color: AppColors.onStatus,
                    fontWeight: FontWeight.bold,
                    fontSize: 16,
                  ),
                ),
              ),
              if (discount.isNotEmpty)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    discount,
                    style: TextStyle(color: AppColors.warning, fontWeight: FontWeight.bold, fontSize: 14),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            crossAxisAlignment: WrapCrossAlignment.end,
            children: [
              // Bagsak Price
              Text(
                formatPesoPerUnit(bagsakPrice, unit),
                style: TextStyle(color: AppColors.onStatus, fontSize: 24, fontWeight: FontWeight.w800),
              ),
              // Original Price (strikethrough)
              Padding(
                padding: const EdgeInsets.only(bottom: 3),
                child: Text(
                  formatPeso(origPrice),
                  style: TextStyle(
                    color: AppColors.onStatus,
                    fontSize: 15,
                    decoration: TextDecoration.lineThrough,
                    decorationColor: AppColors.onStatus,
                  ),
                ),
              ),
            ],
          ),
          if (savings.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              'You save $savings',
              style: TextStyle(color: AppColors.onStatus, fontSize: 14, fontWeight: FontWeight.w600),
            ),
          ],
          if (reason.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              reason,
              style: TextStyle(color: AppColors.onStatus, fontSize: 13),
            ),
          ],
          if (expiresLabel != null) ...[
            const SizedBox(height: 6),
            Row(
              children: [
                Icon(Icons.timer_outlined, size: 18, color: AppColors.onStatus),
                const SizedBox(width: 4),
                Flexible(
                  child: Text(
                    expiresLabel,
                    style: TextStyle(color: AppColors.onStatus, fontSize: 13),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
