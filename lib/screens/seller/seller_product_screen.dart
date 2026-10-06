import 'package:flutter/material.dart';

import '../../services/api_service.dart';
import '../../services/subscription_service.dart';
import 'product_repository_screen.dart';
import 'seller_add_product_screen.dart';
import 'seller_edit_product_screen.dart';
import 'seller_subscription_screen.dart';
import 'package:bagsak_ani/widgets/app_snackbar.dart';
import '../../widgets/freshness_badge.dart';
import '../../widgets/subscription_widgets.dart';
import '../../theme/app_colors.dart';
import '../../widgets/skeleton/skeleton.dart';
import '../../widgets/skeleton/skeleton_layouts.dart';
import '../../widgets/motion.dart';

import 'package:bagsak_ani/theme/app_tokens.dart';
import 'package:bagsak_ani/widgets/state_view.dart';
import 'package:bagsak_ani/utils/peso.dart';
import 'package:bagsak_ani/utils/dates.dart';
import 'package:bagsak_ani/widgets/confirm_dialog.dart';
/// ============================================================================
/// SELLER PRODUCT SCREEN
/// ============================================================================

class SellerProductScreen extends StatefulWidget {
  const SellerProductScreen({super.key});

  @override
  State<SellerProductScreen> createState() => _SellerProductScreenState();
}

class _SellerProductScreenState extends State<SellerProductScreen> {
  /// Rows animate in on the first load only, not each time they scroll back.
  final _entranceGate = EntranceGate();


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
    // Only active listings count toward the plan limit; the server re-checks.
    final int currentCount = _allProducts.where((p) => p.isActive).length;
    if (!_subService.canAddProduct(currentCount)) {
      final plan = _subService.effectivePlan;
      showDialog(
        context: context,
        builder: (dialogCtx) => AlertDialog(
          backgroundColor: AppColors.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadius.lg),
          ),
          title: Text(
            'Product Limit Reached',
            style: TextStyle(
              fontWeight: FontWeight.bold,
              color: AppColors.primaryGreen,
            ),
          ),
          content: Text(
            "You've reached the ${_subService.productLimit}-active-product limit of the ${plan.name} plan. Archive a product or upgrade to add more.",
            style: context.text.bodyMedium,
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogCtx),
              child: Text('Cancel', style: TextStyle(color: AppColors.secondaryText)),
            ),
            PressScale(child: ElevatedButton(
              onPressed: () {
                Navigator.pop(dialogCtx);
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (context) => const SellerSubscriptionScreen(),
                  ),
                );
              },
              child: const Text('View Plans'),
            )),
          ],
        ),
      );
      return;
    }

    // The same Add Product screen as the Dashboard (with the freshness scan).
    final result = await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => const SellerAddProductScreen(),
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

  // PROMOTE / FEATURE PRODUCT
  //
  // Both are decided by the backend (plan, approval, expiry, monthly credits).
  // The app only asks and shows the server's answer.
  Future<void> _handlePromoteProduct(Product product) => _startPlacement(product, featured: false);

  Future<void> _handleFeatureProduct(Product product) => _startPlacement(product, featured: true);

  /// True while a promote / feature request is in flight, so a double tap
  /// can never spend two credits.
  bool _placing = false;

  Future<void> _startPlacement(Product product, {required bool featured}) async {
    if (_placing) return;
    // Each one spends a monthly credit from the seller's plan, so ask first.
    final confirmed = await confirmAction(
      context,
      title: featured ? 'Feature ${product.name}?' : 'Promote ${product.name}?',
      message: featured
          ? 'This uses one of your monthly Feature credits.'
          : 'This uses one of your monthly Promote credits.',
      confirmLabel: featured ? 'Feature it' : 'Promote it',
    );
    if (!confirmed || !mounted) return;
    _placing = true;
    try {
      final response = featured
          ? await _subService.featureProduct(product.id)
          : await _subService.promoteProduct(product.id);
      if (!mounted) return;
      final ends = DateTime.tryParse(response['ends_at']?.toString() ?? '')?.toLocal();
      final until = ends == null ? '' : ' until ${formatShortDate(ends)}';
      ScaffoldMessenger.of(context).showAppSnackBar(
        SnackBar(
          content: Text(featured ? 'Featured$until' : 'Promoted$until'),
          backgroundColor: AppColors.primaryGreen,
          behavior: SnackBarBehavior.floating,
        ),
      );
      _repo.fetchProducts();
    } catch (e) {
      if (!mounted) return;
      await showSubscriptionErrorDialog(
        context,
        e,
        title: featured ? 'Cannot feature product' : 'Cannot promote product',
      );
    } finally {
      _placing = false;
    }
  }


  // DELETE PRODUCT
  Future<void> _confirmDelete(Product product) async {
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: const Text('Delete this product?'),
          content: Text(product.name),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Cancel'),
            ),
            PressScale(child: ElevatedButton.icon(
              onPressed: () => Navigator.pop(dialogContext, true),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.error,
                foregroundColor: AppColors.onStatus,
              ),
              icon: const Icon(Icons.delete_outline_rounded),
              label: const Text('Delete'),
            )),
          ],
        );
      },
    );

    if (!mounted || confirmed != true) return;

    try {
      await _repo.removeProduct(product.id);
      if (mounted) {
        ScaffoldMessenger.of(context).showAppSnackBar(
          const SnackBar(content: Text('Product deleted')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showAppSnackBar(
          SnackBar(
            content: Text('Could not delete. Please try again.'),
            backgroundColor: AppColors.error,
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final List<Product> products = _filteredProducts;
    final bool hasProducts = _allProducts.isNotEmpty;

    return Scaffold(
      backgroundColor: AppColors.primaryBackground,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1300),
            child: Column(
              children: [
                // HEADER
                Padding(
                  padding: const EdgeInsets.fromLTRB(AppSpace.sm, AppSpace.sm, AppSpace.lg, AppSpace.xs),
                  child: Row(
                    children: [
                      IconButton(
                        tooltip: 'Back',
                        icon: Icon(Icons.arrow_back_rounded, color: AppColors.primaryGreen, size: 26),
                        onPressed: () => Navigator.maybePop(context),
                      ),
                      const SizedBox(width: AppSpace.xs),
                      Expanded(
                        child: Text(
                        'My Products',
                        overflow: TextOverflow.ellipsis,
                        style: context.text.titleLarge!.copyWith(color: AppColors.primaryGreen),
                      ),
                      ),
                    ],
                  ),
                ),

                // SEARCH
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: AppSpace.lg, vertical: AppSpace.sm),
                  child: TextField(
                    controller: _searchController,
                    onChanged: (value) {
                      setState(() {
                        _query = value;
                      });
                    },
                    style: const TextStyle(fontSize: AppTextSize.bodyLarge),
                    decoration: InputDecoration(
                      hintText: 'Search my products',
                      prefixIcon: Icon(Icons.search, color: AppColors.primaryGreen, size: 26),
                      suffixIcon: _query.isNotEmpty
                          ? IconButton(
                            tooltip: 'Clear search',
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
                      fillColor: AppColors.inputBackground,
                      contentPadding: const EdgeInsets.symmetric(vertical: AppSpace.lg),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(AppRadius.md),
                        borderSide: BorderSide.none,
                      ),
                    ),
                  ),
                ),

                // FILTER + ADD
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: AppSpace.lg),
                  // The filter is a plain on/off chip, not a hidden sheet.
                  child: Wrap(
                    spacing: 10,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    alignment: WrapAlignment.spaceBetween,
                    children: [
                      FilterChip(
                        label: const Text('Active only', style: TextStyle(fontSize: AppTextSize.body)),
                        selected: _activeOnly,
                        selectedColor: AppColors.elevatedSurface,
                        checkmarkColor: AppColors.primaryGreen,
                        onSelected: (value) => setState(() => _activeOnly = value),
                      ),
                      PressScale(child: ElevatedButton.icon(
                        onPressed: _goToAddProduct,
                        style: ElevatedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: AppSpace.lg),
                        ),
                        icon: const Icon(Icons.add, size: 24),
                        label: const Text('Add Product'),
                      )),
                    ],
                  ),
                ),

                const SizedBox(height: AppSpace.xs),

                // PRODUCT LIST
                Expanded(
                  child: RefreshIndicator(
                    color: AppColors.primaryGreen,
                    onRefresh: () => _repo.fetchProducts(),
                    // Skeleton on a cold load only; a pull-to-refresh keeps
                    // the listings already on screen.
                    child: _repo.isLoading && !hasProducts
                        ? SkeletonList(
                            padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.sm, AppSpace.lg, AppSpace.xl),
                            itemCount: 4,
                            semanticLabel: 'Loading products',
                            itemBuilder: (_, _) => const SkeletonOrderCard(),
                          )
                        : products.isEmpty
                            ? hasProducts
                                ? _buildNoResultsState()
                                // A failed load is not an empty shop.
                                : _repo.error != null
                                    ? _buildLoadErrorState()
                                    : _buildEmptyState()
                            : LayoutBuilder(
                                builder: (context, constraints) {
                                  final isWide = constraints.maxWidth >= 700;
                                  if (isWide) {
                                    return GridView.builder(
                                      padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.sm, AppSpace.lg, AppSpace.xl),
                                      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                                        maxCrossAxisExtent: 560,
                                        mainAxisExtent: 250,
                                        crossAxisSpacing: 16,
                                        mainAxisSpacing: 14,
                                      ),
                                      itemCount: products.length,
                                      itemBuilder: (context, index) {
                                        final Product product = products[index];
                                        return Entrance(stagger: true, animate: _entranceGate.animate, child: _ProductCard(
                                          product: product,
                                          onEdit: () => _goToEditProduct(product),
                                          onDelete: () => _confirmDelete(product),
                                          onPromote: () => _handlePromoteProduct(product),
                                          onFeature: () => _handleFeatureProduct(product),
                                        ));
                                      },
                                    );
                                  }

                                  return ListView.builder(
                                    padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.sm, AppSpace.lg, AppSpace.xl),
                                    itemCount: products.length,
                                    itemBuilder: (context, index) {
                                      final Product product = products[index];

                                      return Entrance(stagger: true, animate: _entranceGate.animate, child: _ProductCard(
                                        product: product,
                                        onEdit: () => _goToEditProduct(product),
                                        onDelete: () => _confirmDelete(product),
                                        onPromote: () => _handlePromoteProduct(product),
                                        onFeature: () => _handleFeatureProduct(product),
                                      ));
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
        SizedBox(height: MediaQuery.of(context).size.height * 0.08),
        StateView.empty(
          title: 'No products yet',
          message: 'Add your first harvest so buyers can find it.',
          icon: Icons.inventory_2_outlined,
          actionLabel: 'Add Product',
          onAction: _goToAddProduct,
        ),
      ],
    );
  }

  Widget _buildLoadErrorState() {
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      children: [
        SizedBox(height: MediaQuery.of(context).size.height * 0.08),
        StateView.offline(
          title: 'Could not load your products',
          message: _repo.error,
          onAction: () => _repo.fetchProducts(),
        ),
      ],
    );
  }

  Widget _buildNoResultsState() {
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      children: [
        SizedBox(height: MediaQuery.of(context).size.height * 0.08),
        const StateView.empty(
          title: 'No products found',
          message: 'Try a different name or clear the search.',
          icon: Icons.search_off_rounded,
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
      return Image.network(trimmed, frameBuilder: skeletonImageFrameBuilder, width: 64, height: 64, fit: BoxFit.cover, errorBuilder: (c, e, s) => _imagePlaceholder());
    }
    if (trimmed.startsWith('/media/') || trimmed.startsWith('media/')) {
      final url = trimmed.startsWith('/') ? '${ApiService.baseUrl}$trimmed' : '${ApiService.baseUrl}/$trimmed';
      return Image.network(url, frameBuilder: skeletonImageFrameBuilder, width: 64, height: 64, fit: BoxFit.cover, errorBuilder: (c, e, s) => _imagePlaceholder());
    }
    return Image.asset(trimmed, width: 64, height: 64, fit: BoxFit.cover, errorBuilder: (c, e, s) => _imagePlaceholder());
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: AppSpace.md),
      padding: const EdgeInsets.all(AppSpace.md),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(AppRadius.sm),
                child: _buildImage(product.image),
              ),
              const SizedBox(width: AppSpace.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      product.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: AppTextSize.bodyLarge,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: AppSpace.xxs),
                    Text(
                      formatPesoPerUnit(product.pricePerUnit, product.unit),
                      style: context.text.titleSmall,
                    ),
                    const SizedBox(height: AppSpace.xxs),
                    Text(
                      'In stock: ${formatAmount(product.quantity, product.unit)}',
                      style: TextStyle(fontSize: AppTextSize.body, color: AppColors.secondaryText),
                    ),
                    // Freshness from the latest AI scan, or "Not scanned" —
                    // always shown so the seller knows when to (re)scan.
                    ...[
                      const SizedBox(height: AppSpace.xs),
                      Wrap(
                        spacing: 5,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          if (product.hasFreshnessBadge)
                            FreshnessBadge.forProduct(product)
                          else
                            const FreshnessNotScannedChip(),
                          if (product.isOverPlanLimit) const ListingChip.overLimit(),
                          if (product.isFeatured) const ListingChip.featured(),
                          if (product.isPromoted) const ListingChip.promoted(),
                          if (product.isPreorder) const ListingChip.preorder(),
                          if (product.isNewHarvest) const ListingChip.newHarvest(),
                        ],
                      ),
                    ],                  ],
                ),
              ),
              const SizedBox(width: AppSpace.sm),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: AppSpace.sm, vertical: AppSpace.xs),
                decoration: BoxDecoration(
                  color: product.isActive
                      ? AppColors.elevatedSurface
                      : AppColors.elevatedSurface,
                  borderRadius: BorderRadius.circular(AppRadius.xl),
                ),
                child: Text(
                  product.isActive ? 'Active' : 'Hidden',
                  style: TextStyle(
                    fontSize: AppTextSize.small,
                    fontWeight: FontWeight.w600,
                    color: product.isActive
                        ? AppColors.primaryGreen
                        : AppColors.secondaryText,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpace.md),
          Divider(height: 1, color: AppColors.border),
          const SizedBox(height: AppSpace.sm),
          // Edit is the main action; Delete stays red and apart from it.
          Wrap(
            spacing: 4,
            runSpacing: 4,
            children: [
              PressScale(child: OutlinedButton.icon(
                onPressed: onEdit,
                icon: const Icon(Icons.edit_outlined, size: 20),
                label: const Text('Edit'),
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: AppSpace.lg),
                ),
              )),
              PressScale(child: TextButton.icon(
                onPressed: onPromote,
                icon: const Icon(Icons.campaign_outlined, size: 20),
                label: const Text('Promote'),
              )),
              PressScale(child: TextButton.icon(
                onPressed: onFeature,
                icon: const Icon(Icons.star_outline, size: 20),
                label: const Text('Feature'),
              )),
              PressScale(child: TextButton.icon(
                onPressed: onDelete,
                style: TextButton.styleFrom(foregroundColor: AppColors.error),
                icon: const Icon(Icons.delete_outline_rounded, size: 20),
                label: const Text('Delete'),
              )),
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
      color: AppColors.elevatedSurface,
      child: Icon(Icons.image_outlined, color: AppColors.secondaryText, size: 28),
    );
  }
}
