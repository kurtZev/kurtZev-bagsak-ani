import 'package:flutter/material.dart';

import '../theme/app_colors.dart';
import 'package:bagsak_ani/localization/l10n.dart';

/// The official BagsakAni logo (cart, growing plant and map-pin outline),
/// always drawn at its original proportions on a transparent background.
class BagsakAniLogo extends StatelessWidget {
  const BagsakAniLogo({super.key, this.height = 80, this.fallbackIcon = Icons.eco_outlined});

  static const String assetPath = 'assets/images/branding/bagsakani_logo.png';

  final double height;

  /// Shown only if the image cannot be loaded.
  final IconData fallbackIcon;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: height,
      child: Image.asset(
        assetPath,
        height: height,
        fit: BoxFit.contain,
        filterQuality: FilterQuality.medium,
        semanticLabel: l10n.bagsakaniLogo,
        errorBuilder: (context, error, stackTrace) =>
            Icon(fallbackIcon, size: height * 0.65, color: AppColors.primaryGreen),
      ),
    );
  }
}
