import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../widgets/app_avatar.dart';

import '../../services/subscription_service.dart';
import '../../services/auth_provider.dart';
import '../home/home_screen.dart';
import '../auth/logout_confirmation_screen.dart';
import 'seller_edit_profile_screen.dart';
import 'seller_orders_screen.dart';
import 'seller_product_screen.dart';
import 'seller_subscription_screen.dart';
import 'package:bagsak_ani/widgets/app_snackbar.dart';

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
    // Real values are filled from the seller's saved store below; these stay
    // empty so no placeholder can ever be saved as store data.
    location: '',
    phone: '',
    email: '',
    // The bio starts empty and only ever holds what this seller wrote: it is
    // filled from their saved profile below, never from a default.
    about: '',
    // Starts empty and only ever holds this seller's own uploaded photo,
    // filled from their account below. Never a stock or sample image.
    photoUrl: '',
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
      // Store fields come only from the store (seller profile), assigned
      // unconditionally: an empty store phone or address stays empty rather
      // than showing a placeholder or the buyer's personal details, which a
      // later save would otherwise write into the public store.
      _profile.phone = auth.sellerPhone;
      _profile.location = auth.sellerAddress;
      _profile.about = auth.sellerDescription.trim();
      // The store photo, never the account's personal (buyer) photo.
      _profile.photoUrl = auth.shopImageUrl;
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
      if (!mounted) return;
      // The photo lives on the account, not on this local copy — re-read it so
      // an upload or removal made on the edit screen is reflected here.
      result.photoUrl = context.read<AuthProvider>().profileImageUrl;
      setState(() => _profile = result);
      ScaffoldMessenger.of(
        context,
      ).showAppSnackBar(const SnackBar(content: Text('Profile updated')));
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
        ).showAppSnackBar(const SnackBar(content: Text('Navigate to Categories')));
        break;
      case 2:
        ScaffoldMessenger.of(
          context,
        ).showAppSnackBar(const SnackBar(content: Text('Navigate to Cart')));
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
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 800),
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 8, 16, 8),
                  child: Row(
                    children: [
                      IconButton(
                        icon: const Icon(
                          Icons.arrow_back,
                          color: Colors.black87,
                        ),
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
                        const DeliveryCapabilityCard(),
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

/// ---------------------------------------------------------------------------
/// DELIVERY CAPABILITY
/// ---------------------------------------------------------------------------
///
/// Sellers opt in to delivery only when they can actually provide or arrange
/// it. The flag is persisted on the seller profile (PATCH /api/sellers/me/) and
/// gates the Delivery option buyers see at checkout.
class DeliveryCapabilityCard extends StatefulWidget {
  const DeliveryCapabilityCard({super.key});

  @override
  State<DeliveryCapabilityCard> createState() => _DeliveryCapabilityCardState();
}

class _DeliveryCapabilityCardState extends State<DeliveryCapabilityCard> {
  static const Color darkGreen = Color(0xFF1B4332);
  bool _isSaving = false;

  Future<void> _toggle(AuthProvider auth, bool enabled) async {
    if (_isSaving) return;
    setState(() => _isSaving = true);

    try {
      await auth.updateSellerProfile({'delivery_enabled': enabled});
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideAppSnackBar()
        ..showAppSnackBar(
          SnackBar(
            behavior: SnackBarBehavior.floating,
            content: Text(
              enabled
                  ? 'Delivery enabled. Buyers can now choose Delivery at checkout.'
                  : 'Delivery disabled. Buyers can only meet up or pick up.',
            ),
          ),
        );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideAppSnackBar()
        ..showAppSnackBar(
          const SnackBar(
            behavior: SnackBarBehavior.floating,
            content: Text(
              'Could not update your delivery setting. Please try again.',
            ),
          ),
        );
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthProvider>();
    final enabled = auth.sellerProfile?['delivery_enabled'] as bool? ?? false;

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
          Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: const BoxDecoration(
                  color: Color(0xFFEAF4EB),
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.local_shipping_outlined,
                  color: darkGreen,
                  size: 19,
                ),
              ),
              const SizedBox(width: 10),
              const Expanded(
                child: Text(
                  'Delivery Capability',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.bold,
                    color: darkGreen,
                  ),
                ),
              ),
              if (_isSaving)
                const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: darkGreen,
                  ),
                )
              else
                Switch(
                  value: enabled,
                  activeThumbColor: Colors.white,
                  activeTrackColor: darkGreen,
                  onChanged: (value) => _toggle(auth, value),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            enabled
                ? 'ON — I can provide delivery for my products.'
                : 'OFF — I do not provide delivery.',
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              color: enabled ? darkGreen : const Color(0xFF6B756E),
            ),
          ),
          const SizedBox(height: 4),
          const Text(
            'Enable this option only if you are capable of providing delivery for '
            'your products. When it is off, buyers can still meet up with you or '
            'pick up their order at your store.',
            style: TextStyle(
              fontSize: 11.5,
              color: Color(0xFF6B756E),
              height: 1.4,
            ),
          ),
        ],
      ),
    );
  }
}

class _ProfileCard extends StatelessWidget {
  final SellerProfile profile;
  final String badge;

  const _ProfileCard({required this.profile, required this.badge});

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
            child: UserAvatar(
              imageUrl: profile.photoUrl,
              radius: 36,
            ),
          ),
          const SizedBox(height: 10),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Text(
                  profile.name,
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.bold,
                  ),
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
                      Flexible(
                        child: Text(
                          'VERIFIED',
                          style: TextStyle(
                            fontSize: 10,
                            color: Color(0xFF2E7D32),
                            fontWeight: FontWeight.bold,
                          ),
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
              Flexible(
                child: Text(
                  '${profile.rating}',
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
              const SizedBox(width: 4),
              Flexible(
                child: Text(
                  '(${profile.reviewCount} reviews)',
                  style: const TextStyle(color: Colors.black54, fontSize: 12),
                ),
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
                Flexible(child: Text(profile.location)),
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
                Flexible(child: Text(profile.phone)),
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
    // This is the seller looking at their own profile, so an empty bio gets a
    // prompt to write one. It is UI guidance only — it is never saved, and
    // buyers browsing the shop never see it.
    final bio = about.trim();
    final isEmpty = bio.isEmpty;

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
            isEmpty ? 'Add a short description of your shop.' : bio,
            style: TextStyle(
              color: isEmpty ? Colors.black45 : Colors.black87,
              fontStyle: isEmpty ? FontStyle.italic : FontStyle.normal,
              height: 1.4,
            ),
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
    // Material rather than a DecoratedBox so each tile's ink splash stays
    // visible on top of the card background.
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(14),
      clipBehavior: Clip.antiAlias,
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
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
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

            // Expanded so the five destinations always share the bar evenly,
            // whatever the screen width or label length.
            return Expanded(
              child: InkWell(
                onTap: () => onTap(index),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    vertical: 6,
                    horizontal: 4,
                  ),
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
                      Flexible(
                        child: Text(
                          label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 10,
                            color: selected ? darkGreen : Colors.black45,
                          ),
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
              ),
            );
          }),
        ),
      ),
    );
  }
}
