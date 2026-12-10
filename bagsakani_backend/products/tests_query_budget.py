"""
Query budgets for the product listings, and equivalence of the batched
newsfeed interest score.

Every SQL query is a network round trip from Render to Supabase (~60-140 ms
measured), so the number of queries -- not their execution time, which is
about a millisecond on this data -- decides how fast a listing loads. A page
of 20 cards used to cost ~90 queries; these tests pin the count to a small
constant that does not grow with the page size or the number of shops.
"""

from datetime import timedelta
from decimal import Decimal

from django.db import connection
from django.test import TestCase
from django.test.utils import CaptureQueriesContext
from django.utils import timezone
from rest_framework.test import APITestCase

from accounts.models import Follow, User
from orders.models import Order, OrderItem
from products.models import (
    Category,
    Product,
    ProductBulkPrice,
    ProductImage,
    ProductInteraction,
    ProductVariant,
    ScheduledSale,
)
from products.services.recommendation_engine import (
    BuyerInterestProfile,
    calculate_buyer_interest_score,
    rank_newsfeed_products,
)
from sellers.models import SellerProfile


_shops_made = iter(range(10_000))


def _make_catalog(sellers, per_seller, category):
    made = []
    for _ in range(sellers):
        s = next(_shops_made)
        user = User.objects.create_user(
            email=f'qb_seller{s}@example.com', name=f'QB Seller {s}',
            password='StrongPassword123!', role=User.Role.SELLER,
        )
        shop = SellerProfile.objects.create(
            user=user, shop_name=f'QB Farm {s}', status=SellerProfile.Status.APPROVED,
        )
        for i in range(per_seller):
            product = Product.objects.create(
                seller=shop, category=category, name=f'Tomato {s}-{i}', description='fixture',
                price=Decimal('10'), quantity=Decimal('100'), unit='kg', is_available=True,
                latitude=Decimal('10.89'), longitude=Decimal('122.70'),
            )
            ProductBulkPrice.objects.create(product=product, min_quantity=10, unit_price=Decimal('8'))
            ProductVariant.objects.create(product=product, size='small', price=Decimal('9'), stock=Decimal('5'))
            ProductImage.objects.create(product=product, image='products/x.jpg', is_primary=True)
            ScheduledSale.objects.create(
                product=product, seller=shop, sale_price=Decimal('7'),
                starts_at=timezone.now() + timedelta(days=1),
                ends_at=timezone.now() + timedelta(days=2),
            )
            made.append(product)
    return made


class ProductListQueryBudgetTests(APITestCase):
    def setUp(self):
        from market.models import MarketSettings

        # The settings row always exists in production (cards read low_stock_units
        # from it: one query per request, memoized).
        MarketSettings.get()
        self.category = Category.objects.create(name='Vegetables')
        self.buyer = User.objects.create_user(
            email='qb_buyer@example.com', name='QB Buyer', password='StrongPassword123!',
        )

    def _count(self, url, user=None):
        self.client.force_authenticate(user)
        with CaptureQueriesContext(connection) as ctx:
            response = self.client.get(url)
        self.client.force_authenticate(None)
        self.assertEqual(response.status_code, 200, response.data)
        return len(ctx.captured_queries)

    def test_listing_cost_does_not_grow_with_page_or_shops(self):
        _make_catalog(sellers=2, per_seller=2, category=self.category)
        small = {
            url: self._count(url)
            for url in ('/api/products/', '/api/products/?feed=true&lat=10.9&lon=122.7')
        }

        _make_catalog(sellers=4, per_seller=5, category=self.category)  # +20 cards, +4 shops
        for url, before in small.items():
            self.assertEqual(self._count(url), before, url)
            self.assertLessEqual(before, 12, url)

    def test_personalized_feed_cost_does_not_grow_with_catalog(self):
        products = _make_catalog(sellers=2, per_seller=2, category=self.category)
        order = Order.objects.create(user=self.buyer, status=Order.Status.COMPLETED, total_amount=Decimal('10'))
        OrderItem.objects.create(
            order=order, product=products[0], seller=products[0].seller,
            product_name='x', quantity=Decimal('1'), price=Decimal('10'),
        )
        url = '/api/products/?feed=true&lat=10.9&lon=122.7'
        before = self._count(url, self.buyer)

        _make_catalog(sellers=3, per_seller=8, category=self.category)
        self.assertEqual(self._count(url, self.buyer), before)
        self.assertLessEqual(before, 22)

    def test_seller_shop_and_favorites_lists_are_bounded(self):
        products = _make_catalog(sellers=1, per_seller=8, category=self.category)
        for p in products:
            ProductInteraction.objects.create(
                user=self.buyer, product=p, interaction_type=ProductInteraction.InteractionType.FAVORITE,
            )
        shop_id = products[0].seller_id
        self.assertLessEqual(self._count(f'/api/sellers/{shop_id}/products/'), 14)
        self.assertLessEqual(self._count('/api/products/favorites/', self.buyer), 14)

    def test_cards_still_carry_nested_figures(self):
        products = _make_catalog(sellers=1, per_seller=1, category=self.category)
        Follow.objects.create(follower=self.buyer, following=products[0].seller.user)
        card = self.client.get('/api/products/').data['results'][0]
        self.assertEqual(card['seller']['followers_count'], 1)
        self.assertEqual(card['seller']['following_count'], 0)
        self.assertEqual(card['seller']['review_count'], 0)
        self.assertEqual(len(card['images']), 1)
        self.assertEqual(len(card['variants']), 1)
        self.assertEqual(len(card['bulk_prices']), 1)


class BuyerInterestProfileEquivalenceTests(TestCase):
    """The batched score must equal the per-product reference for every factor."""

    def setUp(self):
        self.veg = Category.objects.create(name='Vegetables')
        self.fruit = Category.objects.create(name='Fruits')
        self.buyer = User.objects.create_user(email='eq_buyer@example.com', name='EQ', password='x')
        shops = []
        for i in range(2):
            u = User.objects.create_user(email=f'eq_s{i}@example.com', name=f'S{i}', password='x')
            shops.append(SellerProfile.objects.create(user=u, shop_name=f'Shop {i}', status=SellerProfile.Status.APPROVED))
        self.products = [
            Product.objects.create(seller=shops[0], category=self.veg, name='Fresh Tomatoes', price=Decimal('30'), quantity=Decimal('5'), unit='kg'),
            Product.objects.create(seller=shops[0], category=self.veg, name='Eggplant', price=Decimal('30'), quantity=Decimal('5'), unit='kg'),
            Product.objects.create(seller=shops[1], category=self.fruit, name='Sweet Mango', price=Decimal('30'), quantity=Decimal('5'), unit='kg'),
            Product.objects.create(seller=shops[1], category=None, name='Rice', price=Decimal('30'), quantity=Decimal('5'), unit='kg'),
            Product.objects.create(seller=shops[1], category=self.fruit, name='Banana', price=Decimal('30'), quantity=Decimal('5'), unit='kg'),
        ]

    def _assert_equal_scores(self):
        profile = BuyerInterestProfile(self.buyer)
        for product in Product.objects.select_related('category'):
            self.assertEqual(profile.score(product), calculate_buyer_interest_score(self.buyer, product), product.name)

    def test_no_history(self):
        self._assert_equal_scores()

    def test_every_factor(self):
        tomato, eggplant, mango, rice, banana = self.products
        recent = Order.objects.create(user=self.buyer, status=Order.Status.TO_SHIP, total_amount=Decimal('1'))
        OrderItem.objects.create(order=recent, product=tomato, seller=tomato.seller, product_name='t', quantity=1, price=1)
        for _ in range(3):
            done = Order.objects.create(user=self.buyer, status=Order.Status.COMPLETED, total_amount=Decimal('1'))
            OrderItem.objects.create(order=done, product=mango, seller=mango.seller, product_name='m', quantity=1, price=1)
        old = Order.objects.create(user=self.buyer, status=Order.Status.COMPLETED, total_amount=Decimal('1'))
        Order.objects.filter(pk=old.pk).update(created_at=timezone.now() - timedelta(days=60))
        OrderItem.objects.create(order=old, product=rice, seller=rice.seller, product_name='r', quantity=1, price=1)

        Interaction = ProductInteraction.InteractionType
        ProductInteraction.objects.create(user=self.buyer, interaction_type=Interaction.SEARCH, search_query='EGGPLANT recipes')
        ProductInteraction.objects.create(user=self.buyer, interaction_type=Interaction.SEARCH, search_query='fruits')
        for _ in range(4):
            ProductInteraction.objects.create(user=self.buyer, interaction_type=Interaction.VIEW, product=eggplant, category=self.veg)
        ProductInteraction.objects.create(user=self.buyer, interaction_type=Interaction.VIEW, product=banana)
        ProductInteraction.objects.create(user=self.buyer, interaction_type=Interaction.VIEW, category=self.fruit)
        ProductInteraction.objects.create(user=self.buyer, interaction_type=Interaction.FAVORITE, seller=mango.seller)
        ProductInteraction.objects.create(user=self.buyer, interaction_type=Interaction.FAVORITE, product=rice)
        self._assert_equal_scores()

    def test_feed_ranking_unchanged(self):
        """rank_newsfeed_products orders exactly as with per-product scoring."""
        tomato = self.products[0]
        ProductInteraction.objects.create(
            user=self.buyer, interaction_type=ProductInteraction.InteractionType.FAVORITE, product=tomato,
        )
        ranked = rank_newsfeed_products(list(Product.objects.select_related('seller', 'category')), buyer=self.buyer)
        expected = {p.pk: calculate_buyer_interest_score(self.buyer, p)[0] for p in self.products}
        for item in ranked:
            self.assertEqual(item['interest_score'], expected[item['product'].pk])
        self.assertEqual(ranked[0]['product'].pk, tomato.pk)
