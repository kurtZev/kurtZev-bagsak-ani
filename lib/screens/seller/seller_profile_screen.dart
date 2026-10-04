import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../widgets/app_avatar.dart';

import '../../services/subscription_service.dart';
import '../../services/auth_provider.dart';
import '../../services/review_service.dart';
import '../home/home_screen.dart';
import '../auth/logout_confirmation_screen.dart';
import '../profile/settings_screen.dart';
import '../reviews/seller_reviews_screen.dart';
import '../support/help_center_screen.dart';
import 'seller_edit_profile_screen.dart';
import 'seller_navigation.dart';
import 'seller_subscription_screen.dart';
import 'seller_tools_screen.dart';
import 'verification/seller_verification_card.dart';
import 'package:bagsak_ani/widgets/app_snackbar.dart';
import '../../theme/app_colors.dart';
import '../../widgets/motion.dart';

import 'package:bagsak_ani/theme/app_tokens.dart';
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

  /// This shop's seller id, from GET /api/reviews/my-shop/; opens its reviews.
  int? _shopSellerId;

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
        if (result.sellerId > 0) _shopSellerId = result.sellerId;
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
        FadeScalePageRoute(builder: (_) => const HomeScreen()),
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

  /// Reviews buyers left for this shop — the same list the dashboard's
  /// "See all" opens.
  Future<void> _goToMyReviews() async {
    var sellerId = _shopSellerId;
    if (sellerId == null) {
      try {
        final result = await reviewService.getMyShopReviews(limit: 1);
        if (result.sellerId > 0) sellerId = _shopSellerId = result.sellerId;
      } catch (_) {
        // Falls through to the message below.
      }
    }
    if (!mounted) return;
    if (sellerId == null) {
      ScaffoldMessenger.of(context).showAppSnackBar(
        SnackBar(
          content: Text('Could not load your reviews. Please try again.'),
          backgroundColor: AppColors.error,
        ),
      );
      return;
    }
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => SellerReviewsScreen(
          sellerId: sellerId!,
          shopName: context.read<AuthProvider>().shopName,
        ),
      ),
    );
  }

  void _goToHelp() {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const HelpCenterScreen()),
    );
  }

  void _goToSettings() {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const SettingsScreen()),
    );
  }

  /// Seller Mode navigation — never the buyer's Home/Categories/Cart bar.
  void _onNavTap(SellerNavTab tab) =>
      openSellerTab(context, tab, from: SellerNavTab.profile);

  @override
  Widget build(BuildContext context) {

    return Scaffold(
      backgroundColor: AppColors.primaryBackground,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 800),
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(AppSpace.sm, AppSpace.sm, AppSpace.lg, AppSpace.sm),
                  child: Row(
                    children: [
                      IconButton(
                        tooltip: 'Back',
                        icon: Icon(
                          Icons.arrow_back_rounded,
                          color: AppColors.primaryGreen,
                          size: 26,
                        ),
                        onPressed: () => Navigator.maybePop(context),
                      ),
                      Expanded(
                        child: Text(
                          'Shop Profile',
                          textAlign: TextAlign.center,
                          style: context.text.titleLarge!.copyWith(color: AppColors.primaryGreen),
                        ),
                      ),
                      const SizedBox(width: 48),
                    ],
                  ),
                ),
                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.symmetric(horizontal: AppSpace.lg),
                    child: Column(
                      children: [
                        _ProfileCard(
                          profile: _profile,
                          badge: _subService.getSellerBadge(),
                        ),
                        const SizedBox(height: AppSpace.md),
                        _AboutCard(about: _profile.about),
                        const SizedBox(height: AppSpace.md),
                        const DeliveryCapabilityCard(),
                        const SizedBox(height: AppSpace.md),
                        const SellerVerificationCard(),
                        const SizedBox(height: AppSpace.md),
                        // Products and Orders are in the bottom bar, so they
                        // are not repeated in this list.
                        _ActionsCard(
                          onSwitchToBuyer: _switchToBuyer,
                          onEditProfile: _goToEditProfile,
                          onSubscription: _goToSubscription,
                          onSellerTools: _goToSellerTools,
                          onMyReviews: _goToMyReviews,
                          onHelp: _goToHelp,
                          onSettings: _goToSettings,
                          onLogout: _goToLogout,
                        ),
                        const SizedBox(height: AppSpace.lg),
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
          SnackBar(
            behavior: SnackBarBehavior.floating,
            content: const Text('Could not save. Please try again.'),
            backgroundColor: AppColors.error,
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
      padding: const EdgeInsets.all(AppSpace.lg),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadius.lg),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: AppColors.elevatedSurface,
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  Icons.local_shipping_outlined,
                  color: AppColors.primaryGreen,
                  size: 22,
                ),
              ),
              const SizedBox(width: AppSpace.md),
              Expanded(
                child: Text(
                  'I offer delivery',
                  style: TextStyle(
                    fontSize: AppTextSize.bodyLarge,
                    fontWeight: FontWeight.bold,
                    color: AppColors.primaryGreen,
                  ),
                ),
              ),
              if (_isSaving)
                SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: AppColors.primaryGreen,
                  ),
                )
              else
                Switch(
                  value: enabled,
                  activeThumbColor: AppColors.surface,
                  activeTrackColor: AppColors.primaryGreen,
                  onChanged: (value) => _toggle(auth, value),
                ),
            ],
          ),
          const SizedBox(height: AppSpace.sm),
          Text(
            enabled
                ? 'On: buyers can choose Delivery.'
                : 'Off: buyers can meet up or pick up only.',
            style: TextStyle(
              fontSize: AppTextSize.body,
              fontWeight: FontWeight.w600,
              color: enabled ? AppColors.primaryGreen : AppColors.secondaryText,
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
      padding: const EdgeInsets.symmetric(vertical: AppSpace.xl, horizontal: AppSpace.lg),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadius.lg),
      ),
      child: Column(
        children: [
          Container(
            padding: const EdgeInsets.all(AppSpace.xs),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: AppColors.brightAccent, width: 2),
            ),
            child: UserAvatar(
              imageUrl: profile.photoUrl,
              radius: 36,
            ),
          ),
          const SizedBox(height: AppSpace.md),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Text(
                  profile.name,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: AppTextSize.title,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              if (profile.isVerified) ...[
                const SizedBox(width: AppSpace.sm),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpace.sm,
                    vertical: AppSpace.xs,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.elevatedSurface,
                    borderRadius: BorderRadius.circular(AppRadius.xl),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.verified, size: 16, color: AppColors.primaryGreen),
                      SizedBox(width: AppSpace.xs),
                      Flexible(
                        child: Text(
                          'Verified',
                          style: TextStyle(
                            fontSize: AppTextSize.body,
                            color: AppColors.primaryGreen,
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
          const SizedBox(height: AppSpace.sm),
          // Seller Plan Badge
          Container(
            padding: const EdgeInsets.symmetric(horizontal: AppSpace.md, vertical: AppSpace.xs),
            decoration: BoxDecoration(
              color: AppColors.elevatedSurface,
              borderRadius: BorderRadius.circular(AppRadius.xl),
              border: Border.all(color: AppColors.border),
            ),
            child: Text(
              badge,
              style: TextStyle(
                fontSize: AppTextSize.body,
                fontWeight: FontWeight.bold,
                color: AppColors.primaryGreen,
              ),
            ),
          ),
          const SizedBox(height: AppSpace.sm),
          if (profile.reviewCount > 0)
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.star, size: 20, color: AppColors.warning),
                const SizedBox(width: AppSpace.xs),
                Flexible(
                  child: Text(
                    profile.rating.toStringAsFixed(1),
                    style: const TextStyle(fontSize: AppTextSize.bodyLarge, fontWeight: FontWeight.w700),
                  ),
                ),
                const SizedBox(width: AppSpace.xs),
                Flexible(
                  child: Text(
                    '(${profile.reviewCount} ${profile.reviewCount == 1 ? 'review' : 'reviews'})',
                    style: TextStyle(color: AppColors.secondaryText, fontSize: AppTextSize.body),
                  ),
                ),
              ],
            )
          else
            Text(
              'No reviews yet',
              style: TextStyle(color: AppColors.secondaryText, fontSize: AppTextSize.body),
            ),
          const Divider(height: 24),
          _infoLine(
            Icons.place_outlined,
            profile.location.isNotEmpty ? profile.location : 'Shop location not set',
            muted: profile.location.isEmpty,
          ),
          const SizedBox(height: AppSpace.sm),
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
      Icon(icon, size: 22, color: AppColors.primaryGreen),
      const SizedBox(width: AppSpace.sm),
      Expanded(
        child: Text(
          text,
          style: TextStyle(
            fontSize: AppTextSize.body,
            color: muted ? AppColors.secondaryText : AppColors.primaryText,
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
      padding: const EdgeInsets.all(AppSpace.lg),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadius.lg),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'About my shop',
            style: TextStyle(
              fontSize: AppTextSize.bodyLarge,
              fontWeight: FontWeight.bold,
              color: AppColors.primaryGreen,
            ),
          ),
          const SizedBox(height: AppSpace.sm),
          Text(
            isEmpty ? 'Add a short description of your shop.' : bio,
            style: TextStyle(
              fontSize: AppTextSize.body,
              color: isEmpty ? AppColors.secondaryText : AppColors.primaryText,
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
  final VoidCallback onMyReviews;
  final VoidCallback onHelp;
  final VoidCallback onSettings;
  final VoidCallback onLogout;

  const _ActionsCard({
    required this.onSwitchToBuyer,
    required this.onEditProfile,
    required this.onSubscription,
    required this.onSellerTools,
    required this.onMyReviews,
    required this.onHelp,
    required this.onSettings,
    required this.onLogout,
  });

  @override
  Widget build(BuildContext context) {
    // Material rather than a DecoratedBox so each tile's ink splash stays
    // visible on top of the card background.
    return Material(
      color: AppColors.surface,
      borderRadius: BorderRadius.circular(AppRadius.lg),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          _ActionTile(
            icon: Icons.swap_horiz_rounded,
            label: 'Switch to Buyer Mode',
            labelColor: AppColors.primaryGreen,
            iconColor: AppColors.primaryGreen,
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
            icon: Icons.star_outline_rounded,
            label: 'My Reviews',
            onTap: onMyReviews,
          ),
          const Divider(height: 1, indent: 16, endIndent: 16),
          _ActionTile(
            icon: Icons.help_outline,
            label: 'Help',
            onTap: onHelp,
          ),
          const Divider(height: 1, indent: 16, endIndent: 16),
          _ActionTile(
            icon: Icons.settings_outlined,
            label: 'Settings',
            onTap: onSettings,
          ),
          const Divider(height: 1, indent: 16, endIndent: 16),
          _ActionTile(
            icon: Icons.logout,
            label: 'Log out',
            labelColor: AppColors.error,
            iconColor: AppColors.error,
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
      leading: Icon(icon, size: 26, color: iconColor ?? AppColors.primaryGreen),
      title: Text(
        label,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: AppTextSize.bodyLarge,
          color: labelColor ?? AppColors.primaryText,
          fontWeight: FontWeight.w600,
        ),
      ),
      trailing: Icon(Icons.chevron_right, color: labelColor ?? AppColors.primaryGreen),
      onTap: onTap,
    );
  }
}
