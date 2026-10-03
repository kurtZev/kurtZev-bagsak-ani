"""
SMS delivery for seller mobile-number codes.

BagsakAni had no SMS gateway before this feature (email goes through Brevo,
sign-in through Firebase), so delivery is a small pluggable backend chosen
with SMS_BACKEND:

  console    development only: prints the message to the server console.
             Refused when DEBUG is off, so a code can never reach a
             production log.
  semaphore  Semaphore (https://semaphore.co), a Philippine SMS gateway:
             POST https://api.semaphore.co/api/v4/otp, which takes our own
             code and is not rate limited on their side.
  disabled   no SMS; the mobile step answers "not available".

The message text and the code are never logged.
"""
import logging

import requests
from django.conf import settings

logger = logging.getLogger('seller_verification.sms')

SEMAPHORE_OTP_URL = 'https://api.semaphore.co/api/v4/otp'


class SMSError(Exception):
    pass


class SMSNotConfigured(SMSError):
    pass


def _backend():
    return (getattr(settings, 'SMS_BACKEND', '') or 'disabled').strip().lower()


def is_available():
    backend = _backend()
    if backend == 'console':
        return bool(settings.DEBUG)
    if backend == 'semaphore':
        return bool(getattr(settings, 'SEMAPHORE_API_KEY', ''))
    return False


def _message(lifetime_minutes):
    # Semaphore replaces {otp}; the console backend fills it in itself.
    return (
        'Your BagsakAni seller verification code is {otp}. '
        f'It expires in {lifetime_minutes} minutes. Never share this code with anyone.'
    )


def send_verification_code(number_e164, code, lifetime_minutes):
    """Sends ``code`` to ``number_e164`` (+639XXXXXXXXX). Raises SMSError on failure."""
    if not is_available():
        raise SMSNotConfigured(_backend())

    backend = _backend()
    message = _message(lifetime_minutes)
    if backend == 'console':
        print(f'[SMS to {number_e164}] {message.replace("{otp}", code)}')
        return

    payload = {
        'apikey': settings.SEMAPHORE_API_KEY,
        # Semaphore takes 63XXXXXXXXXX without the plus sign.
        'number': number_e164.lstrip('+'),
        'message': message,
        'code': code,
    }
    if getattr(settings, 'SEMAPHORE_SENDER_NAME', ''):
        payload['sendername'] = settings.SEMAPHORE_SENDER_NAME
    try:
        response = requests.post(SEMAPHORE_OTP_URL, data=payload, timeout=settings.SMS_TIMEOUT_SECONDS)
    except requests.RequestException as exc:
        logger.warning('SMS gateway unreachable (%s).', type(exc).__name__)
        raise SMSError('unreachable') from exc

    if response.status_code != 200:
        logger.warning('SMS gateway refused the message: HTTP %s', response.status_code)
        raise SMSError(str(response.status_code))
    try:
        body = response.json()
    except ValueError:
        body = None
    # Success is a list of queued messages; the body (it echoes the code) is
    # not logged.
    if not isinstance(body, list) or not body:
        logger.warning('SMS gateway answered without a queued message.')
        raise SMSError('not_queued')
    status = str(body[0].get('status', '')).lower() if isinstance(body[0], dict) else ''
    if status in ('failed', 'refunded'):
        logger.warning('SMS gateway reported the message as %s.', status)
        raise SMSError(status)
