/// Philippine mobile numbers, in one format only: E.164, `+639XXXXXXXXX`.
///
/// Accepts `09123456789`, `09 123 456 789`, `0912-345-6789`, `9123456789`,
/// `639123456789`, `+639123456789` and `+63 912 345 6789`. Same rules as the
/// backend's `accounts.phone_numbers.normalize_ph_mobile`.
library;

import 'package:bagsak_ani/localization/l10n.dart';

final RegExp _separators = RegExp(r'[\s\-().]');
final RegExp _phMobile = RegExp(r'^(?:\+?63|0)?(9\d{9})$');

String get invalidPhMobileMessage => l10n.pleaseEnterAValidPhilippineMobile;

/// `+639XXXXXXXXX`, or null when [input] is not a Philippine mobile number.
String? normalizePhMobile(String? input) {
  final digits = (input ?? '').replaceAll(_separators, '');
  final match = _phMobile.firstMatch(digits);
  return match == null ? null : '+63${match.group(1)}';
}

/// `+63 9•• ••• 4567`: enough for the owner to recognise, nothing more.
/// Empty when [number] is not a Philippine mobile number.
String maskPhMobile(String? number) {
  final normalized = normalizePhMobile(number);
  if (normalized == null) return '';
  return '+63 9•• ••• ${normalized.substring(normalized.length - 4)}';
}
