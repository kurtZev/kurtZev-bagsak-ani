"""
Read-side helpers for shop followers.

Following a shop is following the account that owns it, so every figure here
is read from the same ``accounts.Follow`` rows as the account follow endpoints
(see accounts.follows). Nothing is stored as an integer that could drift.
"""
from django.db.models import Count, IntegerField, OuterRef, Subquery
from django.db.models.functions import Coalesce

from accounts import follows
from accounts.models import Follow


def _count_subquery(links, group_field):
    return Coalesce(
        Subquery(
            links.order_by().values(group_field).annotate(n=Count('pk')).values('n')[:1],
            output_field=IntegerField(),
        ),
        0,
    )


def with_follower_counts(queryset):
    """
    Annotates ``followers_count`` and ``following_count`` onto a
    SellerProfile queryset.

    Used by the list, detail and map endpoints so serializing many shops costs
    two correlated subqueries instead of a COUNT per shop. Subqueries rather
    than joins keep the figures exact when the caller has already joined
    another relation (the Nearby Stores query joins the subscription).
    """
    followers = Follow.objects.filter(
        following_id=OuterRef('user_id'),
        follower__is_active=True,
        follower__deleted_at__isnull=True,
    )
    following = Follow.objects.filter(
        follower_id=OuterRef('user_id'),
        following__is_active=True,
        following__deleted_at__isnull=True,
    )
    return queryset.annotate(
        followers_count=_count_subquery(followers, 'following_id'),
        following_count=_count_subquery(following, 'follower_id'),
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
    return follows.followers_count(seller.user_id)


def following_count(user) -> int:
    """How many accounts this one follows (a user or a user id)."""
    return follows.following_count(user)


def followed_seller_ids(user) -> set:
    """
    Shop ids the given user currently follows, as one query.

    Anonymous users follow nothing, which is what makes ``is_following`` false
    for a signed-out buyer without a per-shop lookup.
    """
    from .models import SellerProfile

    if not user or not getattr(user, 'is_authenticated', False):
        return set()
    return set(
        SellerProfile.objects
        .filter(user_id__in=Follow.objects.filter(follower=user).values('following_id'))
        .values_list('id', flat=True)
    )


def is_following(user, seller) -> bool:
    """Whether this viewer follows this shop."""
    return follows.is_following(user, seller.user_id)
