"""Price-change guard: the buyer never pays more than the price they saw without saying yes."""
from decimal import Decimal

from cart.models import CartItem
from orders.models import Order
from products.models import Product

from .tests_purchase_flow import PurchaseFlowTestCase


class PriceGuardTests(PurchaseFlowTestCase):

    def setUp(self):
        super().setUp()
        self.as_buyer()
        r = self.client.post('/api/cart/items/', {'product_id': self.plain.id, 'quantity': 2}, format='json')
        self.assertIn(r.status_code, (200, 201), r.data)
        self.item = CartItem.objects.get(cart__user=self.buyer, product=self.plain)

    def payload(self, seen=None):
        line = {'product_id': self.plain.id, 'quantity': '2.00'}
        if seen is not None:
            line['seen_unit_price'] = seen
        return self.order_payload(items=[line])

    def set_price(self, price):
        Product.objects.filter(pk=self.plain.pk).update(price=Decimal(price))

    def test_add_to_cart_and_cart_fetch_keep_the_seen_price(self):
        self.assertEqual(self.item.seen_unit_price, Decimal('20.00'))
        self.set_price('25.00')
        self.client.get('/api/cart/')
        self.item.refresh_from_db()
        self.assertEqual(self.item.seen_unit_price, Decimal('25.00'))

    def test_a_rise_stops_checkout_with_old_and_new_and_creates_nothing(self):
        self.set_price('24.00')
        r = self.client.post('/api/orders/', self.payload(), format='json')
        self.assertEqual(r.status_code, 409, r.data)
        self.assertEqual(r.data['error_code'], 'PRICE_CHANGED')
        line = r.data['lines'][0]
        self.assertEqual((line['old_unit_price'], line['new_unit_price'], line['unit']), ('20.00', '24.00', 'kg'))
        self.assertFalse(Order.objects.exists())
        self.plain.refresh_from_db()
        self.assertEqual(self.plain.quantity, Decimal('30.00'))  # no stock taken
        # The buyer says yes: the app sends the new price back.
        ok = self.client.post('/api/orders/', self.payload(seen='24.00'), format='json')
        self.assertEqual(ok.status_code, 201, ok.data)
        self.assertEqual(Order.objects.get().items.get().price, Decimal('24.00'))

    def test_a_drop_goes_through_as_savings(self):
        self.set_price('18.00')
        r = self.client.post('/api/orders/', self.payload(), format='json')
        self.assertEqual(r.status_code, 201, r.data)
        self.assertEqual(r.data['price_savings'][0]['old_unit_price'], '20.00')
        self.assertEqual(r.data['price_savings'][0]['new_unit_price'], '18.00')

    def test_no_seen_price_means_no_guard(self):
        CartItem.objects.all().delete()
        self.set_price('99.00')
        self.assertEqual(self.client.post('/api/orders/', self.payload(), format='json').status_code, 201)
