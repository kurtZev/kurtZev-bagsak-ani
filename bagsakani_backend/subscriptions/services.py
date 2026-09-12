"""
The single source of truth for "is this user on an active paid plan?".

Every Pro-gated API asks this helper rather than reading plan fields itself, so
there is exactly one definition of Pro access in the backend. It reuses the
existing :class:`SellerSubscription` record — no separate ``is_pro`` flag, and
no second subscription system.
"""

from django.db.models import Q
from django.utils import timezone

from .models import SellerSubscription

# Plans that unlock the Pro map features. Premium is a superset of Pro, so it
# grants everything Pro does.
PRO_PLAN_IDS = (
    SellerSubscription.PlanId.PRO,
    SellerSubscription.PlanId.PREMIUM,
)

# Shown to a free user who calls a Pro-only endpoint directly.
PRO_REQUIRED_MESSAGE = (
    'This feature is available to BagSakAni Pro subscribers. '
    'Upgrade your plan to unlock it.'
)


def user_has_active_pro_subscription(user) -> bool:
    """
    True when ``user`` currently holds an ACTIVE Pro (or Premium) subscription.

    A paid plan whose ``end_date`` has passed counts as expired even if the
    stored status has not been rewritten yet, so access ends the moment the
    subscription lapses rather than at the next lifecycle sweep.
    """
    if not user or not user.is_authenticated:
        return False

    subscription = getattr(user, 'subscription', None)
    if subscription is None:
        return False

    # Rewrites a lapsed paid plan back to Free and resets monthly usage.
    subscription.check_and_update_lifecycle()

    if subscription.plan_id not in PRO_PLAN_IDS:
        return False
    if subscription.status != SellerSubscription.Status.ACTIVE:
        return False
    if subscription.end_date is not None and subscription.end_date <= timezone.now():
        return False

    return True


def active_pro_subscription_filter(prefix: str = '') -> Q:
    """
    A ``Q`` object selecting rows whose related user holds active Pro.

    Used to keep store queries to a single database round trip instead of
    checking each seller's subscription in Python.

    ``prefix`` is the lookup path from the queried model to the user, e.g.
    ``'user'`` when filtering ``SellerProfile``.
    """
    path = f'{prefix}__subscription' if prefix else 'subscription'
    now = timezone.now()

    return (
        Q(**{f'{path}__plan_id__in': PRO_PLAN_IDS})
        & Q(**{f'{path}__status': SellerSubscription.Status.ACTIVE})
        & (
            Q(**{f'{path}__end_date__isnull': True})
            | Q(**{f'{path}__end_date__gt': now})
        )
    )


def subscription_summary(user) -> dict:
    """
    Compact subscription block for the user profile payload, so the app can
    render Pro state without a second request. The backend stays the
    authority — this is a convenience, never the access check itself.
    """
    if not user or not user.is_authenticated:
        return {'plan': 'free', 'plan_name': 'Free', 'status': 'ACTIVE', 'is_pro': False}

    subscription = getattr(user, 'subscription', None)
    if subscription is None:
        return {'plan': 'free', 'plan_name': 'Free', 'status': 'ACTIVE', 'is_pro': False}

    is_pro = user_has_active_pro_subscription(user)

    return {
        'plan': subscription.plan_id,
        'plan_name': subscription.plan_name,
        'status': subscription.status,
        'end_date': subscription.end_date,
        'is_pro': is_pro,
    }
