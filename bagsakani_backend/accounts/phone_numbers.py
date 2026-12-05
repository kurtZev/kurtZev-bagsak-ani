"""
Philippine mobile numbers, stored in one format only: E.164, +639XXXXXXXXX.

Accepted spellings: 09XXXXXXXXX, 9XXXXXXXXX, 639XXXXXXXXX, +639XXXXXXXXX,
with or without spaces, dashes, dots or brackets.
"""
import re

_PH_MOBILE = re.compile(r'^(?:\+?63|0)?(9\d{9})$')


def normalize_ph_mobile(value):
    """'+639171234567' for any accepted spelling; None when it is not a PH mobile number."""
    digits = re.sub(r'[\s\-().]', '', str(value or ''))
    match = _PH_MOBILE.match(digits)
    return f'+63{match.group(1)}' if match else None


def mask_ph_mobile(number):
    """'+63 9•• ••• 4567' -- enough for the owner to recognise, nothing more."""
    normalized = normalize_ph_mobile(number)
    return f'+63 9•• ••• {normalized[-4:]}' if normalized else ''
