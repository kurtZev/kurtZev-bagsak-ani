import 'package:bagsak_ani/utils/peso.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('formatPeso', () {
    test('whole amounts drop the centavos', () {
      expect(formatPeso(45), '₱45');
      expect(formatPeso(0), '₱0');
    });

    test('centavos are kept, never rounded to a whole peso', () {
      expect(formatPeso(39.5), '₱39.50');
      expect(formatPeso(245.75), '₱245.75');
    });

    test('thousands are grouped', () {
      expect(formatPeso(1250), '₱1,250');
      expect(formatPeso(125000.5), '₱125,000.50');
      expect(formatPeso(1000000), '₱1,000,000');
    });

    test('floating-point noise does not leak into the amount', () {
      expect(formatPeso(0.1 + 0.2), '₱0.30');
    });
  });

  group('formatPesoPerUnit', () {
    test('shows the unit the seller set', () {
      expect(formatPesoPerUnit(45, 'tali'), '₱45 / tali');
    });

    test('leaves the unit off instead of guessing kg', () {
      expect(formatPesoPerUnit(45, null), '₱45');
      expect(formatPesoPerUnit(45, '  '), '₱45');
    });
  });

  group('formatQuantity', () {
    test('drops a pointless .0 and keeps real fractions', () {
      expect(formatQuantity(12.0), '12');
      expect(formatQuantity(2.5), '2.5');
      expect(formatQuantity(1.25), '1.25');
    });
  });
}
