"""
Read-side helpers for buyer reviews: seller rating aggregation and the
eligibility rules that decide whether a buyer may review a transaction.

Both are used by the API and by the seller/product serializers so a rating is
always derived from the same source of truth — the Review rows themselves.
"""
from decimal import Decimal, ROUND_HALF_UP

from django.db.models import Count

from orders.models import Order, OrderItem
from .models import Review


def rating_summary(seller) -> dict:
    """
    Overall rating figures for one seller: average, total, and the count for
    each star level (always all five keys, so the UI can draw an empty bar).

    Resolved with a single grouped query; the average is derived from the
    distribution rather than costing a second aggregate.
    """
    return _summary_for(Review.objects.filter(seller=seller))


def product_reviews(product):
    """
    The reviews of exactly this listing. Filtered by the product key *and* by
    the product's current owner, so a listing that changed hands never shows
    the previous seller's reviews.
    """
    return Review.objects.filter(product_id=product.id, seller_id=product.seller_id)


def product_rating_summary(product) -> dict:
    """Same shape as :func:`rating_summary`, for one product's own reviews."""
    return _summary_for(product_reviews(product))


def _summary_for(queryset) -> dict:
    return _summary_from_rows(queryset.values('rating').annotate(count=Count('id')))


def rating_summaries(seller_ids) -> dict:
    """
    ``{seller_id: summary}`` for many sellers in one grouped query, in exactly
    the shape :func:`rating_summary` returns. Sellers without reviews get the
    empty summary. Used where a list of shops is serialized at once.
    """
    seller_ids = list(seller_ids)
    grouped = {seller_id: [] for seller_id in seller_ids}
    rows = (
        Review.objects
        .filter(seller_id__in=seller_ids)
        .values('seller_id', 'rating')
        .annotate(count=Count('id'))
    )
    for row in rows:
        grouped[row['seller_id']].append(row)
    return {seller_id: _summary_from_rows(r) for seller_id, r in grouped.items()}


def _summary_from_rows(rows) -> dict:
    distribution = {str(star): 0 for star in range(1, 6)}
    total = 0
    weighted = 0

    for row in rows:
        distribution[str(row['rating'])] = row['count']
        total += row['count']
        weighted += row['rating'] * row['count']

    average = (Decimal(weighted) / Decimal(total)) if total else Decimal('0')
    return {
        'average_rating': float(average.quantize(Decimal('0.1'), rounding=ROUND_HALF_UP)),
        'review_count': total,
        'rating_distribution': distribution,
    }


def sellers_in_order(order: Order):
    """Distinct seller profiles that fulfilled at least one line of the order."""
    seller_ids = (
        OrderItem.objects
        .filter(order=order, seller__isnull=False)
        .values_list('seller_id', flat=True)
        .distinct()
    )
    return list(seller_ids)


def order_review_state(order: Order, user) -> dict:
    """
    Everything the buyer's order history needs to render review status:
    whether this order can still be reviewed, which sellers are outstanding,
    and which reviews already exist.

    Reads through the related managers so a caller that prefetched
    `reviews__seller` / `items__seller` pays no extra queries per order.
    """
    is_buyer = order.user_id == getattr(user, 'id', None)
    is_completed = order.status == Order.Status.COMPLETED

    existing = [review for review in order.reviews.all() if review.buyer_id == order.user_id]
    reviewed_seller_ids = {review.seller_id for review in existing}

    pending = []
    if is_buyer and is_completed:
        for item in order.items.all():
            if item.seller_id and item.seller_id not in reviewed_seller_ids:
                if not any(entry['seller_id'] == item.seller_id for entry in pending):
                    pending.append({
                        'seller_id': item.seller_id,
                        'shop_name': item.seller.shop_name,
                    })

    return {
        'is_reviewed': bool(existing) and not pending,
        'can_review': bool(pending),
        'pending_sellers': pending,
        'reviewed_seller_ids': sorted(reviewed_seller_ids),
        'review_ids': [review.id for review in existing],
    }


def products_from_seller_in_order(order: Order, seller_id: int):
    """
    Distinct product ids the order bought from this seller, keeping only the
    listings that seller still owns (a product moved to another shop is never
    credited with this seller's review).
    """
    return list(
        OrderItem.objects
        .filter(
            order=order,
            seller_id=seller_id,
            product__isnull=False,
            product__seller_id=seller_id,
        )
        .values_list('product_id', flat=True)
        .distinct()
    )


def resolve_review_product(order: Order, seller_id: int, requested_product_id=None):
    """
    Returns ``(product_id_or_None, error_or_None)``.

    With an explicit ``requested_product_id`` the product must be one this
    order actually bought from this seller - anything else is rejected. With
    none, the product is filled in only when the order holds exactly one
    product from the seller; a multi-product order stays a shop-level review.
    """
    candidates = products_from_seller_in_order(order, seller_id)
    if requested_product_id is not None:
        if requested_product_id not in candidates:
            return None, 'That product was not bought from this seller in this order.'
        return requested_product_id, None
    if len(candidates) == 1:
        return candidates[0], None
    return None, None


def eligibility_error(order: Order, user, seller_id: int):
    """
    Returns a human-readable reason the buyer may not review, or None when the
    review is allowed. This is the authoritative check — the client's opinion
    about eligibility is never trusted.
    """
    if order.user_id != user.id:
        return 'You can only review orders that you placed yourself.'

    if order.status != Order.Status.COMPLETED:
        return 'You can only review an order once it has been completed.'

    if seller_id not in sellers_in_order(order):
        return 'That seller was not part of this order.'

    if Review.objects.filter(order=order, seller_id=seller_id).exists():
        return 'You have already reviewed this seller for this order.'

    return None
