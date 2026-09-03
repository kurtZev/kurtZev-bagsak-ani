import 'dart:async';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../models/product.dart';
import '../../models/category.dart';
import '../../services/api_service.dart';
import '../../services/product_service.dart';
import '../../services/cart_service.dart';
import '../../widgets/category_chip.dart';
import '../../widgets/product_card.dart';
import '../../widgets/search_bar.dart';
import '../../widgets/farmer_banner.dart';

import '../product/product_detail_screen.dart';
import 'notification_screen.dart';
import 'categories_screen.dart';
import '../cart/cart_screen.dart';
import '../orders/orders_screen.dart';
import '../profile/profile_screen.dart';
import '../seller/become_a_seller_screen.dart';
import '../seller/seller_dashboard_screen.dart';
import '../seller/seller_application_status_screen.dart';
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
  int _selectedIndex = 0;

  bool _isLoading = true;
  String? _errorMessage;

  // PRODUCTS & CATEGORIES
  List<Product> allProducts = [];
  List<Category> apiCategories = [];

  final List<String> defaultCategories = [
    'All',
    'Vegetables',
    'Fruits',
    'Grains',
    'Root Crops',
    'Herbs',
    'Other Produce',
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
      final categoriesFuture = productService.getCategories();
      final productsFuture = productService.getProducts();

      final results = await Future.wait([categoriesFuture, productsFuture]);
      if (mounted) {
        setState(() {
          apiCategories = results[0] as List<Category>;
          allProducts = results[1] as List<Product>;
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

  Future<void> _fetchProducts({String? search, int? categoryId}) async {
    try {
      final products = await productService.getProducts(
        search: search,
        categoryId: categoryId,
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
      _fetchProducts(
        search: value.trim(),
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
    if (apiCategories.isEmpty) {
      return defaultCategories;
    }
    final list = ['All'];
    list.addAll(apiCategories.map((c) => c.name));
    return list;
  }

  // OPEN PRODUCT DETAILS
  void _openProductDetail(Product product) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) {
          return ProductDetailScreen(
            productName: product.name,
            productPrice: '₱${product.price.toStringAsFixed(0)}',
            productUnit: product.unit ?? 'per kg',
            productImage: product.image ?? '',
            sellerName: product.seller.isNotEmpty ? product.seller : 'Local Farmer',
            sellerLocation: product.sellerLocation,
            sellerRating: product.sellerRating,
            sellerImage: product.sellerImage,
            productDescription: product.description,
            stock: product.stock,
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
    if (_selectedIndex == 4) {
      return const ProfileScreen();
    }

    // CART
    if (_selectedIndex == 2) {
      return ChangeNotifierProvider.value(
        value: cartService,
        child: const CartScreen(),
      );
    }

    // BODY
    Widget body;
    if (_selectedIndex == 1) {
      body = CategoriesScreen(
        onBack: () {
          setState(() {
            _selectedIndex = 0;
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
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(
                children: [
                  Expanded(
                    child: RefreshIndicator(
                      color: primary,
                      onRefresh: _loadInitialData,
                      child: SingleChildScrollView(
                        physics: const AlwaysScrollableScrollPhysics(),
                        padding: const EdgeInsets.all(16),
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
                  Icons.notifications_none,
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
                    if (context.mounted) {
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

        // CATEGORIES
        SizedBox(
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
        else
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: allProducts.length,
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 2,
              childAspectRatio: 0.68,
              crossAxisSpacing: 12,
              mainAxisSpacing: 12,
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
  Widget _buildBottomNav(Color primary) {
    return Consumer<CartService>(
      builder: (context, cart, _) {
        return Container(
          padding: const EdgeInsets.symmetric(vertical: 8),
          decoration: const BoxDecoration(
            color: Colors.white,
            boxShadow: [BoxShadow(color: Colors.black12, blurRadius: 6)],
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: [
              _navItem(icon: Icons.home, label: 'Home', index: 0),
              _navItem(icon: Icons.grid_view, label: 'Categories', index: 1),

              // CART
              Stack(
                clipBehavior: Clip.none,
                children: [
                  GestureDetector(
                    onTap: () {
                      setState(() {
                        _selectedIndex = 2;
                      });
                    },
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.shopping_cart,
                          color: _selectedIndex == 2
                              ? primary
                              : const Color(0xFF6B756E),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'Cart',
                          style: TextStyle(
                            color: _selectedIndex == 2
                                ? primary
                                : const Color(0xFF6B756E),
                            fontSize: 12,
                            fontWeight: _selectedIndex == 2
                                ? FontWeight.w600
                                : FontWeight.w400,
                          ),
                        ),
                      ],
                    ),
                  ),

                  // CART BADGE
                  if (cart.count > 0)
                    Positioned(
                      right: -6,
                      top: -5,
                      child: Container(
                        constraints: const BoxConstraints(
                          minWidth: 20,
                          minHeight: 20,
                        ),
                        padding: const EdgeInsets.symmetric(horizontal: 5),
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: const Color(0xFF2E7D4F),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          cart.count.toString(),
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

              // ORDERS
              GestureDetector(
                onTap: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const OrdersScreen()),
                  );
                },
                child: const Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.receipt_long, color: Color(0xFF6B756E)),
                    SizedBox(height: 4),
                    Text(
                      'Orders',
                      style: TextStyle(color: Color(0xFF6B756E), fontSize: 12),
                    ),
                  ],
                ),
              ),

              // PROFILE
              _navItem(icon: Icons.person, label: 'Profile', index: 4),
            ],
          ),
        );
      },
    );
  }

  Widget _navItem({
    required IconData icon,
    required String label,
    required int index,
  }) {
    final bool selected = _selectedIndex == index;

    return GestureDetector(
      onTap: () {
        setState(() {
          _selectedIndex = index;
        });
      },
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            icon,
            color: selected ? const Color(0xFF175B2A) : const Color(0xFF6B756E),
          ),
          const SizedBox(height: 4),
          Text(
            label,
            style: TextStyle(
              color: selected
                  ? const Color(0xFF175B2A)
                  : const Color(0xFF6B756E),
              fontSize: 12,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
            ),
          ),
        ],
      ),
    );
  }
}
