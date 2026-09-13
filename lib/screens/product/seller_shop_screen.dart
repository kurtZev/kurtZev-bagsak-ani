import 'package:flutter/material.dart';
import '../../models/product.dart';
import '../../models/review.dart';
import '../../models/seller.dart';
import '../../services/api_service.dart';
import '../../services/auth_provider.dart';
import '../../services/directions_service.dart';
import '../../services/product_service.dart';
import '../../widgets/product_options_sheet.dart';
import '../../widgets/seller_reviews_section.dart';
import '../../widgets/star_rating.dart';
import '../chat/chat_with_seller_screen.dart';
import '../location/location_map_view_screen.dart';
import 'product_detail_screen.dart';
import 'package:bagsak_ani/widgets/app_snackbar.dart';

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
            ? 'Could not follow this shop. Please check your connection and try again.'
            : 'Could not unfollow this shop. Please check your connection and try again.',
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

  String get displayName => _sellerDetail?.shopName ?? (widget.sellerName.isNotEmpty ? widget.sellerName : 'Seller Shop');
  String get displayLocation => _sellerDetail?.address ?? (widget.sellerLocation.isNotEmpty ? widget.sellerLocation : 'Benguet, Philippines');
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
      _showFollowMessage('Could not open a navigation app. Showing the store on the map.');
      _viewStoreLocationOnMap();
    }
  }

  Widget _buildOpenStatus(Seller seller) {
    final open = seller.isOpen!;
    final color = open ? const Color(0xFF2E7D4F) : const Color(0xFFB3261E);
    final hours = _formatHours(seller.openingTime, seller.closingTime);

    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Icon(Icons.circle, size: 7, color: color),
        const SizedBox(width: 4),
        Flexible(
          child: Text(
            hours.isEmpty
                ? (open ? 'Open now' : 'Closed now')
                : '${open ? 'Open now' : 'Closed now'} · $hours',
            style: TextStyle(
              fontSize: 9,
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

  Widget _shopLinkButton({
    required IconData icon,
    required String label,
    required VoidCallback onPressed,
  }) {
    return TextButton.icon(
      onPressed: onPressed,
      icon: Icon(icon, size: 14),
      label: Text(
        label,
        style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w700),
      ),
      style: TextButton.styleFrom(
        foregroundColor: const Color(0xFF175B2A),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        minimumSize: Size.zero,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
    );
  }

  Widget _buildSellerImage() {
    if (displayImage == null || displayImage!.isEmpty) {
      return const Icon(
        Icons.person_outline,
        size: 34,
        color: Color(0xFF76A77B),
      );
    }

    final trimmed = displayImage!.trim();
    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      return ClipOval(
        child: Image.network(
          trimmed,
          width: 64,
          height: 64,
          fit: BoxFit.cover,
          errorBuilder: (c, e, s) => const Icon(
            Icons.person_outline,
            size: 34,
            color: Color(0xFF76A77B),
          ),
        ),
      );
    }
    if (trimmed.startsWith('/media/') || trimmed.startsWith('media/')) {
      final url = trimmed.startsWith('/') ? '${ApiService.baseUrl}$trimmed' : '${ApiService.baseUrl}/$trimmed';
      return ClipOval(
        child: Image.network(
          url,
          width: 64,
          height: 64,
          fit: BoxFit.cover,
          errorBuilder: (c, e, s) => const Icon(
            Icons.person_outline,
            size: 34,
            color: Color(0xFF76A77B),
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
        errorBuilder: (c, e, s) => const Icon(
          Icons.person_outline,
          size: 34,
          color: Color(0xFF76A77B),
        ),
      ),
    );
  }

  Widget _buildProductCard(Product product) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(11),
        border: Border.all(color: const Color(0xFFE1E8E1), width: 0.8),
      ),
      padding: const EdgeInsets.all(6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            flex: 6,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: Container(
                width: double.infinity,
                color: const Color(0xFFF0F3F0),
                child: _buildProductImage(product.image),
              ),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            product.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: Color(0xFF26352B)),
          ),
          const SizedBox(height: 2),
          Text(
            [
              if (product.category.isNotEmpty) product.category,
              product.quantity > 0 ? product.stock : 'Out of stock',
            ].join(' • '),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 8,
              color: product.quantity > 0
                  ? const Color(0xFF6B756E)
                  : const Color(0xFFB3261E),
            ),
          ),
          const SizedBox(height: 4),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Flexible(
                child: Text(
                  '₱${product.price.toStringAsFixed(0)}',
                  style: const TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Color(0xFF175B2A)),
                ),
              ),
              InkWell(
                onTap: () => quickAddToCart(context, product),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: const Color(0xFF83CF8B),
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: const Text(
                    'Add',
                    style: TextStyle(fontSize: 8, fontWeight: FontWeight.w600, color: Colors.white),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildProductImage(String? imageSource) {
    if (imageSource == null || imageSource.trim().isEmpty) {
      return const Center(child: Icon(Icons.image_outlined, size: 28, color: Color(0xFFB8C2B8)));
    }
    final trimmed = imageSource.trim();
    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      return Image.network(trimmed, fit: BoxFit.cover, errorBuilder: (c, e, s) => const Center(child: Icon(Icons.image_outlined, size: 28, color: Color(0xFFB8C2B8))));
    }
    if (trimmed.startsWith('/media/') || trimmed.startsWith('media/')) {
      final url = trimmed.startsWith('/') ? '${ApiService.baseUrl}$trimmed' : '${ApiService.baseUrl}/$trimmed';
      return Image.network(url, fit: BoxFit.cover, errorBuilder: (c, e, s) => const Center(child: Icon(Icons.image_outlined, size: 28, color: Color(0xFFB8C2B8))));
    }
    return Image.asset(trimmed, fit: BoxFit.cover, errorBuilder: (c, e, s) => const Center(child: Icon(Icons.image_outlined, size: 28, color: Color(0xFFB8C2B8))));
  }

  Widget _buildEmptyProductCard() {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(11),
        border: Border.all(color: const Color(0xFFE1E8E1), width: 0.8),
      ),
      padding: const EdgeInsets.all(6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            flex: 6,
            child: Container(
              width: double.infinity,
              decoration: BoxDecoration(
                color: const Color(0xFFF0F3F0),
                borderRadius: BorderRadius.circular(8),
              ),
              child: const Center(
                child: Icon(
                  Icons.image_outlined,
                  size: 28,
                  color: Color(0xFFB8C2B8),
                ),
              ),
            ),
          ),
          const SizedBox(height: 6),
          Container(
            width: 80,
            height: 8,
            decoration: BoxDecoration(
              color: const Color(0xFFE8ECE8),
              borderRadius: BorderRadius.circular(4),
            ),
          ),
          const SizedBox(height: 4),
          Container(
            width: 65,
            height: 6,
            decoration: BoxDecoration(
              color: const Color(0xFFF0F2F0),
              borderRadius: BorderRadius.circular(4),
            ),
          ),
          const SizedBox(height: 5),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Container(
                width: 35,
                height: 8,
                decoration: BoxDecoration(
                  color: const Color(0xFFE8ECE8),
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
              Container(
                width: 39,
                height: 20,
                decoration: BoxDecoration(
                  color: const Color(0xFF83CF8B),
                  borderRadius: BorderRadius.circular(9),
                ),
                child: const Center(
                  child: Text(
                    'Add',
                    style: TextStyle(
                      fontSize: 8,
                      fontWeight: FontWeight.w600,
                      color: Colors.white,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF7FAF7),
      body: SafeArea(
        child: Column(
          children: [
            // TOP APP BAR
            Container(
              height: 54,
              width: double.infinity,
              color: Colors.white,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                children: [
                  IconButton(
                    icon: const Icon(Icons.arrow_back_ios, size: 18, color: Color(0xFF234A2A)),
                    onPressed: () => Navigator.maybePop(context),
                  ),
                  const Expanded(
                    child: Center(
                      child: Text(
                        'Seller Shop',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF234A2A),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 40),
                ],
              ),
            ),

            // MAIN CONTENT
            Expanded(
              child: RefreshIndicator(
                color: const Color(0xFF174C20),
                onRefresh: _loadSellerData,
                child: SingleChildScrollView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 30,
                      vertical: 14,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        // SELLER IMAGE
                        Container(
                          width: 64,
                          height: 64,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: const Color(0xFFE9F1E9),
                            border: Border.all(
                              color: const Color(0xFF76C985),
                              width: 2,
                            ),
                          ),
                          child: _buildSellerImage(),
                        ),

                        const SizedBox(height: 10),

                        // SELLER NAME
                        Text(
                          displayName,
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF252525),
                          ),
                        ),

                        const SizedBox(height: 3),

                        // VERIFIED SELLER
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: const [
                            Icon(
                              Icons.verified,
                              size: 10,
                              color: Color(0xFF4CAF50),
                            ),
                            SizedBox(width: 3),
                            Flexible(
                              child: Text(
                                'Verified Seller',
                                style: TextStyle(
                                  fontSize: 8,
                                  color: Color(0xFF4F654F),
                                ),
                              ),
                            ),
                          ],
                        ),

                        const SizedBox(height: 9),

                        // LOCATION + RATING
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            const Icon(
                              Icons.location_on_outlined,
                              size: 12,
                              color: Color(0xFF426548),
                            ),
                            const SizedBox(width: 3),
                            Flexible(
                              child: Text(
                                displayLocation,
                                style: const TextStyle(
                                  fontSize: 9,
                                  color: Color(0xFF536653),
                                ),
                              ),
                            ),
                            const SizedBox(width: 14),
                            RatingChip(
                              summary: ratingSummary,
                              fontSize: 8,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 3,
                              ),
                            ),
                          ],
                        ),

                        // OPEN / CLOSED — from the seller's saved hours.
                        if (_sellerDetail?.isOpen != null) ...[
                          const SizedBox(height: 6),
                          _buildOpenStatus(_sellerDetail!),
                        ],

                        // STORE LOCATION ON THE MAP — only offered once the
                        // seller has actually pinned their store.
                        if (_sellerDetail?.location != null) ...[
                          const SizedBox(height: 6),
                          Wrap(
                            alignment: WrapAlignment.center,
                            spacing: 4,
                            children: [
                              _shopLinkButton(
                                icon: Icons.map_outlined,
                                label: 'View on Map',
                                onPressed: _viewStoreLocationOnMap,
                              ),
                              _shopLinkButton(
                                icon: Icons.directions_rounded,
                                label: 'Directions',
                                onPressed: _openDirections,
                              ),
                            ],
                          ),
                        ],

                        const SizedBox(height: 9),

                        // FOLLOWER COUNT
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            const Icon(
                              Icons.people_outline,
                              size: 12,
                              color: Color(0xFF426548),
                            ),
                            const SizedBox(width: 4),
                            Flexible(
                              child: Text(
                                followersLabel(_followerCount),
                                style: const TextStyle(
                                  fontSize: 9,
                                  color: Color(0xFF536653),
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ),
                          ],
                        ),

                        // SHOP BIO — only ever the text this seller wrote.
                        // With no bio there is nothing to show and no gap:
                        // the follower row runs straight into the buttons.
                        if (shopBio.isNotEmpty) ...[
                          const SizedBox(height: 9),
                          Text(
                            shopBio,
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              fontSize: 8.5,
                              height: 1.45,
                              color: Color(0xFF6A756A),
                            ),
                          ),
                        ],

                        const SizedBox(height: 11),

                        // FOLLOW + MESSAGE
                        Row(
                          children: [
                            // A seller cannot follow their own shop, so they
                            // only ever see the Message button.
                            if (_canFollow) ...[
                              Expanded(
                                child: SizedBox(
                                  height: 27,
                                  child: OutlinedButton(
                                    onPressed:
                                        _isFollowRequestInFlight ? null : _toggleFollow,
                                    style: OutlinedButton.styleFrom(
                                      backgroundColor: _isFollowing
                                          ? const Color(0xFFEAF5EC)
                                          : Colors.white,
                                      side: const BorderSide(
                                        color: Color(0xFF1E4C25),
                                        width: 1.2,
                                      ),
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(9),
                                      ),
                                      padding: EdgeInsets.zero,
                                    ),
                                    child: Text(
                                      _isFollowing ? 'Following' : 'Follow',
                                      style: const TextStyle(
                                        fontSize: 9,
                                        fontWeight: FontWeight.w600,
                                        color: Color(0xFF1E4C25),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 9),
                            ],

                            Expanded(
                              child: SizedBox(
                                height: 27,
                                child: ElevatedButton(
                                  onPressed: () {
                                    Navigator.push(
                                      context,
                                      MaterialPageRoute(
                                        builder: (context) {
                                          return ChatWithSellerScreen(
                                            sellerId: widget.sellerId,
                                            sellerName: displayName,
                                            shopName: displayName,
                                            sellerImage: displayImage,
                                            productName: 'Fresh Produce',
                                            productPrice: 'Direct Farm Price',
                                          );
                                        },
                                      ),
                                    );
                                  },
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: const Color(0xFF174C20),
                                    foregroundColor: Colors.white,
                                    elevation: 0,
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(9),
                                    ),
                                    padding: EdgeInsets.zero,
                                  ),
                                  child: const Text(
                                    'Message',
                                    style: TextStyle(
                                      fontSize: 9,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),

                        const SizedBox(height: 14),

                        const Divider(
                          height: 1,
                          thickness: 0.7,
                          color: Color(0xFFE2E7E2),
                        ),

                        const SizedBox(height: 15),

                        // PRODUCTS TITLE
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Flexible(
                              child: const Text(
                                'Products',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: Color(0xFF273A29),
                                ),
                              ),
                            ),
                            if (_sellerProducts.isNotEmpty)
                              Text(
                                '${_sellerProducts.length} items',
                                style: const TextStyle(fontSize: 10, color: Color(0xFF536653)),
                              ),
                          ],
                        ),

                        const SizedBox(height: 9),

                        // PRODUCT GRID
                        if (_isLoading)
                          const Padding(
                            padding: EdgeInsets.symmetric(vertical: 20),
                            child: Center(child: CircularProgressIndicator(color: Color(0xFF174C20))),
                          )
                        else if (_errorMessage != null)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 16),
                            child: Column(
                              children: [
                                const Icon(Icons.wifi_off_rounded, color: Colors.orange, size: 30),
                                const SizedBox(height: 6),
                                Text(_errorMessage!, style: const TextStyle(fontSize: 10, color: Colors.red)),
                                const SizedBox(height: 6),
                                ElevatedButton(
                                  onPressed: _loadSellerData,
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: const Color(0xFF174C20),
                                    foregroundColor: Colors.white,
                                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                                  ),
                                  child: const Text('Retry', style: TextStyle(fontSize: 10)),
                                ),
                              ],
                            ),
                          )
                        else if (_sellerProducts.isNotEmpty)
                          GridView.builder(
                            shrinkWrap: true,
                            physics: const NeverScrollableScrollPhysics(),
                            itemCount: _sellerProducts.length,
                            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                              crossAxisCount: 2,
                              crossAxisSpacing: 9,
                              mainAxisSpacing: 9,
                              childAspectRatio: 0.83,
                            ),
                            itemBuilder: (context, index) {
                              final product = _sellerProducts[index];
                              return GestureDetector(
                                onTap: () {
                                  Navigator.push(
                                    context,
                                    MaterialPageRoute(
                                      builder: (_) => ProductDetailScreen(
                                        productId: product.id,
                                        sellerId: product.sellerId ?? widget.sellerId,
                                        productName: product.name,
                                        productPrice: '₱${product.price.toStringAsFixed(0)}',
                                        productUnit: product.unit ?? 'per kg',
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
                                },
                                child: _buildProductCard(product),
                              );
                            },
                          )
                        else
                          GridView.builder(
                            shrinkWrap: true,
                            physics: const NeverScrollableScrollPhysics(),
                            itemCount: 4,
                            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                              crossAxisCount: 2,
                              crossAxisSpacing: 9,
                              mainAxisSpacing: 9,
                              childAspectRatio: 0.83,
                            ),
                            itemBuilder: (context, index) {
                              return _buildEmptyProductCard();
                            },
                          ),

                        // BUYER REVIEWS
                        if (widget.sellerId != null && widget.sellerId! > 0) ...[
                          const SizedBox(height: 18),

                          const Divider(
                            height: 1,
                            thickness: 0.7,
                            color: Color(0xFFE2E7E2),
                          ),

                          const SizedBox(height: 15),

                          SellerReviewsSection(
                            sellerId: widget.sellerId!,
                            shopName: displayName,
                            onSummaryLoaded: (summary) {
                              if (mounted) setState(() => _ratingSummary = summary);
                            },
                          ),
                        ],

                        const SizedBox(height: 20),
                      ],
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
