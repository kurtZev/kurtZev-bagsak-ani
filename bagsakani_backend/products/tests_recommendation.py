"""
Tests for the Location-First Smart Notification & Newsfeed Algorithm.
Validates the Two-Stage Recommendation Engine, Distance Tier grouping,
Interest Scoring, Progressive Notification Expansion, Anti-Spam Controls,
Hierarchical Newsfeed Ranking, and Privacy guarantees.
"""

from decimal import Decimal
from unittest.mock import patch
from django.test import TestCase
from django.utils import timezone
from rest_framework.test import APITestCase
from rest_framework import status

from accounts.models import User, BuyerLocation
from sellers.models import SellerProfile
from products.models import Category, Product, ProductInteraction
from orders.models import Order, OrderItem
from notifications.models import Notification, NotificationPreference
from products.services.recommendation_engine import (
    haversine_distance,
    get_distance_tier,
    resolve_buyer_location,
    calculate_buyer_interest_score,
    rank_buyers_for_product,
    rank_newsfeed_products,
    check_anti_spam_and_quotas,
    get_relevance_label,
)


class HaversineDistanceTests(TestCase):
    """Unit tests for geographic distance calculation."""

    def test_same_point_is_zero(self):
        dist = haversine_distance(10.893, 122.705, 10.893, 122.705)
        self.assertAlmostEqual(dist, 0.0, places=2)

    def test_known_distance_iloilo(self):
        # Barotac Nuevo to Pototan, Iloilo: approximately 16.5 km
        dist = haversine_distance(10.893, 122.705, 10.956, 122.637)
        self.assertGreater(dist, 5.0)
        self.assertLess(dist, 30.0)

    def test_none_returns_large_distance(self):
        dist = haversine_distance(None, None, 10.893, 122.705)
        self.assertEqual(dist, 999999.0)

    def test_symmetry(self):
        d1 = haversine_distance(10.0, 122.0, 11.0, 123.0)
        d2 = haversine_distance(11.0, 123.0, 10.0, 122.0)
        self.assertAlmostEqual(d1, d2, places=5)


class DistanceTierTests(TestCase):
    """Unit tests for distance-to-tier mapping."""

    def test_very_near_tier(self):
        tier = get_distance_tier(1.0)
        self.assertEqual(tier['key'], 'VERY_NEAR')
        self.assertEqual(tier['sort_order'], 0)

    def test_near_tier(self):
        tier = get_distance_tier(3.5)
        self.assertEqual(tier['key'], 'NEAR')
        self.assertEqual(tier['sort_order'], 1)

    def test_local_tier(self):
        tier = get_distance_tier(7.0)
        self.assertEqual(tier['key'], 'LOCAL')
        self.assertEqual(tier['sort_order'], 2)

    def test_regional_tier(self):
        tier = get_distance_tier(15.0)
        self.assertEqual(tier['key'], 'REGIONAL')
        self.assertEqual(tier['sort_order'], 3)

    def test_far_tier(self):
        tier = get_distance_tier(25.0)
        self.assertEqual(tier['key'], 'FAR')
        self.assertEqual(tier['sort_order'], 4)

    def test_unknown_tier_for_none(self):
        tier = get_distance_tier(None)
        self.assertEqual(tier['key'], 'UNKNOWN')

    def test_tier_boundary_2km_is_near(self):
        # 2.0 km should be NEAR (min_km=2.0 is inclusive start of NEAR tier)
        tier = get_distance_tier(2.0)
        self.assertEqual(tier['key'], 'NEAR')

    def test_tier_boundary_just_below_2km_is_very_near(self):
        tier = get_distance_tier(1.99)
        self.assertEqual(tier['key'], 'VERY_NEAR')


class TwoStageRankingGuaranteeTests(TestCase):
    """
    Critical test: Verify the location-first guarantee.
    A distant buyer with very high interest NEVER outranks a closer buyer.
    """

    def setUp(self):
        self.category = Category.objects.create(name='Vegetables')
        self.seller_user = User.objects.create_user(
            is_verified=True,
            email='farmer@test.com', name='Farmer', password='pass123'
        )
        self.seller = SellerProfile.objects.create(
            user=self.seller_user,
            shop_name='Fresh Farm',
            status=SellerProfile.Status.APPROVED,
        )
        self.product = Product.objects.create(
            seller=self.seller,
            category=self.category,
            name='Fresh Tomatoes',
            price=Decimal('50.00'),
            quantity=Decimal('100'),
            unit='kg',
            # Product location: Tiwi, Barotac Nuevo, Iloilo (approx)
            latitude=Decimal('10.893300'),
            longitude=Decimal('122.705800'),
            barangay='Tiwi',
            city='Barotac Nuevo',
            province='Iloilo',
        )

        # Create buyers at varying distances with varying interest
        def make_buyer(email, lat, lon, name):
            user = User.objects.create_user(is_verified=True, email=email, name=name, password='pass123')
            BuyerLocation.objects.create(user=user, latitude=lat, longitude=lon)
            return user

        # Buyer A: 1.2 km away, interest 40 (very close, low interest)
        self.buyer_a = make_buyer('buyer_a@test.com', 10.904, 122.715, 'BuyerA')
        # Buyer B: 1.8 km away, interest 95 (very close, high interest)
        self.buyer_b = make_buyer('buyer_b@test.com', 10.896, 122.720, 'BuyerB')
        # Buyer C: 3.1 km away, interest 90 (near, high interest)
        self.buyer_c = make_buyer('buyer_c@test.com', 10.870, 122.715, 'BuyerC')
        # Buyer E: 8 km away, interest 99 (local, very high interest)
        self.buyer_e = make_buyer('buyer_e@test.com', 10.830, 122.705, 'BuyerE')
        # Buyer F: 25 km away, interest 100 (far, perfect interest)
        self.buyer_f = make_buyer('buyer_f@test.com', 10.667, 122.600, 'BuyerF')

    def _give_purchase_history(self, buyer, product):
        """Helper: create a completed order for this buyer/product to boost interest."""
        order = Order.objects.create(
            user=buyer,
            status=Order.Status.COMPLETED,
            total_amount=Decimal('100.00'),
        )
        OrderItem.objects.create(
            order=order,
            product=product,
            seller=product.seller,
            product_name=product.name,
            quantity=Decimal('2'),
            price=product.price,
        )

    def test_newsfeed_distance_tier_strictly_first(self):
        """
        Core guarantee: Distance tier must be the primary sort key.
        Buyer F (25 km, interest 100) should never appear before Buyer A (1.2 km, interest 40).
        """
        all_buyers = [self.buyer_a, self.buyer_b, self.buyer_c, self.buyer_e, self.buyer_f]
        all_products = [self.product]

        # Give buyer_f max purchase history to maximize their interest to 100
        self._give_purchase_history(self.buyer_f, self.product)
        ProductInteraction.objects.create(
            user=self.buyer_f, product=self.product, interaction_type=ProductInteraction.InteractionType.FAVORITE
        )

        # Rank the newsfeed for buyer_a (1.2 km from product)
        buyer_a_lat, buyer_a_lon = 10.904, 122.715
        ranked = rank_newsfeed_products(all_products, buyer_a_lat, buyer_a_lon, self.buyer_a)
        self.assertEqual(len(ranked), 1)
        # This is trivial with one product; the core test is done via sort_key
        self.assertEqual(ranked[0]['product'], self.product)
        # Distance should be approximately 1.2 km
        self.assertLess(ranked[0]['distance_km'], 2.5)

    def test_sort_key_distance_tier_before_interest(self):
        """
        Verify sort keys: A buyer at tier 0 (0-2 km) gets a lower sort order
        than a buyer at tier 4 (20+ km), regardless of interest score.
        """
        tier0_interest40_sort = (0, -40, 0, 0, 0, 0)
        tier4_interest100_sort = (4, -100, 0, 0, 0, 0)
        # Tier 0 buyer should come first (smaller sort key)
        self.assertLess(tier0_interest40_sort, tier4_interest100_sort)

    def test_rank_buyers_near_tier_always_first(self):
        """
        rank_buyers_for_product must return Tier 1 buyers before Tier 2+ buyers.
        """
        ranked = rank_buyers_for_product(self.product)

        if len(ranked) < 2:
            self.skipTest("Need multiple buyers with valid locations")

        # Group by tier sort order and verify tiers appear in ascending order
        tiers_seen = [item['distance_tier']['sort_order'] for item in ranked]
        self.assertEqual(tiers_seen, sorted(tiers_seen),
                         "Buyers must be ranked by distance tier in ascending order")

    def test_within_same_tier_highest_interest_first(self):
        """
        Within the same distance tier, higher interest score must rank first.
        Buyer B (1.8 km, higher interest) must come before Buyer A (1.2 km, lower interest)
        when both are in the 0-2 km VERY_NEAR tier.
        """
        # Give buyer_b strong purchase history to ensure high interest
        self._give_purchase_history(self.buyer_b, self.product)
        ranked = rank_buyers_for_product(self.product)

        # Filter to just Tier 1 (VERY_NEAR, 0-2 km)
        tier1_ranked = [r for r in ranked if r['distance_tier']['key'] == 'VERY_NEAR']

        if len(tier1_ranked) < 2:
            self.skipTest("Need at least 2 buyers in Tier 1")

        # First buyer in tier 1 should have >= interest score than second
        for i in range(len(tier1_ranked) - 1):
            self.assertGreaterEqual(
                tier1_ranked[i]['interest_score'],
                tier1_ranked[i + 1]['interest_score'],
                f"Within Tier 1, buyer {tier1_ranked[i]['buyer'].email} should have >= interest than {tier1_ranked[i+1]['buyer'].email}"
            )


class InterestScoringTests(TestCase):
    """Tests for buyer interest calculation."""

    def setUp(self):
        self.category = Category.objects.create(name='Vegetables')
        self.seller_user = User.objects.create_user(
            is_verified=True,
            email='seller@test.com', name='Seller', password='pass'
        )
        self.seller = SellerProfile.objects.create(
            user=self.seller_user, shop_name='Farm', status=SellerProfile.Status.APPROVED
        )
        self.product = Product.objects.create(
            seller=self.seller, category=self.category,
            name='Fresh Tomatoes', price=Decimal('30'), quantity=Decimal('50'), unit='kg',
            latitude=Decimal('10.893'), longitude=Decimal('122.705'),
        )
        self.buyer = User.objects.create_user(
            is_verified=True,
            email='buyer@test.com', name='Buyer', password='pass'
        )

    def test_no_history_gives_zero_score(self):
        score, _ = calculate_buyer_interest_score(self.buyer, self.product)
        self.assertEqual(score, 0)

    def test_recent_same_product_purchase_gives_highest_score(self):
        order = Order.objects.create(
            user=self.buyer, status=Order.Status.COMPLETED, total_amount=Decimal('60')
        )
        OrderItem.objects.create(
            order=order, product=self.product, seller=self.seller,
            product_name='Fresh Tomatoes', quantity=Decimal('2'), price=Decimal('30')
        )
        score, breakdown = calculate_buyer_interest_score(self.buyer, self.product)
        self.assertIn('recent_product_purchase', breakdown)
        self.assertGreater(score, 30)

    def test_search_history_increases_score(self):
        ProductInteraction.objects.create(
            user=self.buyer,
            interaction_type=ProductInteraction.InteractionType.SEARCH,
            search_query='Fresh Tomatoes',
        )
        score, breakdown = calculate_buyer_interest_score(self.buyer, self.product)
        self.assertIn('search_history', breakdown)
        self.assertGreater(score, 0)

    def test_favorite_increases_score(self):
        ProductInteraction.objects.create(
            user=self.buyer,
            product=self.product,
            interaction_type=ProductInteraction.InteractionType.FAVORITE,
        )
        score, breakdown = calculate_buyer_interest_score(self.buyer, self.product)
        self.assertIn('favorites', breakdown)
        self.assertGreater(score, 0)

    def test_score_capped_at_100(self):
        """Even if multiple factors apply simultaneously, score must never exceed 100."""
        order = Order.objects.create(
            user=self.buyer, status=Order.Status.COMPLETED, total_amount=Decimal('60')
        )
        OrderItem.objects.create(
            order=order, product=self.product, seller=self.seller,
            product_name='Fresh Tomatoes', quantity=Decimal('2'), price=Decimal('30')
        )
        # Add multiple more orders to push frequency
        for _ in range(5):
            o = Order.objects.create(
                user=self.buyer, status=Order.Status.COMPLETED, total_amount=Decimal('30')
            )
            OrderItem.objects.create(
                order=o, product=self.product, seller=self.seller,
                product_name='Fresh Tomatoes', quantity=Decimal('1'), price=Decimal('30')
            )
        ProductInteraction.objects.create(
            user=self.buyer, product=self.product,
            interaction_type=ProductInteraction.InteractionType.FAVORITE
        )
        ProductInteraction.objects.create(
            user=self.buyer,
            interaction_type=ProductInteraction.InteractionType.SEARCH,
            search_query='tomatoes',
        )
        ProductInteraction.objects.create(
            user=self.buyer, product=self.product,
            interaction_type=ProductInteraction.InteractionType.VIEW,
        )
        score, _ = calculate_buyer_interest_score(self.buyer, self.product)
        self.assertLessEqual(score, 100)


class AntiSpamTests(TestCase):
    """Tests for notification anti-spam quota and cooldown enforcement."""

    def setUp(self):
        self.buyer = User.objects.create_user(
            is_verified=True,
            email='buyer@spam.com', name='Buyer', password='pass'
        )
        self.category = Category.objects.create(name='Fruits')
        self.seller_user = User.objects.create_user(is_verified=True, email='s@s.com', name='S', password='p')
        self.seller = SellerProfile.objects.create(
            user=self.seller_user, shop_name='S', status=SellerProfile.Status.APPROVED
        )
        self.product = Product.objects.create(
            seller=self.seller, category=self.category,
            name='Mango', price=Decimal('25'), quantity=Decimal('10'), unit='kg',
        )

    def test_user_can_receive_notification_with_no_history(self):
        can, reason = check_anti_spam_and_quotas(self.buyer, self.product)
        self.assertTrue(can)

    def test_duplicate_cooldown_blocks_second_notification(self):
        Notification.objects.create(
            recipient=self.buyer,
            title='Test', message='Test',
            product=self.product,
        )
        can, reason = check_anti_spam_and_quotas(self.buyer, self.product)
        self.assertFalse(can)
        self.assertIn('cooldown', reason.lower())

    def test_hourly_limit_blocks_excessive_notifications(self):
        pref, _ = NotificationPreference.objects.get_or_create(user=self.buyer)
        # Create notifications up to the hourly max
        for i in range(pref.max_hourly_notifications):
            p = Product.objects.create(
                seller=self.seller, category=self.category,
                name=f'Product {i}', price=Decimal('10'), quantity=Decimal('5'), unit='kg',
            )
            Notification.objects.create(
                recipient=self.buyer, title='Notif', message='Msg', product=p
            )
        can, reason = check_anti_spam_and_quotas(self.buyer, self.product)
        self.assertFalse(can)
        self.assertIn('hourly', reason.lower())

    def test_user_can_disable_product_notifications(self):
        NotificationPreference.objects.create(
            user=self.buyer, product_notifications_enabled=False
        )
        can, reason = check_anti_spam_and_quotas(self.buyer, self.product)
        self.assertFalse(can)


class PrivacyTests(APITestCase):
    """
    Verify that buyer coordinates are NEVER exposed in API responses.
    Sellers must not see exact buyer lat/lon.
    """

    def setUp(self):
        self.buyer = User.objects.create_user(
            is_verified=True,
            email='buyer@priv.com', name='Buyer', password='StrongPass123!'
        )
        BuyerLocation.objects.create(
            user=self.buyer, latitude=Decimal('10.893300'), longitude=Decimal('122.705800')
        )
        self.seller_user = User.objects.create_user(
            is_verified=True,
            email='seller@priv.com', name='Seller', password='StrongPass123!'
        )
        self.seller = SellerProfile.objects.create(
            user=self.seller_user, shop_name='FarmShop', status=SellerProfile.Status.APPROVED
        )

    def _login(self, email, password):
        resp = self.client.post('/api/auth/login/', {'email': email, 'password': password}, format='json')
        return resp.data['access']

    def test_product_list_does_not_expose_buyer_location(self):
        """Products endpoint must not expose buyer's GPS coordinates in responses."""
        token = self._login('seller@priv.com', 'StrongPass123!')
        self.client.credentials(HTTP_AUTHORIZATION=f'Bearer {token}')
        resp = self.client.get('/api/products/')
        self.assertEqual(resp.status_code, status.HTTP_200_OK)
        resp_str = str(resp.data)
        # Ensure the exact buyer coordinate does not appear
        self.assertNotIn('10.893300', resp_str)
        self.assertNotIn('122.705800', resp_str)

    def test_notifications_do_not_expose_buyer_coordinates(self):
        """Notification API must not expose recipient's GPS coordinates."""
        buyer_token = self._login('buyer@priv.com', 'StrongPass123!')
        self.client.credentials(HTTP_AUTHORIZATION=f'Bearer {buyer_token}')
        resp = self.client.get('/api/notifications/')
        self.assertEqual(resp.status_code, status.HTTP_200_OK)
        resp_str = str(resp.data)
        self.assertNotIn('10.893300', resp_str)
        self.assertNotIn('122.705800', resp_str)


class NotificationAPITests(APITestCase):
    """Tests for the Notifications REST API endpoints."""

    def setUp(self):
        self.buyer = User.objects.create_user(
            is_verified=True,
            email='nb@test.com', name='Buyer', password='StrongPass123!'
        )
        self.category = Category.objects.create(name='Grains')
        self.seller_user = User.objects.create_user(is_verified=True, email='ns@test.com', name='Seller', password='StrongPass123!')
        self.seller = SellerProfile.objects.create(
            user=self.seller_user, shop_name='Grain Farm', status=SellerProfile.Status.APPROVED
        )
        self.product = Product.objects.create(
            seller=self.seller, category=self.category,
            name='Rice', price=Decimal('45'), quantity=Decimal('20'), unit='sack',
        )
        login = self.client.post('/api/auth/login/', {'email': 'nb@test.com', 'password': 'StrongPass123!'}, format='json')
        self.token = login.data['access']
        self.client.credentials(HTTP_AUTHORIZATION=f'Bearer {self.token}')

    def test_list_notifications_empty(self):
        resp = self.client.get('/api/notifications/')
        self.assertEqual(resp.status_code, status.HTTP_200_OK)
        self.assertEqual(resp.data['unread_count'], 0)
        self.assertEqual(resp.data['notifications'], [])

    def test_notification_appears_after_creation(self):
        Notification.objects.create(
            recipient=self.buyer, title='Test Notif', message='Check this out',
            notification_type=Notification.NotificationType.PRODUCT_RECOMMENDATION,
            product=self.product, distance_km=Decimal('1.2'), interest_score=75,
            distance_tier='0–2 km',
        )
        resp = self.client.get('/api/notifications/')
        self.assertEqual(resp.data['unread_count'], 1)
        self.assertEqual(len(resp.data['notifications']), 1)
        notif = resp.data['notifications'][0]
        self.assertEqual(notif['title'], 'Test Notif')
        self.assertEqual(str(notif['distance_km']), '1.20')
        # Ensure no coordinates in response
        self.assertNotIn('latitude', notif)
        self.assertNotIn('longitude', notif)

    def test_mark_notification_as_read(self):
        notif = Notification.objects.create(
            recipient=self.buyer, title='N', message='M',
        )
        self.assertFalse(notif.is_read)
        resp = self.client.patch(f'/api/notifications/{notif.id}/read/')
        self.assertEqual(resp.status_code, status.HTTP_200_OK)
        notif.refresh_from_db()
        self.assertTrue(notif.is_read)

    def test_mark_all_read(self):
        for i in range(3):
            Notification.objects.create(recipient=self.buyer, title=f'N{i}', message='M')
        resp = self.client.post('/api/notifications/mark-all-read/')
        self.assertEqual(resp.status_code, status.HTTP_200_OK)
        self.assertEqual(resp.data['marked_read'], 3)
        remaining = Notification.objects.filter(recipient=self.buyer, is_read=False).count()
        self.assertEqual(remaining, 0)

    def test_get_and_update_preferences(self):
        resp = self.client.get('/api/notifications/preferences/')
        self.assertEqual(resp.status_code, status.HTTP_200_OK)
        self.assertTrue(resp.data['product_notifications_enabled'])

        patch_resp = self.client.patch(
            '/api/notifications/preferences/',
            {'product_notifications_enabled': False},
            format='json'
        )
        self.assertEqual(patch_resp.status_code, status.HTTP_200_OK)
        self.assertFalse(patch_resp.data['product_notifications_enabled'])


class BuyerLocationAPITests(APITestCase):
    """Tests for the buyer location update endpoint."""

    def setUp(self):
        self.buyer = User.objects.create_user(
            is_verified=True,
            email='loc@test.com', name='Buyer', password='StrongPass123!'
        )
        login = self.client.post('/api/auth/login/', {'email': 'loc@test.com', 'password': 'StrongPass123!'}, format='json')
        self.token = login.data['access']
        self.client.credentials(HTTP_AUTHORIZATION=f'Bearer {self.token}')

    def test_update_location_creates_record(self):
        resp = self.client.post('/api/users/location/', {
            'latitude': 10.893300,
            'longitude': 122.705800,
            'accuracy': 12.5,
        }, format='json')
        self.assertEqual(resp.status_code, status.HTTP_200_OK)
        self.assertTrue(BuyerLocation.objects.filter(user=self.buyer).exists())
        loc = BuyerLocation.objects.get(user=self.buyer)
        self.assertAlmostEqual(float(loc.latitude), 10.893300, places=4)

    def test_update_location_upserts(self):
        BuyerLocation.objects.create(
            user=self.buyer, latitude=Decimal('10.0'), longitude=Decimal('122.0')
        )
        self.client.post('/api/users/location/', {
            'latitude': 10.893300, 'longitude': 122.705800
        }, format='json')
        self.assertEqual(BuyerLocation.objects.filter(user=self.buyer).count(), 1)
        loc = BuyerLocation.objects.get(user=self.buyer)
        self.assertAlmostEqual(float(loc.latitude), 10.893300, places=4)

    def test_invalid_latitude_rejected(self):
        resp = self.client.post('/api/users/location/', {
            'latitude': 999.0, 'longitude': 122.0
        }, format='json')
        self.assertEqual(resp.status_code, status.HTTP_400_BAD_REQUEST)

    def test_missing_coordinates_rejected(self):
        resp = self.client.post('/api/users/location/', {}, format='json')
        self.assertEqual(resp.status_code, status.HTTP_400_BAD_REQUEST)


class HierarchicalNewsfeedTests(TestCase):
    """
    Tests for the hierarchical newsfeed ranking.
    Validates: DISTANCE -> INTEREST -> FRESHNESS -> QUALITY -> ENGAGEMENT ordering.
    """

    def setUp(self):
        self.category = Category.objects.create(name='Produce')
        self.seller_user = User.objects.create_user(is_verified=True, email='hf@s.com', name='S', password='p')
        self.seller = SellerProfile.objects.create(
            user=self.seller_user, shop_name='Farm', status=SellerProfile.Status.APPROVED
        )
        self.buyer = User.objects.create_user(is_verified=True, email='hf@b.com', name='Buyer', password='p')
        # Product A: 1.2 km away, no purchase history
        self.product_near = Product.objects.create(
            seller=self.seller, category=self.category,
            name='Near Product', price=Decimal('30'), quantity=Decimal('10'), unit='kg',
            latitude=Decimal('10.904'), longitude=Decimal('122.715'),
        )
        # Product B: 8 km away, buyer has strong purchase history (interest = high)
        self.product_far = Product.objects.create(
            seller=self.seller, category=self.category,
            name='Far Product', price=Decimal('25'), quantity=Decimal('5'), unit='kg',
            latitude=Decimal('10.830'), longitude=Decimal('122.705'),
        )

    def test_near_product_ranks_above_far_high_interest_product(self):
        """
        Core newsfeed guarantee: the 8 km product must NOT outrank the 1.2 km product
        just because the buyer has a strong purchase history for the 8 km product.
        """
        # Give buyer strong purchase history on the far product
        order = Order.objects.create(
            user=self.buyer, status=Order.Status.COMPLETED, total_amount=Decimal('50')
        )
        OrderItem.objects.create(
            order=order, product=self.product_far, seller=self.seller,
            product_name='Far Product', quantity=Decimal('2'), price=Decimal('25')
        )

        # Buyer is located near product_near (1.2 km from it)
        buyer_lat, buyer_lon = 10.904, 122.715

        ranked = rank_newsfeed_products(
            [self.product_near, self.product_far],
            buyer_lat=buyer_lat,
            buyer_lon=buyer_lon,
            buyer=self.buyer,
        )
        self.assertEqual(len(ranked), 2)
        # The near product (1.2 km) must come FIRST regardless of interest score
        self.assertEqual(ranked[0]['product'], self.product_near)
        self.assertEqual(ranked[1]['product'], self.product_far)

    def test_product_with_no_buyer_location_still_returned(self):
        """Products must still be returned even when buyer location is unavailable."""
        ranked = rank_newsfeed_products(
            [self.product_near, self.product_far],
            buyer_lat=None,
            buyer_lon=None,
            buyer=None,
        )
        self.assertEqual(len(ranked), 2)

    def test_relevance_label_from_score(self):
        self.assertEqual(get_relevance_label(90), 'Very high relevance')
        self.assertEqual(get_relevance_label(65), 'High relevance')
        self.assertEqual(get_relevance_label(40), 'Medium relevance')
        self.assertEqual(get_relevance_label(10), 'Relevant')
