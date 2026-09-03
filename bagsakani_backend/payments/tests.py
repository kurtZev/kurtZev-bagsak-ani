from django.contrib.auth import get_user_model
from rest_framework.test import APITestCase
from rest_framework import status
from .models import PaymentMethod

User = get_user_model()


class PaymentMethodTests(APITestCase):
    def setUp(self):
        self.buyer1 = User.objects.create_user(
            email='buyer1@example.com',
            name='Buyer One',
            password='Password123!',
            role=User.Role.BUYER,
            is_verified=True,
        )
        self.buyer2 = User.objects.create_user(
            email='buyer2@example.com',
            name='Buyer Two',
            password='Password123!',
            role=User.Role.BUYER,
            is_verified=True,
        )
        self.url = '/api/payment-methods/'

    def test_unauthenticated_access_denied(self):
        """Unauthenticated requests must be rejected with 401 Unauthorized."""
        response = self.client.get(self.url)
        self.assertEqual(response.status_code, status.HTTP_401_UNAUTHORIZED)

        response = self.client.post(self.url, {'payment_type': 'COD', 'provider': 'COD', 'display_name': 'COD'})
        self.assertEqual(response.status_code, status.HTTP_401_UNAUTHORIZED)

    def test_create_payment_method_and_auto_default(self):
        """First payment method created for a user must automatically become default."""
        self.client.force_authenticate(user=self.buyer1)
        data = {
            'payment_type': 'COD',
            'provider': 'Cash on Delivery',
            'display_name': 'Cash on Delivery',
        }
        response = self.client.post(self.url, data, format='json')
        self.assertEqual(response.status_code, status.HTTP_201_CREATED)
        self.assertTrue(response.data['is_default'])
        self.assertEqual(response.data['provider'], 'Cash on Delivery')
        self.assertEqual(PaymentMethod.objects.filter(user=self.buyer1).count(), 1)

    def test_second_payment_method_not_default_by_default(self):
        """Second payment method created without is_default=True should not be default."""
        self.client.force_authenticate(user=self.buyer1)
        pm1 = PaymentMethod.objects.create(
            user=self.buyer1,
            payment_type='COD',
            provider='Cash on Delivery',
            display_name='Cash on Delivery',
            is_default=True,
        )

        data = {
            'payment_type': 'E_WALLET',
            'provider': 'GCash',
            'display_name': 'GCash (0917***4567)',
            'last_four': '4567',
        }
        response = self.client.post(self.url, data, format='json')
        self.assertEqual(response.status_code, status.HTTP_201_CREATED)
        self.assertFalse(response.data['is_default'])
        self.assertEqual(response.data['last_four'], '4567')

        pm1.refresh_from_db()
        self.assertTrue(pm1.is_default)

    def test_setting_new_default_unsets_previous_default(self):
        """Creating or patching a payment method as default unsets any previous default."""
        self.client.force_authenticate(user=self.buyer1)
        pm1 = PaymentMethod.objects.create(
            user=self.buyer1,
            payment_type='COD',
            provider='Cash on Delivery',
            display_name='Cash on Delivery',
            is_default=True,
        )
        pm2 = PaymentMethod.objects.create(
            user=self.buyer1,
            payment_type='E_WALLET',
            provider='GCash',
            display_name='GCash (0917***4567)',
            is_default=False,
        )

        # Patch pm2 to be default
        response = self.client.patch(f'{self.url}{pm2.id}/', {'is_default': True}, format='json')
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertTrue(response.data['is_default'])

        pm1.refresh_from_db()
        pm2.refresh_from_db()
        self.assertFalse(pm1.is_default)
        self.assertTrue(pm2.is_default)

    def test_deleting_default_payment_method_promotes_next(self):
        """Deleting the default payment method automatically promotes the remaining one."""
        self.client.force_authenticate(user=self.buyer1)
        pm1 = PaymentMethod.objects.create(
            user=self.buyer1,
            payment_type='COD',
            provider='Cash on Delivery',
            display_name='Cash on Delivery',
            is_default=True,
        )
        pm2 = PaymentMethod.objects.create(
            user=self.buyer1,
            payment_type='CARD',
            provider='Visa',
            display_name='Visa ending in 4242',
            last_four='4242',
            is_default=False,
        )

        response = self.client.delete(f'{self.url}{pm1.id}/')
        self.assertEqual(response.status_code, status.HTTP_204_NO_CONTENT)

        self.assertFalse(PaymentMethod.objects.filter(id=pm1.id).exists())
        pm2.refresh_from_db()
        self.assertTrue(pm2.is_default)

    def test_security_rejection_of_sensitive_card_fields(self):
        """Requests containing sensitive fields like card_number, cvv, pin must be rejected."""
        self.client.force_authenticate(user=self.buyer1)

        sensitive_payloads = [
            {'payment_type': 'CARD', 'provider': 'Visa', 'display_name': 'Visa', 'card_number': '4111111111111234'},
            {'payment_type': 'CARD', 'provider': 'Visa', 'display_name': 'Visa', 'cvv': '123'},
            {'payment_type': 'CARD', 'provider': 'Visa', 'display_name': 'Visa', 'pin': '1234'},
            {'payment_type': 'CARD', 'provider': 'Visa', 'display_name': 'Visa', 'password': 'secret'},
        ]

        for payload in sensitive_payloads:
            response = self.client.post(self.url, payload, format='json')
            self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)
            self.assertIn('security_error', response.data)

    def test_last_four_validation(self):
        """last_four must contain at most 4 numeric digits."""
        self.client.force_authenticate(user=self.buyer1)

        # More than 4 digits
        response = self.client.post(
            self.url,
            {'payment_type': 'CARD', 'provider': 'Visa', 'display_name': 'Visa', 'last_four': '12345'},
            format='json',
        )
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)

        # Non-numeric
        response = self.client.post(
            self.url,
            {'payment_type': 'CARD', 'provider': 'Visa', 'display_name': 'Visa', 'last_four': 'abcd'},
            format='json',
        )
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)

    def test_user_isolation(self):
        """Users can only view, update, or delete their own payment methods."""
        pm1 = PaymentMethod.objects.create(
            user=self.buyer1,
            payment_type='COD',
            provider='Cash on Delivery',
            display_name='Cash on Delivery',
            is_default=True,
        )
        pm2 = PaymentMethod.objects.create(
            user=self.buyer2,
            payment_type='E_WALLET',
            provider='GCash',
            display_name='GCash',
            is_default=True,
        )

        # Buyer 1 listing
        self.client.force_authenticate(user=self.buyer1)
        response = self.client.get(self.url)
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual(len(response.data), 1)
        self.assertEqual(response.data[0]['id'], pm1.id)

        # Buyer 1 attempting to access Buyer 2's payment method
        response = self.client.get(f'{self.url}{pm2.id}/')
        self.assertEqual(response.status_code, status.HTTP_404_NOT_FOUND)

        response = self.client.patch(f'{self.url}{pm2.id}/', {'display_name': 'Hacked'})
        self.assertEqual(response.status_code, status.HTTP_404_NOT_FOUND)

        response = self.client.delete(f'{self.url}{pm2.id}/')
        self.assertEqual(response.status_code, status.HTTP_404_NOT_FOUND)
