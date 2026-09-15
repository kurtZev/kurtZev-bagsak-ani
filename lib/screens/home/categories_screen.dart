import 'dart:async';
import 'package:flutter/material.dart';

import '../../models/product.dart';
import '../../models/category.dart';
import '../../services/product_service.dart';
import '../../widgets/product_card.dart';
import '../../widgets/responsive_layout.dart';
import '../../widgets/search_bar.dart';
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
  final TextEditingController _searchController = TextEditingController();
  String _searchText = '';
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
    _searchController.dispose();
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

  void _openProductDetail(Product product) {
    productService.recordProductView(product.id);
    Navigator.push(
      context,
      MaterialPageRoute(
        // Same arguments as Home, so the product can be bought from here.
        builder: (context) => ProductDetailScreen(
          productId: product.id,
          sellerId: product.sellerId,
          product: product,
          productName: product.name,
          productPrice: '₱${product.currentEffectivePrice.toStringAsFixed(0)}',
          productUnit: product.unit ?? '',
          productImage: product.image ?? '',
          sellerName: product.seller,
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
    const softBorder = Color(0xFFD9E5DC);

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
                tooltip: 'Back',
                icon: const Icon(
                  Icons.arrow_back_rounded,
                  color: darkGreen,
                  size: 26,
                ),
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

            ],
          ),
        ),

        // SEARCH BAR — always visible, like on Home.
        AppSearchBar(
          controller: _searchController,
          onChanged: _onSearchChanged,
        ),

        const SizedBox(height: 14),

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
                constraints: const BoxConstraints(minHeight: 44),
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: selected ? darkGreen : const Color(0xFFF3F8F4),
                  borderRadius: BorderRadius.circular(22),
                  border: Border.all(color: selected ? darkGreen : softBorder),
                ),
                child: Text(
                  label,
                  style: TextStyle(
                    color: selected ? Colors.white : const Color(0xFF26352B),
                    fontSize: 14,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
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
          _buildErrorState(softBorder: softBorder)
        else if (_products.isEmpty)
          _buildEmptyProductsState(softBorder: softBorder)
        else
          _buildProductGrid(),
      ],
    );
  }

  Widget _buildErrorState({required Color softBorder}) {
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
          const Icon(Icons.wifi_off_rounded, size: 48, color: Colors.orange),
          const SizedBox(height: 10),
          const Text(
            'Could not load products.\nCheck your internet and try again.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 15, height: 1.4, color: Color(0xFF26352B)),
          ),
          const SizedBox(height: 16),
          ElevatedButton.icon(
            onPressed: _loadData,
            icon: const Icon(Icons.refresh_rounded),
            label: const Text('Try again'),
          ),
        ],
      ),
    );
  }

  // EMPTY PRODUCTS STATE
  Widget _buildEmptyProductsState({required Color softBorder}) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 40),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: softBorder),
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
              fontSize: 16,
              fontWeight: FontWeight.w700,
              color: Color(0xFF26352B),
            ),
          ),
        ],
      ),
    );
  }

  // PRODUCT GRID — the same product card as Home.
  Widget _buildProductGrid() {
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
          mobile: 0.62,
          tablet: 0.68,
          desktop: 0.72,
        ),
        crossAxisSpacing: 14,
        mainAxisSpacing: 14,
      ),
      itemBuilder: (context, index) {
        final product = _products[index];

        return GestureDetector(
          onTap: () => _openProductDetail(product),
          child: ProductCard(product: product),
        );
      },
    );
  }
}
