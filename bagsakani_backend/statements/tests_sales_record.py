"""Farm Sales record: in-app completed orders only, check code, public check page."""
from datetime import datetime
from decimal import Decimal
from unittest import mock

from django.core.cache import cache
from rest_framework.test import APIClient

from orders.models import Order

from . import sales_record
from .models import FinancialAdjustment, SalesRecord
from .tests import MANILA, StatementTestBase


def at(*args):
    return datetime(*args, tzinfo=MANILA)


class SalesRecordTests(StatementTestBase):

    def setUp(self):
        super().setUp()
        cache.clear()
        # November 2025: two completed orders, one cancelled, one finished in December.
        self.order(lines=((Decimal('10'), Decimal('50.00')),), completed_at=at(2025, 11, 3, 9))
        self.order(lines=((Decimal('2'), Decimal('100.00')), (Decimal('1'), Decimal('30.00'))),
                   completed_at=at(2025, 11, 30, 23, 30))
        self.order(lines=((Decimal('99'), Decimal('99.00')),), status=Order.Status.CANCELLED)
        self.order(lines=((Decimal('1'), Decimal('1000.00')),), completed_at=at(2025, 12, 1, 0, 5))
        self.order(seller=self.other, lines=((Decimal('5'), Decimal('500.00')),), completed_at=at(2025, 11, 10))

    def test_month_counts_only_this_farms_completed_orders_in_the_month(self):
        record = sales_record.issue(self.seller, 'MONTH', '2025-11')
        self.assertEqual((record.orders_count, record.gross_sales, record.total_sales),
                         (2, Decimal('730.00'), Decimal('730.00')))
        self.assertEqual(record.farm_name, 'SOA Farm')
        self.assertEqual(record.owner_name, 'Ana')
        self.assertEqual([p['product'] for p in record.products], ['Produce 0', 'Produce 1'])
        self.assertEqual(record.products[0]['amount'], '700.00')  # 500 + 200, two orders
        self.assertEqual(record.products[0]['orders'], 2)
        year = sales_record.issue(self.seller, 'YEAR', '2025')
        self.assertEqual((year.orders_count, year.total_sales), (3, Decimal('1730.00')))

    def test_refunds_in_the_period_are_taken_off(self):
        FinancialAdjustment.objects.create(seller=self.seller, kind=FinancialAdjustment.Kind.REFUND,
                                           gross_amount=Decimal('-30.00'), fee_amount=Decimal('0'),
                                           reason='Bruised', effective_at=at(2025, 11, 20))
        record = sales_record.issue(self.seller, 'MONTH', '2025-11')
        self.assertEqual((record.refunds, record.total_sales), (Decimal('-30.00'), Decimal('700.00')))

    def test_same_numbers_keep_the_same_code_and_new_sales_make_a_new_one(self):
        first = sales_record.issue(self.seller, 'MONTH', '2025-11')
        self.assertEqual(sales_record.issue(self.seller, 'MONTH', '2025-11').pk, first.pk)
        self.order(lines=((Decimal('1'), Decimal('5.00')),), completed_at=at(2025, 11, 15))
        second = sales_record.issue(self.seller, 'MONTH', '2025-11')
        self.assertNotEqual(second.code, first.code)
        # The first code still checks out: it is kept exactly as issued.
        self.assertTrue(SalesRecord.objects.filter(code=first.code, total_sales=Decimal('730.00')).exists())

    def test_codes_are_readable_and_typing_is_forgiving(self):
        code = sales_record.new_code()
        self.assertRegex(code, r'^BA-[A-Z2-9]{4}-[A-Z2-9]{4}-[A-Z2-9]{4}$')
        self.assertNotRegex(code[3:], r'[01OIL]')
        self.assertEqual(sales_record.normalize_code(code.lower().replace('-', ' ')), code)
        self.assertEqual(sales_record.normalize_code('BA-1234'), '')

    def test_bad_periods_are_refused(self):
        for kind, value in (('WEEK', '2025'), ('MONTH', '2025-13'), ('YEAR', 'abc'), ('YEAR', '2999')):
            with self.assertRaises(sales_record.SalesRecordError):
                sales_record.issue(self.seller, kind, value)

    def test_seller_api_gives_code_pdf_link_and_check_address(self):
        self.client.force_authenticate(self.seller_user)
        r = self.client.post('/api/statements/sales-record/', {'period': 'MONTH', 'value': '2025-11'}, format='json')
        self.assertEqual(r.status_code, 201, r.data)
        self.assertEqual((r.data['total_sales'], r.data['completed_orders']), ('730.00', 2))
        self.assertTrue(r.data['verify_url'].endswith('/verify/'))
        pdf = APIClient().get(r.data['pdf_url'].split('testserver', 1)[1])
        self.assertEqual(pdf.status_code, 200)
        self.assertEqual(pdf['Content-Type'], 'application/pdf')
        body = pdf.content
        self.assertIn(r.data['code'].encode(), body)
        self.assertIn(b'Landbank', body)
        self.assertIn(b'PHP 730.00', body)
        # Buyers have no Sales record; a forged link is refused.
        self.client.force_authenticate(self.buyer)
        self.assertEqual(self.client.post('/api/statements/sales-record/', {'period': 'YEAR', 'value': '2025'},
                                          format='json').status_code, 403)
        self.assertEqual(APIClient().get('/api/statements/sales-record/pdf/?t=forged').status_code, 403)

    def test_public_check_page_shows_only_farm_period_and_totals(self):
        record = sales_record.issue(self.seller, 'MONTH', '2025-11')
        page = APIClient().get('/verify/', {'code': record.code.lower()})
        self.assertContains(page, 'This is a real BagsakAni Sales record')
        self.assertContains(page, 'SOA Farm')
        self.assertContains(page, 'November 2025')
        self.assertContains(page, 'PHP 730.00')
        for private in ('Produce 0', 'Ana', 'soa-buyer', 'soa-seller@'):
            self.assertNotContains(page, private)
        self.assertContains(APIClient().get('/verify/', {'code': 'BA-AAAA-AAAA-AAAA'}), 'No Sales record has this code')
        self.assertEqual(APIClient().get('/verify/').status_code, 200)

    def test_check_page_is_rate_limited(self):
        with mock.patch('config.throttling.hit', return_value=(False, 30)) as hit:
            r = APIClient().get('/verify/', {'code': 'BA-AAAA-AAAA-AAAA'})
        self.assertEqual((r.status_code, r['Retry-After']), (429, '30'))
        self.assertEqual(hit.call_args[0][0], 'sales_record_verify')
