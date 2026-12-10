"""The SmartPath bill (owner 2026-12-10): 2% of goods sold, at least PHP 5,000
a month, from January 2027; farmer own-vehicle seat fees on top, from the start; the same numbers in the keyed
report and in BagsakAni Admin; SmartPath support can look, never record."""
import os
from datetime import date, datetime
from decimal import ROUND_HALF_UP, Decimal
from io import StringIO
from unittest import mock
from zoneinfo import ZoneInfo

from django.contrib.auth.models import Group, Permission
from django.test import TestCase, override_settings
from django.urls import reverse

from accounts.models import User
from accounts.roles import SUPPORT_GROUP
from market.models import DeliverySeatSubscription, MarketSettings
from orders.models import Order
from sellers.models import SellerProfile

from . import bill
from .models import SmartPathPayment

MANILA = ZoneInfo('Asia/Manila')
KEY = 'k-0123456789abcdef0123456789abcdef-bill'
URL = '/api/smartpath-income/'


def at(y, m, d, h=10):
    return datetime(y, m, d, h, 0, tzinfo=MANILA)


def _bootstrap_support_group():
    with mock.patch.dict(os.environ, {'BAGSAKANI_SUPERADMIN_EMAIL': '', 'BAGSAKANI_SUPPORT_EMAILS': ''}), \
            mock.patch('django.core.management.call_command'):
        from catalog.management.commands.bootstrap_site import Command
        Command(stdout=StringIO())._support()
    return Group.objects.get(name=SUPPORT_GROUP)


@override_settings(SMARTPATH_INCOME_KEY=KEY)
class SmartPathBillTests(TestCase):
    def setUp(self):
        self.buyer = User.objects.create_user(email='bill-buyer@test.ph', password='pw', name='Buyer')
        farmer = User.objects.create_user(email='bill-farm@test.ph', password='pw', name='Farmer', role='SELLER')
        self.farm = SellerProfile.objects.create(user=farmer, shop_name='Bill Farm', address='Iloilo')

    def order(self, subtotal, when):
        o = Order.objects.create(user=self.buyer, payment_method=Order.PaymentMethod.COD,
                                 transaction_method=Order.TransactionMethod.PICKUP, subtotal=Decimal(subtotal),
                                 shipping_fee=Decimal('0'), total_amount=Decimal(subtotal), status=Order.Status.COMPLETED)
        Order.objects.filter(pk=o.pk).update(completed_at=when)

    def seat(self, when, fee='300', trial=False, paid_to='bagsakani'):
        # 'bagsakani': paid to BagsakAni's account before 2026-12-10 (on the bill);
        # 'smartpath': paid to SmartPath directly (information only).
        DeliverySeatSubscription.objects.create(kind=DeliverySeatSubscription.SeatKind.FARMER_OWN_VEHICLE,
                                                seller=self.farm, monthly_fee=Decimal(fee), is_trial=trial,
                                                starts_at=when, ends_at=when, paid_to=paid_to)

    def report(self, month, key=KEY):
        return self.client.get(URL, {'month': month}, HTTP_X_INCOME_KEY=key)

    def test_defaults_are_the_owner_terms(self):
        cfg = MarketSettings.get()
        self.assertEqual((cfg.smartpath_share_percent, cfg.smartpath_monthly_minimum, cfg.smartpath_share_from,
                          cfg.smartpath_pay_to_note), (Decimal('2.00'), Decimal('5000.00'), '2027-01', ''))

    def test_share_starts_january_2027_and_seats_count_from_the_start(self):
        self.order('1000.00', at(2026, 12, 20))
        self.seat(at(2026, 12, 3))                        # collected by BagsakAni
        self.seat(at(2026, 12, 9), paid_to='smartpath')   # paid to SmartPath directly
        self.seat(at(2026, 12, 4), trial=True)           # free trial: not charged
        dec = bill.bill_for(date(2026, 12, 1))
        self.assertFalse(dec['share_applies'])
        self.assertEqual(dec['share'], Decimal('0.00'))   # no share and no minimum before January 2027
        self.assertEqual((dec['seat_fees'], dec['seat_fees_direct'], dec['seats'], dec['seat_free_trials']),
                         (Decimal('300.00'), Decimal('300.00'), 2, 1))
        self.assertEqual(dec['due'], Decimal('300.00'))   # only what BagsakAni collected

    def test_small_month_pays_the_minimum_seats_on_top(self):
        self.order('1234.50', at(2027, 1, 5))             # 2% = 24.69
        self.seat(at(2027, 1, 7))
        jan = bill.bill_for(date(2027, 1, 1))
        self.assertTrue(jan['share_applies'])
        self.assertEqual((jan['share_part'], jan['minimum_applies'], jan['share']),
                         (Decimal('24.69'), True, Decimal('5000.00')))
        self.assertEqual(jan['due'], Decimal('5300.00'))  # seats on top, not part of the minimum

    def test_big_month_pays_the_percent(self):
        self.order('300000.25', at(2027, 2, 5))           # 2% = 6000.005 -> 6000.01 (half up)
        feb = bill.bill_for(date(2027, 2, 1))
        self.assertEqual((feb['share'], feb['minimum_applies']), (Decimal('6000.01'), False))
        self.assertEqual(feb['due'], Decimal('6000.01'))

    def test_no_sales_after_the_start_still_owes_the_minimum(self):
        self.assertEqual(bill.bill_for(date(2027, 3, 1))['share'], Decimal('5000.00'))

    def test_terms_and_payments_in_the_report(self):
        SmartPathPayment.objects.create(month='2027-01', amount=Decimal('100.00'), paid_on=date(2027, 2, 3), reference='GC-1')
        SmartPathPayment.objects.create(month='2027-02', amount=Decimal('50.00'), paid_on=date(2027, 3, 3), reference='GC-2')
        from django.utils import timezone
        SmartPathPayment.objects.create(month='2027-01', amount=Decimal('9.00'), paid_on=date(2027, 2, 4), reference='OOPS',
                                        voided_at=timezone.now())
        r = self.report('2027-01')
        self.assertEqual(r.status_code, 200, r.content)
        j = r.json()
        self.assertEqual(j['smartpath_terms'], {'share_percent': '2.00', 'monthly_minimum': '5000.00',
                                                'share_from': '2027-01'})
        self.assertEqual(j['payments_reported'], [{'amount': '100.00', 'paid_on': '2027-02-03', 'reference': 'GC-1'}])
        for field in ('goods_sold', 'orders_completed', 'women_towns', 'farmer_delivery_seats', 'managed_stores'):
            self.assertIn(field, j)                       # the rest of the report is unchanged
        self.assertEqual(self.report('2027-01', key='nope' * 10).status_code, 403)
        self.assertEqual(self.client.get(URL, {'month': '2027-01'}).status_code, 403)

    def test_bill_is_what_ops_works_out_from_the_report(self):
        def ops_share(j):
            t = j['smartpath_terms']
            if j['month'] < t['share_from']:
                return Decimal('0.00')
            part = (Decimal(j['goods_sold']) * Decimal(t['share_percent']) / 100).quantize(
                Decimal('0.01'), rounding=ROUND_HALF_UP)
            return max(part, Decimal(t['monthly_minimum']))

        self.order('999.99', at(2027, 3, 2))
        self.order('299000.01', at(2027, 3, 30))
        self.seat(at(2027, 3, 1), fee='300')
        self.seat(at(2027, 3, 9), fee='300', paid_to='smartpath')
        self.order('500.00', at(2027, 4, 2))              # April: the minimum wins
        SmartPathPayment.objects.create(month='2027-03', amount=Decimal('150.00'), paid_on=date(2027, 4, 2), reference='R1')
        for month, first in (('2026-12', date(2026, 12, 1)), ('2027-03', date(2027, 3, 1)), ('2027-04', date(2027, 4, 1))):
            j = self.report(month).json()
            share = ops_share(j)
            due = share + Decimal(j['farmer_delivery_seats']['collected_fees'])
            paid = sum((Decimal(p['amount']) for p in j['payments_reported']), Decimal('0'))
            b = bill.bill_for(first)
            self.assertEqual((b['goods_sold'], b['share'], b['seat_fees'], b['due'], b['paid'], b['balance']),
                             (Decimal(j['goods_sold']), share, Decimal(j['farmer_delivery_seats']['collected_fees']), due,
                              paid, due - paid), month)
            self.assertEqual(b['seat_fees_direct'], Decimal(j['farmer_delivery_seats']['direct_fees']))
            self.assertEqual(Decimal(j['farmer_delivery_seats']['fees']),
                             Decimal(j['farmer_delivery_seats']['direct_fees'])
                             + Decimal(j['farmer_delivery_seats']['collected_fees']))
        self.assertEqual(bill.bill_for(date(2027, 3, 1))['share'], Decimal('6000.00'))   # 2% of 300,000.00
        self.assertEqual(bill.bill_for(date(2027, 4, 1))['share'], Decimal('5000.00'))

    def test_months_newest_first(self):
        months = bill.recent_months(date(2027, 2, 14))
        self.assertEqual(len(months), 13)
        self.assertEqual((months[0], months[1], months[2], months[-1]),
                         (date(2027, 2, 1), date(2027, 1, 1), date(2026, 12, 1), date(2026, 2, 1)))


class SmartPathBillAdminTests(TestCase):
    def setUp(self):
        self.group = _bootstrap_support_group()
        self.owner = User.objects.create_superuser(email='owner@bill.test', name='Owner', password='x-123456789')
        self.support = User.objects.create_user(email='help@bill.test', name='Help', password='x-123456789')
        self.support.is_staff = True
        self.support.save()
        self.support.groups.add(self.group)
        self.staff = User.objects.create_user(email='staff@bill.test', name='Staff', password='x-123456789')
        self.staff.is_staff = True
        self.staff.save()
        for code in ('view_smartpathpayment', 'add_smartpathpayment', 'change_smartpathpayment',
                     'view_marketsettings', 'change_marketsettings'):
            self.staff.user_permissions.add(Permission.objects.get(codename=code))
        MarketSettings.get()

    def test_support_group_only_views(self):
        codes = set(self.group.permissions.filter(content_type__app_label='smartpath_income')
                    .values_list('codename', flat=True))
        self.assertEqual(codes, {'view_smartpathpayment', 'view_smartpathpaymentaccount'})

    def test_bill_page_and_statement(self):
        self.client.force_login(self.owner)
        r = self.client.get(reverse('admin:smartpath_income_smartpathpayment_bill'))
        self.assertEqual(r.status_code, 200)
        self.assertContains(r, 'SmartPath confirms each payment in its own system')
        self.assertContains(r, 'Record a payment to SmartPath')
        self.assertContains(r, 'bk-guide-data')            # the "Show me how" guide
        s = self.client.get(reverse('admin:smartpath_income_smartpathpayment_statement', args=['2026-12']))
        self.assertEqual(s.status_code, 200)
        self.assertContains(s, 'starts January 2027')
        self.assertContains(s, 'Total due')
        jan = self.client.get(reverse('admin:smartpath_income_smartpathpayment_statement', args=['2027-01']))
        self.assertContains(jan, 'minimum &#8369;5,000.00 applies')
        bad = self.client.get(reverse('admin:smartpath_income_smartpathpayment_statement', args=['Dec-2026']))
        self.assertEqual(bad.status_code, 404)
        self.assertEqual(self.client.get(reverse('admin:smartpath_income_smartpathpayment_bill_csv')).status_code, 200)

    def test_support_reads_the_bill_but_cannot_record_or_void(self):
        self.client.force_login(self.support)
        r = self.client.get(reverse('admin:smartpath_income_smartpathpayment_bill'))
        self.assertEqual(r.status_code, 200)
        self.assertNotContains(r, 'Record a payment to SmartPath')
        add = self.client.post(reverse('admin:smartpath_income_smartpathpayment_add'),
                               {'month': '2027-01', 'amount': '10.00', 'paid_on': '2027-02-01', 'reference': 'X'})
        self.assertEqual(add.status_code, 403)
        self.assertFalse(SmartPathPayment.objects.exists())

    def test_money_staff_records_and_voids_never_edits(self):
        self.client.force_login(self.staff)
        r = self.client.post(reverse('admin:smartpath_income_smartpathpayment_add'),
                             {'month': '2027-01', 'amount': '120.00', 'paid_on': '2027-02-01', 'reference': 'GC-77'})
        self.assertEqual(r.status_code, 302, getattr(r, 'context_data', {}).get('errors') if hasattr(r, 'context_data') else r)
        p = SmartPathPayment.objects.get()
        self.assertEqual((p.recorded_by, p.amount), (self.staff, Decimal('120.00')))
        # Typed over? No: the change page is read-only.
        self.client.post(reverse('admin:smartpath_income_smartpathpayment_change', args=[p.pk]),
                         {'month': '2027-01', 'amount': '999.00', 'paid_on': '2027-02-01', 'reference': 'GC-77'})
        p.refresh_from_db()
        self.assertEqual(p.amount, Decimal('120.00'))
        bad = self.client.post(reverse('admin:smartpath_income_smartpathpayment_add'),
                               {'month': '2027-01', 'amount': '0', 'paid_on': '2027-02-01', 'reference': 'Z'})
        self.assertEqual(bad.status_code, 200)            # form error: amount must be more than 0
        self.assertEqual(SmartPathPayment.objects.count(), 1)
        self.client.post(reverse('admin:smartpath_income_smartpathpayment_changelist'),
                         {'action': 'void_payment', '_selected_action': [p.pk]})
        p.refresh_from_db()
        self.assertIsNotNone(p.voided_at)
        self.assertEqual(bill.payments_reported('2027-01'), [])

    def test_only_a_super_admin_changes_the_terms(self):
        from django.contrib.admin.sites import site
        from django.test import RequestFactory

        ma = site._registry[MarketSettings]
        req = RequestFactory().get('/')
        req.user = self.staff
        ro = ma.get_readonly_fields(req, MarketSettings.get())
        for f in ('smartpath_share_percent', 'smartpath_monthly_minimum', 'smartpath_share_from',
                  'smartpath_pay_to_note'):
            self.assertIn(f, ro)
        req.user = self.owner
        ro = ma.get_readonly_fields(req, MarketSettings.get())
        self.assertNotIn('smartpath_share_percent', ro)
        self.assertNotIn('smartpath_monthly_minimum', ro)
        # SmartPath support cannot change market settings at all.
        req.user = User.objects.get(pk=self.support.pk)
        self.assertFalse(ma.has_change_permission(req, MarketSettings.get()))
