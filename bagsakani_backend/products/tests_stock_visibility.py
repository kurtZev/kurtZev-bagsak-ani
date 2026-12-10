"""Owner 2026-12-10: every post says how many are left; sold-out posts are hidden from buyer lists."""
from decimal import Decimal

from django.test import TestCase
from rest_framework.test import APIClient

from market.testing import commodity, product, relax_trust, seller, user
from products.models import Product, ProductVariant


def api(u=None):
    c = APIClient()
    if u is not None:
        c.force_authenticate(u)
    return c


def ids(resp):
    data = resp.data
    rows = data.get('results', data) if isinstance(data, dict) else data
    return {r['id'] for r in rows}


class StockVisibilityTests(TestCase):

    def setUp(self):
        relax_trust()
        self.farmer = seller('farm@stock.test')
        self.tomato = commodity()
        self.p = product(self.farmer, self.tomato, qty='10', price='60.00')
        self.empty = product(self.farmer, commodity('okra', 'Okra'), qty='0', price='40.00')
        self.buyer = user('b@stock.test')

    def test_card_says_how_many_are_left_and_low_stock(self):
        r = api(self.buyer).get(f'/api/products/{self.p.pk}/')
        self.assertEqual((r.data['available_quantity'], r.data['stock_status']), ('10.00', 'in_stock'))
        Product.objects.filter(pk=self.p.pk).update(quantity=Decimal('3'))
        r = api(self.buyer).get(f'/api/products/{self.p.pk}/')
        self.assertEqual((r.data['available_quantity'], r.data['stock_status']), ('3.00', 'low'))

    def test_sold_out_is_hidden_from_lists_and_comes_back_when_restocked(self):
        listed = ids(api(self.buyer).get('/api/products/'))
        self.assertIn(self.p.pk, listed)
        self.assertNotIn(self.empty.pk, listed)
        store = api(self.buyer).get(f'/api/sellers/{self.farmer.pk}/')
        if store.status_code == 200 and 'product_count' in store.data:
            self.assertEqual(store.data['product_count'], 1)
        Product.objects.filter(pk=self.empty.pk).update(quantity=Decimal('5'))
        self.assertIn(self.empty.pk, ids(api(self.buyer).get('/api/products/')))

    def test_options_all_sold_out_hide_the_post_one_back_shows_it(self):
        red = ProductVariant.objects.create(product=self.p, color='Red', stock=Decimal('0'))
        ProductVariant.objects.create(product=self.p, color='Green', stock=Decimal('0'))
        self.assertNotIn(self.p.pk, ids(api(self.buyer).get('/api/products/')),
                         'the on-hand number does not count when every option is sold out')
        red.stock = Decimal('2')
        red.save()
        self.assertIn(self.p.pk, ids(api(self.buyer).get('/api/products/')))
        r = api(self.buyer).get(f'/api/products/{self.p.pk}/')
        by = {v['color']: v['stock_status'] for v in r.data['variants']}
        self.assertEqual(by, {'Red': 'low', 'Green': 'sold_out'})

    def test_direct_open_shows_sold_out_not_an_error(self):
        r = api(self.buyer).get(f'/api/products/{self.empty.pk}/')
        self.assertEqual(r.status_code, 200)
        self.assertEqual((r.data['available_quantity'], r.data['stock_status']), ('0.00', 'sold_out'))

    def test_cart_refuses_and_checkout_says_sold_out(self):
        r = api(self.buyer).post('/api/cart/items/', {'product_id': self.empty.pk, 'quantity': 1}, format='json')
        if r.status_code != 404:
            self.assertEqual(r.status_code, 400)
        r = api(self.buyer).post('/api/orders/', {
            'items': [{'product_id': self.empty.pk, 'quantity': '1'}], 'transaction_method': 'PICKUP',
            'payment_method': 'COD'}, format='json')
        self.assertEqual(r.status_code, 400)
        self.assertIn('is sold out', str(r.data))

    def test_farmer_still_sees_his_sold_out_post(self):
        r = api(self.farmer.user).get('/api/products/mine/')
        self.assertIn(self.empty.pk, ids(r))
