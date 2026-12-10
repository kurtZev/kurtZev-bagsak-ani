import 'package:flutter/material.dart';

import '../localization/l10n.dart';
import '../screens/simple/simple_home_screen.dart';
import '../theme/app_colors.dart';
import '../theme/app_tokens.dart';
import 'motion.dart';

/// Back to the one home (Sell / Buy). The same button sits at the top of the
/// Buy screen and the My harvest screen, so both sides go home the same way
/// (owner 2026-12-10: one clear way around, nothing to guess).
class StartHomeButton extends StatelessWidget {
  const StartHomeButton({super.key, this.compact = false});

  /// Icon only, for large text where the label would crowd the header.
  final bool compact;

  static void open(BuildContext context) {
    Navigator.of(context).pushAndRemoveUntil(
      FadeScalePageRoute(builder: (_) => const SimpleHomeScreen()),
      (route) => false,
    );
  }

  @override
  Widget build(BuildContext context) {
    if (compact) {
      return IconButton(
        key: const ValueKey('start-home'),
        tooltip: l10n.home,
        iconSize: 26,
        constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
        icon: Icon(Icons.home_rounded, color: AppColors.primaryGreen),
        onPressed: () => open(context),
      );
    }
    return PressScale(
      child: OutlinedButton.icon(
        key: const ValueKey('start-home'),
        onPressed: () => open(context),
        icon: const Icon(Icons.home_rounded, size: 22),
        label: Text(l10n.home, style: const TextStyle(fontWeight: FontWeight.bold)),
        style: OutlinedButton.styleFrom(
          foregroundColor: AppColors.primaryGreen,
          side: BorderSide(color: AppColors.primaryGreen, width: 1.5),
          padding: const EdgeInsets.symmetric(horizontal: AppSpace.md),
          minimumSize: const Size(48, 48),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.xl)),
        ),
      ),
    );
  }
}
