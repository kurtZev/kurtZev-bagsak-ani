import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../localization/l10n.dart';
import '../screens/auth/login_screen.dart';
import '../screens/simple/simple_home_screen.dart';
import '../services/auth_provider.dart';
import '../theme/app_colors.dart';

/// The one back arrow in BagsakAni (owner 2026-12-10: "fix all the arrows").
///
/// Every pushed screen uses this, so the arrow has the same icon, size,
/// colour, tap area (48 x 48) and label everywhere. Root tabs never show it.
///
/// It goes back one screen. When there is nothing to go back to (a screen
/// opened straight from a link or a refreshed browser tab) it opens the home
/// instead of doing nothing, so there is never a dead end.
class AppBackButton extends StatelessWidget {
  const AppBackButton({super.key, this.onPressed, this.color, this.enabled = true});

  /// A screen-specific back (for example "discard changes?"); by default
  /// [popOrHome].
  final VoidCallback? onPressed;

  /// Only for an arrow drawn on a photo or a coloured banner.
  final Color? color;

  /// False while the screen is saving, so Back cannot cut a save short.
  final bool enabled;

  /// The arrow everywhere: the AppBar theme draws automatic back buttons
  /// with this same icon.
  static const IconData icon = Icons.arrow_back_rounded;
  static const double iconSize = 26;

  /// Goes back one screen, or home when this is the only screen.
  static void popOrHome(BuildContext context) {
    final navigator = Navigator.of(context);
    if (navigator.canPop()) {
      navigator.maybePop();
      return;
    }
    final signedIn = context.read<AuthProvider>().isLoggedIn;
    navigator.pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => signedIn ? const SimpleHomeScreen() : const LoginScreen()),
      (route) => false,
    );
  }

  @override
  Widget build(BuildContext context) {
    return IconButton(
      key: const ValueKey('app-back'),
      tooltip: l10n.back,
      iconSize: iconSize,
      constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
      icon: Icon(icon, color: color ?? AppColors.primaryGreen),
      onPressed: enabled ? (onPressed ?? () => popOrHome(context)) : null,
    );
  }
}
