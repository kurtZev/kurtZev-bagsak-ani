"""
Pagination contract for the product listings.

These listings used to answer with the complete matching set, so a catalogue
of any size was serialized in full on every browse. The tests below pin the
paged shape, the page-size ceiling, and -- the part most easily broken by a
later refactor -- that paging does not drop or duplicate a product, including
in the feed-ranked mode where ordering is decided in Python rather than SQL.
"""

from decimal import Decimal

from django.contrib.auth import get_user_model
from rest_framework import status
from rest_framework.test import APITestCase

from accounts.models import User
from sellers.models import SellerProfile

from .models import Category, Product

UserModel = get_user_model()

PAGE_SIZE = 20


class ProductPaginationTests(APITestCase):
    """
    25 publicly listed products -- one more than a page -- so page 2 is always
    non-empty.

    Spread over three sellers on purpose: a seller's plan caps how many of its
    listings are public (`publicly_listed`), and on the trial plan that cap is
    10. Loading all 25 onto one seller would quietly hide 15 of them and test
    a one-page catalogue instead of a paged one.
    """

    TOTAL = 25
    PER_SELLER = (10, 10, 5)

    def setUp(self):
        self.category = Category.objects.create(name="Vegetables")

        made = 0
        for s, count in enumerate(self.PER_SELLER):
            seller_user = UserModel.objects.create_user(
                email=f"pag_seller{s}@example.com",
                name=f"Pagination Seller {s}",
                password="StrongPassword123!",
                role=User.Role.SELLER,
            )
            seller = SellerProfile.objects.create(
                user=seller_user,
                shop_name=f"Pagination Farm {s}",
                status=SellerProfile.Status.APPROVED,
            )
            for _ in range(count):
                Product.objects.create(
                    seller=seller,
                    category=self.category,
                    name=f"Product {made:02d}",
                    description="Bulk fixture",
                    price=Decimal("10.00"),
                    quantity=Decimal("100.00"),
                    unit="kg",
                    is_available=True,
                )
                made += 1

        self.assertEqual(made, self.TOTAL)

    def _ids(self, response):
        return [row['id'] for row in response.data['results']]

    # -- shape -------------------------------------------------------------

    def test_listing_returns_paginated_envelope(self):
        response = self.client.get('/api/products/')
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual(
            sorted(response.data.keys()),
            ['count', 'next', 'previous', 'results'],
        )
        self.assertEqual(response.data['count'], self.TOTAL)

    def test_first_page_is_capped_at_the_default_page_size(self):
        response = self.client.get('/api/products/')
        self.assertEqual(len(response.data['results']), PAGE_SIZE)
        self.assertIsNotNone(response.data['next'])
        self.assertIsNone(response.data['previous'])

    def test_last_page_holds_the_remainder_and_ends_the_chain(self):
        response = self.client.get('/api/products/?page=2')
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual(len(response.data['results']), self.TOTAL - PAGE_SIZE)
        self.assertIsNone(response.data['next'])
        self.assertIsNotNone(response.data['previous'])

    def test_page_beyond_the_end_is_404_not_an_empty_page(self):
        # The client stops on next=null; a 404 here is DRF telling a client
        # that ignored it that it has walked off the end, rather than looping
        # forever on empty pages.
        response = self.client.get('/api/products/?page=99')
        self.assertEqual(response.status_code, status.HTTP_404_NOT_FOUND)

    # -- completeness ------------------------------------------------------

    def test_walking_every_page_yields_each_product_exactly_once(self):
        seen = []
        url = '/api/products/'
        while url:
            response = self.client.get(url)
            self.assertEqual(response.status_code, status.HTTP_200_OK)
            seen.extend(self._ids(response))
            url = response.data['next']

        self.assertEqual(len(seen), self.TOTAL)
        self.assertEqual(len(set(seen)), self.TOTAL, "a product was served twice")
        self.assertEqual(
            set(seen),
            set(Product.objects.values_list('id', flat=True)),
        )

    def test_pages_do_not_overlap(self):
        first = set(self._ids(self.client.get('/api/products/')))
        second = set(self._ids(self.client.get('/api/products/?page=2')))
        self.assertEqual(first & second, set())

    # -- page_size ---------------------------------------------------------

    def test_client_may_request_a_smaller_page(self):
        response = self.client.get('/api/products/?page_size=5')
        self.assertEqual(len(response.data['results']), 5)
        self.assertEqual(response.data['count'], self.TOTAL)

    def test_page_size_is_capped_so_one_request_cannot_drain_the_catalogue(self):
        response = self.client.get('/api/products/?page_size=10000')
        self.assertLessEqual(len(response.data['results']), 100)

    # -- filters still apply to the whole set, not just a page -------------

    def test_count_reflects_the_filtered_set(self):
        Product.objects.filter(name='Product 00').update(name='Unique Tomato')
        response = self.client.get('/api/products/?search=Unique Tomato')
        self.assertEqual(response.data['count'], 1)
        self.assertEqual(response.data['results'][0]['name'], 'Unique Tomato')

    # -- feed mode ---------------------------------------------------------

    def test_feed_mode_is_paginated_too(self):
        # Feed mode overrides list() to rank in Python; it bypassed pagination
        # entirely before, returning a bare array of the full catalogue.
        response = self.client.get('/api/products/?feed=true')
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertIn('results', response.data)
        self.assertEqual(response.data['count'], self.TOTAL)
        self.assertEqual(len(response.data['results']), PAGE_SIZE)

    def test_feed_mode_paging_preserves_rank_order_without_gaps(self):
        unpaged = self.client.get(f'/api/products/?feed=true&page_size={self.TOTAL}')
        expected = [row['id'] for row in unpaged.data['results']]
        self.assertEqual(len(expected), self.TOTAL)

        walked = []
        url = '/api/products/?feed=true'
        while url:
            response = self.client.get(url)
            walked.extend(self._ids(response))
            url = response.data['next']

        self.assertEqual(walked, expected, "paging changed the feed ranking")


class SellerMyProductsPaginationTests(APITestCase):
    def setUp(self):
        self.seller_user = UserModel.objects.create_user(
            email="pag_mine@example.com",
            name="Mine Seller",
            password="StrongPassword123!",
            role=User.Role.SELLER,
        )
        self.seller = SellerProfile.objects.create(
            user=self.seller_user,
            shop_name="Mine Farm",
            status=SellerProfile.Status.APPROVED,
        )
        self.category = Category.objects.create(name="Fruits")
        for i in range(22):
            Product.objects.create(
                seller=self.seller,
                category=self.category,
                name=f"Mine {i:02d}",
                description="Bulk fixture",
                price=Decimal("20.00"),
                quantity=Decimal("50.00"),
                unit="kg",
                is_available=True,
            )
        self.client.force_authenticate(user=self.seller_user)

    def test_my_products_is_paginated(self):
        response = self.client.get('/api/products/mine/')
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual(response.data['count'], 22)
        self.assertEqual(len(response.data['results']), PAGE_SIZE)

    def test_my_products_second_page_holds_the_remainder(self):
        response = self.client.get('/api/products/mine/?page=2')
        self.assertEqual(len(response.data['results']), 2)
        self.assertIsNone(response.data['next'])
