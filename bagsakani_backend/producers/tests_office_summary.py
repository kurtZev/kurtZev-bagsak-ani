"""MAO monthly summary, CSV/PDF, town ranking (counts only), and assisted onboarding."""
from datetime import datetime
from decimal import Decimal
from zoneinfo import ZoneInfo

from django.utils import timezone
from rest_framework.test import APIClient

from orders.models import Order, OrderItem
from products.models import Product

from . import assisted, town_summary
from .models import AssistedStore, ProducerVerification as PV
from .tests import Base

MANILA = ZoneInfo('Asia/Manila')


class OfficeSummaryTests(Base):

    def setUp(self):
        super().setUp()
        self.buyer = self.make_farmer('buyer@example.com', 'Ana Buyer')[0]
        # Juan: verified in Dingle in October; sells twice in November.
        self.verify(self.farmer, self.seller, self.dingle, datetime(2026, 10, 5, tzinfo=MANILA))
        self.sell(self.seller, 'Tomato', '10', '50.00', datetime(2026, 11, 3, tzinfo=MANILA))
        self.sell(self.seller, 'Tomato', '4', '50.00', datetime(2026, 11, 20, tzinfo=MANILA))
        self.sell(self.seller, 'Tomato', '1', '999.00', datetime(2026, 12, 1, 1, tzinfo=MANILA))  # next month
        # Pedro: verified in Dumangas (another town) in November.
        pedro, pedro_shop = self.make_farmer('pedro@example.com', 'Pedro Reyes')
        self.verify(pedro, pedro_shop, self.dumangas, datetime(2026, 11, 9, tzinfo=MANILA))
        self.sell(pedro_shop, 'Bangus', '3', '180.00', datetime(2026, 11, 12, tzinfo=MANILA))
        # Maria applied in Dingle, not yet verified: onboarded only.
        maria, maria_shop = self.make_farmer('maria@example.com', 'Maria Santos')
        pv = PV.objects.create(user=maria, seller=maria_shop, id_type='RSBSA', full_name='Maria Santos',
                               municipality=self.dingle, barangay='Poblacion')
        PV.objects.filter(pk=pv.pk).update(submitted_at=datetime(2026, 11, 25, tzinfo=MANILA))

    def verify(self, user, shop, town, at):
        pv = PV.objects.create(user=user, seller=shop, id_type='RSBSA', full_name=user.name, municipality=town,
                               barangay='Poblacion', status=PV.Status.VERIFIED, decided_at=at)
        PV.objects.filter(pk=pv.pk).update(submitted_at=at)

    def sell(self, shop, name, qty, price, at, n=[0]):
        n[0] += 1
        o = Order.objects.create(user=self.buyer, order_number=f'TS-{n[0]}', status=Order.Status.COMPLETED,
                                 payment_method='COD', transaction_method='PICKUP')
        OrderItem.objects.create(order=o, seller=shop, product_name=name, quantity=Decimal(qty),
                                 price=Decimal(price), unit='kg')
        Order.objects.filter(pk=o.pk).update(completed_at=at)

    def test_town_numbers_for_the_month(self):
        s = town_summary.summary(type(self.dingle).objects.filter(pk=self.dingle.pk), datetime(2026, 11, 1).date())
        self.assertEqual((s['farmers_onboarded'], s['farmers_verified'], s['farmers_verified_new']), (2, 1, 0))
        self.assertEqual((s['active_stores'], s['completed_orders'], s['sales_pesos']), (1, 2, '700.00'))
        self.assertEqual(s['top_products'][0]['product'], 'Tomato')
        self.assertEqual(s['top_products'][0]['farms'], '1-2')  # never points at one farm by number

    def test_mao_page_csv_and_pdf_show_only_its_town_and_no_names(self):
        self.client.force_login(self.mao_user)
        page = self.client.get('/mao/summary/', {'month': '2026-11'})
        self.assertContains(page, 'PHP 700.00')
        for private in ('Juan', 'Pedro', 'Maria', 'Ana Buyer', 'Bangus'):
            self.assertNotContains(page, private)
        csv = self.client.get('/mao/summary/', {'month': '2026-11', 'format': 'csv'}).content.decode('utf-8')
        self.assertIn('Sales in the app (PHP),700.00', csv)
        pdf = self.client.get('/mao/summary/', {'month': '2026-11', 'format': 'pdf'})
        self.assertEqual(pdf['Content-Type'], 'application/pdf')
        self.assertIn(b'In recognition of', pdf.content)
        self.assertIn(b'no payment or gift is attached', pdf.content)
        self.assertNotIn(b'Juan', pdf.content)

    def test_ranking_counts_towns_of_the_province(self):
        self.client.force_login(self.mao_user)
        page = self.client.get('/mao/ranking/', {'month': '2026-11'})
        rows = page.context['rows']
        self.assertEqual([r['town'] for r in rows][:2], ['Dingle', 'Dumangas'])
        self.assertNotIn('Malay', [r['town'] for r in rows])  # another province, and not rolled out
        self.assertNotContains(page, 'Juan')
        csv = self.client.get('/mao/ranking/', {'month': '2026-11', 'format': 'csv'})
        self.assertIn('Dingle', csv.content.decode('utf-8'))

    def test_staff_see_every_town(self):
        self.client.force_login(self.admin)
        page = self.client.get('/ops/producers/summary/', {'month': '2026-11'})
        self.assertContains(page, 'PHP 1240.00')  # 700 + 540
        self.assertEqual(self.client.get('/ops/producers/ranking/').status_code, 200)


class AssistedOnboardingTests(Base):

    def test_mao_starts_farmer_confirms_on_own_account(self):
        self.client.force_login(self.mao_user)
        r = self.client.post('/mao/assisted/', {
            'municipality': self.dingle.pk, 'farmer_name': 'Lito Garcia', 'farmer_phone': '09171112222',
            'shop_name': 'Lito Gulayan', 'barangay': 'Poblacion',
            'name1': 'Kangkong', 'price1': '30', 'unit1': 'bundle', 'qty1': '20'}, follow=True)
        self.assertEqual(r.status_code, 200)
        store = AssistedStore.objects.get()
        self.assertContains(r, store.code)
        self.assertContains(r, 'sms:09171112222?body=')
        self.assertEqual(Product.objects.filter(name='Kangkong').count(), 0)  # nothing live yet
        # Another town's MAO cannot start a store in Dingle.
        self.client.force_login(self.other_mao_user)
        self.client.post('/mao/assisted/', {'municipality': self.dingle.pk, 'farmer_name': 'X', 'shop_name': 'Y'})
        self.assertEqual(AssistedStore.objects.count(), 1)

        lito = type(self.farmer).objects.create_user(email='lito@example.com', name='Lito', password='pw-Strong-123')
        api = APIClient()
        api.force_authenticate(lito)
        preview = api.get(f'/api/producers/assisted/{store.code.lower()}/')
        self.assertEqual((preview.status_code, preview.data['shop_name']), (200, 'Lito Gulayan'))
        done = api.post(f'/api/producers/assisted/{store.code}/confirm/')
        self.assertEqual(done.status_code, 200, done.data)
        self.assertEqual(done.data['seller_status'], 'PENDING')  # usual approval still applies
        product = Product.objects.get(name='Kangkong')
        self.assertEqual((product.seller.user, product.price, product.municipality), (lito, Decimal('30.00'), 'Dingle'))
        # Confirming twice is harmless; someone else cannot take it.
        self.assertEqual(api.post(f'/api/producers/assisted/{store.code}/confirm/').status_code, 200)
        self.assertEqual(Product.objects.filter(name='Kangkong').count(), 1)
        api.force_authenticate(self.farmer)
        self.assertEqual(api.post(f'/api/producers/assisted/{store.code}/confirm/').status_code, 409)
        self.assertEqual(api.get('/api/producers/assisted/NOPE1234/').status_code, 404)

    def test_bad_input_is_explained(self):
        with self.assertRaisesMessage(assisted.AssistedError, 'Product 1: type the price'):
            assisted.start(self.dingle, self.mao_user, farmer_name='A', shop_name='B',
                           products=[{'name': 'Rice', 'price': 'abc'}])
        with self.assertRaisesMessage(assisted.AssistedError, "farmer's name"):
            assisted.start(self.dingle, self.mao_user, farmer_name='', shop_name='B')
