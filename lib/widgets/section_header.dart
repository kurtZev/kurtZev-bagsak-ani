import 'package:flutter/material.dart';

import '../theme/app_colors.dart';
import '../theme/app_tokens.dart';
import 'package:bagsak_ani/localization/l10n.dart';

/// The heading above a group of content ("Bagsak Presyo deals", "Recent
/// orders"), with an optional "See all" action. One look for every section
/// in Buyer and Seller mode.
class SectionHeader extends StatelessWidget {
  final String title;

  /// Optional leading icon, drawn in the brand green unless [iconColor]
  /// gives it a meaning of its own (orange for Bagsak Presyo deals).
  final IconData? icon;
  final Color? iconColor;

  final VoidCallback? onSeeAll;

  /// Label for the action; "See all" by default.
  final String? actionLabel;

  const SectionHeader({
    super.key,
    required this.title,
    this.icon,
    this.iconColor,
    this.onSeeAll,
    this.actionLabel,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        if (icon != null) ...[
          Icon(icon, size: 22, color: iconColor ?? AppColors.primaryGreen),
          const SizedBox(width: AppSpace.sm),
        ],
        Expanded(
          child: Semantics(
            header: true,
            child: Text(
              title,
              style: context.text.titleMedium!.copyWith(
                fontWeight: FontWeight.w700,
                color: AppColors.primaryText,
              ),
            ),
          ),
        ),
        if (onSeeAll != null)
          TextButton(
            onPressed: onSeeAll,
            child: Text(actionLabel ?? l10n.seeAll),
          ),
      ],
    );
  }
}
