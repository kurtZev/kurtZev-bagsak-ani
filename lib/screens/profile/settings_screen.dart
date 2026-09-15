import 'package:flutter/material.dart';

import '../auth/logout_confirmation_screen.dart';
import '../home/notification_screen.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  // COLORS
  static const Color darkGreen = Color(0xFF175B2A);
  static const Color softText = Color(0xFF5C665F);
  static const Color softBorder = Color(0xFFD9E5DC);
  static const Color textColor = Color(0xFF26352B);

  // BUILD
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF7F9F7),

      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 600),

            child: Column(
              children: [
                // HEADER
                Container(
                  color: Colors.white,
                  padding: const EdgeInsets.fromLTRB(4, 8, 16, 8),
                  child: Row(
                    children: [
                      IconButton(
                        onPressed: () => Navigator.maybePop(context),
                        icon: const Icon(
                          Icons.arrow_back_rounded,
                          color: darkGreen,
                          size: 26,
                        ),
                        tooltip: 'Back',
                      ),

                      const SizedBox(width: 2),

                      const Text(
                        'Settings',
                        style: TextStyle(
                          color: darkGreen,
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
                          onTap: () => _showInfo(
                            context,
                            title: 'Privacy',
                            message: 'BagsakAni uses your details only for your '
                                'account, orders and delivery.',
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
                          icon: Icons.description_outlined,
                          title: 'Terms and Conditions',
                          onTap: () => _showInfo(
                            context,
                            title: 'Terms and Conditions',
                            message: 'By using BagsakAni, you agree to use the '
                                'application responsibly and provide accurate '
                                'account information.\n\n'
                                'Orders placed through the application are '
                                'subject to product availability and seller '
                                'confirmation.\n\n'
                                'Users are responsible for keeping their account '
                                'credentials secure.',
                          ),
                        ),

                        const SizedBox(height: 28),

                        // LOG OUT — the same confirmation as Profile, which
                        // also signs the account out on this device.
                        SizedBox(
                          width: double.infinity,
                          child: OutlinedButton.icon(
                            onPressed: () {
                              Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) => const LogoutConfirmationScreen(),
                                ),
                              );
                            },
                            icon: const Icon(
                              Icons.logout,
                              color: Color(0xFFC62828),
                              size: 22,
                            ),
                            label: const Text(
                              'Log out',
                              style: TextStyle(color: Color(0xFFC62828)),
                            ),
                            style: OutlinedButton.styleFrom(
                              side: const BorderSide(color: Color(0xFFC62828), width: 1.5),
                              minimumSize: const Size.fromHeight(52),
                            ),
                          ),
                        ),

                        const SizedBox(height: 16),

                        const Center(
                          child: Text(
                            'BagsakAni version 1.0.0',
                            style: TextStyle(color: softText, fontSize: 13),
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
        style: const TextStyle(
          color: softText,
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
      color: Colors.white,
      child: InkWell(
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 56),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: const BoxDecoration(
            border: Border(bottom: BorderSide(color: softBorder)),
          ),
          child: Row(
            children: [
              Icon(icon, color: darkGreen, size: 24),

              const SizedBox(width: 14),

              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(
                    color: textColor,
                    fontSize: 16,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),

              const Icon(Icons.chevron_right, color: darkGreen, size: 24),
            ],
          ),
        ),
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
