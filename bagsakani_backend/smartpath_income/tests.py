"""SmartPath income report: SmartPath Ops reads the month's figures with a key."""
from datetime import datetime
from decimal import Decimal
from zoneinfo import ZoneInfo

from django.apps import apps
from django.test import TestCase, override_settings

from accounts.models import User
from market.models import DeliverySeatSubscription, WoWFundEntry
from orders.models import Order
from sellers.models import SellerProfile

MANILA = ZoneInfo('Asia/Manila')
KEY = 'k-0123456789abcdef0123456789abcdef-test'
URL = '/api/smartpath-income/'


def at(y, m, d, h=10, mi=0):
    return datetime(y, m, d, h, mi, tzinfo=MANILA)


@override_settings(SMARTPATH_INCOME_KEY=KEY)
class IncomeReportTests(TestCase):
    def setUp(self):
        self.buyer = User.objects.create_user(email='inc-buyer@test.ph', password='pw', name='Buyer')
        farmer = User.objects.create_user(email='inc-farm@test.ph', password='pw', name='Farmer', role='SELLER')
        self.farm = SellerProfile.objects.create(user=farmer, shop_name='Inc Farm', address='Iloilo')

    def order(self, subtotal, completed_at, status=Order.Status.COMPLETED, discount='0', commission='0', wowfund='0'):
        o = Order.objects.create(user=self.buyer, payment_method=Order.PaymentMethod.COD,
                                 transaction_method=Order.TransactionMethod.PICKUP,
                                 subtotal=Decimal(subtotal), shipping_fee=Decimal('0'),
                                 total_amount=Decimal(subtotal) - Decimal(discount),
                                 member_discount_amount=Decimal(discount), commission_amount=Decimal(commission),
                                 wowfund_amount=Decimal(wowfund), status=status)
        Order.objects.filter(pk=o.pk).update(completed_at=completed_at)
        return o

    def get(self, month, key=KEY):
        return self.client.get(URL, {'month': month}, HTTP_X_INCOME_KEY=key)

    def test_refused_without_the_right_key(self):
        self.assertEqual(self.client.get(URL, {'month': '2025-01'}).status_code, 403)
        self.assertEqual(self.get('2025-01', key='wrong' * 10).status_code, 403)
        with override_settings(SMARTPATH_INCOME_KEY=''):
            # No key set on the server: nobody gets in, even with an empty header.
            self.assertEqual(self.client.get(URL, {'month': '2025-01'}, HTTP_X_INCOME_KEY='').status_code, 403)
        with override_settings(SMARTPATH_INCOME_KEY='short'):
            self.assertEqual(self.get('2025-01', key='short').status_code, 403)

    def test_bad_month(self):
        self.assertEqual(self.get('Jan 2025').status_code, 400)
        self.assertEqual(self.get('').status_code, 400)

    def test_month_figures(self):
        o1 = self.order('1000.00', at(2025, 1, 10), discount='30.00', commission='97.00', wowfund='20.00')
        self.order('500.00', at(2025, 1, 31, 23, 30))                     # still January in Manila
        self.order('700.00', at(2025, 2, 1, 0, 15))                       # February in Manila
        self.order('900.00', at(2025, 1, 12), status=Order.Status.CANCELLED)
        WoWFundEntry.objects.create(area_name='Oton', order=o1, goods_amount=Decimal('1000'), share_percent=Decimal('2'),
                                    amount=Decimal('20'), idempotency_key='inc-1')
        WoWFundEntry.objects.filter(idempotency_key='inc-1').update(created_at=at(2025, 1, 10))
        DeliverySeatSubscription.objects.create(kind=DeliverySeatSubscription.SeatKind.FARMER_OWN_VEHICLE, seller=self.farm,
                                                monthly_fee=Decimal('300'), starts_at=at(2025, 1, 5), ends_at=at(2025, 2, 5),
                                                payment_reference='GC-1')
        DeliverySeatSubscription.objects.create(kind=DeliverySeatSubscription.SeatKind.FARMER_OWN_VEHICLE, seller=self.farm,
                                                monthly_fee=Decimal('300'), is_trial=True,
                                                starts_at=at(2025, 1, 2), ends_at=at(2025, 2, 1))
        r = self.get('2025-01')
        self.assertEqual(r.status_code, 200, r.content)
        j = r.json()
        self.assertEqual(j['month'], '2025-01')
        self.assertEqual(j['orders_completed'], 2)
        self.assertEqual(j['goods_sold'], '1500.00')
        self.assertEqual(j['member_discounts'], '30.00')
        self.assertEqual(j['bagsakani_commission'], '97.00')
        self.assertEqual(j['women_towns'], 1)
        self.assertEqual(j['women_town_names'], ['Oton'])
        # A new seat is paid to SmartPath directly (owner 2026-12-10): direct, not collected by BagsakAni.
        self.assertEqual(j['farmer_delivery_seats'], {'seats': 1, 'free_trials': 1, 'fees': '300.00',
                                                      'with_payment_reference': 1, 'direct_fees': '300.00',
                                                      'collected_fees': '0.00'})
        self.assertNotIn('direct_fees', j['group_rider_seats'])   # Women group rider seats unchanged
        self.assertEqual(j['group_rider_seats']['seats'], 0)
        if j['managed_stores'] is not None:
            self.assertTrue(apps.is_installed('managed'))
            self.assertEqual(set(j['managed_stores']), {'total', 'paid', 'owed', 'waived', 'stores'})
        self.assertEqual(r['Cache-Control'], 'no-store')
        feb = self.get('2025-02-15').json()
        self.assertEqual((feb['orders_completed'], feb['goods_sold'], feb['women_towns']), (1, '700.00', 0))

    def test_read_only(self):
        self.order('1000.00', at(2025, 1, 10))
        before = list(Order.objects.values_list('id', 'status', 'subtotal', 'completed_at'))
        self.get('2025-01')
        self.assertEqual(list(Order.objects.values_list('id', 'status', 'subtotal', 'completed_at')), before)
        self.assertEqual(self.client.post(URL + '?month=2025-01', HTTP_X_INCOME_KEY=KEY).status_code, 405)
