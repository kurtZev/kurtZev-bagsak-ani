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
import '../../widgets/farmer_banner.dart';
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
import '../../widgets/map/map_palette.dart';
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
            productUnit: product.unit ?? 'per kg',
            productImage: product.image ?? '',
            sellerName: product.seller.isNotEmpty ? product.seller : 'Local Farmer',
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

    // PROFILE
    if (_selectedIndex == _profileTab) {
      return const ProfileScreen();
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
          backgroundColor: MapPalette.background,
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
        // HEADER
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Hello, $greetingName! 👋',
                    style: const TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.bold,
                      color: Color(0xFF26352B),
                    ),
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    'Find fresh produce today',
                    style: TextStyle(color: Color(0xFF6B756E)),
                  ),
                ],
              ),
            ),

            // NOTIFICATION
            GestureDetector(
              onTap: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const NotificationScreen()),
                ).then((_) {
                  if (mounted) setState(() {});
                });
              },
              child: Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xFFD9E5DC)),
                ),
                child: ListenableBuilder(
                  listenable: notificationService,
                  builder: (context, _) {
                    final count = notificationService.unreadCount;
                    return Stack(
                      clipBehavior: Clip.none,
                      children: [
                        const Icon(
                          Icons.notifications_none,
                          color: Color(0xFF175B2A),
                        ),
                        if (count > 0)
                          Positioned(
                            top: -4,
                            right: -4,
                            child: Container(
                              padding: const EdgeInsets.all(3),
                              decoration: const BoxDecoration(
                                color: Colors.red,
                                shape: BoxShape.circle,
                              ),
                              constraints: const BoxConstraints(
                                minWidth: 16,
                                minHeight: 16,
                              ),
                              child: Text(
                                count > 99 ? '99+' : '$count',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 9,
                                  fontWeight: FontWeight.bold,
                                ),
                                textAlign: TextAlign.center,
                              ),
                            ),
                          ),
                      ],
                    );
                  },
                ),
              ),
            ),

            const SizedBox(width: 8),

            // MESSAGES
            GestureDetector(
              onTap: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const ConversationsScreen()),
                );
              },
              child: Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xFFD9E5DC)),
                ),
                child: const Icon(
                  Icons.chat_outlined,
                  color: Color(0xFF175B2A),
                ),
              ),
            ),
          ],
        ),

        const SizedBox(height: 12),

        // SELLER MODE BANNER / SWITCHER
        if (auth.isSellerApproved) ...[
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            margin: const EdgeInsets.only(bottom: 12),
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                colors: [Color(0xFF1B5E20), Color(0xFF2E7D32)],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: [
                const Icon(Icons.storefront_rounded, color: Colors.white, size: 20),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        auth.shopName.isNotEmpty ? auth.shopName : 'Seller Account Active',
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.bold,
                          fontSize: 12,
                        ),
                      ),
                      const Text(
                        'Manage inventory, orders & farm sales',
                        style: TextStyle(color: Colors.white70, fontSize: 10),
                      ),
                    ],
                  ),
                ),
                ElevatedButton(
                  onPressed: () async {
                    await auth.switchMode('seller');
                    if (mounted) {
                      Navigator.pushReplacement(
                        context,
                        MaterialPageRoute(builder: (_) => const SellerDashboardScreen()),
                      );
                    }
                  },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.white,
                    foregroundColor: const Color(0xFF1B5E20),
                    elevation: 0,
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                  ),
                  child: const Text('Seller Mode', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 11)),
                ),
              ],
            ),
          ),
        ] else if (auth.isSellerPending) ...[
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            margin: const EdgeInsets.only(bottom: 12),
            decoration: BoxDecoration(
              color: const Color(0xFFFFF8E1),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: const Color(0xFFFFD54F)),
            ),
            child: Row(
              children: [
                const Icon(Icons.hourglass_top_rounded, color: Color(0xFFE65100), size: 20),
                const SizedBox(width: 8),
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Seller Verification Pending',
                        style: TextStyle(
                          color: Color(0xFFE65100),
                          fontWeight: FontWeight.bold,
                          fontSize: 12,
                        ),
                      ),
                      Text(
                        'Waiting for admin verification before opening seller store.',
                        style: TextStyle(color: Color(0xFF795548), fontSize: 10),
                      ),
                    ],
                  ),
                ),
                ElevatedButton(
                  onPressed: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => const SellerApplicationStatusScreen(),
                      ),
                    );
                  },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFFE65100),
                    foregroundColor: Colors.white,
                    elevation: 0,
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                  ),
                  child: const Text('Status', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 11)),
                ),
              ],
            ),
          ),
        ],

        const SizedBox(height: 12),

        // SEARCH BAR
        SizedBox(
          width: double.infinity,
          child: AppSearchBar(
            controller: _searchController,
            onChanged: _onSearchChanged,
          ),
        ),

        const SizedBox(height: 10),

        // NEARBY STORES — a shortcut into the Map tab, open to every buyer.
        InkWell(
          onTap: () => setState(() => _selectedIndex = _mapTab),
          borderRadius: BorderRadius.circular(12),
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: const Color(0xFFD9E5DC)),
            ),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(7),
                  decoration: const BoxDecoration(
                    color: Color(0xFFEAF4EB),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    Icons.map_outlined,
                    size: 18,
                    color: Color(0xFF175B2A),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Nearby Stores',
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF26352B),
                        ),
                      ),
                      const Text(
                        'Stores and farms near you',
                        style: TextStyle(fontSize: 11, color: Color(0xFF6B756E)),
                      ),
                    ],
                  ),
                ),
                const Icon(
                  Icons.chevron_right_rounded,
                  color: Color(0xFF6B756E),
                ),
              ],
            ),
          ),
        ),

        const SizedBox(height: 10),

        // 4TH DISTRICT OF ILOILO MUNICIPALITY FILTER BAR
        SizedBox(
          height: 34,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: district4Filters.length,
            separatorBuilder: (context, index) => const SizedBox(width: 6),
            itemBuilder: (context, index) {
              final item = district4Filters[index];
              final isSelected = selectedMunicipality == item;
              final isNearMe = item == 'Near Me';

              return ChoiceChip(
                labelPadding: const EdgeInsets.symmetric(horizontal: 4),
                visualDensity: VisualDensity.compact,
                label: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (isNearMe) ...[
                      Icon(
                        Icons.my_location,
                        size: 13,
                        color: isSelected ? Colors.white : const Color(0xFF175B2A),
                      ),
                      const SizedBox(width: 4),
                    ] else if (item == 'All 4th District') ...[
                      Icon(
                        Icons.map_outlined,
                        size: 13,
                        color: isSelected ? Colors.white : const Color(0xFF175B2A),
                      ),
                      const SizedBox(width: 4),
                    ],
                    Flexible(
                      child: Text(
                        item,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                          color: isSelected ? Colors.white : const Color(0xFF26352B),
                        ),
                      ),
                    ),
                  ],
                ),
                selected: isSelected,
                selectedColor: const Color(0xFF175B2A),
                backgroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(18),
                  side: BorderSide(
                    color: isSelected ? const Color(0xFF175B2A) : const Color(0xFFD9E5DC),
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

        // CATEGORIES — the grid button opens the full Categories page.
        Row(
          children: [
            Expanded(
              child: SizedBox(
                height: 40,
                child: ListView.builder(
                  scrollDirection: Axis.horizontal,
                  itemCount: categoryLabels.length,
                  itemBuilder: (context, index) {
                    final catName = categoryLabels[index];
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
            ),
            const SizedBox(width: 6),
            Tooltip(
              message: 'All categories',
              child: InkWell(
                onTap: () => setState(() => _selectedIndex = _categoriesTab),
                borderRadius: BorderRadius.circular(12),
                child: Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xFFD9E5DC)),
                  ),
                  child: const Icon(
                    Icons.grid_view_rounded,
                    size: 20,
                    color: Color(0xFF175B2A),
                  ),
                ),
              ),
            ),
          ],
        ),

        const SizedBox(height: 14),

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
                Icon(Icons.star_rounded, color: Color(0xFF8A6A12), size: 20),
                SizedBox(width: 4),
                Text(
                  'Featured',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: Color(0xFF26352B)),
                ),
              ],
            ),
            const SizedBox(height: 10),
            SizedBox(
              key: const Key('featuredProductsSection'),
              height: 180,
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
                mobile: 0.68,
                tablet: 0.72,
                desktop: 0.75,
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

        const SizedBox(height: 16),

        // POPULAR NEAR YOU
        if (!_isLoading && allProducts.isNotEmpty) ...[
          const Text(
            'Popular Near You',
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w700,
              color: Color(0xFF26352B),
            ),
          ),

          const SizedBox(height: 10),

          SizedBox(
            height: 180,
            child: ListView.builder(
              scrollDirection: Axis.horizontal,
              itemCount: allProducts.length,
              itemBuilder: (context, index) {
                final product = allProducts[index];

                return GestureDetector(
                  onTap: () {
                    _openProductDetail(product);
                  },
                  child: _buildPopularProductCard(product),
                );
              },
            ),
          ),
        ],

        const SizedBox(height: 16),

        // FARMER BANNER
        const FarmerBanner(),

        const SizedBox(height: 16),
      ],
    );
  }

  // POPULAR PRODUCT CARD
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
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),

                const SizedBox(height: 4),

                Text(
                  product.seller.isNotEmpty ? product.seller : 'Local Farmer',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Color(0xFF6B756E),
                    fontSize: 11,
                  ),
                ),

                const SizedBox(height: 7),

                Text(
                  '₱${product.price.toStringAsFixed(0)}',
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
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
        Row(
          children: [
            const Text('🔥', style: TextStyle(fontSize: 18)),
            const SizedBox(width: 6),
            const Expanded(
              child: Text(
                'Bagsak Presyo Surplus Deals',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFFE65100),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
              decoration: BoxDecoration(
                color: const Color(0xFFFFF3E0),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFFFFB74D)),
              ),
              child: Text(
                '${deals.length} active',
                style: const TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.bold,
                  color: Color(0xFFE65100),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 3),
        const Text(
          'Overflowing supply at discounted prices from nearby 4th District farmers',
          style: TextStyle(fontSize: 11, color: Color(0xFF6B756E)),
        ),
        const SizedBox(height: 10),
        SizedBox(
          height: 120,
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
        boxShadow: [
          BoxShadow(
            color: const Color(0xFFE65100).withValues(alpha: 0.06),
            blurRadius: 6,
            offset: const Offset(0, 2),
          ),
        ],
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
                        fontSize: 8,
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
                    fontSize: 13,
                    color: Color(0xFF26352B),
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  product.seller.isNotEmpty ? product.seller : 'Local Farmer',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Color(0xFF6B756E), fontSize: 11),
                ),
                const SizedBox(height: 5),
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        '₱${origPrice.toStringAsFixed(0)}',
                        style: const TextStyle(
                          fontSize: 11,
                          color: Colors.grey,
                          decoration: TextDecoration.lineThrough,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        '₱${bagsakPrice.toStringAsFixed(0)}/${product.unit ?? 'kg'}',
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.bold,
                          color: Color(0xFFE65100),
                        ),
                      ),
                    ),
                  ],
                ),
                if (product.bagsakReason.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFFE0B2),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Text(
                      product.bagsakReason,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Color(0xFFE65100),
                        fontSize: 9,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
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
          const Icon(Icons.wifi_off_rounded, size: 45, color: Colors.orange),
          const SizedBox(height: 12),
          Text(
            _errorMessage ?? 'Failed to load products.',
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 13, color: Color(0xFF26352B)),
          ),
          const SizedBox(height: 12),
          ElevatedButton(
            onPressed: _loadInitialData,
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF175B2A),
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
            ),
            child: const Text('Retry'),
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
            size: 45,
            color: Color(0xFFB8C2B8),
          ),
          SizedBox(height: 12),
          Text(
            'No products available yet',
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: Color(0xFF26352B),
            ),
          ),
          SizedBox(height: 5),
          Text(
            'Products will appear here when sellers add them.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 11, color: Color(0xFF6B756E)),
          ),
        ],
      ),
    );
  }

  // BOTTOM NAVIGATION
  // Home | Map | Cart | Messages | Orders | Profile. Categories stays one tap
  // away from the Home tab's category row.
  Widget _buildBottomNav(Color primary) {
    return Consumer<CartService>(
      builder: (context, cart, _) {
        // A dark rounded bar floating above the content, with the active
        // destination in an orange pill — the Map tab is always one tap away.
        return Container(
          margin: const EdgeInsets.fromLTRB(10, 4, 10, 8),
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
          decoration: BoxDecoration(
            color: MapPalette.surface,
            borderRadius: BorderRadius.circular(26),
            border: Border.all(color: MapPalette.outline),
            boxShadow: const [
              BoxShadow(color: Color(0x33000000), blurRadius: 14, offset: Offset(0, 4)),
            ],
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
                label: 'Messages',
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
    const active = MapPalette.accentOnDark;
    const inactive = MapPalette.onSurfaceMuted;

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
          borderRadius: BorderRadius.circular(18),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Stack(
                  clipBehavior: Clip.none,
                  children: [
                    // The active destination sits in an orange pill, so it
                    // reads at a glance even on a small phone.
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 180),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 13,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: selected
                            ? MapPalette.accentSoft
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: selected
                              ? MapPalette.accent.withValues(alpha: 0.6)
                              : Colors.transparent,
                        ),
                      ),
                      child: Icon(
                        selected ? activeIcon : icon,
                        size: 23,
                        color: selected ? active : inactive,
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
                            color: MapPalette.accent,
                            borderRadius: BorderRadius.circular(9),
                            border: Border.all(color: MapPalette.surface, width: 1.5),
                          ),
                          child: Text(
                            badgeCount > 99 ? '99+' : '$badgeCount',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 10,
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
                      color: selected ? active : inactive,
                      fontSize: 11.5,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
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
