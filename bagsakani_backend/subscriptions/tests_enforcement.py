"""
Server-side enforcement of the BagSakAni plan matrix.

Every test drives the real HTTP API (or the real service a background job
uses), the way a client — or an attacker calling the API directly — would.
Paid plans are always granted through the real admin approval path.

    Feature                 Free        Trial   Pro          Premium
    Active products         10          50      50           100
    AI freshness scans      5 / month   30      30 / month   150 / 3-month term
    Locations               -           -       -            10
    Promote / Feature       -       yes         yes
    Advanced analytics      -       yes         yes
    Scheduled sale          -       yes         yes
    Store customization     -       yes         yes
    Sales report download   -       -           yes
"""

import shutil
import tempfile
from datetime import timedelta
from decimal import Decimal
from unittest import mock

from django.contrib.auth import get_user_model
from django.core.files.uploadedfile import SimpleUploadedFile
from django.core.management import call_command
from django.test import override_settings
from django.utils import timezone
from rest_framework import status
from rest_framework.test import APIClient, APITestCase

from accounts.models import BuyerLocation
from addresses.models import Address
from notifications.models import Notification
from orders.models import Order
from products.models import Category, Product, ProductImage, ProductPromotion, ScheduledSale
from products.tests_freshness import FakeGeminiClient, gemini_json, image_bytes
from sellers.models import SellerLocation, SellerProfile
from subscriptions.models import AIScanUsage, SellerSubscription, SubscriptionRequest, TrialRedemption
from subscriptions.services import approve_subscription_request, submit_subscription_request
from subscriptions.tests_gcash_payments import gcash_payment

User = get_user_model()

LAT, LON = Decimal('10.894000'), Decimal('122.703400')
PASSWORD = 'StrongPassword123!'


@override_settings(
    MEDIA_ROOT=tempfile.mkdtemp(prefix='bagsakani-test-enforcement-'),
    GEMINI_API_KEY='test-key',
    GEMINI_FRESHNESS_MODEL='test-model',
)
@override_settings(SELLER_PLANS_ENABLED=True)  # tests the dormant Free/Pro/Premium seller plans
class EnforcementTestCase(APITestCase):

    @classmethod
    def tearDownClass(cls):
        from django.conf import settings
        shutil.rmtree(settings.MEDIA_ROOT, ignore_errors=True)
        super().tearDownClass()

    def setUp(self):
        self.admin = User.objects.create_superuser(email='admin@enf.test', password=PASSWORD, name='Admin')
        self.category = Category.objects.create(name='Vegetables')
        self.buyer = User.objects.create_user(email='buyer@enf.test', password=PASSWORD, name='Buyer')

    # ── accounts & plans ────────────────────────────────────────────────

    def make_seller(self, email, plan=None, shop=None):
        user = User.objects.create_user(email=email, password=PASSWORD, name='Seller', role=User.Role.SELLER)
        profile = SellerProfile.objects.create(
            user=user, shop_name=shop or f'Farm {email}', status=SellerProfile.Status.PENDING,
            latitude=LAT, longitude=LON,
        )
        profile.approve()  # starts the 14-day trial, as the admin action does
        if plan:
            self.grant(user, plan)
        return self.fresh(user)

    def grant(self, user, plan):
        req, _ = submit_subscription_request(user, plan, **gcash_payment(plan))
        approve_subscription_request(req, self.admin)

    def fresh(self, user):
        return User.objects.get(pk=user.pk)

    def api(self, user):
        client = APIClient()
        if user is not None:
            client.force_authenticate(user=self.fresh(user))
        return client

    def all_results(self, user, path, params=None):
        """
        Every row a paginated listing would serve, followed across pages.

        Plan enforcement is about the whole public set -- 70 listings on
        premium, 10 once it lapses -- so these assertions have to see past the
        first page. Reading `.data` directly would silently check one page and
        pass for the wrong reason.
        """
        client = self.api(user)
        rows = []
        response = client.get(path, params or {})
        while True:
            self.assertEqual(response.status_code, 200, response.data)
            body = response.data
            if not isinstance(body, dict) or 'results' not in body:
                return list(body)  # endpoint opted out of pagination
            rows.extend(body['results'])
            if not body['next']:
                return rows
            response = client.get(body['next'])

    def end_trial(self, user):
        from subscriptions.entitlements import get_subscription
        get_subscription(self.fresh(user))
        past_start, past_end = timezone.now() - timedelta(days=20), timezone.now() - timedelta(days=6)
        SellerSubscription.objects.filter(user=user).update(trial_started_at=past_start, trial_ends_at=past_end)
        TrialRedemption.objects.filter(user=user).update(started_at=past_start, ends_at=past_end)

    def expire_paid(self, user):
        SellerSubscription.objects.filter(user=user).update(end_date=timezone.now() - timedelta(minutes=1))

    # ── products ────────────────────────────────────────────────────────

    def bulk_products(self, user, count, start=0):
        profile = SellerProfile.objects.get(user=user)
        base = timezone.now() - timedelta(days=30)
        products = Product.objects.bulk_create([
            Product(
                seller=profile, category=self.category, name=f'Stock {i}', price=Decimal('50.00'),
                quantity=Decimal('20'), unit='kg', latitude=LAT, longitude=LON,
            )
            for i in range(start, start + count)
        ])
        # Deterministic, distinct ages (oldest first = lowest index).
        for offset, product in enumerate(products):
            Product.objects.filter(pk=product.pk).update(created_at=base + timedelta(minutes=start + offset))
        return products

    def create_product(self, user, **extra):
        payload = {
            'name': 'New Listing', 'price': '50.00', 'quantity': '20', 'unit': 'kg',
            'category_id': self.category.id, 'latitude': str(LAT), 'longitude': str(LON),
            **extra,
        }
        return self.api(user).post('/api/products/', payload, format='json')

    def product_with_photo(self, user, name='Tomatoes'):
        profile = SellerProfile.objects.get(user=user)
        product = Product.objects.create(
            seller=profile, category=self.category, name=name, price='55.00', quantity='10', unit='kg',
        )
        upload = SimpleUploadedFile('p.jpg', image_bytes(), content_type='image/jpeg')
        primary = ProductImage.objects.create(product=product, image=upload, is_primary=True, display_order=0)
        product.sync_primary_image(primary)
        return product

    def scan(self, user, text=None, error=None):
        client = FakeGeminiClient(text=text or gemini_json(), error=error)
        api = self.api(user)
        upload = SimpleUploadedFile('c.jpg', image_bytes(), content_type='image/jpeg')
        with mock.patch('ai_services.freshness_service._build_client', return_value=client):
            response = api.post('/api/products/freshness-scan/', {'image': upload}, format='multipart')
        return response, client

    def assert_denied(self, response, code):
        self.assertEqual(response.status_code, status.HTTP_403_FORBIDDEN, getattr(response, 'data', response))
        self.assertEqual(response.data['error_code'], code, response.data)
        self.assertIn('detail', response.data)


# ─────────────────────────────────────────────────────────────────────────
# Subscription states
# ─────────────────────────────────────────────────────────────────────────

@override_settings(SELLER_PLANS_ENABLED=True)  # tests the dormant Free/Pro/Premium seller plans
class SubscriptionStateTests(EnforcementTestCase):

    def state(self, user):
        response = self.api(user).get('/api/subscriptions/current/')
        self.assertEqual(response.status_code, 200)
        return response.data

    def test_new_buyer_is_free_and_eligible_for_a_trial(self):
        data = self.state(self.buyer)
        self.assertEqual((data['status'], data['effective_plan']), ('FREE', 'free'))
        self.assertTrue(data['trial']['eligible'])
        self.assertFalse(data['is_active'])

    def test_approved_seller_starts_a_14_day_trial(self):
        seller = self.make_seller('trial@enf.test')
        data = self.state(seller)
        self.assertEqual((data['status'], data['plan'], data['effective_plan']), ('TRIAL', 'trial', 'trial'))
        self.assertFalse(data['is_active'])  # a trial is never a paid plan
        sub = SellerSubscription.objects.get(user=seller)
        self.assertAlmostEqual(sub.trial_ends_at - sub.trial_started_at, timedelta(days=14), delta=timedelta(seconds=1))
        self.assertEqual(data['limits']['max_products'], 50)
        self.assertEqual(data['limits']['ai_scans'], 30)
        self.assertFalse(data['features']['promote'])  # paid-only extras stay paid
        self.assertTrue(data['features']['ai_freshness'])

    def test_expired_trial_falls_back_to_free(self):
        seller = self.make_seller('trialend@enf.test')
        self.end_trial(seller)
        data = self.state(seller)
        self.assertEqual((data['status'], data['effective_plan']), ('EXPIRED', 'free'))
        self.assertEqual(data['limits']['max_products'], 10)
        self.assertEqual(data['limits']['ai_scans'], 5)

    def test_all_paid_states(self):
        cases = []
        pending_pro = self.make_seller('pp@enf.test')
        submit_subscription_request(pending_pro, 'pro', **gcash_payment('pro'))
        cases.append((pending_pro, 'PENDING', 'pro', 'trial'))

        active_pro = self.make_seller('ap@enf.test', plan='pro')
        cases.append((active_pro, 'ACTIVE', 'pro', 'pro'))

        expired_pro = self.make_seller('ep@enf.test', plan='pro')
        self.expire_paid(expired_pro)
        self.end_trial(expired_pro)
        cases.append((expired_pro, 'EXPIRED', 'pro', 'free'))

        pending_premium = self.make_seller('ppr@enf.test')
        submit_subscription_request(pending_premium, 'premium', **gcash_payment('premium'))
        cases.append((pending_premium, 'PENDING', 'premium', 'trial'))

        active_premium = self.make_seller('apr@enf.test', plan='premium')
        cases.append((active_premium, 'ACTIVE', 'premium', 'premium'))

        expired_premium = self.make_seller('epr@enf.test', plan='premium')
        self.expire_paid(expired_premium)
        cases.append((expired_premium, 'EXPIRED', 'premium', 'trial'))

        for user, status_, plan, effective in cases:
            with self.subTest(user=user.email):
                data = self.state(user)
                self.assertEqual((data['status'], data['plan'], data['effective_plan']), (status_, plan, effective))
                self.assertEqual(data['is_active'], status_ == 'ACTIVE')

    def test_premium_is_a_90_day_term_and_pro_30(self):
        pro = self.make_seller('term-pro@enf.test', plan='pro')
        premium = self.make_seller('term-premium@enf.test', plan='premium')
        for user, days in ((pro, 30), (premium, 90)):
            sub = SellerSubscription.objects.get(user=user)
            self.assertAlmostEqual(sub.end_date - sub.start_date, timedelta(days=days), delta=timedelta(seconds=5))
            self.assertEqual(SubscriptionRequest.objects.get(user=user).duration_days, days)

    def test_usage_is_reported_from_the_server(self):
        seller = self.make_seller('usage@enf.test', plan='premium')
        self.bulk_products(seller, 42)
        AIScanUsage.objects.bulk_create([
            AIScanUsage(user=seller, plan_id='premium', kind='PHOTO_SCAN', status='COMPLETED') for _ in range(72)
        ])
        data = self.state(seller)
        self.assertEqual(data['usage']['products'], 42)
        self.assertEqual((data['usage']['ai_scans_used'], data['limits']['ai_scans']), (72, 150))
        self.assertEqual(data['usage']['locations'], 0)
        self.assertEqual(data['limits']['max_locations'], 10)


# ─────────────────────────────────────────────────────────────────────────
# Trial abuse
# ─────────────────────────────────────────────────────────────────────────

@override_settings(SELLER_PLANS_ENABLED=True)  # tests the dormant Free/Pro/Premium seller plans
class TrialCannotBeRepeatedTests(EnforcementTestCase):

    def test_reapplying_as_a_seller_does_not_restart_the_trial(self):
        seller = self.make_seller('again@enf.test')
        first = SellerSubscription.objects.get(user=seller).trial_ends_at
        self.end_trial(seller)
        SellerProfile.objects.filter(user=seller).delete()
        SellerSubscription.objects.filter(user=seller).delete()

        profile = SellerProfile.objects.create(user=seller, shop_name='Again', status=SellerProfile.Status.PENDING)
        profile.approve()
        data = self.api(seller).get('/api/subscriptions/current/').data
        self.assertEqual(data['effective_plan'], 'free')
        self.assertFalse(data['trial']['is_active'])
        self.assertNotEqual(SellerSubscription.objects.get(user=seller).trial_ends_at, first)
        self.assertEqual(TrialRedemption.objects.filter(email='again@enf.test').count(), 1)

    def test_re_registering_the_same_email_does_not_restart_the_trial(self):
        seller = self.make_seller('reregister@enf.test')
        self.end_trial(seller)
        seller.delete()
        again = self.make_seller('reregister@enf.test')
        data = self.api(again).get('/api/subscriptions/current/').data
        self.assertEqual(data['effective_plan'], 'free')
        self.assertFalse(data['trial']['eligible'])

    def test_client_cannot_write_trial_or_plan_fields(self):
        seller = self.make_seller('writer@enf.test')
        self.end_trial(seller)
        api = self.api(seller)
        body = {'trial_ends_at': '2099-01-01T00:00:00Z', 'plan_id': 'premium', 'status': 'ACTIVE'}
        self.assertEqual(api.patch('/api/subscriptions/current/', body, format='json').status_code, 403)
        api.patch('/api/users/me/', {'subscription': body, 'is_pro': True}, format='json')
        self.assertEqual(api.get('/api/subscriptions/current/').data['effective_plan'], 'free')


# ─────────────────────────────────────────────────────────────────────────
# Product limits
# ─────────────────────────────────────────────────────────────────────────

@override_settings(SELLER_PLANS_ENABLED=True)  # tests the dormant Free/Pro/Premium seller plans
class ProductLimitTests(EnforcementTestCase):

    def assert_limit(self, user, limit):
        self.bulk_products(user, limit - 1)
        response = self.create_product(user, name=f'Listing {limit}')
        self.assertEqual(response.status_code, status.HTTP_201_CREATED, response.data)
        response = self.create_product(user, name=f'Listing {limit + 1}')
        self.assert_denied(response, 'PRODUCT_LIMIT_REACHED')
        self.assertEqual(response.data['limit'], limit)
        self.assertEqual(Product.objects.filter(seller__user=user, is_available=True).count(), limit)

    def test_trial_50_of_50_then_51_refused(self):
        self.assert_limit(self.make_seller('t50@enf.test'), 50)

    def test_free_10_of_10_then_11_refused(self):
        seller = self.make_seller('f10@enf.test')
        self.end_trial(seller)
        self.assert_limit(seller, 10)

    def test_pro_50_of_50_then_51_refused(self):
        self.assert_limit(self.make_seller('p50@enf.test', plan='pro'), 50)

    def test_premium_100_of_100_then_101_refused(self):
        self.assert_limit(self.make_seller('p100@enf.test', plan='premium'), 100)

    def test_the_mine_endpoint_enforces_the_same_limit(self):
        seller = self.make_seller('mine@enf.test')
        self.bulk_products(seller, 50)
        response = self.api(seller).post('/api/products/mine/', {
            'name': 'Fifty-first', 'price': '10.00', 'quantity': '1', 'unit': 'kg', 'category_id': self.category.id,
        }, format='json')
        self.assert_denied(response, 'PRODUCT_LIMIT_REACHED')

    def test_archived_products_do_not_count_but_relisting_does(self):
        seller = self.make_seller('archive@enf.test')
        self.end_trial(seller)
        products = self.bulk_products(seller, 10)
        api = self.api(seller)
        self.assertEqual(api.patch(f'/api/products/{products[0].id}/', {'is_available': False}, format='json').status_code, 200)
        self.assertEqual(self.create_product(seller).status_code, status.HTTP_201_CREATED)
        # Re-listing the archived one would be an 11th active listing.
        self.assert_denied(api.patch(f'/api/products/{products[0].id}/', {'is_available': True}, format='json'),
                           'PRODUCT_LIMIT_REACHED')

    def test_pending_pro_keeps_trial_limits(self):
        seller = self.make_seller('pendinglimit@enf.test')
        submit_subscription_request(seller, 'pro', **gcash_payment('pro'))
        self.bulk_products(seller, 50)
        self.assert_denied(self.create_product(seller), 'PRODUCT_LIMIT_REACHED')

    def test_expired_pro_falls_back_to_the_free_limit(self):
        seller = self.make_seller('expiredlimit@enf.test', plan='pro')
        self.bulk_products(seller, 20)
        self.assertEqual(self.create_product(seller).status_code, 201)
        self.expire_paid(seller)
        self.end_trial(seller)
        self.assert_denied(self.create_product(seller), 'PRODUCT_LIMIT_REACHED')


@override_settings(SELLER_PLANS_ENABLED=True)  # tests the dormant Free/Pro/Premium seller plans
class DowngradeSafetyTests(EnforcementTestCase):

    def public_ids(self, seller):
        profile = SellerProfile.objects.get(user=seller)
        return [p['id'] for p in self.all_results(self.buyer, '/api/products/', {'seller': profile.id})]

    def test_downgrade_hides_over_limit_listings_without_deleting_and_upgrade_restores(self):
        seller = self.make_seller('down@enf.test', plan='premium')
        products = self.bulk_products(seller, 70)
        self.assertEqual(len(self.public_ids(seller)), 70)

        self.expire_paid(seller)
        self.end_trial(seller)

        visible = self.public_ids(seller)
        oldest_ten = {p.id for p in products[:10]}
        self.assertEqual(set(visible), oldest_ten)  # deterministic: oldest first
        self.assertEqual(Product.objects.filter(seller__user=seller).count(), 70)  # nothing deleted

        hidden = products[40]
        self.assertEqual(self.api(self.buyer).get(f'/api/products/{hidden.id}/').status_code, 404)
        owner_view = self.api(seller).get(f'/api/products/{hidden.id}/')
        self.assertEqual(owner_view.status_code, 200)
        self.assertTrue(owner_view.data['is_over_plan_limit'])
        mine = {p['id']: p['is_over_plan_limit'] for p in self.all_results(seller, '/api/products/mine/')}
        self.assertEqual(sum(mine.values()), 60)

        # Hidden listings cannot be bought, and no new listing is allowed.
        cart = self.api(self.buyer).post('/api/cart/items/', {'product_id': hidden.id, 'quantity': 1}, format='json')
        self.assertEqual(cart.status_code, 400)
        order = self.api(self.buyer).post('/api/orders/', {
            'items': [{'product_id': hidden.id, 'quantity': '1'}], 'transaction_method': 'MEET_UP',
        }, format='json')
        self.assertEqual(order.status_code, 400)
        self.assert_denied(self.create_product(seller), 'PRODUCT_LIMIT_REACHED')

        # Search and store map never surface hidden listings either.
        search = self.all_results(self.buyer, '/api/products/', {'search': 'Stock 40'})
        self.assertNotIn(hidden.id, [p['id'] for p in search])

        self.grant(seller, 'premium')
        self.assertEqual(len(self.public_ids(seller)), 70)

    def test_archiving_lets_the_seller_choose_which_listings_stay_public(self):
        seller = self.make_seller('choose@enf.test')
        self.end_trial(seller)
        products = self.bulk_products(seller, 12)
        self.assertNotIn(products[11].id, self.public_ids(seller))
        Product.objects.filter(pk=products[0].pk).update(is_available=False)
        Product.objects.filter(pk=products[1].pk).update(is_available=False)
        self.assertIn(products[11].id, self.public_ids(seller))

    def test_downgrade_preserves_locations_and_ai_results(self):
        seller = self.make_seller('keep@enf.test', plan='premium')
        profile = SellerProfile.objects.get(user=seller)
        SellerLocation.objects.bulk_create([
            SellerLocation(seller=profile, name=f'Farm {i}', latitude=LAT, longitude=LON) for i in range(10)
        ])
        AIScanUsage.objects.create(user=seller, plan_id='premium', kind='PHOTO_SCAN', status='COMPLETED')
        self.expire_paid(seller)
        self.end_trial(seller)

        self.assertEqual(SellerLocation.objects.filter(seller=profile).count(), 10)
        self.assertEqual(AIScanUsage.objects.filter(user=seller).count(), 1)
        self.assertEqual(self.api(self.buyer).get(f'/api/sellers/{profile.id}/locations/').data['results'], [])
        own = self.api(seller).get('/api/sellers/me/locations/').data
        self.assertEqual(len(own['results']), 10)
        self.assertFalse(own['can_manage'])


# ─────────────────────────────────────────────────────────────────────────
# AI freshness allowance
# ─────────────────────────────────────────────────────────────────────────

@override_settings(SELLER_PLANS_ENABLED=True)  # tests the dormant Free/Pro/Premium seller plans
class AIScanLimitTests(EnforcementTestCase):
    """
    Free 5 / calendar month, Trial 30, Pro 30 / monthly cycle, Premium 150 per
    90-day term. Only completed analyses count; the backend is authoritative.
    """

    def used(self, user, n, plan_id, status_='COMPLETED'):
        AIScanUsage.objects.bulk_create([
            AIScanUsage(user=user, plan_id=plan_id, kind='PHOTO_SCAN', status=status_) for _ in range(n)
        ])

    def free_seller(self, email):
        seller = self.make_seller(email)
        self.end_trial(seller)
        return seller

    def assert_exhausted(self, user):
        response, client = self.scan(user)
        self.assert_denied(response, 'AI_SCAN_LIMIT_REACHED')
        self.assertEqual(client.calls, [])  # refused before Gemini
        return response

    # ── allowances ───────────────────────────────────────────────────────

    def test_free_gets_five_scans_per_month(self):
        seller = self.free_seller('ai5@enf.test')
        for remaining in (4, 3, 2, 1, 0):
            response, _ = self.scan(seller)
            self.assertEqual(response.status_code, 200, response.data)
            allowance = response.data['scan_allowance']
            self.assertEqual((allowance['plan'], allowance['limit'], allowance['remaining']), ('free', 5, remaining))
            self.assertEqual(allowance['period'], 'month')
        self.assert_exhausted(seller)

    def test_free_allowance_resets_with_the_calendar_month(self):
        seller = self.free_seller('aimonth@enf.test')
        self.used(seller, 5, 'free')
        self.assert_exhausted(seller)
        local = timezone.localtime(timezone.now())
        next_month = (local.replace(day=28) + timedelta(days=5)).replace(day=2)
        with mock.patch('django.utils.timezone.now', return_value=next_month):
            response, _ = self.scan(seller)
        self.assertEqual(response.status_code, 200, response.data)
        self.assertEqual(response.data['scan_allowance']['period_end'][:7],
                         (next_month.replace(day=28) + timedelta(days=5)).strftime('%Y-%m'))

    def test_trial_gets_thirty_scans(self):
        seller = self.make_seller('ai30trial@enf.test')
        self.used(seller, 29, 'trial')
        response, _ = self.scan(seller)
        self.assertEqual(response.status_code, 200, response.data)
        self.assertEqual(response.data['scan_allowance']['limit'], 30)
        self.assertEqual(response.data['scan_allowance']['remaining'], 0)
        self.assert_exhausted(seller)

    def test_trial_scans_do_not_eat_into_the_free_allowance(self):
        seller = self.make_seller('aitrialfree@enf.test')
        self.used(seller, 30, 'trial')
        self.end_trial(seller)
        data = self.api(seller).get('/api/subscriptions/current/').data
        self.assertEqual((data['effective_plan'], data['usage']['ai_scans_remaining']), ('free', 5))

    def test_pro_gets_thirty_scans_per_month(self):
        seller = self.make_seller('ai30@enf.test', plan='pro')
        self.used(seller, 29, 'pro')
        response, _ = self.scan(seller)
        self.assertEqual(response.status_code, 200, response.data)
        self.assertEqual((response.data['scan_allowance']['used'], response.data['scan_allowance']['remaining']),
                         (30, 0))
        self.assert_exhausted(seller)

    def test_pro_allowance_renews_with_the_next_monthly_cycle(self):
        seller = self.make_seller('cycle@enf.test', plan='pro')
        self.used(seller, 30, 'pro')
        self.assert_exhausted(seller)
        sub = SellerSubscription.objects.get(user=seller)
        # Renewal approved: the term is extended; the next 30-day cycle starts.
        self.grant(seller, 'pro')
        later = sub.start_date + timedelta(days=31)
        with mock.patch('django.utils.timezone.now', return_value=later):
            response, _ = self.scan(seller)
        self.assertEqual(response.status_code, 200, response.data)

    def test_premium_150_per_term_then_151_refused(self):
        seller = self.make_seller('ai150@enf.test', plan='premium')
        self.used(seller, 149, 'premium')
        response, _ = self.scan(seller)
        self.assertEqual(response.status_code, 200, response.data)
        self.assertEqual(response.data['scan_allowance']['used'], 150)
        self.assertEqual(response.data['scan_allowance']['period'], 'term')
        self.assert_exhausted(seller)

    def test_premium_does_not_refill_every_month(self):
        seller = self.make_seller('aiterm@enf.test', plan='premium')
        self.used(seller, 150, 'premium')
        sub = SellerSubscription.objects.get(user=seller)
        for day in (31, 61, 89):
            with self.subTest(day=day), mock.patch('django.utils.timezone.now',
                                                   return_value=sub.start_date + timedelta(days=day)):
                self.assert_exhausted(seller)

    def test_premium_renewal_grants_a_new_150_for_the_next_term_only(self):
        seller = self.make_seller('airenew@enf.test', plan='premium')
        self.used(seller, 150, 'premium')
        sub = SellerSubscription.objects.get(user=seller)
        self.grant(seller, 'premium')  # early renewal: extends the term by 90 days
        self.assert_exhausted(seller)  # no double grant inside the current term
        with mock.patch('django.utils.timezone.now', return_value=sub.start_date + timedelta(days=91)):
            response, _ = self.scan(seller)
        self.assertEqual(response.status_code, 200, response.data)

    def test_premium_expiry_ends_the_premium_allowance(self):
        seller = self.make_seller('aiexp@enf.test', plan='premium')
        self.used(seller, 10, 'premium')
        self.expire_paid(seller)
        self.end_trial(seller)
        data = self.api(seller).get('/api/subscriptions/current/').data
        self.assertEqual((data['effective_plan'], data['limits']['ai_scans']), ('free', 5))
        self.assertEqual(data['usage']['ai_scans_remaining'], 5)

    def test_saved_product_check_draws_from_the_same_allowance(self):
        seller = self.free_seller('aicheck@enf.test')
        self.used(seller, 4, 'free')
        product = self.product_with_photo(seller)
        client = FakeGeminiClient(text=gemini_json())
        with mock.patch('ai_services.freshness_service._build_client', return_value=client):
            first = self.api(seller).post(f'/api/products/{product.id}/freshness-check/')
            second = self.api(seller).post(f'/api/products/{product.id}/freshness-check/')
        self.assertEqual(first.status_code, 200, first.data)
        self.assert_denied(second, 'AI_SCAN_LIMIT_REACHED')
        self.assertEqual(len(client.calls), 1)

    def test_pending_and_expired_accounts_use_the_free_allowance(self):
        pending = self.free_seller('aipending@enf.test')
        submit_subscription_request(pending, 'pro', **gcash_payment('pro'))
        expired = self.make_seller('aiexpired@enf.test', plan='pro')
        self.expire_paid(expired)
        self.end_trial(expired)
        for user in (pending, expired):
            with self.subTest(user=user.email):
                response, _ = self.scan(user)
                self.assertEqual(response.status_code, 200, response.data)
                self.assertEqual(response.data['scan_allowance']['limit'], 5)

    # ── not charged ──────────────────────────────────────────────────────

    def test_failed_ai_call_is_not_charged(self):
        import httpx
        seller = self.free_seller('aifail@enf.test')
        response, _ = self.scan(seller, error=httpx.ConnectError('down'))
        self.assertEqual(response.status_code, 503)
        self.assertEqual(response.data['scan_allowance']['remaining'], 5)
        self.assertEqual(AIScanUsage.objects.get(user=seller).status, 'FAILED')
        self.assertEqual(self.scan(seller)[0].status_code, 200)

    def test_unusable_photo_is_not_charged(self):
        seller = self.free_seller('aiinvalid@enf.test')
        text = gemini_json(status='INVALID_IMAGE', image_quality='POOR', freshness_score=0, confidence=0.2)
        response, _ = self.scan(seller, text=text)
        self.assertEqual(response.status_code, 200, response.data)
        self.assertFalse(response.data['charged'])
        self.assertEqual(response.data['scan_allowance']['remaining'], 5)
        self.assertEqual(AIScanUsage.objects.get(user=seller).status, 'REJECTED')

    def test_abandoned_reservation_stops_counting_and_is_swept(self):
        from subscriptions.entitlements import RESERVATION_TTL, sweep_stale_ai_reservations
        seller = self.free_seller('aistale@enf.test')
        self.used(seller, 4, 'free')
        self.used(seller, 1, 'free', status_='RESERVED')
        self.assert_exhausted(seller)  # in flight: still counted
        AIScanUsage.objects.filter(user=seller, status='RESERVED').update(
            created_at=timezone.now() - RESERVATION_TTL - timedelta(seconds=1))
        self.assertEqual(self.api(seller).get('/api/subscriptions/current/').data['usage']['ai_scans_remaining'], 1)
        self.assertEqual(sweep_stale_ai_reservations(), 1)
        self.assertEqual(AIScanUsage.objects.filter(user=seller, status='FAILED').count(), 1)

    # ── retries, races and abuse ─────────────────────────────────────────

    def scan_with_key(self, user, key):
        client = FakeGeminiClient(text=gemini_json())
        upload = SimpleUploadedFile('c.jpg', image_bytes(), content_type='image/jpeg')
        with mock.patch('ai_services.freshness_service._build_client', return_value=client):
            response = self.api(user).post('/api/products/freshness-scan/', {'image': upload},
                                           format='multipart', HTTP_IDEMPOTENCY_KEY=key)
        return response, client

    def test_retry_with_the_same_key_is_not_charged_twice(self):
        seller = self.free_seller('aikey@enf.test')
        first, _ = self.scan_with_key(seller, 'scan-attempt-0001')
        retry, client = self.scan_with_key(seller, 'scan-attempt-0001')
        self.assertEqual((first.status_code, retry.status_code), (200, 200))
        self.assertTrue(retry.data['replayed'])
        self.assertEqual(retry.data['scan_token'], first.data['scan_token'])
        self.assertEqual(client.calls, [])
        self.assertEqual(retry.data['scan_allowance']['remaining'], 4)
        other, _ = self.scan_with_key(seller, 'scan-attempt-0002')
        self.assertEqual(other.data['scan_allowance']['remaining'], 3)

    def test_retry_while_the_first_attempt_runs_is_refused(self):
        from subscriptions.entitlements import reserve_ai_scan
        from subscriptions.errors import SubscriptionDenied
        seller = self.free_seller('aiinflight@enf.test')
        reserve_ai_scan(self.fresh(seller), 'PHOTO_SCAN', request_key='same-key-123')
        with self.assertRaises(SubscriptionDenied) as ctx:
            reserve_ai_scan(self.fresh(seller), 'PHOTO_SCAN', request_key='same-key-123')
        self.assertEqual((ctx.exception.error_code, ctx.exception.status_code), ('AI_SCAN_IN_PROGRESS', 409))

    def test_the_last_scan_cannot_be_reserved_twice(self):
        from subscriptions.entitlements import reserve_ai_scan
        from subscriptions.errors import SubscriptionDenied
        seller = self.free_seller('ailast@enf.test')
        self.used(seller, 4, 'free')
        reserve_ai_scan(self.fresh(seller), 'PHOTO_SCAN')  # takes the last one, still running
        with self.assertRaises(SubscriptionDenied) as ctx:
            reserve_ai_scan(self.fresh(seller), 'PHOTO_SCAN')
        self.assertEqual(ctx.exception.error_code, 'AI_SCAN_LIMIT_REACHED')

    def test_too_many_simultaneous_scans_are_refused(self):
        seller = self.make_seller('aiflood@enf.test', plan='premium')
        self.used(seller, 2, 'premium', status_='RESERVED')
        response, client = self.scan(seller)
        self.assertEqual(response.status_code, 429, response.data)
        self.assertEqual(response.data['error_code'], 'AI_SCAN_IN_PROGRESS')
        self.assertEqual(client.calls, [])

    def test_client_supplied_usage_values_are_ignored(self):
        seller = self.free_seller('aiclient@enf.test')
        self.used(seller, 5, 'free')
        client = FakeGeminiClient(text=gemini_json())
        upload = SimpleUploadedFile('c.jpg', image_bytes(), content_type='image/jpeg')
        with mock.patch('ai_services.freshness_service._build_client', return_value=client):
            response = self.api(seller).post('/api/products/freshness-scan/', {
                'image': upload, 'remaining': 99, 'ai_scans_used': 0, 'plan': 'premium',
            }, format='multipart')
        self.assert_denied(response, 'AI_SCAN_LIMIT_REACHED')

    # ── bonus credits (future scan packs) ────────────────────────────────

    def test_bonus_credits_are_used_after_the_allowance_and_refunded_on_failure(self):
        import httpx
        seller = self.free_seller('aibonus@enf.test')
        self.used(seller, 5, 'free')
        SellerSubscription.objects.filter(user=seller).update(bonus_ai_scans=2)

        failed, _ = self.scan(seller, error=httpx.ConnectError('down'))
        self.assertEqual(failed.status_code, 503)
        self.assertEqual(SellerSubscription.objects.get(user=seller).bonus_ai_scans, 2)

        response, _ = self.scan(seller)
        self.assertEqual(response.status_code, 200, response.data)
        self.assertEqual(response.data['scan_allowance']['bonus'], 1)
        self.assertEqual(AIScanUsage.objects.filter(user=seller, source='BONUS', status='COMPLETED').count(), 1)
        self.scan(seller)
        self.assert_exhausted(seller)

    # ── history and identity ─────────────────────────────────────────────

    def test_scan_result_is_saved_with_ai_estimate_labels(self):
        seller = self.make_seller('aiestimate@enf.test', plan='pro')
        text = gemini_json(quality_concerns=['Small bruise'], estimated_harvest='within 1-2 days')
        response, _ = self.scan(seller, text=text)
        self.assertEqual(response.data['ai_estimated_harvest'], 'within 1-2 days')
        self.assertEqual(response.data['ai_estimated_harvest_label'], 'AI Estimated')
        history = self.api(seller).get('/api/products/freshness-scans/').data
        self.assertEqual(history['results'][0]['quality_concerns'], ['Small bruise'])

    def test_mode_switching_and_relogin_do_not_reset_usage(self):
        seller = self.make_seller('aimode@enf.test')
        self.used(seller, 30, 'trial')
        # A "mode switch" is client-side; the account, and so the usage, is the same.
        for _ in range(2):
            self.api(seller).get('/api/users/me/')
            self.assert_exhausted(seller)
        SellerProfile.objects.filter(user=seller).update(status=SellerProfile.Status.PENDING)
        SellerProfile.objects.get(user=seller).approve()
        self.assert_exhausted(seller)
        self.assertEqual(SellerSubscription.objects.filter(user=seller).count(), 1)


# ─────────────────────────────────────────────────────────────────────────
# Premium locations and map separation
# ─────────────────────────────────────────────────────────────────────────

@override_settings(SELLER_PLANS_ENABLED=True)  # tests the dormant Free/Pro/Premium seller plans
class LocationTests(EnforcementTestCase):

    def add_location(self, user, name='Pickup'):
        return self.api(user).post('/api/sellers/me/locations/', {
            'name': name, 'location_type': 'PICKUP_POINT', 'address': 'Brgy. Sohoton',
            'latitude': '10.900000', 'longitude': '122.710000',
        }, format='json')

    def test_premium_10_locations_then_11_refused(self):
        seller = self.make_seller('loc@enf.test', plan='premium')
        for i in range(10):
            self.assertEqual(self.add_location(seller, f'L{i}').status_code, 201)
        self.assert_denied(self.add_location(seller, 'L10'), 'LOCATION_LIMIT_REACHED')

    def test_pro_trial_and_pending_cannot_add_locations(self):
        self.assert_denied(self.add_location(self.make_seller('locpro@enf.test', plan='pro')),
                           'FEATURE_NOT_AVAILABLE_ON_PLAN')
        self.assert_denied(self.add_location(self.make_seller('loctrial@enf.test')), 'SUBSCRIPTION_REQUIRED')
        pending = self.make_seller('locpending@enf.test')
        submit_subscription_request(pending, 'premium', **gcash_payment('premium'))
        self.assert_denied(self.add_location(pending), 'SUBSCRIPTION_PENDING_APPROVAL')

    def test_seller_locations_never_touch_buyer_locations(self):
        seller = self.make_seller('both@enf.test', plan='premium')
        BuyerLocation.objects.create(user=seller, latitude=Decimal('10.800000'), longitude=Decimal('122.600000'))
        Address.objects.create(user=seller, full_name='Me', phone='09170000000', street='Home',
                               city='Barotac Nuevo', latitude=Decimal('10.810000'), longitude=Decimal('122.610000'))
        profile_pin = (SellerProfile.objects.get(user=seller).latitude, SellerProfile.objects.get(user=seller).longitude)

        self.assertEqual(self.add_location(seller).status_code, 201)
        buyer_location = BuyerLocation.objects.get(user=seller)
        self.assertEqual((buyer_location.latitude, buyer_location.longitude), (Decimal('10.800000'), Decimal('122.600000')))
        self.assertEqual(Address.objects.get(user=seller).latitude, Decimal('10.810000'))

        # The buyer side changing its pin leaves every seller location alone.
        BuyerLocation.objects.filter(user=seller).update(latitude=Decimal('11.000000'))
        Address.objects.filter(user=seller).update(latitude=Decimal('11.100000'))
        profile = SellerProfile.objects.get(user=seller)
        self.assertEqual((profile.latitude, profile.longitude), profile_pin)
        self.assertEqual(SellerLocation.objects.get(seller=profile).latitude, Decimal('10.900000'))


# ─────────────────────────────────────────────────────────────────────────
# Pro features
# ─────────────────────────────────────────────────────────────────────────

@override_settings(SELLER_PLANS_ENABLED=True)  # tests the dormant Free/Pro/Premium seller plans
class ProFeatureTests(EnforcementTestCase):

    def test_trial_cannot_call_promote_or_feature(self):
        seller = self.make_seller('promo-trial@enf.test')
        product = self.bulk_products(seller, 1)[0]
        api = self.api(seller)
        self.assert_denied(api.post(f'/api/products/{product.id}/promote/'), 'SUBSCRIPTION_REQUIRED')
        self.assert_denied(api.post(f'/api/products/{product.id}/feature/'), 'SUBSCRIPTION_REQUIRED')
        self.assert_denied(api.post('/api/subscriptions/use-promotion/', {'product_id': product.id}, format='json'),
                           'SUBSCRIPTION_REQUIRED')
        self.assertFalse(ProductPromotion.objects.exists())

    def test_seller_cannot_promote_another_sellers_product(self):
        owner = self.make_seller('owner@enf.test', plan='pro')
        other = self.make_seller('other@enf.test', plan='pro')
        product = self.bulk_products(owner, 1)[0]
        self.assertEqual(self.api(other).post(f'/api/products/{product.id}/feature/').status_code, 403)

    def test_featured_product_really_ranks_first_and_stops_on_expiry(self):
        seller = self.make_seller('featured@enf.test', plan='pro', shop='Featured Farm')
        plain_seller = self.make_seller('plain@enf.test', shop='Plain Farm')
        featured, = self.bulk_products(seller, 1)
        newer_plain, = self.bulk_products(plain_seller, 1, start=5)
        Product.objects.filter(pk=newer_plain.pk).update(created_at=timezone.now())

        response = self.api(seller).post(f'/api/products/{featured.id}/feature/')
        self.assertEqual(response.status_code, 201, response.data)
        self.assertTrue(response.data['product']['is_featured'])
        self.assert_denied(self.api(seller).post(f'/api/products/{self.bulk_products(seller, 1, start=9)[0].id}/feature/'),
                           'FEATURED_LIMIT_REACHED')

        listing = self.api(self.buyer).get('/api/products/').data['results']
        self.assertEqual(listing[0]['id'], featured.id)
        self.assertEqual([p['id'] for p in self.api(self.buyer).get('/api/products/featured/').data], [featured.id])

        self.expire_paid(seller)
        self.assertEqual(self.api(self.buyer).get('/api/products/featured/').data, [])
        self.assertFalse(self.api(self.buyer).get(f'/api/products/{featured.id}/').data['is_featured'])
        self.assertTrue(ProductPromotion.objects.filter(product=featured).exists())  # history kept

    def test_advanced_analytics_is_pro_only_and_uses_real_data(self):
        trial = self.make_seller('an-trial@enf.test')
        self.assert_denied(self.api(trial).get('/api/analytics/store/'), 'SUBSCRIPTION_REQUIRED')
        summary = self.api(trial).get('/api/analytics/sales-summary/')
        self.assertEqual(summary.status_code, 200)
        self.assertEqual(summary.data['total_orders'], 0)

        pro = self.make_seller('an-pro@enf.test', plan='pro')
        product, = self.bulk_products(pro, 1)
        buyer_api = self.api(self.buyer)
        buyer_api.get(f'/api/products/{product.id}/')
        buyer_api.post('/api/cart/items/', {'product_id': product.id, 'quantity': 2}, format='json')
        order = buyer_api.post('/api/orders/', {
            'items': [{'product_id': product.id, 'quantity': '2'}], 'transaction_method': 'MEET_UP',
        }, format='json')
        self.assertEqual(order.status_code, 201, order.data)

        data = self.api(pro).get('/api/analytics/store/').data
        self.assertEqual(data['add_to_cart'], 1)
        self.assertEqual(data['orders'], 1)
        self.assertEqual(data['revenue'], '100.00')
        self.assertEqual(data['best_selling_products'][0]['product_id'], product.id)
        self.assertEqual(sum(h['orders'] for h in data['orders_by_hour']), 1)
        self.assertEqual(self.api(pro).get('/api/analytics/sales-summary/').data['total_sales'], '100.00')

    def test_store_customization_requires_pro_and_banner_hides_after_expiry(self):
        trial = self.make_seller('custom-trial@enf.test')
        api = self.api(trial)
        self.assert_denied(api.patch('/api/sellers/me/', {'opening_time': '06:00:00'}, format='json'),
                           'SUBSCRIPTION_REQUIRED')
        self.assert_denied(api.patch('/api/sellers/me/', {'operating_days': ['MON']}, format='json'),
                           'SUBSCRIPTION_REQUIRED')
        # Basic profile editing stays open.
        self.assertEqual(api.patch('/api/sellers/me/', {'description': 'Fresh'}, format='json').status_code, 200)
        self.assertEqual(api.patch('/api/sellers/me/', {'delivery_enabled': True}, format='json').status_code, 200)

        pro = self.make_seller('custom-pro@enf.test', plan='pro')
        banner = SimpleUploadedFile('banner.jpg', image_bytes(), content_type='image/jpeg')
        response = self.api(pro).patch('/api/sellers/me/', {
            'banner_image': banner, 'opening_time': '06:00:00', 'closing_time': '17:00:00',
            'delivery_max_orders_per_day': 5,
        }, format='multipart')
        self.assertEqual(response.status_code, 200, response.data)
        days = self.api(pro).patch('/api/sellers/me/', {'operating_days': ['sat', 'MON']}, format='json')
        self.assertEqual(days.data['operating_days'], ['MON', 'SAT'])
        profile = SellerProfile.objects.get(user=pro)
        self.assertTrue(self.api(self.buyer).get(f'/api/sellers/{profile.id}/').data['banner_image'])

        self.expire_paid(pro)
        self.assertIsNone(self.api(self.buyer).get(f'/api/sellers/{profile.id}/').data['banner_image'])
        self.assertTrue(SellerProfile.objects.get(user=pro).banner_image)  # kept

    def test_scheduled_sale_is_pro_only_and_prices_automatically(self):
        trial = self.make_seller('sale-trial@enf.test')
        product, = self.bulk_products(trial, 1)
        window = {
            'product_ids': [product.id], 'sale_price': '40.00',
            'starts_at': (timezone.now() + timedelta(hours=1)).isoformat(),
            'ends_at': (timezone.now() + timedelta(hours=5)).isoformat(),
        }
        self.assert_denied(self.api(trial).post('/api/products/scheduled-sales/', window, format='json'),
                           'SUBSCRIPTION_REQUIRED')

        pro = self.make_seller('sale-pro@enf.test', plan='pro')
        product, = self.bulk_products(pro, 1)
        window['product_ids'] = [product.id]
        response = self.api(pro).post('/api/products/scheduled-sales/', window, format='json')
        self.assertEqual(response.status_code, 201, response.data)
        self.assertTrue(Notification.objects.filter(recipient=pro, notification_type='SCHEDULED_SALE').exists())

        self.assertEqual(self.api(self.buyer).get(f'/api/products/{product.id}/').data['effective_price'], '50.00')
        during = timezone.now() + timedelta(hours=2)
        with mock.patch('django.utils.timezone.now', return_value=during):
            order = self.api(self.buyer).post('/api/orders/', {
                'items': [{'product_id': product.id, 'quantity': '2'}], 'transaction_method': 'MEET_UP',
            }, format='json')
            self.assertEqual(order.status_code, 201, order.data)
            self.assertEqual(order.data['order']['subtotal'], '80.00')
            self.assertEqual(order.data['order']['items'][0]['pricing_rule'], 'SCHEDULED_SALE')
            call_command_quiet('run_subscription_jobs')
        self.assertIsNotNone(ScheduledSale.objects.get(product=product).buyers_notified_at)

        # Lapsed Pro: the sale no longer applies.
        self.expire_paid(pro)
        with mock.patch('django.utils.timezone.now', return_value=during):
            quote = self.api(self.buyer).get(f'/api/products/{product.id}/').data['effective_price']
        self.assertEqual(quote, '50.00')


def call_command_quiet(name):
    import io
    call_command(name, stdout=io.StringIO())


@override_settings(SELLER_PLANS_ENABLED=True)  # tests the dormant Free/Pro/Premium seller plans
class PremiumReportTests(EnforcementTestCase):

    def test_trial_and_pro_cannot_download(self):
        for seller in (self.make_seller('rep-trial@enf.test'), self.make_seller('rep-pro@enf.test', plan='pro')):
            with self.subTest(seller=seller.email):
                self.assert_denied(self.api(seller).get('/api/analytics/sales-report/'), 'REPORT_DOWNLOAD_NOT_AVAILABLE')

    def test_premium_downloads_a_csv_of_real_sales(self):
        seller = self.make_seller('rep-premium@enf.test', plan='premium')
        product, = self.bulk_products(seller, 1)
        self.api(self.buyer).post('/api/orders/', {
            'items': [{'product_id': product.id, 'quantity': '3'}], 'transaction_method': 'MEET_UP',
        }, format='json')
        response = self.api(seller).get('/api/analytics/sales-report/')
        self.assertEqual(response.status_code, 200)
        self.assertEqual(response['Content-Type'], 'text/csv; charset=utf-8')
        self.assertIn('attachment;', response['Content-Disposition'])
        body = response.content.decode('utf-8-sig')
        self.assertIn('Total sales (PHP),150.00', body)
        self.assertIn('Stock 0,3.00,150.00', body)
        self.assertEqual(self.api(seller).get('/api/analytics/sales-report/', {'export': 'json'}).data['total_orders'], 1)

    def test_signed_download_link_rechecks_premium_and_expires(self):
        seller = self.make_seller('rep-link@enf.test', plan='premium')
        link = self.api(seller).post('/api/analytics/sales-report/link/', {}, format='json')
        self.assertEqual(link.status_code, 200, link.data)
        url = link.data['url'].replace('http://testserver', '')
        self.assertNotIn('Bearer', url)
        self.assertEqual(APIClient().get(url).status_code, 200)

        self.assertEqual(APIClient().get(url + 'tampered').status_code, 403)
        later = timezone.now() + timedelta(minutes=6)
        with mock.patch('django.core.signing.time.time', return_value=later.timestamp()):
            self.assertEqual(APIClient().get(url).status_code, 403)

        self.expire_paid(seller)
        self.end_trial(seller)
        self.assert_denied(APIClient().get(url), 'REPORT_DOWNLOAD_NOT_AVAILABLE')
        self.assert_denied(self.api(seller).post('/api/analytics/sales-report/link/', {}, format='json'),
                           'REPORT_DOWNLOAD_NOT_AVAILABLE')


# ─────────────────────────────────────────────────────────────────────────
# Open marketplace features: bulk pricing, pre-orders, alerts, verification
# ─────────────────────────────────────────────────────────────────────────

@override_settings(SELLER_PLANS_ENABLED=True)  # tests the dormant Free/Pro/Premium seller plans
class MarketplaceFeatureTests(EnforcementTestCase):

    def setUp(self):
        super().setUp()
        from market.testing import relax_trust

        relax_trust()  # big cash orders here are about pricing, not buyer trust

    def test_bulk_price_is_recalculated_on_the_server(self):
        seller = self.make_seller('bulk@enf.test')
        response = self.create_product(seller, price='100.00', quantity='100', bulk_prices=[
            {'min_quantity': '10', 'unit_price': '90.00'}, {'min_quantity': '50', 'unit_price': '80.00'},
        ])
        self.assertEqual(response.status_code, 201, response.data)
        product_id = response.data['id']
        cases = (('9', '900.00'), ('10', '900.00'), ('50', '4000.00'))
        for quantity, subtotal in cases:
            with self.subTest(quantity=quantity):
                order = self.api(self.buyer).post('/api/orders/', {
                    'items': [{'product_id': product_id, 'quantity': quantity, 'price': '1.00'}],
                    'transaction_method': 'MEET_UP', 'subtotal': '1.00', 'total_amount': '1.00',
                }, format='json')
                self.assertEqual(order.status_code, 201, order.data)
                self.assertEqual(order.data['order']['subtotal'], subtotal)
        item = Order.objects.order_by('-id').first().items.get()
        self.assertEqual((item.standard_price, item.price, item.pricing_rule), (Decimal('100.00'), Decimal('80.00'), 'BULK'))

    def test_bulk_tiers_must_get_cheaper(self):
        seller = self.make_seller('badbulk@enf.test')
        response = self.create_product(seller, price='100.00', bulk_prices=[{'min_quantity': '10', 'unit_price': '120.00'}])
        self.assertEqual(response.status_code, 400)

    def test_pre_order_creates_a_pre_order_and_notifies_when_harvested(self):
        seller = self.make_seller('pre@enf.test')
        response = self.create_product(seller, quantity='0', is_preorder=True,
                                       expected_harvest_date=str(timezone.localdate() + timedelta(days=7)),
                                       preorder_quantity='30')
        self.assertEqual(response.status_code, 201, response.data)
        product_id = response.data['id']
        now_product, = self.bulk_products(seller, 1)

        mixed = self.api(self.buyer).post('/api/orders/', {
            'items': [{'product_id': product_id, 'quantity': '1'}, {'product_id': now_product.id, 'quantity': '1'}],
            'transaction_method': 'MEET_UP',
        }, format='json')
        self.assertEqual(mixed.status_code, 400)

        order = self.api(self.buyer).post('/api/orders/', {
            'items': [{'product_id': product_id, 'quantity': '5'}], 'transaction_method': 'MEET_UP',
        }, format='json')
        self.assertEqual(order.status_code, 201, order.data)
        self.assertEqual((order.data['order']['status'], order.data['order']['is_preorder']), ('PREORDER', True))
        self.assertEqual(Product.objects.get(pk=product_id).preorder_quantity, Decimal('25.00'))

        self.api(seller).patch(f'/api/products/{product_id}/', {'is_preorder': False, 'quantity': '25'}, format='json')
        self.assertTrue(Notification.objects.filter(recipient=self.buyer, notification_type='PREORDER_AVAILABLE').exists())

    def test_new_harvest_alert_reaches_nearby_buyers_only(self):
        seller = self.make_seller('harvest@enf.test')
        BuyerLocation.objects.create(user=self.buyer, latitude=LAT, longitude=LON, municipality='Barotac Nuevo')
        far = User.objects.create_user(email='far@enf.test', password=PASSWORD, name='Far')
        BuyerLocation.objects.create(user=far, latitude=Decimal('11.066400'), longitude=Decimal('122.614800'),
                                     municipality='Dueñas')
        response = self.create_product(seller, name='Fresh Pechay', is_new_harvest=True, municipality='Barotac Nuevo')
        self.assertEqual(response.status_code, 201, response.data)
        alert = Notification.objects.get(recipient=self.buyer, notification_type='NEW_HARVEST')
        self.assertEqual(alert.data['screen'], 'product_detail')
        self.assertEqual(str(alert.data['product_id']), str(response.data['id']))
        self.assertFalse(Notification.objects.filter(recipient=far, notification_type='NEW_HARVEST').exists())
        self.assertFalse(Notification.objects.filter(recipient=seller, notification_type='NEW_HARVEST').exists())

    def test_verified_badge_follows_verification_not_plan(self):
        premium = self.make_seller('badge@enf.test', plan='premium')
        product, = self.bulk_products(premium, 1)
        self.assertTrue(self.api(self.buyer).get(f'/api/products/{product.id}/').data['seller_is_verified'])
        # Admin revokes verification: Premium does not keep the badge.
        SellerProfile.objects.filter(user=premium).update(status=SellerProfile.Status.REJECTED)
        data = self.api(premium).get(f'/api/products/{product.id}/').data
        self.assertFalse(data['seller_is_verified'])

    def test_low_stock_reminder_after_an_order(self):
        seller = self.make_seller('lowstock@enf.test')
        product, = self.bulk_products(seller, 1)
        with self.captureOnCommitCallbacks(execute=True):
            self.api(self.buyer).post('/api/orders/', {
                'items': [{'product_id': product.id, 'quantity': '16'}], 'transaction_method': 'MEET_UP',
            }, format='json')
        self.assertTrue(Notification.objects.filter(recipient=seller, notification_type='LOW_STOCK_REMINDER').exists())

    def test_chat_suggestions_follow_the_product(self):
        seller = self.make_seller('chat@enf.test')
        response = self.create_product(seller, name='Mango', is_preorder=True,
                                       expected_harvest_date=str(timezone.localdate() + timedelta(days=3)),
                                       preorder_quantity='10')
        suggestions = self.api(self.buyer).get('/api/chat/suggestions/', {'product_id': response.data['id']}).data['suggestions']
        self.assertTrue(any('pre-order' in s.lower() for s in suggestions))
        self.assertIn('What is the minimum order?', suggestions)


# ─────────────────────────────────────────────────────────────────────────
# Direct API bypass attempts
# ─────────────────────────────────────────────────────────────────────────

@override_settings(SELLER_PLANS_ENABLED=True)  # tests the dormant Free/Pro/Premium seller plans
class DirectApiBypassTests(EnforcementTestCase):

    def test_pending_and_expired_pro_cannot_use_any_pro_api(self):
        pending = self.make_seller('by-pending@enf.test')
        submit_subscription_request(pending, 'pro', **gcash_payment('pro'))
        expired = self.make_seller('by-expired@enf.test', plan='pro')
        self.expire_paid(expired)

        for user, code in ((pending, 'SUBSCRIPTION_PENDING_APPROVAL'), (expired, 'SUBSCRIPTION_EXPIRED')):
            product, = self.bulk_products(user, 1)
            api = self.api(user)
            window = {
                'product_ids': [product.id], 'sale_price': '40.00',
                'starts_at': (timezone.now() + timedelta(hours=1)).isoformat(),
                'ends_at': (timezone.now() + timedelta(hours=2)).isoformat(),
            }
            calls = [
                api.post(f'/api/products/{product.id}/promote/'),
                api.post(f'/api/products/{product.id}/feature/'),
                api.get('/api/analytics/store/'),
                api.post('/api/products/scheduled-sales/', window, format='json'),
                api.patch('/api/sellers/me/', {'closing_time': '18:00:00'}, format='json'),
            ]
            for response in calls:
                with self.subTest(user=user.email, path=response.wsgi_request.path):
                    self.assert_denied(response, code)

    def test_anonymous_requests_are_refused(self):
        anon = APIClient()
        for path in ('/api/analytics/store/', '/api/analytics/sales-report/', '/api/sellers/me/locations/',
                     '/api/products/freshness-scans/'):
            with self.subTest(path=path):
                self.assertIn(anon.get(path).status_code, (401, 403))

    def test_admin_changelist_shows_usage(self):
        seller = self.make_seller('admin-usage@enf.test', plan='premium')
        self.client.force_login(self.admin)
        response = self.client.get('/admin/subscriptions/sellersubscription/')
        self.assertContains(response, 'admin-usage@enf.test')
        self.assertContains(response, '150 per 3 months')
        sub = SellerSubscription.objects.get(user=seller)
        self.assertEqual(self.client.get(f'/admin/subscriptions/sellersubscription/{sub.pk}/change/').status_code, 200)
