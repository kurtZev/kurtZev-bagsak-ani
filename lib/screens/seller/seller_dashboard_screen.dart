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
import 'seller_profile_screen.dart';
import 'seller_subscription_screen.dart';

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

  @override
  void initState() {
    super.initState();
    _subService.addListener(_onStateChanged);
    _productRepo.addListener(_onStateChanged);
    _productRepo.fetchProducts();
    _fetchSellerOrders();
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

  void _handleAddProduct(BuildContext context) async {
    final currentCount = _productRepo.count;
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
              color: primaryGreen,
            ),
          ),
          content: Text(
            "You've reached the ${plan.maximumProducts}-product limit of the ${plan.name} plan.",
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
    return Scaffold(
      backgroundColor: const Color(0xFFF5F5F5),

      // ==============================================================
      // MOBILE-SIZED FRAME (matches seller_registration_screen.dart)
      // ==============================================================
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 390),
            child: Scaffold(
              backgroundColor: lightGreenBg,

              // ========================================================
              // BODY
              // ========================================================
              body: ListView(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
                children: [
                  _buildHeader(context),
                  const SizedBox(height: 14),
                  _buildSwitchToBuyerBanner(context),
                  const SizedBox(height: 14),
                  _buildWelcomeCard(context),
                  const SizedBox(height: 16),
                  _buildSubscriptionCard(context),
                  const SizedBox(height: 16),
                  _buildStatsRow(),
                  const SizedBox(height: 22),
                  _buildQuickActions(context),
                  const SizedBox(height: 22),
                  _buildRecentOrdersHeader(context),
                  const SizedBox(height: 10),
                  _buildRecentOrdersSection(context),
                ],
              ),

              // ========================================================
              // BOTTOM NAVIGATION
              // ========================================================
              bottomNavigationBar: _buildBottomNavBar(context),
            ),
          ),
        ),
      ),
    );
  }

  // ============================================================
  // HEADER
  // ============================================================

  Widget _buildHeader(BuildContext context) {
    final auth = context.watch<AuthProvider>();
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Column(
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
                const Text(
                  'Seller Mode Active',
                  style: TextStyle(
                    fontSize: 11,
                    color: secondaryGreen,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ],
        ),
        Row(
          children: [
            OutlinedButton.icon(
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
              label: const Text(
                'Buyer Mode',
                style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold),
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
            ),
            const SizedBox(width: 8),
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
          ],
        ),
      ],
    );
  }

  // ============================================================
  // SWITCH TO BUYER BANNER
  // ============================================================

  Widget _buildSwitchToBuyerBanner(BuildContext context) {
    final auth = context.read<AuthProvider>();
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: primaryGreen.withValues(alpha: 0.2)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.03),
            blurRadius: 6,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: const BoxDecoration(
              color: chipGreen,
              shape: BoxShape.circle,
            ),
            child: const Icon(
              Icons.shopping_bag_outlined,
              color: primaryGreen,
              size: 20,
            ),
          ),
          const SizedBox(width: 12),
          const Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Switch to Buyer Mode',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.bold,
                    color: textDark,
                  ),
                ),
                Text(
                  'Shop, browse produce, & manage cart',
                  style: TextStyle(
                    fontSize: 11,
                    color: textGrey,
                  ),
                ),
              ],
            ),
          ),
          ElevatedButton.icon(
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
            label: const Text(
              'Switch',
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
            ),
            style: ElevatedButton.styleFrom(
              backgroundColor: primaryGreen,
              foregroundColor: Colors.white,
              elevation: 0,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              minimumSize: Size.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
              ),
            ),
          ),
        ],
      ),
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
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.2),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.verified_user_rounded, color: Colors.white, size: 12),
                    const SizedBox(width: 4),
                    Text(
                      sellerType,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 10.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
              if (produceType.isNotEmpty)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.2),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.eco_rounded, color: Colors.white, size: 12),
                      const SizedBox(width: 4),
                      Text(
                        produceType,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 10.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              if (address.isNotEmpty)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.2),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.location_on_rounded, color: Colors.white, size: 12),
                      const SizedBox(width: 4),
                      Text(
                        address,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 10.5,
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
    final plan = _subService.currentPlan;
    final productCount = _productRepo.count;

    String productsText;
    if (plan.isUnlimitedProducts) {
      productsText = 'Unlimited Products';
    } else {
      productsText = '$productCount / ${plan.maximumProducts} Products';
    }

    String promotionsText;
    if (plan.productPromotionLimit > 0) {
      promotionsText =
          '${_subService.promotionsUsed} / ${plan.productPromotionLimit} this month';
    } else {
      promotionsText = '0 available';
    }

    String featuredText;
    if (plan.featuredProducts > 0) {
      featuredText =
          '${_subService.featuredProductsUsed} / ${plan.featuredProducts} this month';
    } else {
      featuredText = '0 available';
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
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text(
                'Your Seller Plan',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: textGrey,
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: 3,
                ),
                decoration: BoxDecoration(
                  color: chipGreen,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  plan.display,
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                    color: primaryGreen,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Text(
                plan.formattedPrice,
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                  color: textDark,
                ),
              ),
              const Spacer(),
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
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Promotions:',
                      style: TextStyle(fontSize: 11, color: textGrey),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      promotionsText,
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: textDark,
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Featured:',
                      style: TextStyle(fontSize: 11, color: textGrey),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      featuredText,
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: textDark,
                      ),
                    ),
                  ],
                ),
              ),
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
        ],
      ),
    );
  }

  // ============================================================
  // STATISTICS
  // ============================================================

  Widget _buildStatsRow() {
    final productCount = _productRepo.count;

    return Row(
      children: [
        Expanded(
          child: _statCard(
            title: 'Total Sales',
            value: '₱${_totalSales.toStringAsFixed(2)}',
            valueColor: textDark,
          ),
        ),
        const SizedBox(width: 9),
        Expanded(
          child: _statCard(
            title: 'Active Orders',
            value: '$_activeOrdersCount',
            valueColor: primaryGreen,
          ),
        ),
        const SizedBox(width: 9),
        Expanded(
          child: _statCard(
            title: 'Products',
            value: '$productCount',
            valueColor: textDark,
          ),
        ),
      ],
    );
  }

  Widget _statCard({
    required String title,
    required String value,
    required Color valueColor,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 7),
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
      child: Column(
        children: [
          Text(
            title,
            textAlign: TextAlign.center,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 11, color: Colors.black54),
          ),
          const SizedBox(height: 6),
          Text(
            value,
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.bold,
              color: valueColor,
            ),
          ),
        ],
      ),
    );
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
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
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
        const Text(
          'Recent Orders',
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.bold,
            color: textDark,
          ),
        ),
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
        imageUrl: item['product_image'] ?? item['image'] ?? '',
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
