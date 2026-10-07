"""
Cross-account data isolation.

Two buyers and two sellers, each with their own data, and every test is an
attack from one account on another's: reading, changing, deleting, or
creating something in the other's name by putting their id in the URL or the
request body. Public marketplace data stays readable by everyone.

(WebSocket refusal for non-participants is covered in chat/tests_ws_auth.py.)
"""
from decimal import Decimal

from django.contrib.auth import get_user_model
from rest_framework import status
from rest_framework.test import APITestCase

from addresses.models import Address
from cart.models import Cart, CartItem
from chat.models import Conversation, Message
from notifications.models import Notification
from orders.models import Order, OrderItem
from payments.models import PaymentMethod
from products.models import Category, Product
from reviews.models import Review
from sellers.models import SellerProfile
from subscriptions.models import SubscriptionRequest

User = get_user_model()

DENIED = (status.HTTP_403_FORBIDDEN, status.HTTP_404_NOT_FOUND)


class DataIsolationTestCase(APITestCase):

    def setUp(self):
        self.buyer_a = self.user('buyer-a@iso.test', 'Buyer A')
        self.buyer_b = self.user('buyer-b@iso.test', 'Buyer B')
        self.seller_a_user = self.user('seller-a@iso.test', 'Seller A')
        self.seller_b_user = self.user('seller-b@iso.test', 'Seller B')
        self.admin = self.user('admin@iso.test', 'Admin', is_staff=True)

        self.shop_a = SellerProfile.objects.create(
            user=self.seller_a_user, shop_name='Farm A', address='Barotac Nuevo',
            status=SellerProfile.Status.APPROVED,
        )
        self.shop_b = SellerProfile.objects.create(
            user=self.seller_b_user, shop_name='Farm B', address='Dumangas',
            status=SellerProfile.Status.APPROVED,
        )
        self.category = Category.objects.create(name='Vegetables')
        self.product_a = self.product(self.shop_a, 'Tomato A')
        self.product_b = self.product(self.shop_b, 'Eggplant B')

        self.address_a = self.address(self.buyer_a)
        self.address_b = self.address(self.buyer_b)

        self.cart_item_a = CartItem.objects.create(
            cart=Cart.objects.create(user=self.buyer_a), product=self.product_a, quantity=Decimal('1'),
        )
        self.cart_item_b = CartItem.objects.create(
            cart=Cart.objects.create(user=self.buyer_b), product=self.product_b, quantity=Decimal('2'),
        )

        self.order_a = self.order(self.buyer_a, [self.product_a])
        self.order_b = self.order(self.buyer_b, [self.product_b])
        # One checkout holding both shops' items.
        self.mixed_order = self.order(self.buyer_a, [self.product_a, self.product_b])

        self.notification_a = Notification.objects.create(recipient=self.buyer_a, title='A', message='For A')
        self.notification_b = Notification.objects.create(recipient=self.buyer_b, title='B', message='For B')

        self.conversation_a = Conversation.objects.create(buyer=self.buyer_a, farmer=self.seller_a_user)
        Message.objects.create(conversation=self.conversation_a, sender=self.buyer_a, content='Private to A')
        self.conversation_b = Conversation.objects.create(buyer=self.buyer_b, farmer=self.seller_b_user)
        Message.objects.create(conversation=self.conversation_b, sender=self.buyer_b, content='Private to B')

        self.payment_b = PaymentMethod.objects.create(
            user=self.buyer_b, payment_type='E_WALLET', provider='GCash', display_name='B wallet', last_four='1234',
        )
        self.sub_request_b = SubscriptionRequest.objects.create(
            user=self.seller_b_user, plan_id='PRO', price=Decimal('199.00'),
        )

    # -- helpers -------------------------------------------------------------

    @staticmethod
    def user(email, name, **extra):
        return User.objects.create_user(email=email, password='TestPass123!', name=name, **extra)

    def product(self, shop, name):
        return Product.objects.create(
            seller=shop, category=self.category, name=name, price=Decimal('50.00'),
            quantity=Decimal('100'), unit='kg', is_available=True,
        )

    @staticmethod
    def address(user):
        return Address.objects.create(
            user=user, full_name=user.name, phone='09170000000', street='1 Main St',
            barangay='Poblacion', city='Dumangas', province='Iloilo', postal_code='5006',
        )

    @staticmethod
    def order(buyer, products):
        order = Order.objects.create(
            user=buyer, status=Order.Status.TO_SHIP, subtotal=Decimal('100.00'),
            shipping_fee=Decimal('0.00'), total_amount=Decimal('100.00'),
            recipient_name=buyer.name, recipient_phone='09170000000',
        )
        for product in products:
            OrderItem.objects.create(
                order=order, product=product, seller=product.seller, product_name=product.name,
                quantity=Decimal('1'), price=product.price, unit='kg',
            )
        return order

    def as_user(self, user):
        self.client.force_authenticate(user=user)

    def assertDenied(self, response):
        self.assertIn(response.status_code, DENIED, getattr(response, 'data', response))

    # -- products --------------------------------------------------------------

    def test_seller_cannot_edit_or_delete_another_sellers_product(self):
        self.as_user(self.seller_a_user)
        url = f'/api/products/{self.product_b.id}/'
        self.assertDenied(self.client.patch(url, {'price': '1.00'}, format='json'))
        self.assertDenied(self.client.delete(url))
        self.product_b.refresh_from_db()
        self.assertEqual(self.product_b.price, Decimal('50.00'))

    def test_seller_cannot_run_owner_actions_on_another_sellers_product(self):
        self.as_user(self.seller_a_user)
        pid = self.product_b.id
        self.assertDenied(self.client.post(f'/api/products/{pid}/activate-bagsak-presyo/', {'bagsak_price': '10'}))
        self.assertDenied(self.client.post(f'/api/products/{pid}/end-bagsak-presyo/'))
        self.assertDenied(self.client.post(f'/api/products/{pid}/freshness-check/'))

    def test_seller_cannot_create_a_product_in_another_shops_name(self):
        self.as_user(self.seller_a_user)
        res = self.client.post('/api/products/', {
            'name': 'Impersonated', 'price': '20.00', 'quantity': '5', 'unit': 'kg',
            'category_id': self.category.id, 'seller_id': self.shop_b.id,
        }, format='json')
        self.assertEqual(res.status_code, status.HTTP_201_CREATED, res.data)
        created = Product.objects.get(name='Impersonated')
        self.assertEqual(created.seller, self.shop_a)

    def test_seller_cannot_move_own_product_to_another_shop(self):
        self.as_user(self.seller_a_user)
        res = self.client.patch(
            f'/api/products/{self.product_a.id}/', {'seller_id': self.shop_b.id, 'name': 'Renamed'}, format='json',
        )
        self.assertEqual(res.status_code, status.HTTP_200_OK, res.data)
        self.product_a.refresh_from_db()
        self.assertEqual(self.product_a.seller, self.shop_a)
        self.assertEqual(self.product_a.name, 'Renamed')

    def test_admin_may_still_assign_a_product_to_a_shop(self):
        self.as_user(self.admin)
        res = self.client.patch(f'/api/products/{self.product_a.id}/', {'seller_id': self.shop_b.id}, format='json')
        self.assertEqual(res.status_code, status.HTTP_200_OK, res.data)
        self.product_a.refresh_from_db()
        self.assertEqual(self.product_a.seller, self.shop_b)

    def test_my_products_lists_only_own_products(self):
        self.as_user(self.seller_a_user)
        res = self.client.get('/api/products/mine/')
        rows = res.data['results'] if isinstance(res.data, dict) else res.data
        self.assertEqual({row['id'] for row in rows}, {self.product_a.id})

    def test_public_marketplace_shows_every_sellers_products(self):
        self.as_user(self.seller_a_user)
        res = self.client.get('/api/products/')
        rows = res.data['results'] if isinstance(res.data, dict) else res.data
        ids = {row['id'] for row in rows}
        self.assertIn(self.product_a.id, ids)
        self.assertIn(self.product_b.id, ids)

    # -- orders --------------------------------------------------------------

    def test_buyer_cannot_read_or_act_on_another_buyers_order(self):
        self.as_user(self.buyer_a)
        oid = self.order_b.id
        self.assertDenied(self.client.get(f'/api/orders/{oid}/'))
        self.assertDenied(self.client.post(f'/api/orders/{oid}/cancel/'))
        self.assertDenied(self.client.post(f'/api/orders/{oid}/receive/'))
        self.assertDenied(self.client.get(f'/api/orders/{oid}/delivery-location/'))
        self.assertDenied(self.client.get(f'/api/reviews/orders/{oid}/'))
        listed = self.client.get('/api/orders/').data
        rows = listed['results'] if isinstance(listed, dict) else listed
        self.assertNotIn(oid, {row['id'] for row in rows})

    def test_seller_cannot_see_or_update_an_unrelated_order(self):
        self.as_user(self.seller_a_user)
        self.assertDenied(self.client.get(f'/api/orders/{self.order_b.id}/'))
        self.assertDenied(self.client.patch(
            f'/api/orders/seller/{self.order_b.id}/status/', {'status': 'TO_RECEIVE'}, format='json',
        ))
        rows = self.client.get('/api/orders/seller/').data
        rows = rows['results'] if isinstance(rows, dict) else rows
        self.assertNotIn(self.order_b.id, {row['id'] for row in rows})

    def test_seller_sees_only_own_lines_of_a_shared_order_and_no_buyer_email(self):
        self.as_user(self.seller_a_user)
        res = self.client.get(f'/api/orders/{self.mixed_order.id}/')
        self.assertEqual(res.status_code, status.HTTP_200_OK)
        self.assertEqual({item['seller_id'] for item in res.data['items']}, {self.shop_a.id})
        self.assertNotIn('email', res.data['user'])
        self.assertEqual(res.data['recipient_name'], 'Buyer A')

        listed = self.client.get('/api/orders/seller/').data
        rows = listed['results'] if isinstance(listed, dict) else listed
        mixed = next(row for row in rows if row['id'] == self.mixed_order.id)
        self.assertEqual({item['seller_id'] for item in mixed['items']}, {self.shop_a.id})

    def test_buyer_still_sees_every_line_of_their_own_order(self):
        self.as_user(self.buyer_a)
        res = self.client.get(f'/api/orders/{self.mixed_order.id}/')
        self.assertEqual({item['seller_id'] for item in res.data['items']}, {self.shop_a.id, self.shop_b.id})
        self.assertEqual(res.data['user']['email'], 'buyer-a@iso.test')

    def test_seller_with_two_lines_in_one_order_can_update_its_status(self):
        order = self.order(self.buyer_b, [self.product_a, self.product_a])
        self.as_user(self.seller_a_user)
        res = self.client.patch(f'/api/orders/seller/{order.id}/status/', {'status': 'TO_RECEIVE'}, format='json')
        self.assertEqual(res.status_code, status.HTTP_200_OK, res.data)

    def test_order_cannot_be_placed_for_another_buyer(self):
        self.as_user(self.buyer_a)
        self.client.post('/api/orders/', {
            'user': self.buyer_b.id, 'user_id': self.buyer_b.id,
            'items': [{'product_id': self.product_a.id, 'quantity': '1'}],
            'payment_method': 'COD', 'transaction_method': 'PICKUP',
        }, format='json')
        self.assertFalse(Order.objects.filter(user=self.buyer_b).exclude(pk=self.order_b.pk).exists())

    # -- cart ------------------------------------------------------------------

    def test_cart_is_per_account(self):
        self.as_user(self.buyer_b)
        res = self.client.get('/api/cart/')
        product_ids = {item['product']['id'] if isinstance(item['product'], dict) else item['product']
                       for item in res.data['items']}
        self.assertEqual(product_ids, {self.product_b.id})

    def test_buyer_cannot_touch_another_buyers_cart_item(self):
        self.as_user(self.buyer_a)
        url = f'/api/cart/items/{self.cart_item_b.id}/'
        self.assertDenied(self.client.get(url))
        self.assertDenied(self.client.patch(url, {'quantity': '9'}, format='json'))
        self.assertDenied(self.client.delete(url))
        self.client.delete('/api/cart/clear/')
        self.assertTrue(CartItem.objects.filter(pk=self.cart_item_b.pk).exists())

    # -- addresses & payment methods --------------------------------------------

    def test_buyer_cannot_access_another_buyers_address(self):
        self.as_user(self.buyer_a)
        url = f'/api/addresses/{self.address_b.id}/'
        self.assertDenied(self.client.get(url))
        self.assertDenied(self.client.patch(url, {'street': 'Hacked'}, format='json'))
        self.assertDenied(self.client.delete(url))
        rows = self.client.get('/api/addresses/').data
        rows = rows['results'] if isinstance(rows, dict) else rows
        self.assertEqual({row['id'] for row in rows}, {self.address_a.id})

    def test_address_created_with_another_users_id_belongs_to_the_caller(self):
        self.as_user(self.buyer_a)
        res = self.client.post('/api/addresses/', {
            'user': self.buyer_b.id, 'full_name': 'X', 'phone': '09170000001', 'street': 'S',
            'barangay': 'B', 'city': 'Dumangas', 'province': 'Iloilo', 'postal_code': '5006',
        }, format='json')
        self.assertEqual(res.status_code, status.HTTP_201_CREATED, res.data)
        self.assertEqual(Address.objects.get(pk=res.data['id']).user, self.buyer_a)

    def test_buyer_cannot_access_another_buyers_payment_method(self):
        self.as_user(self.buyer_a)
        self.assertDenied(self.client.get(f'/api/payment-methods/{self.payment_b.id}/'))
        self.assertDenied(self.client.delete(f'/api/payment-methods/{self.payment_b.id}/'))

    # -- notifications -----------------------------------------------------------

    def test_notifications_are_per_recipient(self):
        self.as_user(self.buyer_a)
        rows = self.client.get('/api/notifications/').data['notifications']
        self.assertEqual({row['id'] for row in rows}, {self.notification_a.id})
        self.assertDenied(self.client.patch(f'/api/notifications/{self.notification_b.id}/read/'))
        self.client.post('/api/notifications/mark-all-read/')
        self.notification_b.refresh_from_db()
        self.assertFalse(self.notification_b.is_read)

    def test_device_token_moves_to_the_account_that_registers_it(self):
        from notifications.models import DeviceToken
        self.as_user(self.buyer_a)
        self.client.post('/api/notifications/device-token/', {'token': 'shared-phone'}, format='json')
        self.as_user(self.buyer_b)
        self.client.post('/api/notifications/device-token/', {'token': 'shared-phone'}, format='json')
        self.assertFalse(DeviceToken.objects.filter(user=self.buyer_a, token='shared-phone', is_active=True).exists())
        self.assertTrue(DeviceToken.objects.filter(user=self.buyer_b, token='shared-phone', is_active=True).exists())

    # -- chat ----------------------------------------------------------------

    def test_non_participant_cannot_read_or_post_in_a_conversation(self):
        self.as_user(self.buyer_a)
        cid = self.conversation_b.id
        self.assertDenied(self.client.get(f'/api/chat/conversations/{cid}/'))
        self.assertDenied(self.client.post(f'/api/chat/conversations/{cid}/messages/', {'content': 'hi'}))
        self.assertDenied(self.client.post(f'/api/chat/conversations/{cid}/read/'))
        res = self.client.get(f'/api/chat/conversations/{cid}/messages/')
        rows = res.data.get('results', []) if isinstance(res.data, dict) else (res.data or [])
        self.assertEqual(rows, [])
        self.assertFalse(Message.objects.filter(conversation=self.conversation_b, sender=self.buyer_a).exists())

    def test_chat_participant_payload_has_no_email(self):
        self.as_user(self.buyer_a)
        res = self.client.get(f'/api/chat/conversations/{self.conversation_a.id}/')
        self.assertEqual(res.status_code, status.HTTP_200_OK)
        for key in ('buyer', 'farmer', 'other_participant'):
            self.assertNotIn('email', res.data[key])

    # -- reviews ---------------------------------------------------------------

    def test_buyer_cannot_review_or_edit_for_another_buyer(self):
        self.order_b.status = Order.Status.COMPLETED
        self.order_b.save(update_fields=['status'])
        self.as_user(self.buyer_a)
        res = self.client.post('/api/reviews/', {
            'order_id': self.order_b.id, 'seller_id': self.shop_b.id, 'rating': 1,
        }, format='json')
        self.assertGreaterEqual(res.status_code, 400)
        self.assertFalse(Review.objects.filter(order=self.order_b).exists())

        review = Review.objects.create(order=self.order_b, buyer=self.buyer_b, seller=self.shop_b, rating=5)
        self.assertDenied(self.client.patch(f'/api/reviews/{review.id}/', {'rating': 1}, format='json'))
        self.assertDenied(self.client.delete(f'/api/reviews/{review.id}/'))

    # -- seller profile, verification, subscription ------------------------------

    def test_seller_profile_endpoints_only_touch_own_shop(self):
        self.as_user(self.seller_a_user)
        res = self.client.patch('/api/sellers/me/', {'shop_name': 'Farm A+'}, format='json')
        self.assertEqual(res.status_code, status.HTTP_200_OK, res.data)
        self.shop_b.refresh_from_db()
        self.assertEqual(self.shop_b.shop_name, 'Farm B')
        self.assertDenied(self.client.put(
            f'/api/sellers/{self.shop_b.id}/location/', {'latitude': '10.9', 'longitude': '122.7'}, format='json',
        ))

    def test_public_shop_page_hides_verification_data(self):
        self.client.force_authenticate(user=None)
        res = self.client.get(f'/api/sellers/{self.shop_b.id}/')
        self.assertEqual(res.status_code, status.HTTP_200_OK)
        for field in ('verification_document', 'id_or_permit_number', 'verification_doc_type',
                      'rejection_reason', 'email'):
            self.assertNotIn(field, res.data)

    def test_verification_status_is_always_the_callers_own(self):
        self.as_user(self.seller_a_user)
        res = self.client.get('/api/seller-verification/status/', {'user_id': self.seller_b_user.id})
        self.assertEqual(res.status_code, status.HTTP_200_OK)
        self.assertIsNone(res.data['verification'])

    def test_subscription_requests_and_receipts_are_per_account(self):
        self.as_user(self.seller_a_user)
        rid = self.sub_request_b.id
        self.assertDenied(self.client.get(f'/api/subscriptions/requests/{rid}/'))
        self.assertDenied(self.client.get(f'/api/subscriptions/requests/{rid}/receipt/'))
        rows = self.client.get('/api/subscriptions/requests/').data
        rows = rows['results'] if isinstance(rows, dict) else rows
        self.assertNotIn(rid, {row['id'] for row in rows})
        self.assertDenied(self.client.post(f'/api/admin/subscriptions/{rid}/approve/'))

    def test_admin_endpoints_refuse_ordinary_sellers(self):
        self.as_user(self.seller_a_user)
        self.assertDenied(self.client.get('/api/admin/sellers/applications/'))
        self.assertDenied(self.client.post(f'/api/admin/sellers/{self.shop_b.id}/reject/', {'reason': 'x'}))
        self.assertDenied(self.client.get('/api/admin/subscriptions/'))

    def test_ai_scan_history_is_per_account(self):
        from subscriptions.models import AIScanUsage
        AIScanUsage.objects.create(
            user=self.seller_b_user, kind='PRODUCT_CHECK', plan_id='PRO', product=self.product_b, status=AIScanUsage.Status.COMPLETED,
        )
        self.as_user(self.seller_a_user)
        res = self.client.get('/api/products/freshness-scans/')
        self.assertEqual(res.status_code, status.HTTP_200_OK)
        self.assertEqual(res.data['results'], [])

    # -- followers -------------------------------------------------------------

    def test_follow_is_recorded_for_the_caller_only(self):
        from accounts.models import Follow
        self.as_user(self.buyer_a)
        self.client.post(f'/api/users/{self.seller_b_user.id}/follow/', {'follower': self.buyer_b.id}, format='json')
        self.assertTrue(Follow.objects.filter(follower=self.buyer_a, following=self.seller_b_user).exists())
        self.assertFalse(Follow.objects.filter(follower=self.buyer_b).exists())
