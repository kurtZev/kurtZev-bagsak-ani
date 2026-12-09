"""Price guide (owner 2026-12-09): farmgate + 40% of the gap to the market price, in pesos."""
from datetime import date
from decimal import Decimal
from types import SimpleNamespace

from django.test import TestCase

from .services import suggested_farm_price


def summary(prevailing, unit='kg', stale=False, low=None, high=None):
    return {'prevailing': Decimal(prevailing) if prevailing is not None else None,
            'low': Decimal(low) if low else None, 'high': Decimal(high) if high else None,
            'unit': unit, 'stale': stale, 'label': 'x', 'date': date(2026, 12, 8)}


TOMATO = SimpleNamespace(group='vegetables')


class PriceGuideTests(TestCase):

    def test_tomato_iloilo_december_2026(self):
        # PSA farmgate Iloilo Sept 2026 PHP 44.03; DA Western Visayas prevailing PHP 100 (8 Dec 2026).
        g = suggested_farm_price(TOMATO, summary('100'), summary('44.03'))
        self.assertEqual(g['farmgate'], Decimal('44.03'))
        self.assertEqual(g['market'], Decimal('100.00'))
        self.assertEqual(g['price'], Decimal('66.42'))          # 44.03 + 0.4 x 55.97
        self.assertEqual(g['fee'], Decimal('6.64'))              # 10%
        self.assertEqual(g['you_keep'], Decimal('59.78'))
        self.assertEqual(g['more_than_trader'], Decimal('15.75'))
        self.assertEqual(g['buyer_saves'], Decimal('33.58'))
        self.assertIn('Suggested: ₱66.42/kg', g['label'])

    def test_no_farmgate_uses_the_usual_share_of_the_market_price(self):
        g = suggested_farm_price(TOMATO, summary('100'), None)
        # vegetables: farmgate about 60% of retail -> 60 + 0.4 x 40 = 76
        self.assertEqual((g['farmgate'], g['price']), (Decimal('60.00'), Decimal('76.00')))

    def test_no_market_price_suggests_the_farmgate(self):
        g = suggested_farm_price(TOMATO, None, summary('44.03'))
        self.assertEqual((g['price'], g['market'], g['buyer_saves']), (Decimal('44.03'), None, None))

    def test_never_above_the_srp(self):
        srp = SimpleNamespace(unit='kg', max_price=Decimal('60.00'))
        g = suggested_farm_price(TOMATO, summary('100'), summary('44.03'), srp)
        self.assertEqual((g['price'], g['capped_by_srp']), (Decimal('60.00'), True))

    def test_market_below_farmgate_never_lowers_the_farmer(self):
        g = suggested_farm_price(TOMATO, summary('40'), summary('44.03'))
        self.assertEqual(g['price'], Decimal('44.03'))

    def test_stale_prices_are_not_used(self):
        self.assertIsNone(suggested_farm_price(TOMATO, summary('100', stale=True), summary('44', stale=True)))
