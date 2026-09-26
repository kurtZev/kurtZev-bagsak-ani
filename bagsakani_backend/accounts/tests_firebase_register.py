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
from sellers.models import SellerProfile

URL = '/api/auth/firebase/register/'
PASSWORD = 'Harvest2026x'


def payload(**overrides):
    return {
        'name': 'Ana Reyes',
        'email': 'Ana@Example.com',
        'password': PASSWORD,
        'password_confirm': PASSWORD,
        'role': 'BUYER',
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

    def register(self, **overrides):
        return self.client.post(URL, payload(**overrides), format='json')

    def assert_nothing_created(self):
        self.assertFalse(User.objects.filter(email__iexact='ana@example.com').exists())

    # --- success ---------------------------------------------------------------

    def test_creates_the_firebase_account_and_the_linked_django_user(self):
        res = self.register(phone='0917 123 4567')
        self.assertEqual(res.status_code, status.HTTP_201_CREATED, res.data)

        self.create_firebase.assert_called_once_with(
            email='ana@example.com', password=PASSWORD, display_name='Ana Reyes',
        )
        user = User.objects.get(email='ana@example.com')
        self.assertEqual(res.data['user']['id'], user.id)
        self.assertEqual(user.firebase_uid, 'ana-uid')
        self.assertEqual(user.name, 'Ana Reyes')
        self.assertEqual(user.phone, '09171234567')
        self.assertEqual(user.role, User.Role.BUYER)
        self.assertFalse(user.is_verified)
        # Firebase holds the password; Django stores none.
        self.assertFalse(user.has_usable_password())
        self.assertNotIn(PASSWORD, str(User.objects.filter(pk=user.pk).values().first()))
        # No tokens: the app logs in through Firebase afterwards.
        self.assertNotIn('access', res.data)
        # Verification comes from Firebase, not the old Django token email.
        self.assertEqual(mail.outbox, [])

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

    # --- same validation as /api/auth/register/ ----------------------------------

    def test_duplicate_email_is_refused_before_touching_firebase(self):
        User.objects.create_user(email='ana@example.com', name='Existing Ana', password=PASSWORD)
        res = self.register()
        self.assertEqual(res.status_code, status.HTTP_400_BAD_REQUEST)
        self.assertEqual(res.data['email'], ['A user with this email already exists.'])
        self.create_firebase.assert_not_called()
        self.assertEqual(User.objects.filter(email='ana@example.com').count(), 1)

    def test_email_already_in_firebase_is_refused(self):
        self.create_firebase.side_effect = FirebaseEmailExists()
        res = self.register()
        self.assertEqual(res.status_code, status.HTTP_400_BAD_REQUEST)
        self.assertIn('already exists', str(res.data['email']))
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

        # The app signs in to Firebase and exchanges the ID token. The email
        # is not verified yet; the account is linked by UID, so that is fine.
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
        res = self.client.post('/api/auth/register/', payload(email='legacy@example.com'), format='json')
        self.assertEqual(res.status_code, status.HTTP_201_CREATED)
        legacy = User.objects.get(email='legacy@example.com')
        self.assertTrue(legacy.has_usable_password())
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
