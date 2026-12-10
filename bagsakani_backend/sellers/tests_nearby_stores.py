"""
Nearby Stores — buyer store discovery and seller store ownership.

Covers radius filtering, distance ordering, search, store visibility rules,
ownership boundaries, and the privacy rule that buyer delivery coordinates
never appear in any store payload.
"""

from decimal import Decimal

from django.contrib.auth import get_user_model
from rest_framework import status
from rest_framework.test import APITestCase

from sellers.models import SellerProfile
from subscriptions.models import SellerSubscription

User = get_user_model()

NEARBY_URL = '/api/sellers/nearby/'

# Barotac Nuevo town centre — the buyer's position in these tests.
BUYER_LAT = '10.894000'
BUYER_LON = '122.703400'


def make_pro(user):
    """
    Puts ``user`` on an active Pro plan.

    Store mapping and the Nearby Stores map are Pro features, so these tests
    grant Pro and focus on the map behaviour itself; the access rules live in
    ``subscriptions.tests_pro_map_access``.
    """
    subscription, _ = SellerSubscription.objects.get_or_create(user=user)
    subscription.upgrade_to(SellerSubscription.PlanId.PRO)
    user._state.fields_cache.pop('subscription', None)
    return subscription


def seller_with_store(email, shop_name, latitude, longitude, **overrides):
    """An approved, Pro-subscribed shop pinned at the given coordinates."""
    user = User.objects.create_user(
        email=email, password='TestPass123!', name=f'{shop_name} Owner'
    )
    make_pro(user)
    fields = {
        'shop_name': shop_name,
        'address': 'Iloilo',
        'status': SellerProfile.Status.APPROVED,
        'latitude': Decimal(latitude),
        'longitude': Decimal(longitude),
    }
    fields.update(overrides)
    return SellerProfile.objects.create(user=user, **fields)


class NearbyStoresTestCase(APITestCase):

    def setUp(self):
        self.buyer = User.objects.create_user(
            email='buyer@stores.test', password='TestPass123!', name='Store Buyer'
        )
        make_pro(self.buyer)

        # ~0 km from the buyer.
        self.near_store = seller_with_store(
            'near@stores.test', 'Green Harvest Farm', BUYER_LAT, BUYER_LON,
            produce_type='Vegetables',
            description='Fresh vegetables and produce',
        )
        # ~8 km north.
        self.mid_store = seller_with_store(
            'mid@stores.test', "Juan's Farm Store", '10.966000', BUYER_LON,
            produce_type='Fruits',
        )
        # ~44 km north — outside every radius below 44 km.
        self.far_store = seller_with_store(
            'far@stores.test', 'Passi Highland Produce', '11.294000', BUYER_LON,
            produce_type='Rice',
        )

    def as_buyer(self):
        self.client.force_authenticate(user=self.buyer)

    def get_nearby(self, **params):
        # Nearby Stores is Pro-only, so these requests are always authenticated
        # as the Pro buyer unless a test overrides it.
        self.as_buyer()
        query = {'latitude': BUYER_LAT, 'longitude': BUYER_LON}
        query.update(params)
        return self.client.get(NEARBY_URL, query)

    def store_names(self, response):
        return [row['store_name'] for row in response.data['results']]


class NearbyStoreDiscoveryTests(NearbyStoresTestCase):

    def test_stores_are_returned_nearest_first(self):
        response = self.get_nearby(radius='all')

        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual(
            self.store_names(response),
            ['Green Harvest Farm', "Juan's Farm Store", 'Passi Highland Produce'],
        )

    def test_default_radius_is_ten_kilometres(self):
        response = self.get_nearby()

        self.assertEqual(response.data['radius_km'], 10.0)
        self.assertNotIn('Passi Highland Produce', self.store_names(response))

    def test_radius_filter_narrows_the_result(self):
        response = self.get_nearby(radius='1')

        self.assertEqual(self.store_names(response), ['Green Harvest Farm'])

    def test_radius_all_returns_every_pinned_store(self):
        response = self.get_nearby(radius='all')

        self.assertEqual(response.data['count'], 3)
        self.assertIsNone(response.data['radius_km'])

    def test_distance_is_calculated_from_coordinates(self):
        response = self.get_nearby(radius='all')
        by_name = {row['store_name']: row for row in response.data['results']}

        self.assertAlmostEqual(
            float(by_name["Juan's Farm Store"]['distance_km']), 8.0, delta=0.5
        )
        self.assertAlmostEqual(
            float(by_name['Green Harvest Farm']['distance_km']), 0.0, delta=0.2
        )

    def test_store_payload_carries_what_the_map_needs(self):
        response = self.get_nearby(radius='1')
        store = response.data['results'][0]

        for field in ('id', 'store_name', 'seller_name', 'latitude',
                      'longitude', 'pickup_area', 'distance_km'):
            self.assertIn(field, store)
        # The full text address is not public (owner 2026-12-10).
        self.assertNotIn('address', store)
        self.assertEqual(store['category'], 'Vegetables')

    def test_anonymous_visitor_cannot_browse_the_map(self):
        self.client.force_authenticate(user=None)
        response = self.client.get(
            NEARBY_URL,
            {'latitude': BUYER_LAT, 'longitude': BUYER_LON, 'radius': 'all'},
        )

        self.assertIn(
            response.status_code,
            (status.HTTP_401_UNAUTHORIZED, status.HTTP_403_FORBIDDEN),
        )

    def test_search_matches_store_name(self):
        response = self.get_nearby(radius='all', search='Green')

        self.assertEqual(self.store_names(response), ['Green Harvest Farm'])

    def test_search_matches_produce_category(self):
        response = self.get_nearby(radius='all', search='Fruits')

        self.assertEqual(self.store_names(response), ["Juan's Farm Store"])

    def _add_product(self, store, name, category_name):
        from products.models import Category, Product

        category, _ = Category.objects.get_or_create(name=category_name)
        return Product.objects.create(
            seller=store, category=category, name=name, price=Decimal('50.00'),
            quantity=Decimal('10'),
        )

    def test_search_matches_a_product_name(self):
        self._add_product(self.mid_store, 'Carabao Mango', 'Fruits')

        response = self.get_nearby(radius='all', search='mango')

        self.assertEqual(self.store_names(response), ["Juan's Farm Store"])

    def test_search_matches_a_product_category(self):
        self._add_product(self.far_store, 'Tilapia', 'Fish')

        response = self.get_nearby(radius='all', search='fish')

        self.assertEqual(self.store_names(response), ['Passi Highland Produce'])

    def test_search_ignores_unavailable_products(self):
        product = self._add_product(self.mid_store, 'Carabao Mango', 'Fruits')
        product.is_available = False
        product.save(update_fields=['is_available'])

        response = self.get_nearby(radius='all', search='mango')

        self.assertEqual(self.store_names(response), [])

    def test_a_store_with_many_matching_products_is_listed_once(self):
        self._add_product(self.near_store, 'Red Tomato', 'Vegetables')
        self._add_product(self.near_store, 'Cherry Tomato', 'Vegetables')

        response = self.get_nearby(radius='all', search='tomato')

        self.assertEqual(self.store_names(response), ['Green Harvest Farm'])

    def test_category_filter_matches_products_or_store_category(self):
        self._add_product(self.far_store, 'Tilapia', 'Fish')

        fish = self.get_nearby(radius='all', category='Fish')
        vegetables = self.get_nearby(radius='all', category='vegetables')

        self.assertEqual(self.store_names(fish), ['Passi Highland Produce'])
        self.assertEqual(self.store_names(vegetables), ['Green Harvest Farm'])

    def test_payload_lists_the_stores_product_categories(self):
        self._add_product(self.near_store, 'Pechay', 'Vegetables')
        self._add_product(self.near_store, 'Tilapia', 'Fish')
        self._add_product(self.near_store, 'Eggplant', 'Vegetables')

        store = self.get_nearby(radius='1').data['results'][0]

        self.assertEqual(store['product_categories'], ['Fish', 'Vegetables'])
        self.assertEqual(store['product_count'], 3)

    def test_payload_reports_open_status_only_when_hours_are_set(self):
        store = self.get_nearby(radius='1').data['results'][0]
        self.assertIsNone(store['is_open'])

        self.near_store.opening_time = '00:00:00'
        self.near_store.closing_time = '00:00:00'
        self.near_store.save(update_fields=['opening_time', 'closing_time'])

        store = self.get_nearby(radius='1').data['results'][0]
        self.assertTrue(store['is_open'])

    def test_search_still_respects_the_radius(self):
        response = self.get_nearby(radius='1', search='Farm')

        self.assertEqual(self.store_names(response), ['Green Harvest Farm'])

    def test_no_nearby_stores_returns_an_empty_list_not_an_error(self):
        response = self.get_nearby(
            latitude='14.599500', longitude='120.984200', radius='5'
        )

        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual(response.data['count'], 0)
        self.assertEqual(response.data['results'], [])

    def test_map_works_without_buyer_coordinates(self):
        """A buyer who refused location permission still gets the store list."""
        self.as_buyer()
        response = self.client.get(NEARBY_URL)

        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertFalse(response.data['has_buyer_location'])
        self.assertEqual(response.data['count'], 3)
        self.assertIsNone(response.data['results'][0]['distance_km'])

    def test_invalid_coordinates_are_rejected(self):
        response = self.get_nearby(latitude='95.0')

        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)

    def test_half_a_coordinate_pair_is_rejected(self):
        self.as_buyer()
        response = self.client.get(NEARBY_URL, {'latitude': BUYER_LAT})

        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)

    def test_unparseable_radius_is_rejected(self):
        response = self.get_nearby(radius='soon')

        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)


class StoreVisibilityTests(NearbyStoresTestCase):

    def test_seller_without_coordinates_is_not_on_the_map(self):
        user = User.objects.create_user(
            email='nopin@stores.test', password='TestPass123!', name='No Pin'
        )
        make_pro(user)
        SellerProfile.objects.create(
            user=user,
            shop_name='Unpinned Farm',
            status=SellerProfile.Status.APPROVED,
        )

        response = self.get_nearby(radius='all')

        self.assertNotIn('Unpinned Farm', self.store_names(response))

    def test_pending_store_is_not_public(self):
        seller_with_store(
            'pending@stores.test', 'Pending Farm', BUYER_LAT, BUYER_LON,
            status=SellerProfile.Status.PENDING,
        )

        response = self.get_nearby(radius='all')

        self.assertNotIn('Pending Farm', self.store_names(response))

    def test_rejected_store_is_not_public(self):
        seller_with_store(
            'rejected@stores.test', 'Rejected Farm', BUYER_LAT, BUYER_LON,
            status=SellerProfile.Status.REJECTED,
        )

        response = self.get_nearby(radius='all')

        self.assertNotIn('Rejected Farm', self.store_names(response))

    def test_is_discoverable_store_requires_approval_and_a_pin(self):
        self.assertTrue(self.near_store.is_discoverable_store)

        self.near_store.latitude = None
        self.near_store.longitude = None
        self.assertFalse(self.near_store.is_discoverable_store)


class StoreOwnershipTests(NearbyStoresTestCase):

    def test_seller_can_save_their_own_store(self):
        self.client.force_authenticate(user=self.near_store.user)
        response = self.client.patch(
            '/api/sellers/me/',
            {
                'shop_name': 'Green Harvest Farm & Market',
                'description': 'Fresh vegetables, fruits and local crops.',
                'address': 'Brgy. Sohoton, Barotac Nuevo, Iloilo',
                'latitude': '10.895000',
                'longitude': '122.704000',
                'produce_type': 'Vegetables',
                'phone': '09171234567',
                'opening_time': '06:00:00',
                'closing_time': '18:00:00',
            },
            format='json',
        )

        self.assertEqual(response.status_code, status.HTTP_200_OK, response.data)
        self.near_store.refresh_from_db()
        self.assertEqual(self.near_store.shop_name, 'Green Harvest Farm & Market')
        self.assertEqual(self.near_store.latitude, Decimal('10.895000'))
        self.assertEqual(str(self.near_store.opening_time), '06:00:00')

    def test_seller_cannot_edit_another_sellers_store(self):
        self.client.force_authenticate(user=self.near_store.user)
        response = self.client.put(
            f'/api/sellers/{self.mid_store.id}/location/',
            {'address': 'Hijacked', 'latitude': '10.0', 'longitude': '122.0'},
            format='json',
        )

        self.assertEqual(response.status_code, status.HTTP_403_FORBIDDEN)
        self.mid_store.refresh_from_db()
        self.assertEqual(self.mid_store.latitude, Decimal('10.966000'))

    def test_buyer_without_a_shop_cannot_reach_seller_management(self):
        self.as_buyer()
        response = self.client.get('/api/sellers/me/')

        self.assertEqual(response.status_code, status.HTTP_404_NOT_FOUND)

    def test_store_coordinates_are_validated_on_save(self):
        self.client.force_authenticate(user=self.near_store.user)
        response = self.client.patch(
            '/api/sellers/me/',
            {'latitude': '120.0', 'longitude': '122.7'},
            format='json',
        )

        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)
        self.near_store.refresh_from_db()
        self.assertEqual(self.near_store.latitude, Decimal(BUYER_LAT))


class StoreOpenStatusTests(NearbyStoresTestCase):

    def test_daytime_hours(self):
        from datetime import time
        from sellers.services import is_store_open

        self.assertTrue(is_store_open(time(6), time(18), now=time(12)))
        self.assertFalse(is_store_open(time(6), time(18), now=time(18)))
        self.assertFalse(is_store_open(time(6), time(18), now=time(5, 59)))

    def test_hours_crossing_midnight(self):
        from datetime import time
        from sellers.services import is_store_open

        self.assertTrue(is_store_open(time(20), time(2), now=time(23)))
        self.assertTrue(is_store_open(time(20), time(2), now=time(1)))
        self.assertFalse(is_store_open(time(20), time(2), now=time(12)))

    def test_unset_hours_are_unknown(self):
        from datetime import time
        from sellers.services import is_store_open

        self.assertIsNone(is_store_open(None, time(18), now=time(12)))

    def test_seller_saves_their_barangay_and_buyers_see_it(self):
        self.client.force_authenticate(user=self.near_store.user)
        response = self.client.patch(
            '/api/sellers/me/', {'barangay': 'Sohoton'}, format='json',
        )
        self.assertEqual(response.status_code, status.HTTP_200_OK, response.data)

        store = self.get_nearby(radius='1').data['results'][0]
        self.assertEqual(store['barangay'], 'Sohoton')

    def test_own_store_and_public_shop_payloads_report_open_status(self):
        self.near_store.opening_time = '00:00:00'
        self.near_store.closing_time = '00:00:00'
        self.near_store.save(update_fields=['opening_time', 'closing_time'])

        self.client.force_authenticate(user=self.near_store.user)
        own = self.client.get('/api/sellers/me/')
        public = self.client.get(f'/api/sellers/{self.near_store.id}/')

        self.assertEqual(own.status_code, status.HTTP_200_OK)
        self.assertTrue(own.data['is_open'])
        self.assertEqual(public.status_code, status.HTTP_200_OK)
        self.assertTrue(public.data['is_open'])


class StorePrivacyTests(NearbyStoresTestCase):

    def test_nearby_stores_never_expose_buyer_delivery_coordinates(self):
        from orders.models import Order

        Order.objects.create(
            user=self.buyer,
            transaction_method=Order.TransactionMethod.DELIVERY,
            delivery_address='Secret drop-off',
            delivery_latitude=Decimal('10.950000'),
            delivery_longitude=Decimal('122.650000'),
        )

        self.as_buyer()
        response = self.get_nearby(radius='all')
        body = str(response.data)

        self.assertNotIn('delivery_latitude', body)
        self.assertNotIn('delivery_longitude', body)
        self.assertNotIn('Secret drop-off', body)
        self.assertNotIn('10.950000', body)

    def test_nearby_stores_do_not_leak_seller_verification_documents(self):
        response = self.get_nearby(radius='all')
        store = response.data['results'][0]

        for private_field in ('verification_document', 'id_or_permit_number',
                              'verification_doc_type', 'user', 'status'):
            self.assertNotIn(private_field, store)
