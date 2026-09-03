import 'package:flutter/material.dart';
import '../../services/subscription_service.dart';
import '../chekout/payment_method_screen.dart';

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
  static const Color primaryGreen = Color(0xFF174D20);
  static const Color lightGreen = Color(0xFFF1F8F2);
  static const Color accentGreen = Color(0xFF4CAF50);
  static const Color borderGreen = Color(0xFFDDE8DE);
  static const Color textDark = Color(0xFF27312A);
  static const Color textGrey = Color(0xFF69726B);
  static const Color cardBorder = Color(0xFFE2E8F0);

  final SubscriptionService _service = subscriptionService;

  @override
  void initState() {
    super.initState();
    _service.addListener(_onServiceChanged);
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

    if (plan.id == SubscriptionPlan.free.id) {
      final bool? confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          backgroundColor: Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          title: const Text(
            'Switch to Free Plan?',
            style: TextStyle(
              color: primaryGreen,
              fontWeight: FontWeight.bold,
              fontSize: 18,
            ),
          ),
          content: const Text(
            'Your store will switch to the Free plan (₱0/month) with a 10-product limit.',
            style: TextStyle(color: textDark, fontSize: 14),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text(
                'Cancel',
                style: TextStyle(color: textGrey, fontWeight: FontWeight.w600),
              ),
            ),
            ElevatedButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              style: ElevatedButton.styleFrom(
                backgroundColor: primaryGreen,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
              ),
              child: const Text(
                'Continue',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
          ],
        ),
      );

      if (confirmed == true && mounted) {
        await _service.subscribeToPlan(SubscriptionPlan.free);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Switched to Free plan!'),
              backgroundColor: primaryGreen,
              behavior: SnackBarBehavior.floating,
            ),
          );
        }
      }
      return;
    }

    // Pro or Premium -> Navigate to existing PaymentMethodScreen
    await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (context) => PaymentMethodScreen(
          selectedPlan: plan.name,
          price: plan.price,
        ),
      ),
    );

    if (mounted) {
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.white,
      body: SafeArea(
        child: Column(
          children: [
            // ======================================================
            // APP BAR (matching BagSakAni design)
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
                  GestureDetector(
                    onTap: () => Navigator.of(context).pop(),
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
                  const Text(
                    'Subscription Plans',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                      color: primaryGreen,
                    ),
                  ),
                ],
              ),
            ),

            // ======================================================
            // CONTENT
            // ======================================================
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final isDesktop = constraints.maxWidth >= 768;

                  return SingleChildScrollView(
                    physics: const BouncingScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(20, 20, 20, 30),
                    child: Center(
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          maxWidth: isDesktop ? 1080 : 480,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            // Header Subtitle
                            const Text(
                              'Choose the plan that works best for your shop.',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 14,
                                color: textGrey,
                                height: 1.4,
                              ),
                            ),
                            const SizedBox(height: 24),

                            // Plan Cards (Responsive)
                            if (isDesktop)
                              IntrinsicHeight(
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.stretch,
                                  children: [
                                    Expanded(child: _buildFreePlanCard()),
                                    const SizedBox(width: 16),
                                    Expanded(child: _buildProPlanCard()),
                                    const SizedBox(width: 16),
                                    Expanded(child: _buildPremiumPlanCard()),
                                  ],
                                ),
                              )
                            else
                              Column(
                                children: [
                                  _buildFreePlanCard(),
                                  const SizedBox(height: 20),
                                  _buildProPlanCard(),
                                  const SizedBox(height: 20),
                                  _buildPremiumPlanCard(),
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
  // 1. FREE PLAN CARD
  // ============================================================
  Widget _buildFreePlanCard() {
    final isCurrent = _service.currentPlan.id == SubscriptionPlan.free.id;

    return _CardContainer(
      isHighlighted: false,
      isCurrent: isCurrent,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Free',
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.bold,
              color: primaryGreen,
            ),
          ),
          const SizedBox(height: 6),
          const Text(
            'Basic selling features for beginner sellers.',
            style: TextStyle(fontSize: 12, color: textGrey),
          ),
          const SizedBox(height: 14),
          const Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(
                '₱0',
                style: TextStyle(
                  fontSize: 28,
                  fontWeight: FontWeight.bold,
                  color: textDark,
                ),
              ),
              Text(
                ' /month',
                style: TextStyle(
                  fontSize: 13,
                  color: textGrey,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          const Divider(height: 1, color: cardBorder),
          const SizedBox(height: 16),

          _buildFeatureRow('Maximum products: 10', isIncluded: true),
          _buildFeatureRow('Basic product listing', isIncluded: true),
          _buildFeatureRow('Basic seller features', isIncluded: true),
          _buildFeatureRow('No featured product promotion', isIncluded: false),
          _buildFeatureRow('Standard seller visibility', isIncluded: true),

          const Spacer(),
          const SizedBox(height: 22),

          _buildPlanButton(
            label: isCurrent ? 'Current Plan' : 'Select Free',
            isCurrent: isCurrent,
            isPrimary: false,
            onPressed: isCurrent ? null : () => _handlePlanSelection(SubscriptionPlan.free),
          ),
        ],
      ),
    );
  }

  // ============================================================
  // 2. PRO PLAN CARD (RECOMMENDED)
  // ============================================================
  Widget _buildProPlanCard() {
    final isCurrent = _service.currentPlan.id == SubscriptionPlan.pro.id;

    return _CardContainer(
      isHighlighted: true,
      isCurrent: isCurrent,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text(
                'Pro',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                  color: primaryGreen,
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: lightGreen,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: borderGreen),
                ),
                child: const Text(
                  'MOST POPULAR',
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    color: primaryGreen,
                    letterSpacing: 0.5,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          const Text(
            'Perfect for established sellers looking to scale.',
            style: TextStyle(fontSize: 12, color: textGrey),
          ),
          const SizedBox(height: 14),
          const Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(
                '₱99',
                style: TextStyle(
                  fontSize: 28,
                  fontWeight: FontWeight.bold,
                  color: textDark,
                ),
              ),
              Text(
                ' /month',
                style: TextStyle(
                  fontSize: 13,
                  color: textGrey,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          const Divider(height: 1, color: cardBorder),
          const SizedBox(height: 16),

          _buildFeatureRow('Maximum products: 50', isIncluded: true),
          _buildFeatureRow('Product management', isIncluded: true),
          _buildFeatureRow('Promotion: 1/month', isIncluded: true),
          _buildFeatureRow('Featured product promotion', isIncluded: true),
          _buildFeatureRow('Better shop visibility', isIncluded: true),
          _buildFeatureRow('Seller tools', isIncluded: true),

          const Spacer(),
          const SizedBox(height: 22),

          _buildPlanButton(
            label: isCurrent ? 'Current Plan' : 'Upgrade to Pro',
            isCurrent: isCurrent,
            isPrimary: true,
            onPressed: isCurrent ? null : () => _handlePlanSelection(SubscriptionPlan.pro),
          ),
        ],
      ),
    );
  }

  // ============================================================
  // 3. PREMIUM PLAN CARD
  // ============================================================
  Widget _buildPremiumPlanCard() {
    final isCurrent = _service.currentPlan.id == SubscriptionPlan.premium.id;

    return _CardContainer(
      isHighlighted: false,
      isCurrent: isCurrent,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text(
                'Premium',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                  color: primaryGreen,
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: const Color(0xFFFFF7ED),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: const Color(0xFFFFEDD5)),
                ),
                child: const Text(
                  'BEST VALUE',
                  style: TextStyle(
                    fontSize: 9.5,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFFC2410C),
                    letterSpacing: 0.3,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          const Text(
            'Ultimate tools and highest visibility for top sellers.',
            style: TextStyle(fontSize: 12, color: textGrey),
          ),
          const SizedBox(height: 14),
          const Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(
                '₱199',
                style: TextStyle(
                  fontSize: 28,
                  fontWeight: FontWeight.bold,
                  color: textDark,
                ),
              ),
              Text(
                ' /month',
                style: TextStyle(
                  fontSize: 13,
                  color: textGrey,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          const Divider(height: 1, color: cardBorder),
          const SizedBox(height: 16),

          _buildFeatureRow('Maximum products: 100', isIncluded: true),
          _buildFeatureRow('Product management', isIncluded: true),
          _buildFeatureRow('Featured products: 3/month', isIncluded: true),
          _buildFeatureRow('Promotion tools', isIncluded: true),
          _buildFeatureRow('Higher shop visibility', isIncluded: true),
          _buildFeatureRow('Premium seller features', isIncluded: true),
          _buildFeatureRow('Priority seller features', isIncluded: true),

          const Spacer(),
          const SizedBox(height: 22),

          _buildPlanButton(
            label: isCurrent ? 'Current Plan' : 'Upgrade to Premium',
            isCurrent: isCurrent,
            isPrimary: true,
            onPressed: isCurrent ? null : () => _handlePlanSelection(SubscriptionPlan.premium),
          ),
        ],
      ),
    );
  }

  Widget _buildFeatureRow(String featureText, {required bool isIncluded}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            isIncluded ? Icons.check_circle_rounded : Icons.remove_circle_outline_rounded,
            size: 17,
            color: isIncluded ? accentGreen : Colors.black38,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              featureText,
              style: TextStyle(
                fontSize: 13,
                color: isIncluded ? textDark : textGrey,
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
          color: lightGreen,
          borderRadius: BorderRadius.circular(13),
          border: Border.all(color: borderGreen, width: 1.2),
        ),
        child: const Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.check_rounded, size: 17, color: primaryGreen),
            SizedBox(width: 6),
            Text(
              'Current Plan',
              style: TextStyle(
                color: primaryGreen,
                fontWeight: FontWeight.bold,
                fontSize: 14,
              ),
            ),
          ],
        ),
      );
    }

    return SizedBox(
      width: double.infinity,
      height: 46,
      child: ElevatedButton(
        onPressed: onPressed,
        style: ElevatedButton.styleFrom(
          backgroundColor: isPrimary ? primaryGreen : lightGreen,
          foregroundColor: isPrimary ? Colors.white : primaryGreen,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(13),
            side: isPrimary
                ? BorderSide.none
                : const BorderSide(color: primaryGreen, width: 1.2),
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontWeight: FontWeight.bold,
            fontSize: 14,
            color: isPrimary ? Colors.white : primaryGreen,
          ),
        ),
      ),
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
    const primaryGreen = Color(0xFF174D20);
    const borderGreen = Color(0xFFDDE8DE);

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isHighlighted
              ? primaryGreen
              : isCurrent
                  ? const Color(0xFF4CAF50)
                  : borderGreen,
          width: isHighlighted || isCurrent ? 1.8 : 1,
        ),
        boxShadow: [
          BoxShadow(
            color: isHighlighted
                ? primaryGreen.withValues(alpha: 0.08)
                : Colors.black.withValues(alpha: 0.035),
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
