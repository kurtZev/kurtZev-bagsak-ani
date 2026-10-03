"""
Mobile number helpers and one-time codes for the seller verification.

Same rules as the email codes in accounts.email_codes: 6 random digits from
`secrets`, only a keyed HMAC is stored (bound to the verification and the
number), they expire, are spent after one correct entry, lock after
SELLER_OTP_MAX_ATTEMPTS wrong entries, and a new one can be requested only
after SELLER_OTP_RESEND_COOLDOWN.
"""
import re
import secrets

from django.utils.crypto import constant_time_compare, salted_hmac

CODE_LENGTH = 6
_CODE_SALT = 'seller_verification.otp.code'
_NUMBER_SALT = 'seller_verification.mobile_number'
_ID_NUMBER_SALT = 'seller_verification.id_number'

# Philippine mobile numbers: 09XXXXXXXXX, 9XXXXXXXXX, 639XXXXXXXXX, +639XXXXXXXXX.
_PH_MOBILE = re.compile(r'^(?:\+?63|0)?(9\d{9})$')


def normalize_ph_mobile(value):
    """'+639171234567' for any accepted spelling; None when it is not a PH mobile number."""
    digits = re.sub(r'[\s\-().]', '', str(value or ''))
    match = _PH_MOBILE.match(digits)
    return f'+63{match.group(1)}' if match else None


def generate_code():
    return f'{secrets.randbelow(10 ** CODE_LENGTH):0{CODE_LENGTH}d}'


def hash_code(verification_id, number, code):
    return salted_hmac(_CODE_SALT, f'{verification_id}:{number}:{code}', algorithm='sha256').hexdigest()


def code_matches(stored_hash, verification_id, number, code):
    code = str(code or '').strip()
    if not stored_hash or not re.fullmatch(rf'\d{{{CODE_LENGTH}}}', code):
        return False
    return constant_time_compare(stored_hash, hash_code(verification_id, number, code))


def hash_mobile_number(number):
    return salted_hmac(_NUMBER_SALT, number, algorithm='sha256').hexdigest()


def normalize_id_number(value):
    return re.sub(r'[^0-9A-Za-z]', '', str(value or '')).upper()


def hash_id_number(country, provider_type, number):
    return salted_hmac(_ID_NUMBER_SALT, f'{country}:{provider_type}:{number}', algorithm='sha256').hexdigest()
