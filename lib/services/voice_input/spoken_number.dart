/// Reads a number out of what a person said or typed, so a farmer can say
/// "isang daan at limampu", "one hundred fifty", "singkwenta", "lima ka sako"
/// or just "150" instead of typing.
///
/// Understands digits, English, Filipino (Tagalog), the Spanish-derived
/// numbers used in Philippine markets (dos, singkwenta, dos siyentos), and the
/// basic Hiligaynon numbers (isa, duha, tatlo, ... napulo, gatos).
///
/// NEEDS NATIVE-SPEAKER CHECK: the Hiligaynon words, and how speech
/// recognition (which has no Hiligaynon model) spells them. See
/// docs/HILIGAYNON_WORDING.md.
///
/// Returns null when no number is found. Only the first number in the phrase
/// is read: "lima ka sako sang kamatis" is 5.
double? parseSpokenNumber(String input) {
  final text = input.toLowerCase().trim();
  if (text.isEmpty) return null;

  final tokens = _tokenize(text);
  var total = 0.0;
  var current = 0.0;
  var started = false;
  var sawDecimalPoint = false;
  var decimalDigits = '';

  for (final raw in tokens) {
    // Plain digits: "150", "1,500", "75.50".
    final digits = double.tryParse(raw.replaceAll(',', ''));
    if (digits != null) {
      if (sawDecimalPoint) {
        decimalDigits += raw;
        continue;
      }
      if (started && current != 0) break; // a second, separate number
      current += digits;
      started = true;
      continue;
    }

    if (_decimalWords.contains(raw)) {
      if (!started) continue;
      sawDecimalPoint = true;
      continue;
    }

    if (_connectors.contains(raw)) continue;

    final word = _lookup(raw);
    if (word == null) {
      if (started) break; // the number ended: "lima ka sako" -> stop at sako
      continue;
    }

    if (sawDecimalPoint) {
      if (word.kind == _Kind.unit) {
        decimalDigits += word.value.toInt().toString();
        continue;
      }
      break;
    }

    started = true;
    switch (word.kind) {
      case _Kind.unit:
        current += word.value;
      case _Kind.hundred:
        current = (current == 0 ? 1 : current) * 100;
      case _Kind.thousand:
        total += (current == 0 ? 1 : current) * 1000;
        current = 0;
    }
  }

  if (!started) return null;
  var result = total + current;
  if (decimalDigits.isNotEmpty) {
    result += double.parse('0.$decimalDigits');
  }
  return result;
}

enum _Kind { unit, hundred, thousand }

class _Word {
  final double value;
  final _Kind kind;
  const _Word(this.value, [this.kind = _Kind.unit]);
}

List<String> _tokenize(String text) {
  final cleaned = text
      // "dalawampu't lima": the 't is the linker "at".
      .replaceAll(RegExp(r"[’']t\b"), ' at')
      .replaceAll(RegExp(r'[₱]'), ' ');
  final out = <String>[];
  for (final raw in cleaned.split(RegExp(r'[^a-z0-9.,ñ-]+'))) {
    final t = raw.replaceAll(RegExp(r'^[.,-]+|[.,-]+$'), '');
    if (t.isEmpty) continue;
    if (!t.contains('-')) {
      out.add(t);
      continue;
    }
    // "labing-isa" is one Filipino word; "twenty-five" is two English ones.
    final joined = t.replaceAll('-', '');
    if (_lookup(joined) != null) {
      out.add(joined);
    } else {
      out.addAll(t.split('-').where((p) => p.isNotEmpty));
    }
  }
  return out;
}

_Word? _lookup(String token) {
  final direct = _words[token];
  if (direct != null) return direct;
  // Filipino linkers: "isang", "limang", "sampung", "tatlong".
  if (token.endsWith('ng') && token.length > 3) {
    final stem = token.substring(0, token.length - 2);
    return _words[stem] ?? _words['${stem}o'];
  }
  return null;
}

const _connectors = {'at', 'and', 'y', 'na', 'ka', 'ug', 'kag', 'mga'};
const _decimalWords = {'point', 'punto'};

const Map<String, _Word> _words = {
  // English
  'zero': _Word(0), 'one': _Word(1), 'two': _Word(2), 'three': _Word(3),
  'four': _Word(4), 'five': _Word(5), 'six': _Word(6), 'seven': _Word(7),
  'eight': _Word(8), 'nine': _Word(9), 'ten': _Word(10), 'eleven': _Word(11),
  'twelve': _Word(12), 'thirteen': _Word(13), 'fourteen': _Word(14),
  'fifteen': _Word(15), 'sixteen': _Word(16), 'seventeen': _Word(17),
  'eighteen': _Word(18), 'nineteen': _Word(19), 'twenty': _Word(20),
  'thirty': _Word(30), 'forty': _Word(40), 'fifty': _Word(50),
  'sixty': _Word(60), 'seventy': _Word(70), 'eighty': _Word(80),
  'ninety': _Word(90), 'hundred': _Word(100, _Kind.hundred),
  'thousand': _Word(1000, _Kind.thousand),

  // Filipino (Tagalog)
  'isa': _Word(1), 'dalawa': _Word(2), 'tatlo': _Word(3), 'apat': _Word(4),
  'lima': _Word(5), 'anim': _Word(6), 'pito': _Word(7), 'walo': _Word(8),
  'siyam': _Word(9), 'sampu': _Word(10),
  'labingisa': _Word(11), 'labindalawa': _Word(12), 'labintatlo': _Word(13),
  'labingapat': _Word(14), 'labinlima': _Word(15), 'labinganim': _Word(16),
  'labimpito': _Word(17), 'labingwalo': _Word(18), 'labinsiyam': _Word(19),
  'dalawampu': _Word(20), 'tatlumpu': _Word(30), 'apatnapu': _Word(40),
  'limampu': _Word(50), 'animnapu': _Word(60), 'pitumpu': _Word(70),
  'walumpu': _Word(80), 'siyamnapu': _Word(90),
  'daan': _Word(100, _Kind.hundred), 'raan': _Word(100, _Kind.hundred),
  'sandaan': _Word(100), 'libo': _Word(1000, _Kind.thousand),
  'sanlibo': _Word(1000, _Kind.thousand),

  // Spanish-derived, used for prices in Philippine markets
  'uno': _Word(1), 'dos': _Word(2), 'tres': _Word(3), 'kwatro': _Word(4),
  'kuwatro': _Word(4), 'singko': _Word(5), 'sais': _Word(6),
  'siyete': _Word(7), 'syete': _Word(7), 'otso': _Word(8),
  'nuwebe': _Word(9), 'nuebe': _Word(9), 'diyes': _Word(10), 'dyes': _Word(10),
  'onse': _Word(11), 'dose': _Word(12), 'trese': _Word(13),
  'katorse': _Word(14), 'kinse': _Word(15), 'disisais': _Word(16),
  'disisiyete': _Word(17), 'disiotso': _Word(18), 'disinuwebe': _Word(19),
  'bente': _Word(20), 'beinte': _Word(20), 'beynte': _Word(20),
  'trenta': _Word(30), 'treinta': _Word(30), 'kwarenta': _Word(40),
  'kuwarenta': _Word(40), 'singkwenta': _Word(50), 'sinkwenta': _Word(50),
  'sisenta': _Word(60), 'setenta': _Word(70), 'otsenta': _Word(80),
  'nobenta': _Word(90),
  'siyento': _Word(100, _Kind.hundred), 'syento': _Word(100, _Kind.hundred),
  'siyentos': _Word(100, _Kind.hundred), 'syentos': _Word(100, _Kind.hundred),
  'mil': _Word(1000, _Kind.thousand),

  // Hiligaynon (needs native-speaker check)
  'duha': _Word(2), 'anom': _Word(6), 'napulo': _Word(10),
  'gatos': _Word(100, _Kind.hundred), 'ginatos': _Word(100, _Kind.hundred),
};
