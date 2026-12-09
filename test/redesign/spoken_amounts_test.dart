import 'package:bagsak_ani/services/read_aloud/spoken_amounts.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Filipino numbers follow the linker rules', () {
    expect(filipinoNumber(1), 'isa');
    expect(filipinoNumber(11), 'labing-isa');
    expect(filipinoNumber(25), "dalawampu't lima");
    expect(filipinoNumber(100), 'isang daan');
    expect(filipinoNumber(150), 'isang daan at limampu');
    expect(filipinoNumber(400), 'apat na raan');
    expect(filipinoNumber(900), 'siyam na raan');
    expect(filipinoNumber(1500), 'isang libo limang daan');
    expect(filipinoNumber(1050), 'isang libo at limampu');
    expect(filipinoNumber(100000), 'isang daang libo');
  });

  test('pesos read naturally', () {
    expect(spokenPesos(150, 'fil'), 'isang daan at limampung piso');
    expect(spokenPesos(1, 'fil'), 'isang piso');
    expect(spokenPesos(9, 'fil'), 'siyam na piso');
    expect(spokenPesos(45.5, 'fil'), 'apatnapu\'t limang piso at limampung sentimo');
    expect(spokenPesos(150, 'en'), 'one hundred fifty pesos');
    expect(spokenPesos(1, 'en'), 'one peso');
    expect(spokenPesos(2.25, 'en'), 'two pesos and twenty-five centavos');
  });

  test('quantities with decimals', () {
    expect(spokenNumber(5, 'fil'), 'lima');
    expect(spokenNumber(2.5, 'fil'), 'dalawa punto lima');
    expect(spokenNumber(2.5, 'en'), 'two point five');
    expect(englishNumber(1234), 'one thousand two hundred thirty-four');
  });
}
