import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'login_screen.dart';
import '../../services/auth_provider.dart';
import '../../theme/app_colors.dart';
import '../../widgets/motion.dart';

import 'package:bagsak_ani/theme/app_tokens.dart';
import 'package:bagsak_ani/localization/l10n.dart';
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

                  padding: const EdgeInsets.fromLTRB(AppSpace.sm, AppSpace.sm, AppSpace.lg, AppSpace.sm),

                  child: Row(
                    children: [
                      IconButton(
                        tooltip: l10n.back,
                        onPressed: () {
                          Navigator.pop(context);
                        },

                        icon: Icon(
                          Icons.arrow_back_rounded,
                          color: AppColors.primaryGreen,
                          size: 19,
                        ),
                      ),

                      Text(
                        l10n.logOut,
                        style: context.text.titleLarge!.copyWith(color: AppColors.primaryGreen),
                      ),
                    ],
                  ),
                ),

                // CONFIRMATION CARD
                Expanded(
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.all(AppSpace.xl),

                      child: Container(
                        width: double.infinity,

                        padding: const EdgeInsets.fromLTRB(AppSpace.xl, AppSpace.xl, AppSpace.xl, AppSpace.xl),

                        decoration: BoxDecoration(
                          color: AppColors.surface,

                          borderRadius: BorderRadius.circular(AppRadius.lg),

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

                            const SizedBox(height: AppSpace.lg),

                            // TITLE
                            Text(
                              l10n.logOut2,
                              style: context.text.titleLarge,
                            ),

                            const SizedBox(height: AppSpace.sm),

                            // MESSAGE
                            Text(
                              l10n.areYouSureYouWantTo,
                              textAlign: TextAlign.center,

                              style: TextStyle(
                                color: AppColors.secondaryText,
                                fontSize: AppTextSize.caption,
                                height: 1.4,
                              ),
                            ),

                            const SizedBox(height: AppSpace.lg),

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

                                      side: BorderSide(color: AppColors.primaryGreen),

                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(AppRadius.xl),
                                      ),
                                    ),

                                    child: Text(
                                      l10n.cancel,
                                      style: TextStyle(
                                        fontSize: AppTextSize.caption,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  )),
                                ),

                                const SizedBox(width: AppSpace.sm),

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


                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(AppRadius.xl),
                                      ),
                                    ),

                                    child: Text(
                                      l10n.logOut,
                                      style: TextStyle(
                                        fontSize: AppTextSize.caption,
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
