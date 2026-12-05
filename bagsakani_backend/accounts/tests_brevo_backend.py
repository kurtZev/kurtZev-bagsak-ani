"""
Brevo transactional email delivery and the sign-up email check. Brevo is
never contacted: the HTTPS call is patched.
"""
import io
import json
import urllib.error
from unittest import mock

from django.core import mail
from django.test import SimpleTestCase, override_settings
from rest_framework import status
from rest_framework.test import APITestCase

from accounts.emails import send_verification_code_email
from accounts.models import User
from accounts.tests_rate_limiting import THROTTLE_ON, RateLimitTestMixin

BREVO = 'accounts.email_backends.BrevoEmailBackend'
URLOPEN = 'accounts.email_backends.urllib.request.urlopen'


def _ok():
    response = mock.MagicMock()
    response.__enter__.return_value.read.return_value = b'{"messageId": "x"}'
    return response


@override_settings(
    EMAIL_BACKEND=BREVO,
    BREVO_API_KEY='test-key',
    DEFAULT_FROM_EMAIL='BagSakAni <sender@example.com>',
)
class BrevoEmailBackendTests(SimpleTestCase):

    @mock.patch(URLOPEN)
    def test_email_is_posted_to_brevo(self, urlopen):
        urlopen.return_value = _ok()
        self.assertTrue(send_verification_code_email('new@example.com', '123456', 'REGISTER', name='Zev'))

        request = urlopen.call_args.args[0]
        self.assertEqual(request.full_url, 'https://api.brevo.com/v3/smtp/email')
        self.assertEqual(request.get_header('Api-key'), 'test-key')
        payload = json.loads(request.data)
        self.assertEqual(payload['sender'], {'name': 'BagSakAni', 'email': 'sender@example.com'})
        self.assertEqual(payload['to'], [{'email': 'new@example.com'}])
        self.assertIn('123456', payload['textContent'])
        self.assertIn('123456', payload['htmlContent'])

    @mock.patch(URLOPEN)
    def test_brevo_error_is_logged_without_the_content(self, urlopen):
        urlopen.side_effect = urllib.error.HTTPError(
            'https://api.brevo.com/v3/smtp/email', 400, 'Bad Request', {},
            io.BytesIO(b'{"message": "sender not valid"}'))
        with self.assertLogs('accounts.email_backends', 'ERROR') as logs:
            self.assertFalse(send_verification_code_email('new@example.com', '123456', 'REGISTER'))
        self.assertIn('sender not valid', logs.output[0])
        self.assertNotIn('123456', ''.join(logs.output))

    @override_settings(BREVO_API_KEY='')
    @mock.patch(URLOPEN)
    def test_missing_api_key_fails_without_calling_brevo(self, urlopen):
        with self.assertLogs('accounts.email_backends', 'ERROR'):
            self.assertFalse(send_verification_code_email('new@example.com', '123456', 'REGISTER'))
        urlopen.assert_not_called()

    @mock.patch(URLOPEN)
    def test_fail_silently_returns_zero(self, urlopen):
        urlopen.side_effect = urllib.error.URLError('down')
        with self.assertLogs('accounts.email_backends', 'ERROR'):
            self.assertEqual(mail.send_mail('s', 'b', None, ['a@example.com'], fail_silently=True), 0)


class EmailAvailabilityTests(APITestCase):
    URL = '/api/auth/check-email/'

    def test_free_email_is_available(self):
        res = self.client.post(self.URL, {'email': 'new@example.com'}, format='json')
        self.assertEqual(res.status_code, status.HTTP_200_OK)
        self.assertEqual(res.data, {'available': True})
        self.assertEqual(mail.outbox, [])
        self.assertFalse(User.objects.exists(), 'checking creates nothing')

    def test_registered_email_in_any_case_is_refused_without_details(self):
        User.objects.create_user(email='juan@example.com', name='Juan', password='Harvest#2026x', is_verified=True)
        for email in ('juan@example.com', ' JUAN@Example.com '):
            res = self.client.post(self.URL, {'email': email}, format='json')
            self.assertEqual(res.status_code, status.HTTP_409_CONFLICT, email)
            self.assertEqual(res.data['error_code'], 'EMAIL_ALREADY_REGISTERED')
            self.assertEqual(set(res.data), {'detail', 'error_code'}, 'nothing about the account')

    def test_invalid_email_is_refused(self):
        res = self.client.post(self.URL, {'email': 'not-an-email'}, format='json')
        self.assertEqual(res.status_code, status.HTTP_400_BAD_REQUEST)


@THROTTLE_ON
class EmailAvailabilityRateLimitTests(RateLimitTestMixin, APITestCase):

    def test_checks_are_rate_limited_per_address(self):
        for i in range(30):
            res = self.client.post('/api/auth/check-email/', {'email': f'u{i}@example.com'}, format='json')
            self.assertEqual(res.status_code, status.HTTP_200_OK)
        res = self.client.post('/api/auth/check-email/', {'email': 'u99@example.com'}, format='json')
        self.assertEqual(res.status_code, status.HTTP_429_TOO_MANY_REQUESTS)
