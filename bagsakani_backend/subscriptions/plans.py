"""
The BagSakAni plan matrix — the one place that says what each plan allows.

Every limit and feature check in the backend reads this table through
:mod:`subscriptions.entitlements`; no view or serializer hard-codes a plan
name or a number. It imports no models, so any app can use it.

Effective plans (what applies *right now*, computed on the server):

    trial    14-day Pro Trial every new seller receives once (Pro limits;
             the paid-only extras stay with paying subscribers)
    free     basic seller plan after the trial, or after a paid plan lapses
    pro      admin-approved, ₱99 for 30 days
    premium  admin-approved, ₱399 for 90 days

AI freshness scans are the headline difference between plans:

    free     5 per calendar month
    trial    30 for the 14-day trial
    pro      30 per 30-day cycle of the term (one cycle = one month)
    premium  150 per 90-day term — NOT 150 every month

A request priced before a price change keeps the price and term it was
submitted with (SubscriptionRequest.price / duration_days), so changing a
number here never invalidates a payment already made.
"""

TRIAL = 'trial'
FREE = 'free'
PRO = 'pro'
PREMIUM = 'premium'

TRIAL_DAYS = 14

# How an AI scan allowance renews (``ai_scan_period``).
AI_PERIOD_MONTH = 'month'   # calendar month in settings.TIME_ZONE
AI_PERIOD_TRIAL = 'trial'   # the whole trial, once
AI_PERIOD_TERM = 'term'     # each ``ai_scan_period_days`` of the paid term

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
        'name': 'Pro Trial',
        'price': '0.00',
        'duration_days': TRIAL_DAYS,
        # Pro limits. Promote/Feature credits, priority listing, the store
        # banner and the Nearby Stores map stay with paying subscribers.
        'max_products': 50,
        'max_images_per_product': 3,
        'ai_scan_limit': 30,
        'ai_scan_period': AI_PERIOD_TRIAL,
        'ai_scan_period_days': None,
        'ai_scan_period_label': 'during the trial',
        'max_locations': 0,
        'promo_limit': 0,
        'featured_limit': 0,
        'features': _OPEN_TO_ALL | {AI_FRESHNESS},
        'badge': 'Pro Trial',
    },
    FREE: {
        'id': FREE,
        'name': 'Free',
        'price': '0.00',
        'duration_days': None,
        'max_products': 10,
        'max_images_per_product': 3,
        'ai_scan_limit': 5,
        'ai_scan_period': AI_PERIOD_MONTH,
        'ai_scan_period_days': None,
        'ai_scan_period_label': 'per month',
        'max_locations': 0,
        'promo_limit': 0,
        'featured_limit': 0,
        'features': _OPEN_TO_ALL | {AI_FRESHNESS},
        'badge': 'Free Seller',
    },
    PRO: {
        'id': PRO,
        'name': 'Pro',
        'price': '99.00',
        'duration_days': 30,
        'max_products': 50,
        'max_images_per_product': 10,
        # 30 scans per 30-day cycle of the subscription term.
        'ai_scan_limit': 30,
        'ai_scan_period': AI_PERIOD_TERM,
        'ai_scan_period_days': 30,
        'ai_scan_period_label': 'per month',
        'max_locations': 0,
        'promo_limit': 1,
        'featured_limit': 1,
        'features': _OPEN_TO_ALL | _PRO_FEATURES | {AI_FRESHNESS},
        'badge': '🌿 Pro Seller',
    },
    PREMIUM: {
        'id': PREMIUM,
        'name': 'Premium',
        'price': '399.00',
        'duration_days': 90,
        'max_products': 100,
        'max_images_per_product': 20,
        # 150 scans for the whole 90-day term (about 50 a month), not per month.
        'ai_scan_limit': 150,
        'ai_scan_period': AI_PERIOD_TERM,
        'ai_scan_period_days': 90,
        'ai_scan_period_label': 'per 3 months',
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

# Future add-on AI scan packs. NOT on sale: no screen offers them and no
# payment flow accepts them (AI_SCAN_PACKS_ENABLED stays False until one
# does). Credits from a pack — or granted by an admin today — are stored in
# SellerSubscription.bonus_ai_scans and are used only after the plan's own
# allowance runs out.
AI_SCAN_PACKS_ENABLED = False
AI_SCAN_PACKS = (
    {'id': 'ai_scans_10', 'scans': 10, 'price': '19.00'},
    {'id': 'ai_scans_30', 'scans': 30, 'price': '49.00'},
    {'id': 'ai_scans_100', 'scans': 100, 'price': '129.00'},
)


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


# ---------------------------------------------------------------------------
# Commission-only mode (the redesign: farmers pay 5% per sale, no plan)
# ---------------------------------------------------------------------------
# While settings.SELLER_PLANS_ENABLED is False (the default), every seller is
# on COMMISSION: no product cap that a farmer would ever hit, every tool
# open, AI scans as an advisory helper under a fair-use cap (each scan costs
# a Gemini call). Paid visibility (promote / featured / priority listing) is
# left out on purpose: matching gives small farmers a fair-share boost, and
# paid priority would undo it. The Free/Pro/Premium rows above stay for the
# history of subscriptions already sold and for switching plans back on.
COMMISSION = 'commission'

PLANS[COMMISSION] = {
    'id': COMMISSION,
    'name': 'BagsakAni (5% per sale)',
    'price': '0.00',
    'duration_days': None,
    'max_products': 300,
    'max_images_per_product': 10,
    'ai_scan_limit': 30,
    'ai_scan_period': AI_PERIOD_MONTH,
    'ai_scan_period_days': None,
    'ai_scan_period_label': 'per month',
    'max_locations': 10,
    'promo_limit': 0,
    'featured_limit': 0,
    'features': frozenset(ALL_FEATURES) - {PROMOTE, FEATURED, PRIORITY_LISTING},
    'badge': 'Verified farmer',
}


def seller_plans_enabled():
    from django.conf import settings

    return bool(getattr(settings, 'SELLER_PLANS_ENABLED', False))
