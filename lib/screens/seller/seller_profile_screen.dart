import 'package:flutter/material.dart';
import '../../config/feature_flags.dart';

import '../simple/simple_home_screen.dart';
import 'seller_agreement_screen.dart';
import 'seller_statements_screen.dart';
import 'package:provider/provider.dart';

import '../../models/follow.dart';
import '../../models/review.dart';
import '../../models/seller.dart' show paidPlanBadgeLabel, parseFollowersCount;
import '../../services/subscription_service.dart';
import '../../services/auth_provider.dart';
import '../../services/review_service.dart';
import '../../widgets/shop_profile_header.dart';
import '../auth/logout_confirmation_screen.dart';
import '../product/seller_shop_screen.dart';
import '../profile/settings_screen.dart';
import '../reviews/seller_reviews_screen.dart';
import '../social/follow_list_screen.dart';
import '../support/help_center_screen.dart';
import 'delivery_days_screen.dart';
import 'seller_edit_profile_screen.dart';
import '../../widgets/farm_info_lines.dart';
import 'seller_navigation.dart';
import 'seller_subscription_screen.dart';
import 'seller_tools_screen.dart';
import 'shop_banner_editor.dart';
import 'verification/seller_verification_card.dart';
import 'package:bagsak_ani/widgets/app_snackbar.dart';
import '../../theme/app_colors.dart';
import '../../widgets/motion.dart';

import 'package:bagsak_ani/theme/app_tokens.dart';
import 'package:bagsak_ani/localization/l10n.dart';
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

  /// The shop's rating from its stored buyer reviews. Null until it loads
  /// (or if it fails), and the rating line is then left out.
  SellerRatingSummary? _ratingSummary;

  /// True while a banner upload or removal is in flight.
  bool _bannerBusy = false;

  @override
  void initState() {
    super.initState();
    _subService.addListener(_onServiceChanged);
    _initProfileFromAuth();
    _loadShopRating();
    _refreshShop();
  }

  /// Re-reads this seller's profile from the server, so the banner, follower
  /// figures and store details are current rather than the copy saved at
  /// sign-in. A failure keeps what is already shown.
  Future<void> _refreshShop() async {
    try {
      await context.read<AuthProvider>().refreshSellerProfile();
      if (!mounted) return;
      setState(_initProfileFromAuth);
    } catch (_) {
      // Offline or server error: the saved copy stays on screen.
    }
  }

  /// The seller's own Followers / Following lists; the counts are re-read
  /// on the way back, since following or unfollowing there changes them.
  Future<void> _openFollowList(FollowListKind kind) async {
    final ownId = context.read<AuthProvider>().userId;
    if (ownId == null) return;
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => FollowListScreen(userId: ownId, kind: kind, ownerName: _profile.name),
      ),
    );
    if (mounted) await _refreshShop();
  }

  Future<void> _refreshAll() => Future.wait([_refreshShop(), _loadShopRating()]);

  /// The shop's real rating, from its stored buyer reviews.
  Future<void> _loadShopRating() async {
    try {
      final result = await reviewService.getMyShopReviews(limit: 1);
      if (!mounted) return;
      setState(() {
        _ratingSummary = result.summary;
        _profile.rating = result.summary.averageRating;
        _profile.reviewCount = result.summary.reviewCount;
        if (result.sellerId > 0) _shopSellerId = result.sellerId;
      });
    } catch (_) {
      // No rating line rather than a guessed score.
    }
  }

  /// Add / change / remove the store banner (Pro and Premium).
  Future<void> _editBanner() => showShopBannerOptions(
        context,
        onBusy: (busy) {
          if (mounted) setState(() => _bannerBusy = busy);
        },
      );

  /// This seller's shop id, from their own seller profile.
  int? get _ownSellerId {
    final raw = context.read<AuthProvider>().sellerProfile?['id'];
    final id = raw is int ? raw : int.tryParse(raw?.toString() ?? '');
    return id ?? _shopSellerId;
  }

  /// The shop page exactly as buyers get it, products and reviews included.
  void _viewAsBuyer() {
    final id = _ownSellerId;
    if (id == null || id <= 0) {
      ScaffoldMessenger.of(context).showAppSnackBar(
        SnackBar(
          content: Text(l10n.couldNotOpenYourShopPlease),
          backgroundColor: AppColors.error,
        ),
      );
      return;
    }
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => SellerShopScreen(
          sellerId: id,
          sellerName: _profile.name,
          sellerLocation: _profile.location,
          sellerImage: _profile.photoUrl,
        ),
      ),
    );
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
        FadeScalePageRoute(builder: (_) => const SimpleHomeScreen()),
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
      // The store photo lives on the seller profile, not on this local copy —
      // re-read it so an upload or removal made on the edit screen shows here
      // (and never the account's personal photo).
      result.photoUrl = context.read<AuthProvider>().shopImageUrl;
      setState(() => _profile = result);
      ScaffoldMessenger.of(
        context,
      ).showAppSnackBar(SnackBar(content: Text(l10n.profileUpdated)));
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
          content: Text(l10n.couldNotLoadYourReviewsPlease),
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
    final auth = context.watch<AuthProvider>();
    final store = auth.sellerProfile;
    final bannerUrl = auth.shopBannerUrl;
    final plan = _subService.effectivePlan;
    final paidPlanLabel = plan.isPaid ? paidPlanBadgeLabel(plan.id) : null;

    return Scaffold(
      backgroundColor: AppColors.primaryBackground,
      body: RefreshIndicator(
        color: AppColors.primaryGreen,
        edgeOffset: MediaQuery.paddingOf(context).top,
        onRefresh: _refreshAll,
        child: SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          child: Column(
            children: [
              ShopProfileHeader(
                // The owner always gets their stored banner back, even while
                // buyers cannot see it (see the notice below).
                bannerUrl: bannerUrl,
                bannerBusy: _bannerBusy,
                bannerAction: EditBannerButton(
                  hasBanner: bannerUrl.isNotEmpty,
                  onPressed: _bannerBusy ? null : _editBanner,
                ),
                avatarUrl: _profile.photoUrl,
                shopName: _profile.name,
                isVerified: _profile.isVerified,
                paidPlanLabel: paidPlanLabel,
                // Free or trial: the seller still sees which plan they are on.
                planNote: paidPlanLabel == null ? _subService.getSellerBadge() : null,
                rating: _ratingSummary,
                onRatingTap: _goToMyReviews,
                followingCount: parseFollowersCount(store?['following_count']),
                followersCount: parseFollowersCount(store?['followers_count']),
                onFollowingTap: () => _openFollowList(FollowListKind.following),
                onFollowersTap: () => _openFollowList(FollowListKind.followers),
                location: _profile.location,
                phone: _profile.phone,
                showMissingInfo: true,
                notice: bannerUrl.isNotEmpty && !canEditShopBanner
                    ? const _BannerHiddenNotice()
                    : null,
                onBack: () => Navigator.maybePop(context),
              ),
              Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 900),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.lg, AppSpace.lg, AppSpace.lg),
                    child: Column(
                      children: [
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
                          onViewAsBuyer: _viewAsBuyer,
                          onEditProfile: _goToEditProfile,
                          onSubscription: _goToSubscription,
                          onSellerTools: _goToSellerTools,
                          onStatements: () => Navigator.push(context,
                              MaterialPageRoute(builder: (_) => const SellerStatementsScreen())),
                          onAgreement: () => Navigator.push(context,
                              MaterialPageRoute(builder: (_) => const SellerAgreementScreen())),
                          onMyReviews: _goToMyReviews,
                          onHelp: _goToHelp,
                          onSettings: _goToSettings,
                          onLogout: _goToLogout,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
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
                  ? l10n.deliveryOn
                  : l10n.deliveryOff,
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
            content: Text(l10n.couldNotSavePleaseTryAgain),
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
                  l10n.iOfferDelivery,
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
                ? l10n.onBuyersCanChooseDelivery
                : l10n.offBuyersCanMeetUpOr,
            style: TextStyle(
              fontSize: AppTextSize.body,
              fontWeight: FontWeight.w600,
              color: enabled ? AppColors.primaryGreen : AppColors.secondaryText,
            ),
          ),
          // Delivery days: free on every plan, shown to buyers as one line.
          const Divider(height: AppSpace.xl),
          Text(
            l10n.deliveryDays,
            style: TextStyle(fontSize: AppTextSize.bodyLarge, fontWeight: FontWeight.w700, color: AppColors.primaryText),
          ),
          const SizedBox(height: AppSpace.xs),
          Builder(builder: (context) {
            final line = auth.sellerProfile?['delivery_schedule']?.toString().trim() ?? '';
            return line.isEmpty
                ? Text(l10n.deliveryDaysNotSet,
                    style: TextStyle(fontSize: AppTextSize.body, color: AppColors.secondaryText))
                : DeliveryScheduleLine(text: line);
          }),
          const SizedBox(height: AppSpace.sm),
          OutlinedButton.icon(
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const DeliveryDaysScreen()),
            ),
            icon: const Icon(Icons.calendar_month_outlined),
            label: Text(l10n.setDeliveryDays),
          ),
        ],
      ),
    );
  }
}

/// The seller has a banner saved but no Pro / Premium plan, so the backend
/// is not showing it to buyers. Said plainly so the seller is not misled.
class _BannerHiddenNotice extends StatelessWidget {
  const _BannerHiddenNotice();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(AppSpace.md),
      decoration: BoxDecoration(
        color: AppColors.warningSoft,
        borderRadius: BorderRadius.circular(AppRadius.md),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.visibility_off_outlined, size: 22, color: AppColors.warning),
          const SizedBox(width: AppSpace.sm),
          Expanded(
            child: Text(
              l10n.buyersCannotSeeYourBannerRight,
              style: TextStyle(
                fontSize: AppTextSize.body,
                color: AppColors.primaryText,
                height: 1.35,
              ),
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
      padding: const EdgeInsets.all(AppSpace.lg),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadius.xl),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(l10n.aboutMyShop, style: context.text.titleMedium),
          const SizedBox(height: AppSpace.sm),
          Text(
            isEmpty ? l10n.addAShortDescriptionOfYour : bio,
            style: TextStyle(
              fontSize: AppTextSize.bodyLarge,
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
  final VoidCallback onViewAsBuyer;
  final VoidCallback onEditProfile;
  final VoidCallback onSubscription;
  final VoidCallback onSellerTools;
  final VoidCallback onStatements;
  final VoidCallback onAgreement;
  final VoidCallback onMyReviews;
  final VoidCallback onHelp;
  final VoidCallback onSettings;
  final VoidCallback onLogout;

  const _ActionsCard({
    required this.onSwitchToBuyer,
    required this.onViewAsBuyer,
    required this.onEditProfile,
    required this.onSubscription,
    required this.onSellerTools,
    required this.onStatements,
    required this.onAgreement,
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
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.xl),
        side: BorderSide(color: AppColors.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          _ActionTile(
            icon: Icons.swap_horiz_rounded,
            label: l10n.switchToBuyerMode,
            labelColor: AppColors.primaryGreen,
            iconColor: AppColors.primaryGreen,
            onTap: onSwitchToBuyer,
          ),
          const Divider(height: 1, indent: 16, endIndent: 16),
          _ActionTile(
            icon: Icons.storefront_outlined,
            label: l10n.seeMyShopAsBuyersDo,
            onTap: onViewAsBuyer,
          ),
          const Divider(height: 1, indent: 16, endIndent: 16),
          _ActionTile(
            icon: Icons.edit_outlined,
            label: l10n.editShopProfile,
            onTap: onEditProfile,
          ),
          const Divider(height: 1, indent: 16, endIndent: 16),
          if (FeatureFlags.subscriptions) ...[
            _ActionTile(
              icon: Icons.card_membership_outlined,
              label: l10n.myPlan,
              onTap: onSubscription,
            ),
            const Divider(height: 1, indent: 16, endIndent: 16),
          ],
          _ActionTile(
            icon: Icons.bar_chart_rounded,
            label: l10n.sellerTools2,
            onTap: onSellerTools,
          ),
          _ActionTile(
            icon: Icons.receipt_long_outlined,
            label: l10n.statementOfAccount,
            onTap: onStatements,
          ),
          _ActionTile(
            icon: Icons.gavel_rounded,
            label: l10n.sellerAgreement,
            onTap: onAgreement,
          ),
          const Divider(height: 1, indent: 16, endIndent: 16),
          _ActionTile(
            icon: Icons.star_outline_rounded,
            label: l10n.myReviews,
            onTap: onMyReviews,
          ),
          const Divider(height: 1, indent: 16, endIndent: 16),
          _ActionTile(
            icon: Icons.help_outline,
            label: l10n.help,
            onTap: onHelp,
          ),
          const Divider(height: 1, indent: 16, endIndent: 16),
          _ActionTile(
            icon: Icons.settings_outlined,
            label: l10n.settings,
            onTap: onSettings,
          ),
          const Divider(height: 1, indent: 16, endIndent: 16),
          _ActionTile(
            icon: Icons.logout,
            label: l10n.logOut3,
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
