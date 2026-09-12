import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../services/cart_service.dart';
import '../home/home_screen.dart';
import '../home/categories_screen.dart';
import '../cart/cart_screen.dart';
import '../orders/orders_screen.dart';
import 'profile_screen.dart';
import '../auth/login_screen.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  // COLORS
  static const Color darkGreen = Color(0xFF175B2A);
  static const Color softText = Color(0xFF6B756E);
  static const Color softBorder = Color(0xFFD9E5DC);
  static const Color lightGreen = Color(0xFFF3F8F4);
  static const Color textColor = Color(0xFF26352B);

  String selectedLanguage = 'English';

  // BUILD
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF7F9F7),

      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 390),

            child: Column(
              children: [
                // HEADER
                // =====================================================
                Container(
                  color: Colors.white,
                  padding: const EdgeInsets.fromLTRB(8, 10, 16, 10),
                  child: Row(
                    children: [
                      IconButton(
                        onPressed: () {
                          if (Navigator.canPop(context)) {
                            Navigator.pop(context);
                          }
                        },
                        icon: const Icon(
                          Icons.arrow_back_ios_new_rounded,
                          color: darkGreen,
                          size: 18,
                        ),
                        tooltip: 'Back',
                      ),

                      const SizedBox(width: 2),

                      const Text(
                        'Settings',
                        style: TextStyle(
                          color: darkGreen,
                          fontSize: 19,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),

                // SETTINGS CONTENT
                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(14, 14, 14, 20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // ACCOUNT
                        _sectionTitle('ACCOUNT'),

                        _settingsItem(
                          icon: Icons.person_outline,
                          title: 'Account Settings',
                          onTap: () {
                            Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) => const ProfileScreen(),
                              ),
                            );
                          },
                        ),

                        _settingsItem(
                          icon: Icons.notifications_none,
                          title: 'Notification Settings',
                          onTap: () {
                            _showNotificationSettings(context);
                          },
                        ),

                        const SizedBox(height: 12),

                        // PRIVACY & SECURITY
                        _sectionTitle('PRIVACY & SECURITY'),

                        _settingsItem(
                          icon: Icons.shield_outlined,
                          title: 'Privacy',
                          onTap: () {
                            _showPrivacy(context);
                          },
                        ),

                        _settingsItem(
                          icon: Icons.lock_outline,
                          title: 'Security',
                          onTap: () {
                            _showSecurity(context);
                          },
                        ),

                        const SizedBox(height: 12),

                        // GENERAL
                        _sectionTitle('GENERAL'),

                        _settingsItem(
                          icon: Icons.language,
                          title: 'Language',
                          trailingText: selectedLanguage,
                          onTap: () {
                            _showLanguageDialog(context);
                          },
                        ),

                        _settingsItem(
                          icon: Icons.info_outline,
                          title: 'About BagsakAni',
                          onTap: () {
                            _showAbout(context);
                          },
                        ),

                        const SizedBox(height: 12),

                        // LEGAL
                        _sectionTitle('LEGAL'),

                        _settingsItem(
                          icon: Icons.description_outlined,
                          title: 'Terms and Conditions',
                          onTap: () {
                            _showTerms(context);
                          },
                        ),

                        const SizedBox(height: 20),

                        // LOG OUT
                        SizedBox(
                          width: double.infinity,
                          height: 45,
                          child: OutlinedButton.icon(
                            onPressed: () {
                              _showLogoutConfirmation(context);
                            },
                            icon: const Icon(
                              Icons.logout,
                              color: Color(0xFFE53935),
                              size: 19,
                            ),
                            label: const Text(
                              'Log Out',
                              style: TextStyle(
                                color: Color(0xFFE53935),
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            style: OutlinedButton.styleFrom(
                              side: const BorderSide(color: Color(0xFFE53935)),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                          ),
                        ),

                        const SizedBox(height: 10),

                        const Center(
                          child: Text(
                            'BagsakAni',
                            style: TextStyle(
                              color: softText,
                              fontSize: 11,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),

                        const SizedBox(height: 4),

                        const Center(
                          child: Text(
                            'Version 1.0.0',
                            style: TextStyle(color: softText, fontSize: 10),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),

                // BOTTOM NAVIGATION
                _buildBottomNavigation(context),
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
      padding: const EdgeInsets.only(left: 4, bottom: 5),
      child: Text(
        title,
        style: const TextStyle(
          color: softText,
          fontSize: 9,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.4,
        ),
      ),
    );
  }

  // SETTINGS ITEM

  Widget _settingsItem({
    required IconData icon,
    required String title,
    required VoidCallback onTap,
    String? trailingText,
  }) {
    return Material(
      color: Colors.white,
      child: InkWell(
        onTap: onTap,
        child: Container(
          height: 48,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          decoration: const BoxDecoration(
            border: Border(bottom: BorderSide(color: softBorder, width: 0.8)),
          ),
          child: Row(
            children: [
              Icon(icon, color: darkGreen, size: 19),

              const SizedBox(width: 12),

              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(
                    color: textColor,
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),

              if (trailingText != null) ...[
                Text(
                  trailingText,
                  style: const TextStyle(color: softText, fontSize: 11),
                ),

                const SizedBox(width: 8),
              ],

              const Icon(Icons.chevron_right, color: darkGreen, size: 18),
            ],
          ),
        ),
      ),
    );
  }

  // NOTIFICATION SETTINGS
  void _showNotificationSettings(BuildContext context) {
    bool orderUpdates = true;
    bool promotions = true;
    bool announcements = true;

    showDialog(
      context: context,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (dialogContext, setDialogState) {
            return AlertDialog(
              title: const Text(
                'Notification Settings',
                style: TextStyle(color: darkGreen, fontWeight: FontWeight.w700),
              ),

              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Order Updates'),
                    subtitle: const Text('Receive updates about your orders.'),
                    value: orderUpdates,
                    activeThumbColor: darkGreen,
                    onChanged: (value) {
                      setDialogState(() {
                        orderUpdates = value;
                      });
                    },
                  ),

                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Promotions'),
                    subtitle: const Text('Receive offers and promotions.'),
                    value: promotions,
                    activeThumbColor: darkGreen,
                    onChanged: (value) {
                      setDialogState(() {
                        promotions = value;
                      });
                    },
                  ),

                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Announcements'),
                    subtitle: const Text('Receive important announcements.'),
                    value: announcements,
                    activeThumbColor: darkGreen,
                    onChanged: (value) {
                      setDialogState(() {
                        announcements = value;
                      });
                    },
                  ),
                ],
              ),

              actions: [
                TextButton(
                  onPressed: () {
                    Navigator.pop(dialogContext);
                  },
                  child: const Text('Done', style: TextStyle(color: darkGreen)),
                ),
              ],
            );
          },
        );
      },
    );
  }

  // PRIVACY

  void _showPrivacy(BuildContext context) {
    showDialog(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: const Text(
            'Privacy',
            style: TextStyle(color: darkGreen, fontWeight: FontWeight.w700),
          ),

          content: const Text(
            'BagsakAni respects your privacy. Your personal '
            'information is used only to provide account, '
            'shopping, order, and delivery services within '
            'the application.',
          ),

          actions: [
            TextButton(
              onPressed: () {
                Navigator.pop(dialogContext);
              },
              child: const Text('Close', style: TextStyle(color: darkGreen)),
            ),
          ],
        );
      },
    );
  }

  // SECURITY
  void _showSecurity(BuildContext context) {
    showDialog(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: const Text(
            'Security',
            style: TextStyle(color: darkGreen, fontWeight: FontWeight.w700),
          ),

          content: const Text(
            'Keep your BagsakAni account secure by using a '
            'strong password and keeping your account '
            'information private.',
          ),

          actions: [
            TextButton(
              onPressed: () {
                Navigator.pop(dialogContext);
              },
              child: const Text('Close', style: TextStyle(color: darkGreen)),
            ),
          ],
        );
      },
    );
  }

  // LANGUAGE
  void _showLanguageDialog(BuildContext context) {
    showDialog(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: const Text(
            'Language',
            style: TextStyle(color: darkGreen, fontWeight: FontWeight.w700),
          ),

          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              RadioListTile<String>(
                title: const Text('English'),
                value: 'English',
                groupValue: selectedLanguage,
                activeColor: darkGreen,
                onChanged: (value) {
                  if (value == null) return;

                  setState(() {
                    selectedLanguage = value;
                  });

                  Navigator.pop(dialogContext);
                },
              ),

              RadioListTile<String>(
                title: const Text('Filipino'),
                value: 'Filipino',
                groupValue: selectedLanguage,
                activeColor: darkGreen,
                onChanged: (value) {
                  if (value == null) return;

                  setState(() {
                    selectedLanguage = value;
                  });

                  Navigator.pop(dialogContext);
                },
              ),
            ],
          ),
        );
      },
    );
  }

  // ABOUT
  void _showAbout(BuildContext context) {
    showDialog(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: const Text(
            'About BagsakAni',
            style: TextStyle(color: darkGreen, fontWeight: FontWeight.w700),
          ),

          content: const Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'BagsakAni',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  color: darkGreen,
                ),
              ),

              SizedBox(height: 8),

              Text(
                'A fresh produce shopping application that '
                'connects buyers with local farmers and sellers.',
              ),

              SizedBox(height: 12),

              Text(
                'Version 1.0.0',
                style: TextStyle(color: softText, fontSize: 12),
              ),
            ],
          ),

          actions: [
            TextButton(
              onPressed: () {
                Navigator.pop(dialogContext);
              },
              child: const Text('Close', style: TextStyle(color: darkGreen)),
            ),
          ],
        );
      },
    );
  }

  // TERMS
  void _showTerms(BuildContext context) {
    showDialog(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: const Text(
            'Terms and Conditions',
            style: TextStyle(color: darkGreen, fontWeight: FontWeight.w700),
          ),

          content: const SingleChildScrollView(
            child: Text(
              'By using BagsakAni, you agree to use the '
              'application responsibly and provide accurate '
              'account information.\n\n'
              'Orders placed through the application are '
              'subject to product availability and seller '
              'confirmation.\n\n'
              'Users are responsible for keeping their account '
              'credentials secure.',
            ),
          ),

          actions: [
            TextButton(
              onPressed: () {
                Navigator.pop(dialogContext);
              },
              child: const Text('Close', style: TextStyle(color: darkGreen)),
            ),
          ],
        );
      },
    );
  }

  // LOGOUT CONFIRMATION
  void _showLogoutConfirmation(BuildContext context) {
    showDialog(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
          ),

          contentPadding: const EdgeInsets.fromLTRB(24, 24, 24, 16),

          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 58,
                height: 58,
                decoration: const BoxDecoration(
                  color: lightGreen,
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.logout, color: darkGreen, size: 28),
              ),

              const SizedBox(height: 14),

              const Text(
                'Log Out?',
                style: TextStyle(
                  color: textColor,
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                ),
              ),

              const SizedBox(height: 8),

              const Text(
                'Are you sure you want to log out of your '
                'BagsakAni account?',
                textAlign: TextAlign.center,
                style: TextStyle(color: softText, fontSize: 12, height: 1.4),
              ),

              const SizedBox(height: 20),

              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () {
                        Navigator.pop(dialogContext);
                      },
                      style: OutlinedButton.styleFrom(
                        foregroundColor: darkGreen,
                        side: const BorderSide(color: darkGreen),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      child: const Text('Cancel'),
                    ),
                  ),

                  const SizedBox(width: 10),

                  Expanded(
                    child: ElevatedButton(
                      onPressed: () {
                        Navigator.pop(dialogContext);

                        Navigator.pushAndRemoveUntil(
                          context,
                          MaterialPageRoute(
                            builder: (_) => const LoginScreen(),
                          ),
                          (route) => false,
                        );
                      },
                      style: ElevatedButton.styleFrom(
                        backgroundColor: darkGreen,
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      child: const Text('Log Out'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  // BOTTOM NAVIGATION

  Widget _buildBottomNavigation(BuildContext context) {
    return Consumer<CartService>(
      builder: (context, cart, child) {
        return Container(
          height: 62,

          decoration: const BoxDecoration(
            color: Colors.white,
            border: Border(top: BorderSide(color: softBorder, width: 0.8)),
          ),

          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: [
              // HOME
              _bottomItem(
                icon: Icons.home_outlined,
                label: 'Home',
                onTap: () {
                  Navigator.pushAndRemoveUntil(
                    context,
                    MaterialPageRoute(builder: (_) => const HomeScreen()),
                    (route) => false,
                  );
                },
              ),

              // CATEGORIES
              _bottomItem(
                icon: Icons.grid_view_outlined,
                label: 'Categories',
                onTap: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => CategoriesScreen(
                        onBack: () => Navigator.pop(context),
                      ),
                    ),
                  );
                },
              ),

              // CART
              Stack(
                clipBehavior: Clip.none,
                children: [
                  _bottomItem(
                    icon: Icons.shopping_cart_outlined,
                    label: 'Cart',
                    onTap: () {
                      Navigator.push(
                        context,
                        MaterialPageRoute(builder: (_) => const CartScreen()),
                      );
                    },
                  ),

                  if (cart.count > 0)
                    Positioned(
                      right: -4,
                      top: -4,
                      child: Container(
                        padding: const EdgeInsets.all(3),
                        decoration: const BoxDecoration(
                          color: Color(0xFF6FCF84),
                          shape: BoxShape.circle,
                        ),
                        child: Text(
                          cart.count.toString(),
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 9,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ),
                ],
              ),

              // ORDERS
              _bottomItem(
                icon: Icons.receipt_long_outlined,
                label: 'Orders',
                onTap: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const OrdersScreen()),
                  );
                },
              ),

              // PROFILE
              _bottomItem(
                icon: Icons.person_outline,
                label: 'Profile',
                selected: true,
                onTap: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const ProfileScreen()),
                  );
                },
              ),
            ],
          ),
        );
      },
    );
  }

  // BOTTOM NAVIGATION ITEM

  Widget _bottomItem({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
    bool selected = false,
  }) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,

      child: SizedBox(
        width: 55,

        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,

          children: [
            Icon(icon, size: 21, color: selected ? darkGreen : softText),

            const SizedBox(height: 3),

            Text(
              label,
              style: TextStyle(
                fontSize: 9,
                color: selected ? darkGreen : softText,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
