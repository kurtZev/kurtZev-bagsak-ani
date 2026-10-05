"""
Account deletion: GET/POST /api/users/me/delete/ (accounts.deletion).

Firebase is never contacted: token verification and account removal are
patched.
"""
import time
from decimal import Decimal
from unittest import mock

from rest_framework import status
from rest_framework.test import APITestCase
from rest_framework_simplejwt.tokens import RefreshToken

from accounts.models import BuyerLocation, User
from addresses.models import Address
from cart.models import Cart
from chat.models import Conversation, Message
from notifications.models import Notification
from orders.models import Order, OrderItem
from products.models import Product
from reviews.models import Review
from sellers.models import SellerFollow, SellerLocation, SellerProfile
from subscriptions.models import SubscriptionRequest

URL = '/api/users/me/delete/'
PASSWORD = 'Harvest#2026x'


def fresh_claims(uid, age_seconds=10):
    return {'uid': uid, 'auth_time': int(time.time()) - age_seconds}


class AccountDeletionTests(APITestCase):
    def setUp(self):
        self.buyer = User.objects.create_user(
            email='ana@example.com', name='Ana Reyes', password=PASSWORD,
            phone='09171234567', firebase_uid='ana-uid',
        )
        self.seller_user = User.objects.create_user(
            email='farm@example.com', name='Juan Farmer', password=PASSWORD,
            role=User.Role.SELLER, firebase_uid='farm-uid',
        )
        self.shop = SellerProfile.objects.create(
            user=self.seller_user, shop_name='Juan Farm', owner_name='Juan Farmer',
            phone='09170000000', address='Brgy. Tiwi', status=SellerProfile.Status.APPROVED,
        )
        self.product = Product.objects.create(
            seller=self.shop, name='Tomatoes', price=Decimal('50'), quantity=Decimal('10'), unit='kg',
        )
        self.order = self._order(Order.Status.COMPLETED)
        Review.objects.create(order=self.order, buyer=self.buyer, seller=self.shop, rating=5, review_text='Fresh!')
        conv = Conversation.objects.create(buyer=self.buyer, farmer=self.seller_user, product=self.product)
        Message.objects.create(conversation=conv, sender=self.buyer, content='Is it available?')

        self.verify = mock.patch('accounts.firebase_auth.verify_firebase_id_token').start()
        self.remove_firebase = mock.patch('accounts.firebase_auth.delete_firebase_user').start()
        self.addCleanup(mock.patch.stopall)

    def _order(self, order_status):
        order = Order.objects.create(
            user=self.buyer, status=order_status, subtotal=Decimal('100'), shipping_fee=Decimal('0'),
            total_amount=Decimal('100'), recipient_name='Ana Reyes', recipient_phone='09171234567',
            delivery_address='12 Rizal St', delivery_latitude=Decimal('10.7'),
            delivery_longitude=Decimal('122.5'), delivery_notes='Blue gate',
        )
        OrderItem.objects.create(
            order=order, product=self.product, seller=self.shop, product_name='Tomatoes',
            quantity=Decimal('2'), price=Decimal('50'), unit='kg',
        )
        return order

    def _auth(self, user):
        self.client.credentials(HTTP_AUTHORIZATION=f'Bearer {RefreshToken.for_user(user).access_token}')

    def _delete(self, user, **body):
        self._auth(user)
        # Firebase removal runs after the commit.
        with self.captureOnCommitCallbacks(execute=True):
            return self.client.post(URL, {'confirm': 'DELETE', 'id_token': 'tok', **body}, format='json')

    # --- buyer -------------------------------------------------------------

    def test_buyer_personal_data_is_erased_and_records_are_kept(self):
        Address.objects.create(
            user=self.buyer, full_name='Ana Reyes', phone='09171234567', street='12 Rizal St',
            barangay='Tiwi', city='Iloilo', province='Iloilo', postal_code='5000',
        )
        Cart.objects.create(user=self.buyer)
        BuyerLocation.objects.create(user=self.buyer, latitude=Decimal('10.7'), longitude=Decimal('122.5'))
        Notification.objects.create(recipient=self.buyer, title='Hi', message='Hello')
        SellerFollow.objects.create(follower=self.buyer, seller=self.shop)
        self.verify.return_value = fresh_claims('ana-uid')

        res = self._delete(self.buyer)
        self.assertEqual(res.status_code, status.HTTP_200_OK, res.data)

        user = User.objects.get(pk=self.buyer.pk)
        self.assertEqual(user.name, 'Deleted user')
        self.assertTrue(user.email.endswith('@deleted.invalid'))
        self.assertIsNone(user.phone)
        self.assertIsNone(user.firebase_uid)
        self.assertIsNone(user.birth_date)
        self.assertFalse(user.is_active)
        self.assertFalse(user.has_usable_password())
        self.assertIsNotNone(user.deleted_at)
        self.remove_firebase.assert_called_once_with('ana-uid')

        for model, field in ((Address, 'user'), (Cart, 'user'), (BuyerLocation, 'user'),
                             (Notification, 'recipient'), (SellerFollow, 'follower')):
            self.assertFalse(model.objects.filter(**{field: user}).exists(), model.__name__)

        # Transaction and shared records stay, without extra contact details.
        order = Order.objects.get(pk=self.order.pk)
        self.assertEqual(order.total_amount, Decimal('100'))
        self.assertEqual(order.recipient_name, 'Ana Reyes')
        self.assertEqual(order.recipient_phone, '')
        self.assertIsNone(order.delivery_latitude)
        self.assertEqual(order.delivery_notes, '')
        self.assertTrue(Review.objects.filter(order=self.order, rating=5).exists())
        self.assertTrue(Message.objects.filter(sender=user, content='Is it available?').exists())

    def test_email_is_free_for_a_new_sign_up(self):
        self.verify.return_value = fresh_claims('ana-uid')
        self._delete(self.buyer)
        self.assertFalse(User.objects.filter(email__iexact='ana@example.com').exists())

    def test_deleted_account_cannot_use_its_session(self):
        self.verify.return_value = fresh_claims('ana-uid')
        self._auth(self.buyer)
        self.client.post(URL, {'confirm': 'DELETE', 'id_token': 'tok'}, format='json')
        self.assertIn(self.client.get('/api/users/me/').status_code,
                      (status.HTTP_401_UNAUTHORIZED, status.HTTP_403_FORBIDDEN))

    # --- seller ------------------------------------------------------------

    def test_seller_shop_leaves_the_marketplace(self):
        SellerLocation.objects.create(seller=self.shop, name='Stall', latitude=Decimal('10'), longitude=Decimal('122'))
        req = SubscriptionRequest.objects.create(
            user=self.seller_user, plan_id='pro', price=Decimal('99'), duration_days=30,
        )
        self.verify.return_value = fresh_claims('farm-uid')

        res = self._delete(self.seller_user)
        self.assertEqual(res.status_code, status.HTTP_200_OK, res.data)

        shop = SellerProfile.objects.get(pk=self.shop.pk)
        self.assertEqual(shop.status, SellerProfile.Status.CLOSED)
        self.assertEqual(shop.shop_name, 'Closed shop')
        self.assertEqual((shop.owner_name, shop.phone, shop.address), ('', '', ''))
        self.assertFalse(SellerLocation.objects.filter(seller=shop).exists())
        self.assertFalse(Product.objects.get(pk=self.product.pk).is_available)
        self.assertEqual(SubscriptionRequest.objects.get(pk=req.pk).status, SubscriptionRequest.Status.CANCELLED)
        # The buyer's order history still shows what was bought from whom.
        item = OrderItem.objects.get(order=self.order)
        self.assertEqual((item.seller_id, item.product_name), (shop.pk, 'Tomatoes'))
        self.client.credentials()
        self.assertEqual(self.client.get(f'/api/sellers/{shop.pk}/').status_code, status.HTTP_404_NOT_FOUND)

    # --- refusals ----------------------------------------------------------

    def test_order_in_progress_blocks_buyer_and_seller(self):
        self._order(Order.Status.TO_SHIP)
        for user, uid in ((self.buyer, 'ana-uid'), (self.seller_user, 'farm-uid')):
            self.verify.return_value = fresh_claims(uid)
            self._auth(user)
            check = self.client.get(URL)
            self.assertFalse(check.data['can_delete'])
            self.assertEqual(check.data['active_orders'], 1)
            res = self._delete(user)
            self.assertEqual(res.status_code, status.HTTP_409_CONFLICT)
            self.assertEqual(res.data['error_code'], 'ACTIVE_ORDERS')
            self.assertTrue(User.objects.get(pk=user.pk).is_active)
        self.remove_firebase.assert_not_called()

    def test_needs_the_typed_confirmation(self):
        self.verify.return_value = fresh_claims('ana-uid')
        res = self._delete(self.buyer, confirm='yes')
        self.assertEqual(res.data['error_code'], 'CONFIRMATION_REQUIRED')
        self.assertTrue(User.objects.get(pk=self.buyer.pk).is_active)

    def test_needs_a_recent_sign_in_to_the_same_firebase_account(self):
        for claims in (fresh_claims('ana-uid', age_seconds=600), fresh_claims('someone-else'), {'uid': 'ana-uid'}):
            self.verify.return_value = claims
            res = self._delete(self.buyer)
            self.assertEqual(res.status_code, status.HTTP_400_BAD_REQUEST, claims)
            self.assertEqual(res.data['error_code'], 'REAUTH_REQUIRED')
        self.assertTrue(User.objects.get(pk=self.buyer.pk).is_active)

    def test_invalid_firebase_token_is_refused(self):
        from accounts.firebase_auth import InvalidFirebaseToken
        self.verify.side_effect = InvalidFirebaseToken('bad')
        res = self._delete(self.buyer)
        self.assertEqual(res.data['error_code'], 'REAUTH_REQUIRED')

    def test_unlinked_account_confirms_with_its_password(self):
        legacy = User.objects.create_user(email='old@example.com', name='Old User', password=PASSWORD)
        self._auth(legacy)
        self.assertEqual(self.client.get(URL).data['requires'], 'password')
        wrong = self._delete(legacy, password='nope')
        self.assertEqual(wrong.data['error_code'], 'REAUTH_REQUIRED')
        ok = self._delete(legacy, password=PASSWORD)
        self.assertEqual(ok.status_code, status.HTTP_200_OK, ok.data)
        self.assertFalse(User.objects.get(pk=legacy.pk).is_active)

    def test_admins_cannot_self_delete(self):
        admin = User.objects.create_user(
            email='admin@example.com', name='Admin', password=PASSWORD, role=User.Role.ADMIN, is_staff=True,
        )
        res = self._delete(admin, password=PASSWORD)
        self.assertEqual(res.data['error_code'], 'ADMIN_ACCOUNT')

    def test_requires_a_session(self):
        self.assertEqual(self.client.post(URL, {'confirm': 'DELETE'}, format='json').status_code,
                         status.HTTP_401_UNAUTHORIZED)
