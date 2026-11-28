import 'package:bagsak_ani/localization/l10n.dart';

/// Dates written out with the month name, so "4/10" can never be read as
/// either April 10 or October 4.
///
/// Month names and AM/PM follow the app language (Settings → Language).
List<String> get _months => [
  l10n.monthJan, l10n.monthFeb, l10n.monthMar, l10n.monthApr, l10n.monthMay, l10n.monthJun,
  l10n.monthJul, l10n.monthAug, l10n.monthSep, l10n.monthOct, l10n.monthNov, l10n.monthDec,
];

/// The month's short name ("Oct") in the app language; [month] is 1-12.
String monthShortName(int month) => _months[month - 1];

/// "Oct 4, 2026", in the phone's local time.
String formatDate(DateTime date) {
  final d = date.toLocal();
  return '${_months[d.month - 1]} ${d.day}, ${d.year}';
}

/// "Oct 4", for dates in the current year where the year adds nothing.
String formatShortDate(DateTime date) {
  final d = date.toLocal();
  return '${_months[d.month - 1]} ${d.day}';
}

/// "Oct 7, 2026 • 12:45 AM", in the phone's local time.
String formatDateTime(DateTime date) {
  final d = date.toLocal();
  final hour = d.hour % 12 == 0 ? 12 : d.hour % 12;
  final minute = d.minute.toString().padLeft(2, '0');
  return '${formatDate(d)} • $hour:$minute ${d.hour >= 12 ? l10n.timePm : l10n.timeAm}';
}

/// "Oct 7, 12:45 AM", in the phone's local time.
String formatShortDateTime(DateTime date) {
  final d = date.toLocal();
  final hour = d.hour % 12 == 0 ? 12 : d.hour % 12;
  final minute = d.minute.toString().padLeft(2, '0');
  return '${formatShortDate(d)}, $hour:$minute ${d.hour >= 12 ? l10n.timePm : l10n.timeAm}';
}

/// [date] moved inside [first]..[last], for a date picker's initialDate.
///
/// showDatePicker throws when initialDate falls outside its range, so a saved
/// date that has since passed (an expired promo, last season's harvest) would
/// otherwise stop the picker from opening at all.
DateTime clampDate(DateTime date, DateTime first, DateTime last) {
  if (date.isBefore(first)) return first;
  if (date.isAfter(last)) return last;
  return date;
}
