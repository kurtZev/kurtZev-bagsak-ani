"""
Firebase login exchange: POST /api/auth/firebase/.

Firebase itself is never contacted: the helper tests patch the Admin SDK, and
the endpoint tests patch the helper. Runs on the in-memory SQLite test DB.
"""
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

    def test_password_login_keeps_working_afterwards(self):
        self.post()
        res = self.client.post(
            '/api/auth/login/', {'email': 'juan@example.com', 'password': PASSWORD}, format='json',
        )
        self.assertEqual(res.status_code, status.HTTP_200_OK)

    def test_response_matches_password_login_shape(self):
        firebase = self.post().data
        password = self.client.post(
            '/api/auth/login/', {'email': 'juan@example.com', 'password': PASSWORD}, format='json',
        ).data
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

    def test_unverified_email_links_when_the_django_session_proves_ownership(self):
        self.verify.return_value = claims(verified=False)
        res = self.post(django_user=self.user)
        self.assertEqual(res.status_code, status.HTTP_200_OK, res.data)
        self.assertEqual(res.data['user']['id'], self.user.id)
        self.user.refresh_from_db()
        self.assertFalse(self.user.is_verified)

    def test_django_session_of_another_account_does_not_help(self):
        other = User.objects.create_user(email='other@example.com', name='Other', password=PASSWORD)
        self.verify.return_value = claims(verified=False)
        res = self.post(django_user=other)
        self.assertEqual(res.status_code, status.HTTP_403_FORBIDDEN)
        self.assertEqual(res.data['error_code'], 'EMAIL_NOT_VERIFIED')

    # --- new accounts --------------------------------------------------------

    def test_new_verified_email_creates_a_buyer_account(self):
        self.verify.return_value = claims(email='maria@example.com')
        res = self.post({'id_token': 'tok', 'name': '  Maria Santos '})
        self.assertEqual(res.status_code, status.HTTP_200_OK, res.data)

        user = User.objects.get(email='maria@example.com')
        self.assertEqual(res.data['user']['id'], user.id)
        self.assertEqual(user.name, 'Maria Santos')
        self.assertEqual(user.role, User.Role.BUYER)
        self.assertTrue(user.is_verified)
        self.assertFalse(user.has_usable_password())

    def test_new_account_can_take_the_name_from_the_token(self):
        self.verify.return_value = claims(email='maria@example.com', name='Maria Santos')
        res = self.post()
        self.assertEqual(res.status_code, status.HTTP_200_OK, res.data)
        self.assertEqual(res.data['user']['name'], 'Maria Santos')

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
