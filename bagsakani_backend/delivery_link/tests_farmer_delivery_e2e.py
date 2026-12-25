from datetime import timedelta
from decimal import Decimal

from django.test import TestCase
from django.utils import timezone
from rest_framework.test import APIClient

from market import delivery_plan
from market.models import DeliverySeatSubscription, MarketSettings
from orders.models import Order, OrderEvent

from .tests import commodity, product, relax_trust, seller, user


class FarmerDeliveryOnlyEndToEndTests(TestCase):
    def setUp(self):
        MarketSettings.objects.get_or_create(pk=1)
        relax_trust()
        now = timezone.now()
        self.tomato = commodity()

        # Store A: has active 30-day trial Farmer Own-Vehicle Seat
        self.seller_a = seller('farm.a@e2e.local', lat='10.822600', lng='122.533600')
        self.seller_a.delivery_enabled = True
        self.seller_a.save(update_fields=['delivery_enabled'])
        DeliverySeatSubscription.objects.create(
            kind=DeliverySeatSubscription.SeatKind.FARMER_OWN_VEHICLE,
            seller=self.seller_a,
            vehicle=DeliverySeatSubscription.Vehicle.TRICYCLE,
            is_trial=True,
            starts_at=now - timedelta(days=1),
            ends_at=now + timedelta(days=29),
            is_active=True,
        )
        self.prod_a = product(self.seller_a, self.tomato, qty='50', price='65.00')

        # Store B: no Farmer Delivery subscription (pickup only)
        self.seller_b = seller('farm.b@e2e.local', lat='10.775000', lng='122.543000')
        self.seller_b.delivery_enabled = True
        self.seller_b.save(update_fields=['delivery_enabled'])
        self.prod_b = product(self.seller_b, self.tomato, qty='30', price='120.00')

        self.buyer = user('buyer@e2e.local', name='Buyer One', phone='09171234567')

    def test_single_and_multi_store_routing_plan(self):
        # Single store: Farmer Delivery available with precomputed fee
        single = delivery_plan.plan(
            self.buyer,
            [(self.prod_a, Decimal('5'), self.prod_a.price)],
            10.8000,
            122.5400,
        )
        self.assertFalse(single['delivery_connected'])
        self.assertEqual(len(single['farms']), 1)
        farm_a_opts = single['farms'][0]['options']
        self.assertTrue(farm_a_opts['pickup']['available'])
        self.assertTrue(farm_a_opts['farmer']['available'])
        self.assertGreater(Decimal(str(farm_a_opts['farmer']['fee'])), Decimal('0.00'))

        # Multi-store: splits per farm independently
        multi = delivery_plan.plan(
            self.buyer,
            [
                (self.prod_a, Decimal('5'), self.prod_a.price),
                (self.prod_b, Decimal('2'), self.prod_b.price),
            ],
            10.8000,
            122.5400,
        )
        self.assertEqual(len(multi['farms']), 2)
        by_seller = {f['seller_id']: f['options'] for f in multi['farms']}
        self.assertTrue(by_seller[self.seller_a.pk]['farmer']['available'])
        self.assertFalse(by_seller[self.seller_b.pk]['farmer']['available'])
        self.assertEqual(by_seller[self.seller_b.pk]['farmer']['reason'], 'no_subscription')
        self.assertTrue(by_seller[self.seller_b.pk]['pickup']['available'])

    def test_one_store_farmer_delivery_order_to_completion(self):
        client = APIClient()
        client.force_authenticate(user=self.buyer)

        # 1. Customer orders from Store A using Farmer Delivery only (COD)
        with self.captureOnCommitCallbacks(execute=True):
            resp = client.post(
                '/api/orders/',
                {
                    'payment_method': 'COD',
                    'recipient_name': 'Buyer One',
                    'recipient_phone': '09171234567',
                    'delivery_address': 'Aldeguer St, Iloilo City',
                    'delivery_latitude': '10.800000',
                    'delivery_longitude': '122.540000',
                    'farm_delivery': {str(self.seller_a.pk): 'farmer'},
                    'items': [{'product_id': self.prod_a.pk, 'quantity': '5'}],
                },
                format='json',
            )
        self.assertEqual(resp.status_code, 201, resp.data)
        order = Order.objects.get(pk=resp.data['order']['id'])
        self.assertEqual(order.status, Order.Status.TO_SHIP)
        self.assertGreater(order.shipping_fee, Decimal('0.00'))
        self.assertEqual(order.delivery_choices[0]['method'], 'farmer')
        self.assertEqual(order.delivery_choices[0]['seller_id'], self.seller_a.pk)

        # 2. Seller (Farmer) marks To Receive (out for delivery)
        client.force_authenticate(user=self.seller_a.user)
        step = client.patch(
            f'/api/orders/seller/{order.pk}/status/',
            {'status': Order.Status.TO_RECEIVE},
            format='json',
        )
        self.assertEqual(step.status_code, 200, step.content)

        # 3. Buyer confirms delivery received -> Completed
        client.force_authenticate(user=self.buyer)
        rec = client.post(f'/api/orders/{order.pk}/receive/', {}, format='json')
        self.assertEqual(rec.status_code, 200, rec.content)

        order.refresh_from_db()
        self.assertEqual(order.status, Order.Status.COMPLETED)
        self.assertTrue(OrderEvent.objects.filter(order=order).exists())
