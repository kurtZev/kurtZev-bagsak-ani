import 'package:flutter/material.dart';

/// One set of values for every BagsakAni color token.
///
/// There are exactly two palettes — [dark] and [light] — and every screen,
/// widget and [ThemeData] reads its colors through [AppColors], never from a
/// hex value of its own.
@immutable
class AppPalette {
  const AppPalette({
    required this.brightness,
    required this.primaryBackground,
    required this.surface,
    required this.elevatedSurface,
    required this.primaryGreen,
    required this.brightAccent,
    required this.lightAccent,
    required this.primaryText,
    required this.secondaryText,
    required this.border,
    required this.inputBorder,
    required this.inputBackground,
    required this.success,
    required this.warning,
    required this.error,
    required this.onPrimary,
  });

  final Brightness brightness;

  /// Level 1 — main background of every screen.
  final Color primaryBackground;

  /// Level 2 — cards and standard containers.
  final Color surface;

  /// Level 3 — elevated / selected / active containers.
  final Color elevatedSurface;

  /// Level 4 — primary buttons and major active controls.
  final Color primaryGreen;

  /// Level 5 — positive highlights, prices, Fresh Pick.
  final Color brightAccent;

  /// Level 6 — subtle green visual elements.
  final Color lightAccent;

  final Color primaryText;
  final Color secondaryText;
  /// Hairline dividers and card outlines (decorative, low contrast).
  final Color border;

  /// The outline of text fields and other inputs. Unlike [border] it meets
  /// the 3:1 contrast needed to see a field's edge in bright sunlight.
  final Color inputBorder;

  final Color inputBackground;
  final Color success;
  final Color warning;
  final Color error;

  /// Text and icons drawn on top of [primaryGreen] (primary buttons, green
  /// headers, badges). In dark mode this is the primary text color.
  final Color onPrimary;

  /// The BagsakAni Dark Mode palette. These values are fixed by the design
  /// spec — do not tweak them.
  static const AppPalette dark = AppPalette(
    brightness: Brightness.dark,
    primaryBackground: Color(0xFF0D1712),
    surface: Color(0xFF14221A),
    elevatedSurface: Color(0xFF1B2D22),
    primaryGreen: Color(0xFF3FA65A),
    brightAccent: Color(0xFF6BCB77),
    lightAccent: Color(0xFFA8DBB5),
    primaryText: Color(0xFFF3F7F4),
    secondaryText: Color(0xFFAAB9AE),
    border: Color(0xFF293A30),
    inputBorder: Color(0xFF6B8073),
    inputBackground: Color(0xFF1A2A20),
    success: Color(0xFF58C878),
    warning: Color(0xFFE8C65A),
    error: Color(0xFFE57373),
    onPrimary: Color(0xFFF3F7F4),
  );

  /// The BagsakAni light palette (owner 2026-12-10: "light green like
  /// veggies"): lettuce-light pages, pechay-tinted cards and one leafy green
  /// for buttons, links and the active tab. Every text pairing stays AA:
  /// white on [primaryGreen] 5.4:1, [primaryGreen] and [brightAccent] text
  /// at least 4.5:1 on the page, a card and the tinted [elevatedSurface].
  /// [lightAccent] (young-leaf green) is decoration only, never text.
  /// Amber is only for warnings and red only for errors.
  static const AppPalette light = AppPalette(
    brightness: Brightness.light,
    primaryBackground: Color(0xFFF3F9EE),
    surface: Color(0xFFFFFFFF),
    elevatedSurface: Color(0xFFE6F4DC),
    primaryGreen: Color(0xFF2F7A1F),
    brightAccent: Color(0xFF3A7B20),
    lightAccent: Color(0xFF8BC34A),
    primaryText: Color(0xFF16281A),
    secondaryText: Color(0xFF4A5E44),
    border: Color(0xFFD3E6C4),
    inputBorder: Color(0xFF6F8A5E),
    inputBackground: Color(0xFFFAFDF7),
    success: Color(0xFF2F7A1F),
    // Harvest amber, warnings only: 4.7:1 with the light status text.
    warning: Color(0xFFB45309),
    // Errors only. Light text on it stays at least 4.6:1.
    error: Color(0xFFD52222),
    onPrimary: Color(0xFFFFFFFF),
  );
}

/// The single source of truth for BagsakAni UI colors.
///
/// Each getter returns the value from the active palette, which
/// [ThemeController] switches between [AppPalette.light] and
/// [AppPalette.dark]. When the palette changes the whole widget tree is
/// rebuilt, so screens can read these getters directly in `build`.
///
/// Do not add screen-specific colors here or anywhere else; pick the token
/// whose role matches the element.
class AppColors {
  const AppColors._();

  static AppPalette _palette = AppPalette.light;

  /// The palette currently in use.
  static AppPalette get palette => _palette;

  /// Switches the active palette. Only [ThemeController] should call this.
  static void usePalette(AppPalette palette) => _palette = palette;

  static bool get isDark => _palette.brightness == Brightness.dark;

  static Color get primaryBackground => _palette.primaryBackground;
  static Color get surface => _palette.surface;
  static Color get elevatedSurface => _palette.elevatedSurface;
  static Color get primaryGreen => _palette.primaryGreen;
  static Color get brightAccent => _palette.brightAccent;
  static Color get lightAccent => _palette.lightAccent;
  static Color get primaryText => _palette.primaryText;
  static Color get secondaryText => _palette.secondaryText;
  static Color get border => _palette.border;
  static Color get inputBorder => _palette.inputBorder;
  static Color get inputBackground => _palette.inputBackground;
  static Color get success => _palette.success;
  static Color get warning => _palette.warning;
  static Color get error => _palette.error;
  static Color get onPrimary => _palette.onPrimary;

  /// Text and icons drawn on a solid [success], [warning] or [error] fill
  /// (discount tags, destructive buttons, toasts). An alias of
  /// [primaryBackground] so the status hues stay readable in both modes.
  static Color get onStatus => _palette.primaryBackground;

  // Tinted backgrounds for status chips and notices. They are the status
  // tokens themselves at low opacity, so a status never gets a second hue.
  static Color get successSoft => success.withValues(alpha: 0.14);
  static Color get warningSoft => warning.withValues(alpha: 0.14);
  static Color get errorSoft => error.withValues(alpha: 0.14);

  /// Drop shadows and scrims only — never text, icons or surfaces.
  static const Color shadow = Color(0xFF000000);
}
