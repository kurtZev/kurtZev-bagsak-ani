import 'package:flutter/material.dart';

import '../home/notification_screen.dart';
import '../../widgets/dark_mode_toggle.dart';
import '../../theme/app_colors.dart';
import 'policies_screen.dart';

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
                  padding: const EdgeInsets.fromLTRB(4, 8, 16, 8),
                  child: Row(
                    children: [
                      IconButton(
                        onPressed: () => Navigator.maybePop(context),
                        icon: Icon(
                          Icons.arrow_back_rounded,
                          color: AppColors.primaryGreen,
                          size: 26,
                        ),
                        tooltip: 'Back',
                      ),

                      const SizedBox(width: 2),

                      Text(
                        'Settings',
                        style: TextStyle(
                          color: AppColors.primaryGreen,
                          fontSize: 20,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),

                // SETTINGS CONTENT
                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _sectionTitle('Appearance'),

                        const ThemeModeSelector(),

                        const SizedBox(height: 20),

                        _sectionTitle('Alerts'),

                        // Opens the same switches as the Notifications
                        // screen, so changes are saved to the account.
                        _settingsItem(
                          icon: Icons.notifications_none,
                          title: 'Notifications',
                          onTap: () => NotificationSettingsSheet.show(context),
                        ),

                        const SizedBox(height: 20),

                        _sectionTitle('Privacy and security'),

                        _settingsItem(
                          icon: Icons.shield_outlined,
                          title: 'Privacy',
                          onTap: () => _openPolicies(
                            context,
                            PolicySectionId.privacy,
                          ),
                        ),

                        _settingsItem(
                          icon: Icons.lock_outline,
                          title: 'Security',
                          onTap: () => _showInfo(
                            context,
                            title: 'Security',
                            message: 'Use a strong password and never share it '
                                'with anyone.',
                          ),
                        ),

                        const SizedBox(height: 20),

                        _sectionTitle('About'),

                        _settingsItem(
                          icon: Icons.info_outline,
                          title: 'About BagsakAni',
                          onTap: () => _showInfo(
                            context,
                            title: 'About BagsakAni',
                            message: 'Buy fresh produce straight from local '
                                'farmers and sellers.\n\nVersion 1.0.0',
                          ),
                        ),

                        _settingsItem(
                          icon: Icons.gavel_outlined,
                          title: 'Policies & Legal',
                          onTap: () => _openPolicies(context),
                        ),

                        _settingsItem(
                          icon: Icons.description_outlined,
                          title: 'Terms and Conditions',
                          onTap: () => _openPolicies(
                            context,
                            PolicySectionId.terms,
                          ),
                        ),

                        // Log out lives on the Profile screen.
                        const SizedBox(height: 28),

                        Center(
                          child: Text(
                            'BagsakAni version 1.0.0',
                            style: TextStyle(color: AppColors.secondaryText, fontSize: 13),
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
      padding: const EdgeInsets.only(left: 4, bottom: 6),
      child: Text(
        title,
        style: TextStyle(
          color: AppColors.secondaryText,
          fontSize: 14,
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
  }) {
    return Material(
      color: AppColors.surface,
      child: InkWell(
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 56),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: AppColors.border)),
          ),
          child: Row(
            children: [
              Icon(icon, color: AppColors.primaryGreen, size: 24),

              const SizedBox(width: 14),

              Expanded(
                child: Text(
                  title,
                  style: TextStyle(
                    color: AppColors.primaryText,
                    fontSize: 16,
                    fontWeight: FontWeight.w500,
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

  void _showInfo(
    BuildContext context, {
    required String title,
    required String message,
  }) {
    showDialog(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: Text(title),
          content: SingleChildScrollView(child: Text(message)),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Close'),
            ),
          ],
        );
      },
    );
  }
}
