"""Profile picture contract for PATCH /api/users/me/.

The app must never invent a profile picture. These tests pin the three — and
only three — outcomes the endpoint supports.
"""
import io
import shutil
import tempfile

from django.contrib.auth import get_user_model
from django.test import override_settings
from django.core.files.uploadedfile import SimpleUploadedFile
from rest_framework import status
from rest_framework.test import APITestCase

try:
    from PIL import Image as PILImage
except ImportError:  # pragma: no cover - Pillow ships with the project
    PILImage = None

UserModel = get_user_model()


def make_image_bytes(color=(20, 120, 40), size=(32, 32)):
    buf = io.BytesIO()
    PILImage.new('RGB', size, color).save(buf, format='JPEG')
    return buf.getvalue()


@override_settings(MEDIA_ROOT=tempfile.mkdtemp(prefix='bagsakani-test-media-'))
class ProfileImageTests(APITestCase):
    """Runs against a throwaway MEDIA_ROOT so tests never touch real uploads."""

    url = '/api/users/me/'

    @classmethod
    def tearDownClass(cls):
        from django.conf import settings
        shutil.rmtree(settings.MEDIA_ROOT, ignore_errors=True)
        super().tearDownClass()

    def setUp(self):
        self.user = UserModel.objects.create_user(
            email='farmer@example.com',
            password='StrongPass123!',
            name='Farmer Juan',
        )
        self.client.force_authenticate(user=self.user)

    def test_new_account_has_no_profile_image(self):
        """A fresh account carries no picture — the app shows its blank avatar."""
        response = self.client.get(self.url)
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertIn(response.data['profile_image'], (None, ''))
        self.assertFalse(bool(self.user.profile_image))

    def test_upload_stores_that_exact_image(self):
        upload = SimpleUploadedFile('harvest.jpg', make_image_bytes(), content_type='image/jpeg')
        response = self.client.patch(self.url, {'profile_image': upload}, format='multipart')

        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.user.refresh_from_db()
        self.assertTrue(bool(self.user.profile_image))
        self.assertIn('profiles/', self.user.profile_image.name)
        self.assertTrue(response.data['profile_image'])

    def test_edit_without_image_keeps_existing_picture(self):
        """A normal profile edit must not be read as 'delete my photo'."""
        self.user.profile_image.save('existing.jpg', SimpleUploadedFile(
            'existing.jpg', make_image_bytes(), content_type='image/jpeg'))
        stored = self.user.profile_image.name

        response = self.client.patch(self.url, {'name': 'Juan Dela Cruz'}, format='json')

        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.user.refresh_from_db()
        self.assertEqual(self.user.profile_image.name, stored)
        self.assertEqual(self.user.name, 'Juan Dela Cruz')

    def test_explicit_null_clears_the_picture(self):
        self.user.profile_image.save('existing.jpg', SimpleUploadedFile(
            'existing.jpg', make_image_bytes(), content_type='image/jpeg'))

        response = self.client.patch(self.url, {'profile_image': None}, format='json')

        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.user.refresh_from_db()
        self.assertFalse(bool(self.user.profile_image))
        self.assertIn(response.data['profile_image'], (None, ''))

    def test_non_image_upload_is_rejected(self):
        bad = SimpleUploadedFile('notes.txt', b'this is not an image', content_type='text/plain')
        response = self.client.patch(self.url, {'profile_image': bad}, format='multipart')

        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)
        self.user.refresh_from_db()
        self.assertFalse(bool(self.user.profile_image))

    def test_one_users_picture_never_leaks_to_another(self):
        self.user.profile_image.save('mine.jpg', SimpleUploadedFile(
            'mine.jpg', make_image_bytes(), content_type='image/jpeg'))

        other = UserModel.objects.create_user(
            email='buyer@example.com', password='StrongPass123!', name='Buyer Maria')
        self.client.force_authenticate(user=other)

        response = self.client.get(self.url)
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertIn(response.data['profile_image'], (None, ''))
