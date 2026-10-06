"""
Security baseline: password hashing, authentication on protected endpoints,
object-level access (orders, chat, seller applications), private storage for
identity documents and receipts, and encryption at rest of the seller's
government ID / permit number.
"""
from decimal import Decimal
from importlib import import_module

from django.apps import apps as django_apps
from django.db import connection
from django.test import TestCase
from rest_framework import status
from rest_framework.test import APITestCase

from accounts.models import User
from chat.models import Conversation, Message
from config.storage_backends import SupabaseVerificationStorage, get_verification_storage
from orders.models import Order
from seller_verification.fields import _TOKEN_PREFIX, decrypt_value
from sellers.models import SellerProfile

PASSWORD = 'Str0ng!Pass'


def _user(email, **extra):
    return User.objects.create_user(email=email, password=PASSWORD, name=email.split('@')[0], **extra)


class PasswordStorageTests(TestCase):

    def test_plaintext_password_is_never_stored(self):
        user = _user('hash@sec.test')
        user.refresh_from_db()
        self.assertNotEqual(user.password, PASSWORD)
        self.assertNotIn(PASSWORD, user.password)
        self.assertTrue(user.password.split('$', 1)[0])  # "<algorithm>$..."
        self.assertTrue(user.check_password(PASSWORD))

    def test_profile_response_has_no_password_or_hash(self):
        user = _user('me@sec.test')
        self.client.force_login(user)
        response = self.client.get('/api/users/me/')
        self.assertEqual(response.status_code, 200)
        body = response.content.decode()
        self.assertNotIn('"password"', body)
        self.assertNotIn(user.password, body)


class AnonymousAccessTests(APITestCase):

    PROTECTED = (
        '/api/users/me/',
        '/api/orders/',
        '/api/orders/seller/',
        '/api/chat/conversations/',
        '/api/sellers/me/',
        '/api/seller-verification/status/',
        '/api/addresses/',
        '/api/payment-methods/',
        '/api/notifications/',
        '/api/admin/sellers/applications/',
    )

    def test_protected_endpoints_refuse_anonymous_requests(self):
        for url in self.PROTECTED:
            with self.subTest(url=url):
                response = self.client.get(url)
                self.assertIn(response.status_code, (status.HTTP_401_UNAUTHORIZED, status.HTTP_403_FORBIDDEN))

    def test_invalid_bearer_token_is_refused(self):
        self.client.credentials(HTTP_AUTHORIZATION='Bearer not-a-real-token')
        response = self.client.get('/api/users/me/')
        self.assertEqual(response.status_code, status.HTTP_401_UNAUTHORIZED)


class ObjectAccessTests(APITestCase):

    def setUp(self):
        self.alice = _user('alice@sec.test')
        self.bob = _user('bob@sec.test')
        self.farmer = _user('farmer@sec.test', role=User.Role.SELLER)
        self.order = Order.objects.create(
            user=self.alice,
            recipient_name='Alice',
            recipient_phone='09171234567',
            delivery_address='Barotac Nuevo, Iloilo',
            subtotal=Decimal('100.00'),
            total_amount=Decimal('150.00'),
        )
        self.conversation = Conversation.objects.create(buyer=self.alice, farmer=self.farmer)
        Message.objects.create(conversation=self.conversation, sender=self.alice, content='private note')

    def test_buyer_cannot_read_another_buyers_order(self):
        self.client.force_authenticate(self.bob)
        response = self.client.get(f'/api/orders/{self.order.id}/')
        self.assertEqual(response.status_code, status.HTTP_404_NOT_FOUND)
        self.assertNotIn('09171234567', response.content.decode())

        listing = self.client.get('/api/orders/')
        self.assertNotIn(self.order.order_number, listing.content.decode())

    def test_owner_can_read_own_order(self):
        self.client.force_authenticate(self.alice)
        response = self.client.get(f'/api/orders/{self.order.id}/')
        self.assertEqual(response.status_code, status.HTTP_200_OK)

    def test_outsider_cannot_read_a_conversation(self):
        self.client.force_authenticate(self.bob)
        detail = self.client.get(f'/api/chat/conversations/{self.conversation.id}/')
        self.assertEqual(detail.status_code, status.HTTP_404_NOT_FOUND)

        # The message list answers an outsider with an empty page, never the messages.
        messages = self.client.get(f'/api/chat/conversations/{self.conversation.id}/messages/')
        self.assertNotIn('private note', messages.content.decode())
        self.assertEqual(messages.data.get('count', 0), 0)

    def test_outsider_cannot_post_into_a_conversation(self):
        self.client.force_authenticate(self.bob)
        response = self.client.post(
            f'/api/chat/conversations/{self.conversation.id}/messages/', {'content': 'hi'}, format='json',
        )
        self.assertIn(response.status_code, (status.HTTP_403_FORBIDDEN, status.HTTP_404_NOT_FOUND))
        self.assertEqual(self.conversation.messages.count(), 1)


class SellerVerificationPrivacyTests(APITestCase):

    def setUp(self):
        self.owner = _user('owner@sec.test', role=User.Role.SELLER)
        self.other_seller = _user('other@sec.test', role=User.Role.SELLER)
        self.profile = SellerProfile.objects.create(
            user=self.owner,
            shop_name='Owner Farm',
            address='Barotac Nuevo, Iloilo',
            id_or_permit_number='RSBSA-06-30-12345',
            verification_doc_type='RSBSA Farmer ID',
            status=SellerProfile.Status.APPROVED,
        )
        SellerProfile.objects.create(
            user=self.other_seller, shop_name='Other Farm', address='Iloilo',
            status=SellerProfile.Status.APPROVED,
        )

    def test_permit_number_is_encrypted_at_rest(self):
        with connection.cursor() as cursor:
            cursor.execute(
                f'SELECT id_or_permit_number FROM {SellerProfile._meta.db_table} WHERE id = %s', [self.profile.pk],
            )
            raw = cursor.fetchone()[0]
        self.assertTrue(raw.startswith(_TOKEN_PREFIX))
        self.assertNotIn('12345', raw)
        self.assertEqual(decrypt_value(raw), 'RSBSA-06-30-12345')
        self.profile.refresh_from_db()
        self.assertEqual(self.profile.id_or_permit_number, 'RSBSA-06-30-12345')

    def test_owner_still_sees_own_permit_number(self):
        self.client.force_authenticate(self.owner)
        response = self.client.get('/api/sellers/me/')
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual(response.data['id_or_permit_number'], 'RSBSA-06-30-12345')

    def test_other_seller_cannot_see_it(self):
        self.client.force_authenticate(self.other_seller)
        mine = self.client.get('/api/sellers/me/')
        self.assertNotIn('RSBSA-06-30-12345', mine.content.decode())
        public = self.client.get(f'/api/sellers/{self.profile.pk}/')
        self.assertEqual(public.status_code, status.HTTP_200_OK)
        self.assertNotIn('RSBSA-06-30-12345', public.content.decode())
        self.assertNotIn('verification_document', public.data if isinstance(public.data, dict) else {})
        applications = self.client.get('/api/admin/sellers/applications/')
        self.assertEqual(applications.status_code, status.HTTP_403_FORBIDDEN)

    def test_anonymous_public_listing_has_no_verification_data(self):
        body = self.client.get('/api/sellers/').content.decode()
        self.assertNotIn('RSBSA-06-30-12345', body)
        self.assertNotIn('verification_document', body)
        self.assertNotIn('id_or_permit_number', body)


class PrivateStorageTests(TestCase):
    """Identity documents and payment receipts never go to the public bucket."""

    def test_private_files_use_the_verification_storage(self):
        fields = (
            ('sellers', 'SellerProfile', 'verification_document'),
            ('seller_verification', 'SellerVerification', 'document_image'),
            ('subscriptions', 'SubscriptionRequest', 'receipt'),
            ('subscriptions', 'BuyerSubscriptionRequest', 'receipt'),
        )
        for app_label, model_name, field_name in fields:
            with self.subTest(field=f'{model_name}.{field_name}'):
                field = django_apps.get_model(app_label, model_name)._meta.get_field(field_name)
                self.assertIs(field._storage_callable, get_verification_storage)

    def test_private_bucket_only_hands_out_expiring_signed_urls(self):
        self.assertTrue(SupabaseVerificationStorage.querystring_auth)
        self.assertGreater(SupabaseVerificationStorage.querystring_expire, 0)

    def test_media_is_not_served_by_django_outside_debug(self):
        response = self.client.get('/media/seller_verifications/any.jpg')
        self.assertEqual(response.status_code, 404)


class _Editor:
    """What the migration functions use of a schema editor. SQLite cannot open
    a real one inside a test's transaction."""
    connection = connection
    quote_name = staticmethod(connection.ops.quote_name)


class PermitNumberMigrationTests(TestCase):
    """sellers.0013 encrypts legacy plaintext in place, idempotently and reversibly."""

    def setUp(self):
        self.migration = import_module('sellers.migrations.0013_encrypt_id_or_permit_number')
        self.table = SellerProfile._meta.db_table
        owner = _user('legacy@sec.test')
        self.profile = SellerProfile.objects.create(user=owner, shop_name='Legacy', address='Iloilo')
        self._write_raw('BP-2024-0001')

    def _write_raw(self, value):
        with connection.cursor() as cursor:
            cursor.execute(f'UPDATE {self.table} SET id_or_permit_number = %s WHERE id = %s', [value, self.profile.pk])

    def _read_raw(self):
        with connection.cursor() as cursor:
            cursor.execute(f'SELECT id_or_permit_number FROM {self.table} WHERE id = %s', [self.profile.pk])
            return cursor.fetchone()[0]

    def test_legacy_plaintext_reads_back_before_migration(self):
        self.profile.refresh_from_db()
        self.assertEqual(self.profile.id_or_permit_number, 'BP-2024-0001')

    def test_forward_encrypts_then_is_idempotent_and_reverse_restores(self):
        self.migration.encrypt_existing(django_apps, _Editor)
        first = self._read_raw()
        self.assertTrue(first.startswith(_TOKEN_PREFIX))
        self.assertEqual(decrypt_value(first), 'BP-2024-0001')

        self.migration.encrypt_existing(django_apps, _Editor)
        self.assertEqual(self._read_raw(), first)

        self.migration.decrypt_existing(django_apps, _Editor)
        self.assertEqual(self._read_raw(), 'BP-2024-0001')
