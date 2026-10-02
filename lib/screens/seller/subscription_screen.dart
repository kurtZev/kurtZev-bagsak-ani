import 'package:flutter/material.dart';
import '../../services/subscription_service.dart';
import '../../widgets/subscription_widgets.dart';
import 'subscription_payment_screen.dart';
import 'package:bagsak_ani/widgets/app_snackbar.dart';
import '../../theme/app_colors.dart';
import '../../widgets/motion.dart';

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
    await Future.wait([_service.refreshSubscription(), _service.loadPaymentHistory()]);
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
          backgroundColor: AppColors.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          title: Text(
            'Switch to Free Plan?',
            style: TextStyle(
              color: AppColors.primaryGreen,
              fontWeight: FontWeight.bold,
              fontSize: 18,
            ),
          ),
          content: Text(
            'Your store will switch to the Free plan with a 10-active-product limit. Nothing is deleted; extra listings are hidden until you upgrade.',
            style: TextStyle(color: AppColors.primaryText, fontSize: 14),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: Text(
                'Cancel',
                style: TextStyle(color: AppColors.secondaryText, fontWeight: FontWeight.w600),
              ),
            ),
            PressScale(child: ElevatedButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.primaryGreen,
                foregroundColor: AppColors.onPrimary,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
              ),
              child: const Text(
                'Continue',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
            )),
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
              backgroundColor: AppColors.primaryGreen,
              behavior: SnackBarBehavior.floating,
            ),
          );
        }
      }
      return;
    }

    // Pro or Premium -> pay with GCash and upload the receipt.
    await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (context) => SubscriptionPaymentScreen(plan: plan),
      ),
    );

    // The payment is waiting for verification now; show exactly what the
    // server reports.
    await _refreshStatus();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.primaryBackground,
      body: SafeArea(
        child: Column(
          children: [
            // ======================================================
            // APP BAR (matching BagSakAni design)
            // ======================================================
            Container(
              height: 58,
              width: double.infinity,
              decoration: BoxDecoration(
                color: AppColors.surface,
                border: Border(
                  bottom: BorderSide(color: AppColors.border, width: 1),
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
                        child: SizedBox(
                          width: 40,
                          height: 45,
                          child: Center(
                            child: Icon(
                              Icons.chevron_left_rounded,
                              size: 30,
                              color: AppColors.primaryGreen,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 5),
                      Flexible(
                        child: Text(
                          'Subscription Plans',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                            color: AppColors.primaryGreen,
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
                            // Server-reported state: pending, active,
                            // rejected, expired or cancelled.
                            if (_service.status != SubscriptionService.statusFree) ...[
                              _buildStatusBanner(),
                              const SizedBox(height: 20),
                            ],

                            // Current plan, expiry and server-counted usage.
                            _buildCurrentPlanPanel(),

                            if (_service.payments.isNotEmpty) ...[
                              const SizedBox(height: 20),
                              _buildPaymentHistory(),
                            ],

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
  // SUBSCRIPTION STATUS (from the backend)
  // ============================================================

  static const List<String> _months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];

  static String _peso(double value) =>
      value == value.roundToDouble() ? '₱${value.toInt()}' : '₱${value.toStringAsFixed(2)}';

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
        accent = AppColors.primaryGreen;
        background = AppColors.elevatedSurface;
        title = 'Free Trial Active';
        final ends = _service.trialEndsAt;
        if (ends != null) lines.add('Your 14-day trial ends on ${_formatDate(ends)}.');
        lines.add('Up to 10 active products and 1 AI freshness scan during the trial.');
        break;
      case SubscriptionService.statusPending:
        icon = Icons.hourglass_top_rounded;
        accent = AppColors.warning;
        background = AppColors.warningSoft;
        title = 'Payment Submitted';
        final payment = _service.pendingPayment;
        final submitted = _service.submittedAt;
        lines.add('Your payment is waiting for admin verification.');
        lines.add('Plan: $planName');
        final amount = payment?.amountPaid ?? payment?.price;
        if (amount != null) lines.add('Amount: ${_peso(amount)}');
        if (payment?.reference != null) lines.add('GCash Reference: ${payment!.reference}');
        if (payment != null) lines.add('Receipt: ${payment.hasReceipt ? 'Uploaded' : 'Not provided'}');
        if (submitted != null) lines.add('Submitted: ${_formatDate(submitted)}');
        lines.add('Status: Pending Admin Approval');
        lines.add('You stay on your current plan until it is approved.');
        break;
      case SubscriptionService.statusActive:
        icon = Icons.verified_rounded;
        accent = AppColors.primaryGreen;
        background = AppColors.elevatedSurface;
        title = 'Subscription Active';
        lines.add('Plan: $planName');
        lines.add('Status: Active');
        final approved = _service.approvedAt;
        if (approved != null) lines.add('Approved: ${_formatDate(approved)}');
        final expires = _service.expiresAt;
        if (expires != null) lines.add('Valid until: ${_formatDate(expires)}');
        for (final benefit in _activeBenefits(_service.currentPlan)) {
          lines.add('✓ $benefit');
        }
        if (pendingPlan != null) {
          lines.add('Your ${pendingPlan.name} payment is waiting for admin verification.');
        }
        break;
      case SubscriptionService.statusRejected:
        icon = Icons.cancel_outlined;
        accent = AppColors.error;
        background = AppColors.errorSoft;
        title = 'Payment Rejected';
        lines.add('Plan: $planName');
        final reason = _service.rejectionReason;
        if (reason != null) lines.add('Reason: $reason');
        lines.add('Status: Rejected');
        break;
      case SubscriptionService.statusExpired:
        icon = Icons.event_busy_rounded;
        accent = AppColors.secondaryText;
        background = AppColors.elevatedSurface;
        title = _service.statusPlan.id == SubscriptionPlan.trial.id ? 'Free Trial Ended' : 'Subscription Expired';
        lines.add(_service.statusPlan.id == SubscriptionPlan.trial.id
            ? 'Your 14-day trial has ended. Your store is on the Free plan; your products and data are kept.'
            : 'Your $planName plan has expired. Your products and data are kept — subscribe again to restore its benefits.');
        break;
      default:
        icon = Icons.info_outline_rounded;
        accent = AppColors.secondaryText;
        background = AppColors.elevatedSurface;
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
                      style: TextStyle(fontSize: 13.5, color: AppColors.primaryText, height: 1.35),
                    ),
                  ),
                if (_service.status == SubscriptionService.statusRejected && _service.statusPlan.isPaid) ...[
                  const SizedBox(height: 10),
                  SizedBox(
                    height: 46,
                    child: ElevatedButton.icon(
                      onPressed: () => _handlePlanSelection(_service.statusPlan),
                      icon: const Icon(Icons.refresh_rounded, size: 20),
                      label: const Text('Submit New Payment', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.primaryGreen,
                        foregroundColor: AppColors.onPrimary,
                        elevation: 0,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      ),
                    ),
                  ),
                ],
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
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Current plan', style: TextStyle(fontSize: 13, color: AppColors.secondaryText)),
          const SizedBox(height: 2),
          Row(
            children: [
              Flexible(
                child: Text(
                  plan.name.toUpperCase(),
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: AppColors.primaryGreen),
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(color: AppColors.elevatedSurface, borderRadius: BorderRadius.circular(20)),
                child: Text(
                  statusLabel,
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: AppColors.primaryGreen),
                ),
              ),
            ],
          ),
          if (expires != null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text('Expires ${_formatDate(expires)}',
                  style: TextStyle(fontSize: 13.5, color: AppColors.primaryText)),
            ),
          const SizedBox(height: 12),
          UsageMeter(label: 'Products', used: _service.productsUsed, limit: _service.productLimit),
          if (_service.productsOverLimit > 0)
            Text(
              '${_service.productsOverLimit} product(s) are hidden from buyers because they exceed your plan. '
              'They are kept and come back when you upgrade.',
              style: TextStyle(fontSize: 12.5, color: AppColors.error),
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
                    color: _service.hasFeature(feature) ? AppColors.brightAccent : AppColors.secondaryText,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(name,
                        style: TextStyle(
                            fontSize: 13.5,
                            color: _service.hasFeature(feature) ? AppColors.primaryText : AppColors.secondaryText)),
                  ),
                  if (!_service.hasFeature(feature)) ...[
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text('Upgrade to $required',
                          textAlign: TextAlign.end,
                          style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: AppColors.warning)),
                    ),
                  ],
                ],
              ),
            ),
        ],
      ),
    );
  }

  // ============================================================
  // PAYMENT HISTORY (server records, rejected ones included)
  // ============================================================

  Widget _buildPaymentHistory() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Payment history',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: AppColors.primaryGreen)),
          for (final payment in _service.payments) ...[
            const SizedBox(height: 10),
            Divider(height: 1, color: AppColors.border),
            const SizedBox(height: 10),
            _buildPaymentRow(payment),
          ],
        ],
      ),
    );
  }

  Widget _buildPaymentRow(SubscriptionPayment payment) {
    final Color statusColor = switch (payment.statusLabel) {
      'Approved' => AppColors.primaryGreen,
      'Rejected' => AppColors.error,
      'Withdrawn' => AppColors.secondaryText,
      _ => AppColors.warning,
    };
    final amountText = _peso(payment.amountPaid ?? payment.price);
    final details = TextStyle(fontSize: 13.5, color: AppColors.primaryText, height: 1.35);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(payment.planName,
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.primaryText)),
            ),
            Text(amountText, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.primaryText)),
          ],
        ),
        const SizedBox(height: 2),
        Text(payment.methodLabel, style: details),
        if (payment.reference != null) Text('Reference: ${payment.reference}', style: details),
        if (payment.submittedAt != null) Text('Submitted: ${_formatDate(payment.submittedAt!)}', style: details),
        Text('Receipt: ${payment.hasReceipt ? 'Uploaded' : 'Not provided'}', style: details),
        Text.rich(
          TextSpan(children: [
            TextSpan(text: 'Status: ', style: details),
            TextSpan(
              text: payment.statusLabel,
              style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: statusColor),
            ),
          ]),
        ),
        if (payment.statusLabel == 'Rejected' && payment.rejectionReason != null)
          Text('Reason: ${payment.rejectionReason}', style: TextStyle(fontSize: 13.5, color: AppColors.error)),
      ],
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
        color: AppColors.warningSoft,
        borderRadius: BorderRadius.circular(13),
        border: Border.all(color: AppColors.warning, width: 1.2),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.hourglass_top_rounded, size: 16, color: AppColors.warning),
          SizedBox(width: 6),
          Flexible(
            child: Text(
              'Waiting for Verification',
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: AppColors.warning,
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

    return Entrance(stagger: true, child: _CardContainer(
      isHighlighted: false,
      isCurrent: isCurrent,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Free',
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.bold,
              color: AppColors.primaryGreen,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'Basic selling features for beginner sellers.',
            style: TextStyle(fontSize: 13, color: AppColors.secondaryText),
          ),
          const SizedBox(height: 14),
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Flexible(
                child: Text(
                  '₱0',
                  style: TextStyle(
                    fontSize: 28,
                    fontWeight: FontWeight.bold,
                    color: AppColors.primaryText,
                  ),
                ),
              ),
              Flexible(
                child: Text(
                  ' forever',
                  style: TextStyle(
                    fontSize: 14,
                    color: AppColors.secondaryText,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Divider(height: 1, color: AppColors.border),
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
    ));
  }

  // ============================================================
  // 2. PRO PLAN CARD (RECOMMENDED)
  // ============================================================
  Widget _buildProPlanCard({bool isRowLayout = false}) {
    final isCurrent = _service.currentPlan.id == SubscriptionPlan.pro.id;

    return Entrance(stagger: true, child: _CardContainer(
      isHighlighted: true,
      isCurrent: isCurrent,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Flexible(
                child: Text(
                  'Pro',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                    color: AppColors.primaryGreen,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: AppColors.elevatedSurface,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: AppColors.border),
                ),
                child: Text(
                  'MOST POPULAR',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: AppColors.primaryGreen,
                    letterSpacing: 0.5,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            'Perfect for established sellers looking to scale.',
            style: TextStyle(fontSize: 13, color: AppColors.secondaryText),
          ),
          const SizedBox(height: 14),
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Flexible(
                child: Text(
                  '₱99',
                  style: TextStyle(
                    fontSize: 28,
                    fontWeight: FontWeight.bold,
                    color: AppColors.primaryText,
                  ),
                ),
              ),
              Flexible(
                child: Text(
                  ' / 1 month',
                  style: TextStyle(
                    fontSize: 14,
                    color: AppColors.secondaryText,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Divider(height: 1, color: AppColors.border),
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
    ));
  }

  // ============================================================
  // 3. PREMIUM PLAN CARD
  // ============================================================
  Widget _buildPremiumPlanCard({bool isRowLayout = false}) {
    final isCurrent = _service.currentPlan.id == SubscriptionPlan.premium.id;

    return Entrance(stagger: true, child: _CardContainer(
      isHighlighted: false,
      isCurrent: isCurrent,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Flexible(
                child: Text(
                  'Premium',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                    color: AppColors.primaryGreen,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: AppColors.warningSoft,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: AppColors.warning),
                ),
                child: Text(
                  'BEST VALUE',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: AppColors.warning,
                    letterSpacing: 0.3,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            'Ultimate tools and highest visibility for top sellers.',
            style: TextStyle(fontSize: 13, color: AppColors.secondaryText),
          ),
          const SizedBox(height: 14),
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Flexible(
                child: Text(
                  '₱199',
                  style: TextStyle(
                    fontSize: 28,
                    fontWeight: FontWeight.bold,
                    color: AppColors.primaryText,
                  ),
                ),
              ),
              Flexible(
                child: Text(
                  ' / 3 months',
                  style: TextStyle(
                    fontSize: 14,
                    color: AppColors.secondaryText,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Divider(height: 1, color: AppColors.border),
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
    ));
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
            color: isIncluded ? AppColors.brightAccent : AppColors.secondaryText,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              featureText,
              style: TextStyle(
                fontSize: 14,
                color: isIncluded ? AppColors.primaryText : AppColors.secondaryText,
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
          color: AppColors.elevatedSurface,
          borderRadius: BorderRadius.circular(13),
          border: Border.all(color: AppColors.border, width: 1.2),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.check_rounded, size: 17, color: AppColors.primaryGreen),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                label,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: AppColors.primaryGreen,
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
      child: PressScale(child: ElevatedButton(
        onPressed: onPressed,
        style: ElevatedButton.styleFrom(
          backgroundColor: isPrimary ? AppColors.primaryGreen : AppColors.elevatedSurface,
          foregroundColor: isPrimary ? AppColors.onPrimary : AppColors.primaryGreen,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(13),
            side: isPrimary
                ? BorderSide.none
                : BorderSide(color: AppColors.primaryGreen, width: 1.2),
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontWeight: FontWeight.bold,
            fontSize: 14,
            color: isPrimary ? AppColors.onPrimary : AppColors.primaryGreen,
          ),
        ),
      )),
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

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isHighlighted
              ? AppColors.primaryGreen
              : isCurrent
                  ? AppColors.brightAccent
                  : AppColors.border,
          width: isHighlighted || isCurrent ? 1.8 : 1,
        ),
        boxShadow: [
          BoxShadow(
            color: isHighlighted
                ? AppColors.primaryGreen.withValues(alpha: 0.08)
                : AppColors.shadow.withValues(alpha: 0.035),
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
