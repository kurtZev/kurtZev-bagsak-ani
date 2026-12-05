"""
Buyer reviews & ratings: eligibility, duplicate protection, seller-id
tampering, photo validation and the aggregated seller rating.
"""
import io
from decimal import Decimal

from django.core.files.uploadedfile import SimpleUploadedFile
from rest_framework import status
from rest_framework.test import APITestCase

from accounts.models import User
from orders.models import Order, OrderItem
from products.models import Product
from sellers.models import SellerProfile
from .models import Review, ReviewPhoto


def _png_bytes():
    """Smallest valid PNG Django's ImageField will accept."""
    from PIL import Image

    buffer = io.BytesIO()
    Image.new('RGB', (4, 4), color=(20, 90, 40)).save(buffer, format='PNG')
    return buffer.getvalue()


class ReviewFlowTestCase(APITestCase):
    """Shared fixtures: an approved seller, a buyer, and one completed order."""

    def setUp(self):
        self.seller_user = User.objects.create_user(
            email='seller@review.test', password='TestPass123!', name='Review Seller'
        )
        self.seller = SellerProfile.objects.create(
            user=self.seller_user,
            shop_name='Review Farm',
            address='Brgy. Tiwi, Barotac Nuevo, Iloilo',
            status=SellerProfile.Status.APPROVED,
        )

        self.other_seller_user = User.objects.create_user(
            email='other-seller@review.test', password='TestPass123!', name='Other Seller'
        )
        self.other_seller = SellerProfile.objects.create(
            user=self.other_seller_user,
            shop_name='Rival Farm',
            status=SellerProfile.Status.APPROVED,
        )

        self.buyer = User.objects.create_user(
            email='buyer@review.test', password='TestPass123!', name='Review Buyer'
        )
        self.stranger = User.objects.create_user(
            email='stranger@review.test', password='TestPass123!', name='Stranger'
        )

        self.product = Product.objects.create(
            seller=self.seller,
            name='Review Tomatoes',
            price=Decimal('50.00'),
            quantity=Decimal('100.00'),
            unit='kg',
        )

        self.order = self._make_order(Order.Status.COMPLETED)

    def _make_order(self, order_status):
        order = Order.objects.create(
            user=self.buyer,
            status=order_status,
            subtotal=Decimal('100.00'),
            shipping_fee=Decimal('0.00'),
            total_amount=Decimal('100.00'),
        )
        OrderItem.objects.create(
            order=order,
            product=self.product,
            seller=self.seller,
            product_name=self.product.name,
            quantity=Decimal('2.00'),
            price=Decimal('50.00'),
            unit='kg',
        )
        return order

    def _submit(self, **overrides):
        payload = {
            'order_id': self.order.id,
            'seller_id': self.seller.id,
            'rating': 5,
            'review_text': 'Fresh products and the seller was very responsive.',
        }
        payload.update(overrides)
        return self.client.post('/api/reviews/', payload, format='json')


class ReviewSubmissionTests(ReviewFlowTestCase):
    def test_buyer_can_review_completed_order(self):
        self.client.force_authenticate(self.buyer)
        response = self._submit()

        self.assertEqual(response.status_code, status.HTTP_201_CREATED)
        review = Review.objects.get()
        self.assertEqual(review.buyer, self.buyer)
        self.assertEqual(review.seller, self.seller)
        self.assertEqual(review.order, self.order)
        self.assertEqual(review.rating, 5)
        self.assertEqual(response.data['seller_rating']['average_rating'], 5.0)
        self.assertEqual(response.data['seller_rating']['review_count'], 1)

    def test_rating_is_required_and_bounded(self):
        self.client.force_authenticate(self.buyer)
        self.assertEqual(self._submit(rating=None).status_code, status.HTTP_400_BAD_REQUEST)
        self.assertEqual(self._submit(rating=0).status_code, status.HTTP_400_BAD_REQUEST)
        self.assertEqual(self._submit(rating=6).status_code, status.HTTP_400_BAD_REQUEST)
        self.assertFalse(Review.objects.exists())

    def test_review_text_is_optional(self):
        self.client.force_authenticate(self.buyer)
        response = self._submit(review_text='')

        self.assertEqual(response.status_code, status.HTTP_201_CREATED)
        self.assertEqual(Review.objects.get().review_text, '')

    def test_anonymous_request_is_rejected(self):
        self.assertEqual(self._submit().status_code, status.HTTP_401_UNAUTHORIZED)

    def test_photos_are_stored_and_returned_as_urls(self):
        self.client.force_authenticate(self.buyer)
        response = self.client.post(
            '/api/reviews/',
            {
                'order_id': self.order.id,
                'seller_id': self.seller.id,
                'rating': 4,
                'photos': [
                    SimpleUploadedFile('one.png', _png_bytes(), content_type='image/png'),
                    SimpleUploadedFile('two.png', _png_bytes(), content_type='image/png'),
                ],
            },
            format='multipart',
        )

        self.assertEqual(response.status_code, status.HTTP_201_CREATED)
        self.assertEqual(ReviewPhoto.objects.count(), 2)
        urls = [photo['image_url'] for photo in response.data['review']['photos']]
        self.assertTrue(all(url.startswith('http') and '/media/reviews/' in url for url in urls))

    def test_unsupported_photo_format_is_rejected(self):
        self.client.force_authenticate(self.buyer)
        response = self.client.post(
            '/api/reviews/',
            {
                'order_id': self.order.id,
                'seller_id': self.seller.id,
                'rating': 4,
                'photos': [SimpleUploadedFile('notes.txt', b'plain text', content_type='text/plain')],
            },
            format='multipart',
        )

        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)
        self.assertFalse(Review.objects.exists())


class ReviewSecurityTests(ReviewFlowTestCase):
    def test_cannot_review_another_buyers_transaction(self):
        self.client.force_authenticate(self.stranger)
        response = self._submit()

        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)
        self.assertIn('placed yourself', str(response.data))
        self.assertFalse(Review.objects.exists())

    def test_cannot_review_an_incomplete_transaction(self):
        self.order.status = Order.Status.TO_RECEIVE
        self.order.save(update_fields=['status'])

        self.client.force_authenticate(self.buyer)
        response = self._submit()

        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)
        self.assertIn('completed', str(response.data))
        self.assertFalse(Review.objects.exists())

    def test_cannot_review_a_cancelled_transaction(self):
        self.order.status = Order.Status.CANCELLED
        self.order.save(update_fields=['status'])

        self.client.force_authenticate(self.buyer)
        self.assertEqual(self._submit().status_code, status.HTTP_400_BAD_REQUEST)

    def test_cannot_submit_a_duplicate_review(self):
        self.client.force_authenticate(self.buyer)
        self.assertEqual(self._submit().status_code, status.HTTP_201_CREATED)

        response = self._submit(rating=1)
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)
        self.assertIn('already reviewed', str(response.data))
        self.assertEqual(Review.objects.count(), 1)

    def test_cannot_manipulate_the_seller_id(self):
        self.client.force_authenticate(self.buyer)
        response = self._submit(seller_id=self.other_seller.id)

        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)
        self.assertIn('not part of this order', str(response.data))
        self.assertFalse(Review.objects.filter(seller=self.other_seller).exists())

    def test_buyer_id_from_the_request_body_is_ignored(self):
        self.client.force_authenticate(self.buyer)
        response = self._submit(buyer_id=self.stranger.id)

        self.assertEqual(response.status_code, status.HTTP_201_CREATED)
        self.assertEqual(Review.objects.get().buyer, self.buyer)

    def test_another_user_cannot_edit_or_delete_a_review(self):
        self.client.force_authenticate(self.buyer)
        review_id = self._submit().data['review']['id']

        self.client.force_authenticate(self.stranger)
        self.assertEqual(
            self.client.patch(f'/api/reviews/{review_id}/', {'rating': 1}, format='json').status_code,
            status.HTTP_403_FORBIDDEN,
        )
        self.assertEqual(
            self.client.delete(f'/api/reviews/{review_id}/').status_code,
            status.HTTP_403_FORBIDDEN,
        )
        self.assertEqual(Review.objects.get().rating, 5)

    def test_order_review_status_is_private_to_the_buyer(self):
        self.client.force_authenticate(self.stranger)
        response = self.client.get(f'/api/reviews/orders/{self.order.id}/')
        self.assertEqual(response.status_code, status.HTTP_403_FORBIDDEN)


class ReviewReadTests(ReviewFlowTestCase):
    def test_order_review_status_tracks_submission(self):
        self.client.force_authenticate(self.buyer)

        before = self.client.get(f'/api/reviews/orders/{self.order.id}/').data
        self.assertTrue(before['can_review'])
        self.assertFalse(before['is_reviewed'])
        self.assertEqual(before['pending_sellers'][0]['seller_id'], self.seller.id)

        self._submit()

        after = self.client.get(f'/api/reviews/orders/{self.order.id}/').data
        self.assertFalse(after['can_review'])
        self.assertTrue(after['is_reviewed'])
        self.assertEqual(len(after['reviews']), 1)

    def test_order_list_reports_review_status(self):
        self.client.force_authenticate(self.buyer)
        orders = self.client.get('/api/orders/').data
        self.assertTrue(orders[0]['review_status']['can_review'])

        self._submit()
        orders = self.client.get('/api/orders/').data
        self.assertTrue(orders[0]['review_status']['is_reviewed'])

    def test_seller_reviews_are_public_and_hide_private_buyer_data(self):
        self.client.force_authenticate(self.buyer)
        self._submit()
        self.client.force_authenticate(None)

        response = self.client.get(f'/api/reviews/sellers/{self.seller.id}/')
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual(response.data['review_count'], 1)

        buyer_payload = response.data['reviews'][0]['buyer']
        self.assertEqual(buyer_payload['name'], 'Review Buyer')
        self.assertNotIn('email', buyer_payload)
        self.assertNotIn('phone', buyer_payload)

    def test_average_rating_and_distribution(self):
        second_order = self._make_order(Order.Status.COMPLETED)
        Review.objects.create(order=self.order, buyer=self.buyer, seller=self.seller, rating=5)
        Review.objects.create(order=second_order, buyer=self.buyer, seller=self.seller, rating=4)

        response = self.client.get(f'/api/reviews/sellers/{self.seller.id}/summary/')
        self.assertEqual(response.data['average_rating'], 4.5)
        self.assertEqual(response.data['review_count'], 2)
        self.assertEqual(
            response.data['rating_distribution'],
            {'1': 0, '2': 0, '3': 0, '4': 1, '5': 1},
        )

    def test_seller_profile_exposes_the_aggregated_rating(self):
        Review.objects.create(order=self.order, buyer=self.buyer, seller=self.seller, rating=4)

        response = self.client.get(f'/api/sellers/{self.seller.id}/')
        self.assertEqual(response.data['average_rating'], 4.0)
        self.assertEqual(response.data['review_count'], 1)

    def test_buyer_can_list_their_own_reviews(self):
        self.client.force_authenticate(self.buyer)
        self._submit()

        response = self.client.get('/api/reviews/me/')
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual(len(response.data), 1)

        self.client.force_authenticate(self.stranger)
        self.assertEqual(len(self.client.get('/api/reviews/me/').data), 0)

    def test_seller_dashboard_lists_reviews_received(self):
        self.client.force_authenticate(self.buyer)
        self._submit()

        self.client.force_authenticate(self.seller_user)
        response = self.client.get('/api/reviews/my-shop/')
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual(response.data['review_count'], 1)
        self.assertEqual(response.data['average_rating'], 5.0)

        self.client.force_authenticate(self.stranger)
        self.assertEqual(
            self.client.get('/api/reviews/my-shop/').status_code,
            status.HTTP_403_FORBIDDEN,
        )


class ReviewEditTests(ReviewFlowTestCase):
    def test_buyer_can_edit_their_review_inside_the_window(self):
        self.client.force_authenticate(self.buyer)
        review_id = self._submit().data['review']['id']

        response = self.client.patch(
            f'/api/reviews/{review_id}/',
            {'rating': 3, 'review_text': 'Updated after a second look.'},
            format='json',
        )

        self.assertEqual(response.status_code, status.HTTP_200_OK)
        review = Review.objects.get()
        self.assertEqual(review.rating, 3)
        self.assertEqual(review.review_text, 'Updated after a second look.')
        self.assertEqual(response.data['seller_rating']['average_rating'], 3.0)

    def test_buyer_can_delete_their_review(self):
        self.client.force_authenticate(self.buyer)
        review_id = self._submit().data['review']['id']

        response = self.client.delete(f'/api/reviews/{review_id}/')
        self.assertEqual(response.status_code, status.HTTP_204_NO_CONTENT)
        self.assertFalse(Review.objects.exists())
