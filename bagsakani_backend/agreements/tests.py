"""
Seller Agreement: reading, accepting, version changes, and the backend
blocking selling until the current version is accepted.

All accounts and orders here are test fixtures in the throwaway test database.
"""
import datetime
from decimal import Decimal

from django.core.exceptions import ValidationError
from django.test import override_settings
from rest_framework import status
from rest_framework.test import APITestCase

from accounts.models import User
from orders.models import Order, OrderItem
from products.models import Category, Product
from sellers.models import SellerProfile

from . import services
from .models import SellerAgreement, SellerAgreementAcceptance


@override_settings(SELLER_AGREEMENT_ENFORCED=True)
class SellerAgreementTests(APITestCase):

    def setUp(self):
        self.seller_user = User.objects.create_user(email='agree-seller@test.local', name='Agree Seller',
                                                    password='TestPass123!')
        self.seller = SellerProfile.objects.create(user=self.seller_user, shop_name='Agree Farm',
                                                   status=SellerProfile.Status.APPROVED)
        self.buyer = User.objects.create_user(email='agree-buyer@test.local', name='Agree Buyer',
                                              password='TestPass123!')
        self.admin = User.objects.create_user(email='agree-admin@test.local', name='Agree Admin',
                                              password='TestPass123!', is_staff=True)
        self.category = Category.objects.create(name='Agreement Veg')
        self.product = Product.objects.create(seller=self.seller, name='Test Kangkong', price=Decimal('20.00'),
                                              quantity=Decimal('10'), unit='bundle', category=self.category)
        self.v1 = SellerAgreement.objects.get(version='1.0')  # seeded by migration
        # These tests are about the mechanics, starting from v1 alone. The real
        # v2 (seeded too) has its own tests in SellerAgreementV2Tests.
        SellerAgreement.objects.filter(version='2.0').delete()

    def accept(self, version='1.0', agreed=True, user=None):
        self.client.force_authenticate(user or self.seller_user)
        return self.client.post('/api/seller-agreement/accept/', {'version': version, 'agreed': agreed},
                                format='json')

    def create_product(self):
        self.client.force_authenticate(self.seller_user)
        return self.client.post('/api/products/', {
            'name': 'Test Pechay', 'price': '35.00', 'quantity': '5', 'unit': 'kg',
            'category_id': self.category.id,
        }, format='json')

    def publish(self, version, requires_reacceptance=True, effective=None):
        return SellerAgreement.objects.create(
            version=version, content=f'## 1. Changed\nVersion {version} text.',
            effective_date=effective or services.manila_today(),
            requires_reacceptance=requires_reacceptance, is_published=True,
        )

    # ── Reading ───────────────────────────────────────────────────────────

    def test_current_agreement_has_all_ten_sections_version_and_date(self):
        self.client.force_authenticate(self.seller_user)
        res = self.client.get('/api/seller-agreement/current/')
        self.assertEqual(res.status_code, 200)
        agreement = res.data['agreement']
        self.assertEqual(agreement['version'], '1.0')
        self.assertEqual(str(agreement['effective_date']), '2026-11-28')
        headings = [s['heading'] for s in agreement['sections'] if s['heading']]
        self.assertEqual(len(headings), 10)
        self.assertTrue(headings[4].startswith('5. Weekly Statement of Account'))
        self.assertIn('[FOR ADMIN TO SET]', agreement['content'])
        self.assertTrue(res.data['status']['acceptance_required'])
        self.assertFalse(res.data['status']['has_accepted_current'])

    def test_requires_login(self):
        self.assertEqual(self.client.get('/api/seller-agreement/current/').status_code, 401)

    # ── Accepting ─────────────────────────────────────────────────────────

    def test_accept_records_snapshot_and_manila_time(self):
        res = self.accept()
        self.assertEqual(res.status_code, status.HTTP_201_CREATED)
        row = SellerAgreementAcceptance.objects.get(seller=self.seller)
        self.assertEqual(row.agreement_version, '1.0')
        self.assertEqual(row.agreement_text, self.v1.content)
        self.assertEqual(row.agreement_text_sha256, self.v1.content_sha256)
        self.assertEqual(row.status, SellerAgreementAcceptance.Status.ACCEPTED)
        self.assertTrue(row.accepted_at_manila.endswith('+08:00'))
        self.assertTrue(res.data['status']['has_accepted_current'])

    def test_accepting_twice_is_idempotent(self):
        self.accept()
        res = self.accept()
        self.assertEqual(res.status_code, 200)
        self.assertEqual(SellerAgreementAcceptance.objects.filter(seller=self.seller).count(), 1)

    def test_unticked_checkbox_is_refused(self):
        res = self.accept(agreed=False)
        self.assertEqual(res.status_code, 400)
        self.assertFalse(SellerAgreementAcceptance.objects.exists())

    def test_outdated_version_is_refused(self):
        self.publish('2.0')
        res = self.accept(version='1.0')
        self.assertEqual(res.status_code, 409)
        self.assertEqual(res.data['current_version'], '2.0')

    def test_buyer_without_seller_profile_cannot_accept(self):
        self.assertEqual(self.accept(user=self.buyer).status_code, 403)

    def test_acceptance_records_are_immutable(self):
        self.accept()
        row = SellerAgreementAcceptance.objects.get()
        row.agreement_version = '9.9'
        with self.assertRaises(ValidationError):
            row.save()
        with self.assertRaises(ValidationError):
            row.delete()

    def test_published_agreement_text_cannot_change(self):
        self.v1.content = 'Something else'
        with self.assertRaises(ValidationError):
            self.v1.save()

    # ── Backend enforcement ───────────────────────────────────────────────

    def test_product_creation_blocked_until_accepted(self):
        res = self.create_product()
        self.assertEqual(res.status_code, 403)
        self.assertEqual(res.data['error_code'], services.SELLER_AGREEMENT_REQUIRED)
        self.assertEqual(res.data['required_version'], '1.0')
        self.assertFalse(Product.objects.filter(name='Test Pechay').exists())

        self.accept()
        self.assertEqual(self.create_product().status_code, 201)

    def test_product_edit_blocked_but_delete_allowed(self):
        self.client.force_authenticate(self.seller_user)
        res = self.client.patch(f'/api/products/{self.product.id}/', {'price': '25.00'}, format='json')
        self.assertEqual(res.status_code, 403)
        self.assertEqual(res.data['error_code'], services.SELLER_AGREEMENT_REQUIRED)
        res = self.client.delete(f'/api/products/{self.product.id}/')
        self.assertIn(res.status_code, (200, 204))

    def test_order_fulfilment_blocked_until_accepted(self):
        order = Order.objects.create(user=self.buyer, status=Order.Status.TO_SHIP, subtotal=Decimal('20'),
                                     shipping_fee=Decimal('0'), total_amount=Decimal('20'))
        OrderItem.objects.create(order=order, product=self.product, seller=self.seller, product_name='Kangkong',
                                 quantity=Decimal('1'), price=Decimal('20.00'), unit='bundle')
        self.client.force_authenticate(self.seller_user)
        url = f'/api/orders/seller/{order.id}/status/'
        res = self.client.patch(url, {'status': 'TO_RECEIVE'}, format='json')
        self.assertEqual(res.status_code, 403)
        order.refresh_from_db()
        self.assertEqual(order.status, Order.Status.TO_SHIP)
        self.accept()
        self.client.force_authenticate(self.seller_user)
        self.assertEqual(self.client.patch(url, {'status': 'TO_RECEIVE'}, format='json').status_code, 200)

    def test_bagsak_presyo_blocked_until_accepted(self):
        self.client.force_authenticate(self.seller_user)
        res = self.client.post(f'/api/products/{self.product.id}/activate-bagsak-presyo/',
                               {'bagsak_price': '10.00'}, format='json')
        self.assertEqual(res.status_code, 403)
        self.assertEqual(res.data['error_code'], services.SELLER_AGREEMENT_REQUIRED)

    def test_admin_is_never_blocked(self):
        services.require_seller_agreement(self.admin)  # does not raise

    @override_settings(SELLER_AGREEMENT_ENFORCED=False)
    def test_enforcement_switch(self):
        self.assertEqual(self.create_product().status_code, 201)

    # ── Version changes ───────────────────────────────────────────────────

    def test_material_update_requires_reacceptance_and_keeps_history(self):
        self.accept()
        self.assertEqual(self.create_product().status_code, 201)

        self.publish('2.0', requires_reacceptance=True)
        res = self.create_product()
        self.assertEqual(res.status_code, 403)
        self.assertEqual(res.data['required_version'], '2.0')

        self.assertEqual(self.accept(version='2.0').status_code, 201)
        versions = list(SellerAgreementAcceptance.objects.filter(seller=self.seller)
                        .order_by('accepted_at').values_list('agreement_version', flat=True))
        self.assertEqual(versions, ['1.0', '2.0'])  # the old record is kept
        self.assertEqual(self.create_product().status_code, 201)

        self.client.force_authenticate(self.seller_user)
        history = self.client.get('/api/seller-agreement/history/').data
        self.assertEqual([h['agreement_version'] for h in history], ['2.0', '1.0'])

    def test_minor_update_does_not_block(self):
        self.accept()
        self.publish('1.1', requires_reacceptance=False)
        self.assertEqual(self.create_product().status_code, 201)
        self.client.force_authenticate(self.seller_user)
        status_data = self.client.get('/api/seller-agreement/status/').data
        self.assertEqual(status_data['current_version'], '1.1')
        self.assertEqual(status_data['required_version'], '1.0')
        self.assertFalse(status_data['acceptance_required'])

    def test_future_version_is_not_current_yet(self):
        self.accept()
        self.publish('3.0', effective=services.manila_today() + datetime.timedelta(days=7))
        self.assertEqual(services.current_agreement().version, '1.0')
        self.assertEqual(self.create_product().status_code, 201)

    def test_draft_version_is_ignored(self):
        self.accept()
        SellerAgreement.objects.create(version='4.0', content='Draft', effective_date=services.manila_today(),
                                       is_published=False)
        self.assertEqual(services.current_agreement().version, '1.0')
        self.assertEqual(self.create_product().status_code, 201)


@override_settings(SELLER_AGREEMENT_ENFORCED=True)
class SellerAgreementV2Tests(APITestCase):
    """The real v2.0 text: fees per sale, suki, delivery, keep deals in the app."""

    def setUp(self):
        self.seller_user = User.objects.create_user(email='v2-seller@test.local', name='V2 Seller',
                                                    password='TestPass123!')
        self.seller = SellerProfile.objects.create(user=self.seller_user, shop_name='V2 Farm',
                                                   status=SellerProfile.Status.APPROVED)
        self.v1 = SellerAgreement.objects.get(version='1.0')
        self.v2 = SellerAgreement.objects.get(version='2.0')  # seeded by migration 0003

    def test_v2_is_published_material_and_states_the_fees(self):
        from . import agreement_v2

        self.assertTrue(self.v2.is_published and self.v2.requires_reacceptance)
        self.assertEqual(str(self.v2.effective_date), agreement_v2.EFFECTIVE_DATE)
        text = self.v2.content
        self.assertIn('fee of 5% of the product price on each sale', text)
        self.assertIn('3 or more orders with you', text)
        self.assertIn('the fee on their next orders is 3% instead of 5%', text)
        self.assertIn('BagsakAni charges no fee on the delivery fare for these deliveries', text)
        # Own vehicle never means a free sale.
        self.assertIn('The fee on the sale in section 4 still applies to the goods', text)
        self.assertIn('however the goods reach the buyer: pickup, a BagsakAni Delivery rider, or your own vehicle', text)
        self.assertIn('the sale fee still applies', self.v2.summary_of_changes)
        self.assertIn('pays BagsakAni Delivery 10% of the fare', text)
        self.assertIn('phone numbers and email addresses typed in chat are hidden', text)
        self.assertIn('Deals made outside the app are not protected', text)
        self.assertNotIn('0%', text.replace('10%', ''))
        self.assertIn('5%', self.v2.summary_of_changes)
        # v1 is untouched: what sellers accepted stays on record.
        self.assertIn('no commission on product sales (0%)', self.v1.content)

    def test_text_takes_the_numbers_from_market_settings(self):
        from market.models import MarketSettings

        from . import agreement_v2

        cfg = MarketSettings.get()
        cfg.seller_commission_percent = Decimal('4.50')
        cfg.suki_commission_percent = Decimal('2.00')
        cfg.suki_min_completed_orders = 5
        cfg.complaint_window_hours = 48
        text = agreement_v2.content(agreement_v2.numbers_from(cfg))
        self.assertIn('fee of 4.5% of the product price', text)
        self.assertIn('5 or more orders with you', text)
        self.assertIn('2% instead of 4.5%', text)
        self.assertIn('48 hours', text)
        cfg.suki_min_completed_orders = 0
        self.assertIn('no lower suki fee', agreement_v2.content(agreement_v2.numbers_from(cfg)))

    def test_seller_who_accepted_v1_must_accept_v2_once_it_takes_effect(self):
        from unittest import mock

        services.accept(self.seller, self.seller_user, self.v1)
        before = self.v2.effective_date - datetime.timedelta(days=1)
        with mock.patch('agreements.services.manila_today', return_value=before):
            self.assertFalse(services.status_for(self.seller)['acceptance_required'])
        with mock.patch('agreements.services.manila_today', return_value=self.v2.effective_date):
            status_data = services.status_for(self.seller)
            self.assertEqual((status_data['required_version'], status_data['acceptance_required']), ('2.0', True))
            with self.assertRaises(services.SellerAgreementRequired):
                services.require_seller_agreement(self.seller_user)
            services.accept(self.seller, self.seller_user, self.v2)
            services.require_seller_agreement(self.seller_user)  # no longer blocked


class AgreementFollowsSettingsTests(APITestCase):
    """Fees in Market settings are written into the agreement; a change makes a draft to publish."""

    def setUp(self):
        from market.testing import use_rates_of_2026_11

        use_rates_of_2026_11()
        from market.models import MarketSettings

        self.cfg = MarketSettings.get()
        self.v2 = SellerAgreement.objects.get(version='2.0')

    def test_own_vehicle_fee_text_follows_the_setting(self):
        from . import agreement_v2

        self.cfg.own_vehicle_delivery_commission_percent = Decimal('2.50')
        n = agreement_v2.numbers_from(self.cfg)
        text, summary = agreement_v2.content(n), agreement_v2.summary(n)
        self.assertIn('BagsakAni charges 2.5% of the delivery fare for these deliveries, shown in pesos', text)
        self.assertIn('The fee on the sale in section 4 also applies', text)
        self.assertNotIn('no fee on the delivery fare', text)
        self.assertIn('a 2.5% fee on the delivery fare when you deliver with your own vehicle', summary)

    def test_unchanged_settings_make_no_draft(self):
        from .drafts import sync_from_settings

        self.assertIsNone(sync_from_settings(self.cfg))
        self.assertFalse(SellerAgreement.objects.filter(is_published=False).exists())

    def test_changed_fee_makes_one_draft_and_leaves_the_published_text_alone(self):
        from .drafts import sync_from_settings

        before = self.v2.content
        self.cfg.own_vehicle_delivery_commission_percent = Decimal('2.00')
        self.cfg.save()
        draft = sync_from_settings(self.cfg)
        self.assertEqual((draft.version, draft.is_published, draft.requires_reacceptance), ('2.1', False, True))
        self.assertIn('This version replaces version 2.0', draft.content)
        self.assertIn('charges 2% of the delivery fare', draft.content)
        self.v2.refresh_from_db()
        self.assertEqual(self.v2.content, before)
        # A second change refreshes the same draft instead of piling up versions.
        self.cfg.seller_commission_percent = Decimal('4.00')
        again = sync_from_settings(self.cfg)
        self.assertEqual(again.pk, draft.pk)
        self.assertIn('fee of 4% of the product price', again.content)
        # Published 2.1 with the same numbers: nothing more to do.
        again.is_published = True
        again.save()
        self.assertIsNone(sync_from_settings(self.cfg))

    def test_admin_save_offers_the_draft(self):
        staff = User.objects.create_superuser(email='boss@agree.test', password='x', name='Boss')
        self.client.force_login(staff)
        data = {f.name: getattr(self.cfg, f.name) for f in self.cfg._meta.fields if f.name != 'id'}
        data['own_vehicle_delivery_commission_percent'] = '1.00'
        r = self.client.post(f'/admin/market/marketsettings/{self.cfg.pk}/change/', data, follow=True)
        self.assertEqual(r.status_code, 200)
        self.assertContains(r, 'Draft version 2.1 has the new numbers')
