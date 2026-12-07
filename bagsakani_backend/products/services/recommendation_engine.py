"""
BagSakAni Location-First Smart Notification & Newsfeed Recommendation Engine.

Core Principle: NEAREST FIRST -> THEN WHO WANTS IT.

When a seller posts a product:
1. Product Location is retrieved.
2. Candidate buyers are filtered and grouped by geographic distance (Stage 1).
3. Within each distance tier, buyer interest is calculated and ranked (Stage 2).
4. Progressive notifications are dispatched from nearest tier outward with anti-spam limits.
5. Newsfeed products are ranked hierarchically:
   DISTANCE -> BAGSAK PRESYO STATUS -> INTEREST -> DISCOUNT VALUE ->
   FRESHNESS -> AVAILABLE SUPPLY -> QUALITY -> ENGAGEMENT.

Bagsak Presyo (Overflowing Supply Alert):
- A dedicated notification path for surplus/discounted products.
- Same geographic algorithm (4th District, Iloilo), progressive expansion.
- Personalized notification copy based on buyer interest profile.
- Anti-spam rules apply to Bagsak Presyo alerts.
"""

import math
import logging
import threading
from datetime import timedelta
from decimal import Decimal
from django.utils import timezone
from django.db.models import Q, F, Count
from django.contrib.auth import get_user_model

from config.recommendation_settings import (
    DISTANCE_TIERS,
    UNKNOWN_DISTANCE_TIER,
    INTEREST_WEIGHTS,
    NOTIFICATION_LIMITS,
    TARGET_MIN_NOTIFICATION_REACH,
    MAX_NOTIFICATION_DISTANCE_KM,
)
from config.district4_boundaries import (
    ILOILO_4TH_DISTRICT_LGUS,
    is_within_4th_district,
    normalize_municipality_name,
)
from products.models import Product, ProductInteraction, Category
from products.services.requirement_matching import MATCH_SORT, evaluate as evaluate_requirements
from orders.models import Order, OrderItem
from addresses.models import Address
from notifications.models import Notification, NotificationPreference

logger = logging.getLogger(__name__)
User = get_user_model()


# ==============================================================================
# 1. GEOGRAPHIC DISTANCE (Haversine Formula)
# ==============================================================================

EARTH_RADIUS_KM = 6371.0088


def haversine_distance(lat1, lon1, lat2, lon2) -> float:
    """
    Calculates great-circle distance between two geographic coordinates in kilometers
    using the Haversine formula.

    Returns:
        float: Distance in kilometers, or 999999.0 if coordinates are invalid.
    """
    try:
        if lat1 is None or lon1 is None or lat2 is None or lon2 is None:
            return 999999.0

        lat1_f = float(lat1)
        lon1_f = float(lon1)
        lat2_f = float(lat2)
        lon2_f = float(lon2)

        # Convert decimal degrees to radians
        d_lat = math.radians(lat2_f - lat1_f)
        d_lon = math.radians(lon2_f - lon1_f)
        rad_lat1 = math.radians(lat1_f)
        rad_lat2 = math.radians(lat2_f)

        a = (math.sin(d_lat / 2.0) ** 2 +
             math.cos(rad_lat1) * math.cos(rad_lat2) * math.sin(d_lon / 2.0) ** 2)
        c = 2.0 * math.asin(math.sqrt(max(0.0, min(1.0, a))))

        return EARTH_RADIUS_KM * c
    except (ValueError, TypeError) as e:
        logger.warning(f"Error calculating Haversine distance: {e}")
        return 999999.0


def get_distance_tier(distance_km: float) -> dict:
    """
    Maps a distance in kilometers to a configured Distance Tier.
    """
    if distance_km is None or distance_km >= 9999.0:
        return UNKNOWN_DISTANCE_TIER

    for tier in DISTANCE_TIERS:
        if tier['min_km'] <= distance_km < tier['max_km']:
            return tier

    # If beyond max tier, map to the farthest tier
    return DISTANCE_TIERS[-1]


# ==============================================================================
# 2. BUYER LOCATION RESOLUTION & FALLBACK
# ==============================================================================

def resolve_buyer_location(buyer) -> tuple[float | None, float | None, str]:
    """
    Resolves buyer's location following the strict 4-level fallback hierarchy:
    Level 1: Real-time GPS location (if present in BuyerLocation)
    Level 2: Default saved delivery address coordinates (or center coords of 4th District city)
    Level 3: Any saved address coordinates (or center coords of 4th District city)
    Level 4: Selected 4th District municipality (from BuyerLocation)
    Fallback: None, None (No location-based ranking available)

    Returns:
        tuple (latitude, longitude, source_str)
    """
    # 1. Real-time / Recent GPS location
    if hasattr(buyer, 'recent_location') and buyer.recent_location:
        loc = buyer.recent_location
        if loc.latitude is not None and loc.longitude is not None:
            return float(loc.latitude), float(loc.longitude), 'GPS'

    # 2. Saved Buyer Address (Default address first)
    default_addr = Address.objects.filter(
        user=buyer,
        is_default=True,
    ).first()
    if default_addr:
        if default_addr.latitude is not None and default_addr.longitude is not None:
            return float(default_addr.latitude), float(default_addr.longitude), 'ADDRESS_DEFAULT'
        # Fallback to default address municipality center coordinates if in 4th District
        if default_addr.city:
            norm_city = normalize_municipality_name(default_addr.city)
            if norm_city in ILOILO_4TH_DISTRICT_LGUS:
                lgu = ILOILO_4TH_DISTRICT_LGUS[norm_city]
                return float(lgu['center_lat']), float(lgu['center_lon']), 'ADDRESS_MUNICIPALITY'

    # 3. Any saved address with coordinates
    any_addr = Address.objects.filter(
        user=buyer,
        latitude__isnull=False,
        longitude__isnull=False
    ).first()
    if any_addr:
        return float(any_addr.latitude), float(any_addr.longitude), 'ADDRESS_ANY'

    # Check if any saved address has city matching 4th District
    any_city_addr = Address.objects.filter(user=buyer).exclude(city='').first()
    if any_city_addr:
        norm_city = normalize_municipality_name(any_city_addr.city)
        if norm_city in ILOILO_4TH_DISTRICT_LGUS:
            lgu = ILOILO_4TH_DISTRICT_LGUS[norm_city]
            return float(lgu['center_lat']), float(lgu['center_lon']), 'ADDRESS_MUNICIPALITY'

    # 4. Selected 4th District Municipality from BuyerLocation
    if hasattr(buyer, 'recent_location') and buyer.recent_location:
        muni = buyer.recent_location.municipality
        if muni:
            norm_muni = normalize_municipality_name(muni)
            if norm_muni in ILOILO_4TH_DISTRICT_LGUS:
                lgu = ILOILO_4TH_DISTRICT_LGUS[norm_muni]
                return float(lgu['center_lat']), float(lgu['center_lon']), 'MUNICIPALITY_SELECTED'

    return None, None, 'NONE'


# ==============================================================================
# 3. BUYER INTEREST SCORING ENGINE
# ==============================================================================

def calculate_buyer_interest_score(buyer, product) -> tuple[int, dict]:
    """
    Computes a personalized interest score (0 to 100) for a buyer regarding a product.

    Factors:
    1. Recent Purchases (Highest priority):
       - Same product recently: +35
       - Same category recently: +25
       - Related category recently: +10
    2. Purchase Frequency:
       - Frequently buys the category: +15
    3. Search History:
       - Searched for product name or category in last 14 days: +15
    4. Product Views:
       - Viewed similar products or this product in last 7 days: +10
    5. Wishlist / Favorites:
       - Favorited product, category, or seller: +15
    6. Seller Relationship:
       - Prior purchase from or interaction with this seller: +10

    Returns:
        tuple (total_score: int, breakdown: dict)
    """
    now = timezone.now()
    score = 0
    breakdown = {}

    thirty_days_ago = now - timedelta(days=30)
    fourteen_days_ago = now - timedelta(days=14)
    seven_days_ago = now - timedelta(days=7)

    # --------------------------------------------------------------------------
    # Factor 1: Recent Purchase History
    # --------------------------------------------------------------------------
    has_same_product_order = OrderItem.objects.filter(
        order__user=buyer,
        product=product,
        order__created_at__gte=thirty_days_ago,
        order__status__in=[Order.Status.COMPLETED, Order.Status.TO_RECEIVE, Order.Status.TO_SHIP]
    ).exists()

    if has_same_product_order:
        pts = INTEREST_WEIGHTS['SAME_PRODUCT_RECENT_PURCHASE']
        score += pts
        breakdown['recent_product_purchase'] = pts
    elif product.category_id:
        has_same_category_order = OrderItem.objects.filter(
            order__user=buyer,
            product__category_id=product.category_id,
            order__created_at__gte=thirty_days_ago,
            order__status__in=[Order.Status.COMPLETED, Order.Status.TO_RECEIVE, Order.Status.TO_SHIP]
        ).exists()

        if has_same_category_order:
            pts = INTEREST_WEIGHTS['SAME_CATEGORY_RECENT_PURCHASE']
            score += pts
            breakdown['recent_category_purchase'] = pts
        else:
            # Any purchase in last 30 days
            has_any_recent = Order.objects.filter(
                user=buyer,
                created_at__gte=thirty_days_ago,
                status__in=[Order.Status.COMPLETED, Order.Status.TO_RECEIVE, Order.Status.TO_SHIP]
            ).exists()
            if has_any_recent:
                pts = INTEREST_WEIGHTS['RELATED_CATEGORY_PURCHASE']
                score += pts
                breakdown['recent_general_purchase'] = pts

    # --------------------------------------------------------------------------
    # Factor 2: Purchase Frequency in this Category
    # --------------------------------------------------------------------------
    if product.category_id:
        category_order_count = OrderItem.objects.filter(
            order__user=buyer,
            product__category_id=product.category_id,
            order__status=Order.Status.COMPLETED
        ).count()

        if category_order_count >= 3:
            pts = INTEREST_WEIGHTS['CATEGORY_PURCHASE_FREQUENCY']
            score += pts
            breakdown['category_frequency'] = pts
        elif category_order_count >= 1:
            pts = round(INTEREST_WEIGHTS['CATEGORY_PURCHASE_FREQUENCY'] * 0.5)
            score += pts
            breakdown['category_frequency'] = pts

    # --------------------------------------------------------------------------
    # Factor 3: Search History
    # --------------------------------------------------------------------------
    # Check if buyer recently searched for product name, keywords, or category name
    search_terms = []
    if product.name:
        search_terms.append(product.name.lower())
        # Add primary word (e.g. 'Tomatoes' from 'Fresh Tomatoes')
        words = [w.lower() for w in product.name.split() if len(w) > 2]
        search_terms.extend(words)
    if product.category:
        search_terms.append(product.category.name.lower())

    search_filter = Q()
    for term in search_terms:
        search_filter |= Q(search_query__icontains=term)

    if search_filter:
        recent_search_match = ProductInteraction.objects.filter(
            user=buyer,
            interaction_type=ProductInteraction.InteractionType.SEARCH,
            created_at__gte=fourteen_days_ago
        ).filter(search_filter).exists()

        if recent_search_match:
            pts = INTEREST_WEIGHTS['RECENT_SEARCH_MATCH']
            score += pts
            breakdown['search_history'] = pts

    # --------------------------------------------------------------------------
    # Factor 4: Product Views
    # --------------------------------------------------------------------------
    view_query = Q(product=product)
    if product.category_id:
        view_query |= Q(category_id=product.category_id)

    recent_views = ProductInteraction.objects.filter(
        user=buyer,
        interaction_type=ProductInteraction.InteractionType.VIEW,
        created_at__gte=seven_days_ago
    ).filter(view_query).count()

    if recent_views > 0:
        pts = min(INTEREST_WEIGHTS['PRODUCT_VIEW_MATCH'], recent_views * 5)
        score += pts
        breakdown['product_views'] = pts

    # --------------------------------------------------------------------------
    # Factor 5: Wishlist / Favorites
    # --------------------------------------------------------------------------
    favorite_match = ProductInteraction.objects.filter(
        user=buyer,
        interaction_type=ProductInteraction.InteractionType.FAVORITE
    ).filter(
        Q(product=product) |
        (Q(category_id=product.category_id) if product.category_id else Q()) |
        (Q(seller_id=product.seller_id) if product.seller_id else Q())
    ).exists()

    if favorite_match:
        pts = INTEREST_WEIGHTS['FAVORITE_MATCH']
        score += pts
        breakdown['favorites'] = pts

    # --------------------------------------------------------------------------
    # Factor 6: Seller Relationship
    # --------------------------------------------------------------------------
    if product.seller_id:
        has_bought_from_seller = OrderItem.objects.filter(
            order__user=buyer,
            seller_id=product.seller_id,
            order__status__in=[Order.Status.COMPLETED, Order.Status.TO_RECEIVE]
        ).exists()

        if has_bought_from_seller:
            pts = INTEREST_WEIGHTS['SELLER_RELATIONSHIP']
            score += pts
            breakdown['seller_relationship'] = pts

    # Ensure score does not exceed 100
    final_score = min(score, INTEREST_WEIGHTS['MAX_SCORE'])
    return final_score, breakdown


class BuyerInterestProfile:
    """
    The buyer's history behind :func:`calculate_buyer_interest_score`, loaded
    once (seven queries) so scoring many products costs no further queries.

    The newsfeed ranks every product matching the buyer's filters, and the
    per-product function runs about seven queries for each of them -- each a
    network round trip to the database. ``score()`` applies exactly the same
    rules and weights to the preloaded data; tests_recommendation pins the two
    to the same results.
    """

    _RECENT_STATUSES = (Order.Status.COMPLETED, Order.Status.TO_RECEIVE, Order.Status.TO_SHIP)

    def __init__(self, buyer, now=None):
        from collections import Counter

        now = now or timezone.now()
        thirty_days_ago = now - timedelta(days=30)
        fourteen_days_ago = now - timedelta(days=14)
        seven_days_ago = now - timedelta(days=7)

        recent_items = OrderItem.objects.filter(
            order__user=buyer,
            order__created_at__gte=thirty_days_ago,
            order__status__in=self._RECENT_STATUSES,
        ).values_list('product_id', 'product__category_id')
        self.recent_product_ids = set()
        self.recent_category_ids = set()
        for product_id, category_id in recent_items:
            self.recent_product_ids.add(product_id)
            self.recent_category_ids.add(category_id)
        self.has_any_recent_order = Order.objects.filter(
            user=buyer,
            created_at__gte=thirty_days_ago,
            status__in=self._RECENT_STATUSES,
        ).exists()

        self.completed_by_category = Counter(dict(
            OrderItem.objects.filter(order__user=buyer, order__status=Order.Status.COMPLETED)
            .values('product__category_id')
            .annotate(n=Count('id'))
            .values_list('product__category_id', 'n')
        ))

        self.recent_searches = [
            (query or '').lower()
            for query in ProductInteraction.objects.filter(
                user=buyer,
                interaction_type=ProductInteraction.InteractionType.SEARCH,
                created_at__gte=fourteen_days_ago,
            ).values_list('search_query', flat=True)
        ]

        self.views_by_product = Counter()
        self.views_by_category = Counter()
        self.views_by_both = Counter()
        for product_id, category_id in ProductInteraction.objects.filter(
            user=buyer,
            interaction_type=ProductInteraction.InteractionType.VIEW,
            created_at__gte=seven_days_ago,
        ).values_list('product_id', 'category_id'):
            self.views_by_product[product_id] += 1
            self.views_by_category[category_id] += 1
            self.views_by_both[(product_id, category_id)] += 1

        self.favorite_product_ids = set()
        self.favorite_category_ids = set()
        self.favorite_seller_ids = set()
        for product_id, category_id, seller_id in ProductInteraction.objects.filter(
            user=buyer,
            interaction_type=ProductInteraction.InteractionType.FAVORITE,
        ).values_list('product_id', 'category_id', 'seller_id'):
            self.favorite_product_ids.add(product_id)
            self.favorite_category_ids.add(category_id)
            self.favorite_seller_ids.add(seller_id)

        self.bought_from_seller_ids = set(
            OrderItem.objects.filter(
                order__user=buyer,
                order__status__in=[Order.Status.COMPLETED, Order.Status.TO_RECEIVE],
            ).values_list('seller_id', flat=True)
        )

    def score(self, product) -> tuple[int, dict]:
        score = 0
        breakdown = {}
        category_id = product.category_id

        # Factor 1: recent purchases
        if product.pk in self.recent_product_ids:
            pts = INTEREST_WEIGHTS['SAME_PRODUCT_RECENT_PURCHASE']
            score += pts
            breakdown['recent_product_purchase'] = pts
        elif category_id:
            if category_id in self.recent_category_ids:
                pts = INTEREST_WEIGHTS['SAME_CATEGORY_RECENT_PURCHASE']
                score += pts
                breakdown['recent_category_purchase'] = pts
            elif self.has_any_recent_order:
                pts = INTEREST_WEIGHTS['RELATED_CATEGORY_PURCHASE']
                score += pts
                breakdown['recent_general_purchase'] = pts

        # Factor 2: purchase frequency in this category
        if category_id:
            category_order_count = self.completed_by_category.get(category_id, 0)
            if category_order_count >= 3:
                pts = INTEREST_WEIGHTS['CATEGORY_PURCHASE_FREQUENCY']
                score += pts
                breakdown['category_frequency'] = pts
            elif category_order_count >= 1:
                pts = round(INTEREST_WEIGHTS['CATEGORY_PURCHASE_FREQUENCY'] * 0.5)
                score += pts
                breakdown['category_frequency'] = pts

        # Factor 3: search history (case-insensitive substring, like icontains)
        search_terms = []
        if product.name:
            search_terms.append(product.name.lower())
            search_terms.extend(w.lower() for w in product.name.split() if len(w) > 2)
        if product.category:
            search_terms.append(product.category.name.lower())
        if search_terms and any(term in query for query in self.recent_searches for term in search_terms):
            pts = INTEREST_WEIGHTS['RECENT_SEARCH_MATCH']
            score += pts
            breakdown['search_history'] = pts

        # Factor 4: views of this product or its category
        recent_views = self.views_by_product.get(product.pk, 0)
        if category_id:
            recent_views += self.views_by_category.get(category_id, 0)
            recent_views -= self.views_by_both.get((product.pk, category_id), 0)
        if recent_views > 0:
            pts = min(INTEREST_WEIGHTS['PRODUCT_VIEW_MATCH'], recent_views * 5)
            score += pts
            breakdown['product_views'] = pts

        # Factor 5: favorites (product, category or seller)
        if (
            product.pk in self.favorite_product_ids
            or (category_id and category_id in self.favorite_category_ids)
            or (product.seller_id and product.seller_id in self.favorite_seller_ids)
        ):
            pts = INTEREST_WEIGHTS['FAVORITE_MATCH']
            score += pts
            breakdown['favorites'] = pts

        # Factor 6: seller relationship
        if product.seller_id and product.seller_id in self.bought_from_seller_ids:
            pts = INTEREST_WEIGHTS['SELLER_RELATIONSHIP']
            score += pts
            breakdown['seller_relationship'] = pts

        return min(score, INTEREST_WEIGHTS['MAX_SCORE']), breakdown


# ==============================================================================
# 4. TWO-STAGE RECOMMENDATION ALGORITHM
# ==============================================================================

def rank_buyers_for_product(product) -> list[dict]:
    """
    Executes the strict Two-Stage Recommendation Algorithm:
    Stage 1: Location Filtering (Find buyers, calculate distance, sort by distance into tiers)
    Stage 2: Interest Ranking (Within each distance tier, calculate buyer interest and rank)

    Guarantee: A 25 km buyer with 100 interest will NEVER outrank a 1.2 km buyer.

    Returns:
        list of dicts containing buyer details, distance, distance tier, and interest score.
    """
    if product.latitude is None or product.longitude is None:
        logger.info(f"Product {product.id} ({product.name}) has no location coordinates. Skipping location ranking.")
        return []

    prod_lat = float(product.latitude)
    prod_lon = float(product.longitude)

    # Validate that product is located within 4th District service area
    is_prod_in_district, _ = is_within_4th_district(prod_lat, prod_lon)
    if not is_prod_in_district:
        logger.info(f"Product {product.id} ({product.name}) location ({prod_lat}, {prod_lon}) is outside 4th District. Skipping recommendations.")
        return []

    # Candidate buyers: active users, excluding product seller's own user account
    seller_user_id = product.seller.user_id if product.seller else None
    buyers_qs = User.objects.filter(is_active=True).select_related('recent_location')
    if seller_user_id:
        buyers_qs = buyers_qs.exclude(id=seller_user_id)

    # Dictionary grouping candidate buyers by distance tier sort_order
    tier_groups: dict[int, list[dict]] = {tier['sort_order']: [] for tier in DISTANCE_TIERS}

    for buyer in buyers_qs:
        lat, lon, loc_source = resolve_buyer_location(buyer)
        if lat is None or lon is None:
            # Buyers without location cannot be placed in geographic tiers
            continue

        # Service Range: Buyer must be within the 4th District of Iloilo
        is_buyer_in_district, matched_lgu = is_within_4th_district(lat, lon)
        if not is_buyer_in_district:
            continue

        dist_km = haversine_distance(prod_lat, prod_lon, lat, lon)
        if dist_km > MAX_NOTIFICATION_DISTANCE_KM:
            # Beyond max notification boundary
            continue

        tier = get_distance_tier(dist_km)
        tier_sort = tier.get('sort_order', 4)

        tier_groups.setdefault(tier_sort, []).append({
            'buyer': buyer,
            'distance_km': round(dist_km, 2),
            'distance_tier': tier,
            'location_source': loc_source,
            'matched_municipality': matched_lgu,
        })

    # Stage 2: Within each tier, calculate interest score and sort
    final_ranked_buyers = []

    # Iterate through tiers in strict ascending sort_order: Tier 1 (0-2km) -> Tier 2 (2-5km) -> ...
    for sort_order in sorted(tier_groups.keys()):
        buyers_in_tier = tier_groups[sort_order]
        if not buyers_in_tier:
            continue

        for item in buyers_in_tier:
            interest_score, breakdown = calculate_buyer_interest_score(item['buyer'], product)
            item['interest_score'] = interest_score
            item['breakdown'] = breakdown

        # Sort within this distance tier: Highest interest first, then closest distance
        buyers_in_tier.sort(key=lambda x: (-x['interest_score'], x['distance_km']))
        final_ranked_buyers.extend(buyers_in_tier)

    return final_ranked_buyers


# ==============================================================================
# 5. PROGRESSIVE NOTIFICATION EXPANSION & ANTI-SPAM
# ==============================================================================

def check_anti_spam_and_quotas(buyer, product) -> tuple[bool, str]:
    """
    Validates buyer notification preferences and anti-spam constraints:
    - User has product notifications enabled
    - Cooldown since last notification for same product
    - Hourly notification limit
    - Daily notification limit

    Returns:
        tuple (can_notify: bool, reason: str)
    """
    pref, _ = NotificationPreference.objects.get_or_create(user=buyer)
    if not pref.product_notifications_enabled:
        return False, "User disabled product notifications"

    now = timezone.now()

    # 1. Duplicate notification cooldown for this product
    cooldown_window = now - timedelta(minutes=pref.cooldown_minutes)
    recent_dup = Notification.objects.filter(
        recipient=buyer,
        product=product,
        created_at__gte=cooldown_window
    ).exists()
    if recent_dup:
        return False, f"Product notification on cooldown ({pref.cooldown_minutes}m)"

    # 2. Hourly quota check
    one_hour_ago = now - timedelta(hours=1)
    hourly_count = Notification.objects.filter(
        recipient=buyer,
        created_at__gte=one_hour_ago
    ).count()
    if hourly_count >= pref.max_hourly_notifications:
        return False, f"Hourly notification quota reached ({pref.max_hourly_notifications}/hr)"

    # 3. Daily quota check
    one_day_ago = now - timedelta(days=1)
    daily_count = Notification.objects.filter(
        recipient=buyer,
        created_at__gte=one_day_ago
    ).count()
    if daily_count >= pref.max_daily_notifications:
        return False, f"Daily notification quota reached ({pref.max_daily_notifications}/day)"

    return True, "OK"


def process_product_notification_and_ranking(product_id: int) -> dict:
    """
    Processes notification dispatch for a newly posted product.
    Implements Progressive Notification Expansion:
    1. Notifies qualified buyers in Tier 1 (0–2 km).
    2. If engagement/reach < TARGET_MIN_NOTIFICATION_REACH, expands to Tier 2 (2–5 km).
    3. If still necessary, expands to Tier 3 (5–10 km).
    4. Tiers 4 & 5 are not sent spam push alerts; they appear in personalized newsfeed.

    Returns summary of notifications created.
    """
    try:
        product = Product.objects.select_related('seller', 'category').get(id=product_id)
    except Product.DoesNotExist:
        logger.error(f"Product id {product_id} not found for notification processing.")
        return {'status': 'error', 'message': 'Product not found'}

    ranked_buyers = rank_buyers_for_product(product)
    if not ranked_buyers:
        return {'status': 'ok', 'notifications_sent': 0, 'reason': 'No candidate nearby buyers'}

    notifications_to_create = []
    sent_count = 0
    expanded_tiers_used = []
    muni_name = product.municipality or "4th District"

    # Group ranked buyers by tier
    buyers_by_tier: dict[int, list[dict]] = {}
    for item in ranked_buyers:
        tier_num = item['distance_tier']['tier']
        buyers_by_tier.setdefault(tier_num, []).append(item)

    # Step 1: Tier 1 (0–2 km) - VERY NEAR
    tier1_candidates = buyers_by_tier.get(1, [])
    for item in tier1_candidates:
        can_notify, reason = check_anti_spam_and_quotas(item['buyer'], product)
        # In Tier 1, notify if interest meets Tier 1 threshold (default 20)
        if can_notify and item['interest_score'] >= item['distance_tier']['min_interest_for_notification']:
            ranking_score = 1000 + item['interest_score']
            notifications_to_create.append(
                Notification(
                    recipient=item['buyer'],
                    title=f"Fresh Harvest in {muni_name}: {product.name}",
                    message=f"Local harvest available {item['distance_km']} km away in {muni_name}: {product.name} at ₱{product.price:.0f}/{product.unit or 'kg'}.",
                    notification_type=Notification.NotificationType.PRODUCT_RECOMMENDATION,
                    product=product,
                    distance_km=Decimal(str(item['distance_km'])),
                    interest_score=item['interest_score'],
                    ranking_score=ranking_score,
                    distance_tier=item['distance_tier']['label'],
                )
            )
            sent_count += 1

    expanded_tiers_used.append(1)

    # Step 2: Expand to Tier 2 (2–5 km) if needed
    if sent_count < TARGET_MIN_NOTIFICATION_REACH:
        tier2_candidates = buyers_by_tier.get(2, [])
        for item in tier2_candidates:
            can_notify, reason = check_anti_spam_and_quotas(item['buyer'], product)
            # Tier 2 requires higher interest (>= 50)
            if can_notify and item['interest_score'] >= item['distance_tier']['min_interest_for_notification']:
                ranking_score = 800 + item['interest_score']
                notifications_to_create.append(
                    Notification(
                        recipient=item['buyer'],
                        title=f"Fresh Harvest in {muni_name}: {product.name}",
                        message=f"{product.name} is available {item['distance_km']} km away in {muni_name} at ₱{product.price:.0f}/{product.unit or 'kg'}.",
                        notification_type=Notification.NotificationType.PRODUCT_RECOMMENDATION,
                        product=product,
                        distance_km=Decimal(str(item['distance_km'])),
                        interest_score=item['interest_score'],
                        ranking_score=ranking_score,
                        distance_tier=item['distance_tier']['label'],
                    )
                )
                sent_count += 1
        expanded_tiers_used.append(2)

    # Step 3: Expand to Tier 3 (5–10 km) if still necessary
    if sent_count < TARGET_MIN_NOTIFICATION_REACH:
        tier3_candidates = buyers_by_tier.get(3, [])
        for item in tier3_candidates:
            can_notify, reason = check_anti_spam_and_quotas(item['buyer'], product)
            # Tier 3 requires high interest (>= 75)
            if can_notify and item['interest_score'] >= item['distance_tier']['min_interest_for_notification']:
                ranking_score = 600 + item['interest_score']
                notifications_to_create.append(
                    Notification(
                        recipient=item['buyer'],
                        title=f"Produce from {muni_name}: {product.name}",
                        message=f"{product.name} posted {item['distance_km']} km away in {muni_name} at ₱{product.price:.0f}/{product.unit or 'kg'}.",
                        notification_type=Notification.NotificationType.PRODUCT_RECOMMENDATION,
                        product=product,
                        distance_km=Decimal(str(item['distance_km'])),
                        interest_score=item['interest_score'],
                        ranking_score=ranking_score,
                        distance_tier=item['distance_tier']['label'],
                    )
                )
                sent_count += 1
        expanded_tiers_used.append(3)

    # Bulk create notifications
    if notifications_to_create:
        Notification.objects.bulk_create(notifications_to_create)

    return {
        'status': 'ok',
        'product_id': product_id,
        'notifications_sent': len(notifications_to_create),
        'tiers_processed': expanded_tiers_used,
        'total_candidates_evaluated': len(ranked_buyers),
    }


def trigger_product_notification_async(product_id: int):
    """
    Triggers notification processing in a daemon background thread so product publishing
    remains sub-second and non-blocking for sellers.
    Ensures db connection is properly closed when thread completes.
    """
    import sys
    from django.db import connection

    # During testing, run synchronously or catch errors cleanly to avoid SQLite in-memory threading locks
    if 'test' in sys.argv:
        try:
            return process_product_notification_and_ranking(product_id)
        except Exception as e:
            logger.warning(f"Synchronous test notification processing: {e}")
            return None

    def _safe_worker():
        try:
            process_product_notification_and_ranking(product_id)
        except Exception as e:
            logger.warning(f"Notification processing worker exception for product {product_id}: {e}")
        finally:
            connection.close()

    thread = threading.Thread(
        target=_safe_worker,
        daemon=True,
        name=f"ProductNotificationWorker-{product_id}"
    )
    thread.start()
    return thread



# ==============================================================================
# 6. HIERARCHICAL NEWSFEED RANKING
# ==============================================================================

def get_relevance_label(interest_score: int) -> str:
    """Returns human-readable relevance label from interest score."""
    if interest_score >= 85:
        return "Very high relevance"
    elif interest_score >= 60:
        return "High relevance"
    elif interest_score >= 35:
        return "Medium relevance"
    return "Relevant"


def rank_newsfeed_products(products_list, buyer_lat=None, buyer_lon=None, buyer=None,
                           requirements=None) -> list[dict]:
    """
    Ranks products for the personalized newsfeed using the strict Hierarchical Ranking System:
    1. Distance Tier       — NEAREST FIRST (non-negotiable)
    1b. Buyer Requirements — only when the buyer stated some (``requirements``,
                             see products.services.requirement_matching): inside
                             a distance tier, confirmed matches come first, then
                             partial matches, then everything else. Without
                             requirements this level is the same for every
                             product and the order is unchanged.
    2. Bagsak Presyo       — Active surplus/discounted products get priority within tier
    3. Interest Score      — Buyer personalized interest
    4. Discount Value      — Higher Bagsak Presyo discount percentage ranks higher
    5. Product Freshness   — Newer harvest / listing
    6. Available Supply    — Products with more stock rank higher
    7. Quality             — Seller verification
    8. Engagement          — Orders and view count

    DISTANCE -> BAGSAK PRESYO -> INTEREST -> DISCOUNT -> FRESHNESS -> SUPPLY -> QUALITY -> ENGAGEMENT.
    Do NOT reverse this order.

    An 8 km product will NOT appear above a 1.2 km product simply because
    its interest score or discount is higher, or because it matches the
    buyer's requirements.

    Privacy Guarantee:
    Buyer coordinates are strictly preserved internally.
    Output only includes distance_km (relative distance to product) and distance_tier.

    Returns:
        list of annotated product dictionaries with distance and relevance tags.
    """
    now = timezone.now()
    ranked_feed = []

    # Attempt to resolve buyer coordinates if not explicitly passed
    if (buyer_lat is None or buyer_lon is None) and buyer and buyer.is_authenticated:
        resolved_lat, resolved_lon, _ = resolve_buyer_location(buyer)
        if resolved_lat is not None and resolved_lon is not None:
            buyer_lat, buyer_lon = resolved_lat, resolved_lon

    has_buyer_location = (buyer_lat is not None and buyer_lon is not None)
    products_list = list(products_list)
    interest_profile = (
        BuyerInterestProfile(buyer, now=now)
        if buyer and buyer.is_authenticated and products_list else None
    )

    for prod in products_list:
        # 1. Distance & Tier
        if has_buyer_location and prod.latitude is not None and prod.longitude is not None:
            dist_km = haversine_distance(buyer_lat, buyer_lon, prod.latitude, prod.longitude)
            tier = get_distance_tier(dist_km)
            tier_sort_order = tier['sort_order']
            tier_label = tier['label']
            rounded_dist = round(dist_km, 1)
        else:
            tier = UNKNOWN_DISTANCE_TIER
            tier_sort_order = tier['sort_order']
            tier_label = ""
            rounded_dist = None

        # 1b. Buyer requirements (constant when none were stated)
        if requirements is not None:
            requirement_match, unmet_requirements = evaluate_requirements(prod, requirements, now=now)
            requirement_sort = MATCH_SORT[requirement_match]
        else:
            requirement_match, unmet_requirements, requirement_sort = '', [], 0

        # 2. Bagsak Presyo Status — 0 = active (prioritized), 1 = normal
        is_bagsak = prod.is_bagsak_currently_active
        bagsak_sort = 0 if is_bagsak else 1

        # 3. Interest Score
        if interest_profile is not None:
            interest_score, _ = interest_profile.score(prod)
        else:
            interest_score = 0

        # 4. Discount Value (Bagsak Presyo discount percentage — higher is better)
        if is_bagsak and prod.bagsak_discount_percentage is not None:
            discount_sort = -float(prod.bagsak_discount_percentage)  # negate for descending
        else:
            discount_sort = 0

        # 5. Product Freshness
        if prod.harvest_date:
            days_from_harvest = (now.date() - prod.harvest_date).days
            freshness_score = max(0, 100 - (days_from_harvest * 10))
        else:
            days_since_created = (now - prod.created_at).total_seconds() / 86400.0
            freshness_score = max(0, 100 - int(days_since_created * 10))

        # 6. Available Supply (bagsak_quantity or main quantity — higher is better)
        supply_qty = float(prod.bagsak_quantity if (is_bagsak and prod.bagsak_quantity) else prod.quantity)
        supply_sort = -min(supply_qty, 9999.0)  # negate for descending, capped to avoid overflow

        # 7. Quality (Seller rating & verification)
        seller = prod.seller
        seller_rating = 4.9
        is_verified_seller = 1 if (seller and seller.is_approved) else 0
        quality_score = int(seller_rating * 10) + (is_verified_seller * 10)

        # 8. Engagement (order_count and view_count)
        engagement_score = (prod.order_count * 5) + prod.view_count

        # Priority listing (Pro/Premium): featured, then promoted, then
        # priority sellers — only *within* a distance tier, so a paid plan
        # never pushes a far product above a near one.
        from products.services.promotions import rank_placement_key
        placement_sort = rank_placement_key(prod)

        # Composite Hierarchical Sort Key:
        # Distance Tier (ascending), Buyer requirement match (confirmed first),
        # Placement (featured/promoted/priority),
        # Bagsak status (0=active first), Interest (descending),
        # Discount (descending), Freshness (descending), Supply (descending),
        # Quality (descending), Engagement (descending)
        sort_key = (
            tier_sort_order,
            requirement_sort,
            placement_sort,
            bagsak_sort,
            -interest_score,
            discount_sort,
            -freshness_score,
            supply_sort,
            -quality_score,
            -engagement_score,
            -prod.id
        )

        ranked_feed.append({
            'product': prod,
            'distance_km': rounded_dist,
            'distance_tier': tier_label,
            'interest_score': interest_score,
            'relevance_label': get_relevance_label(interest_score) if interest_score > 0 else "Relevant",
            'requirement_match': requirement_match,
            'unmet_requirements': unmet_requirements,
            'sort_key': sort_key,
        })

    # Sort strictly by the hierarchical composite key
    ranked_feed.sort(key=lambda x: x['sort_key'])
    return ranked_feed


# ==============================================================================
# 7. BAGSAK PRESYO PROGRESSIVE NOTIFICATION ENGINE
# ==============================================================================

# Bagsak Presyo notification templates by buyer profile
def _build_bagsak_presyo_notification(product, item: dict) -> tuple[str, str]:
    """
    Generates tailored notification title and message for Bagsak Presyo
    based on buyer interest score and distance.

    Returns: (title, message)
    """
    buyer = item['buyer']
    dist_km = item['distance_km']
    interest_score = item.get('interest_score', 0)
    muni = product.municipality or "4th District"
    unit = product.unit or 'kg'

    orig_price = product.original_price if product.original_price else product.price
    bagsak_price = product.bagsak_price
    discount_pct = int(product.bagsak_discount_percentage) if product.bagsak_discount_percentage else 0

    price_str = f"₱{bagsak_price:.0f}/{unit}" if bagsak_price else f"₱{product.price:.0f}/{unit}"
    orig_str = f"₱{orig_price:.0f}/{unit}"
    reason = product.bagsak_reason or "Overflowing Supply"

    if interest_score >= 60:
        # Frequent buyer / high interest
        title = f"🥬 BAGSAK PRESYO ALERT — {product.name}"
        message = (
            f"A product you frequently purchase ({product.name}) is now available "
            f"at a discounted Bagsak Presyo of {price_str} instead of {orig_str}. "
            f"Reason: {reason}. Only {dist_km} km from you in {muni}!"
        )
    elif item.get('location_source') in ('GPS', 'ADDRESS_DEFAULT') and dist_km <= 2.0:
        # Very near buyer
        title = f"🔥 BAGSAK PRESYO NEAR YOU — {product.name}"
        message = (
            f"{product.name} is now available at {price_str} instead of {orig_str} "
            f"({discount_pct}% OFF) just {dist_km} km from you! "
            f"Limited surplus supply — {reason}."
        )
    else:
        # General alert with price drop emphasis
        title = f"🔥 PRICE DROP NEAR YOU — {product.name}"
        message = (
            f"{product.name} is now available at Bagsak Presyo — {price_str} "
            f"from {orig_str} ({discount_pct}% OFF) near {muni}. "
            f"Reason: {reason}. Limited surplus supply available!"
        )

    return title, message


def process_bagsak_presyo_notification(product_id: int, re_notify: bool = False) -> dict:
    """
    Processes progressive notification dispatch for a Bagsak Presyo product.
    Notifies buyers in the 4th Congressional District of Iloilo using the
    same NEAREST FIRST -> THEN WHO WANTS IT algorithm.

    Progressive Expansion:
    Tier 1 (0-2 km) -> Tier 2 (2-5 km) -> Tier 3 (5-10 km) -> Tier 4 (10-20 km)

    Anti-Spam: Cooldown, hourly/daily quotas, duplicate prevention.
    Uses BAGSAK_PRESYO notification type for clear differentiation.

    Args:
        product_id: ID of the product with Bagsak Presyo active.
        re_notify: If True, uses a shorter cooldown to allow re-notification
                   when price changes significantly.

    Returns summary dict.
    """
    try:
        product = Product.objects.select_related('seller', 'category').get(id=product_id)
    except Product.DoesNotExist:
        logger.error(f"Bagsak Presyo: Product id {product_id} not found.")
        return {'status': 'error', 'message': 'Product not found'}

    if not product.is_bagsak_currently_active:
        logger.info(f"Bagsak Presyo: Product {product_id} is not currently active. Skipping.")
        return {'status': 'skipped', 'reason': 'Bagsak Presyo not active'}

    ranked_buyers = rank_buyers_for_product(product)
    if not ranked_buyers:
        return {'status': 'ok', 'notifications_sent': 0, 'reason': 'No candidate nearby buyers'}

    notifications_to_create = []
    sent_count = 0
    expanded_tiers_used = []
    muni_name = product.municipality or "4th District"

    # Reduce cooldown slightly for Bagsak Presyo re-notifications
    cooldown_override = 15 if re_notify else None

    # Group ranked buyers by tier
    buyers_by_tier: dict[int, list[dict]] = {}
    for item in ranked_buyers:
        tier_num = item['distance_tier']['tier']
        buyers_by_tier.setdefault(tier_num, []).append(item)

    def _should_notify(buyer, product, cooldown_mins=None) -> tuple[bool, str]:
        """Checks anti-spam with optional cooldown override."""
        pref, _ = NotificationPreference.objects.get_or_create(user=buyer)
        if not pref.product_notifications_enabled:
            return False, "User disabled product notifications"

        now = timezone.now()

        # Cooldown check (use override or user pref)
        effective_cooldown = cooldown_mins if cooldown_mins else pref.cooldown_minutes
        cooldown_window = now - timedelta(minutes=effective_cooldown)
        recent_dup = Notification.objects.filter(
            recipient=buyer,
            product=product,
            notification_type=Notification.NotificationType.BAGSAK_PRESYO,
            created_at__gte=cooldown_window
        ).exists()
        if recent_dup:
            return False, f"Bagsak Presyo cooldown active ({effective_cooldown}m)"

        # Hourly quota
        one_hour_ago = now - timedelta(hours=1)
        if Notification.objects.filter(recipient=buyer, created_at__gte=one_hour_ago).count() >= pref.max_hourly_notifications:
            return False, "Hourly quota reached"

        # Daily quota
        one_day_ago = now - timedelta(days=1)
        if Notification.objects.filter(recipient=buyer, created_at__gte=one_day_ago).count() >= pref.max_daily_notifications:
            return False, "Daily quota reached"

        return True, "OK"

    # Tier 1 (0–2 km) — VERY NEAR: immediate neighbors notified regardless of prior history
    tier1_candidates = buyers_by_tier.get(1, [])
    for item in tier1_candidates:
        can_notify, _ = _should_notify(item['buyer'], product, cooldown_override)
        if can_notify:
            title, message = _build_bagsak_presyo_notification(product, item)
            notifications_to_create.append(
                Notification(
                    recipient=item['buyer'],
                    title=title,
                    message=message,
                    notification_type=Notification.NotificationType.BAGSAK_PRESYO,
                    product=product,
                    distance_km=Decimal(str(item['distance_km'])),
                    interest_score=item['interest_score'],
                    ranking_score=1000 + item['interest_score'],
                    distance_tier=item['distance_tier']['label'],
                )
            )
            sent_count += 1
    expanded_tiers_used.append(1)

    # Tier 2 (2–5 km) — if below minimum reach, threshold 20
    if sent_count < TARGET_MIN_NOTIFICATION_REACH:
        for item in buyers_by_tier.get(2, []):
            can_notify, _ = _should_notify(item['buyer'], product, cooldown_override)
            if can_notify and item['interest_score'] >= 20:
                title, message = _build_bagsak_presyo_notification(product, item)
                notifications_to_create.append(
                    Notification(
                        recipient=item['buyer'],
                        title=title,
                        message=message,
                        notification_type=Notification.NotificationType.BAGSAK_PRESYO,
                        product=product,
                        distance_km=Decimal(str(item['distance_km'])),
                        interest_score=item['interest_score'],
                        ranking_score=800 + item['interest_score'],
                        distance_tier=item['distance_tier']['label'],
                    )
                )
                sent_count += 1
        expanded_tiers_used.append(2)

    # Tier 3 (5–10 km) — if still below minimum reach, threshold 40
    if sent_count < TARGET_MIN_NOTIFICATION_REACH:
        for item in buyers_by_tier.get(3, []):
            can_notify, _ = _should_notify(item['buyer'], product, cooldown_override)
            if can_notify and item['interest_score'] >= 40:
                title, message = _build_bagsak_presyo_notification(product, item)
                notifications_to_create.append(
                    Notification(
                        recipient=item['buyer'],
                        title=title,
                        message=message,
                        notification_type=Notification.NotificationType.BAGSAK_PRESYO,
                        product=product,
                        distance_km=Decimal(str(item['distance_km'])),
                        interest_score=item['interest_score'],
                        ranking_score=600 + item['interest_score'],
                        distance_tier=item['distance_tier']['label'],
                    )
                )
                sent_count += 1
        expanded_tiers_used.append(3)

    # Tier 4 (10–20 km) — only for very high interest buyers
    if sent_count < TARGET_MIN_NOTIFICATION_REACH:
        for item in buyers_by_tier.get(4, []):
            can_notify, _ = _should_notify(item['buyer'], product, cooldown_override)
            if can_notify and item['interest_score'] >= item['distance_tier']['min_interest_for_notification']:
                title, message = _build_bagsak_presyo_notification(product, item)
                notifications_to_create.append(
                    Notification(
                        recipient=item['buyer'],
                        title=title,
                        message=message,
                        notification_type=Notification.NotificationType.BAGSAK_PRESYO,
                        product=product,
                        distance_km=Decimal(str(item['distance_km'])),
                        interest_score=item['interest_score'],
                        ranking_score=400 + item['interest_score'],
                        distance_tier=item['distance_tier']['label'],
                    )
                )
                sent_count += 1
        expanded_tiers_used.append(4)

    if notifications_to_create:
        Notification.objects.bulk_create(notifications_to_create)
        # Dispatch push notifications to active devices
        try:
            from notifications.fcm_service import send_push_multicast
            from notifications.models import DeviceToken
            recipient_ids = [n.recipient_id for n in notifications_to_create]
            tokens = list(
                DeviceToken.objects.filter(
                    user_id__in=recipient_ids,
                    is_active=True
                ).values_list('token', flat=True)
            )
            if tokens:
                send_push_multicast(
                    tokens=tokens,
                    title="🔥 Bagsak Presyo Alert!",
                    body=f"Fresh {product.name} is now available at ₱{product.price:.0f}/{product.unit or 'kg'} near you!",
                    data={
                        'screen': 'product_detail',
                        'product_id': product.id,
                        'notification_type': 'BAGSAK_PRESYO',
                    },
                    notification_type='BAGSAK_PRESYO',
                )
        except Exception as e:
            logger.error(f"Error dispatching Bagsak Presyo push notifications: {e}")


    logger.info(
        f"Bagsak Presyo notifications sent: {len(notifications_to_create)} "
        f"for product {product_id} ({product.name}) | tiers={expanded_tiers_used}"
    )

    return {
        'status': 'ok',
        'product_id': product_id,
        'notifications_sent': len(notifications_to_create),
        'tiers_processed': expanded_tiers_used,
        'total_candidates_evaluated': len(ranked_buyers),
    }


def trigger_bagsak_presyo_notification_async(product_id: int, re_notify: bool = False):
    """
    Triggers Bagsak Presyo notification processing in a daemon background thread.
    Non-blocking — seller activation remains sub-second.
    """
    import sys
    from django.db import connection

    if 'test' in sys.argv:
        try:
            return process_bagsak_presyo_notification(product_id, re_notify=re_notify)
        except Exception as e:
            logger.warning(f"Synchronous test Bagsak Presyo notification: {e}")
            return None

    def _safe_worker():
        try:
            process_bagsak_presyo_notification(product_id, re_notify=re_notify)
        except Exception as e:
            logger.warning(f"Bagsak Presyo notification worker exception for product {product_id}: {e}")
        finally:
            connection.close()

    thread = threading.Thread(
        target=_safe_worker,
        daemon=True,
        name=f"BagsakPresyoNotificationWorker-{product_id}"
    )
    thread.start()
    return thread
