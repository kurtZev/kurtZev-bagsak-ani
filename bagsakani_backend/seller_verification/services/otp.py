"""
Keyed hashes for the seller verification's duplicate check: the same ID
number or verified mobile number on two accounts. The values themselves are
never stored in these columns.

The mobile-number code itself is sent and checked by Firebase Phone
Authentication (see workflow.confirm_mobile); nothing here handles codes.
"""
import re

from django.utils.crypto import salted_hmac

from accounts.phone_numbers import normalize_ph_mobile  # noqa: F401 -- kept importable from here

_NUMBER_SALT = 'seller_verification.mobile_number'
_ID_NUMBER_SALT = 'seller_verification.id_number'


def hash_mobile_number(number):
    return salted_hmac(_NUMBER_SALT, number, algorithm='sha256').hexdigest()


def normalize_id_number(value):
    return re.sub(r'[^0-9A-Za-z]', '', str(value or '')).upper()


def hash_id_number(country, provider_type, number):
    return salted_hmac(_ID_NUMBER_SALT, f'{country}:{provider_type}:{number}', algorithm='sha256').hexdigest()
