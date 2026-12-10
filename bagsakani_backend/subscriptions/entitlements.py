"""
Server-side entitlement checks: what the signed-in account may do right now.

This is the single permission/feature system. Views, serializers and
background jobs ask it; none of them reads plan fields or hard-codes limits.

    get_entitlement(user)        current plan, trial and paid state
    has_feature(user, feature)   bool
    require_feature(user, f)     raises SubscriptionDenied with the right code
    check_product_limit(...)     raises PRODUCT_LIMIT_REACHED
    reserve_ai_scan(...)         atomically charges one AI scan, or refuses
    check_location_limit(...)    raises LOCATION_LIMIT_REACHED
    usage_summary(user)          everything the subscription screen shows

Access follows one rule for paid plans (see subscriptions.services):
ADMIN APPROVAL + ACTIVE + NOT EXPIRED. The trial is granted once per account
and email by the server when the account first becomes an approved seller.
"""

import logging
from dataclasses import dataclass
from datetime import timedelta

from django.db import IntegrityError, transaction
from django.db.models import Case, Count, F, IntegerField, Q, Value, When
from django.utils import timezone

from . import errors, plans
from .errors import SubscriptionDenied
from .models import AIScanUsage, SellerSubscription, SubscriptionRequest, TrialRedemption

logger = logging.getLogger(__name__)


@dataclass
class Entitlement:
    user: object
    subscription: SellerSubscription | None
    plan_id: str
    is_paid_active: bool
    is_trial_active: bool

    @property
    def config(self):
        return plans.plan(self.plan_id)

    def has(self, feature):
        return plans.plan_has_feature(self.plan_id, feature)


def _is_authenticated(user):
    return bool(user is not None and getattr(user, 'is_authenticated', False))


def approved_seller_profile(user):
    """The account's APPROVED seller profile, or None."""
    if not _is_authenticated(user):
        return None
    from sellers.models import SellerProfile

    try:
        profile = user.seller_profile
    except SellerProfile.DoesNotExist:
        return None
    return profile if profile.status == SellerProfile.Status.APPROVED else None


# ---------------------------------------------------------------------------
# Trial
# ---------------------------------------------------------------------------

def ensure_trial(user, subscription):
    """
    Starts the account's one 14-day trial the first time it is an approved
    seller. Returns the subscription (updated in place).

    Eligibility is decided here only, from the database: a TrialRedemption
    for this account *or* this email means the trial was already used, even if
    the seller profile was deleted and re-created, or the account re-registered.
    """
    if subscription.trial_started_at is not None:
        return subscription
    if approved_seller_profile(user) is None:
        return subscription

    email = (user.email or '').strip().lower()
    existing = TrialRedemption.objects.filter(Q(user=user) | Q(email=email)).first()
    if existing is None:
        now = timezone.now()
        try:
            with transaction.atomic():
                existing = TrialRedemption.objects.create(
                    email=email,
                    user=user,
                    started_at=now,
                    ends_at=now + timedelta(days=plans.TRIAL_DAYS),
                )
        except IntegrityError:
            # A concurrent request redeemed it first; use that record.
            existing = TrialRedemption.objects.filter(Q(user=user) | Q(email=email)).first()
            if existing is None:  # pragma: no cover - defensive
                return subscription

    SellerSubscription.objects.filter(pk=subscription.pk, trial_started_at__isnull=True).update(
        trial_started_at=existing.started_at,
        trial_ends_at=existing.ends_at,
    )
    subscription.trial_started_at = existing.started_at
    subscription.trial_ends_at = existing.ends_at
    return subscription


# ---------------------------------------------------------------------------
# Current plan
# ---------------------------------------------------------------------------

def get_subscription(user):
    """The account's entitlement row (created on first use), lapses applied, trial granted."""
    sub, _ = SellerSubscription.objects.get_or_create(
        user=user,
        defaults={'plan_id': SellerSubscription.PlanId.FREE, 'plan_name': 'Free', 'price': 0},
    )
    sub.check_and_update_lifecycle()
    ensure_trial(user, sub)
    return sub


def get_entitlement(user):
    if not _is_authenticated(user):
        return Entitlement(user, None, plans.FREE, False, False)
    if not plans.seller_plans_enabled():
        sub, _ = SellerSubscription.objects.get_or_create(
            user=user,
            defaults={'plan_id': SellerSubscription.PlanId.FREE, 'plan_name': 'Free', 'price': 0},
        )
        return Entitlement(user=user, subscription=sub, plan_id=plans.COMMISSION,
                           is_paid_active=False, is_trial_active=False)
    sub = get_subscription(user)
    return Entitlement(
        user=user,
        subscription=sub,
        plan_id=sub.current_plan_id,
        is_paid_active=sub.is_paid_plan_active,
        is_trial_active=sub.is_trial_active,
    )


def current_plan_id(user):
    return get_entitlement(user).plan_id


def has_feature(user, feature):
    return get_entitlement(user).has(feature)


def denial(user, feature, entitlement=None, error_code=None):
    """
    The SubscriptionDenied explaining why ``user`` cannot use ``feature``:

    pending request that would grant it  -> SUBSCRIPTION_PENDING_APPROVAL
    active paid plan without it          -> FEATURE_NOT_AVAILABLE_ON_PLAN
    paid plan lapsed                     -> SUBSCRIPTION_EXPIRED
    otherwise (trial / free / cancelled) -> SUBSCRIPTION_REQUIRED
    """
    ent = entitlement or get_entitlement(user)
    required = plans.lowest_plan_with(feature)
    context = {
        'feature': feature,
        'current_plan': ent.plan_id,
        'required_plan': required,
    }
    pending = None
    if _is_authenticated(user):
        pending = SubscriptionRequest.objects.filter(
            user=user, status=SubscriptionRequest.Status.PENDING,
        ).first()

    if pending is not None and plans.plan_has_feature(pending.plan_id, feature):
        code = errors.SUBSCRIPTION_PENDING_APPROVAL
        context['pending_plan'] = pending.plan_id
    elif ent.is_paid_active:
        code = errors.FEATURE_NOT_AVAILABLE_ON_PLAN
    elif ent.subscription is not None and ent.subscription.status == SellerSubscription.Status.EXPIRED:
        code = errors.SUBSCRIPTION_EXPIRED
    else:
        code = errors.SUBSCRIPTION_REQUIRED

    if error_code is not None:
        context['reason'] = code
        code = error_code
    return SubscriptionDenied(code, **context)


def require_feature(user, feature, error_code=None):
    """Returns the Entitlement, or raises the SubscriptionDenied for ``feature``."""
    ent = get_entitlement(user)
    if not ent.has(feature):
        raise denial(user, feature, ent, error_code=error_code)
    return ent


def require_approved_seller(user):
    profile = approved_seller_profile(user)
    if profile is None:
        raise SubscriptionDenied(errors.SELLER_NOT_APPROVED)
    return profile


# ---------------------------------------------------------------------------
# Product limit
# ---------------------------------------------------------------------------

def active_product_count(seller_profile, exclude_pk=None):
    """Listings that count toward the plan limit: every product still marked available."""
    from products.models import Product

    qs = Product.objects.filter(seller=seller_profile, is_available=True)
    if exclude_pk is not None:
        qs = qs.exclude(pk=exclude_pk)
    return qs.count()


def check_product_limit(user, seller_profile, exclude_pk=None):
    """
    Refuses to add one more *active* listing past the plan's limit.

    Archived (``is_available=False``) products do not count; sold-out products
    that are still listed do. A downgraded seller who is over the limit is
    refused until they archive enough listings or upgrade.
    """
    owner = seller_profile.user
    ent = get_entitlement(owner)
    limit = ent.config['max_products']
    used = active_product_count(seller_profile, exclude_pk=exclude_pk)
    if used >= limit:
        raise SubscriptionDenied(
            errors.PRODUCT_LIMIT_REACHED,
            f"Your {ent.config['name']} plan allows up to {limit} active products "
            f"(you have {used}). Archive a product or upgrade your plan to add more.",
            limit=limit,
            used=used,
            current_plan=ent.plan_id,
            max_products=limit,
        )
    return ent


def product_limit_expression(prefix='seller__user__subscription'):
    """
    SQL expression for each row's active-product limit, from its seller's
    subscription — mirrors SellerSubscription.current_plan_id: an active paid
    plan wins, then an unexpired trial, otherwise Free.
    """
    if not plans.seller_plans_enabled():
        return Value(plans.PLANS[plans.COMMISSION]['max_products'], output_field=IntegerField())
    now = timezone.now()
    paid = Q(**{f'{prefix}__status': SellerSubscription.Status.ACTIVE, f'{prefix}__end_date__gt': now})
    trial = Q(**{f'{prefix}__trial_started_at__lte': now, f'{prefix}__trial_ends_at__gt': now})
    return Case(
        When(paid & Q(**{f'{prefix}__plan_id': plans.PREMIUM}), then=Value(plans.PLANS[plans.PREMIUM]['max_products'])),
        When(paid & Q(**{f'{prefix}__plan_id': plans.PRO}), then=Value(plans.PLANS[plans.PRO]['max_products'])),
        When(trial, then=Value(plans.PLANS[plans.TRIAL]['max_products'])),
        default=Value(plans.PLANS[plans.FREE]['max_products']),
        output_field=IntegerField(),
    )


# ---------------------------------------------------------------------------
# AI freshness scans
# ---------------------------------------------------------------------------

# A reservation older than this belongs to a request that died without
# finishing (worker killed, timeout); it stops counting and is swept to
# FAILED. Comfortably above the Gemini budget (GEMINI_TOTAL_TIMEOUT_SECONDS).
RESERVATION_TTL = timedelta(minutes=10)
# Scans one account may have running at once. Normal use is one at a time.
MAX_CONCURRENT_SCANS = 2


def _month_window(now):
    local = timezone.localtime(now)
    start = local.replace(day=1, hour=0, minute=0, second=0, microsecond=0)
    if start.month == 12:
        end = start.replace(year=start.year + 1, month=1)
    else:
        end = start.replace(month=start.month + 1)
    return start, end


def ai_scan_window(ent, now=None):
    """
    ``(start, end)`` of the period the allowance applies to:

    free     the current calendar month (settings.TIME_ZONE)
    trial    the whole 14-day trial
    pro      the current 30-day cycle of the subscription term
    premium  the whole 90-day term - so a Premium term's 150 scans are
             never refilled monthly; a renewal starts the next term
    """
    now = now or timezone.now()
    cfg = ent.config
    sub = ent.subscription
    if cfg['ai_scan_limit'] <= 0:
        return None, None
    period_kind = cfg.get('ai_scan_period')
    if period_kind == plans.AI_PERIOD_MONTH:
        return _month_window(now)
    if sub is None:
        return None, None
    if period_kind == plans.AI_PERIOD_TRIAL:
        return sub.trial_started_at, sub.trial_ends_at

    period = timedelta(days=cfg['ai_scan_period_days'])
    anchor = sub.start_date
    cycles = max(0, int((now - anchor) / period))
    start = anchor + cycles * period
    end = min(start + period, sub.end_date) if sub.end_date else start + period
    return start, end


def _live_reservation_q(now=None):
    now = now or timezone.now()
    return Q(status=AIScanUsage.Status.RESERVED, created_at__gte=now - RESERVATION_TTL)


def _charged_q(now=None):
    """Scans that count: completed, or reserved and still in flight."""
    return Q(status=AIScanUsage.Status.COMPLETED) | _live_reservation_q(now)


def ai_scan_usage(user, ent=None):
    ent = ent or get_entitlement(user)
    limit = ent.config['ai_scan_limit']
    start, end = ai_scan_window(ent)
    used = 0
    not_charged = 0
    bonus = ent.subscription.bonus_ai_scans if ent.subscription is not None else 0
    if start is not None and _is_authenticated(user):
        period = AIScanUsage.objects.filter(user=user, created_at__gte=start, created_at__lt=end)
        if ent.plan_id == plans.FREE:
            # The Free allowance is its own: trial or paid scans earlier in
            # the same month do not eat into it.
            period = period.filter(plan_id=plans.FREE)
        # Both figures in one query (each was its own round trip).
        counts = period.aggregate(
            used=Count('pk', filter=_charged_q() & Q(source=AIScanUsage.Source.PLAN)),
            not_charged=Count('pk', filter=Q(status__in=AIScanUsage.NOT_CHARGED_STATUSES)),
        )
        used = counts['used']
        not_charged = counts['not_charged']
    return {
        'limit': limit,
        'used': min(used, limit) if limit else used,
        'remaining': max(0, limit - used),
        'bonus': bonus,
        'period': ent.config.get('ai_scan_period'),
        'period_label': ent.config.get('ai_scan_period_label', ''),
        'period_start': start,
        'period_end': end,
        'not_charged': not_charged,
    }


def reserve_ai_scan(user, kind, product=None, request_key=''):
    """
    Charges one scan against the account's allowance *before* Gemini is
    called, or raises SubscriptionDenied. The subscription row is locked so
    concurrent requests cannot both take the last scan.

    The plan's allowance is used first, then bonus credits. With a
    ``request_key`` (the client's idempotency key), a retry of a scan that
    already COMPLETED returns that same usage row - the caller replays its
    stored response and nothing is charged again.
    """
    require_approved_seller(user)
    get_subscription(user)  # make sure the row (and trial) exists before locking
    now = timezone.now()
    with transaction.atomic():
        sub = SellerSubscription.objects.select_for_update().get(user=user)
        mine = AIScanUsage.objects.filter(user=user)

        if request_key:
            previous = mine.filter(
                request_key=request_key, status__in=AIScanUsage.COUNTED_STATUSES,
            ).first()
            if previous is not None:
                if previous.status == AIScanUsage.Status.COMPLETED:
                    return previous
                if previous.created_at >= now - RESERVATION_TTL:
                    raise SubscriptionDenied(errors.AI_SCAN_IN_PROGRESS, http_status=409)
                _fail_reservation(previous.pk)  # a dead attempt; let this one run

        if mine.filter(_live_reservation_q(now)).count() >= MAX_CONCURRENT_SCANS:
            raise SubscriptionDenied(errors.AI_SCAN_IN_PROGRESS, http_status=429)

        ent = get_entitlement(user)
        if not ent.has(plans.AI_FRESHNESS):
            raise denial(user, plans.AI_FRESHNESS, ent)
        usage = ai_scan_usage(user, ent)
        source = AIScanUsage.Source.PLAN
        if usage['remaining'] <= 0:
            if sub.bonus_ai_scans > 0:
                SellerSubscription.objects.filter(pk=sub.pk).update(bonus_ai_scans=F('bonus_ai_scans') - 1)
                source = AIScanUsage.Source.BONUS
            else:
                limit = usage['limit']
                period = f" {usage['period_label']}" if usage['period_label'] else ''
                raise SubscriptionDenied(
                    errors.AI_SCAN_LIMIT_REACHED,
                    f"You have used all {limit} AI freshness scan{'' if limit == 1 else 's'} "
                    f"included in your {ent.config['name']} plan{period}.",
                    limit=limit,
                    used=usage['used'],
                    remaining=0,
                    current_plan=ent.plan_id,
                    period_end=usage['period_end'].isoformat() if usage['period_end'] else None,
                )
        return AIScanUsage.objects.create(
            user=user,
            plan_id=ent.plan_id,
            kind=kind,
            product=product,
            source=source,
            request_key=request_key or '',
        )


def _refund_bonus(user_id):
    SellerSubscription.objects.filter(user_id=user_id).update(bonus_ai_scans=F('bonus_ai_scans') + 1)


def _fail_reservation(pk, status=AIScanUsage.Status.FAILED):
    """Marks a still-RESERVED scan as not charged; refunds a bonus credit once."""
    row = AIScanUsage.objects.filter(pk=pk).values('user_id', 'source').first()
    changed = AIScanUsage.objects.filter(pk=pk, status=AIScanUsage.Status.RESERVED).update(
        status=status, completed_at=timezone.now(),
    )
    if changed and row and row['source'] == AIScanUsage.Source.BONUS:
        _refund_bonus(row['user_id'])
    return bool(changed)


_RESULT_FIELDS = (
    'status', 'completed_at', 'freshness_status', 'freshness_score', 'confidence', 'detected_product',
    'visible_indicators', 'quality_concerns', 'ai_estimated_harvest', 'model_version', 'response_payload',
)


def complete_ai_scan(usage, assessment, decision_status, response=None):
    """
    Records the result. A photo the AI judged unusable (INVALID_IMAGE) is
    kept for history but marked REJECTED, so it is not charged.
    ``response`` is the body returned to the app, replayed on a retry.
    """
    from products.models import Product

    charged = str(decision_status) != Product.FreshnessStatus.INVALID_IMAGE
    usage.status = AIScanUsage.Status.COMPLETED if charged else AIScanUsage.Status.REJECTED
    usage.completed_at = timezone.now()
    usage.freshness_status = str(decision_status)
    usage.freshness_score = assessment.freshness_score
    usage.confidence = assessment.confidence
    usage.detected_product = (assessment.detected_product or '')[:120]
    usage.visible_indicators = list(assessment.visible_indicators)
    usage.quality_concerns = list(getattr(assessment, 'quality_concerns', []) or [])
    usage.ai_estimated_harvest = (getattr(assessment, 'estimated_harvest', '') or '')[:120]
    usage.model_version = (assessment.model_version or '')[:100]
    if response is not None:
        usage.response_payload = {k: v for k, v in response.items() if k != 'scan_allowance'}
    with transaction.atomic():
        # Only a scan still RESERVED is finished here, so a sweep that already
        # failed it (or a duplicate call) cannot double-refund or re-charge.
        updated = AIScanUsage.objects.filter(pk=usage.pk, status=AIScanUsage.Status.RESERVED).update(
            **{field: getattr(usage, field) for field in _RESULT_FIELDS}
        )
        if updated and not charged and usage.source == AIScanUsage.Source.BONUS:
            _refund_bonus(usage.user_id)
    return usage


def release_ai_scan(usage):
    """The analysis produced no result (service error), so it is not charged."""
    _fail_reservation(usage.pk)


def sweep_stale_ai_reservations():
    """Fails reservations whose request never finished. Returns how many."""
    cutoff = timezone.now() - RESERVATION_TTL
    stale = AIScanUsage.objects.filter(status=AIScanUsage.Status.RESERVED, created_at__lt=cutoff)
    return sum(1 for pk in stale.values_list('pk', flat=True) if _fail_reservation(pk))


# ---------------------------------------------------------------------------
# Premium locations
# ---------------------------------------------------------------------------

def check_location_limit(user, seller_profile):
    ent = require_feature(user, plans.MULTIPLE_LOCATIONS)
    limit = ent.config['max_locations']
    used = seller_profile.locations.count()
    if used >= limit:
        raise SubscriptionDenied(
            errors.LOCATION_LIMIT_REACHED,
            f'Your {ent.config["name"]} plan allows up to {limit} store locations.',
            limit=limit,
            used=used,
            current_plan=ent.plan_id,
        )
    return ent


# ---------------------------------------------------------------------------
# Promotion / featured credits
# ---------------------------------------------------------------------------

def credit_window(ent, now=None):
    """The current 30-day credit cycle of the paid term, or (None, None)."""
    now = now or timezone.now()
    sub = ent.subscription
    if not ent.is_paid_active or sub is None:
        return None, None
    period = timedelta(days=plans.CREDIT_PERIOD_DAYS)
    cycles = max(0, int((now - sub.start_date) / period))
    start = sub.start_date + cycles * period
    return start, start + period


def credit_usage(user, kind, ent=None):
    from products.models import ProductPromotion

    ent = ent or get_entitlement(user)
    limit = ent.config['featured_limit' if kind == ProductPromotion.Kind.FEATURED else 'promo_limit']
    start, end = credit_window(ent)
    used = 0
    if start is not None:
        used = ProductPromotion.objects.filter(
            seller__user=user, kind=kind, created_at__gte=start, created_at__lt=end,
        ).count()
    return {'limit': limit, 'used': used, 'remaining': max(0, limit - used),
            'period_start': start, 'period_end': end}


# ---------------------------------------------------------------------------
# Everything the subscription screen shows
# ---------------------------------------------------------------------------

def usage_summary(user):
    from products.models import ProductPromotion

    ent = get_entitlement(user)
    cfg = ent.config
    sub = ent.subscription
    profile = approved_seller_profile(user)

    products_used = active_product_count(profile) if profile is not None else 0
    locations_used = profile.locations.count() if profile is not None else 0
    scans = ai_scan_usage(user, ent)
    promotions = credit_usage(user, ProductPromotion.Kind.PROMOTED, ent)
    featured = credit_usage(user, ProductPromotion.Kind.FEATURED, ent)

    redemption = None
    if _is_authenticated(user):
        email = (user.email or '').strip().lower()
        redemption = TrialRedemption.objects.filter(Q(user=user) | Q(email=email)).first()
    now = timezone.now()
    trial_started = sub.trial_started_at if sub else None
    trial_ends = sub.trial_ends_at if sub else None
    if trial_started is None and redemption is not None:
        trial_started, trial_ends = redemption.started_at, redemption.ends_at
    if trial_started is None:
        trial_status = 'NOT_STARTED'
    elif trial_ends and now < trial_ends:
        trial_status = 'ACTIVE'
    else:
        trial_status = 'EXPIRED'

    def iso(value):
        return value.isoformat() if value else None

    return {
        'effective_plan': ent.plan_id,
        'effective_plan_name': cfg['name'],
        'seller_badge': cfg['badge'],
        'is_seller': profile is not None,
        'trial': {
            'status': trial_status,
            'is_active': ent.is_trial_active,
            'eligible': redemption is None and trial_started is None,
            'started_at': iso(trial_started),
            'ends_at': iso(trial_ends),
            'days': plans.TRIAL_DAYS,
        },
        'limits': {
            'max_products': cfg['max_products'],
            'max_images_per_product': cfg['max_images_per_product'],
            'ai_scans': cfg['ai_scan_limit'],
            'ai_scan_period': cfg.get('ai_scan_period'),
            'ai_scan_period_label': cfg.get('ai_scan_period_label', ''),
            'max_locations': cfg['max_locations'],
            'promotions': cfg['promo_limit'],
            'featured': cfg['featured_limit'],
        },
        'usage': {
            'products': products_used,
            'products_over_limit': max(0, products_used - cfg['max_products']),
            'ai_scans_used': scans['used'],
            'ai_scans_remaining': scans['remaining'],
            'ai_scan_period_start': iso(scans['period_start']),
            'ai_scan_period_end': iso(scans['period_end']),
            'ai_scans_bonus': scans['bonus'],
            'ai_scans_not_charged': scans['not_charged'],
            'locations': locations_used,
            'promotions_used': promotions['used'],
            'featured_used': featured['used'],
            'credit_period_end': iso(promotions['period_end']),
        },
        'features': {feature: ent.has(feature) for feature in plans.ALL_FEATURES},
    }
