"""
POST /api/auth/firebase/phone/verify/: the phone number Firebase Phone
Authentication verified, saved on the existing Django user.

Firebase is never contacted: the token verifier is patched and returns the
claims a real ID token carries after the app linked a phone credential to
the user's Firebase account. Runs on the in-memory SQLite test DB.
"""
from unittest import mock

from rest_framework import status
from rest_framework.test import APITestCase
from rest_framework_simplejwt.tokens import RefreshToken

from accounts.firebase_auth import FirebaseAuthUnavailable, InvalidFirebaseToken
from accounts.models import User

URL = '/api/auth/firebase/phone/verify/'
UID = 'firebase-uid-1'


def phone_claims(uid=UID, phone='+639171234567'):
    claims = {
        'uid': uid, 'sub': uid, 'email': 'juan@example.com', 'email_verified': True,
        'firebase': {'sign_in_provider': 'password', 'identities': {'email': ['juan@example.com']}},
    }
    if phone:
        claims['phone_number'] = phone
        claims['firebase']['identities']['phone'] = [phone]
    return claims


class FirebasePhoneVerifyTests(APITestCase):

    def setUp(self):
        patcher = mock.patch('accounts.firebase_auth.verify_firebase_id_token')
        self.verify = patcher.start()
        self.addCleanup(patcher.stop)
        self.verify.return_value = phone_claims()
        self.user = User.objects.create_user(
            email='juan@example.com', name='Juan Dela Cruz', password='StrongPassword123!',
            phone='09170000000', firebase_uid=UID,
        )
        self.sign_in(self.user)

    def sign_in(self, user):
        access = RefreshToken.for_user(user).access_token
        self.client.credentials(HTTP_AUTHORIZATION=f'Bearer {access}')

    def post(self, **body):
        return self.client.post(URL, {'id_token': 'tok', **body}, format='json')

    def test_saves_the_number_from_the_verified_token(self):
        res = self.post()
        self.assertEqual(res.status_code, status.HTTP_200_OK, res.data)
        self.assertEqual(res.data['success'], True)
        self.assertEqual(res.data['phone_verified'], True)
        self.assertEqual(res.data['phone_number'], '+639171234567')
        self.verify.assert_called_once_with('tok')

        self.user.refresh_from_db()
        # The existing user and its existing phone field; no new account.
        self.assertEqual(User.objects.count(), 1)
        self.assertEqual(self.user.phone, '+639171234567')
        self.assertTrue(self.user.phone_verified)
        self.assertIsNotNone(self.user.phone_verified_at)
        self.assertEqual(self.user.firebase_uid, UID)

        profile = self.client.get('/api/users/me/').data
        self.assertEqual(profile['phone'], '+639171234567')
        self.assertTrue(profile['phone_verified'])

    def test_client_values_are_ignored(self):
        res = self.post(phone_number='+639990000000', phone_verified=True, uid='someone-else')
        self.assertEqual(res.status_code, status.HTTP_200_OK, res.data)
        self.user.refresh_from_db()
        self.assertEqual(self.user.phone, '+639171234567')

        # Without a phone_number claim nothing is verified, whatever the app says.
        other = User.objects.create_user(email='ana@example.com', name='Ana', firebase_uid=UID + '-ana')
        self.verify.return_value = phone_claims(uid=UID + '-ana', phone=None)
        self.sign_in(other)
        res = self.post(phone_number='+639171234567', phone_verified=True)
        self.assertEqual(res.status_code, status.HTTP_400_BAD_REQUEST)
        self.assertEqual(res.data['error_code'], 'PHONE_NOT_VERIFIED')
        other.refresh_from_db()
        self.assertFalse(other.phone_verified)

    def test_requires_a_bagsakani_session(self):
        self.client.credentials()
        self.assertEqual(self.post().status_code, status.HTTP_401_UNAUTHORIZED)
        self.verify.assert_not_called()

    def test_invalid_token_is_400_not_401(self):
        # A 401 would make the app think its own session expired.
        self.verify.side_effect = InvalidFirebaseToken('ExpiredIdTokenError')
        res = self.post()
        self.assertEqual(res.status_code, status.HTTP_400_BAD_REQUEST)
        self.assertEqual(res.data['error_code'], 'INVALID_FIREBASE_TOKEN')
        self.user.refresh_from_db()
        self.assertFalse(self.user.phone_verified)

    def test_missing_token(self):
        res = self.client.post(URL, {}, format='json')
        self.assertEqual(res.status_code, status.HTTP_400_BAD_REQUEST)
        self.verify.assert_not_called()

    def test_firebase_unavailable_is_503(self):
        self.verify.side_effect = FirebaseAuthUnavailable('no credentials')
        res = self.post()
        self.assertEqual(res.status_code, status.HTTP_503_SERVICE_UNAVAILABLE)
        self.assertEqual(res.data['error_code'], 'FIREBASE_AUTH_UNAVAILABLE')

    def test_token_of_another_firebase_account_is_refused(self):
        self.verify.return_value = phone_claims(uid='someone-else')
        res = self.post()
        self.assertEqual(res.status_code, status.HTTP_409_CONFLICT)
        self.assertEqual(res.data['error_code'], 'FIREBASE_ACCOUNT_MISMATCH')
        self.user.refresh_from_db()
        self.assertFalse(self.user.phone_verified)
        self.assertEqual(self.user.phone, '09170000000')

    def test_user_not_linked_to_firebase_is_told_to_log_in_again(self):
        User.objects.filter(pk=self.user.pk).update(firebase_uid=None)
        res = self.post()
        self.assertEqual(res.status_code, status.HTTP_409_CONFLICT)
        self.assertEqual(res.data['error_code'], 'FIREBASE_NOT_LINKED')

    def test_non_philippine_number_is_refused(self):
        self.verify.return_value = phone_claims(phone='+15551234567')
        res = self.post()
        self.assertEqual(res.status_code, status.HTTP_400_BAD_REQUEST)
        self.assertEqual(res.data['error_code'], 'INVALID_PHONE_NUMBER')

    def test_phone_flags_cannot_be_set_through_the_profile(self):
        res = self.client.patch(
            '/api/users/me/', {'phone_verified': True, 'phone_verified_at': '2026-01-01T00:00:00Z'}, format='json',
        )
        self.assertEqual(res.status_code, status.HTTP_200_OK, res.data)
        self.user.refresh_from_db()
        self.assertFalse(self.user.phone_verified)
        self.assertIsNone(self.user.phone_verified_at)

    def test_profile_edit_to_another_number_clears_verification(self):
        self.post()
        res = self.client.patch('/api/users/me/', {'phone': '0918 111 2222'}, format='json')
        self.assertEqual(res.status_code, status.HTTP_200_OK, res.data)
        self.assertEqual(res.data['phone'], '+639181112222')
        self.assertFalse(res.data['phone_verified'])
        self.user.refresh_from_db()
        self.assertFalse(self.user.phone_verified)
        self.assertIsNone(self.user.phone_verified_at)

    def test_retyping_the_same_number_keeps_it_verified(self):
        self.post()
        res = self.client.patch('/api/users/me/', {'phone': '0917-123-4567'}, format='json')
        self.assertEqual(res.status_code, status.HTTP_200_OK, res.data)
        # One format only.
        self.assertEqual(res.data['phone'], '+639171234567')
        self.assertTrue(res.data['phone_verified'])

    def test_verifying_a_new_number_replaces_the_old_one(self):
        self.post()
        first = User.objects.get(pk=self.user.pk).phone_verified_at
        self.verify.return_value = phone_claims(phone='+639181112222')
        res = self.post()
        self.assertEqual(res.status_code, status.HTTP_200_OK, res.data)
        self.user.refresh_from_db()
        self.assertEqual(self.user.phone, '+639181112222')
        self.assertTrue(self.user.phone_verified)
        self.assertGreaterEqual(self.user.phone_verified_at, first)

    def test_login_still_works_and_reports_phone_verified(self):
        self.post()
        self.client.credentials()
        # The same Firebase account (email + linked phone) still logs in to
        # the same Django user.
        res = self.client.post('/api/auth/firebase/', {'id_token': 'tok'}, format='json')
        self.assertEqual(res.status_code, status.HTTP_200_OK, res.data)
        self.assertEqual(res.data['user']['id'], self.user.id)
        self.assertTrue(res.data['user']['phone_verified'])

        # Unlinked accounts keep using the Django password login.
        legacy = User.objects.create_user(email='legacy@example.com', name='Legacy', password='StrongPassword123!')
        res = self.client.post(
            '/api/auth/login/', {'email': legacy.email, 'password': 'StrongPassword123!'}, format='json',
        )
        self.assertEqual(res.status_code, status.HTTP_200_OK, res.data)
        self.assertFalse(res.data['user']['phone_verified'])

    def test_token_is_never_logged(self):
        with self.assertLogs(level='DEBUG') as logs:
            import logging
            logging.getLogger('accounts').debug('marker')
            self.post(id_token='secret-token-value')
        self.assertFalse(any('secret-token-value' in line for line in logs.output))
