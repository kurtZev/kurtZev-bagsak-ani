"""Prices: parsers on real reports (Dec 8 2026), area codes, matching, local fallback, ceilings, API, fetch job."""
import json
from datetime import timedelta
from decimal import Decimal
from io import StringIO
from pathlib import Path
from types import SimpleNamespace
from unittest import mock

from django.core.management import CommandError, call_command
from django.test import TestCase, override_settings
from django.utils import timezone
from rest_framework.test import APIClient

from accounts.models import User
from catalog.models import Commodity
from orders.models import Order, OrderItem
from products.models import Product
from sellers.models import SellerProfile

from .areas import AreaError, find_place, for_product, from_point, resolve_code
from .fetchers.parsers import PARSERS, parse_da_car, parse_da_mimaropa, parse_da_national, parse_dpi, parse_psa
from .fetchers.remote import FetchError, FetchResult, newest_da_national_link, newest_drive_pdf, recent_only
from .matching import alias_index, match
from .models import FetchRun, Level, PriceCeiling, PriceObservation, PriceType, Source
from .regions import psa_geo_map
from .services import check_listing_price, local_price, marketplace_price, price_summary, record_local_report, store_rows

FIXTURES = Path(__file__).resolve().parent / 'fixtures'
D = Decimal

DINGLE = '0603016000'          # Iloilo, Western Visayas
ILOILO_CITY = '0631000000'     # HUC, inside Iloilo province
ROXAS = '0601914000'           # Capiz, Western Visayas
LA_TRINIDAD = '1401110000'     # Benguet, CAR
BAGUIO = '1430300000'          # HUC, Benguet, CAR
MANILA = '1380600000'          # NCR, no province
PANABO = '1102315000'          # Davao del Norte: no DA daily source


def text(name):
    return (FIXTURES / name).read_text(encoding='utf-8')


def by_name(rows, fragment, market=None):
    return [r for r in rows if fragment in r['raw_name'] and (market is None or r['market'] == market)]


class ParserTests(TestCase):
    def test_da_national(self):
        when, rows = parse_da_national(text('da_national_2026-12-08.txt'))
        self.assertEqual(str(when), '2026-12-08')
        self.assertEqual(len(rows), 50)
        self.assertTrue(all(r['level'] == 'REGION' and r['market'] == 'NCR wet markets' for r in rows))
        self.assertEqual(by_name(rows, 'FRUITS > Melon')[0]['prevailing'], D('107.50'))

    def test_cagayan_valley_numbered_rows(self):
        when, rows = PARSERS['dpi_numbered'](text('da_r2_2026-12-08.txt'), 'Cagayan Valley')
        self.assertEqual(str(when), '2026-12-08')
        well = by_name(rows, 'LOCAL COMMERCIAL RICE > Well Milled')
        self.assertEqual(well[0]['prevailing'], D('53.73'))
        self.assertFalse(any(r['raw_name'].startswith('13 ') or ' > 13 ' in r['raw_name'] for r in rows))
        # "8 Basmati n/a" is not reported, so there is no local basmati line.
        self.assertFalse(by_name(rows, 'LOCAL COMMERCIAL RICE > Basmati'))

    def test_central_luzon(self):
        when, rows = parse_dpi(text('da_r3_2026-12-08.txt'), 'Central Luzon')
        self.assertEqual(str(when), '2026-12-08')
        self.assertEqual(by_name(rows, 'IMPORTED COMMERCIAL RICE > Glutinous Rice')[0]['prevailing'], D('59.48'))
        self.assertFalse(by_name(rows, 'Basmati'))  # "N/A"
        self.assertEqual(by_name(rows, 'Tomato')[0]['prevailing'], D('58.78'))

    def test_mimaropa_low_high_average(self):
        when, rows = parse_da_mimaropa(text('da_r4b_2026-12-08.txt'))
        self.assertEqual(str(when), '2026-12-08')
        row = by_name(rows, 'IMPORTED COMMERCIAL RICE > Glutinous')[0]
        self.assertEqual((row['price_low'], row['price_high'], row['prevailing']), (D('56.00'), D('75.00'), D('65.58')))
        self.assertFalse(by_name(rows, 'Basmati'))  # "- - - -"
        egg = by_name(rows, 'Chicken Egg (White, Medium)')[0]
        self.assertEqual(egg['unit'], 'piece')

    def test_cordillera_provinces(self):
        when, rows = parse_da_car(text('da_car_2026-12-08.txt'))
        self.assertEqual(str(when), '2026-12-08')  # "Tue, 8Dec 2026"
        glutinous = by_name(rows, 'LOCAL COMMERCIAL RICE > Glutinous')
        benguet = [r for r in glutinous if r['market'] == 'Benguet'][0]
        self.assertEqual((benguet['price_low'], benguet['price_high']), (D('64.00'), D('140.00')))
        self.assertIsNone(benguet['prevailing'])  # a province gets only its published low/high
        self.assertEqual(benguet['level'], 'PROVINCE')
        baguio = [r for r in glutinous if r['market'] == 'Baguio City'][0]
        self.assertEqual(baguio['level'], 'MUNICIPALITY')
        regional = [r for r in glutinous if r['market'] == 'Cordillera (CAR)'][0]
        self.assertEqual((regional['level'], regional['prevailing']), ('REGION', D('85.05')))
        # A line after the repeated page header keeps its real section.
        self.assertTrue(by_name(rows, 'FISH PRODUCTS > Bonito'))
        self.assertFalse([r for r in rows if r['raw_name'].startswith('PROVINCE >')])
        # The unit column says "kg" for eggs; the name wins.
        self.assertEqual(by_name(rows, 'Chicken Egg (White, Medium)')[0]['unit'], 'piece')

    def test_western_visayas(self):
        when, rows = PARSERS['r6'](text('da_r6_2026-12-08.txt'), 'Western Visayas')
        self.assertEqual(str(when), '2026-12-08')
        self.assertEqual(len(rows), 31)

    def test_psa_rows_carry_psgc_codes(self):
        meta = json.loads(text('psa_meta_0032M4AFN05.json'))
        data = json.loads(text('psa_data_0032M4AFN05.json'))
        rows = parse_psa(meta, data)
        self.assertTrue(rows)
        levels = {(r['level'], r['region_code'], r['province_code']) for r in rows}
        self.assertIn(('REGION', '0600000000', ''), levels)
        self.assertIn(('PROVINCE', '0600000000', '0603000000'), levels)  # Iloilo
        self.assertTrue(all(r['date'].day == 1 for r in rows))

    def test_psa_geography_nationwide(self):
        places = psa_geo_map(json.loads(text('psa_geo_all.json')))
        by_label = {p['name']: p for p in places.values()}
        self.assertEqual(by_label['Philippines']['level'], 'NATIONAL')
        self.assertEqual(by_label['Western Visayas']['region_code'], '0600000000')
        self.assertEqual(by_label['Benguet']['province_code'], '1401100000')
        self.assertEqual(by_label['City of Davao']['level'], 'MUNICIPALITY')
        self.assertEqual(by_label['Sulu']['region_code'], '1900000000')  # not the footnoted copy under IX
        regions = [p for p in places.values() if p['level'] == 'REGION']
        self.assertEqual(len(regions), 17)  # every region but NIR (not in the bundled PSGC)
        self.assertGreaterEqual(len([p for p in places.values() if p['level'] == 'PROVINCE']), 75)


class AreaTests(TestCase):
    def test_codes(self):
        dingle = resolve_code(DINGLE)
        self.assertEqual((dingle.province_name, dingle.region_code), ('Iloilo', '0600000000'))
        self.assertEqual(resolve_code('063016000'), dingle)  # 9-digit code
        city = resolve_code(ILOILO_CITY)
        self.assertEqual(city.province_code, '0603000000')  # an HUC still sits in its province
        self.assertEqual(resolve_code(MANILA).province_code, '')
        self.assertEqual(resolve_code('1401100000').municipality_code, '')
        with self.assertRaises(AreaError):
            resolve_code('9999999999')
        with self.assertRaises(AreaError):
            resolve_code('Dingle')

    def test_names(self):
        self.assertEqual(find_place('Passi City', 'Iloilo').municipality_name, 'City of Passi')
        self.assertEqual(find_place('Duenas', 'Iloilo').municipality_name, 'Dueñas')
        self.assertIsNone(find_place('Bontoc'))  # two Bontocs: never guess
        self.assertEqual(find_place('Bontoc', 'Mountain Province').municipality_code, '1404404000')
        product = SimpleNamespace(municipality='', city='', province='Capiz')
        self.assertEqual(for_product(product).province_code, '0601900000')

    def test_point(self):
        from config.district4_boundaries import is_within_4th_district

        _, town = is_within_4th_district(11.1052, 122.6417)  # Passi City centre
        self.assertEqual(from_point(11.1052, 122.6417), find_place(town, 'Iloilo'))
        self.assertEqual(from_point(11.1052, 122.6417).municipality_name, 'City of Passi')
        self.assertIsNone(from_point(7.19, 125.45))  # Davao: no boundary on file


class MatchingTests(TestCase):
    def setUp(self):
        self.index = alias_index()
        self.code = dict(Commodity.objects.values_list('id', 'code'))

    def matched(self, source, name):
        commodity_id, _ = match(source, name, self.index)
        return self.code.get(commodity_id)

    def test_regional_rows(self):
        self.assertEqual(self.matched(Source.DA, 'LOWLAND VEGETABLES > Tomato 15-18 pcs/kg'), 'tomato')
        self.assertEqual(self.matched(Source.DA, 'Tomato'), 'tomato')
        self.assertEqual(self.matched(Source.DA, 'FRUITS > Melon'), 'melon')
        self.assertEqual(self.matched(Source.DA, 'FRUITS > Watermelon Round, Ripe'), 'watermelon')
        self.assertEqual(self.matched(Source.DA, 'Watermelon'), 'watermelon')

    def test_imported_never_matches_local(self):
        self.assertIsNone(self.matched(Source.DA, 'FISH PRODUCTS > Galunggong, Imported Male, Medium'))
        self.assertEqual(self.matched(Source.DA, 'FISH PRODUCTS > Galunggong, Local Male, Medium'), 'galunggong')

    def test_psa_exact(self):
        self.assertEqual(self.matched(Source.PSA_FARMGATE, 'Tomato'), 'tomato')
        self.assertIsNone(self.matched(Source.PSA_FARMGATE, 'Tomato, cherry'))


class FallbackTests(TestCase):
    """Most local recent price first; the answer names its level and never relabels."""

    def setUp(self):
        self.tomato = Commodity.objects.get(code='tomato')
        self.rice = Commodity.objects.get(code='rice-well-milled')
        yesterday = timezone.localdate() - timedelta(days=1)
        self.day = yesterday
        for key, parser, fixture, region in (
            ('da_r6', 'r6', 'da_r6_2026-12-08.txt', '0600000000'),
            ('da_ncr', 'dpi', 'da_national_2026-12-08.txt', '1300000000'),
            ('da_car', 'car', 'da_car_2026-12-08.txt', '1400000000'),
        ):
            _, rows = PARSERS[parser](text(fixture), 'x' if parser != 'dpi' else 'NCR wet markets')
            store_rows(key, Source.DA, yesterday, rows, '', region)

    def area(self, code):
        return resolve_code(code)

    def test_town_in_western_visayas_gets_the_regional_price_labelled_regional(self):
        answer = local_price(self.tomato, PriceType.RETAIL, self.area(DINGLE))
        self.assertEqual(answer['level'], Level.REGION)
        self.assertEqual(answer['area_code'], '0600000000')
        self.assertEqual((answer['low'], answer['high'], answer['prevailing']), (D('60.00'), D('120.00'), D('90.00')))
        self.assertEqual(answer['label'], f'DA Western Visayas, regional, {self.day:%b} {self.day.day}')

    def test_benguet_town_gets_its_province(self):
        answer = local_price(self.rice, PriceType.RETAIL, self.area(LA_TRINIDAD))
        self.assertEqual(answer['level'], Level.PROVINCE)
        self.assertEqual(answer['area'], 'Benguet')
        self.assertIsNone(answer['prevailing'])
        self.assertEqual((answer['low'], answer['high']), (D('46.00'), D('55.00')))
        self.assertIn('Benguet (provincial)', answer['label'])

    def test_baguio_gets_its_own_city(self):
        answer = local_price(self.rice, PriceType.RETAIL, self.area(BAGUIO))
        self.assertEqual(answer['level'], Level.MUNICIPALITY)
        self.assertEqual(answer['area_code'], BAGUIO)

    def test_manila(self):
        answer = local_price(self.tomato, PriceType.RETAIL, self.area(MANILA))
        self.assertEqual((answer['level'], answer['area_code']), (Level.REGION, '1300000000'))

    def test_no_source_means_no_price_not_another_regions(self):
        self.assertIsNone(local_price(self.tomato, PriceType.RETAIL, self.area(PANABO)))

    def test_stale_town_report_loses_to_fresh_regional_but_beats_nothing(self):
        officer = User.objects.create_user(email='mao@bagsakani.ph', name='MAO', password='Password123!')
        old = timezone.localdate() - timedelta(days=20)
        record_local_report(self.tomato, self.area(DINGLE), old, 'kg', officer, prevailing=D('70'))
        answer = local_price(self.tomato, PriceType.RETAIL, self.area(DINGLE))
        self.assertEqual(answer['level'], Level.REGION)
        record_local_report(self.tomato, self.area(DINGLE), timezone.localdate(), 'kg', officer, prevailing=D('72'))
        answer = local_price(self.tomato, PriceType.RETAIL, self.area(DINGLE))
        self.assertEqual((answer['level'], answer['prevailing'], answer['source']), (Level.MUNICIPALITY, D('72'), 'LOCAL_MAO'))
        self.assertTrue(answer['label'].startswith('Dingle MAO, town,'))

    def test_everything_stale_returns_the_most_local_marked_stale(self):
        PriceObservation.objects.update(date=timezone.localdate() - timedelta(days=30))
        answer = local_price(self.tomato, PriceType.RETAIL, self.area(DINGLE))
        self.assertEqual(answer['level'], Level.REGION)
        self.assertTrue(answer['stale'])

    def test_farmgate_province_then_national(self):
        month = timezone.localdate().replace(day=1)
        rows = [
            {'raw_name': 'Tomato', 'market': 'Iloilo', 'level': 'PROVINCE', 'area': 'Iloilo', 'date': month,
             'region_code': '0600000000', 'province_code': '0603000000', 'municipality_code': '',
             'prevailing': D('40.10'), 'unit': 'kg'},
            {'raw_name': 'Tomato', 'market': 'Philippines', 'level': 'NATIONAL', 'area': 'Philippines', 'date': month,
             'region_code': '', 'province_code': '', 'municipality_code': '', 'prevailing': D('45.00'), 'unit': 'kg'},
        ]
        store_rows('psa', Source.PSA_FARMGATE, month, rows)
        self.assertEqual(local_price(self.tomato, PriceType.FARMGATE, self.area(DINGLE))['prevailing'], D('40.10'))
        roxas = local_price(self.tomato, PriceType.FARMGATE, self.area(ROXAS))
        self.assertEqual((roxas['level'], roxas['prevailing']), (Level.NATIONAL, D('45.00')))
        self.assertIn('PSA farmgate, Philippines (national)', roxas['label'])


class CeilingAndListingTests(FallbackTests):
    def test_province_freeze_applies_only_there(self):
        PriceCeiling.objects.create(commodity=self.tomato, kind=PriceCeiling.Kind.PRICE_FREEZE, max_price=D('90'),
                                    unit='kg', area_code='0603000000', area_name='Iloilo',
                                    valid_from=timezone.localdate(), source_note='State of calamity, Iloilo')
        refused = check_listing_price(self.tomato, D('95'), 'kg', self.area(DINGLE))
        self.assertTrue(refused['ceiling_exceeded'])
        self.assertIn('in Iloilo', refused['ceiling_message'])
        allowed = check_listing_price(self.tomato, D('95'), 'kg', self.area(ROXAS))
        self.assertFalse(allowed['ceiling_exceeded'])

    def test_national_srp_everywhere_strictest_wins(self):
        PriceCeiling.objects.create(commodity=self.tomato, kind=PriceCeiling.Kind.SRP, max_price=D('120'), unit='kg',
                                    valid_from=timezone.localdate(), source_note='DA SRP')
        PriceCeiling.objects.create(commodity=self.tomato, kind=PriceCeiling.Kind.PRICE_FREEZE, max_price=D('100'),
                                    unit='kg', area_code=PANABO, valid_from=timezone.localdate(),
                                    valid_to=timezone.localdate() - timedelta(days=1), source_note='lifted')
        self.assertTrue(check_listing_price(self.tomato, D('121'), 'kg', self.area(PANABO))['ceiling_exceeded'])
        self.assertFalse(check_listing_price(self.tomato, D('110'), 'kg', self.area(PANABO))['ceiling_exceeded'])
        self.assertTrue(check_listing_price(self.tomato, D('121'), 'kg', None)['ceiling_exceeded'])

    def test_warning_names_the_regional_reference(self):
        result = check_listing_price(self.tomato, D('200'), 'kg', self.area(DINGLE))
        self.assertFalse(result['ceiling_exceeded'])
        self.assertIn('DA Western Visayas, regional', result['warning'])
        self.assertIn('DA Western Visayas', result['reference'])
        self.assertIsNone(check_listing_price(self.tomato, D('80'), 'kg', self.area(DINGLE))['warning'])

    def test_no_local_source_no_warning(self):
        result = check_listing_price(self.tomato, D('500'), 'kg', self.area(PANABO))
        self.assertIsNone(result['warning'])
        self.assertIsNone(result['da_high'])


class MarketplaceTests(TestCase):
    def setUp(self):
        self.tomato = Commodity.objects.get(code='tomato')
        seller_user = User.objects.create_user(email='f@bagsakani.ph', name='F', password='Password123!',
                                               role=User.Role.SELLER)
        self.seller = SellerProfile.objects.create(user=seller_user, shop_name='Dingle Farm',
                                                   status=SellerProfile.Status.APPROVED)
        self.buyer = User.objects.create_user(email='b@bagsakani.ph', name='B', password='Password123!')
        self.product = Product.objects.create(seller=self.seller, commodity=self.tomato, name='Kamatis', price=D('80'),
                                              quantity=D('10'), unit='kg', municipality='Dingle', province='Iloilo')

    def sell(self, n, price, days_ago=1, status=Order.Status.COMPLETED):
        order = Order.objects.create(user=self.buyer, order_number=f'BA-M{n}', status=status,
                                     completed_at=timezone.now() - timedelta(days=days_ago))
        OrderItem.objects.create(order=order, product=self.product, seller=self.seller, product_name='Kamatis',
                                 quantity=1, price=D(price), unit='kg')

    def test_median_of_recent_completed_orders_in_the_town(self):
        for n, price in enumerate(['60', '70', '80', '90', '100']):
            self.sell(n, price)
        self.sell(10, '500', days_ago=30)  # too old
        answer = marketplace_price(self.tomato, resolve_code(DINGLE))
        self.assertEqual((answer['prevailing'], answer['orders'], answer['level']), (D('80.00'), 5, Level.MUNICIPALITY))
        self.assertIn('BagsakAni sales in Dingle', answer['label'])
        self.assertIsNone(marketplace_price(self.tomato, resolve_code('0603018000')))  # Dumangas: none sold

    @override_settings(PRICES_MARKETPLACE_MIN_ORDERS=6)
    def test_too_few_orders(self):
        for n in range(5):
            self.sell(n, '80')
        self.assertIsNone(marketplace_price(self.tomato, resolve_code(DINGLE)))


class ApiTests(FallbackTests):
    def get(self, query=''):
        return APIClient().get(f'/api/prices/tomato/{query}')

    def test_shape_with_town(self):
        res = self.get(f'?municipality={DINGLE}')
        self.assertEqual(res.status_code, 200)
        self.assertEqual(set(res.data), {'commodity', 'area', 'retail', 'farmgate', 'marketplace',
                                         'suggested_farm_price', 'ceiling', 'stale'})
        self.assertEqual(res.data['area']['municipality'], 'Dingle')
        retail = res.data['retail']
        self.assertEqual(set(retail), {'level', 'area_code', 'area', 'source', 'feed', 'publisher', 'label', 'low',
                                       'high', 'prevailing', 'unit', 'date', 'market', 'source_url', 'stale'})
        self.assertEqual((retail['level'], retail['prevailing'], retail['date']), ('REGION', '90.00', str(self.day)))
        self.assertFalse(res.data['stale'])
        self.assertIn('max-age=900', res['Cache-Control'])

    @override_settings(PRICES_DEFAULT_AREA_CODE='')
    def test_without_location_lists_regions(self):
        res = self.get()
        self.assertIsNone(res.data['retail'])
        self.assertIsNone(res.data['area'])
        regions = {r['area_code'] for r in res.data['regional_retail']}
        self.assertEqual(regions, {'0600000000', '1300000000', '1400000000'})
        car = [r for r in res.data['regional_retail'] if r['area_code'] == '1400000000'][0]
        self.assertEqual(car['prevailing'], '54.89')  # DA's regional figure, not a province's

    def test_without_location_uses_iloilo(self):
        # The app sends no place: the guide still finds Western Visayas' market price.
        res = self.get()
        self.assertEqual(res.data['area']['province_code'], '0603000000')
        self.assertEqual(res.data['retail']['area_code'], '0600000000')

    def test_bad_location(self):
        self.assertEqual(self.get('?municipality=12').status_code, 400)
        self.assertEqual(self.get('?lat=7.19&lng=125.45').status_code, 400)
        self.assertEqual(self.get('?lat=x&lng=1').status_code, 400)
        self.assertEqual(APIClient().get('/api/prices/not-a-crop/').status_code, 404)

    def test_province_and_region_queries(self):
        self.assertEqual(self.get('?province=0603000000').data['retail']['level'], 'REGION')
        self.assertEqual(self.get('?region=1300000000').data['retail']['area_code'], '1300000000')


class FetchJobTests(TestCase):
    def ok(self):
        _, rows = PARSERS['r6'](text('da_r6_2026-12-08.txt'), 'Western Visayas')
        return FetchResult(Source.DA, timezone.localdate(), rows, 'https://example.test/r6', '0600000000')

    def broken(self):
        raise FetchError('HTTP 503')

    def test_one_region_failing_does_not_stop_the_others(self):
        fake = {'da_r6': self.ok, 'da_r9': self.broken}
        out, err = StringIO(), StringIO()
        with mock.patch('prices.management.commands.fetch_prices.feeds', return_value=fake):
            call_command('fetch_prices', stdout=out, stderr=err)
        runs = {r.feed: r for r in FetchRun.objects.all()}
        self.assertTrue(runs['da_r6'].ok)
        self.assertEqual(runs['da_r6'].rows, 31)
        self.assertGreater(runs['da_r6'].matched, 10)
        self.assertFalse(runs['da_r9'].ok)
        self.assertIn('HTTP 503', runs['da_r9'].message)
        self.assertEqual(PriceObservation.objects.filter(feed='da_r6', level=Level.REGION,
                                                         region_code='0600000000').count(), 31)

    def test_every_feed_failing_is_an_error(self):
        with mock.patch('prices.management.commands.fetch_prices.feeds', return_value={'da_r6': self.broken}):
            with self.assertRaises(CommandError):
                call_command('fetch_prices', stdout=StringIO(), stderr=StringIO())

    def test_rerun_updates_instead_of_duplicating(self):
        with mock.patch('prices.management.commands.fetch_prices.feeds', return_value={'da_r6': self.ok}):
            call_command('fetch_prices', stdout=StringIO())
            call_command('fetch_prices', stdout=StringIO())
        self.assertEqual(PriceObservation.objects.count(), 31)


class LocatorTests(TestCase):
    def test_drive_walk_skips_cigarettes_and_takes_newest(self):
        tree = {
            'root': [('d1', 'Daily Price Index', True), ('dec', 'December 2026', True), ('nov', 'November 2026', True),
                     ('t', 'TEMPLATE', True)],
            'dec': [('agri', 'Agri-Fishery Commodities', True), ('cig', 'Cigarettes', True)],
            'agri': [('f7', 'Daily-Price-Index-December-7-2026.pdf', False),
                     ('f8', 'Daily-Price-Index-December-8-2026.pdf', False)],
            'cig': [('c9', 'Daily-Cigarette-Price-Monitoring-December-9-2026.pdf', False)],
            'nov': [('n30', 'November 30, 2026.pdf', False)],
            'd1': [('x', 'DPI NEW TEMPLATE.xlsx', False)],
            't': [],
        }
        found = newest_drive_pdf('root', list_folder=lambda fid: tree[fid])
        self.assertEqual((found[0], str(found[2])), ('f8', '2026-12-08'))

    def test_da_national_link(self):
        html = ('https://www.da.gov.ph/wp-content/uploads/2026/12/Daily-Price-Index-December-7-2026.pdf '
                'https://www.da.gov.ph/wp-content/uploads/2026/12/Daily-Price-Index-December-8-2026.pdf '
                'https://www.da.gov.ph/wp-content/uploads/2026/12/Revised-Daily-Price-Index-December-8-2026.pdf')
        url, when = newest_da_national_link(html)
        self.assertTrue(url.endswith('Revised-Daily-Price-Index-December-8-2026.pdf'))
        self.assertEqual(str(when), '2026-12-08')

    def test_psa_keeps_recent_periods_only(self):
        from datetime import date

        rows = [{'date': date(2026, m, 1)} for m in range(1, 10)] + [{'date': date(2025, 12, 1)}]
        kept = sorted(r['date'].month for r in recent_only(rows, 6))
        self.assertEqual(kept, [4, 5, 6, 7, 8, 9])
