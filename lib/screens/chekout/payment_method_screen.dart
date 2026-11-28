import 'package:flutter/material.dart';
import '../../services/subscription_service.dart';
import 'package:bagsak_ani/widgets/app_snackbar.dart';
import '../../theme/app_colors.dart';

import 'package:bagsak_ani/theme/app_tokens.dart';
import 'package:bagsak_ani/utils/peso.dart';
import 'package:bagsak_ani/localization/l10n.dart';
class PaymentMethodScreen extends StatefulWidget {
  final String? selectedPlan;
  final double? price;

  const PaymentMethodScreen({
    super.key,
    this.selectedPlan,
    this.price,
  });

  @override
  State<PaymentMethodScreen> createState() => _PaymentMethodScreenState();
}

class _PaymentMethodScreenState extends State<PaymentMethodScreen> {
  String selectedMethod = 'cod';
  bool _isProcessing = false;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.primaryBackground,

      // ==========================================================
      // BODY
      // ==========================================================
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 700),
            child: Column(
          children: [
            // ======================================================
            // APP BAR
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
              child: Row(
                children: [
                  const SizedBox(width: AppSpace.xs),

                  // Back button
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    tooltip: l10n.back,
                    icon: Icon(
                      Icons.arrow_back_rounded,
                      size: 26,
                      color: AppColors.primaryGreen,
                    ),
                  ),

                  const SizedBox(width: AppSpace.xs),

                  Flexible(
                    child: Text(
                      widget.selectedPlan != null ? l10n.payForPlan : l10n.paymentMethods,
                      style: context.text.titleLarge!.copyWith(color: AppColors.primaryGreen),
                    ),
                  ),
                ],
              ),
            ),

            // ======================================================
            // CONTENT
            // ======================================================
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(AppSpace.xl, AppSpace.xl, AppSpace.xl, AppSpace.xxl),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Subscription Plan Summary if coming from subscription flow
                    if (widget.selectedPlan != null) ...[
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(AppSpace.lg),
                        margin: const EdgeInsets.only(bottom: AppSpace.xl),
                        decoration: BoxDecoration(
                          color: AppColors.elevatedSurface,
                          borderRadius: BorderRadius.circular(AppRadius.lg),
                          border: Border.all(color: AppColors.border),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              l10n.plan,
                              style: TextStyle(
                                fontSize: AppTextSize.body,
                                fontWeight: FontWeight.w600,
                                color: AppColors.secondaryText,
                              ),
                            ),
                            const SizedBox(height: AppSpace.sm),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Flexible(
                                  child: Text(
                                    'BagsakAni ${widget.selectedPlan}',
                                    style: context.text.titleMedium,
                                  ),
                                ),
                                Flexible(
                                  child: Text(
                                    '${formatPeso(widget.price ?? 0)}/month',
                                    style: TextStyle(
                                      fontSize: AppTextSize.bodyLarge,
                                      fontWeight: FontWeight.bold,
                                      color: AppColors.primaryGreen,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],

                    // ==================================================
                    // SECTION TITLE
                    // ==================================================
                    Text(
                      l10n.howWillYouPay,
                      style: context.text.titleMedium,
                    ),

                    const SizedBox(height: AppSpace.md),

                    // ==================================================
                    // CASH ON DELIVERY
                    // ==================================================
                    _PaymentMethodCard(
                      icon: Icons.payments_outlined,
                      iconBackground: AppColors.elevatedSurface,
                      iconColor: AppColors.primaryGreen,
                      title: l10n.cash,
                      subtitle: l10n.payInCash,
                      selected: selectedMethod == 'cod',
                      onTap: () {
                        setState(() {
                          selectedMethod = 'cod';
                        });
                      },
                    ),

                    const SizedBox(height: AppSpace.md),

                    // ==================================================
                    // GCASH
                    // ==================================================
                    _PaymentMethodCard(
                      icon: Icons.account_balance_wallet_outlined,
                      iconBackground: AppColors.elevatedSurface,
                      iconColor: const Color(0xFF1464FF),
                      title: 'GCash',
                      subtitle: l10n.payWithGcash,
                      selected: selectedMethod == 'gcash',
                      showDelete: widget.selectedPlan == null,
                      onTap: () {
                        setState(() {
                          selectedMethod = 'gcash';
                        });
                      },
                      onDelete: () {
                        _showDeleteDialog();
                      },
                    ),

                    const SizedBox(height: AppSpace.lg),

                    // ==================================================
                    // ACTION BUTTON
                    // ==================================================
                    if (widget.selectedPlan != null) ...[
                      const SizedBox(height: AppSpace.md),
                      SizedBox(
                        width: double.infinity,
                        child: ElevatedButton(
                          onPressed: _isProcessing ? null : _confirmSubscriptionPayment,
                          child: _isProcessing
                              ? SizedBox(
                                  width: 20,
                                  height: 20,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: AppColors.onPrimary,
                                  ),
                                )
                              : Text(
                                  l10n.pay(formatPeso(widget.price ?? 0)),
                                  style: const TextStyle(
                                    fontSize: AppTextSize.bodyLarge,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                        ),
                      ),
                    ] else ...[
                      SizedBox(
                        width: double.infinity,
                        child: ElevatedButton(
                          onPressed: _addPaymentMethod,
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(
                                Icons.add_rounded,
                                size: 22,
                                color: AppColors.onPrimary,
                              ),
                              SizedBox(width: AppSpace.sm),
                              Text(
                                l10n.addPaymentMethod,
                                style: TextStyle(
                                  fontSize: AppTextSize.body,
                                  fontWeight: FontWeight.w600,
                                  letterSpacing: 0.1,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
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

  // ============================================================
  // CONFIRM SUBSCRIPTION PAYMENT
  // ============================================================

  /// Submits the subscription request. The plan stays PENDING — and no Pro or
  /// Premium benefit unlocks — until an administrator approves it.
  Future<void> _confirmSubscriptionPayment() async {
    setState(() => _isProcessing = true);

    final plan = SubscriptionPlan.getById(widget.selectedPlan);
    String message;
    bool submitted;
    try {
      await subscriptionService.subscribeToPlan(
        plan,
        paymentMethod: selectedMethod == 'gcash' ? 'GCASH' : 'COD',
      );
      message = l10n.requestSentWaitingForApproval;
      submitted = true;
    } catch (e) {
      message = l10n.couldNotSendYourPlanRequest;
      submitted = false;
    }

    if (mounted) {
      setState(() => _isProcessing = false);

      ScaffoldMessenger.of(context).showAppSnackBar(
        SnackBar(
          content: Text(message),
          backgroundColor: submitted ? AppColors.primaryGreen : AppColors.error,
          behavior: SnackBarBehavior.floating,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadius.md),
          ),
        ),
      );

      if (submitted) {
        Navigator.pop(context, true);
      }
    }
  }

  // ============================================================
  // ADD PAYMENT METHOD
  // ============================================================

  void _addPaymentMethod() {
    ScaffoldMessenger.of(context).showAppSnackBar(
      SnackBar(
        content: Text(l10n.addPaymentMethodTapped),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  // ============================================================
  // DELETE PAYMENT METHOD DIALOG
  // ============================================================

  void _showDeleteDialog() {
    showDialog(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: Text(
            l10n.removeGcash,
            style: TextStyle(fontWeight: FontWeight.w700),
          ),
          content: Text(
            l10n.areYouSureYouWantTo2,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadius.lg),
          ),
          actions: [
            TextButton(
              onPressed: () {
                Navigator.pop(context);
              },
              child: Text(l10n.cancel, style: TextStyle(color: AppColors.secondaryText)),
            ),
            TextButton(
              onPressed: () {
                Navigator.pop(context);

                ScaffoldMessenger.of(context).showAppSnackBar(
                  SnackBar(
                    content: Text(l10n.gcashPaymentMethodRemoved),
                    behavior: SnackBarBehavior.floating,
                  ),
                );
              },
              child: Text(l10n.remove, style: TextStyle(color: AppColors.error)),
            ),
          ],
        );
      },
    );
  }
}

// ==================================================================
// PAYMENT METHOD CARD
// ==================================================================

class _PaymentMethodCard extends StatelessWidget {
  final IconData icon;
  final Color iconBackground;
  final Color iconColor;
  final String title;
  final String subtitle;
  final bool selected;
  final bool showDelete;
  final VoidCallback? onTap;
  final VoidCallback? onDelete;

  const _PaymentMethodCard({
    required this.icon,
    required this.iconBackground,
    required this.iconColor,
    required this.title,
    required this.subtitle,
    required this.selected,
    this.showDelete = false,
    this.onTap,
    this.onDelete,
  });

  @override
  Widget build(BuildContext context) {

    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        width: double.infinity,
        constraints: const BoxConstraints(minHeight: 70),
        padding: const EdgeInsets.symmetric(horizontal: AppSpace.md, vertical: AppSpace.md),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(AppRadius.lg),
          border: Border.all(
            color: selected ? AppColors.primaryGreen : AppColors.border,
            width: selected ? 1.6 : 1,
          ),
        ),
        child: Row(
          children: [
            // ========================================================
            // PAYMENT ICON
            // ========================================================
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: iconBackground,
                borderRadius: BorderRadius.circular(AppRadius.md),
              ),
              child: Icon(icon, color: iconColor, size: 21),
            ),

            const SizedBox(width: AppSpace.md),

            // ========================================================
            // PAYMENT INFORMATION
            // ========================================================
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    overflow: TextOverflow.ellipsis,
                    style: context.text.titleMedium,
                  ),

                  const SizedBox(height: AppSpace.xs),

                  // Subtitle
                  Text(
                    subtitle,
                    style: TextStyle(
                      fontSize: AppTextSize.body,
                      fontWeight: FontWeight.w400,
                      color: AppColors.secondaryText,
                    ),
                  ),
                ],
              ),
            ),

            // ========================================================
            // RADIO BUTTON
            // ========================================================
            GestureDetector(
              onTap: onTap,
              behavior: HitTestBehavior.opaque,
              child: SizedBox(
                width: 40,
                height: 48,
                child: Center(
                  child: Container(
                    width: 24,
                    height: 24,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: selected ? AppColors.primaryGreen : AppColors.secondaryText,
                        width: selected ? 7 : 2,
                      ),
                    ),
                  ),
                ),
              ),
            ),

            // ========================================================
            // DELETE BUTTON
            // ========================================================
            if (showDelete)
              GestureDetector(
                onTap: onDelete,
                behavior: HitTestBehavior.opaque,
                child: SizedBox(
                  width: 30,
                  height: 42,
                  child: Center(
                    child: Icon(
                      Icons.delete_outline_rounded,
                      color: AppColors.error,
                      size: 20,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
