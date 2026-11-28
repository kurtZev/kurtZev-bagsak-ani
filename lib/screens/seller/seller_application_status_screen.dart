import 'package:flutter/material.dart';

import '../../services/api_service.dart';
import '../../services/auth_provider.dart';
import 'seller_dashboard_screen.dart';
import 'seller_registration_screen.dart';
import '../../theme/app_colors.dart';
import '../../widgets/motion.dart';

import 'package:bagsak_ani/theme/app_tokens.dart';
import 'package:bagsak_ani/utils/dates.dart';
import 'package:bagsak_ani/localization/l10n.dart';
/// The signed-in user's seller application, exactly as the backend reports it
/// (GET /api/seller/application-status/). Nothing here is guessed: if the
/// request fails the screen says so and offers Try again.
class SellerApplicationStatusScreen extends StatefulWidget {
  const SellerApplicationStatusScreen({super.key});

  @override
  State<SellerApplicationStatusScreen> createState() =>
      _SellerApplicationStatusScreenState();
}

class _SellerApplicationStatusScreenState
    extends State<SellerApplicationStatusScreen> {

  bool _isLoading = true;
  String? _loadError;
  bool _hasApplied = false;
  String _status = '';
  String _shopName = '';
  String _sellerTypeDisplay = '';
  String _rejectionReason = '';
  DateTime? _dateSubmitted;

  @override
  void initState() {
    super.initState();
    _fetchApplicationStatus();
  }

  Future<void> _fetchApplicationStatus() async {
    setState(() {
      _isLoading = true;
      _loadError = null;
    });

    try {
      final response = await apiService.get('/api/seller/application-status/');
      if (!mounted) return;
      if (response is! Map<String, dynamic>) {
        throw const FormatException('Unexpected response');
      }
      setState(() {
        _hasApplied = response['has_applied'] == true;
        _status = response['status']?.toString().toUpperCase() ?? '';
        _shopName = response['shop_name']?.toString() ?? '';
        _sellerTypeDisplay = response['seller_type_display']?.toString() ?? '';
        _rejectionReason = response['rejection_reason']?.toString() ?? '';
        _dateSubmitted = DateTime.tryParse(response['created_at']?.toString() ?? '')?.toLocal();
        _isLoading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loadError = l10n.couldNotLoadYourApplication;
        _isLoading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.primaryBackground,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 750),
            child: Column(
              children: [
                // APP BAR
                Container(
                  constraints: const BoxConstraints(minHeight: 60),
                  padding: const EdgeInsets.symmetric(horizontal: AppSpace.xs),
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    border: Border(bottom: BorderSide(color: AppColors.border)),
                  ),
                  child: Row(
                    children: [
                      IconButton(
                        tooltip: l10n.back,
                        onPressed: () => Navigator.maybePop(context),
                        icon: Icon(Icons.arrow_back_rounded, size: 26, color: AppColors.primaryGreen),
                      ),
                      SizedBox(width: AppSpace.xs),
                      Expanded(
                        child: Text(
                          l10n.sellerApplication,
                          style: context.text.titleLarge!.copyWith(color: AppColors.primaryGreen),
                        ),
                      ),
                    ],
                  ),
                ),

                Expanded(
                  child: _isLoading
                      ? Center(child: CircularProgressIndicator(color: AppColors.primaryGreen))
                      : RefreshIndicator(
                          color: AppColors.primaryGreen,
                          onRefresh: _fetchApplicationStatus,
                          child: ListView(
                            physics: const AlwaysScrollableScrollPhysics(),
                            padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.xl, AppSpace.lg, AppSpace.xl),
                            children: [
                              if (_loadError != null)
                                _buildErrorCard()
                              else if (!_hasApplied)
                                _buildNotAppliedCard()
                              else ...[
                                _buildStatusCard(),
                                SizedBox(height: AppSpace.xl),
                                _buildActionButton(),
                              ],
                            ],
                          ),
                        ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _card({required List<Widget> children}) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(AppSpace.xl),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(children: children),
    );
  }

  Widget _statusIcon(IconData icon, Color color, Color background) {
    return Container(
      width: 64,
      height: 64,
      decoration: BoxDecoration(color: background, shape: BoxShape.circle),
      child: Icon(icon, color: color, size: 36),
    );
  }

  Widget _buildErrorCard() {
    return _card(children: [
      _statusIcon(Icons.wifi_off_rounded, AppColors.warning, AppColors.warningSoft),
      SizedBox(height: AppSpace.md),
      Text(
        _loadError!,
        textAlign: TextAlign.center,
        style: context.text.titleMedium,
      ),
      SizedBox(height: AppSpace.lg),
      SizedBox(
        width: double.infinity,
        child: ElevatedButton.icon(
          onPressed: _fetchApplicationStatus,
          icon: const Icon(Icons.refresh_rounded),
          label: Text(l10n.tryAgain2),
        ),
      ),
    ]);
  }

  Widget _buildNotAppliedCard() {
    return _card(children: [
      _statusIcon(Icons.storefront_outlined, AppColors.primaryGreen, AppColors.elevatedSurface),
      SizedBox(height: AppSpace.md),
      Text(
        l10n.noApplicationYet,
        textAlign: TextAlign.center,
        style: context.text.titleLarge,
      ),
      SizedBox(height: AppSpace.lg),
      SizedBox(
        width: double.infinity,
        child: ElevatedButton.icon(
          onPressed: () {
            Navigator.pushReplacement(
              context,
              MaterialPageRoute(builder: (_) => const SellerRegistrationScreen()),
            );
          },
          icon: const Icon(Icons.edit_note_rounded),
          label: Text(l10n.applyToSell),
        ),
      ),
    ]);
  }

  Widget _buildStatusCard() {
    final isApproved = _status == 'APPROVED';
    final isRejected = _status == 'REJECTED';

    final String title;
    final Widget icon;
    if (isApproved) {
      title = l10n.approved;
      icon = _statusIcon(Icons.check_circle_rounded, AppColors.primaryGreen, AppColors.elevatedSurface);
    } else if (isRejected) {
      title = l10n.notApproved;
      icon = _statusIcon(Icons.cancel_rounded, AppColors.error, AppColors.errorSoft);
    } else {
      title = l10n.waitingForReview;
      icon = _statusIcon(Icons.hourglass_top_rounded, AppColors.warning, AppColors.warningSoft);
    }

    final date = _dateSubmitted;

    return _card(children: [
      icon,
      SizedBox(height: AppSpace.md),
      Text(
        title,
        textAlign: TextAlign.center,
        style: TextStyle(
          fontSize: AppTextSize.title,
          fontWeight: FontWeight.w700,
          color: isRejected ? AppColors.error : AppColors.primaryGreen,
        ),
      ),
      if (isRejected && _rejectionReason.trim().isNotEmpty) ...[
        SizedBox(height: AppSpace.sm),
        Text(
          l10n.reason(_rejectionReason.trim()),
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: AppTextSize.body, height: 1.4, color: AppColors.primaryText),
        ),
      ],
      SizedBox(height: AppSpace.lg),
      Divider(height: 1),
      SizedBox(height: AppSpace.md),
      if (_shopName.isNotEmpty) _detailRow(l10n.shop, _shopName),
      if (_sellerTypeDisplay.isNotEmpty) _detailRow(l10n.type, _sellerTypeDisplay),
      if (date != null) _detailRow(l10n.sentOn, formatDate(date)),
    ]);
  }

  Widget _detailRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpace.xs),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 80,
            child: Text(label, style: TextStyle(fontSize: AppTextSize.body, color: AppColors.secondaryText)),
          ),
          Expanded(
            child: Text(
              value,
              style: context.text.titleSmall,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildActionButton() {
    if (_status == 'APPROVED') {
      return SizedBox(
        width: double.infinity,
        child: ElevatedButton.icon(
          onPressed: () async {
            await authProvider.switchMode('seller');
            if (!mounted) return;
            Navigator.pushReplacement(
              context,
              FadeScalePageRoute(builder: (_) => const SellerDashboardScreen()),
            );
          },
          icon: const Icon(Icons.storefront_rounded),
          label: Text(l10n.goToSellerMode),
        ),
      );
    }

    if (_status == 'REJECTED') {
      return SizedBox(
        width: double.infinity,
        child: ElevatedButton.icon(
          onPressed: () {
            Navigator.pushReplacement(
              context,
              MaterialPageRoute(builder: (_) => const SellerRegistrationScreen()),
            );
          },
          icon: const Icon(Icons.refresh_rounded),
          label: Text(l10n.applyAgain),
        ),
      );
    }

    return SizedBox(
      width: double.infinity,
      child: OutlinedButton.icon(
        onPressed: _fetchApplicationStatus,
        icon: const Icon(Icons.refresh_rounded, size: 22),
        label: Text(l10n.checkAgain),
      ),
    );
  }
}
