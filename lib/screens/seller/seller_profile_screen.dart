import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../widgets/app_avatar.dart';

import '../../services/subscription_service.dart';
import '../../services/auth_provider.dart';
import '../../services/review_service.dart';
import '../home/home_screen.dart';
import '../auth/logout_confirmation_screen.dart';
import 'seller_edit_profile_screen.dart';
import 'seller_navigation.dart';
import 'seller_subscription_screen.dart';
import 'seller_tools_screen.dart';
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

  // Every field starts empty/zero and is filled only from this seller's real
  // account, store and reviews — never from sample values.
  SellerProfile _profile = SellerProfile(
    name: '',
    isVerified: false,
    rating: 0,
    reviewCount: 0,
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

  @override
  void initState() {
    super.initState();
    _subService.addListener(_onServiceChanged);
    _initProfileFromAuth();
    _loadShopRating();
  }

  /// The shop's real rating, from its stored buyer reviews.
  Future<void> _loadShopRating() async {
    try {
      final result = await reviewService.getMyShopReviews(limit: 1);
      if (!mounted) return;
      setState(() {
        _profile.rating = result.summary.averageRating;
        _profile.reviewCount = result.summary.reviewCount;
      });
    } catch (_) {
      // Leaves "No reviews yet" rather than a guessed score.
    }
  }

  void _initProfileFromAuth() {
    final auth = context.read<AuthProvider>();
    if (auth.currentUser != null) {
      final name = auth.shopName.isNotEmpty
          ? auth.shopName
          : (auth.ownerName.isNotEmpty ? auth.ownerName : _profile.name);
      _profile.name = name;
      // "Verified" is the admin-approved seller application, as on the
      // buyer-facing shop and product pages.
      _profile.isVerified = auth.isSellerApproved;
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


  void _goToSubscription() {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const SellerSubscriptionScreen()),
    );
  }

  /// Sales and shop insights; moved here from the dashboard's plan card.
  void _goToSellerTools() {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const SellerToolsScreen()),
    );
  }

  /// Seller Mode navigation — never the buyer's Home/Categories/Cart bar.
  void _onNavTap(SellerNavTab tab) =>
      openSellerTab(context, tab, from: SellerNavTab.profile);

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
                        tooltip: 'Back',
                        icon: const Icon(
                          Icons.arrow_back_rounded,
                          color: darkGreen,
                          size: 26,
                        ),
                        onPressed: () => Navigator.maybePop(context),
                      ),
                      const Expanded(
                        child: Text(
                          'Shop Profile',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 20,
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
                        // Products and Orders are in the bottom bar, so they
                        // are not repeated in this list.
                        _ActionsCard(
                          onSwitchToBuyer: _switchToBuyer,
                          onEditProfile: _goToEditProfile,
                          onSubscription: _goToSubscription,
                          onSellerTools: _goToSellerTools,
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
      bottomNavigationBar: SellerBottomNav(
        current: SellerNavTab.profile,
        onSelect: _onNavTap,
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
                  ? 'Delivery on'
                  : 'Delivery off',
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
              'Could not save. Please try again.',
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
                  size: 22,
                ),
              ),
              const SizedBox(width: 10),
              const Expanded(
                child: Text(
                  'I offer delivery',
                  style: TextStyle(
                    fontSize: 17,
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
          const SizedBox(height: 6),
          Text(
            enabled
                ? 'On: buyers can choose Delivery.'
                : 'Off: buyers can meet up or pick up only.',
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              color: enabled ? darkGreen : const Color(0xFF5C665F),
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
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 20,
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
                      Icon(Icons.verified, size: 16, color: Color(0xFF2E7D32)),
                      SizedBox(width: 3),
                      Flexible(
                        child: Text(
                          'Verified',
                          style: TextStyle(
                            fontSize: 14,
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
                fontSize: 14,
                fontWeight: FontWeight.bold,
                color: Color(0xFF1D5128),
              ),
            ),
          ),
          const SizedBox(height: 6),
          if (profile.reviewCount > 0)
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.star, size: 20, color: Colors.amber),
                const SizedBox(width: 4),
                Flexible(
                  child: Text(
                    profile.rating.toStringAsFixed(1),
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                  ),
                ),
                const SizedBox(width: 4),
                Flexible(
                  child: Text(
                    '(${profile.reviewCount} ${profile.reviewCount == 1 ? 'review' : 'reviews'})',
                    style: const TextStyle(color: Color(0xFF5C665F), fontSize: 14),
                  ),
                ),
              ],
            )
          else
            const Text(
              'No reviews yet',
              style: TextStyle(color: Color(0xFF5C665F), fontSize: 14),
            ),
          const Divider(height: 24),
          _infoLine(
            Icons.place_outlined,
            profile.location.isNotEmpty ? profile.location : 'Shop location not set',
            muted: profile.location.isEmpty,
          ),
          const SizedBox(height: 8),
          _infoLine(
            Icons.phone_outlined,
            profile.phone.isNotEmpty ? profile.phone : 'Phone not set',
            muted: profile.phone.isEmpty,
          ),
        ],
      ),
    );
  }
}

Widget _infoLine(IconData icon, String text, {bool muted = false}) {
  return Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Icon(icon, size: 22, color: const Color(0xFF1B4332)),
      const SizedBox(width: 8),
      Expanded(
        child: Text(
          text,
          style: TextStyle(
            fontSize: 15,
            color: muted ? const Color(0xFF5C665F) : const Color(0xFF26352B),
          ),
        ),
      ),
    ],
  );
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
            'About my shop',
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.bold,
              color: Color(0xFF1B4332),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            isEmpty ? 'Add a short description of your shop.' : bio,
            style: TextStyle(
              fontSize: 15,
              color: isEmpty ? const Color(0xFF5C665F) : Colors.black87,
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
  final VoidCallback onSubscription;
  final VoidCallback onSellerTools;
  final VoidCallback onLogout;

  const _ActionsCard({
    required this.onSwitchToBuyer,
    required this.onEditProfile,
    required this.onSubscription,
    required this.onSellerTools,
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
            label: 'Edit shop profile',
            onTap: onEditProfile,
          ),
          const Divider(height: 1, indent: 16, endIndent: 16),
          _ActionTile(
            icon: Icons.card_membership_outlined,
            label: 'My Plan',
            onTap: onSubscription,
          ),
          const Divider(height: 1, indent: 16, endIndent: 16),
          _ActionTile(
            icon: Icons.bar_chart_rounded,
            label: 'Seller tools',
            onTap: onSellerTools,
          ),
          const Divider(height: 1, indent: 16, endIndent: 16),
          _ActionTile(
            icon: Icons.logout,
            label: 'Log out',
            labelColor: const Color(0xFFC62828),
            iconColor: const Color(0xFFC62828),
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
      minTileHeight: 60,
      leading: Icon(icon, size: 26, color: iconColor ?? const Color(0xFF1B4332)),
      title: Text(
        label,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 16,
          color: labelColor ?? Colors.black87,
          fontWeight: FontWeight.w600,
        ),
      ),
      trailing: Icon(Icons.chevron_right, color: labelColor ?? const Color(0xFF1B4332)),
      onTap: onTap,
    );
  }
}
