import 'dart:async';
import 'package:flutter/material.dart';

import '../../models/product.dart';
import '../../models/category.dart';
import '../../services/api_service.dart';
import '../../services/product_service.dart';
import '../../widgets/product_options_sheet.dart';
import '../../widgets/responsive_layout.dart';
import '../product/product_detail_screen.dart';

class CategoriesScreen extends StatefulWidget {
  final VoidCallback? onBack;

  const CategoriesScreen({super.key, this.onBack});

  @override
  State<CategoriesScreen> createState() => _CategoriesScreenState();
}

class _CategoriesScreenState extends State<CategoriesScreen> {
  List<Category> _apiCategories = [];
  List<Product> _products = [];

  String _selectedCategory = 'All';
  int? _selectedCategoryId;
  String _searchText = '';
  bool _searchOpen = false;
  bool _isLoading = true;
  String? _errorMessage;
  Timer? _debounce;

  // Bumped on every product request so a slow response for a previously
  // tapped category can't overwrite the products of the current one.
  int _productRequestId = 0;

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  Future<void> _loadData() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    final requestId = ++_productRequestId;
    try {
      final catFuture = productService.getCategories();
      final prodFuture = productService.getProducts(
        categoryId: _selectedCategoryId,
        search: _searchText.isNotEmpty ? _searchText : null,
      );

      final results = await Future.wait([catFuture, prodFuture]);
      if (mounted) {
        setState(() {
          _apiCategories = results[0] as List<Category>;
          if (requestId == _productRequestId) {
            _products = results[1] as List<Product>;
          }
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

  Future<void> _fetchFilteredProducts() async {
    final requestId = ++_productRequestId;
    try {
      final products = await productService.getProducts(
        categoryId: _selectedCategoryId,
        search: _searchText.isNotEmpty ? _searchText : null,
      );
      if (mounted && requestId == _productRequestId) {
        setState(() {
          _products = products;
          _errorMessage = null;
        });
      }
    } catch (e) {
      if (mounted && requestId == _productRequestId) {
        setState(() {
          _errorMessage = e.toString();
        });
      }
    }
  }

  void _onCategoryTapped(String label, int? id) {
    setState(() {
      _selectedCategory = label;
      _selectedCategoryId = id;
    });
    _fetchFilteredProducts();
  }

  void _onSearchChanged(String value) {
    _searchText = value;
    if (_debounce?.isActive ?? false) _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 400), () {
      _fetchFilteredProducts();
    });
  }


  Widget _buildProductImage(String? imageSource) {
    if (imageSource == null || imageSource.trim().isEmpty) {
      return const Center(
        child: Icon(Icons.image_outlined, size: 40, color: Color(0xFF175B2A)),
      );
    }
    final trimmed = imageSource.trim();
    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      return Image.network(
        trimmed,
        fit: BoxFit.cover,
        errorBuilder: (c, e, s) => const Center(
          child: Icon(Icons.image_outlined, size: 40, color: Color(0xFF175B2A)),
        ),
      );
    }
    if (trimmed.startsWith('/media/') || trimmed.startsWith('media/')) {
      final url = trimmed.startsWith('/') ? '${ApiService.baseUrl}$trimmed' : '${ApiService.baseUrl}/$trimmed';
      return Image.network(
        url,
        fit: BoxFit.cover,
        errorBuilder: (c, e, s) => const Center(
          child: Icon(Icons.image_outlined, size: 40, color: Color(0xFF175B2A)),
        ),
      );
    }
    return Image.asset(
      trimmed,
      fit: BoxFit.cover,
      errorBuilder: (c, e, s) => const Center(
        child: Icon(Icons.image_outlined, size: 40, color: Color(0xFF175B2A)),
      ),
    );
  }

  void _openProductDetail(Product product) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => ProductDetailScreen(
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
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    const darkGreen = Color(0xFF175B2A);
    const lightGreen = Color(0xFFE8F2EC);
    const softBorder = Color(0xFFD9E5DC);
    const softText = Color(0xFF6B756E);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // HEADER
        Padding(
          padding: const EdgeInsets.only(top: 8, bottom: 10),
          child: Row(
            children: [
              IconButton(
                onPressed: () {
                  if (widget.onBack != null) {
                    widget.onBack!();
                  } else {
                    Navigator.maybePop(context);
                  }
                },
                icon: const Icon(
                  Icons.arrow_back_ios_new_rounded,
                  color: darkGreen,
                ),
                splashRadius: 20,
              ),

              Expanded(
                child: Text(
                  'Categories',
                  style: Theme.of(context).textTheme.titleLarge?.copyWith(
                            fontWeight: FontWeight.w700,
                            color: darkGreen,
                          ) ??
                      const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                        color: darkGreen,
                      ),
                ),
              ),

              Row(
                children: [
                  IconButton(
                    onPressed: () {
                      setState(() {
                        _searchOpen = !_searchOpen;
                      });
                    },
                    icon: const Icon(Icons.search_rounded, color: darkGreen),
                    splashRadius: 20,
                  ),

                  IconButton(
                    onPressed: () {},
                    icon: const Icon(
                      Icons.favorite_border_rounded,
                      color: darkGreen,
                    ),
                    splashRadius: 20,
                  ),
                ],
              ),
            ],
          ),
        ),

        // SEARCH BAR
        if (_searchOpen)
          Container(
            margin: const EdgeInsets.only(bottom: 12),
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              color: const Color(0xFFF3F8F4),
              border: Border.all(color: softBorder),
              borderRadius: BorderRadius.circular(12),
            ),
            child: TextField(
              autofocus: true,
              decoration: const InputDecoration(
                border: InputBorder.none,
                hintText: 'Search products, seller, category',
                hintStyle: TextStyle(color: softText),
              ),
              onChanged: _onSearchChanged,
            ),
          ),

        // CATEGORY CHIPS — "All" plus every category from the API, including
        // ones that have no products yet.
        Wrap(
          spacing: 8,
          runSpacing: 10,
          children: <Category?>[null, ..._apiCategories].map((category) {
            final label = category?.name ?? 'All';
            final catId = category?.id;
            final selected = _selectedCategoryId == catId;

            return GestureDetector(
              onTap: () {
                _onCategoryTapped(label, catId);
              },
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: selected ? darkGreen : const Color(0xFFF3F8F4),
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: selected ? darkGreen : softBorder),
                ),
                child: Text(
                  label,
                  style: TextStyle(
                    color: selected ? Colors.white : darkGreen,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            );
          }).toList(),
        ),

        const SizedBox(height: 16),

        // PRODUCT AREA
        if (_isLoading)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 40),
            child: Center(
              child: CircularProgressIndicator(color: darkGreen),
            ),
          )
        else if (_errorMessage != null)
          _buildErrorState(darkGreen: darkGreen, softBorder: softBorder)
        else if (_products.isEmpty)
          _buildEmptyProductsState(
            darkGreen: darkGreen,
            softBorder: softBorder,
            softText: softText,
          )
        else
          _buildProductGrid(
            darkGreen: darkGreen,
            lightGreen: lightGreen,
            softBorder: softBorder,
            softText: softText,
          ),
      ],
    );
  }

  Widget _buildErrorState({required Color darkGreen, required Color softBorder}) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: softBorder),
      ),
      child: Column(
        children: [
          const Icon(Icons.wifi_off_rounded, size: 40, color: Colors.orange),
          const SizedBox(height: 10),
          Text(
            _errorMessage ?? 'Failed to load products.',
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 13, color: Color(0xFF26352B)),
          ),
          const SizedBox(height: 12),
          ElevatedButton(
            onPressed: _loadData,
            style: ElevatedButton.styleFrom(
              backgroundColor: darkGreen,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
            ),
            child: const Text('Retry'),
          ),
        ],
      ),
    );
  }

  // EMPTY PRODUCTS STATE
  Widget _buildEmptyProductsState({
    required Color darkGreen,
    required Color softBorder,
    required Color softText,
  }) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 45),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: softBorder),
        boxShadow: const [
          BoxShadow(
            color: Color(0x08000000),
            blurRadius: 8,
            offset: Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        children: [
          Container(
            width: 70,
            height: 70,
            decoration: const BoxDecoration(
              color: Color(0xFFE8F2EC),
              shape: BoxShape.circle,
            ),
            child: const Icon(
              Icons.shopping_basket_outlined,
              size: 34,
              color: Color(0xFF75A67C),
            ),
          ),

          const SizedBox(height: 16),

          Text(
            _selectedCategoryId == null
                ? 'No products available yet'
                : 'No products available in $_selectedCategory',
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: Color(0xFF26352B),
            ),
          ),

          const SizedBox(height: 6),

          Text(
            _searchText.isNotEmpty
                ? 'No products match your search in this category.'
                : 'Products will appear here when sellers add them.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 11, height: 1.4, color: softText),
          ),

          const SizedBox(height: 18),

          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
            decoration: BoxDecoration(
              color: const Color(0xFFF3F8F4),
              borderRadius: BorderRadius.circular(20),
            ),
            child: Text(
              _selectedCategory == 'All' ? 'All Categories' : _selectedCategory,
              style: TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w600,
                color: darkGreen,
              ),
            ),
          ),
        ],
      ),
    );
  }

  // PRODUCT GRID
  Widget _buildProductGrid({
    required Color darkGreen,
    required Color lightGreen,
    required Color softBorder,
    required Color softText,
  }) {
    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: _products.length,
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
        final product = _products[index];

        return GestureDetector(
          onTap: () => _openProductDetail(product),
          child: Container(
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: softBorder),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x12000000),
                  blurRadius: 8,
                  offset: Offset(0, 2),
                ),
              ],
            ),
            padding: const EdgeInsets.all(8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: Container(
                      width: double.infinity,
                      color: lightGreen,
                      child: _buildProductImage(product.image),
                    ),
                  ),
                ),

                const SizedBox(height: 8),

                Text(
                  product.name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF26352B),
                    fontSize: 13,
                  ),
                ),

                const SizedBox(height: 4),

                Text(
                  product.seller.isNotEmpty ? product.seller : 'Local Farmer',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Color(0xFF6B756E), fontSize: 11),
                ),

                const SizedBox(height: 8),

                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '₱${product.price.toStringAsFixed(0)}',
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF26352B),
                            fontSize: 13,
                          ),
                        ),

                        Text(
                          product.unit ?? 'per kg',
                          style: const TextStyle(
                            color: Color(0xFF6B756E),
                            fontSize: 11,
                          ),
                        ),
                      ],
                    ),

                    ElevatedButton(
                      onPressed: () => quickAddToCart(context, product),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF2E7D4F),
                        foregroundColor: Colors.white,
                        minimumSize: const Size(0, 0),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 6,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                        elevation: 0,
                      ),
                      child: const Text('+ Add'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
