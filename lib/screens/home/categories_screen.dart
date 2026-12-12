import 'dart:async';
import 'package:flutter/material.dart';

import '../../models/paginated.dart';
import '../../models/product.dart';
import '../../models/category.dart';
import '../../services/product_service.dart';
import '../../widgets/category_chip.dart';
import '../../widgets/motion.dart';
import '../../widgets/product_card.dart';
import '../../widgets/search_bar.dart';
import '../../widgets/top_nav_actions.dart';
import '../product/product_detail_screen.dart';
import '../../theme/app_colors.dart';
import '../../widgets/skeleton/skeleton_layouts.dart';

import 'package:bagsak_ani/theme/app_tokens.dart';
import 'package:bagsak_ani/widgets/state_view.dart';
import 'package:bagsak_ani/utils/peso.dart';
import 'package:bagsak_ani/localization/l10n.dart';
import '../../widgets/app_back_button.dart';
class CategoriesScreen extends StatefulWidget {
  final VoidCallback? onBack;

  const CategoriesScreen({super.key, this.onBack});

  @override
  State<CategoriesScreen> createState() => _CategoriesScreenState();
}

class _CategoriesScreenState extends State<CategoriesScreen> {
  List<Category> _apiCategories = [];
  List<Product> _products = [];

  String _selectedCategory = l10n.all;
  int? _selectedCategoryId;
  final TextEditingController _searchController = TextEditingController();
  String _searchText = '';
  bool _isLoading = true;
  String? _errorMessage;
  Timer? _debounce;

  // Bumped on every product request so a slow response for a previously
  // tapped category can't overwrite the products of the current one.
  int _productRequestId = 0;

  // Paging state. This screen renders as a plain Column inside the Home
  // screen's scroll view, so it has no scroll position of its own to watch --
  // the next page is requested by an explicit button under the grid rather
  // than on scroll.
  int _productPage = 1;
  bool _hasMoreProducts = false;
  bool _isLoadingMore = false;
  bool _loadMoreFailed = false;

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
            final firstPage = results[1] as PaginatedResult<Product>;
            _products = firstPage.items;
            _productPage = firstPage.page;
            _hasMoreProducts = firstPage.hasMore;
            _loadMoreFailed = false;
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
      final firstPage = await productService.getProducts(
        categoryId: _selectedCategoryId,
        search: _searchText.isNotEmpty ? _searchText : null,
      );
      if (mounted && requestId == _productRequestId) {
        setState(() {
          // A new category or search is a new result set: paging restarts.
          _products = firstPage.items;
          _productPage = firstPage.page;
          _hasMoreProducts = firstPage.hasMore;
          _loadMoreFailed = false;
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

  /// Appends the next page for the current category and search.
  ///
  /// Shares the `_productRequestId` guard with the other fetches, so a page
  /// that arrives after the buyer has switched category is discarded instead
  /// of being appended to a grid it does not belong to.
  Future<void> _loadMoreProducts() async {
    if (_isLoadingMore || !_hasMoreProducts) return;

    final requestId = _productRequestId;
    setState(() {
      _isLoadingMore = true;
      _loadMoreFailed = false;
    });

    try {
      final next = await productService.getProducts(
        categoryId: _selectedCategoryId,
        search: _searchText.isNotEmpty ? _searchText : null,
        page: _productPage + 1,
      );
      if (!mounted || requestId != _productRequestId) return;
      setState(() {
        final seen = _products.map((p) => p.id).toSet();
        _products = [..._products, ...next.items.where((p) => seen.add(p.id))];
        _productPage = next.page;
        _hasMoreProducts = next.hasMore;
        _isLoadingMore = false;
      });
    } catch (e) {
      debugPrint('[CategoriesScreen] Could not load page ${_productPage + 1}: $e');
      if (!mounted || requestId != _productRequestId) return;
      setState(() {
        _isLoadingMore = false;
        _loadMoreFailed = true;
      });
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

  void _openProductDetail(Product product, {Object? heroTag}) {
    productService.recordProductView(product.id);
    Navigator.push(
      context,
      MaterialPageRoute(
        // Same arguments as Home, so the product can be bought from here.
        builder: (context) => ProductDetailScreen(
          productId: product.id,
          sellerId: product.sellerId,
          product: product,
          heroTag: heroTag,
          productName: product.name,
          productPrice: formatPeso(product.currentEffectivePrice),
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

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // HEADER
        Padding(
          padding: const EdgeInsets.only(top: AppSpace.sm, bottom: AppSpace.md),
          child: Row(
            children: [
              AppBackButton(onPressed: () {
                  if (widget.onBack != null) {
                    widget.onBack!();
                  } else {
                    Navigator.maybePop(context);
                  }
                }),

              Expanded(
                child: Text(
                  l10n.categories,
                  style: context.text.titleLarge!.copyWith(
                        color: AppColors.primaryGreen,
                      ),
                ),
              ),

              const TopNavActions(),
            ],
          ),
        ),

        // SEARCH BAR — always visible, like on Home.
        AppSearchBar(
          controller: _searchController,
          onChanged: _onSearchChanged,
        ),

        const SizedBox(height: AppSpace.lg),

        // CATEGORY CHIPS — "All" plus every category from the API, including
        // ones that have no products yet.
        Wrap(
          spacing: 8,
          runSpacing: 10,
          children: <Category?>[null, ..._apiCategories].map((category) {
            final label = category?.name ?? l10n.all;
            final catId = category?.id;
            final selected = _selectedCategoryId == catId;

            // Shrinks slightly under the finger; the selected color eases in
            // quickly rather than snapping.
            return PressScale(
              child: GestureDetector(
                onTap: () {
                  _onCategoryTapped(label, catId);
                },
                child: AnimatedContainer(
                  duration: AppMotion.fast,
                  curve: AppMotion.ease,
                  constraints: const BoxConstraints(minHeight: 48),
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpace.lg,
                    vertical: AppSpace.md,
                  ),
                  decoration: BoxDecoration(
                    color: selected ? AppColors.primaryGreen : AppColors.inputBackground,
                    borderRadius: BorderRadius.circular(AppRadius.xl),
                    border: Border.all(color: selected ? AppColors.primaryGreen : AppColors.border),
                  ),
                  child: AnimatedDefaultTextStyle(
                    duration: AppMotion.fast,
                    curve: AppMotion.ease,
                    style: TextStyle(
                      fontFamily: 'Poppins',
                      color: selected ? AppColors.onPrimary : AppColors.primaryText,
                      fontSize: AppTextSize.body,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          categoryIconFor(label),
                          size: 18,
                          color: selected ? AppColors.onPrimary : AppColors.primaryGreen,
                        ),
                        const SizedBox(width: AppSpace.sm),
                        Text(label),
                      ],
                    ),
                  ),
                ),
              ),
            );
          }).toList(),
        ),

        // Category names still on their way from the API: placeholder pills
        // after "All" instead of an empty row.
        if (_isLoading && _apiCategories.isEmpty) ...[
          const SizedBox(height: AppSpace.md),
          const SkeletonChips(),
        ],

        const SizedBox(height: AppSpace.lg),

        // PRODUCT AREA
        if (_isLoading)
          SkeletonProductGrid(gridDelegate: productGridDelegate(context))
        else if (_errorMessage != null)
          _buildErrorState()
        else if (_products.isEmpty)
          _buildEmptyProductsState()
        else ...[
          _buildProductGrid(),
          _buildLoadMore(),
        ],
      ],
    );
  }

  Widget _buildErrorState() {
    return StateView.offline(
      title: l10n.couldNotLoadProducts,
      onAction: _loadData,
    );
  }

  // EMPTY PRODUCTS STATE
  Widget _buildEmptyProductsState() {
    return StateView.empty(
      title: _selectedCategoryId == null
          ? l10n.noProductsAvailableYet
          : l10n.noProductsAvailableIn(_selectedCategory),
      icon: Icons.shopping_basket_outlined,
    );
  }

  // PRODUCT GRID — the same product card as Home.
  Widget _buildProductGrid() {
    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: _products.length,
      gridDelegate: productGridDelegate(context),
      itemBuilder: (context, index) {
        final product = _products[index];
        final heroTag = 'categories-product-$index-${product.id}';

        return GestureDetector(
          onTap: () => _openProductDetail(product, heroTag: heroTag),
          child: ProductCard(product: product, heroTag: heroTag),
        );
      },
    );
  }

  /// Under the grid: the control that pulls the next page, a spinner while it
  /// is in flight, or a retry when it failed. Nothing once the last page has
  /// arrived.
  Widget _buildLoadMore() {
    if (_isLoadingMore) {
      return const Padding(
        padding: EdgeInsets.only(top: AppSpace.xl),
        child: Center(
          child: SizedBox(
            width: 24,
            height: 24,
            child: CircularProgressIndicator(strokeWidth: 2.5),
          ),
        ),
      );
    }

    if (!_hasMoreProducts) return const SizedBox.shrink();

    return Padding(
      padding: const EdgeInsets.only(top: AppSpace.xl),
      child: Column(
        children: [
          if (_loadMoreFailed) ...[
            Text(
              l10n.couldNotLoadMoreProducts,
              style: context.text.bodySmall,
            ),
            const SizedBox(height: AppSpace.sm),
          ],
          OutlinedButton.icon(
            onPressed: _loadMoreProducts,
            icon: Icon(
              _loadMoreFailed ? Icons.refresh : Icons.expand_more_rounded,
              size: 18,
            ),
            label: Text(_loadMoreFailed ? l10n.tryAgain2 : l10n.showMore),
          ),
        ],
      ),
    );
  }
}
