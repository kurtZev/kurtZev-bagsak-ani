import 'package:flutter/material.dart';

import 'seller_registration_screen.dart';
import '../../theme/app_colors.dart';

import 'package:bagsak_ani/theme/app_tokens.dart';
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

                    padding: const EdgeInsets.symmetric(horizontal: AppSpace.lg),

                    decoration: BoxDecoration(
                      color: AppColors.surface,

                      border: Border(
                        bottom: BorderSide(color: AppColors.border),
                      ),
                    ),

                    child: Row(
                      children: [
                        IconButton(
                          tooltip: 'Back',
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

                        const SizedBox(width: AppSpace.sm),

                        Flexible(
                          child: Text(
                            'Become a Seller',
  
                            style: TextStyle(
                              color: AppColors.primaryGreen,
                              fontSize: AppTextSize.bodyLarge,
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

                      padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.lg, AppSpace.lg, AppSpace.xl),

                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,

                        children: [
                          // =================================================
                          // HERO CARD
                          // =================================================
                          Container(
                            width: double.infinity,

                            padding: const EdgeInsets.all(AppSpace.lg),

                            decoration: BoxDecoration(
                              color: AppColors.elevatedSurface,

                              borderRadius: BorderRadius.circular(AppRadius.lg),
                            ),

                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,

                              children: [
                                // ===========================================
                                // FARMER IMAGE
                                // ===========================================
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(AppRadius.md),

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

                                const SizedBox(height: AppSpace.lg),

                                // ===========================================
                                // TITLE
                                // ===========================================
                                Text(
                                  'Start Selling Your Fresh\nProduce',

                                  style: TextStyle(
                                    color: AppColors.primaryGreen,
                                    fontSize: AppTextSize.title,
                                    height: 1.25,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),

                                const SizedBox(height: AppSpace.sm),

                                // ===========================================
                                // DESCRIPTION
                                // ===========================================
                                Text(
                                  'Sell your harvest straight to buyers in the '
                                  '4th District of Iloilo.',

                                  style: TextStyle(
                                    color: AppColors.secondaryText,
                                    fontSize: AppTextSize.small,
                                    height: 1.45,
                                    fontWeight: FontWeight.w400,
                                  ),
                                ),
                              ],
                            ),
                          ),

                          const SizedBox(height: AppSpace.xl),

                          // =================================================
                          // WHY SELL SECTION
                          // =================================================
                          Text(
                            'Why Sell on BagsakAni?',

                            style: TextStyle(
                              color: AppColors.primaryText,
                              fontSize: AppTextSize.body,
                              fontWeight: FontWeight.w700,
                            ),
                          ),

                          const SizedBox(height: AppSpace.md),

                          // =================================================
                          // BENEFIT 1
                          // =================================================
                          _SellerBenefitCard(
                            icon: Icons.people_outline_rounded,

                            title: 'Buyers Near You',

                            description:
                                'Buyers in your district find your harvest, '
                                'with the nearest farms shown first.',
                          ),

                          const SizedBox(height: AppSpace.md),

                          // =================================================
                          // BENEFIT 2
                          // =================================================
                          _SellerBenefitCard(
                            icon: Icons.currency_exchange_rounded,

                            title: 'Fair Pricing',

                            description:
                                'Set your own prices and sell directly to '
                                'buyers, with no middleman in between.',
                          ),

                          const SizedBox(height: AppSpace.md),

                          // =================================================
                          // BENEFIT 3
                          // =================================================
                          _SellerBenefitCard(
                            icon: Icons.local_offer_outlined,

                            title: 'Sell Surplus Fast',

                            description:
                                'Lower the price with Bagsak Presyo and nearby '
                                'buyers get an alert before your harvest spoils.',
                          ),

                          const SizedBox(height: AppSpace.xl),
                        ],
                      ),
                    ),
                  ),

                  // =========================================================
                  // REGISTER BUTTON
                  // =========================================================
                  Container(
                    width: double.infinity,

                    padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.lg, AppSpace.lg, AppSpace.lg),

                    decoration: BoxDecoration(
                      color: AppColors.surface,

                      border: Border(top: BorderSide(color: AppColors.border)),
                    ),

                    child: SizedBox(
                      width: double.infinity,

                      child: ElevatedButton(
                        onPressed: () {
                          _registerAsSeller(context);
                        },


                        child: const Text(
                          'Register as Seller',

                          style: TextStyle(
                            fontSize: AppTextSize.body,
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

      padding: const EdgeInsets.symmetric(horizontal: AppSpace.md, vertical: AppSpace.md),

      decoration: BoxDecoration(
        color: AppColors.surface,

        borderRadius: BorderRadius.circular(AppRadius.lg),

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

          const SizedBox(width: AppSpace.md),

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
                    fontSize: AppTextSize.small,
                    fontWeight: FontWeight.w700,
                  ),
                ),

                const SizedBox(height: AppSpace.xs),

                Text(
                  description,

                  style: TextStyle(
                    color: AppColors.secondaryText,
                    fontSize: AppTextSize.small,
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
