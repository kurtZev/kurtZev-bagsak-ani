import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../home/notification_screen.dart';
import '../../services/auth_provider.dart';
import '../../widgets/anita_avatar.dart';
import '../../widgets/bagsakani_logo.dart';
import '../../widgets/dark_mode_toggle.dart';
import '../../widgets/read_aloud_settings.dart';
import '../../theme/app_colors.dart';
import 'delete_account_screen.dart';
import 'language_screen.dart';
import 'policies_screen.dart';
import 'security_screen.dart';

import 'package:bagsak_ani/theme/app_tokens.dart';
import 'package:bagsak_ani/localization/l10n.dart';
import 'package:bagsak_ani/guides/guides.dart';
class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  // BUILD
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.primaryBackground,

      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 600),

            child: Column(
              children: [
                // HEADER
                Container(
                  color: AppColors.surface,
                  padding: const EdgeInsets.fromLTRB(AppSpace.xs, AppSpace.sm, AppSpace.lg, AppSpace.sm),
                  child: Row(
                    children: [
                      IconButton(
                        onPressed: () => Navigator.maybePop(context),
                        icon: Icon(
                          Icons.arrow_back_rounded,
                          color: AppColors.primaryGreen,
                          size: 26,
                        ),
                        tooltip: l10n.back,
                      ),

                      const SizedBox(width: AppSpace.xxs),

                      Text(
                        l10n.settings,
                        style: context.text.titleLarge!.copyWith(color: AppColors.primaryGreen),
                      ),
                    ],
                  ),
                ),

                // SETTINGS CONTENT
                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.lg, AppSpace.lg, AppSpace.xl),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _sectionTitle(l10n.appearance),

                        const ThemeModeSelector(),

                        const SizedBox(height: AppSpace.xl),

                        _sectionTitle(l10n.language),

                        _settingsItem(
                          icon: Icons.translate_rounded,
                          title: l10n.appLanguage,
                          // Rebuilt by MyApp on every language change.
                          value: localeController.language.nativeName,
                          onTap: () => Navigator.push(
                            context,
                            MaterialPageRoute(builder: (_) => const LanguageScreen()),
                          ),
                        ),

                        const SizedBox(height: AppSpace.xl),

                        _sectionTitle(l10n.readAloud),

                        const ReadAloudSettings(),

                        const SizedBox(height: AppSpace.xl),

                        _sectionTitle(l10n.alerts),

                        // Opens the same switches as the Notifications
                        // screen, so changes are saved to the account.
                        _settingsItem(
                          icon: Icons.notifications_none,
                          title: l10n.notifications,
                          onTap: () => NotificationSettingsSheet.show(context),
                        ),

                        const SizedBox(height: AppSpace.xl),

                        _sectionTitle(l10n.privacyAndSecurity),

                        _settingsItem(
                          icon: Icons.shield_outlined,
                          title: l10n.privacy,
                          onTap: () => _openPolicies(
                            context,
                            PolicySectionId.privacy,
                          ),
                        ),

                        _settingsItem(
                          icon: Icons.lock_outline,
                          title: l10n.security,
                          onTap: () => Navigator.push(
                            context,
                            MaterialPageRoute(builder: (_) => const SecurityScreen()),
                          ),
                        ),

                        if (context.select<AuthProvider, bool>((a) => a.isLoggedIn)) ...[
                          const SizedBox(height: AppSpace.xl),

                          _sectionTitle(l10n.accountData),

                          _settingsItem(
                            icon: Icons.person_remove_outlined,
                            title: l10n.deleteAccount,
                            onTap: () => Navigator.push(
                              context,
                              MaterialPageRoute(builder: (_) => const DeleteAccountScreen()),
                            ),
                          ),
                        ],

                        const SizedBox(height: AppSpace.xl),

                        _sectionTitle(l10n.guideHowItWorks),

                        _settingsItem(
                          icon: Icons.school_outlined,
                          title: l10n.guideHowItWorks,
                          onTap: () => Navigator.push(
                            context,
                            MaterialPageRoute(builder: (_) => const HowItWorksScreen()),
                          ),
                        ),

                        const SizedBox(height: AppSpace.xl),

                        _sectionTitle(l10n.about),

                        _settingsItem(
                          icon: Icons.info_outline,
                          title: l10n.aboutBagsakani,
                          onTap: () => _showAbout(context),
                        ),

                        _settingsItem(
                          icon: Icons.gavel_outlined,
                          title: l10n.policiesLegal,
                          onTap: () => _openPolicies(context),
                        ),

                        _settingsItem(
                          icon: Icons.description_outlined,
                          title: l10n.termsAndConditions,
                          onTap: () => _openPolicies(
                            context,
                            PolicySectionId.terms,
                          ),
                        ),

                        // Log out lives on the Profile screen.
                        const SizedBox(height: AppSpace.xl),

                        Center(
                          child: Text(
                            l10n.bagsakaniVersion100,
                            style: context.text.bodySmall,
                          ),
                        ),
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

  // SECTION TITLE

  Widget _sectionTitle(String title) {
    return Padding(
      padding: const EdgeInsets.only(left: AppSpace.xs, bottom: AppSpace.sm),
      child: Text(
        title,
        style: TextStyle(
          color: AppColors.secondaryText,
          fontSize: AppTextSize.body,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }

  // SETTINGS ITEM

  Widget _settingsItem({
    required IconData icon,
    required String title,
    required VoidCallback onTap,
    String? value,
  }) {
    return Material(
      color: AppColors.surface,
      child: InkWell(
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 56),
          padding: const EdgeInsets.symmetric(horizontal: AppSpace.md, vertical: AppSpace.sm),
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: AppColors.border)),
          ),
          child: Row(
            children: [
              Icon(icon, color: AppColors.primaryGreen, size: 24),

              const SizedBox(width: AppSpace.lg),

              Expanded(
                child: Text(
                  title,
                  style: TextStyle(
                    color: AppColors.primaryText,
                    fontSize: AppTextSize.bodyLarge,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),

              if (value != null)
                Flexible(
                  child: Padding(
                    padding: const EdgeInsets.only(left: AppSpace.sm),
                    child: Text(
                      value,
                      textAlign: TextAlign.end,
                      style: TextStyle(color: AppColors.secondaryText, fontSize: AppTextSize.body),
                    ),
                  ),
                ),

              Icon(Icons.chevron_right, color: AppColors.primaryGreen, size: 24),
            ],
          ),
        ),
      ),
    );
  }

  // POLICIES PAGE

  void _openPolicies(BuildContext context, [String? sectionId]) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => PoliciesScreen(initialSectionId: sectionId),
      ),
    );
  }

  // INFO DIALOG

  void _showAbout(BuildContext context) {
    showDialog(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          key: const ValueKey('about-bagsakani'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const BagsakAniLogo(height: 96),
                const SizedBox(height: AppSpace.md),
                Text(l10n.aboutBagsakani, style: context.text.titleLarge, textAlign: TextAlign.center),
                const SizedBox(height: AppSpace.sm),
                Text(
                  l10n.buyFreshProduceStraightFromLocal,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: AppSpace.lg),
                Row(
                  children: [
                    const AnitaAvatar(circular: true, size: 44),
                    const SizedBox(width: AppSpace.md),
                    Expanded(
                      child: Text(
                        l10n.isYourBagsakaniAssistantForProducts(AnitaBrand.name),
                        style: context.text.bodySmall,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: AppSpace.lg),
                Text(l10n.version100, style: context.text.bodySmall),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: Text(l10n.close),
            ),
          ],
        );
      },
    );
  }
}
