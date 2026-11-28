import 'package:shared_preferences/shared_preferences.dart';

/// Remembers the chosen app language between launches.
///
/// Stored as the language code (`en`, `fil`, `hil`) in the same
/// SharedPreferences store the theme choice uses.
class LocaleStorage {
  static const String _prefsKey = 'app_language';

  const LocaleStorage();

  /// The saved language code, or null when none was ever chosen.
  Future<String?> read() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getString(_prefsKey);
    } catch (_) {
      return null;
    }
  }

  Future<void> write(String languageCode) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefsKey, languageCode);
    } catch (_) {
      // The choice still applies for this session if storage is unavailable.
    }
  }
}
