/// Numbers and peso amounts written out the way a person says them, so the
/// phone voice reads "isang daan at limampung piso" instead of "one-five-zero
/// P-H-P". Used only for read-aloud; the screen still shows ₱150.
///
/// Filipino follows the usual linker rules: a word ending in a vowel takes
/// -ng (limampu -> limampung piso), one ending in n takes -g (daan -> daang
/// libo), any other takes "na" (apat na raan, siyam na piso), and "daan"
/// becomes "raan" after "na".
library;

const _filOnes = ['', 'isa', 'dalawa', 'tatlo', 'apat', 'lima', 'anim', 'pito', 'walo', 'siyam'];
const _filTeens = [
  'sampu', 'labing-isa', 'labindalawa', 'labintatlo', 'labing-apat',
  'labinlima', 'labing-anim', 'labimpito', 'labingwalo', 'labinsiyam',
];
const _filTens = [
  '', '', 'dalawampu', 'tatlumpu', 'apatnapu', 'limampu',
  'animnapu', 'pitumpu', 'walumpu', 'siyamnapu',
];

/// "lima" + "piso" -> "limang piso"; "apat" + "daan" -> "apat na raan".
String filLink(String word, String noun) {
  final last = word[word.length - 1];
  if ('aeiou'.contains(last)) return '${word}ng $noun';
  if (last == 'n') return '${word}g $noun';
  return '$word na ${noun == 'daan' ? 'raan' : noun}';
}

String _filUnder100(int n) {
  if (n < 10) return _filOnes[n];
  if (n < 20) return _filTeens[n - 10];
  final tens = _filTens[n ~/ 10];
  final rest = n % 10;
  return rest == 0 ? tens : "$tens't ${_filOnes[rest]}";
}

String _filUnder1000(int n) {
  final hundreds = n ~/ 100;
  final rest = n % 100;
  final parts = <String>[];
  if (hundreds > 0) parts.add(filLink(_filOnes[hundreds], 'daan'));
  if (rest > 0) parts.add(hundreds > 0 ? 'at ${_filUnder100(rest)}' : _filUnder100(rest));
  return parts.join(' ');
}

/// A whole number in Filipino words, 0 to 999,999,999.
String filipinoNumber(int n) {
  if (n == 0) return 'sero';
  if (n < 0) return 'negatibong ${filipinoNumber(-n)}';
  final millions = n ~/ 1000000;
  final thousands = (n % 1000000) ~/ 1000;
  final rest = n % 1000;
  final parts = <String>[];
  if (millions > 0) parts.add(filLink(_filUnder1000(millions), 'milyon'));
  if (thousands > 0) parts.add(filLink(_filUnder1000(thousands), 'libo'));
  if (rest > 0) {
    parts.add(parts.isNotEmpty && rest < 100 ? 'at ${_filUnder1000(rest)}' : _filUnder1000(rest));
  }
  return parts.join(' ');
}

const _enOnes = [
  '', 'one', 'two', 'three', 'four', 'five', 'six', 'seven', 'eight', 'nine',
  'ten', 'eleven', 'twelve', 'thirteen', 'fourteen', 'fifteen', 'sixteen',
  'seventeen', 'eighteen', 'nineteen',
];
const _enTens = ['', '', 'twenty', 'thirty', 'forty', 'fifty', 'sixty', 'seventy', 'eighty', 'ninety'];

String _enUnder1000(int n) {
  final parts = <String>[];
  if (n >= 100) {
    parts.add('${_enOnes[n ~/ 100]} hundred');
    n %= 100;
  }
  if (n >= 20) {
    final rest = n % 10;
    parts.add(rest == 0 ? _enTens[n ~/ 10] : '${_enTens[n ~/ 10]}-${_enOnes[rest]}');
  } else if (n > 0) {
    parts.add(_enOnes[n]);
  }
  return parts.join(' ');
}

/// A whole number in English words, 0 to 999,999,999.
String englishNumber(int n) {
  if (n == 0) return 'zero';
  if (n < 0) return 'minus ${englishNumber(-n)}';
  final parts = <String>[];
  if (n >= 1000000) parts.add('${_enUnder1000(n ~/ 1000000)} million');
  if (n % 1000000 >= 1000) parts.add('${_enUnder1000((n % 1000000) ~/ 1000)} thousand');
  if (n % 1000 > 0) parts.add(_enUnder1000(n % 1000));
  return parts.join(' ');
}

/// Speech language the words are produced in: 'en' or 'fil'. Hiligaynon
/// numbers are read in Filipino (no phone voice speaks Hiligaynon).
String spokenPesos(num amount, String speechLanguage) {
  final pesos = amount.floor();
  final centavos = ((amount - pesos) * 100).round();
  if (speechLanguage == 'en') {
    final p = '${englishNumber(pesos)} ${pesos == 1 ? 'peso' : 'pesos'}';
    if (centavos == 0) return p;
    return '$p and ${englishNumber(centavos)} ${centavos == 1 ? 'centavo' : 'centavos'}';
  }
  final p = filLink(filipinoNumber(pesos), 'piso');
  if (centavos == 0) return p;
  return '$p at ${filLink(filipinoNumber(centavos), 'sentimo')}';
}

/// A quantity, whole or with a decimal: 2.5 -> "dalawa punto lima".
String spokenNumber(num value, String speechLanguage) {
  final whole = value.floor();
  final words = speechLanguage == 'en' ? englishNumber : filipinoNumber;
  final fraction = value - whole;
  if (fraction.abs() < 1e-9) return words(whole);
  final decimals = value.toStringAsFixed(2).split('.').last.replaceAll(RegExp(r'0+$'), '');
  final point = speechLanguage == 'en' ? 'point' : 'punto';
  final digits = decimals.split('').map((d) => words(int.parse(d))).join(' ');
  return '${words(whole)} $point $digits';
}
