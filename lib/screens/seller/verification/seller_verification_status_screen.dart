import 'package:flutter/material.dart';

import '../../../services/seller_verification_service.dart';
import '../../../theme/app_colors.dart';
import '../../support/help_center_screen.dart';
import 'verification_intro_screen.dart';
import 'verification_widgets.dart';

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
    final state = _state;
    if (state == null) return;
    final screen = screenForCurrentStep(state, _flow);
    if (screen != null) await _open(screen);
  }

  Future<void> _startOver() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: Text('Start over?', style: TextStyle(color: AppColors.primaryGreen, fontWeight: FontWeight.bold)),
        content: Text(
          'Your ID photo, selfie and mobile number for this attempt will be cleared and you will begin again '
          'from the ID step.',
          style: TextStyle(color: AppColors.primaryText, fontSize: 15, height: 1.4),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text('Cancel', style: TextStyle(color: AppColors.secondaryText)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text('Start over', style: TextStyle(color: AppColors.primaryGreen, fontWeight: FontWeight.bold)),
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
      title: 'Seller Verification',
      child: _loading
          ? const VerificationProcessingView(
              title: 'Checking your verification…',
              message: 'One moment.',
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
            title: 'Could not load your verification',
            message: _error,
            tone: NoticeTone.error,
          ),
          const SizedBox(height: 16),
          VerificationPrimaryButton(label: 'Try again', icon: Icons.refresh_rounded, onPressed: _load),
        ],
      );
    }

    final children = <Widget>[
      _StatusHeader(state: state),
      const SizedBox(height: 14),
      if (_error != null) ...[
        VerificationNotice(icon: Icons.error_outline_rounded, title: _error!, tone: NoticeTone.error),
        const SizedBox(height: 14),
      ],
    ];

    if (!state.isSeller) {
      children.add(const VerificationNotice(
        icon: Icons.storefront_outlined,
        title: 'For sellers only',
        message: 'Seller verification is available once your seller application is active.',
      ));
      return Column(children: children);
    }

    switch (state.status) {
      case SellerVerificationState.approved:
        children.addAll([
          VerificationChecklist(state: state),
          const SizedBox(height: 14),
          const VerificationNotice(
            icon: Icons.verified_rounded,
            title: 'You are a Verified Seller',
            message: 'Buyers can trust that BagsakAni checked your identity.',
            tone: NoticeTone.success,
          ),
        ]);
      case SellerVerificationState.pendingReview:
        children.addAll([
          VerificationChecklist(state: state),
          const SizedBox(height: 14),
          const VerificationNotice(
            icon: Icons.hourglass_top_rounded,
            title: 'Waiting for admin review',
            message: 'All automated checks are done. We will notify you when a BagsakAni admin has reviewed '
                'your verification.',
          ),
        ]);
      case SellerVerificationState.inProgress:
        children.addAll([
          VerificationChecklist(state: state),
          const SizedBox(height: 18),
          if (!state.serviceAvailable) ...[
            _unavailableNotice(),
            const SizedBox(height: 14),
          ],
          VerificationPrimaryButton(
            key: const ValueKey('continue_verification'),
            label: 'Continue verification',
            icon: Icons.arrow_forward_rounded,
            onPressed: _busy || !state.serviceAvailable ? null : _continue,
          ),
          const SizedBox(height: 10),
          TextButton(
            onPressed: _busy ? null : _startOver,
            child: Text('Start over', style: TextStyle(fontSize: 15, color: AppColors.secondaryText)),
          ),
        ]);
      case SellerVerificationState.rejected:
        children.addAll([
          VerificationNotice(
            icon: Icons.cancel_outlined,
            title: 'Seller verification was not approved.',
            message: state.verification?.rejectionReason,
            tone: NoticeTone.error,
          ),
          const SizedBox(height: 18),
          VerificationSecondaryButton(
            label: 'Contact support',
            icon: Icons.support_agent_rounded,
            onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const HelpCenterScreen())),
          ),
        ]);
      case SellerVerificationState.resubmissionRequired:
        children.addAll([
          VerificationNotice(
            icon: Icons.restart_alt_rounded,
            title: 'Please verify again',
            message: state.verification?.rejectionReason,
            tone: NoticeTone.warning,
          ),
          const SizedBox(height: 18),
          if (!state.serviceAvailable) ...[
            _unavailableNotice(),
            const SizedBox(height: 14),
          ],
          VerificationPrimaryButton(
            key: const ValueKey('start_verification'),
            label: 'Verify again',
            icon: Icons.arrow_forward_rounded,
            onPressed: state.serviceAvailable
                ? () => _open(VerificationIntroScreen(flow: _flow, state: state))
                : null,
          ),
        ]);
      default:
        children.addAll([
          Text(
            'Verify your identity to earn the Verified Seller badge. It takes about 5 minutes.',
            style: TextStyle(fontSize: 16, color: AppColors.primaryText, height: 1.45),
          ),
          const SizedBox(height: 18),
          if (!state.serviceAvailable) ...[
            _unavailableNotice(),
            const SizedBox(height: 14),
          ],
          VerificationPrimaryButton(
            key: const ValueKey('start_verification'),
            label: 'Start verification',
            icon: Icons.arrow_forward_rounded,
            onPressed: state.serviceAvailable
                ? () => _open(VerificationIntroScreen(flow: _flow, state: state))
                : null,
          ),
        ]);
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children);
  }

  Widget _unavailableNotice() => const VerificationNotice(
        icon: Icons.cloud_off_rounded,
        title: 'ID verification is not available right now',
        message: 'Please try again later.',
        tone: NoticeTone.warning,
      );
}

class _StatusHeader extends StatelessWidget {
  final SellerVerificationState state;

  const _StatusHeader({required this.state});

  @override
  Widget build(BuildContext context) {
    final (IconData icon, String label, Color color) = switch (state.status) {
      SellerVerificationState.approved => (Icons.verified_rounded, '✓ Verified Seller', AppColors.success),
      SellerVerificationState.pendingReview => (Icons.hourglass_top_rounded, 'Pending admin review', AppColors.warning),
      SellerVerificationState.inProgress => (Icons.pending_actions_rounded, 'Verification in progress', AppColors.primaryGreen),
      SellerVerificationState.resubmissionRequired => (Icons.restart_alt_rounded, 'Resubmission required', AppColors.warning),
      SellerVerificationState.rejected => (Icons.cancel_outlined, 'Not approved', AppColors.error),
      _ => (Icons.shield_outlined, 'Not verified', AppColors.secondaryText),
    };
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.circular(14)),
      child: Row(
        children: [
          Container(
            width: 52,
            height: 52,
            decoration: BoxDecoration(color: AppColors.elevatedSurface, shape: BoxShape.circle),
            child: Icon(icon, color: color, size: 30),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Status', style: TextStyle(fontSize: 14, color: AppColors.secondaryText)),
                const SizedBox(height: 2),
                Text(
                  label,
                  key: const ValueKey('verification_status_label'),
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: color),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
