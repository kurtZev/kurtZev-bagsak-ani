"""
Weekly Statement of Account: periods, totals, refunds and adjustments,
duplicate prevention, access control, exports and automation.

Every seller, buyer and order here is a test fixture in the throwaway test
database; no real records are touched.
"""
from datetime import datetime, timedelta
from decimal import Decimal
from io import StringIO
from zoneinfo import ZoneInfo

from django.core.cache import cache
from django.core.exceptions import ValidationError
from django.core.management import call_command
from django.db import IntegrityError, transaction
from django.utils import timezone
from rest_framework.test import APITestCase

from accounts.models import User
from orders.models import Order, OrderItem
from sellers.models import SellerProfile

from . import services
from .models import (
    FinancialAdjustment,
    FinancialAuditLog,
    FinancialSettings,
    SellerStatement,
    SellerStatementItem,
)

MANILA = ZoneInfo('Asia/Manila')
WEEK = datetime(2025, 3, 3).date()          # a Monday
NEXT_WEEK = WEEK + timedelta(days=7)


def manila(*args):
    return datetime(*args, tzinfo=MANILA)


class StatementTestBase(APITestCase):

    def setUp(self):
        cache.clear()
        self.buyer = User.objects.create_user(email='soa-buyer@test.local', name='SOA Buyer', password='TestPass123!')
        self.seller_user = User.objects.create_user(email='soa-seller@test.local', name='SOA Seller',
                                                    password='TestPass123!')
        self.seller = SellerProfile.objects.create(user=self.seller_user, shop_name='SOA Farm', owner_name='Ana',
                                                   status=SellerProfile.Status.APPROVED)
        self.other_user = User.objects.create_user(email='soa-other@test.local', name='Other Seller',
                                                   password='TestPass123!')
        self.other = SellerProfile.objects.create(user=self.other_user, shop_name='Other Farm',
                                                  status=SellerProfile.Status.APPROVED)
        self.admin = User.objects.create_user(email='soa-admin@test.local', name='SOA Admin',
                                              password='TestPass123!', is_staff=True, role=User.Role.ADMIN)

    def order(self, seller=None, lines=((Decimal('2'), Decimal('50.00')),), status=Order.Status.COMPLETED,
              completed_at=None, payment=Order.PaymentMethod.COD):
        seller = seller or self.seller
        order = Order.objects.create(user=self.buyer, status=Order.Status.TO_SHIP, payment_method=payment,
                                     subtotal=Decimal('0'), shipping_fee=Decimal('50'), total_amount=Decimal('0'))
        for index, (qty, price) in enumerate(lines):
            OrderItem.objects.create(order=order, seller=seller, product_name=f'Produce {index}', quantity=qty,
                                     price=price, unit='kg')
        order.status = status
        order.save()
        if completed_at is not None:
            Order.objects.filter(pk=order.pk).update(completed_at=completed_at, updated_at=completed_at)
            order.refresh_from_db()
        return order

    def generate(self, week=WEEK, seller=None):
        return services.generate_for_week(week, seller=seller)


class PeriodTests(StatementTestBase):

    def test_week_is_monday_to_sunday_in_manila(self):
        monday, sunday, start_at, end_at = services.week_bounds(datetime(2025, 3, 6).date())
        self.assertEqual((monday, sunday), (WEEK, datetime(2025, 3, 9).date()))
        self.assertEqual(start_at, manila(2025, 3, 3, 0, 0))
        self.assertEqual(end_at, manila(2025, 3, 10, 0, 0))
        self.assertEqual(start_at.astimezone(ZoneInfo('UTC')).hour, 16)  # Sunday 16:00 UTC

    def test_week_of_aware_datetime_uses_manila_date(self):
        # Sunday 2025-03-09 17:00 UTC is already Monday 01:00 in Manila.
        utc = datetime(2025, 3, 9, 17, 0, tzinfo=ZoneInfo('UTC'))
        self.assertEqual(services.week_start_for(utc), NEXT_WEEK)

    def test_boundary_sales_land_in_the_right_week(self):
        last_second = self.order(completed_at=manila(2025, 3, 9, 23, 59, 59))
        first_second = self.order(completed_at=manila(2025, 3, 10, 0, 0, 0))
        first_of_week = self.order(completed_at=manila(2025, 3, 3, 0, 0, 0))
        self.generate(WEEK)
        statement = SellerStatement.objects.get(seller=self.seller, period_start=WEEK)
        orders = set(statement.items.values_list('order_number', flat=True))
        self.assertEqual(orders, {last_second.order_number, first_of_week.order_number})
        self.generate(NEXT_WEEK)
        nxt = SellerStatement.objects.get(seller=self.seller, period_start=NEXT_WEEK)
        self.assertEqual(list(nxt.items.values_list('order_number', flat=True)), [first_second.order_number])

    def test_running_week_cannot_be_finalized(self):
        with self.assertRaises(services.StatementError):
            services.generate_statement(self.seller, services.week_start_for(timezone.now()))

    def test_statement_number_is_unique_per_seller_and_week(self):
        self.assertEqual(services.statement_number(self.seller, WEEK), f'SOA-2025W10-{self.seller.pk:06d}')


class GenerationTests(StatementTestBase):

    def test_totals_from_completed_orders_only(self):
        self.order(lines=((Decimal('2'), Decimal('50.00')), (Decimal('1.5'), Decimal('80.00'))),
                   completed_at=manila(2025, 3, 4, 10))
        self.order(lines=((Decimal('3'), Decimal('10.00')),), completed_at=manila(2025, 3, 5, 9))
        for status in (Order.Status.CANCELLED, Order.Status.TO_PAY, Order.Status.TO_SHIP,
                       Order.Status.TO_RECEIVE, Order.Status.PREORDER):
            self.order(status=status)
        run = self.generate()
        self.assertEqual(run.created_count, 1)
        s = SellerStatement.objects.get(seller=self.seller)
        self.assertEqual(s.status, SellerStatement.Status.FINALIZED)
        self.assertEqual(s.completed_sales_count, 2)
        self.assertEqual(s.transaction_count, 3)
        self.assertEqual(s.gross_sales, Decimal('250.00'))  # 100 + 120 + 30; delivery fees excluded
        self.assertEqual(s.platform_fees, Decimal('0.00'))  # BagsakAni policy: 0% commission
        self.assertEqual(s.net_earnings, Decimal('250.00'))
        self.assertEqual((s.seller_name, s.seller_account_id), ('SOA Farm', self.seller_user.pk))
        self.assertEqual((s.period_start, s.period_end), (WEEK, datetime(2025, 3, 9).date()))
        self.assertEqual(FinancialAuditLog.objects.filter(action='STATEMENT_GENERATED', statement=s).count(), 1)

    def test_configured_commission_is_applied_with_decimal_rounding(self):
        settings_row = FinancialSettings.load()
        settings_row.commission_rate_percent = Decimal('2.50')
        settings_row.save()
        self.order(lines=((Decimal('3'), Decimal('33.33')),), completed_at=manila(2025, 3, 4))  # 99.99
        self.order(lines=((Decimal('1'), Decimal('0.10')),), completed_at=manila(2025, 3, 4))   # 0.10
        self.generate()
        s = SellerStatement.objects.get(seller=self.seller)
        self.assertEqual(s.gross_sales, Decimal('100.09'))
        # 2.4998 -> 2.50 and 0.0025 -> 0.00 (half-up per line)
        self.assertEqual(s.platform_fees, Decimal('2.50'))
        self.assertEqual(s.net_earnings, Decimal('97.59'))
        self.assertEqual(s.commission_rate_percent, Decimal('2.50'))
        self.assertEqual(s.deductions_breakdown[0]['code'], 'PLATFORM_COMMISSION')
        self.assertEqual(s.deductions_breakdown[0]['amount'], '2.50')

    def test_each_seller_gets_only_their_own_lines(self):
        order = Order.objects.create(user=self.buyer, status=Order.Status.TO_SHIP)
        OrderItem.objects.create(order=order, seller=self.seller, product_name='Mine', quantity=1, price=Decimal('40'))
        OrderItem.objects.create(order=order, seller=self.other, product_name='Theirs', quantity=1, price=Decimal('60'))
        order.status = Order.Status.COMPLETED
        order.save()
        Order.objects.filter(pk=order.pk).update(completed_at=manila(2025, 3, 5))
        self.generate()
        mine = SellerStatement.objects.get(seller=self.seller)
        theirs = SellerStatement.objects.get(seller=self.other)
        self.assertEqual((mine.gross_sales, theirs.gross_sales), (Decimal('40.00'), Decimal('60.00')))
        self.assertEqual(list(mine.items.values_list('description', flat=True)), ['Mine'])

    def test_no_statement_for_seller_without_sales(self):
        self.order(completed_at=manila(2025, 3, 4))
        self.generate()
        self.assertFalse(SellerStatement.objects.filter(seller=self.other).exists())

    def test_completed_at_follows_status(self):
        order = self.order(status=Order.Status.TO_RECEIVE)
        self.assertIsNone(order.completed_at)
        order.status = Order.Status.COMPLETED
        order.save(update_fields=['status', 'updated_at'])
        order.refresh_from_db()
        self.assertIsNotNone(order.completed_at)
        order.status = Order.Status.TO_SHIP
        order.save(update_fields=['status', 'updated_at'])
        order.refresh_from_db()
        self.assertIsNone(order.completed_at)


class DuplicatePreventionTests(StatementTestBase):

    def test_generating_twice_creates_one_statement(self):
        self.order(completed_at=manila(2025, 3, 4))
        first = self.generate()
        second = self.generate()
        self.assertEqual((first.created_count, second.created_count), (1, 0))
        self.assertEqual(services.generate_for_week(WEEK, seller=self.seller).skipped_count, 1)
        self.assertEqual(SellerStatement.objects.filter(seller=self.seller).count(), 1)

    def test_database_rejects_second_statement_for_same_week(self):
        self.order(completed_at=manila(2025, 3, 4))
        self.generate()
        s = SellerStatement.objects.get()
        with self.assertRaises(IntegrityError), transaction.atomic():
            SellerStatement.objects.create(
                statement_number='SOA-DUP', seller=self.seller, seller_name='x', seller_account_id=1,
                period_start=s.period_start, period_end=s.period_end, period_start_at=s.period_start_at,
                period_end_at=s.period_end_at, generated_at=timezone.now(),
            )

    def test_a_sale_is_never_counted_twice(self):
        self.order(completed_at=manila(2025, 3, 4))
        self.generate()
        line = SellerStatementItem.objects.get()
        with self.assertRaises(IntegrityError), transaction.atomic():
            SellerStatementItem.objects.bulk_create([SellerStatementItem(
                statement=line.statement, item_type='SALE', order_item=line.order_item, description='dup',
                transaction_at=line.transaction_at, gross_amount=1, net_amount=1,
            )])

    def test_finalized_statement_is_immutable(self):
        self.order(completed_at=manila(2025, 3, 4))
        self.generate()
        s = SellerStatement.objects.get()
        s.gross_sales = Decimal('1.00')
        with self.assertRaises(ValidationError):
            s.save()
        with self.assertRaises(ValidationError):
            SellerStatement.objects.get().delete()
        with self.assertRaises(ValidationError):
            s.items.first().delete()

    def test_command_is_idempotent(self):
        self.order(completed_at=manila(2025, 3, 4))
        out = StringIO()
        call_command('generate_weekly_statements', stdout=out)
        call_command('generate_weekly_statements', stdout=out)
        call_command('generate_weekly_statements', '--week', '2025-03-05', stdout=out)
        self.assertEqual(SellerStatement.objects.count(), 1)
        self.assertIn('1 created', out.getvalue())

    def test_catch_up_generates_every_missed_week_in_order(self):
        self.order(completed_at=manila(2025, 3, 4))
        self.order(completed_at=manila(2025, 3, 19))
        runs = services.catch_up(force=True)
        self.assertEqual(len(runs), 2)
        self.assertEqual(list(SellerStatement.objects.order_by('period_start').values_list('period_start', flat=True)),
                         [WEEK, WEEK + timedelta(days=14)])
        self.assertEqual(services.catch_up(force=True), [])


class AdjustmentTests(StatementTestBase):

    def test_cancellation_after_finalization_becomes_next_statement_adjustment(self):
        order = self.order(completed_at=manila(2025, 3, 4))
        self.generate(WEEK)
        original = SellerStatement.objects.get(period_start=WEEK)
        # The seller moves the order back after its statement was finalized.
        order.status = Order.Status.CANCELLED
        order.save()
        Order.objects.filter(pk=order.pk).update(updated_at=manila(2025, 3, 11))
        self.order(lines=((Decimal('1'), Decimal('30.00')),), completed_at=manila(2025, 3, 12))
        self.generate(NEXT_WEEK)

        original.refresh_from_db()
        self.assertEqual(original.gross_sales, Decimal('100.00'))  # untouched
        nxt = SellerStatement.objects.get(period_start=NEXT_WEEK)
        self.assertEqual(nxt.gross_sales, Decimal('30.00'))
        self.assertEqual(nxt.refunds_adjustments, Decimal('-100.00'))
        self.assertEqual(nxt.net_earnings, Decimal('-70.00'))
        adjustment = FinancialAdjustment.objects.get()
        self.assertEqual((adjustment.kind, adjustment.source_statement, adjustment.applied_statement),
                         ('CANCELLATION', original, nxt))
        # Only one reversal, however often generation runs.
        services.record_reversals()
        self.assertEqual(FinancialAdjustment.objects.count(), 1)

    def test_admin_refund_is_capped_and_returns_commission(self):
        settings_row = FinancialSettings.load()
        settings_row.commission_rate_percent = Decimal('10')
        settings_row.save()
        order = self.order(lines=((Decimal('1'), Decimal('200.00')),), completed_at=manila(2025, 3, 4))
        self.generate(WEEK)
        item = order.items.get()
        with self.assertRaises(services.StatementError):
            services.create_adjustment(seller=self.seller, kind='REFUND', gross_amount=Decimal('250'),
                                       reason='Too much', user=self.admin, order_item=item)
        adj = services.create_adjustment(seller=self.seller, kind='REFUND', gross_amount=Decimal('50'),
                                         reason='Bruised mangoes', user=self.admin, order_item=item)
        self.assertEqual((adj.gross_amount, adj.fee_amount), (Decimal('-50.00'), Decimal('-5.00')))
        with self.assertRaises(services.StatementError):  # only 150 left
            services.create_adjustment(seller=self.seller, kind='REFUND', gross_amount=Decimal('151'),
                                       reason='Again', user=self.admin, order_item=item)
        with self.assertRaises(services.StatementError):  # other seller's line
            services.create_adjustment(seller=self.other, kind='REFUND', gross_amount=Decimal('1'),
                                       reason='x', user=self.admin, order_item=item)
        # Lands in the next statement generated after it (an adjustment-only statement).
        FinancialAdjustment.objects.filter(pk=adj.pk).update(effective_at=manila(2025, 3, 12))
        self.generate(NEXT_WEEK)
        nxt = SellerStatement.objects.get(period_start=NEXT_WEEK)
        self.assertEqual(nxt.refunds_adjustments, Decimal('-50.00'))
        self.assertEqual(nxt.platform_fees, Decimal('-5.00'))
        self.assertEqual(nxt.net_earnings, Decimal('-45.00'))
        self.assertEqual(nxt.completed_sales_count, 0)
        self.assertTrue(FinancialAuditLog.objects.filter(action='ADJUSTMENT_CREATED', adjustment=adj).exists())

    def test_applied_adjustment_cannot_change(self):
        services.create_adjustment(seller=self.seller, kind='CORRECTION', gross_amount=Decimal('15'),
                                   reason='Missed sale', user=self.admin)
        FinancialAdjustment.objects.update(effective_at=manila(2025, 3, 4))
        self.generate(WEEK)
        adj = FinancialAdjustment.objects.get()
        self.assertIsNotNone(adj.applied_statement)
        adj.reason = 'changed'
        with self.assertRaises(ValidationError):
            adj.save()


class SellerAccessTests(StatementTestBase):

    def setUp(self):
        super().setUp()
        self.order(completed_at=manila(2025, 3, 4))
        self.order(seller=self.other, completed_at=manila(2025, 3, 4))
        self.generate()
        self.mine = SellerStatement.objects.get(seller=self.seller)
        self.theirs = SellerStatement.objects.get(seller=self.other)

    def test_seller_lists_only_own_statements_plus_running_week(self):
        self.client.force_authenticate(self.seller_user)
        res = self.client.get('/api/statements/')
        self.assertEqual(res.status_code, 200)
        self.assertEqual([r['id'] for r in res.data['results']], [self.mine.id])
        self.assertEqual(res.data['current_week']['status'], 'PENDING')

    def test_seller_cannot_open_another_sellers_statement(self):
        self.client.force_authenticate(self.seller_user)
        self.assertEqual(self.client.get(f'/api/statements/{self.mine.id}/').status_code, 200)
        self.assertEqual(self.client.get(f'/api/statements/{self.theirs.id}/').status_code, 404)
        self.assertEqual(self.client.get(f'/api/statements/{self.theirs.id}/pdf/').status_code, 404)
        self.assertEqual(self.client.post(f'/api/statements/{self.theirs.id}/pdf-link/').status_code, 404)

    def test_detail_has_transactions_and_no_buyer_data(self):
        self.client.force_authenticate(self.seller_user)
        data = self.client.get(f'/api/statements/{self.mine.id}/').data
        self.assertEqual(len(data['items']), 1)
        self.assertEqual(data['statement_number'], self.mine.statement_number)
        self.assertNotIn('soa-buyer@test.local', str(data))

    def test_buyer_and_anonymous_are_refused(self):
        self.client.force_authenticate(self.buyer)
        self.assertEqual(self.client.get('/api/statements/').status_code, 403)
        self.client.force_authenticate(None)
        self.assertEqual(self.client.get('/api/statements/').status_code, 401)

    def test_seller_cannot_use_admin_endpoints(self):
        self.client.force_authenticate(self.seller_user)
        for method, url in (('get', '/api/admin/statements/'), ('get', '/api/admin/statements/summary/'),
                            ('get', '/api/admin/statements/export/'),
                            ('post', f'/api/admin/statements/{self.mine.id}/mark-paid/'),
                            ('post', '/api/admin/statements/generate/'),
                            ('post', '/api/admin/statements/adjustments/')):
            self.assertEqual(getattr(self.client, method)(url).status_code, 403, url)
        self.mine.refresh_from_db()
        self.assertEqual(self.mine.status, SellerStatement.Status.FINALIZED)

    def test_running_week_preview_is_live(self):
        self.order(lines=((Decimal('1'), Decimal('12.00')),))  # completed now
        self.client.force_authenticate(self.seller_user)
        current = self.client.get('/api/statements/current/').data
        self.assertEqual(current['status'], 'PENDING')
        self.assertEqual(Decimal(current['gross_sales']), Decimal('12.00'))
        self.assertEqual(SellerStatement.objects.filter(seller=self.seller).count(), 1)  # not stored

    def test_listing_triggers_automatic_generation(self):
        self.order(completed_at=manila(2025, 3, 19))
        cache.clear()
        self.client.force_authenticate(self.seller_user)
        res = self.client.get('/api/statements/')
        self.assertEqual(len(res.data['results']), 2)


class AdminTests(StatementTestBase):

    def setUp(self):
        super().setUp()
        self.order(completed_at=manila(2025, 3, 4))
        self.order(seller=self.other, lines=((Decimal('1'), Decimal('70.00')),), completed_at=manila(2025, 3, 5))
        self.generate()
        self.mine = SellerStatement.objects.get(seller=self.seller)
        self.client.force_authenticate(self.admin)

    def test_admin_sees_all_sellers_with_summary(self):
        res = self.client.get('/api/admin/statements/', {'week': '2025-03-06'})
        self.assertEqual(res.data['count'], 2)
        summary = res.data['summary']
        self.assertEqual(summary['total_gross_sales'], Decimal('170.00'))
        self.assertEqual(summary['total_completed_transactions'], 2)
        self.assertEqual(summary['total_unpaid'], Decimal('170.00'))
        self.assertEqual(summary['total_paid'], Decimal('0.00'))

    def theirs_number(self):
        return SellerStatement.objects.get(seller=self.other).statement_number

    def test_search_and_filters(self):
        get = lambda **p: self.client.get('/api/admin/statements/', p).data['count']
        self.assertEqual(get(q='SOA Farm'), 1)
        self.assertEqual(get(seller_id=str(self.other.pk)), 1)
        self.assertIn(self.theirs_number(), [r['statement_number'] for r in self.client.get(
            '/api/admin/statements/', {'q': str(self.other.pk)}).data['results']])
        self.assertEqual(get(q=self.mine.statement_number), 1)
        self.assertEqual(get(status='PAID'), 0)
        self.assertEqual(get(date_from='2025-03-10'), 0)
        self.assertEqual(get(date_from='2025-03-01', date_to='2025-03-31'), 2)
        self.assertEqual(self.client.get('/api/admin/statements/', {'date_from': 'nope'}).status_code, 400)

    def test_mark_paid_is_audited_and_not_repeatable(self):
        url = f'/api/admin/statements/{self.mine.id}/mark-paid/'
        res = self.client.post(url, {'reference': 'GC-123'}, format='json')
        self.assertEqual(res.status_code, 200)
        self.mine.refresh_from_db()
        self.assertEqual((self.mine.status, self.mine.payout_reference, self.mine.paid_by),
                         (SellerStatement.Status.PAID, 'GC-123', self.admin))
        self.assertEqual(self.client.post(url, {}, format='json').status_code, 400)
        log = FinancialAuditLog.objects.get(action='MARKED_PAID')
        self.assertEqual((log.actor, log.statement, log.details['reference']), (self.admin, self.mine, 'GC-123'))

        summary = self.client.get('/api/admin/statements/summary/', {'week': '2025-03-03'}).data
        self.assertEqual(summary['total_paid'], Decimal('100.00'))
        self.assertEqual(summary['total_unpaid'], Decimal('70.00'))

        revert = f'/api/admin/statements/{self.mine.id}/revert-payment/'
        self.assertEqual(self.client.post(revert, {}, format='json').status_code, 400)  # reason required
        self.assertEqual(self.client.post(revert, {'reason': 'Wrong seller'}, format='json').status_code, 200)
        self.assertTrue(FinancialAuditLog.objects.filter(action='PAYMENT_REVERTED').exists())

    def test_csv_exports(self):
        res = self.client.get('/api/admin/statements/export/', {'week': '2025-03-03'})
        self.assertEqual(res['Content-Type'], 'text/csv; charset=utf-8')
        body = res.content.decode('utf-8-sig')
        self.assertIn('Statement number,Seller ID', body)
        self.assertIn(self.mine.statement_number, body)
        self.assertEqual(len(body.strip().splitlines()), 3)
        detail = self.client.get('/api/admin/statements/export/', {'detail': 'transactions'}).content.decode('utf-8-sig')
        self.assertIn('Produce 0', detail)
        self.assertTrue(FinancialAuditLog.objects.filter(action='EXPORTED').exists())

    def test_pdf_downloads(self):
        res = self.client.get(f'/api/admin/statements/{self.mine.id}/pdf/')
        self.assertEqual(res['Content-Type'], 'application/pdf')
        self.assertTrue(res.content.startswith(b'%PDF-1.4'))
        self.assertIn(self.mine.statement_number.encode(), res.content)
        self.assertIn(b'Net earnings', res.content)

    def test_signed_pdf_link(self):
        self.client.force_authenticate(self.seller_user)
        url = self.client.post(f'/api/statements/{self.mine.id}/pdf-link/').data['url']
        self.client.force_authenticate(None)
        res = self.client.get(url)
        self.assertEqual(res.status_code, 200)
        self.assertTrue(res.content.startswith(b'%PDF'))
        self.assertEqual(self.client.get('/api/statements/pdf/?t=forged').status_code, 403)

    def test_generate_endpoint_retries_safely(self):
        res = self.client.post('/api/admin/statements/generate/', {'week': '2025-03-03'}, format='json')
        self.assertEqual(res.status_code, 201)
        self.assertEqual((res.data['created_count'], res.data['skipped_count']), (0, 0))
        self.assertEqual(SellerStatement.objects.count(), 2)
        future = timezone.now().astimezone(MANILA).date().isoformat()
        self.assertEqual(self.client.post('/api/admin/statements/generate/', {'week': future},
                                          format='json').status_code, 400)
        self.assertTrue(FinancialAuditLog.objects.filter(action='GENERATION_REQUESTED').exists())

    def test_admin_records_adjustment_via_api(self):
        res = self.client.post('/api/admin/statements/adjustments/', {
            'seller_id': self.seller.pk, 'kind': 'DISPUTE', 'amount': '-20.00', 'reason': 'Settled dispute',
        }, format='json')
        self.assertEqual(res.status_code, 201)
        self.assertEqual(Decimal(res.data['gross_amount']), Decimal('-20.00'))

    def test_django_admin_pages_render(self):
        self.admin.is_superuser = True
        self.admin.save()
        self.client.force_login(self.admin)
        for name in ('/admin/statements/sellerstatement/', '/admin/statements/sellerstatement/weekly-summary/',
                     f'/admin/statements/sellerstatement/{self.mine.id}/payout/',
                     f'/admin/statements/sellerstatement/{self.mine.id}/change/',
                     '/admin/statements/financialadjustment/add/', '/admin/agreements/selleragreement/',
                     '/admin/'):
            self.assertEqual(self.client.get(name).status_code, 200, name)
        self.assertTrue(self.client.get(f'/admin/statements/sellerstatement/{self.mine.id}/pdf/')
                        .content.startswith(b'%PDF'))
        res = self.client.post(f'/admin/statements/sellerstatement/{self.mine.id}/payout/', {'reference': 'X1'})
        self.assertEqual(res.status_code, 302)
        self.mine.refresh_from_db()
        self.assertEqual(self.mine.status, SellerStatement.Status.PAID)


class CommissionRateTests(StatementTestBase):
    """The commission, at a 3% rate set in Financial settings."""

    def setUp(self):
        super().setUp()
        settings_row = FinancialSettings.load()
        settings_row.commission_rate_percent = Decimal('3.00')
        settings_row.save()

    def statement(self):
        self.generate()
        return SellerStatement.objects.get(seller=self.seller)

    def test_sale_of_1000_gives_30_commission(self):
        self.order(lines=((Decimal('10'), Decimal('100.00')),), completed_at=manila(2025, 3, 4))
        s = self.statement()
        self.assertEqual((s.gross_sales, s.platform_fees, s.net_earnings),
                         (Decimal('1000.00'), Decimal('30.00'), Decimal('970.00')))

    def test_sale_of_5000_gives_150_commission(self):
        self.order(lines=((Decimal('50'), Decimal('100.00')),), completed_at=manila(2025, 3, 4))
        s = self.statement()
        self.assertEqual((s.gross_sales, s.platform_fees, s.net_earnings),
                         (Decimal('5000.00'), Decimal('150.00'), Decimal('4850.00')))

    def test_pending_and_cancelled_orders_carry_no_commission(self):
        for status in (Order.Status.CANCELLED, Order.Status.TO_PAY, Order.Status.TO_SHIP,
                       Order.Status.TO_RECEIVE, Order.Status.PREORDER):
            self.order(lines=((Decimal('10'), Decimal('100.00')),), status=status)
        self.generate()
        self.assertFalse(SellerStatement.objects.filter(seller=self.seller).exists())
        summary = services.seller_summary(self.seller)
        self.assertEqual((summary['gross_sales'], summary['platform_fees'], summary['completed_sales_count']),
                         (Decimal('0.00'), Decimal('0.00'), 0))

    def test_reprocessing_or_updating_a_completed_order_charges_once(self):
        order = self.order(lines=((Decimal('10'), Decimal('100.00')),), completed_at=manila(2025, 3, 4))
        self.generate()
        self.generate()
        order.save()  # an update to an already completed order
        self.generate()
        self.generate(week=NEXT_WEEK)
        lines = SellerStatementItem.objects.filter(order=order, item_type=SellerStatementItem.ItemType.SALE)
        self.assertEqual(lines.count(), 1)
        self.assertEqual(lines.get().fee_amount, Decimal('30.00'))
        self.assertEqual(services.seller_summary(self.seller)['platform_fees'], Decimal('30.00'))

    def test_summary_adds_finalized_statements_and_the_running_week(self):
        self.order(lines=((Decimal('10'), Decimal('100.00')),), completed_at=manila(2025, 3, 4))
        self.generate()
        self.order(lines=((Decimal('50'), Decimal('100.00')),), completed_at=timezone.now())  # not finalized yet
        self.order(seller=self.other, lines=((Decimal('1'), Decimal('999.00')),), completed_at=manila(2025, 3, 4))
        self.client.force_authenticate(self.seller_user)
        res = self.client.get('/api/statements/summary/')
        self.assertEqual(res.status_code, 200)
        self.assertEqual(res.data, {
            'commission_rate_percent': '3.00', 'gross_sales': '6000.00', 'platform_fees': '180.00',
            'refunds_adjustments': '0.00', 'other_deductions': '0.00', 'net_earnings': '5820.00',
            'completed_sales_count': 2,
        })

    def test_summary_is_per_seller_and_refuses_non_sellers(self):
        self.order(lines=((Decimal('10'), Decimal('100.00')),), completed_at=manila(2025, 3, 4))
        self.client.force_authenticate(self.other_user)
        self.assertEqual(self.client.get('/api/statements/summary/').data['gross_sales'], '0.00')
        self.client.force_authenticate(self.buyer)
        self.assertEqual(self.client.get('/api/statements/summary/').status_code, 403)
        self.client.force_authenticate(None)
        self.assertEqual(self.client.get('/api/statements/summary/').status_code, 401)

    def test_the_rate_cannot_be_set_through_the_seller_api(self):
        self.client.force_authenticate(self.seller_user)
        for method in (self.client.post, self.client.put, self.client.patch):
            res = method('/api/statements/summary/', {'commission_rate_percent': '0'}, format='json')
            self.assertEqual(res.status_code, 405)
        self.assertEqual(FinancialSettings.load().commission_rate_percent, Decimal('3.00'))
