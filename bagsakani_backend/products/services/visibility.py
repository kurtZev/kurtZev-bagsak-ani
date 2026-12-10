"""
Which products buyers may see, given each seller's current plan limit.

When a seller has more available products than their plan allows (for
example Premium with 70 listings lapsing to Free's 10), nothing is deleted
or rewritten. Instead each seller's available products are ranked oldest
first (created_at, then id) and only the first ``limit`` are public. The rule
is evaluated in SQL at read time from the live subscription, so:

* it takes effect the instant a plan lapses, with no background job;
* upgrading again restores every hidden listing automatically;
* a seller chooses which listings stay public by archiving others
  (``is_available=False`` never counts toward the limit).
"""

from django.db.models import Count, Exists, F, OuterRef, Q, Subquery, Value
from django.db.models.functions import Coalesce

from subscriptions.entitlements import product_limit_expression


def _earlier_available_count():
    from products.models import Product

    earlier = (
        Product.objects
        .filter(seller_id=OuterRef('seller_id'), is_available=True)
        .filter(
            Q(created_at__lt=OuterRef('created_at'))
            | Q(created_at=OuterRef('created_at'), id__lt=OuterRef('id'))
        )
        .order_by()
        .values('seller_id')
        .annotate(n=Count('id'))
        .values('n')
    )
    return Coalesce(Subquery(earlier), Value(0))


def with_listing_rank(queryset):
    """Annotates ``listing_rank`` (0-based) and ``listing_limit`` on each product."""
    return queryset.annotate(
        listing_rank=_earlier_available_count(),
        listing_limit=product_limit_expression(),
    )


def _sellers_over_limit():
    """
    Sellers with more available products than their plan allows. Computed once
    per query (a hashed subplan), so the per-row rank below only runs for the
    few sellers it can matter for; everyone else is waved through cheaply.
    """
    from products.models import Product

    return (
        Product.objects.filter(is_available=True)
        .order_by()
        .values('seller_id')
        .annotate(_n=Count('id'), _limit=product_limit_expression())
        .filter(_n__gt=F('_limit'))
        .values('seller_id')
    )


def within_plan_limit(queryset):
    """Drops available products that sit beyond their seller's plan limit."""
    # Order matters: Postgres evaluates OR left to right and stops at the
    # first true, so the cheap checks spare most rows the correlated count.
    return queryset.alias(
        _listing_rank=_earlier_available_count(),
        _listing_limit=product_limit_expression(),
    ).filter(
        Q(is_available=False)
        | ~Q(seller_id__in=_sellers_over_limit())
        | Q(_listing_rank__lt=F('_listing_limit'))
    )


def fresh_and_allowed(queryset):
    """
    Drops listings past their shelf life (expires_at) and meat listings whose
    slaughterhouse proof staff have not approved. Evaluated at read time, so a
    listing disappears the moment it expires, with no background job.
    """
    from django.utils import timezone

    return queryset.filter(
        Q(expires_at__isnull=True) | Q(expires_at__gt=timezone.now())
    ).exclude(
        Q(commodity__sale_rule='ACCREDITED_ONLY') & ~Q(accreditation_status='APPROVED')
    )


def publicly_listed(queryset):
    """
    Available products buyers may browse, search, order and be notified about:
    fresh (not expired), allowed by the commodity's sale rule, and not from a
    farmer paused for review (market.SellerPause).
    """
    return within_plan_limit(
        fresh_and_allowed(queryset.filter(is_available=True)).exclude(seller__market_pause__active=True)
    )


def in_stock(queryset):
    """
    Owner 2026-12-10: a sold-out post is not shown to buyers at all. It comes
    back the moment there is stock again: evaluated at read time, no job.

    In stock = what a buyer can still order (orders.serializers._available_stock):
    with options, any active option with stock; a pre-order, its allocation;
    otherwise the on-hand quantity. Orders take their stock when placed
    (unpaid ones too) and give it back when cancelled, so this is already net
    of every open order.
    """
    from products.models import ProductVariant

    active = ProductVariant.objects.filter(product=OuterRef('pk'), is_active=True)
    return queryset.filter(
        Exists(active.filter(stock__gt=0))
        | (~Exists(active) & ((Q(is_preorder=True) & Q(preorder_quantity__gt=0))
                              | (Q(is_preorder=False) & Q(quantity__gt=0))))
    )


def browsable(queryset):
    """What buyers see in lists (market, home, search, store, category,
    featured, recommendations, counts): publicly listed AND in stock. A direct
    open (cart, old order, shared link) uses publicly_listed only and shows
    "Sold out"."""
    return in_stock(publicly_listed(queryset))


def available_quantity(product, variant=None):
    """What a buyer can still order of this post (or option)."""
    from decimal import Decimal

    if variant is not None:
        return max(Decimal('0'), variant.stock or Decimal('0'))
    variants = [v for v in product.variants.all() if v.is_active]
    if variants:
        return max(Decimal('0'), sum((v.stock or Decimal('0') for v in variants), Decimal('0')))
    if product.is_preorder:
        return max(Decimal('0'), product.preorder_quantity or Decimal('0'))
    return max(Decimal('0'), product.quantity or Decimal('0'))


def stock_status(quantity, low_at=None):
    """sold_out (0) / low (at or under the setting, default 3) / in_stock."""
    from decimal import Decimal

    if low_at is None:
        from market.models import MarketSettings

        low_at = MarketSettings.get().low_stock_units
    if quantity <= 0:
        return 'sold_out'
    if quantity <= Decimal(str(low_at)):
        return 'low'
    return 'in_stock'


def is_publicly_listed(product):
    from products.models import Product

    return publicly_listed(Product.objects.filter(pk=product.pk)).exists()


def over_limit_ids(seller_profile):
    """Ids of this seller's available products currently hidden by the plan limit."""
    from products.models import Product

    # Plan limit only: an expired or unapproved listing is hidden for its own
    # reason and must not be reported as over the plan limit.
    listed = within_plan_limit(
        Product.objects.filter(seller=seller_profile, is_available=True)
    ).values_list('id', flat=True)
    return set(
        Product.objects.filter(seller=seller_profile, is_available=True)
        .exclude(id__in=list(listed))
        .values_list('id', flat=True)
    )
