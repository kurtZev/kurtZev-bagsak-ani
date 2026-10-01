/// The one set of password rules for every place a password is chosen:
/// sign-up, forgot-password reset and change password. The backend checks
/// the same rules again (accounts/password_rules.py), so keep the two in
/// step.
library;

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
        PasswordRule.length => '$passwordMinLength–$passwordMaxLength characters',
        PasswordRule.uppercase => 'An uppercase letter (A–Z)',
        PasswordRule.lowercase => 'A lowercase letter (a–z)',
        PasswordRule.number => 'A number (0–9)',
        PasswordRule.special => r'A special character (e.g. ! @ # $ %)',
        PasswordRule.noEdgeSpaces => 'No space at the start or end',
        PasswordRule.notEmailName => 'Does not contain your email name',
      };
}

extension PasswordStrengthText on PasswordStrength {
  String get label => switch (this) {
        PasswordStrength.weak => 'Weak',
        PasswordStrength.fair => 'Fair',
        PasswordStrength.strong => 'Strong',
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
    if (password.isEmpty) return 'Please enter a password.';
    if (password.length < passwordMinLength) {
      return 'Password must be at least $passwordMinLength characters.';
    }
    if (password.length > passwordMaxLength) {
      return 'Password must be at most $passwordMaxLength characters.';
    }
    if (!passes(PasswordRule.uppercase, password)) return 'Password must contain an uppercase letter.';
    if (!passes(PasswordRule.lowercase, password)) return 'Password must contain a lowercase letter.';
    if (!passes(PasswordRule.number, password)) return 'Password must contain a number.';
    if (!passes(PasswordRule.special, password)) return 'Password must contain a special character.';
    if (!passes(PasswordRule.noEdgeSpaces, password)) {
      return 'Password must not start or end with a space.';
    }
    if (!passes(PasswordRule.notEmailName, password, email: email)) {
      return 'Password must not contain your email name.';
    }
    return null;
  }

  /// A form validator for the "confirm password" field.
  static String? validateConfirmation(String? value, String password) {
    if (value == null || value.isEmpty) return 'Please confirm your password.';
    if (value != password) return 'Passwords do not match.';
    return null;
  }
}
