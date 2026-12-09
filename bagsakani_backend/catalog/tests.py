from decimal import Decimal

from django.core.management import call_command
from django.test import TestCase
from rest_framework.test import APIClient

from catalog.models import Commodity
from catalog.seed_data import COMMODITIES
from catalog.services import guess_commodity_code, seed_commodities


class SeedTests(TestCase):
    def test_migration_seeded_every_commodity(self):
        self.assertEqual(Commodity.objects.count(), len(COMMODITIES))

    def test_seed_is_idempotent_and_keeps_staff_edits(self):
        tomato = Commodity.objects.get(code='tomato')
        tomato.name_hil = 'confirmed by staff'
        tomato.is_active = False
        tomato.save()
        created, updated = seed_commodities()
        self.assertEqual((created, updated), (0, 0))
        tomato.refresh_from_db()
        self.assertEqual(tomato.name_hil, 'confirmed by staff')
        self.assertFalse(tomato.is_active)

    def test_seed_restores_changed_fields(self):
        Commodity.objects.filter(code='bangus').update(shelf_life_hours=999)
        call_command('seed_commodities', stdout=open('/dev/null', 'w'))
        self.assertEqual(Commodity.objects.get(code='bangus').shelf_life_hours, 24)

    def test_no_unconfirmed_local_names(self):
        self.assertFalse(Commodity.objects.exclude(name_hil='').exists())
        self.assertFalse(Commodity.objects.exclude(name_krj='').exists())

    def test_three_sectors_and_rules(self):
        self.assertEqual(set(Commodity.objects.values_list('sector', flat=True)), {'CROPS', 'FISHERIES', 'LIVESTOCK'})
        self.assertEqual(Commodity.objects.get(code='hog-live').sale_rule, 'LIVE_ONLY')
        self.assertEqual(Commodity.objects.get(code='pork-liempo').sale_rule, 'ACCREDITED_ONLY')
        self.assertTrue(Commodity.objects.get(code='bangus').needs_cold_chain)
        self.assertEqual(Commodity.objects.get(code='bangus').freshness_fact, 'CATCH_TIME')

    def test_unit_conversion_only_where_standard(self):
        rice = Commodity.objects.get(code='rice-well-milled')
        self.assertEqual(rice.to_kg(Decimal('2'), 'sako'), Decimal('100'))
        self.assertIsNone(Commodity.objects.get(code='tomato').to_kg(Decimal('1'), 'kaing'))
        self.assertEqual(Commodity.objects.get(code='tomato').to_kg(Decimal('3'), 'kg'), Decimal('3'))


class CatalogAPITests(TestCase):
    def setUp(self):
        self.client = APIClient()

    def test_shape(self):
        res = self.client.get('/api/catalog/commodities/')
        self.assertEqual(res.status_code, 200)
        self.assertIn('max-age=3600', res['Cache-Control'])
        row = next(r for r in res.json() if r['code'] == 'sitaw')
        self.assertEqual(set(row), {
            'code', 'sector', 'group', 'name_en', 'name_fil', 'name_hil', 'default_unit', 'units',
            'unit_kg', 'shelf_life_hours', 'freshness_fact', 'sale_rule', 'needs_cold_chain',
            'substitutes', 'picture',
        })
        self.assertEqual(row['substitutes'], ['habichuelas'])
        self.assertEqual(row['units'], ['kg', 'tali'])
        self.assertEqual(row['picture'], 'commodities/sitaw.png')

    def test_sector_filter_and_inactive_hidden(self):
        Commodity.objects.filter(code='bangus').update(is_active=False)
        rows = self.client.get('/api/catalog/commodities/?sector=fisheries').json()
        self.assertTrue(rows)
        self.assertTrue(all(r['sector'] == 'FISHERIES' for r in rows))
        self.assertNotIn('bangus', [r['code'] for r in rows])
        # An inactive commodity is not offered as a substitute either.
        tilapia = next(r for r in rows if r['code'] == 'tilapia')
        self.assertNotIn('bangus', tilapia['substitutes'])

    def test_units(self):
        rows = self.client.get('/api/catalog/units/').json()
        self.assertIn({'code': 'sako', 'name_en': 'sack', 'name_fil': 'sako'}, rows)

    def test_query_count_flat(self):
        with self.assertNumQueries(2):
            self.client.get('/api/catalog/commodities/')


class GuessTests(TestCase):
    def test_guess(self):
        self.assertEqual(guess_commodity_code('Fresh Kamatis from Pototan'), 'tomato')
        self.assertEqual(guess_commodity_code('Bangus (large)'), 'bangus')
        self.assertIsNone(guess_commodity_code('Kamatis and talong bundle'))
        self.assertIsNone(guess_commodity_code('Assorted vegetables'))
        self.assertIsNone(guess_commodity_code('Yellow', 'Corn'))
