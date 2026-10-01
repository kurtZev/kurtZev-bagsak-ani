import 'package:flutter_test/flutter_test.dart';

import 'package:bagsak_ani/utils/password_rules.dart';

void main() {
  group('PasswordRules', () {
    test('a password meeting every rule is valid', () {
      expect(PasswordRules.isValid('Kalabasa#2027', email: 'juan@example.com'), isTrue);
      expect(PasswordRules.validate('Kalabasa#2027', email: 'juan@example.com'), isNull);
    });

    test('each rule is reported on its own', () {
      expect(PasswordRules.validate(''), 'Please enter a password.');
      expect(PasswordRules.validate('Ab#1'), 'Password must be at least 8 characters.');
      expect(PasswordRules.validate('Ab#1${'x' * 61}'), 'Password must be at most 64 characters.');
      expect(PasswordRules.validate('kalabasa#2027'), 'Password must contain an uppercase letter.');
      expect(PasswordRules.validate('KALABASA#2027'), 'Password must contain a lowercase letter.');
      expect(PasswordRules.validate('Kalabasa#gulay'), 'Password must contain a number.');
      expect(PasswordRules.validate('Kalabasa2027'), 'Password must contain a special character.');
      expect(PasswordRules.validate('Kalabasa#2027 '), 'Password must not start or end with a space.');
      expect(PasswordRules.validate(' Kalabasa#2027'), 'Password must not start or end with a space.');
      expect(PasswordRules.validate('Juan#2027ab', email: 'JUAN@example.com'),
          'Password must not contain your email name.');
    });

    test('64 characters is allowed; spaces inside are fine', () {
      expect(PasswordRules.validate('Ab#1${'x' * 60}'), isNull);
      expect(PasswordRules.validate('Bukid ng #2027'), isNull);
    });

    test('very short email names are not checked', () {
      expect(PasswordRules.emailName('jo@example.com'), isNull);
      expect(PasswordRules.validate('Jo#2027abc', email: 'jo@example.com'), isNull);
      expect(PasswordRules.emailName(null), isNull);
    });

    test('only the Firebase policy special characters count', () {
      expect(PasswordRules.passes(PasswordRule.special, 'Kalabasa€2027'), isFalse);
      for (final ch in passwordSpecialCharacters.split('')) {
        expect(PasswordRules.passes(PasswordRule.special, 'a${ch}b'), isTrue, reason: ch);
      }
    });

    test('strength: Weak until valid, then Fair, Strong from 12 characters', () {
      expect(PasswordRules.strength('kalabasa'), PasswordStrength.weak);
      expect(PasswordRules.strength('Kalab#27x'), PasswordStrength.fair);
      expect(PasswordRules.strength('Kalabasa#2027'), PasswordStrength.strong);
    });

    test('confirmation must match exactly', () {
      expect(PasswordRules.validateConfirmation('', 'A'), 'Please confirm your password.');
      expect(PasswordRules.validateConfirmation('a', 'A'), 'Passwords do not match.');
      expect(PasswordRules.validateConfirmation('A', 'A'), isNull);
    });
  });
}
