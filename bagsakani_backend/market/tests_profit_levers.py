"""Tests for Item 7 profit levers: platform fee, min commission, pickup points, agents, boosts, farm inputs."""
from datetime import timedelta
from decimal import Decimal

from django.test import TestCase
from django.utils import timezone
from rest_framework.test import APIClient

from accounts.models import User
from delivery_link.services import _package
from market.commission import apply_to_order
from market.models import (
    AgentEarning,
    MarketSettings,
    OnboardingAgent,
    PickupPoint,
    StoreBoost,
)
from market.profit_levers import (
    assign_order_to_pickup_point,
    link_farmer_to_agent,
    record_agent_earnings_for_order,
)
from orders.models import Order, OrderItem
from products.categories import SELLER_CATEGORY_CHOICES
from products.models import Category, Product
from sellers.models import SellerProfile


class ProfitLeversTests(TestCase):

    def setUp(self):
        self.buyer = User.objects.create_user(email='b-pl@test.ph', password='pw', name='Buyer')
        self.seller_user = User.objects.create_user(email='s-pl@test.ph', password='pw', name='Seller', role='SELLER')
        self.seller = SellerProfile.objects.create(user=self.seller_user, shop_name='Farm PL')
        self.cat = Category.objects.create(name='Vegetables')
        self.product = Product.objects.create(
            seller=self.seller, category=self.cat, name='Eggplant', price=Decimal('50.00'), quantity=Decimal('50.00'),
        )
        self.client = APIClient()

    def test_buyer_platform_fee_and_min_commission_floor(self):
        cfg = MarketSettings.get()
        cfg.buyer_platform_fee = Decimal('10.00')
        cfg.min_commission_per_order = Decimal('15.00')
        cfg.seller_commission_percent = Decimal('6.00')
        cfg.suki_commission_percent = Decimal('4.00')
        cfg.save()

        # Small order: 2 kg * 50 = 100.00 -> 6% is 6.00, raised to min floor 15.00
        order = Order.objects.create(
            user=self.buyer, subtotal=Decimal('100.00'), shipping_fee=Decimal('0.00'),
            buyer_platform_fee=cfg.buyer_platform_fee, total_amount=Decimal('110.00'),
        )
        OrderItem.objects.create(
            order=order, product=self.product, seller=self.seller,
            product_name='Eggplant', quantity=Decimal('2.00'), price=Decimal('50.00'),
        )
        apply_to_order(order)
        order.refresh_from_db()
        self.assertEqual(order.commission_amount, Decimal('15.00'))
        self.assertEqual(order.seller_net, Decimal('85.00'))
        self.assertEqual(order.buyer_platform_fee, Decimal('10.00'))

    def test_pickup_point_and_public_list(self):
        pt = PickupPoint.objects.create(
            name='Aling Nena Sari-Sari', kind=PickupPoint.Kind.SARI_SARI,
            address='Poblacion, Sibalom', municipality='Sibalom', fee_per_parcel=Decimal('5.00'),
            schedule_label='Mon/Wed/Fri 9AM-5PM',
        )
        order = Order.objects.create(user=self.buyer, subtotal=Decimal('200.00'), total_amount=Decimal('200.00'))
        parcel = assign_order_to_pickup_point(order, pt)
        self.assertEqual(parcel.fee_earned, Decimal('5.00'))

        r = self.client.get('/api/market/pickup-points/?municipality=Sibalom')
        self.assertEqual(r.status_code, 200)
        self.assertEqual(len(r.data), 1)
        self.assertEqual(r.data[0]['fee_per_parcel'], '5.00')

    def test_onboarding_agent_first_sale_and_3_month_share(self):
        agent = OnboardingAgent.objects.create(
            name='Ate Rosa', code='AGT-ROSA', first_sale_bonus=Decimal('50.00'),
            sales_share_percent=Decimal('1.00'), share_months=3,
        )
        link = link_farmer_to_agent(self.seller, 'agt-rosa')
        self.assertIsNotNone(link)

        o1 = Order.objects.create(user=self.buyer, subtotal=Decimal('1000.00'), total_amount=Decimal('1000.00'))
        OrderItem.objects.create(
            order=o1, product=self.product, seller=self.seller,
            product_name='Eggplant', quantity=Decimal('20.00'), price=Decimal('50.00'),
        )
        record_agent_earnings_for_order(o1)
        # First sale PHP 50 + 1% of 1000 = PHP 10
        self.assertEqual(AgentEarning.objects.filter(agent=agent, kind=AgentEarning.Kind.FIRST_SALE).get().amount, Decimal('50.00'))
        self.assertEqual(AgentEarning.objects.filter(agent=agent, kind=AgentEarning.Kind.SALES_SHARE).get().amount, Decimal('10.00'))

        # Second order: only 1% share, no duplicate first-sale bonus
        o2 = Order.objects.create(user=self.buyer, subtotal=Decimal('500.00'), total_amount=Decimal('500.00'))
        OrderItem.objects.create(
            order=o2, product=self.product, seller=self.seller,
            product_name='Eggplant', quantity=Decimal('10.00'), price=Decimal('50.00'),
        )
        record_agent_earnings_for_order(o2)
        self.assertEqual(AgentEarning.objects.filter(agent=agent, kind=AgentEarning.Kind.FIRST_SALE).count(), 1)
        self.assertEqual(AgentEarning.objects.filter(agent=agent, kind=AgentEarning.Kind.SALES_SHARE).count(), 2)

    def test_featured_store_boosts_endpoint(self):
        now = timezone.now()
        StoreBoost.objects.create(
            seller=self.seller, starts_at=now - timedelta(hours=1), ends_at=now + timedelta(days=7),
            amount_paid=Decimal('150.00'), priority=20, is_active=True,
        )
        r = self.client.get('/api/market/featured-stores/')
        self.assertEqual(r.status_code, 200)
        self.assertEqual(len(r.data), 1)
        self.assertEqual(r.data[0]['shop_name'], 'Farm PL')

    def test_farm_inputs_category_and_return_trip_flag(self):
        self.assertIn('Farm Inputs (Seeds, Feeds & Fertilizer)', SELLER_CATEGORY_CHOICES)
        inputs_cat = Category.objects.create(name='Farm Inputs (Seeds, Feeds & Fertilizer)')
        fert = Product.objects.create(
            seller=self.seller, category=inputs_cat, name='Urea Fertilizer', price=Decimal('1200.00'), quantity=Decimal('10.00'),
        )
        order = Order.objects.create(user=self.buyer, subtotal=Decimal('1200.00'), total_amount=Decimal('1200.00'))
        item = OrderItem.objects.create(
            order=order, product=fert, seller=self.seller,
            product_name='Urea Fertilizer', quantity=Decimal('1.00'), price=Decimal('1200.00'), unit='sack',
        )
        pkg = _package([item])
        self.assertTrue(pkg['return_trip_eligible'])
