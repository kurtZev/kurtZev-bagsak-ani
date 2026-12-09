"""'Verified sales' on the store page: orders completed in the app, the same orders that can be reviewed."""
from decimal import Decimal

from django.test import TestCase
from rest_framework.test import APIClient

from market.testing import commodity, product, seller, user
from orders.models import Order, OrderItem
from reviews.services import eligibility_error


def order(buyer, farm, p, status, n=[0]):
    n[0] += 1
    o = Order.objects.create(user=buyer, order_number=f'VS-{n[0]}', status=status,
                             payment_method=Order.PaymentMethod.COD, transaction_method='PICKUP')
    OrderItem.objects.create(order=o, product=p, seller=farm, product_name='Tomato', quantity=Decimal('2'),
                             price=Decimal('50.00'))
    OrderItem.objects.create(order=o, product=p, seller=farm, product_name='Tomato', quantity=Decimal('1'),
                             price=Decimal('50.00'))
    return o


class VerifiedSalesTests(TestCase):

    def setUp(self):
        self.farm = seller('vs-farm@test.local')
        self.other = seller('vs-other@test.local')
        self.p = product(self.farm, commodity())
        self.q = product(self.other, commodity('onion', 'Onion'))
        self.buyer = user('vs-buyer@test.local')

    def test_counts_completed_orders_once_each_and_nothing_else(self):
        done = order(self.buyer, self.farm, self.p, Order.Status.COMPLETED)
        order(self.buyer, self.farm, self.p, Order.Status.COMPLETED)
        pending = order(self.buyer, self.farm, self.p, Order.Status.TO_SHIP)
        order(self.buyer, self.farm, self.p, Order.Status.CANCELLED)
        order(self.buyer, self.other, self.q, Order.Status.COMPLETED)
        r = APIClient().get(f'/api/sellers/{self.farm.pk}/')
        self.assertEqual(r.status_code, 200)
        self.assertEqual(r.data['verified_sales_count'], 2)  # two lines in one order count once
        self.assertIn('review_count', r.data)
        # Reviews need the same thing: an order completed in the app.
        self.assertIsNone(eligibility_error(done, self.buyer, self.farm.pk))
        self.assertIn('completed', eligibility_error(pending, self.buyer, self.farm.pk))
