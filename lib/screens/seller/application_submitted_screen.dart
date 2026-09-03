import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../home/home_screen.dart';
import '../../services/auth_provider.dart';
import 'seller_dashboard_screen.dart';
import 'seller_application_status_screen.dart';

class ApplicationSubmittedScreen extends StatelessWidget {
  const ApplicationSubmittedScreen({
    super.key,
    this.applicationId = 'APP-ANI-94821',
  });

  final String applicationId;

  @override
  Widget build(BuildContext context) {
    const Color darkGreen = Color(0xFF174D21);
    const Color lightGreen = Color(0xFFF0F9F1);
    const Color textGray = Color(0xFF747474);
    const Color borderColor = Color(0xFFE5EAE5);

    return Scaffold(
      backgroundColor: const Color(0xFFF5F5F5),


      // MOBILE-SIZED FRAME (matches seller_registration_screen.dart)

      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 390),

            child: Scaffold(
              backgroundColor: const Color(0xFFF5F5F5),

              body: Column(
                children: [

                  // TOP STATUS BAR

                  Container(
                    height: 32,
                    color: Colors.white,
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Row(
                      children: [
                        const Text(
                          '9:41',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF222222),
                          ),
                        ),
                        const Spacer(),

                        // Signal
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Container(
                              width: 3,
                              height: 5,
                              decoration: BoxDecoration(
                                color: const Color(0xFF222222),
                                borderRadius: BorderRadius.circular(1),
                              ),
                            ),
                            const SizedBox(width: 2),
                            Container(
                              width: 3,
                              height: 7,
                              decoration: BoxDecoration(
                                color: const Color(0xFF222222),
                                borderRadius: BorderRadius.circular(1),
                              ),
                            ),
                            const SizedBox(width: 2),
                            Container(
                              width: 3,
                              height: 9,
                              decoration: BoxDecoration(
                                color: const Color(0xFF222222),
                                borderRadius: BorderRadius.circular(1),
                              ),
                            ),
                            const SizedBox(width: 7),

                            const Icon(
                              Icons.wifi,
                              size: 15,
                              color: Color(0xFF222222),
                            ),

                            const SizedBox(width: 5),

                            // Battery
                            Container(
                              width: 18,
                              height: 9,
                              decoration: BoxDecoration(
                                border: Border.all(
                                  color: const Color(0xFF222222),
                                  width: 1,
                                ),
                                borderRadius: BorderRadius.circular(2),
                              ),
                              child: Padding(
                                padding: const EdgeInsets.all(1),
                                child: Container(
                                  decoration: BoxDecoration(
                                    color: const Color(0xFF222222),
                                    borderRadius: BorderRadius.circular(1),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),

                  // =========================================================
                  // APP HEADER
                  // =========================================================
                  Container(
                    height: 39,
                    decoration: const BoxDecoration(
                      color: Colors.white,
                      border: Border(
                        top: BorderSide(color: Color(0xFFE8E8E8), width: 1),
                        bottom: BorderSide(color: Color(0xFFE8E8E8), width: 1),
                      ),
                    ),
                    child: Row(
                      children: [
                        const SizedBox(width: 18),

                        // Back button
                        GestureDetector(
                          onTap: () {
                            Navigator.pop(context);
                          },
                          child: const Icon(
                            Icons.arrow_back_ios_new,
                            size: 19,
                            color: Color(0xFF315A38),
                          ),
                        ),

                        const SizedBox(width: 10),

                        const Text(
                          'Registration Status',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF315A38),
                          ),
                        ),
                      ],
                    ),
                  ),

                  // =========================================================
                  // MAIN CONTENT
                  // =========================================================
                  Expanded(
                    child: SingleChildScrollView(
                      child: Column(
                        children: [
                          Container(
                            width: double.infinity,
                            color: Colors.white,
                            padding: const EdgeInsets.fromLTRB(18, 26, 18, 18),
                            child: Column(
                              children: [
                                // =================================================
                                // SUCCESS CHECKMARK
                                // =================================================
                                Container(
                                  width: 68,
                                  height: 68,
                                  decoration: const BoxDecoration(
                                    color: lightGreen,
                                    shape: BoxShape.circle,
                                  ),
                                  child: const Icon(
                                    Icons.check,
                                    size: 44,
                                    color: darkGreen,
                                  ),
                                ),

                                const SizedBox(height: 17),

                                // =================================================
                                // TITLE
                                // =================================================
                                const Text(
                                  'Application Submitted!',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w700,
                                    color: darkGreen,
                                  ),
                                ),

                                const SizedBox(height: 8),

                                // =================================================
                                // DESCRIPTION
                                // =================================================
                                const Text(
                                  'Thank you for applying to become a BagsakAni\n'
                                  'seller. Our team will review your application\n'
                                  'within 2-3 business days.',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    height: 1.55,
                                    color: textGray,
                                  ),
                                ),

                                const SizedBox(height: 13),

                                const Text(
                                  'You will receive a notification once your application is\n'
                                  'approved.',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    fontSize: 9.5,
                                    height: 1.5,
                                    color: Color(0xFF999999),
                                  ),
                                ),

                                const SizedBox(height: 18),

                                // =================================================
                                // APPLICATION ID CARD
                                // =================================================
                                Container(
                                  width: double.infinity,
                                  height: 63,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 11,
                                  ),
                                  decoration: BoxDecoration(
                                    color: Colors.white,
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(
                                      color: borderColor,
                                      width: 1,
                                    ),
                                    boxShadow: [
                                      BoxShadow(
                                        color: Colors.black.withOpacity(0.025),
                                        blurRadius: 3,
                                        offset: const Offset(0, 1),
                                      ),
                                    ],
                                  ),
                                  child: Row(
                                    children: [
                                      // Product / application image
                                      Container(
                                        width: 43,
                                        height: 43,
                                        decoration: BoxDecoration(
                                          color: const Color(0xFFF2F2F2),
                                          borderRadius: BorderRadius.circular(
                                            8,
                                          ),
                                        ),
                                        child: ClipRRect(
                                          borderRadius: BorderRadius.circular(
                                            8,
                                          ),
                                          child: Image.asset(
                                            'assets/images/application_product.png',
                                            fit: BoxFit.cover,

                                            // If the image is not available,
                                            // display a simple fallback.
                                            errorBuilder:
                                                (context, error, stackTrace) {
                                                  return const Icon(
                                                    Icons.eco,
                                                    size: 25,
                                                    color: Color(0xFF5D8B62),
                                                  );
                                                },
                                          ),
                                        ),
                                      ),

                                      const SizedBox(width: 12),

                                      // Application information
                                      Column(
                                        mainAxisAlignment:
                                            MainAxisAlignment.center,
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          const Text(
                                            'Application ID',
                                            style: TextStyle(
                                              fontSize: 9.5,
                                              fontWeight: FontWeight.w600,
                                              color: Color(0xFF333333),
                                            ),
                                          ),

                                          const SizedBox(height: 2),

                                          Text(
                                            applicationId,
                                            style: const TextStyle(
                                              fontSize: 9,
                                              fontWeight: FontWeight.w700,
                                              color: darkGreen,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),

                          // =======================================================
                          // BUTTONS
                          // =======================================================
                          Container(
                            width: double.infinity,
                            color: Colors.white,
                            padding: const EdgeInsets.fromLTRB(14, 11, 14, 14),
                            child: Column(
                              children: [
                                // =================================================
                                // =================================================
                                // VIEW APPLICATION STATUS (PRIMARY ACTION FOR PENDING)
                                // =================================================
                                SizedBox(
                                  width: double.infinity,
                                  height: 38,
                                  child: ElevatedButton.icon(
                                    onPressed: () {
                                      Navigator.push(
                                        context,
                                        MaterialPageRoute(
                                          builder: (context) =>
                                              const SellerApplicationStatusScreen(
                                                applicationNumber: 'BSA-SELLER-001',
                                                dateSubmitted: 'Pending Verification',
                                              ),
                                        ),
                                      );
                                    },
                                    icon: const Icon(Icons.track_changes_rounded, size: 16),
                                    label: const Text(
                                      'View Application Status',
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: darkGreen,
                                      foregroundColor: Colors.white,
                                      elevation: 0,
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(11),
                                      ),
                                    ),
                                  ),
                                ),

                                const SizedBox(height: 10),

                                // =================================================
                                // GO TO HOME (BUYER MODE)
                                // =================================================
                                SizedBox(
                                  width: double.infinity,
                                  height: 38,
                                  child: OutlinedButton.icon(
                                    onPressed: () async {
                                      await context.read<AuthProvider>().switchMode('buyer');
                                      if (context.mounted) {
                                        Navigator.pushAndRemoveUntil(
                                          context,
                                          MaterialPageRoute(
                                            builder: (context) => const HomeScreen(),
                                          ),
                                          (route) => false,
                                        );
                                      }
                                    },
                                    icon: const Icon(Icons.shopping_bag_outlined, size: 16),
                                    label: const Text(
                                      'Continue Shopping (Buyer Mode)',
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                    style: OutlinedButton.styleFrom(
                                      foregroundColor: darkGreen,
                                      side: const BorderSide(color: darkGreen, width: 1.2),
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(11),
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),

                          // Remaining light background
                          Container(height: 95, color: const Color(0xFFF8F8F8)),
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
}
