"""Tests for Women membership tier discounts, WoWFund share, and farmer own-vehicle seat subscriptions."""
from datetime import timedelta
from decimal import Decimal

from django.test import TestCase
from django.utils import timezone

from accounts.models import User
from market.models import BuyerProfile, DeliverySeatSubscription, MarketSettings, WoWFundEntry
from market.women_membership import check_delivery_access, member_discount_percent
from orders.models import Order
from orders.tests_purchase_flow import PurchaseFlowTestCase


class WomenMembershipAndFarmerSeatsTests(PurchaseFlowTestCase):

    def test_women_tiers_and_senior_take_higher_never_stacked(self):
        bp = BuyerProfile.objects.create(
            user=self.buyer, women_member_active=True, women_package='BASIC', women_is_senior=False,
            women_area_name='Sibalom',
        )
        self.assertEqual(member_discount_percent(self.buyer), Decimal('2.00'))

        # Senior on Basic: takes 5% (senior) instead of 2% (basic), not 7%
        bp.women_is_senior = True
        bp.save()
        self.assertEqual(member_discount_percent(self.buyer), Decimal('5.00'))

        # Senior on Galante: takes 6% (galante) instead of 5% (senior), not 11%
        bp.women_package = 'GALANTE'
        bp.save()
        self.assertEqual(member_discount_percent(self.buyer), Decimal('6.00'))

    def test_women_member_gets_discount_free_local_delivery_and_wowfund_entry(self):
        BuyerProfile.objects.create(
            user=self.buyer, women_member_active=True, women_package='GALANTE', women_area_name='Sibalom',
        )
        self.seller.delivery_enabled = True
        self.seller.save(update_fields=['delivery_enabled'])
        self.plain.price = Decimal('100.00')
        self.plain.save(update_fields=['price'])

        self.as_buyer()
        payload = self.order_payload(
            transaction_method='DELIVERY',
            recipient_name='Maria Santos',
            recipient_phone='09171234567',
            delivery_address='Poblacion, Sibalom',
            delivery_latitude='10.789000',
            delivery_longitude='122.012000',
            items=[{'product_id': self.plain.id, 'quantity': '2.00'}],
        )
        r = self.client.post('/api/orders/', payload, format='json')
        self.assertEqual(r.status_code, 201, r.data)
        order = Order.objects.get(pk=r.data['order']['id'])
        # Subtotal 200.00 -> Galante 6% discount = 12.00; free local delivery = 0.00; total = 188.00
        self.assertEqual(order.subtotal, Decimal('200.00'))
        self.assertEqual(order.shipping_fee, Decimal('0.00'))
        self.assertEqual(order.member_discount_amount, Decimal('12.00'))
        self.assertEqual(order.wowfund_amount, Decimal('4.00'))  # 2% of 200
        self.assertEqual(order.total_amount, Decimal('188.00'))

        wf = WoWFundEntry.objects.get(order=order)
        self.assertEqual(wf.area_name, 'Sibalom')
        self.assertEqual(wf.amount, Decimal('4.00'))

    def test_non_member_delivery_blocked_unless_farmer_has_active_seat_subscription(self):
        cfg = MarketSettings.get()
        cfg.enforce_member_or_subscribed_delivery = True
        cfg.save()

        allowed, kind, _ = check_delivery_access(self.buyer, [self.seller], cfg)
        self.assertFalse(allowed)
        self.assertEqual(kind, 'blocked')

        # Farmer subscribes to a PHP 500/month own-vehicle delivery seat -> delivery unlocked!
        now = timezone.now()
        DeliverySeatSubscription.objects.create(
            kind=DeliverySeatSubscription.SeatKind.FARMER_OWN_VEHICLE,
            seller=self.seller,
            monthly_fee=Decimal('500.00'),
            starts_at=now - timedelta(days=1),
            ends_at=now + timedelta(days=29),
            is_active=True,
        )
        allowed2, kind2, _ = check_delivery_access(self.buyer, [self.seller], cfg)
        self.assertTrue(allowed2)
        self.assertEqual(kind2, 'farmer_seat')
