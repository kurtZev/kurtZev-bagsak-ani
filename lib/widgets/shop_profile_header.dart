import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/review.dart';
import '../models/seller.dart' show formatFollowerCount;
import '../theme/app_colors.dart';
import '../theme/app_tokens.dart';
import 'app_avatar.dart';
import 'skeleton/skeleton.dart';
import 'skeleton/skeleton_layouts.dart';

/// Text and icons drawn over the banner photo, on a dark scrim. The banner is
/// a photo in both themes, so this is the dark palette's text color either way.
Color get _onBanner => AppPalette.dark.primaryText;

/// The shop profile shared by the buyer's shop page and the seller's own
/// Shop Profile: banner, then a rounded card with the photo, name, badges,
/// rating, follow figures and contact lines.
///
/// Every value is passed in from backend data. Missing values are left out
/// (or, on the seller's own profile, shown as a muted "not set" line) and
/// unknown counts show an em dash — nothing here is ever filled in.
class ShopProfileHeader extends StatelessWidget {
  /// Loadable banner URL, or empty for the plain BagsakAni banner.
  final String bannerUrl;
  final String avatarUrl;
  final String shopName;
  final bool isVerified;

  /// "Premium Seller" / "Pro Seller" for an active paid plan only.
  final String? paidPlanLabel;

  /// The seller's own plan when it is not a paid one (e.g. "Free Trial").
  /// Only passed on the seller's own profile; buyers never see it.
  final String? planNote;

  /// Null while the rating is not known; the line is then left out.
  final SellerRatingSummary? rating;
  final VoidCallback? onRatingTap;

  final int? followingCount;
  final int? followersCount;

  final String location;
  final String phone;
  final VoidCallback? onPhoneTap;

  /// Shows "Shop location not set" / "Phone not set" instead of hiding the
  /// line — for the seller looking at their own profile.
  final bool showMissingInfo;

  /// Optional line under the contact details (open / closed now).
  final Widget? statusLine;

  /// Optional note at the bottom of the card.
  final Widget? notice;

  /// Shows a skeleton in the card until the shop has loaded.
  final bool loading;

  final VoidCallback? onBack;

  /// Seller-only control drawn on the banner (e.g. "Edit banner").
  final Widget? bannerAction;

  /// True while a banner upload or removal is in flight.
  final bool bannerBusy;

  const ShopProfileHeader({
    super.key,
    required this.bannerUrl,
    required this.avatarUrl,
    required this.shopName,
    this.isVerified = false,
    this.paidPlanLabel,
    this.planNote,
    this.rating,
    this.onRatingTap,
    this.followingCount,
    this.followersCount,
    this.location = '',
    this.phone = '',
    this.onPhoneTap,
    this.showMissingInfo = false,
    this.statusLine,
    this.notice,
    this.loading = false,
    this.onBack,
    this.bannerAction,
    this.bannerBusy = false,
  });

  /// How far the card rides up over the banner.
  static const double _overlap = 64;

  static double bannerHeightFor(double width) => (width * 0.6).clamp(190.0, 320.0);

  @override
  Widget build(BuildContext context) {
    final topInset = MediaQuery.paddingOf(context).top;

    return AnnotatedRegion<SystemUiOverlayStyle>(
      // The banner sits under the status bar, behind a dark scrim.
      value: SystemUiOverlayStyle.light,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final bannerHeight = bannerHeightFor(constraints.maxWidth) + topInset;

          return Stack(
            children: [
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                height: bannerHeight,
                child: ShopBanner(url: bannerUrl, busy: bannerBusy),
              ),
              Padding(
                padding: EdgeInsets.only(top: bannerHeight - _overlap),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 900),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: AppSpace.lg),
                      child: _card(context),
                    ),
                  ),
                ),
              ),
              Positioned(
                top: topInset + AppSpace.sm,
                left: AppSpace.sm,
                right: AppSpace.sm,
                child: Row(
                  children: [
                    if (onBack != null) _BannerBackButton(onPressed: onBack!),
                    const SizedBox(width: AppSpace.md),
                    // Top-right; shrinks (label ellipsised) rather than
                    // overflow at the largest text sizes on a narrow phone.
                    Expanded(
                      child: Align(
                        alignment: Alignment.centerRight,
                        child: bannerAction ?? const SizedBox.shrink(),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _card(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(AppSpace.lg),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadius.xl),
        border: Border.all(color: AppColors.border),
        boxShadow: [
          BoxShadow(
            color: AppColors.shadow.withValues(alpha: AppColors.isDark ? 0.35 : 0.08),
            blurRadius: 18,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: loading ? const SkeletonShopHeader() : _details(context),
    );
  }

  Widget _details(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final avatarRadius = (width * 0.12).clamp(38.0, 56.0);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            _RingedAvatar(
              imageUrl: avatarUrl,
              radius: avatarRadius,
              premium: paidPlanLabel != null,
            ),
            const SizedBox(width: AppSpace.lg),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    shopName,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: context.text.titleLarge!.copyWith(
                      fontSize: AppTextSize.headline,
                      height: 1.2,
                    ),
                  ),
                  if (isVerified) ...[
                    const SizedBox(height: AppSpace.sm),
                    ShopBadge(
                      icon: Icons.verified_rounded,
                      label: 'Verified',
                      color: AppColors.brightAccent,
                    ),
                  ],
                  if (paidPlanLabel != null) ...[
                    const SizedBox(height: AppSpace.sm),
                    ShopBadge(
                      icon: Icons.workspace_premium_rounded,
                      label: paidPlanLabel!,
                      color: AppColors.warning,
                    ),
                  ] else if (planNote != null && planNote!.isNotEmpty) ...[
                    const SizedBox(height: AppSpace.sm),
                    ShopBadge(
                      icon: Icons.card_membership_outlined,
                      label: planNote!,
                      color: AppColors.secondaryText,
                    ),
                  ],
                  if (rating != null) ...[
                    const SizedBox(height: AppSpace.sm),
                    _RatingLine(summary: rating!, onTap: onRatingTap),
                  ],
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSpace.lg),
        _FollowStats(following: followingCount, followers: followersCount),
        const SizedBox(height: AppSpace.md),
        Divider(height: 1, color: AppColors.border),
        if (location.isNotEmpty || showMissingInfo) ...[
          const SizedBox(height: AppSpace.md),
          _InfoLine(
            icon: Icons.location_on_outlined,
            text: location.isNotEmpty ? location : 'Shop location not set',
            muted: location.isEmpty,
          ),
        ],
        if (phone.isNotEmpty || showMissingInfo) ...[
          const SizedBox(height: AppSpace.sm),
          _InfoLine(
            icon: Icons.phone_outlined,
            text: phone.isNotEmpty ? phone : 'Phone not set',
            muted: phone.isEmpty,
            onTap: phone.isNotEmpty ? onPhoneTap : null,
            semanticsHint: 'Call this shop',
          ),
        ],
        if (statusLine != null) ...[
          const SizedBox(height: AppSpace.sm),
          statusLine!,
        ],
        if (notice != null) ...[
          const SizedBox(height: AppSpace.md),
          notice!,
        ],
      ],
    );
  }
}

/// The store banner photo, or the plain BagsakAni banner when there is none
/// or it cannot load. Always cropped to fill (never stretched).
class ShopBanner extends StatelessWidget {
  final String url;
  final bool busy;

  const ShopBanner({super.key, required this.url, this.busy = false});

  @override
  Widget build(BuildContext context) {
    const fallback = _FallbackBanner();

    return Stack(
      fit: StackFit.expand,
      children: [
        if (url.isEmpty)
          fallback
        else
          Image.network(
            url,
            key: ValueKey(url),
            fit: BoxFit.cover,
            alignment: Alignment.center,
            gaplessPlayback: true,
            frameBuilder: skeletonImageFrameBuilder,
            // Expired or unreachable URLs show the plain banner, never a
            // broken image or a stand-in photo.
            errorBuilder: (_, _, _) => fallback,
          ),
        // Keeps the status bar, back button and banner controls readable
        // over any photo.
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.center,
              colors: [
                AppColors.shadow.withValues(alpha: 0.45),
                AppColors.shadow.withValues(alpha: 0),
              ],
            ),
          ),
        ),
        if (busy)
          ColoredBox(
            color: AppColors.shadow.withValues(alpha: 0.45),
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: 32,
                    height: 32,
                    child: CircularProgressIndicator(strokeWidth: 3, color: _onBanner),
                  ),
                  const SizedBox(height: AppSpace.sm),
                  Text(
                    'Saving banner…',
                    style: TextStyle(
                      color: _onBanner,
                      fontSize: AppTextSize.body,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

/// A brand-green field with a faint leaf mark — clearly a default, not a
/// photo of anyone's farm.
class _FallbackBanner extends StatelessWidget {
  const _FallbackBanner();

  @override
  Widget build(BuildContext context) {
    final green = AppColors.primaryGreen;
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = constraints.maxHeight;
        return DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                green,
                Color.alphaBlend(green.withValues(alpha: 0.6), AppColors.primaryBackground),
              ],
            ),
          ),
          child: ClipRect(
            child: Stack(
              children: [
                Positioned(
                  right: -size * 0.12,
                  bottom: -size * 0.3,
                  child: Icon(
                    Icons.eco_rounded,
                    size: size * 1.1,
                    color: _onBanner.withValues(alpha: 0.10),
                  ),
                ),
                Positioned(
                  left: size * 0.12,
                  top: size * 0.32,
                  child: Icon(
                    Icons.grass_rounded,
                    size: size * 0.35,
                    color: _onBanner.withValues(alpha: 0.08),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// A round control drawn on the banner photo.
class _BannerBackButton extends StatelessWidget {
  final VoidCallback onPressed;

  const _BannerBackButton({required this.onPressed});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.shadow.withValues(alpha: 0.45),
      shape: const CircleBorder(),
      clipBehavior: Clip.antiAlias,
      child: IconButton(
        tooltip: 'Back',
        iconSize: 26,
        constraints: const BoxConstraints.tightFor(width: 48, height: 48),
        icon: Icon(Icons.arrow_back_rounded, color: _onBanner),
        onPressed: onPressed,
      ),
    );
  }
}

/// A pill-shaped button drawn on the banner photo, e.g. "Edit banner".
class BannerActionButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback? onPressed;

  const BannerActionButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.shadow.withValues(alpha: 0.55),
      shape: const StadiumBorder(),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onPressed,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpace.lg),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 20, color: _onBanner),
                const SizedBox(width: AppSpace.sm),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: _onBanner,
                      fontSize: AppTextSize.body,
                      fontWeight: FontWeight.w700,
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
}

/// Icon + label badge, e.g. "Verified" in green or "Premium Seller" in gold.
class ShopBadge extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;

  const ShopBadge({super.key, required this.icon, required this.label, required this.color});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 22, color: color),
        const SizedBox(width: AppSpace.sm),
        Flexible(
          child: Text(
            label,
            style: TextStyle(
              fontSize: AppTextSize.bodyLarge,
              fontWeight: FontWeight.w700,
              color: color,
            ),
          ),
        ),
      ],
    );
  }
}

class _RingedAvatar extends StatelessWidget {
  final String imageUrl;
  final double radius;
  final bool premium;

  const _RingedAvatar({required this.imageUrl, required this.radius, required this.premium});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: AppColors.primaryGreen, width: 3),
      ),
      child: Container(
        padding: const EdgeInsets.all(2),
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: AppColors.surface,
          // A gold inner ring marks an active paid plan, never anything else.
          border: premium ? Border.all(color: AppColors.warning, width: 2) : null,
        ),
        child: UserAvatar(imageUrl: imageUrl, radius: radius),
      ),
    );
  }
}

class _RatingLine extends StatelessWidget {
  final SellerRatingSummary summary;
  final VoidCallback? onTap;

  const _RatingLine({required this.summary, this.onTap});

  @override
  Widget build(BuildContext context) {
    final text = summary.hasReviews
        ? '${summary.averageLabel} (${summary.reviewCount} ${summary.reviewCount == 1 ? 'review' : 'reviews'})'
        : 'No reviews yet';

    final line = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (summary.hasReviews) ...[
          Icon(Icons.star_rounded, size: 22, color: AppColors.warning),
          const SizedBox(width: AppSpace.xs),
        ],
        Flexible(
          child: Text(
            text,
            style: TextStyle(
              fontSize: AppTextSize.bodyLarge,
              fontWeight: summary.hasReviews ? FontWeight.w700 : FontWeight.w500,
              color: summary.hasReviews ? AppColors.primaryText : AppColors.secondaryText,
            ),
          ),
        ),
      ],
    );

    if (onTap == null) return line;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppRadius.sm),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 40),
        child: Align(alignment: Alignment.centerLeft, widthFactor: 1, child: line),
      ),
    );
  }
}

class _FollowStats extends StatelessWidget {
  final int? following;
  final int? followers;

  const _FollowStats({required this.following, required this.followers});

  @override
  Widget build(BuildContext context) {
    return IntrinsicHeight(
      child: Row(
        children: [
          Expanded(child: _Stat(value: following, label: 'Following')),
          VerticalDivider(width: 1, thickness: 1, color: AppColors.border),
          Expanded(
            child: _Stat(
              value: followers,
              label: followers == 1 ? 'Follower' : 'Followers',
            ),
          ),
        ],
      ),
    );
  }
}

class _Stat extends StatelessWidget {
  final int? value;
  final String label;

  const _Stat({required this.value, required this.label});

  @override
  Widget build(BuildContext context) {
    // Unknown (still loading, or the request failed) is an em dash — never 0.
    final number = value == null ? '—' : formatFollowerCount(value!);
    return Semantics(
      label: '$number $label',
      excludeSemantics: true,
      child: Column(
        children: [
          Text(
            number,
            style: TextStyle(
              fontSize: AppTextSize.headline,
              fontWeight: FontWeight.w800,
              color: AppColors.primaryText,
            ),
          ),
          const SizedBox(height: AppSpace.xxs),
          Text(
            label,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: AppTextSize.body, color: AppColors.secondaryText),
          ),
        ],
      ),
    );
  }
}

class _InfoLine extends StatelessWidget {
  final IconData icon;
  final String text;
  final bool muted;
  final VoidCallback? onTap;
  final String? semanticsHint;

  const _InfoLine({
    required this.icon,
    required this.text,
    this.muted = false,
    this.onTap,
    this.semanticsHint,
  });

  @override
  Widget build(BuildContext context) {
    final row = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 24, color: AppColors.primaryGreen),
        const SizedBox(width: AppSpace.md),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Text(
              text,
              style: TextStyle(
                fontSize: AppTextSize.bodyLarge,
                color: muted ? AppColors.secondaryText : AppColors.primaryText,
              ),
            ),
          ),
        ),
        if (onTap != null) Icon(Icons.chevron_right, color: AppColors.primaryGreen),
      ],
    );

    if (onTap == null) return row;
    return Semantics(
      button: true,
      hint: semanticsHint,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadius.sm),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44),
          child: Center(child: row),
        ),
      ),
    );
  }
}
