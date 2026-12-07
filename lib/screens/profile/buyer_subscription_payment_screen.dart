import 'package:flutter/material.dart';
import 'package:bagsak_ani/widgets/motion.dart';
import 'package:image_picker/image_picker.dart';

import '../../services/api_service.dart';
import '../../services/buyer_subscription_service.dart';
import '../../theme/app_colors.dart';
import '../../utils/image_picking.dart';
import '../../widgets/app_snackbar.dart';
import '../../widgets/gcash_account_card.dart';

import 'package:bagsak_ani/theme/app_tokens.dart';
import 'package:bagsak_ani/localization/l10n.dart';
/// ============================================================================
/// BUYER SUBSCRIPTION PAYMENT
///
/// 1. Send the amount to the GCash account configured by the admin (read from
///    the backend, never built into the app).
/// 2. Upload the payment receipt.
/// 3. Confirm and submit — the request becomes Pending Approval. Nothing is
///    activated until an admin approves the receipt.
/// ============================================================================
class BuyerSubscriptionPaymentScreen extends StatefulWidget {
  final BuyerPlan plan;
  final SubscriptionPaymentAccount account;
  final bool isUpgrade;
  final BuyerSubscriptionService? service;

  const BuyerSubscriptionPaymentScreen({
    super.key,
    required this.plan,
    required this.account,
    this.isUpgrade = false,
    this.service,
  });

  @override
  State<BuyerSubscriptionPaymentScreen> createState() => _BuyerSubscriptionPaymentScreenState();
}

class _BuyerSubscriptionPaymentScreenState extends State<BuyerSubscriptionPaymentScreen> {
  late final BuyerSubscriptionService _service = widget.service ?? buyerSubscriptionService;
  final TextEditingController _referenceController = TextEditingController();

  PickedImage? _receipt;
  bool _isSubmitting = false;
  double _progress = 0;

  @override
  void dispose() {
    _referenceController.dispose();
    super.dispose();
  }

  void _message(String text, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showAppSnackBar(
      SnackBar(
        content: Text(text),
        backgroundColor: isError ? AppColors.error : AppColors.primaryGreen,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Future<void> _chooseReceipt() async {
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadius.lg))),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: EdgeInsets.only(top: AppSpace.lg, bottom: AppSpace.xs),
              child: Text(l10n.paymentReceipt, style: TextStyle(fontWeight: FontWeight.bold, fontSize: AppTextSize.title)),
            ),
            ListTile(
              leading: Icon(Icons.photo_library_outlined, color: AppColors.primaryGreen),
              title: Text(l10n.chooseScreenshotFromGallery),
              onTap: () => Navigator.pop(ctx, ImageSource.gallery),
            ),
            ListTile(
              leading: Icon(Icons.photo_camera_outlined, color: AppColors.primaryGreen),
              title: Text(l10n.takeAPhoto),
              onTap: () => Navigator.pop(ctx, ImageSource.camera),
            ),
            const SizedBox(height: AppSpace.sm),
          ],
        ),
      ),
    );
    if (source == null) return;

    // Receipts need legible text, so keep more resolution than a product photo.
    final picked = await AppImagePicker.pick(
      source: source,
      maxWidth: 2000,
      maxHeight: 2000,
      imageQuality: 90,
      onError: (msg) => _message(msg, isError: true),
    );
    if (picked != null && mounted) setState(() => _receipt = picked);
  }

  Future<void> _confirmAndSubmit() async {
    final receipt = _receipt;
    if (receipt == null) {
      _message(l10n.pleaseUploadYourPaymentReceiptFirst, isError: true);
      return;
    }

    final plan = widget.plan;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: AppColors.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.lg)),
        title: Text(
          widget.isUpgrade ? l10n.submitUpgradeRequest : l10n.submitSubscriptionRequest,
          style: context.text.titleLarge!.copyWith(color: AppColors.primaryGreen),
        ),
        content: Text(
          l10n.planPaidToYourRequestWill(plan.name, plan.priceLabel, plan.termLabel, widget.account.accountName, widget.account.accountNumber),
          style: TextStyle(color: AppColors.primaryText, fontSize: AppTextSize.body, height: 1.4),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(l10n.cancel, style: TextStyle(color: AppColors.secondaryText, fontWeight: FontWeight.w600)),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(l10n.submit, style: TextStyle(fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() {
      _isSubmitting = true;
      _progress = 0;
    });
    try {
      final message = await _service.submitRequest(
        plan: plan,
        receiptBytes: receipt.bytes,
        receiptFileName: receipt.filename,
        paymentReference: _referenceController.text,
        onProgress: (p) {
          if (mounted) setState(() => _progress = p);
        },
      );
      if (!mounted) return;
      _message(message);
      Navigator.pop(context, true);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _isSubmitting = false);
      _message(e.message, isError: true);
      // e.g. a request submitted from another device meanwhile.
      if (e.statusCode == 409) await _service.refresh();
    } catch (_) {
      if (!mounted) return;
      setState(() => _isSubmitting = false);
      _message(l10n.couldNotSendYourRequestPlease, isError: true);
    }
  }

  // ============================================================
  // BUILD
  // ============================================================

  @override
  Widget build(BuildContext context) {
    final plan = widget.plan;
    final account = widget.account;

    return PopScope(
      canPop: !_isSubmitting,
      child: Scaffold(
        backgroundColor: AppColors.primaryBackground,
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 700),
              child: Column(
                children: [
                  Container(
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
                          onPressed: _isSubmitting ? null : () => Navigator.of(context).pop(),
                          tooltip: l10n.back,
                          icon: Icon(Icons.arrow_back_rounded, size: 26, color: AppColors.primaryGreen),
                        ),
                        const SizedBox(width: AppSpace.xs),
                        Flexible(
                          child: Text(
                            l10n.payForPlan,
                            style: context.text.titleLarge!.copyWith(color: AppColors.primaryGreen),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: Entrance(child: SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.xl, AppSpace.lg, AppSpace.xxl),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          // Plan summary
                          _section(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(l10n.plan, style: TextStyle(fontSize: AppTextSize.body, fontWeight: FontWeight.w600, color: AppColors.secondaryText)),
                                const SizedBox(height: AppSpace.sm),
                                Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        plan.name,
                                        style: context.text.titleMedium,
                                      ),
                                    ),
                                    Text(
                                      '${plan.priceLabel} ${plan.termLabel}',
                                      style: TextStyle(fontSize: AppTextSize.bodyLarge, fontWeight: FontWeight.bold, color: AppColors.primaryGreen),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                            filled: true,
                          ),
                          const SizedBox(height: AppSpace.xl),

                          // Step 1 — send payment
                          _stepTitle('1', l10n.sendVia(plan.priceLabel, account.provider)),
                          const SizedBox(height: AppSpace.md),
                          Text(
                            l10n.sendExactlyToThisAccountThen(plan.priceLabel, account.provider),
                            style: TextStyle(fontSize: AppTextSize.small, color: AppColors.primaryText, height: 1.35),
                          ),
                          const SizedBox(height: AppSpace.md),
                          GCashAccountCard(
                            provider: account.provider,
                            accountName: account.accountName,
                            accountNumber: account.accountNumber,
                            qrUrl: account.qrUrl,
                            instructions: account.instructions,
                          ),
                          const SizedBox(height: AppSpace.xl),

                          // Step 2 — reference number
                          _stepTitle('2', l10n.referenceNumberOptional),
                          const SizedBox(height: AppSpace.md),
                          TextField(
                            controller: _referenceController,
                            enabled: !_isSubmitting,
                            maxLength: 100,
                            keyboardType: TextInputType.text,
                            decoration: InputDecoration(
                              hintText: 'e.g. 1234 567 890123',
                              counterText: '',
                              filled: true,
                              fillColor: AppColors.inputBackground,
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(AppRadius.md),
                                borderSide: BorderSide(color: AppColors.border),
                              ),
                              enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(AppRadius.md),
                                borderSide: BorderSide(color: AppColors.border),
                              ),
                            ),
                          ),
                          const SizedBox(height: AppSpace.xl),

                          // Step 3 — receipt
                          _stepTitle('3', l10n.uploadYourPaymentReceipt),
                          const SizedBox(height: AppSpace.md),
                          _buildReceiptPicker(),
                          const SizedBox(height: AppSpace.xl),

                          SizedBox(
                            width: double.infinity,
                            child: ElevatedButton(
                              onPressed: _isSubmitting || _receipt == null ? null : _confirmAndSubmit,
                              style: ElevatedButton.styleFrom(
                                disabledBackgroundColor: AppColors.border,
                              ),
                              child: _isSubmitting
                                  ? Row(
                                      mainAxisAlignment: MainAxisAlignment.center,
                                      children: [
                                        SizedBox(
                                          width: 20,
                                          height: 20,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                            value: _progress > 0 && _progress < 1 ? _progress : null,
                                            color: AppColors.onPrimary,
                                          ),
                                        ),
                                        const SizedBox(width: AppSpace.md),
                                        Text(l10n.submitting, style: TextStyle(fontSize: AppTextSize.bodyLarge, fontWeight: FontWeight.bold)),
                                      ],
                                    )
                                  : Text(
                                      widget.isUpgrade ? l10n.submitUpgradeRequest2 : l10n.submitSubscriptionRequest2,
                                      style: const TextStyle(fontSize: AppTextSize.bodyLarge, fontWeight: FontWeight.bold),
                                    ),
                            ),
                          ),
                          const SizedBox(height: AppSpace.md),
                          Text(
                            l10n.yourSubscriptionBecomesActiveOnlyAfter,
                            style: context.text.bodySmall,
                          ),
                        ],
                      ),
                    )),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _stepTitle(String number, String title) {
    return Row(
      children: [
        Container(
          width: 24,
          height: 24,
          alignment: Alignment.center,
          decoration: BoxDecoration(color: AppColors.primaryGreen, shape: BoxShape.circle),
          child: Text(number, style: TextStyle(color: AppColors.onPrimary, fontWeight: FontWeight.bold, fontSize: AppTextSize.small)),
        ),
        const SizedBox(width: AppSpace.md),
        Expanded(
          child: Text(title, style: context.text.titleMedium),
        ),
      ],
    );
  }

  Widget _section({required Widget child, bool filled = false}) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(AppSpace.lg),
      decoration: BoxDecoration(
        color: filled ? AppColors.elevatedSurface : AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: AppColors.border),
      ),
      child: child,
    );
  }

  Widget _buildReceiptPicker() {
    final receipt = _receipt;
    if (receipt == null) {
      return InkWell(
        onTap: _isSubmitting ? null : _chooseReceipt,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(vertical: AppSpace.xl),
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(AppRadius.lg),
            border: Border.all(color: AppColors.primaryGreen.withValues(alpha: 0.5), width: 1.4),
          ),
          child: Column(
            children: [
              Icon(Icons.upload_file_rounded, size: 36, color: AppColors.primaryGreen),
              const SizedBox(height: AppSpace.sm),
              Text(l10n.tapToUploadReceipt,
                  style: TextStyle(fontSize: AppTextSize.body, fontWeight: FontWeight.w700, color: AppColors.primaryGreen)),
              const SizedBox(height: AppSpace.xs),
              Text(l10n.jpgPngOrWebpUnder5mb, style: context.text.bodySmall),
            ],
          ),
        ),
      );
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(AppSpace.md),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: AppColors.brightAccent, width: 1.4),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(AppRadius.md),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 320),
              child: Center(child: Image.memory(receipt.bytes, fit: BoxFit.contain)),
            ),
          ),
          const SizedBox(height: AppSpace.md),
          Row(
            children: [
              Icon(Icons.check_circle_rounded, size: 18, color: AppColors.brightAccent),
              const SizedBox(width: AppSpace.sm),
              Expanded(
                child: Text(receipt.filename,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: AppTextSize.small, color: AppColors.primaryText)),
              ),
              TextButton(
                onPressed: _isSubmitting ? null : _chooseReceipt,
                child: Text(l10n.change, style: TextStyle(color: AppColors.primaryGreen, fontWeight: FontWeight.w700)),
              ),
              TextButton(
                onPressed: _isSubmitting ? null : () => setState(() => _receipt = null),
                child: Text(l10n.remove, style: TextStyle(color: AppColors.error, fontWeight: FontWeight.w700)),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
