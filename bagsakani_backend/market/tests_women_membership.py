"""SmartPath Women members, per-farm delivery and the farmer's delivery subscription (owner 2026-12-09).

SmartPath Women is faked at the HTTP edge (market.women_link.call), with the
same answers as its `bagsakani` edge function (smartpath-women/docs/BAGSAKANI_LINK.md).
"""
from datetime import timedelta
from decimal import Decimal
from unittest import mock

from django.core.cache import cache
from django.test import TestCase
from django.utils import timezone

from accounts.models import User
from market import farmer_delivery, women_link
from market.models import BuyerProfile, DeliverySeatSubscription, MarketSettings, WoWFundEntry
from market.women_membership import compute_member_pricing, member_discount_percent
from orders.models import Order
from orders.tests_purchase_flow import PurchaseFlowTestCase
from products.models import Product
from sellers.models import SellerProfile

HUB = (10.70, 122.55)
BUYER = ('10.720000', '122.570000')
DAY = '2030-01-09T02:00:00+00:00'


class FakeWomen:
    """SmartPath Women's `bagsakani` function, in memory."""

    def __init__(self):
        self.calls = []
        self.orders = {}
        self.purchases = {}
        self.active = True
        self.package = 'galante'
        self.senior = False
        self.delivery = {'available': True, 'reason': None, 'distance_km': 3.1, 'extra_fee': 0, 'manual': False,
                         'max_kg': 25, 'free_km': 7, 'km_rate': 10, 'max_km': 20, 'min_order': 300}
        self.days = [{'from': DAY, 'label': 'Wed 10:00', 'open': True}]
        self.refuse_order = None

    def area(self):
        return {'id': 'area-1', 'name': 'Jaro Women', 'pickup_place': 'Jaro Hall', 'lat': HUB[0], 'lng': HUB[1],
                'delivery_on': True, 'town_on': True, 'min_order': 300, 'wowfund_percent': 2,
                'free_km': 7, 'km_rate': 10, 'max_km': 20}

    def __call__(self, action, **body):
        self.calls.append((action, body))
        if action == 'link':
            if body['code'] != 'K7MP2QXA':
                raise women_link.WomenRefused('That code is wrong or expired.')
            return {'link_id': 'link-1', 'member_name': 'Ana', 'package': self.package,
                    'senior_or_pwd': self.senior, 'area': self.area()}
        if action == 'member':
            if not self.active:
                return {'active': False}
            out = {'active': True, 'member_name': 'Ana', 'package': self.package, 'senior_or_pwd': self.senior,
                   'area': self.area()}
            if 'lat' in body:
                kg = body.get('weight_kg') or 0
                d = dict(self.delivery)
                if kg > d['max_kg']:
                    d.update(available=False, reason='too_heavy')
                out.update(delivery=d, days=self.days)
            return out
        if action == 'order':
            if self.refuse_order:
                raise women_link.WomenRefused(self.refuse_order)
            self.orders[body['external_id']] = body
            return {'order_id': 'w-1', 'external_id': body['external_id'], 'status': 'waiting_goods'}
        if action == 'cancel':
            self.orders.pop(body['external_id'], None)
            return {'status': 'cancelled'}
        if action == 'purchase':
            if body.get('status') == 'void':
                self.purchases[body['external_id']]['status'] = 'void'
                return self.purchases[body['external_id']]
            amt = round(body['goods_total'] * 0.02, 2)
            self.purchases[body['external_id']] = {'status': 'completed', 'wowfund_amount': amt}
            return self.purchases[body['external_id']]
        if action == 'updates':
            return {'orders': []}
        raise AssertionError(action)


class WomenTestCase(PurchaseFlowTestCase):
    def setUp(self):
        super().setUp()
        from market.testing import use_rates_of_2026_11

        use_rates_of_2026_11(women_group_delivery_enabled=True)
        cache.clear()
        self.women = FakeWomen()
        p = mock.patch('market.women_link.call', side_effect=self.women)
        p.start()
        self.addCleanup(p.stop)
        # Group delivery is paid in the app: online payment is on in these tests.
        o = mock.patch('escrow.services.online_available', return_value=True)
        o.start()
        self.addCleanup(o.stop)
        # Farm A: 2 km from the group's pickup place (can bring goods there).
        self.seller.latitude, self.seller.longitude = Decimal('10.710000'), Decimal('122.560000')
        self.seller.save(update_fields=['latitude', 'longitude'])
        self.plain.price = Decimal('100.00')
        self.plain.quantity = Decimal('50.00')
        self.plain.save(update_fields=['price', 'quantity'])
        # Farm B: about 11 km from the pickup place, its own motorcycle.
        u = User.objects.create_user(email='farmb@flow.test', password='TestPass123!', name='Farm B')
        u.role = User.Role.SELLER
        u.save()
        self.farm_b = SellerProfile.objects.create(
            user=u, shop_name='Farm B', address='Pavia', phone='09170000002', status=SellerProfile.Status.APPROVED,
            latitude=Decimal('10.760000'), longitude=Decimal('122.600000'), delivery_enabled=True)
        self.eggs = Product.objects.create(seller=self.farm_b, name='Eggs', price=Decimal('80.00'),
                                           quantity=Decimal('40.00'), unit='kg', municipality='Pavia')

    def link(self):
        self.as_buyer()
        r = self.client.post('/api/market/women/', {'code': 'k7mp-2qxa'}, format='json')
        self.assertEqual(r.status_code, 200, r.data)
        return r

    def trial(self, seller, vehicle='motorcycle'):
        self.client.force_authenticate(user=seller.user)
        r = self.client.post('/api/market/delivery-seat/', {'vehicle': vehicle}, format='json')
        self.as_buyer()
        return r

    def checkout(self, farm_delivery, payment='ONLINE', items=None, day=DAY):
        payload = self.order_payload(
            payment_method=payment, recipient_name='Ana', recipient_phone='09171234567',
            delivery_address='Purok 2, Jaro', delivery_latitude=BUYER[0], delivery_longitude=BUYER[1],
            items=items or [{'product_id': self.plain.id, 'quantity': '4.00'},
                            {'product_id': self.eggs.id, 'quantity': '2.00'}],
            farm_delivery=farm_delivery, group_day=day)
        payload.pop('transaction_method')
        return self.client.post('/api/orders/', payload, format='json')


class LinkAndPricesTests(WomenTestCase):
    def test_member_only_by_code_never_by_email(self):
        # A profile marked active without a link (old email sync) gets nothing.
        BuyerProfile.objects.create(user=self.buyer, women_member_active=True, women_package='GALANTE')
        self.assertEqual(member_discount_percent(self.buyer), Decimal('0'))
        self.as_buyer()
        r = self.client.post('/api/market/women/', {'code': 'WRONG123'}, format='json')
        self.assertEqual(r.status_code, 409)
        self.assertIn('wrong or expired', r.data['error'])
        r = self.client.post('/api/market/women/', {'code': 'abc'}, format='json')
        self.assertEqual(r.status_code, 400)
        self.link()
        bp = BuyerProfile.objects.get(user=self.buyer)
        self.assertEqual((bp.women_link_id, bp.women_package, bp.women_area_name), ('link-1', 'GALANTE', 'Jaro Women'))
        self.assertEqual(member_discount_percent(self.buyer), Decimal('6.00'))

    def test_levels_senior_takes_the_higher_never_stacked(self):
        self.women.package, self.women.senior = 'basic', True
        self.link()
        self.assertEqual(member_discount_percent(self.buyer), Decimal('5.00'))
        self.women.package = 'galante'
        women_link.status(self.buyer, force=True)
        self.assertEqual(member_discount_percent(self.buyer), Decimal('6.00'))

    def test_leaving_women_ends_the_discount(self):
        self.link()
        self.women.active = False
        women_link.status(self.buyer, force=True)
        self.assertEqual(compute_member_pricing(self.buyer, Decimal('1000'))[0], Decimal('0'))

    def test_women_down_keeps_a_day_then_stops(self):
        self.link()
        self.women.active = True
        with mock.patch('market.women_link.call', side_effect=women_link.WomenUnavailable()):
            cache.clear()
            self.assertTrue(women_link.status(self.buyer)['active'])
            BuyerProfile.objects.filter(user=self.buyer).update(women_synced_at=timezone.now() - timedelta(days=2))
            self.assertFalse(women_link.status(self.buyer)['active'])

    def test_status_tells_the_app_her_discount_and_the_wowfund_share(self):
        self.link()
        r = self.client.get('/api/market/women/')
        self.assertEqual((r.data['discount_percent'], r.data['wowfund_percent']), ('6.00', '2.00'))
        self.women.active = False
        r = self.client.get('/api/market/women/?fresh=1')
        self.assertEqual(r.data['discount_percent'], '0')

    def test_unlink(self):
        self.link()
        self.assertEqual(self.client.delete('/api/market/women/').status_code, 204)
        self.assertEqual(member_discount_percent(self.buyer), Decimal('0'))


class FarmerFeeTests(TestCase):
    def seller(self, **kw):
        s = SellerProfile(shop_name='x', max_delivery_km=Decimal('15'), handling_fee_per_kg=Decimal('2'),
                          handling_fee_max=Decimal('200'))
        for k, v in kw.items():
            setattr(s, k, v)
        return s

    def test_tricycle_10km_60kg(self):
        q = farmer_delivery.quote(self.seller(), 'tricycle', 10, 60)
        # distance 100 + 5x18 + 3x22 = 256; empty trip home (10-5) x 22 x 50% = 55;
        # 10 kg over 50 at P1 = 10; handling 60 kg x P2 = 120 (under P200).
        self.assertEqual(q['breakdown'], {'distance': Decimal('256.00'), 'return_trip': Decimal('55.00'),
                                          'weight': Decimal('10.00'), 'handling': Decimal('120.00')})
        self.assertEqual(q['fee'], Decimal('441.00'))

    def test_limits(self):
        self.assertEqual(farmer_delivery.quote(self.seller(), 'motorcycle', 3, 30)['reason'], 'too_heavy')
        self.assertEqual(farmer_delivery.quote(self.seller(), 'motorcycle', 16, 5)['reason'], 'too_far')
        self.assertEqual(farmer_delivery.quote(self.seller(max_delivery_km=Decimal('99')), 'truck', 41, 5)['reason'],
                         'too_far', 'the platform cap is 40 km whatever the farmer sets')
        self.assertEqual(farmer_delivery.quote(self.seller(), 'motorcycle', None, 5)['reason'], 'no_pin')

    def test_short_trip_has_no_return_charge_and_handling_is_capped(self):
        q = farmer_delivery.quote(self.seller(handling_fee_per_kg=Decimal('2'), handling_fee_max=Decimal('50')),
                                  'multicab', 4, 150)
        self.assertEqual(q['breakdown']['return_trip'], Decimal('0.00'))
        self.assertEqual(q['breakdown']['handling'], Decimal('50.00'))
        self.assertEqual(q['breakdown']['distance'], Decimal('275.00'))  # 250 + 1 km x 25

    def test_farmer_cannot_set_more_than_the_caps(self):
        from sellers.serializers import SellerProfileSerializer

        cfg = MarketSettings.get()
        self.assertEqual(cfg.delivery_seat_monthly_fee, Decimal('300.00'))
        for field, bad in (('handling_fee_per_kg', Decimal('2.50')), ('handling_fee_max', Decimal('201')),
                           ('max_delivery_km', Decimal('41'))):
            with self.assertRaises(Exception):
                getattr(SellerProfileSerializer(), f'validate_{field}')(bad)


class SubscriptionTests(WomenTestCase):
    def test_free_month_once_then_farmer_option_appears(self):
        self.as_buyer()
        opts = self.client.post('/api/market/delivery-options/', {
            'items': [{'product_id': self.eggs.id, 'quantity': '2'}], 'lat': BUYER[0], 'lng': BUYER[1]},
            format='json').data
        self.assertEqual(opts['farms'][0]['options']['farmer']['reason'], 'no_subscription')
        self.assertEqual(self.trial(self.farm_b).status_code, 200)
        r = self.trial(self.farm_b)
        self.assertEqual(r.status_code, 409, 'the free month is once')
        opts = self.client.post('/api/market/delivery-options/', {
            'items': [{'product_id': self.eggs.id, 'quantity': '2'}], 'lat': BUYER[0], 'lng': BUYER[1]},
            format='json').data
        farmer = opts['farms'][0]['options']['farmer']
        self.assertTrue(farmer['available'])
        seat = DeliverySeatSubscription.objects.get(seller=self.farm_b)
        self.assertTrue(seat.is_trial)
        self.assertEqual((seat.ends_at - seat.starts_at).days, 30)

    def test_expired_trial_turns_farmer_delivery_off(self):
        self.trial(self.farm_b)
        DeliverySeatSubscription.objects.filter(seller=self.farm_b).update(ends_at=timezone.now() - timedelta(minutes=1))
        opts = self.client.post('/api/market/delivery-options/', {
            'items': [{'product_id': self.eggs.id, 'quantity': '2'}], 'lat': BUYER[0], 'lng': BUYER[1]},
            format='json').data
        self.assertEqual(opts['farms'][0]['options']['farmer']['reason'], 'no_subscription')


class CheckoutTests(WomenTestCase):
    def test_non_member_pickup_or_subscribed_farmer_only(self):
        self.trial(self.farm_b)
        self.as_buyer()
        r = self.checkout({str(self.seller.pk): 'group', str(self.farm_b.pk): 'farmer'})
        self.assertEqual(r.status_code, 400)
        self.assertIn('SmartPath Women members', str(r.data))
        r = self.checkout({str(self.seller.pk): 'pickup', str(self.farm_b.pk): 'farmer'})
        self.assertEqual(r.status_code, 201, r.data)
        order = Order.objects.get(pk=r.data['order']['id'])
        self.assertEqual(order.transaction_method, Order.TransactionMethod.DELIVERY)
        fee = Decimal(next(c for c in order.delivery_choices if c['method'] == 'farmer')['fee'])
        self.assertEqual(order.shipping_fee, fee)
        self.assertEqual(order.member_discount_amount, Decimal('0.00'))

    def test_member_cart_from_two_farms_group_and_farmer(self):
        self.trial(self.farm_b)
        self.link()
        r = self.checkout({str(self.seller.pk): 'group', str(self.farm_b.pk): 'farmer'}, payment='COD')
        self.assertEqual(r.status_code, 400, 'group delivery is paid in the app')
        self.assertIn('paid in the app', str(r.data))
        r = self.checkout({str(self.seller.pk): 'group', str(self.farm_b.pk): 'farmer'})
        self.assertEqual(r.status_code, 201, r.data)
        order = Order.objects.get(pk=r.data['order']['id'])
        # Women got only farm A's goods (P400, 4 kg), for the chosen day.
        sent = self.women.orders[order.order_number]
        self.assertEqual((sent['goods_total'], sent['weight_kg'], sent['slot']), (400.0, 4.0, DAY))
        self.assertIn('Flow Farm', sent['farmers'])
        self.assertNotIn('Farm B', sent['farmers'])
        self.assertEqual(order.women_status, 'waiting_goods')
        # Galante 6% off P560 goods; delivery: farm B's fee only (group is free within 7 km).
        self.assertEqual(order.member_discount_amount, Decimal('33.60'))
        farm_fee = Decimal(next(c for c in order.delivery_choices if c['method'] == 'farmer')['fee'])
        self.assertEqual(order.shipping_fee, farm_fee)
        group = next(c for c in order.delivery_choices if c['method'] == 'group')
        self.assertEqual(group['bring_to'], 'Jaro Hall')
        # Farm A brings it to the group; it cannot book its own delivery.
        from delivery_link import services
        with self.assertRaises(services.BookingError) as e:
            services._check_order(order, self.seller)
        self.assertIn('Jaro Hall', e.exception.message)
        # Farm A's day list shows the drop at the pickup place.
        self.client.force_authenticate(user=self.seller_user)
        lst = self.client.get('/api/market/farmer-deliveries/').data
        self.assertEqual(lst['group_drops'][0]['bring_to'], 'Jaro Hall')
        self.client.force_authenticate(user=self.farm_b.user)
        lst = self.client.get('/api/market/farmer-deliveries/').data
        self.assertEqual(lst['route'][0]['order_number'], order.order_number)

    def test_distance_fee_past_7km_is_charged_at_checkout(self):
        self.link()
        self.women.delivery.update(distance_km=9.4, extra_fee=30)
        r = self.checkout({str(self.seller.pk): 'group', str(self.farm_b.pk): 'pickup'})
        self.assertEqual(r.status_code, 201, r.data)
        order = Order.objects.get(pk=r.data['order']['id'])
        self.assertEqual((order.shipping_fee, order.group_extra_fee), (Decimal('30.00'), Decimal('30.00')))

    def test_group_delivery_is_off_unless_switched_on(self):
        """Owner 2026-12-09: no group delivery; members keep the discount."""
        cfg = MarketSettings.get()
        cfg.women_group_delivery_enabled = False
        cfg.save()
        self.link()
        r = self.checkout({str(self.seller.pk): 'group', str(self.farm_b.pk): 'pickup'})
        self.assertEqual(r.status_code, 400)
        self.assertIn('group delivery is not offered', str(r.data))
        r = self.checkout({str(self.seller.pk): 'pickup', str(self.farm_b.pk): 'pickup'})
        self.assertEqual(r.status_code, 201, r.data)
        self.assertGreater(Order.objects.get(pk=r.data['order']['id']).member_discount_amount, 0)

    def test_group_drop_costs_p30_and_is_free_from_p2000(self):
        """Owner 2026-12-09: simple, in pesos. P30 per group drop; free when the group part is P2,000+."""
        cfg = MarketSettings.get()
        cfg.women_group_drop_fee, cfg.women_group_free_from = Decimal('30.00'), Decimal('2000.00')
        cfg.save()
        self.link()
        r = self.checkout({str(self.seller.pk): 'group', str(self.farm_b.pk): 'pickup'})
        self.assertEqual(r.status_code, 201, r.data)
        order = Order.objects.get(pk=r.data['order']['id'])
        self.assertEqual(order.shipping_fee, Decimal('30.00'))  # P400 of goods by group
        self.assertEqual(order.group_extra_fee, Decimal('0.00'))  # the P30 is not the group's km fee
        self.assertEqual(next(c for c in order.delivery_choices if c['method'] == 'group')['drop_fee'], '30.00')
        cfg.women_group_free_from = Decimal('400.00')
        cfg.save()
        r = self.checkout({str(self.seller.pk): 'group', str(self.farm_b.pk): 'pickup'})
        self.assertEqual(r.status_code, 201, r.data)
        self.assertEqual(Order.objects.get(pk=r.data['order']['id']).shipping_fee, Decimal('0.00'))

    def test_group_needs_p300_open_day_and_light_enough(self):
        self.link()
        small = [{'product_id': self.plain.id, 'quantity': '2.00'}]
        r = self.checkout({str(self.seller.pk): 'group'}, items=small)
        self.assertIn('P300', str(r.data))
        r = self.checkout({str(self.seller.pk): 'group'}, items=[{'product_id': self.plain.id, 'quantity': '4.00'}],
                          day='2030-01-10T02:00:00+00:00')
        self.assertIn('open delivery days', str(r.data))
        heavy = [{'product_id': self.plain.id, 'quantity': '30.00'}]
        r = self.checkout({str(self.seller.pk): 'group'}, items=heavy)
        self.assertEqual(r.status_code, 400)
        self.assertEqual(Order.objects.count(), 0)

    def test_a_cart_without_group_sends_group_day_null(self):
        self.as_buyer()
        r = self.checkout({str(self.seller.pk): 'pickup', str(self.farm_b.pk): 'pickup'}, day=None)
        self.assertEqual(r.status_code, 201, r.data)

    def test_far_farm_cannot_use_group(self):
        self.link()
        r = self.checkout({str(self.seller.pk): 'pickup', str(self.farm_b.pk): 'group'})
        self.assertIn('too far from your SmartPath Women group', str(r.data))

    def test_women_refusal_undoes_the_whole_order(self):
        self.link()
        self.women.refuse_order = 'That delivery day is full (the riders\' load). Choose another day.'
        before = Product.objects.get(pk=self.plain.pk).quantity
        r = self.checkout({str(self.seller.pk): 'group', str(self.farm_b.pk): 'pickup'})
        self.assertEqual(r.status_code, 400)
        self.assertIn('day is full', str(r.data))
        self.assertEqual(Order.objects.count(), 0)
        self.assertEqual(Product.objects.get(pk=self.plain.pk).quantity, before, 'stock given back')

    def test_old_app_without_farm_choices_still_works_and_gets_no_free_ride(self):
        self.link()
        self.enable_delivery()
        payload = self.order_payload(transaction_method='DELIVERY', recipient_name='Ana', recipient_phone='09171234567',
                                     delivery_address='Jaro', delivery_latitude=BUYER[0], delivery_longitude=BUYER[1],
                                     items=[{'product_id': self.plain.id, 'quantity': '4.00'}])
        r = self.client.post('/api/orders/', payload, format='json')
        self.assertEqual(r.status_code, 201, r.data)
        order = Order.objects.get(pk=r.data['order']['id'])
        self.assertGreater(order.shipping_fee, 0, 'no group order was booked, so no free delivery')
        self.assertEqual(order.member_discount_amount, Decimal('24.00'))


class WoWFundTests(WomenTestCase):
    def test_two_percent_on_completion_and_void_on_cancel(self):
        self.link()
        r = self.checkout({str(self.seller.pk): 'pickup', str(self.farm_b.pk): 'pickup'})
        self.assertEqual(r.status_code, 201, r.data)
        order = Order.objects.get(pk=r.data['order']['id'])
        self.assertFalse(WoWFundEntry.objects.exists(), 'nothing until the purchase is finished')
        with self.captureOnCommitCallbacks(execute=True):
            order.status = Order.Status.COMPLETED
            order.save()
        e = WoWFundEntry.objects.get(order=order)
        self.assertEqual((e.report_status, e.women_amount), ('reported', Decimal('11.20')))  # 2% of P560
        with self.captureOnCommitCallbacks(execute=True):
            order.status = Order.Status.CANCELLED
            order.save()
        e.refresh_from_db()
        self.assertEqual(e.report_status, 'voided')
        self.assertEqual(self.women.purchases[order.order_number]['status'], 'void')

    def test_women_down_keeps_the_report_queued(self):
        self.link()
        r = self.checkout({str(self.seller.pk): 'pickup', str(self.farm_b.pk): 'pickup'})
        order = Order.objects.get(pk=r.data['order']['id'])
        with mock.patch('market.women_link.call', side_effect=women_link.WomenUnavailable()):
            with self.captureOnCommitCallbacks(execute=True):
                order.status = Order.Status.COMPLETED
                order.save()
        self.assertEqual(WoWFundEntry.objects.get(order=order).report_status, 'pending')
        self.assertEqual(women_link.flush_purchases(), 1)
        self.assertEqual(WoWFundEntry.objects.get(order=order).report_status, 'reported')

    def test_cancelling_a_group_order_calls_off_the_women_leg(self):
        self.link()
        r = self.checkout({str(self.seller.pk): 'group', str(self.farm_b.pk): 'pickup'})
        order = Order.objects.get(pk=r.data['order']['id'])
        self.assertIn(order.order_number, self.women.orders)
        with self.captureOnCommitCallbacks(execute=True):
            order.status = Order.Status.CANCELLED
            order.save()
        self.assertNotIn(order.order_number, self.women.orders)
