import 'package:flutter/material.dart';

import '../theme/app_colors.dart';
import '../theme/theme_controller.dart';

/// The Dark Mode on/off switch.
///
/// Only the Login screen and Profile → Settings show this; do not add it
/// anywhere else.
class DarkModeToggle extends StatelessWidget {
  /// Draws the switch as a rounded, bordered card (Login). When false it is a
  /// flat row with a bottom divider, matching the Settings list.
  final bool framed;

  const DarkModeToggle({super.key, this.framed = false});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: themeController,
      builder: (context, _) {
        final isDark = themeController.isDark;
        final radius = BorderRadius.circular(framed ? 14 : 0);

        return Semantics(
          toggled: isDark,
          label: 'Dark Mode',
          child: Material(
            color: AppColors.surface,
            borderRadius: radius,
            child: InkWell(
              borderRadius: radius,
              onTap: () => themeController.setDark(!isDark),
              child: Container(
                constraints: const BoxConstraints(minHeight: 56),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                decoration: BoxDecoration(
                  borderRadius: radius,
                  border: framed
                      ? Border.all(color: AppColors.border)
                      : Border(bottom: BorderSide(color: AppColors.border)),
                ),
                child: Row(
                  children: [
                    Icon(
                      isDark ? Icons.dark_mode_rounded : Icons.dark_mode_outlined,
                      color: AppColors.primaryGreen,
                      size: 24,
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Text(
                        'Dark Mode',
                        style: TextStyle(
                          color: AppColors.primaryText,
                          fontSize: 16,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                    ExcludeSemantics(
                      child: Switch(
                        value: isDark,
                        onChanged: themeController.setDark,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
