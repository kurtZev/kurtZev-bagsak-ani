import 'package:bagsak_ani/services/voice_input/spoken_number.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('parseSpokenNumber', () {
    final cases = <String, double?>{
      '150': 150,
      '1,500': 1500,
      '75.50 pesos': 75.5,
      '₱120': 120,
      'one hundred fifty': 150,
      'one hundred and fifty pesos': 150,
      'two thousand five hundred': 2500,
      'twenty-five': 25,
      'one point five kilos': 1.5,
      'isang daan at limampu': 150,
      'isang daan at limampung piso': 150,
      'dalawang daan': 200,
      'apat na raan': 400,
      "dalawampu't lima": 25,
      'labing-isa': 11,
      'sampung libo': 10000,
      'isang libo limang daan': 1500,
      'singkwenta': 50,
      'bente y singko': 25,
      'dos siyentos': 200,
      'lima ka sako sang kamatis': 5,
      'duha ka gatos': 200,
      'napulo': 10,
      'anom': 6,
      'tatlong kilo': 3,
      '': null,
      'kamatis lang': null,
      'wala': null,
    };
    cases.forEach((input, expected) {
      test('"$input" -> $expected', () => expect(parseSpokenNumber(input), expected));
    });

    test('only the first number is read', () {
      expect(parseSpokenNumber('5 sako tag 120'), 5);
    });
  });
}
