import 'dart:async';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../models/paginated.dart';
import '../../models/product.dart';
import '../../models/category.dart';
import '../../services/api_service.dart';
import '../../services/product_service.dart';
import '../../services/cart_service.dart';
import '../../services/location_service.dart';
import '../../services/notification_service.dart';
import '../../widgets/bagsakani_banner_ad.dart';
import '../../widgets/category_chip.dart';
import '../../widgets/product_card.dart';
import '../../widgets/search_bar.dart';
import '../../widgets/responsive_layout.dart';
import '../../widgets/top_nav_actions.dart';

import '../product/product_detail_screen.dart';
import 'categories_screen.dart';
import '../orders/orders_screen.dart';
import '../profile/profile_screen.dart';
import '../seller/seller_dashboard_screen.dart';
import '../seller/seller_application_status_screen.dart';
import '../stores/nearby_stores_screen.dart';
import '../../services/auth_provider.dart';
import '../../theme/app_colors.dart';
import '../../widgets/skeleton/skeleton.dart';
import '../../widgets/skeleton/skeleton_layouts.dart';
import '../../widgets/motion.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final TextEditingController _searchController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  Timer? _debounce;

  String selectedCategory = 'All';
  int? selectedCategoryId;

  // Destinations this screen renders itself. Cart, Messages and Orders open
  // as their own pages — Cart and Messages from the top bar.
  static const int _homeTab = 0;
  static const int _categoriesTab = 1;
  static const int _mapTab = 3;
  static const int _profileTab = 4;

  int _selectedIndex = _homeTab;

  bool _isLoading = true;
  String? _errorMessage;

  // Buyer Location & Recommendation State
  LocationCoordinates? _buyerLocation;

  // PRODUCTS & CATEGORIES
  //
  // `allProducts` holds the pages fetched so far, not the whole catalogue:
  // /api/products/ is paginated, and more arrive as the buyer scrolls.
  List<Product> allProducts = [];
  List<Product> featuredProducts = [];
  List<Category> apiCategories = [];

  // Paging state for the product feed.
  int _productPage = 1;
  bool _hasMoreProducts = false;
  bool _isLoadingMore = false;
  /// Set when a page beyond the first fails, so the footer can offer a retry
  /// without replacing the products already on screen with an error state.
  bool _loadMoreFailed = false;

  // 4th Congressional District of Iloilo Service Area Filter
  String selectedMunicipality = 'All 4th District';
  final List<String> district4Filters = const [
    'All 4th District',
    'Near Me',
    'Passi City',
    'Anilao',
    'Banate',
    'Barotac Nuevo',
    'Dingle',
    'Dueñas',
    'Dumangas',
    'San Enrique',
  ];

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    _loadInitialData();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  /// Pulls the next page in once the buyer is within a screenful of the end,
  /// so the grid keeps filling ahead of them instead of stopping at a spinner.
  void _onScroll() {
    if (!_scrollController.hasClients) return;
    final position = _scrollController.position;
    if (position.pixels >= position.maxScrollExtent - 600) {
      _loadMoreProducts();
    }
  }

  Future<void> _loadInitialData() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      // 1. Acquire buyer location with GPS -> Saved Address -> Fallback
      LocationCoordinates? loc;
      try {
        loc = await locationService.getCurrentLocation(syncToBackend: true);
        _buyerLocation = loc;
      } catch (e) {
        debugPrint('[HomeScreen] Could not get location: $e');
      }

      final categoriesFuture = productService.getCategories();
      // 2. Fetch Location-First Smart Newsfeed for 4th District
      final productsFuture = productService.getProducts(
        feed: true,
        lat: loc?.latitude,
        lon: loc?.longitude,
      );
      final notifFuture = notificationService.fetchNotifications();
      final featuredFuture = productService.getFeaturedProducts(lat: loc?.latitude, lon: loc?.longitude);

      final results = await Future.wait([categoriesFuture, productsFuture, notifFuture, featuredFuture]);
      if (mounted) {
        final firstPage = results[1] as PaginatedResult<Product>;
        setState(() {
          apiCategories = results[0] as List<Category>;
          allProducts = firstPage.items;
          _productPage = firstPage.page;
          _hasMoreProducts = firstPage.hasMore;
          _loadMoreFailed = false;
          featuredProducts = results[3] as List<Product>;
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _errorMessage = e.toString();
          _isLoading = false;
        });
      }
    }
  }

  void _onMunicipalitySelected(String municipality) {
    setState(() {
      selectedMunicipality = municipality;
    });

    final isNearMe = municipality == 'Near Me';
    final munFilter = (municipality == 'All 4th District' || isNearMe) ? null : municipality;

    _fetchProducts(
      search: _searchController.text.trim(),
      categoryId: selectedCategoryId,
      municipality: munFilter,
      nearMe: isNearMe,
    );
  }

  Future<void> _fetchProducts({
    String? search,
    int? categoryId,
    String? municipality,
    bool? nearMe,
  }) async {
    try {
      final isNear = nearMe ?? (selectedMunicipality == 'Near Me');
      final targetMun = municipality ??
          ((selectedMunicipality == 'All 4th District' || isNear) ? null : selectedMunicipality);

      final firstPage = await productService.getProducts(
        search: search,
        categoryId: categoryId,
        feed: true,
        lat: _buyerLocation?.latitude,
        lon: _buyerLocation?.longitude,
        municipality: targetMun,
        nearMe: isNear,
      );
      if (mounted) {
        setState(() {
          // A new filter or search is a new result set, so paging restarts
          // from page 1 rather than appending to the previous query's pages.
          allProducts = firstPage.items;
          _productPage = firstPage.page;
          _hasMoreProducts = firstPage.hasMore;
          _loadMoreFailed = false;
          _errorMessage = null;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _errorMessage = e.toString();
        });
      }
    }
  }

  /// Appends the next page of the current query to the grid.
  ///
  /// The scroll listener fires on every frame near the bottom, so this is
  /// guarded to keep one request in flight and to stop at the last page. A
  /// failure leaves the products already on screen alone and surfaces a retry
  /// in the footer.
  Future<void> _loadMoreProducts() async {
    if (_isLoadingMore || !_hasMoreProducts || _isLoading || _loadMoreFailed) {
      return;
    }

    setState(() => _isLoadingMore = true);

    final isNear = selectedMunicipality == 'Near Me';
    final targetMun = (selectedMunicipality == 'All 4th District' || isNear)
        ? null
        : selectedMunicipality;

    try {
      final next = await productService.getProducts(
        search: _searchController.text.trim(),
        categoryId: selectedCategoryId,
        feed: true,
        lat: _buyerLocation?.latitude,
        lon: _buyerLocation?.longitude,
        municipality: targetMun,
        nearMe: isNear,
        page: _productPage + 1,
      );
      if (!mounted) return;
      setState(() {
        // Guard against a product arriving on two pages: the feed is ranked
        // in Python over a live queryset, so a listing published mid-scroll
        // can shift across the page boundary.
        final seen = allProducts.map((p) => p.id).toSet();
        allProducts = [
          ...allProducts,
          ...next.items.where((p) => seen.add(p.id)),
        ];
        _productPage = next.page;
        _hasMoreProducts = next.hasMore;
        _isLoadingMore = false;
      });
    } catch (e) {
      debugPrint('[HomeScreen] Could not load page ${_productPage + 1}: $e');
      if (!mounted) return;
      setState(() {
        _isLoadingMore = false;
        _loadMoreFailed = true;
      });
    }
  }

  void _retryLoadMore() {
    setState(() => _loadMoreFailed = false);
    _loadMoreProducts();
  }

  void _onSearchChanged(String value) {
    if (_debounce?.isActive ?? false) _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 400), () {
      final query = value.trim();
      if (query.isNotEmpty) {
        productService.recordSearch(query, selectedCategoryId);
      }
      _fetchProducts(
        search: query,
        categoryId: selectedCategoryId,
      );
    });
  }

  void _onCategorySelected(String categoryName, int? categoryId) {
    setState(() {
      selectedCategory = categoryName;
      selectedCategoryId = categoryId;
    });

    _fetchProducts(
      search: _searchController.text.trim(),
      categoryId: categoryId,
    );
  }

  List<String> get categoryLabels {
    return ['All', ...apiCategories.map((c) => c.name)];
  }

  /// Categories shown on the Home row: "All" plus the first few from the
  /// fetched list, in the order the backend returns them. The rest stay one
  /// tap away behind "More". A selected category outside that set is kept
  /// visible so the active filter never disappears.
  static const int _homeCategoryCount = 3;

  List<String> get homeCategoryLabels {
    final visible = ['All', ...apiCategories.take(_homeCategoryCount).map((c) => c.name)];
    if (!visible.contains(selectedCategory) && categoryLabels.contains(selectedCategory)) {
      visible.add(selectedCategory);
    }
    return visible;
  }

  // OPEN PRODUCT DETAILS
  void _openProductDetail(Product product, {Object? heroTag}) {
    productService.recordProductView(product.id);
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) {
          // Use Bagsak Presyo price if active, otherwise normal price
          final displayPrice = product.hasActiveBagsakPresyo
              ? '₱${product.bagsakPrice!.toStringAsFixed(0)}'
              : '₱${product.price.toStringAsFixed(0)}';
          return ProductDetailScreen(
            productId: product.id,
            sellerId: product.sellerId,
            productName: product.name,
            productPrice: displayPrice,
            productUnit: product.unit ?? '',
            productImage: product.image ?? '',
            sellerName: product.seller,
            sellerLocation: product.sellerLocation,
            sellerRating: product.sellerRating,
            sellerImage: product.sellerImage,
            productDescription: product.description,
            stock: product.stock,
            product: product,
            heroTag: heroTag,
          );
        },
      ),
    );
  }

  // BUILD
  @override
  Widget build(BuildContext context) {

    // PROFILE — keeps the same bottom bar as every other buyer tab.
    if (_selectedIndex == _profileTab) {
      return ProfileScreen(bottomBar: _buildBottomNav(AppColors.primaryGreen));
    }

    // MAP — full-bleed, so it skips the scrolling page wrapper below. The
    // bottom navigation stays visible underneath it.
    if (_selectedIndex == _mapTab) {
      return ChangeNotifierProvider.value(
        value: cartService,
        child: Scaffold(
          backgroundColor: AppColors.primaryBackground,
          body: SafeArea(
            child: Column(
              children: [
                const Expanded(
                  child: Entrance(
                    offsetY: 0,
                    child: NearbyStoresScreen(embedded: true),
                  ),
                ),
                _buildBottomNav(AppColors.primaryGreen),
              ],
            ),
          ),
        ),
      );
    }

    // BODY
    Widget body;
    if (_selectedIndex == _categoriesTab) {
      body = CategoriesScreen(
        onBack: () {
          setState(() {
            _selectedIndex = _homeTab;
          });
        },
      );
    } else {
      body = _buildHomeContent(AppColors.primaryGreen);
    }

    return ChangeNotifierProvider.value(
      value: cartService,
      child: Scaffold(
        backgroundColor: AppColors.primaryBackground,
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                maxWidth: ResponsiveBreakpoints.desktopMaxWidth,
              ),
              child: Column(
                children: [
                  Expanded(
                    child: RefreshIndicator(
                      color: AppColors.primaryGreen,
                      onRefresh: _loadInitialData,
                      child: SingleChildScrollView(
                        controller: _scrollController,
                        physics: const AlwaysScrollableScrollPhysics(),
                        padding: EdgeInsets.symmetric(
                          horizontal: Responsive.value(
                            context: context,
                            mobile: 16.0,
                            tablet: 24.0,
                            desktop: 32.0,
                          ),
                          vertical: 16.0,
                        ),
                        child: Entrance(
                          key: ValueKey('buyer-tab-$_selectedIndex'),
                          child: body,
                        ),
                      ),
                    ),
                  ),
                  _buildBottomNav(AppColors.primaryGreen),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  // HOME CONTENT
  Widget _buildHomeContent(Color primary) {
    final auth = context.watch<AuthProvider>();
    final greetingName = auth.displayName.isNotEmpty ? auth.displayName : 'Buyer';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // HEADER — greeting, then Cart, Messages and Notifications.
        Row(
          children: [
            Expanded(
              child: Text(
                'Hello, $greetingName! 👋',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.bold,
                  color: AppColors.primaryText,
                ),
              ),
            ),
            const SizedBox(width: 8),
            const TopNavActions(),
          ],
        ),

        const SizedBox(height: 14),

        // SELLER MODE BANNER / SWITCHER
        if (auth.isSellerApproved)
          _buildModeBanner(
            icon: Icons.storefront_rounded,
            title: auth.shopName.isNotEmpty ? auth.shopName : 'Your shop',
            titleColor: AppColors.onPrimary,
            background: primary,
            buttonLabel: 'Seller Mode',
            buttonBackground: AppColors.surface,
            buttonForeground: primary,
            onPressed: () async {
              await auth.switchMode('seller');
              if (mounted) {
                Navigator.pushReplacement(
                  context,
                  FadeScalePageRoute(builder: (_) => const SellerDashboardScreen()),
                );
              }
            },
          )
        else if (auth.isSellerPending)
          _buildModeBanner(
            icon: Icons.hourglass_top_rounded,
            title: 'Seller approval pending',
            titleColor: AppColors.warning,
            background: AppColors.warningSoft,
            borderColor: AppColors.warning,
            buttonLabel: 'View',
            buttonBackground: AppColors.warning,
            buttonForeground: AppColors.onStatus,
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => const SellerApplicationStatusScreen(),
                ),
              );
            },
          ),

        // SEARCH BAR
        SizedBox(
          width: double.infinity,
          child: AppSearchBar(
            controller: _searchController,
            onChanged: _onSearchChanged,
          ),
        ),

        const SizedBox(height: 14),

        // TOWN FILTER (4th District of Iloilo)
        SizedBox(
          height: 46,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: district4Filters.length,
            separatorBuilder: (context, index) => const SizedBox(width: 8),
            itemBuilder: (context, index) {
              final item = district4Filters[index];
              final isSelected = selectedMunicipality == item;
              final isNearMe = item == 'Near Me';
              final isAll = item == 'All 4th District';
              final color = isSelected ? AppColors.onPrimary : AppColors.primaryText;

              return ChoiceChip(
                showCheckmark: false,
                label: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (isNearMe || isAll) ...[
                      Icon(
                        isNearMe ? Icons.my_location : Icons.location_on_outlined,
                        size: 17,
                        color: isSelected ? AppColors.onPrimary : primary,
                      ),
                      const SizedBox(width: 4),
                    ],
                    Text(
                      isAll ? 'All towns' : item,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                        color: color,
                      ),
                    ),
                  ],
                ),
                selected: isSelected,
                selectedColor: primary,
                backgroundColor: AppColors.surface,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(22),
                  side: BorderSide(
                    color: isSelected ? primary : AppColors.border,
                  ),
                ),
                onSelected: (selected) {
                  if (selected) {
                    _onMunicipalitySelected(item);
                  }
                },
              );
            },
          ),
        ),

        const SizedBox(height: 8),

        // CATEGORIES — a few on Home, swipeable; "More" opens the full
        // Categories page.
        SizedBox(
          height: 46,
          child: ListView.builder(
            scrollDirection: Axis.horizontal,
            itemCount: homeCategoryLabels.length + 1,
            itemBuilder: (context, index) {
              final labels = homeCategoryLabels;
              if (index == labels.length) {
                return CategoryChip(
                  label: 'More',
                  icon: Icons.grid_view_rounded,
                  onTap: () => setState(() => _selectedIndex = _categoriesTab),
                );
              }

              final catName = labels[index];
              int? catId;
              if (catName != 'All') {
                final match = apiCategories.where((c) => c.name == catName).firstOrNull;
                catId = match?.id;
              }

              return CategoryChip(
                label: catName,
                selected: selectedCategory == catName,
                onTap: () {
                  _onCategorySelected(catName, catId);
                },
              );
            },
          ),
        ),

        const SizedBox(height: 16),

        // PRODUCTS SECTION — cross-fades between loading, error, empty and
        // the feed instead of cutting from the skeleton straight to cards.
        FadeSwitcher(
          child: SizedBox(
            key: ValueKey(
              _isLoading
                  ? 'loading'
                  : _errorMessage != null
                      ? 'error'
                      : allProducts.isEmpty
                          ? 'empty'
                          : 'feed',
            ),
            width: double.infinity,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: _buildProductsSection(),
            ),
          ),
        ),

        const SizedBox(height: 24),
      ],
    );
  }

  /// The products area under the category chips: the loading skeleton, an
  /// error or empty state, or the featured row, spotlight and product grid.
  List<Widget> _buildProductsSection() {
    return [
      if (_isLoading)
        SkeletonProductGrid(gridDelegate: productGridDelegate(context))
      else if (_errorMessage != null)
        _buildErrorState()
      else if (allProducts.isEmpty)
        _buildEmptyProductsState()
      else ...[
        // FEATURED (Pro/Premium placements, ranked by the server)
        if (featuredProducts.isNotEmpty) ...[
          Row(
            children: [
              Icon(Icons.star_rounded, color: AppColors.warning, size: 22),
              SizedBox(width: 4),
              Text(
                'Featured',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: AppColors.primaryText),
              ),
            ],
          ),
          const SizedBox(height: 10),
          SizedBox(
            key: const Key('featuredProductsSection'),
            height: 104,
            child: ListView.builder(
              scrollDirection: Axis.horizontal,
              itemCount: featuredProducts.length,
              itemBuilder: (context, index) {
                final product = featuredProducts[index];
                return GestureDetector(
                  onTap: () => _openProductDetail(product),
                  child: _buildPopularProductCard(product),
                );
              },
            ),
          ),
          const SizedBox(height: 16),
        ],
        if (allProducts.any((p) => p.hasActiveBagsakPresyo)) ...[
          _buildBagsakPresyoSpotlight(),
          const SizedBox(height: 16),
        ],
        GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          itemCount: allProducts.length,
          gridDelegate: productGridDelegate(context),
          itemBuilder: (context, index) {
            final product = allProducts[index];
            final heroTag = 'home-product-$index-${product.id}';

            return GestureDetector(
              onTap: () {
                _openProductDetail(product, heroTag: heroTag);
              },
              child: ProductCard(product: product, heroTag: heroTag),
            );
          },
        ),
        _buildFeedFooter(),
        // Below the product feed, inside the page's own scroll view, so it
        // never covers products or the bottom navigation.
        const BagsakAniBannerAd(),
      ],
    ];
  }

  /// What sits under the product grid: a spinner while the next page loads, a
  /// retry when one failed, and nothing at all once the catalogue is
  /// exhausted — an "end of list" label would just be noise on a marketplace
  /// that is meant to keep growing.
  Widget _buildFeedFooter() {
    if (_loadMoreFailed) {
      return Padding(
        padding: const EdgeInsets.only(top: 20),
        child: Column(
          children: [
            Text(
              'Could not load more products.',
              style: TextStyle(color: AppColors.secondaryText, fontSize: 13),
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: _retryLoadMore,
              icon: const Icon(Icons.refresh, size: 18),
              label: const Text('Try again'),
            ),
          ],
        ),
      );
    }

    if (_isLoadingMore) {
      return const Padding(
        padding: EdgeInsets.only(top: 20),
        child: Center(
          child: SizedBox(
            width: 24,
            height: 24,
            child: CircularProgressIndicator(strokeWidth: 2.5),
          ),
        ),
      );
    }

    return const SizedBox.shrink();
  }

  /// One-line banner for switching to Seller Mode (or checking a pending
  /// seller application).
  Widget _buildModeBanner({
    required IconData icon,
    required String title,
    required Color titleColor,
    required Color background,
    Color? borderColor,
    required String buttonLabel,
    required Color buttonBackground,
    required Color buttonForeground,
    required VoidCallback onPressed,
  }) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
      margin: const EdgeInsets.only(bottom: 14),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(14),
        border: borderColor == null ? null : Border.all(color: borderColor),
      ),
      child: Row(
        children: [
          Icon(icon, color: titleColor, size: 24),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: titleColor,
                fontWeight: FontWeight.w700,
                fontSize: 14,
              ),
            ),
          ),
          const SizedBox(width: 8),
          PressScale(child: ElevatedButton(
            onPressed: onPressed,
            style: ElevatedButton.styleFrom(
              backgroundColor: buttonBackground,
              foregroundColor: buttonForeground,
              elevation: 0,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              minimumSize: const Size(48, 44),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
            child: Text(
              buttonLabel,
              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
            ),
          )),
        ],
      ),
    );
  }

  // FEATURED PRODUCT CARD
  Widget _buildPopularProductCard(Product product) {
    return Container(
      width: 260,
      margin: const EdgeInsets.only(right: 12),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.border),
      ),
      child: Row(
        children: [
          Container(
            width: 75,
            height: 75,
            decoration: BoxDecoration(
              color: AppColors.inputBackground,
              borderRadius: BorderRadius.circular(10),
            ),
            clipBehavior: Clip.antiAlias,
            child: _buildImageWidget(product.image),
          ),

          const SizedBox(width: 10),

          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  product.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                ),

                // Seller name only when the backend gave one — never a
                // made-up "Local Farmer".
                if (product.seller.isNotEmpty)
                Text(
                  product.seller,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: AppColors.secondaryText,
                    fontSize: 12,
                  ),
                ),

                const SizedBox(height: 2),

                Text(
                  '₱${product.currentEffectivePrice.toStringAsFixed(0)}',
                  maxLines: 1,
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 15,
                    color: AppColors.primaryGreen,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // 🔥 BAGSAK PRESYO SPOTLIGHT
  Widget _buildBagsakPresyoSpotlight() {
    final deals = allProducts.where((p) => p.hasActiveBagsakPresyo).toList();
    if (deals.isEmpty) return const SizedBox.shrink();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '🔥 Bagsak Presyo deals',
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w700,
            color: AppColors.warning,
          ),
        ),
        const SizedBox(height: 10),
        SizedBox(
          height: 124,
          child: ListView.builder(
            scrollDirection: Axis.horizontal,
            itemCount: deals.length,
            itemBuilder: (context, index) {
              final product = deals[index];
              return GestureDetector(
                onTap: () => _openProductDetail(product),
                child: _buildBagsakSpotlightCard(product),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildBagsakSpotlightCard(Product product) {
    final origPrice = product.originalPrice ?? product.price;
    final bagsakPrice = product.bagsakPrice ?? product.price;
    final discount = product.discountPercentString;

    return Container(
      width: 250,
      margin: const EdgeInsets.only(right: 12),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: AppColors.warningSoft,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.warning, width: 1.2),
      ),
      child: Row(
        children: [
          Stack(
            children: [
              Container(
                width: 80,
                height: 80,
                decoration: BoxDecoration(
                  color: AppColors.warningSoft,
                  borderRadius: BorderRadius.circular(10),
                ),
                clipBehavior: Clip.antiAlias,
                child: _buildImageWidget(product.image),
              ),
              if (discount.isNotEmpty)
                Positioned(
                  top: 3,
                  left: 3,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                    decoration: BoxDecoration(
                      color: AppColors.warning,
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Text(
                      discount,
                      style: TextStyle(
                        color: AppColors.onStatus,
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  product.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 14,
                    color: AppColors.primaryText,
                  ),
                ),
                // Seller name only when the backend gave one — never a
                // made-up "Local Farmer".
                if (product.seller.isNotEmpty)
                Text(
                  product.seller,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: AppColors.secondaryText, fontSize: 12),
                ),
                const SizedBox(height: 4),
                Text(
                  '₱${bagsakPrice.toStringAsFixed(0)}/${product.unit ?? 'kg'}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.bold,
                    color: AppColors.warning,
                  ),
                ),
                Text(
                  '₱${origPrice.toStringAsFixed(0)}',
                  maxLines: 1,
                  style: TextStyle(
                    fontSize: 12,
                    color: AppColors.secondaryText,
                    decoration: TextDecoration.lineThrough,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildImageWidget(String? imageSource) {
    if (imageSource == null || imageSource.trim().isEmpty) {
      return Icon(Icons.image_outlined, color: AppColors.secondaryText);
    }
    final trimmed = imageSource.trim();
    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      return Image.network(
        trimmed,
        frameBuilder: skeletonImageFrameBuilder,
        fit: BoxFit.cover,
        errorBuilder: (c, e, s) => Icon(Icons.image_outlined, color: AppColors.secondaryText),
      );
    }
    if (trimmed.startsWith('/media/') || trimmed.startsWith('media/')) {
      final url = trimmed.startsWith('/') ? '${ApiService.baseUrl}$trimmed' : '${ApiService.baseUrl}/$trimmed';
      return Image.network(
        url,
        frameBuilder: skeletonImageFrameBuilder,
        fit: BoxFit.cover,
        errorBuilder: (c, e, s) => Icon(Icons.image_outlined, color: AppColors.secondaryText),
      );
    }
    return Image.asset(
      trimmed,
      fit: BoxFit.cover,
      errorBuilder: (c, e, s) => Icon(Icons.image_outlined, color: AppColors.secondaryText),
    );
  }

  // ERROR STATE
  Widget _buildErrorState() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        children: [
          Icon(Icons.wifi_off_rounded, size: 48, color: AppColors.warning),
          const SizedBox(height: 12),
          // The raw error is for developers; buyers get what to do next.
          Text(
            'Could not load products.\nCheck your internet and try again.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 15, height: 1.4, color: AppColors.primaryText),
          ),
          const SizedBox(height: 16),
          ElevatedButton.icon(
            onPressed: _loadInitialData,
            icon: const Icon(Icons.refresh_rounded),
            label: const Text('Try again'),
          ),
        ],
      ),
    );
  }

  // EMPTY PRODUCTS
  Widget _buildEmptyProductsState() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 45, horizontal: 20),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        children: [
          Icon(
            Icons.shopping_basket_outlined,
            size: 48,
            color: AppColors.secondaryText,
          ),
          SizedBox(height: 12),
          Text(
            'No products yet',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w700,
              color: AppColors.primaryText,
            ),
          ),
        ],
      ),
    );
  }

  // BOTTOM NAVIGATION
  // Home | Map | Orders | Profile. Cart and Messages live in the top bar,
  // and Categories stays one tap away from the Home tab's category row.
  Widget _buildBottomNav(Color primary) {
    // One navigation bar for every buyer tab (Home and Map included), so
    // the Map reads as part of BagsakAni rather than a separate app.
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 6),
      decoration: BoxDecoration(
        color: AppColors.surface,
        boxShadow: [BoxShadow(color: AppColors.shadow.withValues(alpha: 0.12), blurRadius: 6)],
      ),
      child: Row(
        children: [
          _navItem(
            icon: Icons.home_outlined,
            activeIcon: Icons.home,
            label: 'Home',
            selected: _selectedIndex == _homeTab ||
                _selectedIndex == _categoriesTab,
            onTap: () => setState(() => _selectedIndex = _homeTab),
          ),
          _navItem(
            icon: Icons.map_outlined,
            activeIcon: Icons.map,
            label: 'Map',
            selected: _selectedIndex == _mapTab,
            onTap: () => setState(() => _selectedIndex = _mapTab),
          ),
          _navItem(
            icon: Icons.receipt_long_outlined,
            activeIcon: Icons.receipt_long,
            label: 'Orders',
            selected: false,
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const OrdersScreen()),
            ),
          ),
          _navItem(
            icon: Icons.person_outline,
            activeIcon: Icons.person,
            label: 'Profile',
            selected: _selectedIndex == _profileTab,
            onTap: () => setState(() => _selectedIndex = _profileTab),
          ),
        ],
      ),
    );
  }

  Widget _navItem({
    required IconData icon,
    required IconData activeIcon,
    required String label,
    required bool selected,
    required VoidCallback onTap,
    int badgeCount = 0,
  }) {

    // Expanded so every destination shares the bar evenly, whatever the
    // screen width or the label length.
    return Expanded(
      child: Semantics(
        key: ValueKey('buyer-nav-$label'),
        button: true,
        selected: selected,
        label: label,
        excludeSemantics: true,
        child: PressScale(
          pressedScale: 0.94,
          child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(14),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Stack(
                  clipBehavior: Clip.none,
                  children: [
                    // The active destination sits in a soft green pill, so
                    // it reads at a glance even on a small phone. Only the
                    // pill fades; the icon doesn't grow, since tabs are
                    // switched many times a day.
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 180),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: selected
                            ? AppColors.elevatedSurface
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: AnimatedSwitcher(
                        duration: AppMotion.fast,
                        child: Icon(
                          selected ? activeIcon : icon,
                          key: ValueKey(selected),
                          size: 26,
                          color: selected ? AppColors.primaryGreen : AppColors.secondaryText,
                        ),
                      ),
                    ),
                    if (badgeCount > 0)
                      Positioned(
                        right: 2,
                        top: -4,
                        child: Container(
                          constraints: const BoxConstraints(
                            minWidth: 18,
                            minHeight: 18,
                          ),
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: AppColors.brightAccent,
                            borderRadius: BorderRadius.circular(9),
                            border: Border.all(color: AppColors.surface, width: 1.5),
                          ),
                          child: Text(
                            badgeCount > 99 ? '99+' : '$badgeCount',
                            style: TextStyle(
                              color: AppColors.onPrimary,
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 3),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    label,
                    maxLines: 1,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: selected ? AppColors.primaryGreen : AppColors.secondaryText,
                      fontSize: 12.5,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        ),
      ),
    );
  }
}
