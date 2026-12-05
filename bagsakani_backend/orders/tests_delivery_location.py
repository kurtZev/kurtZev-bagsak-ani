"""
Geolocation & interactive map delivery — backend behaviour.

Covers seller farm coordinates, buyer drop-off coordinates, the authorization
boundaries around them, coordinate validation, distance calculation, and the
backward compatibility of records created before the feature existed.
"""

from decimal import Decimal

from django.contrib.auth import get_user_model
from rest_framework import status
from rest_framework.test import APITestCase

from orders.models import Order
from products.models import Category, Product
from sellers.models import SellerProfile
from subscriptions.models import SellerSubscription

User = get_user_model()

# Barotac Nuevo, Iloilo — the marketplace's home municipality.
FARM_LAT = Decimal('10.894000')
FARM_LON = Decimal('122.703400')
# Roughly 8 km north of the farm.
DROP_OFF_LAT = '10.966000'
DROP_OFF_LON = '122.703400'


class GeolocationTestCase(APITestCase):
    """A delivery-capable seller, one product, and a buyer."""

    def setUp(self):
        self.seller_user = User.objects.create_user(
            email='farm@geo.test', password='TestPass123!', name='Geo Farmer'
        )
        # Saving a farm pin is a Pro feature; the gating itself is covered by
        # subscriptions.tests_pro_map_access.
        seller_subscription, _ = SellerSubscription.objects.get_or_create(
            user=self.seller_user
        )
        seller_subscription.upgrade_to(SellerSubscription.PlanId.PRO)
        self.seller_user._state.fields_cache.pop('subscription', None)
        self.seller = SellerProfile.objects.create(
            user=self.seller_user,
            shop_name='Geo Farm',
            address='Barotac Nuevo, Iloilo',
            status=SellerProfile.Status.APPROVED,
            delivery_enabled=True,
        )
        self.buyer = User.objects.create_user(
            email='buyer@geo.test', password='TestPass123!', name='Geo Buyer'
        )
        self.other_user = User.objects.create_user(
            email='stranger@geo.test', password='TestPass123!', name='Stranger'
        )

        self.category = Category.objects.create(name='Vegetables')
        self.product = Product.objects.create(
            name='Geo Tomatoes',
            seller=self.seller,
            category=self.category,
            price=Decimal('50.00'),
            quantity=Decimal('100.00'),
            unit='kg',
            is_available=True,
        )

    # -- helpers -----------------------------------------------------------

    def as_user(self, user):
        self.client.force_authenticate(user=user)

    def as_guest(self):
        self.client.force_authenticate(user=None)

    def pin_farm(self):
        self.seller.latitude = FARM_LAT
        self.seller.longitude = FARM_LON
        self.seller.save(update_fields=['latitude', 'longitude'])

    def delivery_payload(self, **overrides):
        payload = {
            'payment_method': 'COD',
            'transaction_method': Order.TransactionMethod.DELIVERY,
            'recipient_name': 'Geo Buyer',
            'recipient_phone': '09170000000',
            'delivery_address': 'Barotac Nuevo, Iloilo',
            'delivery_latitude': DROP_OFF_LAT,
            'delivery_longitude': DROP_OFF_LON,
            'items': [{'product_id': self.product.id, 'quantity': '2.00'}],
        }
        payload.update(overrides)
        return payload

    def place_delivery_order(self, **overrides):
        self.as_user(self.buyer)
        response = self.client.post(
            '/api/orders/', self.delivery_payload(**overrides), format='json'
        )
        self.assertEqual(response.status_code, status.HTTP_201_CREATED, response.data)
        return Order.objects.get(id=response.data['order']['id'])


class SellerFarmLocationTests(GeolocationTestCase):

    def test_seller_can_save_farm_location(self):
        self.as_user(self.seller_user)
        response = self.client.put(
            f'/api/sellers/{self.seller.id}/location/',
            {
                'address': 'Brgy. Sohoton, Barotac Nuevo, Iloilo',
                'latitude': '10.894000',
                'longitude': '122.703400',
            },
            format='json',
        )

        self.assertEqual(response.status_code, status.HTTP_200_OK, response.data)
        self.seller.refresh_from_db()
        self.assertEqual(self.seller.latitude, FARM_LAT)
        self.assertEqual(self.seller.longitude, FARM_LON)
        self.assertTrue(self.seller.has_map_location)

    def test_seller_can_change_farm_location(self):
        self.pin_farm()
        self.as_user(self.seller_user)
        response = self.client.put(
            f'/api/sellers/{self.seller.id}/location/',
            {
                'address': 'Dumangas, Iloilo',
                'latitude': '10.828600',
                'longitude': '122.712100',
            },
            format='json',
        )

        self.assertEqual(response.status_code, status.HTTP_200_OK, response.data)
        self.seller.refresh_from_db()
        self.assertEqual(self.seller.latitude, Decimal('10.828600'))
        self.assertEqual(self.seller.address, 'Dumangas, Iloilo')

    def test_buyer_can_view_farm_location_of_approved_shop(self):
        self.pin_farm()
        self.as_user(self.buyer)
        response = self.client.get(f'/api/sellers/{self.seller.id}/location/')

        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual(response.data['shop_name'], 'Geo Farm')
        self.assertEqual(Decimal(response.data['latitude']), FARM_LAT)
        self.assertTrue(response.data['has_map_location'])

    def test_farm_location_exposes_only_marketplace_details(self):
        """The public location payload must not leak seller contact details."""
        self.pin_farm()
        self.as_guest()
        response = self.client.get(f'/api/sellers/{self.seller.id}/location/')

        self.assertEqual(response.status_code, status.HTTP_200_OK)
        for private_field in ('phone', 'user', 'verification_document', 'id_or_permit_number'):
            self.assertNotIn(private_field, response.data)

    def test_seller_without_location_still_loads(self):
        self.as_user(self.buyer)
        response = self.client.get(f'/api/sellers/{self.seller.id}/location/')

        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertIsNone(response.data['latitude'])
        self.assertIsNone(response.data['longitude'])
        self.assertFalse(response.data['has_map_location'])

    def test_another_user_cannot_write_someone_elses_farm_location(self):
        self.as_user(self.other_user)
        response = self.client.put(
            f'/api/sellers/{self.seller.id}/location/',
            {'latitude': '10.0', 'longitude': '122.0'},
            format='json',
        )

        self.assertEqual(response.status_code, status.HTTP_403_FORBIDDEN)
        self.seller.refresh_from_db()
        self.assertIsNone(self.seller.latitude)

    def test_out_of_range_coordinates_are_rejected(self):
        self.as_user(self.seller_user)
        response = self.client.put(
            f'/api/sellers/{self.seller.id}/location/',
            {'latitude': '95.0', 'longitude': '122.7'},
            format='json',
        )

        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)
        self.seller.refresh_from_db()
        self.assertIsNone(self.seller.latitude)

    def test_half_a_coordinate_pair_is_rejected(self):
        self.as_user(self.seller_user)
        response = self.client.put(
            f'/api/sellers/{self.seller.id}/location/',
            {'latitude': '10.894'},
            format='json',
        )

        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)

    def test_farm_coordinates_are_returned_on_the_public_shop(self):
        self.pin_farm()
        self.as_guest()
        response = self.client.get(f'/api/sellers/{self.seller.id}/')

        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual(Decimal(response.data['latitude']), FARM_LAT)


class BuyerDeliveryLocationTests(GeolocationTestCase):

    def test_order_stores_coordinates_and_instructions(self):
        order = self.place_delivery_order(
            delivery_instructions='Blue gate beside the sari-sari store.'
        )

        self.assertEqual(order.delivery_latitude, Decimal(DROP_OFF_LAT))
        self.assertEqual(order.delivery_longitude, Decimal(DROP_OFF_LON))
        self.assertEqual(
            order.delivery_notes, 'Blue gate beside the sari-sari store.'
        )
        self.assertTrue(order.has_delivery_location)

    def test_checkout_is_blocked_without_a_selected_location(self):
        self.as_user(self.buyer)
        payload = self.delivery_payload()
        payload.pop('delivery_latitude')
        payload.pop('delivery_longitude')

        response = self.client.post('/api/orders/', payload, format='json')

        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)
        self.assertIn('delivery_latitude', response.data)
        self.assertEqual(Order.objects.count(), 0)

    def test_invalid_coordinates_are_rejected_at_checkout(self):
        self.as_user(self.buyer)
        response = self.client.post(
            '/api/orders/',
            self.delivery_payload(delivery_longitude='250.0'),
            format='json',
        )

        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)
        self.assertEqual(Order.objects.count(), 0)

    def test_buyer_can_read_back_saved_delivery_location(self):
        order = self.place_delivery_order()
        self.as_user(self.buyer)
        response = self.client.get(f'/api/orders/{order.id}/delivery-location/')

        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual(Decimal(response.data['delivery_latitude']), Decimal(DROP_OFF_LAT))
        self.assertTrue(response.data['has_delivery_location'])

    def test_buyer_can_change_delivery_location(self):
        order = self.place_delivery_order()
        self.as_user(self.buyer)
        response = self.client.patch(
            f'/api/orders/{order.id}/delivery-location/',
            {
                'delivery_address': 'Dumangas, Iloilo',
                'delivery_latitude': '10.828600',
                'delivery_longitude': '122.712100',
                'delivery_instructions': 'Second house after the bridge.',
            },
            format='json',
        )

        self.assertEqual(response.status_code, status.HTTP_200_OK, response.data)
        order.refresh_from_db()
        self.assertEqual(order.delivery_latitude, Decimal('10.828600'))
        self.assertEqual(order.delivery_notes, 'Second house after the bridge.')

    def test_delivery_location_cannot_be_cleared(self):
        order = self.place_delivery_order()
        self.as_user(self.buyer)
        response = self.client.patch(
            f'/api/orders/{order.id}/delivery-location/',
            {'delivery_latitude': None, 'delivery_longitude': None},
            format='json',
        )

        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)
        order.refresh_from_db()
        self.assertTrue(order.has_delivery_location)

    def test_completed_order_location_is_frozen(self):
        order = self.place_delivery_order()
        order.status = Order.Status.COMPLETED
        order.save(update_fields=['status'])

        self.as_user(self.buyer)
        response = self.client.patch(
            f'/api/orders/{order.id}/delivery-location/',
            {'delivery_latitude': '10.0', 'delivery_longitude': '122.0'},
            format='json',
        )

        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)


class DeliveryLocationAuthorizationTests(GeolocationTestCase):

    def test_seller_fulfilling_the_order_can_view_the_drop_off(self):
        order = self.place_delivery_order(
            delivery_instructions='Blue gate beside the sari-sari store.'
        )
        self.as_user(self.seller_user)
        response = self.client.get(f'/api/orders/{order.id}/delivery-location/')

        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual(Decimal(response.data['delivery_latitude']), Decimal(DROP_OFF_LAT))
        self.assertEqual(
            response.data['delivery_instructions'],
            'Blue gate beside the sari-sari store.',
        )

    def test_seller_cannot_move_the_buyers_pin(self):
        order = self.place_delivery_order()
        self.as_user(self.seller_user)
        response = self.client.patch(
            f'/api/orders/{order.id}/delivery-location/',
            {'delivery_latitude': '11.0', 'delivery_longitude': '122.0'},
            format='json',
        )

        self.assertEqual(response.status_code, status.HTTP_404_NOT_FOUND)
        order.refresh_from_db()
        self.assertEqual(order.delivery_latitude, Decimal(DROP_OFF_LAT))

    def test_unrelated_user_cannot_read_the_drop_off(self):
        order = self.place_delivery_order()
        self.as_user(self.other_user)
        response = self.client.get(f'/api/orders/{order.id}/delivery-location/')

        self.assertEqual(response.status_code, status.HTTP_404_NOT_FOUND)

    def test_anonymous_user_cannot_read_the_drop_off(self):
        order = self.place_delivery_order()
        self.as_guest()
        response = self.client.get(f'/api/orders/{order.id}/delivery-location/')

        self.assertIn(
            response.status_code,
            (status.HTTP_401_UNAUTHORIZED, status.HTTP_403_FORBIDDEN),
        )

    def test_buyer_coordinates_are_not_exposed_on_the_product_page(self):
        self.pin_farm()
        self.place_delivery_order()
        self.as_guest()
        response = self.client.get(f'/api/products/{self.product.id}/')

        self.assertEqual(response.status_code, status.HTTP_200_OK)
        body = str(response.data)
        self.assertNotIn('delivery_latitude', body)
        self.assertNotIn(DROP_OFF_LAT, body)


class DeliveryDistanceTests(GeolocationTestCase):

    def test_distance_is_calculated_between_farm_and_drop_off(self):
        self.pin_farm()
        order = self.place_delivery_order()

        self.as_user(self.buyer)
        response = self.client.get(f'/api/orders/{order.id}/')

        self.assertEqual(response.status_code, status.HTTP_200_OK)
        distance = response.data['estimated_distance_km']
        self.assertIsNotNone(distance)
        # ~0.072 degrees of latitude ≈ 8 km.
        self.assertAlmostEqual(float(distance), 8.0, delta=0.5)
        self.assertAlmostEqual(
            float(response.data['items'][0]['distance_km']), 8.0, delta=0.5
        )

    def test_distance_is_none_when_the_farm_has_no_pin(self):
        order = self.place_delivery_order()
        self.as_user(self.buyer)
        response = self.client.get(f'/api/orders/{order.id}/')

        self.assertIsNone(response.data['estimated_distance_km'])
        self.assertIsNone(response.data['items'][0]['distance_km'])

    def test_distance_is_none_for_a_meet_up_order(self):
        self.pin_farm()
        self.as_user(self.buyer)
        response = self.client.post(
            '/api/orders/',
            {
                'payment_method': 'COD',
                'transaction_method': Order.TransactionMethod.MEET_UP,
                'items': [{'product_id': self.product.id, 'quantity': '1.00'}],
            },
            format='json',
        )

        self.assertEqual(response.status_code, status.HTTP_201_CREATED, response.data)
        self.assertIsNone(response.data['order']['estimated_distance_km'])


class BackwardCompatibilityTests(GeolocationTestCase):

    def test_existing_order_without_coordinates_still_loads(self):
        order = Order.objects.create(
            user=self.buyer,
            transaction_method=Order.TransactionMethod.DELIVERY,
            delivery_address='Barotac Nuevo, Iloilo',
            subtotal=Decimal('100.00'),
            shipping_fee=Decimal('45.00'),
            total_amount=Decimal('145.00'),
        )

        self.as_user(self.buyer)
        response = self.client.get(f'/api/orders/{order.id}/')

        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertIsNone(response.data['delivery_latitude'])
        self.assertFalse(response.data['has_delivery_location'])
        self.assertIsNone(response.data['estimated_distance_km'])

    def test_seller_without_coordinates_can_still_be_updated(self):
        self.as_user(self.seller_user)
        response = self.client.patch(
            '/api/sellers/me/', {'description': 'Fresh produce'}, format='json'
        )

        self.assertEqual(response.status_code, status.HTTP_200_OK, response.data)
        self.seller.refresh_from_db()
        self.assertIsNone(self.seller.latitude)
        self.assertEqual(self.seller.description, 'Fresh produce')
