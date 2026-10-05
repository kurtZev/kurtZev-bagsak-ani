"""
Buyer sign-up through Firebase: POST /api/auth/firebase/register/, then the
normal Firebase login exchange and the existing seller application.

Firebase Admin is never contacted: account creation/deletion and token
verification are patched. Runs on the in-memory SQLite test DB.
"""
import logging
from unittest import mock

from django.core import mail
from rest_framework import status
from rest_framework.test import APITestCase

from accounts.firebase_auth import FirebaseAuthUnavailable, FirebaseEmailExists
from accounts.models import User
from accounts.tests_firebase_auth import claims
from accounts.verification_fixtures import direct_registration_proof
from sellers.models import SellerProfile

URL = '/api/auth/firebase/register/'
PASSWORD = 'Harvest#2026x'


def payload(**overrides):
    return {
        'name': 'Ana Reyes',
        'email': 'Ana@Example.com',
        'password': PASSWORD,
        'password_confirm': PASSWORD,
        'role': 'BUYER',
        'birth_date': '1990-05-17',
        **overrides,
    }


class _CapturedLogs(logging.Handler):
    def __init__(self):
        super().__init__(level=logging.DEBUG)
        self.messages = []

    def emit(self, record):
        self.messages.append(record.getMessage())


class FirebaseRegistrationTests(APITestCase):

    def setUp(self):
        create = mock.patch('accounts.firebase_auth.create_firebase_user', return_value='ana-uid')
        self.create_firebase = create.start()
        self.addCleanup(create.stop)
        delete = mock.patch('accounts.firebase_auth.delete_firebase_user')
        self.delete_firebase = delete.start()
        self.addCleanup(delete.stop)

    def register(self, url=URL, **overrides):
        body = payload(**overrides)
        # The email was proven by code first, as the app does.
        body.setdefault('email_verification_token', direct_registration_proof(body['email'].strip().lower()))
        return self.client.post(url, body, format='json')

    def assert_nothing_created(self):
        self.assertFalse(User.objects.filter(email__iexact='ana@example.com').exists())

    # --- success ---------------------------------------------------------------

    def test_creates_the_firebase_account_and_the_linked_django_user(self):
        res = self.register(phone='0917 123 4567')
        self.assertEqual(res.status_code, status.HTTP_201_CREATED, res.data)

        # Verified in Firebase too: ownership was proven by code.
        self.create_firebase.assert_called_once_with(
            email='ana@example.com', password=PASSWORD, display_name='Ana Reyes', email_verified=True,
        )
        user = User.objects.get(email='ana@example.com')
        self.assertEqual(res.data['user']['id'], user.id)
        self.assertEqual(user.firebase_uid, 'ana-uid')
        self.assertEqual(user.name, 'Ana Reyes')
        # Philippine mobile numbers are stored in one format.
        self.assertEqual(user.phone, '+639171234567')
        self.assertEqual(user.role, User.Role.BUYER)
        self.assertTrue(user.is_verified)
        # Firebase holds the password; Django stores none.
        self.assertFalse(user.has_usable_password())
        self.assertNotIn(PASSWORD, str(User.objects.filter(pk=user.pk).values().first()))
        # No tokens: the app logs in through Firebase afterwards.
        self.assertNotIn('access', res.data)
        # Nothing more to verify after sign-up.
        self.assertEqual(mail.outbox, [])

    def test_invalid_email_proof_is_refused(self):
        # A proof is optional, but one that is sent must be genuine.
        res = self.register(email_verification_token='forged-token')
        self.assertEqual(res.status_code, status.HTTP_400_BAD_REQUEST)
        # A proof for a different address does not work either.
        res = self.register(email_verification_token=direct_registration_proof('mallory@example.com'))
        self.assertEqual(res.status_code, status.HTTP_400_BAD_REQUEST)
        self.assertEqual(res.data['error_code'], 'EMAIL_VERIFICATION_REQUIRED')
        self.create_firebase.assert_not_called()
        self.assert_nothing_created()

    def test_without_proof_the_account_waits_for_the_firebase_link(self):
        # The app's normal sign-up: no code; Firebase emails a verification
        # link. Both accounts start unverified and no session is issued.
        for proof in (None, ''):
            User.objects.filter(email='ana@example.com').delete()
            self.create_firebase.reset_mock()
            body = payload()
            if proof is not None:
                body['email_verification_token'] = proof
            res = self.client.post(URL, body, format='json')
            self.assertEqual(res.status_code, status.HTTP_201_CREATED, res.data)
            self.assertNotIn('access', res.data)
            self.assertFalse(res.data['user']['is_verified'])
            self.create_firebase.assert_called_once_with(
                email='ana@example.com', password=PASSWORD, display_name='Ana Reyes', email_verified=False,
            )
            user = User.objects.get(email='ana@example.com')
            self.assertFalse(user.is_verified)
            self.assertEqual(user.firebase_uid, 'ana-uid')
            self.assertFalse(user.has_usable_password())

    def test_seller_without_proof_is_stored_as_seller(self):
        body = payload(email='shop@example.com', role='SELLER')
        res = self.client.post(URL, body, format='json')
        self.assertEqual(res.status_code, status.HTTP_201_CREATED, res.data)
        self.assertEqual(res.data['user']['role'], User.Role.SELLER)
        self.assertEqual(User.objects.get(email='shop@example.com').role, User.Role.SELLER)

    def test_email_proof_is_single_use(self):
        proof = direct_registration_proof('ana@example.com')
        self.assertEqual(self.register(email_verification_token=proof).status_code, status.HTTP_201_CREATED)
        User.objects.filter(email='ana@example.com').delete()
        res = self.register(email_verification_token=proof)
        self.assertEqual(res.status_code, status.HTTP_400_BAD_REQUEST)
        self.assert_nothing_created()

    def test_password_never_reaches_the_logs(self):
        handler = _CapturedLogs()
        root = logging.getLogger()
        root.addHandler(handler)
        old_level = root.level
        root.setLevel(logging.DEBUG)
        try:
            self.register()
            self.create_firebase.side_effect = FirebaseAuthUnavailable('down')
            self.register(email='other@example.com')
        finally:
            root.removeHandler(handler)
            root.setLevel(old_level)
        self.assertFalse([m for m in handler.messages if PASSWORD in m])

    def test_seller_role_is_kept_like_the_old_endpoint(self):
        res = self.register(role='SELLER')
        self.assertEqual(res.status_code, status.HTTP_201_CREATED)
        self.assertEqual(User.objects.get(email='ana@example.com').role, User.Role.SELLER)

    def test_missing_or_invalid_role_creates_no_firebase_account(self):
        for bad in (None, '', 'ADMIN', 'moderator'):
            body = payload()
            if bad is None:
                del body['role']
            else:
                body['role'] = bad
            res = self.client.post(URL, body, format='json')
            self.assertEqual(res.status_code, status.HTTP_400_BAD_REQUEST, bad)
            self.assertIn('role', res.data)
        self.create_firebase.assert_not_called()
        self.assert_nothing_created()

    # --- same validation as /api/auth/register/ ----------------------------------

    def test_duplicate_email_is_refused_before_touching_firebase(self):
        User.objects.create_user(email='ana@example.com', name='Existing Ana', password=PASSWORD, is_verified=True)
        for body in (payload(), payload(email_verification_token=direct_registration_proof('ana@example.com'))):
            res = self.client.post(URL, body, format='json')
            self.assertEqual(res.status_code, status.HTTP_409_CONFLICT)
            self.assertEqual(res.data['error_code'], 'EMAIL_ALREADY_REGISTERED')
            self.assertEqual(
                res.data['detail'], 'This email is already registered. Please log in or use a different email.',
            )
        self.create_firebase.assert_not_called()
        self.assertEqual(User.objects.filter(email='ana@example.com').count(), 1)

    def test_unused_firebase_account_with_this_email_is_taken_over(self):
        # Left by an earlier, unfinished sign-up; the code proved the inbox.
        self.create_firebase.side_effect = FirebaseEmailExists()
        with mock.patch('accounts.firebase_auth.adopt_firebase_user', return_value='orphan-uid') as adopt:
            res = self.register()
        self.assertEqual(res.status_code, status.HTTP_201_CREATED, res.data)
        adopt.assert_called_once_with(
            email='ana@example.com', password=PASSWORD, display_name='Ana Reyes', email_verified=True,
        )
        user = User.objects.get(email='ana@example.com')
        self.assertEqual(user.firebase_uid, 'orphan-uid')
        self.assertTrue(user.is_verified)

    def test_unused_firebase_account_taken_over_without_proof_stays_unverified(self):
        # Without a code the new owner must open a fresh link, even if the
        # abandoned Firebase account had been verified by someone.
        self.create_firebase.side_effect = FirebaseEmailExists()
        with mock.patch('accounts.firebase_auth.adopt_firebase_user', return_value='orphan-uid') as adopt:
            res = self.client.post(URL, payload(), format='json')
        self.assertEqual(res.status_code, status.HTTP_201_CREATED, res.data)
        adopt.assert_called_once_with(
            email='ana@example.com', password=PASSWORD, display_name='Ana Reyes', email_verified=False,
        )
        self.assertFalse(User.objects.get(email='ana@example.com').is_verified)

    def test_firebase_account_used_by_another_user_is_refused(self):
        User.objects.create_user(email='renamed@example.com', name='Other', firebase_uid='taken-uid')
        self.create_firebase.side_effect = FirebaseEmailExists()
        with mock.patch('accounts.firebase_auth.adopt_firebase_user', return_value='taken-uid'):
            res = self.register()
        self.assertEqual(res.status_code, status.HTTP_409_CONFLICT)
        self.assertEqual(res.data['error_code'], 'EMAIL_ALREADY_REGISTERED')
        self.assert_nothing_created()

    def test_invalid_passwords_are_refused_before_touching_firebase(self):
        for bad in ('short1', 'password123', '12345678901', 'lettersonly'):
            res = self.register(password=bad, password_confirm=bad)
            self.assertEqual(res.status_code, status.HTTP_400_BAD_REQUEST, bad)
            self.assertIn('password', res.data, bad)
        res = self.register(password_confirm='Different2026x')
        self.assertIn('password_confirm', res.data)
        self.create_firebase.assert_not_called()
        self.assert_nothing_created()

    def test_invalid_email_is_refused(self):
        for bad in ('not-an-email', 'ana@', ''):
            res = self.register(email=bad)
            self.assertEqual(res.status_code, status.HTTP_400_BAD_REQUEST, bad)
            self.assertIn('email', res.data)
        self.create_firebase.assert_not_called()

    def test_admin_role_and_blank_name_are_refused(self):
        self.assertIn('role', self.register(role='ADMIN').data)
        self.assertIn('name', self.register(name=' ').data)
        self.create_firebase.assert_not_called()

    # --- failures leave nothing behind ------------------------------------------

    def test_firebase_unavailable_is_503_and_creates_nothing(self):
        self.create_firebase.side_effect = FirebaseAuthUnavailable('down')
        res = self.register()
        self.assertEqual(res.status_code, status.HTTP_503_SERVICE_UNAVAILABLE)
        self.assert_nothing_created()

    def test_firebase_account_is_removed_if_django_cannot_save(self):
        with mock.patch.object(User.objects, 'create_user', side_effect=RuntimeError('db down')):
            with self.assertRaises(RuntimeError):
                self.register()
        self.delete_firebase.assert_called_once_with('ana-uid')
        self.assert_nothing_created()

    # --- after sign-up --------------------------------------------------------

    def test_firebase_login_returns_the_registered_user_then_seller_application_works(self):
        user_id = self.register().data['user']['id']

        # The app signs in to Firebase and exchanges the ID token. The
        # account is linked by UID and its email was verified at sign-up.
        with mock.patch(
            'accounts.firebase_auth.verify_firebase_id_token',
            return_value=claims(uid='ana-uid', email='ana@example.com', verified=False),
        ):
            login = self.client.post('/api/auth/firebase/', {'id_token': 'tok'}, format='json')
        self.assertEqual(login.status_code, status.HTTP_200_OK, login.data)
        self.assertEqual(login.data['user']['id'], user_id)
        self.assertEqual(User.objects.filter(email='ana@example.com').count(), 1)

        # Buyer and seller are the same account: apply with the Django JWT.
        self.client.credentials(HTTP_AUTHORIZATION=f"Bearer {login.data['access']}")
        apply = self.client.post('/api/sellers/register/', {
            'shop_name': 'Reyes Family Farm',
            'description': 'Vegetables from Passi.',
            'phone': '09181234567',
            'address': 'Passi City, Iloilo',
        }, format='json')
        self.assertEqual(apply.status_code, status.HTTP_201_CREATED, apply.data)
        profile = SellerProfile.objects.get(user_id=user_id)
        self.assertEqual(profile.status, SellerProfile.Status.PENDING)
        self.assertEqual(User.objects.get(pk=user_id).role, User.Role.BUYER)

    def test_legacy_register_endpoint_still_works(self):
        res = self.register(url='/api/auth/register/', email='legacy@example.com')
        self.assertEqual(res.status_code, status.HTTP_201_CREATED)
        legacy = User.objects.get(email='legacy@example.com')
        self.assertTrue(legacy.has_usable_password())
        self.assertTrue(legacy.is_verified)
        self.assertIsNone(legacy.firebase_uid)
        self.create_firebase.assert_not_called()


class FirebaseAdminHelperTests(APITestCase):
    """create_firebase_user / delete_firebase_user against a mocked Admin SDK."""

    def setUp(self):
        init = mock.patch('notifications.fcm_service._init_firebase_app', return_value=True)
        init.start()
        self.addCleanup(init.stop)

    def test_create_passes_the_details_and_returns_the_uid(self):
        from accounts.firebase_auth import create_firebase_user
        with mock.patch('firebase_admin.auth.create_user', return_value=mock.Mock(uid='new-uid')) as create:
            self.assertEqual(create_firebase_user('ana@example.com', PASSWORD, 'Ana Reyes'), 'new-uid')
        create.assert_called_once_with(
            email='ana@example.com', password=PASSWORD, display_name='Ana Reyes', email_verified=False,
        )

    def test_create_maps_errors(self):
        from firebase_admin import auth as fb_auth
        from accounts.firebase_auth import create_firebase_user
        cases = (
            (fb_auth.EmailAlreadyExistsError('taken', None, None), FirebaseEmailExists),
            (ValueError('bad password'), FirebaseAuthUnavailable),
            (fb_auth.CertificateFetchError('down', None), FirebaseAuthUnavailable),
        )
        for error, expected in cases:
            with mock.patch('firebase_admin.auth.create_user', side_effect=error):
                with self.assertRaises(expected, msg=type(error).__name__):
                    create_firebase_user('ana@example.com', PASSWORD, 'Ana Reyes')

    def test_create_without_credentials_fails_closed(self):
        from accounts.firebase_auth import create_firebase_user
        with mock.patch('notifications.fcm_service._init_firebase_app', return_value=False), \
                mock.patch('firebase_admin._apps', {}), \
                mock.patch('firebase_admin.auth.create_user') as create:
            with self.assertRaises(FirebaseAuthUnavailable):
                create_firebase_user('ana@example.com', PASSWORD, 'Ana Reyes')
        create.assert_not_called()

    def test_delete_never_raises(self):
        from accounts.firebase_auth import delete_firebase_user
        with mock.patch('firebase_admin.auth.delete_user', side_effect=RuntimeError('gone')) as delete:
            delete_firebase_user('new-uid')
        delete.assert_called_once_with('new-uid')
