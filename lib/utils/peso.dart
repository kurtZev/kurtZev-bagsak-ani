/// Philippine peso amounts, written the same way on every screen.
///
/// Whole amounts drop the centavos ("₱45", "₱1,250"); anything with centavos
/// keeps both digits ("₱39.50", "₱1,245.75"). Amounts are never rounded to a
/// whole peso, so a price reads the same on a card, in the cart and on the
/// receipt.
String formatPeso(num amount) {
  final cents = (amount * 100).round();
  final negative = cents < 0;
  final abs = cents.abs();
  final whole = _groupThousands((abs ~/ 100).toString());
  final fraction = abs % 100;
  final body = fraction == 0
      ? whole
      : '$whole.${fraction.toString().padLeft(2, '0')}';
  return '${negative ? '-' : ''}₱$body';
}

/// A price per unit of sale ("₱45 / tali"). The unit is left off when the
/// seller never set one, rather than guessing "kg".
String formatPesoPerUnit(num amount, String? unit) {
  final u = unit?.trim() ?? '';
  return u.isEmpty ? formatPeso(amount) : '${formatPeso(amount)} / $u';
}

/// A quantity with its unit of sale ("3 sako", "2.5 kg"), or just the number
/// when the seller never set a unit; a unit is never guessed.
String formatAmount(num quantity, String? unit) {
  final u = unit?.trim() ?? '';
  final q = formatQuantity(quantity);
  return u.isEmpty ? q : '$q $u';
}

/// A quantity without a pointless ".0" ("12", "2.5").
String formatQuantity(num value) {
  if (value == value.roundToDouble()) return value.toInt().toString();
  final text = value.toStringAsFixed(2);
  return text.replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '');
}

String _groupThousands(String digits) {
  final out = StringBuffer();
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) out.write(',');
    out.write(digits[i]);
  }
  return out.toString();
}
