"""
Permanent link between a Firebase account and an existing Django user
(User.firebase_uid), through POST /api/auth/firebase/.

Firebase is never contacted: the token verifier is patched. Runs on the
in-memory SQLite test DB.
"""
from decimal import Decimal
from unittest import mock

from django.db import IntegrityError, transaction
from rest_framework import status
from rest_framework.test import APITestCase
from rest_framework_simplejwt.tokens import RefreshToken

from accounts.models import User
from accounts.tests_firebase_auth import PASSWORD, URL, claims
from chat.models import Conversation
from orders.models import Order
from products.models import Product
from sellers.models import SellerProfile
from subscriptions.models import SellerSubscription


class FirebaseUidLinkTests(APITestCase):

    def setUp(self):
        patcher = mock.patch('accounts.firebase_auth.verify_firebase_id_token')
        self.verify = patcher.start()
        self.addCleanup(patcher.stop)
        self.verify.return_value = claims()
        self.user = User.objects.create_user(
            email='juan@example.com', name='Juan Dela Cruz', password=PASSWORD,
        )
        self.original_id = self.user.id

    def post(self, django_user=None, password=None):
        self.client.credentials()
        if django_user is not None:
            access = RefreshToken.for_user(django_user).access_token
            self.client.credentials(HTTP_AUTHORIZATION=f'Bearer {access}')
        body = {'id_token': 'tok'}
        if password is not None:
            body['password'] = password
        return self.client.post(URL, body, format='json')

    def test_new_users_start_unlinked(self):
        self.assertIsNone(self.user.firebase_uid)
        self.assertIsNone(User.objects.create_user(email='x@example.com', name='Xy').firebase_uid)

    def test_existing_user_is_linked_and_uid_persisted(self):
        res = self.post()
        self.assertEqual(res.status_code, status.HTTP_200_OK, res.data)
        self.user.refresh_from_db()
        self.assertEqual(self.user.firebase_uid, 'firebase-uid-1')
        self.assertEqual(self.user.id, self.original_id)
        self.assertEqual(res.data['user']['id'], self.original_id)
        self.assertEqual(User.objects.count(), 1)
        self.assertNotIn('firebase_uid', res.data['user'])

    def test_unverified_link_with_the_django_password_persists_uid(self):
        self.verify.return_value = claims(verified=False)
        res = self.post(password=PASSWORD)
        # The Django password proved the account: linked and logged in.
        self.assertEqual(res.status_code, status.HTTP_200_OK, res.data)
        self.assertEqual(res.data['user']['id'], self.original_id)
        self.user.refresh_from_db()
        self.assertEqual(self.user.firebase_uid, 'firebase-uid-1')

    def test_unproven_unverified_email_does_not_link(self):
        self.verify.return_value = claims(verified=False)
        self.assertEqual(self.post().status_code, status.HTTP_403_FORBIDDEN)
        self.user.refresh_from_db()
        self.assertIsNone(self.user.firebase_uid)

    def test_same_uid_always_logs_into_the_same_user(self):
        self.post()
        # Later logins go by UID -- even with an unverified token, and even if
        # the Firebase email changed since.
        for later in (claims(verified=False), claims(email='juan.new@example.com', verified=False)):
            self.verify.return_value = later
            res = self.post()
            self.assertEqual(res.status_code, status.HTTP_200_OK, res.data)
            self.assertEqual(res.data['user']['id'], self.original_id)
        self.assertEqual(User.objects.count(), 1)
        self.user.refresh_from_db()
        self.assertEqual(self.user.email, 'juan@example.com')

    def test_marketplace_records_stay_with_the_same_user(self):
        seller = SellerProfile.objects.create(
            user=self.user, shop_name='Juan Farm', status=SellerProfile.Status.APPROVED,
        )
        product = Product.objects.create(
            seller=seller, name='Eggs', price=Decimal('8.00'), quantity=Decimal('5.00'), unit='piece',
        )
        order = Order.objects.create(
            user=self.user, subtotal=Decimal('8.00'), shipping_fee=Decimal('0.00'),
            total_amount=Decimal('8.00'),
        )
        buyer = User.objects.create_user(email='buyer@example.com', name='Buyer', password=PASSWORD)
        chat = Conversation.objects.create(buyer=buyer, farmer=self.user)
        subscription, _ = SellerSubscription.objects.get_or_create(user=self.user)

        self.assertEqual(self.post().status_code, status.HTTP_200_OK)

        for record, field in (
            (seller, 'user_id'), (order, 'user_id'), (chat, 'farmer_id'), (subscription, 'user_id'),
        ):
            record.refresh_from_db()
            self.assertEqual(getattr(record, field), self.original_id, type(record).__name__)
        product.refresh_from_db()
        self.assertEqual(product.seller.user_id, self.original_id)

    def test_uid_is_unique_across_users(self):
        User.objects.filter(pk=self.user.pk).update(firebase_uid='firebase-uid-1')
        other = User.objects.create_user(email='other@example.com', name='Other')
        other.firebase_uid = 'firebase-uid-1'
        with self.assertRaises(IntegrityError), transaction.atomic():
            other.save()

    def test_linked_uid_is_never_moved_to_another_account(self):
        self.post()  # juan <-> firebase-uid-1
        other = User.objects.create_user(email='other@example.com', name='Other', password=PASSWORD)
        # Same Firebase account, now claiming other's address: still juan.
        self.verify.return_value = claims(email='other@example.com')
        res = self.post()
        self.assertEqual(res.data['user']['id'], self.original_id)
        other.refresh_from_db()
        self.assertIsNone(other.firebase_uid)

    def test_account_linked_to_another_uid_is_refused(self):
        self.post()  # juan <-> firebase-uid-1
        # A different Firebase account for juan's address (e.g. deleted and
        # recreated in the Firebase console): refused, link unchanged.
        self.verify.return_value = claims(uid='firebase-uid-2')
        res = self.post()
        self.assertEqual(res.status_code, status.HTTP_409_CONFLICT)
        self.assertEqual(res.data['error_code'], 'FIREBASE_ACCOUNT_CONFLICT')
        self.assertNotIn('access', res.data)
        self.user.refresh_from_db()
        self.assertEqual(self.user.firebase_uid, 'firebase-uid-1')

    def test_conflict_is_hidden_from_unproven_callers(self):
        User.objects.filter(pk=self.user.pk).update(firebase_uid='firebase-uid-1')
        self.verify.return_value = claims(uid='attacker-uid', verified=False)
        res = self.post()
        self.assertEqual(res.status_code, status.HTTP_403_FORBIDDEN)
        self.assertEqual(res.data['error_code'], 'EMAIL_NOT_VERIFIED')

    def test_new_account_is_created_linked(self):
        self.verify.return_value = claims(email='maria@example.com', uid='maria-uid', name='Maria Santos')
        res = self.client.post(URL, {'id_token': 'tok', 'birth_date': '1990-05-17'}, format='json')
        self.assertEqual(res.status_code, status.HTTP_200_OK, res.data)
        self.assertEqual(User.objects.get(pk=res.data['user']['id']).firebase_uid, 'maria-uid')

    def test_jwt_session_works_after_linking_but_django_password_does_not(self):
        login = self.post()
        self.assertEqual(login.status_code, status.HTTP_200_OK)
        self.assertEqual(login.data['user']['id'], self.original_id)
        password_login = self.client.post(
            '/api/auth/login/', {'email': 'juan@example.com', 'password': PASSWORD}, format='json',
        )
        self.assertEqual(password_login.status_code, status.HTTP_400_BAD_REQUEST)

        refreshed = self.client.post(
            '/api/auth/token/refresh/', {'refresh': login.data['refresh']}, format='json',
        )
        self.assertEqual(refreshed.status_code, status.HTTP_200_OK)
        self.client.credentials(HTTP_AUTHORIZATION=f"Bearer {refreshed.data['access']}")
        me = self.client.get('/api/users/me/')
        self.assertEqual(me.status_code, status.HTTP_200_OK)
        self.assertEqual(me.data['id'], self.original_id)
        self.assertNotIn('firebase_uid', me.data)

    def test_token_without_uid_is_rejected(self):
        self.verify.return_value = {'email': 'juan@example.com', 'email_verified': True}
        self.assertEqual(self.post().status_code, status.HTTP_401_UNAUTHORIZED)
