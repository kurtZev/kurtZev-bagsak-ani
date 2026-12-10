"""
Query shape shared by every endpoint that serializes products as cards.

``ProductSerializer`` reads the seller (and their user and subscription), the
category, the gallery, variants, wholesale tiers and upcoming scheduled sales
of every product. Without loading those up front each product costs several
extra queries, and every query is a network round trip to Supabase -- a
20-card page used to take ~90 of them.

``with_card_relations`` loads all of it in a fixed number of queries
regardless of page size. ``preload_seller_stats`` does the same for the
per-shop figures (ratings, follower counts) nested inside each card.
"""

from django.db.models import Prefetch
from django.utils import timezone


def upcoming_sales_prefetch(lookup='scheduled_sales'):
    """
    The product's upcoming scheduled sales as ``prefetched_sales``, which
    pricing.running_sale() and ProductSerializer.get_scheduled_sale() read
    instead of querying per product. ``lookup`` may go through a relation,
    e.g. ``'items__product__scheduled_sales'``.
    """
    from products.models import ScheduledSale

    upcoming_sales = ScheduledSale.objects.filter(
        status=ScheduledSale.Status.SCHEDULED,
        ends_at__gt=timezone.now(),
    ).order_by('starts_at', 'id')
    return Prefetch(lookup, queryset=upcoming_sales, to_attr='prefetched_sales')


def with_card_relations(queryset):
    return queryset.select_related(
        'seller', 'seller__user', 'seller__user__subscription', 'category', 'commodity',
    ).prefetch_related(
        'bulk_prices',
        'images',
        'variants',
        upcoming_sales_prefetch(),
    )


def preload_seller_stats(context, sellers):
    """
    Fills the serializer-context caches used by SellerRatingMixin and
    SellerFollowMixin for every shop in ``sellers`` with three grouped
    queries, instead of three queries per shop.
    """
    from accounts.follows import followers_counts, following_counts
    from reviews.services import rating_summaries

    sellers = {s.pk: s for s in sellers if s is not None and s.pk is not None}
    if not sellers:
        return

    ratings = context.setdefault('_seller_rating_cache', {})
    missing = [pk for pk in sellers if pk not in ratings]
    if missing:
        ratings.update(rating_summaries(missing))

    followers = context.setdefault('_seller_follower_count_cache', {})
    missing = [s for pk, s in sellers.items() if pk not in followers]
    if missing:
        counts = followers_counts([s.user_id for s in missing])
        for s in missing:
            followers[s.pk] = counts.get(s.user_id, 0)

    verified = context.setdefault('_seller_verified_sales_cache', {})
    missing = [pk for pk in sellers if pk not in verified]
    if missing:
        from django.db.models import Count

        from orders.models import Order, OrderItem

        counts = dict(OrderItem.objects.filter(seller_id__in=missing, order__status=Order.Status.COMPLETED)
                      .values('seller_id').annotate(n=Count('order_id', distinct=True)).values_list('seller_id', 'n'))
        for pk in missing:
            verified[pk] = counts.get(pk, 0)

    freshness = context.setdefault('_seller_freshness_cache', {})
    missing = [pk for pk in sellers if pk not in freshness]
    if missing:
        from products.services.freshness_checks import seller_freshness_summary
        freshness.update(seller_freshness_summary(missing))

    following = context.setdefault('_user_following_count_cache', {})
    missing_users = {s.user_id for s in sellers.values()} - following.keys()
    if missing_users:
        counts = following_counts(missing_users)
        for user_id in missing_users:
            following[user_id] = counts.get(user_id, 0)
