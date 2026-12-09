import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../models/product.dart';
import '../../models/review.dart';
import '../../models/follow.dart';
import '../../models/seller.dart';
import '../../services/auth_provider.dart';
import '../../services/directions_service.dart';
import '../../services/follow_service.dart';
import '../../services/product_service.dart';
import '../../widgets/farm_info_lines.dart';
import '../../widgets/follow_widgets.dart';
import '../../widgets/product_card.dart';
import '../../widgets/seller_reviews_section.dart';
import '../../widgets/shop_profile_header.dart';
import '../chat/chat_with_seller_screen.dart';
import '../location/location_map_view_screen.dart';
import '../social/follow_list_screen.dart';
import 'product_detail_screen.dart';
import 'package:bagsak_ani/widgets/app_snackbar.dart';
import '../../theme/app_colors.dart';
import '../../widgets/skeleton/skeleton_layouts.dart';

import 'package:bagsak_ani/theme/app_tokens.dart';
import 'package:bagsak_ani/widgets/state_view.dart';
import 'package:bagsak_ani/utils/peso.dart';
import 'package:bagsak_ani/localization/l10n.dart';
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
      _showFollowMessage(l10n.pleaseSignInToFollowThis);
      return;
    }

    final previousCount = _followerCount;
    final previousIsFollowing = _isFollowing;
    final willFollow = !previousIsFollowing;

    if (!willFollow) {
      final confirmed = await confirmUnfollow(context, displayName);
      if (!confirmed || !mounted) return;
    }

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
      _showFollowMessage(followErrorMessage(e, following: willFollow));
    }
  }

  /// Opens this shop's Followers or Following list. Following or unfollowing
  /// someone there can change the figures here, so they are re-read from the
  /// server on the way back.
  Future<void> _openFollowList(FollowListKind kind) async {
    final ownerId = _sellerDetail?.userId;
    if (ownerId == null) return;
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => FollowListScreen(userId: ownerId, kind: kind, ownerName: displayName),
      ),
    );
    if (!mounted) return;
    try {
      final state = await followService.status(ownerId);
      if (!mounted) return;
      setState(() {
        _followerCount = state.followersCount;
        _isFollowing = state.isFollowing;
        _sellerDetail = _sellerDetail?.copyWith(
          followersCount: state.followersCount,
          isFollowing: state.isFollowing,
          followingCount: state.followingCount,
        );
      });
    } catch (_) {
      // The figures already shown stay; pull-to-refresh re-reads them.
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

  String get displayName => _sellerDetail?.shopName ?? (widget.sellerName.isNotEmpty ? widget.sellerName : l10n.shop);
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
          title: l10n.storeLocation,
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
      _showFollowMessage(l10n.noMapAppFoundShowingThe);
      _viewStoreLocationOnMap();
    }
  }

  Widget _buildOpenStatus(Seller seller) {
    final open = seller.isOpen!;
    final color = open ? AppColors.brightAccent : AppColors.error;
    final hours = _formatHours(seller.openingTime, seller.closingTime);

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Same column as the contact icons above it.
        SizedBox(
          width: 24,
          height: 22,
          child: Center(child: Icon(Icons.circle, size: 12, color: color)),
        ),
        const SizedBox(width: AppSpace.md),
        Expanded(
          child: Text(
            hours.isEmpty
                ? (open ? l10n.openNow : l10n.closedNow)
                : '${open ? 'Open now' : 'Closed now'}, $hours',
            style: TextStyle(
              fontSize: AppTextSize.bodyLarge,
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
      final suffix = hour >= 12 ? l10n.timePm : l10n.timeAm;
      final display = hour % 12 == 0 ? 12 : hour % 12;
      return '$display:${parts[1]} $suffix';
    }

    if (opening.isEmpty || closing.isEmpty) return '';
    if (opening == closing) return l10n.open24Hours;
    return '${format(opening)} - ${format(closing)}';
  }

  /// The badge is only shown when the backend says this seller passed
  /// verification: the shop's own `is_verified`, or — for an older payload
  /// without it — the flag that comes with each of its products.
  bool get _isVerified =>
      _sellerDetail?.isVerified ?? _sellerProducts.any((p) => p.sellerIsVerified);

  /// Opens the phone's dialer on the shop's public contact number.
  Future<void> _callShop() async {
    final phone = _sellerDetail?.phone.trim() ?? '';
    if (phone.isEmpty) return;
    var opened = false;
    try {
      opened = await launchUrl(Uri(scheme: 'tel', path: phone));
    } catch (_) {
      opened = false;
    }
    if (!opened && mounted) _showFollowMessage(l10n.couldNotOpenThePhoneApp);
  }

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
          productPrice: formatPeso(product.currentEffectivePrice),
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
    final seller = _sellerDetail;

    return Scaffold(
      backgroundColor: AppColors.primaryBackground,
      body: RefreshIndicator(
        color: AppColors.primaryGreen,
        edgeOffset: MediaQuery.paddingOf(context).top,
        onRefresh: _loadSellerData,
        child: SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          child: Column(
            children: [
              // BANNER + SHOP CARD — every value from the shop's own payload.
              ShopProfileHeader(
                // Sent by the backend only while the seller's Pro / Premium
                // plan is active; otherwise the plain BagsakAni banner.
                bannerUrl: seller?.bannerImage ?? '',
                avatarUrl: displayImage ?? '',
                shopName: displayName,
                isVerified: _isVerified,
                paidPlanLabel: paidPlanBadgeLabel(seller?.paidPlan),
                // Left out until the real figure arrives — never "No reviews
                // yet" while it is still loading.
                rating: seller == null && _ratingSummary == null ? null : ratingSummary,
                verifiedSales: seller?.verifiedSales,
                followingCount: seller?.followingCount,
                followersCount: _followerCount,
                onFollowingTap: seller?.userId == null
                    ? null
                    : () => _openFollowList(FollowListKind.following),
                onFollowersTap: seller?.userId == null
                    ? null
                    : () => _openFollowList(FollowListKind.followers),
                location: displayLocation,
                phone: seller?.phone.trim() ?? '',
                onPhoneTap: _callShop,
                statusLine: seller?.isOpen != null ? _buildOpenStatus(seller!) : null,
                loading: _showHeaderSkeleton,
                onBack: () => Navigator.maybePop(context),
              ),
              SafeArea(
                top: false,
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 900),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.lg, AppSpace.lg, AppSpace.xl),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (!_showHeaderSkeleton) ...[
                            _buildActions(),
                            // Delivery days, only when the farmer set them.
                            if ((seller?.deliverySchedule ?? '').isNotEmpty) ...[
                              const SizedBox(height: AppSpace.lg),
                              DeliveryScheduleLine(text: seller!.deliverySchedule),
                            ],
                            if (_canFollow)
                              SukiLine(
                                sellerId: widget.sellerId!,
                                padding: const EdgeInsets.only(top: AppSpace.md),
                                showProgress: true,
                              ),
                            // SHOP BIO — only ever the text this seller wrote.
                            if (shopBio.isNotEmpty) ...[
                              const SizedBox(height: AppSpace.lg),
                              _AboutShopCard(bio: shopBio),
                            ],
                          ],

                          const SizedBox(height: AppSpace.xl),

                          // PRODUCTS
                          Text(
                            _sellerProducts.isEmpty
                                ? l10n.products
                                : l10n.products2(_sellerProducts.length),
                            style: context.text.titleMedium,
                          ),

                          const SizedBox(height: AppSpace.md),

                          if (_isLoading)
                            SkeletonProductGrid(
                              itemCount: 4,
                              gridDelegate: _productGridDelegate(context),
                            )
                          else if (_errorMessage != null)
                            StateView.offline(
                              title: l10n.couldNotLoadThisShop,
                              compact: true,
                              onAction: _loadSellerData,
                            )
                          else if (_sellerProducts.isEmpty)
                            StateView.empty(
                              title: l10n.noProductsYet,
                              message: l10n.thisShopHasNothingForSale,
                              icon: Icons.storefront_outlined,
                              compact: true,
                            )
                          else
                            GridView.builder(
                              shrinkWrap: true,
                              padding: EdgeInsets.zero,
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
                            const SizedBox(height: AppSpace.xl),
                            const Divider(height: 1),
                            const SizedBox(height: AppSpace.lg),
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
            ],
          ),
        ),
      ),
    );
  }

  /// Follow + Chat, then Map + Directions once the store is pinned.
  Widget _buildActions() {
    return Column(
      children: [
        Row(
          children: [
            // A seller cannot follow their own shop.
            if (_canFollow) ...[
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _isFollowRequestInFlight ? null : _toggleFollow,
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(48, 52),
                    backgroundColor:
                        _isFollowing ? AppColors.elevatedSurface : AppColors.surface,
                    padding: const EdgeInsets.symmetric(horizontal: AppSpace.sm),
                  ),
                  icon: Icon(
                    _isFollowing ? Icons.check_rounded : Icons.add_rounded,
                    size: 22,
                  ),
                  label: Text(_isFollowing ? l10n.following : l10n.follow),
                ),
              ),
              const SizedBox(width: AppSpace.md),
            ],
            Expanded(
              child: ElevatedButton.icon(
                onPressed: _openChat,
                style: ElevatedButton.styleFrom(
                  minimumSize: const Size(48, 52),
                  padding: const EdgeInsets.symmetric(horizontal: AppSpace.sm),
                ),
                icon: const Icon(Icons.chat_bubble_outline, size: 22),
                label: Text(l10n.chat),
              ),
            ),
          ],
        ),
        if (_sellerDetail?.location != null) ...[
          const SizedBox(height: AppSpace.md),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _viewStoreLocationOnMap,
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(48, 52),
                    padding: const EdgeInsets.symmetric(horizontal: AppSpace.sm),
                  ),
                  icon: const Icon(Icons.map_outlined, size: 22),
                  label: Text(l10n.map),
                ),
              ),
              const SizedBox(width: AppSpace.md),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _openDirections,
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(48, 52),
                    padding: const EdgeInsets.symmetric(horizontal: AppSpace.sm),
                  ),
                  icon: const Icon(Icons.directions_rounded, size: 22),
                  label: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(l10n.directions),
                  ),
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }
}

/// The seller's own words about their shop. Only built when there are some.
class _AboutShopCard extends StatelessWidget {
  final String bio;

  const _AboutShopCard({required this.bio});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(AppSpace.lg),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadius.xl),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(l10n.aboutThisShop, style: context.text.titleMedium),
          const SizedBox(height: AppSpace.sm),
          Text(
            bio,
            style: TextStyle(
              fontSize: AppTextSize.bodyLarge,
              height: 1.45,
              color: AppColors.primaryText,
            ),
          ),
        ],
      ),
    );
  }
}
