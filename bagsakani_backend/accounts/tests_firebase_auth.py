"""
Firebase login exchange: POST /api/auth/firebase/.

Firebase itself is never contacted: the helper tests patch the Admin SDK, and
the endpoint tests patch the helper. Runs on the in-memory SQLite test DB.
"""
from datetime import date

from unittest import mock

from django.test import SimpleTestCase
from firebase_admin import auth as fb_auth
from rest_framework import status
from rest_framework.test import APITestCase
from rest_framework_simplejwt.tokens import RefreshToken

from accounts import firebase_auth
from accounts.firebase_auth import (
    FirebaseAuthUnavailable,
    InvalidFirebaseToken,
    verify_firebase_id_token,
)
from accounts.models import User
from accounts.verification_fixtures import last_emailed_code
from accounts.tests_rate_limiting import THROTTLE_ON, RateLimitTestMixin, with_rates

URL = '/api/auth/firebase/'
PASSWORD = 'StrongPassword123!'


def claims(email='juan@example.com', verified=True, **extra):
    return {'uid': 'firebase-uid-1', 'email': email, 'email_verified': verified, **extra}


class VerifyFirebaseIdTokenTests(SimpleTestCase):
    """The helper: reuse of the FCM app, fail-closed, error classification."""

    def setUp(self):
        init = mock.patch('notifications.fcm_service._init_firebase_app', return_value=True)
        self.init = init.start()
        self.addCleanup(init.stop)
        verify = mock.patch('firebase_admin.auth.verify_id_token', return_value=claims())
        self.verify = verify.start()
        self.addCleanup(verify.stop)

    def test_valid_token_returns_claims_and_checks_revocation(self):
        self.assertEqual(verify_firebase_id_token('tok'), claims())
        self.init.assert_called_once()
        self.verify.assert_called_once_with(
            'tok', check_revoked=True, clock_skew_seconds=firebase_auth.CLOCK_SKEW_SECONDS,
        )

    def test_empty_token_is_rejected_without_calling_firebase(self):
        for bad in ('', None, 123):
            with self.assertRaises(InvalidFirebaseToken):
                verify_firebase_id_token(bad)
        self.verify.assert_not_called()

    def test_no_credentials_fails_closed(self):
        self.init.return_value = False
        with mock.patch('firebase_admin._apps', {}):
            with self.assertRaises(FirebaseAuthUnavailable):
                verify_firebase_id_token('tok')
        self.verify.assert_not_called()

    def test_reuses_an_app_that_another_request_just_created(self):
        self.init.return_value = False
        with mock.patch('firebase_admin._apps', {'[DEFAULT]': object()}):
            self.assertEqual(verify_firebase_id_token('tok'), claims())

    def test_client_side_token_problems_are_invalid(self):
        for error in (
            fb_auth.InvalidIdTokenError('bad'),
            fb_auth.ExpiredIdTokenError('expired', cause=None),
            fb_auth.RevokedIdTokenError('revoked'),
            fb_auth.UserDisabledError('disabled'),
            ValueError('malformed'),
        ):
            self.verify.side_effect = error
            with self.assertRaises(InvalidFirebaseToken, msg=type(error).__name__):
                verify_firebase_id_token('tok')

    def test_server_side_problems_are_unavailable(self):
        self.verify.side_effect = fb_auth.CertificateFetchError('google down', cause=None)
        with self.assertRaises(FirebaseAuthUnavailable):
            verify_firebase_id_token('tok')


class FirebaseLoginEndpointTests(APITestCase):

    def setUp(self):
        patcher = mock.patch('accounts.firebase_auth.verify_firebase_id_token')
        self.verify = patcher.start()
        self.addCleanup(patcher.stop)
        self.verify.return_value = claims()
        self.user = User.objects.create_user(
            email='juan@example.com', name='Juan Dela Cruz', password=PASSWORD,
        )

    def post(self, data=None, django_user=None):
        if django_user is not None:
            access = RefreshToken.for_user(django_user).access_token
            self.client.credentials(HTTP_AUTHORIZATION=f'Bearer {access}')
        return self.client.post(URL, data or {'id_token': 'tok'}, format='json')

    # --- existing accounts ---------------------------------------------------

    def test_verified_email_logs_into_the_existing_account(self):
        res = self.post()
        self.assertEqual(res.status_code, status.HTTP_200_OK, res.data)
        self.assertEqual(res.data['user']['id'], self.user.id)
        self.assertEqual(User.objects.count(), 1)
        self.verify.assert_called_once_with('tok')

        # The issued session is an ordinary SimpleJWT session.
        self.client.credentials(HTTP_AUTHORIZATION=f"Bearer {res.data['access']}")
        me = self.client.get('/api/users/me/')
        self.assertEqual(me.status_code, status.HTTP_200_OK)
        self.assertEqual(me.data['id'], self.user.id)

        self.user.refresh_from_db()
        self.assertTrue(self.user.is_verified)
        self.assertIsNotNone(self.user.last_login)

    def test_email_match_ignores_case(self):
        self.verify.return_value = claims(email='JUAN@Example.com')
        res = self.post()
        self.assertEqual(res.status_code, status.HTTP_200_OK)
        self.assertEqual(res.data['user']['id'], self.user.id)

    def test_password_login_is_refused_once_linked(self):
        # Firebase holds the password from now on; the Django one is stale.
        self.post()
        res = self.client.post(
            '/api/auth/login/', {'email': 'juan@example.com', 'password': PASSWORD}, format='json',
        )
        self.assertEqual(res.status_code, status.HTTP_400_BAD_REQUEST)
        self.assertNotIn('access', res.data)

    def test_response_matches_password_login_shape(self):
        User.objects.filter(pk=self.user.pk).update(is_verified=True)
        # Password login first: once linked, the account only signs in via Firebase.
        password = self.client.post(
            '/api/auth/login/', {'email': 'juan@example.com', 'password': PASSWORD}, format='json',
        ).data
        firebase = self.post().data
        self.assertEqual(set(firebase), set(password))
        self.assertEqual(firebase['user'], password['user'])

    # --- unverified Firebase emails -----------------------------------------

    def test_unverified_email_cannot_claim_an_existing_account(self):
        self.verify.return_value = claims(verified=False)
        res = self.post()
        self.assertEqual(res.status_code, status.HTTP_403_FORBIDDEN)
        self.assertEqual(res.data['error_code'], 'EMAIL_NOT_VERIFIED')
        self.assertNotIn('access', res.data)

    def test_client_supplied_verification_claims_are_ignored(self):
        # Only the Firebase-verified token decides; the request body cannot.
        self.verify.return_value = claims(email='maria@example.com', verified=False)
        res = self.post({
            'id_token': 'tok', 'name': 'Maria Santos',
            'email_verified': True, 'emailVerified': True, 'email': 'maria@example.com',
        })
        self.assertEqual(res.status_code, status.HTTP_403_FORBIDDEN)
        self.assertEqual(res.data['error_code'], 'EMAIL_NOT_VERIFIED')
        self.assertFalse(User.objects.filter(email='maria@example.com').exists())

    def test_a_django_access_token_alone_no_longer_links(self):
        # The vulnerability: a stolen bearer token must not become a
        # permanent Firebase login.
        self.verify.return_value = claims(verified=False)
        res = self.post(django_user=self.user)
        self.assertEqual(res.status_code, status.HTTP_403_FORBIDDEN)
        self.assertEqual(res.data['error_code'], 'EMAIL_NOT_VERIFIED')
        self.assertNotIn('access', res.data)
        self.user.refresh_from_db()
        self.assertIsNone(self.user.firebase_uid)

    def test_unverified_email_links_with_the_django_password(self):
        # The password proves the account (not the inbox): the link is made
        # and this is a normal login.
        self.verify.return_value = claims(verified=False)
        res = self.post({'id_token': 'tok', 'password': PASSWORD})
        self.assertEqual(res.status_code, status.HTTP_200_OK, res.data)
        self.assertEqual(res.data['user']['id'], self.user.id)
        self.user.refresh_from_db()
        self.assertFalse(self.user.is_verified)
        self.assertEqual(self.user.firebase_uid, 'firebase-uid-1')

        # Later the user opened Firebase's verification link.
        self.verify.return_value = claims(verified=True)
        res = self.post()
        self.assertEqual(res.status_code, status.HTTP_200_OK, res.data)
        self.assertEqual(res.data['user']['id'], self.user.id)
        self.user.refresh_from_db()
        self.assertTrue(self.user.is_verified)

    def test_django_session_of_another_account_does_not_help(self):
        other = User.objects.create_user(email='other@example.com', name='Other', password=PASSWORD)
        self.verify.return_value = claims(verified=False)
        res = self.post(django_user=other)
        self.assertEqual(res.status_code, status.HTTP_403_FORBIDDEN)
        self.assertEqual(res.data['error_code'], 'EMAIL_NOT_VERIFIED')

    # --- new accounts --------------------------------------------------------

    def test_new_verified_email_creates_a_buyer_account(self):
        self.verify.return_value = claims(email='maria@example.com')
        res = self.post({'id_token': 'tok', 'name': '  Maria Santos ', 'birth_date': '1990-05-17'})
        self.assertEqual(res.status_code, status.HTTP_200_OK, res.data)

        user = User.objects.get(email='maria@example.com')
        self.assertEqual(res.data['user']['id'], user.id)
        self.assertEqual(user.name, 'Maria Santos')
        self.assertEqual(user.role, User.Role.BUYER)
        self.assertTrue(user.is_verified)
        self.assertFalse(user.has_usable_password())

    def test_new_account_can_take_the_name_from_the_token(self):
        self.verify.return_value = claims(email='maria@example.com', name='Maria Santos')
        res = self.post({'id_token': 'tok', 'birth_date': '1990-05-17'})
        self.assertEqual(res.status_code, status.HTTP_200_OK, res.data)
        self.assertEqual(res.data['user']['name'], 'Maria Santos')

    def test_new_account_needs_an_adult_birth_date(self):
        self.verify.return_value = claims(email='maria@example.com', name='Maria Santos')
        missing = self.post()
        self.assertEqual(missing.status_code, status.HTTP_400_BAD_REQUEST)
        self.assertEqual(missing.data['error_code'], 'BIRTH_DATE_REQUIRED')

        minor = date.today().replace(year=date.today().year - 17).isoformat()
        res = self.post({'id_token': 'tok', 'birth_date': minor})
        self.assertEqual(res.status_code, status.HTTP_403_FORBIDDEN)
        self.assertEqual(res.data['error_code'], 'UNDERAGE')
        self.assertFalse(User.objects.filter(email='maria@example.com').exists())

    def test_new_account_needs_a_name(self):
        self.verify.return_value = claims(email='maria@example.com')
        res = self.post()
        self.assertEqual(res.status_code, status.HTTP_400_BAD_REQUEST)
        self.assertIn('name', res.data)
        self.assertFalse(User.objects.filter(email='maria@example.com').exists())

    def test_new_unverified_email_creates_nothing(self):
        self.verify.return_value = claims(email='maria@example.com', verified=False)
        res = self.post({'id_token': 'tok', 'name': 'Maria Santos'})
        self.assertEqual(res.status_code, status.HTTP_403_FORBIDDEN)
        self.assertEqual(res.data['error_code'], 'EMAIL_NOT_VERIFIED')
        self.assertFalse(User.objects.filter(email='maria@example.com').exists())

    # --- failures ------------------------------------------------------------

    def test_invalid_token_is_401(self):
        self.verify.side_effect = InvalidFirebaseToken()
        res = self.post()
        self.assertEqual(res.status_code, status.HTTP_401_UNAUTHORIZED)
        self.assertNotIn('access', res.data)

    def test_token_without_email_is_401(self):
        self.verify.return_value = {'uid': 'anon', 'email_verified': False}
        res = self.post()
        self.assertEqual(res.status_code, status.HTTP_401_UNAUTHORIZED)

    def test_disabled_django_account_is_401_like_a_bad_token(self):
        self.user.is_active = False
        self.user.save()
        res = self.post()
        self.assertEqual(res.status_code, status.HTTP_401_UNAUTHORIZED)
        self.verify.side_effect = InvalidFirebaseToken()
        self.assertEqual(self.post().data, res.data)

    def test_firebase_unavailable_is_503(self):
        self.verify.side_effect = FirebaseAuthUnavailable()
        res = self.post()
        self.assertEqual(res.status_code, status.HTTP_503_SERVICE_UNAVAILABLE)
        self.assertEqual(res.data['error_code'], 'FIREBASE_AUTH_UNAVAILABLE')

    def test_missing_token_is_400(self):
        res = self.client.post(URL, {}, format='json')
        self.assertEqual(res.status_code, status.HTTP_400_BAD_REQUEST)
        self.verify.assert_not_called()


@THROTTLE_ON
class FirebaseLoginRateLimitTests(RateLimitTestMixin, APITestCase):

    @with_rates(login_ip='2/15m')
    def test_shares_the_password_login_budget_per_address(self):
        User.objects.create_user(email='juan@example.com', name='Juan', password=PASSWORD)
        with mock.patch('accounts.firebase_auth.verify_firebase_id_token', return_value=claims()):
            self.client.post('/api/auth/login/', {'email': 'juan@example.com', 'password': 'wrong'}, format='json')
            self.assertEqual(self.client.post(URL, {'id_token': 'tok'}, format='json').status_code, 200)
            self.assertEqual(self.client.post(URL, {'id_token': 'tok'}, format='json').status_code, 429)


class FirebasePasswordLinkTests(APITestCase):
    """
    Linking an existing, unlinked account whose Firebase email is not
    verified needs the account's Django password -- never just a Django
    access token (the audit's MEDIUM finding).
    """
    ID_TOKEN = 'eyJhbGciOiJSUzI1NiJ9.distinctive-firebase-id-token-for-log-checks.sig'

    def setUp(self):
        patcher = mock.patch('accounts.firebase_auth.verify_firebase_id_token')
        self.verify = patcher.start()
        self.addCleanup(patcher.stop)
        self.verify.return_value = claims(verified=False)

        from decimal import Decimal
        from chat.models import Conversation, Message
        from orders.models import Order
        from sellers.models import SellerProfile
        from subscriptions.models import SellerSubscription

        # An existing account that verified its email before Firebase.
        self.user = User.objects.create_user(
            email='juan@example.com', name='Juan Dela Cruz', password=PASSWORD, is_verified=True,
        )
        self.original_id = self.user.id
        buyer = User.objects.create_user(email='maria@example.com', name='Maria', password=PASSWORD)
        self.records = [
            (SellerProfile.objects.create(user=self.user, shop_name='Juan Farm'), 'user_id'),
            (Order.objects.create(user=self.user, subtotal=Decimal('8'), shipping_fee=Decimal('0'),
                                  total_amount=Decimal('8')), 'user_id'),
            (Message.objects.create(conversation=Conversation.objects.create(buyer=buyer, farmer=self.user),
                                    sender=self.user, content='Fresh eggs today'), 'sender_id'),
            (SellerSubscription.objects.get_or_create(user=self.user)[0], 'user_id'),
        ]

    def post(self, password=None, django_user=None):
        self.client.credentials()
        if django_user is not None:
            access = RefreshToken.for_user(django_user).access_token
            self.client.credentials(HTTP_AUTHORIZATION=f'Bearer {access}')
        body = {'id_token': self.ID_TOKEN}
        if password is not None:
            body['password'] = password
        return self.client.post(URL, body, format='json')

    def assert_unlinked(self):
        self.user.refresh_from_db()
        self.assertIsNone(self.user.firebase_uid)

    def assert_same_user_and_data(self):
        self.user.refresh_from_db()
        self.assertEqual(self.user.id, self.original_id)
        self.assertEqual(User.objects.filter(email='juan@example.com').count(), 1)
        for record, field in self.records:
            record.refresh_from_db()
            self.assertEqual(getattr(record, field), self.original_id, type(record).__name__)

    # 1, 7-11
    def test_correct_password_links_once_and_keeps_everything(self):
        res = self.post(password=PASSWORD)
        self.assertEqual(res.status_code, status.HTTP_200_OK, res.data)
        self.assertEqual(res.data['user']['id'], self.original_id)
        self.assertNotIn('password', res.data)
        self.assertNotIn(PASSWORD, str(res.data))
        self.user.refresh_from_db()
        self.assertEqual(self.user.firebase_uid, 'firebase-uid-1')
        self.assertTrue(self.user.check_password(PASSWORD), 'the Django password itself is unchanged')
        self.assert_same_user_and_data()

    # 2
    def test_wrong_password_is_rejected_and_nothing_is_linked(self):
        res = self.post(password='Wrong-Password-99')
        self.assertEqual(res.status_code, status.HTTP_403_FORBIDDEN)
        self.assertNotIn('access', res.data)
        self.assert_unlinked()
        self.assert_same_user_and_data()

    # 3
    def test_django_bearer_token_alone_cannot_link(self):
        for password in (None, '', 'Wrong-Password-99'):
            res = self.post(password=password, django_user=self.user)
            self.assertEqual(res.status_code, status.HTTP_403_FORBIDDEN, password)
            self.assertEqual(res.data['error_code'], 'EMAIL_NOT_VERIFIED')
        self.assert_unlinked()

    # 4
    def test_linked_account_logs_in_without_a_password(self):
        self.assertEqual(self.post(password=PASSWORD).status_code, status.HTTP_200_OK)
        for _ in range(2):
            res = self.post()
            self.assertEqual(res.status_code, status.HTTP_200_OK)
            self.assertEqual(res.data['user']['id'], self.original_id)

    # 5
    def test_verified_email_still_links_without_a_password(self):
        self.verify.return_value = claims(verified=True)
        res = self.post()
        self.assertEqual(res.status_code, status.HTTP_200_OK)
        self.user.refresh_from_db()
        self.assertEqual(self.user.firebase_uid, 'firebase-uid-1')

    # 6
    def test_uid_owned_by_another_user_is_never_moved(self):
        other = User.objects.create_user(
            email='other@example.com', name='Other', firebase_uid='firebase-uid-1', is_verified=True,
        )
        res = self.post(password=PASSWORD)
        # The UID signs in as its owner; Juan is not linked to it.
        self.assertEqual(res.data['user']['id'], other.id)
        self.assert_unlinked()
        self.assertEqual(User.objects.filter(firebase_uid='firebase-uid-1').count(), 1)

    def test_second_uid_for_a_linked_account_is_rejected_even_with_the_password(self):
        User.objects.filter(pk=self.user.pk).update(firebase_uid='firebase-uid-1')
        self.verify.return_value = claims(uid='firebase-uid-2', verified=False)
        res = self.post(password=PASSWORD)
        self.assertEqual(res.status_code, status.HTTP_409_CONFLICT)
        self.user.refresh_from_db()
        self.assertEqual(self.user.firebase_uid, 'firebase-uid-1')

    # 12, 13
    def test_password_and_firebase_token_never_reach_the_logs(self):
        import logging

        class Capture(logging.Handler):
            def __init__(self):
                super().__init__(level=logging.DEBUG)
                self.lines = []

            def emit(self, record):
                self.lines.append(record.getMessage())
                if record.exc_info:
                    self.lines.append(logging.Formatter().formatException(record.exc_info))

        handler = Capture()
        root = logging.getLogger()
        old_level = root.level
        root.addHandler(handler)
        root.setLevel(logging.DEBUG)
        try:
            self.post(password='Wrong-Password-99')
            self.post(password=PASSWORD)
            self.verify.side_effect = InvalidFirebaseToken()
            self.post(password=PASSWORD)
        finally:
            root.removeHandler(handler)
            root.setLevel(old_level)
        joined = '\n'.join(handler.lines)
        for secret in (PASSWORD, 'Wrong-Password-99', self.ID_TOKEN, 'distinctive-firebase-id-token'):
            self.assertNotIn(secret, joined)



@THROTTLE_ON
class FirebasePasswordLinkRateLimitTests(RateLimitTestMixin, APITestCase):

    @with_rates(login_account='3/15m')
    def test_password_guesses_share_the_per_account_login_budget(self):
        User.objects.create_user(email='juan@example.com', name='Juan', password=PASSWORD)
        wrong = {'email': 'juan@example.com', 'password': 'nope'}
        with mock.patch('accounts.firebase_auth.verify_firebase_id_token',
                        return_value=claims(verified=False)):
            # One wrong guess on the normal login, two here: budget used up.
            self.client.post('/api/auth/login/', wrong, format='json')
            for _ in range(2):
                res = self.client.post(URL, {'id_token': 'tok', 'password': 'nope'}, format='json')
                self.assertEqual(res.status_code, status.HTTP_403_FORBIDDEN)
            res = self.client.post(URL, {'id_token': 'tok', 'password': PASSWORD}, format='json')
            self.assertEqual(res.status_code, status.HTTP_429_TOO_MANY_REQUESTS)
            self.assertIsNone(User.objects.get(email='juan@example.com').firebase_uid)
