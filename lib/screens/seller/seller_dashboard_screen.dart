import 'seller_tools_screen.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../services/subscription_service.dart';
import '../../services/auth_provider.dart';
import '../../services/api_service.dart';
import '../../services/notification_service.dart';
import '../home/home_screen.dart';
import '../home/notification_screen.dart';
import 'product_repository_screen.dart';
import 'seller_add_product_screen.dart';
import 'seller_order_detail_screen.dart' as detail;
import 'seller_orders_screen.dart';
import 'seller_product_screen.dart';
import 'seller_navigation.dart';
import 'seller_shop_map_screen.dart';
import 'seller_store_screen.dart';
import 'seller_profile_screen.dart';
import 'seller_subscription_screen.dart';
import 'seller_edit_product_screen.dart';
import '../chat/conversations_screen.dart';
import '../../models/address.dart';
import '../../models/geo_point.dart';
import '../../models/order.dart' show Order, OrderProgress;
import '../../models/review.dart';
import '../../services/product_service.dart';
import '../../services/review_service.dart';
import '../../widgets/responsive_layout.dart';
import '../../widgets/review_card.dart';
import '../../widgets/star_rating.dart';
import '../reviews/seller_reviews_screen.dart';
import 'package:bagsak_ani/widgets/app_snackbar.dart';
import '../../theme/app_colors.dart';
import '../../widgets/skeleton/skeleton_layouts.dart';
import '../../widgets/motion.dart';

import 'package:bagsak_ani/theme/app_tokens.dart';
import 'package:bagsak_ani/widgets/state_view.dart';
import 'package:bagsak_ani/utils/peso.dart';
import 'package:bagsak_ani/widgets/confirm_dialog.dart';
import 'package:bagsak_ani/widgets/section_header.dart';
import 'package:bagsak_ani/utils/error_text.dart';
class SellerDashboardScreen extends StatefulWidget {
  const SellerDashboardScreen({super.key});

  @override
  State<SellerDashboardScreen> createState() => _SellerDashboardScreenState();
}

class _SellerDashboardScreenState extends State<SellerDashboardScreen> {
  final SubscriptionService _subService = subscriptionService;
  final ProductRepository _productRepo = ProductRepository.instance;

  List<Map<String, dynamic>> _recentOrders = [];
  bool _isLoadingOrders = false;

  // Set when the last load failed, so a failure shows as "—" and a
  // Try again, never as ₱0 or "No orders yet".
  bool _ordersFailed = false;
  bool _reviewsFailed = false;
  double _totalSales = 0.0;
  int _activeOrdersCount = 0;

  // Buyer feedback for this shop.
  SellerRatingSummary _ratingSummary = const SellerRatingSummary();
  List<Review> _recentReviews = [];
  int? _myShopSellerId;
  bool _isLoadingReviews = false;

  @override
  void initState() {
    super.initState();
    _subService.addListener(_onStateChanged);
    _productRepo.addListener(_onStateChanged);
    _productRepo.fetchProducts();
    _fetchSellerOrders();
    _fetchShopReviews();
  }

  @override
  void dispose() {
    _subService.removeListener(_onStateChanged);
    _productRepo.removeListener(_onStateChanged);
    super.dispose();
  }

  void _onStateChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _fetchSellerOrders() async {
    if (!mounted) return;
    setState(() => _isLoadingOrders = true);

    try {
      final response = await apiService.get('/api/orders/seller/');
      if (response is List) {
        double sales = 0.0;
        int active = 0;
        final List<Map<String, dynamic>> list = [];

        for (var item in response) {
          if (item is Map<String, dynamic>) {
            list.add(item);
            final total = double.tryParse(item['total_amount']?.toString() ?? '0') ?? 0.0;
            final status = item['status']?.toString().toUpperCase() ?? '';
            if (status == 'COMPLETED') {
              sales += total;
            } else if (status != 'CANCELLED') {
              active++;
            }
          }
        }

        if (mounted) {
          setState(() {
            _recentOrders = list;
            _totalSales = sales;
            _activeOrdersCount = active;
            _isLoadingOrders = false;
            _ordersFailed = false;
          });
        }
        return;
      }
    } catch (e) {
      debugPrint('Error loading seller dashboard orders: $e');
    }

    if (mounted) {
      setState(() {
        _isLoadingOrders = false;
        _ordersFailed = true;
      });
    }
  }

  /// GET /api/reviews/my-shop/ - overall rating plus the latest buyer reviews.
  Future<void> _fetchShopReviews() async {
    if (!mounted) return;
    setState(() => _isLoadingReviews = true);

    try {
      final result = await reviewService.getMyShopReviews(limit: 3);
      if (mounted) {
        setState(() {
          _ratingSummary = result.summary;
          _recentReviews = result.reviews;
          _myShopSellerId = result.sellerId > 0 ? result.sellerId : _myShopSellerId;
          _isLoadingReviews = false;
          _reviewsFailed = false;
        });
      }
      return;
    } catch (e) {
      debugPrint('Error loading seller shop reviews: $e');
    }

    if (mounted) {
      setState(() {
        _isLoadingReviews = false;
        _reviewsFailed = true;
      });
    }
  }

  void _handleAddProduct(BuildContext context) async {
    final currentCount = _productRepo.activeCount;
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
              child: const Text('View Plans'),
            ),
          ],
        ),
      );
      return;
    }

    final result = await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => const SellerAddProductScreen(),
      ),
    );

    if (result != null) {
      _productRepo.fetchProducts();
      _fetchSellerOrders();
    }
  }

  @override
  Widget build(BuildContext context) {
    return ResponsiveLayout(
      desktop: (context, constraints) => _buildDesktopLayout(context),
      tablet: (context, constraints) => _buildTabletLayout(context),
      mobile: (context, constraints) => _buildMobileLayout(context),
    );
  }

  // ============================================================
  // DESKTOP LAYOUT
  // ============================================================

  Widget _buildDesktopLayout(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.primaryBackground,
      body: SafeArea(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // SIDEBAR
            _buildSidebar(context),
            VerticalDivider(width: 1, thickness: 1, color: AppColors.border),

            // MAIN CONTENT
            Expanded(
              child: Column(
                children: [
                  _buildDesktopTopBar(context),
                  Divider(height: 1, thickness: 1, color: AppColors.border),
                  Expanded(
                    child: RefreshIndicator(
                      color: AppColors.primaryGreen,
                      onRefresh: () async {
                        await _fetchSellerOrders();
                        await _productRepo.fetchProducts();
                        await _fetchShopReviews();
                      },
                      child: SingleChildScrollView(
                        physics: const AlwaysScrollableScrollPhysics(),
                        padding: const EdgeInsets.symmetric(horizontal: AppSpace.xxl, vertical: AppSpace.xl),
                        child: Center(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 1350),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                _buildWelcomeCard(context),
                                const SizedBox(height: AppSpace.xl),
                                _buildResponsiveStats(isDesktop: true),
                                const SizedBox(height: AppSpace.xl),
                                Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    // LEFT DASHBOARD COLUMN
                                    Expanded(
                                      flex: 3,
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          _buildBagsakPresyoSection(context),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: AppSpace.xl),
                                    // RIGHT DASHBOARD COLUMN (RECENT ORDERS)
                                    Expanded(
                                      flex: 2,
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          _buildRecentOrdersHeader(context),
                                          const SizedBox(height: AppSpace.md),
                                          _buildRecentOrdersSection(context),
                                          const SizedBox(height: AppSpace.xl),
                                          _buildShopReviewsSection(context),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ============================================================
  // TABLET LAYOUT
  // ============================================================

  Widget _buildTabletLayout(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.primaryBackground,
      body: SafeArea(
        child: Column(
          children: [
            _buildDesktopTopBar(context),
            Divider(height: 1, color: AppColors.border),
            Expanded(
              child: RefreshIndicator(
                color: AppColors.primaryGreen,
                onRefresh: () async {
                  await _fetchSellerOrders();
                  await _productRepo.fetchProducts();
                  await _fetchShopReviews();
                },
                child: SingleChildScrollView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.fromLTRB(AppSpace.xl, AppSpace.xl, AppSpace.xl, AppSpace.xxl),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 960),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _buildWelcomeCard(context),
                          const SizedBox(height: AppSpace.xl),
                          _buildResponsiveStats(),
                          const SizedBox(height: AppSpace.lg),
                          _buildBagsakPresyoSection(context),
                          const SizedBox(height: AppSpace.xl),
                          _buildRecentOrdersHeader(context),
                          const SizedBox(height: AppSpace.md),
                          _buildRecentOrdersSection(context),
                          const SizedBox(height: AppSpace.xl),
                          _buildShopReviewsSection(context),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
      bottomNavigationBar: _buildBottomNavBar(context),
    );
  }

  // ============================================================
  // MOBILE LAYOUT
  // ============================================================

  Widget _buildMobileLayout(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.primaryBackground,
      body: SafeArea(
        child: RefreshIndicator(
          color: AppColors.primaryGreen,
          onRefresh: () async {
            await _fetchSellerOrders();
            await _productRepo.fetchProducts();
            await _fetchShopReviews();
          },
          child: ListView(
            padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.lg, AppSpace.lg, AppSpace.xl),
            children: [
              // Most-used first: who you are and your store, then numbers and
              // details further down.
              _buildHeader(context),
              const SizedBox(height: AppSpace.lg),
              _buildWelcomeCard(context),
              const SizedBox(height: AppSpace.md),
              // Listing a harvest is the main job, so it is one tap away
              // here, not only on the Products screen.
              SizedBox(
                width: double.infinity,
                child: PressScale(child: ElevatedButton.icon(
                  onPressed: () => _handleAddProduct(context),
                  icon: const Icon(Icons.add_rounded),
                  label: const Text('Add product'),
                )),
              ),
              const SizedBox(height: AppSpace.lg),
              _buildStatsRow(),
              const SizedBox(height: AppSpace.lg),
              _buildBagsakPresyoSection(context),
              _buildRecentOrdersHeader(context),
              const SizedBox(height: AppSpace.md),
              _buildRecentOrdersSection(context),
              const SizedBox(height: AppSpace.xl),
              _buildShopReviewsSection(context),
            ],
          ),
        ),
      ),
      bottomNavigationBar: _buildBottomNavBar(context),
    );
  }

  // ============================================================
  // SIDEBAR NAVIGATION FOR DESKTOP
  // ============================================================

  Widget _buildSidebar(BuildContext context) {
    final auth = context.watch<AuthProvider>();
    final shopName = auth.shopName;

    return Container(
      width: 260,
      color: AppColors.surface,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // BRANDING HEADER
          Padding(
            padding: const EdgeInsets.fromLTRB(AppSpace.xl, AppSpace.xl, AppSpace.xl, AppSpace.lg),
            child: Row(
              children: [
                Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    color: AppColors.primaryGreen,
                    borderRadius: BorderRadius.circular(AppRadius.md),
                  ),
                  child: Icon(
                    Icons.eco_rounded,
                    color: AppColors.onPrimary,
                    size: 24,
                  ),
                ),
                const SizedBox(width: AppSpace.md),
                Expanded(child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'BagsakAni',
                      style: context.text.titleLarge!.copyWith(color: AppColors.primaryGreen),
                    ),
                    Text(
                      'Seller Mode',
                      style: TextStyle(
                        fontSize: AppTextSize.body,
                        color: AppColors.secondaryText,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                )),
              ],
            ),
          ),

          // SHOP INFO CHIP
          Container(
            margin: const EdgeInsets.symmetric(horizontal: AppSpace.lg, vertical: AppSpace.sm),
            padding: const EdgeInsets.all(AppSpace.md),
            decoration: BoxDecoration(
              color: AppColors.elevatedSurface,
              borderRadius: BorderRadius.circular(AppRadius.md),
              border: Border.all(color: AppColors.border),
            ),
            child: Row(
              children: [
                CircleAvatar(
                  radius: 16,
                  backgroundColor: AppColors.elevatedSurface,
                  child: Icon(Icons.storefront_rounded, size: 18, color: AppColors.primaryGreen),
                ),
                const SizedBox(width: AppSpace.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        shopName,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: AppTextSize.body,
                          fontWeight: FontWeight.bold,
                          color: AppColors.primaryText,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(height: AppSpace.md),
          Divider(height: 1, color: AppColors.border),
          const SizedBox(height: AppSpace.md),

          // MENU ITEMS
          Expanded(
            child: ListView(
              padding: const EdgeInsets.symmetric(horizontal: AppSpace.md),
              children: [
                _sidebarItem(
                  icon: Icons.dashboard_rounded,
                  label: 'Dashboard',
                  isActive: true,
                  onTap: () {},
                ),
                _sidebarItem(
                  icon: Icons.inventory_2_outlined,
                  label: 'My Products',
                  badge: '${_productRepo.count}',
                  onTap: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => const SellerProductScreen()),
                    );
                  },
                ),
                _sidebarItem(
                  icon: Icons.add_circle_outline_rounded,
                  label: 'Add Product',
                  onTap: () => _handleAddProduct(context),
                ),
                _sidebarItem(
                  icon: Icons.description_outlined,
                  label: 'Orders',
                  badge: _activeOrdersCount > 0 ? '$_activeOrdersCount' : null,
                  badgeColor: AppColors.warning,
                  onTap: () => _goToOrders(context),
                ),
                _sidebarItem(
                  icon: Icons.card_membership_rounded,
                  label: 'My Plan',
                  onTap: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => const SellerSubscriptionScreen()),
                    );
                  },
                ),
                _sidebarItem(
                  icon: Icons.add_location_alt_outlined,
                  label: 'Shop Location Map',
                  onTap: () => _goToShopMap(context),
                ),
                _sidebarItem(
                  icon: Icons.storefront_outlined,
                  label: 'My Store',
                  onTap: () => _goToMyStore(context),
                ),
                _sidebarItem(
                  icon: Icons.build_circle_outlined,
                  label: 'Seller Tools',
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const SellerToolsScreen()),
                  ),
                ),
                _sidebarItem(
                  icon: Icons.person_outline_rounded,
                  label: 'Seller Profile',
                  onTap: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => const SellerProfileScreen()),
                    );
                  },
                ),
              ],
            ),
          ),

          const SizedBox(height: AppSpace.md),
        ],
      ),
    );
  }

  Widget _sidebarItem({
    required IconData icon,
    required String label,
    bool isActive = false,
    String? badge,
    Color? badgeColor,
    required VoidCallback onTap,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpace.xs),
      // Material (rather than a DecoratedBox) so the tile's own ink splash
      // stays visible on top of the highlight colour.
      child: Material(
        color: isActive ? AppColors.elevatedSurface : Colors.transparent,
        borderRadius: BorderRadius.circular(AppRadius.md),
        child: ListTile(
          leading: Icon(
            icon,
            color: isActive ? AppColors.primaryGreen : AppColors.secondaryText,
            size: 24,
          ),
          title: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: AppTextSize.body,
              fontWeight: isActive ? FontWeight.bold : FontWeight.w500,
              color: isActive ? AppColors.primaryGreen : AppColors.primaryText,
            ),
          ),
          trailing: badge != null
              ? Container(
                  padding: const EdgeInsets.symmetric(horizontal: AppSpace.sm, vertical: AppSpace.xxs),
                  decoration: BoxDecoration(
                    color: badgeColor ?? AppColors.primaryGreen,
                    borderRadius: BorderRadius.circular(AppRadius.md),
                  ),
                  child: Text(
                    badge,
                    style: TextStyle(
                      color: AppColors.onPrimary,
                      fontSize: AppTextSize.small,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                )
              : null,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.md)),
          onTap: onTap,
        ),
      ),
    );
  }

  // ============================================================
  // DESKTOP TOP BAR
  // ============================================================

  Widget _buildDesktopTopBar(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(minHeight: 64),
      padding: const EdgeInsets.symmetric(horizontal: AppSpace.xl, vertical: AppSpace.md),
      color: AppColors.surface,
      child: Row(
        children: [
          // Title + status take the leading slot and shrink before anything
          // else does, so a narrow tablet never pushes the actions off-screen.
          Expanded(
            child: Text(
              'Dashboard',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: context.text.titleLarge,
            ),
          ),
          const SizedBox(width: AppSpace.md),
          _buildSwitchToBuyerButton(context, fontSize: AppTextSize.body),
          const SizedBox(width: AppSpace.sm),
          _buildChatButton(context),
          _buildNotificationButton(context),
        ],
      ),
    );
  }

  // ============================================================
  // RESPONSIVE STATS (DESKTOP / TABLET)
  // ============================================================

  // Stat figures that are still on their way show a skeleton instead of a
  // zero that would read as real data. A refresh keeps the last figures.
  bool get _ordersStatLoading => _isLoadingOrders && _recentOrders.isEmpty;
  bool get _productsStatLoading => _productRepo.isLoading && _productRepo.count == 0;
  bool get _ratingStatLoading => _isLoadingReviews && !_ratingSummary.hasReviews;

  // A figure that could not be loaded shows a dash, never a made-up zero.
  bool get _ordersUnknown => _ordersFailed && _recentOrders.isEmpty;
  bool get _productsUnknown => _productRepo.error != null && _productRepo.count == 0;
  String get _salesValue => _ordersUnknown ? '—' : formatPeso(_totalSales);
  String get _activeValue => _ordersUnknown ? '—' : '$_activeOrdersCount';
  String get _productsValue => _productsUnknown ? '—' : '${_productRepo.count}';

  Widget _buildResponsiveStats({bool isDesktop = false}) {

    final cards = [
      _statCard(
        title: 'Total Sales',
        value: _salesValue,
        valueColor: AppColors.primaryText,
        icon: Icons.payments_outlined,
        loading: _ordersStatLoading,
      ),
      _statCard(
        title: 'Active Orders',
        value: _activeValue,
        valueColor: AppColors.primaryGreen,
        icon: Icons.local_shipping_outlined,
        loading: _ordersStatLoading,
      ),
      _statCard(
        title: 'Total Products',
        value: _productsValue,
        valueColor: AppColors.primaryText,
        icon: Icons.inventory_2_outlined,
        loading: _productsStatLoading,
      ),
      // The shop's real average — never a placeholder figure.
      _statCard(
        title: 'Shop Rating',
        value: _ratingSummary.hasReviews
            ? '${_ratingSummary.averageLabel} / 5'
            : (_reviewsFailed ? '—' : 'No reviews'),
        valueColor: AppColors.warning,
        icon: Icons.star_rounded,
        loading: _ratingStatLoading,
      ),
    ];

    // Four across on a desktop, 2x2 on a tablet - but driven by the measured
    // width, so a narrow window degrades gracefully instead of overflowing.
    return ResponsiveWrapGrid(
      minItemWidth: isDesktop ? 210 : 220,
      spacing: 12,
      runSpacing: 12,
      maxColumns: isDesktop ? 4 : 2,
      children: cards,
    );
  }

  // ============================================================
  // MODE SWITCH (single control, shared by every dashboard layout)
  // ============================================================

  /// The one and only Seller -> Buyer switch on this screen. The mobile header
  /// and the desktop/tablet top bar both render this same control.
  Widget _buildSwitchToBuyerButton(BuildContext context, {double fontSize = 11}) {
    final auth = context.read<AuthProvider>();
    return PressScale(child: OutlinedButton.icon(
      onPressed: () async {
        await auth.switchMode('buyer');
        if (context.mounted) {
          Navigator.pushReplacement(
            context,
            FadeScalePageRoute(builder: (_) => const HomeScreen()),
          );
        }
      },
      icon: const Icon(Icons.swap_horiz_rounded, size: 22),
      label: Text(
        'Buyer Mode',
        style: TextStyle(fontSize: fontSize, fontWeight: FontWeight.bold),
      ),
      style: OutlinedButton.styleFrom(
        side: BorderSide(color: AppColors.primaryGreen, width: 1.5),
        padding: const EdgeInsets.symmetric(horizontal: AppSpace.md),
        minimumSize: const Size(48, 44),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.xl),
        ),
      ),
    ));
  }

  /// Bell with the real unread count (the old dot was always shown).
  Widget _buildNotificationButton(BuildContext context) {
    return ListenableBuilder(
      listenable: notificationService,
      builder: (context, _) {
        final count = notificationService.unreadCount;
        return IconButton(
          tooltip: count > 0 ? 'Notifications, $count unread' : 'Notifications',
          onPressed: () {
            Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const NotificationScreen()),
            );
          },
          // Pulses when a new notification changes the unread count.
          icon: PopOnChange(
            value: count,
            child: Badge(
              isLabelVisible: count > 0,
              label: Text(count > 99 ? '99+' : '$count'),
              backgroundColor: AppColors.error,
              child: Icon(Icons.notifications_none_rounded, color: AppColors.primaryGreen, size: 28),
            ),
          ),
        );
      },
    );
  }

  Widget _buildChatButton(BuildContext context) {
    return IconButton(
      tooltip: 'Messages',
      onPressed: () {
        Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const ConversationsScreen()),
        );
      },
      icon: Icon(Icons.chat_bubble_outline, color: AppColors.primaryGreen, size: 26),
    );
  }

  // ============================================================
  // HEADER
  // ============================================================

  Widget _buildHeader(BuildContext context) {
    // Title block + mode switch flow onto one line while they fit and stack
    // automatically when they do not, so the header adapts to the content
    // rather than to a hardcoded device width.
    final titleBlock = Text(
      'Dashboard',
      style: TextStyle(
        fontSize: AppTextSize.headline,
        fontWeight: FontWeight.bold,
        color: AppColors.primaryGreen,
      ),
    );

    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: AdaptiveRow(
            spacing: 10,
            runSpacing: 8,
            alignment: WrapAlignment.start,
            children: [
              titleBlock,
              _buildSwitchToBuyerButton(context),
            ],
          ),
        ),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _buildChatButton(context),
            _buildNotificationButton(context),
          ],
        ),
      ],
    );
  }

  // ============================================================
  // WELCOME CARD
  // ============================================================

  Widget _buildWelcomeCard(BuildContext context) {
    final auth = context.watch<AuthProvider>();

    final shopName = auth.shopName;
    final ownerName = auth.ownerName.isNotEmpty ? auth.ownerName : auth.displayName;

    return Container(
      padding: const EdgeInsets.all(AppSpace.lg),
      decoration: BoxDecoration(
        color: AppColors.primaryGreen,
        borderRadius: BorderRadius.circular(AppRadius.lg),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(
                  color: AppColors.onPrimary.withValues(alpha: 0.18),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  Icons.agriculture_rounded,
                  color: AppColors.onPrimary,
                  size: 28,
                ),
              ),
              const SizedBox(width: AppSpace.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      ownerName.isNotEmpty ? 'Hello, $ownerName!' : 'Hello!',
                      style: TextStyle(
                        color: AppColors.onPrimary,
                        fontWeight: FontWeight.bold,
                        fontSize: AppTextSize.title,
                      ),
                    ),
                    if (shopName.isNotEmpty)
                    Text(
                      shopName,
                      style: TextStyle(
                        color: AppColors.onPrimary,
                        fontSize: AppTextSize.body,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpace.md),
          // My Store sits right under the seller's name and greeting.
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              key: const Key('dashboardMyStoreButton'),
              onPressed: () => _goToMyStore(context),
              icon: const Icon(Icons.storefront_outlined, size: 22),
              label: const Text('My Store'),
              style: OutlinedButton.styleFrom(
                foregroundColor: AppColors.onPrimary,
                side: BorderSide(color: AppColors.surface, width: 1.5),
                minimumSize: const Size.fromHeight(48),
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ============================================================
  // STATISTICS
  // ============================================================

  Widget _buildStatsRow() {

    // Three across when there is room, otherwise two-up and finally stacked -
    // decided from the measured width, so "Active Orders" is never clipped.
    return ResponsiveWrapGrid(
      minItemWidth: 104,
      spacing: AppSpace.sm,
      runSpacing: AppSpace.sm,
      children: [
        _statCard(
          title: 'Total Sales',
          value: _salesValue,
          valueColor: AppColors.primaryText,
          loading: _ordersStatLoading,
        ),
        _statCard(
          title: 'Active Orders',
          value: _activeValue,
          valueColor: AppColors.primaryGreen,
          loading: _ordersStatLoading,
        ),
        _statCard(
          title: 'Products',
          value: _productsValue,
          valueColor: AppColors.primaryText,
          loading: _productsStatLoading,
        ),
      ],
    );
  }

  Widget _statCard({
    required String title,
    required String value,
    required Color valueColor,
    IconData? icon,
    bool loading = false,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: AppSpace.lg, horizontal: AppSpace.md),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: AppColors.border),
      ),
      child: Row(
        children: [
          if (icon != null) ...[
            Container(
              padding: const EdgeInsets.all(AppSpace.md),
              decoration: BoxDecoration(
                color: AppColors.elevatedSurface,
                borderRadius: BorderRadius.circular(AppRadius.md),
              ),
              child: Icon(icon, color: AppColors.primaryGreen, size: 22),
            ),
            const SizedBox(width: AppSpace.md),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: icon != null ? CrossAxisAlignment.start : CrossAxisAlignment.center,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  textAlign: icon != null ? TextAlign.start : TextAlign.center,
                  // Wrap onto a second line rather than clipping the label:
                  // "Active Orders" stays readable on a 320px screen.
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: AppTextSize.body, color: AppColors.primaryText, fontWeight: FontWeight.w500),
                ),
                const SizedBox(height: AppSpace.xs),
                if (loading)
                  SkeletonStatValue(
                    alignment: icon != null ? Alignment.centerLeft : Alignment.center,
                  )
                else
                Entrance(offsetY: 4, child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: icon != null
                      ? Alignment.centerLeft
                      : Alignment.center,
                  child: Text(
                    value,
                    maxLines: 1,
                    style: TextStyle(
                      fontSize: AppTextSize.title,
                      fontWeight: FontWeight.bold,
                      color: valueColor,
                    ),
                  ),
                )),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ============================================================
  // BAGSAK PRESYO OFFERS SECTION
  // ============================================================

  Widget _buildBagsakPresyoSection(BuildContext context) {
    final activeBagsakProducts =
        _productRepo.products.where((p) => p.hasActiveBagsakPresyo).toList();

    // Only shown while an offer is running; starting one lives in Add / Edit
    // Product, so an empty tip card here added nothing to do.
    if (activeBagsakProducts.isEmpty) return const SizedBox.shrink();

    return Container(
      margin: const EdgeInsets.only(bottom: AppSpace.xl),
      padding: const EdgeInsets.all(AppSpace.lg),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: AppColors.warning, width: 1.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SectionHeader(
            title: 'Bagsak Presyo on (${activeBagsakProducts.length})',
            icon: Icons.local_fire_department_rounded,
            iconColor: AppColors.warning,
          ),
          const SizedBox(height: AppSpace.md),
          ...activeBagsakProducts.map((p) => _buildActiveBagsakItem(context, p)),
        ],
      ),
    );
  }

  Widget _buildActiveBagsakItem(BuildContext context, Product p) {
    final origPrice = p.originalPrice ?? p.price;
    final bagsakPrice = p.bagsakPrice ?? p.price;
    final discount = p.discountPercentString;

    return Container(
      margin: const EdgeInsets.only(bottom: AppSpace.sm),
      padding: const EdgeInsets.all(AppSpace.md),
      decoration: BoxDecoration(
        color: AppColors.warningSoft,
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: AppColors.warning),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  p.name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: AppTextSize.body,
                    color: AppColors.primaryText,
                  ),
                ),
                const SizedBox(height: AppSpace.xxs),
                // Prices and the discount badge wrap instead of overflowing
                // when the unit label or amounts get long.
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      formatPesoPerUnit(bagsakPrice, p.unit),
                      style: TextStyle(
                        fontSize: AppTextSize.body,
                        fontWeight: FontWeight.bold,
                        color: AppColors.warning,
                      ),
                    ),
                    Text(
                      formatPeso(origPrice),
                      style: TextStyle(
                        fontSize: AppTextSize.body,
                        color: AppColors.secondaryText,
                        decoration: TextDecoration.lineThrough,
                      ),
                    ),
                    if (discount.isNotEmpty)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: AppSpace.xs,
                          vertical: 1,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.warning,
                          borderRadius: BorderRadius.circular(AppRadius.xs),
                        ),
                        child: Text(
                          discount,
                          style: TextStyle(
                            color: AppColors.onStatus,
                            fontSize: AppTextSize.small,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                  ],
                ),
                if (p.bagsakExpiresFormatted != null) ...[
                  const SizedBox(height: AppSpace.xxs),
                  Text(
                    p.bagsakExpiresFormatted!,
                    style: TextStyle(fontSize: AppTextSize.body, color: AppColors.secondaryText),
                  ),
                ],
              ],
            ),
          ),
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                icon: Icon(
                  Icons.edit_outlined,
                  size: 24,
                  color: AppColors.primaryGreen,
                ),
                tooltip: 'Edit offer',
                onPressed: () async {
                  await Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => SellerEditProductScreen(product: p),
                    ),
                  );
                  _productRepo.fetchProducts();
                },
              ),
              TextButton(
                onPressed: () async {
                  final confirmed = await confirmAction(
                    context,
                    title: 'End this Bagsak Presyo offer?',
                    message: '${p.name} goes back to its regular price and nearby buyers stop seeing the deal.',
                    confirmLabel: 'End offer',
                    cancelLabel: 'Keep offer',
                    destructive: true,
                  );
                  if (!confirmed) return;
                  try {
                    await productService.endBagsakPresyo(p.id);
                    await _productRepo.fetchProducts();
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showAppSnackBar(
                        SnackBar(
                          content: Text('Offer ended: ${p.name}'),
                        ),
                      );
                    }
                  } catch (e) {
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showAppSnackBar(
                        SnackBar(
                          content: Text('Could not end the offer. Please try again.'),
                          backgroundColor: AppColors.error,
                        ),
                      );
                    }
                  }
                },
                style: TextButton.styleFrom(
                  foregroundColor: AppColors.error,
                  padding: const EdgeInsets.symmetric(horizontal: AppSpace.md),
                ),
                child: const Text(
                  'End',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: AppTextSize.body),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// Opens store details management. Refreshes the dashboard afterwards so a
  /// newly saved shop name / photo shows up straight away. Open on every plan;
  /// only the Pro customization fields inside it are locked.
  Future<void> _goToMyStore(BuildContext context) async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const SellerStoreScreen()),
    );
    if (mounted) setState(() {});
  }

  /// Seller Map: add / edit this seller's own shop location.
  Future<void> _goToShopMap(BuildContext context) async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const SellerShopMapScreen()),
    );
    if (mounted) setState(() {});
  }

  // ============================================================
  // RECENT ORDERS HEADER
  // ============================================================

  Widget _buildRecentOrdersHeader(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Expanded(
          child: Text(
            'Recent orders',
            style: context.text.titleMedium,
          ),
        ),
        const SizedBox(width: AppSpace.sm),
        TextButton(
          onPressed: () => _goToOrders(context),
          child: const Text('See all'),
        ),
      ],
    );
  }

  // ============================================================
  // BUYER REVIEWS SECTION
  // ============================================================

  /// Overall rating, star breakdown and the latest buyer reviews, so a seller
  /// can see how buyers perceive their products and service.
  Widget _buildShopReviewsSection(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Expanded(
              child: Text(
                'Reviews',
                style: context.text.titleMedium,
              ),
            ),
            const SizedBox(width: AppSpace.sm),
            if (_ratingSummary.hasReviews && _myShopSellerId != null)
              TextButton(
                onPressed: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => SellerReviewsScreen(
                        sellerId: _myShopSellerId!,
                        shopName: context.read<AuthProvider>().shopName,
                      ),
                    ),
                  );
                },
                child: const Text('See all'),
              ),
          ],
        ),

        const SizedBox(height: AppSpace.md),

        if (_isLoadingReviews && _recentReviews.isEmpty)
          SkeletonColumn(
            itemCount: 2,
            semanticLabel: 'Loading reviews',
            itemBuilder: (_, _) => const SkeletonReviewTile(),
          )
        else if (!_ratingSummary.hasReviews)
          const StateView.empty(
            title: 'No reviews yet',
            message: 'Reviews from your buyers will show up here.',
            icon: Icons.rate_review_outlined,
            compact: true,
          )
        else ...[
          // OVERALL RATING + DISTRIBUTION
          Container(
            padding: const EdgeInsets.all(AppSpace.lg),
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(AppRadius.lg),
              border: Border.all(color: AppColors.border),
            ),
            child: RatingBreakdown(summary: _ratingSummary),
          ),

          const SizedBox(height: AppSpace.lg),

          // RECENT REVIEWS
          ..._recentReviews.map((review) => ReviewCard(review: review)),
        ],
      ],
    );
  }

  // ============================================================
  // RECENT ORDERS SECTION
  // ============================================================

  Widget _buildRecentOrdersSection(BuildContext context) {
    // Cold load only; a refresh keeps the orders already listed.
    if (_isLoadingOrders && _recentOrders.isEmpty) {
      return SkeletonColumn(
        itemCount: 3,
        semanticLabel: 'Loading orders',
        itemBuilder: (_, _) => const SkeletonOrderCard(showImage: false, showAction: false),
      );
    }

    if (_recentOrders.isEmpty && _ordersFailed) {
      return StateView.offline(
        title: 'Could not load your orders',
        compact: true,
        onAction: _fetchSellerOrders,
      );
    }

    if (_recentOrders.isEmpty) {
      return const StateView.empty(
        title: 'No orders yet',
        message: 'New orders from buyers will show up here.',
        icon: Icons.inbox_outlined,
        compact: true,
      );
    }

    final displayOrders = _recentOrders.take(3).toList();
    return Column(
      children: displayOrders.map((orderMap) {
        final orderNum = orderMap['order_number']?.toString() ?? '#${orderMap['id']}';
        final items = orderMap['items'] as List?;
        String prodName = '';
        if (items != null && items.isNotEmpty) {
          final firstItem = items.first;
          prodName = (firstItem['product_name'] ?? firstItem['name'] ?? '').toString();
          if (items.length > 1) {
            prodName = '$prodName (+${items.length - 1} more)';
          }
        }

        final buyerName = Order.buyerNameFromJson(orderMap);
        final total = double.tryParse(orderMap['total_amount']?.toString() ?? '') ?? 0.0;
        final status = orderMap['status']?.toString().toUpperCase() ?? '';

        final statusColor = detail.SellerOrderStatus.badgeBg(status);
        final statusTextColor = detail.SellerOrderStatus.badgeText(status);

        return Padding(
          padding: const EdgeInsets.only(bottom: AppSpace.md),
          child: InkWell(
            onTap: () => _openOrderDetail(context, orderMap),
            borderRadius: BorderRadius.circular(AppRadius.md),
            child: _buildOrderCard(
              name: prodName.isNotEmpty ? prodName : '#$orderNum',
              details: buyerName,
              price: formatPeso(total),
              // Words a seller understands instead of codes like "TO_SHIP".
              status: OrderProgress.sellerLabel(
                status,
                transactionMethod: orderMap['transaction_method']?.toString() ?? '',
              ),
              statusColor: statusColor,
              statusTextColor: statusTextColor,
            ),
          ),
        );
      }).toList(),
    );
  }

  /// Saves a status change; the dashboard only refreshes once the server has
  /// accepted it, and a failure is reported instead of pretending it worked.
  /// Orders with a status change in flight, so a double tap sends once.
  final Set<String> _updatingOrders = {};

  Future<void> _updateOrderStatus(
    BuildContext context,
    Object? orderId,
    String status,
    String doneMessage,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    if (orderId == null) return;
    final key = '$orderId';
    if (!_updatingOrders.add(key)) return;
    try {
      await apiService.patch('/api/orders/seller/$orderId/status/', body: {'status': status});
    } catch (e) {
      debugPrint('Failed to update order status: $e');
      messenger.showAppSnackBar(SnackBar(
        content: Text(friendlyError(e, 'Could not update the order. Please try again.')),
        backgroundColor: AppColors.error,
      ));
      _updatingOrders.remove(key);
      return;
    }
    _updatingOrders.remove(key);
    if (navigator.canPop()) navigator.pop();
    messenger.showAppSnackBar(SnackBar(
      content: Text(doneMessage),
      backgroundColor: AppColors.primaryGreen,
    ));
    await _fetchSellerOrders();
  }

  /// True while an order detail is open, so a quick double tap cannot push
  /// the same screen twice.
  bool _openingOrderDetail = false;

  Future<void> _openOrderDetail(BuildContext context, Map<String, dynamic> orderMap) async {
    if (_openingOrderDetail) return;
    final orderNum = (orderMap['order_number'] ?? orderMap['id'] ?? '').toString();
    final date = DateTime.tryParse(orderMap['created_at']?.toString() ?? '');
    final statusStr = orderMap['status']?.toString().toUpperCase() ?? '';

    final buyerName = Order.buyerNameFromJson(orderMap);
    final deliveryAddress = Address.cleanText(orderMap['delivery_address']?.toString());

    final itemsList = (orderMap['items'] as List?) ?? [];
    final List<detail.OrderItem> detailItems = itemsList.map((item) {
      return detail.OrderItem(
        name: (item['product_name'] ?? item['name'] ?? '').toString(),
        sellerName: authProvider.shopName,
        location: authProvider.sellerAddress,
        pricePerUnit: double.tryParse(item['price']?.toString() ?? '') ?? 0.0,
        unit: item['unit']?.toString() ?? '',
        qty: (double.tryParse(item['quantity']?.toString() ?? '') ?? 0).toInt(),
        // `image_url` is what OrderItemSerializer emits; the other two are only
        // ever present on legacy payloads.
        imageUrl:
            (item['image_url'] ?? item['product_image'] ?? item['image'])
                    ?.toString() ??
                '',
      );
    }).toList();

    final orderId = orderMap['id'];
    final detailOrder = detail.SellerOrder(
      orderId: orderNum,
      rawId: orderId is int ? orderId : int.tryParse(orderId?.toString() ?? ''),
      date: date,
      status: statusStr,
      buyerName: buyerName,
      transactionMethod: orderMap['transaction_method']?.toString() ?? '',
      meetupDetails: orderMap['meetup_details']?.toString() ?? '',
      buyerAddress: deliveryAddress,
      deliveryLocation: GeoPoint.tryParse(
        orderMap['delivery_latitude'],
        orderMap['delivery_longitude'],
      ),
      deliveryAddress: deliveryAddress,
      deliveryInstructions:
          (orderMap['delivery_instructions'] ?? orderMap['delivery_notes'])
                  ?.toString() ??
              '',
      sellerLocation: authProvider.sellerLocation,
      sellerAddress: authProvider.sellerAddress,
      distanceKm: GeoPoint.parseCoordinate(orderMap['estimated_distance_km']),
      items: detailItems,
      // Stored values only: the real fee, payment method and total.
      deliveryFee: double.tryParse(orderMap['shipping_fee']?.toString() ?? '') ?? 0.0,
      paymentMethod: (orderMap['payment_method_display'] ?? orderMap['payment_method'] ?? '').toString(),
      totalOverride: double.tryParse(orderMap['total_amount']?.toString() ?? ''),
    );

    _openingOrderDetail = true;
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (detailContext) => detail.SellerOrderDetailScreen(
          order: detailOrder,
          onAccept: () => _updateOrderStatus(detailContext, orderId, 'TO_SHIP', 'Order accepted'),
          // Marks the order ready (sent, or ready to meet / pick up); the
          // buyer then confirms receipt.
          onShipOut: () => _updateOrderStatus(
                detailContext,
                orderId,
                'TO_RECEIVE',
                'Order marked: ${OrderProgress.readyLabel(detailOrder.transactionMethod)}',
              ),
          onComplete: () => _updateOrderStatus(detailContext, orderId, 'COMPLETED', 'Order completed'),
        ),
      ),
    );
    _openingOrderDetail = false;
  }

  // ============================================================
  // ORDER CARD
  // ============================================================

  Widget _buildOrderCard({
    required String name,
    required String details,
    required String price,
    required String status,
    required Color statusColor,
    required Color statusTextColor,
  }) {
    return Container(
      padding: const EdgeInsets.all(AppSpace.lg),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: AppColors.border),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: AppTextSize.body,
                    color: AppColors.primaryText,
                  ),
                ),
                const SizedBox(height: AppSpace.xxs),
                Text(
                  details,
                  style: TextStyle(fontSize: AppTextSize.body, color: AppColors.secondaryText),
                ),
                const SizedBox(height: AppSpace.xs),
                Text(
                  price,
                  style: context.text.titleMedium,
                ),
              ],
            ),
          ),
          const SizedBox(width: AppSpace.sm),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: AppSpace.md, vertical: AppSpace.sm),
            decoration: BoxDecoration(
              color: statusColor,
              borderRadius: BorderRadius.circular(AppRadius.xl),
            ),
            child: Text(
              status,
              style: TextStyle(
                fontSize: AppTextSize.body,
                fontWeight: FontWeight.w700,
                color: statusTextColor,
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ============================================================
  // BOTTOM NAVIGATION BAR
  // ============================================================

  /// Seller Mode navigation (see seller_navigation.dart). Add Product stays
  /// one tap away on the dashboard and the Products screen.
  Widget _buildBottomNavBar(BuildContext context) {
    return SellerBottomNav(
      current: SellerNavTab.dashboard,
      onSelect: (tab) async {
        if (tab == SellerNavTab.dashboard) {
          _fetchSellerOrders();
          _productRepo.fetchProducts();
          return;
        }
        if (tab == SellerNavTab.map) {
          await _goToShopMap(context);
          return;
        }
        openSellerTab(context, tab, from: SellerNavTab.dashboard);
      },
    );
  }

  // ============================================================
  // NAVIGATION HELPERS
  // ============================================================

  void _goToOrders(BuildContext context) {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (context) => const SellerOrdersScreen()),
    );
  }
}
