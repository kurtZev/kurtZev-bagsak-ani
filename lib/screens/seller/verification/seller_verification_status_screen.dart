import 'package:flutter/material.dart';

import '../../../services/seller_verification_service.dart';
import '../../../theme/app_colors.dart';
import '../../support/help_center_screen.dart';
import 'verification_intro_screen.dart';
import 'verification_widgets.dart';

import 'package:bagsak_ani/theme/app_tokens.dart';
import 'package:bagsak_ani/localization/l10n.dart';
/// Where the seller's identity verification stands, and the way into it.
///
/// Not verified -> In progress -> Pending admin review -> Verified, or
/// Resubmission required / Rejected. Every state is the backend's.
class SellerVerificationStatusScreen extends StatefulWidget {
  final VerificationFlow? flow;

  const SellerVerificationStatusScreen({super.key, this.flow});

  @override
  State<SellerVerificationStatusScreen> createState() => _SellerVerificationStatusScreenState();
}

class _SellerVerificationStatusScreenState extends State<SellerVerificationStatusScreen> {
  late final VerificationFlow _flow = widget.flow ?? VerificationFlow.standard();
  SellerVerificationState? _state;
  String? _error;
  bool _loading = true;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final state = await _flow.service.loadStatus();
      if (!mounted) return;
      setState(() {
        _state = state;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = verificationErrorMessage(e);
        _loading = false;
      });
    }
  }

  Future<void> _open(Widget screen) async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => screen));
    if (mounted) await _load();
  }

  Future<void> _continue() async {
    final current = _state;
    if (current == null) return;
    var state = current;
    if (state.verification?.currentStep == SellerVerificationState.stepMobile) {
      // Started while the mobile step was on: the backend moves it on.
      try {
        state = await _flow.service.start();
      } catch (_) {
        // Fall through to the screen for the step we already know.
      }
      if (!mounted) return;
      setState(() => _state = state);
    }
    final screen = screenForCurrentStep(state, _flow);
    if (screen != null) await _open(screen);
  }

  Future<void> _startOver() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: Text(l10n.startOver, style: TextStyle(color: AppColors.primaryGreen, fontWeight: FontWeight.bold)),
        content: Text(
          l10n.yourIdPhotoAndSelfieFor,
          style: TextStyle(color: AppColors.primaryText, fontSize: AppTextSize.body, height: 1.4),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(l10n.cancel, style: TextStyle(color: AppColors.secondaryText)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(l10n.startOver2, style: TextStyle(color: AppColors.primaryGreen, fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _busy = true);
    try {
      final state = await _flow.service.start(restart: true);
      if (!mounted) return;
      setState(() {
        _state = state;
        _busy = false;
      });
      await _continue();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = verificationErrorMessage(e);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return VerificationScaffold(
      title: l10n.sellerVerification,
      child: _loading
          ? VerificationProcessingView(
              title: l10n.checkingYourVerification,
              message: l10n.oneMoment,
            )
          : _buildBody(),
    );
  }

  Widget _buildBody() {
    final state = _state;
    if (state == null) {
      return Column(
        children: [
          VerificationNotice(
            icon: Icons.wifi_off_rounded,
            title: l10n.couldNotLoadYourVerification,
            message: _error,
            tone: NoticeTone.error,
          ),
          const SizedBox(height: AppSpace.lg),
          VerificationPrimaryButton(label: l10n.tryAgain2, icon: Icons.refresh_rounded, onPressed: _load),
        ],
      );
    }

    final children = <Widget>[
      _StatusHeader(state: state),
      const SizedBox(height: AppSpace.lg),
      if (_error != null) ...[
        VerificationNotice(icon: Icons.error_outline_rounded, title: _error!, tone: NoticeTone.error),
        const SizedBox(height: AppSpace.lg),
      ],
    ];

    if (!state.isSeller) {
      children.add(VerificationNotice(
        icon: Icons.storefront_outlined,
        title: l10n.forSellersOnly,
        message: l10n.sellerVerificationIsAvailableOnceYour,
      ));
      return Column(children: children);
    }

    switch (state.status) {
      case SellerVerificationState.approved:
        children.addAll([
          VerificationChecklist(state: state),
          const SizedBox(height: AppSpace.lg),
          VerificationNotice(
            icon: Icons.verified_rounded,
            title: l10n.youAreAVerifiedSeller,
            message: l10n.buyersCanTrustThatBagsakaniChecked,
            tone: NoticeTone.success,
          ),
        ]);
      case SellerVerificationState.pendingReview:
        children.addAll([
          VerificationChecklist(state: state),
          const SizedBox(height: AppSpace.lg),
          VerificationNotice(
            icon: Icons.hourglass_top_rounded,
            title: l10n.waitingForAdminReview,
            message: l10n.allAutomatedChecksAreDoneWe,
          ),
        ]);
      case SellerVerificationState.inProgress:
        children.addAll([
          VerificationChecklist(state: state),
          const SizedBox(height: AppSpace.lg),
          if (!state.serviceAvailable) ...[
            _unavailableNotice(),
            const SizedBox(height: AppSpace.lg),
          ],
          VerificationPrimaryButton(
            key: const ValueKey('continue_verification'),
            label: l10n.continueVerification,
            icon: Icons.arrow_forward_rounded,
            onPressed: _busy || !state.serviceAvailable ? null : _continue,
          ),
          const SizedBox(height: AppSpace.md),
          TextButton(
            onPressed: _busy ? null : _startOver,
            child: Text(l10n.startOver2, style: TextStyle(fontSize: AppTextSize.body, color: AppColors.secondaryText)),
          ),
        ]);
      case SellerVerificationState.rejected:
        children.addAll([
          VerificationNotice(
            icon: Icons.cancel_outlined,
            title: l10n.sellerVerificationWasNotApproved,
            message: state.verification?.rejectionReason,
            tone: NoticeTone.error,
          ),
          const SizedBox(height: AppSpace.lg),
          VerificationSecondaryButton(
            label: l10n.contactSupport,
            icon: Icons.support_agent_rounded,
            onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const HelpCenterScreen())),
          ),
        ]);
      case SellerVerificationState.resubmissionRequired:
        children.addAll([
          VerificationNotice(
            icon: Icons.restart_alt_rounded,
            title: l10n.pleaseVerifyAgain,
            message: state.verification?.rejectionReason,
            tone: NoticeTone.warning,
          ),
          const SizedBox(height: AppSpace.lg),
          if (!state.serviceAvailable) ...[
            _unavailableNotice(),
            const SizedBox(height: AppSpace.lg),
          ],
          VerificationPrimaryButton(
            key: const ValueKey('start_verification'),
            label: l10n.verifyAgain,
            icon: Icons.arrow_forward_rounded,
            onPressed: state.serviceAvailable
                ? () => _open(VerificationIntroScreen(flow: _flow, state: state))
                : null,
          ),
        ]);
      default:
        children.addAll([
          Text(
            l10n.verifyYourIdentityToEarnThe,
            style: TextStyle(fontSize: AppTextSize.bodyLarge, color: AppColors.primaryText, height: 1.45),
          ),
          const SizedBox(height: AppSpace.lg),
          if (!state.serviceAvailable) ...[
            _unavailableNotice(),
            const SizedBox(height: AppSpace.lg),
          ],
          VerificationPrimaryButton(
            key: const ValueKey('start_verification'),
            label: l10n.startVerification,
            icon: Icons.arrow_forward_rounded,
            onPressed: state.serviceAvailable
                ? () => _open(VerificationIntroScreen(flow: _flow, state: state))
                : null,
          ),
        ]);
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children);
  }

  Widget _unavailableNotice() => VerificationNotice(
        icon: Icons.cloud_off_rounded,
        title: l10n.idVerificationIsNotAvailableRight,
        message: l10n.pleaseTryAgainLater,
        tone: NoticeTone.warning,
      );
}

class _StatusHeader extends StatelessWidget {
  final SellerVerificationState state;

  const _StatusHeader({required this.state});

  @override
  Widget build(BuildContext context) {
    final (IconData icon, String label, Color color) = switch (state.status) {
      SellerVerificationState.approved => (Icons.verified_rounded, l10n.verifiedSeller2, AppColors.success),
      SellerVerificationState.pendingReview => (Icons.hourglass_top_rounded, l10n.pendingAdminReview, AppColors.warning),
      SellerVerificationState.inProgress => (Icons.pending_actions_rounded, l10n.verificationInProgress, AppColors.primaryGreen),
      SellerVerificationState.resubmissionRequired => (Icons.restart_alt_rounded, l10n.resubmissionRequired, AppColors.warning),
      SellerVerificationState.rejected => (Icons.cancel_outlined, l10n.notApproved, AppColors.error),
      _ => (Icons.shield_outlined, l10n.notVerified, AppColors.secondaryText),
    };
    return Container(
      padding: const EdgeInsets.all(AppSpace.lg),
      decoration: BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.circular(AppRadius.lg)),
      child: Row(
        children: [
          Container(
            width: 52,
            height: 52,
            decoration: BoxDecoration(color: AppColors.elevatedSurface, shape: BoxShape.circle),
            child: Icon(icon, color: color, size: 30),
          ),
          const SizedBox(width: AppSpace.lg),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(l10n.status3, style: TextStyle(fontSize: AppTextSize.body, color: AppColors.secondaryText)),
                const SizedBox(height: AppSpace.xxs),
                Text(
                  label,
                  key: const ValueKey('verification_status_label'),
                  style: TextStyle(fontSize: AppTextSize.title, fontWeight: FontWeight.bold, color: color),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
