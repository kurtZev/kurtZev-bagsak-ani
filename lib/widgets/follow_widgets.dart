import 'package:flutter/material.dart';

import '../models/seller.dart' show formatFollowerCount;
import '../services/api_service.dart';
import '../theme/app_colors.dart';
import '../theme/app_tokens.dart';
import '../utils/error_text.dart';
import 'confirm_dialog.dart';
import 'package:bagsak_ani/localization/l10n.dart';

/// "Following | Followers" figures, as the backend counted them. Each side
/// opens its list when a tap handler is given.
class FollowStats extends StatelessWidget {
  final int? following;
  final int? followers;
  final VoidCallback? onFollowingTap;
  final VoidCallback? onFollowersTap;

  const FollowStats({
    super.key,
    required this.following,
    required this.followers,
    this.onFollowingTap,
    this.onFollowersTap,
  });

  @override
  Widget build(BuildContext context) {
    return IntrinsicHeight(
      child: Row(
        children: [
          Expanded(
            child: _Stat(value: following, label: l10n.following, onTap: onFollowingTap),
          ),
          VerticalDivider(width: 1, thickness: 1, color: AppColors.border),
          Expanded(
            child: _Stat(
              value: followers,
              label: followers == 1 ? l10n.follower : l10n.followers,
              onTap: onFollowersTap,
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
  final VoidCallback? onTap;

  const _Stat({required this.value, required this.label, this.onTap});

  @override
  Widget build(BuildContext context) {
    // Unknown (still loading, or the request failed) is an em dash — never 0.
    final number = value == null ? '—' : formatFollowerCount(value!);
    final content = Column(
      mainAxisAlignment: MainAxisAlignment.center,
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
          style: TextStyle(
            fontSize: AppTextSize.body,
            color: onTap != null ? AppColors.primaryGreen : AppColors.secondaryText,
            fontWeight: onTap != null ? FontWeight.w600 : FontWeight.w400,
          ),
        ),
      ],
    );

    return Semantics(
      label: '$number $label',
      button: onTap != null,
      hint: onTap != null ? l10n.showLabel(label) : null,
      excludeSemantics: true,
      child: onTap == null
          ? content
          : InkWell(
              onTap: onTap,
              borderRadius: BorderRadius.circular(AppRadius.sm),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 56),
                child: content,
              ),
            ),
    );
  }
}

/// Follow / Following, the same look as the shop page's Follow button.
/// [compact] is the smaller size used in list rows.
class FollowButton extends StatelessWidget {
  final bool isFollowing;
  final bool busy;
  final VoidCallback? onPressed;
  final bool compact;

  const FollowButton({
    super.key,
    required this.isFollowing,
    required this.onPressed,
    this.busy = false,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    final label = Text(isFollowing ? l10n.following : l10n.follow);
    final icon = Icon(isFollowing ? Icons.check_rounded : Icons.add_rounded, size: compact ? 18 : 22);
    final size = compact ? const Size(112, 40) : const Size(48, 52);
    final padding = EdgeInsets.symmetric(horizontal: compact ? AppSpace.md : AppSpace.sm);

    // Not following yet: the filled primary action. Following: the quiet
    // outlined state, so the two never look alike.
    if (!isFollowing) {
      return ElevatedButton.icon(
        onPressed: busy ? null : onPressed,
        style: ElevatedButton.styleFrom(minimumSize: size, padding: padding),
        icon: icon,
        label: label,
      );
    }
    return OutlinedButton.icon(
      onPressed: busy ? null : onPressed,
      style: OutlinedButton.styleFrom(
        minimumSize: size,
        padding: padding,
        backgroundColor: AppColors.elevatedSurface,
      ),
      icon: icon,
      label: label,
    );
  }
}

/// "Unfollow Juan Dela Cruz?" — true only when the person confirmed.
Future<bool> confirmUnfollow(BuildContext context, String name) {
  final who = name.trim().isEmpty ? l10n.thisAccount : name.trim();
  return confirmAction(
    context,
    title: l10n.unfollow(who),
    message: l10n.youWillStopGettingUpdatesFrom,
    confirmLabel: l10n.unfollow2,
    destructive: true,
  );
}

/// What to tell the person when a follow or unfollow did not go through.
String followErrorMessage(Object error, {required bool following}) {
  if (error is NetworkException) {
    return l10n.noConnectionCheckYourInternetAnd;
  }
  if (error is UnauthorizedException) {
    return following ? l10n.signInAgainToFollow : l10n.signInAgainToUnfollow;
  }
  if (error is ApiException) {
    switch (error.statusCode) {
      case 404:
        return l10n.thisAccountIsNoLongerAvailable;
      case 429:
        return l10n.tooManyFollowChangesPleaseTry;
    }
  }
  return friendlyError(
    error,
    following ? l10n.couldNotFollowPleaseTryAgain : l10n.couldNotUnfollowPleaseTryAgain,
  );
}
