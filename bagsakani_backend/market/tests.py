from decimal import Decimal

from django.test import TestCase, override_settings
from rest_framework.test import APIClient

from orders.models import Order
from subscriptions import plans

from .commission import split
from .models import MarketSettings, SellerBalanceEntry
from .testing import HERE, commodity, product, seller, user


class CommissionTests(TestCase):

    def setUp(self):
        super().setUp()
        from market.testing import use_rates_of_2026_11

        use_rates_of_2026_11()

    def test_split_is_in_pesos(self):
        self.assertEqual(split(Decimal('1000')), (Decimal('5.00'), Decimal('50.00'), Decimal('950.00')))
        rate, commission, net = split('333.33')
        self.assertEqual((commission, net), (Decimal('16.67'), Decimal('316.66')))

    def test_rate_is_a_setting(self):
        cfg = MarketSettings.get()
        cfg.seller_commission_percent = Decimal('3')
        cfg.save()
        self.assertEqual(split(100)[1], Decimal('3.00'))

    def test_preview_endpoint(self):
        r = APIClient().get('/api/market/commission-preview/', {'amount': '1000'})
        self.assertEqual(r.status_code, 200)
        self.assertEqual(r.data['you_receive'], '950.00')
        self.assertIn('You receive ₱950.00', r.data['text'])
        self.assertEqual(APIClient().get('/api/market/commission-preview/', {'amount': 'x'}).status_code, 400)

    def test_rules_say_no_subscription(self):
        r = APIClient().get('/api/market/rules/')
        self.assertFalse(r.data['subscription_required'])
        self.assertEqual(r.data['seller_commission_percent'], '5.00')
        self.assertEqual(r.data['preorder_deposit_percent'], '20.00')

    def _order(self):
        farmer = seller('f@c.test')
        p = product(farmer, commodity(), qty='10', price='100.00')
        buyer = user('b@c.test')
        c = APIClient()
        c.force_authenticate(buyer)
        r = c.post('/api/orders/', {'items': [{'product_id': p.pk, 'quantity': '4'}],
                                     'transaction_method': 'PICKUP'}, format='json')
        self.assertEqual(r.status_code, 201, r.data)
        return farmer, Order.objects.get(pk=r.data['order']['id'])

    def test_order_stores_commission_and_seller_sees_you_receive(self):
        farmer, order = self._order()
        item = order.items.get()
        self.assertEqual((item.commission_rate, item.commission_amount, item.seller_net),
                         (Decimal('5.00'), Decimal('20.00'), Decimal('380.00')))
        self.assertEqual(order.commission_amount, Decimal('20.00'))
        c = APIClient()
        c.force_authenticate(farmer.user)
        r = c.get(f'/api/orders/{order.pk}/')
        self.assertEqual(r.status_code, 200)
        self.assertEqual(r.data['seller_summary'], {'sale': '400.00', 'commission': '20.00', 'you_receive': '380.00',
                                                  'rate': '5.00', 'suki': False})

    def test_cash_sale_debits_the_ledger_once(self):
        farmer, order = self._order()
        order.status = Order.Status.COMPLETED
        order.save()
        order.save()
        entries = SellerBalanceEntry.objects.filter(seller=farmer)
        self.assertEqual(entries.count(), 1)
        self.assertEqual(entries.get().amount, Decimal('-20.00'))
        c = APIClient()
        c.force_authenticate(farmer.user)
        self.assertEqual(c.get('/api/market/balance/').data['balance'], '-20.00')


class CommissionOnlyPlanTests(TestCase):

    def test_seller_has_every_tool_without_a_plan(self):
        from products.services.pricing import seller_has_paid_feature
        from subscriptions.entitlements import get_entitlement

        farmer = seller('nofee@c.test')
        ent = get_entitlement(farmer.user)
        self.assertEqual(ent.plan_id, plans.COMMISSION)
        self.assertTrue(seller_has_paid_feature(farmer, plans.SCHEDULED_SALE))
        self.assertTrue(seller_has_paid_feature(farmer, plans.STORE_CUSTOMIZATION))
        # Paid visibility is off so the fair-share boost is not undone.
        self.assertFalse(seller_has_paid_feature(farmer, plans.FEATURED))

    def test_more_than_the_old_free_limit_of_listings(self):
        farmer = seller('many@c.test')
        com = commodity()
        for _ in range(12):
            product(farmer, com, qty='1')
        from products.services.visibility import publicly_listed
        from products.models import Product
        self.assertEqual(publicly_listed(Product.objects.filter(seller=farmer)).count(), 12)

    def test_buying_a_seller_plan_is_gone(self):
        farmer = seller('buy@c.test')
        c = APIClient()
        c.force_authenticate(farmer.user)
        r = c.post('/api/subscriptions/subscribe/', {'plan_id': 'pro'}, format='json')
        self.assertEqual(r.status_code, 410)
        self.assertEqual(r.data['error_code'], 'SELLER_PLANS_OFF')

    @override_settings(SELLER_PLANS_ENABLED=True)
    def test_switch_brings_plans_back(self):
        from subscriptions.entitlements import get_entitlement

        farmer = seller('back@c.test')
        self.assertEqual(get_entitlement(farmer.user).plan_id, plans.TRIAL)


class BuyerProfileTests(TestCase):

    def test_profile_and_starter_list(self):
        from .models import StarterItem

        buyer = user('carinderia@c.test')
        c = APIClient()
        c.force_authenticate(buyer)
        r = c.put('/api/market/buyer-profile/', {'buyer_type': 'CARINDERIA', 'latitude': str(HERE[0]),
                                                  'longitude': str(HERE[1]), 'business_name': "Nang Linda's"},
                  format='json')
        self.assertEqual(r.status_code, 200, r.data)
        self.assertEqual(r.data['buyer_type'], 'CARINDERIA')
        tomato = commodity()
        item = StarterItem.objects.create(buyer_type='CARINDERIA', commodity=tomato, quantity=3, unit='kg',
                                          frequency='DAILY')
        r = c.get('/api/market/starter-list/')
        self.assertEqual([i['id'] for i in r.data['items']], [item.pk])
        from datetime import timedelta
        from django.utils import timezone
        r = c.post('/api/market/starter-list/use/', {
            'needed_by': str(timezone.localdate() + timedelta(days=1)),
            'items': [{'starter_item_id': item.pk, 'quantity': '5'}]}, format='json')
        self.assertEqual(r.status_code, 201, r.data)
        need = r.data['needs'][0]
        self.assertEqual((need['quantity'], need['frequency'], need['commodity']), ('5.00', 'DAILY', 'tomato'))
        self.assertIsNotNone(need['latitude'])

    def test_half_a_location_is_refused(self):
        c = APIClient()
        c.force_authenticate(user('half@c.test'))
        r = c.put('/api/market/buyer-profile/', {'latitude': '10.9'}, format='json')
        self.assertEqual(r.status_code, 400)


class AccountDeletionTests(TestCase):

    def test_deleting_an_account_stops_needs_and_holds(self):
        from datetime import timedelta

        from market.testing import relax_trust

        relax_trust()
        from django.utils import timezone

        from accounts.deletion import AccountDeletionRefused, delete_account
        from matching.models import Need
        from reservations import services as rs
        from reservations.models import Hold, PreOrder

        buyer = user('gone@c.test')
        from .models import BuyerProfile
        BuyerProfile.objects.create(user=buyer, address='Purok 3', latitude=HERE[0], longitude=HERE[1])
        farmer = seller('keep@c.test')
        com = commodity()
        p = product(farmer, com, qty='10')
        need = Need.objects.create(buyer=buyer, commodity=com, quantity=5, unit='kg', address='Purok 3',
                                   needed_by=timezone.localdate() + timedelta(days=1), frequency='WEEKLY')
        rs.create_hold(buyer, p.pk, '2')
        pre = product(farmer, com, qty='0', is_preorder=True, preorder_quantity=10,
                      expected_harvest_date=timezone.localdate() + timedelta(days=9))
        po = rs.create_preorder(buyer, pre.pk, '1')
        with self.assertRaises(AccountDeletionRefused):
            delete_account(buyer)
        rs.buyer_cancel_preorder(po)
        delete_account(buyer)
        need.refresh_from_db()
        p.refresh_from_db()
        self.assertEqual((need.status, need.address, need.latitude), ('CANCELLED', '', None))
        self.assertEqual(Need.objects.count(), 1)  # the weekly series stopped
        self.assertEqual(Hold.objects.get().status, 'CANCELLED')
        self.assertEqual(p.quantity, Decimal('10.00'))
        self.assertFalse(BuyerProfile.objects.filter(user=buyer).exists())
        self.assertTrue(PreOrder.objects.exists())
