from django.contrib.auth import get_user_model
from rest_framework import status
from rest_framework.test import APITestCase
from rest_framework_simplejwt.tokens import RefreshToken

from accounts.models import User
from addresses.models import Address

User = get_user_model()


class AddressAPITestCase(APITestCase):
    """
    Test suite for buyer Address CRUD operations and single-default address integrity.
    """

    def setUp(self):
        # Create Buyer 1
        self.buyer1 = User.objects.create_user(
            email='buyer1@example.com',
            name='Maria Santos',
            password='TestPassword123!',
            role=User.Role.BUYER,
            is_verified=True
        )
        self.buyer1_token = str(RefreshToken.for_user(self.buyer1).access_token)

        # Create Buyer 2
        self.buyer2 = User.objects.create_user(
            email='buyer2@example.com',
            name='Juan Dela Cruz',
            password='TestPassword123!',
            role=User.Role.BUYER,
            is_verified=True
        )
        self.buyer2_token = str(RefreshToken.for_user(self.buyer2).access_token)

    def auth_buyer1(self):
        self.client.credentials(HTTP_AUTHORIZATION=f'Bearer {self.buyer1_token}')

    def auth_buyer2(self):
        self.client.credentials(HTTP_AUTHORIZATION=f'Bearer {self.buyer2_token}')

    # =========================================================================
    # 1. AUTHENTICATION RESTRICTIONS
    # =========================================================================

    def test_unauthenticated_address_access_fails(self):
        """All address endpoints reject unauthenticated requests with 401."""
        endpoints = [
            ('GET', '/api/addresses/'),
            ('POST', '/api/addresses/'),
            ('GET', '/api/addresses/1/'),
            ('PUT', '/api/addresses/1/'),
            ('PATCH', '/api/addresses/1/'),
            ('DELETE', '/api/addresses/1/'),
        ]
        for method, url in endpoints:
            if method == 'GET':
                response = self.client.get(url)
            elif method == 'POST':
                response = self.client.post(url, {
                    'full_name': 'Test',
                    'phone': '09171234567',
                    'street': 'Street',
                    'barangay': 'Barangay',
                    'city': 'City',
                    'province': 'Province',
                    'postal_code': '1234'
                })
            elif method == 'PUT':
                response = self.client.put(url, {'full_name': 'Updated'})
            elif method == 'PATCH':
                response = self.client.patch(url, {'full_name': 'Updated'})
            elif method == 'DELETE':
                response = self.client.delete(url)
            self.assertEqual(response.status_code, status.HTTP_401_UNAUTHORIZED, f"Failed on {method} {url}")

    # =========================================================================
    # 2. LIST & CREATE (GET /api/addresses/, POST /api/addresses/)
    # =========================================================================

    def test_get_empty_addresses_list(self):
        """Buyer retrieves empty list if no addresses created."""
        self.auth_buyer1()
        response = self.client.get('/api/addresses/')
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual(response.data, [])

    def test_create_first_address_automatically_becomes_default(self):
        """The first address created by a user automatically has is_default=True."""
        self.auth_buyer1()
        payload = {
            'full_name': 'Maria Santos',
            'phone': '09171234567',
            'street': '123 Session Road',
            'barangay': 'DPS Compound',
            'city': 'Baguio City',
            'province': 'Benguet',
            'postal_code': '2600',
            'is_default': False  # explicitly passing false
        }
        response = self.client.post('/api/addresses/', payload)
        self.assertEqual(response.status_code, status.HTTP_201_CREATED)
        self.assertEqual(response.data['full_name'], 'Maria Santos')
        self.assertEqual(response.data['city'], 'Baguio City')
        self.assertEqual(response.data['province'], 'Benguet')
        self.assertTrue(response.data['is_default'])

    def test_create_second_address_as_default_unsets_previous_default(self):
        """Setting a new address as default sets previous default address to False."""
        self.auth_buyer1()
        # Create address 1
        res1 = self.client.post('/api/addresses/', {
            'full_name': 'Maria Home',
            'phone': '09171234567',
            'street': '123 Session Road',
            'barangay': 'DPS Compound',
            'city': 'Baguio City',
            'province': 'Benguet',
            'postal_code': '2600',
            'is_default': True
        })
        addr1_id = res1.data['id']

        # Create address 2 with is_default=True
        res2 = self.client.post('/api/addresses/', {
            'full_name': 'Maria Office',
            'phone': '09187654321',
            'street': '456 Leonard Wood Rd',
            'barangay': 'Cabinet Hill',
            'city': 'Baguio City',
            'province': 'Benguet',
            'postal_code': '2600',
            'is_default': True
        })
        addr2_id = res2.data['id']

        self.assertEqual(res2.status_code, status.HTTP_201_CREATED)
        self.assertTrue(res2.data['is_default'])

        # Verify Address 1 is now is_default=False
        addr1 = Address.objects.get(id=addr1_id)
        self.assertFalse(addr1.is_default)

        # Verify Address 2 is is_default=True
        addr2 = Address.objects.get(id=addr2_id)
        self.assertTrue(addr2.is_default)

        # Verify only 1 default address exists for buyer1
        self.assertEqual(Address.objects.filter(user=self.buyer1, is_default=True).count(), 1)

    def test_create_address_missing_required_fields_fails(self):
        """Validation fails if required fields are missing or empty."""
        self.auth_buyer1()
        required_fields = ['full_name', 'phone', 'street', 'barangay', 'city', 'province', 'postal_code']
        base_payload = {
            'full_name': 'Maria Santos',
            'phone': '09171234567',
            'street': '123 Street',
            'barangay': 'Barangay 1',
            'city': 'City 1',
            'province': 'Province 1',
            'postal_code': '1234',
        }

        for field in required_fields:
            invalid_payload = base_payload.copy()
            invalid_payload[field] = ''
            response = self.client.post('/api/addresses/', invalid_payload)
            self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST, f"Field '{field}' should be required")

    # =========================================================================
    # 3. RETRIEVE, UPDATE, DELETE (GET, PUT, PATCH, DELETE /api/addresses/{id}/)
    # =========================================================================

    def test_get_address_detail_success(self):
        """Buyer retrieves specific address by ID."""
        self.auth_buyer1()
        res_create = self.client.post('/api/addresses/', {
            'full_name': 'Maria Santos',
            'phone': '09171234567',
            'street': '123 Session Road',
            'barangay': 'DPS Compound',
            'city': 'Baguio City',
            'province': 'Benguet',
            'postal_code': '2600',
        })
        addr_id = res_create.data['id']

        response = self.client.get(f'/api/addresses/{addr_id}/')
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual(response.data['id'], addr_id)
        self.assertEqual(response.data['city'], 'Baguio City')

    def test_get_other_user_address_fails(self):
        """Buyer cannot retrieve another buyer's address."""
        self.auth_buyer1()
        res_create = self.client.post('/api/addresses/', {
            'full_name': 'Maria Santos',
            'phone': '09171234567',
            'street': '123 Session Road',
            'barangay': 'DPS Compound',
            'city': 'Baguio City',
            'province': 'Benguet',
            'postal_code': '2600',
        })
        addr_id = res_create.data['id']

        # Buyer 2 tries to access Buyer 1's address
        self.auth_buyer2()
        response = self.client.get(f'/api/addresses/{addr_id}/')
        self.assertEqual(response.status_code, status.HTTP_404_NOT_FOUND)

    def test_patch_address_default_status(self):
        """Patching is_default=True switches default address."""
        self.auth_buyer1()
        # Add Address 1 (default)
        res1 = self.client.post('/api/addresses/', {
            'full_name': 'Address 1',
            'phone': '09171234567',
            'street': 'Street 1',
            'barangay': 'Barangay 1',
            'city': 'City 1',
            'province': 'Province 1',
            'postal_code': '1111',
        })
        addr1_id = res1.data['id']

        # Add Address 2 (non-default)
        res2 = self.client.post('/api/addresses/', {
            'full_name': 'Address 2',
            'phone': '09187654321',
            'street': 'Street 2',
            'barangay': 'Barangay 2',
            'city': 'City 2',
            'province': 'Province 2',
            'postal_code': '2222',
            'is_default': False
        })
        addr2_id = res2.data['id']

        # Patch Address 2 to be default
        patch_res = self.client.patch(f'/api/addresses/{addr2_id}/', {'is_default': True})
        self.assertEqual(patch_res.status_code, status.HTTP_200_OK)
        self.assertTrue(patch_res.data['is_default'])

        # Check in DB
        self.assertFalse(Address.objects.get(id=addr1_id).is_default)
        self.assertTrue(Address.objects.get(id=addr2_id).is_default)

    def test_patch_other_user_address_fails(self):
        """Buyer cannot modify another buyer's address."""
        self.auth_buyer1()
        res_create = self.client.post('/api/addresses/', {
            'full_name': 'Maria Santos',
            'phone': '09171234567',
            'street': '123 Session Road',
            'barangay': 'DPS Compound',
            'city': 'Baguio City',
            'province': 'Benguet',
            'postal_code': '2600',
        })
        addr_id = res_create.data['id']

        # Buyer 2 tries to patch
        self.auth_buyer2()
        response = self.client.patch(f'/api/addresses/{addr_id}/', {'full_name': 'Hacked Name'})
        self.assertEqual(response.status_code, status.HTTP_404_NOT_FOUND)

        # Value unchanged
        addr = Address.objects.get(id=addr_id)
        self.assertEqual(addr.full_name, 'Maria Santos')

    def test_delete_address_success(self):
        """Buyer deletes their address."""
        self.auth_buyer1()
        res_create = self.client.post('/api/addresses/', {
            'full_name': 'Maria Santos',
            'phone': '09171234567',
            'street': '123 Session Road',
            'barangay': 'DPS Compound',
            'city': 'Baguio City',
            'province': 'Benguet',
            'postal_code': '2600',
        })
        addr_id = res_create.data['id']

        response = self.client.delete(f'/api/addresses/{addr_id}/')
        self.assertEqual(response.status_code, status.HTTP_204_NO_CONTENT)
        self.assertFalse(Address.objects.filter(id=addr_id).exists())

    def test_delete_default_address_promotes_remaining_address(self):
        """Deleting default address automatically promotes the newest remaining address to default."""
        self.auth_buyer1()
        # Address 1
        res1 = self.client.post('/api/addresses/', {
            'full_name': 'Address 1',
            'phone': '09171234567',
            'street': 'Street 1',
            'barangay': 'Barangay 1',
            'city': 'City 1',
            'province': 'Province 1',
            'postal_code': '1111',
        })
        addr1_id = res1.data['id']

        # Address 2 (made default)
        res2 = self.client.post('/api/addresses/', {
            'full_name': 'Address 2',
            'phone': '09187654321',
            'street': 'Street 2',
            'barangay': 'Barangay 2',
            'city': 'City 2',
            'province': 'Province 2',
            'postal_code': '2222',
            'is_default': True
        })
        addr2_id = res2.data['id']

        # Delete Address 2 (default)
        self.client.delete(f'/api/addresses/{addr2_id}/')

        # Address 1 is promoted to default
        addr1 = Address.objects.get(id=addr1_id)
        self.assertTrue(addr1.is_default)

    def test_delete_other_user_address_fails(self):
        """Buyer cannot delete another buyer's address."""
        self.auth_buyer1()
        res_create = self.client.post('/api/addresses/', {
            'full_name': 'Maria Santos',
            'phone': '09171234567',
            'street': '123 Session Road',
            'barangay': 'DPS Compound',
            'city': 'Baguio City',
            'province': 'Benguet',
            'postal_code': '2600',
        })
        addr_id = res_create.data['id']

        # Buyer 2 tries to delete
        self.auth_buyer2()
        response = self.client.delete(f'/api/addresses/{addr_id}/')
        self.assertEqual(response.status_code, status.HTTP_404_NOT_FOUND)

        # Address still exists
        self.assertTrue(Address.objects.filter(id=addr_id).exists())
