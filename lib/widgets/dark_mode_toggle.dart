import 'package:flutter/material.dart';

import '../theme/app_colors.dart';
import '../theme/theme_controller.dart';

import 'package:bagsak_ani/theme/app_tokens.dart';
import 'package:bagsak_ani/localization/l10n.dart';
/// The compact sun/moon button in the Login screen's upper-right corner.
///
/// Flips between Light and Dark through [themeController], so it always
/// matches Settings → Appearance.
class DarkModeToggle extends StatelessWidget {
  const DarkModeToggle({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: themeController,
      builder: (context, _) {
        final isDark = themeController.isDark;

        return Semantics(
          toggled: isDark,
          label: l10n.darkMode,
          child: Material(
            color: AppColors.surface,
            shape: CircleBorder(side: BorderSide(color: AppColors.border)),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: () => themeController.setDark(!isDark),
              child: SizedBox(
                width: 48,
                height: 48,
                child: ExcludeSemantics(
                  child: Tooltip(
                    message: isDark ? l10n.switchToLightMode : l10n.switchToDarkMode,
                    child: Icon(
                      isDark ? Icons.light_mode_outlined : Icons.dark_mode_outlined,
                      color: AppColors.primaryGreen,
                      size: 20,
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Settings → Appearance: Light, Dark and System default choices.
class ThemeModeSelector extends StatelessWidget {
  const ThemeModeSelector({super.key});

  static List<(ThemeMode, IconData, String)> get _options => [
    (ThemeMode.light, Icons.light_mode_outlined, l10n.lightMode),
    (ThemeMode.dark, Icons.dark_mode_outlined, l10n.darkMode),
    (ThemeMode.system, Icons.brightness_auto_outlined, l10n.systemDefault),
  ];

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: themeController,
      builder: (context, _) {
        final selected = themeController.preference;
        return Column(
          children: [
            for (final (mode, icon, label) in _options)
              _option(
                mode: mode,
                icon: icon,
                label: label,
                selected: mode == selected,
              ),
          ],
        );
      },
    );
  }

  Widget _option({
    required ThemeMode mode,
    required IconData icon,
    required String label,
    required bool selected,
  }) {
    return Semantics(
      selected: selected,
      inMutuallyExclusiveGroup: true,
      button: true,
      label: label,
      child: Material(
        color: AppColors.surface,
        child: InkWell(
          onTap: () => themeController.setPreference(mode),
          child: Container(
            constraints: const BoxConstraints(minHeight: 56),
            padding: const EdgeInsets.symmetric(horizontal: AppSpace.md, vertical: AppSpace.sm),
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: AppColors.border)),
            ),
            child: ExcludeSemantics(
              child: Row(
                children: [
                  Icon(icon, color: AppColors.primaryGreen, size: 24),
                  const SizedBox(width: AppSpace.lg),
                  Expanded(
                    child: Text(
                      label,
                      style: TextStyle(
                        color: AppColors.primaryText,
                        fontSize: AppTextSize.bodyLarge,
                        fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                      ),
                    ),
                  ),
                  Icon(
                    selected
                        ? Icons.check_circle_rounded
                        : Icons.radio_button_unchecked,
                    color: selected
                        ? AppColors.primaryGreen
                        : AppColors.secondaryText,
                    size: 22,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
