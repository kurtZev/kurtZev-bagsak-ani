"""
One account, two roles: buyer data and seller/store data stay separate.

"Juan" shops as a buyer (saved address, recent GPS location, orders) and also
runs a store (store name, store address, store pin, products). Saving either
side through the real API must never change the other side, buyer delivery
details must live only on the order, and only the sellers on that order may
read them.
"""

from decimal import Decimal

from django.contrib.auth import get_user_model
from rest_framework import status
from rest_framework.test import APITestCase

from accounts.models import BuyerLocation
from addresses.models import Address
from orders.models import Order
from products.models import Category, Product
from sellers.models import SellerProfile
from subscriptions.models import SellerSubscription

User = get_user_model()


def make_pro(user):
    subscription, _ = SellerSubscription.objects.get_or_create(user=user)
    subscription.upgrade_to(SellerSubscription.PlanId.PRO)
    user._state.fields_cache.pop('subscription', None)


class RoleSeparationTestCase(APITestCase):

    def setUp(self):
        # JUAN — one account, both roles.
        self.juan = User.objects.create_user(
            email='juan@roles.test', password='TestPass123!',
            name='Juan Dela Cruz', phone='09170000001',
        )
        make_pro(self.juan)
        self.juan_store = SellerProfile.objects.create(
            user=self.juan,
            shop_name="Juan's Farm Store",
            address='Brgy. Y, Dumangas, Iloilo',
            barangay='Y',
            phone='09998887777',
            latitude=Decimal('10.828600'),
            longitude=Decimal('122.712100'),
            status=SellerProfile.Status.APPROVED,
            delivery_enabled=True,
        )
        self.juan_address = Address.objects.create(
            user=self.juan, full_name='Juan Dela Cruz', phone='09170000001',
            street='Purok 1', barangay='X', city='Barotac Nuevo',
            province='Iloilo', postal_code='5007',
            latitude=Decimal('10.894000'), longitude=Decimal('122.703400'),
            is_default=True,
        )
        BuyerLocation.objects.create(
            user=self.juan,
            latitude=Decimal('10.894100'), longitude=Decimal('122.703500'),
        )

        # MARIA — another seller Juan buys from.
        self.maria = User.objects.create_user(
            email='maria@roles.test', password='TestPass123!', name='Maria Santos'
        )
        make_pro(self.maria)
        self.maria_store = SellerProfile.objects.create(
            user=self.maria, shop_name="Maria's Gulayan",
            address='Brgy. Z, Banate, Iloilo',
            latitude=Decimal('11.001300'), longitude=Decimal('122.818600'),
            status=SellerProfile.Status.APPROVED, delivery_enabled=True,
        )
        category = Category.objects.create(name='Vegetables')
        self.maria_product = Product.objects.create(
            seller=self.maria_store, category=category, name='Pechay',
            price=Decimal('40.00'), quantity=Decimal('50'), is_available=True,
        )

        # PEDRO — an unrelated seller.
        self.pedro = User.objects.create_user(
            email='pedro@roles.test', password='TestPass123!', name='Pedro'
        )
        self.pedro_store = SellerProfile.objects.create(
            user=self.pedro, shop_name="Pedro's Store",
            status=SellerProfile.Status.APPROVED,
        )

    def as_user(self, user):
        self.client.force_authenticate(user=user)

    def snapshot_buyer(self):
        self.juan.refresh_from_db()
        address = Address.objects.get(pk=self.juan_address.pk)
        location = BuyerLocation.objects.get(user=self.juan)
        return {
            'name': self.juan.name,
            'phone': self.juan.phone,
            'profile_image': str(self.juan.profile_image or ''),
            'address': (address.street, address.barangay, address.city,
                        address.latitude, address.longitude, address.is_default),
            'location': (location.latitude, location.longitude),
        }

    def snapshot_store(self):
        store = SellerProfile.objects.get(pk=self.juan_store.pk)
        return {
            'shop_name': store.shop_name,
            'address': store.address,
            'barangay': store.barangay,
            'phone': store.phone,
            'shop_image': str(store.shop_image or ''),
            'pin': (store.latitude, store.longitude),
        }


class SellerSideChangesDoNotTouchBuyerData(RoleSeparationTestCase):

    def test_saving_the_store_leaves_buyer_data_unchanged(self):
        buyer_before = self.snapshot_buyer()

        self.as_user(self.juan)
        response = self.client.patch('/api/sellers/me/', {
            'shop_name': "Juan's Farm Store B",
            'address': 'Store Address B, Dumangas',
            'barangay': 'Bacay',
            'phone': '09112223333',
            'latitude': '10.830000',
            'longitude': '122.715000',
        }, format='json')
        self.assertEqual(response.status_code, status.HTTP_200_OK, response.data)

        self.assertEqual(self.snapshot_buyer(), buyer_before)
        store = self.snapshot_store()
        self.assertEqual(store['address'], 'Store Address B, Dumangas')
        self.assertEqual(store['pin'], (Decimal('10.830000'), Decimal('122.715000')))

    def test_store_payload_never_carries_buyer_details(self):
        self.as_user(self.juan)
        store = self.client.get('/api/sellers/me/').data

        self.assertEqual(store['address'], 'Brgy. Y, Dumangas, Iloilo')
        self.assertEqual(store['phone'], '09998887777')
        body = str(store)
        self.assertNotIn('Purok 1', body)          # buyer saved address
        self.assertNotIn('10.894100', body)        # buyer GPS location

    def test_empty_store_phone_does_not_inherit_the_personal_phone(self):
        self.as_user(self.juan)
        response = self.client.patch('/api/sellers/me/', {'phone': ''}, format='json')
        self.assertEqual(response.status_code, status.HTTP_200_OK, response.data)

        self.assertEqual(self.snapshot_store()['phone'], '')
        self.juan.refresh_from_db()
        self.assertEqual(self.juan.phone, '09170000001')


class BuyerSideChangesDoNotTouchStoreData(RoleSeparationTestCase):

    def test_buyer_gps_update_leaves_the_store_pin_unchanged(self):
        store_before = self.snapshot_store()

        self.as_user(self.juan)
        response = self.client.post('/api/users/location/', {
            'latitude': 10.950000, 'longitude': 122.650000,
        }, format='json')
        self.assertEqual(response.status_code, status.HTTP_200_OK, response.data)

        self.assertEqual(self.snapshot_store(), store_before)
        location = BuyerLocation.objects.get(user=self.juan)
        self.assertEqual(round(float(location.latitude), 4), 10.95)

    def test_buyer_address_edits_leave_the_store_unchanged(self):
        store_before = self.snapshot_store()

        self.as_user(self.juan)
        response = self.client.patch(f'/api/addresses/{self.juan_address.id}/', {
            'street': 'New Purok 9', 'barangay': 'Ilaya',
            'latitude': '10.900000', 'longitude': '122.710000',
        }, format='json')
        self.assertEqual(response.status_code, status.HTTP_200_OK, response.data)

        self.assertEqual(self.snapshot_store(), store_before)

    def test_account_profile_edits_leave_the_store_unchanged(self):
        store_before = self.snapshot_store()

        self.as_user(self.juan)
        response = self.client.patch('/api/users/me/', {
            'name': 'Juan D. Cruz', 'phone': '09175550000',
        }, format='json')
        self.assertIn(response.status_code, (status.HTTP_200_OK, status.HTTP_202_ACCEPTED))

        self.assertEqual(self.snapshot_store(), store_before)


class OrderDataStaysOnTheOrder(RoleSeparationTestCase):

    def place_order_as_juan(self):
        self.as_user(self.juan)
        response = self.client.post('/api/orders/', {
            'payment_method': 'COD',
            'transaction_method': Order.TransactionMethod.DELIVERY,
            'recipient_name': 'Juan Dela Cruz',
            'recipient_phone': '09170000001',
            'delivery_address': 'Barangay X, Barotac Nuevo',
            'delivery_latitude': '10.894000',
            'delivery_longitude': '122.703400',
            'delivery_instructions': 'Blue gate',
            'items': [{'product_id': self.maria_product.id, 'quantity': '2.00'}],
        }, format='json')
        self.assertEqual(response.status_code, status.HTTP_201_CREATED, response.data)
        return response.data['order']['id']

    def test_checkout_does_not_touch_either_store(self):
        juan_store_before = self.snapshot_store()
        maria_before = SellerProfile.objects.values(
            'address', 'latitude', 'longitude', 'phone'
        ).get(pk=self.maria_store.pk)

        self.place_order_as_juan()

        self.assertEqual(self.snapshot_store(), juan_store_before)
        self.assertEqual(
            SellerProfile.objects.values(
                'address', 'latitude', 'longitude', 'phone'
            ).get(pk=self.maria_store.pk),
            maria_before,
        )

    def test_the_order_seller_sees_the_buyers_fulfilment_details(self):
        order_id = self.place_order_as_juan()

        self.as_user(self.maria)
        listed = self.client.get('/api/orders/seller/')
        self.assertEqual(listed.status_code, status.HTTP_200_OK)
        rows = listed.data.get('results', listed.data) if isinstance(listed.data, dict) else listed.data
        self.assertIn(order_id, [row['id'] for row in rows])

        detail = self.client.get(f'/api/orders/{order_id}/')

        self.assertEqual(detail.status_code, status.HTTP_200_OK, detail.data)
        self.assertEqual(detail.data['delivery_address'], 'Barangay X, Barotac Nuevo')
        self.assertEqual(detail.data['recipient_name'], 'Juan Dela Cruz')
        self.assertEqual(detail.data['recipient_phone'], '09170000001')
        self.assertEqual(detail.data['delivery_instructions'], 'Blue gate')
        # The seller's own store address is not the delivery address.
        self.maria_store.refresh_from_db()
        self.assertEqual(self.maria_store.address, 'Brgy. Z, Banate, Iloilo')

    def test_an_unrelated_seller_cannot_read_the_order(self):
        order_id = self.place_order_as_juan()

        self.as_user(self.pedro)
        response = self.client.get(f'/api/orders/{order_id}/')

        self.assertEqual(response.status_code, status.HTTP_404_NOT_FOUND)


class RolePermissionBoundaries(RoleSeparationTestCase):

    def test_a_seller_cannot_edit_a_buyers_address(self):
        self.as_user(self.maria)
        response = self.client.patch(
            f'/api/addresses/{self.juan_address.id}/', {'street': 'Hijacked'},
            format='json',
        )
        self.assertEqual(response.status_code, status.HTTP_404_NOT_FOUND)
        self.juan_address.refresh_from_db()
        self.assertEqual(self.juan_address.street, 'Purok 1')

    def test_a_buyer_cannot_edit_someone_elses_store(self):
        self.as_user(self.pedro)
        response = self.client.put(
            f'/api/sellers/{self.juan_store.id}/location/',
            {'latitude': '10.0', 'longitude': '122.0'}, format='json',
        )
        self.assertEqual(response.status_code, status.HTTP_403_FORBIDDEN)
        self.assertEqual(self.snapshot_store()['pin'],
                         (Decimal('10.828600'), Decimal('122.712100')))

    def test_buyer_map_flags_the_accounts_own_store_among_other_stores(self):
        self.as_user(self.juan)
        response = self.client.get('/api/sellers/nearby/', {
            'latitude': '10.894100', 'longitude': '122.703500', 'radius': 'all',
        })
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        rows = {row['store_name']: row for row in response.data['results']}

        # A pin saved in Seller Mode is visible in Buyer Mode, marked as the
        # account's own store; every other store is not.
        self.assertTrue(rows["Juan's Farm Store"]['is_own_store'])
        self.assertFalse(rows["Maria's Gulayan"]['is_own_store'])
        # The buyer's own GPS position is used only to measure distance; it is
        # never echoed back as a store coordinate.
        self.assertNotIn('10.894100', str(response.data['results']))

    def test_seller_mode_store_endpoint_returns_only_the_accounts_own_store(self):
        self.as_user(self.juan)
        response = self.client.get('/api/sellers/me/')
        self.assertEqual(response.data['id'], self.juan_store.id)
