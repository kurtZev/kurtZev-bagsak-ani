import json
import logging
import urllib.error
import urllib.request
from email.utils import parseaddr

from django.conf import settings
from django.core.mail.backends.base import BaseEmailBackend

logger = logging.getLogger(__name__)


class BrevoEmailBackend(BaseEmailBackend):
    """
    Delivers Django's transactional email through Brevo's HTTPS API.

    Render's free tier blocks outbound SMTP ports (25/465/587); HTTPS on 443
    is allowed. Brevo only delivers mail: authentication (passwords,
    sessions, verification and password-reset emails) stays with Firebase.

    Enable with EMAIL_BACKEND=accounts.email_backends.BrevoEmailBackend and
    BREVO_API_KEY. DEFAULT_FROM_EMAIL must be a sender verified in Brevo.
    """

    api_url = 'https://api.brevo.com/v3/smtp/email'

    def send_messages(self, email_messages):
        sent = 0
        for message in email_messages:
            try:
                self._send(message)
                sent += 1
            except Exception as e:
                # Never the message body: it can hold codes or tokens.
                logger.error('Brevo email send failed: %s', e)
                if not self.fail_silently:
                    raise
        return sent

    def _send(self, message):
        api_key = getattr(settings, 'BREVO_API_KEY', '')
        if not api_key:
            raise RuntimeError('BREVO_API_KEY is not set.')

        sender_name, sender_email = parseaddr(message.from_email or settings.DEFAULT_FROM_EMAIL)
        sender = {'email': sender_email}
        if sender_name:
            sender['name'] = sender_name

        payload = {
            'sender': sender,
            'to': [{'email': parseaddr(r)[1]} for r in message.to],
            'subject': message.subject,
            'textContent': message.body,
        }
        if message.cc:
            payload['cc'] = [{'email': parseaddr(r)[1]} for r in message.cc]
        if message.bcc:
            payload['bcc'] = [{'email': parseaddr(r)[1]} for r in message.bcc]
        if message.reply_to:
            payload['replyTo'] = {'email': parseaddr(message.reply_to[0])[1]}
        for content, mimetype in getattr(message, 'alternatives', None) or []:
            if mimetype == 'text/html':
                payload['htmlContent'] = content

        request = urllib.request.Request(
            self.api_url,
            data=json.dumps(payload).encode('utf-8'),
            headers={
                'api-key': api_key,
                'accept': 'application/json',
                'content-type': 'application/json',
            },
            method='POST',
        )
        try:
            with urllib.request.urlopen(request, timeout=settings.EMAIL_TIMEOUT) as response:
                response.read()
        except urllib.error.HTTPError as e:
            # Brevo's error body names the cause (e.g. unverified sender, bad
            # key); it never echoes the message content.
            detail = e.read().decode('utf-8', 'replace')[:300]
            raise RuntimeError(f'Brevo API returned {e.code}: {detail}') from None
