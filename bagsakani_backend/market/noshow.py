"""
A buyer who was not there (delivery failed for a buyer reason, or a pickup /
meet-up nobody came to). One place for all of it:
    - counts a no-show on the buyer (market.trust; 2 = pay first, 3 = paused)
    - cancels the order and puts the goods back in the farmer's stock
    - keeps the no-show fee from anything paid (farmer: spoiled goods; rider:
      wasted trip) and refunds the rest (escrow)
    - asks the farmer whether to sell what came back fast (Bagsak Presyo)
"""
import logging

from django.conf import settings
from django.db import transaction

from . import trust
from .models import NoShowEvent

logger = logging.getLogger(__name__)


class NoShowError(Exception):
    def __init__(self, message, status=409):
        super().__init__(message)
        self.message = message
        self.status = status


def is_buyer_no_show_reason(reason):
    """Does a rider's 'could not deliver' reason blame the buyer (not home / refused / fake address)?"""
    text = (reason or '').strip().lower()
    if not text or text.startswith('review:'):
        return False
    return any(k in text for k in getattr(settings, 'NO_SHOW_FAILURE_REASONS', []))


def order_no_show(order, kind, key, note='', rider_trip=False):
    """Returns the NoShowEvent (None if this key was already counted)."""
    from escrow.services import settle_no_show
    from orders.models import Order
    from orders.stock import cancel

    with transaction.atomic():
        order = Order.objects.select_for_update().get(pk=order.pk)
        if order.status in (Order.Status.COMPLETED, Order.Status.CANCELLED):
            raise NoShowError('This order is already finished.')
        event = trust.record_no_show(order.user, kind, key, order=order, note=note)
        cancel(order, Order.CancelledBy.NO_SHOW)
        settle_no_show(order, rider_trip=rider_trip)
        transaction.on_commit(lambda: bagsak_presyo_prompt(order))
    return event


def bagsak_presyo_prompt(order):
    """Tells each farmer what came back and offers Bagsak Presyo for it."""
    try:
        from notifications.services import NotificationService
    except Exception:  # pragma: no cover
        return
    per_seller = {}
    for item in order.items.select_related('seller__user', 'product'):
        if item.seller_id and item.product_id:
            per_seller.setdefault(item.seller, []).append(item)
    for seller, items in per_seller.items():
        names = ', '.join(f'{i.quantity.normalize():f} {i.unit} {i.product_name}' for i in items)[:200]
        try:
            NotificationService.send_notification(
                recipient=seller.user, title='The buyer did not receive the order',
                message=f'{names} is back in your stock. Sell it fast with Bagsak Presyo?',
                related_order=order, event_id=f'noshow-{order.pk}-{seller.pk}',
                data={'action': 'bagsak_presyo', 'product_ids': [i.product_id for i in items]},
            )
        except Exception:
            logger.exception('bagsak presyo prompt failed')


def seller_marks_no_show(order, seller, note=''):
    """POST /api/market/orders/<id>/no-show/: the farmer waited at pickup / meet-up and nobody came."""
    from orders.models import Order

    if not order.items.filter(seller=seller).exists():
        raise NoShowError('Not found.', status=404)
    if order.transaction_method == Order.TransactionMethod.DELIVERY:
        raise NoShowError('For deliveries the rider reports it.')
    if order.status not in (Order.Status.TO_SHIP, Order.Status.TO_RECEIVE, Order.Status.PREORDER):
        raise NoShowError('This order is not waiting for the buyer.')
    return order_no_show(order, NoShowEvent.Kind.PICKUP_NO_SHOW, f'order:{order.pk}:pickup', note=note)


def confirm_prank(order, staff_user, note=''):
    """Staff confirmed a prank order: counts as a prank (blocks) and cancels it if still open."""
    from orders.models import Order

    if order.status not in (Order.Status.COMPLETED, Order.Status.CANCELLED):
        return order_no_show(order, NoShowEvent.Kind.PRANK_CONFIRMED, f'order:{order.pk}:prank',
                             note=note or f'confirmed by {staff_user}')
    return trust.record_no_show(order.user, NoShowEvent.Kind.PRANK_CONFIRMED, f'order:{order.pk}:prank',
                                order=order, note=note or f'confirmed by {staff_user}')
