"""
Pro gating for the map features.

Free sellers must not reach any store-location write path, even by calling the
API directly, and only Pro sellers' stores are listed. Buyers on any plan can
browse the Nearby Stores map. Lapsed sellers keep their store data — it simply
stops being listed and stops being editable until they renew.
"""

from datetime import timedelta
from decimal import Decimal

from django.contrib.auth import get_user_model
from django.utils import timezone
from rest_framework import status
from rest_framework.test import APITestCase

from sellers.models import SellerProfile
from subscriptions.models import SellerSubscription
from subscriptions.services import user_has_active_pro_subscription

User = get_user_model()

NEARBY_URL = '/api/sellers/nearby/'
BUYER_LAT = '10.894000'
BUYER_LON = '122.703400'


def make_pro(user, days=30, plan=SellerSubscription.PlanId.PRO):
    """Gives ``user`` an active paid plan, reusing the real upgrade path."""
    subscription, _ = SellerSubscription.objects.get_or_create(user=user)
    subscription.upgrade_to(plan, days=days)
    _drop_cached_subscription(user)
    return subscription


def _drop_cached_subscription(user):
    """
    Clears the user instance's cached ``subscription`` relation.

    In production every request rebuilds ``request.user`` from the token, so it
    always reads the current row. Tests reuse one Python object across
    requests, so the cache has to be dropped explicitly to match.
    """
    user._state.fields_cache.pop('subscription', None)


class ProMapAccessTestCase(APITestCase):

    def setUp(self):
        self.free_buyer = User.objects.create_user(
            email='free@pro.test', password='TestPass123!', name='Free Buyer'
        )
        self.pro_buyer = User.objects.create_user(
            email='pro@pro.test', password='TestPass123!', name='Pro Buyer'
        )
        make_pro(self.pro_buyer)

        self.free_seller_user = User.objects.create_user(
            email='freeseller@pro.test', password='TestPass123!', name='Free Seller'
        )
        self.free_seller = SellerProfile.objects.create(
            user=self.free_seller_user,
            shop_name='Free Seller Farm',
            address='Iloilo',
            status=SellerProfile.Status.APPROVED,
            latitude=Decimal(BUYER_LAT),
            longitude=Decimal(BUYER_LON),
        )

        self.pro_seller_user = User.objects.create_user(
            email='proseller@pro.test', password='TestPass123!', name='Pro Seller'
        )
        make_pro(self.pro_seller_user)
        self.pro_seller = SellerProfile.objects.create(
            user=self.pro_seller_user,
            shop_name='Pro Seller Farm',
            address='Barotac Nuevo, Iloilo',
            status=SellerProfile.Status.APPROVED,
            latitude=Decimal(BUYER_LAT),
            longitude=Decimal(BUYER_LON),
        )

    def as_user(self, user):
        self.client.force_authenticate(user=user)

    def get_nearby(self, **params):
        query = {'latitude': BUYER_LAT, 'longitude': BUYER_LON, 'radius': 'all'}
        query.update(params)
        return self.client.get(NEARBY_URL, query)

    def store_names(self, response):
        return [row['store_name'] for row in response.data['results']]


class ProHelperTests(ProMapAccessTestCase):

    def test_user_without_a_subscription_is_not_pro(self):
        self.assertFalse(user_has_active_pro_subscription(self.free_buyer))

    def test_active_pro_plan_is_pro(self):
        self.assertTrue(user_has_active_pro_subscription(self.pro_buyer))

    def test_premium_counts_as_pro(self):
        user = User.objects.create_user(
            email='premium@pro.test', password='TestPass123!', name='Premium'
        )
        make_pro(user, plan=SellerSubscription.PlanId.PREMIUM)

        self.assertTrue(user_has_active_pro_subscription(user))

    def test_free_plan_is_not_pro(self):
        subscription, _ = SellerSubscription.objects.get_or_create(user=self.free_buyer)
        subscription.upgrade_to(SellerSubscription.PlanId.FREE)

        self.assertFalse(user_has_active_pro_subscription(self.free_buyer))

    def test_lapsed_plan_is_not_pro_even_before_the_status_is_rewritten(self):
        subscription = make_pro(self.pro_buyer)
        # Back-date the expiry without touching status, as a real lapse does.
        SellerSubscription.objects.filter(pk=subscription.pk).update(
            end_date=timezone.now() - timedelta(days=1)
        )
        self.pro_buyer.refresh_from_db()

        self.assertFalse(user_has_active_pro_subscription(self.pro_buyer))

    def test_cancelled_plan_is_not_pro(self):
        subscription = make_pro(self.pro_buyer)
        subscription.status = SellerSubscription.Status.CANCELLED
        subscription.save(update_fields=['status'])
        self.pro_buyer.refresh_from_db()

        self.assertFalse(user_has_active_pro_subscription(self.pro_buyer))

    def test_anonymous_user_is_not_pro(self):
        from django.contrib.auth.models import AnonymousUser

        self.assertFalse(user_has_active_pro_subscription(AnonymousUser()))


class NearbyStoresBuyerAccessTests(ProMapAccessTestCase):
    """
    Discovering stores is open to every signed-in buyer. Only putting a store
    on the map is a Pro (seller) feature.
    """

    def test_free_buyer_gets_the_map(self):
        self.as_user(self.free_buyer)
        response = self.get_nearby()

        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertIn('Pro Seller Farm', self.store_names(response))

    def test_anonymous_visitor_is_refused(self):
        response = self.get_nearby()

        self.assertIn(
            response.status_code,
            (status.HTTP_401_UNAUTHORIZED, status.HTTP_403_FORBIDDEN),
        )

    def test_pro_buyer_gets_the_map(self):
        self.as_user(self.pro_buyer)
        response = self.get_nearby()

        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertIn('Pro Seller Farm', self.store_names(response))

    def test_buyer_losing_pro_keeps_the_map(self):
        self.pro_buyer.subscription.upgrade_to(SellerSubscription.PlanId.FREE)
        _drop_cached_subscription(self.pro_buyer)
        self.as_user(self.pro_buyer)

        self.assertEqual(self.get_nearby().status_code, status.HTTP_200_OK)


class StoreVisibilityByPlanTests(ProMapAccessTestCase):

    def test_free_sellers_store_is_not_listed(self):
        self.as_user(self.pro_buyer)
        response = self.get_nearby()

        self.assertNotIn('Free Seller Farm', self.store_names(response))
        self.assertIn('Pro Seller Farm', self.store_names(response))

    def test_lapsed_sellers_store_is_hidden_but_not_deleted(self):
        self.pro_seller_user.subscription.upgrade_to(SellerSubscription.PlanId.FREE)
        _drop_cached_subscription(self.pro_seller_user)

        self.as_user(self.pro_buyer)
        response = self.get_nearby()

        self.assertNotIn('Pro Seller Farm', self.store_names(response))

        # The row and its coordinates survive untouched.
        self.pro_seller.refresh_from_db()
        self.assertEqual(self.pro_seller.latitude, Decimal(BUYER_LAT))
        self.assertTrue(self.pro_seller.has_map_location)

    def test_renewed_seller_reappears_on_the_map(self):
        self.pro_seller_user.subscription.upgrade_to(SellerSubscription.PlanId.FREE)
        _drop_cached_subscription(self.pro_seller_user)
        self.as_user(self.pro_buyer)
        self.assertNotIn('Pro Seller Farm', self.store_names(self.get_nearby()))

        make_pro(self.pro_seller_user)

        self.assertIn('Pro Seller Farm', self.store_names(self.get_nearby()))


class StoreWriteProAccessTests(ProMapAccessTestCase):

    def location_payload(self):
        return {
            'address': 'Brgy. Sohoton, Barotac Nuevo, Iloilo',
            'latitude': '10.900000',
            'longitude': '122.710000',
        }

    def test_free_seller_cannot_save_a_store_location(self):
        self.as_user(self.free_seller_user)
        response = self.client.put(
            f'/api/sellers/{self.free_seller.id}/location/',
            self.location_payload(),
            format='json',
        )

        self.assertEqual(response.status_code, status.HTTP_403_FORBIDDEN)
        self.free_seller.refresh_from_db()
        self.assertEqual(self.free_seller.latitude, Decimal(BUYER_LAT))

    def test_pro_seller_can_save_a_store_location(self):
        self.as_user(self.pro_seller_user)
        response = self.client.put(
            f'/api/sellers/{self.pro_seller.id}/location/',
            self.location_payload(),
            format='json',
        )

        self.assertEqual(response.status_code, status.HTTP_200_OK, response.data)
        self.pro_seller.refresh_from_db()
        self.assertEqual(self.pro_seller.latitude, Decimal('10.900000'))

    def test_pro_seller_can_remove_their_store_from_the_map(self):
        """
        Clearing the pin (both coordinates null) is how a seller soft-deactivates
        their store: it drops off Nearby Stores without losing the shop name,
        description, address or photo, and the seller can re-pin it later.
        """
        self.as_user(self.pro_seller_user)
        self.client.patch(
            '/api/sellers/me/', self.location_payload(), format='json',
        )
        self.pro_seller.refresh_from_db()
        self.assertTrue(self.pro_seller.has_map_location)

        response = self.client.patch(
            '/api/sellers/me/',
            {'latitude': None, 'longitude': None},
            format='json',
        )

        self.assertEqual(response.status_code, status.HTTP_200_OK, response.data)
        self.pro_seller.refresh_from_db()
        self.assertIsNone(self.pro_seller.latitude)
        self.assertIsNone(self.pro_seller.longitude)
        self.assertFalse(self.pro_seller.has_map_location)
        # The rest of the store survives the deactivation untouched.
        self.assertEqual(self.pro_seller.shop_name, 'Pro Seller Farm')

    def test_free_seller_cannot_write_coordinates_through_the_profile_endpoint(self):
        self.as_user(self.free_seller_user)
        response = self.client.patch(
            '/api/sellers/me/',
            {'latitude': '10.900000', 'longitude': '122.710000'},
            format='json',
        )

        self.assertEqual(response.status_code, status.HTTP_403_FORBIDDEN)
        self.free_seller.refresh_from_db()
        self.assertEqual(self.free_seller.latitude, Decimal(BUYER_LAT))

    def test_free_seller_can_still_edit_the_rest_of_their_profile(self):
        """The Pro lock is scoped to the store pin — nothing else regresses."""
        self.as_user(self.free_seller_user)
        response = self.client.patch(
            '/api/sellers/me/',
            {'description': 'Fresh produce', 'phone': '09171234567'},
            format='json',
        )

        self.assertEqual(response.status_code, status.HTTP_200_OK, response.data)
        self.free_seller.refresh_from_db()
        self.assertEqual(self.free_seller.description, 'Fresh produce')

    def test_lapsed_seller_cannot_edit_but_keeps_their_pin(self):
        self.pro_seller_user.subscription.upgrade_to(SellerSubscription.PlanId.FREE)
        _drop_cached_subscription(self.pro_seller_user)
        self.as_user(self.pro_seller_user)

        response = self.client.put(
            f'/api/sellers/{self.pro_seller.id}/location/',
            self.location_payload(),
            format='json',
        )

        self.assertEqual(response.status_code, status.HTTP_403_FORBIDDEN)
        self.pro_seller.refresh_from_db()
        self.assertEqual(self.pro_seller.latitude, Decimal(BUYER_LAT))

    def test_reading_a_store_location_stays_open_to_free_users(self):
        """Product and shop pages must keep working on the Free plan."""
        self.as_user(self.free_buyer)
        response = self.client.get(f'/api/sellers/{self.pro_seller.id}/location/')

        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertTrue(response.data['has_map_location'])


class FreePlanRegressionTests(ProMapAccessTestCase):
    """Everything a free account could do before must still work."""

    def test_free_buyer_can_browse_products(self):
        self.as_user(self.free_buyer)
        self.assertEqual(
            self.client.get('/api/products/').status_code, status.HTTP_200_OK
        )

    def test_free_buyer_can_view_seller_shops(self):
        self.as_user(self.free_buyer)
        self.assertEqual(
            self.client.get(f'/api/sellers/{self.pro_seller.id}/').status_code,
            status.HTTP_200_OK,
        )

    def test_free_buyer_can_list_their_orders(self):
        self.as_user(self.free_buyer)
        self.assertEqual(
            self.client.get('/api/orders/').status_code, status.HTTP_200_OK
        )

    def test_free_buyer_can_read_their_cart(self):
        self.as_user(self.free_buyer)
        self.assertEqual(
            self.client.get('/api/cart/').status_code, status.HTTP_200_OK
        )


class SubscriptionInProfilePayloadTests(ProMapAccessTestCase):

    def test_profile_reports_free_state(self):
        self.as_user(self.free_buyer)
        response = self.client.get('/api/users/me/')

        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertFalse(response.data['is_pro'])
        self.assertEqual(response.data['subscription']['plan'], 'free')

    def test_profile_reports_pro_state(self):
        self.as_user(self.pro_buyer)
        response = self.client.get('/api/users/me/')

        self.assertTrue(response.data['is_pro'])
        self.assertEqual(response.data['subscription']['plan'], 'pro')
        self.assertEqual(response.data['subscription']['status'], 'ACTIVE')

    def test_subscribing_does_not_flip_the_profile_flag_until_approved(self):
        """Submitting only queues a request; admin approval flips it, no logout needed."""
        self.as_user(self.free_buyer)
        self.assertFalse(self.client.get('/api/users/me/').data['is_pro'])

        subscribe = self.client.post(
            '/api/subscriptions/subscribe/', {'plan_id': 'pro'}, format='json'
        )
        self.assertEqual(subscribe.status_code, status.HTTP_201_CREATED)

        profile = self.client.get('/api/users/me/').data
        self.assertFalse(profile['is_pro'])
        self.assertEqual(profile['subscription']['status'], 'PENDING')

        admin = User.objects.create_superuser(
            email='admin@pro.test', password='TestPass123!', name='Admin'
        )
        self.as_user(admin)
        request_id = subscribe.data['request']['id']
        self.assertEqual(
            self.client.post(f'/api/admin/subscriptions/{request_id}/approve/').status_code,
            status.HTTP_200_OK,
        )
        _drop_cached_subscription(self.free_buyer)

        self.as_user(self.free_buyer)
        self.assertTrue(self.client.get('/api/users/me/').data['is_pro'])
