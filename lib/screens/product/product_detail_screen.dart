import 'package:bagsak_ani/utils/stock_label.dart';
import 'package:bagsak_ani/widgets/farm_info_lines.dart';
import '../../widgets/product_offers_panel.dart';
import '../../widgets/subscription_widgets.dart';
import 'package:flutter/material.dart';

import '../../services/read_aloud/read_aloud_service.dart';
import '../../widgets/freshness_fact_chip.dart';
import '../../widgets/read_aloud_button.dart';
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

import 'package:bagsak_ani/theme/app_tokens.dart';
import 'package:bagsak_ani/widgets/state_view.dart';
import 'package:bagsak_ani/localization/l10n.dart';
import '../../widgets/app_back_button.dart';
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

  /// What the speaker button reads: name, price per unit, freshness, seller.
  List<SpeechPart> _speech() {
    final p = _resolvedProduct;
    final fresh = p == null ? null : freshnessFactText(p);
    return [
      if (_name.isNotEmpty) TextPart('$_name.'),
      if (p != null && p.id > 0) ...[
        PhrasePart('product.price', (s) => s.readAloudPrice),
        PesoPart(p.currentEffectivePrice),
        if (_unit.isNotEmpty) ...[
          PhrasePart('product.per', (s) => s.readAloudPer),
          TextPart('$_unit.'),
        ],
      ],
      if (fresh != null) TextPart('$fresh.'),
      if (_sellerName.isNotEmpty) ...[
        PhrasePart('product.seller', (s) => s.readAloudSeller),
        TextPart(_sellerName),
      ],
    ];
  }

  String get _stock {
    final resolved = _resolvedProduct;
    if (resolved != null && resolved.id > 0) return stockLabel(resolved);
    return widget.stock;
  }

  /// Opened directly (cart, old order, shared link) but sold out: the page
  /// shows "Sold out" and there is nothing to add to the cart.
  bool get _soldOut {
    final resolved = _resolvedProduct;
    return resolved != null && resolved.id > 0 && resolved.isSoldOut;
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
            SizedBox(width: AppSpace.sm),
            Expanded(
              child: Text(
                address.isNotEmpty ? address : l10n.farmLocation,
                style: TextStyle(
                  fontSize: AppTextSize.body,
                  color: AppColors.primaryText,
                  height: 1.35,
                ),
              ),
            ),
          ],
        ),
        if (point != null) ...[
          SizedBox(height: AppSpace.md),
          SizedBox(
            width: double.infinity,
            child: PressScale(child: OutlinedButton.icon(
              onPressed: () => _viewFarmOnMap(point, address),
              icon: const Icon(Icons.map_outlined, size: 22),
              label: Text(l10n.viewOnMap),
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
          title: l10n.farmLocation2,
          sellerLocation: point,
          sellerLabel:
              _sellerName.isNotEmpty ? _sellerName : l10n.farmSellerLocation,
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
              padding: const EdgeInsets.symmetric(horizontal: AppSpace.md, vertical: AppSpace.xs),
              decoration: BoxDecoration(
                color: AppColors.shadow.withValues(alpha: 0.54),
                borderRadius: BorderRadius.circular(AppRadius.md),
              ),
              child: Text(
                '${_galleryIndex + 1} / ${urls.length}',
                style: TextStyle(color: AppColors.onPrimary, fontSize: AppTextSize.caption, fontWeight: FontWeight.w600),
              ),
            ),
          ),
          Positioned(
            bottom: 10,
            left: 0,
            right: 0,
            child: SizedBox(
              height: 52,
              child: ListView.builder(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: AppSpace.md),
                itemCount: urls.length,
                itemBuilder: (context, index) {
                  final bool isActive = index == _galleryIndex;
                  return Semantics(
                    button: true,
                    selected: isActive,
                    label: l10n.photoOf(index + 1, urls.length),
                    excludeSemantics: true,
                    child: GestureDetector(
                    onTap: () => _galleryController.animateToPage(
                      index,
                      duration: const Duration(milliseconds: 250),
                      curve: Curves.easeOut,
                    ),
                    child: Container(
                      width: 48,
                      margin: const EdgeInsets.symmetric(horizontal: AppSpace.xs),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(AppRadius.sm),
                        border: Border.all(color: isActive ? AppColors.surface : AppColors.onPrimary.withValues(alpha: 0.54), width: isActive ? 2 : 1),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: _resolveProductImage(urls[index]),
                    ),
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
        color: AppColors.primaryGreen,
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
            color: AppColors.primaryGreen,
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
            color: AppColors.primaryGreen,
          );
        },
      ),
    );
  }

  /// Opens the purchase options sheet (variants, quantity, Add to Cart / Buy Now).
  Future<void> _openPurchaseOptions() async {
    final product = _purchasableProduct;

    if (product.id <= 0) {
      _showMessage(l10n.thisProductIsNotForSale);
      return;
    }
    if (!product.isAvailable) {
      _showMessage(l10n.thisProductIsNotAvailable);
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
            content: Text(l10n.addedToCart),
            action: SnackBarAction(
              label: l10n.viewCart,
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
                padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.lg, AppSpace.lg, AppSpace.lg),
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
                  padding: const EdgeInsets.symmetric(horizontal: AppSpace.xs),
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    border: Border(
                      bottom: BorderSide(color: AppColors.border, width: 1),
                    ),
                  ),
                  child: Row(
                    children: [
                      const AppBackButton(),

                      const SizedBox(width: AppSpace.xs),

                      Expanded(
                        child: Text(
                          l10n.product,
                          style: context.text.titleLarge!.copyWith(
                            color: AppColors.primaryGreen,
                          ),
                        ),
                      ),
                      ReadAloudButton(parts: _speech),
                    ],
                  ),
                ),

                // CONTENT
                Expanded(
                  child: SingleChildScrollView(
                    padding: Responsive.isDesktop(context)
                        ? const EdgeInsets.all(AppSpace.xl)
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
                                    borderRadius: BorderRadius.circular(AppRadius.lg),
                                    border: Border.all(color: AppColors.border),
                                  ),
                                  clipBehavior: Clip.antiAlias,
                                  child: AspectRatio(
                                    aspectRatio: 1.15,
                                    child: _buildProductImageGallery(),
                                  ),
                                ),
                              ),

                              const SizedBox(width: AppSpace.xxl),

                              // RIGHT COLUMN: Details & Actions
                              Expanded(
                                flex: 6,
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
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      _buildProductInfoSection(),
                                      const SizedBox(height: AppSpace.xl),
                                      Divider(height: 1, color: AppColors.border),
                                      const SizedBox(height: AppSpace.xl),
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
                                padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.lg, AppSpace.lg, AppSpace.xl),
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
          label: l10n.chatWithSeller,
          excludeSemantics: true,
          child: InkWell(
            onTap: _chatWithSeller,
            borderRadius: BorderRadius.circular(AppRadius.lg),
            child: Container(
              height: 52,
              width: 56,
              margin: const EdgeInsets.only(right: AppSpace.sm),
              decoration: BoxDecoration(
                color: AppColors.elevatedSurface,
                border: Border.all(color: AppColors.border, width: 1.5),
                borderRadius: BorderRadius.circular(AppRadius.lg),
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.chat_bubble_outline, color: AppColors.primaryGreen, size: 22),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      l10n.chat,
                      style: TextStyle(
                        fontSize: AppTextSize.caption,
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
            child: PressScale(child: OutlinedButton(
              key: const Key('product-add-to-cart'),
              onPressed: (_isLoadingProduct || _soldOut) ? null : _openPurchaseOptions,
              style: OutlinedButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: AppSpace.sm),
                side: BorderSide(color: AppColors.primaryGreen, width: 1.5),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(AppRadius.lg),
                ),
              ),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  _soldOut ? l10n.stockSoldOut : l10n.addToCart3,
                  style: TextStyle(
                    color: _soldOut ? AppColors.secondaryText : AppColors.primaryGreen,
                    fontSize: AppTextSize.body,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            )),
          ),
        ),

        const SizedBox(width: AppSpace.sm),

        Expanded(
          child: SizedBox(
            child: PressScale(child: ElevatedButton(
              key: const Key('product-buy-now'),
              onPressed: (_isLoadingProduct || _soldOut) ? null : _openPurchaseOptions,
              style: ElevatedButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: AppSpace.sm),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(AppRadius.lg),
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
                  : FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        l10n.buyNow,
                        style: TextStyle(
                          fontSize: AppTextSize.body,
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
      return StateView.offline(
        title: l10n.couldNotLoadThisProduct,
        onAction: _loadFullProduct,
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
                  Text(_name, style: context.text.titleLarge),

                  const SizedBox(height: AppSpace.sm),

                  Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Flexible(
                        child: Text(
                          _price,
                          style: context.text.headlineSmall!.copyWith(
                            color: AppColors.primaryGreen,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),

                      const SizedBox(width: AppSpace.xs),

                      Flexible(
                        child: Padding(
                          padding: const EdgeInsets.only(bottom: AppSpace.xxs),
                          child: Text(
                            _unit.isEmpty ? '' : '/ $_unit',
                            style: TextStyle(
                              color: AppColors.secondaryText,
                              fontSize: AppTextSize.body,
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
              RatingChip(summary: _sellerRating!, fontSize: AppTextSize.body)
            else if (_sellerRating == null && _sellerRatingText.isNotEmpty)
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpace.sm,
                  vertical: AppSpace.xs,
                ),
                decoration: BoxDecoration(
                  color: AppColors.elevatedSurface,
                  borderRadius: BorderRadius.circular(AppRadius.sm),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.star,
                      size: 17,
                      color: AppColors.warning,
                    ),
                    const SizedBox(width: AppSpace.xs),
                    Text(
                      _sellerRatingText,
                      style: context.text.titleSmall,
                    ),
                  ],
                ),
              ),
          ],
        ),

        // AI FRESHNESS: "75% Fresh" and the assessment, only with a current scan.
        if (_resolvedProduct != null && _resolvedProduct!.hasFreshnessBadge) ...[
          const SizedBox(height: AppSpace.md),
          FreshnessBadge.forProduct(_resolvedProduct!, size: FreshnessBadgeSize.large),
          const SizedBox(height: AppSpace.md),
          FreshnessAssessmentCard(product: _resolvedProduct!),
        ],

        // HARVEST: "Harvested yesterday", shown, not only read aloud.
        if (_resolvedProduct != null && freshnessFactText(_resolvedProduct!) != null) ...[
          const SizedBox(height: AppSpace.md),
          FreshnessFactChip(product: _resolvedProduct!, large: true),
        ],

        // MARKET COMPARE: what the same goods cost at the market today (DA).
        if (_resolvedProduct?.marketPrice != null && _resolvedProduct?.marketSave != null) ...[
          const SizedBox(height: AppSpace.md),
          Container(
            key: const ValueKey('market-compare'),
            width: double.infinity,
            padding: const EdgeInsets.all(AppSpace.md),
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.primaryContainer,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: [
                Icon(Icons.savings_outlined, color: Theme.of(context).colorScheme.onPrimaryContainer),
                const SizedBox(width: AppSpace.sm),
                Expanded(
                  child: Text(
                    l10n.productMarketCompare(formatPeso(_resolvedProduct!.marketPrice!),
                        _resolvedProduct!.marketUnit ?? '', formatPeso(_resolvedProduct!.marketSave!)),
                    style: Theme.of(context).textTheme.bodyLarge?.copyWith(fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            ),
          ),
        ],

        // CONDITION NOTE: the farmer's honest words about the goods.
        if ((_resolvedProduct?.conditionNote ?? '').isNotEmpty) ...[
          const SizedBox(height: AppSpace.md),
          Text(
            l10n.productConditionNote(_resolvedProduct!.conditionNote),
            key: const ValueKey('condition-note'),
            style: Theme.of(context).textTheme.bodyMedium,
          ),
        ],

        const SizedBox(height: AppSpace.md),

        // 🔥 BAGSAK PRESYO BANNER (only shown when active)
        if (_resolvedProduct != null && _resolvedProduct!.hasActiveBagsakPresyo)
          _buildBagsakPresyoBanner(_resolvedProduct!),

        // PRE-ORDER, NEW HARVEST, SCHEDULED SALE AND BULK PRICING
        if (_resolvedProduct != null) ProductOffersPanel(product: _resolvedProduct!),

        // SELLER CARD — who sells it, where the farm is, and the shop link.
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(AppSpace.md),
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(AppRadius.lg),
            border: Border.all(color: AppColors.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: InkWell(
                      onTap: _visitShop,
                      borderRadius: BorderRadius.circular(AppRadius.md),
                      child: Row(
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
                          const SizedBox(width: AppSpace.md),
                          Expanded(
                            child: Row(
                              children: [
                                Flexible(
                                  child: Text(
                                    _sellerName.isEmpty ? l10n.seller : _sellerName,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: AppTextSize.body,
                                      fontWeight: FontWeight.w700,
                                      color: AppColors.primaryText,
                                    ),
                                  ),
                                ),
                                // Admin-verified seller; independent of any plan.
                                if (_resolvedProduct?.sellerIsVerified ?? false) ...[
                                  const SizedBox(width: AppSpace.sm),
                                  const VerifiedSellerBadge(compact: true),
                                ],
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),

                  const SizedBox(width: AppSpace.sm),

                  // 🏪 VISIT SHOP. With large text only the shop icon (named for
                  // screen readers), so the farm's name keeps its room.
                  if (MediaQuery.textScalerOf(context).scale(10) > 13)
                    IconButton.filledTonal(
                      onPressed: _visitShop,
                      tooltip: l10n.shop,
                      icon: const Icon(Icons.storefront_outlined),
                    )
                  else
                  PressScale(child: TextButton.icon(
                    onPressed: _visitShop,
                    style: TextButton.styleFrom(
                      backgroundColor: AppColors.primaryBackground,
                      padding: const EdgeInsets.symmetric(horizontal: AppSpace.md),
                    ),
                    icon: const Icon(Icons.storefront_outlined, size: 20),
                    label: Text(l10n.shop),
                  )),
                ],
              ),

              // FARM LOCATION
              _buildFarmLocation(),

              // DELIVERY DAYS — only when the farmer set them.
              if ((_resolvedProduct?.sellerDeliverySchedule ?? '').isNotEmpty) ...[
                const SizedBox(height: AppSpace.md),
                DeliveryScheduleLine(text: _resolvedProduct!.sellerDeliverySchedule),
              ],
            ],
          ),
        ),

        const SizedBox(height: AppSpace.lg),

        // STOCK — only when the seller's real stock is known.
        if (_stock.isNotEmpty) Row(
          children: [
            Icon(
              Icons.inventory_2_outlined,
              size: 22,
              color: AppColors.warning,
            ),
            const SizedBox(width: AppSpace.sm),
            Flexible(
              child: Text(
                _stock,
                style: context.text.bodyMedium,
              ),
            ),
          ],
        ),

        // DESCRIPTION
        if (_description.trim().isNotEmpty) ...[
          const SizedBox(height: AppSpace.lg),

          Text(
            l10n.aboutThisProduct,
            style: context.text.titleMedium,
          ),

          const SizedBox(height: AppSpace.sm),

          Text(
            _description,
            style: TextStyle(
              fontSize: AppTextSize.body,
              height: 1.5,
              color: AppColors.primaryText,
            ),
          ),
        ],

        // BUYER REVIEWS
        if (_sellerId != null && _sellerId! > 0) ...[
          const SizedBox(height: AppSpace.xl),
          Divider(height: 1, color: AppColors.border),
          const SizedBox(height: AppSpace.lg),
          SellerReviewsSection(
            sellerId: _sellerId!,
            shopName: _sellerName,
            // Only this listing's own reviews - never the shop's others.
            productId: widget.productId ?? _resolvedProduct?.id,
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
      margin: const EdgeInsets.only(bottom: AppSpace.lg),
      padding: const EdgeInsets.all(AppSpace.lg),
      decoration: BoxDecoration(
        // Solid deep orange keeps white text readable (the old light-orange
        // gradient end was too pale for small text).
        color: AppColors.warning,
        borderRadius: BorderRadius.circular(AppRadius.lg),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.local_fire_department_rounded, color: AppColors.onStatus, size: 22),
              const SizedBox(width: AppSpace.xs),
              Expanded(
                child: Text(
                  'Bagsak Presyo',
                  style: TextStyle(
                    color: AppColors.onStatus,
                    fontWeight: FontWeight.bold,
                    fontSize: AppTextSize.bodyLarge,
                  ),
                ),
              ),
              if (discount.isNotEmpty)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: AppSpace.sm, vertical: AppSpace.xs),
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    borderRadius: BorderRadius.circular(AppRadius.sm),
                  ),
                  child: Text(
                    discount,
                    style: TextStyle(color: AppColors.warning, fontWeight: FontWeight.bold, fontSize: AppTextSize.body),
                  ),
                ),
            ],
          ),
          const SizedBox(height: AppSpace.sm),
          Wrap(
            spacing: 8,
            crossAxisAlignment: WrapCrossAlignment.end,
            children: [
              // Bagsak Price
              Text(
                formatPesoPerUnit(bagsakPrice, unit),
                style: TextStyle(color: AppColors.onStatus, fontSize: AppTextSize.headline, fontWeight: FontWeight.w800),
              ),
              // Original Price (strikethrough)
              Padding(
                padding: const EdgeInsets.only(bottom: AppSpace.xs),
                child: Text(
                  formatPeso(origPrice),
                  style: TextStyle(
                    color: AppColors.onStatus,
                    fontSize: AppTextSize.body,
                    decoration: TextDecoration.lineThrough,
                    decorationColor: AppColors.onStatus,
                  ),
                ),
              ),
            ],
          ),
          if (savings.isNotEmpty) ...[
            const SizedBox(height: AppSpace.xs),
            Text(
              l10n.youSave(savings),
              style: TextStyle(color: AppColors.onStatus, fontSize: AppTextSize.body, fontWeight: FontWeight.w600),
            ),
          ],
          if (reason.isNotEmpty) ...[
            const SizedBox(height: AppSpace.xs),
            Text(
              reason,
              style: TextStyle(color: AppColors.onStatus, fontSize: AppTextSize.small),
            ),
          ],
          if (expiresLabel != null) ...[
            const SizedBox(height: AppSpace.sm),
            Row(
              children: [
                Icon(Icons.timer_outlined, size: 18, color: AppColors.onStatus),
                const SizedBox(width: AppSpace.xs),
                Flexible(
                  child: Text(
                    expiresLabel,
                    style: TextStyle(color: AppColors.onStatus, fontSize: AppTextSize.small),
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
