"""The map pin is a public PICKUP POINT; the full text address is private
(owner 2026-12-10). Anonymous and not-yet-ordered buyers see the pin and the
barangay/town; the seller, staff and buyers with an order see the address."""
from decimal import Decimal

from django.test import TestCase
from rest_framework.test import APIClient

from accounts.models import User
from orders.models import Order, OrderItem
from products.models import Category, Product
from sellers.models import SellerProfile
from sellers.pickup import pickup_area

SECRET = 'Purok 3, near the blue gate, Brgy. Tiwi, Barotac Nuevo'


class PickupPointPrivacyTests(TestCase):
    def setUp(self):
        self.client = APIClient()
        self.farmer = User.objects.create_user(
            email='farmer@pickup.test', password='Harvest#2026x', name='Farmer', role=User.Role.SELLER)
        self.seller = SellerProfile.objects.create(
            user=self.farmer, shop_name='Tiwi Farm', status=SellerProfile.Status.APPROVED,
            address=SECRET, latitude=Decimal('10.9001'), longitude=Decimal('122.7001'),
        )
        category = Category.objects.create(name='Vegetables')
        self.product = Product.objects.create(
            seller=self.seller, name='Eggplant', price=Decimal('70'), quantity=Decimal('20'),
            unit='kg', category=category,
        )
        self.buyer = User.objects.create_user(
            email='buyer@pickup.test', password='Harvest#2026x', name='Buyer', role=User.Role.BUYER)

    def _public_payloads(self):
        bodies = []
        for url in (f'/api/sellers/{self.seller.id}/', '/api/sellers/',
                    f'/api/sellers/{self.seller.id}/location/', f'/api/products/{self.product.id}/'):
            response = self.client.get(url)
            self.assertEqual(response.status_code, 200, url)
            body = response.content.decode()
            self.assertIn('Tiwi Farm', body, url)  # the store is really in it
            bodies.append(body)
        return bodies

    def test_pickup_area_is_barangay_and_town_only(self):
        area = pickup_area(self.seller)
        self.assertEqual(area, 'Brgy. Tiwi')
        self.assertNotIn('Purok', area)

    def test_anonymous_sees_the_pin_but_not_the_address(self):
        for body in self._public_payloads():
            self.assertNotIn('blue gate', body)
            self.assertNotIn('Purok 3', body)
        location = self.client.get(f'/api/sellers/{self.seller.id}/location/').json()
        self.assertEqual(location['address'], '')
        self.assertEqual(location['pickup_area'], 'Brgy. Tiwi')
        self.assertIsNotNone(location['latitude'])

    def test_a_buyer_without_an_order_does_not_see_it(self):
        self.client.force_authenticate(self.buyer)
        for body in self._public_payloads():
            self.assertNotIn('blue gate', body)

    def test_a_buyer_with_an_order_sees_it_on_the_order_and_the_location(self):
        order = Order.objects.create(user=self.buyer, total_amount=Decimal('70'))
        OrderItem.objects.create(
            order=order, product=self.product, seller=self.seller, product_name='Eggplant',
            quantity=1, price=Decimal('70'),
        )
        self.client.force_authenticate(self.buyer)
        detail = self.client.get(f'/api/orders/{order.id}/').content.decode()
        self.assertIn('blue gate', detail)
        location = self.client.get(f'/api/sellers/{self.seller.id}/location/').json()
        self.assertEqual(location['address'], SECRET)

    def test_the_seller_sees_it(self):
        self.client.force_authenticate(self.farmer)
        self.assertEqual(self.client.get('/api/sellers/me/').json()['address'], SECRET)
        location = self.client.get(f'/api/sellers/{self.seller.id}/location/').json()
        self.assertEqual(location['address'], SECRET)
