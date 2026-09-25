import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_colors.dart';

/// Holds the Dark Mode on/off choice, remembers it between launches, and
/// keeps [AppColors] pointed at the matching palette.
class ThemeController extends ChangeNotifier {
  static const String _prefsKey = 'dark_mode_enabled';

  bool _isDark = false;

  bool get isDark => _isDark;

  ThemeMode get themeMode => _isDark ? ThemeMode.dark : ThemeMode.light;

  /// Reads the saved choice. Call once before `runApp`.
  Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _apply(prefs.getBool(_prefsKey) ?? false);
    } catch (_) {
      _apply(false);
    }
  }

  Future<void> setDark(bool value) async {
    if (value == _isDark) return;
    _apply(value);
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_prefsKey, value);
    } catch (_) {
      // The switch still works for this session if storage is unavailable.
    }
  }

  void _apply(bool value) {
    _isDark = value;
    AppColors.usePalette(value ? AppPalette.dark : AppPalette.light);
  }
}

final ThemeController themeController = ThemeController();
