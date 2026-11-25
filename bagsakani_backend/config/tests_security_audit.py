"""
Regression tests for the November 2026 security audit (docs/SECURITY_AUDIT.md).

Synthetic accounts and in-memory files only: no network, no real uploads.
Finding IDs match the audit report.
"""
import hashlib
import io
import os
import shutil
import subprocess
import sys
import tempfile
from decimal import Decimal
from pathlib import Path
from unittest import mock

from asgiref.sync import sync_to_async
from channels.testing import WebsocketCommunicator
from django.conf import settings
from django.contrib.auth import get_user_model
from django.core.cache import caches
from django.core.files.uploadedfile import SimpleUploadedFile
from django.test import SimpleTestCase, override_settings
from PIL import Image
from rest_framework import serializers, status
from rest_framework.test import APIClient, APITestCase
from rest_framework_simplejwt.tokens import AccessToken

from chat.models import MAX_MESSAGE_CHARS, Conversation, Message
from config.asgi import application
from config.upload_validation import validate_image_upload
from subscriptions.models import BuyerPlan, SubscriptionPaymentAccount

User = get_user_model()

GPS_IFD = 0x8825
ORIENTATION = 0x0112
MAKE = 0x010F


def jpeg_with_gps(size=(40, 20), orientation=None):
    """A JPEG carrying GPS coordinates and a camera make, like a phone photo."""
    image = Image.new('RGB', size, (10, 120, 30))
    exif = Image.Exif()
    exif[MAKE] = 'TestPhone'
    exif[GPS_IFD] = {1: 'N', 2: (10.0, 42.0, 0.0), 3: 'E', 4: (122.0, 33.0, 0.0)}
    if orientation:
        exif[ORIENTATION] = orientation
    buf = io.BytesIO()
    image.save(buf, format='JPEG', exif=exif.tobytes())
    return buf.getvalue()


def stored_exif(data):
    with Image.open(io.BytesIO(data)) as image:
        return dict(image.getexif()), image.size, image.format


# --- SA-01: EXIF / GPS metadata on public images -----------------------------

class ImageMetadataStrippingTests(SimpleTestCase):

    def test_gps_and_device_metadata_are_removed(self):
        raw = jpeg_with_gps()
        self.assertIn(GPS_IFD, stored_exif(raw)[0])  # precondition

        cleaned = validate_image_upload(SimpleUploadedFile('photo.jpg', raw, content_type='image/jpeg'))
        exif, _, fmt = stored_exif(cleaned.read())
        self.assertNotIn(GPS_IFD, exif)
        self.assertNotIn(MAKE, exif)
        self.assertEqual(fmt, 'JPEG')

    def test_orientation_is_applied_to_the_pixels(self):
        # Orientation 6 = rotate 90 degrees: a 40x20 sensor image displays as 20x40.
        raw = jpeg_with_gps(size=(40, 20), orientation=6)
        cleaned = validate_image_upload(SimpleUploadedFile('photo.jpg', raw))
        exif, size, _ = stored_exif(cleaned.read())
        self.assertEqual(size, (20, 40))
        self.assertNotIn(ORIENTATION, exif)

    def test_source_fingerprint_is_of_the_original_bytes(self):
        raw = jpeg_with_gps()
        cleaned = validate_image_upload(SimpleUploadedFile('photo.jpg', raw))
        self.assertEqual(cleaned.source_sha256, hashlib.sha256(raw).hexdigest())
        self.assertEqual(cleaned.name, 'photo.jpg')

    def test_stored_bytes_match_the_extension(self):
        # JPEG bytes named .png are re-encoded as PNG, so the Content-Type the
        # storage derives from the extension is truthful.
        cleaned = validate_image_upload(SimpleUploadedFile('photo.png', jpeg_with_gps()))
        self.assertEqual(stored_exif(cleaned.read())[2], 'PNG')

    def test_private_flows_can_keep_the_original(self):
        upload = SimpleUploadedFile('id.jpg', jpeg_with_gps())
        self.assertIs(validate_image_upload(upload, strip_metadata=False), upload)

    def test_oversized_canvas_is_refused(self):
        # A tiny file declaring a 50-megapixel canvas (decompression bomb).
        buf = io.BytesIO()
        Image.new('L', (10000, 5000)).save(buf, format='PNG')
        with self.assertRaises(serializers.ValidationError):
            validate_image_upload(SimpleUploadedFile('bomb.png', buf.getvalue()))

    def test_non_image_bytes_are_still_refused(self):
        with self.assertRaises(serializers.ValidationError):
            validate_image_upload(SimpleUploadedFile('x.jpg', b'<html><script>alert(1)</script>'))


@override_settings(MEDIA_ROOT=tempfile.mkdtemp(prefix='bagsakani-test-media-audit-'))
class ProfileImageUploadStripsGpsTests(APITestCase):

    @classmethod
    def tearDownClass(cls):
        shutil.rmtree(settings.MEDIA_ROOT, ignore_errors=True)
        super().tearDownClass()

    def test_uploaded_profile_picture_has_no_gps(self):
        user = User.objects.create_user(email='exif@audit.test', password='TestPass123!', name='Exif User')
        client = APIClient()
        client.force_authenticate(user=user)
        upload = SimpleUploadedFile('me.jpg', jpeg_with_gps(), content_type='image/jpeg')
        response = client.patch('/api/users/me/', {'profile_image': upload}, format='multipart')
        self.assertEqual(response.status_code, status.HTTP_200_OK, response.data)

        user.refresh_from_db()
        with user.profile_image.open('rb') as stored:
            exif = stored_exif(stored.read())[0]
        self.assertNotIn(GPS_IFD, exif)


# --- SA-04: GCash reference reuse on buyer plans -----------------------------

@override_settings(MEDIA_ROOT=tempfile.mkdtemp(prefix='bagsakani-test-media-audit-ref-'))
class BuyerReferenceReuseTests(APITestCase):

    @classmethod
    def tearDownClass(cls):
        shutil.rmtree(settings.MEDIA_ROOT, ignore_errors=True)
        super().tearDownClass()

    def setUp(self):
        for cache in caches.all():
            try:
                cache.clear()
            except Exception:
                pass
        self.premium = BuyerPlan.objects.create(
            code='buyer-premium-audit', name='Buyer Premium', price=Decimal('49.00'), duration_days=30,
        )
        SubscriptionPaymentAccount.objects.create(account_name='BagSakAni Admin', account_number='09171234567')
        self.first = User.objects.create_user(email='first@audit.test', password='TestPass123!', name='First')
        self.second = User.objects.create_user(email='second@audit.test', password='TestPass123!', name='Second')

    def subscribe(self, user, reference):
        client = APIClient()
        client.force_authenticate(user=user)
        buf = io.BytesIO()
        Image.new('RGB', (32, 32), (200, 60, 40)).save(buf, format='JPEG')
        return client.post('/api/subscriptions/buyer/subscribe/', {
            'plan_id': self.premium.id,
            'payment_reference': reference,
            'receipt': SimpleUploadedFile('r.jpg', buf.getvalue(), content_type='image/jpeg'),
        }, format='multipart')

    def test_same_reference_cannot_back_two_accounts(self):
        self.assertEqual(self.subscribe(self.first, '1234567890123').status_code, status.HTTP_201_CREATED)
        response = self.subscribe(self.second, '1234 5678 90123')
        self.assertEqual(response.status_code, status.HTTP_409_CONFLICT, response.data)
        self.assertEqual(response.data.get('error_code'), 'REFERENCE_ALREADY_USED')


# --- SA-05 / SA-06: chat limits and socket lifetime --------------------------

class ChatLimitsTests(APITestCase):

    def setUp(self):
        self.buyer = User.objects.create_user(email='b@audit.test', password='TestPass123!', name='Buyer', is_verified=True)
        self.seller = User.objects.create_user(email='s@audit.test', password='TestPass123!', name='Seller', is_verified=True)
        self.conversation = Conversation.objects.create(buyer=self.buyer, farmer=self.seller)

    def test_rest_refuses_oversized_message(self):
        client = APIClient()
        client.force_authenticate(user=self.buyer)
        response = client.post(
            f'/api/chat/conversations/{self.conversation.id}/messages/',
            {'message_type': 'text', 'content': 'x' * (MAX_MESSAGE_CHARS + 1)}, format='json',
        )
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)
        self.assertFalse(Message.objects.exists())

    async def _open(self, token):
        communicator = WebsocketCommunicator(application, f'/ws/chat/{self.conversation.id}/?token={token}')
        connected, _ = await communicator.connect()
        self.assertTrue(connected)
        await communicator.receive_json_from()  # connection event
        return communicator

    async def test_websocket_refuses_oversized_message(self):
        communicator = await self._open(str(AccessToken.for_user(self.buyer)))
        await communicator.send_json_to({'type': 'message', 'content': 'x' * (MAX_MESSAGE_CHARS + 1)})
        reply = await communicator.receive_json_from()
        self.assertEqual(reply['type'], 'error')
        self.assertFalse(await sync_to_async(Message.objects.exists)())
        await communicator.disconnect()

    async def test_socket_closes_once_its_token_expires(self):
        token = AccessToken.for_user(self.buyer)
        communicator = await self._open(str(token))
        # The token's lifetime runs out while the socket is open.
        with mock.patch('chat.consumers.time.time', return_value=float(token['exp']) + 1):
            await communicator.send_json_to({'type': 'message', 'content': 'hello'})
            output = await communicator.receive_output()
        self.assertEqual(output['type'], 'websocket.close')
        self.assertEqual(output.get('code'), 4401)
        self.assertFalse(await sync_to_async(Message.objects.exists)())


# --- SA-03 / SA-07: token lifetime and production guard ----------------------

class SettingsHardeningTests(SimpleTestCase):

    def test_access_tokens_are_short_lived(self):
        lifetime = settings.SIMPLE_JWT['ACCESS_TOKEN_LIFETIME']
        self.assertLessEqual(lifetime.total_seconds(), 60 * 60)

    def test_debug_is_refused_on_render(self):
        backend = Path(settings.BASE_DIR)
        env = {**os.environ, 'RENDER': 'true', 'DEBUG': 'True', 'DJANGO_SETTINGS_MODULE': 'config.settings'}
        result = subprocess.run(
            [sys.executable, '-c', 'import django; django.setup()'],
            cwd=backend, env=env, capture_output=True, text=True, timeout=120,
        )
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('DEBUG must be False on Render', result.stderr)


# --- SA-11: chat photos in private storage -----------------------------------

class ChatImagePrivateStorageTests(APITestCase):

    def test_chat_images_use_the_private_chat_storage(self):
        from config.storage_backends import get_chat_storage
        field = Message._meta.get_field('image')
        self.assertIs(field._storage_callable, get_chat_storage)

    def test_chat_urls_are_signed_and_expire(self):
        from urllib.parse import parse_qs, urlparse

        from config.storage_backends import SupabaseChatStorage
        storage = SupabaseChatStorage(
            access_key='AKIATESTONLY', secret_key='test-only-secret',
            endpoint_url='https://example.test/storage/v1/s3', bucket_name='private-test',
        )
        query = parse_qs(urlparse(storage.url('chat_images/abc.jpg')).query)
        self.assertIn('X-Amz-Signature', query)
        self.assertEqual(query['X-Amz-Expires'], [str(settings.SUPABASE_CHAT_URL_EXPIRE_SECONDS)])
        self.assertLessEqual(settings.SUPABASE_CHAT_URL_EXPIRE_SECONDS, 24 * 3600)


class MoveChatImagesCommandTests(APITestCase):

    def setUp(self):
        from django.core.files.storage import FileSystemStorage
        self.public_dir = tempfile.mkdtemp(prefix='bagsakani-test-public-')
        self.private_dir = tempfile.mkdtemp(prefix='bagsakani-test-private-')
        self.public = FileSystemStorage(location=self.public_dir)
        self.private = FileSystemStorage(location=self.private_dir)
        buyer = User.objects.create_user(email='mb@audit.test', password='TestPass123!', name='B')
        seller = User.objects.create_user(email='ms@audit.test', password='TestPass123!', name='S')
        conversation = Conversation.objects.create(buyer=buyer, farmer=seller)
        self.name = self.public.save('chat_images/old.jpg', io.BytesIO(b'jpeg-bytes'))
        self.message = Message.objects.create(
            conversation=conversation, sender=buyer, message_type='image', image=self.name,
        )

    def tearDown(self):
        shutil.rmtree(self.public_dir, ignore_errors=True)
        shutil.rmtree(self.private_dir, ignore_errors=True)

    def run_command(self, *args):
        from django.core.management import call_command
        out = io.StringIO()
        module = 'chat.management.commands.move_chat_images_private'
        with override_settings(USE_SUPABASE_STORAGE=True), \
                mock.patch(f'{module}.default_storage', self.public), \
                mock.patch(f'{module}.get_chat_storage', return_value=self.private):
            call_command('move_chat_images_private', *args, stdout=out)
        return out.getvalue()

    def test_dry_run_writes_nothing(self):
        self.assertIn('Dry run', self.run_command())
        self.assertFalse(self.private.exists(self.name))
        self.assertTrue(self.public.exists(self.name))

    def test_apply_copies_and_delete_public_removes_the_public_copy(self):
        self.run_command('--apply')
        self.assertTrue(self.private.exists(self.name))
        self.assertTrue(self.public.exists(self.name))

        output = self.run_command('--apply', '--delete-public')
        self.assertIn('already_private=1', output)
        self.assertFalse(self.public.exists(self.name))
        with self.private.open(self.name, 'rb') as copied:
            self.assertEqual(copied.read(), b'jpeg-bytes')
