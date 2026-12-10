"""
The 18+ rule for new accounts.

Every path that creates a User (``/api/auth/register/``,
``/api/auth/firebase/register/``, a first ``/api/auth/firebase/`` or
``/api/auth/supabase/`` login) calls :func:`confirm_adult`: the app shows
"By continuing, you confirm you are 18 or older" and sends
``adult_confirmed: true`` (owner 2026-12-10: no date of birth at sign-up).
Older app builds still send a birth date, which must be 18+.
"""

from datetime import date

from django.utils import timezone
from rest_framework import serializers
from rest_framework.exceptions import APIException

MINIMUM_AGE = 18
UNDERAGE_MESSAGE = 'You must be at least 18 years old to create a BagsakAni account.'


class Underage(APIException):
    """403: the app then blocks sign-up on this device."""
    status_code = 403

    def __init__(self):
        super().__init__({'detail': UNDERAGE_MESSAGE, 'error_code': 'UNDERAGE'})


class BirthDateRequired(APIException):
    """400 for a first Firebase login without a birth date (no sign-up form)."""
    status_code = 400

    def __init__(self):
        super().__init__({
            'detail': 'Please create your account with Sign up in the BagsakAni app.',
            'error_code': 'BIRTH_DATE_REQUIRED',
        })


def age_on(birth_date: date, today: date) -> int:
    had_birthday = (today.month, today.day) >= (birth_date.month, birth_date.day)
    return today.year - birth_date.year - (0 if had_birthday else 1)


def check_birth_date(birth_date: date) -> date:
    """Returns ``birth_date`` when it is plausible and 18+; raises otherwise."""
    today = timezone.localdate()
    if birth_date > today or birth_date.year < 1900:
        raise serializers.ValidationError('Please enter a valid date of birth.')
    if age_on(birth_date, today) < MINIMUM_AGE:
        raise Underage()
    return birth_date


def confirm_adult(attrs, missing_error):
    """The 18+ rule for a new account.

    A birth date (older app builds) must be plausible and 18+; otherwise the
    person must have confirmed they are 18 or older (``adult_confirmed``).
    Returns the birth date to store, or None. Raises ``missing_error`` when
    neither was sent.
    """
    birth_date = attrs.get('birth_date')
    if birth_date:
        try:
            return check_birth_date(birth_date)
        except serializers.ValidationError as err:
            raise serializers.ValidationError({'birth_date': err.detail})
    if attrs.get('adult_confirmed') is True:
        return None
    raise missing_error
