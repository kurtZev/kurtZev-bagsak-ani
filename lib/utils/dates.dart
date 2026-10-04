/// Dates written out with the month name, so "4/10" can never be read as
/// either April 10 or October 4.
const List<String> _months = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
];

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
