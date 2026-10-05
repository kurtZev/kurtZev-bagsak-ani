"""
Account type chosen at sign-up (Buyer or Seller), end to end on the backend:
Firebase sign-up -> Firebase login exchange -> /api/users/me/ -> logout and
log in again -> seller application -> admin approval.

The role is the account type the user picked and is returned on every
login/profile payload; selling itself still needs an approved SellerProfile.

Firebase Admin is never contacted: account creation and token verification
are patched. Runs on the in-memory SQLite test DB.
"""
from unittest import mock

from rest_framework import status
from rest_framework.test import APITestCase

from accounts.models import User
from accounts.tests_firebase_auth import claims
from accounts.verification_fixtures import direct_registration_proof
from sellers.models import SellerProfile

PASSWORD = 'Harvest#2026x'


class AccountTypeRegistrationFlowTests(APITestCase):

    def setUp(self):
        create = mock.patch('accounts.firebase_auth.create_firebase_user', side_effect=self._fake_uid)
        create.start()
        self.addCleanup(create.stop)
        delete = mock.patch('accounts.firebase_auth.delete_firebase_user')
        delete.start()
        self.addCleanup(delete.stop)

    @staticmethod
    def _fake_uid(email, password, display_name, email_verified=False):
        return f'uid-{email}'

    def sign_up(self, email, role):
        return self.client.post('/api/auth/firebase/register/', {
            'name': 'Juan Dela Cruz',
            'email': email,
            'password': PASSWORD,
            'password_confirm': PASSWORD,
            'role': role,
            'birth_date': '1990-05-17',
            'email_verification_token': direct_registration_proof(email),
        }, format='json')

    def firebase_login(self, email):
        """What the app does after every Firebase sign-in."""
        self.client.credentials()
        with mock.patch(
            'accounts.firebase_auth.verify_firebase_id_token',
            return_value=claims(uid=f'uid-{email}', email=email, verified=False),
        ):
            res = self.client.post('/api/auth/firebase/', {'id_token': 'tok'}, format='json')
        self.assertEqual(res.status_code, status.HTTP_200_OK, res.data)
        return res

    def me(self, login):
        self.client.credentials(HTTP_AUTHORIZATION=f"Bearer {login.data['access']}")
        res = self.client.get('/api/users/me/')
        self.assertEqual(res.status_code, status.HTTP_200_OK)
        return res.data

    def test_buyer_sign_up_persists_role_across_logins(self):
        res = self.sign_up('buyer@example.com', 'buyer')
        self.assertEqual(res.status_code, status.HTTP_201_CREATED, res.data)
        self.assertEqual(res.data['user']['role'], 'BUYER')

        login = self.firebase_login('buyer@example.com')
        self.assertEqual(login.data['user']['role'], 'BUYER')
        self.assertFalse(login.data['user']['has_seller_profile'])
        self.assertEqual(self.me(login)['role'], 'BUYER')

        # Log out (the app just drops its tokens) and log in again.
        again = self.firebase_login('buyer@example.com')
        self.assertEqual(again.data['user']['role'], 'BUYER')
        self.assertEqual(User.objects.filter(email='buyer@example.com').count(), 1)

    def test_seller_sign_up_then_onboarding_then_approval(self):
        res = self.sign_up('seller@example.com', 'seller')
        self.assertEqual(res.status_code, status.HTTP_201_CREATED, res.data)
        self.assertEqual(res.data['user']['role'], 'SELLER')

        login = self.firebase_login('seller@example.com')
        user = login.data['user']
        # The app reads these to open seller onboarding instead of guessing.
        self.assertEqual(user['role'], 'SELLER')
        self.assertFalse(user['is_seller'])
        self.assertFalse(user['has_seller_profile'])
        self.assertEqual(user['seller_status'], 'NONE')
        self.assertIsNone(user['seller_profile'])

        # No shop yet, so no selling: product creation is refused.
        self.client.credentials(HTTP_AUTHORIZATION=f"Bearer {login.data['access']}")
        denied = self.client.post('/api/products/', {'name': 'Tomatoes'}, format='json')
        self.assertIn(denied.status_code, (status.HTTP_403_FORBIDDEN,))

        # Existing seller onboarding: the application.
        apply = self.client.post('/api/sellers/apply/', {
            'shop_name': 'Dela Cruz Farm',
            'owner_name': 'Juan Dela Cruz',
            'produce_type': 'Vegetables',
            'address': 'Passi City, Iloilo',
            'id_or_permit_number': 'RSBSA-123',
        }, format='json')
        self.assertEqual(apply.status_code, status.HTTP_201_CREATED, apply.data)
        profile = SellerProfile.objects.get(user__email='seller@example.com')
        self.assertEqual(profile.status, SellerProfile.Status.PENDING)

        pending = self.firebase_login('seller@example.com').data['user']
        self.assertEqual(pending['role'], 'SELLER')
        self.assertEqual(pending['seller_status'], 'PENDING')
        self.assertFalse(pending['is_seller'])

        profile.approve()
        approved = self.firebase_login('seller@example.com').data['user']
        self.assertEqual(approved['role'], 'SELLER')
        self.assertEqual(approved['seller_status'], 'APPROVED')
        self.assertTrue(approved['is_seller'])
        self.assertEqual(User.objects.filter(email='seller@example.com').count(), 1)

    def test_role_cannot_be_changed_or_escalated_after_sign_up(self):
        self.sign_up('buyer@example.com', 'BUYER')
        login = self.firebase_login('buyer@example.com')
        self.client.credentials(HTTP_AUTHORIZATION=f"Bearer {login.data['access']}")
        for role in ('ADMIN', 'SELLER'):
            res = self.client.patch('/api/users/me/', {'role': role}, format='json')
            self.assertEqual(res.status_code, status.HTTP_200_OK)
            self.assertEqual(res.data['role'], 'BUYER')
        user = User.objects.get(email='buyer@example.com')
        self.assertEqual(user.role, User.Role.BUYER)
        self.assertFalse(user.is_staff or user.is_superuser)

    def test_admin_role_at_sign_up_is_refused(self):
        res = self.sign_up('sneaky@example.com', 'admin')
        self.assertEqual(res.status_code, status.HTTP_400_BAD_REQUEST)
        self.assertIn('role', res.data)
        self.assertFalse(User.objects.filter(email='sneaky@example.com').exists())


class ExistingAccountCompatibilityTests(APITestCase):
    """Accounts created before the account-type choice keep working as-is."""

    def test_existing_buyer_and_seller_log_in_unchanged(self):
        buyer = User.objects.create_user(
            email='old-buyer@example.com', name='Old Buyer', password=PASSWORD, is_verified=True,
        )
        seller = User.objects.create_user(
            email='old-seller@example.com', name='Old Seller', password=PASSWORD, is_verified=True,
        )
        SellerProfile.objects.create(user=seller, shop_name='Old Farm').approve()

        res = self.client.post('/api/auth/login/', {'email': 'old-buyer@example.com', 'password': PASSWORD}, format='json')
        self.assertEqual(res.status_code, status.HTTP_200_OK)
        self.assertEqual(res.data['user']['role'], 'BUYER')
        self.assertFalse(res.data['user']['is_seller'])

        res = self.client.post('/api/auth/login/', {'email': 'old-seller@example.com', 'password': PASSWORD}, format='json')
        self.assertEqual(res.status_code, status.HTTP_200_OK)
        self.assertEqual(res.data['user']['role'], 'SELLER')
        self.assertTrue(res.data['user']['is_seller'])
        self.assertEqual(buyer.pk, User.objects.get(email='old-buyer@example.com').pk)

    def test_buyer_who_later_applies_keeps_buyer_role_until_approved(self):
        user = User.objects.create_user(email='switch@example.com', name='Switcher', password=PASSWORD)
        profile = SellerProfile.objects.create(user=user, shop_name='Later Farm')
        user.refresh_from_db()
        self.assertEqual(user.role, User.Role.BUYER)
        profile.approve()
        user.refresh_from_db()
        self.assertEqual(user.role, User.Role.SELLER)
        self.assertTrue(user.is_seller)
