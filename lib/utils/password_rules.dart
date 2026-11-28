/// The one set of password rules for every place a password is chosen:
/// sign-up, forgot-password reset and change password. The backend checks
/// the same rules again (accounts/password_rules.py), so keep the two in
/// step.
library;

import 'package:bagsak_ani/localization/l10n.dart';

/// The special characters Firebase Auth's password policy counts as
/// "non-alphanumeric", so a password accepted here is accepted there too.
const String passwordSpecialCharacters = r'''^$*.[]{}()?"!@#%&/\,><':;|_~`=+-''';

const int passwordMinLength = 8;
const int passwordMaxLength = 64;

/// The local part of an email shorter than this is not checked: a one or
/// two letter name would forbid ordinary passwords.
const int _minEmailNameLength = 3;

enum PasswordRule { length, uppercase, lowercase, number, special, noEdgeSpaces, notEmailName }

enum PasswordStrength { weak, fair, strong }

extension PasswordRuleText on PasswordRule {
  /// The checklist line.
  String get label => switch (this) {
        PasswordRule.length => l10n.characters(passwordMinLength, passwordMaxLength),
        PasswordRule.uppercase => l10n.anUppercaseLetterAZ,
        PasswordRule.lowercase => l10n.aLowercaseLetterAZ,
        PasswordRule.number => l10n.aNumber09,
        PasswordRule.special => l10n.aSpecialCharacterEG,
        PasswordRule.noEdgeSpaces => l10n.noSpaceAtTheStartOr,
        PasswordRule.notEmailName => l10n.doesNotContainYourEmailName,
      };
}

extension PasswordStrengthText on PasswordStrength {
  String get label => switch (this) {
        PasswordStrength.weak => l10n.weak,
        PasswordStrength.fair => l10n.fair,
        PasswordStrength.strong => l10n.strong,
      };
}

class PasswordRules {
  PasswordRules._();

  static final RegExp _upper = RegExp(r'[A-Z]');
  static final RegExp _lower = RegExp(r'[a-z]');
  static final RegExp _digit = RegExp(r'[0-9]');

  /// The part of [email] before the `@`, lowercased; null when too short to
  /// check or when there is no email yet.
  static String? emailName(String? email) {
    final value = email?.trim().toLowerCase() ?? '';
    final at = value.indexOf('@');
    final name = at < 0 ? value : value.substring(0, at);
    return name.length >= _minEmailNameLength ? name : null;
  }

  static bool passes(PasswordRule rule, String password, {String? email}) {
    switch (rule) {
      case PasswordRule.length:
        return password.length >= passwordMinLength && password.length <= passwordMaxLength;
      case PasswordRule.uppercase:
        return _upper.hasMatch(password);
      case PasswordRule.lowercase:
        return _lower.hasMatch(password);
      case PasswordRule.number:
        return _digit.hasMatch(password);
      case PasswordRule.special:
        return password.split('').any(passwordSpecialCharacters.contains);
      case PasswordRule.noEdgeSpaces:
        return password.isNotEmpty && password.trim() == password;
      case PasswordRule.notEmailName:
        final name = emailName(email);
        return password.isNotEmpty && (name == null || !password.toLowerCase().contains(name));
    }
  }

  /// Every rule and whether [password] meets it, in checklist order.
  static Map<PasswordRule, bool> check(String password, {String? email}) => {
        for (final rule in PasswordRule.values) rule: passes(rule, password, email: email),
      };

  static bool isValid(String password, {String? email}) =>
      PasswordRule.values.every((rule) => passes(rule, password, email: email));

  /// Weak until every rule passes; then Fair, and Strong from 12 characters.
  static PasswordStrength strength(String password, {String? email}) {
    if (!isValid(password, email: email)) return PasswordStrength.weak;
    return password.length >= 12 ? PasswordStrength.strong : PasswordStrength.fair;
  }

  /// A form validator: the first rule [value] breaks, as a sentence.
  static String? validate(String? value, {String? email}) {
    final password = value ?? '';
    if (password.isEmpty) return l10n.pleaseEnterAPassword;
    if (password.length < passwordMinLength) {
      return l10n.passwordMustBeAtLeastCharacters(passwordMinLength);
    }
    if (password.length > passwordMaxLength) {
      return l10n.passwordMustBeAtMostCharacters(passwordMaxLength);
    }
    if (!passes(PasswordRule.uppercase, password)) return l10n.passwordMustContainAnUppercaseLetter;
    if (!passes(PasswordRule.lowercase, password)) return l10n.passwordMustContainALowercaseLetter;
    if (!passes(PasswordRule.number, password)) return l10n.passwordMustContainANumber;
    if (!passes(PasswordRule.special, password)) return l10n.passwordMustContainASpecialCharacter;
    if (!passes(PasswordRule.noEdgeSpaces, password)) {
      return l10n.passwordMustNotStartOrEnd;
    }
    if (!passes(PasswordRule.notEmailName, password, email: email)) {
      return l10n.passwordMustNotContainYourEmail;
    }
    return null;
  }

  /// A form validator for the "confirm password" field.
  static String? validateConfirmation(String? value, String password) {
    if (value == null || value.isEmpty) return l10n.pleaseConfirmYourPassword;
    if (value != password) return l10n.passwordsDoNotMatch;
    return null;
  }
}
