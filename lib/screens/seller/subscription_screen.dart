import 'package:flutter/material.dart';
import '../../services/subscription_service.dart';
import '../../widgets/subscription_widgets.dart';
import 'subscription_payment_screen.dart';
import 'package:bagsak_ani/widgets/app_snackbar.dart';
import '../../theme/app_colors.dart';
import '../../widgets/motion.dart';

import 'package:bagsak_ani/theme/app_tokens.dart';
import 'package:bagsak_ani/utils/peso.dart';
import 'package:bagsak_ani/utils/error_text.dart';
import 'package:bagsak_ani/localization/l10n.dart';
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
            borderRadius: BorderRadius.circular(AppRadius.lg),
          ),
          title: Text(
            l10n.switchToFreePlan,
            style: context.text.titleLarge!.copyWith(color: AppColors.primaryGreen),
          ),
          content: Text(
            l10n.yourStoreWillSwitchToThe,
            style: context.text.bodyMedium,
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: Text(
                l10n.cancel,
                style: TextStyle(color: AppColors.secondaryText, fontWeight: FontWeight.w600),
              ),
            ),
            PressScale(child: ElevatedButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              style: ElevatedButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: AppSpace.lg, vertical: AppSpace.md),
              ),
              child: Text(
                l10n.continueLabel,
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
            )),
          ],
        ),
      );

      if (confirmed == true && mounted) {
        String message = l10n.youAreNowOnTheFree;
        var failed = false;
        try {
          await _service.subscribeToPlan(SubscriptionPlan.free);
        } catch (e) {
          failed = true;
          message = friendlyError(
              e, l10n.couldNotSwitchToTheFree);
        }
        if (mounted) {
          ScaffoldMessenger.of(context).showAppSnackBar(
            SnackBar(
              content: Text(message),
              // A failure must never look like a success.
              backgroundColor: failed ? AppColors.error : AppColors.primaryGreen,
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
            // APP BAR (matching BagsakAni design)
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
                      const SizedBox(width: AppSpace.lg),
                      GestureDetector(
                        onTap: () => Navigator.of(context).pop(),
                        behavior: HitTestBehavior.opaque,
                        child: SizedBox(
                          width: 48,
                          height: 48,
                          child: Center(
                            child: Icon(
                              Icons.arrow_back_rounded,
                              size: 30,
                              color: AppColors.primaryGreen,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: AppSpace.xs),
                      Flexible(
                        child: Text(
                          l10n.subscriptionPlans,
                          style: context.text.titleLarge!.copyWith(color: AppColors.primaryGreen),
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
                              const SizedBox(height: AppSpace.xl),
                            ],

                            // Current plan, expiry and server-counted usage.
                            _buildCurrentPlanPanel(),

                            if (_service.payments.isNotEmpty) ...[
                              const SizedBox(height: AppSpace.xl),
                              _buildPaymentHistory(),
                            ],

                            const SizedBox(height: AppSpace.xl),

                            // Plan Cards (Responsive)
                            if (isDesktop)
                              IntrinsicHeight(
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.stretch,
                                  children: [
                                    Expanded(child: _buildFreePlanCard(isRowLayout: true)),
                                    const SizedBox(width: AppSpace.xl),
                                    Expanded(child: _buildProPlanCard(isRowLayout: true)),
                                    const SizedBox(width: AppSpace.xl),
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
                                          const SizedBox(width: AppSpace.lg),
                                          Expanded(child: _buildProPlanCard(isRowLayout: true)),
                                          const SizedBox(width: AppSpace.lg),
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
                                              const SizedBox(width: AppSpace.lg),
                                              Expanded(child: _buildPremiumPlanCard(isRowLayout: true)),
                                            ],
                                          ),
                                        ),
                                        const SizedBox(height: AppSpace.xl),
                                        _buildFreePlanCard(isRowLayout: false),
                                      ],
                                    )
                            else
                              Column(
                                children: [
                                  _buildFreePlanCard(isRowLayout: false),
                                  const SizedBox(height: AppSpace.xl),
                                  _buildProPlanCard(isRowLayout: false),
                                  const SizedBox(height: AppSpace.xl),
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

  static List<String> get _months => [
    l10n.monthJan, l10n.monthFeb, l10n.monthMar, l10n.monthApr, l10n.monthMay, l10n.monthJun,
    l10n.monthJul, l10n.monthAug, l10n.monthSep, l10n.monthOct, l10n.monthNov, l10n.monthDec,
  ];

  static String _peso(double value) =>
      value == value.roundToDouble() ? formatPeso(value) : formatPeso(value);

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
        title = l10n.proTrialActive;
        final ends = _service.trialEndsAt;
        if (ends != null) lines.add(l10n.your14DayTrialEndsOn(_formatDate(ends)));
        lines.add(l10n.upToActiveProductsAndAi(SubscriptionPlan.trial.maximumProducts, SubscriptionPlan.trial.aiScans));
        break;
      case SubscriptionService.statusPending:
        icon = Icons.hourglass_top_rounded;
        accent = AppColors.warning;
        background = AppColors.warningSoft;
        title = l10n.paymentSubmitted;
        final payment = _service.pendingPayment;
        final submitted = _service.submittedAt;
        lines.add(l10n.yourPaymentIsWaitingForAdmin);
        lines.add(l10n.plan2(planName));
        final amount = payment?.amountPaid ?? payment?.price;
        if (amount != null) lines.add(l10n.amount2(_peso(amount)));
        if (payment?.reference != null) lines.add(l10n.gcashReference(payment!.reference));
        if (payment != null) lines.add(l10n.receipt2(payment.hasReceipt ? l10n.uploaded : l10n.notProvided));
        if (submitted != null) lines.add(l10n.submitted2(_formatDate(submitted)));
        lines.add(l10n.statusPendingAdminApproval);
        lines.add(l10n.youStayOnYourCurrentPlan);
        break;
      case SubscriptionService.statusActive:
        icon = Icons.verified_rounded;
        accent = AppColors.primaryGreen;
        background = AppColors.elevatedSurface;
        title = l10n.subscriptionActive;
        lines.add(l10n.plan2(planName));
        lines.add(l10n.statusActive);
        final approved = _service.approvedAt;
        if (approved != null) lines.add(l10n.approved2(_formatDate(approved)));
        final expires = _service.expiresAt;
        if (expires != null) lines.add(l10n.validUntil(_formatDate(expires)));
        for (final benefit in _activeBenefits(_service.currentPlan)) {
          lines.add('• $benefit');
        }
        if (pendingPlan != null) {
          lines.add(l10n.yourPaymentIsWaitingForAdmin2(pendingPlan.name));
        }
        break;
      case SubscriptionService.statusRejected:
        icon = Icons.cancel_outlined;
        accent = AppColors.error;
        background = AppColors.errorSoft;
        title = l10n.paymentRejected;
        lines.add(l10n.plan2(planName));
        final reason = _service.rejectionReason;
        if (reason != null) lines.add(l10n.reason(reason));
        lines.add(l10n.statusRejected);
        break;
      case SubscriptionService.statusExpired:
        icon = Icons.event_busy_rounded;
        accent = AppColors.secondaryText;
        background = AppColors.elevatedSurface;
        title = _service.statusPlan.id == SubscriptionPlan.trial.id ? l10n.proTrialEnded : l10n.subscriptionExpired;
        lines.add(_service.statusPlan.id == SubscriptionPlan.trial.id
            ? l10n.your14DayTrialHasEnded
            : l10n.yourPlanHasExpiredYourProducts(planName));
        break;
      default:
        icon = Icons.info_outline_rounded;
        accent = AppColors.secondaryText;
        background = AppColors.elevatedSurface;
        title = l10n.subscriptionCancelled;
        lines.add(l10n.yourStoreIsOnTheFree);
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.lg, AppSpace.sm, AppSpace.lg),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: accent.withValues(alpha: 0.35)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: accent, size: 24),
          const SizedBox(width: AppSpace.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: AppTextSize.body,
                    fontWeight: FontWeight.bold,
                    color: accent,
                  ),
                ),
                const SizedBox(height: AppSpace.xs),
                for (final line in lines)
                  Padding(
                    padding: const EdgeInsets.only(top: AppSpace.xxs),
                    child: Text(
                      line,
                      style: TextStyle(fontSize: AppTextSize.small, color: AppColors.primaryText, height: 1.35),
                    ),
                  ),
                if (_service.status == SubscriptionService.statusRejected && _service.statusPlan.isPaid) ...[
                  const SizedBox(height: AppSpace.md),
                  SizedBox(
                    child: ElevatedButton.icon(
                      onPressed: () => _handlePlanSelection(_service.statusPlan),
                      icon: const Icon(Icons.refresh_rounded, size: 20),
                      label: Text(l10n.submitNewPayment, style: TextStyle(fontWeight: FontWeight.bold, fontSize: AppTextSize.body)),
                    ),
                  ),
                ],
              ],
            ),
          ),
          IconButton(
            tooltip: l10n.refreshStatus,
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
      if (isPremium) l10n.everythingInPro else l10n.addYourStoreToTheNearby,
      l10n.aiFreshnessScans(plan.aiScans, plan.aiScanPeriodText),
      l10n.upToActiveProducts(plan.maximumProducts),
      l10n.promoteFeatureProductsAdvancedAnalyticsScheduled,
      if (isPremium) l10n.upTo10StoreLocationsAnd,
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
      SubscriptionService.statusActive => l10n.active,
      SubscriptionService.statusTrial => 'TRIAL',
      SubscriptionService.statusPending => l10n.pendingApproval,
      SubscriptionService.statusExpired => l10n.expired,
      SubscriptionService.statusCancelled => l10n.cancelled2,
      SubscriptionService.statusRejected => l10n.rejected2,
      _ => l10n.free,
    };

    final lockedRows = <(String, String, String)>[
      (PlanFeature.promote, l10n.promoteProducts, 'Pro'),
      (PlanFeature.featured, l10n.featuredProducts, 'Pro'),
      (PlanFeature.advancedAnalytics, l10n.advancedStoreAnalytics, 'Pro'),
      (PlanFeature.scheduledSale, l10n.scheduledBagsakPresyoSale, 'Pro'),
      (PlanFeature.storeCustomization, l10n.storeBannerHoursDelivery, 'Pro'),
      (PlanFeature.multipleLocations, l10n.multipleStoreLocations, 'Premium'),
      (PlanFeature.salesReport, l10n.downloadableSalesReport, 'Premium'),
    ];

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(AppSpace.lg),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(l10n.currentPlan, style: context.text.bodySmall),
          const SizedBox(height: AppSpace.xxs),
          Row(
            children: [
              Flexible(
                child: Text(
                  plan.name.toUpperCase(),
                  style: context.text.titleLarge!.copyWith(color: AppColors.primaryGreen),
                ),
              ),
              const SizedBox(width: AppSpace.sm),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: AppSpace.sm, vertical: AppSpace.xs),
                decoration: BoxDecoration(color: AppColors.elevatedSurface, borderRadius: BorderRadius.circular(AppRadius.xl)),
                child: Text(
                  statusLabel,
                  style: TextStyle(fontSize: AppTextSize.small, fontWeight: FontWeight.w800, color: AppColors.primaryGreen),
                ),
              ),
            ],
          ),
          if (expires != null)
            Padding(
              padding: const EdgeInsets.only(top: AppSpace.xs),
              child: Text(l10n.expires(_formatDate(expires)),
                  style: TextStyle(fontSize: AppTextSize.small, color: AppColors.primaryText)),
            ),
          const SizedBox(height: AppSpace.md),
          _buildAiUsageCard(),
          const SizedBox(height: AppSpace.sm),
          UsageMeter(label: l10n.products, used: _service.productsUsed, limit: _service.productLimit),
          if (_service.productsOverLimit > 0)
            Text(
              l10n.productSAreHiddenFromBuyers(_service.productsOverLimit),
              style: TextStyle(fontSize: AppTextSize.small, color: AppColors.error),
            ),
          if (_service.locationLimit > 0)
            UsageMeter(label: l10n.locations, used: _service.locationsUsed, limit: _service.locationLimit),
          if (_service.promotionLimit > 0) ...[
            UsageMeter(label: l10n.promotionsThisMonth, used: _service.promotionsUsed, limit: _service.promotionLimit),
            UsageMeter(label: l10n.featuredThisMonth, used: _service.featuredProductsUsed, limit: _service.featuredLimit),
          ],
          const SizedBox(height: AppSpace.md),
          for (final (feature, name, required) in lockedRows)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: AppSpace.xs),
              child: Row(
                children: [
                  Icon(
                    _service.hasFeature(feature) ? Icons.check_circle_rounded : Icons.lock_outline,
                    size: 16,
                    color: _service.hasFeature(feature) ? AppColors.brightAccent : AppColors.secondaryText,
                  ),
                  const SizedBox(width: AppSpace.sm),
                  Expanded(
                    child: Text(name,
                        style: TextStyle(
                            fontSize: AppTextSize.small,
                            color: _service.hasFeature(feature) ? AppColors.primaryText : AppColors.secondaryText)),
                  ),
                  if (!_service.hasFeature(feature)) ...[
                    const SizedBox(width: AppSpace.sm),
                    Flexible(
                      child: Text(l10n.upgradeTo(required),
                          textAlign: TextAlign.end,
                          style: TextStyle(fontSize: AppTextSize.small, fontWeight: FontWeight.w700, color: AppColors.warning)),
                    ),
                  ],
                ],
              ),
            ),
        ],
      ),
    );
  }

  /// "AI Freshness — 23 / 30 scans remaining", from the server's counts.
  Widget _buildAiUsageCard() {
    final limit = _service.aiScanLimit;
    final remaining = _service.aiScansRemaining;
    final bonus = _service.aiScansBonus;
    final resets = _service.aiScanPeriodEnd;
    final empty = limit > 0 && remaining <= 0 && bonus <= 0;
    return Container(
      key: const Key('aiFreshnessUsage'),
      width: double.infinity,
      padding: const EdgeInsets.all(AppSpace.md),
      decoration: BoxDecoration(
        color: AppColors.elevatedSurface,
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: (empty ? AppColors.error : AppColors.primaryGreen).withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.auto_awesome_rounded, size: 20, color: AppColors.primaryGreen),
              const SizedBox(width: AppSpace.sm),
              Expanded(
                child: Text(l10n.aiFreshness,
                    style: TextStyle(fontSize: AppTextSize.body, fontWeight: FontWeight.bold, color: AppColors.primaryGreen)),
              ),
            ],
          ),
          const SizedBox(height: AppSpace.xs),
          Text(
            l10n.scansRemaining(remaining, limit),
            style: TextStyle(
              fontSize: AppTextSize.title,
              fontWeight: FontWeight.w800,
              color: empty ? AppColors.error : AppColors.primaryText,
            ),
          ),
          if (limit > 0) ...[
            const SizedBox(height: AppSpace.xs),
            ClipRRect(
              borderRadius: BorderRadius.circular(AppRadius.xs),
              child: LinearProgressIndicator(
                value: (remaining / limit).clamp(0.0, 1.0),
                minHeight: 6,
                backgroundColor: AppColors.border,
                color: empty ? AppColors.error : AppColors.primaryGreen,
              ),
            ),
          ],
          const SizedBox(height: AppSpace.xs),
          Text(
            [
              l10n.scans(limit, _service.aiScanPeriodLabel),
              if (resets != null) l10n.renews(_formatDate(resets)),
              if (bonus > 0) l10n.bonus(bonus),
            ].join(' · '),
            style: TextStyle(fontSize: AppTextSize.small, color: AppColors.secondaryText),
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
      padding: const EdgeInsets.all(AppSpace.lg),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(l10n.paymentHistory,
              style: TextStyle(fontSize: AppTextSize.bodyLarge, fontWeight: FontWeight.bold, color: AppColors.primaryGreen)),
          for (final payment in _service.payments) ...[
            const SizedBox(height: AppSpace.md),
            Divider(height: 1, color: AppColors.border),
            const SizedBox(height: AppSpace.md),
            _buildPaymentRow(payment),
          ],
        ],
      ),
    );
  }

  Widget _buildPaymentRow(SubscriptionPayment payment) {
    // statusLabel is in the app language, so compare it with the same words.
    final label = payment.statusLabel;
    final Color statusColor = label == l10n.approved
        ? AppColors.primaryGreen
        : label == l10n.rejected
            ? AppColors.error
            : label == l10n.withdrawn
                ? AppColors.secondaryText
                : AppColors.warning;
    final amountText = _peso(payment.amountPaid ?? payment.price);
    final details = TextStyle(fontSize: AppTextSize.small, color: AppColors.primaryText, height: 1.35);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(payment.planName,
                  style: TextStyle(fontSize: AppTextSize.body, fontWeight: FontWeight.w700, color: AppColors.primaryText)),
            ),
            Text(amountText, style: TextStyle(fontSize: AppTextSize.body, fontWeight: FontWeight.w700, color: AppColors.primaryText)),
          ],
        ),
        const SizedBox(height: AppSpace.xxs),
        Text(payment.methodLabel, style: details),
        if (payment.reference != null) Text(l10n.reference(payment.reference), style: details),
        if (payment.submittedAt != null) Text(l10n.submitted2(_formatDate(payment.submittedAt!)), style: details),
        Text(l10n.receipt2(payment.hasReceipt ? l10n.uploaded : l10n.notProvided), style: details),
        Text.rich(
          TextSpan(children: [
            TextSpan(text: l10n.status2, style: details),
            TextSpan(
              text: payment.statusLabel,
              style: TextStyle(fontSize: AppTextSize.small, fontWeight: FontWeight.w700, color: statusColor),
            ),
          ]),
        ),
        if (payment.statusLabel == l10n.rejected && payment.rejectionReason != null)
          Text(l10n.reason(payment.rejectionReason), style: TextStyle(fontSize: AppTextSize.small, color: AppColors.error)),
      ],
    );
  }

  /// Button for a paid plan card, reflecting the backend state of that plan.
  Widget _buildPaidPlanButton(SubscriptionPlan plan) {
    final isActive = _service.currentPlan.id == plan.id;
    if (isActive) {
      return _buildPlanButton(
        label: l10n.active3(plan.name),
        isCurrent: true,
        isPrimary: true,
        onPressed: null,
      );
    }
    if (_service.pendingPlan?.id == plan.id) {
      return _buildPendingButton();
    }
    return _buildPlanButton(
      label: l10n.subscribeTo(plan.name),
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
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: AppColors.warning, width: 1.2),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.hourglass_top_rounded, size: 16, color: AppColors.warning),
          SizedBox(width: AppSpace.sm),
          Flexible(
            child: Text(
              l10n.waitingForVerification,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: AppColors.warning,
                fontWeight: FontWeight.bold,
                fontSize: AppTextSize.body,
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
            l10n.free2,
            style: context.text.titleLarge!.copyWith(color: AppColors.primaryGreen),
          ),
          const SizedBox(height: AppSpace.sm),
          Text(
            l10n.planDescriptionFree,
            style: context.text.bodySmall,
          ),
          const SizedBox(height: AppSpace.lg),
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Flexible(
                child: Text(
                  '₱0',
                  style: TextStyle(
                    fontSize: AppTextSize.display,
                    fontWeight: FontWeight.bold,
                    color: AppColors.primaryText,
                  ),
                ),
              ),
              Flexible(
                child: Text(
                  ' ${l10n.forever}',
                  style: TextStyle(
                    fontSize: AppTextSize.body,
                    color: AppColors.secondaryText,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpace.md),
          _buildAiHighlight(SubscriptionPlan.free),
          const SizedBox(height: AppSpace.lg),
          Divider(height: 1, color: AppColors.border),
          const SizedBox(height: AppSpace.lg),

          _buildFeatureRow(l10n.maximumActiveProducts10, isIncluded: true),
          _buildFeatureRow(l10n.newSellersStartWithA14, isIncluded: true),
          _buildFeatureRow(l10n.browseSearchOrderChat, isIncluded: true),
          _buildFeatureRow(l10n.basicSalesSummaryReminders, isIncluded: true),
          _buildFeatureRow(l10n.bulkPricingPreOrdersNewHarvest, isIncluded: true),
          _buildFeatureRow(l10n.promoteFeatureProducts, isIncluded: false),
          _buildFeatureRow(l10n.addYourStoreToTheMap, isIncluded: false),

          if (isRowLayout) const Spacer() else const SizedBox(height: AppSpace.xl),

          _buildPlanButton(
            label: isCurrent ? l10n.currentPlan2 : l10n.selectFree,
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
                  style: context.text.titleLarge!.copyWith(color: AppColors.primaryGreen),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpace.sm),
          Text(
            l10n.planDescriptionPro,
            style: context.text.bodySmall,
          ),
          const SizedBox(height: AppSpace.lg),
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Flexible(
                child: Text(
                  '₱99',
                  style: TextStyle(
                    fontSize: AppTextSize.display,
                    fontWeight: FontWeight.bold,
                    color: AppColors.primaryText,
                  ),
                ),
              ),
              Flexible(
                child: Text(
                  ' ${l10n.perOneMonth}',
                  style: TextStyle(
                    fontSize: AppTextSize.body,
                    color: AppColors.secondaryText,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpace.md),
          _buildAiHighlight(SubscriptionPlan.pro),
          const SizedBox(height: AppSpace.lg),
          Divider(height: 1, color: AppColors.border),
          const SizedBox(height: AppSpace.lg),

          _buildFeatureRow(l10n.everythingInFreePlus, isIncluded: true),
          _buildFeatureRow(l10n.maximumActiveProducts50, isIncluded: true),
          _buildFeatureRow(l10n.promoteFeature1EachPerMonth, isIncluded: true),
          _buildFeatureRow(l10n.priorityListingPrioritySupport, isIncluded: true),
          _buildFeatureRow(l10n.advancedStoreAnalytics, isIncluded: true),
          _buildFeatureRow(l10n.scheduledBagsakPresyoSales, isIncluded: true),
          _buildFeatureRow(l10n.storeBannerHoursDeliverySettings, isIncluded: true),
          _buildFeatureRow(l10n.yourStoreOnBuyersNearbyStores, isIncluded: true),

          if (isRowLayout) const Spacer() else const SizedBox(height: AppSpace.xl),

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
                  style: context.text.titleLarge!.copyWith(color: AppColors.primaryGreen),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpace.sm),
          Text(
            l10n.planDescriptionPremium,
            style: context.text.bodySmall,
          ),
          const SizedBox(height: AppSpace.lg),
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Flexible(
                child: Text(
                  '₱399',
                  style: TextStyle(
                    fontSize: AppTextSize.display,
                    fontWeight: FontWeight.bold,
                    color: AppColors.primaryText,
                  ),
                ),
              ),
              Flexible(
                child: Text(
                  ' ${l10n.perThreeMonths}',
                  style: TextStyle(
                    fontSize: AppTextSize.body,
                    color: AppColors.secondaryText,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpace.md),
          _buildAiHighlight(SubscriptionPlan.premium),
          const SizedBox(height: AppSpace.lg),
          Divider(height: 1, color: AppColors.border),
          const SizedBox(height: AppSpace.lg),

          _buildFeatureRow(l10n.everythingInProPlus, isIncluded: true),
          _buildFeatureRow(l10n.maximumActiveProducts100, isIncluded: true),
          _buildFeatureRow(l10n.promoteFeature3EachPerMonth, isIncluded: true),
          _buildFeatureRow(l10n.upTo10StoreLocations, isIncluded: true),
          _buildFeatureRow(l10n.downloadableSalesReports, isIncluded: true),

          if (isRowLayout) const Spacer() else const SizedBox(height: AppSpace.xl),

          _buildPaidPlanButton(SubscriptionPlan.premium),
        ],
      ),
    ));
  }

  /// The plan's AI Freshness allowance, shown big right under the price:
  /// it is the headline difference between the plans.
  Widget _buildAiHighlight(SubscriptionPlan plan) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: AppSpace.md, vertical: AppSpace.sm),
      decoration: BoxDecoration(
        color: AppColors.elevatedSurface,
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: AppColors.primaryGreen.withValues(alpha: 0.35)),
      ),
      child: Row(
        children: [
          Icon(Icons.auto_awesome_rounded, size: 22, color: AppColors.primaryGreen),
          const SizedBox(width: AppSpace.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  l10n.aiFreshnessScans2(plan.aiScans),
                  style: TextStyle(fontSize: AppTextSize.body, fontWeight: FontWeight.w800, color: AppColors.primaryGreen),
                ),
                Text(
                  plan.aiScanPeriodText,
                  style: TextStyle(fontSize: AppTextSize.small, color: AppColors.secondaryText),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFeatureRow(String featureText, {required bool isIncluded}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpace.md),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            isIncluded ? Icons.check_circle_rounded : Icons.remove_circle_outline_rounded,
            size: 17,
            color: isIncluded ? AppColors.brightAccent : AppColors.secondaryText,
          ),
          const SizedBox(width: AppSpace.sm),
          Expanded(
            child: Text(
              featureText,
              style: TextStyle(
                fontSize: AppTextSize.body,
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
          borderRadius: BorderRadius.circular(AppRadius.md),
          border: Border.all(color: AppColors.border, width: 1.2),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.check_rounded, size: 17, color: AppColors.primaryGreen),
            const SizedBox(width: AppSpace.sm),
            Flexible(
              child: Text(
                label,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: AppColors.primaryGreen,
                  fontWeight: FontWeight.bold,
                  fontSize: AppTextSize.body,
                ),
              ),
            ),
          ],
        ),
      );
    }

    return SizedBox(
      width: double.infinity,
      child: PressScale(child: ElevatedButton(
        onPressed: onPressed,
        style: ElevatedButton.styleFrom(
          backgroundColor: isPrimary ? AppColors.primaryGreen : AppColors.elevatedSurface,
          foregroundColor: isPrimary ? AppColors.onPrimary : AppColors.primaryGreen,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadius.md),
            side: isPrimary
                ? BorderSide.none
                : BorderSide(color: AppColors.primaryGreen, width: 1.2),
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontWeight: FontWeight.bold,
            fontSize: AppTextSize.body,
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
      padding: const EdgeInsets.all(AppSpace.xl),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadius.lg),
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
