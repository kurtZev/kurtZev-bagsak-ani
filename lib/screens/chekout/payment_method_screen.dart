import 'package:flutter/material.dart';
import '../../services/subscription_service.dart';
import 'package:bagsak_ani/widgets/app_snackbar.dart';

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

  // ============================================================
  // COLORS
  // ============================================================

  static const Color primaryGreen = Color(0xFF174D20);
  static const Color lightGreen = Color(0xFFF1F8F2);
  static const Color borderGreen = Color(0xFFDDE8DE);
  static const Color textDark = Color(0xFF27312A);
  static const Color textGrey = Color(0xFF69726B);

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.white,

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
              decoration: const BoxDecoration(
                color: Colors.white,
                border: Border(
                  bottom: BorderSide(color: Color(0xFFE8ECE9), width: 1),
                ),
              ),
              child: Row(
                children: [
                  const SizedBox(width: 16),

                  // Back button
                  GestureDetector(
                    onTap: () {
                      Navigator.of(context).pop();
                    },
                    behavior: HitTestBehavior.opaque,
                    child: const SizedBox(
                      width: 40,
                      height: 45,
                      child: Center(
                        child: Icon(
                          Icons.chevron_left_rounded,
                          size: 30,
                          color: primaryGreen,
                        ),
                      ),
                    ),
                  ),

                  const SizedBox(width: 5),

                  Flexible(
                    child: Text(
                      widget.selectedPlan != null ? 'Subscription Checkout' : 'Payment Methods',
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        color: primaryGreen,
                      ),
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
                physics: const BouncingScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(22, 26, 22, 30),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Subscription Plan Summary if coming from subscription flow
                    if (widget.selectedPlan != null) ...[
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(16),
                        margin: const EdgeInsets.only(bottom: 22),
                        decoration: BoxDecoration(
                          color: lightGreen,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: borderGreen),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Subscription Plan',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: textGrey,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Flexible(
                                  child: Text(
                                    'BagSakAni ${widget.selectedPlan}',
                                    style: const TextStyle(
                                      fontSize: 16,
                                      fontWeight: FontWeight.bold,
                                      color: textDark,
                                    ),
                                  ),
                                ),
                                Flexible(
                                  child: Text(
                                    '₱${widget.price?.toInt() ?? 0}/month',
                                    style: const TextStyle(
                                      fontSize: 16,
                                      fontWeight: FontWeight.bold,
                                      color: primaryGreen,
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
                      widget.selectedPlan != null ? 'Select Payment Method' : 'Saved Payment Methods',
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                        color: textGrey,
                        letterSpacing: 0.15,
                      ),
                    ),

                    const SizedBox(height: 13),

                    // ==================================================
                    // CASH ON DELIVERY
                    // ==================================================
                    _PaymentMethodCard(
                      icon: Icons.payments_outlined,
                      iconBackground: lightGreen,
                      iconColor: primaryGreen,
                      title: 'Cash on Delivery',
                      subtitle: 'Pay when produce arrives',
                      showDefaultBadge: true,
                      selected: selectedMethod == 'cod',
                      onTap: () {
                        setState(() {
                          selectedMethod = 'cod';
                        });
                      },
                    ),

                    const SizedBox(height: 10),

                    // ==================================================
                    // GCASH
                    // ==================================================
                    _PaymentMethodCard(
                      icon: Icons.account_balance_wallet_outlined,
                      iconBackground: const Color(0xFFEAF2FF),
                      iconColor: const Color(0xFF1464FF),
                      title: 'GCash',
                      subtitle: '09XX-XXX-4567',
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

                    const SizedBox(height: 14),

                    // ==================================================
                    // ACTION BUTTON
                    // ==================================================
                    if (widget.selectedPlan != null) ...[
                      const SizedBox(height: 10),
                      SizedBox(
                        width: double.infinity,
                        height: 48,
                        child: ElevatedButton(
                          onPressed: _isProcessing ? null : _confirmSubscriptionPayment,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: primaryGreen,
                            foregroundColor: Colors.white,
                            elevation: 0,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(13),
                            ),
                          ),
                          child: _isProcessing
                              ? const SizedBox(
                                  width: 20,
                                  height: 20,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white,
                                  ),
                                )
                              : Text(
                                  'Confirm & Pay ₱${widget.price?.toInt() ?? 0}',
                                  style: const TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.bold,
                                    letterSpacing: 0.1,
                                  ),
                                ),
                        ),
                      ),
                    ] else ...[
                      SizedBox(
                        width: double.infinity,
                        height: 45,
                        child: ElevatedButton(
                          onPressed: _addPaymentMethod,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: primaryGreen,
                            foregroundColor: Colors.white,
                            elevation: 0,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(13),
                            ),
                          ),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: const [
                              Icon(
                                Icons.add_rounded,
                                size: 22,
                                color: Colors.white,
                              ),
                              SizedBox(width: 8),
                              Text(
                                'Add Payment Method',
                                style: TextStyle(
                                  fontSize: 14,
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
      message = 'Your subscription is pending admin approval.';
      submitted = true;
    } catch (e) {
      message = 'Could not submit your subscription request. ${e.toString()}';
      submitted = false;
    }

    if (mounted) {
      setState(() => _isProcessing = false);

      ScaffoldMessenger.of(context).showAppSnackBar(
        SnackBar(
          content: Text(message),
          backgroundColor: submitted ? primaryGreen : Colors.red.shade700,
          behavior: SnackBarBehavior.floating,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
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
      const SnackBar(
        content: Text('Add Payment Method tapped'),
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
          title: const Text(
            'Remove GCash?',
            style: TextStyle(fontWeight: FontWeight.w700),
          ),
          content: const Text(
            'Are you sure you want to remove this payment method?',
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          actions: [
            TextButton(
              onPressed: () {
                Navigator.pop(context);
              },
              child: const Text('Cancel', style: TextStyle(color: textGrey)),
            ),
            TextButton(
              onPressed: () {
                Navigator.pop(context);

                ScaffoldMessenger.of(context).showAppSnackBar(
                  const SnackBar(
                    content: Text('GCash payment method removed'),
                    behavior: SnackBarBehavior.floating,
                  ),
                );
              },
              child: const Text('Remove', style: TextStyle(color: Colors.red)),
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
  final bool showDefaultBadge;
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
    this.showDefaultBadge = false,
    this.showDelete = false,
    this.onTap,
    this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    const primaryGreen = Color(0xFF174D20);

    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        width: double.infinity,
        constraints: const BoxConstraints(minHeight: 70),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(15),
          border: Border.all(
            color: selected ? primaryGreen : const Color(0xFFDCE6DD),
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
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(icon, color: iconColor, size: 21),
            ),

            const SizedBox(width: 11),

            // ========================================================
            // PAYMENT INFORMATION
            // ========================================================
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Title + Default badge
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          title,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF303832),
                          ),
                        ),
                      ),

                      if (showDefaultBadge) ...[
                        const SizedBox(width: 7),

                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xFFEAF4EB),
                            borderRadius: BorderRadius.circular(5),
                          ),
                          child: const Text(
                            'Default',
                            style: TextStyle(
                              fontSize: 8.5,
                              fontWeight: FontWeight.w600,
                              color: Color(0xFF416047),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),

                  const SizedBox(height: 3),

                  // Subtitle
                  Text(
                    subtitle,
                    style: const TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w400,
                      color: Color(0xFF737C75),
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
                width: 32,
                height: 42,
                child: Center(
                  child: Container(
                    width: 18,
                    height: 18,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: selected ? primaryGreen : const Color(0xFFB0BEB2),
                        width: selected ? 5.5 : 1.5,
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
                child: const SizedBox(
                  width: 30,
                  height: 42,
                  child: Center(
                    child: Icon(
                      Icons.delete_outline_rounded,
                      color: Color(0xFFFF4141),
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
