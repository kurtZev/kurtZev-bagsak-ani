import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'login_screen.dart';
import '../../services/auth_provider.dart';
import '../../theme/app_colors.dart';
import '../../widgets/motion.dart';

class LogoutConfirmationScreen extends StatelessWidget {
  const LogoutConfirmationScreen({super.key});

  @override
  Widget build(BuildContext context) {

    return Scaffold(
      backgroundColor: AppColors.primaryBackground,

      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),

            child: Column(
              children: [
                // HEADER
                Container(
                  color: AppColors.surface,

                  padding: const EdgeInsets.fromLTRB(8, 8, 16, 8),

                  child: Row(
                    children: [
                      IconButton(
                        onPressed: () {
                          Navigator.pop(context);
                        },

                        icon: Icon(
                          Icons.arrow_back_ios_new_rounded,
                          color: AppColors.primaryGreen,
                          size: 19,
                        ),
                      ),

                      Text(
                        'Log Out',
                        style: TextStyle(
                          color: AppColors.primaryGreen,
                          fontSize: 20,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),

                // CONFIRMATION CARD
                Expanded(
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),

                      child: Container(
                        width: double.infinity,

                        padding: const EdgeInsets.fromLTRB(20, 24, 20, 20),

                        decoration: BoxDecoration(
                          color: AppColors.surface,

                          borderRadius: BorderRadius.circular(16),

                          boxShadow: [
                            BoxShadow(
                              color: AppColors.shadow.withValues(alpha: 0.09),
                              blurRadius: 15,
                              offset: Offset(0, 5),
                            ),
                          ],
                        ),

                        child: Column(
                          mainAxisSize: MainAxisSize.min,

                          children: [
                            // ICON
                            Container(
                              width: 54,
                              height: 54,

                              decoration: BoxDecoration(
                                color: AppColors.elevatedSurface,
                                shape: BoxShape.circle,
                              ),

                              child: Icon(
                                Icons.logout,
                                color: AppColors.primaryGreen,
                                size: 28,
                              ),
                            ),

                            const SizedBox(height: 14),

                            // TITLE
                            Text(
                              'Log Out?',
                              style: TextStyle(
                                color: AppColors.primaryText,
                                fontSize: 18,
                                fontWeight: FontWeight.w700,
                              ),
                            ),

                            const SizedBox(height: 8),

                            // MESSAGE
                            Text(
                              'Are you sure you want to log out of your BagsakAni account?',
                              textAlign: TextAlign.center,

                              style: TextStyle(
                                color: AppColors.secondaryText,
                                fontSize: 11,
                                height: 1.4,
                              ),
                            ),

                            const SizedBox(height: 18),

                            // BUTTONS
                            Row(
                              children: [
                                // CANCEL
                                Expanded(
                                  child: PressScale(child: OutlinedButton(
                                    onPressed: () {
                                      Navigator.pop(context);
                                    },

                                    style: OutlinedButton.styleFrom(
                                      foregroundColor: AppColors.primaryGreen,

                                      side: BorderSide(color: AppColors.primaryGreen),

                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(20),
                                      ),
                                    ),

                                    child: const Text(
                                      'Cancel',
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  )),
                                ),

                                const SizedBox(width: 8),

                                // LOG OUT
                                Expanded(
                                  child: PressScale(child: ElevatedButton(
                                    onPressed: () async {
                                      await context.read<AuthProvider>().logout();
                                      if (context.mounted) {
                                        Navigator.pushAndRemoveUntil(
                                          context,
                                          FadeScalePageRoute(
                                            builder: (_) => const LoginScreen(),
                                          ),
                                          (route) => false,
                                        );
                                      }
                                    },
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: AppColors.primaryGreen,

                                      foregroundColor: AppColors.onPrimary,

                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(20),
                                      ),
                                    ),

                                    child: const Text(
                                      'Log Out',
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  )),
                                ),
                              ],
                            ),
                          ],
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
    );
  }
}
