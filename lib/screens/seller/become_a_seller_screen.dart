import 'package:flutter/material.dart';

import 'seller_registration_screen.dart';
import '../../theme/app_colors.dart';

class BecomeASellerScreen extends StatelessWidget {
  const BecomeASellerScreen({super.key});


  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.primaryBackground,

      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 750),

            child: Scaffold(
              backgroundColor: AppColors.primaryBackground,

              body: Column(
                children: [
                  // =========================================================
                  // HEADER
                  // =========================================================
                  Container(
                    height: 64,

                    padding: const EdgeInsets.symmetric(horizontal: 16),

                    decoration: BoxDecoration(
                      color: AppColors.surface,

                      border: Border(
                        bottom: BorderSide(color: AppColors.border),
                      ),
                    ),

                    child: Row(
                      children: [
                        IconButton(
                          onPressed: () {
                            Navigator.pop(context);
                          },

                          padding: EdgeInsets.zero,

                          icon: Icon(
                            Icons.arrow_back_ios_new_rounded,
                            color: AppColors.primaryGreen,
                            size: 22,
                          ),
                        ),

                        const SizedBox(width: 8),

                        Flexible(
                          child: Text(
                            'Become a Seller',
  
                            style: TextStyle(
                              color: AppColors.primaryGreen,
                              fontSize: 17,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),

                  // =========================================================
                  // CONTENT
                  // =========================================================
                  Expanded(
                    child: SingleChildScrollView(
                      physics: const BouncingScrollPhysics(),

                      padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),

                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,

                        children: [
                          // =================================================
                          // HERO CARD
                          // =================================================
                          Container(
                            width: double.infinity,

                            padding: const EdgeInsets.all(16),

                            decoration: BoxDecoration(
                              color: AppColors.elevatedSurface,

                              borderRadius: BorderRadius.circular(16),
                            ),

                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,

                              children: [
                                // ===========================================
                                // FARMER IMAGE
                                // ===========================================
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(10),

                                  child: Image.asset(
                                    'assets/images/farmer.jpg',

                                    width: double.infinity,
                                    height: 135,

                                    fit: BoxFit.cover,

                                    errorBuilder: (context, error, stackTrace) {
                                      return Container(
                                        width: double.infinity,
                                        height: 135,

                                        decoration: BoxDecoration(
                                          color: AppColors.border,

                                          borderRadius: BorderRadius.circular(
                                            10,
                                          ),
                                        ),

                                        child: Icon(
                                          Icons.agriculture_rounded,
                                          color: AppColors.primaryGreen,
                                          size: 55,
                                        ),
                                      );
                                    },
                                  ),
                                ),

                                const SizedBox(height: 15),

                                // ===========================================
                                // TITLE
                                // ===========================================
                                Text(
                                  'Start Selling Your Fresh\nProduce',

                                  style: TextStyle(
                                    color: AppColors.primaryGreen,
                                    fontSize: 18,
                                    height: 1.25,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),

                                const SizedBox(height: 7),

                                // ===========================================
                                // DESCRIPTION
                                // ===========================================
                                Text(
                                  'Join 500+ local farmers on BagsakAni '
                                  'and reach thousands of buyers in your area.',

                                  style: TextStyle(
                                    color: AppColors.secondaryText,
                                    fontSize: 12.5,
                                    height: 1.45,
                                    fontWeight: FontWeight.w400,
                                  ),
                                ),
                              ],
                            ),
                          ),

                          const SizedBox(height: 22),

                          // =================================================
                          // WHY SELL SECTION
                          // =================================================
                          Text(
                            'Why Sell on BagsakAni?',

                            style: TextStyle(
                              color: AppColors.primaryText,
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                            ),
                          ),

                          const SizedBox(height: 11),

                          // =================================================
                          // BENEFIT 1
                          // =================================================
                          _SellerBenefitCard(
                            icon: Icons.people_outline_rounded,

                            title: 'Reach More Buyers',

                            description:
                                'Instantly connect with thousands of local '
                                'families, households, and wholesalers.',
                          ),

                          const SizedBox(height: 10),

                          // =================================================
                          // BENEFIT 2
                          // =================================================
                          _SellerBenefitCard(
                            icon: Icons.currency_exchange_rounded,

                            title: 'Fair Pricing',

                            description:
                                'No middlemen cuts. Set your own prices and '
                                'keep 100% of your hard-earned profits.',
                          ),

                          const SizedBox(height: 10),

                          // =================================================
                          // BENEFIT 3
                          // =================================================
                          _SellerBenefitCard(
                            icon: Icons.local_shipping_outlined,

                            title: 'Easy Delivery',

                            description:
                                'Our logistics partners handle regional pickup '
                                'and delivery directly from your farm.',
                          ),

                          const SizedBox(height: 22),
                        ],
                      ),
                    ),
                  ),

                  // =========================================================
                  // REGISTER BUTTON
                  // =========================================================
                  Container(
                    width: double.infinity,

                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),

                    decoration: BoxDecoration(
                      color: AppColors.surface,

                      border: Border(top: BorderSide(color: AppColors.border)),
                    ),

                    child: SizedBox(
                      width: double.infinity,
                      height: 40,

                      child: ElevatedButton(
                        onPressed: () {
                          _registerAsSeller(context);
                        },

                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.primaryGreen,
                          foregroundColor: AppColors.onPrimary,

                          elevation: 0,

                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),

                        child: const Text(
                          'Register as Seller',

                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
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

  // ============================================================
  // REGISTER AS SELLER
  // ============================================================

  void _registerAsSeller(BuildContext context) {
    Navigator.push(
      context,

      MaterialPageRoute(builder: (_) => const SellerRegistrationScreen()),
    );
  }
}

// =============================================================
// SELLER BENEFIT CARD
// =============================================================

class _SellerBenefitCard extends StatelessWidget {
  final IconData icon;
  final String title;
  final String description;

  const _SellerBenefitCard({
    required this.icon,
    required this.title,
    required this.description,
  });


  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,

      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),

      decoration: BoxDecoration(
        color: AppColors.surface,

        borderRadius: BorderRadius.circular(14),

        border: Border.all(color: AppColors.border, width: 1),
      ),

      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,

        children: [
          // =========================================================
          // ICON
          // =========================================================
          Container(
            width: 38,
            height: 38,

            decoration: BoxDecoration(
              color: AppColors.elevatedSurface,
              shape: BoxShape.circle,
            ),

            child: Icon(icon, color: AppColors.primaryGreen, size: 20),
          ),

          const SizedBox(width: 12),

          // =========================================================
          // TEXT
          // =========================================================
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,

              children: [
                Text(
                  title,

                  style: TextStyle(
                    color: AppColors.primaryGreen,
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),

                const SizedBox(height: 3),

                Text(
                  description,

                  style: TextStyle(
                    color: AppColors.secondaryText,
                    fontSize: 12.5,
                    height: 1.35,
                    fontWeight: FontWeight.w400,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
