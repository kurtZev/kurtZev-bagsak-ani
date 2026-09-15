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
import '../../models/geo_point.dart';
import '../../widgets/pro_feature_guard.dart';
import '../../models/review.dart';
import '../../services/product_service.dart';
import '../../services/review_service.dart';
import '../../widgets/responsive_layout.dart';
import '../../widgets/review_card.dart';
import '../../widgets/star_rating.dart';
import '../reviews/seller_reviews_screen.dart';
import 'package:bagsak_ani/widgets/app_snackbar.dart';

class SellerDashboardScreen extends StatefulWidget {
  const SellerDashboardScreen({super.key});

  @override
  State<SellerDashboardScreen> createState() => _SellerDashboardScreenState();
}

class _SellerDashboardScreenState extends State<SellerDashboardScreen> {
  // ============================================================
  // COLORS
  // ============================================================

  static const Color primaryGreen = Color(0xFF1B5E20);
  static const Color lightGreenBg = Color(0xFFF4F8F4);
  static const Color chipGreen = Color(0xFFE6F4EA);
  static const Color borderColor = Color(0xFFE0E6E1);
  static const Color textDark = Color(0xFF26302A);
  static const Color textGrey = Color(0xFF6F776F);

  final SubscriptionService _subService = subscriptionService;
  final ProductRepository _productRepo = ProductRepository.instance;

  List<Map<String, dynamic>> _recentOrders = [];
  bool _isLoadingOrders = false;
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
          });
        }
        return;
      }
    } catch (e) {
      debugPrint('Error loading seller dashboard orders: $e');
    }

    if (mounted) {
      setState(() => _isLoadingOrders = false);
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
        });
      }
      return;
    } catch (e) {
      debugPrint('Error loading seller shop reviews: $e');
    }

    if (mounted) {
      setState(() => _isLoadingReviews = false);
    }
  }

  void _handleAddProduct(BuildContext context) async {
    final currentCount = _productRepo.activeCount;
    if (!_subService.canAddProduct(currentCount)) {
      final plan = _subService.effectivePlan;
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
              color: primaryGreen,
            ),
          ),
          content: Text(
            "You've reached the ${_subService.productLimit}-active-product limit of the ${plan.name} plan. Archive a product or upgrade to add more.",
            style: const TextStyle(color: textDark, fontSize: 14),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogCtx),
              child: const Text('Cancel', style: TextStyle(color: textGrey)),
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
                backgroundColor: primaryGreen,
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
      backgroundColor: const Color(0xFFF4F7F4),
      body: SafeArea(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // SIDEBAR
            _buildSidebar(context),
            const VerticalDivider(width: 1, thickness: 1, color: borderColor),

            // MAIN CONTENT
            Expanded(
              child: Column(
                children: [
                  _buildDesktopTopBar(context),
                  const Divider(height: 1, thickness: 1, color: borderColor),
                  Expanded(
                    child: RefreshIndicator(
                      color: primaryGreen,
                      onRefresh: () async {
                        await _fetchSellerOrders();
                        await _productRepo.fetchProducts();
                        await _fetchShopReviews();
                      },
                      child: SingleChildScrollView(
                        physics: const AlwaysScrollableScrollPhysics(),
                        padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 24),
                        child: Center(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 1350),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                _buildWelcomeCard(context),
                                const SizedBox(height: 20),
                                _buildResponsiveStats(isDesktop: true),
                                const SizedBox(height: 24),
                                Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    // LEFT DASHBOARD COLUMN
                                    Expanded(
                                      flex: 3,
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          _buildQuickActions(context),
                                          const SizedBox(height: 20),
                                          _buildBagsakPresyoSection(context),
                                          _buildSubscriptionCard(context),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 24),
                                    // RIGHT DASHBOARD COLUMN (RECENT ORDERS)
                                    Expanded(
                                      flex: 2,
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          _buildRecentOrdersHeader(context),
                                          const SizedBox(height: 12),
                                          _buildRecentOrdersSection(context),
                                          const SizedBox(height: 20),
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
      backgroundColor: lightGreenBg,
      body: SafeArea(
        child: Column(
          children: [
            _buildDesktopTopBar(context),
            const Divider(height: 1, color: borderColor),
            Expanded(
              child: RefreshIndicator(
                color: primaryGreen,
                onRefresh: () async {
                  await _fetchSellerOrders();
                  await _productRepo.fetchProducts();
                  await _fetchShopReviews();
                },
                child: SingleChildScrollView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.fromLTRB(24, 20, 24, 30),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 960),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _buildWelcomeCard(context),
                          const SizedBox(height: 18),
                          _buildQuickActions(context),
                          const SizedBox(height: 20),
                          _buildResponsiveStats(),
                          const SizedBox(height: 18),
                          _buildBagsakPresyoSection(context),
                          const SizedBox(height: 20),
                          _buildSubscriptionCard(context),
                          const SizedBox(height: 22),
                          _buildRecentOrdersHeader(context),
                          const SizedBox(height: 12),
                          _buildRecentOrdersSection(context),
                          const SizedBox(height: 22),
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
      backgroundColor: lightGreenBg,
      body: SafeArea(
        child: RefreshIndicator(
          color: primaryGreen,
          onRefresh: () async {
            await _fetchSellerOrders();
            await _productRepo.fetchProducts();
            await _fetchShopReviews();
          },
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
            children: [
              // Most-used first: who you are, the main actions, then numbers
              // and details further down.
              _buildHeader(context),
              const SizedBox(height: 14),
              _buildWelcomeCard(context),
              const SizedBox(height: 16),
              _buildQuickActions(context),
              const SizedBox(height: 16),
              _buildStatsRow(),
              const SizedBox(height: 16),
              _buildBagsakPresyoSection(context),
              _buildRecentOrdersHeader(context),
              const SizedBox(height: 10),
              _buildRecentOrdersSection(context),
              const SizedBox(height: 22),
              _buildSubscriptionCard(context),
              const SizedBox(height: 22),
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
      color: Colors.white,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // BRANDING HEADER
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 24, 20, 16),
            child: Row(
              children: [
                Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    color: primaryGreen,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Icon(
                    Icons.eco_rounded,
                    color: Colors.white,
                    size: 24,
                  ),
                ),
                const SizedBox(width: 12),
                const Expanded(child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'BagSakAni',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                        color: primaryGreen,
                      ),
                    ),
                    Text(
                      'Seller Mode',
                      style: TextStyle(
                        fontSize: 14,
                        color: textGrey,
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
            margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: lightGreenBg,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: borderColor),
            ),
            child: Row(
              children: [
                const CircleAvatar(
                  radius: 16,
                  backgroundColor: chipGreen,
                  child: Icon(Icons.storefront_rounded, size: 18, color: primaryGreen),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        shopName,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.bold,
                          color: textDark,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(height: 12),
          const Divider(height: 1, color: borderColor),
          const SizedBox(height: 12),

          // MENU ITEMS
          Expanded(
            child: ListView(
              padding: const EdgeInsets.symmetric(horizontal: 12),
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
                  badgeColor: Colors.orange,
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

          const SizedBox(height: 12),
        ],
      ),
    );
  }

  Widget _sidebarItem({
    required IconData icon,
    required String label,
    bool isActive = false,
    String? badge,
    Color badgeColor = primaryGreen,
    required VoidCallback onTap,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      // Material (rather than a DecoratedBox) so the tile's own ink splash
      // stays visible on top of the highlight colour.
      child: Material(
        color: isActive ? chipGreen : Colors.transparent,
        borderRadius: BorderRadius.circular(10),
        child: ListTile(
          leading: Icon(
            icon,
            color: isActive ? primaryGreen : textGrey,
            size: 24,
          ),
          title: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 15,
              fontWeight: isActive ? FontWeight.bold : FontWeight.w500,
              color: isActive ? primaryGreen : textDark,
            ),
          ),
          trailing: badge != null
              ? Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(
                    color: badgeColor,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    badge,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 12.5,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                )
              : null,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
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
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 10),
      color: Colors.white,
      child: Row(
        children: [
          // Title + status take the leading slot and shrink before anything
          // else does, so a narrow tablet never pushes the actions off-screen.
          const Expanded(
            child: Text(
              'Dashboard',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.bold,
                color: textDark,
              ),
            ),
          ),
          const SizedBox(width: 12),
          _buildSwitchToBuyerButton(context, fontSize: 14),
          const SizedBox(width: 8),
          _buildNotificationButton(context),
          _buildChatButton(context),
        ],
      ),
    );
  }

  // ============================================================
  // RESPONSIVE STATS (DESKTOP / TABLET)
  // ============================================================

  Widget _buildResponsiveStats({bool isDesktop = false}) {
    final productCount = _productRepo.count;

    final cards = [
      _statCard(
        title: 'Total Sales',
        value: '₱${_totalSales.toStringAsFixed(2)}',
        valueColor: textDark,
        icon: Icons.payments_outlined,
      ),
      _statCard(
        title: 'Active Orders',
        value: '$_activeOrdersCount',
        valueColor: primaryGreen,
        icon: Icons.local_shipping_outlined,
      ),
      _statCard(
        title: 'Total Products',
        value: '$productCount',
        valueColor: textDark,
        icon: Icons.inventory_2_outlined,
      ),
      // The shop's real average — never a placeholder figure.
      _statCard(
        title: 'Shop Rating',
        value: _ratingSummary.hasReviews ? '${_ratingSummary.averageLabel} ★' : 'No reviews',
        valueColor: const Color(0xFFB84A00),
        icon: Icons.star_rounded,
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
    return OutlinedButton.icon(
      onPressed: () async {
        await auth.switchMode('buyer');
        if (context.mounted) {
          Navigator.pushReplacement(
            context,
            MaterialPageRoute(builder: (_) => const HomeScreen()),
          );
        }
      },
      icon: const Icon(Icons.swap_horiz_rounded, size: 22),
      label: Text(
        'Buyer Mode',
        style: TextStyle(fontSize: fontSize, fontWeight: FontWeight.bold),
      ),
      style: OutlinedButton.styleFrom(
        foregroundColor: primaryGreen,
        side: const BorderSide(color: primaryGreen, width: 1.5),
        padding: const EdgeInsets.symmetric(horizontal: 12),
        minimumSize: const Size(48, 44),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(22),
        ),
      ),
    );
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
          icon: Badge(
            isLabelVisible: count > 0,
            label: Text(count > 99 ? '99+' : '$count'),
            backgroundColor: const Color(0xFFC62828),
            child: const Icon(Icons.notifications_none_rounded, color: primaryGreen, size: 28),
          ),
        );
      },
    );
  }

  Widget _buildChatButton(BuildContext context) {
    return IconButton(
      tooltip: 'Chat',
      onPressed: () {
        Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const ConversationsScreen()),
        );
      },
      icon: const Icon(Icons.chat_bubble_outline, color: primaryGreen, size: 26),
    );
  }

  // ============================================================
  // HEADER
  // ============================================================

  Widget _buildHeader(BuildContext context) {
    // Title block + mode switch flow onto one line while they fit and stack
    // automatically when they do not, so the header adapts to the content
    // rather than to a hardcoded device width.
    const titleBlock = Text(
      'Dashboard',
      style: TextStyle(
        fontSize: 21,
        fontWeight: FontWeight.bold,
        color: primaryGreen,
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
            _buildNotificationButton(context),
            _buildChatButton(context),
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
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: primaryGreen,
        borderRadius: BorderRadius.circular(16),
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
                  color: Colors.white.withValues(alpha: 0.18),
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.agriculture_rounded,
                  color: Colors.white,
                  size: 28,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      ownerName.isNotEmpty ? 'Hello, $ownerName!' : 'Hello!',
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.bold,
                        fontSize: 18,
                      ),
                    ),
                    if (shopName.isNotEmpty)
                    Text(
                      shopName,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // ============================================================
  // SELLER SUBSCRIPTION SECTION
  // ============================================================

  Widget _buildSubscriptionCard(BuildContext context) {
    // Every figure below is the server's own count for the plan that applies
    // now (trial included) — never computed from the app's cache.
    // AI scans, promotions and featured slots are listed on the plan screen;
    // the dashboard keeps to the plan and the product allowance.
    final plan = _subService.effectivePlan;
    final productsText = 'Products: ${_subService.productsUsed} / ${_subService.productLimit}';

    final String priceText;
    if (_subService.isPending) {
      priceText = 'Waiting for approval';
    } else if (_subService.isPro && _subService.expiresAt != null) {
      final e = _subService.expiresAt!.toLocal();
      priceText = 'Expires ${e.month}/${e.day}/${e.year}';
    } else if (_subService.isTrialActive && _subService.trialEndsAt != null) {
      final e = _subService.trialEndsAt!.toLocal();
      priceText = 'Trial ends ${e.month}/${e.day}/${e.year}';
    } else {
      priceText = plan.formattedPrice;
    }

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: borderColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          LabelValueRow(
            crossAxisAlignment: CrossAxisAlignment.center,
            label: const Text(
              'My plan',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: textDark,
              ),
            ),
            value: Container(
              padding: const EdgeInsets.symmetric(
                horizontal: 8,
                vertical: 3,
              ),
              decoration: BoxDecoration(
                color: chipGreen,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                _subService.isPending ? 'Pending' : plan.display,
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.bold,
                  color: primaryGreen,
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          // Price and product allowance sit side by side while they fit and
          // stack once the card gets narrow.
          AdaptiveRow(
            spacing: 10,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.end,
            children: [
              Text(
                priceText,
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                  color: textDark,
                ),
              ),
              Text(
                productsText,
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: primaryGreen,
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          AdaptiveRow(
            spacing: 10,
            runSpacing: 10,
            alignment: WrapAlignment.start,
            children: [
              OutlinedButton.icon(
                onPressed: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (context) => const SellerSubscriptionScreen(),
                    ),
                  );
                },
                icon: const Icon(Icons.card_membership_rounded, size: 22),
                label: const Text('See plans'),
              ),
              OutlinedButton.icon(
                key: const Key('sellerToolsButton'),
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const SellerToolsScreen()),
                ),
                icon: const Icon(Icons.bar_chart_rounded, size: 22),
                label: const Text('Seller tools'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // ============================================================
  // STATISTICS
  // ============================================================

  Widget _buildStatsRow() {
    final productCount = _productRepo.count;

    // Three across when there is room, otherwise two-up and finally stacked -
    // decided from the measured width, so "Active Orders" is never clipped.
    return ResponsiveWrapGrid(
      minItemWidth: 104,
      spacing: 9,
      runSpacing: 9,
      children: [
        _statCard(
          title: 'Total Sales',
          value: '₱${_totalSales.toStringAsFixed(2)}',
          valueColor: textDark,
        ),
        _statCard(
          title: 'Active Orders',
          value: '$_activeOrdersCount',
          valueColor: primaryGreen,
        ),
        _statCard(
          title: 'Products',
          value: '$productCount',
          valueColor: textDark,
        ),
      ],
    );
  }

  Widget _statCard({
    required String title,
    required String value,
    required Color valueColor,
    IconData? icon,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: borderColor),
      ),
      child: Row(
        children: [
          if (icon != null) ...[
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: chipGreen,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(icon, color: primaryGreen, size: 22),
            ),
            const SizedBox(width: 12),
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
                  style: const TextStyle(fontSize: 14, color: textDark, fontWeight: FontWeight.w500),
                ),
                const SizedBox(height: 4),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: icon != null
                      ? Alignment.centerLeft
                      : Alignment.center,
                  child: Text(
                    value,
                    maxLines: 1,
                    style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.bold,
                      color: valueColor,
                    ),
                  ),
                ),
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
      margin: const EdgeInsets.only(bottom: 22),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFFFB74D), width: 1.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '🔥 Bagsak Presyo on (${activeBagsakProducts.length})',
            style: const TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.bold,
              color: Color(0xFFB84A00),
            ),
          ),
          const SizedBox(height: 10),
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
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: const Color(0xFFFFF3E0),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFFFFCC80)),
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
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 15,
                    color: textDark,
                  ),
                ),
                const SizedBox(height: 2),
                // Prices and the discount badge wrap instead of overflowing
                // when the unit label or amounts get long.
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      '₱${bagsakPrice.toStringAsFixed(0)}/${p.unit ?? 'kg'}',
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.bold,
                        color: Color(0xFFB84A00),
                      ),
                    ),
                    Text(
                      '₱${origPrice.toStringAsFixed(0)}',
                      style: const TextStyle(
                        fontSize: 14,
                        color: Color(0xFF6F776F),
                        decoration: TextDecoration.lineThrough,
                      ),
                    ),
                    if (discount.isNotEmpty)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 5,
                          vertical: 1,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xFFE65100),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Text(
                          discount,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 12.5,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                  ],
                ),
                if (p.bagsakExpiresFormatted != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    p.bagsakExpiresFormatted!,
                    style: const TextStyle(fontSize: 14, color: textGrey),
                  ),
                ],
              ],
            ),
          ),
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                icon: const Icon(
                  Icons.edit_outlined,
                  size: 24,
                  color: primaryGreen,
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
                        const SnackBar(
                          content: Text('Could not end the offer. Please try again.'),
                          backgroundColor: Color(0xFFC62828),
                        ),
                      );
                    }
                  }
                },
                style: TextButton.styleFrom(
                  foregroundColor: const Color(0xFFB3261E),
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                ),
                child: const Text(
                  'End',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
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
  // QUICK ACTIONS
  // ============================================================

  Widget _buildQuickActions(BuildContext context) {
    // Add Product is the main action. Products already has its own tab, so
    // it is not repeated here; Orders stays because new orders need a reply.
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: 56,
          child: ElevatedButton.icon(
            onPressed: () => _handleAddProduct(context),
            icon: const Icon(Icons.add_rounded, size: 28),
            label: const Text(
              'Add Product',
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
            ),
            style: ElevatedButton.styleFrom(
              backgroundColor: primaryGreen,
              foregroundColor: Colors.white,
            ),
          ),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: _quickActionButton(
                icon: Icons.receipt_long_outlined,
                label: _activeOrdersCount > 0
                    ? 'Orders ($_activeOrdersCount)'
                    : 'Orders',
                filled: false,
                onTap: () => _goToOrders(context),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _quickActionButton(
                icon: Icons.storefront_outlined,
                label: 'My Store',
                filled: false,
                onTap: () => _goToMyStore(context),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _quickActionButton({
    required IconData icon,
    required String label,
    required bool filled,
    required VoidCallback onTap,
    bool showProBadge = false,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          _quickActionBody(icon: icon, label: label, filled: filled),
          // Marks the action as Pro-only while the seller is on Free.
          if (showProBadge)
            const Positioned(
              top: 4,
              right: 4,
              child: ProBadge(fontSize: 12.5),
            ),
        ],
      ),
    );
  }

  Widget _quickActionBody({
    required IconData icon,
    required String label,
    required bool filled,
  }) {
    return Container(
      constraints: const BoxConstraints(minHeight: 56),
      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 10),
      decoration: BoxDecoration(
        color: filled ? primaryGreen : Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: filled ? primaryGreen : primaryGreen, width: 1.5),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, color: filled ? Colors.white : primaryGreen, size: 24),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
            label,
            textAlign: TextAlign.center,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              color: filled ? Colors.white : primaryGreen,
            ),
          ),
          ),
        ],
      ),
    );
  }

  // ============================================================
  // RECENT ORDERS HEADER
  // ============================================================

  Widget _buildRecentOrdersHeader(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        const Expanded(
          child: Text(
            'Recent orders',
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.bold,
              color: textDark,
            ),
          ),
        ),
        const SizedBox(width: 8),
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
            const Expanded(
              child: Text(
                'Reviews',
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                  color: textDark,
                ),
              ),
            ),
            const SizedBox(width: 8),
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

        const SizedBox(height: 12),

        if (_isLoadingReviews)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 20),
            child: Center(child: CircularProgressIndicator(color: primaryGreen)),
          )
        else if (!_ratingSummary.hasReviews)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(vertical: 24, horizontal: 16),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: borderColor),
            ),
            child: const Column(
              children: [
                Icon(Icons.rate_review_outlined, size: 34, color: primaryGreen),
                SizedBox(height: 8),
                Text(
                  'No reviews yet',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: textDark,
                  ),
                ),
              ],
            ),
          )
        else ...[
          // OVERALL RATING + DISTRIBUTION
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: borderColor),
            ),
            child: RatingBreakdown(summary: _ratingSummary),
          ),

          const SizedBox(height: 14),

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
    if (_isLoadingOrders) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 20),
        child: Center(
          child: CircularProgressIndicator(color: primaryGreen),
        ),
      );
    }

    if (_recentOrders.isEmpty) {
      return Container(
        padding: const EdgeInsets.symmetric(vertical: 24, horizontal: 16),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: borderColor),
        ),
        child: Column(
          children: [
            const Icon(Icons.inbox_outlined, size: 40, color: Color(0xFF9AA79C)),
            const SizedBox(height: 8),
            const Text(
              'No orders yet',
              style: TextStyle(
                fontWeight: FontWeight.w700,
                fontSize: 16,
                color: textDark,
              ),
            ),
          ],
        ),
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

        final buyerName = _buyerNameOf(orderMap);
        final total = double.tryParse(orderMap['total_amount']?.toString() ?? '') ?? 0.0;
        final status = orderMap['status']?.toString().toUpperCase() ?? '';

        Color statusColor = const Color(0xFFFFF3CD);
        Color statusTextColor = const Color(0xFF8A6D1D);
        if (status == 'PREPARING' || status == 'TO_SHIP' || status == 'TO_RECEIVE') {
          statusColor = const Color(0xFFD6EAFB);
          statusTextColor = const Color(0xFF1E6FA8);
        } else if (status == 'COMPLETED') {
          statusColor = const Color(0xFFD9F2DD);
          statusTextColor = const Color(0xFF2E7D32);
        } else if (status == 'CANCELLED') {
          statusColor = const Color(0xFFFBDCDF);
          statusTextColor = const Color(0xFFC0324B);
        }

        return Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: InkWell(
            onTap: () => _openOrderDetail(context, orderMap),
            borderRadius: BorderRadius.circular(12),
            child: _buildOrderCard(
              name: prodName.isNotEmpty ? prodName : '#$orderNum',
              details: buyerName,
              price: '₱${total.toStringAsFixed(2)}',
              status: _statusLabel(status),
              statusColor: statusColor,
              statusTextColor: statusTextColor,
            ),
          ),
        );
      }).toList(),
    );
  }

  /// Words a seller understands instead of backend codes like "TO_SHIP".
  static String _statusLabel(String status) {
    switch (status) {
      case 'PENDING':
        return 'New';
      case 'PREPARING':
      case 'TO_SHIP':
        return 'Preparing';
      case 'TO_RECEIVE':
        return 'On the way';
      case 'COMPLETED':
        return 'Completed';
      case 'CANCELLED':
        return 'Cancelled';
      case 'PREORDER':
        return 'Pre-order';
      default:
        return status.isEmpty
            ? 'New'
            : '${status[0]}${status.substring(1).toLowerCase().replaceAll('_', ' ')}';
    }
  }

  /// The buyer is the order's `user` (falling back to the recipient the buyer
  /// typed at checkout). Empty when neither exists — never "Customer".
  static String _buyerNameOf(Map<String, dynamic> orderMap) {
    final user = orderMap['user'];
    final name = (user is Map ? (user['name'] ?? user['email']) : null) ??
        orderMap['recipient_name'];
    return name?.toString() ?? '';
  }

  /// Saves a status change; the dashboard only refreshes once the server has
  /// accepted it, and a failure is reported instead of pretending it worked.
  Future<void> _updateOrderStatus(
    BuildContext context,
    Object? orderId,
    String status,
    String doneMessage,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    if (orderId == null) return;
    try {
      await apiService.patch('/api/orders/seller/$orderId/status/', body: {'status': status});
    } catch (e) {
      debugPrint('Failed to update order status: $e');
      messenger.showAppSnackBar(const SnackBar(
        content: Text('Could not update the order. Please try again.'),
        backgroundColor: Color(0xFFC62828),
      ));
      return;
    }
    if (navigator.canPop()) navigator.pop();
    messenger.showAppSnackBar(SnackBar(content: Text(doneMessage)));
    await _fetchSellerOrders();
  }

  void _openOrderDetail(BuildContext context, Map<String, dynamic> orderMap) {
    final orderNum = (orderMap['order_number'] ?? orderMap['id'] ?? '').toString();
    final date = DateTime.tryParse(orderMap['created_at']?.toString() ?? '');
    final statusStr = orderMap['status']?.toString().toUpperCase() ?? '';

    detail.OrderStatus status = detail.OrderStatus.pending;
    if (statusStr == 'PREPARING' || statusStr == 'TO_SHIP') {
      status = detail.OrderStatus.preparing;
    } else if (statusStr == 'TO_RECEIVE') {
      status = detail.OrderStatus.shipped;
    } else if (statusStr == 'COMPLETED') {
      status = detail.OrderStatus.delivered;
    } else if (statusStr == 'CANCELLED') {
      status = detail.OrderStatus.rejected;
    }

    final buyerName = _buyerNameOf(orderMap);
    final deliveryAddress = orderMap['delivery_address']?.toString() ?? '';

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

    final detailOrder = detail.SellerOrder(
      orderId: orderNum,
      date: date,
      status: status,
      buyerName: buyerName,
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

    final orderId = orderMap['id'];
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (detailContext) => detail.SellerOrderDetailScreen(
          order: detailOrder,
          onAccept: () => _updateOrderStatus(detailContext, orderId, 'TO_SHIP', 'Order accepted'),
          onShipOut: () => _updateOrderStatus(detailContext, orderId, 'COMPLETED', 'Order completed'),
        ),
      ),
    );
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
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: borderColor),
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
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 15,
                    color: textDark,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  details,
                  style: const TextStyle(fontSize: 14, color: Color(0xFF5C665F)),
                ),
                const SizedBox(height: 4),
                Text(
                  price,
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 16,
                    color: textDark,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: statusColor,
              borderRadius: BorderRadius.circular(20),
            ),
            child: Text(
              status,
              style: TextStyle(
                fontSize: 14,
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
  /// one tap away in Quick Actions and the Products screen.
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
