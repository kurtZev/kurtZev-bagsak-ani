from decimal import Decimal
from unittest.mock import patch

from django.core.cache import cache
from django.test import TestCase, override_settings

from accounts.models import User
from market import delivery_plan
from market.models import MarketSettings
from sellers.models import SellerProfile

from . import services


class UrgentPrecomputeTests(TestCase):
    def setUp(self):
        cache.clear()
        MarketSettings.objects.get_or_create(pk=1)
        self.user = User.objects.create_user(
            email='farmer.urgent@test.local',
            password='Password123!',
            name='Urgent Farm',
        )
        self.seller = SellerProfile.objects.create(
            user=self.user,
            shop_name='Santa Barbara Farm',
            latitude=Decimal('10.822600'),
            longitude=Decimal('122.533600'),
        )

    def test_short_urgent_trip_has_free_return_leg(self):
        res = services.precompute_urgent_roundtrip_fare(distance_km=4, kg=10)
        self.assertEqual(res['outbound_fare'], Decimal('77.00'))
        self.assertEqual(res['return_fare'], Decimal('0.00'))
        self.assertEqual(res['fee'], Decimal('77.00'))
        self.assertEqual(res['round_trip_km'], Decimal('8.00'))

    def test_long_urgent_trip_computes_reasonable_roundtrip(self):
        res = services.precompute_urgent_roundtrip_fare(distance_km=15, kg=25, outbound_fare=Decimal('195.00'))
        # 15 km - 5 km free = 10 km billable * P10/km (25 kg tricycle) * 50% = P50.00
        self.assertEqual(res['outbound_fare'], Decimal('195.00'))
        self.assertEqual(res['return_billable_km'], Decimal('10.00'))
        self.assertEqual(res['return_fare'], Decimal('50.00'))
        self.assertEqual(res['fee'], Decimal('245.00'))
        self.assertLessEqual(res['return_fare'], res['outbound_fare'] * Decimal('0.50'))
        self.assertEqual(res['round_trip_km'], Decimal('30.00'))

    @override_settings(BAGSAKANI_DELIVERY_URL='https://delivery.test/functions/v1/partner', BAGSAKANI_DELIVERY_KEY='k')
    def test_trip_quote_and_delivery_plan_include_urgent_precomputation(self):
        fake_quote = {
            'delivery_possible': True,
            'quoted_fare': '150.00',
            'distance_km': 12.0,
            'riders': [{'rider_id': 7, 'own': True}],
            'delivery_day': {
                'fare': '90.00',
                'slots': [{'open': True, 'from': '2026-12-26T08:00:00Z', 'to': '2026-12-26T12:00:00Z', 'label': 'Morning'}],
            },
        }
        with patch('delivery_link.client.quote', return_value=fake_quote):
            opt = delivery_plan._deliver_option(self.seller, 10.6956, 122.5701, 15)

        self.assertTrue(opt['available'])
        self.assertEqual(opt['fee'], Decimal('150.00'))
        self.assertEqual(opt['day']['fee'], Decimal('90.00'))
        self.assertIsNotNone(opt['urgent'])
        self.assertEqual(opt['urgent']['round_trip_km'], Decimal('24.00'))
        # 12 km - 5 km free = 7 km * P8/km * 50% = P28.00
        self.assertEqual(opt['urgent']['return_fare'], Decimal('28.00'))
        self.assertEqual(opt['urgent']['fee'], Decimal('178.00'))
