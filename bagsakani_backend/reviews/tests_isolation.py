"""
Review isolation: a review of Product A from Seller A must never surface as a
review of Product B or Seller B - even when names collide - and every review
must belong to its exact product, verified seller and authenticated buyer.
"""
from decimal import Decimal
from io import StringIO

from django.core.exceptions import ValidationError
from django.core.management import call_command
from rest_framework import status
from rest_framework.test import APITestCase

from accounts.models import User
from orders.models import Order, OrderItem
from products.models import Product
from sellers.models import SellerProfile
from .models import Review


class IsolationFixture(APITestCase):
    def setUp(self):
        # Two shops with deliberately confusable names and listings.
        self.seller_a = self._seller('a@iso.test', 'Mang Juan Farm')
        self.seller_b = self._seller('b@iso.test', 'Mang Juan Farms')

        self.product_a = self._product(self.seller_a, 'Red Tomatoes')
        self.product_a2 = self._product(self.seller_a, 'Eggplant')
        self.product_b = self._product(self.seller_b, 'Red Tomatoes')

        self.buyer_a = User.objects.create_user(email='buyer-a@iso.test', password='TestPass123!', name='Buyer A')
        self.buyer_b = User.objects.create_user(email='buyer-b@iso.test', password='TestPass123!', name='Buyer B')

        self.order_a = self._order(self.buyer_a, [(self.product_a, self.seller_a)])

    def _seller(self, email, shop_name):
        user = User.objects.create_user(email=email, password='TestPass123!', name=shop_name)
        return SellerProfile.objects.create(
            user=user, shop_name=shop_name, status=SellerProfile.Status.APPROVED
        )

    def _product(self, seller, name):
        return Product.objects.create(
            seller=seller, name=name, price=Decimal('40.00'), quantity=Decimal('50.00'), unit='kg'
        )

    def _order(self, buyer, lines, order_status=Order.Status.COMPLETED):
        order = Order.objects.create(
            user=buyer, status=order_status, subtotal=Decimal('80.00'),
            shipping_fee=Decimal('0.00'), total_amount=Decimal('80.00'),
        )
        for product, seller in lines:
            OrderItem.objects.create(
                order=order, product=product, seller=seller, product_name=product.name,
                quantity=Decimal('2.00'), price=Decimal('40.00'), unit='kg',
            )
        return order

    def _submit(self, buyer, **payload):
        self.client.force_authenticate(buyer)
        return self.client.post('/api/reviews/', payload, format='json')

    def _review_a(self, rating=5):
        response = self._submit(
            self.buyer_a, order_id=self.order_a.id, seller_id=self.seller_a.id, rating=rating,
            review_text='Fresh red tomatoes.',
        )
        self.assertEqual(response.status_code, status.HTTP_201_CREATED, response.data)
        return response.data['review']

    def _product_reviews(self, product):
        self.client.force_authenticate(None)
        return self.client.get(f'/api/reviews/products/{product.id}/')

    def _seller_reviews(self, seller):
        self.client.force_authenticate(None)
        return self.client.get(f'/api/reviews/sellers/{seller.id}/')


class ReviewAssociationTests(IsolationFixture):
    # 1
    def test_review_is_bound_to_exact_product_seller_buyer_and_order(self):
        data = self._review_a()
        review = Review.objects.get(id=data['id'])
        self.assertEqual(review.product_id, self.product_a.id)
        self.assertEqual(review.seller_id, self.seller_a.id)
        self.assertEqual(review.buyer_id, self.buyer_a.id)
        self.assertEqual(review.order_id, self.order_a.id)
        self.assertEqual(data['product_id'], self.product_a.id)
        self.assertEqual(data['seller_id'], self.seller_a.id)

    # 2
    def test_seller_b_never_sees_seller_a_review(self):
        self._review_a()
        self.client.force_authenticate(self.seller_b.user)
        dashboard = self.client.get('/api/reviews/my-shop/').data
        self.assertEqual(dashboard['review_count'], 0)
        self.assertEqual(dashboard['reviews'], [])
        public = self._seller_reviews(self.seller_b).data
        self.assertEqual(public['review_count'], 0)
        self.assertEqual(public['reviews'], [])

    # 3 + 7 (same product name in both shops)
    def test_product_b_with_same_name_never_shows_product_a_reviews(self):
        self._review_a()
        response = self._product_reviews(self.product_b)
        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.data['review_count'], 0)
        self.assertEqual(response.data['reviews'], [])

    def test_other_product_of_same_seller_does_not_show_review(self):
        self._review_a()
        response = self._product_reviews(self.product_a2)
        self.assertEqual(response.data['review_count'], 0)
        # ...but the shop header rating still counts it.
        self.assertEqual(response.data['seller_rating']['review_count'], 1)

    def test_product_a_shows_its_own_review(self):
        review = self._review_a()
        data = self._product_reviews(self.product_a).data
        self.assertEqual([r['id'] for r in data['reviews']], [review['id']])
        self.assertEqual(data['seller_id'], self.seller_a.id)
        self.assertEqual(data['review_count'], 1)

    # 4 + 8 (similar shop names)
    def test_seller_profile_lists_only_its_reviews(self):
        order_b = self._order(self.buyer_b, [(self.product_b, self.seller_b)])
        review_a = self._review_a()
        review_b = self._submit(self.buyer_b, order_id=order_b.id, seller_id=self.seller_b.id, rating=2).data['review']

        a = self._seller_reviews(self.seller_a).data
        b = self._seller_reviews(self.seller_b).data
        self.assertEqual([r['id'] for r in a['reviews']], [review_a['id']])
        self.assertEqual([r['id'] for r in b['reviews']], [review_b['id']])
        self.assertEqual(a['average_rating'], 5.0)
        self.assertEqual(b['average_rating'], 2.0)


class ReviewTamperingTests(IsolationFixture):
    # 5
    def test_product_id_from_another_seller_is_rejected(self):
        response = self._submit(
            self.buyer_a, order_id=self.order_a.id, seller_id=self.seller_a.id,
            product_id=self.product_b.id, rating=1,
        )
        self.assertEqual(response.status_code, 400)
        self.assertIn('product_id', response.data)
        self.assertFalse(Review.objects.exists())

    def test_product_id_not_in_order_is_rejected(self):
        response = self._submit(
            self.buyer_a, order_id=self.order_a.id, seller_id=self.seller_a.id,
            product_id=self.product_a2.id, rating=1,
        )
        self.assertEqual(response.status_code, 400)
        self.assertFalse(Review.objects.exists())

    def test_seller_id_swapped_to_other_shop_is_rejected(self):
        response = self._submit(
            self.buyer_a, order_id=self.order_a.id, seller_id=self.seller_b.id, rating=1,
        )
        self.assertEqual(response.status_code, 400)
        self.assertFalse(Review.objects.filter(seller=self.seller_b).exists())

    def test_model_refuses_product_owned_by_another_seller(self):
        with self.assertRaises(ValidationError):
            Review.objects.create(
                order=self.order_a, buyer=self.buyer_a, seller=self.seller_a,
                product=self.product_b, rating=5,
            )

    # 6
    def test_buyer_cannot_review_someone_elses_order(self):
        response = self._submit(self.buyer_b, order_id=self.order_a.id, seller_id=self.seller_a.id, rating=1)
        self.assertEqual(response.status_code, 400)
        self.assertFalse(Review.objects.exists())

    def test_buyer_cannot_review_uncompleted_order(self):
        pending = self._order(self.buyer_a, [(self.product_a, self.seller_a)], Order.Status.TO_RECEIVE)
        response = self._submit(self.buyer_a, order_id=pending.id, seller_id=self.seller_a.id, rating=4)
        self.assertEqual(response.status_code, 400)

    def test_duplicate_review_for_same_transaction_is_rejected(self):
        self._review_a()
        response = self._submit(self.buyer_a, order_id=self.order_a.id, seller_id=self.seller_a.id, rating=1)
        self.assertEqual(response.status_code, 400)
        self.assertEqual(Review.objects.count(), 1)

    # 11
    def test_other_users_cannot_edit_or_delete(self):
        review_id = self._review_a()['id']
        for intruder in (self.buyer_b, self.seller_a.user, self.seller_b.user):
            self.client.force_authenticate(intruder)
            self.assertEqual(self.client.patch(f'/api/reviews/{review_id}/', {'rating': 1}, format='json').status_code, 403)
            self.assertEqual(self.client.delete(f'/api/reviews/{review_id}/').status_code, 403)
        self.client.force_authenticate(None)
        self.assertEqual(self.client.delete(f'/api/reviews/{review_id}/').status_code, 401)
        self.assertEqual(Review.objects.get(id=review_id).rating, 5)


class MultiProductOrderTests(IsolationFixture):
    def test_multi_product_order_review_is_shop_level_unless_product_named(self):
        order = self._order(self.buyer_b, [(self.product_a, self.seller_a), (self.product_a2, self.seller_a)])
        data = self._submit(self.buyer_b, order_id=order.id, seller_id=self.seller_a.id, rating=4).data['review']
        self.assertIsNone(data['product_id'])
        self.assertEqual(self._product_reviews(self.product_a).data['review_count'], 0)
        self.assertEqual(self._product_reviews(self.product_a2).data['review_count'], 0)
        self.assertEqual(self._seller_reviews(self.seller_a).data['review_count'], 1)

    def test_multi_product_order_can_name_one_of_its_products(self):
        order = self._order(self.buyer_b, [(self.product_a, self.seller_a), (self.product_a2, self.seller_a)])
        data = self._submit(
            self.buyer_b, order_id=order.id, seller_id=self.seller_a.id,
            product_id=self.product_a2.id, rating=4,
        ).data['review']
        self.assertEqual(data['product_id'], self.product_a2.id)
        self.assertEqual(self._product_reviews(self.product_a2).data['review_count'], 1)
        self.assertEqual(self._product_reviews(self.product_a).data['review_count'], 0)

    def test_product_transferred_to_another_seller_drops_old_reviews(self):
        self._review_a()
        Product.objects.filter(id=self.product_a.id).update(seller=self.seller_b)
        self.assertEqual(self._product_reviews(self.product_a).data['review_count'], 0)
        self.assertEqual(self._seller_reviews(self.seller_b).data['review_count'], 0)
        self.assertEqual(self._seller_reviews(self.seller_a).data['review_count'], 1)


class RatingAccuracyTests(IsolationFixture):
    # 12
    def test_counts_and_averages_track_create_update_delete(self):
        second = self._order(self.buyer_b, [(self.product_a, self.seller_a)])
        first_id = self._review_a(rating=5)['id']
        self._submit(self.buyer_b, order_id=second.id, seller_id=self.seller_a.id, rating=3)

        data = self._product_reviews(self.product_a).data
        self.assertEqual((data['review_count'], data['average_rating']), (2, 4.0))

        self.client.force_authenticate(self.buyer_a)
        self.client.patch(f'/api/reviews/{first_id}/', {'rating': 1}, format='json')
        data = self._product_reviews(self.product_a).data
        self.assertEqual((data['review_count'], data['average_rating']), (2, 2.0))
        self.assertEqual(data['rating_distribution']['1'], 1)

        self.client.force_authenticate(self.buyer_a)
        self.assertEqual(self.client.delete(f'/api/reviews/{first_id}/').status_code, 204)
        data = self._product_reviews(self.product_a).data
        self.assertEqual((data['review_count'], data['average_rating']), (1, 3.0))
        self.assertEqual(self._seller_reviews(self.seller_a).data['review_count'], 1)
        self.assertEqual(self._product_reviews(self.product_b).data['review_count'], 0)
        self.assertEqual(self._seller_reviews(self.seller_b).data['review_count'], 0)

    def test_limit_never_pulls_other_products(self):
        for _ in range(3):
            order = self._order(self.buyer_b, [(self.product_b, self.seller_b)])
            self._submit(self.buyer_b, order_id=order.id, seller_id=self.seller_b.id, rating=1)
        self._review_a()
        self.client.force_authenticate(None)
        limited = self.client.get(f'/api/reviews/products/{self.product_a.id}/?limit=10').data
        self.assertEqual(len(limited['reviews']), 1)
        self.assertTrue(all(r['product_id'] == self.product_a.id for r in limited['reviews']))

    def test_unknown_product_returns_404(self):
        self.client.force_authenticate(None)
        self.assertEqual(self.client.get('/api/reviews/products/999999/').status_code, 404)


class AuditCommandTests(IsolationFixture):
    def test_audit_reports_without_changing_data(self):
        review_id = self._review_a()['id']
        # Simulate legacy rows: a missing product link and a mismatched one.
        Review.objects.filter(id=review_id).update(product=None)
        bad = self._order(self.buyer_b, [(self.product_a, self.seller_a)])
        bad_review = Review.objects.create(order=bad, buyer=self.buyer_b, seller=self.seller_a, rating=4)
        Review.objects.filter(id=bad_review.id).update(product=self.product_b)

        before = list(Review.objects.order_by('id').values())
        out = StringIO()
        call_command('audit_reviews', stdout=out)
        report = out.getvalue()
        self.assertIn('product_link_missing', report)
        self.assertIn('product_seller_mismatch', report)
        self.assertEqual(list(Review.objects.order_by('id').values()), before)
