"""
Meet-up location tracking — backend behaviour and authorization.

Location is sensitive: these tests pin down who may read or write it, that
live sharing is only ever visible while the buyer has it switched on, and
that it ends with the order.
"""

from datetime import timedelta
from decimal import Decimal
from unittest import mock

from django.contrib.auth import get_user_model
from django.utils import timezone
from rest_framework import status
from rest_framework.test import APITestCase

from orders.models import MeetupLocation, Order, OrderItem
from sellers.models import SellerProfile

User = get_user_model()

# Barotac Nuevo, Iloilo.
STORE_LAT = Decimal('10.894000')
STORE_LON = Decimal('122.703400')
PIN = {'latitude': '10.900000', 'longitude': '122.703400', 'accuracy': 12.5}
LIVE = {'latitude': '10.897000', 'longitude': '122.703400', 'accuracy': 8}


def url(order, suffix=''):
    return f'/api/orders/{order.id}/meetup-location/{suffix}'


class MeetupLocationTestCase(APITestCase):
    """Two shops, two buyers, and one meet-up order between each pair."""

    def setUp(self):
        self.seller_a_user = User.objects.create_user(
            email='seller-a@meetup.test', password='TestPass123!', name='Seller A'
        )
        self.seller_a = SellerProfile.objects.create(
            user=self.seller_a_user, shop_name='Farm A', address='Barotac Nuevo',
            status=SellerProfile.Status.APPROVED,
            latitude=STORE_LAT, longitude=STORE_LON,
        )
        self.seller_b_user = User.objects.create_user(
            email='seller-b@meetup.test', password='TestPass123!', name='Seller B'
        )
        self.seller_b = SellerProfile.objects.create(
            user=self.seller_b_user, shop_name='Farm B', address='Dumangas',
            status=SellerProfile.Status.APPROVED,
        )
        self.buyer_a = User.objects.create_user(
            email='buyer-a@meetup.test', password='TestPass123!', name='Buyer A'
        )
        self.buyer_b = User.objects.create_user(
            email='buyer-b@meetup.test', password='TestPass123!', name='Buyer B'
        )

        self.order_a = self.make_order(self.buyer_a, self.seller_a)
        self.order_b = self.make_order(self.buyer_b, self.seller_b)

    # -- helpers -----------------------------------------------------------

    def make_order(self, buyer, seller, method=Order.TransactionMethod.MEET_UP,
                   order_status=Order.Status.TO_SHIP):
        order = Order.objects.create(
            user=buyer, transaction_method=method, status=order_status,
            subtotal=Decimal('100.00'), shipping_fee=Decimal('0.00'),
            total_amount=Decimal('100.00'),
        )
        OrderItem.objects.create(
            order=order, seller=seller, product_name='Tomatoes',
            quantity=Decimal('2'), price=Decimal('50.00'), unit='kg',
        )
        return order

    def as_user(self, user):
        self.client.force_authenticate(user=user)

    def confirm(self, order, share=False, user=None):
        self.as_user(user or order.user)
        return self.client.post(
            url(order, 'confirm/'), {**PIN, 'share_live_location': share}, format='json'
        )

    def share(self, order, enabled=True, user=None):
        self.as_user(user or order.user)
        return self.client.post(url(order, 'sharing/'), {'enabled': enabled}, format='json')

    def send_live(self, order, coords=LIVE, user=None):
        self.as_user(user or order.user)
        return self.client.post(url(order, 'live/'), coords, format='json')

    def start_live(self, order):
        self.assertEqual(self.confirm(order, share=True).status_code, status.HTTP_200_OK)
        self.assertEqual(self.send_live(order).status_code, status.HTTP_200_OK)


class BuyerFlowTests(MeetupLocationTestCase):

    def test_new_order_has_no_meetup_location(self):
        self.as_user(self.buyer_a)
        response = self.client.get(url(self.order_a))
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertFalse(response.data['buyer_ready'])
        self.assertIsNone(response.data['meetup_point'])
        self.assertIsNone(response.data['live_location'])
        self.assertFalse(response.data['location_sharing_enabled'])

    def test_confirm_marks_buyer_ready_and_stores_pin(self):
        response = self.confirm(self.order_a)
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        payload = response.data['meetup_location']
        self.assertTrue(payload['buyer_ready'])
        self.assertEqual(payload['meetup_point']['latitude'], '10.900000')
        self.assertEqual(payload['meetup_point']['accuracy'], 12.5)
        self.assertFalse(payload['location_sharing_enabled'])

        location = MeetupLocation.objects.get(order=self.order_a)
        self.assertEqual(location.buyer, self.buyer_a)
        self.assertTrue(location.meetup_location_confirmed)
        # Order statuses are not touched by the buyer's readiness.
        self.order_a.refresh_from_db()
        self.assertEqual(self.order_a.status, Order.Status.TO_SHIP)

    def test_live_updates_keep_only_latest_fix(self):
        self.start_live(self.order_a)
        moved = {'latitude': '10.898500', 'longitude': '122.704000', 'accuracy': 5}
        response = self.send_live(self.order_a, moved)
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        live = response.data['meetup_location']['live_location']
        self.assertEqual(live['latitude'], '10.898500')
        self.assertFalse(live['is_stale'])
        self.assertEqual(MeetupLocation.objects.filter(order=self.order_a).count(), 1)

    def test_live_update_refused_when_not_sharing(self):
        self.confirm(self.order_a, share=False)
        response = self.send_live(self.order_a)
        self.assertEqual(response.status_code, status.HTTP_409_CONFLICT)
        self.assertIsNone(MeetupLocation.objects.get(order=self.order_a).latitude)

    def test_stop_sharing_wipes_live_fix_but_keeps_meetup_point(self):
        self.start_live(self.order_a)
        response = self.share(self.order_a, enabled=False)
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        location = MeetupLocation.objects.get(order=self.order_a)
        self.assertFalse(location.location_sharing_enabled)
        self.assertIsNone(location.latitude)
        self.assertIsNone(location.location_updated_at)
        self.assertTrue(location.meetup_location_confirmed)
        self.assertIsNotNone(location.meetup_latitude)

    def test_sharing_can_start_without_confirming_a_pin(self):
        response = self.share(self.order_a, enabled=True)
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertTrue(response.data['meetup_location']['location_sharing_enabled'])
        self.assertFalse(response.data['meetup_location']['buyer_ready'])
        self.assertEqual(self.send_live(self.order_a).status_code, status.HTTP_200_OK)

    def test_invalid_coordinates_rejected(self):
        self.as_user(self.buyer_a)
        for body in (
            {'latitude': '91', 'longitude': '122.7'},
            {'latitude': '10.9', 'longitude': '-181'},
            {'latitude': '10.9'},
            {'latitude': 'abc', 'longitude': '122.7'},
            {'latitude': '10.9', 'longitude': '122.7', 'accuracy': -1},
        ):
            response = self.client.post(url(self.order_a, 'confirm/'), body, format='json')
            self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST, body)
        self.assertFalse(MeetupLocation.objects.filter(order=self.order_a).exists())

    def test_non_meetup_order_has_no_meetup_location(self):
        delivery = self.make_order(
            self.buyer_a, self.seller_a, method=Order.TransactionMethod.DELIVERY
        )
        self.as_user(self.buyer_a)
        self.assertEqual(self.client.get(url(delivery)).status_code, status.HTTP_404_NOT_FOUND)
        self.assertEqual(self.confirm(delivery).status_code, status.HTTP_404_NOT_FOUND)
        self.assertEqual(self.share(delivery).status_code, status.HTTP_404_NOT_FOUND)

    def test_existing_order_endpoints_unchanged(self):
        self.as_user(self.buyer_a)
        response = self.client.get(f'/api/orders/{self.order_a.id}/')
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        # The order payload itself carries no live location.
        self.assertNotIn('meetup_location', response.data)
        self.assertNotIn('live_location', response.data)


class SellerViewTests(MeetupLocationTestCase):

    def test_seller_sees_live_location_while_sharing(self):
        self.start_live(self.order_a)
        self.as_user(self.seller_a_user)
        response = self.client.get(url(self.order_a))
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual(response.data['viewer_role'], 'seller')
        self.assertTrue(response.data['location_sharing_enabled'])
        self.assertEqual(response.data['live_location']['latitude'], '10.897000')
        self.assertIsNotNone(response.data['live_location']['updated_at'])
        # ~0.33 km north of the store.
        self.assertAlmostEqual(response.data['distance_from_store_km'], 0.33, delta=0.02)

    def test_seller_sees_confirmed_point_but_no_live_location_when_not_sharing(self):
        self.confirm(self.order_a, share=False)
        self.as_user(self.seller_a_user)
        response = self.client.get(url(self.order_a))
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertTrue(response.data['buyer_ready'])
        self.assertIsNotNone(response.data['meetup_point'])
        self.assertIsNone(response.data['live_location'])

    def test_stale_fix_is_flagged(self):
        self.start_live(self.order_a)
        MeetupLocation.objects.filter(order=self.order_a).update(
            location_updated_at=timezone.now() - timedelta(minutes=10)
        )
        self.as_user(self.seller_a_user)
        live = self.client.get(url(self.order_a)).data['live_location']
        self.assertTrue(live['is_stale'])
        self.assertGreaterEqual(live['age_seconds'], 600)

    def test_seller_cannot_write_buyer_location(self):
        self.start_live(self.order_a)
        self.assertEqual(
            self.confirm(self.order_a, user=self.seller_a_user).status_code,
            status.HTTP_404_NOT_FOUND,
        )
        self.assertEqual(
            self.share(self.order_a, enabled=False, user=self.seller_a_user).status_code,
            status.HTTP_404_NOT_FOUND,
        )
        self.assertEqual(
            self.send_live(self.order_a, PIN, user=self.seller_a_user).status_code,
            status.HTTP_404_NOT_FOUND,
        )
        location = MeetupLocation.objects.get(order=self.order_a)
        self.assertTrue(location.location_sharing_enabled)
        self.assertEqual(str(location.latitude), '10.897000')


class AuthorizationTests(MeetupLocationTestCase):
    """The seven leakage cases from the feature spec, plus a few more."""

    def setUp(self):
        super().setUp()
        self.start_live(self.order_a)
        self.start_live(self.order_b)

    def assert_no_location(self, response, expected=status.HTTP_404_NOT_FOUND):
        self.assertEqual(response.status_code, expected)
        body = str(getattr(response, 'data', ''))
        self.assertNotIn('10.897', body)
        self.assertNotIn('10.9', body)

    def test_1_buyer_a_cannot_see_buyer_b_location(self):
        self.as_user(self.buyer_a)
        self.assert_no_location(self.client.get(url(self.order_b)))

    def test_2_seller_a_cannot_see_buyer_b_who_ordered_from_seller_b(self):
        self.as_user(self.seller_a_user)
        self.assert_no_location(self.client.get(url(self.order_b)))

    def test_3_seller_cannot_probe_other_order_ids(self):
        self.as_user(self.seller_b_user)
        self.assert_no_location(self.client.get(url(self.order_a)))
        for probe in (self.order_a.id + 1000, 0, 999999):
            response = self.client.get(f'/api/orders/{probe}/meetup-location/')
            self.assertEqual(response.status_code, status.HTTP_404_NOT_FOUND)

    def test_4_unauthenticated_requests_refused(self):
        self.client.force_authenticate(user=None)
        for method, suffix, body in (
            ('get', '', None),
            ('post', 'confirm/', PIN),
            ('post', 'sharing/', {'enabled': True}),
            ('post', 'live/', LIVE),
        ):
            response = getattr(self.client, method)(url(self.order_a, suffix), body, format='json')
            self.assert_no_location(response, status.HTTP_401_UNAUTHORIZED)

    def test_5_buyer_cannot_update_another_buyers_location(self):
        self.assert_no_location(self.send_live(self.order_b, PIN, user=self.buyer_a))
        self.assert_no_location(self.confirm(self.order_b, user=self.buyer_a))
        self.assert_no_location(self.share(self.order_b, enabled=False, user=self.buyer_a))
        location = MeetupLocation.objects.get(order=self.order_b)
        self.assertTrue(location.location_sharing_enabled)
        self.assertEqual(str(location.latitude), '10.897000')
        self.assertEqual(str(location.meetup_latitude), '10.900000')

    def test_6_buyer_cannot_modify_location_of_another_order(self):
        # Buyer A also has a second order from the other shop; writing to
        # order B (not theirs) by id must still fail, and order A is unaffected.
        self.make_order(self.buyer_a, self.seller_b)
        moved = {'latitude': '11.000000', 'longitude': '122.600000'}
        self.assert_no_location(self.send_live(self.order_b, moved, user=self.buyer_a))
        self.assertEqual(
            str(MeetupLocation.objects.get(order=self.order_b).latitude), '10.897000'
        )

    def test_7_sharing_disabled_hides_live_location_from_seller(self):
        self.share(self.order_a, enabled=False)
        self.as_user(self.seller_a_user)
        response = self.client.get(url(self.order_a))
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertFalse(response.data['location_sharing_enabled'])
        self.assertIsNone(response.data['live_location'])
        self.assertNotIn('10.897', str(response.data))

    def test_staff_get_no_special_access(self):
        staff = User.objects.create_user(
            email='staff@meetup.test', password='TestPass123!', name='Staff',
            is_staff=True,
        )
        self.as_user(staff)
        self.assert_no_location(self.client.get(url(self.order_a)))

    def test_seller_with_items_in_shared_order_only_sees_that_order(self):
        # A multi-shop order: seller B has an item in buyer A's order too.
        OrderItem.objects.create(
            order=self.order_a, seller=self.seller_b, product_name='Rice',
            quantity=Decimal('1'), price=Decimal('40.00'),
        )
        self.as_user(self.seller_b_user)
        self.assertEqual(self.client.get(url(self.order_a)).status_code, status.HTTP_200_OK)


class OrderEndTests(MeetupLocationTestCase):

    def setUp(self):
        super().setUp()
        self.start_live(self.order_a)

    def assert_sharing_ended(self):
        location = MeetupLocation.objects.get(order=self.order_a)
        self.assertFalse(location.location_sharing_enabled)
        self.assertIsNone(location.latitude)
        self.assertIsNone(location.location_updated_at)

        self.as_user(self.seller_a_user)
        response = self.client.get(url(self.order_a))
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertFalse(response.data['order_active'])
        self.assertIsNone(response.data['live_location'])
        self.assertIsNone(response.data['meetup_point'])

        # The buyer's app is told to stop sending.
        self.assertEqual(self.send_live(self.order_a).status_code, status.HTTP_409_CONFLICT)
        self.assertEqual(self.share(self.order_a).status_code, status.HTTP_409_CONFLICT)
        self.assertEqual(self.confirm(self.order_a).status_code, status.HTTP_409_CONFLICT)

    def test_completed_by_seller_stops_sharing(self):
        Order.objects.filter(pk=self.order_a.pk).update(status=Order.Status.TO_RECEIVE)
        self.as_user(self.seller_a_user)
        response = self.client.patch(
            f'/api/orders/seller/{self.order_a.id}/status/',
            {'status': Order.Status.COMPLETED}, format='json',
        )
        self.assertEqual(response.status_code, status.HTTP_200_OK, response.data)
        self.assert_sharing_ended()

    def test_received_by_buyer_stops_sharing(self):
        Order.objects.filter(pk=self.order_a.pk).update(status=Order.Status.TO_RECEIVE)
        self.as_user(self.buyer_a)
        response = self.client.post(f'/api/orders/{self.order_a.id}/receive/')
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assert_sharing_ended()

    def test_cancelled_order_stops_sharing(self):
        self.as_user(self.buyer_a)
        response = self.client.post(f'/api/orders/{self.order_a.id}/cancel/')
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assert_sharing_ended()

    def test_buyer_can_still_stop_sharing_after_order_ends(self):
        self.order_a.status = Order.Status.COMPLETED
        self.order_a.save()
        self.assertEqual(self.share(self.order_a, enabled=False).status_code, status.HTTP_200_OK)

    def test_sharing_expires_after_max_duration(self):
        later = timezone.now() + timedelta(
            seconds=MeetupLocation.MAX_SHARING_DURATION_SECONDS + 1
        )
        with mock.patch('django.utils.timezone.now', return_value=later):
            self.as_user(self.seller_a_user)
            response = self.client.get(url(self.order_a))
            self.assertFalse(response.data['location_sharing_enabled'])
            self.assertIsNone(response.data['live_location'])
            self.assertEqual(self.send_live(self.order_a).status_code, status.HTTP_409_CONFLICT)
        location = MeetupLocation.objects.get(order=self.order_a)
        self.assertFalse(location.location_sharing_enabled)
        self.assertIsNone(location.latitude)
