"""Buyer "Was it fresh?" answers and the seller freshness rating built from them."""
from datetime import timedelta

from django.conf import settings
from django.db import IntegrityError, transaction
from django.db.models import Count, Q
from django.utils import timezone


class FreshnessCheckError(Exception):
    def __init__(self, message, status=400):
        super().__init__(message)
        self.message = message
        self.status = status


def seller_freshness_summary(seller_ids):
    """
    {seller_id: {'answers': n, 'fresh_percent': int | None}} for every id.
    fresh_percent stays None until FRESHNESS_RATING_MIN_CHECKS answers exist,
    so one early complaint is not shown as "0% fresh".
    """
    from products.models import FreshnessCheck

    ids = list(seller_ids)
    out = {pk: {'answers': 0, 'fresh_percent': None} for pk in ids}
    if not ids:
        return out
    rows = (FreshnessCheck.objects.filter(seller_id__in=ids).order_by().values('seller_id')
            .annotate(n=Count('id'), fresh=Count('id', filter=Q(is_fresh=True))))
    for row in rows:
        shown = row['n'] >= settings.FRESHNESS_RATING_MIN_CHECKS
        out[row['seller_id']] = {
            'answers': row['n'],
            'fresh_percent': round(100 * row['fresh'] / row['n']) if shown else None,
        }
    return out


def window_closes_at(order):
    if order.completed_at is None:
        return None
    return order.completed_at + timedelta(hours=settings.FRESHNESS_CHECK_WINDOW_HOURS)


def record_check(user, order_item, is_fresh, photo=None, note=''):
    from orders.models import Order
    from products.models import FreshnessCheck

    order = order_item.order
    if order.user_id != user.id:
        raise FreshnessCheckError('Order item not found.', status=404)
    if order.status != Order.Status.COMPLETED:
        raise FreshnessCheckError('You can answer once the order is received and completed.', status=409)
    closes = window_closes_at(order)
    if closes is None or timezone.now() > closes:
        raise FreshnessCheckError(
            f'The freshness check closes {settings.FRESHNESS_CHECK_WINDOW_HOURS} hours after the order is completed.',
            status=409,
        )
    if order_item.seller_id is None:
        raise FreshnessCheckError('This shop no longer exists.', status=409)
    if not is_fresh and not photo:
        raise FreshnessCheckError('Add a photo so staff can check it.')
    try:
        with transaction.atomic():
            return FreshnessCheck.objects.create(
                order_item=order_item,
                buyer=user,
                seller_id=order_item.seller_id,
                product_id=order_item.product_id,
                is_fresh=is_fresh,
                photo=photo or None,
                note=(note or '')[:500],
                refund_status='' if is_fresh else FreshnessCheck.Refund.OPEN,
            )
    except IntegrityError:
        raise FreshnessCheckError('You already answered for this item.', status=409)
