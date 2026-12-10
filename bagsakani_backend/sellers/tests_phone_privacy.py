"""The farmer's phone is not public (owner 2026-12-10).

Anonymous visitors and buyers without an order from the store get no phone
anywhere a shop is shown (shop list/detail, product list/detail seller block,
nearby map, extra pickup points, cart). Buyers chat in the app until they
order; the order detail then carries the number. The farmer and staff still
see it. The account email under a shop is for the farmer and staff only.
"""
from decimal import Decimal
from unittest import mock

from django.test import TestCase
from rest_framework.test import APIClient

from accounts.models import User
from cart.models import Cart, CartItem
from orders.models import Order, OrderItem
from products.models import Category, Product
from sellers.models import SellerLocation, SellerProfile

PHONE = '09179990001'
PHONE_DIGITS = '9179990001'
EXTRA_PHONE = '09178880002'


class FarmerPhonePrivacyTests(TestCase):
    def setUp(self):
        self.client = APIClient()
        self.farmer = User.objects.create_user(
            email='farmer@phone.test', password='Harvest#2026x', name='Farmer', role=User.Role.SELLER)
        self.seller = SellerProfile.objects.create(
            user=self.farmer, shop_name='Tiwi Farm', status=SellerProfile.Status.APPROVED,
            phone=PHONE, address='Brgy. Tiwi, Barotac Nuevo',
            latitude=Decimal('10.9001'), longitude=Decimal('122.7001'),
        )
        SellerLocation.objects.create(
            seller=self.seller, name='Market stall', barangay='Tiwi',
            latitude=Decimal('10.9010'), longitude=Decimal('122.7010'), contact_number=EXTRA_PHONE,
        )
        category = Category.objects.create(name='Vegetables')
        self.product = Product.objects.create(
            seller=self.seller, name='Eggplant', price=Decimal('70'), quantity=Decimal('20'),
            unit='kg', category=category,
        )
        self.buyer = User.objects.create_user(
            email='buyer@phone.test', password='Harvest#2026x', name='Buyer', role=User.Role.BUYER)

    def _shop_payloads(self, with_cart=False):
        urls = [
            f'/api/sellers/{self.seller.id}/', '/api/sellers/',
            f'/api/products/{self.product.id}/', '/api/products/',
            '/api/sellers/nearby/?latitude=10.90&longitude=122.70&radius=50',
        ]
        bodies = {}
        # Extra pickup points are public only on Premium: pretend it is on.
        with mock.patch('products.services.pricing.seller_has_paid_feature', return_value=True):
            for url in urls + [f'/api/sellers/{self.seller.id}/locations/']:
                response = self.client.get(url)
                if 'nearby' in url and response.status_code in (401, 403):
                    continue  # the Nearby map needs an account: nothing given at all
                self.assertEqual(response.status_code, 200, url)
                body = response.content.decode()
                self.assertTrue('Tiwi Farm' in body or 'Market stall' in body, url)  # really this shop
                bodies[url] = body
            if with_cart:
                cart, _ = Cart.objects.get_or_create(user=self.buyer)
                CartItem.objects.get_or_create(cart=cart, product=self.product, defaults={'quantity': 1})
                response = self.client.get('/api/cart/')
                self.assertEqual(response.status_code, 200)
                self.assertIn('Eggplant', response.content.decode())
                bodies['/api/cart/'] = response.content.decode()
        return bodies

    def _assert_no_phone(self, bodies):
        for url, body in bodies.items():
            self.assertNotIn(PHONE_DIGITS, body, url)
            self.assertNotIn(EXTRA_PHONE[1:], body, url)
            self.assertNotIn('"phone"', body, url)
            self.assertNotIn('"seller_phone"', body, url)
            self.assertNotIn('"contact_number"', body, url)
            self.assertNotIn('farmer@phone.test', body, url)

    def _order(self):
        order = Order.objects.create(user=self.buyer, total_amount=Decimal('70'))
        OrderItem.objects.create(
            order=order, product=self.product, seller=self.seller, product_name='Eggplant',
            quantity=1, price=Decimal('70'),
        )
        return order

    def test_anonymous_never_gets_the_phone(self):
        self._assert_no_phone(self._shop_payloads())

    def test_a_buyer_without_an_order_never_gets_the_phone(self):
        self.client.force_authenticate(self.buyer)
        self._assert_no_phone(self._shop_payloads(with_cart=True))

    def test_a_buyer_with_an_order_gets_it_on_the_order(self):
        order = self._order()
        self.client.force_authenticate(self.buyer)
        detail = self.client.get(f'/api/orders/{order.id}/')
        self.assertEqual(detail.status_code, 200)
        self.assertIn(PHONE, detail.content.decode())
        # ...and the shop is no secret to them any more, but still no email.
        shop = self.client.get(f'/api/sellers/{self.seller.id}/').json()
        self.assertEqual(shop['phone'], PHONE)
        self.assertNotIn('email', shop['user'])

    def test_one_orders_query_for_a_page_of_shops(self):
        self._order()
        self.client.force_authenticate(self.buyer)
        from django.db import connection
        from django.test.utils import CaptureQueriesContext

        with CaptureQueriesContext(connection) as ctx:
            self.assertEqual(self.client.get('/api/sellers/').status_code, 200)
        # The "which shops has this buyer ordered from" read (DISTINCT seller ids).
        ordered = [q for q in ctx.captured_queries
                   if 'orders_orderitem' in q['sql'] and 'DISTINCT' in q['sql'] and '"orders_order"."user_id"' in q['sql']]
        self.assertEqual(len(ordered), 1)

    def test_the_farmer_still_sees_their_own(self):
        self.client.force_authenticate(self.farmer)
        self.assertEqual(self.client.get('/api/sellers/me/').json()['phone'], PHONE)
        shop = self.client.get(f'/api/sellers/{self.seller.id}/').json()
        self.assertEqual(shop['phone'], PHONE)
        self.assertEqual(shop['user']['email'], 'farmer@phone.test')

    def test_staff_still_see_it(self):
        staff = User.objects.create_user(
            email='staff@phone.test', password='Harvest#2026x', name='Staff', role=User.Role.BUYER, is_staff=True)
        self.client.force_authenticate(staff)
        shop = self.client.get(f'/api/sellers/{self.seller.id}/').json()
        self.assertEqual(shop['phone'], PHONE)
