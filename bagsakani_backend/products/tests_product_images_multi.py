"""Multi-image product gallery: per-tier limits, ownership, and cleanup.

The Django backend is the sole authority for how many photos a seller may
attach to a product — the Flutter client's picker limit is a convenience
only, never trusted on its own.
"""
import os
import shutil
import tempfile
from datetime import timedelta

from django.contrib.auth import get_user_model
from django.core.files.uploadedfile import SimpleUploadedFile
from django.test import override_settings
from django.utils import timezone
from rest_framework import status
from rest_framework.test import APITestCase

from accounts.models import User
from sellers.models import SellerProfile
from subscriptions.models import SellerSubscription

from .models import Category, Product, ProductImage
from .tests_product_image import make_image_bytes

UserModel = get_user_model()


def image_file(name='photo.jpg'):
    return SimpleUploadedFile(name, make_image_bytes(), content_type='image/jpeg')


@override_settings(MEDIA_ROOT=tempfile.mkdtemp(prefix='bagsakani-test-media-multi-'))
@override_settings(SELLER_PLANS_ENABLED=True)  # tests the dormant Free/Pro/Premium seller plans
class ProductImageGalleryTests(APITestCase):

    @classmethod
    def tearDownClass(cls):
        from django.conf import settings
        shutil.rmtree(settings.MEDIA_ROOT, ignore_errors=True)
        super().tearDownClass()

    def setUp(self):
        self.seller_user = UserModel.objects.create_user(
            email='gallery_seller@example.com',
            name='Gallery Seller',
            password='StrongPassword123!',
            role=User.Role.SELLER,
        )
        self.seller = SellerProfile.objects.create(
            user=self.seller_user,
            shop_name='Iloilo Harvest',
            status=SellerProfile.Status.APPROVED,
        )
        self.other_seller_user = UserModel.objects.create_user(
            email='other_seller@example.com',
            name='Other Seller',
            password='StrongPassword123!',
            role=User.Role.SELLER,
        )
        self.other_seller = SellerProfile.objects.create(
            user=self.other_seller_user,
            shop_name='Other Farm',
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

    # ── Create ──────────────────────────────────────────────────────────

    def test_create_with_multiple_images_sets_first_as_primary(self):
        payload = dict(self.payload)
        payload['new_images'] = [image_file('a.jpg'), image_file('b.jpg'), image_file('c.jpg')]

        response = self.client.post('/api/products/', payload, format='multipart')

        self.assertEqual(response.status_code, status.HTTP_201_CREATED, response.data)
        product = Product.objects.get(id=response.data['id'])
        images = list(product.images.order_by('display_order'))
        self.assertEqual(len(images), 3)
        self.assertTrue(images[0].is_primary)
        self.assertFalse(images[1].is_primary)
        self.assertFalse(images[2].is_primary)
        # The legacy single-image field mirrors the primary photo.
        self.assertTrue(bool(product.image))

    def test_free_seller_cannot_create_with_more_than_three_images(self):
        payload = dict(self.payload)
        payload['new_images'] = [image_file(f'{i}.jpg') for i in range(4)]

        response = self.client.post('/api/products/', payload, format='multipart')

        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST, response.data)
        self.assertIn('new_images', response.data)
        self.assertFalse(Product.objects.filter(name='Native Tomatoes').exists())

    def test_pro_seller_can_create_with_up_to_ten_images(self):
        SellerSubscription.objects.create(user=self.seller_user).upgrade_to('pro')

        payload = dict(self.payload)
        payload['new_images'] = [image_file(f'{i}.jpg') for i in range(10)]
        response = self.client.post('/api/products/', payload, format='multipart')
        self.assertEqual(response.status_code, status.HTTP_201_CREATED, response.data)

        payload2 = dict(self.payload)
        payload2['name'] = 'Second Batch'
        payload2['new_images'] = [image_file(f'{i}.jpg') for i in range(11)]
        response2 = self.client.post('/api/products/', payload2, format='multipart')
        self.assertEqual(response2.status_code, status.HTTP_400_BAD_REQUEST, response2.data)

    # ── Update ──────────────────────────────────────────────────────────

    def _create_product_with_images(self, count=2):
        product = Product.objects.create(
            seller=self.seller, category=self.category, name='Okra',
            price='30.00', quantity='5.00', unit='kg',
        )
        for i in range(count):
            ProductImage.objects.create(
                product=product, image=image_file(f'{i}.jpg'),
                is_primary=(i == 0), display_order=i,
            )
        return product

    def test_free_seller_blocked_from_exceeding_limit_on_update(self):
        product = self._create_product_with_images(count=3)

        response = self.client.patch(
            f'/api/products/{product.id}/',
            {'new_images': [image_file('extra.jpg')]},
            format='multipart',
        )

        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST, response.data)
        self.assertEqual(product.images.count(), 3)

    def test_removing_an_image_frees_up_room_for_a_new_one(self):
        product = self._create_product_with_images(count=3)
        remove_id = product.images.order_by('display_order').last().id

        response = self.client.patch(
            f'/api/products/{product.id}/',
            {
                'remove_image_ids': '[%d]' % remove_id,
                'new_images': [image_file('new.jpg')],
            },
            format='multipart',
        )

        self.assertEqual(response.status_code, status.HTTP_200_OK, response.data)
        self.assertEqual(product.images.count(), 3)
        self.assertFalse(ProductImage.objects.filter(id=remove_id).exists())

    def test_removing_an_image_deletes_its_stored_file(self):
        product = self._create_product_with_images(count=2)
        image = product.images.order_by('display_order').last()
        stored_path = image.image.path

        self.assertTrue(os.path.exists(stored_path))

        response = self.client.patch(
            f'/api/products/{product.id}/',
            {'remove_image_ids': '[%d]' % image.id},
            format='json',
        )

        self.assertEqual(response.status_code, status.HTTP_200_OK, response.data)
        self.assertFalse(os.path.exists(stored_path))

    def test_cannot_remove_another_sellers_image(self):
        my_product = self._create_product_with_images(count=2)
        other_product = Product.objects.create(
            seller=self.other_seller, category=self.category, name='Mangoes',
            price='90.00', quantity='3.00', unit='kg',
        )
        other_image = ProductImage.objects.create(
            product=other_product, image=image_file('theirs.jpg'), is_primary=True, display_order=0,
        )

        response = self.client.patch(
            f'/api/products/{my_product.id}/',
            {'remove_image_ids': '[%d]' % other_image.id},
            format='json',
        )

        self.assertEqual(response.status_code, status.HTTP_200_OK, response.data)
        self.assertTrue(ProductImage.objects.filter(id=other_image.id).exists())
        self.assertEqual(my_product.images.count(), 2)

    def test_cannot_edit_another_sellers_product(self):
        other_product = Product.objects.create(
            seller=self.other_seller, category=self.category, name='Mangoes',
            price='90.00', quantity='3.00', unit='kg',
        )

        response = self.client.patch(
            f'/api/products/{other_product.id}/',
            {'new_images': [image_file('sneaky.jpg')]},
            format='multipart',
        )

        self.assertEqual(response.status_code, status.HTTP_403_FORBIDDEN)
        self.assertEqual(other_product.images.count(), 0)

    def test_set_primary_image(self):
        product = self._create_product_with_images(count=2)
        second = product.images.order_by('display_order').last()

        response = self.client.patch(
            f'/api/products/{product.id}/',
            {'primary_image_id': second.id},
            format='json',
        )

        self.assertEqual(response.status_code, status.HTTP_200_OK, response.data)
        second.refresh_from_db()
        self.assertTrue(second.is_primary)
        self.assertEqual(product.images.filter(is_primary=True).count(), 1)

    def test_reorder_images(self):
        product = self._create_product_with_images(count=3)
        ids = list(product.images.order_by('display_order').values_list('id', flat=True))
        reversed_ids = list(reversed(ids))

        response = self.client.patch(
            f'/api/products/{product.id}/',
            {'image_order': str(reversed_ids).replace("'", '')},
            format='json',
        )

        self.assertEqual(response.status_code, status.HTTP_200_OK, response.data)
        new_order = list(product.images.order_by('display_order').values_list('id', flat=True))
        self.assertEqual(new_order, reversed_ids)

    # ── Subscription expiry ────────────────────────────────────────────

    def test_expired_pro_seller_keeps_existing_images_but_cannot_add_more(self):
        sub = SellerSubscription.objects.create(user=self.seller_user)
        sub.upgrade_to('pro')
        sub.end_date = timezone.now() - timedelta(days=1)
        sub.save(update_fields=['end_date'])

        product = self._create_product_with_images(count=5)  # from the Pro era

        # Pure removal is always allowed, even though the seller is now Free
        # and 5 already exceeds the Free limit of 3.
        remove_id = product.images.order_by('display_order').last().id
        remove_response = self.client.patch(
            f'/api/products/{product.id}/',
            {'remove_image_ids': '[%d]' % remove_id},
            format='json',
        )
        self.assertEqual(remove_response.status_code, status.HTTP_200_OK, remove_response.data)
        self.assertEqual(product.images.count(), 4)

        # Adding one more is blocked now that they're back on Free.
        add_response = self.client.patch(
            f'/api/products/{product.id}/',
            {'new_images': [image_file('extra.jpg')]},
            format='multipart',
        )
        self.assertEqual(add_response.status_code, status.HTTP_400_BAD_REQUEST, add_response.data)
        self.assertEqual(product.images.count(), 4)

    def test_deleting_product_removes_its_images_and_files(self):
        product = self._create_product_with_images(count=2)
        stored_paths = [img.image.path for img in product.images.all()]
        image_ids = list(product.images.values_list('id', flat=True))

        product.delete()

        self.assertFalse(ProductImage.objects.filter(id__in=image_ids).exists())
        for path in stored_paths:
            self.assertFalse(os.path.exists(path))
