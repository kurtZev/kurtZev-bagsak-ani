"""
The BagsakAni password rules, checked by Django wherever a password is
chosen (sign-up, forgot-password reset, password change) through
AUTH_PASSWORD_VALIDATORS. The app checks the same rules as the user types
(lib/utils/password_rules.dart); keep the two in step.

The special characters are the ones Firebase Auth's password policy counts
as non-alphanumeric, so a password accepted here is accepted there too.
"""
import re

from django.core.exceptions import ValidationError

MIN_LENGTH = 8
MAX_LENGTH = 64
SPECIAL_CHARACTERS = '^$*.[]{}()?"!@#%&/\\,><\':;|_~`=+-'

# An email name shorter than this is not checked: one or two letters would
# forbid ordinary passwords.
MIN_EMAIL_NAME_LENGTH = 3


def email_name(email):
    name = (email or '').strip().lower().split('@', 1)[0]
    return name if len(name) >= MIN_EMAIL_NAME_LENGTH else None


def password_problems(password, email=None):
    """Every rule ``password`` breaks, as sentences, in the app's order."""
    problems = []
    if len(password) < MIN_LENGTH:
        problems.append(f'Password must be at least {MIN_LENGTH} characters.')
    if len(password) > MAX_LENGTH:
        problems.append(f'Password must be at most {MAX_LENGTH} characters.')
    if not re.search(r'[A-Z]', password):
        problems.append('Password must contain an uppercase letter.')
    if not re.search(r'[a-z]', password):
        problems.append('Password must contain a lowercase letter.')
    if not re.search(r'[0-9]', password):
        problems.append('Password must contain a number.')
    if not any(ch in SPECIAL_CHARACTERS for ch in password):
        problems.append('Password must contain a special character.')
    if password != password.strip():
        problems.append('Password must not start or end with a space.')
    name = email_name(email)
    if name and name in password.lower():
        problems.append('Password must not contain your email name.')
    return problems


class BagsakAniPasswordValidator:
    """Django password validator for the rules above."""

    def validate(self, password, user=None):
        problems = password_problems(password, getattr(user, 'email', None))
        if problems:
            raise ValidationError(problems, code='password_rules')

    def get_help_text(self):
        return (
            f'Your password must be {MIN_LENGTH}-{MAX_LENGTH} characters with an uppercase letter, '
            'a lowercase letter, a number and a special character, must not start or end with a '
            'space, and must not contain your email name.'
        )
