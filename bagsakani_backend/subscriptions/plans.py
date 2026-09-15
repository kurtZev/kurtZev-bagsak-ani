"""
The BagSakAni plan matrix — the one place that says what each plan allows.

Every limit and feature check in the backend reads this table through
:mod:`subscriptions.entitlements`; no view or serializer hard-codes a plan
name or a number. It imports no models, so any app can use it.

Effective plans (what applies *right now*, computed on the server):

    trial    14-day trial every new seller receives once
    free     basic seller plan after the trial, or after a paid plan lapses
    pro      admin-approved, ₱99 for 30 days
    premium  admin-approved, ₱199 for 90 days
"""

TRIAL = 'trial'
FREE = 'free'
PRO = 'pro'
PREMIUM = 'premium'

TRIAL_DAYS = 14

# Features. Marketplace features (browse, search, order, chat), bulk pricing,
# pre-orders and new-harvest alerts are open to everyone and so are not gated
# here at all — only listed so the app can render the full comparison.
PROMOTE = 'promote'
FEATURED = 'featured'
ADVANCED_ANALYTICS = 'advanced_analytics'
PRIORITY_LISTING = 'priority_listing'
PRIORITY_SUPPORT = 'priority_support'
SCHEDULED_SALE = 'scheduled_sale'
STORE_CUSTOMIZATION = 'store_customization'
MULTIPLE_LOCATIONS = 'multiple_locations'
SALES_REPORT = 'sales_report'
AI_FRESHNESS = 'ai_freshness'
BASIC_SALES_SUMMARY = 'basic_sales_summary'
REMINDERS = 'reminders'
NEW_HARVEST_ALERTS = 'new_harvest_alerts'
BULK_PRICING = 'bulk_pricing'
PREORDERS = 'preorders'

_OPEN_TO_ALL = frozenset({BASIC_SALES_SUMMARY, REMINDERS, NEW_HARVEST_ALERTS, BULK_PRICING, PREORDERS})
_PRO_FEATURES = frozenset({
    PROMOTE, FEATURED, ADVANCED_ANALYTICS, PRIORITY_LISTING, PRIORITY_SUPPORT,
    SCHEDULED_SALE, STORE_CUSTOMIZATION,
})

PLANS = {
    TRIAL: {
        'id': TRIAL,
        'name': 'Free Trial',
        'price': '0.00',
        'duration_days': TRIAL_DAYS,
        'max_products': 10,
        'max_images_per_product': 3,
        # One scan for the whole trial.
        'ai_scan_limit': 1,
        'ai_scan_period_days': None,
        'max_locations': 0,
        'promo_limit': 0,
        'featured_limit': 0,
        'features': _OPEN_TO_ALL | {AI_FRESHNESS},
        'badge': 'Free Trial',
    },
    FREE: {
        'id': FREE,
        'name': 'Free',
        'price': '0.00',
        'duration_days': None,
        'max_products': 10,
        'max_images_per_product': 3,
        'ai_scan_limit': 0,
        'ai_scan_period_days': None,
        'max_locations': 0,
        'promo_limit': 0,
        'featured_limit': 0,
        'features': _OPEN_TO_ALL,
        'badge': 'Free Seller',
    },
    PRO: {
        'id': PRO,
        'name': 'Pro',
        'price': '99.00',
        'duration_days': 30,
        'max_products': 50,
        'max_images_per_product': 10,
        # 3 scans per 30-day cycle of the subscription term.
        'ai_scan_limit': 3,
        'ai_scan_period_days': 30,
        'max_locations': 0,
        'promo_limit': 1,
        'featured_limit': 1,
        'features': _OPEN_TO_ALL | _PRO_FEATURES | {AI_FRESHNESS},
        'badge': '🌿 Pro Seller',
    },
    PREMIUM: {
        'id': PREMIUM,
        'name': 'Premium',
        'price': '199.00',
        'duration_days': 90,
        'max_products': 100,
        'max_images_per_product': 20,
        # "Unlimited" scans, capped at 100 analysed photos per 90-day term.
        'ai_scan_limit': 100,
        'ai_scan_period_days': 90,
        'max_locations': 10,
        'promo_limit': 3,
        'featured_limit': 3,
        'features': _OPEN_TO_ALL | _PRO_FEATURES | {AI_FRESHNESS, MULTIPLE_LOCATIONS, SALES_REPORT},
        'badge': '⭐ Premium Seller',
    },
}

ALL_FEATURES = (
    AI_FRESHNESS, BASIC_SALES_SUMMARY, REMINDERS, NEW_HARVEST_ALERTS, BULK_PRICING, PREORDERS,
    PROMOTE, FEATURED, ADVANCED_ANALYTICS, PRIORITY_LISTING, PRIORITY_SUPPORT,
    SCHEDULED_SALE, STORE_CUSTOMIZATION, MULTIPLE_LOCATIONS, SALES_REPORT,
)

PAID_PLANS = (PRO, PREMIUM)

# How long a promotion / featured placement runs once started.
PROMOTION_DAYS = 7
FEATURED_DAYS = 7
# Credits (promotions, featured placements) renew every 30 days of the term.
CREDIT_PERIOD_DAYS = 30


def plan(plan_id):
    return PLANS.get(plan_id, PLANS[FREE])


def plan_has_feature(plan_id, feature):
    return feature in plan(plan_id)['features']


def lowest_plan_with(feature):
    """The cheapest *purchasable* plan that includes ``feature``."""
    for plan_id in PAID_PLANS:
        if plan_has_feature(plan_id, feature):
            return plan_id
    return None


def public_matrix():
    """The plan table as JSON-safe data for the app."""
    out = {}
    for plan_id, cfg in PLANS.items():
        row = {k: v for k, v in cfg.items() if k != 'features'}
        row['features'] = {feature: feature in cfg['features'] for feature in ALL_FEATURES}
        out[plan_id] = row
    return out
