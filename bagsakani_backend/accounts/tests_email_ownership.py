"""
Email uniqueness and email-ownership verification, end to end through the
real endpoints:

* sign-up through Firebase: account created unverified -> Firebase
  verification link -> verified Firebase token -> session
* sign-up by code: send-code -> verify-code -> register (legacy and Firebase)
* existing accounts: unverified login -> refused (no email from Django; the
  app sends Firebase's link) -> verified -> login
* the code rules: hashed, expiring, single use, attempt limit, cooldown
* direct API calls cannot skip any step

Firebase Admin is never contacted. Runs on the in-memory SQLite test DB.
"""
import logging
from unittest import mock

from django.core import mail
from django.db import IntegrityError, transaction
from django.test import override_settings
from rest_framework import status
from rest_framework.test import APITestCase

from accounts.email_codes import Purpose, issue_code
from accounts.models import EmailVerificationCode, User
from accounts.tests_firebase_auth import claims
from accounts.tests_rate_limiting import THROTTLE_ON, RateLimitTestMixin
from accounts.verification_fixtures import (
    direct_registration_proof,
    last_emailed_code,
    registration_proof,
)
from sellers.models import SellerProfile

PASSWORD = 'Harvest2026x'
SEND = '/api/auth/register/send-code/'
VERIFY = '/api/auth/register/verify-code/'
REGISTER = '/api/auth/register/'
FIREBASE_REGISTER = '/api/auth/firebase/register/'
LOGIN = '/api/auth/login/'
RESEND = '/api/auth/resend-verification/'
VERIFY_EMAIL = '/api/auth/verify-email/'


def form(email, **extra):
    return {
        'name': 'Ana Reyes', 'email': email, 'password': PASSWORD,
        'password_confirm': PASSWORD, 'role': 'BUYER', **extra,
    }


class _CapturedLogs(logging.Handler):
    def __init__(self):
        super().__init__(level=logging.DEBUG)
        self.messages = []

    def emit(self, record):
        self.messages.append(record.getMessage())


# ---------------------------------------------------------------------------
# Sign-up
# ---------------------------------------------------------------------------

class NewEmailSignUpTests(APITestCase):
    """Register -> email is new -> code -> verify -> account created -> login."""

    def test_full_flow_with_the_password_endpoint(self):
        sent = self.client.post(SEND, {'email': 'Ana@Example.com'}, format='json')
        self.assertEqual(sent.status_code, status.HTTP_200_OK, sent.data)
        self.assertEqual(sent.data['expires_in'], 600)
        self.assertEqual(sent.data['resend_cooldown'], 60)
        # Nothing exists yet.
        self.assertFalse(User.objects.filter(email__iexact='ana@example.com').exists())
        self.assertEqual(mail.outbox[0].to, ['ana@example.com'])

        code = last_emailed_code('ana@example.com')
        self.assertNotIn(code, str(sent.data))
        self.assertNotIn(code, mail.outbox[0].subject)

        verified = self.client.post(VERIFY, {'email': 'ana@example.com', 'code': code}, format='json')
        self.assertEqual(verified.status_code, status.HTTP_200_OK, verified.data)
        self.assertNotIn(code, str(verified.data))
        self.assertFalse(User.objects.filter(email__iexact='ana@example.com').exists())

        created = self.client.post(REGISTER, form(
            'ana@example.com', email_verification_token=verified.data['email_verification_token'],
        ), format='json')
        self.assertEqual(created.status_code, status.HTTP_201_CREATED, created.data)
        self.assertTrue(created.data['user']['is_verified'])

        login = self.client.post(LOGIN, {'email': 'ana@example.com', 'password': PASSWORD}, format='json')
        self.assertEqual(login.status_code, status.HTTP_200_OK, login.data)
        self.assertIn('access', login.data)

    def test_full_flow_with_the_firebase_endpoint(self):
        proof = registration_proof(self.client, 'ana@example.com')
        with mock.patch('accounts.firebase_auth.create_firebase_user', return_value='ana-uid') as create:
            created = self.client.post(FIREBASE_REGISTER, form(
                'ana@example.com', role='SELLER', email_verification_token=proof,
            ), format='json')
        self.assertEqual(created.status_code, status.HTTP_201_CREATED, created.data)
        self.assertTrue(create.call_args.kwargs['email_verified'])
        user = User.objects.get(email='ana@example.com')
        self.assertTrue(user.is_verified)
        self.assertEqual(user.role, User.Role.SELLER)

        # Even an ID token issued before Firebase saw the flag logs in: Django
        # already knows the email is proven.
        with mock.patch('accounts.firebase_auth.verify_firebase_id_token',
                        return_value=claims(uid='ana-uid', email='ana@example.com', verified=False)):
            login = self.client.post('/api/auth/firebase/', {'id_token': 'tok'}, format='json')
        self.assertEqual(login.status_code, status.HTTP_200_OK, login.data)
        self.assertEqual(login.data['user']['id'], user.id)

    def test_invalid_email_is_refused_before_sending(self):
        for bad in ('not-an-email', 'ana@', '', '   '):
            res = self.client.post(SEND, {'email': bad}, format='json')
            self.assertEqual(res.status_code, status.HTTP_400_BAD_REQUEST, bad)
            self.assertIn('email', res.data)
        self.assertEqual(mail.outbox, [])


class ExistingEmailSignUpTests(APITestCase):
    """Register -> email exists -> blocked -> Login / Forgot password."""

    def setUp(self):
        self.user = User.objects.create_user(email='juan@example.com', name='Juan', password=PASSWORD,
                                             is_verified=True)

    def test_registered_email_is_refused_in_any_letter_case(self):
        for email in ('juan@example.com', 'JUAN@Example.COM', '  juan@example.com '):
            res = self.client.post(SEND, {'email': email}, format='json')
            self.assertEqual(res.status_code, status.HTTP_409_CONFLICT, email)
            self.assertEqual(res.data['error_code'], 'EMAIL_ALREADY_REGISTERED')
            self.assertEqual(
                res.data['detail'], 'This email is already registered. Please log in or use a different email.',
            )
        self.assertEqual(mail.outbox, [])
        self.assertFalse(EmailVerificationCode.objects.exists())

    def test_verify_step_refuses_a_registered_email_too(self):
        issue_code('juan@example.com', Purpose.REGISTER)
        res = self.client.post(VERIFY, {'email': 'juan@example.com', 'code': '123456'}, format='json')
        self.assertEqual(res.status_code, status.HTTP_409_CONFLICT)

    def test_register_endpoints_refuse_a_duplicate_even_with_a_proof(self):
        # A proof obtained just before someone else took the address.
        proof = direct_registration_proof('JUAN@example.com'.lower())
        for url, expected in ((REGISTER, status.HTTP_400_BAD_REQUEST),
                              (FIREBASE_REGISTER, status.HTTP_409_CONFLICT)):
            for extra in ({'email_verification_token': proof}, {}):
                with mock.patch('accounts.firebase_auth.create_firebase_user') as create:
                    res = self.client.post(url, form('Juan@Example.com', **extra), format='json')
                if url == REGISTER and not extra:
                    continue  # refused for the missing proof instead
                self.assertEqual(res.status_code, expected, url)
                self.assertIn('already registered', str(res.data))
                create.assert_not_called()
        self.assertEqual(User.objects.filter(email__iexact='juan@example.com').count(), 1)

    def test_database_refuses_case_variants(self):
        with self.assertRaises(IntegrityError), transaction.atomic():
            User.objects.create(email='JUAN@EXAMPLE.COM', name='Copy')
        # Bypassing save() normalisation, the constraint still holds.
        with self.assertRaises(IntegrityError), transaction.atomic():
            User.objects.bulk_create([User(email='Juan@Example.com', name='Copy')])
        self.assertEqual(User.objects.filter(email__iexact='juan@example.com').count(), 1)


class RegistrationBypassTests(APITestCase):
    """
    Calling the register endpoints directly never skips the email proof: the
    legacy endpoint needs a code proof; the Firebase one without a proof only
    creates an unverified account that gets no session until the Firebase
    verification link was opened.
    """

    def setUp(self):
        create = mock.patch('accounts.firebase_auth.create_firebase_user', return_value='uid')
        self.create_firebase = create.start()
        self.addCleanup(create.stop)

    def assert_refused(self, body):
        for url in (REGISTER, FIREBASE_REGISTER):
            res = self.client.post(url, body, format='json')
            self.assertEqual(res.status_code, status.HTTP_400_BAD_REQUEST, (url, res.data))
        self.create_firebase.assert_not_called()
        self.assertFalse(User.objects.filter(email='ana@example.com').exists())

    def assert_pending_without_session(self, body):
        legacy = self.client.post(REGISTER, body, format='json')
        self.assertEqual(legacy.status_code, status.HTTP_400_BAD_REQUEST, legacy.data)
        res = self.client.post(FIREBASE_REGISTER, body, format='json')
        self.assertEqual(res.status_code, status.HTTP_201_CREATED, res.data)
        self.assertNotIn('access', res.data)
        user = User.objects.get(email='ana@example.com')
        self.assertFalse(user.is_verified)
        # Its Firebase token is not verified yet: no session.
        with mock.patch('accounts.firebase_auth.verify_firebase_id_token',
                        return_value=claims(uid='uid', email='ana@example.com', verified=False)):
            login = self.client.post('/api/auth/firebase/', {'id_token': 'tok'}, format='json')
        self.assertEqual(login.status_code, status.HTTP_403_FORBIDDEN)
        self.assertEqual(login.data['error_code'], 'EMAIL_NOT_VERIFIED')
        self.assertNotIn('access', login.data)

    def test_no_proof(self):
        self.assert_pending_without_session(form('ana@example.com'))

    def test_forged_proof(self):
        self.assert_refused(form('ana@example.com', email_verification_token='eyJpZCI6MSwiZSI6ImFuYSJ9:fake'))

    def test_proof_for_another_email(self):
        self.assert_refused(form('ana@example.com',
                                 email_verification_token=direct_registration_proof('eve@example.com')))

    def test_code_sent_but_never_verified(self):
        issue_code('ana@example.com', Purpose.REGISTER)
        self.assert_pending_without_session(form('ana@example.com'))

    @override_settings(EMAIL_REGISTRATION_PROOF_LIFETIME=-1)
    def test_expired_proof(self):
        self.assert_refused(form('ana@example.com',
                                 email_verification_token=direct_registration_proof('ana@example.com')))

    def test_proof_is_single_use(self):
        proof = direct_registration_proof('ana@example.com')
        self.assertEqual(
            self.client.post(REGISTER, form('ana@example.com', email_verification_token=proof),
                             format='json').status_code,
            status.HTTP_201_CREATED,
        )
        User.objects.filter(email='ana@example.com').delete()
        self.assert_refused(form('ana@example.com', email_verification_token=proof))

    def test_new_code_invalidates_an_unused_proof(self):
        proof = direct_registration_proof('ana@example.com')
        issue_code('ana@example.com', Purpose.REGISTER)  # e.g. "resend" afterwards
        self.assert_refused(form('ana@example.com', email_verification_token=proof))

    def test_form_errors_keep_the_proof_usable(self):
        proof = direct_registration_proof('ana@example.com')
        bad = self.client.post(REGISTER, form('ana@example.com', password_confirm='Other2026x',
                                              email_verification_token=proof), format='json')
        self.assertEqual(bad.status_code, status.HTTP_400_BAD_REQUEST)
        good = self.client.post(REGISTER, form('ana@example.com', email_verification_token=proof),
                                format='json')
        self.assertEqual(good.status_code, status.HTTP_201_CREATED, good.data)


# ---------------------------------------------------------------------------
# The code itself
# ---------------------------------------------------------------------------

class VerificationCodeRuleTests(APITestCase):

    def send(self, email='ana@example.com'):
        res = self.client.post(SEND, {'email': email}, format='json')
        self.assertEqual(res.status_code, status.HTTP_200_OK, res.data)
        return last_emailed_code(email)

    def verify(self, code, email='ana@example.com'):
        return self.client.post(VERIFY, {'email': email, 'code': code}, format='json')

    @staticmethod
    def wrong(code):
        return f'{(int(code) + 1) % 1000000:06d}'

    def test_only_a_hash_is_stored(self):
        code = self.send()
        row = EmailVerificationCode.objects.get(email='ana@example.com')
        self.assertNotIn(code, str(EmailVerificationCode.objects.filter(pk=row.pk).values().first()))
        self.assertEqual(len(row.code_hash), 64)

    def test_codes_are_six_random_digits(self):
        codes = set()
        for _ in range(20):
            code = issue_code('ana@example.com', Purpose.REGISTER)
            self.assertRegex(code, r'^\d{6}$')
            codes.add(code)
        self.assertGreater(len(codes), 15)

    def test_wrong_code_reports_remaining_attempts(self):
        code = self.send()
        res = self.verify(self.wrong(code))
        self.assertEqual(res.status_code, status.HTTP_400_BAD_REQUEST)
        self.assertEqual(res.data['error_code'], 'INVALID_CODE')
        self.assertEqual(res.data['attempts_remaining'], 4)
        self.assertNotIn('email_verification_token', res.data)

    def test_attempt_limit_locks_the_code(self):
        code = self.send()
        for _ in range(4):
            self.verify(self.wrong(code))
        fifth = self.verify(self.wrong(code))
        self.assertEqual(fifth.status_code, status.HTTP_429_TOO_MANY_REQUESTS)
        self.assertEqual(fifth.data['error_code'], 'TOO_MANY_ATTEMPTS')
        # Even the right code no longer works; a new one is needed.
        locked = self.verify(code)
        self.assertEqual(locked.data['error_code'], 'TOO_MANY_ATTEMPTS')
        fresh = self.send()
        self.assertEqual(self.verify(fresh).status_code, status.HTTP_200_OK)

    def test_expired_code(self):
        code = self.send()
        EmailVerificationCode.objects.update(expires_at=EmailVerificationCode.objects.get().issued_at)
        res = self.verify(code)
        self.assertEqual(res.status_code, status.HTTP_400_BAD_REQUEST)
        self.assertEqual(res.data['error_code'], 'CODE_EXPIRED')

    def test_code_is_single_use(self):
        code = self.send()
        self.assertEqual(self.verify(code).status_code, status.HTTP_200_OK)
        again = self.verify(code)
        self.assertEqual(again.status_code, status.HTTP_400_BAD_REQUEST)
        self.assertEqual(again.data['error_code'], 'INVALID_CODE')

    def test_resend_replaces_the_previous_code(self):
        first = self.send()
        second = self.send()
        if first != second:
            self.assertEqual(self.verify(first).data['error_code'], 'INVALID_CODE')
        self.assertEqual(self.verify(second).status_code, status.HTTP_200_OK)

    def test_code_is_bound_to_its_email_and_purpose(self):
        code = self.send('ana@example.com')
        self.assertEqual(self.verify(code, email='eve@example.com').data['error_code'], 'INVALID_CODE')
        user = User.objects.create_user(email='maria@example.com', name='Maria', password=PASSWORD)
        login_code = issue_code(user.email, Purpose.LOGIN)
        # A login code cannot be used for sign-up and vice versa.
        res = self.client.post(VERIFY_EMAIL, {'email': 'ana@example.com', 'code': code}, format='json')
        self.assertEqual(res.data['error_code'], 'INVALID_CODE')
        self.assertEqual(self.verify(login_code, email='maria@example.com').status_code,
                         status.HTTP_409_CONFLICT)

    def test_malformed_codes_count_as_wrong(self):
        self.send()
        for bad in ('', 'abcdef', '12345', '1234567', '12 345'):
            res = self.verify(bad)
            self.assertEqual(res.status_code, status.HTTP_400_BAD_REQUEST, bad)

    def test_email_delivery_failure_is_reported_and_leaves_no_code(self):
        with mock.patch('accounts.emails.send_mail', side_effect=OSError('smtp down')):
            res = self.client.post(SEND, {'email': 'ana@example.com'}, format='json')
        self.assertEqual(res.status_code, status.HTTP_503_SERVICE_UNAVAILABLE)
        self.assertEqual(res.data['error_code'], 'EMAIL_DELIVERY_FAILED')
        self.assertFalse(EmailVerificationCode.objects.exists())
        # Retrying works at once.
        self.send()

    def test_code_never_reaches_the_logs(self):
        handler = _CapturedLogs()
        root = logging.getLogger()
        root.addHandler(handler)
        old_level = root.level
        root.setLevel(logging.DEBUG)
        try:
            code = self.send()
            self.verify(self.wrong(code))
            self.verify(code)
            with mock.patch('accounts.emails.send_mail', side_effect=OSError(f'smtp said {code}')):
                self.client.post(SEND, {'email': 'other@example.com'}, format='json')
        finally:
            root.removeHandler(handler)
            root.setLevel(old_level)
        self.assertFalse([m for m in handler.messages if code in m])


@THROTTLE_ON
class ResendCooldownTests(RateLimitTestMixin, APITestCase):

    def test_second_code_within_the_cooldown_is_refused(self):
        self.assertEqual(self.client.post(SEND, {'email': 'ana@example.com'}, format='json').status_code, 200)
        res = self.client.post(SEND, {'email': 'ana@example.com'}, format='json')
        self.assertEqual(res.status_code, status.HTTP_429_TOO_MANY_REQUESTS)
        self.assertEqual(res.data['error_code'], 'RESEND_COOLDOWN')
        self.assertEqual(res.data['retry_after'], 60)
        self.assertEqual(len(mail.outbox), 1)

        self.advance(30)
        self.assertEqual(self.client.post(SEND, {'email': 'ana@example.com'}, format='json')
                         .data['retry_after'], 30)
        self.advance(31)
        self.assertEqual(self.client.post(SEND, {'email': 'ana@example.com'}, format='json').status_code, 200)
        self.assertEqual(len(mail.outbox), 2)

    def test_cooldown_is_per_address(self):
        self.client.post(SEND, {'email': 'ana@example.com'}, format='json')
        self.assertEqual(self.client.post(SEND, {'email': 'eve@example.com'}, format='json').status_code, 200)

    def test_failed_delivery_does_not_start_the_cooldown(self):
        with mock.patch('accounts.emails.send_mail', side_effect=OSError('smtp down')):
            self.client.post(SEND, {'email': 'ana@example.com'}, format='json')
        self.assertEqual(self.client.post(SEND, {'email': 'ana@example.com'}, format='json').status_code, 200)

    def test_login_sends_no_code_email(self):
        # Unverified logins are answered by the Firebase link in the app, so
        # repeated attempts never make Django send mail.
        User.objects.create_user(email='juan@example.com', name='Juan', password=PASSWORD)
        for _ in range(3):
            res = self.client.post(LOGIN, {'email': 'juan@example.com', 'password': PASSWORD}, format='json')
            self.assertEqual(res.data['error_code'], 'EMAIL_NOT_VERIFIED')
            self.assertEqual(res.data['verification_method'], 'firebase_link')
        self.assertEqual(mail.outbox, [])


# ---------------------------------------------------------------------------
# Existing accounts
# ---------------------------------------------------------------------------

class UnverifiedExistingAccountTests(APITestCase):
    """Login -> credentials valid -> email not verified -> proven -> login succeeds."""

    def setUp(self):
        # An account from before this change, with data that must survive.
        self.user = User.objects.create_user(
            email='juan@example.com', name='Juan', password=PASSWORD, role=User.Role.SELLER,
        )
        self.shop = SellerProfile.objects.create(user=self.user, shop_name='Juan Farm')
        self.shop.approve()

    def login(self, password=PASSWORD):
        return self.client.post(LOGIN, {'email': 'juan@example.com', 'password': password}, format='json')

    def test_login_waits_for_verification_then_succeeds(self):
        refused = self.login()
        self.assertEqual(refused.status_code, status.HTTP_403_FORBIDDEN)
        self.assertEqual(refused.data['error_code'], 'EMAIL_NOT_VERIFIED')
        self.assertEqual(refused.data['verification_method'], 'firebase_link')
        self.assertNotIn('access', refused.data)
        self.assertNotIn('refresh', refused.data)
        self.assertEqual(mail.outbox, [])

        # A code still works where email delivery is available.
        self.client.post(RESEND, {'email': 'juan@example.com'}, format='json')
        code = last_emailed_code('juan@example.com')
        verified = self.client.post(VERIFY_EMAIL, {'email': 'JUAN@example.com', 'code': code}, format='json')
        self.assertEqual(verified.status_code, status.HTTP_200_OK, verified.data)
        self.assertTrue(verified.data['user']['is_verified'])
        self.assertNotIn('access', verified.data)  # verifying is not a login

        login = self.login()
        self.assertEqual(login.status_code, status.HTTP_200_OK, login.data)
        # Same account, role, shop and password as before.
        self.assertEqual(login.data['user']['id'], self.user.id)
        self.assertEqual(login.data['user']['role'], 'SELLER')
        self.assertTrue(login.data['user']['is_seller'])
        self.user.refresh_from_db()
        self.assertTrue(self.user.check_password(PASSWORD))
        self.assertEqual(SellerProfile.objects.get(user=self.user).pk, self.shop.pk)

    def test_wrong_password_reveals_nothing_and_sends_nothing(self):
        wrong = self.login(password='Wrong2026x')
        ghost = self.client.post(LOGIN, {'email': 'ghost@example.com', 'password': 'Wrong2026x'}, format='json')
        self.assertEqual(wrong.status_code, status.HTTP_400_BAD_REQUEST)
        self.assertEqual(wrong.data, ghost.data)
        self.assertEqual(mail.outbox, [])

    def test_resend_then_verify(self):
        res = self.client.post(RESEND, {'email': 'juan@example.com'}, format='json')
        self.assertEqual(res.status_code, status.HTTP_200_OK)
        self.client.post(VERIFY_EMAIL, {'email': 'juan@example.com',
                                        'code': last_emailed_code('juan@example.com')}, format='json')
        self.assertEqual(self.login().status_code, status.HTTP_200_OK)

    def test_resend_answers_the_same_for_every_address(self):
        User.objects.create_user(email='done@example.com', name='Done', password=PASSWORD, is_verified=True)
        answers = {
            email: self.client.post(RESEND, {'email': email}, format='json')
            for email in ('juan@example.com', 'done@example.com', 'ghost@example.com')
        }
        self.assertEqual({r.status_code for r in answers.values()}, {200})
        self.assertEqual(len({str(r.data) for r in answers.values()}), 1)
        self.assertEqual([m.to for m in mail.outbox], [['juan@example.com']])

    def test_unknown_email_answers_like_a_wrong_code(self):
        res = self.client.post(VERIFY_EMAIL, {'email': 'ghost@example.com', 'code': '123456'}, format='json')
        self.assertEqual(res.status_code, status.HTTP_400_BAD_REQUEST)
        self.assertEqual(res.data['error_code'], 'INVALID_CODE')

    def test_code_for_an_account_verified_meanwhile(self):
        self.client.post(RESEND, {'email': 'juan@example.com'}, format='json')
        code = last_emailed_code('juan@example.com')
        User.objects.filter(pk=self.user.pk).update(is_verified=True)
        res = self.client.post(VERIFY_EMAIL, {'email': 'juan@example.com', 'code': code}, format='json')
        self.assertEqual(res.status_code, status.HTTP_200_OK)
        self.assertIs(res.data['already_verified'], True)

    def test_existing_refresh_token_keeps_working(self):
        # Sessions issued before this change continue; the next login verifies.
        from rest_framework_simplejwt.tokens import RefreshToken
        refresh = str(RefreshToken.for_user(self.user))
        res = self.client.post('/api/auth/token/refresh/', {'refresh': refresh}, format='json')
        self.assertEqual(res.status_code, status.HTTP_200_OK)

    def test_firebase_linked_account_waits_for_the_link(self):
        User.objects.filter(pk=self.user.pk).update(firebase_uid='juan-uid')
        with mock.patch('accounts.firebase_auth.verify_firebase_id_token',
                        return_value=claims(uid='juan-uid', email='juan@example.com', verified=False)):
            refused = self.client.post('/api/auth/firebase/', {'id_token': 'tok'}, format='json')
        self.assertEqual(refused.status_code, status.HTTP_403_FORBIDDEN)
        self.assertEqual(refused.data['error_code'], 'EMAIL_NOT_VERIFIED')
        self.assertEqual(refused.data['verification_method'], 'firebase_link')
        self.assertNotIn('access', refused.data)
        self.assertEqual(mail.outbox, [])

        # The link was opened: Firebase now reports the email verified.
        with mock.patch('accounts.firebase_auth.verify_firebase_id_token',
                        return_value=claims(uid='juan-uid', email='juan@example.com', verified=True)):
            login = self.client.post('/api/auth/firebase/', {'id_token': 'tok'}, format='json')
        self.assertEqual(login.status_code, status.HTTP_200_OK, login.data)
        self.assertEqual(login.data['user']['id'], self.user.id)
        self.user.refresh_from_db()
        self.assertTrue(self.user.is_verified)

    def test_firebase_linked_account_can_still_use_a_code(self):
        User.objects.filter(pk=self.user.pk).update(firebase_uid='juan-uid')
        self.client.post(RESEND, {'email': 'juan@example.com'}, format='json')
        with mock.patch('accounts.firebase_auth.verify_firebase_id_token',
                        return_value=claims(uid='juan-uid', email='juan@example.com', verified=False)):
            with mock.patch('accounts.firebase_auth.mark_firebase_email_verified') as sync:
                self.client.post(VERIFY_EMAIL, {'email': 'juan@example.com',
                                                'code': last_emailed_code('juan@example.com')}, format='json')
            sync.assert_called_once_with('juan-uid', 'juan@example.com')

            login = self.client.post('/api/auth/firebase/', {'id_token': 'tok'}, format='json')
        self.assertEqual(login.status_code, status.HTTP_200_OK, login.data)
        self.assertEqual(login.data['user']['id'], self.user.id)

    def test_verified_firebase_email_counts_as_proof(self):
        User.objects.filter(pk=self.user.pk).update(firebase_uid='juan-uid')
        with mock.patch('accounts.firebase_auth.verify_firebase_id_token',
                        return_value=claims(uid='juan-uid', email='juan@example.com', verified=True)):
            login = self.client.post('/api/auth/firebase/', {'id_token': 'tok'}, format='json')
        self.assertEqual(login.status_code, status.HTTP_200_OK)
        self.user.refresh_from_db()
        self.assertTrue(self.user.is_verified)
        self.assertEqual(mail.outbox, [])

    def test_login_never_waits_on_smtp(self):
        # Render blocks SMTP; the login answer must not depend on it.
        with mock.patch('accounts.emails.send_mail', side_effect=OSError('smtp down')) as send:
            res = self.login()
        self.assertEqual(res.status_code, status.HTTP_403_FORBIDDEN)
        self.assertEqual(res.data['error_code'], 'EMAIL_NOT_VERIFIED')
        send.assert_not_called()


class VerifiedExistingAccountTests(APITestCase):
    """Login -> credentials valid -> email verified -> login succeeds."""

    def test_normal_login(self):
        User.objects.create_user(email='maria@example.com', name='Maria', password=PASSWORD, is_verified=True)
        res = self.client.post(LOGIN, {'email': 'Maria@Example.com', 'password': PASSWORD}, format='json')
        self.assertEqual(res.status_code, status.HTTP_200_OK)
        self.assertIn('access', res.data)
        self.assertEqual(mail.outbox, [])

    def test_admins_are_verified(self):
        User.objects.create_superuser(email='admin@example.com', name='Admin', password=PASSWORD)
        res = self.client.post(LOGIN, {'email': 'admin@example.com', 'password': PASSWORD}, format='json')
        self.assertEqual(res.status_code, status.HTTP_200_OK)


class EmailChangeTests(APITestCase):

    def test_changing_a_verified_email_requires_verifying_again(self):
        user = User.objects.create_user(email='maria@example.com', name='Maria', password=PASSWORD,
                                        is_verified=True)
        user = User.objects.get(pk=user.pk)
        user.email = 'Maria.New@Example.com'
        user.save(update_fields=['email'])
        user.refresh_from_db()
        self.assertEqual(user.email, 'maria.new@example.com')
        self.assertFalse(user.is_verified)

    def test_other_saves_keep_the_verification(self):
        user = User.objects.create_user(email='maria@example.com', name='Maria', password=PASSWORD,
                                        is_verified=True)
        user = User.objects.get(pk=user.pk)
        user.name = 'Maria S.'
        user.save()
        user.refresh_from_db()
        self.assertTrue(user.is_verified)

    def test_email_cannot_be_changed_through_the_profile_api(self):
        user = User.objects.create_user(email='maria@example.com', name='Maria', password=PASSWORD,
                                        is_verified=True)
        from rest_framework_simplejwt.tokens import RefreshToken
        self.client.credentials(HTTP_AUTHORIZATION=f'Bearer {RefreshToken.for_user(user).access_token}')
        self.client.patch('/api/users/me/', {'email': 'eve@example.com', 'is_verified': True}, format='json')
        user.refresh_from_db()
        self.assertEqual(user.email, 'maria@example.com')


# ---------------------------------------------------------------------------
# Pending (unverified) accounts at sign-up
# ---------------------------------------------------------------------------

class PendingAccountSignUpTests(APITestCase):
    """
    An unverified account must not lock its email for good, and must not be
    taken over by whoever types the same address: sign-up says the account
    is waiting for verification, and only its password (resend/check) or
    the inbox (Firebase password reset) can continue it.
    """

    def setUp(self):
        self.pending = User.objects.create_user(
            email='ana@example.com', name='Ana', password=None, firebase_uid='ana-uid', role=User.Role.SELLER,
        )
        create = mock.patch('accounts.firebase_auth.create_firebase_user', return_value='other-uid')
        self.create_firebase = create.start()
        self.addCleanup(create.stop)
        adopt = mock.patch('accounts.firebase_auth.adopt_firebase_user', return_value='other-uid')
        self.adopt_firebase = adopt.start()
        self.addCleanup(adopt.stop)

    def assert_untouched(self):
        self.assertEqual(User.objects.filter(email__iexact='ana@example.com').count(), 1)
        user = User.objects.get(pk=self.pending.pk)
        self.assertEqual(user.firebase_uid, 'ana-uid')
        self.assertEqual(user.name, 'Ana')
        self.assertEqual(user.role, User.Role.SELLER)
        self.assertEqual(user.account_status, User.PENDING_VERIFICATION)
        self.create_firebase.assert_not_called()
        self.adopt_firebase.assert_not_called()

    def test_states(self):
        self.assertEqual(self.pending.account_status, User.PENDING_VERIFICATION)
        active = User.objects.create_user(email='a@example.com', name='A', password=PASSWORD, is_verified=True)
        self.assertEqual(active.account_status, User.ACTIVE)
        active.is_active = False
        self.assertEqual(active.account_status, User.DISABLED)

    def test_sign_up_is_told_the_account_is_waiting_for_verification(self):
        for url, body in (('/api/auth/check-email/', {'email': 'ANA@example.com'}),
                          (SEND, {'email': 'ana@example.com'}),
                          (FIREBASE_REGISTER, form('Ana@Example.com'))):
            res = self.client.post(url, body, format='json')
            self.assertEqual(res.status_code, status.HTTP_409_CONFLICT, url)
            self.assertEqual(res.data['error_code'], 'EMAIL_PENDING_VERIFICATION', url)
            self.assertEqual(res.data['detail'], 'An account using this email is waiting for verification.')
            self.assertEqual(set(res.data), {'detail', 'error_code'}, 'nothing else about the account')
        self.assertEqual(mail.outbox, [])
        self.assert_untouched()

    def test_a_second_person_cannot_take_over_by_registering_again(self):
        res = self.client.post(FIREBASE_REGISTER, form('ana@example.com', name='Mallory', role='BUYER'),
                               format='json')
        self.assertEqual(res.status_code, status.HTTP_409_CONFLICT, res.data)
        self.assert_untouched()

    def test_pending_account_gets_no_session(self):
        with mock.patch('accounts.firebase_auth.verify_firebase_id_token',
                        return_value=claims(uid='ana-uid', email='ana@example.com', verified=False)):
            res = self.client.post('/api/auth/firebase/', {'id_token': 'tok'}, format='json')
        self.assertEqual(res.status_code, status.HTTP_403_FORBIDDEN)
        self.assertNotIn('access', res.data)
        legacy = User.objects.create_user(email='old@example.com', name='Old', password=PASSWORD)
        res = self.client.post(LOGIN, {'email': legacy.email, 'password': PASSWORD}, format='json')
        self.assertEqual(res.status_code, status.HTTP_403_FORBIDDEN)
        self.assertNotIn('access', res.data)

    def test_verifying_the_email_activates_the_same_account(self):
        with mock.patch('accounts.firebase_auth.verify_firebase_id_token',
                        return_value=claims(uid='ana-uid', email='ana@example.com', verified=True)):
            res = self.client.post('/api/auth/firebase/', {'id_token': 'tok'}, format='json')
        self.assertEqual(res.status_code, status.HTTP_200_OK, res.data)
        self.assertEqual(res.data['user']['id'], self.pending.pk)
        self.assertEqual(res.data['user']['role'], User.Role.SELLER)
        self.assertEqual(User.objects.get(pk=self.pending.pk).account_status, User.ACTIVE)

    def test_active_and_disabled_accounts_answer_already_registered(self):
        User.objects.filter(pk=self.pending.pk).update(is_verified=True)
        res = self.client.post('/api/auth/check-email/', {'email': 'ana@example.com'}, format='json')
        self.assertEqual(res.data['error_code'], 'EMAIL_ALREADY_REGISTERED')
        User.objects.filter(pk=self.pending.pk).update(is_active=False)
        res = self.client.post('/api/auth/check-email/', {'email': 'ana@example.com'}, format='json')
        self.assertEqual(res.status_code, status.HTTP_409_CONFLICT)
        self.assertEqual(res.data['error_code'], 'EMAIL_ALREADY_REGISTERED', 'disabled is not revealed')
