"""
Screens whose database cost must not grow with what is on them.

Every query is a network round trip to Supabase (~10 ms from the backend, far
more before it moved next to the database), so a cost per row turns a full
list into seconds. Each test builds a small and a larger case and checks the
larger one costs the same number of queries, or that a table is read once.
"""
from decimal import Decimal

from django.db import connection
from django.test.utils import CaptureQueriesContext
from rest_framework.test import APITestCase

from accounts.models import User
from cart.models import Cart, CartItem
from orders.models import Order, OrderItem
from products.models import Product, ProductBulkPrice
from reviews.models import Review
from sellers.models import SellerProfile
from subscriptions.models import SubscriptionRequest


class QueryCountFixture(APITestCase):
    def make_shops(self, n, tag):
        buyer = User.objects.create_user(email=f'buyer-{tag}@q.test', password='TestPass123!', name='Buyer')
        shops, products = [], []
        for i in range(n):
            user = User.objects.create_user(email=f'shop-{tag}{i}@q.test', password='TestPass123!', name=f'Shop {i}')
            shop = SellerProfile.objects.create(user=user, shop_name=f'Farm {tag}{i}', status=SellerProfile.Status.APPROVED)
            product = Product.objects.create(seller=shop, name=f'Tomato {i}', price=Decimal('40'), quantity=Decimal('50'), unit='kg')
            ProductBulkPrice.objects.create(product=product, min_quantity=Decimal('10'), unit_price=Decimal('35'))
            order = Order.objects.create(user=buyer, status=Order.Status.COMPLETED, subtotal=Decimal('80'),
                                         shipping_fee=Decimal('0'), total_amount=Decimal('80'))
            OrderItem.objects.create(order=order, product=product, seller=shop, product_name=product.name,
                                     quantity=Decimal('2'), price=Decimal('40'), unit='kg')
            Review.objects.create(order=order, buyer=buyer, seller=shop, product=product, rating=5)
            shops.append(shop)
            products.append(product)
        return buyer, shops, products

    def queries(self, user, path):
        self.client.force_authenticate(user)
        with CaptureQueriesContext(connection) as ctx:
            response = self.client.get(path)
        self.assertEqual(response.status_code, 200, path)
        return [q['sql'] for q in ctx.captured_queries]


class ShopListQueryCountTests(QueryCountFixture):
    def test_shop_list_costs_the_same_for_3_or_12_shops(self):
        self.make_shops(3, 'a')
        self.queries(None, '/api/sellers/')  # first request creates settings rows
        few = len(self.queries(None, '/api/sellers/'))
        self.make_shops(9, 'b')
        many = self.queries(None, '/api/sellers/')
        self.assertEqual(len(many), few, '\n'.join(many))


class ProductDetailQueryCountTests(QueryCountFixture):
    def test_product_and_its_price_tiers_are_loaded_once(self):
        _, _, products = self.make_shops(1, 'p')
        self.queries(None, f'/api/products/{products[0].id}/')
        sql = self.queries(None, f'/api/products/{products[0].id}/')
        tier_reads = [q for q in sql if 'FROM "products_productbulkprice"' in q]
        self.assertEqual(len(tier_reads), 1, '\n'.join(sql))


class CartQueryCountTests(QueryCountFixture):
    def cart_queries(self, n, tag):
        buyer, _, products = self.make_shops(n, tag)
        cart = Cart.objects.create(user=buyer)
        for product in products:
            CartItem.objects.create(cart=cart, product=product, quantity=Decimal('12'))
        self.queries(buyer, '/api/cart/')  # first view records the prices seen
        return self.queries(buyer, '/api/cart/')

    def test_cart_costs_the_same_for_2_or_8_lines(self):
        few = self.cart_queries(2, 'c')
        many = self.cart_queries(8, 'd')
        self.assertEqual(len(many), len(few), '\n'.join(many))


class ProfileQueryCountTests(QueryCountFixture):
    def test_profile_reads_requests_and_scan_usage_once_each(self):
        buyer, _, _ = self.make_shops(1, 'u')
        for status in (SubscriptionRequest.Status.APPROVED, SubscriptionRequest.Status.PENDING):
            SubscriptionRequest.objects.create(user=buyer, plan_id='pro', price=Decimal('199'), status=status)
        self.queries(buyer, '/api/users/me/')
        sql = self.queries(buyer, '/api/users/me/')
        self.assertEqual(len([q for q in sql if 'FROM "subscriptions_subscriptionrequest"' in q]), 1, '\n'.join(sql))
        self.assertLessEqual(len([q for q in sql if 'FROM "subscriptions_aiscanusage"' in q]), 1, '\n'.join(sql))
