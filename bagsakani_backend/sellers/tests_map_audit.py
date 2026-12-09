"""
Map / store-location audit.

Exercises the public store map and every store-location write path the way a
client would — through the API — against the real subscription workflow.

A seller's primary shop pin is not a paid feature: every approved, active,
pinned shop is public, and its owner can save the pin on any plan (free,
pending, rejected, expired or cancelled). What must never happen is a store
that is unapproved, deactivated or unpinned appearing on the map, or one
seller writing another seller's pin.
"""

import shutil
import tempfile
from datetime import timedelta
from decimal import Decimal

from django.contrib.auth import get_user_model
from django.db import connection
from django.test import override_settings
from django.test.utils import CaptureQueriesContext
from django.utils import timezone
from rest_framework import status
from rest_framework.test import APITestCase

from products.models import Category, Product
from sellers.models import SellerProfile
from subscriptions.models import SellerSubscription, SubscriptionRequest
from subscriptions.services import (
    approve_subscription_request,
    reject_subscription_request,
    submit_subscription_request,
)
from subscriptions.tests_gcash_payments import gcash_payment

User = get_user_model()

NEARBY_URL = '/api/sellers/nearby/'
ME_URL = '/api/sellers/me/'
BUYER_LAT = '10.894000'
BUYER_LON = '122.703400'
PIN = {'latitude': '10.900000', 'longitude': '122.710000'}


@override_settings(MEDIA_ROOT=tempfile.mkdtemp(prefix='bagsakani-test-map-audit-'))
class MapAuditTestCase(APITestCase):

    @classmethod
    def tearDownClass(cls):
        from django.conf import settings
        shutil.rmtree(settings.MEDIA_ROOT, ignore_errors=True)
        super().tearDownClass()

    def setUp(self):
        self.admin = User.objects.create_superuser(
            email='admin@audit.test', password='TestPass123!', name='Admin'
        )
        self.buyer = User.objects.create_user(
            email='buyer@audit.test', password='TestPass123!', name='Free Buyer'
        )
        self._counter = 0

    # -- builders ------------------------------------------------------------

    def seller(self, name, plan=None, lat=BUYER_LAT, lon=BUYER_LON, **fields):
        """
        An approved shop. ``plan`` is 'pro' / 'premium' (approved through the
        real admin workflow), 'pending', 'rejected', 'expired', 'cancelled',
        or None for a free seller.
        """
        self._counter += 1
        user = User.objects.create_user(
            email=f'seller{self._counter}@audit.test',
            password='TestPass123!',
            name=f'{name} Owner',
        )
        profile = SellerProfile.objects.create(
            user=user,
            shop_name=name,
            owner_name=fields.pop('owner_name', f'{name} Owner'),
            address=fields.pop('address', 'Barotac Nuevo, Iloilo'),
            status=fields.pop('status', SellerProfile.Status.APPROVED),
            latitude=Decimal(lat) if lat is not None else None,
            longitude=Decimal(lon) if lon is not None else None,
            **fields,
        )
        self.apply_plan(user, plan)
        return profile

    def apply_plan(self, user, plan):
        if plan is None:
            return
        requested = 'premium' if plan == 'premium' else 'pro'
        req, _ = submit_subscription_request(user, requested, **gcash_payment(requested))
        if plan in ('pro', 'premium', 'expired', 'cancelled'):
            approve_subscription_request(req, self.admin)
        elif plan == 'rejected':
            reject_subscription_request(req, self.admin, 'Payment not received')

        sub = SellerSubscription.objects.filter(user=user).first()
        if plan == 'expired':
            # A real lapse: the end date passes; the stored status is rewritten
            # lazily, so do not touch it here.
            SellerSubscription.objects.filter(pk=sub.pk).update(
                end_date=timezone.now() - timedelta(minutes=1)
            )
        elif plan == 'cancelled':
            SellerSubscription.objects.filter(pk=sub.pk).update(
                status=SellerSubscription.Status.CANCELLED
            )
        user._state.fields_cache.pop('subscription', None)

    def product(self, store, name, category, available=True):
        cat, _ = Category.objects.get_or_create(name=category)
        return Product.objects.create(
            seller=store, category=cat, name=name,
            price=Decimal('50.00'), quantity=Decimal('5'), is_available=available,
        )

    # -- requests ------------------------------------------------------------

    def nearby(self, user=None, **params):
        self.client.force_authenticate(user=user or self.buyer)
        query = {'latitude': BUYER_LAT, 'longitude': BUYER_LON, 'radius': 'all'}
        query.update(params)
        return self.client.get(NEARBY_URL, query)

    def names(self, response):
        self.assertEqual(response.status_code, status.HTTP_200_OK, response.data)
        return sorted(row['store_name'] for row in response.data['results'])


class StoreVisibilityAuditTests(MapAuditTestCase):

    def setUp(self):
        super().setUp()
        self.pro = self.seller('Pro Store', 'pro')
        self.premium = self.seller('Premium Store', 'premium')
        self.free = self.seller('Free Store')
        self.pending = self.seller('Pending Store', 'pending')
        self.rejected = self.seller('Rejected Store', 'rejected')
        self.expired = self.seller('Expired Store', 'expired')
        self.cancelled = self.seller('Cancelled Store', 'cancelled')
        self.unpinned = self.seller('Unpinned Store', 'pro', lat=None, lon=None)
        self.unapproved = self.seller(
            'Unapproved Store', 'pro', status=SellerProfile.Status.PENDING
        )
        self.banned = self.seller('Deactivated Store', 'pro')
        User.objects.filter(pk=self.banned.user_id).update(is_active=False)

    PUBLIC = [
        'Cancelled Store', 'Expired Store', 'Free Store', 'Pending Store',
        'Premium Store', 'Pro Store', 'Rejected Store',
    ]

    def test_only_approved_active_pinned_stores_are_public_on_any_plan(self):
        self.assertEqual(self.names(self.nearby()), self.PUBLIC)

    def test_pending_request_really_is_pending_and_grants_nothing(self):
        self.assertTrue(
            SubscriptionRequest.objects.filter(
                user=self.pending.user, status=SubscriptionRequest.Status.PENDING
            ).exists()
        )
        self.client.force_authenticate(user=self.pending.user)
        me = self.client.get('/api/subscriptions/current/').data
        self.assertEqual(me['status'], 'PENDING')
        self.assertFalse(me['is_active'])
        self.assertFalse(me['is_pro'])

    def test_search_and_category_never_reveal_ineligible_stores(self):
        for store in (self.unpinned, self.unapproved, self.banned):
            self.product(store, 'Secret Mango', 'Fruits')
        self.product(self.free, 'Carabao Mango', 'Fruits')

        self.assertEqual(self.names(self.nearby(search='mango')), ['Free Store'])
        self.assertEqual(self.names(self.nearby(category='Fruits')), ['Free Store'])
        self.assertEqual(self.names(self.nearby(search='Store')), self.PUBLIC)

    def test_radius_and_no_location_also_respect_eligibility(self):
        self.client.force_authenticate(user=self.buyer)
        response = self.client.get(NEARBY_URL)  # no coordinates at all
        self.assertEqual(self.names(response), self.PUBLIC)

    def test_payload_coordinates_belong_to_the_right_store(self):
        far = self.seller('Far Store', 'pro', lat='11.100000', lon='122.600000')
        rows = {r['id']: r for r in self.nearby().data['results']}

        self.assertEqual(rows[far.id]['store_name'], 'Far Store')
        self.assertEqual(Decimal(rows[far.id]['latitude']), Decimal('11.100000'))
        self.assertEqual(Decimal(rows[self.pro.id]['longitude']), Decimal(BUYER_LON))

    def test_anonymous_cannot_list_stores(self):
        self.client.force_authenticate(user=None)
        response = self.client.get(NEARBY_URL)
        self.assertIn(response.status_code,
                      (status.HTTP_401_UNAUTHORIZED, status.HTTP_403_FORBIDDEN))


class StoreLocationWriteAuditTests(MapAuditTestCase):

    def test_every_plan_can_save_its_own_pin_through_both_endpoints(self):
        for plan in (None, 'pending', 'rejected', 'expired', 'cancelled', 'pro', 'premium'):
            with self.subTest(plan=plan):
                store = self.seller(f'Writer {plan}', plan, lat=None, lon=None)
                self.client.force_authenticate(user=store.user)

                patch = self.client.patch(ME_URL, PIN, format='json')
                self.assertEqual(patch.status_code, status.HTTP_200_OK, patch.data)
                store.refresh_from_db()
                self.assertEqual(store.latitude, Decimal('10.900000'))

                moved = {'latitude': '10.910000', 'longitude': '122.720000'}
                put = self.client.put(
                    f'/api/sellers/{store.id}/location/', moved, format='json'
                )
                self.assertEqual(put.status_code, status.HTTP_200_OK, put.data)
                store.refresh_from_db()
                self.assertEqual(store.longitude, Decimal('122.720000'))

    def test_saved_pin_is_what_buyers_see(self):
        store = self.seller('Fresh Pin Store', lat=None, lon=None)
        self.assertNotIn('Fresh Pin Store', self.names(self.nearby()))

        self.client.force_authenticate(user=store.user)
        self.client.patch(ME_URL, PIN, format='json')

        rows = {r['id']: r for r in self.nearby().data['results']}
        self.assertEqual(rows[store.id]['store_name'], 'Fresh Pin Store')
        self.assertEqual(Decimal(rows[store.id]['latitude']), Decimal('10.900000'))
        self.assertFalse(rows[store.id]['is_own_store'])

    def test_seller_in_buyer_mode_sees_their_own_saved_pin_flagged(self):
        store = self.seller('My Own Store', lat=None, lon=None)
        self.client.force_authenticate(user=store.user)
        self.client.patch(ME_URL, PIN, format='json')

        rows = {r['id']: r for r in self.nearby(user=store.user).data['results']}
        self.assertTrue(rows[store.id]['is_own_store'])
        self.assertEqual(Decimal(rows[store.id]['longitude']), Decimal('122.710000'))

    def test_buyer_location_and_shop_pin_never_overwrite_each_other(self):
        """One account in both modes keeps three separate locations."""
        from accounts.models import BuyerLocation
        from orders.models import Order

        store = self.seller('Dual Mode Store')
        self.client.force_authenticate(user=store.user)

        # Buyer mode: GPS sync and a delivery pin on an order.
        gps = self.client.post(
            '/api/users/location/',
            {'latitude': 11.000000, 'longitude': 122.600000},
            format='json',
        )
        self.assertEqual(gps.status_code, status.HTTP_200_OK, gps.data)
        order = Order.objects.create(
            user=store.user,
            transaction_method=Order.TransactionMethod.DELIVERY,
            delivery_address='Drop-off',
            delivery_latitude=Decimal('10.950000'),
            delivery_longitude=Decimal('122.650000'),
        )
        store.refresh_from_db()
        self.assertEqual(store.latitude, Decimal(BUYER_LAT))

        # Seller mode: moving the shop pin touches neither buyer location.
        self.client.patch(ME_URL, PIN, format='json')
        store.refresh_from_db()
        order.refresh_from_db()
        buyer_location = BuyerLocation.objects.get(user=store.user)
        self.assertEqual(store.latitude, Decimal('10.900000'))
        self.assertEqual(buyer_location.latitude, Decimal('11.000000'))
        self.assertEqual(order.delivery_latitude, Decimal('10.950000'))

    def test_client_supplied_plan_fields_are_ignored(self):
        store = self.seller(
            'Sneaky Store', 'pending', status=SellerProfile.Status.PENDING
        )
        self.client.force_authenticate(user=store.user)
        response = self.client.patch(ME_URL, {
            **PIN, 'is_pro': True, 'plan': 'premium', 'status': 'APPROVED',
            'subscription': {'status': 'ACTIVE', 'plan_id': 'premium'},
        }, format='json')

        self.assertEqual(response.status_code, status.HTTP_200_OK, response.data)
        # A pending request creates no entitlement, and status is read-only.
        sub = SellerSubscription.objects.filter(user=store.user).first()
        self.assertTrue(sub is None or not sub.is_paid_plan_active)
        store.refresh_from_db()
        self.assertEqual(store.status, SellerProfile.Status.PENDING)
        self.assertNotIn('Sneaky Store', self.names(self.nearby()))

    def test_unauthenticated_writes_are_refused(self):
        store = self.seller('Target Store', 'pro')
        self.client.force_authenticate(user=None)

        patch = self.client.patch(ME_URL, PIN, format='json')
        put = self.client.put(f'/api/sellers/{store.id}/location/', PIN, format='json')

        self.assertEqual(patch.status_code, status.HTTP_401_UNAUTHORIZED)
        self.assertEqual(put.status_code, status.HTTP_401_UNAUTHORIZED)

    def test_a_pro_seller_cannot_move_another_sellers_pin(self):
        attacker = self.seller('Attacker Store', 'pro')
        victim = self.seller('Victim Store', 'pro')
        self.client.force_authenticate(user=attacker.user)

        put = self.client.put(f'/api/sellers/{victim.id}/location/', PIN, format='json')
        # /me/ always resolves to the caller; an id in the body is ignored.
        patch = self.client.patch(ME_URL, {**PIN, 'id': victim.id}, format='json')

        self.assertEqual(put.status_code, status.HTTP_403_FORBIDDEN)
        self.assertEqual(patch.status_code, status.HTTP_200_OK)
        victim.refresh_from_db()
        attacker.refresh_from_db()
        self.assertEqual(victim.latitude, Decimal(BUYER_LAT))
        self.assertEqual(attacker.latitude, Decimal('10.900000'))

    def test_invalid_coordinates_are_rejected(self):
        store = self.seller('Validated Store', 'pro')
        self.client.force_authenticate(user=store.user)
        bad_payloads = [
            {'latitude': '91', 'longitude': '122.7'},
            {'latitude': '10.9', 'longitude': '181'},
            {'latitude': 'nan', 'longitude': '122.7'},
            {'latitude': 'inf', 'longitude': '122.7'},
            {'latitude': 'abc', 'longitude': '122.7'},
            {'latitude': '10.9', 'longitude': ''},
            {'latitude': None, 'longitude': '122.7'},
        ]
        for payload in bad_payloads:
            with self.subTest(payload=payload):
                response = self.client.patch(ME_URL, payload, format='json')
                self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)
        store.refresh_from_db()
        self.assertEqual(store.latitude, Decimal(BUYER_LAT))

    def test_half_a_pin_on_an_unpinned_store_is_rejected(self):
        # Updating one half of an existing pin still leaves a complete, valid
        # pin; a store with no pin can never end up with only one half.
        store = self.seller('Unpinned Writer', 'pro', lat=None, lon=None)
        self.client.force_authenticate(user=store.user)

        response = self.client.patch(ME_URL, {'latitude': '10.9'}, format='json')

        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)
        store.refresh_from_db()
        self.assertIsNone(store.latitude)

    def test_seller_saves_full_store_details_including_barangay_and_hours(self):
        store = self.seller('Complete Store', 'pro')
        self.client.force_authenticate(user=store.user)
        response = self.client.patch(ME_URL, {
            **PIN, 'barangay': 'Sto. Niño', 'address': 'Dueñas, Iloilo',
            'opening_time': '06:00:00', 'closing_time': '18:00:00',
        }, format='json')

        self.assertEqual(response.status_code, status.HTTP_200_OK, response.data)
        self.assertEqual(response.data['barangay'], 'Sto. Niño')
        self.assertIn('is_open', response.data)

    def test_invalid_business_hours_are_rejected(self):
        store = self.seller('Hours Store', 'pro')
        self.client.force_authenticate(user=store.user)
        response = self.client.patch(ME_URL, {'opening_time': '25:99'}, format='json')
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)


class StoreSearchAuditTests(MapAuditTestCase):

    def setUp(self):
        super().setUp()
        self.green = self.seller(
            'Green Harvest Farm', 'pro', owner_name='Juan Dela Cruz',
            barangay='Sto. Niño', address='Dueñas, Iloilo',
        )
        self.fish = self.seller(
            "Aling Nena's Isda", 'pro', owner_name='Nena Reyes',
            barangay='Poblacion', address='Banate, Iloilo',
        )
        self.product(self.green, 'Pechay Tagalog', 'Vegetables')
        self.product(self.green, 'Red Tomato', 'Vegetables')
        self.product(self.green, 'Cherry Tomato', 'Vegetables')
        self.product(self.fish, 'Tilapia', 'Fish')
        self.product(self.fish, 'Tomato Paste', 'Condiments')

    def test_every_searchable_field_matches_case_insensitively(self):
        cases = {
            'green harvest': ['Green Harvest Farm'],     # store name, partial
            'JUAN': ['Green Harvest Farm'],              # seller name
            'pechay': ['Green Harvest Farm'],            # product name
            'fish': ["Aling Nena's Isda"],              # category
            'sto. niño': ['Green Harvest Farm'],         # barangay, local chars
            'dueñas': ['Green Harvest Farm'],            # address, local chars
            "nena's": ["Aling Nena's Isda"],            # apostrophe
            'tomato': ["Aling Nena's Isda", 'Green Harvest Farm'],  # many stores
        }
        for term, expected in cases.items():
            with self.subTest(term=term):
                self.assertEqual(self.names(self.nearby(search=term)), expected)

    def test_store_with_several_matching_products_is_listed_once(self):
        rows = self.nearby(search='tomato').data['results']
        self.assertEqual(len([r for r in rows if r['id'] == self.green.id]), 1)

    def test_empty_whitespace_and_no_match_searches(self):
        self.assertEqual(len(self.names(self.nearby(search=''))), 2)
        self.assertEqual(len(self.names(self.nearby(search='   '))), 2)
        self.assertEqual(self.names(self.nearby(search='durian')), [])

    def test_sql_wildcards_are_treated_literally(self):
        self.assertEqual(self.names(self.nearby(search='%')), [])
        self.assertEqual(self.names(self.nearby(search='_')), [])
        self.assertEqual(
            self.names(self.nearby(search="' OR 1=1 --")), []
        )

    def test_search_and_category_combine(self):
        self.assertEqual(
            self.names(self.nearby(search='tomato', category='Vegetables')),
            ['Green Harvest Farm'],
        )
        self.assertEqual(
            self.names(self.nearby(search='tilapia', category='Vegetables')), []
        )

    def test_categories_come_from_available_products_without_duplicates(self):
        self.product(self.green, 'Old Stock', 'Grains', available=False)
        rows = {r['id']: r for r in self.nearby().data['results']}

        self.assertEqual(rows[self.green.id]['product_categories'], ['Vegetables'])
        self.assertEqual(rows[self.fish.id]['product_categories'],
                         ['Condiments', 'Fish'])


@override_settings(SELLER_PLANS_ENABLED=True)  # tests the dormant Free/Pro/Premium seller plans
class NearbyStoresQueryCountTests(MapAuditTestCase):
    """The map payload must not cost extra queries per store."""

    def add_store(self, index):
        # The rating lookup runs whether or not a store has reviews, so plain
        # stores are enough to expose a per-store query.
        store = self.seller(f'Store {index:02d}', 'pro')
        self.product(store, f'Item {index}', 'Vegetables')
        return store

    def query_count(self):
        self.client.force_authenticate(user=self.buyer)
        with CaptureQueriesContext(connection) as ctx:
            response = self.client.get(
                NEARBY_URL,
                {'latitude': BUYER_LAT, 'longitude': BUYER_LON, 'radius': 'all'},
            )
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        return len(ctx.captured_queries), response.data['count']

    def test_query_count_does_not_grow_with_store_count(self):
        for i in range(2):
            self.add_store(i)
        small, small_count = self.query_count()

        for i in range(2, 12):
            self.add_store(i)
        large, large_count = self.query_count()

        self.assertEqual((small_count, large_count), (2, 12))
        self.assertEqual(
            small, large,
            f'{small} queries for 2 stores but {large} for 12 — per-store queries.',
        )
