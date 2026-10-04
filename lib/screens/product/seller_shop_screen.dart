import 'package:flutter/material.dart';
import '../../models/product.dart';
import '../../models/review.dart';
import '../../models/seller.dart';
import '../../services/api_service.dart';
import '../../services/auth_provider.dart';
import '../../services/directions_service.dart';
import '../../services/product_service.dart';
import '../../widgets/product_card.dart';
import '../../widgets/seller_reviews_section.dart';
import '../../widgets/star_rating.dart';
import '../../widgets/subscription_widgets.dart';
import '../chat/chat_with_seller_screen.dart';
import '../location/location_map_view_screen.dart';
import 'product_detail_screen.dart';
import 'package:bagsak_ani/widgets/app_snackbar.dart';
import '../../theme/app_colors.dart';
import '../../widgets/skeleton/skeleton.dart';
import '../../widgets/skeleton/skeleton_layouts.dart';

class SellerShopScreen extends StatefulWidget {
  final int? sellerId;
  final String sellerName;
  final String sellerLocation;
  final String sellerRating;
  final String sellerImage;

  const SellerShopScreen({
    super.key,
    this.sellerId,
    this.sellerName = '',
    this.sellerLocation = '',
    this.sellerRating = '',
    this.sellerImage = '',
  });

  @override
  State<SellerShopScreen> createState() => _SellerShopScreenState();
}

class _SellerShopScreenState extends State<SellerShopScreen> {
  /// Follower figures for THIS shop, always as the backend reported them.
  /// Null means not known yet — still loading, or the fetch failed — and the
  /// row then shows an em dash rather than a made-up number.
  int? _followerCount;
  bool _isFollowing = false;
  bool _isFollowRequestInFlight = false;

  List<Product> _sellerProducts = [];
  Seller? _sellerDetail;
  bool _isLoading = true;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _loadSellerData();
  }

  Future<void> _loadSellerData() async {
    if (widget.sellerId == null || widget.sellerId! <= 0) {
      setState(() {
        _isLoading = false;
      });
      return;
    }

    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      final productsFuture = productService.getSellerProducts(widget.sellerId!);
      final detailFuture = productService.getSellerDetail(widget.sellerId!);

      final results = await Future.wait([productsFuture, detailFuture]);
      if (mounted) {
        final seller = results[1] as Seller;
        setState(() {
          _sellerProducts = results[0] as List<Product>;
          _sellerDetail = seller;
          // The shop screen always refreshes these from the server on open,
          // so a stale figure is never what the buyer ends up looking at.
          _followerCount = seller.followersCount;
          _isFollowing = seller.isFollowing;
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _errorMessage = e.toString();
          // A failed fetch leaves the count unknown — never a default figure.
          _followerCount = null;
          _isFollowing = false;
          _isLoading = false;
        });
      }
    }
  }

  /// The Follow button only appears for a shop that can actually be followed:
  /// a real shop that is not the viewer's own.
  bool get _canFollow =>
      widget.sellerId != null && widget.sellerId! > 0 && !_isOwnShop;

  /// Whether this shop belongs to the signed-in seller. Nobody may follow
  /// their own shop, so the button is not offered to them at all — the
  /// backend rejects it either way.
  bool get _isOwnShop {
    final ownProfile = authProvider.sellerProfile;
    if (ownProfile == null || widget.sellerId == null) return false;
    final ownId = ownProfile['id'];
    final ownSellerId =
        ownId is int ? ownId : int.tryParse(ownId?.toString() ?? '');
    return ownSellerId != null && ownSellerId == widget.sellerId;
  }

  /// Follows or unfollows the shop: the count moves immediately, then the
  /// server's own figure replaces it. A failure puts both back.
  Future<void> _toggleFollow() async {
    final sellerId = widget.sellerId;
    if (sellerId == null || sellerId <= 0 || _isFollowRequestInFlight) return;

    if (!authProvider.isLoggedIn) {
      _showFollowMessage('Please sign in to follow this shop.');
      return;
    }

    final previousCount = _followerCount;
    final previousIsFollowing = _isFollowing;
    final willFollow = !previousIsFollowing;

    setState(() {
      _isFollowRequestInFlight = true;
      _isFollowing = willFollow;
      if (previousCount != null) {
        final optimistic = willFollow ? previousCount + 1 : previousCount - 1;
        _followerCount = optimistic < 0 ? 0 : optimistic;
      }
    });

    try {
      final state = willFollow
          ? await productService.followSeller(sellerId)
          : await productService.unfollowSeller(sellerId);

      if (!mounted) return;
      setState(() {
        // The server is authoritative — its figures replace the optimistic ones.
        _followerCount = state.followersCount;
        _isFollowing = state.isFollowing;
        _sellerDetail = _sellerDetail?.copyWith(
          followersCount: state.followersCount,
          isFollowing: state.isFollowing,
        );
        _isFollowRequestInFlight = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _followerCount = previousCount;
        _isFollowing = previousIsFollowing;
        _isFollowRequestInFlight = false;
      });
      _showFollowMessage(
        willFollow
            ? 'Could not follow. Please try again.'
            : 'Could not unfollow. Please try again.',
      );
    }
  }

  void _showFollowMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showAppSnackBar(
      SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
    );
  }

  /// Aggregated buyer rating. Comes from the seller payload, then gets
  /// refreshed by the Buyer Reviews section below.
  SellerRatingSummary? _ratingSummary;

  SellerRatingSummary get ratingSummary =>
      _ratingSummary ?? _sellerDetail?.ratingSummary ?? const SellerRatingSummary();

  bool get _showHeaderSkeleton =>
      _isLoading && _sellerDetail == null && widget.sellerName.isEmpty;

  SliverGridDelegate _productGridDelegate(BuildContext context) {
    return SliverGridDelegateWithFixedCrossAxisCount(
      crossAxisCount: MediaQuery.sizeOf(context).width >= 650 ? 3 : 2,
      crossAxisSpacing: 12,
      mainAxisSpacing: 12,
      childAspectRatio: 0.62,
    );
  }

  String get displayName => _sellerDetail?.shopName ?? (widget.sellerName.isNotEmpty ? widget.sellerName : 'Shop');
  // Empty when unknown — never a made-up place.
  String get displayLocation => _sellerDetail?.address ?? widget.sellerLocation;
  String get displayRating =>
      ratingSummary.hasReviews ? ratingSummary.averageLabel : widget.sellerRating;

  /// The shop bio, exactly as this seller saved it. Empty when they have not
  /// written one — buyers then see no bio at all, never filler copy.
  String get shopBio => _sellerDetail?.bio ?? '';
  String? get displayImage => _sellerDetail?.shopImage ?? (widget.sellerImage.isNotEmpty ? widget.sellerImage : null);

  /// Opens the shared read-only map on this shop's pin.
  void _viewStoreLocationOnMap() {
    final point = _sellerDetail?.location;
    if (point == null) return;

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => LocationMapViewScreen(
          title: 'Store Location',
          sellerLocation: point,
          sellerLabel: displayName,
          sellerAddress: displayLocation,
        ),
      ),
    );
  }

  /// Turn-by-turn navigation to this shop's saved pin. The navigation app
  /// starts from the device's own location, so no origin is guessed here.
  Future<void> _openDirections() async {
    final point = _sellerDetail?.location;
    if (point == null) return;

    final opened =
        await directionsService.openExternalNavigation(destination: point);
    if (!opened && mounted) {
      // No navigation app: the in-app map at least shows exactly where it is.
      _showFollowMessage('No map app found. Showing the store here.');
      _viewStoreLocationOnMap();
    }
  }

  Widget _buildOpenStatus(Seller seller) {
    final open = seller.isOpen!;
    final color = open ? AppColors.brightAccent : AppColors.error;
    final hours = _formatHours(seller.openingTime, seller.closingTime);

    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Icon(Icons.circle, size: 10, color: color),
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            hours.isEmpty
                ? (open ? 'Open now' : 'Closed now')
                : '${open ? 'Open now' : 'Closed now'}, $hours',
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: color,
            ),
          ),
        ),
      ],
    );
  }

  static String _formatHours(String opening, String closing) {
    String format(String value) {
      final parts = value.split(':');
      final hour = parts.isNotEmpty ? int.tryParse(parts[0]) : null;
      if (hour == null || parts.length < 2) return value;
      final suffix = hour >= 12 ? 'PM' : 'AM';
      final display = hour % 12 == 0 ? 12 : hour % 12;
      return '$display:${parts[1]} $suffix';
    }

    if (opening.isEmpty || closing.isEmpty) return '';
    if (opening == closing) return 'Open 24 hours';
    return '${format(opening)} - ${format(closing)}';
  }

  Widget _buildSellerImage() {
    if (displayImage == null || displayImage!.isEmpty) {
      return Icon(
        Icons.person_outline,
        size: 34,
        color: AppColors.lightAccent,
      );
    }

    final trimmed = displayImage!.trim();
    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      return ClipOval(
        child: Image.network(
          trimmed,
          frameBuilder: skeletonImageFrameBuilder,
          width: 64,
          height: 64,
          fit: BoxFit.cover,
          errorBuilder: (c, e, s) => Icon(
            Icons.person_outline,
            size: 34,
            color: AppColors.lightAccent,
          ),
        ),
      );
    }
    if (trimmed.startsWith('/media/') || trimmed.startsWith('media/')) {
      final url = trimmed.startsWith('/') ? '${ApiService.baseUrl}$trimmed' : '${ApiService.baseUrl}/$trimmed';
      return ClipOval(
        child: Image.network(
          url,
          frameBuilder: skeletonImageFrameBuilder,
          width: 64,
          height: 64,
          fit: BoxFit.cover,
          errorBuilder: (c, e, s) => Icon(
            Icons.person_outline,
            size: 34,
            color: AppColors.lightAccent,
          ),
        ),
      );
    }

    return ClipOval(
      child: Image.asset(
        trimmed,
        width: 64,
        height: 64,
        fit: BoxFit.cover,
        errorBuilder: (c, e, s) => Icon(
          Icons.person_outline,
          size: 34,
          color: AppColors.lightAccent,
        ),
      ),
    );
  }


  /// Verification comes with the shop's products; the badge is only shown
  /// when the backend says this seller passed verification.
  bool get _isVerified => _sellerProducts.any((p) => p.sellerIsVerified);

  void _openProduct(Product product, {Object? heroTag}) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ProductDetailScreen(
          productId: product.id,
          sellerId: product.sellerId ?? widget.sellerId,
          product: product,
          heroTag: heroTag,
          productName: product.name,
          productPrice: '₱${product.currentEffectivePrice.toStringAsFixed(0)}',
          productUnit: product.unit ?? '',
          productImage: product.image ?? '',
          sellerName: displayName,
          sellerLocation: displayLocation,
          sellerRating: displayRating,
          sellerImage: displayImage ?? '',
          productDescription: product.description,
          stock: product.stock,
        ),
      ),
    );
  }

  void _openChat() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => ChatWithSellerScreen(
          sellerId: widget.sellerId,
          sellerName: displayName,
          shopName: displayName,
          sellerImage: displayImage,
          // A chat started from the shop is not about one product.
          productName: null,
          productPrice: null,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {

    return Scaffold(
      backgroundColor: AppColors.primaryBackground,
      body: SafeArea(
        child: Column(
          children: [
            // TOP APP BAR
            Container(
              height: 60,
              width: double.infinity,
              color: AppColors.surface,
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Row(
                children: [
                  IconButton(
                    tooltip: 'Back',
                    icon: Icon(Icons.arrow_back_rounded, size: 26, color: AppColors.primaryGreen),
                    onPressed: () => Navigator.maybePop(context),
                  ),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Text(
                      'Shop',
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

            // MAIN CONTENT
            Expanded(
              child: RefreshIndicator(
                color: AppColors.primaryGreen,
                onRefresh: _loadSellerData,
                child: SingleChildScrollView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 900),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            // Nothing to show for the shop yet (opened by id
                            // only): skeleton header until its details land.
                            if (_showHeaderSkeleton)
                              const SkeletonShopHeader()
                            else ...[
                              // SELLER IMAGE
                              Container(
                                width: 80,
                                height: 80,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: AppColors.elevatedSurface,
                                  border: Border.all(color: AppColors.brightAccent, width: 2),
                                ),
                                child: _buildSellerImage(),
                              ),

                              const SizedBox(height: 10),

                              // SHOP NAME (+ verified tick when real)
                              Wrap(
                                alignment: WrapAlignment.center,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                spacing: 6,
                                children: [
                                  Text(
                                    displayName,
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      fontSize: 20,
                                      fontWeight: FontWeight.w700,
                                      color: AppColors.primaryText,
                                    ),
                                  ),
                                  if (_isVerified) const VerifiedSellerBadge(),
                                ],
                              ),

                              const SizedBox(height: 8),

                              // RATING
                              RatingChip(summary: ratingSummary, fontSize: 14),

                              // LOCATION
                              if (displayLocation.isNotEmpty) ...[
                                const SizedBox(height: 8),
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Icon(Icons.location_on_outlined, size: 20, color: AppColors.primaryGreen),
                                    const SizedBox(width: 4),
                                    Flexible(
                                      child: Text(
                                        displayLocation,
                                        textAlign: TextAlign.center,
                                        style: TextStyle(fontSize: 14, color: AppColors.primaryText),
                                      ),
                                    ),
                                  ],
                                ),
                              ],

                              // OPEN / CLOSED — from the seller's saved hours.
                              if (_sellerDetail?.isOpen != null) ...[
                                const SizedBox(height: 6),
                                _buildOpenStatus(_sellerDetail!),
                              ],

                              // FOLLOWERS
                              const SizedBox(height: 6),
                              Text(
                                followersLabel(_followerCount),
                                style: TextStyle(fontSize: 14, color: AppColors.secondaryText),
                              ),

                              // SHOP BIO — only ever the text this seller wrote.
                              if (shopBio.isNotEmpty) ...[
                                const SizedBox(height: 10),
                                Text(
                                  shopBio,
                                  textAlign: TextAlign.center,
                                  style: TextStyle(fontSize: 15, height: 1.45, color: AppColors.primaryText),
                                ),
                              ],

                              const SizedBox(height: 16),

                              // 💬 CHAT (main) + FOLLOW
                              Row(
                                children: [
                                  // A seller cannot follow their own shop.
                                  if (_canFollow) ...[
                                    Expanded(
                                      child: OutlinedButton.icon(
                                        onPressed: _isFollowRequestInFlight ? null : _toggleFollow,
                                        style: OutlinedButton.styleFrom(
                                          backgroundColor:
                                              _isFollowing ? AppColors.elevatedSurface : AppColors.surface,
                                          padding: const EdgeInsets.symmetric(horizontal: 8),
                                        ),
                                        icon: Icon(
                                          _isFollowing ? Icons.check_rounded : Icons.add_rounded,
                                          size: 22,
                                        ),
                                        label: Text(_isFollowing ? 'Following' : 'Follow'),
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                  ],
                                  Expanded(
                                    child: ElevatedButton.icon(
                                      onPressed: _openChat,
                                      style: ElevatedButton.styleFrom(
                                        minimumSize: const Size(48, 48),
                                        padding: const EdgeInsets.symmetric(horizontal: 8),
                                      ),
                                      icon: const Icon(Icons.chat_bubble_outline, size: 22),
                                      label: const Text('Chat'),
                                    ),
                                  ),
                                ],
                              ),

                              // 🗺️ MAP + DIRECTIONS — once the store is pinned.
                              if (_sellerDetail?.location != null) ...[
                                const SizedBox(height: 10),
                                Row(
                                  children: [
                                    Expanded(
                                      child: OutlinedButton.icon(
                                        onPressed: _viewStoreLocationOnMap,
                                        style: OutlinedButton.styleFrom(
                                          padding: const EdgeInsets.symmetric(horizontal: 8),
                                        ),
                                        icon: const Icon(Icons.map_outlined, size: 22),
                                        label: const Text('Map'),
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: OutlinedButton.icon(
                                        onPressed: _openDirections,
                                        style: OutlinedButton.styleFrom(
                                          padding: const EdgeInsets.symmetric(horizontal: 8),
                                        ),
                                        icon: const Icon(Icons.directions_rounded, size: 22),
                                        label: const FittedBox(
                                          fit: BoxFit.scaleDown,
                                          child: Text('Directions'),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ],

                            const SizedBox(height: 20),
                            const Divider(height: 1),
                            const SizedBox(height: 16),

                            // PRODUCTS
                            Align(
                              alignment: Alignment.centerLeft,
                              child: Text(
                                _sellerProducts.isEmpty
                                    ? 'Products'
                                    : 'Products (${_sellerProducts.length})',
                                style: TextStyle(
                                  fontSize: 17,
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.primaryText,
                                ),
                              ),
                            ),

                            const SizedBox(height: 10),

                            if (_isLoading)
                              SkeletonProductGrid(
                                itemCount: 4,
                                gridDelegate: _productGridDelegate(context),
                              )
                            else if (_errorMessage != null)
                              Padding(
                                padding: const EdgeInsets.symmetric(vertical: 16),
                                child: Column(
                                  children: [
                                    Icon(Icons.wifi_off_rounded, color: AppColors.warning, size: 40),
                                    const SizedBox(height: 8),
                                    Text(
                                      'Could not load this shop.',
                                      style: TextStyle(fontSize: 15, color: AppColors.primaryText),
                                    ),
                                    const SizedBox(height: 10),
                                    ElevatedButton.icon(
                                      onPressed: _loadSellerData,
                                      icon: const Icon(Icons.refresh_rounded),
                                      label: const Text('Try again'),
                                    ),
                                  ],
                                ),
                              )
                            else if (_sellerProducts.isEmpty)
                              Padding(
                                padding: EdgeInsets.symmetric(vertical: 24),
                                child: Text(
                                  'No products yet',
                                  style: TextStyle(fontSize: 16, color: AppColors.secondaryText),
                                ),
                              )
                            else
                              GridView.builder(
                                shrinkWrap: true,
                                physics: const NeverScrollableScrollPhysics(),
                                itemCount: _sellerProducts.length,
                                gridDelegate: _productGridDelegate(context),
                                itemBuilder: (context, index) {
                                  final product = _sellerProducts[index];
                                  final heroTag = 'shop-product-$index-${product.id}';
                                  return GestureDetector(
                                    onTap: () => _openProduct(product, heroTag: heroTag),
                                    child: ProductCard(product: product, heroTag: heroTag),
                                  );
                                },
                              ),

                            // BUYER REVIEWS
                            if (widget.sellerId != null && widget.sellerId! > 0) ...[
                              const SizedBox(height: 20),
                              const Divider(height: 1),
                              const SizedBox(height: 16),
                              SellerReviewsSection(
                                sellerId: widget.sellerId!,
                                shopName: displayName,
                                onSummaryLoaded: (summary) {
                                  if (mounted) setState(() => _ratingSummary = summary);
                                },
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
