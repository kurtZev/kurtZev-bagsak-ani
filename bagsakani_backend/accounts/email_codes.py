"""
One-time email codes: proof that the person in the app can read an inbox.

Used three ways, with the same rules:
* sign-up (REGISTER) -- before an account exists; a verified code becomes a
  short-lived proof token that /api/auth/register/ and
  /api/auth/firebase/register/ require.
* existing accounts whose email is not verified (LOGIN) -- a verified code
  marks the account verified, after which login works.
* forgot password (PASSWORD_RESET) -- a verified code becomes a short-lived,
  single-use proof that /api/auth/password-reset/confirm/ requires.

Rules
* 6 random digits from `secrets`; only an HMAC of the code (keyed with
  SECRET_KEY and bound to the address and purpose) is stored.
* Expires after EMAIL_CODE_LIFETIME; spent after one correct entry; locked
  after EMAIL_CODE_MAX_ATTEMPTS wrong entries until a new code is sent.
* A new code replaces the previous one; at most one per
  EMAIL_CODE_RESEND_COOLDOWN per address, whether or not the address has an
  account, so the cooldown reveals nothing.
* The code is never returned by the API or logged.
"""
import hashlib
import logging
import math
import secrets
from datetime import timedelta

from django.conf import settings
from django.core import signing
from django.core.cache import caches
from django.db import transaction
from django.utils import timezone
from django.utils.crypto import constant_time_compare, salted_hmac
from rest_framework.exceptions import APIException

from config import throttling
from .models import EmailVerificationCode

logger = logging.getLogger(__name__)

Purpose = EmailVerificationCode.Purpose

CODE_LENGTH = 6
_HASH_SALT = 'accounts.email_codes.code'
_PROOF_SALT = 'accounts.email_codes.registration_proof'
_RESET_PROOF_SALT = 'accounts.email_codes.password_reset_proof'


def code_lifetime():
    return settings.EMAIL_CODE_LIFETIME


def resend_cooldown():
    return settings.EMAIL_CODE_RESEND_COOLDOWN


def normalize(email):
    return (email or '').strip().lower()


# ---------------------------------------------------------------------------
# Errors. Each carries an error_code the app acts on and a message safe to show.
# ---------------------------------------------------------------------------

class EmailCodeError(APIException):
    status_code = 400
    error_code = 'INVALID_CODE'
    message = 'That code is not correct. Please check it and try again.'

    def __init__(self, **extra):
        super().__init__()
        # Assigned directly so numbers stay numbers in the JSON (DRF would
        # turn every value into a string).
        self.detail = {'detail': self.message, 'error_code': self.error_code, **extra}


class InvalidCode(EmailCodeError):
    pass


class ExpiredCode(EmailCodeError):
    error_code = 'CODE_EXPIRED'
    message = 'This code has expired. Please request a new one.'


class TooManyAttempts(EmailCodeError):
    status_code = 429
    error_code = 'TOO_MANY_ATTEMPTS'
    message = 'Too many incorrect attempts. Please request a new code.'


class ResendCooldown(EmailCodeError):
    status_code = 429
    error_code = 'RESEND_COOLDOWN'

    def __init__(self, retry_after):
        self.message = f'Please wait {retry_after} seconds before requesting another code.'
        super().__init__(retry_after=retry_after)


class EmailDeliveryFailed(EmailCodeError):
    status_code = 503
    error_code = 'EMAIL_DELIVERY_FAILED'
    message = 'We could not send the email right now. Please try again in a few minutes.'


class RegistrationProofInvalid(EmailCodeError):
    error_code = 'EMAIL_VERIFICATION_REQUIRED'
    message = 'Please verify your email address before creating your account.'


# ---------------------------------------------------------------------------
# Codes
# ---------------------------------------------------------------------------

def _generate_code():
    return f'{secrets.randbelow(10 ** CODE_LENGTH):0{CODE_LENGTH}d}'


def _hash_code(email, purpose, code):
    return salted_hmac(_HASH_SALT, f'{purpose}:{email}:{code}', algorithm='sha256').hexdigest()


def _cooldown_key(email, purpose):
    digest = hashlib.sha256(normalize(email).encode('utf-8')).hexdigest()
    return f'email_code_cooldown:{purpose}:{digest}'


def claim_send_slot(email, purpose):
    """
    Starts the resend cooldown for this address. Returns 0 when a code may be
    sent now, otherwise the seconds left. Uses the shared rate-limit cache;
    if that is down, sending is allowed (the endpoint throttles still apply).
    """
    cooldown = resend_cooldown()
    if cooldown <= 0:
        return 0
    key = _cooldown_key(email, purpose)
    now = throttling._now()
    try:
        cache = caches['throttle']
        if cache.add(key, now + cooldown, timeout=cooldown):
            return 0
        held = cache.get(key)
        # The stored deadline decides, not the cache's own expiry, which
        # may lag behind (e.g. the database cache culls lazily).
        if held is None or held <= now:
            cache.set(key, now + cooldown, timeout=cooldown)
            return 0
    except Exception:  # noqa: BLE001 -- never block sign-in on the cache
        logger.exception('Email code cooldown cache unavailable; allowing send.')
        return 0
    return max(1, math.ceil(held - now))


def release_send_slot(email, purpose):
    """Lets the user retry at once after a send that failed."""
    try:
        caches['throttle'].delete(_cooldown_key(email, purpose))
    except Exception:  # noqa: BLE001
        pass


def issue_code(email, purpose):
    """
    Creates a new code for the address, replacing (and so invalidating) any
    previous one, and returns it. The caller emails it; nothing else may see it.
    """
    email = normalize(email)
    code = _generate_code()
    now = timezone.now()
    EmailVerificationCode.objects.update_or_create(
        email=email,
        purpose=purpose,
        defaults={
            'code_hash': _hash_code(email, purpose, code),
            'attempts': 0,
            'issued_at': now,
            'expires_at': now + timedelta(seconds=code_lifetime()),
            'verified_at': None,
        },
    )
    return code


def discard_code(email, purpose):
    EmailVerificationCode.objects.filter(email=normalize(email), purpose=purpose).delete()


def check_code(email, purpose, code):
    """
    Spends the code if it is right and returns its row; otherwise raises
    InvalidCode, ExpiredCode or TooManyAttempts. An unknown address answers
    exactly like a wrong code.
    """
    email = normalize(email)
    code = (code or '').strip()
    max_attempts = settings.EMAIL_CODE_MAX_ATTEMPTS

    with transaction.atomic():
        row = (
            EmailVerificationCode.objects.select_for_update()
            .filter(email=email, purpose=purpose)
            .first()
        )
        if row is None or row.verified_at is not None or not row.code_hash:
            raise InvalidCode()
        if row.attempts >= max_attempts:
            raise TooManyAttempts()
        if row.expires_at <= timezone.now():
            raise ExpiredCode()

        expected = row.code_hash
        if not (code.isdigit() and len(code) == CODE_LENGTH
                and constant_time_compare(_hash_code(email, purpose, code), expected)):
            row.attempts += 1
            row.save(update_fields=['attempts'])
            remaining = max_attempts - row.attempts
            if remaining <= 0:
                # Committed with the transaction; the exception is raised after.
                exc = TooManyAttempts()
            else:
                exc = InvalidCode(attempts_remaining=remaining)
        else:
            exc = None
            row.verified_at = timezone.now()
            row.code_hash = ''  # single use
            row.save(update_fields=['verified_at', 'code_hash'])

    if exc is not None:
        raise exc
    return row


# ---------------------------------------------------------------------------
# Sign-up proof
# ---------------------------------------------------------------------------

def make_registration_proof(row):
    """Signed, short-lived proof that `row.email` was verified for sign-up."""
    return signing.dumps({'id': row.pk, 'e': row.email}, salt=_PROOF_SALT, compress=True)


def _proof_row(token, email):
    try:
        data = signing.loads(
            token or '', salt=_PROOF_SALT, max_age=settings.EMAIL_REGISTRATION_PROOF_LIFETIME,
        )
    except signing.BadSignature:  # includes SignatureExpired
        return None
    if not isinstance(data, dict) or data.get('e') != normalize(email):
        return None
    return (
        EmailVerificationCode.objects
        .filter(pk=data.get('id'), email=normalize(email), purpose=Purpose.REGISTER,
                verified_at__isnull=False)
        .first()
    )


def check_registration_proof(token, email):
    """Raises RegistrationProofInvalid unless `token` proves `email` and is unused."""
    if _proof_row(token, email) is None:
        raise RegistrationProofInvalid()


def consume_registration_proof(token, email):
    """
    Spends the proof; call inside the transaction that creates the account,
    so a failed sign-up leaves it usable and a second sign-up cannot reuse it.
    """
    row = _proof_row(token, email)
    if row is None or not EmailVerificationCode.objects.filter(pk=row.pk).delete()[0]:
        raise RegistrationProofInvalid()


# ---------------------------------------------------------------------------
# Password-reset proof
# ---------------------------------------------------------------------------

class PasswordResetProofInvalid(EmailCodeError):
    error_code = 'RESET_SESSION_EXPIRED'
    message = 'This password reset has expired. Please request a new code.'


def make_password_reset_proof(row, user):
    """
    Signed, short-lived proof that `row.email` was verified to reset `user`'s
    password. Bound to this verification (its time), so a later code for the
    same address does not revive it.
    """
    return signing.dumps(
        {'id': row.pk, 'e': row.email, 'u': user.pk, 'v': row.verified_at.isoformat()},
        salt=_RESET_PROOF_SALT, compress=True,
    )


def consume_password_reset_proof(token, email):
    """
    Spends the proof and returns the user id it was issued for. Call inside
    the transaction that changes the password, so a failed change leaves it
    usable and it can never be used twice. Raises PasswordResetProofInvalid.
    """
    email = normalize(email)
    try:
        data = signing.loads(
            token or '', salt=_RESET_PROOF_SALT, max_age=settings.PASSWORD_RESET_PROOF_LIFETIME,
        )
    except signing.BadSignature:  # includes SignatureExpired
        raise PasswordResetProofInvalid()
    if not isinstance(data, dict) or data.get('e') != email:
        raise PasswordResetProofInvalid()
    row = (
        EmailVerificationCode.objects.select_for_update()
        .filter(pk=data.get('id'), email=email, purpose=Purpose.PASSWORD_RESET,
                verified_at__isnull=False)
        .first()
    )
    if row is None or row.verified_at.isoformat() != data.get('v'):
        raise PasswordResetProofInvalid()
    row.delete()
    return data.get('u')


# ---------------------------------------------------------------------------
# Sending
# ---------------------------------------------------------------------------

def send_code(email, purpose, name=None):
    """
    Issues a code and emails it, respecting the cooldown. Raises
    ResendCooldown or EmailDeliveryFailed.
    """
    from .emails import send_verification_code_email

    wait = claim_send_slot(email, purpose)
    if wait:
        raise ResendCooldown(wait)
    code = issue_code(email, purpose)
    if not send_verification_code_email(normalize(email), code, purpose, name=name):
        discard_code(email, purpose)
        release_send_slot(email, purpose)
        raise EmailDeliveryFailed()
