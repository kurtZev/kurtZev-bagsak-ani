"""Freshness facts on listings, catalogue rules, and the buyer's "Was it fresh?" check."""
from datetime import timedelta
from decimal import Decimal
from io import BytesIO
from unittest import mock

from django.core.files.uploadedfile import SimpleUploadedFile
from django.test import TestCase, override_settings
from django.utils import timezone
from PIL import Image
from rest_framework import status
from rest_framework.test import APIClient

from accounts.models import User
from catalog.models import Commodity
from orders.models import Order, OrderItem
from products.models import FreshnessCheck, Product
from products.services.visibility import is_publicly_listed, publicly_listed
from sellers.models import SellerProfile


def png(name='p.png'):
    buf = BytesIO()
    Image.new('RGB', (8, 8), (200, 30, 30)).save(buf, 'PNG')
    return SimpleUploadedFile(name, buf.getvalue(), content_type='image/png')


class Base(TestCase):
    def setUp(self):
        self.client = APIClient()
        self.seller_user = User.objects.create_user(
            email='farmer@bagsakani.ph', name='Farmer', password='Password123!', role=User.Role.SELLER)
        self.seller = SellerProfile.objects.create(
            user=self.seller_user, shop_name='Dumangas Farm', status=SellerProfile.Status.APPROVED)
        self.buyer = User.objects.create_user(email='buyer@bagsakani.ph', name='Buyer', password='Password123!')
        self.admin = User.objects.create_superuser(email='admin@bagsakani.ph', name='Admin', password='Password123!')

    def make(self, code, **kw):
        kw.setdefault('name', code)
        kw.setdefault('price', Decimal('50'))
        kw.setdefault('quantity', Decimal('10'))
        kw.setdefault('unit', Commodity.objects.get(code=code).default_unit)
        return Product.objects.create(seller=self.seller, commodity=Commodity.objects.get(code=code), **kw)

    def create(self, payload, fmt='json'):
        self.client.force_authenticate(self.seller_user)
        return self.client.post('/api/products/', payload, format=fmt)


class ExpiryTests(Base):
    def test_expires_from_fresh_since_and_shelf_life(self):
        caught = timezone.now() - timedelta(hours=3)
        fish = self.make('bangus', fresh_since=caught)
        self.assertEqual(fish.expires_at, caught + timedelta(hours=24))
        self.assertTrue(is_publicly_listed(fish))

    def test_expired_listing_is_hidden_everywhere(self):
        fish = self.make('bangus', fresh_since=timezone.now() - timedelta(hours=25))
        self.assertTrue(fish.is_expired)
        self.assertFalse(is_publicly_listed(fish))
        self.client.force_authenticate(self.buyer)
        self.assertEqual(self.client.get(f'/api/products/{fish.id}/').status_code, 404)
        ids = [p['id'] for p in self.client.get('/api/products/').json().get('results', [])]
        self.assertNotIn(fish.id, ids)
        # The owner still sees it, marked expired.
        self.client.force_authenticate(self.seller_user)
        data = self.client.get(f'/api/products/{fish.id}/').json()
        self.assertTrue(data['is_expired'])
        self.assertFalse(data['is_over_plan_limit'])

    def test_harvest_date_counts_when_no_time(self):
        tomato = self.make('tomato', harvest_date=timezone.localdate() - timedelta(days=6))
        self.assertTrue(tomato.is_expired)  # 5-day shelf life
        tomato.harvest_date = timezone.localdate()
        tomato.save(update_fields=['harvest_date'])
        tomato.refresh_from_db()
        self.assertFalse(tomato.is_expired)

    def test_preorder_and_legacy_listings_never_expire(self):
        pre = self.make('tomato', is_preorder=True, expected_harvest_date=timezone.localdate() + timedelta(days=9))
        self.assertIsNone(pre.expires_at)
        legacy = Product.objects.create(seller=self.seller, name='Old listing', price=1, quantity=1)
        self.assertIsNone(legacy.expires_at)
        self.assertTrue(is_publicly_listed(legacy))


class CreateRulesTests(Base):
    def test_old_client_without_commodity_still_works(self):
        res = self.create({'name': 'Mixed vegetables', 'price': '40', 'quantity': '5', 'unit': 'kg'})
        self.assertEqual(res.status_code, 201, res.data)
        self.assertIsNone(res.data['commodity'])
        self.assertNotIn('price_check', res.data)

    def test_catch_time_required_for_fish(self):
        res = self.create({'name': 'Bangus', 'commodity': 'bangus', 'price': '200', 'quantity': '5'})
        self.assertEqual(res.status_code, 400)
        self.assertIn('fresh_since', res.data)

    def test_commodity_by_code_with_facts(self):
        caught = (timezone.now() - timedelta(hours=2)).isoformat()
        res = self.create({'name': 'Bangus', 'commodity': 'bangus', 'price': '200', 'quantity': '5',
                           'unit': 'kg', 'fresh_since': caught, 'photo_source': 'CAMERA'})
        self.assertEqual(res.status_code, 201, res.data)
        self.assertEqual(res.data['commodity'], 'bangus')
        self.assertEqual(res.data['commodity_info']['name_fil'], 'Bangus')
        self.assertIsNotNone(res.data['expires_at'])
        self.assertIsNotNone(res.data['photo_taken_at'])  # camera photo stamped by the server
        self.assertFalse(res.data['photo_is_old'])
        self.assertIn('price_check', res.data)

    def test_price_freeze_in_the_listing_province_refuses_the_price(self):
        from prices.models import PriceCeiling

        tomato = Commodity.objects.get(code='tomato')
        payload = {'name': 'Kamatis', 'commodity': 'tomato', 'price': '80', 'quantity': '5', 'unit': 'kg',
                   'harvest_date': str(timezone.localdate()), 'municipality': 'Dumangas'}
        PriceCeiling.objects.create(commodity=tomato, kind=PriceCeiling.Kind.PRICE_FREEZE, max_price=Decimal('60'),
                                    unit='kg', area_code='0601900000', area_name='Capiz',
                                    valid_from=timezone.localdate(), source_note='Capiz calamity')
        self.assertEqual(self.create(payload).status_code, 201)  # Dumangas is in Iloilo, not Capiz
        PriceCeiling.objects.create(commodity=tomato, kind=PriceCeiling.Kind.PRICE_FREEZE, max_price=Decimal('60'),
                                    unit='kg', area_code='0603000000', area_name='Iloilo',
                                    valid_from=timezone.localdate(), source_note='Iloilo calamity')
        res = self.create(payload)
        self.assertEqual(res.status_code, 400)
        self.assertIn('Iloilo', str(res.data['price']))

    def test_unit_must_fit_the_commodity(self):
        res = self.create({'name': 'Kamatis', 'commodity': 'tomato', 'price': '80', 'quantity': '5',
                           'unit': 'tray', 'harvest_date': str(timezone.localdate())})
        self.assertEqual(res.status_code, 400)
        self.assertIn('unit', res.data)

    def test_kg_from_old_client_becomes_the_commodity_unit(self):
        res = self.create({'name': 'Eggs', 'commodity': 'egg-chicken', 'price': '280', 'quantity': '5',
                           'unit': 'kg', 'fresh_since': timezone.now().isoformat()})
        self.assertEqual(res.status_code, 201, res.data)
        self.assertEqual(res.data['unit'], 'tray')

    def test_future_dates_refused(self):
        res = self.create({'name': 'Kamatis', 'commodity': 'tomato', 'price': '80', 'quantity': '5',
                           'fresh_since': (timezone.now() + timedelta(days=1)).isoformat()})
        self.assertEqual(res.status_code, 400)
        self.assertIn('fresh_since', res.data)

    def test_live_animal_needs_weight_age_vaccines(self):
        base = {'name': 'Baboy', 'commodity': 'hog-live', 'price': '15000', 'quantity': '1'}
        res = self.create(base)
        self.assertEqual(res.status_code, 400)
        self.assertEqual(set(res.data), {'live_weight_kg', 'age_months', 'vaccination_note'})
        res = self.create({**base, 'live_weight_kg': '95', 'age_months': '6', 'vaccination_note': 'Hog cholera'})
        self.assertEqual(res.status_code, 201, res.data)
        self.assertEqual(res.data['unit'], 'head')
        self.assertFalse(res.data['has_shipping_permit'])

    def test_meat_needs_proof_and_staff_approval(self):
        base = {'name': 'Liempo', 'commodity': 'pork-liempo', 'price': '300', 'quantity': '5',
                'fresh_since': timezone.now().isoformat()}
        res = self.create(base)
        self.assertEqual(res.status_code, 400)
        self.assertIn('accreditation_proof', res.data)
        # Multipart: an absent boolean reads as false, so the app always sends is_available.
        res = self.create({**base, 'is_available': 'true', 'accreditation_proof': png('receipt.png')}, fmt='multipart')
        self.assertEqual(res.status_code, 201, res.data)
        self.assertEqual(res.data['accreditation_status'], 'PENDING')
        self.assertNotIn('accreditation_proof', res.data)  # staff only
        meat = Product.objects.get(pk=res.data['id'])
        self.assertFalse(is_publicly_listed(meat))
        meat.accreditation_status = Product.Accreditation.APPROVED
        meat.save()
        self.assertTrue(is_publicly_listed(meat))

    def test_photo_is_old(self):
        fresh = self.make('tomato', harvest_date=timezone.localdate(), photo_source='CAMERA', photo_taken_at=timezone.now())
        self.assertFalse(fresh.photo_is_old)
        gallery = self.make('tomato', harvest_date=timezone.localdate(), photo_source='GALLERY', photo_taken_at=timezone.now())
        self.assertTrue(gallery.photo_is_old)
        with override_settings(PHOTO_OLD_HOURS=1):
            fresh.photo_taken_at = timezone.now() - timedelta(hours=2)
            self.assertTrue(fresh.photo_is_old)


class ReceiptCheckTests(Base):
    def setUp(self):
        super().setUp()
        self.product = self.make('tomato', harvest_date=timezone.localdate())
        self.order = Order.objects.create(user=self.buyer, order_number='BA-1', status=Order.Status.COMPLETED,
                                          completed_at=timezone.now())
        self.item = OrderItem.objects.create(order=self.order, product=self.product, seller=self.seller,
                                             product_name='Tomato', quantity=2, price=Decimal('80'))
        self.client.force_authenticate(self.buyer)

    def post(self, **data):
        return self.client.post('/api/products/receipt-checks/', {'order_item_id': self.item.id, **data},
                                format='multipart')

    def test_fresh_answer(self):
        res = self.post(is_fresh=True)
        self.assertEqual(res.status_code, 201, res.data)
        self.assertEqual(res.data['refund_status'], '')
        again = self.post(is_fresh=True)
        self.assertEqual(again.status_code, 409)

    def test_not_fresh_needs_photo_and_opens_refund(self):
        self.assertEqual(self.post(is_fresh=False).status_code, 400)
        res = self.post(is_fresh=False, photo=png(), note='Bulok na')
        self.assertEqual(res.status_code, 201, res.data)
        self.assertEqual(res.data['refund_status'], 'OPEN')
        listing = self.client.get(f'/api/products/receipt-checks/?order_id={self.order.id}').json()
        self.assertEqual(len(listing['checks']), 1)
        self.assertIsNotNone(listing['window_closes_at'])

    def test_window_and_ownership(self):
        Order.objects.filter(pk=self.order.pk).update(completed_at=timezone.now() - timedelta(hours=3))
        self.assertEqual(self.post(is_fresh=True).status_code, 409)
        Order.objects.filter(pk=self.order.pk).update(completed_at=timezone.now(), status=Order.Status.TO_RECEIVE)
        self.assertEqual(self.post(is_fresh=True).status_code, 409)
        Order.objects.filter(pk=self.order.pk).update(status=Order.Status.COMPLETED)
        stranger = User.objects.create_user(email='x@bagsakani.ph', name='X', password='Password123!')
        self.client.force_authenticate(stranger)
        self.assertEqual(self.post(is_fresh=True).status_code, 404)
        self.assertEqual(self.client.get(f'/api/products/receipt-checks/?order_id={self.order.id}').status_code, 404)

    def test_seller_rating_shown_after_enough_answers(self):
        self.client.force_authenticate(self.buyer)
        data = self.client.get(f'/api/products/{self.product.id}/').json()
        self.assertEqual(data['seller_freshness'], {'answers': 0, 'fresh_percent': None})
        for n, fresh in enumerate([True, True, False]):
            order = Order.objects.create(user=self.buyer, order_number=f'BA-R{n}', status=Order.Status.COMPLETED,
                                         completed_at=timezone.now())
            item = OrderItem.objects.create(order=order, product=self.product, seller=self.seller,
                                            product_name='Tomato', quantity=1, price=Decimal('80'))
            FreshnessCheck.objects.create(order_item=item, buyer=self.buyer, seller=self.seller,
                                          product=self.product, is_fresh=fresh)
        data = self.client.get(f'/api/products/{self.product.id}/').json()
        self.assertEqual(data['seller_freshness'], {'answers': 3, 'fresh_percent': 67})
        rows = self.client.get('/api/products/').json()['results']
        self.assertEqual(rows[0]['seller_freshness']['fresh_percent'], 67)


class VisibilityQueryTests(Base):
    def test_publicly_listed_keeps_legacy_and_fresh_drops_expired_and_unapproved_meat(self):
        legacy = Product.objects.create(seller=self.seller, name='Legacy', price=1, quantity=1)
        ok = self.make('tomato', harvest_date=timezone.localdate())
        old = self.make('tomato', harvest_date=timezone.localdate() - timedelta(days=30))
        meat = self.make('pork-liempo', fresh_since=timezone.now())
        ids = set(publicly_listed(Product.objects.all()).values_list('id', flat=True))
        self.assertEqual(ids, {legacy.id, ok.id})
        self.assertNotIn(old.id, ids)
        self.assertNotIn(meat.id, ids)

    def test_expiry_is_read_time(self):
        fish = self.make('bangus', fresh_since=timezone.now() - timedelta(hours=1))
        self.assertTrue(is_publicly_listed(fish))
        later = timezone.now() + timedelta(hours=24)
        with mock.patch('django.utils.timezone.now', return_value=later):
            self.assertFalse(is_publicly_listed(fish))
