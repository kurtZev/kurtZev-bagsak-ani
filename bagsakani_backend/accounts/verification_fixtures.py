"""
Test helpers for the email-code flows. Tests only: reads codes from Django's
test outbox, which is the only place a code ever appears.
"""
import re

from django.core import mail

_CODE_RE = re.compile(r'\b(\d{6})\b')


def last_emailed_code(to):
    """The code in the most recent email sent to ``to``."""
    for message in reversed(mail.outbox):
        if to.lower() in [a.lower() for a in message.to]:
            match = _CODE_RE.search(message.body)
            if match:
                return match.group(1)
    raise AssertionError(f'No verification code was emailed to {to}.')


def registration_proof(client, email):
    """Runs sign-up steps 1-2 and returns the email_verification_token."""
    sent = client.post('/api/auth/register/send-code/', {'email': email}, format='json')
    assert sent.status_code == 200, sent.data
    verified = client.post(
        '/api/auth/register/verify-code/',
        {'email': email, 'code': last_emailed_code(email)},
        format='json',
    )
    assert verified.status_code == 200, verified.data
    return verified.data['email_verification_token']


def direct_registration_proof(email):
    """The same proof without HTTP, for tests that must not spend rate limits."""
    from .email_codes import Purpose, check_code, issue_code, make_registration_proof

    code = issue_code(email, Purpose.REGISTER)
    return make_registration_proof(check_code(email, Purpose.REGISTER, code))
