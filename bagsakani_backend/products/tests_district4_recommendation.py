"""
Comprehensive Test Suite for BagSakAni 4th Congressional District of Iloilo Service Range.

Validates all 15 geographic scenarios:
1. Same municipality (Barotac Nuevo to Barotac Nuevo)
2. Neighboring municipality (Barotac Nuevo to Dumangas / Anilao)
3. Another 4th District municipality (Barotac Nuevo to Passi City)
4. Outside 4th District (Iloilo City)
5. GPS enabled (Real-time GPS resolution)
6. GPS disabled / fallback to saved address
7. Saved address only (Delivery address resolution)
8. No location at all (Graceful exclusion)
9. Product posted from each of the 8 official LGUs
10. Multiple buyers with varying distances and interests
11. Distant buyer high interest vs nearby buyer medium interest
12. Duplicate product notifications and anti-spam controls
13. Multiple sellers posting similar products (Hierarchical newsfeed ranking)
14. Coordinates mismatch claimed municipality (Validation rejection)
15. Buyer moving between municipalities (Dynamic location updates)
"""

from decimal import Decimal
from django.test import TestCase
from django.utils import timezone

from accounts.models import User, BuyerLocation
from addresses.models import Address
from sellers.models import SellerProfile
from products.models import Category, Product, ProductInteraction
from notifications.models import Notification, NotificationPreference
from config.district4_boundaries import (
    ILOILO_4TH_DISTRICT_NAMES,
    ILOILO_4TH_DISTRICT_LGUS,
    is_within_4th_district,
    validate_municipality_coordinates,
    normalize_municipality_name,
)
from products.services.recommendation_engine import (
    haversine_distance,
    get_distance_tier,
    resolve_buyer_location,
    calculate_buyer_interest_score,
    rank_buyers_for_product,
    rank_newsfeed_products,
    process_product_notification_and_ranking,
    check_anti_spam_and_quotas,
)
from products.serializers import ProductSerializer


class District4GeographicRecommendationTests(TestCase):
    """
    Test suite covering the 15 required scenarios for the 4th Congressional District of Iloilo.
    """

    def setUp(self):
        # 1. Create Seller in Barotac Nuevo
        self.seller_user = User.objects.create_user(
            email='farmer.barotac@bagsakani.ph',
            name='Farmer Barotac',
            password='Password123!',
            role=User.Role.SELLER,
        )
        self.seller_profile = SellerProfile.objects.create(
            user=self.seller_user,
            shop_name='Barotac Organic Farm',
            status=SellerProfile.Status.APPROVED,
        )

        # 2. Create Category
        self.category_veg = Category.objects.create(name='Vegetables', is_active=True)
        self.category_fruits = Category.objects.create(name='Fruits', is_active=True)

        # 3. Create Sample Product in Barotac Nuevo
        self.product_barotac = Product.objects.create(
            seller=self.seller_profile,
            category=self.category_veg,
            name='Fresh Barotac Native Tomatoes',
            description='Vine-ripened tomatoes grown in Barotac Nuevo',
            price=Decimal('60.00'),
            quantity=Decimal('100.00'),
            unit='kg',
            is_available=True,
            district='4th District',
            municipality='Barotac Nuevo',
            city='Barotac Nuevo',
            barangay='Poblacion',
            province='Iloilo',
            latitude=Decimal('10.894000'),
            longitude=Decimal('122.703400'),
        )

    # --------------------------------------------------------------------------
    # Scenario 1: Same Municipality
    # --------------------------------------------------------------------------
    def test_01_same_municipality(self):
        """Buyer and product in same municipality (Barotac Nuevo) -> Tier 1 (VERY_NEAR)."""
        buyer = User.objects.create_user(
            email='buyer.barotac@bagsakani.ph',
            name='Juan Barotac',
            password='Password123!',
            role=User.Role.BUYER,
        )
        # Buyer in Barotac Nuevo, ~0.8 km from farm
        BuyerLocation.objects.create(
            user=buyer,
            latitude=Decimal('10.899000'),
            longitude=Decimal('122.708000'),
            municipality='Barotac Nuevo',
            is_within_service_area=True,
        )

        ranked = rank_buyers_for_product(self.product_barotac)
        self.assertEqual(len(ranked), 1)
        self.assertEqual(ranked[0]['buyer'], buyer)
        self.assertLess(ranked[0]['distance_km'], 2.0)
        self.assertEqual(ranked[0]['distance_tier']['tier'], 1)
        self.assertEqual(ranked[0]['distance_tier']['label'], '0–2 km')

    # --------------------------------------------------------------------------
    # Scenario 2: Neighboring Municipality
    # --------------------------------------------------------------------------
    def test_02_neighboring_municipality(self):
        """Product in Barotac Nuevo, Buyer in neighboring Dumangas (~7.3 km away) -> Tier 3."""
        buyer_dumangas = User.objects.create_user(
            email='buyer.dumangas@bagsakani.ph',
            name='Maria Dumangas',
            password='Password123!',
            role=User.Role.BUYER,
        )
        # Dumangas town center coordinates
        BuyerLocation.objects.create(
            user=buyer_dumangas,
            latitude=Decimal('10.828600'),
            longitude=Decimal('122.712100'),
            municipality='Dumangas',
            is_within_service_area=True,
        )

        ranked = rank_buyers_for_product(self.product_barotac)
        self.assertEqual(len(ranked), 1)
        self.assertEqual(ranked[0]['buyer'], buyer_dumangas)
        self.assertGreater(ranked[0]['distance_km'], 5.0)
        self.assertLess(ranked[0]['distance_km'], 10.0)
        self.assertEqual(ranked[0]['distance_tier']['tier'], 3)
        self.assertEqual(ranked[0]['distance_tier']['label'], '5–10 km')

    # --------------------------------------------------------------------------
    # Scenario 3: Another 4th District Municipality
    # --------------------------------------------------------------------------
    def test_03_another_4th_district_municipality(self):
        """Product in Barotac Nuevo, Buyer in Passi City (~24 km away, within 4th District)."""
        buyer_passi = User.objects.create_user(
            email='buyer.passi@bagsakani.ph',
            name='Pedro Passi',
            password='Password123!',
            role=User.Role.BUYER,
        )
        # Passi City center
        BuyerLocation.objects.create(
            user=buyer_passi,
            latitude=Decimal('11.105200'),
            longitude=Decimal('122.641700'),
            municipality='Passi City',
            is_within_service_area=True,
        )

        # Distance is ~24 km (> 20 km max notification limit)
        dist = haversine_distance(
            self.product_barotac.latitude, self.product_barotac.longitude,
            11.1052, 122.6417
        )
        self.assertGreater(dist, 20.0)
        self.assertLess(dist, 35.0)

        # In newsfeed, product appears with appropriate distance tier
        feed = rank_newsfeed_products(
            products_list=[self.product_barotac],
            buyer_lat=11.1052,
            buyer_lon=122.6417,
            buyer=buyer_passi,
        )
        self.assertEqual(len(feed), 1)
        self.assertEqual(feed[0]['product'], self.product_barotac)
        self.assertEqual(feed[0]['distance_tier'], '20+ km')

    # --------------------------------------------------------------------------
    # Scenario 4: Outside 4th District (Iloilo City)
    # --------------------------------------------------------------------------
    def test_04_outside_4th_district(self):
        """Buyer in Iloilo City (outside 4th District) should NOT receive recommendations."""
        buyer_iloilo_city = User.objects.create_user(
            email='buyer.iloilocity@bagsakani.ph',
            name='City Buyer',
            password='Password123!',
            role=User.Role.BUYER,
        )
        # Iloilo City Proper: 10.6969, 122.5644 (Outside 4th District)
        BuyerLocation.objects.create(
            user=buyer_iloilo_city,
            latitude=Decimal('10.696900'),
            longitude=Decimal('122.564400'),
            municipality='Iloilo City',
            is_within_service_area=False,
        )

        is_inside, _ = is_within_4th_district(10.6969, 122.5644)
        self.assertFalse(is_inside)

        # Recommendation engine strictly excludes outside buyers
        ranked = rank_buyers_for_product(self.product_barotac)
        self.assertEqual(len(ranked), 0)

    # --------------------------------------------------------------------------
    # Scenario 5: GPS Enabled (Level 1)
    # --------------------------------------------------------------------------
    def test_05_gps_enabled(self):
        """Buyer with GPS active in Dingle resolves location via Level 1 (GPS)."""
        buyer = User.objects.create_user(
            email='gps.buyer@bagsakani.ph',
            name='GPS User',
            password='Password123!',
        )
        # Dingle center
        BuyerLocation.objects.create(
            user=buyer,
            latitude=Decimal('11.002000'),
            longitude=Decimal('122.671000'),
            municipality='Dingle',
            is_within_service_area=True,
        )

        lat, lon, source = resolve_buyer_location(buyer)
        self.assertEqual(source, 'GPS')
        self.assertAlmostEqual(lat, 11.0020, places=4)
        self.assertAlmostEqual(lon, 122.6710, places=4)

    # --------------------------------------------------------------------------
    # Scenario 6: GPS Disabled / Fallback to Saved Address (Level 2)
    # --------------------------------------------------------------------------
    def test_06_gps_disabled_fallback(self):
        """Buyer has no GPS coordinates, falls back to default saved address."""
        buyer = User.objects.create_user(
            email='fallback.buyer@bagsakani.ph',
            name='Fallback User',
            password='Password123!',
        )
        # Buyer has GPS disabled / no BuyerLocation, has saved address
        Address.objects.create(
            user=buyer,
            full_name='Fallback Address',
            phone='09171234567',
            street='Calle Real',
            barangay='Poblacion',
            city='Barotac Nuevo',
            province='Iloilo',
            postal_code='5007',
            latitude=Decimal('10.894000'),
            longitude=Decimal('122.703400'),
            is_default=True,
        )

        lat, lon, source = resolve_buyer_location(buyer)
        self.assertEqual(source, 'ADDRESS_DEFAULT')
        self.assertAlmostEqual(lat, 10.8940, places=4)

    # --------------------------------------------------------------------------
    # Scenario 7: Saved Address Only (Level 3 or Level 4 Municipality)
    # --------------------------------------------------------------------------
    def test_07_saved_address_only(self):
        """Buyer has saved address with city Dingle without coordinates -> resolves center."""
        buyer = User.objects.create_user(
            email='addr.only@bagsakani.ph',
            name='Address Only',
            password='Password123!',
        )
        Address.objects.create(
            user=buyer,
            full_name='Home',
            phone='09170000000',
            street='Main Road',
            barangay='Poblacion',
            city='Dingle',
            province='Iloilo',
            postal_code='5035',
            latitude=None,
            longitude=None,
            is_default=True,
        )

        lat, lon, source = resolve_buyer_location(buyer)
        self.assertEqual(source, 'ADDRESS_MUNICIPALITY')
        dingle_center = ILOILO_4TH_DISTRICT_LGUS['Dingle']
        self.assertAlmostEqual(lat, dingle_center['center_lat'], places=4)
        self.assertAlmostEqual(lon, dingle_center['center_lon'], places=4)

    # --------------------------------------------------------------------------
    # Scenario 8: No Location at All
    # --------------------------------------------------------------------------
    def test_08_no_location_at_all(self):
        """Buyer has neither GPS nor address -> resolved location is None."""
        buyer = User.objects.create_user(
            email='nolocation@bagsakani.ph',
            name='No Location',
            password='Password123!',
        )

        lat, lon, source = resolve_buyer_location(buyer)
        self.assertIsNone(lat)
        self.assertIsNone(lon)
        self.assertEqual(source, 'NONE')

        # Buyer is excluded from location-based ranking
        ranked = rank_buyers_for_product(self.product_barotac)
        self.assertEqual(len(ranked), 0)

    # --------------------------------------------------------------------------
    # Scenario 9: Products Posted from Each of the 8 LGUs
    # --------------------------------------------------------------------------
    def test_09_product_posted_from_each_of_8_lgus(self):
        """Verify products posted from all 8 4th District LGUs are validated and accepted."""
        for lgu_name in ILOILO_4TH_DISTRICT_NAMES:
            lgu_data = ILOILO_4TH_DISTRICT_LGUS[lgu_name]
            payload = {
                'name': f'Fresh Harvest from {lgu_name}',
                'description': f'Locally grown produce in {lgu_name}',
                'price': '50.00',
                'quantity': '20.00',
                'unit': 'kg',
                'category_id': self.category_veg.id,
                'district': '4th District',
                'municipality': lgu_name,
                'city': lgu_name,
                'province': 'Iloilo',
                'latitude': str(lgu_data['center_lat']),
                'longitude': str(lgu_data['center_lon']),
                'is_available': True,
            }

            serializer = ProductSerializer(data=payload)
            self.assertTrue(serializer.is_valid(), f"Failed for LGU: {lgu_name} errors: {serializer.errors}")
            prod = serializer.save(seller=self.seller_profile)
            self.assertEqual(prod.municipality, lgu_name)
            self.assertEqual(prod.district, '4th District')

    # --------------------------------------------------------------------------
    # Scenario 10: Multiple Buyers with Varying Distances and Interests
    # --------------------------------------------------------------------------
    def test_10_multiple_buyers_varying_distances_and_interests(self):
        """Proximity strictly outranks interest across distance tiers."""
        # Buyer A: Tier 1 (1.0 km), Low Interest (20)
        buyer_a = User.objects.create_user(email='buyer.a@test.ph', name='Buyer A', password='pwd')
        BuyerLocation.objects.create(
            user=buyer_a,
            latitude=Decimal('10.899000'),
            longitude=Decimal('122.709000'),
            municipality='Barotac Nuevo',
            is_within_service_area=True,
        )

        # Buyer B: Tier 2 (3.5 km), High Interest (80)
        buyer_b = User.objects.create_user(email='buyer.b@test.ph', name='Buyer B', password='pwd')
        BuyerLocation.objects.create(
            user=buyer_b,
            latitude=Decimal('10.920000'),
            longitude=Decimal('122.725000'),
            municipality='Barotac Nuevo',
            is_within_service_area=True,
        )
        ProductInteraction.objects.create(
            user=buyer_b,
            product=self.product_barotac,
            interaction_type=ProductInteraction.InteractionType.FAVORITE,
        )
        ProductInteraction.objects.create(
            user=buyer_b,
            product=self.product_barotac,
            interaction_type=ProductInteraction.InteractionType.SEARCH,
            search_query='tomatoes',
        )

        ranked = rank_buyers_for_product(self.product_barotac)
        self.assertEqual(len(ranked), 2)
        # Buyer A (Tier 1) MUST rank before Buyer B (Tier 2), even though Buyer B has higher interest
        self.assertEqual(ranked[0]['buyer'], buyer_a)
        self.assertEqual(ranked[0]['distance_tier']['tier'], 1)
        self.assertEqual(ranked[1]['buyer'], buyer_b)
        self.assertEqual(ranked[1]['distance_tier']['tier'], 2)
        self.assertGreater(ranked[1]['interest_score'], ranked[0]['interest_score'])

    # --------------------------------------------------------------------------
    # Scenario 11: Distant Buyer High Interest vs Nearby Buyer Medium Interest
    # --------------------------------------------------------------------------
    def test_11_distant_buyer_high_interest_vs_nearby_buyer_medium_interest(self):
        """Guarantee: 8 km buyer with 95 interest NEVER outranks 1.2 km buyer with 40 interest."""
        nearby_buyer = User.objects.create_user(email='nearby@test.ph', name='Nearby Buyer', password='pwd')
        BuyerLocation.objects.create(
            user=nearby_buyer,
            latitude=Decimal('10.899500'),
            longitude=Decimal('122.709500'),
            municipality='Barotac Nuevo',
            is_within_service_area=True,
        )
        ProductInteraction.objects.create(
            user=nearby_buyer,
            product=self.product_barotac,
            interaction_type=ProductInteraction.InteractionType.VIEW,
        )

        distant_buyer = User.objects.create_user(email='distant@test.ph', name='Distant Buyer', password='pwd')
        # Dumangas town center (~7.3 km away, Tier 3)
        BuyerLocation.objects.create(
            user=distant_buyer,
            latitude=Decimal('10.828600'),
            longitude=Decimal('122.712100'),
            municipality='Dumangas',
            is_within_service_area=True,
        )
        # Generate high interest
        ProductInteraction.objects.create(
            user=distant_buyer,
            product=self.product_barotac,
            interaction_type=ProductInteraction.InteractionType.FAVORITE,
        )
        ProductInteraction.objects.create(
            user=distant_buyer,
            product=self.product_barotac,
            interaction_type=ProductInteraction.InteractionType.SEARCH,
            search_query='Fresh Barotac Native Tomatoes',
        )

        ranked = rank_buyers_for_product(self.product_barotac)
        self.assertEqual(len(ranked), 2)
        self.assertEqual(ranked[0]['buyer'], nearby_buyer)
        self.assertEqual(ranked[1]['buyer'], distant_buyer)

    # --------------------------------------------------------------------------
    # Scenario 12: Duplicate Product Notifications / Anti-Spam
    # --------------------------------------------------------------------------
    def test_12_duplicate_product_notifications_anti_spam(self):
        """Notification anti-spam prevents repeated notifications for the same product."""
        buyer = User.objects.create_user(email='spamcheck@test.ph', name='Spam Check', password='pwd')
        BuyerLocation.objects.create(
            user=buyer,
            latitude=Decimal('10.899000'),
            longitude=Decimal('122.709000'),
            municipality='Barotac Nuevo',
            is_within_service_area=True,
        )

        pref, _ = NotificationPreference.objects.get_or_create(user=buyer)
        pref.cooldown_minutes = 60
        pref.save()

        can_notify, reason = check_anti_spam_and_quotas(buyer, self.product_barotac)
        self.assertTrue(can_notify)

        # Dispatch first notification
        Notification.objects.create(
            recipient=buyer,
            title="Fresh Harvest",
            message="Available now",
            product=self.product_barotac,
        )

        # Immediate second attempt should be blocked on cooldown
        can_notify_again, block_reason = check_anti_spam_and_quotas(buyer, self.product_barotac)
        self.assertFalse(can_notify_again)
        self.assertIn("cooldown", block_reason.lower())

    # --------------------------------------------------------------------------
    # Scenario 13: Multiple Sellers Posting Similar Products
    # --------------------------------------------------------------------------
    def test_13_multiple_sellers_posting_similar_products(self):
        """Newsfeed products ranked hierarchically: distance -> interest -> freshness."""
        # Create second seller in Anilao (~10.5 km away)
        seller2_user = User.objects.create_user(email='seller.anilao@test.ph', name='Seller Anilao', password='pwd')
        seller2_profile = SellerProfile.objects.create(
            user=seller2_user,
            shop_name='Anilao Farm Hub',
            status=SellerProfile.Status.APPROVED,
        )
        product_anilao = Product.objects.create(
            seller=seller2_profile,
            category=self.category_veg,
            name='Anilao Juicy Tomatoes',
            price=Decimal('55.00'),
            quantity=Decimal('50.00'),
            district='4th District',
            municipality='Anilao',
            city='Anilao',
            latitude=Decimal('10.978900'),
            longitude=Decimal('122.751200'),
        )

        # Buyer in Barotac Nuevo
        buyer = User.objects.create_user(email='feedbuyer@test.ph', name='Feed Buyer', password='pwd')
        BuyerLocation.objects.create(
            user=buyer,
            latitude=Decimal('10.894500'),
            longitude=Decimal('122.704000'),
            municipality='Barotac Nuevo',
            is_within_service_area=True,
        )

        # Newsfeed ranking
        feed = rank_newsfeed_products(
            products_list=[product_anilao, self.product_barotac],
            buyer_lat=10.8945,
            buyer_lon=122.7040,
            buyer=buyer,
        )
        # Closer product (Barotac Nuevo: ~0.1 km) MUST appear before Anilao (~10.5 km)
        self.assertEqual(feed[0]['product'], self.product_barotac)
        self.assertEqual(feed[1]['product'], product_anilao)

    # --------------------------------------------------------------------------
    # Scenario 14: Coordinates Mismatch Claimed Municipality Rejected
    # --------------------------------------------------------------------------
    def test_14_coordinates_mismatch_claimed_municipality_rejected(self):
        """Product claiming 'Barotac Nuevo' with Passi City coordinates is rejected (400)."""
        # Passi City center coordinates: 11.1052, 122.6417
        payload = {
            'name': 'Falsely Located Tomatoes',
            'description': 'Claiming Barotac Nuevo but coordinates are Passi City',
            'price': '50.00',
            'quantity': '20.00',
            'category_id': self.category_veg.id,
            'district': '4th District',
            'municipality': 'Barotac Nuevo',
            'latitude': '11.105200',
            'longitude': '122.641700',
            'is_available': True,
        }

        serializer = ProductSerializer(data=payload)
        self.assertFalse(serializer.is_valid())
        self.assertIn('coordinates', str(serializer.errors).lower())

    # --------------------------------------------------------------------------
    # Scenario 15: Buyer Moving Between Municipalities
    # --------------------------------------------------------------------------
    def test_15_buyer_moving_between_municipalities(self):
        """When a buyer updates coordinates from Barotac Nuevo to Passi City, ranking dynamically updates."""
        buyer = User.objects.create_user(email='traveler@test.ph', name='Traveler Buyer', password='pwd')
        loc = BuyerLocation.objects.create(
            user=buyer,
            latitude=Decimal('10.894000'),
            longitude=Decimal('122.703400'),
            municipality='Barotac Nuevo',
            is_within_service_area=True,
        )

        # 1. While in Barotac Nuevo: Tier 1 to Barotac product
        ranked_initial = rank_buyers_for_product(self.product_barotac)
        self.assertEqual(len(ranked_initial), 1)
        self.assertEqual(ranked_initial[0]['distance_tier']['tier'], 1)

        # 2. Buyer moves to Passi City (~24 km away)
        loc.latitude = Decimal('11.105200')
        loc.longitude = Decimal('122.641700')
        loc.municipality = 'Passi City'
        loc.save()

        # Buyer is now beyond 20 km notification limit for Barotac product
        ranked_after_move = rank_buyers_for_product(self.product_barotac)
        self.assertEqual(len(ranked_after_move), 0)

        # But for newsfeed, distance correctly updates to 20+ km tier
        feed = rank_newsfeed_products(
            products_list=[self.product_barotac],
            buyer_lat=float(loc.latitude),
            buyer_lon=float(loc.longitude),
            buyer=buyer,
        )
        self.assertEqual(feed[0]['distance_tier'], '20+ km')
        self.assertGreater(feed[0]['distance_km'], 20.0)
