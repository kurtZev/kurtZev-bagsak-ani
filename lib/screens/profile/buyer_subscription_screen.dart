import 'package:flutter/material.dart';

import '../../services/api_service.dart';
import '../../services/buyer_subscription_service.dart';
import '../../theme/app_colors.dart';
import '../../widgets/app_snackbar.dart';
import '../../widgets/motion.dart';
import '../../widgets/skeleton/skeleton.dart';
import 'buyer_subscription_payment_screen.dart';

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
          content: const Text('Subscription payments are not available right now. Please try again later.'),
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
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(
          'Cancel request?',
          style: TextStyle(color: AppColors.primaryGreen, fontWeight: FontWeight.bold, fontSize: 18),
        ),
        content: Text(
          'Your ${request.planName} request will be withdrawn and will not be reviewed. '
          'If you already paid, contact support before cancelling.',
          style: TextStyle(color: AppColors.primaryText, fontSize: 14),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text('Keep request',
                style: TextStyle(color: AppColors.secondaryText, fontWeight: FontWeight.w600)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text('Cancel request',
                style: TextStyle(color: AppColors.error, fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _isCancelling = true);
    String message = 'Subscription request cancelled.';
    bool ok = true;
    try {
      await _service.cancelPendingRequest();
    } on ApiException catch (e) {
      message = e.message;
      ok = false;
    } catch (_) {
      message = 'Could not cancel the request. Please try again.';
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
                      physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
                      padding: EdgeInsets.symmetric(horizontal: isWide ? 24 : 16, vertical: 20),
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
          const SizedBox(width: 4),
          IconButton(
            onPressed: () => Navigator.of(context).pop(),
            tooltip: 'Back',
            icon: Icon(Icons.arrow_back_rounded, size: 26, color: AppColors.primaryGreen),
          ),
          const SizedBox(width: 5),
          Expanded(
            child: Text(
              'Subscription',
              style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700, color: AppColors.primaryGreen),
            ),
          ),
          IconButton(
            tooltip: 'Refresh',
            onPressed: _service.isLoading ? null : _service.refresh,
            icon: _service.isLoading
                ? SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.primaryGreen),
                  )
                : Icon(Icons.refresh_rounded, color: AppColors.primaryGreen),
          ),
          const SizedBox(width: 4),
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
          const SizedBox(height: 12),
          Text(
            _service.error ?? 'Could not load your subscription.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 15, color: AppColors.primaryText),
          ),
          const SizedBox(height: 16),
          ElevatedButton(
            onPressed: _service.refresh,
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.primaryGreen,
              foregroundColor: AppColors.onPrimary,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
            child: const Text('Try again'),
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
          const SizedBox(height: 16),
        ],
        _buildCurrentPlanCard(state),
        if (pending != null) ...[
          const SizedBox(height: 16),
          _buildPendingCard(pending),
        ],
        const SizedBox(height: 26),
        Text(
          'Available plans',
          style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: AppColors.primaryText),
        ),
        const SizedBox(height: 12),
        if (state.plans.isEmpty)
          Text(
            'No plans are available right now.',
            style: TextStyle(fontSize: 14, color: AppColors.secondaryText),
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
                const SizedBox(height: 16),
              ],
            ],
          ),
        if (state.paymentAccount == null && state.plans.any((p) => p.canRequest))
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              'Subscription payments are not being accepted right now. Please check back later.',
              style: TextStyle(fontSize: 13, color: AppColors.warning),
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
      BuyerSubscriptionState.statusActive => 'ACTIVE',
      BuyerSubscriptionState.statusPending => 'PENDING APPROVAL',
      BuyerSubscriptionState.statusRejected => 'REJECTED',
      BuyerSubscriptionState.statusExpired => 'EXPIRED',
      BuyerSubscriptionState.statusCancelled => 'CANCELLED',
      _ => plan?.isFree == true ? 'FREE' : 'NO SUBSCRIPTION',
    };
    final chipColor = switch (state.status) {
      BuyerSubscriptionState.statusActive => AppColors.primaryGreen,
      BuyerSubscriptionState.statusPending => AppColors.warning,
      BuyerSubscriptionState.statusRejected => AppColors.error,
      _ => AppColors.secondaryText,
    };

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: state.isActive ? AppColors.brightAccent : AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Current plan', style: TextStyle(fontSize: 13, color: AppColors.secondaryText)),
          const SizedBox(height: 2),
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 6,
            children: [
              Text(
                (plan?.name ?? 'Free').toUpperCase(),
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: AppColors.primaryGreen),
              ),
              _Chip(label: statusLabel, color: chipColor),
              if (state.badge != null)
                _Chip(label: state.badge!, color: AppColors.warning, icon: Icons.workspace_premium_rounded),
            ],
          ),
          if (plan != null) ...[
            const SizedBox(height: 6),
            Text(
              plan.isFree ? '${plan.priceLabel} · free forever' : '${plan.priceLabel} ${plan.termLabel}',
              style: TextStyle(fontSize: 14, color: AppColors.primaryText, fontWeight: FontWeight.w600),
            ),
          ],
          if (state.isActive && state.expiresAt != null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                'Active until ${formatSubscriptionDate(state.expiresAt!)}',
                style: TextStyle(fontSize: 13.5, color: AppColors.primaryText),
              ),
            )
          else if (state.status == BuyerSubscriptionState.statusExpired && state.lastEndDate != null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                '${state.subscriptionPlan?.name ?? 'Your plan'} expired on ${formatSubscriptionDate(state.lastEndDate!)}',
                style: TextStyle(fontSize: 13.5, color: AppColors.secondaryText),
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
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.warning.withValues(alpha: 0.5)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.hourglass_top_rounded, color: AppColors.warning, size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Payment under review',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: AppColors.primaryText),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          _InfoRow(label: 'Plan', value: request.planName),
          _InfoRow(label: 'Amount', value: '₱${request.price.toStringAsFixed(2)}'),
          if (request.submittedAt != null)
            _InfoRow(label: 'Submitted', value: formatSubscriptionDate(request.submittedAt!)),
          if (request.paymentReference.isNotEmpty)
            _InfoRow(label: 'Reference no.', value: request.paymentReference),
          _InfoRow(label: 'Receipt', value: request.hasReceipt ? 'Uploaded' : 'Missing'),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            height: 44,
            child: OutlinedButton(
              onPressed: _isCancelling ? null : () => _cancelPending(request),
              style: OutlinedButton.styleFrom(
                foregroundColor: AppColors.error,
                side: BorderSide(color: AppColors.error.withValues(alpha: 0.6)),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
              child: _isCancelling
                  ? SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.error),
                    )
                  : const Text('Cancel request', style: TextStyle(fontWeight: FontWeight.w700)),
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
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(16),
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
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: AppColors.primaryGreen),
                  ),
                ),
                if (plan.badge != null)
                  _Chip(label: plan.badge!, color: AppColors.warning, icon: Icons.workspace_premium_rounded),
              ],
            ),
            if (plan.description.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(plan.description, style: TextStyle(fontSize: 13, color: AppColors.secondaryText)),
            ],
            const SizedBox(height: 14),
            Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Text(
                  plan.priceLabel,
                  style: TextStyle(fontSize: 28, fontWeight: FontWeight.bold, color: AppColors.primaryText),
                ),
                Flexible(
                  child: Text(
                    ' ${plan.termLabel}',
                    style: TextStyle(fontSize: 14, color: AppColors.secondaryText, fontWeight: FontWeight.w500),
                  ),
                ),
              ],
            ),
            if (plan.benefits.isNotEmpty) ...[
              const SizedBox(height: 16),
              Divider(height: 1, color: AppColors.border),
              const SizedBox(height: 16),
              for (final benefit in plan.benefits)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(Icons.check_circle_rounded, size: 17, color: AppColors.brightAccent),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          benefit,
                          style: TextStyle(fontSize: 14, color: AppColors.primaryText, height: 1.3),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
            const SizedBox(height: 12),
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
          label: plan.isFree ? 'Current Plan' : 'Active',
          icon: Icons.check_rounded,
          color: AppColors.primaryGreen,
          background: AppColors.elevatedSurface,
        );
      case BuyerPlan.actionPending:
        return _StaticButton(
          label: 'Pending Approval',
          icon: Icons.hourglass_top_rounded,
          color: AppColors.warning,
          background: AppColors.warningSoft,
        );
      case BuyerPlan.actionSubscribe:
      case BuyerPlan.actionUpgrade:
        final label = plan.action == BuyerPlan.actionUpgrade ? 'Upgrade to ${plan.name}' : 'Subscribe';
        return SizedBox(
          width: double.infinity,
          height: 46,
          child: PressScale(
            child: ElevatedButton(
              onPressed: () => _openPayment(plan),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.primaryGreen,
                foregroundColor: AppColors.onPrimary,
                elevation: 0,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(13)),
              ),
              child: Text(label, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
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

const List<String> _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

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
        title = 'Pending Approval';
        lines.add('We received your payment receipt. An admin will review it shortly.');
        lines.add('Your plan activates once it is approved.');
        break;
      case BuyerSubscriptionState.statusActive:
        icon = Icons.verified_rounded;
        accent = AppColors.primaryGreen;
        background = AppColors.elevatedSurface;
        title = '${state.currentPlan?.name ?? 'Subscription'} Active';
        if (state.expiresAt != null) lines.add('Active until ${formatSubscriptionDate(state.expiresAt!)}.');
        final upgrade = state.pendingRequest;
        if (upgrade != null) lines.add('Your ${upgrade.planName} request is waiting for admin approval.');
        break;
      case BuyerSubscriptionState.statusRejected:
        icon = Icons.cancel_outlined;
        accent = AppColors.error;
        background = AppColors.errorSoft;
        title = 'Request Not Approved';
        lines.add('Your ${state.latestRequest?.planName ?? ''} subscription request was not approved.'.replaceAll('  ', ' '));
        if (state.rejectionReason != null) lines.add('Reason: ${state.rejectionReason}');
        lines.add('You can submit a new request below.');
        break;
      case BuyerSubscriptionState.statusExpired:
        icon = Icons.event_busy_rounded;
        accent = AppColors.secondaryText;
        background = AppColors.elevatedSurface;
        title = 'Subscription Expired';
        lines.add('Your ${state.subscriptionPlan?.name ?? 'plan'} has expired. Subscribe again to restore it.');
        break;
      default:
        icon = Icons.info_outline_rounded;
        accent = AppColors.secondaryText;
        background = AppColors.elevatedSurface;
        title = 'Subscription Cancelled';
        lines.add('You are on the free plan. You can subscribe again anytime.');
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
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
                Text(title, style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: accent)),
                const SizedBox(height: 4),
                for (final line in lines)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(line, style: TextStyle(fontSize: 13.5, color: AppColors.primaryText, height: 1.35)),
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
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withValues(alpha: 0.5)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 14, color: color),
            const SizedBox(width: 4),
          ],
          Flexible(
            child: Text(
              label,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: color),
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
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 110,
            child: Text(label, style: TextStyle(fontSize: 13.5, color: AppColors.secondaryText)),
          ),
          Expanded(
            child: Text(
              value,
              style: TextStyle(fontSize: 13.5, color: AppColors.primaryText, fontWeight: FontWeight.w600),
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
        borderRadius: BorderRadius.circular(13),
        border: Border.all(color: color.withValues(alpha: 0.6), width: 1.2),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, size: 17, color: color),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              label,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: color, fontWeight: FontWeight.bold, fontSize: 14),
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
          padding: const EdgeInsets.all(16),
          margin: const EdgeInsets.only(bottom: 16),
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: AppColors.border),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SkeletonText(width: 90, fontSize: 13),
              const SizedBox(height: 8),
              const SkeletonText(width: 160, fontSize: 20),
              const SizedBox(height: 12),
              SkeletonText(lines: lines, fontSize: 14),
            ],
          ),
        );

    return SkeletonShimmer(
      semanticLabel: 'Loading subscription',
      child: Column(
        children: [
          card(2),
          const SizedBox(height: 10),
          card(5),
          card(5),
        ],
      ),
    );
  }
}
