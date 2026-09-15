import 'package:flutter/material.dart';

import 'seller_registration_screen.dart';

class BecomeASellerScreen extends StatelessWidget {
  const BecomeASellerScreen({super.key});


  // COLORS


  static const Color darkGreen = Color(0xFF194D22);
  static const Color lightGreen = Color(0xFFF1F8F2);
  static const Color iconGreen = Color(0xFFEAF5EC);
  static const Color borderGreen = Color(0xFFDCE8DE);
  static const Color textDark = Color(0xFF27352B);
  static const Color textGrey = Color(0xFF68736B);

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF5F5F5),

      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 750),

            child: Scaffold(
              backgroundColor: Colors.white,

              body: Column(
                children: [
                  // =========================================================
                  // HEADER
                  // =========================================================
                  Container(
                    height: 64,

                    padding: const EdgeInsets.symmetric(horizontal: 16),

                    decoration: const BoxDecoration(
                      color: Colors.white,

                      border: Border(
                        bottom: BorderSide(color: Color(0xFFE1E8E2)),
                      ),
                    ),

                    child: Row(
                      children: [
                        IconButton(
                          onPressed: () {
                            Navigator.pop(context);
                          },

                          padding: EdgeInsets.zero,

                          icon: const Icon(
                            Icons.arrow_back_ios_new_rounded,
                            color: darkGreen,
                            size: 22,
                          ),
                        ),

                        const SizedBox(width: 8),

                        Flexible(
                          child: const Text(
                            'Become a Seller',
  
                            style: TextStyle(
                              color: darkGreen,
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
                              color: lightGreen,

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
                                          color: const Color(0xFFDCEBDD),

                                          borderRadius: BorderRadius.circular(
                                            10,
                                          ),
                                        ),

                                        child: const Icon(
                                          Icons.agriculture_rounded,
                                          color: darkGreen,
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
                                const Text(
                                  'Start Selling Your Fresh\nProduce',

                                  style: TextStyle(
                                    color: darkGreen,
                                    fontSize: 18,
                                    height: 1.25,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),

                                const SizedBox(height: 7),

                                // ===========================================
                                // DESCRIPTION
                                // ===========================================
                                const Text(
                                  'Join 500+ local farmers on BagsakAni '
                                  'and reach thousands of buyers in your area.',

                                  style: TextStyle(
                                    color: textGrey,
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
                          const Text(
                            'Why Sell on BagsakAni?',

                            style: TextStyle(
                              color: textDark,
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

                    decoration: const BoxDecoration(
                      color: Colors.white,

                      border: Border(top: BorderSide(color: Color(0xFFE5EAE6))),
                    ),

                    child: SizedBox(
                      width: double.infinity,
                      height: 40,

                      child: ElevatedButton(
                        onPressed: () {
                          _registerAsSeller(context);
                        },

                        style: ElevatedButton.styleFrom(
                          backgroundColor: darkGreen,
                          foregroundColor: Colors.white,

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

  static const Color darkGreen = Color(0xFF194D22);
  static const Color iconGreen = Color(0xFFEAF5EC);
  static const Color borderGreen = Color(0xFFDCE8DE);
  static const Color textGrey = Color(0xFF68736B);

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,

      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),

      decoration: BoxDecoration(
        color: Colors.white,

        borderRadius: BorderRadius.circular(14),

        border: Border.all(color: borderGreen, width: 1),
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

            decoration: const BoxDecoration(
              color: iconGreen,
              shape: BoxShape.circle,
            ),

            child: Icon(icon, color: darkGreen, size: 20),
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

                  style: const TextStyle(
                    color: darkGreen,
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),

                const SizedBox(height: 3),

                Text(
                  description,

                  style: const TextStyle(
                    color: textGrey,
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
