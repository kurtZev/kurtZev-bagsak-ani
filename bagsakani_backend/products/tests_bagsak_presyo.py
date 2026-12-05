"""
Comprehensive Test Suite for Bagsak Presyo (Overflowing Supply Alert) Feature.

Tests cover:
1. Model fields, default state (OFF), and helper properties (is_bagsak_currently_active, effective_price)
2. Auto-expiry and auto-deactivation on 0 quantity via check_and_update_bagsak_status()
3. Serializer validation (bagsak_price < original_price, auto discount calculation, future expiry)
4. API endpoints:
   - POST /api/products/<id>/activate-bagsak-presyo/
   - POST /api/products/<id>/end-bagsak-presyo/
   - GET /api/products/bagsak-presyo/
5. Recommendation ranking boost for active Bagsak Presyo products
6. Bagsak Presyo notification pipeline (type BAGSAK_PRESYO, progressive tier reach)
"""

from decimal import Decimal
from datetime import timedelta
from django.test import TestCase
from django.utils import timezone
from rest_framework.test import APIClient
from rest_framework import status

from accounts.models import User, BuyerLocation
from addresses.models import Address
from sellers.models import SellerProfile
from products.models import Category, Product
from notifications.models import Notification, NotificationPreference
from products.services.recommendation_engine import (
    rank_newsfeed_products,
    process_bagsak_presyo_notification,
)


class BagsakPresyoModelAndSerializerTests(TestCase):
    def setUp(self):
        self.seller_user = User.objects.create_user(
            email='seller1@bagsakani.ph',
            name='Test Seller',
            password='Password123!',
            role=User.Role.SELLER,
        )
        self.seller_profile = SellerProfile.objects.create(
            user=self.seller_user,
            shop_name='Barotac Fresh Greens',
            status=SellerProfile.Status.APPROVED,
        )
        self.category = Category.objects.create(name='Vegetables')

    def test_default_state_is_off(self):
        """Rule: Bagsak Presyo must be OPTIONAL and default state must be OFF."""
        product = Product.objects.create(
            seller=self.seller_profile,
            category=self.category,
            name='Fresh Tomatoes',
            price=Decimal('100.00'),
            quantity=Decimal('50.00'),
            unit='kg',
            municipality='Barotac Nuevo',
            district='4th District',
            latitude=Decimal('10.894000'),
            longitude=Decimal('122.703400'),
        )
        self.assertFalse(product.is_bagsak_presyo)
        self.assertFalse(product.bagsak_is_active)
        self.assertFalse(product.is_bagsak_currently_active)
        self.assertEqual(product.effective_price, Decimal('100.00'))

    def test_effective_price_when_active(self):
        """Effective price returns bagsak_price when active, normal price when inactive."""
        product = Product.objects.create(
            seller=self.seller_profile,
            category=self.category,
            name='Excess Tomatoes',
            price=Decimal('100.00'),
            original_price=Decimal('100.00'),
            bagsak_price=Decimal('60.00'),
            is_bagsak_presyo=True,
            bagsak_is_active=True,
            bagsak_quantity=Decimal('30.00'),
            quantity=Decimal('30.00'),
            unit='kg',
            municipality='Barotac Nuevo',
            district='4th District',
            latitude=Decimal('10.894000'),
            longitude=Decimal('122.703400'),
        )
        self.assertTrue(product.is_bagsak_currently_active)
        self.assertEqual(product.effective_price, Decimal('60.00'))

        # Deactivate
        product.bagsak_is_active = False
        product.save()
        self.assertFalse(product.is_bagsak_currently_active)
        self.assertEqual(product.effective_price, Decimal('100.00'))

    def test_auto_expiry_deactivates(self):
        """Expired offers are treated as inactive and auto-deactivated."""
        past_time = timezone.now() - timedelta(hours=2)
        product = Product.objects.create(
            seller=self.seller_profile,
            category=self.category,
            name='Expired Greens',
            price=Decimal('80.00'),
            original_price=Decimal('80.00'),
            bagsak_price=Decimal('40.00'),
            is_bagsak_presyo=True,
            bagsak_is_active=True,
            bagsak_expires_at=past_time,
            quantity=Decimal('20.00'),
            unit='kg',
            municipality='Barotac Nuevo',
            district='4th District',
            latitude=Decimal('10.894000'),
            longitude=Decimal('122.703400'),
        )
        # Property checks expiry dynamically
        self.assertFalse(product.is_bagsak_currently_active)
        self.assertEqual(product.effective_price, Decimal('80.00'))

        # Method persists deactivation
        deactivated = product.check_and_update_bagsak_status()
        self.assertTrue(deactivated)
        product.refresh_from_db()
        self.assertFalse(product.bagsak_is_active)

    def test_zero_quantity_deactivates(self):
        """When bagsak quantity reaches 0, the offer is no longer active."""
        product = Product.objects.create(
            seller=self.seller_profile,
            category=self.category,
            name='Sold Out Surplus',
            price=Decimal('50.00'),
            original_price=Decimal('50.00'),
            bagsak_price=Decimal('25.00'),
            is_bagsak_presyo=True,
            bagsak_is_active=True,
            bagsak_quantity=Decimal('0.00'),
            quantity=Decimal('0.00'),
            unit='kg',
            municipality='Barotac Nuevo',
            district='4th District',
            latitude=Decimal('10.894000'),
            longitude=Decimal('122.703400'),
        )
        self.assertFalse(product.is_bagsak_currently_active)
        self.assertTrue(product.check_and_update_bagsak_status())
        product.refresh_from_db()
        self.assertFalse(product.bagsak_is_active)


class BagsakPresyoAPITests(TestCase):
    def setUp(self):
        self.client = APIClient()

        # Seller
        self.seller_user = User.objects.create_user(
            email='seller_api@bagsakani.ph',
            name='API Seller',
            password='Password123!',
            role=User.Role.SELLER,
        )
        self.seller_profile = SellerProfile.objects.create(
            user=self.seller_user,
            shop_name='Barotac Fields',
            status=SellerProfile.Status.APPROVED,
        )

        # Another seller (unauthorized)
        self.other_seller = User.objects.create_user(
            email='other_seller@bagsakani.ph',
            name='Other Seller',
            password='Password123!',
            role=User.Role.SELLER,
        )
        SellerProfile.objects.create(
            user=self.other_seller,
            shop_name='Other Farm',
            status=SellerProfile.Status.APPROVED,
        )

        self.category = Category.objects.create(name='Fruits')

        self.product = Product.objects.create(
            seller=self.seller_profile,
            category=self.category,
            name='Mango Surplus',
            price=Decimal('120.00'),
            quantity=Decimal('100.00'),
            unit='kg',
            municipality='Barotac Nuevo',
            district='4th District',
            latitude=Decimal('10.894000'),
            longitude=Decimal('122.703400'),
        )

    def test_activate_bagsak_presyo_endpoint(self):
        """Seller can activate Bagsak Presyo via POST /api/products/<id>/activate-bagsak-presyo/"""
        self.client.force_authenticate(user=self.seller_user)
        future_expiry = (timezone.now() + timedelta(days=2)).isoformat()

        response = self.client.post(
            f'/api/products/{self.product.id}/activate-bagsak-presyo/',
            {
                'bagsak_price': '80.00',
                'original_price': '120.00',
                'bagsak_quantity': '50.00',
                'bagsak_reason': 'Overflowing harvest',
                'bagsak_expires_at': future_expiry,
                're_notify': False,
            },
            format='json',
        )
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.product.refresh_from_db()
        self.assertTrue(self.product.is_bagsak_presyo)
        self.assertTrue(self.product.bagsak_is_active)
        self.assertEqual(self.product.bagsak_price, Decimal('80.00'))
        self.assertEqual(self.product.original_price, Decimal('120.00'))
        # Auto-calculated discount: (120 - 80) / 120 = 33.33%
        self.assertAlmostEqual(float(self.product.bagsak_discount_percentage), 33.33, places=1)

    def test_activate_requires_price_lower_than_original(self):
        """Validation rejection if bagsak price is >= original price."""
        self.client.force_authenticate(user=self.seller_user)
        response = self.client.post(
            f'/api/products/{self.product.id}/activate-bagsak-presyo/',
            {
                'bagsak_price': '130.00',  # Higher than 120.00!
            },
            format='json',
        )
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)
        self.assertIn('bagsak_price', response.data)

    def test_only_owner_can_activate(self):
        """Another seller cannot activate Bagsak Presyo on a product they do not own."""
        self.client.force_authenticate(user=self.other_seller)
        response = self.client.post(
            f'/api/products/{self.product.id}/activate-bagsak-presyo/',
            {'bagsak_price': '80.00'},
            format='json',
        )
        self.assertEqual(response.status_code, status.HTTP_403_FORBIDDEN)

    def test_end_bagsak_presyo_endpoint(self):
        """Seller can end an active Bagsak Presyo offer."""
        self.product.is_bagsak_presyo = True
        self.product.bagsak_is_active = True
        self.product.bagsak_price = Decimal('80.00')
        self.product.save()

        self.client.force_authenticate(user=self.seller_user)
        response = self.client.post(f'/api/products/{self.product.id}/end-bagsak-presyo/')
        self.assertEqual(response.status_code, status.HTTP_200_OK)

        self.product.refresh_from_db()
        self.assertFalse(self.product.bagsak_is_active)
        self.assertEqual(self.product.effective_price, Decimal('120.00'))

    def test_bagsak_presyo_list_view(self):
        """GET /api/products/bagsak-presyo/ returns only active offers."""
        # Active product
        self.product.is_bagsak_presyo = True
        self.product.bagsak_is_active = True
        self.product.original_price = Decimal('120.00')
        self.product.bagsak_price = Decimal('70.00')
        self.product.save()

        # Inactive product
        inactive_prod = Product.objects.create(
            seller=self.seller_profile,
            category=self.category,
            name='Normal Papaya',
            price=Decimal('50.00'),
            quantity=Decimal('20.00'),
            unit='kg',
            is_bagsak_presyo=False,
            bagsak_is_active=False,
            municipality='Barotac Nuevo',
            district='4th District',
            latitude=Decimal('10.894000'),
            longitude=Decimal('122.703400'),
        )

        response = self.client.get('/api/products/bagsak-presyo/')
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        results = response.data if isinstance(response.data, list) else response.data.get('results', [])
        ids = [item['id'] for item in results]
        self.assertIn(self.product.id, ids)
        self.assertNotIn(inactive_prod.id, ids)


class BagsakPresyoRankingAndNotificationTests(TestCase):
    def setUp(self):
        self.seller_user = User.objects.create_user(
            email='barotac_seller@bagsakani.ph',
            name='Barotac Seller',
            password='Password123!',
            role=User.Role.SELLER,
        )
        self.seller_profile = SellerProfile.objects.create(
            user=self.seller_user,
            shop_name='Barotac Farm',
            status=SellerProfile.Status.APPROVED,
        )
        self.category = Category.objects.create(name='Vegetables')

        # Buyer in Barotac Nuevo (same municipality)
        self.buyer_near = User.objects.create_user(
            email='buyer_near@bagsakani.ph',
            name='Nearby Buyer',
            password='Password123!',
            role=User.Role.BUYER,
        )
        BuyerLocation.objects.create(
            user=self.buyer_near,
            latitude=Decimal('10.895000'),
            longitude=Decimal('122.704000'),
            municipality='Barotac Nuevo',
            is_within_service_area=True,
        )
        NotificationPreference.objects.create(
            user=self.buyer_near,
        )

    def test_bagsak_presyo_boosted_in_newsfeed_ranking(self):
        """Active Bagsak Presyo products are sorted ahead of regular products within the same tier."""
        # Regular product
        normal_prod = Product.objects.create(
            seller=self.seller_profile,
            category=self.category,
            name='Regular Cabbage',
            price=Decimal('50.00'),
            quantity=Decimal('20.00'),
            unit='kg',
            is_bagsak_presyo=False,
            municipality='Barotac Nuevo',
            district='4th District',
            latitude=Decimal('10.894000'),
            longitude=Decimal('122.703400'),
        )

        # Bagsak Presyo product
        bagsak_prod = Product.objects.create(
            seller=self.seller_profile,
            category=self.category,
            name='Surplus Cabbage Bagsak Presyo',
            price=Decimal('50.00'),
            original_price=Decimal('50.00'),
            bagsak_price=Decimal('30.00'),
            bagsak_discount_percentage=Decimal('40.00'),
            is_bagsak_presyo=True,
            bagsak_is_active=True,
            quantity=Decimal('80.00'),
            unit='kg',
            municipality='Barotac Nuevo',
            district='4th District',
            latitude=Decimal('10.894000'),
            longitude=Decimal('122.703400'),
        )

        ranked = rank_newsfeed_products(
            [normal_prod, bagsak_prod],
            buyer_lat=10.895000,
            buyer_lon=122.704000,
            buyer=self.buyer_near,
        )

        # Bagsak Presyo product should be ranked first
        self.assertEqual(ranked[0]['product'].id, bagsak_prod.id)
        self.assertEqual(ranked[1]['product'].id, normal_prod.id)

    def test_bagsak_presyo_notification_pipeline(self):
        """Bagsak Presyo sends BAGSAK_PRESYO notifications with surplus alert text."""
        bagsak_prod = Product.objects.create(
            seller=self.seller_profile,
            category=self.category,
            name='Bagsak Eggplants',
            price=Decimal('60.00'),
            original_price=Decimal('60.00'),
            bagsak_price=Decimal('35.00'),
            bagsak_discount_percentage=Decimal('41.67'),
            is_bagsak_presyo=True,
            bagsak_is_active=True,
            quantity=Decimal('100.00'),
            unit='kg',
            municipality='Barotac Nuevo',
            district='4th District',
            latitude=Decimal('10.894000'),
            longitude=Decimal('122.703400'),
        )

        result = process_bagsak_presyo_notification(bagsak_prod.id, re_notify=False)
        self.assertEqual(result['status'], 'ok')
        self.assertGreaterEqual(result['notifications_sent'], 1)

        # Verify notification created
        notif = Notification.objects.filter(
            recipient=self.buyer_near,
            product=bagsak_prod,
            notification_type=Notification.NotificationType.BAGSAK_PRESYO,
        ).first()
        self.assertIsNotNone(notif)
        self.assertIn('BAGSAK PRESYO', notif.title)
        self.assertIn('35', notif.message)
