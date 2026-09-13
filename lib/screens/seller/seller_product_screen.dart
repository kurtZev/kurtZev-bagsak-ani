import 'package:flutter/material.dart';

import '../../services/api_service.dart';
import '../../services/subscription_service.dart';
import 'product_repository_screen.dart';
import 'seller_edit_product_screen.dart';
import 'seller_subscription_screen.dart';
import 'package:bagsak_ani/widgets/app_snackbar.dart';

/// ============================================================================
/// SELLER PRODUCT SCREEN
/// ============================================================================

class SellerProductScreen extends StatefulWidget {
  const SellerProductScreen({super.key});

  @override
  State<SellerProductScreen> createState() => _SellerProductScreenState();
}

class _SellerProductScreenState extends State<SellerProductScreen> {
  static const Color darkGreen = Color(0xFF1B4332);

  final TextEditingController _searchController = TextEditingController();
  final ProductRepository _repo = ProductRepository.instance;
  final SubscriptionService _subService = subscriptionService;

  String _query = '';
  bool _activeOnly = false;

  @override
  void initState() {
    super.initState();
    _repo.addListener(_onRepositoryChanged);
    _subService.addListener(_onRepositoryChanged);
    _repo.fetchProducts();
  }

  @override
  void dispose() {
    _repo.removeListener(_onRepositoryChanged);
    _subService.removeListener(_onRepositoryChanged);
    _searchController.dispose();
    super.dispose();
  }

  void _onRepositoryChanged() {
    if (!mounted) return;
    setState(() {});
  }

  List<Product> get _allProducts => _repo.products;

  List<Product> get _filteredProducts {
    final String searchText = _query.trim().toLowerCase();

    return _allProducts.where((product) {
      final bool matchesSearch =
          searchText.isEmpty || product.name.toLowerCase().contains(searchText);
      final bool matchesActive = !_activeOnly || product.isActive;
      return matchesSearch && matchesActive;
    }).toList();
  }

  // ADD PRODUCT WITH LIMIT CHECK
  Future<void> _goToAddProduct() async {
    final int currentCount = _repo.count;
    if (!_subService.canAddProduct(currentCount)) {
      final plan = _subService.currentPlan;
      showDialog(
        context: context,
        builder: (dialogCtx) => AlertDialog(
          backgroundColor: Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          title: const Text(
            'Product Limit Reached',
            style: TextStyle(
              fontWeight: FontWeight.bold,
              color: darkGreen,
            ),
          ),
          content: Text(
            "You've reached the ${plan.maximumProducts}-product limit of the ${plan.name} plan.",
            style: const TextStyle(color: Color(0xFF26302A), fontSize: 14),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogCtx),
              child: const Text('Cancel', style: TextStyle(color: Colors.black54)),
            ),
            ElevatedButton(
              onPressed: () {
                Navigator.pop(dialogCtx);
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (context) => const SellerSubscriptionScreen(),
                  ),
                );
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: darkGreen,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              child: const Text('View Plans'),
            ),
          ],
        ),
      );
      return;
    }

    final Product? result = await Navigator.push<Product>(
      context,
      MaterialPageRoute(
        builder: (context) => const SellerEditProductScreen(product: null),
      ),
    );

    if (!mounted) return;
    if (result != null) {
      _repo.fetchProducts();
    }
  }

  // EDIT PRODUCT
  Future<void> _goToEditProduct(Product product) async {
    final Product? result = await Navigator.push<Product>(
      context,
      MaterialPageRoute(
        builder: (context) => SellerEditProductScreen(product: product),
      ),
    );

    if (!mounted) return;
    if (result != null) {
      _repo.fetchProducts();
    }
  }

  // PROMOTE PRODUCT
  Future<void> _handlePromoteProduct(Product product) async {
    final plan = _subService.currentPlan;

    if (plan.id == SubscriptionPlan.free.id) {
      _showUpgradeDialog(
        title: 'Promotion Limit Reached',
        content: 'Your Free plan does not include product promotions.',
      );
      return;
    }

    if (plan.id == SubscriptionPlan.pro.id && !_subService.canPromoteProduct()) {
      _showUpgradeDialog(
        title: 'Promotion Limit Reached',
        content: 'Your Pro plan includes 1 promotion per month.',
      );
      return;
    }

    if (plan.id == SubscriptionPlan.premium.id && !_subService.canPromoteProduct()) {
      ScaffoldMessenger.of(context).showAppSnackBar(
        const SnackBar(
          content: Text('Monthly promotion limit reached.'),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    final success = await _subService.usePromotion();
    if (success && mounted) {
      ScaffoldMessenger.of(context).showAppSnackBar(
        SnackBar(
          content: Text('"${product.name}" promoted! (Promotions used: ${_subService.promotionsUsed}/${plan.productPromotionLimit})'),
          backgroundColor: darkGreen,
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  // FEATURE PRODUCT
  Future<void> _handleFeatureProduct(Product product) async {
    final plan = _subService.currentPlan;

    if (plan.id == SubscriptionPlan.free.id) {
      _showUpgradeDialog(
        title: 'Featured Limit Reached',
        content: 'Your Free plan does not include featured products.',
      );
      return;
    }

    if (plan.id == SubscriptionPlan.pro.id && !_subService.canFeatureProduct()) {
      _showUpgradeDialog(
        title: 'Featured Limit Reached',
        content: 'Your Pro plan includes 1 featured product per month.',
      );
      return;
    }

    if (plan.id == SubscriptionPlan.premium.id && !_subService.canFeatureProduct()) {
      ScaffoldMessenger.of(context).showAppSnackBar(
        const SnackBar(
          content: Text('Monthly featured product limit reached.'),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    final success = await _subService.useFeaturedProduct();
    if (success && mounted) {
      ScaffoldMessenger.of(context).showAppSnackBar(
        SnackBar(
          content: Text('"${product.name}" is now featured! (Featured used: ${_subService.featuredProductsUsed}/${plan.featuredProducts})'),
          backgroundColor: darkGreen,
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  void _showUpgradeDialog({required String title, required String content}) {
    showDialog(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
        ),
        title: Text(
          title,
          style: const TextStyle(fontWeight: FontWeight.bold, color: darkGreen),
        ),
        content: Text(
          content,
          style: const TextStyle(color: Color(0xFF26302A), fontSize: 14),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogCtx),
            child: const Text('Cancel', style: TextStyle(color: Colors.black54)),
          ),
          ElevatedButton(
            onPressed: () {
              Navigator.pop(dialogCtx);
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (context) => const SellerSubscriptionScreen(),
                ),
              );
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: darkGreen,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            child: const Text('Upgrade Plan'),
          ),
        ],
      ),
    );
  }

  // DELETE PRODUCT
  Future<void> _confirmDelete(Product product) async {
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: const Text(
            'Delete Product',
            style: TextStyle(fontWeight: FontWeight.bold),
          ),
          content: Text('Are you sure you want to delete "${product.name}"?'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Delete', style: TextStyle(color: Colors.red)),
            ),
          ],
        );
      },
    );

    if (!mounted || confirmed != true) return;

    try {
      await _repo.removeProduct(product.id);
      if (mounted) {
        ScaffoldMessenger.of(context).showAppSnackBar(
          SnackBar(content: Text('${product.name} deleted successfully')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showAppSnackBar(
          SnackBar(content: Text('Failed to delete product: $e'), backgroundColor: Colors.red),
        );
      }
    }
  }

  void _openFilterSheet() {
    bool temporaryActiveOnly = _activeOnly;

    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetContext) {
        return StatefulBuilder(
          builder: (context, setSheetState) {
            return Padding(
              padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Filter Products',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 16),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Active products only'),
                    value: temporaryActiveOnly,
                    activeThumbColor: darkGreen,
                    onChanged: (value) {
                      setSheetState(() {
                        temporaryActiveOnly = value;
                      });
                    },
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton(
                      onPressed: () {
                        setState(() {
                          _activeOnly = temporaryActiveOnly;
                        });
                        Navigator.pop(sheetContext);
                      },
                      style: ElevatedButton.styleFrom(
                        backgroundColor: darkGreen,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                      child: const Text(
                        'Apply Filter',
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final List<Product> products = _filteredProducts;
    final bool hasProducts = _allProducts.isNotEmpty;

    return Scaffold(
      backgroundColor: const Color(0xFFF3F3F3),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1300),
            child: Column(
              children: [
                // HEADER
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 8, 16, 4),
                  child: Row(
                    children: [
                      IconButton(
                        icon: const Icon(Icons.arrow_back, color: Colors.black87),
                        onPressed: () => Navigator.maybePop(context),
                      ),
                      const SizedBox(width: 4),
                      const Text(
                        'My Products',
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.bold,
                          color: darkGreen,
                        ),
                      ),
                    ],
                  ),
                ),

                // SEARCH
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  child: TextField(
                    controller: _searchController,
                    onChanged: (value) {
                      setState(() {
                        _query = value;
                      });
                    },
                    decoration: InputDecoration(
                      hintText: 'Search products...',
                      prefixIcon: const Icon(Icons.search),
                      suffixIcon: _query.isNotEmpty
                          ? IconButton(
                              icon: const Icon(Icons.clear),
                              onPressed: () {
                                _searchController.clear();
                                setState(() {
                                  _query = '';
                                });
                              },
                            )
                          : null,
                      filled: true,
                      fillColor: Colors.white,
                      contentPadding: const EdgeInsets.symmetric(vertical: 14),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: BorderSide.none,
                      ),
                    ),
                  ),
                ),

                // FILTER + ADD
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Row(
                    children: [
                      IconButton(
                        tooltip: 'Filter',
                        icon: const Icon(Icons.filter_list),
                        onPressed: _openFilterSheet,
                      ),
                      if (_activeOnly)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xFFDDF2E1),
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: const Text(
                            'Active only',
                            style: TextStyle(
                              color: darkGreen,
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      const Spacer(),
                      ElevatedButton.icon(
                        onPressed: _goToAddProduct,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: darkGreen,
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 11,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                        icon: const Icon(Icons.add, size: 18),
                        label: const Text(
                          'Add Product',
                          style: TextStyle(fontWeight: FontWeight.w600),
                        ),
                      ),
                    ],
                  ),
                ),

                const SizedBox(height: 4),

                // PRODUCT LIST
                Expanded(
                  child: RefreshIndicator(
                    color: darkGreen,
                    onRefresh: () => _repo.fetchProducts(),
                    child: _repo.isLoading
                        ? const Center(child: CircularProgressIndicator(color: darkGreen))
                        : products.isEmpty
                            ? hasProducts
                                ? _buildNoResultsState()
                                : _buildEmptyState()
                            : LayoutBuilder(
                                builder: (context, constraints) {
                                  final isWide = constraints.maxWidth >= 700;
                                  if (isWide) {
                                    return GridView.builder(
                                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
                                      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                                        maxCrossAxisExtent: 560,
                                        mainAxisExtent: 185,
                                        crossAxisSpacing: 16,
                                        mainAxisSpacing: 14,
                                      ),
                                      itemCount: products.length,
                                      itemBuilder: (context, index) {
                                        final Product product = products[index];
                                        return _ProductCard(
                                          product: product,
                                          onEdit: () => _goToEditProduct(product),
                                          onDelete: () => _confirmDelete(product),
                                          onPromote: () => _handlePromoteProduct(product),
                                          onFeature: () => _handleFeatureProduct(product),
                                        );
                                      },
                                    );
                                  }

                                  return ListView.builder(
                                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
                                    itemCount: products.length,
                                    itemBuilder: (context, index) {
                                      final Product product = products[index];

                                      return _ProductCard(
                                        product: product,
                                        onEdit: () => _goToEditProduct(product),
                                        onDelete: () => _confirmDelete(product),
                                        onPromote: () => _handlePromoteProduct(product),
                                        onFeature: () => _handleFeatureProduct(product),
                                      );
                                    },
                                  );
                                },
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

  Widget _buildEmptyState() {
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      children: [
        SizedBox(height: MediaQuery.of(context).size.height * 0.10),
        Icon(Icons.inventory_2_outlined, size: 80, color: Colors.grey.shade400),
        const SizedBox(height: 20),
        const Text(
          'No products yet',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w600,
            color: Colors.black54,
          ),
        ),
        const SizedBox(height: 8),
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 40),
          child: Text(
            'Add your first product so buyers can start ordering from you.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 14, color: Colors.black45),
          ),
        ),
        const SizedBox(height: 20),
        Center(
          child: ElevatedButton.icon(
            onPressed: _goToAddProduct,
            style: ElevatedButton.styleFrom(
              backgroundColor: darkGreen,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            icon: const Icon(Icons.add, size: 18),
            label: const Text('Add Product'),
          ),
        ),
      ],
    );
  }

  Widget _buildNoResultsState() {
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      children: [
        SizedBox(height: MediaQuery.of(context).size.height * 0.12),
        Icon(Icons.search_off_rounded, size: 72, color: Colors.grey.shade400),
        const SizedBox(height: 16),
        const Text(
          'No products found',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w600,
            color: Colors.black54,
          ),
        ),
        const SizedBox(height: 6),
        const Text(
          'Try a different search term or filter.',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 13, color: Colors.black45),
        ),
      ],
    );
  }
}

class _ProductCard extends StatelessWidget {
  final Product product;
  final VoidCallback onEdit;
  final VoidCallback onDelete;
  final VoidCallback onPromote;
  final VoidCallback onFeature;

  const _ProductCard({
    required this.product,
    required this.onEdit,
    required this.onDelete,
    required this.onPromote,
    required this.onFeature,
  });

  Widget _buildImage(String? imageSource) {
    if (imageSource == null || imageSource.trim().isEmpty) {
      return _imagePlaceholder();
    }
    final trimmed = imageSource.trim();
    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      return Image.network(trimmed, width: 64, height: 64, fit: BoxFit.cover, errorBuilder: (c, e, s) => _imagePlaceholder());
    }
    if (trimmed.startsWith('/media/') || trimmed.startsWith('media/')) {
      final url = trimmed.startsWith('/') ? '${ApiService.baseUrl}$trimmed' : '${ApiService.baseUrl}/$trimmed';
      return Image.network(url, width: 64, height: 64, fit: BoxFit.cover, errorBuilder: (c, e, s) => _imagePlaceholder());
    }
    return Image.asset(trimmed, width: 64, height: 64, fit: BoxFit.cover, errorBuilder: (c, e, s) => _imagePlaceholder());
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.04),
            blurRadius: 5,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: _buildImage(product.image),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      product.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      '₱${product.pricePerUnit.toStringAsFixed(2)}/${product.unit ?? 'kg'}',
                      style: const TextStyle(fontSize: 14, color: Colors.black87),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      'Available: ${product.stockQty} ${product.unit ?? 'kg'}',
                      style: const TextStyle(fontSize: 12, color: Colors.black54),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                decoration: BoxDecoration(
                  color: product.isActive
                      ? const Color(0xFFDDF2E1)
                      : const Color(0xFFEDEDED),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  product.isActive ? 'Active' : 'Inactive',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: product.isActive
                        ? const Color(0xFF2E7D32)
                        : Colors.black54,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          const Divider(height: 1, color: Color(0xFFF0F0F0)),
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              InkWell(
                onTap: onPromote,
                child: const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                  child: Row(
                    children: [
                      Icon(Icons.campaign_outlined, size: 15, color: Color(0xFF1B4332)),
                      SizedBox(width: 4),
                      Text(
                        'Promote',
                        style: TextStyle(
                          color: Color(0xFF1B4332),
                          fontWeight: FontWeight.w600,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 10),
              InkWell(
                onTap: onFeature,
                child: const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                  child: Row(
                    children: [
                      Icon(Icons.star_outline, size: 15, color: Color(0xFF1B4332)),
                      SizedBox(width: 4),
                      Text(
                        'Feature',
                        style: TextStyle(
                          color: Color(0xFF1B4332),
                          fontWeight: FontWeight.w600,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 10),
              InkWell(
                onTap: onEdit,
                child: const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                  child: Text(
                    'Edit',
                    style: TextStyle(
                      color: Color(0xFF1B4332),
                      fontWeight: FontWeight.w600,
                      fontSize: 12,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              InkWell(
                onTap: onDelete,
                child: const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                  child: Text(
                    'Delete',
                    style: TextStyle(
                      color: Colors.red,
                      fontWeight: FontWeight.w600,
                      fontSize: 12,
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

  Widget _imagePlaceholder() {
    return Container(
      width: 64,
      height: 64,
      color: Colors.grey.shade200,
      child: Icon(Icons.image_outlined, color: Colors.grey.shade500, size: 28),
    );
  }
}
