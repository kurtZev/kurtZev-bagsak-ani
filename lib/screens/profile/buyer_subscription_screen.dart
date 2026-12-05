import 'package:flutter/material.dart';

import '../../services/api_service.dart';
import '../../services/buyer_subscription_service.dart';
import '../../theme/app_colors.dart';
import '../../widgets/app_snackbar.dart';
import '../../widgets/motion.dart';
import '../../widgets/skeleton/skeleton.dart';
import 'buyer_subscription_payment_screen.dart';

import 'package:bagsak_ani/theme/app_tokens.dart';
import 'package:bagsak_ani/utils/peso.dart';
import 'package:bagsak_ani/localization/l10n.dart';
/// ============================================================================
/// BUYER SUBSCRIPTION SCREEN
///
/// Buyer plans, the current plan and the request status — all as reported by
/// `/api/subscriptions/buyer/`. The seller plans live on the seller side
/// (`SubscriptionScreen`) and are not shown or touched here.
/// ============================================================================
class BuyerSubscriptionScreen extends StatefulWidget {
  /// Injectable for tests; defaults to the app-wide instance.
  final BuyerSubscriptionService? service;

  const BuyerSubscriptionScreen({super.key, this.service});

  @override
  State<BuyerSubscriptionScreen> createState() => _BuyerSubscriptionScreenState();
}

class _BuyerSubscriptionScreenState extends State<BuyerSubscriptionScreen> {
  late final BuyerSubscriptionService _service = widget.service ?? buyerSubscriptionService;
  bool _isCancelling = false;

  @override
  void initState() {
    super.initState();
    _service.addListener(_onChanged);
    // Always show the server's current view, e.g. a request approved since.
    WidgetsBinding.instance.addPostFrameCallback((_) => _service.refresh());
  }

  @override
  void dispose() {
    _service.removeListener(_onChanged);
    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  // ============================================================
  // ACTIONS
  // ============================================================

  Future<void> _openPayment(BuyerPlan plan) async {
    final state = _service.state;
    final account = state?.paymentAccount;
    if (account == null) {
      ScaffoldMessenger.of(context).showAppSnackBar(
        SnackBar(
          content: Text(l10n.subscriptionPaymentsAreNotAvailableRight),
          backgroundColor: AppColors.error,
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    final submitted = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => BuyerSubscriptionPaymentScreen(
          plan: plan,
          account: account,
          isUpgrade: plan.action == BuyerPlan.actionUpgrade,
          service: _service,
        ),
      ),
    );
    if (submitted != true) {
      // Nothing sent, but the state may have changed elsewhere.
      await _service.refresh();
    }
  }

  Future<void> _cancelPending(BuyerSubscriptionRequest request) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: AppColors.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.lg)),
        title: Text(
          l10n.cancelRequest,
          style: context.text.titleLarge!.copyWith(color: AppColors.primaryGreen),
        ),
        content: Text(
          l10n.yourRequestWillBeWithdrawnAnd(request.planName),
          style: context.text.bodyMedium,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(l10n.keepRequest,
                style: TextStyle(color: AppColors.secondaryText, fontWeight: FontWeight.w600)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(l10n.cancelRequest2,
                style: TextStyle(color: AppColors.error, fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _isCancelling = true);
    String message = l10n.subscriptionRequestCancelled;
    bool ok = true;
    try {
      await _service.cancelPendingRequest();
    } on ApiException catch (e) {
      message = e.message;
      ok = false;
    } catch (_) {
      message = l10n.couldNotCancelTheRequestPlease;
      ok = false;
    }
    if (!mounted) return;
    setState(() => _isCancelling = false);
    ScaffoldMessenger.of(context).showAppSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: ok ? AppColors.primaryGreen : AppColors.error,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  // ============================================================
  // BUILD
  // ============================================================

  @override
  Widget build(BuildContext context) {
    final state = _service.state;

    return Scaffold(
      backgroundColor: AppColors.primaryBackground,
      body: SafeArea(
        child: Column(
          children: [
            _buildAppBar(),
            Expanded(
              child: RefreshIndicator(
                color: AppColors.primaryGreen,
                onRefresh: _service.refresh,
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final width = constraints.maxWidth;
                    final isWide = width >= 650;
                    return SingleChildScrollView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: EdgeInsets.symmetric(horizontal: isWide ? AppSpace.xl : AppSpace.lg, vertical: AppSpace.xl),
                      child: Center(
                        child: ConstrainedBox(
                          constraints: BoxConstraints(maxWidth: isWide ? 960 : 540),
                          child: state == null
                              ? (_service.error != null && !_service.isLoading
                                  ? _buildLoadError()
                                  : const _BuyerSubscriptionSkeleton())
                              : _buildContent(state, isWide: width >= 860),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildAppBar() {
    return Container(
      height: 58,
      width: double.infinity,
      decoration: BoxDecoration(
        color: AppColors.surface,
        border: Border(bottom: BorderSide(color: AppColors.border, width: 1)),
      ),
      child: Row(
        children: [
          const SizedBox(width: AppSpace.xs),
          IconButton(
            onPressed: () => Navigator.of(context).pop(),
            tooltip: l10n.back,
            icon: Icon(Icons.arrow_back_rounded, size: 26, color: AppColors.primaryGreen),
          ),
          const SizedBox(width: AppSpace.xs),
          Expanded(
            child: Text(
              l10n.subscription,
              style: context.text.titleLarge!.copyWith(color: AppColors.primaryGreen),
            ),
          ),
          IconButton(
            tooltip: l10n.refresh,
            onPressed: _service.isLoading ? null : _service.refresh,
            icon: _service.isLoading
                ? SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.primaryGreen),
                  )
                : Icon(Icons.refresh_rounded, color: AppColors.primaryGreen),
          ),
          const SizedBox(width: AppSpace.xs),
        ],
      ),
    );
  }

  Widget _buildLoadError() {
    return Padding(
      padding: const EdgeInsets.only(top: 60),
      child: Column(
        children: [
          Icon(Icons.cloud_off_rounded, size: 56, color: AppColors.secondaryText),
          const SizedBox(height: AppSpace.md),
          Text(
            _service.error ?? l10n.couldNotLoadYourSubscription,
            textAlign: TextAlign.center,
            style: context.text.bodyMedium,
          ),
          const SizedBox(height: AppSpace.lg),
          ElevatedButton(
            onPressed: _service.refresh,
            child: Text(l10n.tryAgain2),
          ),
        ],
      ),
    );
  }

  Widget _buildContent(BuyerSubscriptionState state, {required bool isWide}) {
    final pending = state.pendingRequest;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (state.status != BuyerSubscriptionState.statusNone) ...[
          _StatusBanner(state: state),
          const SizedBox(height: AppSpace.lg),
        ],
        _buildCurrentPlanCard(state),
        if (pending != null) ...[
          const SizedBox(height: AppSpace.lg),
          _buildPendingCard(pending),
        ],
        const SizedBox(height: AppSpace.xl),
        Text(
          l10n.availablePlans,
          style: context.text.titleMedium,
        ),
        const SizedBox(height: AppSpace.md),
        if (state.plans.isEmpty)
          Text(
            l10n.noPlansAreAvailableRightNow,
            style: TextStyle(fontSize: AppTextSize.body, color: AppColors.secondaryText),
          )
        else if (isWide)
          Wrap(
            spacing: 16,
            runSpacing: 16,
            children: [
              for (final plan in state.plans)
                SizedBox(width: (960 - 16) / 2, child: _buildPlanCard(plan)),
            ],
          )
        else
          Column(
            children: [
              for (final plan in state.plans) ...[
                _buildPlanCard(plan),
                const SizedBox(height: AppSpace.lg),
              ],
            ],
          ),
        if (state.paymentAccount == null && state.plans.any((p) => p.canRequest))
          Padding(
            padding: const EdgeInsets.only(top: AppSpace.sm),
            child: Text(
              l10n.subscriptionPaymentsAreNotBeingAccepted,
              style: TextStyle(fontSize: AppTextSize.small, color: AppColors.warning),
            ),
          ),
      ],
    );
  }

  // ============================================================
  // CURRENT PLAN
  // ============================================================

  Widget _buildCurrentPlanCard(BuyerSubscriptionState state) {
    final plan = state.currentPlan;
    final statusLabel = switch (state.status) {
      BuyerSubscriptionState.statusActive => l10n.active,
      BuyerSubscriptionState.statusPending => l10n.pendingApproval,
      BuyerSubscriptionState.statusRejected => l10n.rejected2,
      BuyerSubscriptionState.statusExpired => l10n.expired,
      BuyerSubscriptionState.statusCancelled => l10n.cancelled2,
      _ => plan?.isFree == true ? l10n.free : l10n.noSubscription,
    };
    final chipColor = switch (state.status) {
      BuyerSubscriptionState.statusActive => AppColors.primaryGreen,
      BuyerSubscriptionState.statusPending => AppColors.warning,
      BuyerSubscriptionState.statusRejected => AppColors.error,
      _ => AppColors.secondaryText,
    };

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(AppSpace.lg),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: state.isActive ? AppColors.brightAccent : AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(l10n.currentPlan, style: context.text.bodySmall),
          const SizedBox(height: AppSpace.xxs),
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 6,
            children: [
              Text(
                (plan?.name ?? l10n.free2).toUpperCase(),
                style: context.text.titleLarge!.copyWith(color: AppColors.primaryGreen),
              ),
              _Chip(label: statusLabel, color: chipColor),
              if (state.badge != null)
                _Chip(label: state.badge!, color: AppColors.warning, icon: Icons.workspace_premium_rounded),
            ],
          ),
          if (plan != null) ...[
            const SizedBox(height: AppSpace.sm),
            Text(
              plan.isFree ? l10n.freeForever(plan.priceLabel) : '${plan.priceLabel} ${plan.termLabel}',
              style: context.text.titleSmall,
            ),
          ],
          if (state.isActive && state.expiresAt != null)
            Padding(
              padding: const EdgeInsets.only(top: AppSpace.xs),
              child: Text(
                l10n.activeUntil(formatSubscriptionDate(state.expiresAt!)),
                style: TextStyle(fontSize: AppTextSize.small, color: AppColors.primaryText),
              ),
            )
          else if (state.status == BuyerSubscriptionState.statusExpired && state.lastEndDate != null)
            Padding(
              padding: const EdgeInsets.only(top: AppSpace.xs),
              child: Text(
                l10n.expiredOn(state.subscriptionPlan?.name ?? l10n.yourPlan, formatSubscriptionDate(state.lastEndDate!)),
                style: context.text.bodySmall,
              ),
            ),
        ],
      ),
    );
  }

  // ============================================================
  // PENDING REQUEST
  // ============================================================

  Widget _buildPendingCard(BuyerSubscriptionRequest request) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(AppSpace.lg),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: AppColors.warning.withValues(alpha: 0.5)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.hourglass_top_rounded, color: AppColors.warning, size: 20),
              const SizedBox(width: AppSpace.sm),
              Expanded(
                child: Text(
                  l10n.paymentUnderReview,
                  style: TextStyle(fontSize: AppTextSize.body, fontWeight: FontWeight.bold, color: AppColors.primaryText),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpace.md),
          _InfoRow(label: l10n.plan, value: request.planName),
          _InfoRow(label: l10n.amount, value: formatPeso(request.price)),
          if (request.submittedAt != null)
            _InfoRow(label: l10n.submitted, value: formatSubscriptionDate(request.submittedAt!)),
          if (request.paymentReference.isNotEmpty)
            _InfoRow(label: l10n.referenceNo, value: request.paymentReference),
          _InfoRow(label: l10n.receipt, value: request.hasReceipt ? l10n.uploaded : l10n.missing),
          const SizedBox(height: AppSpace.md),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton(
              onPressed: _isCancelling ? null : () => _cancelPending(request),
              style: OutlinedButton.styleFrom(
                foregroundColor: AppColors.error,
                side: BorderSide(color: AppColors.error.withValues(alpha: 0.6)),
              ),
              child: _isCancelling
                  ? SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.error),
                    )
                  : Text(l10n.cancelRequest2, style: TextStyle(fontWeight: FontWeight.w700)),
            ),
          ),
        ],
      ),
    );
  }

  // ============================================================
  // PLAN CARD
  // ============================================================

  Widget _buildPlanCard(BuyerPlan plan) {
    final isCurrent = plan.action == BuyerPlan.actionCurrent;
    return Entrance(
      stagger: true,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(AppSpace.xl),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(AppRadius.lg),
          border: Border.all(
            color: isCurrent ? AppColors.brightAccent : (plan.isFree ? AppColors.border : AppColors.primaryGreen),
            width: isCurrent || !plan.isFree ? 1.8 : 1,
          ),
          boxShadow: [
            BoxShadow(
              color: AppColors.shadow.withValues(alpha: 0.035),
              blurRadius: 10,
              offset: const Offset(0, 3),
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    plan.name,
                    style: context.text.titleLarge!.copyWith(color: AppColors.primaryGreen),
                  ),
                ),
                if (plan.badge != null)
                  _Chip(label: plan.badge!, color: AppColors.warning, icon: Icons.workspace_premium_rounded),
              ],
            ),
            if (plan.description.isNotEmpty) ...[
              const SizedBox(height: AppSpace.sm),
              Text(plan.description, style: context.text.bodySmall),
            ],
            const SizedBox(height: AppSpace.lg),
            Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Text(
                  plan.priceLabel,
                  style: TextStyle(fontSize: AppTextSize.display, fontWeight: FontWeight.bold, color: AppColors.primaryText),
                ),
                Flexible(
                  child: Text(
                    ' ${plan.termLabel}',
                    style: TextStyle(fontSize: AppTextSize.body, color: AppColors.secondaryText, fontWeight: FontWeight.w500),
                  ),
                ),
              ],
            ),
            if (plan.benefits.isNotEmpty) ...[
              const SizedBox(height: AppSpace.lg),
              Divider(height: 1, color: AppColors.border),
              const SizedBox(height: AppSpace.lg),
              for (final benefit in plan.benefits)
                Padding(
                  padding: const EdgeInsets.only(bottom: AppSpace.md),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(Icons.check_circle_rounded, size: 17, color: AppColors.brightAccent),
                      const SizedBox(width: AppSpace.sm),
                      Expanded(
                        child: Text(
                          benefit,
                          style: TextStyle(fontSize: AppTextSize.body, color: AppColors.primaryText, height: 1.3),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
            const SizedBox(height: AppSpace.md),
            _buildPlanButton(plan),
          ],
        ),
      ),
    );
  }

  Widget _buildPlanButton(BuyerPlan plan) {
    switch (plan.action) {
      case BuyerPlan.actionCurrent:
        return _StaticButton(
          label: plan.isFree ? l10n.currentPlan2 : l10n.active2,
          icon: Icons.check_rounded,
          color: AppColors.primaryGreen,
          background: AppColors.elevatedSurface,
        );
      case BuyerPlan.actionPending:
        return _StaticButton(
          label: l10n.pendingApproval2,
          icon: Icons.hourglass_top_rounded,
          color: AppColors.warning,
          background: AppColors.warningSoft,
        );
      case BuyerPlan.actionSubscribe:
      case BuyerPlan.actionUpgrade:
        final label = plan.action == BuyerPlan.actionUpgrade ? l10n.upgradeTo(plan.name) : l10n.subscribe;
        return SizedBox(
          width: double.infinity,
          child: PressScale(
            child: ElevatedButton(
              onPressed: () => _openPayment(plan),
              child: Text(label, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: AppTextSize.body)),
            ),
          ),
        );
      default:
        // Free while a paid plan is active, or another plan while one is pending.
        return const SizedBox.shrink();
    }
  }
}

// ============================================================
// SHARED PIECES
// ============================================================

List<String> get _months => [l10n.monthJan, l10n.monthFeb, l10n.monthMar, l10n.monthApr, l10n.monthMay, l10n.monthJun, l10n.monthJul, l10n.monthAug, l10n.monthSep, l10n.monthOct, l10n.monthNov, l10n.monthDec];

String formatSubscriptionDate(DateTime date) {
  final local = date.toLocal();
  return '${_months[local.month - 1]} ${local.day}, ${local.year}';
}

class _StatusBanner extends StatelessWidget {
  final BuyerSubscriptionState state;

  const _StatusBanner({required this.state});

  @override
  Widget build(BuildContext context) {
    late final IconData icon;
    late final Color accent;
    late final Color background;
    late final String title;
    final lines = <String>[];

    switch (state.status) {
      case BuyerSubscriptionState.statusPending:
        icon = Icons.hourglass_top_rounded;
        accent = AppColors.warning;
        background = AppColors.warningSoft;
        title = l10n.pendingApproval2;
        lines.add(l10n.weReceivedYourPaymentReceiptAn);
        lines.add(l10n.yourPlanActivatesOnceItIs);
        break;
      case BuyerSubscriptionState.statusActive:
        icon = Icons.verified_rounded;
        accent = AppColors.primaryGreen;
        background = AppColors.elevatedSurface;
        title = l10n.active3(state.currentPlan?.name ?? l10n.subscription);
        if (state.expiresAt != null) lines.add(l10n.activeUntil2(formatSubscriptionDate(state.expiresAt!)));
        final upgrade = state.pendingRequest;
        if (upgrade != null) lines.add(l10n.yourRequestIsWaitingForAdmin(upgrade.planName));
        break;
      case BuyerSubscriptionState.statusRejected:
        icon = Icons.cancel_outlined;
        accent = AppColors.error;
        background = AppColors.errorSoft;
        title = l10n.requestNotApproved;
        lines.add(l10n.yourSubscriptionRequestWasNotApproved(state.latestRequest?.planName ?? '').replaceAll('  ', ' '));
        if (state.rejectionReason != null) lines.add(l10n.reason(state.rejectionReason));
        lines.add(l10n.youCanSubmitANewRequest);
        break;
      case BuyerSubscriptionState.statusExpired:
        icon = Icons.event_busy_rounded;
        accent = AppColors.secondaryText;
        background = AppColors.elevatedSurface;
        title = l10n.subscriptionExpired;
        lines.add(l10n.yourHasExpiredSubscribeAgainTo(state.subscriptionPlan?.name ?? l10n.plan.toLowerCase()));
        break;
      default:
        icon = Icons.info_outline_rounded;
        accent = AppColors.secondaryText;
        background = AppColors.elevatedSurface;
        title = l10n.subscriptionCancelled;
        lines.add(l10n.youAreOnTheFreePlan);
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(AppSpace.lg),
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
                Text(title, style: TextStyle(fontSize: AppTextSize.body, fontWeight: FontWeight.bold, color: accent)),
                const SizedBox(height: AppSpace.xs),
                for (final line in lines)
                  Padding(
                    padding: const EdgeInsets.only(top: AppSpace.xxs),
                    child: Text(line, style: TextStyle(fontSize: AppTextSize.small, color: AppColors.primaryText, height: 1.35)),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Chip extends StatelessWidget {
  final String label;
  final Color color;
  final IconData? icon;

  const _Chip({required this.label, required this.color, this.icon});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: AppSpace.sm, vertical: AppSpace.xs),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(AppRadius.xl),
        border: Border.all(color: color.withValues(alpha: 0.5)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 14, color: color),
            const SizedBox(width: AppSpace.xs),
          ],
          Flexible(
            child: Text(
              label,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: AppTextSize.caption, fontWeight: FontWeight.w800, color: color),
            ),
          ),
        ],
      ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  final String label;
  final String value;

  const _InfoRow({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpace.xs),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 110,
            child: Text(label, style: context.text.bodySmall),
          ),
          Expanded(
            child: Text(
              value,
              style: TextStyle(fontSize: AppTextSize.small, color: AppColors.primaryText, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }
}

class _StaticButton extends StatelessWidget {
  final String label;
  final IconData icon;
  final Color color;
  final Color background;

  const _StaticButton({required this.label, required this.icon, required this.color, required this.background});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      height: 46,
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: color.withValues(alpha: 0.6), width: 1.2),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, size: 17, color: color),
          const SizedBox(width: AppSpace.sm),
          Flexible(
            child: Text(
              label,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: color, fontWeight: FontWeight.bold, fontSize: AppTextSize.body),
            ),
          ),
        ],
      ),
    );
  }
}

class _BuyerSubscriptionSkeleton extends StatelessWidget {
  const _BuyerSubscriptionSkeleton();

  @override
  Widget build(BuildContext context) {
    Widget card(int lines) => Container(
          width: double.infinity,
          padding: const EdgeInsets.all(AppSpace.lg),
          margin: const EdgeInsets.only(bottom: AppSpace.lg),
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(AppRadius.lg),
            border: Border.all(color: AppColors.border),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SkeletonText(width: 90, fontSize: AppTextSize.small),
              const SizedBox(height: AppSpace.sm),
              const SkeletonText(width: 160, fontSize: AppTextSize.title),
              const SizedBox(height: AppSpace.md),
              SkeletonText(lines: lines, fontSize: AppTextSize.body),
            ],
          ),
        );

    return SkeletonShimmer(
      semanticLabel: l10n.loadingSubscription,
      child: Column(
        children: [
          card(2),
          const SizedBox(height: AppSpace.md),
          card(5),
          card(5),
        ],
      ),
    );
  }
}
