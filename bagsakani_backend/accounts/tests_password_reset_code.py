"""
Forgot password with an emailed 6-digit code, end to end through the real
endpoints: request -> verify -> confirm -> log in with the new password.

Firebase Admin is never contacted (its helpers are mocked). Runs on the
in-memory SQLite test DB.
"""
import logging
from datetime import timedelta
from unittest import mock

from django.core import mail
from django.utils import timezone
from rest_framework import status
from rest_framework.test import APITestCase
from rest_framework_simplejwt.tokens import RefreshToken

from accounts.models import EmailVerificationCode, User
from accounts.tests_rate_limiting import THROTTLE_ON, RateLimitTestMixin
from accounts.verification_fixtures import last_emailed_code

OLD = 'Harvest#2026x'
NEW = 'Palay#2027new'
REQUEST = '/api/auth/password-reset/request/'
VERIFY = '/api/auth/password-reset/verify/'
CONFIRM = '/api/auth/password-reset/confirm/'
LOGIN = '/api/auth/login/'
REFRESH = '/api/auth/token/refresh/'
ME = '/api/users/me/'


class _PasswordResetMixin:
    email = 'ana@example.com'

    def setUp(self):
        super().setUp()
        self.user = User.objects.create_user(
            email=self.email, name='Ana Reyes', password=OLD, is_verified=True,
        )

    def request_code(self, email=None):
        return self.client.post(REQUEST, {'email': email or self.email}, format='json')

    def verify(self, code, email=None):
        return self.client.post(VERIFY, {'email': email or self.email, 'code': code}, format='json')

    def confirm(self, token, password=NEW, confirm=None, email=None):
        return self.client.post(CONFIRM, {
            'email': email or self.email, 'reset_token': token,
            'new_password': password,
            'new_password_confirm': password if confirm is None else confirm,
        }, format='json')

    def reset_token(self):
        self.assertEqual(self.request_code().status_code, 200)
        verified = self.verify(last_emailed_code(self.email))
        self.assertEqual(verified.status_code, 200, verified.data)
        return verified.data['reset_token']

    def login(self, password):
        return self.client.post(LOGIN, {'email': self.email, 'password': password}, format='json')


class PasswordResetFlowTests(_PasswordResetMixin, APITestCase):

    def test_full_flow_for_an_account_not_linked_to_firebase(self):
        with mock.patch('accounts.firebase_auth.sync_unlinked_firebase_password') as sync:
            response = self.confirm(self.reset_token())
        self.assertEqual(response.status_code, 200, response.data)
        self.assertEqual(response.data['message'], 'Your password has been reset successfully.')
        self.assertNotIn('access', response.data)  # not logged in automatically

        self.assertIn(self.login(OLD).status_code, (400, 401))
        self.assertEqual(self.login(NEW).status_code, 200)
        # Same account, same id, hashed password.
        self.assertEqual(User.objects.filter(email__iexact=self.email).count(), 1)
        user = User.objects.get(email=self.email)
        self.assertEqual(user.pk, self.user.pk)
        self.assertNotEqual(user.password, NEW)
        self.assertTrue(user.password.startswith(('pbkdf2', 'argon2', 'bcrypt', 'md5', 'scrypt')))
        # A same-email Firebase account left by an unfinished link is kept in step.
        sync.assert_called_once()
        self.assertEqual(sync.call_args.args[:2], (self.email, NEW))

    def test_linked_account_changes_the_firebase_password(self):
        User.objects.filter(pk=self.user.pk).update(firebase_uid='fb-ana')
        token = self.reset_token()
        with mock.patch('accounts.firebase_auth.reset_firebase_password') as reset, \
                mock.patch('accounts.firebase_auth.mark_firebase_email_verified'):
            response = self.confirm(token)
        self.assertEqual(response.status_code, 200, response.data)
        reset.assert_called_once_with('fb-ana', NEW)
        user = User.objects.get(pk=self.user.pk)
        self.assertEqual(user.firebase_uid, 'fb-ana')  # still the same link
        self.assertFalse(user.has_usable_password())  # Firebase holds it

    def test_firebase_failure_keeps_the_reset_usable(self):
        from accounts.firebase_auth import FirebaseAuthUnavailable

        User.objects.filter(pk=self.user.pk).update(firebase_uid='fb-ana')
        token = self.reset_token()
        with mock.patch('accounts.firebase_auth.reset_firebase_password',
                        side_effect=FirebaseAuthUnavailable('x')):
            failed = self.confirm(token)
        self.assertEqual(failed.status_code, 503)
        self.assertEqual(failed.data['error_code'], 'PASSWORD_RESET_FAILED')
        self.assertIsNone(User.objects.get(pk=self.user.pk).sessions_revoked_at)
        with mock.patch('accounts.firebase_auth.reset_firebase_password'), \
                mock.patch('accounts.firebase_auth.mark_firebase_email_verified'):
            self.assertEqual(self.confirm(token).status_code, 200)

    def test_unknown_email_answers_like_a_known_one_and_nothing_is_sent(self):
        known = self.request_code()
        unknown = self.request_code('nobody@example.com')
        self.assertEqual(unknown.status_code, status.HTTP_200_OK)
        self.assertEqual(unknown.data, known.data)
        self.assertEqual(len(mail.outbox), 1)  # only the real account's
        self.assertNotIn('error_code', unknown.data)

    def test_disabled_account_is_treated_as_unknown(self):
        User.objects.filter(pk=self.user.pk).update(is_active=False)
        self.assertEqual(self.request_code().status_code, 200)
        self.assertEqual(len(mail.outbox), 0)

    def test_invalid_email_format(self):
        self.assertEqual(self.request_code('not-an-email').status_code, 400)

    def test_email_is_matched_case_insensitively(self):
        self.assertEqual(self.request_code('  ANA@Example.com ').status_code, 200)
        self.assertEqual(mail.outbox[-1].to, [self.email])

    def test_email_says_what_it_is_and_never_returns_the_code(self):
        response = self.request_code()
        self.assertEqual(response.status_code, 200)
        code = last_emailed_code(self.email)
        self.assertNotIn(code, str(response.data))
        message = mail.outbox[-1]
        self.assertIn('password reset', message.subject.lower())
        self.assertIn('10 minutes', message.body)
        self.assertIn('did not ask to reset your password', message.body)
        verified = self.verify(code)
        self.assertNotIn(code, str(verified.data))
        # Only a hash is stored.
        row = EmailVerificationCode.objects.get(email=self.email, purpose='PASSWORD_RESET')
        self.assertNotIn(code, row.code_hash)

    def test_code_and_password_never_logged(self):
        with self.assertLogs(level=logging.DEBUG) as logs:
            logging.getLogger('accounts').debug('marker')
            token = self.reset_token()
            code = mail.outbox[-1].body
            self.confirm(token)
        joined = '\n'.join(logs.output)
        self.assertNotIn(NEW, joined)
        self.assertNotIn(last_emailed_code(self.email), joined)
        del code

    def test_wrong_code_counts_attempts_then_locks(self):
        self.request_code()
        right = last_emailed_code(self.email)
        wrong = '000000' if right != '000000' else '111111'
        first = self.verify(wrong)
        self.assertEqual(first.status_code, 400)
        self.assertEqual(first.data['error_code'], 'INVALID_CODE')
        self.assertEqual(first.data['attempts_remaining'], 4)
        for _ in range(4):
            last = self.verify(wrong)
        self.assertEqual(last.status_code, 429)
        self.assertEqual(last.data['error_code'], 'TOO_MANY_ATTEMPTS')
        # Even the right code is refused now.
        self.assertEqual(self.verify(right).data['error_code'], 'TOO_MANY_ATTEMPTS')

    def test_expired_code_is_refused(self):
        self.request_code()
        EmailVerificationCode.objects.filter(email=self.email).update(
            expires_at=timezone.now() - timedelta(seconds=1))
        response = self.verify(last_emailed_code(self.email))
        self.assertEqual(response.status_code, 400)
        self.assertEqual(response.data['error_code'], 'CODE_EXPIRED')

    def test_code_is_single_use(self):
        self.request_code()
        code = last_emailed_code(self.email)
        self.assertEqual(self.verify(code).status_code, 200)
        self.assertEqual(self.verify(code).data['error_code'], 'INVALID_CODE')

    def test_code_belongs_to_its_email_and_purpose(self):
        other = User.objects.create_user(email='ben@example.com', name='Ben', password=OLD, is_verified=True)
        self.request_code()
        code = last_emailed_code(self.email)
        self.assertEqual(self.verify(code, email=other.email).data['error_code'], 'INVALID_CODE')
        # A sign-up code for the same address is not a reset code either.
        from accounts.email_codes import Purpose, issue_code
        signup = issue_code('carl@example.com', Purpose.REGISTER)
        self.assertEqual(self.verify(signup, email='carl@example.com').data['error_code'], 'INVALID_CODE')

    def test_new_code_replaces_the_old_one(self):
        self.request_code()
        first = last_emailed_code(self.email)
        EmailVerificationCode.objects.filter(email=self.email).update(issued_at=timezone.now())
        with mock.patch('accounts.email_codes.claim_send_slot', return_value=0):
            self.request_code()
        second = last_emailed_code(self.email)
        if first != second:
            self.assertEqual(self.verify(first).data['error_code'], 'INVALID_CODE')
        self.assertEqual(self.verify(second).status_code, 200)

    def test_reset_token_is_single_use(self):
        token = self.reset_token()
        with mock.patch('accounts.firebase_auth.sync_unlinked_firebase_password'):
            self.assertEqual(self.confirm(token).status_code, 200)
            again = self.confirm(token, password='Another#2028pw')
        self.assertEqual(again.status_code, 400)
        self.assertEqual(again.data['error_code'], 'RESET_SESSION_EXPIRED')
        self.assertEqual(self.login(NEW).status_code, 200)

    def test_reset_token_is_bound_to_its_email(self):
        User.objects.create_user(email='ben@example.com', name='Ben', password=OLD, is_verified=True)
        token = self.reset_token()
        response = self.confirm(token, email='ben@example.com')
        self.assertEqual(response.data['error_code'], 'RESET_SESSION_EXPIRED')

    def test_forged_or_expired_token_is_refused(self):
        self.assertEqual(self.confirm('forged').data['error_code'], 'RESET_SESSION_EXPIRED')
        token = self.reset_token()
        with self.settings(PASSWORD_RESET_PROOF_LIFETIME=-1):
            self.assertEqual(self.confirm(token).data['error_code'], 'RESET_SESSION_EXPIRED')

    def test_a_later_code_does_not_revive_an_older_token(self):
        token = self.reset_token()
        with mock.patch('accounts.email_codes.claim_send_slot', return_value=0):
            self.request_code()
        self.verify(last_emailed_code(self.email))
        self.assertEqual(self.confirm(token).data['error_code'], 'RESET_SESSION_EXPIRED')

    def test_password_rules(self):
        token = self.reset_token()
        mismatch = self.confirm(token, confirm='Different#2027x')
        self.assertEqual(mismatch.data['error_code'], 'PASSWORDS_DO_NOT_MATCH')
        # What the app blocks is refused here too, should the app be bypassed.
        for weak in ('Sh#rt1', 'onlyletters', '1234567890', 'password123',
                     'Palay2027new', 'palay#2027new', 'PALAY#2027NEW', 'Palay#new',
                     ' Palay#2027new', 'Palay#2027new ', 'Ana#2027Reyes',
                     'Ab#1' + 'x' * 61):
            response = self.confirm(token, password=weak)
            self.assertEqual(response.status_code, 400, weak)
            self.assertEqual(response.data['error_code'], 'WEAK_PASSWORD', weak)
        empty = self.confirm(token, password='', confirm='')
        self.assertEqual(empty.status_code, 400)
        # None of those spent the token.
        with mock.patch('accounts.firebase_auth.sync_unlinked_firebase_password'):
            self.assertEqual(self.confirm(token).status_code, 200)

    def test_reset_verifies_a_pending_account(self):
        User.objects.filter(pk=self.user.pk).update(is_verified=False)
        with mock.patch('accounts.firebase_auth.sync_unlinked_firebase_password'):
            self.confirm(self.reset_token())
        self.assertTrue(User.objects.get(pk=self.user.pk).is_verified)
        self.assertEqual(self.login(NEW).status_code, 200)

    def test_existing_sessions_are_signed_out(self):
        refresh = RefreshToken.for_user(self.user)
        refresh['iat'] = int(timezone.now().timestamp()) - 60
        access = refresh.access_token
        access['iat'] = refresh['iat']
        self.client.credentials(HTTP_AUTHORIZATION=f'Bearer {access}')
        self.assertEqual(self.client.get(ME).status_code, 200)
        self.client.credentials()

        with mock.patch('accounts.firebase_auth.sync_unlinked_firebase_password'):
            self.confirm(self.reset_token())

        self.client.credentials(HTTP_AUTHORIZATION=f'Bearer {access}')
        self.assertEqual(self.client.get(ME).status_code, 401)
        self.client.credentials()
        self.assertEqual(self.client.post(REFRESH, {'refresh': str(refresh)}, format='json').status_code, 401)

        # A login after the reset works as usual, refresh included.
        tokens = self.login(NEW).data
        self.client.credentials(HTTP_AUTHORIZATION=f"Bearer {tokens['access']}")
        self.assertEqual(self.client.get(ME).status_code, 200)
        self.client.credentials()
        self.assertEqual(self.client.post(REFRESH, {'refresh': tokens['refresh']}, format='json').status_code, 200)

    def test_account_data_is_kept(self):
        before = User.objects.filter(pk=self.user.pk).values('id', 'name', 'email', 'role', 'created_at').get()
        with mock.patch('accounts.firebase_auth.sync_unlinked_firebase_password'):
            self.confirm(self.reset_token())
        after = User.objects.filter(pk=self.user.pk).values('id', 'name', 'email', 'role', 'created_at').get()
        self.assertEqual(before, after)


@THROTTLE_ON
class PasswordResetRateLimitTests(_PasswordResetMixin, RateLimitTestMixin, APITestCase):

    def test_resend_cooldown(self):
        self.assertEqual(self.request_code().status_code, 200)
        again = self.request_code()
        self.assertEqual(again.status_code, 429)
        self.assertEqual(again.data['error_code'], 'RESEND_COOLDOWN')
        self.assertGreater(again.data['retry_after'], 0)
        self.assertEqual(len(mail.outbox), 1)

    def test_unknown_email_has_the_same_resend_cooldown(self):
        self.assertEqual(self.request_code('nobody@example.com').status_code, 200)
        again = self.request_code('nobody@example.com')
        self.assertEqual(again.status_code, 429)
        self.assertEqual(again.data['error_code'], 'RESEND_COOLDOWN')
        self.assertEqual(len(mail.outbox), 0)

    def test_resends_per_email_are_limited(self):
        with mock.patch('accounts.email_codes.claim_send_slot', return_value=0):
            for _ in range(5):
                self.assertEqual(self.request_code().status_code, 200)
            self.assertEqual(self.request_code().status_code, 429)

    def test_verification_attempts_are_limited_per_client(self):
        self.request_code()
        statuses = []
        for _ in range(25):
            with mock.patch('accounts.email_codes.claim_send_slot', return_value=0):
                statuses.append(self.verify('999999').status_code)
        self.assertIn(429, statuses)
        self.assertEqual(statuses[-1], 429)
