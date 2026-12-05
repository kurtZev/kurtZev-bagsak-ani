import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_colors.dart';

/// Holds the Light / Dark / System theme choice, remembers it between
/// launches, and keeps [AppColors] pointed at the matching palette.
///
/// This is the only theme state in the app: the Login toggle and the
/// Settings → Appearance options both read and write it.
class ThemeController extends ChangeNotifier with WidgetsBindingObserver {
  static const String _prefsKey = 'theme_mode';

  /// Older builds stored only an on/off bool under this key.
  static const String _legacyPrefsKey = 'dark_mode_enabled';

  ThemeMode _preference = ThemeMode.light;
  bool _isDark = false;

  /// What the user picked (light, dark or system).
  ThemeMode get preference => _preference;

  /// Whether the dark palette is currently in use.
  bool get isDark => _isDark;

  /// The resolved mode handed to [MaterialApp]; always light or dark so
  /// [ThemeData] and [AppColors] can never disagree.
  ThemeMode get themeMode => _isDark ? ThemeMode.dark : ThemeMode.light;

  /// Reads the saved choice. Call once before `runApp`.
  Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getString(_prefsKey);
      final legacy = prefs.getBool(_legacyPrefsKey);
      _preference = switch (saved) {
        'dark' => ThemeMode.dark,
        'system' => ThemeMode.system,
        'light' => ThemeMode.light,
        _ => legacy == true ? ThemeMode.dark : ThemeMode.light,
      };
    } catch (_) {
      _preference = ThemeMode.light;
    }
    _resolve();
  }

  Future<void> setPreference(ThemeMode mode) async {
    if (mode == _preference) return;
    _preference = mode;
    _resolve();
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefsKey, mode.name);
    } catch (_) {
      // The choice still applies for this session if storage is unavailable.
    }
  }

  /// Explicit on/off, used by the Login toggle.
  Future<void> setDark(bool value) =>
      setPreference(value ? ThemeMode.dark : ThemeMode.light);

  @override
  void didChangePlatformBrightness() {
    if (_preference != ThemeMode.system) return;
    final wasDark = _isDark;
    _resolve();
    if (wasDark != _isDark) notifyListeners();
  }

  void _resolve() {
    _isDark = switch (_preference) {
      ThemeMode.dark => true,
      ThemeMode.light => false,
      ThemeMode.system =>
        PlatformDispatcher.instance.platformBrightness == Brightness.dark,
    };
    AppColors.usePalette(_isDark ? AppPalette.dark : AppPalette.light);
  }
}

final ThemeController themeController = ThemeController();
