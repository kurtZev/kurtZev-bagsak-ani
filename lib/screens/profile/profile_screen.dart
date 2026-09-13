import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../home/home_screen.dart';
import '../orders/orders_screen.dart';
import '../reviews/my_reviews_screen.dart';
import '../chekout/select_address_screen.dart';
import '../seller/become_a_seller_screen.dart';
import '../seller/seller_dashboard_screen.dart';
import '../seller/seller_application_status_screen.dart';
import '../seller/seller_registration_screen.dart';
import 'settings_screen.dart';
import '../support/help_center_screen.dart';
import '../auth/logout_confirmation_screen.dart';
import '../chekout/payment_method_screen.dart';
import '../seller/seller_subscription_screen.dart';
import '../../services/auth_provider.dart';
import '../../utils/image_picking.dart';
import '../../widgets/app_avatar.dart';
import 'package:bagsak_ani/widgets/app_snackbar.dart';

// ============================================================
// PROFILE DATA
// ============================================================

class ProfileData {
  String fullName;
  String username;
  String email;
  String phone;
  String dob;

  ProfileData({
    required this.fullName,
    required this.username,
    required this.email,
    required this.phone,
    required this.dob,
  });
}

// ============================================================
// PROFILE SCREEN
// ============================================================

class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key});

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  bool isEditing = false;
  bool isLoading = true;

  ProfileData profileData = ProfileData(
    fullName: '',
    username: '',
    email: '',
    phone: '',
    dob: '',
  );

  @override
  void initState() {
    super.initState();
    _loadProfile();
  }

  // ============================================================
  // LOAD PROFILE
  // ============================================================

  Future<void> _loadProfile() async {
    if (!mounted) return;

    final auth = context.read<AuthProvider>();
    if (auth.currentUser != null) {
      final user = auth.currentUser!;
      profileData = ProfileData(
        fullName: user['name']?.toString() ?? '',
        username: user['email']?.toString().split('@').first ?? '',
        email: user['email']?.toString() ?? '',
        phone: user['phone']?.toString() ?? '',
        dob: '',
      );
    }

    setState(() {
      isLoading = false;
    });
  }

  // ============================================================
  // SAVE PROFILE
  // ============================================================

  Future<void> _saveProfile(ProfileData updated) async {
    if (!mounted) return;

    setState(() {
      profileData = updated;
      isEditing = false;
    });

    ScaffoldMessenger.of(context).showAppSnackBar(
      const SnackBar(content: Text('Profile updated successfully.')),
    );
  }

  // ============================================================
  // GO TO HOME
  // ============================================================

  void _goBackToHome() {
    Navigator.pushAndRemoveUntil(
      context,
      MaterialPageRoute(builder: (_) => const HomeScreen()),
      (route) => false,
    );
  }

  // ============================================================
  // OPEN BECOME A SELLER
  // ============================================================

  void _openBecomeASeller() {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const BecomeASellerScreen()),
    );
  }

  // ============================================================
  // OPEN PAYMENT METHODS
  // ============================================================

  void _openPaymentMethods() {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const PaymentMethodScreen()),
    );
  }

  // ============================================================
  // BUILD
  // ============================================================

  @override
  Widget build(BuildContext context) {
    const darkGreen = Color(0xFF175B2A);
    const softText = Color(0xFF6B756E);
    const lightGreen = Color(0xFFE8F2EC);

    // ==========================================================
    // LOADING
    // ==========================================================

    if (isLoading) {
      return const Scaffold(
        backgroundColor: Colors.white,
        body: Center(
          child: CircularProgressIndicator(color: Color(0xFF175B2A)),
        ),
      );
    }

    // ==========================================================
    // EDIT PROFILE
    // ==========================================================

    if (isEditing) {
      return _EditProfileView(
        profile: profileData,
        onBack: () {
          setState(() {
            isEditing = false;
          });
        },
        onSave: _saveProfile,
      );
    }

    // ==========================================================
    // PROFILE STATUS
    // ==========================================================

    final auth = context.watch<AuthProvider>();

    final String displayName = auth.displayName.isNotEmpty
        ? auth.displayName
        : (profileData.fullName.trim().isNotEmpty
            ? profileData.fullName.trim()
            : 'Your Name');

    final String displayEmail = auth.email.isNotEmpty
        ? auth.email
        : (profileData.email.trim().isNotEmpty
            ? profileData.email.trim()
            : 'No email added');

    final bool hasName = displayName.isNotEmpty && displayName != 'Your Name';
    final bool hasEmail = displayEmail.isNotEmpty && displayEmail != 'No email added';

    // ==========================================================
    // MAIN PROFILE
    // ==========================================================

    return Scaffold(
      backgroundColor: Colors.white,

      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 750),

            child: Column(
              children: [
                // ==================================================
                // CONTENT
                // ==================================================
                Expanded(
                  child: SingleChildScrollView(
                    physics: const BouncingScrollPhysics(),

                    padding: const EdgeInsets.fromLTRB(16, 10, 16, 20),

                    child: Column(
                      children: [
                        // =================================================
                        // HEADER
                        // =================================================
                        Row(
                          children: [
                            // -------------------------------------------------
                            // BACK TO HOME
                            // -------------------------------------------------
                            Material(
                              color: Colors.transparent,

                              child: InkWell(
                                borderRadius: BorderRadius.circular(24),

                                onTap: _goBackToHome,

                                child: const Padding(
                                  padding: EdgeInsets.all(10),

                                  child: Icon(
                                    Icons.arrow_back_ios_new_rounded,
                                    color: darkGreen,
                                    size: 20,
                                  ),
                                ),
                              ),
                            ),

                            const SizedBox(width: 4),

                            // -------------------------------------------------
                            // TITLE
                            // -------------------------------------------------
                            const Expanded(
                              child: Text(
                                'My Account',

                                style: TextStyle(
                                  color: darkGreen,
                                  fontSize: 22,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),

                            // -------------------------------------------------
                            // SETTINGS
                            // -------------------------------------------------
                            IconButton(
                              onPressed: () {
                                Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                    builder: (_) => const SettingsScreen(),
                                  ),
                                );
                              },

                              icon: const Icon(
                                Icons.settings_outlined,
                                color: darkGreen,
                              ),

                              tooltip: 'Settings',
                            ),
                          ],
                        ),

                        const SizedBox(height: 14),

                        // =================================================
                        // PROFILE IMAGE
                        // =================================================
                        // Shows this account's own picture, or the BagSakAni
                        // blank avatar when it has none. Never the app logo,
                        // an asset photo, or anyone else's image.
                        CircleAvatar(
                          radius: 44,

                          backgroundColor: lightGreen,

                          child: UserAvatar(
                            imageUrl: auth.profileImageUrl,
                            radius: 38,
                            background: const Color(0xFFEAF3EA),
                            foreground: darkGreen,
                          ),
                        ),

                        const SizedBox(height: 14),

                        // =================================================
                        // NAME
                        // =================================================
                        Text(
                          displayName,

                          style: TextStyle(
                            color: hasName ? const Color(0xFF26352B) : softText,

                            fontSize: 20,
                            fontWeight: FontWeight.w700,
                          ),
                        ),

                        const SizedBox(height: 4),

                        // =================================================
                        // EMAIL
                        // =================================================
                        Text(
                          displayEmail,

                          style: TextStyle(
                            color: hasEmail ? softText : softText.withValues(alpha: 0.6),
                            fontSize: 13,
                          ),
                        ),

                        const SizedBox(height: 8),

                        // =================================================
                        // CURRENT MODE BADGE
                        // =================================================
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                          decoration: BoxDecoration(
                            color: lightGreen,
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.shopping_bag_outlined, size: 13, color: darkGreen),
                              SizedBox(width: 4),
                              Text(
                                'Buyer Mode',
                                style: TextStyle(
                                  color: darkGreen,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        ),

                        const SizedBox(height: 14),

                        // =================================================
                        // EDIT PROFILE BUTTON
                        // =================================================
                        SizedBox(
                          width: 130,
                          height: 40,

                          child: ElevatedButton(
                            onPressed: () {
                              setState(() {
                                isEditing = true;
                              });
                            },

                            style: ElevatedButton.styleFrom(
                              backgroundColor: darkGreen,
                              foregroundColor: Colors.white,
                              elevation: 0,

                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14),
                              ),
                            ),

                            child: const Text(
                              'Edit Profile',

                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ),

                        const SizedBox(height: 18),

                        // =================================================
                        // SELLER CARD / BECOME A SELLER
                        // =================================================
                        // =================================================
                        // SELLER CARD / BECOME A SELLER
                        // =================================================
                        if (auth.isSellerApproved) ...[
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.all(14),
                            decoration: BoxDecoration(
                              gradient: const LinearGradient(
                                colors: [Color(0xFF175B2A), Color(0xFF2E7D4F)],
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                              ),
                              borderRadius: BorderRadius.circular(14),
                              boxShadow: const [
                                BoxShadow(
                                  color: Color(0x20175B2A),
                                  blurRadius: 10,
                                  offset: Offset(0, 4),
                                ),
                              ],
                            ),
                            child: Row(
                              children: [
                                Container(
                                  padding: const EdgeInsets.all(8),
                                  decoration: BoxDecoration(
                                    color: Colors.white.withValues(alpha: 0.2),
                                    shape: BoxShape.circle,
                                  ),
                                  child: const Icon(Icons.storefront_rounded, color: Colors.white, size: 22),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      const Text(
                                        'Seller Mode Available',
                                        style: TextStyle(
                                          color: Colors.white,
                                          fontWeight: FontWeight.bold,
                                          fontSize: 13,
                                        ),
                                      ),
                                      Text(
                                        auth.shopName.isNotEmpty ? auth.shopName : 'Manage your farm store & sales',
                                        style: TextStyle(
                                          color: Colors.white.withValues(alpha: 0.85),
                                          fontSize: 11,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                ElevatedButton.icon(
                                  onPressed: () async {
                                    await auth.switchMode('seller');
                                    if (context.mounted) {
                                      Navigator.pushReplacement(
                                        context,
                                        MaterialPageRoute(builder: (_) => const SellerDashboardScreen()),
                                      );
                                    }
                                  },
                                  icon: const Icon(Icons.swap_horiz_rounded, size: 16),
                                  label: const Text('Switch', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: Colors.white,
                                    foregroundColor: darkGreen,
                                    elevation: 0,
                                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                    minimumSize: Size.zero,
                                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 14),
                        ] else if (auth.isSellerPending) ...[
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.all(14),
                            decoration: BoxDecoration(
                              color: const Color(0xFFFFF8E1),
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(color: const Color(0xFFFFD54F)),
                              boxShadow: const [
                                BoxShadow(
                                  color: Color(0x10FFA000),
                                  blurRadius: 8,
                                  offset: Offset(0, 3),
                                ),
                              ],
                            ),
                            child: Row(
                              children: [
                                Container(
                                  padding: const EdgeInsets.all(8),
                                  decoration: const BoxDecoration(
                                    color: Color(0xFFFFECB3),
                                    shape: BoxShape.circle,
                                  ),
                                  child: const Icon(Icons.hourglass_top_rounded, color: Color(0xFFE65100), size: 22),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: const [
                                      Text(
                                        'Seller Verification Pending',
                                        style: TextStyle(
                                          color: Color(0xFFE65100),
                                          fontWeight: FontWeight.bold,
                                          fontSize: 13,
                                        ),
                                      ),
                                      SizedBox(height: 2),
                                      Text(
                                        'Waiting for admin verification before switching to Seller Mode.',
                                        style: TextStyle(
                                          color: Color(0xFF795548),
                                          fontSize: 11,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                ElevatedButton(
                                  onPressed: () {
                                    Navigator.push(
                                      context,
                                      MaterialPageRoute(
                                        builder: (_) => const SellerApplicationStatusScreen(),
                                      ),
                                    );
                                  },
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: const Color(0xFFE65100),
                                    foregroundColor: Colors.white,
                                    elevation: 0,
                                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                    minimumSize: Size.zero,
                                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                                  ),
                                  child: const Text('Status', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 11)),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 14),
                        ] else if (auth.isSellerRejected) ...[
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.all(14),
                            decoration: BoxDecoration(
                              color: const Color(0xFFFFEBEE),
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(color: const Color(0xFFEF9A9A)),
                            ),
                            child: Row(
                              children: [
                                Container(
                                  padding: const EdgeInsets.all(8),
                                  decoration: const BoxDecoration(
                                    color: Color(0xFFFFCDD2),
                                    shape: BoxShape.circle,
                                  ),
                                  child: const Icon(Icons.error_outline_rounded, color: Color(0xFFC62828), size: 22),
                                ),
                                const SizedBox(width: 12),
                                const Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        'Seller Application Needs Review',
                                        style: TextStyle(
                                          color: Color(0xFFC62828),
                                          fontWeight: FontWeight.bold,
                                          fontSize: 13,
                                        ),
                                      ),
                                      SizedBox(height: 2),
                                      Text(
                                        'Please review feedback and re-apply.',
                                        style: TextStyle(color: Color(0xFF5D4037), fontSize: 11),
                                      ),
                                    ],
                                  ),
                                ),
                                ElevatedButton(
                                  onPressed: () {
                                    Navigator.push(
                                      context,
                                      MaterialPageRoute(
                                        builder: (_) => const SellerRegistrationScreen(),
                                      ),
                                    );
                                  },
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: const Color(0xFFC62828),
                                    foregroundColor: Colors.white,
                                    elevation: 0,
                                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                    minimumSize: Size.zero,
                                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                                  ),
                                  child: const Text('Re-apply', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 11)),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 14),
                        ] else ...[
                          SizedBox(
                            width: double.infinity,
                            height: 42,
                            child: OutlinedButton.icon(
                              onPressed: _openBecomeASeller,
                              icon: const Icon(Icons.storefront_outlined, size: 18),
                              style: OutlinedButton.styleFrom(
                                foregroundColor: darkGreen,
                                side: const BorderSide(color: darkGreen),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12),
                                ),
                              ),
                              label: const Text(
                                'Become a Seller',
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 14),
                        ],

                        if (auth.isSellerPending)
                          _ProfileMenuItem(
                            icon: Icons.hourglass_top_rounded,
                            label: 'Seller Application Status (Pending Review)',
                            labelColor: const Color(0xFFE65100),
                            iconColor: const Color(0xFFE65100),
                            onTap: () {
                              Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) => const SellerApplicationStatusScreen(),
                                ),
                              );
                            },
                          ),

                        // =================================================
                        // SELLER SUBSCRIPTION
                        // =================================================
                        _ProfileMenuItem(
                          icon: Icons.card_membership_outlined,
                          label: 'Seller Subscription',

                          onTap: () {
                            Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) => const SellerSubscriptionScreen(),
                              ),
                            );
                          },
                        ),

                        // =================================================
                        // MY ORDERS
                        // =================================================
                        _ProfileMenuItem(
                          icon: Icons.receipt_long_outlined,
                          label: 'My Orders',

                          onTap: () {
                            Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) => const OrdersScreen(),
                              ),
                            );
                          },
                        ),

                        // =================================================
                        // MY REVIEWS
                        // =================================================
                        _ProfileMenuItem(
                          icon: Icons.star_outline_rounded,
                          label: 'My Reviews',

                          onTap: () {
                            Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) => const MyReviewsScreen(),
                              ),
                            );
                          },
                        ),

                        // =================================================
                        // MY ADDRESSES
                        // =================================================
                        _ProfileMenuItem(
                          icon: Icons.location_on_outlined,
                          label: 'My Addresses',

                          onTap: () {
                            Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) => const SelectAddressScreen(),
                              ),
                            );
                          },
                        ),

                        // =================================================
                        // PAYMENT METHODS
                        // =================================================
                        _ProfileMenuItem(
                          icon: Icons.credit_card_outlined,
                          label: 'Payment Methods',

                          onTap: _openPaymentMethods,
                        ),

                        // =================================================
                        // HELP CENTER
                        // =================================================
                        _ProfileMenuItem(
                          icon: Icons.help_outline,
                          label: 'Help Center',

                          onTap: () {
                            Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) => const HelpCenterScreen(),
                              ),
                            );
                          },
                        ),

                        // =================================================
                        // SETTINGS
                        // =================================================
                        _ProfileMenuItem(
                          icon: Icons.settings_outlined,
                          label: 'Settings',

                          onTap: () {
                            Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) => const SettingsScreen(),
                              ),
                            );
                          },
                        ),

                        // =================================================
                        // LOGOUT
                        // =================================================
                        _ProfileMenuItem(
                          icon: Icons.logout,
                          label: 'Logout',

                          labelColor: const Color(0xFFE53935),

                          iconColor: const Color(0xFFE53935),

                          onTap: () {
                            Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) =>
                                    const LogoutConfirmationScreen(),
                              ),
                            );
                          },
                        ),

                        const SizedBox(height: 10),
                      ],
                    ),
                  ),
                ),

                // ==================================================
                // BOTTOM NAVIGATION
                // ==================================================
                _ProfileBottomNavigation(
                  onHome: _goBackToHome,

                  onCategories: () {
                    // Keeps the existing behavior.
                    if (Navigator.canPop(context)) {
                      Navigator.pop(context);
                    }
                  },

                  onCart: () {
                    // Keeps the existing behavior.
                    if (Navigator.canPop(context)) {
                      Navigator.pop(context);
                    }
                  },

                  onOrders: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => const OrdersScreen()),
                    );
                  },

                  onProfile: () {},
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ============================================================
// PROFILE MENU ITEM
// ============================================================

class _ProfileMenuItem extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color? labelColor;
  final Color? iconColor;
  final VoidCallback onTap;

  const _ProfileMenuItem({
    required this.icon,
    required this.label,
    required this.onTap,
    this.labelColor,
    this.iconColor,
  });

  @override
  Widget build(BuildContext context) {
    const darkGreen = Color(0xFF175B2A);
    const softBorder = Color(0xFFD9E5DC);

    return Material(
      color: Colors.transparent,

      child: InkWell(
        onTap: onTap,

        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 4),

          decoration: const BoxDecoration(
            border: Border(bottom: BorderSide(color: softBorder)),
          ),

          child: Row(
            children: [
              // ICON
              Icon(icon, color: iconColor ?? darkGreen, size: 21),

              const SizedBox(width: 12),

              // LABEL
              Expanded(
                child: Text(
                  label,

                  style: TextStyle(
                    color: labelColor ?? const Color(0xFF26352B),

                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),

              // CHEVRON
              Icon(
                Icons.chevron_right,
                color: labelColor ?? darkGreen,
                size: 20,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ============================================================
// PROFILE BOTTOM NAVIGATION
// ============================================================

class _ProfileBottomNavigation extends StatelessWidget {
  final VoidCallback onHome;
  final VoidCallback onCategories;
  final VoidCallback onCart;
  final VoidCallback onOrders;
  final VoidCallback onProfile;

  const _ProfileBottomNavigation({
    required this.onHome,
    required this.onCategories,
    required this.onCart,
    required this.onOrders,
    required this.onProfile,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 62,

      decoration: const BoxDecoration(
        color: Colors.white,

        border: Border(top: BorderSide(color: Color(0xFFD9E5DC))),

        boxShadow: [
          BoxShadow(
            color: Color(0x12000000),
            blurRadius: 6,
            offset: Offset(0, -2),
          ),
        ],
      ),

      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceAround,

        children: [
          // HOME
          _BottomItem(
            icon: Icons.home_outlined,
            label: 'Home',
            selected: false,
            onTap: onHome,
          ),

          // CATEGORIES
          _BottomItem(
            icon: Icons.grid_view_outlined,
            label: 'Categories',
            selected: false,
            onTap: onCategories,
          ),

          // CART
          _BottomItem(
            icon: Icons.shopping_cart_outlined,
            label: 'Cart',
            selected: false,
            onTap: onCart,
          ),

          // ORDERS
          _BottomItem(
            icon: Icons.receipt_long_outlined,
            label: 'Orders',
            selected: false,
            onTap: onOrders,
          ),

          // PROFILE
          _BottomItem(
            icon: Icons.person_outline,
            label: 'Profile',
            selected: true,
            onTap: onProfile,
          ),
        ],
      ),
    );
  }
}

// ============================================================
// BOTTOM NAVIGATION ITEM
// ============================================================

class _BottomItem extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _BottomItem({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    const darkGreen = Color(0xFF175B2A);
    const softText = Color(0xFF6B756E);

    return Material(
      color: Colors.transparent,

      child: InkWell(
        onTap: onTap,

        borderRadius: BorderRadius.circular(12),

        child: SizedBox(
          width: 58,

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
      ),
    );
  }
}

// ============================================================
// EDIT PROFILE
// ============================================================

class _EditProfileView extends StatefulWidget {
  final VoidCallback onBack;
  final ProfileData profile;
  final Future<void> Function(ProfileData) onSave;

  const _EditProfileView({
    required this.onBack,
    required this.profile,
    required this.onSave,
  });

  @override
  State<_EditProfileView> createState() => _EditProfileViewState();
}

class _EditProfileViewState extends State<_EditProfileView> {
  late final TextEditingController fullNameController;
  late final TextEditingController usernameController;
  late final TextEditingController emailController;
  late final TextEditingController phoneController;
  late final TextEditingController dobController;

  bool isSaving = false;

  /// Preview of a photo the user just picked, held only until the upload
  /// confirms. Always starts null so this screen can never inherit an image
  /// from a previous session, another screen or another user.
  Uint8List? _pendingPhotoBytes;
  bool _isPhotoBusy = false;

  @override
  void initState() {
    super.initState();

    fullNameController = TextEditingController(text: widget.profile.fullName);

    usernameController = TextEditingController(text: widget.profile.username);

    emailController = TextEditingController(text: widget.profile.email);

    phoneController = TextEditingController(text: widget.profile.phone);

    dobController = TextEditingController(text: widget.profile.dob);
  }

  @override
  void dispose() {
    fullNameController.dispose();
    usernameController.dispose();
    emailController.dispose();
    phoneController.dispose();
    dobController.dispose();

    super.dispose();
  }

  // ============================================================
  // PROFILE PHOTO
  // ============================================================

  void _showPhotoMessage(String message, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showAppSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: isError ? Colors.red : null,
      ),
    );
  }

  Future<void> _showPhotoOptions() async {
    if (_isPhotoBusy) return;

    const darkGreen = Color(0xFF175B2A);
    final auth = context.read<AuthProvider>();
    final bool hasPhoto = auth.hasProfileImage || _pendingPhotoBytes != null;

    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.only(top: 16, bottom: 4),
              child: Text(
                'Profile Photo',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
              ),
            ),
            ListTile(
              leading: const Icon(Icons.photo_camera_outlined, color: darkGreen),
              title: const Text('Take Photo with Camera'),
              onTap: () {
                Navigator.pop(ctx);
                _pickProfilePhoto(ImageSource.camera);
              },
            ),
            ListTile(
              leading: const Icon(Icons.photo_library_outlined, color: darkGreen),
              title: const Text('Choose from Photo Gallery'),
              onTap: () {
                Navigator.pop(ctx);
                _pickProfilePhoto(ImageSource.gallery);
              },
            ),
            if (hasPhoto)
              ListTile(
                leading: const Icon(Icons.delete_outline, color: Colors.red),
                title: const Text(
                  'Remove Photo',
                  style: TextStyle(color: Colors.red),
                ),
                onTap: () {
                  Navigator.pop(ctx);
                  _removeProfilePhoto();
                },
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  Future<void> _pickProfilePhoto(ImageSource source) async {
    final picked = await AppImagePicker.pick(
      source: source,
      onError: (msg) => _showPhotoMessage(msg, isError: true),
    );

    // Cancelled, denied or unreadable: the current photo stays exactly as it
    // is. Nothing is substituted.
    if (picked == null || !mounted) return;

    setState(() {
      _pendingPhotoBytes = picked.bytes;
      _isPhotoBusy = true;
    });

    try {
      await context.read<AuthProvider>().updateProfileImage(
            bytes: picked.bytes,
            filename: picked.filename,
          );
      if (!mounted) return;
      setState(() {
        _pendingPhotoBytes = null; // the stored photo is now the source of truth
        _isPhotoBusy = false;
      });
      _showPhotoMessage('Profile photo updated.');
    } catch (e) {
      if (!mounted) return;
      // Upload failed — drop the preview so the screen falls back to whatever
      // the account actually has (an existing photo, or the blank avatar).
      setState(() {
        _pendingPhotoBytes = null;
        _isPhotoBusy = false;
      });
      _showPhotoMessage('Could not upload your photo. Please try again.', isError: true);
    }
  }

  Future<void> _removeProfilePhoto() async {
    setState(() => _isPhotoBusy = true);
    try {
      await context.read<AuthProvider>().removeProfileImage();
      if (!mounted) return;
      setState(() {
        _pendingPhotoBytes = null;
        _isPhotoBusy = false;
      });
      _showPhotoMessage('Profile photo removed.');
    } catch (e) {
      if (!mounted) return;
      setState(() => _isPhotoBusy = false);
      _showPhotoMessage('Could not remove your photo. Please try again.', isError: true);
    }
  }

  // ============================================================
  // SAVE PROFILE
  // ============================================================

  Future<void> _handleSave() async {
    final updated = ProfileData(
      fullName: fullNameController.text.trim(),

      username: usernameController.text.trim(),

      email: emailController.text.trim(),

      phone: phoneController.text.trim(),

      dob: dobController.text.trim(),
    );

    // VALIDATION
    if (updated.fullName.isEmpty ||
        updated.username.isEmpty ||
        updated.email.isEmpty ||
        updated.phone.isEmpty ||
        updated.dob.isEmpty) {
      ScaffoldMessenger.of(context).showAppSnackBar(
        const SnackBar(content: Text('Please complete all profile fields.')),
      );

      return;
    }

    setState(() {
      isSaving = true;
    });

    await widget.onSave(updated);

    if (mounted) {
      setState(() {
        isSaving = false;
      });
    }
  }

  // ============================================================
  // BUILD EDIT PROFILE
  // ============================================================

  @override
  Widget build(BuildContext context) {
    const darkGreen = Color(0xFF175B2A);
    const lightGreen = Color(0xFFE8F2EC);

    return Scaffold(
      backgroundColor: Colors.white,

      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 750),

            child: SingleChildScrollView(
              physics: const BouncingScrollPhysics(),

              padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),

              child: Column(
                children: [
                  // ==================================================
                  // HEADER
                  // ==================================================
                  Row(
                    children: [
                      Material(
                        color: Colors.transparent,

                        child: InkWell(
                          onTap: isSaving ? null : widget.onBack,

                          borderRadius: BorderRadius.circular(24),

                          child: const Padding(
                            padding: EdgeInsets.all(10),

                            child: Icon(
                              Icons.arrow_back_ios_new_rounded,
                              color: darkGreen,
                              size: 19,
                            ),
                          ),
                        ),
                      ),

                      const SizedBox(width: 4),

                      const Expanded(
                        child: Text(
                          'Edit Profile',

                          style: TextStyle(
                            color: darkGreen,
                            fontSize: 20,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),

                  const SizedBox(height: 14),

                  // ==================================================
                  // PROFILE PHOTO
                  // ==================================================
                  // Live preview: a just-picked photo, else the stored one,
                  // else the BagSakAni blank avatar. Tapping opens camera /
                  // gallery / remove.
                  GestureDetector(
                    onTap: _isPhotoBusy ? null : _showPhotoOptions,

                    child: Stack(
                      alignment: Alignment.bottomRight,

                      children: [
                        CircleAvatar(
                          radius: 40,

                          backgroundColor: lightGreen,

                          child: _isPhotoBusy && _pendingPhotoBytes == null
                              ? const SizedBox(
                                  width: 26,
                                  height: 26,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2.4,
                                    color: darkGreen,
                                  ),
                                )
                              : UserAvatar(
                                  pendingBytes: _pendingPhotoBytes,
                                  imageUrl: context.watch<AuthProvider>().profileImageUrl,
                                  radius: 34,
                                  background: const Color(0xFFEAF3EA),
                                  foreground: darkGreen,
                                ),
                        ),

                        Container(
                          width: 30,
                          height: 30,

                          decoration: const BoxDecoration(
                            color: darkGreen,
                            shape: BoxShape.circle,
                          ),

                          child: _isPhotoBusy
                              ? const Padding(
                                  padding: EdgeInsets.all(7),
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white,
                                  ),
                                )
                              : const Icon(
                                  Icons.camera_alt,
                                  color: Colors.white,
                                  size: 16,
                                ),
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 20),

                  // ==================================================
                  // FULL NAME
                  // ==================================================
                  _buildField(
                    label: 'Full Name',
                    controller: fullNameController,
                  ),

                  // ==================================================
                  // USERNAME
                  // ==================================================
                  _buildField(
                    label: 'Username',
                    controller: usernameController,
                  ),

                  // ==================================================
                  // EMAIL
                  // ==================================================
                  _buildField(
                    label: 'Email',
                    controller: emailController,
                    keyboardType: TextInputType.emailAddress,
                  ),

                  // ==================================================
                  // PHONE
                  // ==================================================
                  _buildField(
                    label: 'Phone Number',
                    controller: phoneController,
                    keyboardType: TextInputType.phone,
                  ),

                  // ==================================================
                  // DATE OF BIRTH
                  // ==================================================
                  GestureDetector(
                    onTap: () async {
                      final currentDate =
                          DateTime.tryParse(dobController.text) ??
                          DateTime(2000, 1, 1);

                      final picked = await showDatePicker(
                        context: context,

                        initialDate: currentDate,

                        firstDate: DateTime(1900),

                        lastDate: DateTime.now(),
                      );

                      if (picked != null) {
                        dobController.text = picked
                            .toIso8601String()
                            .split('T')
                            .first;
                      }
                    },

                    child: AbsorbPointer(
                      child: _buildField(
                        label: 'Date of Birth',
                        controller: dobController,
                      ),
                    ),
                  ),

                  const SizedBox(height: 8),

                  // ==================================================
                  // SAVE BUTTON
                  // ==================================================
                  SizedBox(
                    width: double.infinity,
                    height: 44,

                    child: ElevatedButton(
                      onPressed: isSaving ? null : _handleSave,

                      style: ElevatedButton.styleFrom(
                        backgroundColor: darkGreen,

                        foregroundColor: Colors.white,

                        elevation: 0,

                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),

                      child: isSaving
                          ? const SizedBox(
                              width: 20,
                              height: 20,

                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Text(
                              'Save Changes',

                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w600,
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
  // TEXT FIELD
  // ============================================================

  Widget _buildField({
    required String label,
    required TextEditingController controller,
    TextInputType keyboardType = TextInputType.text,
  }) {
    const softBorder = Color(0xFFD9E5DC);
    const softText = Color(0xFF6B756E);
    const darkGreen = Color(0xFF175B2A);

    return Container(
      width: double.infinity,

      margin: const EdgeInsets.only(bottom: 14),

      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,

        children: [
          Text(
            label,

            style: const TextStyle(
              color: Color(0xFF26352B),
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),

          const SizedBox(height: 6),

          TextField(
            controller: controller,

            keyboardType: keyboardType,

            style: const TextStyle(color: Color(0xFF26352B), fontSize: 13),

            decoration: InputDecoration(
              filled: true,

              fillColor: const Color(0xFFF3F8F4),

              contentPadding: const EdgeInsets.symmetric(
                horizontal: 14,
                vertical: 13,
              ),

              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),

                borderSide: const BorderSide(color: softBorder),
              ),

              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),

                borderSide: const BorderSide(color: softBorder),
              ),

              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),

                borderSide: const BorderSide(color: darkGreen),
              ),

              hintText: label,

              hintStyle: const TextStyle(color: softText),
            ),
          ),
        ],
      ),
    );
  }
}
