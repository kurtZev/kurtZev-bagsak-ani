import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../home/home_screen.dart';
import '../../services/auth_provider.dart';
import 'seller_application_status_screen.dart';
import '../../theme/app_colors.dart';
import '../../widgets/motion.dart';

import 'package:bagsak_ani/theme/app_tokens.dart';
import 'package:bagsak_ani/localization/l10n.dart';
/// Shown right after a seller application is sent. It only confirms what just
/// happened; the application's real status lives on
/// [SellerApplicationStatusScreen].
class ApplicationSubmittedScreen extends StatelessWidget {
  const ApplicationSubmittedScreen({super.key});

  @override
  Widget build(BuildContext context) {

    return Scaffold(
      backgroundColor: AppColors.primaryBackground,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(AppSpace.xl, 48, AppSpace.xl, AppSpace.xl),
              children: [
                Center(
                  child: Container(
                    width: 96,
                    height: 96,
                    decoration: BoxDecoration(
                      color: AppColors.elevatedSurface,
                      shape: BoxShape.circle,
                    ),
                    child: Icon(Icons.check_rounded, size: 56, color: AppColors.primaryGreen),
                  ),
                ),
                SizedBox(height: AppSpace.xl),
                Text(
                  l10n.applicationSent,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: AppTextSize.headline,
                    fontWeight: FontWeight.w800,
                    color: AppColors.primaryGreen,
                  ),
                ),
                SizedBox(height: AppSpace.sm),
                Text(
                  l10n.weWillNotifyYouWhenIt,
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: AppTextSize.bodyLarge, height: 1.4, color: AppColors.primaryText),
                ),
                SizedBox(height: AppSpace.xxl),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    onPressed: () {
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => const SellerApplicationStatusScreen(),
                        ),
                      );
                    },
                    icon: const Icon(Icons.hourglass_top_rounded),
                    label: Text(l10n.viewStatus),
                  ),
                ),
                SizedBox(height: AppSpace.md),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed: () async {
                      await context.read<AuthProvider>().switchMode('buyer');
                      if (context.mounted) {
                        Navigator.pushAndRemoveUntil(
                          context,
                          FadeScalePageRoute(builder: (_) => const HomeScreen()),
                          (route) => false,
                        );
                      }
                    },
                    icon: const Icon(Icons.home_outlined, size: 22),
                    label: Text(l10n.backToHome),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size.fromHeight(52),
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
