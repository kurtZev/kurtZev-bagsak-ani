import 'seller_tools_screen.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../services/subscription_service.dart';
import '../../services/auth_provider.dart';
import '../../services/api_service.dart';
import '../home/home_screen.dart';
import '../home/notification_screen.dart';
import 'product_repository_screen.dart';
import 'seller_add_product_screen.dart';
import 'seller_order_detail_screen.dart' as detail;
import 'seller_orders_screen.dart';
import 'seller_product_screen.dart';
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
  static const Color secondaryGreen = Color(0xFF2E7D32);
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
                                          _buildBagsakPresyoSection(context),
                                          const SizedBox(height: 20),
                                          _buildQuickActions(context),
                                          const SizedBox(height: 20),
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
                          _buildResponsiveStats(),
                          const SizedBox(height: 18),
                          _buildBagsakPresyoSection(context),
                          const SizedBox(height: 20),
                          _buildQuickActions(context),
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
              _buildHeader(context),
              const SizedBox(height: 14),
              _buildWelcomeCard(context),
              const SizedBox(height: 16),
              _buildSubscriptionCard(context),
              const SizedBox(height: 16),
              _buildStatsRow(),
              const SizedBox(height: 16),
              _buildBagsakPresyoSection(context),
              const SizedBox(height: 22),
              _buildQuickActions(context),
              const SizedBox(height: 22),
              _buildRecentOrdersHeader(context),
              const SizedBox(height: 10),
              _buildRecentOrdersSection(context),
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
    final shopName = auth.shopName.isNotEmpty ? auth.shopName : 'My Farm Store';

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
                const Column(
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
                      'Seller Portal',
                      style: TextStyle(
                        fontSize: 11,
                        color: textGrey,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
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
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                          color: textDark,
                        ),
                      ),
                      Row(
                        children: [
                          Container(
                            width: 6,
                            height: 6,
                            decoration: const BoxDecoration(
                              color: secondaryGreen,
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 4),
                          const Text(
                            'Active Seller',
                            style: TextStyle(fontSize: 10, color: secondaryGreen, fontWeight: FontWeight.w600),
                          ),
                        ],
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
                  label: 'Subscription Plans',
                  onTap: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => const SellerSubscriptionScreen()),
                    );
                  },
                ),
                _sidebarItem(
                  icon: Icons.storefront_outlined,
                  label: 'My Store',
                  badge: _subService.isPro ? null : 'PRO',
                  badgeColor: const Color(0xFF8A6A12),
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
          dense: true,
          leading: Icon(
            icon,
            color: isActive ? primaryGreen : textGrey,
            size: 20,
          ),
          title: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 13,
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
                      fontSize: 10,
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
          Expanded(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Flexible(
                  child: Text(
                    'Seller Dashboard',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 19,
                      fontWeight: FontWeight.bold,
                      color: textDark,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Flexible(
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: chipGreen,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 6,
                          height: 6,
                          decoration: const BoxDecoration(
                            color: secondaryGreen,
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 5),
                        const Flexible(
                          child: Text(
                            'Seller Mode Active',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11,
                              color: secondaryGreen,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          _buildSwitchToBuyerButton(context, fontSize: 12),
          const SizedBox(width: 14),
          IconButton(
            tooltip: 'Notifications',
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const NotificationScreen()),
              );
            },
            icon: const Icon(Icons.notifications_none_rounded, color: primaryGreen, size: 24),
          ),
          const SizedBox(width: 4),
          IconButton(
            tooltip: 'Messages',
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const ConversationsScreen()),
              );
            },
            icon: const Icon(Icons.chat_outlined, color: primaryGreen, size: 22),
          ),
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
      _statCard(
        title: 'Shop Rating',
        value: '4.9 ★',
        valueColor: const Color(0xFFE65100),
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
      icon: const Icon(Icons.swap_horiz_rounded, size: 16),
      label: Text(
        'Buyer Mode',
        style: TextStyle(fontSize: fontSize, fontWeight: FontWeight.bold),
      ),
      style: OutlinedButton.styleFrom(
        foregroundColor: primaryGreen,
        side: const BorderSide(color: primaryGreen, width: 1.2),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        minimumSize: Size.zero,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
        ),
      ),
    );
  }

  // ============================================================
  // HEADER
  // ============================================================

  Widget _buildHeader(BuildContext context) {
    // Title block + mode switch flow onto one line while they fit and stack
    // automatically when they do not, so the header adapts to the content
    // rather than to a hardcoded device width.
    final titleBlock = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Seller Dashboard',
          style: TextStyle(
            fontSize: 20,
            fontWeight: FontWeight.bold,
            color: primaryGreen,
          ),
        ),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 7,
              height: 7,
              decoration: const BoxDecoration(
                color: secondaryGreen,
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 4),
            const Flexible(
              child: Text(
                'Seller Mode Active',
                style: TextStyle(
                  fontSize: 11,
                  color: secondaryGreen,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ],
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
        const SizedBox(width: 8),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            GestureDetector(
              onTap: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const NotificationScreen()),
                );
              },
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  const Icon(
                    Icons.notifications_none_rounded,
                    color: primaryGreen,
                    size: 27,
                  ),
                  Positioned(
                    right: 0,
                    top: 0,
                    child: Container(
                      width: 8,
                      height: 8,
                      decoration: const BoxDecoration(
                        color: Colors.redAccent,
                        shape: BoxShape.circle,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            GestureDetector(
              onTap: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const ConversationsScreen()),
                );
              },
              child: const Icon(
                Icons.chat_outlined,
                color: primaryGreen,
                size: 25,
              ),
            ),
          ],
        ),
      ],
    );
  }

  // ============================================================
  // WELCOME CARD
  // ============================================================

  Widget _buildWelcomeCard(BuildContext context) {
    final badge = _subService.getSellerBadge();
    final auth = context.watch<AuthProvider>();

    final shopName = auth.shopName.isNotEmpty ? auth.shopName : 'My Farm Store';
    final ownerName = auth.ownerName.isNotEmpty ? auth.ownerName : auth.displayName;
    final sellerType = auth.sellerTypeDisplay.isNotEmpty ? auth.sellerTypeDisplay : badge;
    final produceType = auth.produceType;
    final address = auth.sellerAddress;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [primaryGreen, secondaryGreen],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: primaryGreen.withValues(alpha: 0.25),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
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
                      'Welcome, $ownerName!',
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.bold,
                        fontSize: 16,
                      ),
                    ),
                    Text(
                      shopName,
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.9),
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          // Badges flow onto as many lines as they need; each badge also keeps
          // its own label inside the card when a single value is very long.
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              _welcomeBadge(Icons.verified_user_rounded, sellerType),
              if (produceType.isNotEmpty)
                _welcomeBadge(Icons.eco_rounded, produceType),
              if (address.isNotEmpty)
                _welcomeBadge(Icons.location_on_rounded, address),
            ],
          ),
        ],
      ),
    );
  }

  /// One badge of the welcome card. The label is [Flexible] so a long seller
  /// type, produce type or address wraps inside the badge instead of pushing
  /// the badge past the card edge.
  Widget _welcomeBadge(IconData icon, String label) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.2),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: Colors.white, size: 12),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              label,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 10.5,
                fontWeight: FontWeight.w600,
              ),
            ),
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
    final plan = _subService.effectivePlan;
    final productsText = 'Products: ${_subService.productsUsed} / ${_subService.productLimit}';

    final promotionsText = _subService.promotionLimit > 0
        ? '${_subService.promotionsUsed} / ${_subService.promotionLimit} this month'
        : 'Pro feature';
    final featuredText = _subService.featuredLimit > 0
        ? '${_subService.featuredProductsUsed} / ${_subService.featuredLimit} this month'
        : 'Pro feature';
    final aiText = _subService.aiScanLimit > 0
        ? '${_subService.aiScansUsed} / ${_subService.aiScanLimit} used'
        : 'Not included';

    final String priceText;
    if (_subService.isPending) {
      priceText = 'Awaiting admin approval';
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
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.035),
            blurRadius: 6,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          LabelValueRow(
            crossAxisAlignment: CrossAxisAlignment.center,
            label: const Text(
              'Your Seller Plan',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: textGrey,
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
                _subService.isPending ? 'PENDING APPROVAL' : plan.display,
                style: const TextStyle(
                  fontSize: 11,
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
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: primaryGreen,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          const Divider(height: 1, color: borderColor),
          const SizedBox(height: 10),
          ResponsiveWrapGrid(
            minItemWidth: 130,
            spacing: 12,
            runSpacing: 10,
            children: [
              _planUsage('AI Freshness:', aiText),
              _planUsage('Promotions:', promotionsText),
              _planUsage('Featured:', featuredText),
            ],
          ),
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            height: 38,
            child: OutlinedButton(
              onPressed: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (context) => const SellerSubscriptionScreen(),
                  ),
                );
              },
              style: OutlinedButton.styleFrom(
                foregroundColor: primaryGreen,
                side: const BorderSide(color: primaryGreen, width: 1.2),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              child: const Text(
                'Manage Subscription',
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 13,
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            height: 38,
            child: TextButton.icon(
              key: const Key('sellerToolsButton'),
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const SellerToolsScreen()),
              ),
              icon: const Icon(Icons.build_circle_outlined, size: 18, color: primaryGreen),
              label: const Text(
                'Seller Tools: analytics, sales, locations & reports',
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: primaryGreen, fontWeight: FontWeight.w600, fontSize: 12.5),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// One "Promotions: 0 available" style entry of the plan card.
  Widget _planUsage(String label, String value) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: const TextStyle(fontSize: 11, color: textGrey),
        ),
        const SizedBox(height: 2),
        Text(
          value,
          style: const TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: textDark,
          ),
        ),
      ],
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
      padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: borderColor),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.035),
            blurRadius: 6,
            offset: const Offset(0, 2),
          ),
        ],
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
                  style: const TextStyle(fontSize: 12, color: textGrey, fontWeight: FontWeight.w500),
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
                      fontSize: 18,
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

    if (activeBagsakProducts.isEmpty) {
      return Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: const Color(0xFFFFF8E1),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: const Color(0xFFFFCC80)),
        ),
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: const BoxDecoration(
                color: Color(0xFFFFE0B2),
                shape: BoxShape.circle,
              ),
              child: const Center(
                child: Text('🔥', style: TextStyle(fontSize: 20)),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: const [
                  Text(
                    'Bagsak Presyo — Surplus Alert',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.bold,
                      color: Color(0xFFE65100),
                    ),
                  ),
                  SizedBox(height: 2),
                  Text(
                    'Have overflowing harvest? Offer it at a discount to notify nearby buyers in the 4th District.',
                    style: TextStyle(fontSize: 11, color: Color(0xFF5D4037)),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFFFB74D), width: 1.5),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFFE65100).withValues(alpha: 0.08),
            blurRadius: 8,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Text('🔥', style: TextStyle(fontSize: 18)),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  'Active Bagsak Presyo (${activeBagsakProducts.length})',
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.bold,
                    color: Color(0xFFE65100),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: const Color(0xFFE65100),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Text(
                  'LIVE ALERTS',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 9,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ],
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
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 13,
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
                      '₱${origPrice.toStringAsFixed(0)}',
                      style: const TextStyle(
                        fontSize: 11,
                        color: Colors.grey,
                        decoration: TextDecoration.lineThrough,
                      ),
                    ),
                    Text(
                      '₱${bagsakPrice.toStringAsFixed(0)}/${p.unit ?? 'kg'}',
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.bold,
                        color: Color(0xFFE65100),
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
                            fontSize: 9,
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
                    style: const TextStyle(fontSize: 10, color: textGrey),
                  ),
                ],
              ],
            ),
          ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                icon: const Icon(
                  Icons.edit_outlined,
                  size: 18,
                  color: primaryGreen,
                ),
                tooltip: 'Edit Offer',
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
                          content: Text('Ended Bagsak Presyo for ${p.name}'),
                        ),
                      );
                    }
                  } catch (e) {
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showAppSnackBar(
                        SnackBar(content: Text('Failed to end offer: $e')),
                      );
                    }
                  }
                },
                style: TextButton.styleFrom(
                  foregroundColor: Colors.red[700],
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: const Text(
                  'End',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// Opens store location management. Refreshes the dashboard afterwards so a
  /// newly saved shop name / photo shows up straight away.
  Future<void> _goToMyStore(BuildContext context) async {
    // Free sellers still see the entry — the gate shows them what store
    // mapping does and routes them to the existing subscription screen.
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ProGate(
          proScreen: () => const SellerStoreScreen(),
          lockedScreen: ProFeatures.myStoreGuard,
        ),
      ),
    );
    if (mounted) setState(() {});
  }

  // ============================================================
  // QUICK ACTIONS
  // ============================================================

  Widget _buildQuickActions(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Quick Actions',
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.bold,
            color: textDark,
          ),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: _quickActionButton(
                icon: Icons.add_rounded,
                label: 'Add Product',
                filled: true,
                onTap: () => _handleAddProduct(context),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _quickActionButton(
                icon: Icons.description_outlined,
                label: 'View Orders',
                filled: false,
                onTap: () => _goToOrders(context),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _quickActionButton(
                icon: Icons.grid_view_rounded,
                label: 'Manage',
                filled: false,
                onTap: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (context) => const SellerProductScreen(),
                    ),
                  );
                },
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _quickActionButton(
                icon: Icons.storefront_outlined,
                label: 'My Store',
                filled: false,
                showProBadge: !_subService.isPro,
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
              child: ProBadge(fontSize: 7.5),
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
      padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 4),
      decoration: BoxDecoration(
        color: filled ? primaryGreen : Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: filled ? primaryGreen : borderColor),
      ),
      child: Column(
        children: [
          Icon(icon, color: filled ? Colors.white : primaryGreen, size: 22),
          const SizedBox(height: 6),
          Text(
            label,
            textAlign: TextAlign.center,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: filled ? Colors.white : textDark,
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
            'Recent Orders',
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.bold,
              color: textDark,
            ),
          ),
        ),
        const SizedBox(width: 8),
        GestureDetector(
          onTap: () => _goToOrders(context),
          child: const Text(
            'See All',
            style: TextStyle(
              fontSize: 13,
              color: primaryGreen,
              fontWeight: FontWeight.w600,
            ),
          ),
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
                'Buyer Reviews',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: textDark,
                ),
              ),
            ),
            const SizedBox(width: 8),
            if (_ratingSummary.hasReviews && _myShopSellerId != null)
              GestureDetector(
                onTap: () {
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
                child: const Text(
                  'See All',
                  style: TextStyle(
                    fontSize: 13,
                    color: primaryGreen,
                    fontWeight: FontWeight.w600,
                  ),
                ),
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
                Icon(Icons.rate_review_outlined, size: 30, color: primaryGreen),
                SizedBox(height: 8),
                Text(
                  'No buyer reviews yet',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: textDark,
                  ),
                ),
                SizedBox(height: 4),
                Text(
                  'Reviews appear here once buyers rate their completed orders.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 11.5, color: textGrey, height: 1.4),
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
            Icon(Icons.inbox_outlined, size: 36, color: Colors.grey.shade400),
            const SizedBox(height: 8),
            const Text(
              'No orders received yet',
              style: TextStyle(
                fontWeight: FontWeight.w600,
                fontSize: 13,
                color: textDark,
              ),
            ),
            const SizedBox(height: 4),
            const Text(
              'Customer orders placed for your farm produce will appear here.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 11, color: textGrey),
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
        String prodName = 'Farm Produce';
        int qty = 1;
        if (items != null && items.isNotEmpty) {
          final firstItem = items.first;
          prodName = firstItem['product_name'] ?? firstItem['name'] ?? 'Farm Produce';
          if (items.length > 1) {
            prodName = '$prodName (+${items.length - 1} more)';
          }
          qty = int.tryParse(firstItem['quantity']?.toString() ?? '1') ?? 1;
        }

        final buyerObj = orderMap['buyer'];
        final buyerName = orderMap['buyer_name'] ?? (buyerObj is Map ? buyerObj['name'] : 'Customer');
        final total = double.tryParse(orderMap['total_amount']?.toString() ?? '0') ?? 0.0;
        final status = orderMap['status']?.toString().toUpperCase() ?? 'PENDING';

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
              name: prodName,
              details: '$buyerName • Qty: $qty • $orderNum',
              price: '₱${total.toStringAsFixed(2)}',
              status: status,
              statusColor: statusColor,
              statusTextColor: statusTextColor,
            ),
          ),
        );
      }).toList(),
    );
  }

  void _openOrderDetail(BuildContext context, Map<String, dynamic> orderMap) {
    final orderNum = orderMap['order_number']?.toString() ?? '#${orderMap['id']}';
    final date = DateTime.tryParse(orderMap['created_at']?.toString() ?? '') ?? DateTime.now();
    final statusStr = orderMap['status']?.toString().toUpperCase() ?? 'PENDING';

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

    final buyerObj = orderMap['buyer'];
    final buyerName = orderMap['buyer_name'] ?? (buyerObj is Map ? buyerObj['name'] : 'Customer');
    final shippingAddress = orderMap['shipping_address'] is Map
        ? '${orderMap['shipping_address']['street_address'] ?? ''}, ${orderMap['shipping_address']['city'] ?? ''}'
        : 'Customer Address';

    final itemsList = (orderMap['items'] as List?) ?? [];
    final List<detail.OrderItem> detailItems = itemsList.map((item) {
      return detail.OrderItem(
        name: item['product_name'] ?? item['name'] ?? 'Farm Produce',
        sellerName: authProvider.shopName.isNotEmpty ? authProvider.shopName : 'My Farm Store',
        location: authProvider.sellerAddress,
        pricePerUnit: double.tryParse(item['price']?.toString() ?? '0') ?? 0.0,
        unit: item['unit'] ?? 'kg',
        qty: int.tryParse(item['quantity']?.toString() ?? '1') ?? 1,
        // `image_url` is what OrderItemSerializer emits; the other two are only
        // ever present on legacy payloads.
        imageUrl:
            (item['image_url'] ?? item['product_image'] ?? item['image'])
                    ?.toString() ??
                '',
      );
    }).toList();

    if (detailItems.isEmpty) {
      detailItems.add(detail.OrderItem(
        name: 'Farm Produce',
        sellerName: authProvider.shopName,
        location: authProvider.sellerAddress,
        pricePerUnit: double.tryParse(orderMap['total_amount']?.toString() ?? '0') ?? 0.0,
        unit: 'kg',
        qty: 1,
        imageUrl: '',
      ));
    }

    final detailOrder = detail.SellerOrder(
      orderId: orderNum,
      date: date,
      status: status,
      buyerName: buyerName?.toString() ?? 'Customer',
      buyerAddress: shippingAddress,
      deliveryLocation: GeoPoint.tryParse(
        orderMap['delivery_latitude'],
        orderMap['delivery_longitude'],
      ),
      deliveryAddress: orderMap['delivery_address']?.toString() ?? shippingAddress,
      deliveryInstructions:
          (orderMap['delivery_instructions'] ?? orderMap['delivery_notes'])
                  ?.toString() ??
              '',
      sellerLocation: authProvider.sellerLocation,
      sellerAddress: authProvider.sellerAddress,
      distanceKm: GeoPoint.parseCoordinate(orderMap['estimated_distance_km']),
      items: detailItems,
      deliveryFee: double.tryParse(orderMap['shipping_fee']?.toString() ?? '50') ?? 50.0,
      paymentMethod: orderMap['payment_method']?.toString() ?? 'Cash on Delivery',
    );

    final orderId = orderMap['id'];
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => detail.SellerOrderDetailScreen(
          order: detailOrder,
          onAccept: () async {
            if (orderId != null) {
              await apiService.patch('/api/orders/seller/$orderId/status/', body: {'status': 'TO_SHIP'});
              _fetchSellerOrders();
            }
          },
          onShipOut: () async {
            if (orderId != null) {
              await apiService.patch('/api/orders/seller/$orderId/status/', body: {'status': 'COMPLETED'});
              _fetchSellerOrders();
            }
          },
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
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.035),
            blurRadius: 5,
            offset: const Offset(0, 2),
          ),
        ],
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
                    fontSize: 14,
                    color: textDark,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  details,
                  style: const TextStyle(fontSize: 12, color: Colors.black54),
                ),
                const SizedBox(height: 6),
                Text(
                  price,
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 14,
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
                fontSize: 10,
                fontWeight: FontWeight.w600,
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

  Widget _buildBottomNavBar(BuildContext context) {
    return BottomNavigationBar(
      type: BottomNavigationBarType.fixed,
      backgroundColor: Colors.white,
      selectedItemColor: primaryGreen,
      unselectedItemColor: Colors.black45,
      selectedFontSize: 11,
      unselectedFontSize: 11,
      showUnselectedLabels: true,
      currentIndex: 0,
      onTap: (index) {
        if (index == 0) {
          _fetchSellerOrders();
          _productRepo.fetchProducts();
          return;
        }
        if (index == 1) {
          Navigator.push(
            context,
            MaterialPageRoute(
              builder: (context) => const SellerProductScreen(),
            ),
          );
          return;
        }
        if (index == 2) {
          _handleAddProduct(context);
          return;
        }
        if (index == 3) {
          _goToOrders(context);
          return;
        }
        if (index == 4) {
          Navigator.push(
            context,
            MaterialPageRoute(
              builder: (context) => const SellerProfileScreen(),
            ),
          );
          return;
        }
      },
      items: const [
        BottomNavigationBarItem(
          icon: Icon(Icons.dashboard_outlined),
          activeIcon: Icon(Icons.dashboard_rounded),
          label: 'Dashboard',
        ),
        BottomNavigationBarItem(
          icon: Icon(Icons.inventory_2_outlined),
          activeIcon: Icon(Icons.inventory_2_rounded),
          label: 'Products',
        ),
        BottomNavigationBarItem(
          icon: Icon(Icons.add_circle_outline_rounded),
          activeIcon: Icon(Icons.add_circle_rounded),
          label: 'Add',
        ),
        BottomNavigationBarItem(
          icon: Icon(Icons.description_outlined),
          activeIcon: Icon(Icons.description_rounded),
          label: 'Orders',
        ),
        BottomNavigationBarItem(
          icon: Icon(Icons.person_outline),
          activeIcon: Icon(Icons.person_rounded),
          label: 'Profile',
        ),
      ],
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
