import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

import '../../services/api_service.dart';
import '../../services/buyer_subscription_service.dart';
import '../../theme/app_colors.dart';
import '../../utils/image_picking.dart';
import '../../widgets/app_snackbar.dart';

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

  Future<void> _copyNumber() async {
    await Clipboard.setData(ClipboardData(text: widget.account.accountNumber));
    _message('${widget.account.provider} number copied.');
  }

  Future<void> _chooseReceipt() async {
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(16))),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.only(top: 16, bottom: 4),
              child: Text('Payment receipt', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18)),
            ),
            ListTile(
              leading: Icon(Icons.photo_library_outlined, color: AppColors.primaryGreen),
              title: const Text('Choose screenshot from gallery'),
              onTap: () => Navigator.pop(ctx, ImageSource.gallery),
            ),
            ListTile(
              leading: Icon(Icons.photo_camera_outlined, color: AppColors.primaryGreen),
              title: const Text('Take a photo'),
              onTap: () => Navigator.pop(ctx, ImageSource.camera),
            ),
            const SizedBox(height: 8),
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
      _message('Please upload your payment receipt first.', isError: true);
      return;
    }

    final plan = widget.plan;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: AppColors.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(
          widget.isUpgrade ? 'Submit upgrade request?' : 'Submit subscription request?',
          style: TextStyle(color: AppColors.primaryGreen, fontWeight: FontWeight.bold, fontSize: 18),
        ),
        content: Text(
          'Plan: ${plan.name} (${plan.priceLabel} ${plan.termLabel})\n'
          'Paid to: ${widget.account.accountName} · ${widget.account.accountNumber}\n\n'
          'Your request will be reviewed by an admin. The plan activates only after '
          'your payment is approved.',
          style: TextStyle(color: AppColors.primaryText, fontSize: 14, height: 1.4),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text('Cancel', style: TextStyle(color: AppColors.secondaryText, fontWeight: FontWeight.w600)),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.primaryGreen,
              foregroundColor: AppColors.onPrimary,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
            ),
            child: const Text('Submit', style: TextStyle(fontWeight: FontWeight.bold)),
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
      _message('Could not send your request. Please try again.', isError: true);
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
                        const SizedBox(width: 4),
                        IconButton(
                          onPressed: _isSubmitting ? null : () => Navigator.of(context).pop(),
                          tooltip: 'Back',
                          icon: Icon(Icons.arrow_back_rounded, size: 26, color: AppColors.primaryGreen),
                        ),
                        const SizedBox(width: 5),
                        Flexible(
                          child: Text(
                            'Pay for plan',
                            style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700, color: AppColors.primaryGreen),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: SingleChildScrollView(
                      physics: const BouncingScrollPhysics(),
                      padding: const EdgeInsets.fromLTRB(18, 22, 18, 30),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          // Plan summary
                          _section(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('Plan', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: AppColors.secondaryText)),
                                const SizedBox(height: 6),
                                Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        plan.name,
                                        style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: AppColors.primaryText),
                                      ),
                                    ),
                                    Text(
                                      '${plan.priceLabel} ${plan.termLabel}',
                                      style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: AppColors.primaryGreen),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                            filled: true,
                          ),
                          const SizedBox(height: 22),

                          // Step 1 — send payment
                          _stepTitle('1', 'Send ${plan.priceLabel} via ${account.provider}'),
                          const SizedBox(height: 10),
                          _section(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Container(
                                      width: 40,
                                      height: 40,
                                      decoration: BoxDecoration(
                                        color: AppColors.elevatedSurface,
                                        borderRadius: BorderRadius.circular(10),
                                      ),
                                      child: Icon(Icons.account_balance_wallet_outlined, color: AppColors.primaryGreen, size: 21),
                                    ),
                                    const SizedBox(width: 11),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(account.accountName,
                                              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: AppColors.primaryText)),
                                          const SizedBox(height: 2),
                                          SelectableText(
                                            account.accountNumber,
                                            style: TextStyle(
                                              fontSize: 17,
                                              fontWeight: FontWeight.w700,
                                              letterSpacing: 0.6,
                                              color: AppColors.primaryGreen,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    IconButton(
                                      tooltip: 'Copy number',
                                      onPressed: _copyNumber,
                                      icon: Icon(Icons.copy_rounded, color: AppColors.primaryGreen),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 12),
                                Text(
                                  'Send exactly ${plan.priceLabel} to this ${account.provider} account, '
                                  'then take a screenshot of the confirmation.',
                                  style: TextStyle(fontSize: 13.5, color: AppColors.primaryText, height: 1.35),
                                ),
                                if (account.instructions != null) ...[
                                  const SizedBox(height: 8),
                                  Text(account.instructions!,
                                      style: TextStyle(fontSize: 13.5, color: AppColors.secondaryText, height: 1.35)),
                                ],
                              ],
                            ),
                          ),
                          const SizedBox(height: 22),

                          // Step 2 — reference number
                          _stepTitle('2', 'Reference number (optional)'),
                          const SizedBox(height: 10),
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
                                borderRadius: BorderRadius.circular(12),
                                borderSide: BorderSide(color: AppColors.border),
                              ),
                              enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                                borderSide: BorderSide(color: AppColors.border),
                              ),
                            ),
                          ),
                          const SizedBox(height: 22),

                          // Step 3 — receipt
                          _stepTitle('3', 'Upload your payment receipt'),
                          const SizedBox(height: 10),
                          _buildReceiptPicker(),
                          const SizedBox(height: 26),

                          SizedBox(
                            width: double.infinity,
                            height: 54,
                            child: ElevatedButton(
                              onPressed: _isSubmitting || _receipt == null ? null : _confirmAndSubmit,
                              style: ElevatedButton.styleFrom(
                                backgroundColor: AppColors.primaryGreen,
                                foregroundColor: AppColors.onPrimary,
                                disabledBackgroundColor: AppColors.border,
                                elevation: 0,
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(13)),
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
                                        const SizedBox(width: 10),
                                        const Text('Submitting…', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                                      ],
                                    )
                                  : Text(
                                      widget.isUpgrade ? 'Submit upgrade request' : 'Submit subscription request',
                                      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                                    ),
                            ),
                          ),
                          const SizedBox(height: 10),
                          Text(
                            'Your subscription becomes active only after an admin verifies your payment.',
                            style: TextStyle(fontSize: 12.5, color: AppColors.secondaryText),
                          ),
                        ],
                      ),
                    ),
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
          child: Text(number, style: TextStyle(color: AppColors.onPrimary, fontWeight: FontWeight.bold, fontSize: 13)),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(title, style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: AppColors.primaryText)),
        ),
      ],
    );
  }

  Widget _section({required Widget child, bool filled = false}) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: filled ? AppColors.elevatedSurface : AppColors.surface,
        borderRadius: BorderRadius.circular(14),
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
        borderRadius: BorderRadius.circular(14),
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(vertical: 28),
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: AppColors.primaryGreen.withValues(alpha: 0.5), width: 1.4),
          ),
          child: Column(
            children: [
              Icon(Icons.upload_file_rounded, size: 36, color: AppColors.primaryGreen),
              const SizedBox(height: 8),
              Text('Tap to upload receipt',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.primaryGreen)),
              const SizedBox(height: 4),
              Text('JPG, PNG or WEBP, under 5MB', style: TextStyle(fontSize: 12.5, color: AppColors.secondaryText)),
            ],
          ),
        ),
      );
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.brightAccent, width: 1.4),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 320),
              child: Center(child: Image.memory(receipt.bytes, fit: BoxFit.contain)),
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Icon(Icons.check_circle_rounded, size: 18, color: AppColors.brightAccent),
              const SizedBox(width: 6),
              Expanded(
                child: Text(receipt.filename,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 13.5, color: AppColors.primaryText)),
              ),
              TextButton(
                onPressed: _isSubmitting ? null : _chooseReceipt,
                child: Text('Change', style: TextStyle(color: AppColors.primaryGreen, fontWeight: FontWeight.w700)),
              ),
              TextButton(
                onPressed: _isSubmitting ? null : () => setState(() => _receipt = null),
                child: Text('Remove', style: TextStyle(color: AppColors.error, fontWeight: FontWeight.w700)),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
