import 'package:flutter/material.dart';

import '../../services/api_service.dart';
import '../../services/subscription_service.dart';
import 'product_repository_screen.dart';
import 'seller_add_product_screen.dart';
import 'farm_tools_screens.dart';
import 'seller_edit_product_screen.dart';
import 'seller_subscription_screen.dart';
import 'package:bagsak_ani/widgets/app_snackbar.dart';
import '../../config/feature_flags.dart';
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
import 'package:bagsak_ani/localization/l10n.dart';
import '../../widgets/app_back_button.dart';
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
            l10n.productLimitReached,
            style: TextStyle(
              fontWeight: FontWeight.bold,
              color: AppColors.primaryGreen,
            ),
          ),
          content: Text(
            l10n.youVeReachedTheActiveProduct(_subService.productLimit, plan.name),
            style: context.text.bodyMedium,
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogCtx),
              child: Text(l10n.cancel, style: TextStyle(color: AppColors.secondaryText)),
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
              child: Text(l10n.viewPlans2),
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
  Future<void> _openStock(Product product) async {
    await Navigator.push<void>(
      context,
      MaterialPageRoute(builder: (context) => StockHistoryScreen(productId: product.id)),
    );
    if (mounted) _repo.fetchProducts();
  }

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
      title: featured ? l10n.feature(product.name) : l10n.promote(product.name),
      message: featured
          ? l10n.thisUsesOneOfYourMonthly
          : l10n.thisUsesOneOfYourMonthly2,
      confirmLabel: featured ? l10n.featureIt : l10n.promoteIt,
    );
    if (!confirmed || !mounted) return;
    _placing = true;
    try {
      final response = featured
          ? await _subService.featureProduct(product.id)
          : await _subService.promoteProduct(product.id);
      if (!mounted) return;
      final ends = DateTime.tryParse(response['ends_at']?.toString() ?? '')?.toLocal();
      final until = ends == null ? '' : ' ${l10n.untilDate(formatShortDate(ends))}';
      ScaffoldMessenger.of(context).showAppSnackBar(
        SnackBar(
          content: Text(featured ? l10n.featured2(until) : l10n.promoted2(until)),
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
        title: featured ? l10n.cannotFeatureProduct : l10n.cannotPromoteProduct,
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
          title: Text(l10n.deleteThisProduct),
          content: Text(product.name),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: Text(l10n.cancel),
            ),
            PressScale(child: ElevatedButton.icon(
              onPressed: () => Navigator.pop(dialogContext, true),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.error,
                foregroundColor: AppColors.onStatus,
              ),
              icon: const Icon(Icons.delete_outline_rounded),
              label: Text(l10n.delete),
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
          SnackBar(content: Text(l10n.productDeleted)),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showAppSnackBar(
          SnackBar(
            content: Text(l10n.couldNotDeletePleaseTryAgain),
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
                      const AppBackButton(),
                      SizedBox(width: AppSpace.xs),
                      Expanded(
                        child: Text(
                        l10n.myProducts,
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
                      hintText: l10n.searchMyProducts,
                      prefixIcon: Icon(Icons.search, color: AppColors.primaryGreen, size: 26),
                      suffixIcon: _query.isNotEmpty
                          ? IconButton(
                            tooltip: l10n.clearSearch,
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
                        label: Text(l10n.activeOnly, style: TextStyle(fontSize: AppTextSize.body)),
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
                        label: Text(l10n.addProduct),
                      )),
                    ],
                  ),
                ),

                SizedBox(height: AppSpace.xs),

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
                            semanticLabel: l10n.loadingProducts,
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
                                          onStock: () => _openStock(product),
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
                                        onStock: () => _openStock(product),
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
          title: l10n.noProductsYet,
          message: l10n.addYourFirstHarvestSoBuyers,
          icon: Icons.inventory_2_outlined,
          actionLabel: l10n.addProduct,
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
          title: l10n.couldNotLoadYourProducts,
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
        StateView.empty(
          title: l10n.noProductsFound,
          message: l10n.tryADifferentNameOrClear,
          icon: Icons.search_off_rounded,
        ),
      ],
    );
  }
}

class _ProductCard extends StatelessWidget {
  final Product product;
  final VoidCallback onEdit;
  final VoidCallback onStock;
  final VoidCallback onDelete;
  final VoidCallback onPromote;
  final VoidCallback onFeature;

  const _ProductCard({
    required this.product,
    required this.onEdit,
    required this.onStock,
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
              SizedBox(width: AppSpace.md),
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
                    SizedBox(height: AppSpace.xxs),
                    Text(
                      formatPesoPerUnit(product.pricePerUnit, product.unit),
                      style: context.text.titleSmall,
                    ),
                    SizedBox(height: AppSpace.xxs),
                    Text(
                      product.quantity <= 0
                          ? l10n.stockSoldOutFarmer
                          : l10n.inStock3(formatAmount(product.quantity, product.unit)),
                      style: TextStyle(
                        fontSize: AppTextSize.body,
                        color: product.quantity <= 0 ? AppColors.error : AppColors.secondaryText,
                        fontWeight: product.quantity <= 0 ? FontWeight.w700 : FontWeight.w400,
                      ),
                    ),
                    // Freshness from the latest AI scan, or "Not scanned" —
                    // always shown so the seller knows when to (re)scan.
                    ...[
                      SizedBox(height: AppSpace.xs),
                      Wrap(
                        spacing: 5,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          if (product.hasFreshnessBadge)
                            FreshnessBadge.forProduct(product)
                          // The AI check is off: "Not scanned" would ask for
                          // a scan the farmer cannot do.
                          else if (FeatureFlags.aiFreshness)
                            FreshnessNotScannedChip(),
                          if (product.isOverPlanLimit) ListingChip.overLimit(),
                          if (product.isFeatured) ListingChip.featured(),
                          if (product.isPromoted) ListingChip.promoted(),
                          if (product.isPreorder) ListingChip.preorder(),
                          if (product.isNewHarvest) ListingChip.newHarvest(),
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
                  product.isActive ? l10n.active2 : l10n.hidden,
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
                label: Text(l10n.edit),
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: AppSpace.lg),
                ),
              )),
              PressScale(child: TextButton.icon(
                key: Key('product-stock-${product.id}'),
                onPressed: onStock,
                icon: const Icon(Icons.inventory_2_outlined, size: 20),
                label: Text(l10n.ftStockHistory),
              )),
              PressScale(child: TextButton.icon(
                onPressed: onPromote,
                icon: const Icon(Icons.campaign_outlined, size: 20),
                label: Text(l10n.promote2),
              )),
              PressScale(child: TextButton.icon(
                onPressed: onFeature,
                icon: const Icon(Icons.star_outline, size: 20),
                label: Text(l10n.feature2),
              )),
              PressScale(child: TextButton.icon(
                onPressed: onDelete,
                style: TextButton.styleFrom(foregroundColor: AppColors.error),
                icon: const Icon(Icons.delete_outline_rounded, size: 20),
                label: Text(l10n.delete),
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
