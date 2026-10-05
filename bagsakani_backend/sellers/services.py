"""
Read-side helpers for shop followers.

Every follower figure in the app resolves through here so the count a buyer
sees is always ``COUNT(seller_follows WHERE seller = <this shop>)`` and never a
stored integer that could drift.
"""
from django.db.models import Count

from .models import SellerFollow


def with_follower_counts(queryset):
    """
    Annotates ``followers_count`` onto a SellerProfile queryset.

    Used by the list, detail and map endpoints so serializing many shops costs
    one grouped query instead of one COUNT per shop. ``distinct=True`` keeps
    the figure exact even when the caller has already joined another relation
    (the Nearby Stores query joins the seller's subscription, for example).
    """
    return queryset.annotate(
        followers_count=Count('followers', distinct=True)
    )


def is_store_open(opening_time, closing_time, now=None):
    """
    Whether a store is open at ``now`` (a ``datetime.time``), judged against
    the hours the seller saved.

    Returns ``None`` when the seller has not set both times, so the app can
    show nothing rather than a guessed status. Hours that cross midnight
    (e.g. 20:00 - 02:00) are supported, and identical opening and closing
    times mean the store is open all day.
    """
    if opening_time is None or closing_time is None:
        return None

    if now is None:
        # TIME_ZONE is the marketplace's own (Asia/Manila), which is where
        # every store is, so the status never depends on the buyer's device.
        from django.utils import timezone
        now = timezone.localtime().time()

    if opening_time == closing_time:
        return True
    if opening_time < closing_time:
        return opening_time <= now < closing_time
    return now >= opening_time or now < closing_time


def follower_count(seller) -> int:
    """The authoritative follower count for one shop."""
    return SellerFollow.objects.filter(seller=seller).count()


def following_count(user) -> int:
    """How many shops this account follows, counted from the same rows."""
    return SellerFollow.objects.filter(follower=user).count()


def followed_seller_ids(user) -> set:
    """
    Shop ids the given user currently follows, as one query.

    Anonymous users follow nothing, which is what makes ``is_following`` false
    for a signed-out buyer without a per-shop lookup.
    """
    if not user or not getattr(user, 'is_authenticated', False):
        return set()
    return set(
        SellerFollow.objects
        .filter(follower=user)
        .values_list('seller_id', flat=True)
    )


def is_following(user, seller) -> bool:
    """Whether this viewer follows this shop."""
    if not user or not getattr(user, 'is_authenticated', False):
        return False
    return SellerFollow.objects.filter(follower=user, seller=seller).exists()
