"""Owner 2026-12-10: walk-in sales, stock history, money book."""
from datetime import timedelta
from decimal import Decimal

from django.contrib.auth.models import Group
from django.test import TestCase
from django.utils import timezone
from rest_framework.test import APIClient

from accounts.roles import SUPPORT_GROUP
from market.models import DeliverySeatSubscription
from market.testing import commodity, product, relax_trust, seller, user
from orders import stock as order_stock
from orders.models import Order, OrderItem
from products.models import Product, ProductVariant
from statements.models import SellerStatementItem

from .models import Expense, StockChange, WalkInSale


def api(u):
    c = APIClient()
    c.force_authenticate(u)
    return c


class _Farm(TestCase):
    def setUp(self):
        relax_trust()
        self.farmer = seller('farm@tools.test')
        self.me = api(self.farmer.user)
        self.p = product(self.farmer, commodity(), qty='10', price='66.00')

    def qty(self):
        return Product.objects.get(pk=self.p.pk).quantity


class WalkInTests(_Farm):

    def sell(self, lines, **kw):
        return self.me.post('/api/farm/walk-in/', {'lines': lines, **kw}, format='json')

    def test_walk_in_sale_takes_stock_and_gives_a_receipt(self):
        r = self.sell([{'product_id': self.p.pk, 'quantity': '2'}], buyer_name='Aling Nena')
        self.assertEqual(r.status_code, 201, r.content)
        self.assertEqual(r.data['total'], '132.00')
        self.assertEqual(self.qty(), Decimal('8'))
        self.assertIn('Tomato: 2 kg x P66 = P132', r.data['receipt_text'])
        self.assertIn('Total: P132', r.data['receipt_text'])
        row = StockChange.objects.get(reason=StockChange.Reason.WALK_IN)
        self.assertEqual((row.change, row.after, row.walk_in.number), (Decimal('-2'), Decimal('8'), r.data['number']))
        listed = self.me.get('/api/farm/walk-in/').data['results']
        self.assertEqual([s['number'] for s in listed], [r.data['number']])
        self.assertEqual(listed[0]['kind'], 'walk_in')

    def test_never_below_zero_and_nothing_changes_when_one_line_is_short(self):
        other = product(self.farmer, commodity('okra', 'Okra'), qty='1', price='40.00')
        r = self.sell([{'product_id': self.p.pk, 'quantity': '3'}, {'product_id': other.pk, 'quantity': '2'}])
        self.assertEqual(r.status_code, 400)
        self.assertIn('Only 1 kg of Okra left', r.data['detail'])
        self.assertEqual(self.qty(), Decimal('10'), 'the whole sale is refused, no line goes through')
        self.assertFalse(WalkInSale.objects.exists())
        # Two lines of the same post count together.
        r = self.sell([{'product_id': self.p.pk, 'quantity': '6'}, {'product_id': self.p.pk, 'quantity': '5'}])
        self.assertEqual(r.status_code, 400)
        self.assertEqual(self.qty(), Decimal('10'))

    def test_walk_in_and_online_share_one_stock(self):
        self.assertEqual(self.sell([{'product_id': self.p.pk, 'quantity': '10'}]).status_code, 201)
        buyer = user('b@tools.test')
        r = api(buyer).get(f'/api/products/{self.p.pk}/')
        self.assertEqual(r.data['stock_status'], 'sold_out')
        self.assertNotIn(self.p.pk, [x['id'] for x in api(buyer).get('/api/products/').data['results']])

    def test_options_need_a_choice_and_use_that_options_stock(self):
        big = ProductVariant.objects.create(product=self.p, size='Big', stock=Decimal('4'), price=Decimal('80'))
        self.assertEqual(self.sell([{'product_id': self.p.pk, 'quantity': '1'}]).status_code, 400)
        r = self.sell([{'product_id': self.p.pk, 'variant_id': big.pk, 'quantity': '1', 'unit_price': '75'}])
        self.assertEqual((r.status_code, r.data['total']), (201, '75.00'))
        self.assertEqual(ProductVariant.objects.get(pk=big.pk).stock, Decimal('3'))

    def test_no_fee_not_in_statements_or_orders(self):
        self.sell([{'product_id': self.p.pk, 'quantity': '2'}])
        self.assertFalse(Order.objects.exists())
        self.assertFalse(SellerStatementItem.objects.exists())

    def test_someone_elses_product_is_not_found(self):
        other = seller('other@tools.test')
        theirs = product(other, commodity('okra', 'Okra'), qty='5')
        self.assertEqual(self.sell([{'product_id': theirs.pk, 'quantity': '1'}]).status_code, 404)
        self.assertEqual(Product.objects.get(pk=theirs.pk).quantity, Decimal('5'))


class StockHistoryTests(_Farm):

    def act(self, action, quantity, note=''):
        return self.me.post(f'/api/farm/stock/{self.p.pk}/', {'action': action, 'quantity': quantity, 'note': note},
                            format='json')

    def test_buttons_add_spoiled_correct(self):
        self.assertEqual(self.act('add', '5').status_code, 201)
        self.assertEqual(self.qty(), Decimal('15'))
        r = self.act('spoiled', '20')
        self.assertEqual(r.status_code, 400)
        self.assertIn('Only 15 kg in stock', r.data['detail'])
        self.assertEqual(self.act('spoiled', '3', 'bruised').status_code, 201)
        self.assertEqual(self.qty(), Decimal('12'))
        self.assertEqual(self.act('correct', '11').status_code, 400, 'correcting needs a note')
        r = self.act('correct', '11', 'counted again')
        self.assertEqual((r.status_code, r.data['change'], r.data['after']), (201, '-1.00', '11.00'))
        h = self.me.get(f'/api/farm/stock/{self.p.pk}/').data['history']
        self.assertEqual([x['reason'] for x in h], ['corrected', 'spoiled', 'added'])
        self.assertEqual(h[0]['by'], 'farmer')
        self.assertEqual(h[0]['note'], 'counted again')

    def test_online_order_and_its_cancel_are_in_the_history(self):
        buyer = user('b@tools.test')
        order = Order.objects.create(user=buyer, total_amount=Decimal('132'), subtotal=Decimal('132'),
                                     payment_method='COD', status=Order.Status.TO_PAY)
        OrderItem.objects.create(order=order, product=self.p, seller=self.farmer, product_name='Tomato',
                                 quantity=Decimal('2'), price=Decimal('66'), unit='kg')
        Product.objects.filter(pk=self.p.pk).update(quantity=Decimal('8'))
        order_stock.cancel(order, by=Order.CancelledBy.BUYER)
        self.assertEqual(self.qty(), Decimal('10'))
        row = StockChange.objects.get(reason=StockChange.Reason.RETURNED)
        self.assertEqual((row.change, row.after, row.order_id), (Decimal('2'), Decimal('10'), order.pk))

    def test_product_form_edit_is_in_the_history(self):
        Product.objects.filter(pk=self.p.pk).update(latitude=None, longitude=None, municipality='Dumangas',
                                                       harvest_date=timezone.localdate())
        r = self.me.patch(f'/api/products/{self.p.pk}/', {'quantity': '25'}, format='json')
        self.assertIn(r.status_code, (200, 202), r.content)
        row = StockChange.objects.get(reason=StockChange.Reason.EDITED)
        self.assertEqual((row.change, row.after), (Decimal('15'), Decimal('25')))


class MoneyBookTests(_Farm):

    def test_month_profit_is_online_plus_walk_in_minus_fees_seat_expenses(self):
        buyer = user('b@tools.test')
        now = timezone.now()
        order = Order.objects.create(user=buyer, total_amount=Decimal('1000'), subtotal=Decimal('1000'),
                                     payment_method='COD', status=Order.Status.COMPLETED, completed_at=now)
        OrderItem.objects.create(order=order, product=self.p, seller=self.farmer, product_name='Tomato',
                                 quantity=Decimal('10'), price=Decimal('100'), unit='kg',
                                 commission_amount=Decimal('100'), commission_rate=Decimal('10'))
        self.me.post('/api/farm/walk-in/', {'lines': [{'product_id': self.p.pk, 'quantity': '5',
                                                       'unit_price': '60'}]}, format='json')
        DeliverySeatSubscription.objects.create(
            kind=DeliverySeatSubscription.SeatKind.FARMER_OWN_VEHICLE, seller=self.farmer, vehicle='tricycle',
            monthly_fee=Decimal('300'), starts_at=now, ends_at=now + timedelta(days=30))
        DeliverySeatSubscription.objects.create(
            kind=DeliverySeatSubscription.SeatKind.FARMER_OWN_VEHICLE, seller=self.farmer, vehicle='tricycle',
            monthly_fee=Decimal('300'), is_trial=True, starts_at=now, ends_at=now + timedelta(days=30))
        r = self.me.post('/api/farm/expenses/', {'category': 'seeds', 'amount': '150',
                                                 'spent_on': timezone.localdate().isoformat(), 'note': 'Diamante'},
                         format='json')
        self.assertEqual(r.status_code, 201, r.content)
        self.me.post('/api/farm/expenses/', {'category': 'transport', 'amount': '50',
                                             'spent_on': timezone.localdate().isoformat()}, format='json')
        b = self.me.get('/api/farm/money-book/').data
        self.assertEqual((b['online_sales'], b['walk_in_sales'], b['bagsakani_fees'], b['delivery_seat'],
                          b['expenses'], b['profit']),
                         ('1000.00', '300.00', '100.00', '300.00', '200.00', '700.00'))
        seeds = next(x for x in b['expenses_by_category'] if x['category'] == 'seeds')
        self.assertEqual(seeds['amount'], '150.00')

    def test_expense_rules(self):
        tomorrow = (timezone.localdate() + timedelta(days=1)).isoformat()
        r = self.me.post('/api/farm/expenses/', {'category': 'seeds', 'amount': '0', 'spent_on': tomorrow},
                         format='json')
        self.assertEqual(r.status_code, 400)
        self.assertIn('amount', r.data)
        self.assertIn('spent_on', r.data)
        e = Expense.objects.create(seller=self.farmer, category='labor', amount=Decimal('200'),
                                   spent_on=timezone.localdate())
        self.assertEqual(self.me.patch(f'/api/farm/expenses/{e.pk}/', {'amount': '250'}, format='json').data['amount'],
                         '250.00')
        self.assertEqual(self.me.delete(f'/api/farm/expenses/{e.pk}/').status_code, 204)


class WhoMayTests(_Farm):

    def test_staff_and_support_read_only_other_farmers_nothing(self):
        Expense.objects.create(seller=self.farmer, category='labor', amount=Decimal('200'),
                               spent_on=timezone.localdate())
        staff = user('staff@tools.test', is_staff=True)
        support = user('support@tools.test', is_staff=True)
        support.groups.add(Group.objects.get_or_create(name=SUPPORT_GROUP)[0])
        for who in (staff, support):
            c = api(who)
            self.assertEqual(c.get(f'/api/farm/money-book/?seller={self.farmer.pk}').status_code, 200)
            self.assertEqual(len(c.get(f'/api/farm/expenses/?seller={self.farmer.pk}').data['results']), 1)
            self.assertEqual(c.get(f'/api/farm/stock/{self.p.pk}/?seller={self.farmer.pk}').status_code, 200)
            r = c.post(f'/api/farm/walk-in/?seller={self.farmer.pk}',
                       {'lines': [{'product_id': self.p.pk, 'quantity': '1'}]}, format='json')
            self.assertEqual(r.status_code, 403)
            r = c.post(f'/api/farm/stock/{self.p.pk}/?seller={self.farmer.pk}',
                       {'action': 'add', 'quantity': '1'}, format='json')
            self.assertEqual(r.status_code, 403)
        self.assertEqual(self.qty(), Decimal('10'))
        other = seller('other@tools.test')
        c = api(other.user)
        self.assertEqual(c.get(f'/api/farm/money-book/?seller={self.farmer.pk}').status_code, 403)
        self.assertEqual(c.get(f'/api/farm/stock/{self.p.pk}/').status_code, 404)
        self.assertEqual(api(user('buyer@tools.test')).get('/api/farm/money-book/').status_code, 403)


class SalesReportLineTests(_Farm):

    def test_walk_in_is_its_own_line_in_the_sales_report(self):
        from analytics.services import sales_report, sales_report_csv

        self.me.post('/api/farm/walk-in/', {'lines': [{'product_id': self.p.pk, 'quantity': '2'}]}, format='json')
        today = timezone.localdate()
        r = sales_report(self.farmer, None, None, today, today)
        self.assertEqual((r['total_sales'], r['walk_in_sales'], r['walk_in_count']), ('0.00', '132.00', 1))
        self.assertEqual([x['status'] for x in r['lines']], ['WALK-IN'])
        self.assertIn('"Walk-in sales at the farm (PHP, no BagsakAni fee)",132.00', sales_report_csv(r))
