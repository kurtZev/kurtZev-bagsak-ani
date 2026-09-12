"""
BagSakAni Recommendation & Smart Notification System Settings.

Configurable distance tiers, interest scoring weights, anti-spam thresholds,
and geographic parameters for the location-first recommendation algorithm.
"""

from decimal import Decimal

# ==============================================================================
# 1. DISTANCE TIERS (Configurable Priority Groups)
# ==============================================================================
# Principle: NEAREST FIRST -> THEN WHO WANTS IT.
DISTANCE_TIERS = [
    {
        'tier': 1,
        'key': 'VERY_NEAR',
        'label': '0–2 km',
        'min_km': 0.0,
        'max_km': 2.0,
        'sort_order': 0,
        'allow_auto_notification': True,
        'min_interest_for_notification': 20,
    },
    {
        'tier': 2,
        'key': 'NEAR',
        'label': '2–5 km',
        'min_km': 2.0,
        'max_km': 5.0,
        'sort_order': 1,
        'allow_auto_notification': True,
        'min_interest_for_notification': 50,
    },
    {
        'tier': 3,
        'key': 'LOCAL',
        'label': '5–10 km',
        'min_km': 5.0,
        'max_km': 10.0,
        'sort_order': 2,
        'allow_auto_notification': True,
        'min_interest_for_notification': 75,
    },
    {
        'tier': 4,
        'key': 'REGIONAL',
        'label': '10–20 km',
        'min_km': 10.0,
        'max_km': 20.0,
        'sort_order': 3,
        'allow_auto_notification': False,  # Feed recommendation only, avoid push spam
        'min_interest_for_notification': 90,
    },
    {
        'tier': 5,
        'key': 'FAR',
        'label': '20+ km',
        'min_km': 20.0,
        'max_km': 1000.0,
        'sort_order': 4,
        'allow_auto_notification': False,  # Feed recommendation only
        'min_interest_for_notification': 95,
    },
]

# Fallback tier for buyers/products without valid coordinates
UNKNOWN_DISTANCE_TIER = {
    'tier': 99,
    'key': 'UNKNOWN',
    'label': 'Location Unavailable',
    'min_km': 9999.0,
    'max_km': 9999.0,
    'sort_order': 5,
    'allow_auto_notification': False,
    'min_interest_for_notification': 100,
}

# Maximum radius in kilometers to consider for notifications
MAX_NOTIFICATION_DISTANCE_KM = 20.0

# Target minimum number of buyers to reach in progressive notification expansion
TARGET_MIN_NOTIFICATION_REACH = 8

# ==============================================================================
# 2. INTEREST SCORING WEIGHTS (0 - 100 Scale)
# ==============================================================================
INTEREST_WEIGHTS = {
    # Recent Purchases (Highest Priority)
    'SAME_PRODUCT_RECENT_PURCHASE': 35,   # Bought same product in last 30 days
    'SAME_CATEGORY_RECENT_PURCHASE': 25,  # Bought same category in last 30 days
    'RELATED_CATEGORY_PURCHASE': 10,      # Bought from related agricultural category

    # Purchase Frequency
    'CATEGORY_PURCHASE_FREQUENCY': 15,    # 3+ orders in this category

    # Search History
    'RECENT_SEARCH_MATCH': 15,            # Searched for product name or category in last 14 days

    # Product Views
    'PRODUCT_VIEW_MATCH': 10,             # Viewed product or similar products in last 7 days

    # Wishlist / Favorites
    'FAVORITE_MATCH': 15,                 # Favorited product, category, or seller

    # Seller Relationship
    'SELLER_RELATIONSHIP': 10,            # Prior purchase from this seller

    # Maximum score cap
    'MAX_SCORE': 100,
}

# ==============================================================================
# 3. NOTIFICATION ANTI-SPAM & LIMITS
# ==============================================================================
NOTIFICATION_LIMITS = {
    'MAX_PER_HOUR': 5,
    'MAX_PER_DAY': 15,
    'PRODUCT_COOLDOWN_MINUTES': 30,       # Cooldown between duplicate product notifications
    'SELLER_COOLDOWN_MINUTES': 15,        # Cooldown between notifications from same seller
}

# ==============================================================================
# 4. DEFAULT REFERENCE LOCATIONS (Iloilo, Western Visayas, Philippines)
# ==============================================================================
DEFAULT_LOCATION = {
    'BARANGAY': 'Poblacion',
    'CITY': 'Barotac Nuevo',
    'PROVINCE': 'Iloilo',
    'LATITUDE': Decimal('10.893300'),
    'LONGITUDE': Decimal('122.705800'),
}
