from datetime import timedelta
from decimal import Decimal

from django.test import TestCase
from django.utils import timezone
from rest_framework.test import APIClient

from market.models import BuyerProfile, MarketSettings, ReliabilityEvent
from market.testing import HERE, commodity, product, seller, user
from orders.models import Order

from .models import MatchOffer, Need
from .services import needs as need_actions
from .services.matcher import accept_offer, decline_offer, find_candidates, run_for_commodity, run_for_need

LAT, LNG = HERE
KM = Decimal('0.009')  # about 1 km of latitude


def near(km):
    return LAT + KM * km, LNG


class MatchingBase(TestCase):

    def setUp(self):
        self.tomato = commodity('tomato', 'Tomato')
        self.buyer = user('buyer@m.test', name='Buyer')
        BuyerProfile.objects.create(user=self.buyer, buyer_type='CARINDERIA', latitude=LAT, longitude=LNG)
        self.tomorrow = timezone.localdate() + timedelta(days=1)

    def farmer(self, email, km, delivery=True):
        lat, lng = near(km)
        return seller(email, lat=lat, lng=lng, delivery=delivery)

    def need(self, qty='20', com=None, **kw):
        kw.setdefault('needed_by', self.tomorrow)
        return Need.objects.create(buyer=self.buyer, commodity=com or self.tomato, quantity=Decimal(qty),
                                   unit=kw.pop('unit', 'kg'), latitude=LAT, longitude=LNG, **kw)

    def client_for(self, u):
        c = APIClient()
        c.force_authenticate(u)
        return c


class MatcherTests(MatchingBase):

    def test_nearest_farmer_with_enough_gets_the_whole_need(self):
        a = self.farmer('a@m.test', 2)
        b = self.farmer('b@m.test', 10)
        product(a, self.tomato, qty='50')
        product(b, self.tomato, qty='50')
        need = self.need('20')
        offers = run_for_need(need)
        self.assertEqual([o.seller for o in offers], [a])
        self.assertEqual(offers[0].need_qty, Decimal('20.00'))
        self.assertTrue(any('km away' in r for r in offers[0].reasons))
        self.assertIn('Has all 20 kg', offers[0].reasons)

    def test_never_matched_with_own_listing(self):
        me = seller('self@m.test')
        product(me, self.tomato, qty='50')
        need = Need.objects.create(buyer=me.user, commodity=self.tomato, quantity=5, unit='kg',
                                   needed_by=self.tomorrow, latitude=LAT, longitude=LNG)
        self.assertEqual(run_for_need(need), [])
        self.assertEqual(need.offers.count(), 0)

    def test_out_of_reach_and_not_delivering(self):
        far = self.farmer('far@m.test', 30)
        product(far, self.tomato, qty='50')
        nodel = self.farmer('nodel@m.test', 3, delivery=False)
        product(nodel, self.tomato, qty='50')
        self.assertEqual(run_for_need(self.need('5')), [])  # delivery system not configured in tests
        pickup = self.need('5', delivery=Need.Delivery.PICKUP, needed_by=self.tomorrow + timedelta(days=1))
        self.assertEqual([o.seller for o in run_for_need(pickup)], [nodel])

    def test_split_across_farmers_and_capped(self):
        cfg = MarketSettings.get()
        farmers = [self.farmer(f'f{i}@m.test', i + 1) for i in range(5)]
        for f in farmers:
            product(f, self.tomato, qty='2')
        offers = run_for_need(self.need('10'))
        self.assertEqual(len(offers), cfg.max_sellers_per_need)
        self.assertEqual(sum(o.need_qty for o in offers), Decimal('6.00'))

    def test_price_limit_and_units(self):
        rice = commodity('rice', 'Rice', unit='kg', allowed_units=['kg', 'sako'], unit_kg={'sako': 50})
        cheap = self.farmer('cheap@m.test', 1)
        dear = self.farmer('dear@m.test', 1)
        product(cheap, rice, qty='60', price='45.00')
        product(dear, rice, qty='60', price='70.00')
        # 1 sako at most ₱2,500 = ₱50/kg.
        need = self.need('1', com=rice, unit='sako', max_price=Decimal('2500'))
        offers = run_for_need(need)
        self.assertEqual([o.seller for o in offers], [cheap])
        self.assertEqual((offers[0].quantity, offers[0].need_qty), (Decimal('50.00'), Decimal('1.00')))

    def test_unit_that_does_not_convert_is_skipped(self):
        f = self.farmer('kaing@m.test', 1)
        product(f, self.tomato, qty='3', unit='kaing')
        self.assertEqual(run_for_need(self.need('10')), [])

    def test_fair_share_puts_the_quiet_small_farmer_first(self):
        busy = self.farmer('busy@m.test', 2)
        quiet = self.farmer('quiet@m.test', 2)
        pb = product(busy, self.tomato, qty='50')
        product(quiet, self.tomato, qty='50')
        other = user('other@m.test')
        c = self.client_for(other)
        r = c.post('/api/orders/', {'items': [{'product_id': pb.pk, 'quantity': '1'}],
                                     'transaction_method': 'PICKUP'}, format='json')
        self.assertEqual(r.status_code, 201, r.data)
        cands = find_candidates(self.need('5'), Decimal('5'))
        self.assertEqual(cands[0].seller, quiet)
        self.assertIn('Small farmer, no sale yet today', cands[0].reasons)

    def test_substitute_only_when_allowed(self):
        kangkong = commodity('kangkong', 'Kangkong')
        pechay = commodity('pechay', 'Pechay')
        kangkong.substitutes.add(pechay)
        f = self.farmer('pechay@m.test', 1)
        product(f, pechay, qty='20')
        need = self.need('5', com=kangkong)
        self.assertEqual(run_for_need(need), [])
        need, order = need_actions.decide(need, Need.Choice.ALLOW_SUBSTITUTE)
        self.assertIsNone(order)
        offer = need.offers.get()
        self.assertTrue(offer.is_substitute)
        self.assertIn('Similar product: Pechay', offer.reasons)


class FlowTests(MatchingBase):

    def test_partial_then_keep_looking_then_new_supply(self):
        a = self.farmer('pa@m.test', 1)
        b = self.farmer('pb@m.test', 2)
        product(a, self.tomato, qty='10')
        product(b, self.tomato, qty='5')
        need = self.need('30')
        offers = run_for_need(need)
        self.assertEqual(len(offers), 2)
        for o in offers:
            accept_offer(o)
        need.refresh_from_db()
        self.assertEqual(need.status, Need.Status.PARTIAL)

        r = self.client_for(self.buyer).post(f'/api/matching/needs/{need.pk}/decide/', {
            'choice': 'TAKE_AND_KEEP_LOOKING', 'transaction_method': 'PICKUP'}, format='json')
        self.assertEqual(r.status_code, 200, r.data)
        order = Order.objects.get(pk=r.data['order_id'])
        self.assertEqual(order.items.count(), 2)
        self.assertEqual(order.items.first().commission_rate, Decimal('5.00'))
        need.refresh_from_db()
        self.assertEqual((need.status, need.filled_qty), (Need.Status.PARTIAL, Decimal('15.00')))
        self.assertEqual(need.remaining_qty(), Decimal('15.00'))

        c = self.farmer('pc@m.test', 3)
        product(c, self.tomato, qty='40')
        made = run_for_commodity(self.tomato.pk)
        self.assertEqual([(o.seller, o.need_qty) for o in made], [(c, Decimal('15.00'))])

    def test_take_partial_closes_and_withdraws_waiting_offers(self):
        a = self.farmer('ta@m.test', 1)
        b = self.farmer('tb@m.test', 2)
        product(a, self.tomato, qty='10')
        product(b, self.tomato, qty='5')
        need = self.need('30')
        first, second = run_for_need(need)
        accept_offer(first)
        need, order = need_actions.decide(need, Need.Choice.TAKE_PARTIAL, {'transaction_method': 'PICKUP'})
        self.assertEqual(need.status, Need.Status.CLOSED)
        second.refresh_from_db()
        self.assertEqual(second.status, MatchOffer.Status.WITHDRAWN)
        self.assertEqual(order.items.get().quantity, first.quantity)

    def test_wait_orders_nothing(self):
        a = self.farmer('wa@m.test', 1)
        product(a, self.tomato, qty='10')
        need = self.need('30')
        accept_offer(run_for_need(need)[0])
        need, order = need_actions.decide(need, Need.Choice.WAIT)
        self.assertIsNone(order)
        self.assertEqual(need.status, Need.Status.PARTIAL)
        self.assertFalse(Order.objects.exists())

    def test_decline_goes_to_the_next_farmer(self):
        a = self.farmer('da@m.test', 1)
        b = self.farmer('db@m.test', 5)
        product(a, self.tomato, qty='50')
        product(b, self.tomato, qty='50')
        need = self.need('20')
        (offer,) = run_for_need(need)
        self.assertEqual(offer.seller, a)
        decline_offer(offer, 'Sold at the market')
        live = need.offers.filter(status=MatchOffer.Status.OFFERED).get()
        self.assertEqual(live.seller, b)

    def test_unanswered_offer_expires_and_moves_on(self):
        a = self.farmer('ea@m.test', 1)
        b = self.farmer('eb@m.test', 5)
        product(a, self.tomato, qty='50')
        product(b, self.tomato, qty='50')
        need = self.need('20')
        run_for_need(need)
        later = timezone.now() + timedelta(minutes=MarketSettings.get().offer_response_minutes + 1)
        stats = need_actions.sweep(now=later)
        self.assertEqual(stats['offers_made'], 1)
        self.assertEqual(need.offers.get(seller=a).status, MatchOffer.Status.EXPIRED)
        self.assertEqual(need.offers.get(seller=b).status, MatchOffer.Status.OFFERED)
        self.assertTrue(ReliabilityEvent.objects.filter(seller=a, kind='OFFER_IGNORED').exists())

    def test_nobody_has_it_expires_with_nothing_charged(self):
        need = self.need('20', needed_by=timezone.localdate())
        self.assertEqual(run_for_need(need), [])
        need.refresh_from_db()
        self.assertEqual(need.status, Need.Status.OPEN)
        stats = need_actions.sweep(now=timezone.now() + timedelta(days=1))
        need.refresh_from_db()
        self.assertEqual((stats['expired'], need.status), (1, Need.Status.EXPIRED))
        self.assertFalse(Order.objects.exists())

    def test_weekly_need_makes_the_next_week_once(self):
        need = self.need('5', frequency=Need.Frequency.WEEKLY)
        with self.captureOnCommitCallbacks(execute=True):
            need_actions.cancel(need)  # this occurrence cancelled, the series continues
        nxt = Need.objects.get(needed_by=self.tomorrow + timedelta(days=7))
        self.assertEqual(nxt.series_root_id, need.pk)
        need.refresh_from_db()
        need_actions.spawn_next(need)
        self.assertEqual(Need.objects.filter(series_root_id=need.pk).count(), 2)  # root + next, no duplicate

    def test_stop_series(self):
        need = self.need('5', frequency=Need.Frequency.DAILY)
        need_actions.cancel(need, stop_series=True)
        self.assertEqual(Need.objects.count(), 1)


class ApiTests(MatchingBase):

    def test_create_need_runs_matching_and_farmer_answers(self):
        a = self.farmer('api@m.test', 1)
        product(a, self.tomato, qty='50')
        with self.captureOnCommitCallbacks(execute=True):
            r = self.client_for(self.buyer).post('/api/matching/needs/', {
                'commodity': 'tomato', 'quantity': '12', 'needed_by': str(self.tomorrow)}, format='json')
        self.assertEqual(r.status_code, 201, r.data)
        need = Need.objects.get(pk=r.data['id'])
        offer = need.offers.get()

        stranger = seller('stranger@m.test')
        self.assertEqual(self.client_for(stranger.user).post(f'/api/matching/offers/{offer.pk}/accept/').status_code, 404)

        fc = self.client_for(a.user)
        listed = fc.get('/api/matching/offers/', {'status': 'OFFERED'}).data
        self.assertEqual(listed[0]['you_receive']['you_receive'], '684.00')  # 12 kg x ₱60 less 5%
        self.assertNotIn('buyer', listed[0])
        r = fc.post(f'/api/matching/offers/{offer.pk}/accept/')
        self.assertEqual(r.status_code, 200)
        self.assertEqual(fc.post(f'/api/matching/offers/{offer.pk}/accept/').status_code, 409)

        detail = self.client_for(self.buyer).get(f'/api/matching/needs/{need.pk}/').data
        self.assertEqual(detail['status'], 'MATCHED')
        self.assertEqual(detail['found_qty'], '12.00')

    def test_bad_inputs(self):
        c = self.client_for(self.buyer)
        r = c.post('/api/matching/needs/', {'commodity': 'tomato', 'quantity': '0', 'needed_by': str(self.tomorrow)},
                   format='json')
        self.assertEqual(r.status_code, 400)
        r = c.post('/api/matching/needs/', {'commodity': 'tomato', 'quantity': '5', 'unit': 'tray',
                                            'needed_by': str(self.tomorrow)}, format='json')
        self.assertEqual(r.status_code, 400)
        r = c.post('/api/matching/needs/', {'commodity': 'tomato', 'quantity': '5',
                                            'needed_by': str(timezone.localdate() - timedelta(days=1))}, format='json')
        self.assertEqual(r.status_code, 400)

    def test_other_buyers_cannot_see_or_decide_my_need(self):
        need = self.need('5')
        other = self.client_for(user('nosy@m.test'))
        self.assertEqual(other.get(f'/api/matching/needs/{need.pk}/').status_code, 404)
        self.assertEqual(other.post(f'/api/matching/needs/{need.pk}/decide/', {'choice': 'WAIT'}).status_code, 404)

    def test_demand_near_me_and_where_to_sell(self):
        hotel = user('hotel@m.test')
        BuyerProfile.objects.create(user=hotel, buyer_type='HOTEL', latitude=LAT, longitude=LNG)
        Need.objects.create(buyer=hotel, commodity=self.tomato, quantity=Decimal('20'), unit='kg',
                            needed_by=self.tomorrow, latitude=LAT + KM * 3, longitude=LNG)
        self.need('10')
        far_buyer = user('far@m.test')
        Need.objects.create(buyer=far_buyer, commodity=self.tomato, quantity=Decimal('99'), unit='kg',
                            needed_by=self.tomorrow, latitude=LAT + KM * 60, longitude=LNG)
        f = self.farmer('demand@m.test', 1)
        p = product(f, self.tomato, qty='5')
        c = self.client_for(f.user)
        rows = c.get('/api/matching/demand/').data['results']
        self.assertEqual(len(rows), 1)
        self.assertEqual((rows[0]['buyers'], rows[0]['bulk_buyers'], rows[0]['quantity']), (2, 2, '30.00'))
        self.assertIn('2 buyers near you want 30 kg Tomato', rows[0]['text'])
        rows = c.get(f'/api/matching/products/{p.pk}/where-to-sell/').data['results']
        self.assertEqual([r['buyer_type'] for r in rows], ['CARINDERIA', 'HOTEL'])  # both bulk; nearer first
        self.assertNotIn('buyer', rows[0])
