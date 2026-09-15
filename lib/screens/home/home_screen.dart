import 'dart:async';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../models/product.dart';
import '../../models/category.dart';
import '../../services/api_service.dart';
import '../../services/product_service.dart';
import '../../services/cart_service.dart';
import '../../services/location_service.dart';
import '../../services/notification_service.dart';
import '../../widgets/category_chip.dart';
import '../../widgets/product_card.dart';
import '../../widgets/search_bar.dart';
import '../../widgets/responsive_layout.dart';

import '../product/product_detail_screen.dart';
import 'notification_screen.dart';
import 'categories_screen.dart';
import '../cart/cart_screen.dart';
import '../orders/orders_screen.dart';
import '../profile/profile_screen.dart';
import '../seller/seller_dashboard_screen.dart';
import '../seller/seller_application_status_screen.dart';
import '../chat/conversations_screen.dart';
import '../stores/nearby_stores_screen.dart';
import '../../services/auth_provider.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final TextEditingController _searchController = TextEditingController();
  Timer? _debounce;

  String selectedCategory = 'All';
  int? selectedCategoryId;

  // Destinations this screen renders itself. Messages and Orders open as
  // their own pages.
  static const int _homeTab = 0;
  static const int _categoriesTab = 1;
  static const int _cartTab = 2;
  static const int _mapTab = 3;
  static const int _profileTab = 4;

  int _selectedIndex = _homeTab;

  bool _isLoading = true;
  String? _errorMessage;

  // Buyer Location & Recommendation State
  LocationCoordinates? _buyerLocation;

  // PRODUCTS & CATEGORIES
  List<Product> allProducts = [];
  List<Product> featuredProducts = [];
  List<Category> apiCategories = [];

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
    _loadInitialData();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _searchController.dispose();
    super.dispose();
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
        setState(() {
          apiCategories = results[0] as List<Category>;
          allProducts = results[1] as List<Product>;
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

      final products = await productService.getProducts(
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
          allProducts = products;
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
  void _openProductDetail(Product product) {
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
          );
        },
      ),
    );
  }

  // BUILD
  @override
  Widget build(BuildContext context) {
    const primary = Color(0xFF175B2A);

    // PROFILE — keeps the same bottom bar as every other buyer tab.
    if (_selectedIndex == _profileTab) {
      return ProfileScreen(bottomBar: _buildBottomNav(primary));
    }

    // CART
    if (_selectedIndex == _cartTab) {
      return ChangeNotifierProvider.value(
        value: cartService,
        child: const CartScreen(),
      );
    }

    // MAP — full-bleed, so it skips the scrolling page wrapper below. The
    // bottom navigation stays visible underneath it.
    if (_selectedIndex == _mapTab) {
      return ChangeNotifierProvider.value(
        value: cartService,
        child: Scaffold(
          backgroundColor: const Color(0xFFF8FAF8),
          body: SafeArea(
            child: Column(
              children: [
                const Expanded(child: NearbyStoresScreen(embedded: true)),
                _buildBottomNav(primary),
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
      body = _buildHomeContent(primary);
    }

    return ChangeNotifierProvider.value(
      value: cartService,
      child: Scaffold(
        backgroundColor: const Color(0xFFF8FAF8),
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
                      color: primary,
                      onRefresh: _loadInitialData,
                      child: SingleChildScrollView(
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
                        child: body,
                      ),
                    ),
                  ),
                  _buildBottomNav(primary),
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
        // HEADER — greeting and notifications. Chat lives in the bottom bar.
        Row(
          children: [
            Expanded(
              child: Text(
                'Hello, $greetingName! 👋',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.bold,
                  color: Color(0xFF26352B),
                ),
              ),
            ),
            const SizedBox(width: 8),
            _buildNotificationButton(),
          ],
        ),

        const SizedBox(height: 14),

        // SELLER MODE BANNER / SWITCHER
        if (auth.isSellerApproved)
          _buildModeBanner(
            icon: Icons.storefront_rounded,
            title: auth.shopName.isNotEmpty ? auth.shopName : 'Your shop',
            titleColor: Colors.white,
            background: primary,
            buttonLabel: 'Seller Mode',
            buttonBackground: Colors.white,
            buttonForeground: primary,
            onPressed: () async {
              await auth.switchMode('seller');
              if (mounted) {
                Navigator.pushReplacement(
                  context,
                  MaterialPageRoute(builder: (_) => const SellerDashboardScreen()),
                );
              }
            },
          )
        else if (auth.isSellerPending)
          _buildModeBanner(
            icon: Icons.hourglass_top_rounded,
            title: 'Seller approval pending',
            titleColor: const Color(0xFF8A3A00),
            background: const Color(0xFFFFF8E1),
            borderColor: const Color(0xFFFFD54F),
            buttonLabel: 'View',
            buttonBackground: const Color(0xFFB84A00),
            buttonForeground: Colors.white,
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
              final color = isSelected ? Colors.white : const Color(0xFF26352B);

              return ChoiceChip(
                showCheckmark: false,
                label: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (isNearMe || isAll) ...[
                      Icon(
                        isNearMe ? Icons.my_location : Icons.location_on_outlined,
                        size: 17,
                        color: isSelected ? Colors.white : primary,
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
                backgroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(22),
                  side: BorderSide(
                    color: isSelected ? primary : const Color(0xFFD9E5DC),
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

        // PRODUCTS SECTION
        if (_isLoading)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 40),
            child: Center(
              child: CircularProgressIndicator(color: Color(0xFF175B2A)),
            ),
          )
        else if (_errorMessage != null)
          _buildErrorState()
        else if (allProducts.isEmpty)
          _buildEmptyProductsState()
        else ...[
          // FEATURED (Pro/Premium placements, ranked by the server)
          if (featuredProducts.isNotEmpty) ...[
            const Row(
              children: [
                Icon(Icons.star_rounded, color: Color(0xFF8A6A12), size: 22),
                SizedBox(width: 4),
                Text(
                  'Featured',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: Color(0xFF26352B)),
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
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: Responsive.gridColumns(
                context: context,
                mobile: 2,
                tablet: 3,
                desktop: 4,
                wide: 5,
              ),
              childAspectRatio: Responsive.value(
                context: context,
                mobile: 0.62,
                tablet: 0.68,
                desktop: 0.72,
              ),
              crossAxisSpacing: 14,
              mainAxisSpacing: 14,
            ),
            itemBuilder: (context, index) {
              final product = allProducts[index];

              return GestureDetector(
                onTap: () {
                  _openProductDetail(product);
                },
                child: ProductCard(product: product),
              );
            },
          ),
        ],

        const SizedBox(height: 24),
      ],
    );
  }

  /// Bell with the unread count, sized as a full tap target.
  Widget _buildNotificationButton() {
    return ListenableBuilder(
      listenable: notificationService,
      builder: (context, _) {
        final count = notificationService.unreadCount;
        return Material(
          color: Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: const BorderSide(color: Color(0xFFD9E5DC)),
          ),
          child: InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: () {
              Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const NotificationScreen()),
              ).then((_) {
                if (mounted) setState(() {});
              });
            },
            child: Semantics(
              button: true,
              label: count > 0 ? 'Notifications, $count unread' : 'Notifications',
              excludeSemantics: true,
              child: SizedBox(
                width: 52,
                height: 52,
                child: Stack(
                  clipBehavior: Clip.none,
                  alignment: Alignment.center,
                  children: [
                    const Icon(
                      Icons.notifications_none,
                      size: 28,
                      color: Color(0xFF175B2A),
                    ),
                    if (count > 0)
                      Positioned(
                        top: 6,
                        right: 6,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          decoration: BoxDecoration(
                            color: const Color(0xFFC62828),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          constraints: const BoxConstraints(minWidth: 20, minHeight: 20),
                          alignment: Alignment.center,
                          child: Text(
                            count > 99 ? '99+' : '$count',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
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
          ElevatedButton(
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
          ),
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
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFE0E8E1)),
      ),
      child: Row(
        children: [
          Container(
            width: 75,
            height: 75,
            decoration: BoxDecoration(
              color: const Color(0xFFF3F8F4),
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
                  style: const TextStyle(
                    color: Color(0xFF5C665F),
                    fontSize: 12,
                  ),
                ),

                const SizedBox(height: 2),

                Text(
                  '₱${product.currentEffectivePrice.toStringAsFixed(0)}',
                  maxLines: 1,
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 15,
                    color: Color(0xFF175B2A),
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
        const Text(
          '🔥 Bagsak Presyo deals',
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w700,
            color: Color(0xFFB84A00),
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
        color: const Color(0xFFFFFBF5),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFFFCC80), width: 1.2),
      ),
      child: Row(
        children: [
          Stack(
            children: [
              Container(
                width: 80,
                height: 80,
                decoration: BoxDecoration(
                  color: const Color(0xFFFFE0B2),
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
                      color: const Color(0xFFE65100),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Text(
                      discount,
                      style: const TextStyle(
                        color: Colors.white,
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
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 14,
                    color: Color(0xFF26352B),
                  ),
                ),
                // Seller name only when the backend gave one — never a
                // made-up "Local Farmer".
                if (product.seller.isNotEmpty)
                Text(
                  product.seller,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Color(0xFF5C665F), fontSize: 12),
                ),
                const SizedBox(height: 4),
                Text(
                  '₱${bagsakPrice.toStringAsFixed(0)}/${product.unit ?? 'kg'}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.bold,
                    color: Color(0xFFB84A00),
                  ),
                ),
                Text(
                  '₱${origPrice.toStringAsFixed(0)}',
                  maxLines: 1,
                  style: const TextStyle(
                    fontSize: 12,
                    color: Color(0xFF6B756E),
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
      return const Icon(Icons.image_outlined, color: Color(0xFFB8C2B8));
    }
    final trimmed = imageSource.trim();
    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      return Image.network(
        trimmed,
        fit: BoxFit.cover,
        errorBuilder: (c, e, s) => const Icon(Icons.image_outlined, color: Color(0xFFB8C2B8)),
      );
    }
    if (trimmed.startsWith('/media/') || trimmed.startsWith('media/')) {
      final url = trimmed.startsWith('/') ? '${ApiService.baseUrl}$trimmed' : '${ApiService.baseUrl}/$trimmed';
      return Image.network(
        url,
        fit: BoxFit.cover,
        errorBuilder: (c, e, s) => const Icon(Icons.image_outlined, color: Color(0xFFB8C2B8)),
      );
    }
    return Image.asset(
      trimmed,
      fit: BoxFit.cover,
      errorBuilder: (c, e, s) => const Icon(Icons.image_outlined, color: Color(0xFFB8C2B8)),
    );
  }

  // ERROR STATE
  Widget _buildErrorState() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE1E8E1)),
      ),
      child: Column(
        children: [
          const Icon(Icons.wifi_off_rounded, size: 48, color: Colors.orange),
          const SizedBox(height: 12),
          // The raw error is for developers; buyers get what to do next.
          const Text(
            'Could not load products.\nCheck your internet and try again.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 15, height: 1.4, color: Color(0xFF26352B)),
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
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE1E8E1)),
      ),
      child: const Column(
        children: [
          Icon(
            Icons.shopping_basket_outlined,
            size: 48,
            color: Color(0xFF9AA79C),
          ),
          SizedBox(height: 12),
          Text(
            'No products yet',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w700,
              color: Color(0xFF26352B),
            ),
          ),
        ],
      ),
    );
  }

  // BOTTOM NAVIGATION
  // Home | Map | Cart | Chat | Orders | Profile. Categories stays one tap
  // away from the Home tab's category row.
  Widget _buildBottomNav(Color primary) {
    return Consumer<CartService>(
      builder: (context, cart, _) {
        // One navigation bar for every buyer tab (Home and Map included), so
        // the Map reads as part of BagsakAni rather than a separate app.
        return Container(
          padding: const EdgeInsets.symmetric(vertical: 6),
          decoration: const BoxDecoration(
            color: Colors.white,
            boxShadow: [BoxShadow(color: Colors.black12, blurRadius: 6)],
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
                icon: Icons.shopping_cart_outlined,
                activeIcon: Icons.shopping_cart,
                label: 'Cart',
                selected: _selectedIndex == _cartTab,
                badgeCount: cart.count,
                onTap: () => setState(() => _selectedIndex = _cartTab),
              ),
              _navItem(
                icon: Icons.chat_bubble_outline,
                activeIcon: Icons.chat_bubble,
                label: 'Chat',
                selected: false,
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const ConversationsScreen()),
                ),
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
      },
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
    const primary = Color(0xFF175B2A);
    const inactive = Color(0xFF5C665F);

    // Expanded so every destination shares the bar evenly, whatever the
    // screen width or the label length.
    return Expanded(
      child: Semantics(
        key: ValueKey('buyer-nav-$label'),
        button: true,
        selected: selected,
        label: label,
        excludeSemantics: true,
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
                    // it reads at a glance even on a small phone.
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 180),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: selected
                            ? const Color(0xFFE8F2EC)
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Icon(
                        selected ? activeIcon : icon,
                        size: 26,
                        color: selected ? primary : inactive,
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
                            color: const Color(0xFF2E7D4F),
                            borderRadius: BorderRadius.circular(9),
                            border: Border.all(color: Colors.white, width: 1.5),
                          ),
                          child: Text(
                            badgeCount > 99 ? '99+' : '$badgeCount',
                            style: const TextStyle(
                              color: Colors.white,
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
                      color: selected ? primary : inactive,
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
    );
  }
}
