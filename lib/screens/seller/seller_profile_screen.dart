import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../services/subscription_service.dart';
import '../../services/auth_provider.dart';
import '../home/home_screen.dart';
import '../auth/logout_confirmation_screen.dart';
import 'seller_edit_profile_screen.dart';
import 'seller_orders_screen.dart';
import 'seller_product_screen.dart';
import 'seller_subscription_screen.dart';

/// ---------------------------------------------------------------------------
/// MODEL — shared with seller_edit_profile_screen.dart
/// ---------------------------------------------------------------------------
class SellerProfile {
  String name;
  bool isVerified;
  double rating;
  int reviewCount;
  String location;
  String phone;
  String email;
  String about;
  String photoUrl;

  SellerProfile({
    required this.name,
    required this.isVerified,
    required this.rating,
    required this.reviewCount,
    required this.location,
    required this.phone,
    required this.email,
    required this.about,
    required this.photoUrl,
  });

  SellerProfile copy() => SellerProfile(
    name: name,
    isVerified: isVerified,
    rating: rating,
    reviewCount: reviewCount,
    location: location,
    phone: phone,
    email: email,
    about: about,
    photoUrl: photoUrl,
  );
}

/// ---------------------------------------------------------------------------
/// SCREEN
/// ---------------------------------------------------------------------------
class SellerProfileScreen extends StatefulWidget {
  const SellerProfileScreen({super.key});

  @override
  State<SellerProfileScreen> createState() => _SellerProfileScreenState();
}

class _SellerProfileScreenState extends State<SellerProfileScreen> {
  final SubscriptionService _subService = subscriptionService;

  SellerProfile _profile = SellerProfile(
    name: 'Mang Mar',
    isVerified: true,
    rating: 4.8,
    reviewCount: 120,
    location: 'Iloilo, Philippines',
    phone: '0917-XXX-XXXX',
    email: 'mangmar@email.com',
    about:
        'Local seller providing fresh and quality produce to buyers through BagsakAni.',
    photoUrl: 'https://images.unsplash.com/photo-1595152772835-219674b2a8a6',
  );

  int _navIndex = 4;

  @override
  void initState() {
    super.initState();
    _subService.addListener(_onServiceChanged);
    _initProfileFromAuth();
  }

  void _initProfileFromAuth() {
    final auth = context.read<AuthProvider>();
    if (auth.currentUser != null) {
      final name = auth.shopName.isNotEmpty
          ? auth.shopName
          : (auth.ownerName.isNotEmpty ? auth.ownerName : _profile.name);
      _profile.name = name;
      if (auth.email.isNotEmpty) _profile.email = auth.email;
      if (auth.sellerPhone.isNotEmpty) _profile.phone = auth.sellerPhone;
      if (auth.sellerAddress.isNotEmpty) _profile.location = auth.sellerAddress;
      if (auth.sellerDescription.isNotEmpty) _profile.about = auth.sellerDescription;
    }
  }

  void _switchToBuyer() async {
    await context.read<AuthProvider>().switchMode('buyer');
    if (mounted) {
      Navigator.pushAndRemoveUntil(
        context,
        MaterialPageRoute(builder: (_) => const HomeScreen()),
        (route) => false,
      );
    }
  }

  void _goToLogout() {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const LogoutConfirmationScreen()),
    );
  }

  @override
  void dispose() {
    _subService.removeListener(_onServiceChanged);
    super.dispose();
  }

  void _onServiceChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _goToEditProfile() async {
    final result = await Navigator.push<SellerProfile>(
      context,
      MaterialPageRoute(
        builder: (_) => SellerEditProfileScreen(profile: _profile.copy()),
      ),
    );

    if (result != null) {
      setState(() => _profile = result);
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Profile updated')));
      }
    }
  }

  void _goToMyProducts() {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const SellerProductScreen()),
    );
  }

  void _goToOrders() {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const SellerOrdersScreen()),
    );
  }

  void _goToSubscription() {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const SellerSubscriptionScreen()),
    );
  }


  void _onNavTap(int index) {
    if (index == _navIndex) return;
    setState(() => _navIndex = index);

    switch (index) {
      case 0:
        Navigator.pop(context);
        break;
      case 1:
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Navigate to Categories')));
        break;
      case 2:
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Navigate to Cart')));
        break;
      case 3:
        _goToOrders();
        break;
      case 4:
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    const darkGreen = Color(0xFF1B4332);

    return Scaffold(
      backgroundColor: const Color(0xFFF3F3F3),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 8, 16, 8),
              child: Row(
                children: [
                  IconButton(
                    icon: const Icon(Icons.arrow_back, color: Colors.black87),
                    onPressed: () => Navigator.maybePop(context),
                  ),
                  const Expanded(
                    child: Text(
                      'Seller Profile',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                        color: darkGreen,
                      ),
                    ),
                  ),
                  const SizedBox(width: 48),
                ],
              ),
            ),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Column(
                  children: [
                    _ProfileCard(
                      profile: _profile,
                      badge: _subService.getSellerBadge(),
                    ),
                    const SizedBox(height: 12),
                    _AboutCard(about: _profile.about),
                    const SizedBox(height: 12),
                    _ActionsCard(
                      onSwitchToBuyer: _switchToBuyer,
                      onEditProfile: _goToEditProfile,
                      onMyProducts: _goToMyProducts,
                      onOrders: _goToOrders,
                      onSubscription: _goToSubscription,
                      onLogout: _goToLogout,
                    ),
                    const SizedBox(height: 16),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
      bottomNavigationBar: _BottomNav(
        currentIndex: _navIndex,
        onTap: _onNavTap,
        cartCount: 3,
      ),
    );
  }
}

class _ProfileCard extends StatelessWidget {
  final SellerProfile profile;
  final String badge;

  const _ProfileCard({
    required this.profile,
    required this.badge,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        children: [
          Container(
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: const Color(0xFF7BC77E), width: 2),
            ),
            child: CircleAvatar(
              radius: 36,
              backgroundImage: profile.photoUrl.isNotEmpty
                  ? NetworkImage(profile.photoUrl)
                  : null,
              backgroundColor: Colors.grey.shade300,
            ),
          ),
          const SizedBox(height: 10),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                profile.name,
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.bold,
                ),
              ),
              if (profile.isVerified) ...[
                const SizedBox(width: 6),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFFDDF2E1),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.verified, size: 12, color: Color(0xFF2E7D32)),
                      SizedBox(width: 3),
                      Text(
                        'VERIFIED',
                        style: TextStyle(
                          fontSize: 10,
                          color: Color(0xFF2E7D32),
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 6),
          // Seller Plan Badge
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
            decoration: BoxDecoration(
              color: const Color(0xFFEAF4EC),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: const Color(0xFFD4EAD6)),
            ),
            child: Text(
              badge,
              style: const TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.bold,
                color: Color(0xFF1D5128),
              ),
            ),
          ),
          const SizedBox(height: 6),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.star, size: 16, color: Colors.amber),
              const SizedBox(width: 4),
              Text(
                '${profile.rating}',
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              const SizedBox(width: 4),
              Text(
                '(${profile.reviewCount} reviews)',
                style: const TextStyle(color: Colors.black54, fontSize: 12),
              ),
            ],
          ),
          const Divider(height: 24),
          Align(
            alignment: Alignment.centerLeft,
            child: Row(
              children: [
                const Icon(
                  Icons.place_outlined,
                  size: 18,
                  color: Color(0xFF1B4332),
                ),
                const SizedBox(width: 8),
                Text(profile.location),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: Row(
              children: [
                const Icon(
                  Icons.phone_outlined,
                  size: 18,
                  color: Color(0xFF1B4332),
                ),
                const SizedBox(width: 8),
                Text(profile.phone),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _AboutCard extends StatelessWidget {
  final String about;
  const _AboutCard({required this.about});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'About Seller',
            style: TextStyle(
              fontWeight: FontWeight.bold,
              color: Color(0xFF1B4332),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            about,
            style: const TextStyle(color: Colors.black87, height: 1.4),
          ),
        ],
      ),
    );
  }
}

class _ActionsCard extends StatelessWidget {
  final VoidCallback onSwitchToBuyer;
  final VoidCallback onEditProfile;
  final VoidCallback onMyProducts;
  final VoidCallback onOrders;
  final VoidCallback onSubscription;
  final VoidCallback onLogout;

  const _ActionsCard({
    required this.onSwitchToBuyer,
    required this.onEditProfile,
    required this.onMyProducts,
    required this.onOrders,
    required this.onSubscription,
    required this.onLogout,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        children: [
          _ActionTile(
            icon: Icons.swap_horiz_rounded,
            label: 'Switch to Buyer Mode',
            labelColor: const Color(0xFF1B4332),
            iconColor: const Color(0xFF1B4332),
            onTap: onSwitchToBuyer,
          ),
          const Divider(height: 1, indent: 16, endIndent: 16),
          _ActionTile(
            icon: Icons.edit_outlined,
            label: 'Edit Profile',
            onTap: onEditProfile,
          ),
          const Divider(height: 1, indent: 16, endIndent: 16),
          _ActionTile(
            icon: Icons.inventory_2_outlined,
            label: 'My Products',
            onTap: onMyProducts,
          ),
          const Divider(height: 1, indent: 16, endIndent: 16),
          _ActionTile(
            icon: Icons.receipt_long_outlined,
            label: 'Orders',
            onTap: onOrders,
          ),
          const Divider(height: 1, indent: 16, endIndent: 16),
          _ActionTile(
            icon: Icons.card_membership_outlined,
            label: 'Seller Subscription',
            onTap: onSubscription,
          ),
          const Divider(height: 1, indent: 16, endIndent: 16),
          _ActionTile(
            icon: Icons.logout,
            label: 'Logout',
            labelColor: Colors.red,
            iconColor: Colors.red,
            onTap: onLogout,
          ),
        ],
      ),
    );
  }
}

class _ActionTile extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color? labelColor;
  final Color? iconColor;
  final VoidCallback onTap;

  const _ActionTile({
    required this.icon,
    required this.label,
    required this.onTap,
    this.labelColor,
    this.iconColor,
  });

  @override
  Widget build(BuildContext context) {
    return ListTile(
      leading: Icon(icon, color: iconColor ?? const Color(0xFF1B4332)),
      title: Text(
        label,
        style: TextStyle(
          color: labelColor ?? Colors.black87,
          fontWeight: FontWeight.w600,
        ),
      ),
      onTap: onTap,
    );
  }
}

class _BottomNav extends StatelessWidget {
  final int currentIndex;
  final ValueChanged<int> onTap;
  final int cartCount;

  const _BottomNav({
    required this.currentIndex,
    required this.onTap,
    this.cartCount = 0,
  });

  @override
  Widget build(BuildContext context) {
    const darkGreen = Color(0xFF1B4332);
    final items = [
      (Icons.home_outlined, 'Home'),
      (Icons.grid_view_outlined, 'Categories'),
      (Icons.shopping_cart_outlined, 'Cart'),
      (Icons.inventory_2_outlined, 'Orders'),
      (Icons.person_outline, 'Profile'),
    ];

    return BottomAppBar(
      color: Colors.white,
      child: SizedBox(
        height: 62,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceAround,
          children: List.generate(items.length, (index) {
            final selected = index == currentIndex;
            final (icon, label) = items[index];

            return InkWell(
              onTap: () => onTap(index),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 8),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Stack(
                      clipBehavior: Clip.none,
                      children: [
                        Icon(
                          icon,
                          color: selected ? darkGreen : Colors.black45,
                          size: 22,
                        ),
                        if (index == 2 && cartCount > 0)
                          Positioned(
                            right: -6,
                            top: -4,
                            child: Container(
                              padding: const EdgeInsets.all(3),
                              decoration: const BoxDecoration(
                                color: Color(0xFF2E7D32),
                                shape: BoxShape.circle,
                              ),
                              constraints: const BoxConstraints(
                                minWidth: 16,
                                minHeight: 16,
                              ),
                              child: Text(
                                '$cartCount',
                                textAlign: TextAlign.center,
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
                    const SizedBox(height: 2),
                    Text(
                      label,
                      style: TextStyle(
                        fontSize: 10,
                        color: selected ? darkGreen : Colors.black45,
                      ),
                    ),
                    if (selected) ...[
                      const SizedBox(height: 2),
                      Container(
                        width: 4,
                        height: 4,
                        decoration: const BoxDecoration(
                          color: darkGreen,
                          shape: BoxShape.circle,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            );
          }),
        ),
      ),
    );
  }
}
