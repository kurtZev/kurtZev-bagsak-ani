"""Buyer-side actions on a need: decide what to do with what was found, cancel, and the sweep."""
import logging
from decimal import Decimal
from types import SimpleNamespace

from django.db import IntegrityError, transaction
from django.utils import timezone

from ..models import MatchOffer, Need
from .matcher import _fmt_qty, _notify, refresh_status, run_for_need

logger = logging.getLogger(__name__)


class NeedActionError(Exception):
    def __init__(self, message, field=None):
        super().__init__(message)
        self.message = message
        self.field = field


def _order_fields(need, data):
    """The checkout fields for an order made from a need's accepted offers."""
    from orders.models import Order

    method = data.get('transaction_method') or (
        Order.TransactionMethod.DELIVERY if need.delivery == Need.Delivery.DELIVERY else Order.TransactionMethod.PICKUP
    )
    fields = {
        'payment_method': data.get('payment_method') or Order.PaymentMethod.COD,
        'for_someone_else': bool(data.get('for_someone_else')),
        'transaction_method': method,
        'recipient_name': data.get('recipient_name') or need.buyer.name,
        'recipient_phone': data.get('recipient_phone') or (need.buyer.phone or ''),
        'delivery_address': data.get('delivery_address') or need.address,
        'delivery_notes': data.get('delivery_notes', ''),
        'meetup_details': data.get('meetup_details', ''),
    }
    lat = data.get('delivery_latitude', need.latitude)
    lng = data.get('delivery_longitude', need.longitude)
    if lat is not None and lng is not None:
        fields['delivery_latitude'] = str(lat)
        fields['delivery_longitude'] = str(lng)
    return fields


def order_accepted_offers(need, data):
    """
    Turns every ACCEPTED offer into one Order through the normal checkout
    (same stock, price and delivery checks as the cart). Returns the order.
    """
    from orders.serializers import OrderCreateSerializer

    offers = list(need.offers.filter(status=MatchOffer.Status.ACCEPTED).select_related('product'))
    if not offers:
        raise NeedActionError('No farmer has said yes yet.')
    payload = _order_fields(need, data)
    # The buyer agreed to each offer's price; a re-quote that is higher needs
    # their OK (PRICE_CHANGED), sent back as seen_prices {offer_id: price}.
    agreed = {str(k): v for k, v in (data.get('seen_prices') or {}).items()}
    payload['items'] = [{'product_id': o.product_id, 'quantity': str(o.quantity),
                         'seen_unit_price': str(agreed.get(str(o.pk), o.unit_price))} for o in offers]
    request = SimpleNamespace(user=need.buyer, data=payload)
    serializer = OrderCreateSerializer(data=payload, context={'request': request})
    if not serializer.is_valid():
        errors = serializer.errors
        first = next(iter(errors.values()))
        message = first[0] if isinstance(first, list) else first
        raise NeedActionError(str(message), field=next(iter(errors.keys())))
    from orders.price_guard import PriceChanged

    try:
        order = serializer.save()
    except PriceChanged as exc:
        by_product = {o.product_id: o.pk for o in offers}
        for line in exc.lines:
            line['offer_id'] = by_product.get(line['product_id'])
        raise
    from market.commission import announce_order
    transaction.on_commit(lambda: announce_order(order))
    ordered = Decimal('0')
    for offer in offers:
        offer.status = MatchOffer.Status.ORDERED
        offer.order = order
        offer.save(update_fields=['status', 'order'])
        ordered += offer.need_qty
    need.filled_qty = need.filled_qty + ordered
    need.save(update_fields=['filled_qty', 'updated_at'])
    return order


def _withdraw_live_offers(need):
    need.offers.filter(status__in=MatchOffer.LIVE_STATUSES).update(status=MatchOffer.Status.WITHDRAWN)


def close(need, status, now=None):
    now = now or timezone.now()
    need.status = status
    need.closed_at = now
    need.save(update_fields=['status', 'closed_at', 'updated_at'])
    _withdraw_live_offers(need)
    spawn_next(need)
    return need


def decide(need, choice, data=None, now=None):
    """
    The buyer's answer when only part (or all) was found.

    TAKE_PARTIAL           order what farmers said yes to, stop looking
    TAKE_AND_KEEP_LOOKING  order it now, keep looking for the rest
    WAIT                   order nothing yet, keep looking until all is found
    ALLOW_SUBSTITUTE       a similar product is fine; look again
    Returns (need, order or None).
    """
    data = data or {}
    now = now or timezone.now()
    if choice not in Need.Choice.values:
        raise NeedActionError('Choose what to do.', field='choice')
    order = None
    with transaction.atomic():
        need = Need.objects.select_for_update().get(pk=need.pk)
        if not need.is_live:
            raise NeedActionError('This request is already finished.')
        need.choice = choice
        need.save(update_fields=['choice', 'updated_at'])
        if choice in (Need.Choice.TAKE_PARTIAL, Need.Choice.TAKE_AND_KEEP_LOOKING):
            order = order_accepted_offers(need, data)
            if choice == Need.Choice.TAKE_PARTIAL or need.filled_qty >= need.quantity:
                close(need, Need.Status.CLOSED, now)
        elif choice == Need.Choice.ALLOW_SUBSTITUTE:
            need.allow_substitutes = True
            need.save(update_fields=['allow_substitutes', 'updated_at'])
    if need.is_live:
        run_for_need(need, now)
        need.refresh_from_db()
        refresh_status(need)
    return need, order


def cancel(need, stop_series=False, now=None):
    with transaction.atomic():
        need = Need.objects.select_for_update().get(pk=need.pk)
        if stop_series:
            root = need.series_root or need
            Need.objects.filter(pk=root.pk).update(series_stopped=True)
            need.series_stopped = True
        if need.is_live:
            close(need, Need.Status.CANCELLED, now)
    return need


def spawn_next(need):
    """For a recurring need, creates the next occurrence once (idempotent)."""
    if need.frequency == Need.Frequency.ONCE:
        return None
    root = need.series_root or need
    if root.series_stopped or need.series_stopped:
        return None
    next_date = need.next_needed_by()
    if next_date is None:
        return None
    if root.pk == need.pk and need.series_root_id is None:
        Need.objects.filter(pk=need.pk).update(series_root=need)
        need.series_root = need
    if Need.objects.filter(series_root=root, needed_by=next_date).exists():
        return None
    try:
        with transaction.atomic():
            nxt = Need.objects.create(
                buyer=need.buyer, commodity=need.commodity, quantity=need.quantity, unit=need.unit,
                frequency=need.frequency, weekday=need.weekday, needed_by=next_date,
                window_start=need.window_start, window_end=need.window_end, max_price=need.max_price,
                allow_substitutes=need.allow_substitutes, delivery=need.delivery,
                latitude=need.latitude, longitude=need.longitude, address=need.address, notes=need.notes,
                psgc_code=need.psgc_code,
                series_root=root,
            )
    except IntegrityError:
        return None
    transaction.on_commit(lambda: run_for_need(nxt))
    return nxt


def sweep(now=None):
    """
    The periodic job: expire unanswered offers and lapsed confirmations, offer
    to the next farmers, and end needs whose deadline passed. A need that
    ended with nothing ordered is EXPIRED and nothing is charged.
    """
    now = now or timezone.now()
    stats = {'needs_run': 0, 'offers_made': 0, 'expired': 0, 'closed': 0}
    for need in Need.objects.filter(status__in=Need.LIVE_STATUSES).select_related('commodity', 'buyer'):
        if now >= need.deadline():
            with transaction.atomic():
                locked = Need.objects.select_for_update().get(pk=need.pk)
                if not locked.is_live:
                    continue
                if locked.filled_qty > 0:
                    close(locked, Need.Status.CLOSED, now)
                    stats['closed'] += 1
                else:
                    close(locked, Need.Status.EXPIRED, now)
                    stats['expired'] += 1
                    _notify(
                        locked.buyer, 'No one had it in time',
                        f'No farmer had {_fmt_qty(locked.quantity)} {locked.unit} {locked.commodity.name_en} '
                        f'by {locked.needed_by:%b %d}. Nothing was charged.',
                        f'need-{locked.pk}-expired', {'kind': 'need_expired', 'need_id': str(locked.pk)},
                    )
            continue
        stats['offers_made'] += len(run_for_need(need, now))
        stats['needs_run'] += 1
    return stats
