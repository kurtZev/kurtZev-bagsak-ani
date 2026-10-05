import 'package:shared_preferences/shared_preferences.dart';

import '../config/app_info.dart';

/// Sign-up is for adults ([AppInfo.minimumAge]+). The backend checks the
/// birth date too; this side keeps the cutoff out of the form and remembers
/// an under-age attempt on this device, so going back and entering another
/// date does not get through.
class AgeGate {
  const AgeGate._();

  static const String _blockedKey = 'age_gate_blocked';

  /// Whole years between [birthDate] and [today].
  static int ageOn(DateTime birthDate, DateTime today) {
    final hadBirthday = today.month > birthDate.month ||
        (today.month == birthDate.month && today.day >= birthDate.day);
    return today.year - birthDate.year - (hadBirthday ? 0 : 1);
  }

  static bool isOldEnough(DateTime birthDate, DateTime today) =>
      ageOn(birthDate, today) >= AppInfo.minimumAge;

  /// `YYYY-MM-DD`, the format the backend expects.
  static String apiDate(DateTime date) =>
      '${date.year.toString().padLeft(4, '0')}-'
      '${date.month.toString().padLeft(2, '0')}-'
      '${date.day.toString().padLeft(2, '0')}';

  /// Parses a strict `YYYY-MM-DD`; null for anything else, including
  /// impossible dates such as 2001-02-30.
  static DateTime? parseApiDate(String text) {
    final match = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(text.trim());
    if (match == null) return null;
    final y = int.parse(match[1]!), m = int.parse(match[2]!), d = int.parse(match[3]!);
    final date = DateTime(y, m, d);
    return date.year == y && date.month == m && date.day == d ? date : null;
  }

  static Future<bool> isBlocked() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getBool(_blockedKey) ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> block() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_blockedKey, true);
    } catch (_) {}
  }
}
