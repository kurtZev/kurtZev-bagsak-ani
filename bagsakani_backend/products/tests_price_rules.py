"""Every price a buyer can pay meets the SRP / price freeze; every change is kept (who, old, new, when)."""
from datetime import timedelta
from decimal import Decimal

from django.utils import timezone

from catalog.models import Commodity
from prices.models import PriceCeiling
from products.models import Product, ProductPriceChange

from .tests_freshness_facts import Base


class PriceRulesTests(Base):

    def setUp(self):
        super().setUp()
        self.client.force_authenticate(self.seller_user)
        self.tomato = Commodity.objects.get(code='tomato')
        res = self.create({'name': 'Kamatis', 'commodity': 'tomato', 'price': '55', 'quantity': '50', 'unit': 'kg',
                           'harvest_date': str(timezone.localdate()), 'municipality': 'Dumangas'})
        self.assertEqual(res.status_code, 201, res.data)
        self.product = Product.objects.get(pk=res.data['id'])
        PriceCeiling.objects.create(commodity=self.tomato, kind=PriceCeiling.Kind.PRICE_FREEZE,
                                    max_price=Decimal('60'), unit='kg', area_code='0603000000', area_name='Iloilo',
                                    valid_from=timezone.localdate(), source_note='Iloilo calamity')

    def patch(self, data):
        self.client.force_authenticate(self.seller_user)
        return self.client.patch(f'/api/products/{self.product.pk}/', data, format='json')

    def test_option_and_bulk_prices_meet_the_freeze(self):
        r = self.patch({'variants': [{'size': 'Large', 'color': '', 'stock': '5', 'price': '75'}]})
        self.assertEqual(r.status_code, 400, r.data)
        self.assertIn('Iloilo', str(r.data['variants']))
        # Bulk tiers are always below the standard price; a freeze below both still binds them.
        PriceCeiling.objects.filter(commodity=self.tomato).update(max_price=Decimal('40'))
        r = self.patch({'bulk_prices': [{'min_quantity': '10', 'unit_price': '45'}]})
        self.assertEqual(r.status_code, 400, r.data)
        self.assertIn('Iloilo', str(r.data))
        PriceCeiling.objects.filter(commodity=self.tomato).update(max_price=Decimal('60'))
        self.assertEqual(self.patch({'bulk_prices': [{'min_quantity': '10', 'unit_price': '50'}]}).status_code, 200)

    def test_bagsak_and_scheduled_sale_prices_meet_the_freeze(self):
        # A freeze lower than the current price: a "sale" still above it is refused.
        PriceCeiling.objects.filter(commodity=self.tomato).update(max_price=Decimal('40'))
        r = self.client.post(f'/api/products/{self.product.pk}/activate-bagsak-presyo/', {'bagsak_price': '45'},
                             format='json')
        self.assertEqual(r.status_code, 400, r.data)
        self.assertIn('Iloilo', r.data['bagsak_price'])
        from products.serializers import ScheduledSaleCreateSerializer

        start = timezone.now() + timedelta(hours=1)
        s = ScheduledSaleCreateSerializer(data={'product_ids': [self.product.pk], 'sale_price': '45',
                                                'starts_at': start, 'ends_at': start + timedelta(days=1)},
                                          context={'seller': self.seller})
        self.assertFalse(s.is_valid())
        self.assertIn('Iloilo', str(s.errors['sale_price']))

    def test_every_change_is_kept_and_big_jumps_are_flagged(self):
        PriceCeiling.objects.all().delete()
        self.assertEqual(self.patch({'price': '58'}).status_code, 200)
        self.assertEqual(self.patch({'variants': [{'size': 'Large', 'color': '', 'stock': '5', 'price': '70'}]}).status_code, 200)
        self.assertEqual(self.patch({'price': '80'}).status_code, 200)  # 55 -> 80 within a day: +45%
        rows = list(ProductPriceChange.objects.filter(product=self.product).order_by('id'))
        self.assertEqual([(r.kind, r.old_price, r.new_price) for r in rows],
                         [('PRICE', Decimal('55.00'), Decimal('58.00')), ('VARIANT', None, Decimal('70.00')),
                          ('PRICE', Decimal('58.00'), Decimal('80.00'))])
        self.assertEqual(rows[0].changed_by, self.seller_user)
        self.assertFalse(rows[0].flagged)
        self.assertTrue(rows[2].flagged)
        self.assertIn('Up 45%', rows[2].flag_reason)
        # Farmer sees the history; a buyer sees only "Price updated today".
        history = self.client.get(f'/api/products/{self.product.pk}/price-history/')
        self.assertEqual(len(history.data['changes']), 3)
        self.client.force_authenticate(self.buyer)
        self.assertEqual(self.client.get(f'/api/products/{self.product.pk}/price-history/').status_code, 404)
        detail = self.client.get(f'/api/products/{self.product.pk}/')
        self.assertTrue(detail.data['price_updated_today'])

    def test_more_than_five_changes_a_day_are_flagged(self):
        PriceCeiling.objects.all().delete()
        for price in ('54', '53', '52', '51', '50', '49'):
            self.patch({'price': price})
        last = ProductPriceChange.objects.filter(product=self.product).order_by('-id').first()
        self.assertTrue(last.flagged)
        self.assertIn('6 price changes', last.flag_reason)

    def test_custom_unlisted_product_uses_category_town_median_check(self):
        from prices.services import check_category_median_price
        from products.models import Category, Product

        cat, _ = Category.objects.get_or_create(name='Vegetables')
        # Seed 3 peer listings in the same category, town & unit (median = P100)
        for idx, p in enumerate(('90.00', '100.00', '110.00')):
            Product.objects.create(
                seller=self.seller, category=cat, commodity=None,
                name=f'Local Herb {idx}', price=Decimal(p), quantity=10, unit='kg',
                municipality='Santa Barbara', province='Iloilo', is_available=True,
            )
        # Normal price -> not an outlier
        ok = check_category_median_price(cat, Decimal('120.00'), 'kg', municipality='Santa Barbara', province='Iloilo')
        self.assertIsNotNone(ok)
        self.assertFalse(ok['outlier'])
        self.assertEqual(ok['median'], '100.00')

        # >30% above local category median -> flagged outlier warning
        high = check_category_median_price(cat, Decimal('150.00'), 'kg', municipality='Santa Barbara', province='Iloilo')
        self.assertIsNotNone(high)
        self.assertTrue(high['outlier'])
        self.assertIn('50% above', high['warning'])
