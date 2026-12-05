"""
Marketplace analytics and AI tool tests on a realistic Iloilo dataset.

Sellers: Dingle Green Farm (A), Passi Harvest Co-op (B), Calinog Fruits (C),
Lambunao Highland (D), all approved; Pototan Pending Farm (E) is pending.
The data deliberately mixes unit spellings ("Kg", "sako", "Tali", "pcs"),
has a product whose unit changed (tomato sold per kg and per crate), a
deleted product with sales, pending / pre-order / cancelled orders that must
not count, and orders on both sides of midnight Manila time.
"""
import json
from datetime import datetime, timedelta
from decimal import Decimal
from zoneinfo import ZoneInfo

from django.test import TestCase, override_settings
from django.utils import timezone

from accounts.models import User
from orders.models import Order, OrderItem
from products.models import Category, Product
from sellers.models import SellerProfile

from . import marketplace as mk
from .ai_tools import TOOLS, run_tool, tool_declarations

MANILA = ZoneInfo('Asia/Manila')


def at(y, m, d, hh=10, mm=0):
    return datetime(y, m, d, hh, mm, tzinfo=MANILA)


class MarketplaceData(TestCase):
    @classmethod
    def setUpTestData(cls):
        cat = {name: Category.objects.create(name=name) for name in
               ('Vegetables', 'Highland Vegetables', 'Fruits', 'Rice & Grains', 'Root Crops')}

        def user(email, name, **kw):
            return User.objects.create_user(email=email, name=name, password='Pass-word-123', **kw)

        def shop(email, name, status=SellerProfile.Status.APPROVED):
            return SellerProfile.objects.create(user=user(email, name), shop_name=name, status=status)

        cls.A = shop('dingle@example.com', 'Dingle Green Farm')
        cls.B = shop('passi@example.com', 'Passi Harvest Co-op')
        cls.C = shop('calinog@example.com', 'Calinog Fruits')
        cls.D = shop('lambunao@example.com', 'Lambunao Highland')
        cls.E = shop('pototan@example.com', 'Pototan Pending Farm', status=SellerProfile.Status.PENDING)
        cls.buyer1 = user('maria.santos@example.com', 'Maria Santos')
        cls.buyer2 = user('jose.reyes@example.com', 'Jose Reyes')
        cls.buyer3 = user('ana.cruz@example.com', 'Ana Cruz')
        cls.admin = user('admin@example.com', 'Admin', role=User.Role.ADMIN)

        long_ago = at(2026, 8, 1)

        def product(seller, name, category, unit, price, **kw):
            p = Product.objects.create(seller=seller, name=name, category=cat[category], unit=unit,
                                       price=Decimal(price), quantity=Decimal('100'), **kw)
            Product.objects.filter(pk=p.pk).update(created_at=kw.pop('created', long_ago))
            return p

        cls.tomatoA = product(cls.A, 'Tomato', 'Vegetables', 'kg', '60')
        cls.eggplantA = product(cls.A, 'Talong (Eggplant)', 'Vegetables', 'kg', '70')
        cls.kangkongA = product(cls.A, 'Kangkong', 'Vegetables', 'tali', '15')
        okra = product(cls.A, 'Okra', 'Vegetables', 'kg', '80')
        cls.squashA = product(cls.A, 'Old Squash', 'Vegetables', 'kg', '999', is_available=False)
        cls.tomatoB = product(cls.B, 'Tomato', 'Vegetables', 'Kg', '65')
        cls.riceB = product(cls.B, 'Dinorado Rice', 'Rice & Grains', 'sack', '2400')
        cls.ampalayaB = product(cls.B, 'Ampalaya', 'Vegetables', 'kg', '90')
        cls.mangoC = product(cls.C, 'Guimaras Mango', 'Fruits', 'kg', '120')
        cls.bananaC = product(cls.C, 'Lakatan Banana', 'Fruits', 'piece', '8')
        cls.papayaC = product(cls.C, 'Papaya', 'Fruits', 'kg', '40')
        cls.cabbageD = product(cls.D, 'Cabbage', 'Highland Vegetables', 'kg', '50')
        cls.pechayD = product(cls.D, 'Pechay', 'Vegetables', 'Tali', '20')
        cls.lettuceE = product(cls.E, 'Lettuce', 'Highland Vegetables', 'kg', '999')
        cls.dragonC = Product.objects.create(seller=cls.C, name='Dragon Fruit', category=cat['Fruits'],
                                             unit='kg', price=Decimal('150'), quantity=Decimal('10'))

        def order(buyer, when, lines, status=Order.Status.COMPLETED):
            o = Order.objects.create(user=buyer, status=status, recipient_name=buyer.name,
                                     recipient_phone='09171234567', delivery_address='Brgy. Poblacion, Iloilo')
            Order.objects.filter(pk=o.pk).update(created_at=when)
            for prod, qty, price, unit in lines:
                OrderItem.objects.create(order=o, product=prod, seller=prod.seller, product_name=prod.name,
                                         quantity=Decimal(qty), price=Decimal(price), unit=unit)
            return o

        order(cls.buyer1, at(2026, 10, 1), [(cls.tomatoA, '5', '60', 'kg'), (cls.kangkongA, '3', '15', 'tali')])
        order(cls.buyer2, at(2026, 10, 3), [(cls.tomatoB, '10', '65', 'Kg'), (cls.riceB, '2', '2400', 'sack')])
        order(cls.buyer3, at(2026, 10, 5), [(cls.mangoC, '4', '120', 'kg'), (cls.bananaC, '24', '8', 'pcs')])
        order(cls.buyer1, at(2026, 10, 8), [(cls.tomatoA, '3', '55', 'kg'), (cls.eggplantA, '2', '70', 'kg')])
        order(cls.buyer2, at(2026, 10, 10), [(cls.cabbageD, '6', '50', 'kg'), (cls.pechayD, '5', '20', 'Tali')])
        order(cls.buyer3, at(2026, 10, 15), [(cls.tomatoB, '4', '65', 'kg'), (cls.ampalayaB, '1', '90', 'kg')])
        order(cls.buyer1, at(2026, 10, 20), [(cls.riceB, '1', '2400', 'sako')])
        order(cls.buyer2, at(2026, 9, 25), [(cls.mangoC, '2', '110', 'kg')])
        order(cls.buyer3, at(2026, 10, 12), [(okra, '2', '80', 'kg')])
        order(cls.buyer2, at(2026, 10, 25), [(cls.tomatoA, '1', '900', 'crate')])  # unit changed
        order(cls.buyer1, at(2026, 10, 31, 23, 30), [(cls.kangkongA, '2', '15', 'tali')])
        order(cls.buyer1, at(2026, 11, 1, 0, 30), [(cls.kangkongA, '7', '15', 'tali')])
        # Never sales:
        order(cls.buyer1, at(2026, 10, 20), [(cls.tomatoA, '50', '60', 'kg')], Order.Status.TO_SHIP)
        order(cls.buyer2, at(2026, 10, 20), [(cls.cabbageD, '100', '50', 'kg')], Order.Status.CANCELLED)
        order(cls.buyer3, at(2026, 10, 20), [(cls.mangoC, '10', '120', 'kg')], Order.Status.PREORDER)
        order(cls.buyer2, at(2026, 10, 20), [(cls.eggplantA, '5', '70', 'kg')], Order.Status.TO_RECEIVE)
        okra.delete()  # order lines keep their snapshot; product becomes NULL

    def unit_group(self, result, unit):
        return next(g['items'] for g in result['by_unit'] if g['unit'] == unit)

    @staticmethod
    def names(items):
        return [(i['product_name'], i['shop_name']) for i in items]


# ── Query functions ──────────────────────────────────────────────────────


class TopProductsTests(MarketplaceData):
    def test_top_by_quantity_is_ranked_within_each_unit(self):
        result = mk.top_products(limit=10)
        self.assertEqual([g['unit'] for g in result['by_unit']], ['kg', 'bundle', 'sack', 'crate', 'piece'])
        kg = self.unit_group(result, 'kg')
        self.assertEqual([(i['product_name'], i['shop_name'], i['quantity_sold']) for i in kg[:4]], [
            ('Tomato', 'Passi Harvest Co-op', '14.00'),
            ('Tomato', 'Dingle Green Farm', '8.00'),
            ('Guimaras Mango', 'Calinog Fruits', '6.00'),   # tie with cabbage, more orders
            ('Cabbage', 'Lambunao Highland', '6.00'),
        ])
        self.assertEqual([i['rank'] for i in kg], list(range(1, len(kg) + 1)))
        # Spelling variants are one unit; different units are never added together.
        self.assertEqual([(i['product_name'], i['quantity_sold']) for i in self.unit_group(result, 'bundle')],
                         [('Kangkong', '12.00'), ('Pechay', '5.00')])
        self.assertEqual(self.unit_group(result, 'sack')[0]['quantity_sold'], '3.00')  # "sack" + "sako"
        self.assertEqual(self.unit_group(result, 'piece')[0]['quantity_sold'], '24.00')  # "pcs"
        self.assertEqual(self.unit_group(result, 'crate')[0]['quantity_sold'], '1.00')

    def test_pending_preorder_and_cancelled_orders_are_not_sales(self):
        kg = self.unit_group(mk.top_products(), 'kg')
        tomato_a = next(i for i in kg if i['shop_name'] == 'Dingle Green Farm' and i['product_name'] == 'Tomato')
        self.assertEqual(tomato_a['quantity_sold'], '8.00')          # not +50 TO_SHIP
        cabbage = next(i for i in kg if i['product_name'] == 'Cabbage')
        self.assertEqual(cabbage['quantity_sold'], '6.00')            # not +100 CANCELLED
        mango = next(i for i in kg if i['product_name'] == 'Guimaras Mango')
        self.assertEqual(mango['quantity_sold'], '6.00')              # not +10 PREORDER
        eggplant = next(i for i in kg if i['product_name'] == 'Talong (Eggplant)')
        self.assertEqual(eggplant['quantity_sold'], '2.00')           # not +5 TO_RECEIVE

    def test_top_by_orders_and_revenue_are_per_product_across_units(self):
        by_orders = mk.top_products(metric='orders', limit=5)['items']
        self.assertEqual([(i['product_name'], i['completed_orders']) for i in by_orders[:5]], [
            ('Tomato', 3), ('Kangkong', 3), ('Dinorado Rice', 2), ('Tomato', 2), ('Guimaras Mango', 2)])
        tomato_a = by_orders[0]
        self.assertEqual(tomato_a['shop_name'], 'Dingle Green Farm')
        self.assertEqual(tomato_a['quantity_by_unit'], {'kg': '8.00', 'crate': '1.00'})
        self.assertNotIn('quantity_sold', tomato_a)
        self.assertEqual(tomato_a['revenue'], '1365.00')
        by_revenue = mk.top_products(metric='revenue', limit=2)['items']
        self.assertEqual([(i['product_name'], i['revenue']) for i in by_revenue],
                         [('Dinorado Rice', '7200.00'), ('Tomato', '1365.00')])

    def test_most_sold_vegetable(self):
        result = mk.top_products(limit=1, category='vegetable')
        self.assertEqual(result['scope']['categories'], ['Highland Vegetables', 'Vegetables'])
        self.assertEqual(self.names(self.unit_group(result, 'kg')), [('Tomato', 'Passi Harvest Co-op')])
        self.assertEqual(self.names(self.unit_group(result, 'bundle')), [('Kangkong', 'Dingle Green Farm')])
        exact = mk.top_products(limit=3, category='Highland Vegetables')
        self.assertEqual(self.names(self.unit_group(exact, 'kg')), [('Cabbage', 'Lambunao Highland')])

    def test_unknown_category_returns_nothing(self):
        self.assertEqual(mk.top_products(category='Seafood')['by_unit'], [])

    def test_unknown_category_lists_the_real_ones(self):
        # E2E: production has no "Vegetables" category; the reply must say so rather than a bare "no data".
        for result in (mk.top_products(category='Seafood'),
                       mk.average_transaction_prices(category="Seafood"),
                       mk.sales_trend(category='Seafood')):
            self.assertTrue(result['scope']['category_not_found'])
            self.assertEqual(result['scope']['available_categories'],
                             ['Fruits', 'Highland Vegetables', 'Rice & Grains', 'Root Crops', 'Vegetables'])
        self.assertNotIn('category_not_found', mk.top_products(category='Fruits')['scope'])
        self.assertNotIn('category_not_found', mk.top_products()['scope'])

    def test_by_category(self):
        result = mk.top_products_by_category(limit_per_category=1)
        groups = {(g['category'], g['unit']): g['items'][0]['product_name'] for g in result['categories']}
        self.assertEqual(groups[('Vegetables', 'kg')], 'Tomato')
        self.assertEqual(groups[('Fruits', 'piece')], 'Lakatan Banana')
        self.assertEqual(groups[('Rice & Grains', 'sack')], 'Dinorado Rice')
        self.assertEqual(groups[(None, 'kg')], 'Okra')  # deleted product: no current category
        by_orders = mk.top_products_by_category(limit_per_category=1, metric='orders')
        vegetables = next(g for g in by_orders['categories'] if g['category'] == 'Vegetables')
        self.assertNotIn('unit', vegetables)
        self.assertEqual(vegetables['items'][0]['quantity_by_unit'], {'kg': '8.00', 'crate': '1.00'})

    def test_date_range_uses_manila_calendar_days(self):
        october = mk.top_products(start_date='2026-10-01', end_date='2026-10-31')
        kg = self.unit_group(october, 'kg')
        mango = next(i for i in kg if i['product_name'] == 'Guimaras Mango')
        self.assertEqual(mango['quantity_sold'], '4.00')  # September order excluded
        bundle = self.unit_group(october, 'bundle')
        self.assertEqual([(i['product_name'], i['quantity_sold']) for i in bundle],
                         [('Kangkong', '5.00'), ('Pechay', '5.00')])  # 23:30 Oct 31 in, 00:30 Nov 1 out
        self.assertEqual(october['scope']['start_date'], '2026-10-01')

    def test_deleted_product_keeps_its_sales(self):
        okra = next(i for i in self.unit_group(mk.top_products(), 'kg') if i['product_name'] == 'Okra')
        self.assertTrue(okra['listing_deleted'])
        self.assertIsNone(okra['product_id'])
        self.assertEqual((okra['shop_name'], okra['quantity_sold']), ('Dingle Green Farm', '2.00'))

    def test_quantity_per_product_and_top_by_seller(self):
        result = mk.quantity_sold_per_product(seller_id=self.B.id)
        self.assertEqual({(i['product_name'], i['quantity_sold'], i['unit'])
                          for g in result['by_unit'] for i in g['items']},
                         {('Tomato', '14.00', 'kg'), ('Ampalaya', '1.00', 'kg'), ('Dinorado Rice', '3.00', 'sack')})

    def test_buyer_filter(self):
        result = mk.top_products(metric='orders', buyer_id=self.buyer1.id)
        self.assertEqual({i['product_name'] for i in result['items']},
                         {'Tomato', 'Kangkong', 'Talong (Eggplant)', 'Dinorado Rice'})

    def test_queries_do_not_grow_with_data(self):
        with self.assertNumQueries(4):  # category lookup, grouped rows, products, shops
            mk.top_products(category='Vegetables')
        o = Order.objects.create(user=self.buyer1, status=Order.Status.COMPLETED)
        for _ in range(30):
            OrderItem.objects.create(order=o, product=self.papayaC, seller=self.C, product_name='Papaya',
                                     quantity=Decimal('1'), price=Decimal('40'), unit='kg')
        with self.assertNumQueries(4):
            mk.top_products(category='Vegetables')


class OrderCountTests(MarketplaceData):
    def test_counts_by_status(self):
        result = mk.order_counts()
        self.assertEqual(result['completed_orders'], 12)
        self.assertEqual(result['cancelled_orders'], 1)
        self.assertEqual(result['pending_orders'], {'PREORDER': 1, 'TO_PAY': 0, 'TO_SHIP': 1, 'TO_RECEIVE': 1})
        self.assertEqual(result['sellers_with_completed_orders'], 4)

    def test_counts_filtered(self):
        self.assertEqual(mk.order_counts(start_date='2026-10-01', end_date='2026-10-31')['completed_orders'], 10)
        self.assertEqual(mk.order_counts(seller_id=self.A.id)['completed_orders'], 6)
        self.assertEqual(mk.order_counts(buyer_id=self.buyer1.id)['completed_orders'], 5)
        self.assertEqual(mk.order_counts(category='Fruits')['completed_orders'], 2)


class PriceTests(MarketplaceData):
    def test_average_listed_prices_by_category_and_unit(self):
        groups = {(g['category'], g['unit']): g for g in mk.average_listed_prices()['groups']}
        veg_kg = groups[('Vegetables', 'kg')]  # tomato A 60, eggplant 70, tomato B 65 ("Kg"), ampalaya 90
        self.assertEqual((veg_kg['average_listed_price'], veg_kg['min_listed_price'], veg_kg['max_listed_price'],
                          veg_kg['listings'], veg_kg['sellers']), ('71.25', '60.00', '90.00', 4, 2))
        self.assertEqual(groups[('Vegetables', 'bundle')]['average_listed_price'], '17.50')
        # Pending seller's lettuce and the unavailable squash are not listings.
        self.assertEqual(groups[('Highland Vegetables', 'kg')]['listings'], 1)
        self.assertEqual(groups[('Fruits', 'kg')]['average_listed_price'], '103.33')  # 120, 40, 150

    def test_listed_prices_as_of_is_manila_time(self):
        """'as of' must be the local date: UTC showed yesterday's date before 08:00 in Manila."""
        self.assertTrue(mk.average_listed_prices()['scope']['as_of'].endswith('+08:00'))

    def test_average_listed_price_by_product_name(self):
        result = mk.average_listed_prices(product_term='tomato', group_by='product_name')
        self.assertEqual([(g['product_name'], g['unit'], g['average_listed_price'], g['sellers'])
                          for g in result['groups']], [('tomato', 'kg', '62.50', 2)])

    def test_transaction_prices_are_quantity_weighted(self):
        result = mk.average_transaction_prices(product_term='tomato', group_by='product')
        rows = {(g['shop_name'], g['unit']): g for g in result['groups']}
        a_kg = rows[('Dingle Green Farm', 'kg')]  # 5 @ 60 + 3 @ 55 = 465 / 8
        self.assertEqual((a_kg['avg_transaction_price'], a_kg['min_transaction_price'],
                          a_kg['max_transaction_price']), ('58.13', '55.00', '60.00'))
        self.assertEqual(rows[('Dingle Green Farm', 'crate')]['avg_transaction_price'], '900.00')
        self.assertEqual(rows[('Passi Harvest Co-op', 'kg')]['avg_transaction_price'], '65.00')

    def test_transaction_prices_by_category(self):
        groups = {(g['category'], g['unit']): g for g in mk.average_transaction_prices(group_by='category')['groups']}
        veg_kg = groups[('Vegetables', 'kg')]  # 1605 / 25
        self.assertEqual((veg_kg['avg_transaction_price'], veg_kg['quantity_sold'], veg_kg['sellers']),
                         ('64.20', '25.00', 2))


class ActivityAndTrendTests(MarketplaceData):
    def test_highest_activity(self):
        items = mk.sales_activity('highest', limit=4, start_date='2026-10-01', end_date='2026-10-31')['items']
        self.assertEqual([(i['product_name'], i['shop_name'], i['completed_orders']) for i in items], [
            ('Tomato', 'Dingle Green Farm', 3), ('Dinorado Rice', 'Passi Harvest Co-op', 2),
            ('Tomato', 'Passi Harvest Co-op', 2), ('Kangkong', 'Dingle Green Farm', 2)])
        self.assertNotIn('quantity_sold', items[0])  # past lines may use other units

    def test_lowest_activity_includes_unsold_and_skips_new_listings(self):
        items = mk.sales_activity('lowest', limit=3)['items']
        self.assertEqual((items[0]['product_name'], items[0]['completed_orders']), ('Papaya', 0))
        names = {i['product_name'] for i in mk.sales_activity('lowest', limit=50)['items']}
        self.assertNotIn('Dragon Fruit', names)       # listed yesterday
        self.assertNotIn('Lettuce', names)            # pending seller
        self.assertNotIn('Old Squash', names)         # unavailable
        with_new = {i['product_name'] for i in mk.sales_activity('lowest', limit=50, min_listing_age_days=0)['items']}
        self.assertIn('Dragon Fruit', with_new)

    def test_monthly_trend(self):
        result = mk.sales_trend('month', start_date='2026-09-01', end_date='2026-10-31')
        sept, octo = result['series']
        self.assertEqual((sept['period_start'], sept['completed_orders'], sept['revenue'], sept['sellers']),
                         ('2026-09-01', 1, '220.00', 1))
        self.assertEqual((octo['completed_orders'], octo['revenue'], octo['sellers']), (10, '11012.00', 4))
        self.assertEqual(octo['quantity_by_unit'],
                         {'kg': '37.00', 'bundle': '10.00', 'sack': '3.00', 'piece': '24.00', 'crate': '1.00'})
        self.assertEqual(result['totals']['completed_orders'], 11)
        self.assertEqual(result['previous_period']['completed_orders'], 0)

    def test_daily_trend_respects_manila_midnight(self):
        series = mk.sales_trend('day', start_date='2026-10-31', end_date='2026-11-01')['series']
        self.assertEqual([(p['period_start'], p['completed_orders'], p['revenue']) for p in series],
                         [('2026-10-31', 1, '30.00'), ('2026-11-01', 1, '105.00')])

    def test_weekly_trend_is_zero_filled(self):
        series = mk.sales_trend('week', start_date='2026-10-05', end_date='2026-10-25')['series']
        self.assertEqual([p['period_start'] for p in series], ['2026-10-05', '2026-10-12', '2026-10-19'])
        self.assertTrue(all('completed_orders' in p for p in series))

    def test_input_validation(self):
        for call in (lambda: mk.top_products(metric='kilos'),
                     lambda: mk.top_products(start_date='31/10/2026'),
                     lambda: mk.top_products(start_date='2026-11-01', end_date='2026-10-01'),
                     lambda: mk.sales_trend('year'),
                     lambda: mk.sales_activity('middle')):
            with self.assertRaises(mk.AnalyticsInputError):
                call()

    def test_unit_normalization(self):
        self.assertEqual([mk.normalize_unit_text(u) for u in ('Kg', ' kilos ', 'sako', 'Tali', 'pcs', 'g', 'kaing')],
                         ['kg', 'kg', 'sack', 'bundle', 'piece', 'gram', 'crate'])
        self.assertEqual(mk.normalize_unit_text('banye'), 'banye')  # custom units pass through


# ── AI tools: permissions and privacy ────────────────────────────────────


class ToolPermissionTests(MarketplaceData):
    def run_ok(self, name, user, **args):
        result = run_tool(name, user, args)
        self.assertTrue(result['ok'], result)
        json.dumps(result)  # always JSON-safe
        return result

    def test_buyer_sees_rankings_without_other_sellers_figures(self):
        result = self.run_ok('marketplace_top_products', self.buyer1, limit=3)
        kg = self.unit_group(result['result'], 'kg')
        self.assertEqual(self.names(kg)[0], ('Tomato', 'Passi Harvest Co-op'))
        for item in kg:
            self.assertTrue(item['figures_hidden'])
            for field in ('quantity_sold', 'revenue', 'completed_orders', 'avg_transaction_price'):
                self.assertNotIn(field, item)
        self.assertEqual(result['access'], 'marketplace')
        self.assertIn('completed_sale', result['definitions'])
        self.assertTrue(result['notes'])

    def test_seller_sees_own_figures_only(self):
        kg = self.unit_group(self.run_ok('marketplace_top_products', self.A.user)['result'], 'kg')
        own = [i for i in kg if i['shop_name'] == 'Dingle Green Farm']
        other = [i for i in kg if i['shop_name'] != 'Dingle Green Farm']
        self.assertTrue(all('quantity_sold' in i and not i.get('figures_hidden') for i in own))
        self.assertTrue(all(i['figures_hidden'] and 'quantity_sold' not in i for i in other))

    def test_admin_and_full_policy_see_figures(self):
        kg = self.unit_group(self.run_ok('marketplace_top_products', self.admin)['result'], 'kg')
        self.assertEqual(kg[0]['quantity_sold'], '14.00')
        with override_settings(AI_ANALYTICS_PUBLIC_PRODUCT_FIGURES='full'):
            kg = self.unit_group(self.run_ok('marketplace_top_products', self.buyer1)['result'], 'kg')
        self.assertEqual(kg[0]['quantity_sold'], '14.00')

    def test_my_store_tools_use_the_callers_shop(self):
        result = self.run_ok('my_store_top_products', self.B.user, metric='revenue')
        self.assertEqual({i['shop_name'] for i in result['result']['items']}, {'Passi Harvest Co-op'})
        self.assertEqual(result['result']['items'][0]['revenue'], '7200.00')
        self.assertEqual(result['access'], 'own_store')
        lowest = self.run_ok('my_store_sales_activity', self.C.user, direction='lowest')
        self.assertEqual(lowest['result']['items'][0]['product_name'], 'Papaya')

    def test_ids_cannot_be_injected_through_arguments(self):
        for name, args in (('my_store_top_products', {'seller_id': self.A.id}),
                           ('my_purchases', {'buyer_id': self.buyer2.id}),
                           ('marketplace_top_products', {'seller_id': self.A.id})):
            result = run_tool(name, self.B.user, args)
            self.assertFalse(result['ok'])
            self.assertEqual(result['error']['code'], 'INVALID_ARGUMENT')

    def test_store_tools_require_an_approved_seller(self):
        for user in (self.buyer1, self.E.user):
            result = run_tool('my_store_top_products', user, {})
            self.assertEqual(result['error']['code'], 'PERMISSION_DENIED')
        names = {d['name'] for d in tool_declarations(self.buyer1)}
        self.assertNotIn('my_store_top_products', names)
        self.assertIn('marketplace_top_products', names)
        self.assertIn('my_store_top_products', {d['name'] for d in tool_declarations(self.A.user)})
        self.assertEqual(tool_declarations(None), [])

    def test_anonymous_and_unknown_tools(self):
        self.assertEqual(run_tool('marketplace_top_products', None)['error']['code'], 'PERMISSION_DENIED')
        self.assertEqual(run_tool('drop_tables', self.admin)['error']['code'], 'UNKNOWN_TOOL')

    def test_argument_validation(self):
        cases = [{'limit': 0}, {'limit': 'ten'}, {'metric': 'kilos'}, {'start_date': '10/01/2026'},
                 {'start_date': '2026-11-01', 'end_date': '2026-10-01'}, {'limit': True}]
        for args in cases:
            result = run_tool('marketplace_top_products', self.buyer1, args)
            self.assertEqual(result['error']['code'], 'INVALID_ARGUMENT', args)

    def test_lowest_activity_of_others_is_admin_only(self):
        self.assertEqual(run_tool('marketplace_sales_activity', self.A.user, {'direction': 'lowest'})['error']['code'],
                         'PERMISSION_DENIED')
        self.assertEqual(self.run_ok('marketplace_sales_activity', self.admin, direction='lowest')
                         ['result']['items'][0]['product_name'], 'Papaya')
        highest = self.run_ok('marketplace_sales_activity', self.buyer1, direction='highest')
        self.assertTrue(all(i['figures_hidden'] for i in highest['result']['items']))

    def test_small_groups_are_suppressed(self):
        result = self.run_ok('marketplace_transaction_prices', self.buyer1)
        self.assertEqual(result['data_status'], 'insufficient')  # every group has < 3 sellers
        veg = next(g for g in result['result']['groups'] if g['category'] == 'Vegetables' and g['unit'] == 'kg')
        self.assertIsNone(veg['avg_transaction_price'])
        with override_settings(AI_ANALYTICS_MIN_SELLERS=2):
            result = self.run_ok('marketplace_transaction_prices', self.buyer1)
        veg = next(g for g in result['result']['groups'] if g['category'] == 'Vegetables' and g['unit'] == 'kg')
        self.assertEqual(veg['avg_transaction_price'], '64.20')
        denied = run_tool('marketplace_transaction_prices', self.buyer1, {'group_by': 'product'})
        self.assertEqual(denied['error']['code'], 'PERMISSION_DENIED')

    def test_order_counts_and_trend_suppression(self):
        counts = self.run_ok('marketplace_order_counts', self.buyer1)
        self.assertEqual(counts['result']['completed_orders'], 12)  # 4 sellers
        fruits = self.run_ok('marketplace_order_counts', self.buyer1, category='Fruits')
        self.assertEqual(fruits['data_status'], 'insufficient')  # Calinog only
        self.assertIsNone(fruits['result']['completed_orders'])
        trend = self.run_ok('marketplace_sales_trend', self.buyer1, granularity='month',
                            start_date='2026-09-01', end_date='2026-10-31')
        sept, octo = trend['result']['series']
        self.assertIsNone(sept['revenue'])            # one seller in September
        self.assertEqual(octo['revenue'], '11012.00')

    def test_my_purchases_is_private_to_the_buyer(self):
        mine = self.run_ok('my_purchases', self.buyer1, metric='orders')
        self.assertEqual(mine['result']['orders']['completed_orders'], 5)
        self.assertEqual({i['product_name'] for i in mine['result']['top_products']['items']},
                         {'Tomato', 'Kangkong', 'Talong (Eggplant)', 'Dinorado Rice'})
        theirs = self.run_ok('my_purchases', self.buyer2)
        self.assertEqual(theirs['result']['orders']['completed_orders'], 4)  # O2, O5, O8, O13

    def test_no_buyer_information_in_any_tool_output(self):
        sensitive = ['maria.santos', 'Maria Santos', 'Jose Reyes', 'Ana Cruz', '09171234567', 'Poblacion',
                     'BSA-', 'order_number', 'recipient', 'delivery_address']
        users = (self.buyer1, self.A.user, self.admin)
        for name, tool in TOOLS.items():
            args = {'seller_id': self.A.id} if name == 'seller_top_products' else {}
            for user in users:
                result = run_tool(name, user, args)
                text = json.dumps(result)
                for needle in sensitive:
                    self.assertNotIn(needle, text, f'{name} as {user.email}')

    def test_seller_top_products(self):
        result = self.run_ok('seller_top_products', self.buyer1, seller_id=self.C.id, metric='orders')
        self.assertEqual(result['result']['items'][0]['product_name'], 'Guimaras Mango')
        self.assertTrue(result['result']['items'][0]['figures_hidden'])
        own = self.run_ok('seller_top_products', self.C.user, seller_id=self.C.id, metric='orders')
        self.assertEqual(own['result']['items'][0]['completed_orders'], 2)
        self.assertEqual(run_tool('seller_top_products', self.buyer1, {'seller_id': self.E.id})['error']['code'],
                         'NOT_FOUND')

    def test_listed_prices_tool(self):
        result = self.run_ok('marketplace_listed_prices', self.buyer1, product_term='tomato', group_by='product_name')
        self.assertEqual(result['result']['groups'][0]['average_listed_price'], '62.50')
