import 'package:flutter/material.dart';
import '../../services/subscription_service.dart';
import '../../widgets/subscription_widgets.dart';
import '../chekout/payment_method_screen.dart';
import 'package:bagsak_ani/widgets/app_snackbar.dart';

/// ============================================================================
/// SUBSCRIPTION SCREEN
/// ============================================================================
class SubscriptionScreen extends StatefulWidget {
  const SubscriptionScreen({super.key});

  @override
  State<SubscriptionScreen> createState() => _SubscriptionScreenState();
}

class _SubscriptionScreenState extends State<SubscriptionScreen> {
  // ============================================================
  // BAGSAKANI COLOR PALETTE
  // ============================================================
  static const Color primaryGreen = Color(0xFF174D20);
  static const Color lightGreen = Color(0xFFF1F8F2);
  static const Color accentGreen = Color(0xFF4CAF50);
  static const Color borderGreen = Color(0xFFDDE8DE);
  static const Color textDark = Color(0xFF27312A);
  static const Color textGrey = Color(0xFF69726B);
  static const Color cardBorder = Color(0xFFE2E8F0);

  final SubscriptionService _service = subscriptionService;

  bool _isRefreshing = false;

  @override
  void initState() {
    super.initState();
    _service.addListener(_onServiceChanged);
    // Always show the server's view of the plan, e.g. a request approved or
    // rejected since the app last asked.
    _refreshStatus();
  }

  Future<void> _refreshStatus() async {
    if (_isRefreshing) return;
    if (mounted) setState(() => _isRefreshing = true);
    await _service.refreshSubscription();
    if (mounted) setState(() => _isRefreshing = false);
  }

  @override
  void dispose() {
    _service.removeListener(_onServiceChanged);
    super.dispose();
  }

  void _onServiceChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  Future<void> _handlePlanSelection(SubscriptionPlan plan) async {
    final currentPlan = _service.currentPlan;
    if (currentPlan.id == plan.id && _service.isSubscriptionActive()) {
      return;
    }
    if (_service.pendingPlan?.id == plan.id) {
      return;
    }

    if (plan.id == SubscriptionPlan.free.id) {
      final bool? confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          backgroundColor: Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          title: const Text(
            'Switch to Free Plan?',
            style: TextStyle(
              color: primaryGreen,
              fontWeight: FontWeight.bold,
              fontSize: 18,
            ),
          ),
          content: const Text(
            'Your store will switch to the Free plan with a 10-active-product limit. Nothing is deleted; extra listings are hidden until you upgrade.',
            style: TextStyle(color: textDark, fontSize: 14),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text(
                'Cancel',
                style: TextStyle(color: textGrey, fontWeight: FontWeight.w600),
              ),
            ),
            ElevatedButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              style: ElevatedButton.styleFrom(
                backgroundColor: primaryGreen,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
              ),
              child: const Text(
                'Continue',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
          ],
        ),
      );

      if (confirmed == true && mounted) {
        String message = 'Switched to Free plan!';
        try {
          await _service.subscribeToPlan(SubscriptionPlan.free);
        } catch (e) {
          message = 'Could not switch plans. ${e.toString()}';
        }
        if (mounted) {
          ScaffoldMessenger.of(context).showAppSnackBar(
            SnackBar(
              content: Text(message),
              backgroundColor: primaryGreen,
              behavior: SnackBarBehavior.floating,
            ),
          );
        }
      }
      return;
    }

    // Pro or Premium -> Navigate to existing PaymentMethodScreen
    await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (context) => PaymentMethodScreen(
          selectedPlan: plan.name,
          price: plan.price,
        ),
      ),
    );

    // The request is pending now; show exactly what the server reports.
    await _refreshStatus();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.white,
      body: SafeArea(
        child: Column(
          children: [
            // ======================================================
            // APP BAR (matching BagSakAni design)
            // ======================================================
            Container(
              height: 58,
              width: double.infinity,
              decoration: const BoxDecoration(
                color: Colors.white,
                border: Border(
                  bottom: BorderSide(color: Color(0xFFE8ECE9), width: 1),
                ),
              ),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1350),
                  child: Row(
                    children: [
                      const SizedBox(width: 16),
                      GestureDetector(
                        onTap: () => Navigator.of(context).pop(),
                        behavior: HitTestBehavior.opaque,
                        child: const SizedBox(
                          width: 40,
                          height: 45,
                          child: Center(
                            child: Icon(
                              Icons.chevron_left_rounded,
                              size: 30,
                              color: primaryGreen,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 5),
                      Flexible(
                        child: const Text(
                          'Subscription Plans',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                            color: primaryGreen,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),

            // ======================================================
            // CONTENT
            // ======================================================
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final width = constraints.maxWidth;
                  final isDesktop = width >= 1024;
                  final isTablet = width >= 650 && width < 1024;

                  return SingleChildScrollView(
                    physics: const BouncingScrollPhysics(),
                    padding: EdgeInsets.symmetric(
                      horizontal: isDesktop ? 32 : (isTablet ? 24 : 16),
                      vertical: isDesktop ? 32 : 20,
                    ),
                    child: Center(
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          maxWidth: isDesktop ? 1350 : (isTablet ? 960 : 540),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            Text(
                              'Choose Your Seller Plan',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: isDesktop ? 28 : 22,
                                fontWeight: FontWeight.bold,
                                color: primaryGreen,
                              ),
                            ),
                            const SizedBox(height: 8),
                            const Text(
                              'Choose the plan that works best for your shop. Upgrade or change anytime.',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 14,
                                color: textGrey,
                                height: 1.4,
                              ),
                            ),
                            const SizedBox(height: 20),

                            // Server-reported state: pending, active,
                            // rejected, expired or cancelled.
                            if (_service.status != SubscriptionService.statusFree) ...[
                              _buildStatusBanner(),
                              const SizedBox(height: 20),
                            ],

                            // Current plan, expiry and server-counted usage.
                            _buildCurrentPlanPanel(),
                            const SizedBox(height: 20),

                            // What Pro unlocks, split by the two modes the
                            // app supports.
                            _buildProBenefitsPanel(isWide: isDesktop || isTablet),

                            const SizedBox(height: 28),

                            // Plan Cards (Responsive)
                            if (isDesktop)
                              IntrinsicHeight(
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.stretch,
                                  children: [
                                    Expanded(child: _buildFreePlanCard(isRowLayout: true)),
                                    const SizedBox(width: 20),
                                    Expanded(child: _buildProPlanCard(isRowLayout: true)),
                                    const SizedBox(width: 20),
                                    Expanded(child: _buildPremiumPlanCard(isRowLayout: true)),
                                  ],
                                ),
                              )
                            else if (isTablet)
                              width >= 860
                                  ? IntrinsicHeight(
                                      child: Row(
                                        crossAxisAlignment: CrossAxisAlignment.stretch,
                                        children: [
                                          Expanded(child: _buildFreePlanCard(isRowLayout: true)),
                                          const SizedBox(width: 14),
                                          Expanded(child: _buildProPlanCard(isRowLayout: true)),
                                          const SizedBox(width: 14),
                                          Expanded(child: _buildPremiumPlanCard(isRowLayout: true)),
                                        ],
                                      ),
                                    )
                                  : Column(
                                      children: [
                                        IntrinsicHeight(
                                          child: Row(
                                            crossAxisAlignment: CrossAxisAlignment.stretch,
                                            children: [
                                              Expanded(child: _buildProPlanCard(isRowLayout: true)),
                                              const SizedBox(width: 16),
                                              Expanded(child: _buildPremiumPlanCard(isRowLayout: true)),
                                            ],
                                          ),
                                        ),
                                        const SizedBox(height: 20),
                                        _buildFreePlanCard(isRowLayout: false),
                                      ],
                                    )
                            else
                              Column(
                                children: [
                                  _buildFreePlanCard(isRowLayout: false),
                                  const SizedBox(height: 20),
                                  _buildProPlanCard(isRowLayout: false),
                                  const SizedBox(height: 20),
                                  _buildPremiumPlanCard(isRowLayout: false),
                                ],
                              ),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ============================================================
  // WHAT PRO UNLOCKS (BUYER + SELLER)
  // ============================================================

  /// Explains the Pro map features before the pricing cards, so a buyer and a
  /// seller each see what the plan does for them. Pricing and the payment flow
  /// below are untouched.
  Widget _buildProBenefitsPanel({required bool isWide}) {
    // Store discovery is free for every buyer; only putting a store on the
    // map is a Pro (seller) feature.
    final buyerColumn = _buildBenefitGroup(
      title: 'For Buyers (Free)',
      benefits: const [
        ('📍', 'Nearby Stores', 'Find stores and farms near you.'),
        ('🗺️', 'Interactive Store Map', 'Explore nearby sellers visually.'),
        ('📏', 'Store Distance', 'See how far sellers are from you.'),
        ('🔎', 'Local Discovery', 'Discover nearby agricultural sellers.'),
      ],
    );

    final sellerColumn = _buildBenefitGroup(
      title: 'Seller Pro',
      benefits: const [
        ('🏪', 'Add Your Store', 'Register your physical store or farm.'),
        ('📍', 'Store Map Location', 'Place your business on the map.'),
        ('🗺️', 'Store Discovery', 'Let nearby buyers discover you.'),
        ('✏️', 'Location Management', 'Update your store location anytime.'),
      ],
    );

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: lightGreen,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: borderGreen),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Unlock BagSakAni Pro',
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.bold,
              color: primaryGreen,
            ),
          ),
          const SizedBox(height: 4),
          const Text(
            'Connect with the marketplace around you.',
            style: TextStyle(fontSize: 13.5, color: textGrey),
          ),
          const SizedBox(height: 14),
          if (isWide)
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: buyerColumn),
                  const SizedBox(width: 20),
                  Expanded(child: sellerColumn),
                ],
              ),
            )
          else
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                buyerColumn,
                const SizedBox(height: 16),
                sellerColumn,
              ],
            ),
        ],
      ),
    );
  }

  Widget _buildBenefitGroup({
    required String title,
    required List<(String, String, String)> benefits,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: const TextStyle(
            fontSize: 13.5,
            fontWeight: FontWeight.w700,
            color: textDark,
          ),
        ),
        const SizedBox(height: 8),
        for (final (emoji, name, description) in benefits)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(emoji, style: const TextStyle(fontSize: 14)),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        name,
                        style: const TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                          color: textDark,
                        ),
                      ),
                      Text(
                        description,
                        style: const TextStyle(
                          fontSize: 12.5,
                          color: textGrey,
                          height: 1.3,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  // ============================================================
  // SUBSCRIPTION STATUS (from the backend)
  // ============================================================

  static const List<String> _months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];

  static String _formatDate(DateTime date) {
    final local = date.toLocal();
    return '${_months[local.month - 1]} ${local.day}, ${local.year}';
  }

  Widget _buildStatusBanner() {
    final planName = _service.statusPlan.name;
    final pendingPlan = _service.pendingPlan;

    late final IconData icon;
    late final Color accent;
    late final Color background;
    late final String title;
    final lines = <String>[];

    switch (_service.status) {
      case SubscriptionService.statusTrial:
        icon = Icons.celebration_outlined;
        accent = primaryGreen;
        background = lightGreen;
        title = 'Free Trial Active';
        final ends = _service.trialEndsAt;
        if (ends != null) lines.add('Your 14-day trial ends on ${_formatDate(ends)}.');
        lines.add('Up to 10 active products and 1 AI freshness scan during the trial.');
        break;
      case SubscriptionService.statusPending:
        icon = Icons.hourglass_top_rounded;
        accent = const Color(0xFFB45309);
        background = const Color(0xFFFFF7ED);
        title = 'Pending Approval';
        final submitted = _service.submittedAt;
        lines.add('Your subscription is awaiting admin approval.');
        lines.add(
          'Requested: $planName'
          '${submitted != null ? ' on ${_formatDate(submitted)}' : ''}. '
          'You stay on your current plan until it is approved.',
        );
        break;
      case SubscriptionService.statusActive:
        icon = Icons.verified_rounded;
        accent = primaryGreen;
        background = lightGreen;
        title = '$planName Active';
        final expires = _service.expiresAt;
        if (expires != null) lines.add('Active until ${_formatDate(expires)}.');
        for (final benefit in _activeBenefits(_service.currentPlan)) {
          lines.add('✓ $benefit');
        }
        if (pendingPlan != null) {
          lines.add('Your ${pendingPlan.name} request is waiting for admin approval.');
        }
        break;
      case SubscriptionService.statusRejected:
        icon = Icons.cancel_outlined;
        accent = const Color(0xFFB91C1C);
        background = const Color(0xFFFEF2F2);
        title = 'Subscription Rejected';
        lines.add('Your $planName subscription request was not approved.');
        final reason = _service.rejectionReason;
        if (reason != null) lines.add('Reason: $reason');
        lines.add('You can submit a new request below.');
        break;
      case SubscriptionService.statusExpired:
        icon = Icons.event_busy_rounded;
        accent = textGrey;
        background = const Color(0xFFF4F5F4);
        title = _service.statusPlan.id == SubscriptionPlan.trial.id ? 'Free Trial Ended' : 'Subscription Expired';
        lines.add(_service.statusPlan.id == SubscriptionPlan.trial.id
            ? 'Your 14-day trial has ended. Your store is on the Free plan; your products and data are kept.'
            : 'Your $planName plan has expired. Your products and data are kept — subscribe again to restore its benefits.');
        break;
      default:
        icon = Icons.info_outline_rounded;
        accent = textGrey;
        background = const Color(0xFFF4F5F4);
        title = 'Subscription Cancelled';
        lines.add('Your store is on the Free plan.');
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(16, 14, 8, 14),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: accent.withValues(alpha: 0.35)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: accent, size: 24),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.bold,
                    color: accent,
                  ),
                ),
                const SizedBox(height: 4),
                for (final line in lines)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      line,
                      style: const TextStyle(fontSize: 13.5, color: textDark, height: 1.35),
                    ),
                  ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Refresh status',
            onPressed: _isRefreshing ? null : _refreshStatus,
            icon: _isRefreshing
                ? SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2, color: accent),
                  )
                : Icon(Icons.refresh_rounded, color: accent, size: 20),
          ),
        ],
      ),
    );
  }

  /// What an approved plan unlocks, listed in the "Active" banner.
  static List<String> _activeBenefits(SubscriptionPlan plan) {
    if (!plan.isPaid) return const [];
    final isPremium = plan.id == SubscriptionPlan.premium.id;
    return [
      if (isPremium) 'Everything in Pro' else 'Add your store to the Nearby Stores map',
      'Up to ${plan.maximumProducts} active products',
      isPremium ? 'AI freshness: 100 photos this term' : 'AI freshness: 3 scans per month',
      'Promote & feature products, advanced analytics, scheduled sales',
      if (isPremium) 'Up to 10 store locations and downloadable sales reports',
    ];
  }

  // ============================================================
  // CURRENT PLAN & USAGE (server counts)
  // ============================================================

  Widget _buildCurrentPlanPanel() {
    final plan = _service.effectivePlan;
    final isPaid = _service.isPro;
    final expires = isPaid ? _service.expiresAt : (_service.isTrialActive ? _service.trialEndsAt : null);
    final statusLabel = switch (_service.status) {
      SubscriptionService.statusActive => 'ACTIVE',
      SubscriptionService.statusTrial => 'TRIAL',
      SubscriptionService.statusPending => 'PENDING APPROVAL',
      SubscriptionService.statusExpired => 'EXPIRED',
      SubscriptionService.statusCancelled => 'CANCELLED',
      SubscriptionService.statusRejected => 'REJECTED',
      _ => 'FREE',
    };

    const lockedRows = <(String, String, String)>[
      (PlanFeature.promote, 'Promote products', 'Pro'),
      (PlanFeature.featured, 'Featured products', 'Pro'),
      (PlanFeature.advancedAnalytics, 'Advanced store analytics', 'Pro'),
      (PlanFeature.scheduledSale, 'Scheduled Bagsak Presyo sale', 'Pro'),
      (PlanFeature.storeCustomization, 'Store banner, hours & delivery', 'Pro'),
      (PlanFeature.multipleLocations, 'Multiple store locations', 'Premium'),
      (PlanFeature.salesReport, 'Downloadable sales report', 'Premium'),
    ];

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: borderGreen),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Current plan', style: TextStyle(fontSize: 13, color: textGrey)),
          const SizedBox(height: 2),
          Row(
            children: [
              Flexible(
                child: Text(
                  plan.name.toUpperCase(),
                  style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: primaryGreen),
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(color: lightGreen, borderRadius: BorderRadius.circular(20)),
                child: Text(
                  statusLabel,
                  style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: primaryGreen),
                ),
              ),
            ],
          ),
          if (expires != null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text('Expires ${_formatDate(expires)}',
                  style: const TextStyle(fontSize: 13.5, color: textDark)),
            ),
          const SizedBox(height: 12),
          UsageMeter(label: 'Products', used: _service.productsUsed, limit: _service.productLimit),
          if (_service.productsOverLimit > 0)
            Text(
              '${_service.productsOverLimit} product(s) are hidden from buyers because they exceed your plan. '
              'They are kept and come back when you upgrade.',
              style: const TextStyle(fontSize: 12.5, color: Color(0xFFB91C1C)),
            ),
          UsageMeter(
            label: plan.id == SubscriptionPlan.premium.id ? 'AI Freshness Photos' : 'AI Freshness scans',
            used: _service.aiScansUsed,
            limit: _service.aiScanLimit,
          ),
          if (_service.locationLimit > 0)
            UsageMeter(label: 'Locations', used: _service.locationsUsed, limit: _service.locationLimit),
          if (_service.promotionLimit > 0) ...[
            UsageMeter(label: 'Promotions this month', used: _service.promotionsUsed, limit: _service.promotionLimit),
            UsageMeter(label: 'Featured this month', used: _service.featuredProductsUsed, limit: _service.featuredLimit),
          ],
          const SizedBox(height: 10),
          for (final (feature, name, required) in lockedRows)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(
                children: [
                  Icon(
                    _service.hasFeature(feature) ? Icons.check_circle_rounded : Icons.lock_outline,
                    size: 16,
                    color: _service.hasFeature(feature) ? accentGreen : Colors.black38,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(name,
                        style: TextStyle(
                            fontSize: 13.5,
                            color: _service.hasFeature(feature) ? textDark : textGrey)),
                  ),
                  if (!_service.hasFeature(feature)) ...[
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text('Upgrade to $required',
                          textAlign: TextAlign.end,
                          style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: Color(0xFF8A6A12))),
                    ),
                  ],
                ],
              ),
            ),
        ],
      ),
    );
  }

  /// Button for a paid plan card, reflecting the backend state of that plan.
  Widget _buildPaidPlanButton(SubscriptionPlan plan) {
    final isActive = _service.currentPlan.id == plan.id;
    if (isActive) {
      return _buildPlanButton(
        label: '${plan.name} Active',
        isCurrent: true,
        isPrimary: true,
        onPressed: null,
      );
    }
    if (_service.pendingPlan?.id == plan.id) {
      return _buildPendingButton();
    }
    return _buildPlanButton(
      label: 'Subscribe to ${plan.name}',
      isCurrent: false,
      isPrimary: true,
      onPressed: () => _handlePlanSelection(plan),
    );
  }

  Widget _buildPendingButton() {
    return Container(
      width: double.infinity,
      height: 46,
      decoration: BoxDecoration(
        color: const Color(0xFFFFF7ED),
        borderRadius: BorderRadius.circular(13),
        border: Border.all(color: const Color(0xFFFED7AA), width: 1.2),
      ),
      child: const Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.hourglass_top_rounded, size: 16, color: Color(0xFFB45309)),
          SizedBox(width: 6),
          Flexible(
            child: Text(
              'Pending Approval',
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: Color(0xFFB45309),
                fontWeight: FontWeight.bold,
                fontSize: 14,
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ============================================================
  // 1. FREE PLAN CARD
  // ============================================================
  Widget _buildFreePlanCard({bool isRowLayout = false}) {
    final isCurrent = _service.currentPlan.id == SubscriptionPlan.free.id;

    return _CardContainer(
      isHighlighted: false,
      isCurrent: isCurrent,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Free',
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.bold,
              color: primaryGreen,
            ),
          ),
          const SizedBox(height: 6),
          const Text(
            'Basic selling features for beginner sellers.',
            style: TextStyle(fontSize: 13, color: textGrey),
          ),
          const SizedBox(height: 14),
          const Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Flexible(
                child: Text(
                  '₱0',
                  style: TextStyle(
                    fontSize: 28,
                    fontWeight: FontWeight.bold,
                    color: textDark,
                  ),
                ),
              ),
              Flexible(
                child: Text(
                  ' forever',
                  style: TextStyle(
                    fontSize: 14,
                    color: textGrey,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          const Divider(height: 1, color: cardBorder),
          const SizedBox(height: 16),

          _buildFeatureRow('New sellers start with a 14-day Free Trial', isIncluded: true),
          _buildFeatureRow('Browse, search, order & chat', isIncluded: true),
          _buildFeatureRow('Maximum active products: 10', isIncluded: true),
          _buildFeatureRow('AI freshness: 1 scan during the trial', isIncluded: true),
          _buildFeatureRow('Basic sales summary & reminders', isIncluded: true),
          _buildFeatureRow('Bulk pricing, pre-orders, new harvest alerts', isIncluded: true),
          _buildFeatureRow('Promote / Feature products', isIncluded: false),
          _buildFeatureRow('Add your store to the map', isIncluded: false),

          if (isRowLayout) const Spacer() else const SizedBox(height: 22),

          _buildPlanButton(
            label: isCurrent ? 'Current Plan' : 'Select Free',
            isCurrent: isCurrent,
            isPrimary: false,
            onPressed: isCurrent ? null : () => _handlePlanSelection(SubscriptionPlan.free),
          ),
        ],
      ),
    );
  }

  // ============================================================
  // 2. PRO PLAN CARD (RECOMMENDED)
  // ============================================================
  Widget _buildProPlanCard({bool isRowLayout = false}) {
    final isCurrent = _service.currentPlan.id == SubscriptionPlan.pro.id;

    return _CardContainer(
      isHighlighted: true,
      isCurrent: isCurrent,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Flexible(
                child: const Text(
                  'Pro',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                    color: primaryGreen,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: lightGreen,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: borderGreen),
                ),
                child: const Text(
                  'MOST POPULAR',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: primaryGreen,
                    letterSpacing: 0.5,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          const Text(
            'Perfect for established sellers looking to scale.',
            style: TextStyle(fontSize: 13, color: textGrey),
          ),
          const SizedBox(height: 14),
          const Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Flexible(
                child: Text(
                  '₱99',
                  style: TextStyle(
                    fontSize: 28,
                    fontWeight: FontWeight.bold,
                    color: textDark,
                  ),
                ),
              ),
              Flexible(
                child: Text(
                  ' / 1 month',
                  style: TextStyle(
                    fontSize: 14,
                    color: textGrey,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          const Divider(height: 1, color: cardBorder),
          const SizedBox(height: 16),

          _buildFeatureRow('Everything in Free, plus:', isIncluded: true),
          _buildFeatureRow('Maximum active products: 50', isIncluded: true),
          _buildFeatureRow('AI freshness: 3 scans per month', isIncluded: true),
          _buildFeatureRow('Promote & Feature (1 each per month)', isIncluded: true),
          _buildFeatureRow('Priority listing & priority support', isIncluded: true),
          _buildFeatureRow('Advanced store analytics', isIncluded: true),
          _buildFeatureRow('Scheduled Bagsak Presyo sales', isIncluded: true),
          _buildFeatureRow('Store banner, hours & delivery settings', isIncluded: true),
          _buildFeatureRow("Your store on buyers' Nearby Stores map", isIncluded: true),

          if (isRowLayout) const Spacer() else const SizedBox(height: 22),

          _buildPaidPlanButton(SubscriptionPlan.pro),
        ],
      ),
    );
  }

  // ============================================================
  // 3. PREMIUM PLAN CARD
  // ============================================================
  Widget _buildPremiumPlanCard({bool isRowLayout = false}) {
    final isCurrent = _service.currentPlan.id == SubscriptionPlan.premium.id;

    return _CardContainer(
      isHighlighted: false,
      isCurrent: isCurrent,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Flexible(
                child: const Text(
                  'Premium',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                    color: primaryGreen,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: const Color(0xFFFFF7ED),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: const Color(0xFFFFEDD5)),
                ),
                child: const Text(
                  'BEST VALUE',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFFC2410C),
                    letterSpacing: 0.3,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          const Text(
            'Ultimate tools and highest visibility for top sellers.',
            style: TextStyle(fontSize: 13, color: textGrey),
          ),
          const SizedBox(height: 14),
          const Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Flexible(
                child: Text(
                  '₱199',
                  style: TextStyle(
                    fontSize: 28,
                    fontWeight: FontWeight.bold,
                    color: textDark,
                  ),
                ),
              ),
              Flexible(
                child: Text(
                  ' / 3 months',
                  style: TextStyle(
                    fontSize: 14,
                    color: textGrey,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          const Divider(height: 1, color: cardBorder),
          const SizedBox(height: 16),

          _buildFeatureRow('Everything in Pro, plus:', isIncluded: true),
          _buildFeatureRow('Maximum active products: 100', isIncluded: true),
          _buildFeatureRow('AI freshness: up to 100 photos per term', isIncluded: true),
          _buildFeatureRow('Promote & Feature (3 each per month)', isIncluded: true),
          _buildFeatureRow('Up to 10 store locations', isIncluded: true),
          _buildFeatureRow('Downloadable sales reports', isIncluded: true),

          if (isRowLayout) const Spacer() else const SizedBox(height: 22),

          _buildPaidPlanButton(SubscriptionPlan.premium),
        ],
      ),
    );
  }

  Widget _buildFeatureRow(String featureText, {required bool isIncluded}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            isIncluded ? Icons.check_circle_rounded : Icons.remove_circle_outline_rounded,
            size: 17,
            color: isIncluded ? accentGreen : Colors.black38,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              featureText,
              style: TextStyle(
                fontSize: 14,
                color: isIncluded ? textDark : textGrey,
                height: 1.3,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPlanButton({
    required String label,
    required bool isCurrent,
    required bool isPrimary,
    required VoidCallback? onPressed,
  }) {
    if (isCurrent) {
      return Container(
        width: double.infinity,
        height: 46,
        decoration: BoxDecoration(
          color: lightGreen,
          borderRadius: BorderRadius.circular(13),
          border: Border.all(color: borderGreen, width: 1.2),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.check_rounded, size: 17, color: primaryGreen),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                label,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: primaryGreen,
                  fontWeight: FontWeight.bold,
                  fontSize: 14,
                ),
              ),
            ),
          ],
        ),
      );
    }

    return SizedBox(
      width: double.infinity,
      height: 46,
      child: ElevatedButton(
        onPressed: onPressed,
        style: ElevatedButton.styleFrom(
          backgroundColor: isPrimary ? primaryGreen : lightGreen,
          foregroundColor: isPrimary ? Colors.white : primaryGreen,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(13),
            side: isPrimary
                ? BorderSide.none
                : const BorderSide(color: primaryGreen, width: 1.2),
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontWeight: FontWeight.bold,
            fontSize: 14,
            color: isPrimary ? Colors.white : primaryGreen,
          ),
        ),
      ),
    );
  }
}

class _CardContainer extends StatelessWidget {
  final Widget child;
  final bool isHighlighted;
  final bool isCurrent;

  const _CardContainer({
    required this.child,
    this.isHighlighted = false,
    this.isCurrent = false,
  });

  @override
  Widget build(BuildContext context) {
    const primaryGreen = Color(0xFF174D20);
    const borderGreen = Color(0xFFDDE8DE);

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isHighlighted
              ? primaryGreen
              : isCurrent
                  ? const Color(0xFF4CAF50)
                  : borderGreen,
          width: isHighlighted || isCurrent ? 1.8 : 1,
        ),
        boxShadow: [
          BoxShadow(
            color: isHighlighted
                ? primaryGreen.withValues(alpha: 0.08)
                : Colors.black.withValues(alpha: 0.035),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: child,
    );
  }
}

// Compatibility alias
typedef SellerSubscriptionScreen = SubscriptionScreen;
