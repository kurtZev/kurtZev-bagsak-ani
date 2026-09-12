"""Product photo contract.

A product photo is optional. The app must save a product with no image rather
than inventing, generating or substituting one.
"""
import io
import shutil
import tempfile

from django.contrib.auth import get_user_model
from django.core.files.uploadedfile import SimpleUploadedFile
from django.test import override_settings
from PIL import Image as PILImage
from rest_framework import status
from rest_framework.test import APITestCase

from accounts.models import User
from sellers.models import SellerProfile

from .models import Category, Product

UserModel = get_user_model()


def make_image_bytes(color=(200, 60, 40), size=(32, 32)):
    buf = io.BytesIO()
    PILImage.new('RGB', size, color).save(buf, format='JPEG')
    return buf.getvalue()


@override_settings(MEDIA_ROOT=tempfile.mkdtemp(prefix='bagsakani-test-media-'))
class ProductImageTests(APITestCase):
    """Runs against a throwaway MEDIA_ROOT so tests never touch real uploads."""

    @classmethod
    def tearDownClass(cls):
        from django.conf import settings
        shutil.rmtree(settings.MEDIA_ROOT, ignore_errors=True)
        super().tearDownClass()

    def setUp(self):
        self.seller_user = UserModel.objects.create_user(
            email='seller_img@example.com',
            name='Seller Img',
            password='StrongPassword123!',
            role=User.Role.SELLER,
        )
        self.seller = SellerProfile.objects.create(
            user=self.seller_user,
            shop_name='Iloilo Harvest',
            status=SellerProfile.Status.APPROVED,
        )
        self.category = Category.objects.create(name='Vegetables')
        self.client.force_authenticate(user=self.seller_user)

        self.payload = {
            'name': 'Native Tomatoes',
            'description': 'Freshly picked',
            'price': '55.00',
            'quantity': '10.00',
            'unit': 'kg',
            'category_id': self.category.id,
            'municipality': 'Barotac Nuevo',
            'city': 'Barotac Nuevo',
            'province': 'Iloilo',
            'latitude': '10.894000',
            'longitude': '122.703400',
        }

    def test_product_saves_without_an_image(self):
        """No photo picked -> the product is created with an empty image."""
        response = self.client.post('/api/products/', self.payload, format='json')

        self.assertEqual(response.status_code, status.HTTP_201_CREATED, response.data)
        product = Product.objects.get(id=response.data['id'])
        self.assertFalse(bool(product.image))
        self.assertIn(response.data['image'], (None, ''))

    def test_upload_stores_that_exact_image(self):
        payload = dict(self.payload)
        payload['image'] = SimpleUploadedFile(
            'tomatoes.jpg', make_image_bytes(), content_type='image/jpeg')

        response = self.client.post('/api/products/', payload, format='multipart')

        self.assertEqual(response.status_code, status.HTTP_201_CREATED, response.data)
        product = Product.objects.get(id=response.data['id'])
        self.assertTrue(bool(product.image))
        self.assertIn('products/', product.image.name)

    def test_edit_without_image_keeps_existing_photo(self):
        product = Product.objects.create(
            seller=self.seller, category=self.category, name='Okra',
            price='30.00', quantity='5.00', unit='kg',
        )
        product.image.save('okra.jpg', SimpleUploadedFile(
            'okra.jpg', make_image_bytes(), content_type='image/jpeg'))
        stored = product.image.name

        response = self.client.patch(
            f'/api/products/{product.id}/', {'price': '35.00'}, format='json')

        self.assertEqual(response.status_code, status.HTTP_200_OK, response.data)
        product.refresh_from_db()
        self.assertEqual(product.image.name, stored)

    def test_explicit_null_clears_the_photo(self):
        product = Product.objects.create(
            seller=self.seller, category=self.category, name='Okra',
            price='30.00', quantity='5.00', unit='kg',
        )
        product.image.save('okra.jpg', SimpleUploadedFile(
            'okra.jpg', make_image_bytes(), content_type='image/jpeg'))

        response = self.client.patch(
            f'/api/products/{product.id}/', {'image': None}, format='json')

        self.assertEqual(response.status_code, status.HTTP_200_OK, response.data)
        product.refresh_from_db()
        self.assertFalse(bool(product.image))

    def test_non_image_upload_is_rejected(self):
        payload = dict(self.payload)
        payload['image'] = SimpleUploadedFile(
            'notes.txt', b'not an image', content_type='text/plain')

        response = self.client.post('/api/products/', payload, format='multipart')

        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)
        self.assertFalse(Product.objects.filter(name='Native Tomatoes').exists())
