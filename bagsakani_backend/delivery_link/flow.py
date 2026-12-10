"""
Confirm first, pay, then the rider (owner 2026-12-10).

Contract: smartpath-delivery docs/CONFIRM_FIRST.md (Delivery migration 33).

1. Checkout: per farm, "I'll pick it up at the farm" (free) or "Deliver to
   me" at the price BagsakAni Delivery computes from the farmer's pickup pin
   to the buyer's pin (as soon as possible, or the area's delivery day).
2. The order is placed but cannot be paid (Order.awaiting_delivery). Each
   delivered farm is booked with confirm_first: nobody rides yet.
3. A coordinator accepts (window + rider) or says Not available; a farmer
   with his own vehicle seat accepts his own jobs. Not available, or no
   answer in time: that farm becomes pick up.
4. Once every farm is decided the buyer may pay (goods + delivery, one
   payment); the pay-in-time clock starts then. She may still choose pick up.
5. Paid (or cash on delivery after Accept): the job is released to its rider.
6. A refund only when a released delivery fails for a reason that is not the
   buyer's: the farm's delivery fee goes back; the goods wait for pick up.

Every step is written to the order history (orders.OrderEvent).

delivery_choices entries gain:
  state:  booking | waiting | confirmed | released | pickup | legacy
  who:    rider | farmer
  service: express | run, slot (run)
  confirm_by, window_from, window_to, rider_name, note
"""
import logging
from decimal import Decimal

from django.db import transaction
from django.utils import timezone
from django.utils.dateparse import parse_datetime

from . import client
from .models import DeliveryBooking

logger = logging.getLogger(__name__)
ZERO = Decimal('0.00')

BOOKING, WAITING, CONFIRMED, RELEASED, PICKUP, LEGACY = (
    'booking', 'waiting', 'confirmed', 'released', 'pickup', 'legacy')
UNDECIDED = (BOOKING, WAITING)
DELIVER_METHODS = ('farmer', 'rider')
DELIVERY_LABEL = 'BagsakAni Delivery'


# ---------------------------------------------------------------------------
# History
# ---------------------------------------------------------------------------

def log(order, kind, text, by=None, label='', reason='', seller=None, delivery_id=None, at=None):
    from orders.models import OrderEvent

    by_user = by if getattr(by, 'is_authenticated', False) else None
    return OrderEvent.objects.create(
        order_id=order.pk, at=at or timezone.now(), kind=kind[:40], text=str(text)[:300],
        reason=str(reason or '')[:300], by_user=by_user, by_label=(label or ('' if by_user else 'System'))[:80],
        seller_id=getattr(seller, 'pk', seller), delivery_id=delivery_id)


def _notify(user, title, message, order, event_id):
    try:
        from notifications.services import NotificationService

        NotificationService.send_notification(recipient=user, title=title, message=message,
                                              related_order=order, event_id=event_id)
    except Exception:  # pragma: no cover - a notice never blocks a money/delivery step
        logger.exception('notification failed')


def _peso(v):
    return f'P{Decimal(str(v or 0)):,.2f}'


def _when(dt):
    if dt is None:
        return ''
    return timezone.localtime(dt).strftime('%a %b %d, %I:%M %p').replace(' 0', ' ')


# ---------------------------------------------------------------------------
# delivery_choices helpers
# ---------------------------------------------------------------------------

def entry(order, seller_id):
    return next((c for c in (order.delivery_choices or []) if c.get('seller_id') == seller_id), None)


def _update_entry(order, seller_id, **fields):
    choices = [dict(c) for c in (order.delivery_choices or [])]
    for c in choices:
        if c.get('seller_id') == seller_id:
            c.update({k: (str(v) if isinstance(v, Decimal) else v) for k, v in fields.items()})
    order.delivery_choices = choices
    return next((c for c in choices if c.get('seller_id') == seller_id), None)


def recompute_totals(order):
    """Shipping = the delivered farms' fees; pick up is free. Never below zero."""
    from orders.models import Order

    shipping = sum((Decimal(str(c.get('fee') or '0')) for c in (order.delivery_choices or [])
                    if c.get('method') in DELIVER_METHODS + ('group',) and c.get('state') != PICKUP), ZERO)
    order.shipping_fee = shipping.quantize(Decimal('0.01'))
    order.total_amount = max(ZERO, (order.subtotal - (order.member_discount_amount or ZERO) + order.shipping_fee
                                    + (order.buyer_platform_fee or ZERO)).quantize(Decimal('0.01')))
    if any(c.get('method') in DELIVER_METHODS and c.get('state') != PICKUP for c in (order.delivery_choices or [])):
        order.transaction_method = Order.TransactionMethod.DELIVERY
    elif order.delivery_choices:
        order.transaction_method = Order.TransactionMethod.PICKUP


def is_confirm_first_order(order):
    return any(c.get('state') in (BOOKING, WAITING, CONFIRMED, RELEASED) or
               (c.get('state') == PICKUP and c.get('was_method'))
               for c in (order.delivery_choices or []))


# ---------------------------------------------------------------------------
# Booking at order time
# ---------------------------------------------------------------------------

def book_order(order_id):
    """After the order is saved: book every farm waiting to be booked. Never raises."""
    from orders.models import Order
    from sellers.models import SellerProfile

    order = Order.objects.filter(pk=order_id).first()
    if order is None:
        return
    for c in list(order.delivery_choices or []):
        if c.get('state') != BOOKING:
            continue
        seller = SellerProfile.objects.filter(pk=c['seller_id']).first()
        try:
            book_farm(order, seller)
        except Exception as exc:  # noqa: BLE001 -- any failure means: this farm is pick up
            message = getattr(exc, 'message', '') or 'Delivery could not be booked.'
            logger.warning('confirm-first booking failed for order %s farm %s: %s', order.pk, c['seller_id'], exc)
            farm_to_pickup(order.pk, c['seller_id'], f'Delivery could not be booked: {message}', label=DELIVERY_LABEL,
                           cancel_job=False)


def book_farm(order, seller):
    from . import services

    c = entry(order, seller.pk)
    items = services._seller_items(order, seller)
    body = services._base_body(order, seller, items)
    body.update({
        'confirm_first': True,
        'idempotency_key': f'bagsakani:{order.pk}:{seller.pk}:cf',
        'max_fare': float(Decimal(str(c.get('fee') or '0'))),
        'service': 'run' if c.get('service') == 'run' else 'express',
    })
    if c.get('service') == 'run' and c.get('slot'):
        body['run_slot'] = c['slot']
    # Delivery routes the job itself (owner 2026-12-10): the farmer when he
    # has an own-vehicle seat, else the nearest Women group covering the farm.
    mode = DeliveryBooking.Mode.OWN_VEHICLE if c.get('method') == 'farmer' else DeliveryBooking.Mode.OPEN_RIDER
    data = client.book(body)
    quoted, delivery_fare, service_fee = client.parse_fare_split(data)
    if data.get('hold') != 'coordinator':
        # This Delivery server has no confirm-first yet: a rider could go
        # before the buyer pays. Take the job back; the farm then works as
        # before (the farmer books after payment).
        try:
            client.cancel(data.get('delivery_id') or data.get('id'), 'Booked again after payment.')
        except Exception:  # noqa: BLE001
            logger.exception('could not take back a job booked without confirm-first')
        with transaction.atomic():
            from orders.models import Order

            locked = Order.objects.select_for_update().get(pk=order.pk)
            _update_entry(locked, seller.pk, state=LEGACY)
            locked.save(update_fields=['delivery_choices', 'updated_at'])
            check_decided(locked)
        return None
    with transaction.atomic():
        from orders.models import Order

        locked = Order.objects.select_for_update().get(pk=order.pk)
        booking = DeliveryBooking.objects.create(
            order=locked, seller=seller, mode=mode, confirm_first=True, hold='coordinator',
            delivery_id=data.get('delivery_id') or data.get('id'), status=data.get('status') or 'requested',
            tracking_url=data.get('tracking_url') or '', quoted_fare=quoted, delivery_fare=delivery_fare,
            service_fee=service_fee, fee_payment=body['fee_payment'],
            delivery_pin=str(((data.get('proof') or {}).get('delivery_pin')) or '')[:8],
            confirm_by=parse_datetime(data.get('confirm_by') or '') if data.get('confirm_by') else None,
            service=body['service'], own_rider_id=c.get('own_rider_id'),
        )
        if mode == DeliveryBooking.Mode.OWN_VEHICLE:
            from market import own_vehicle

            booking.own_vehicle_fee_rate = own_vehicle.rate()
            services._set_own_vehicle_fee(booking)
            booking.save(update_fields=['own_vehicle_fee_rate', 'own_vehicle_fee_amount'])
        _update_entry(locked, seller.pk, state=WAITING,
                      confirm_by=booking.confirm_by.isoformat() if booking.confirm_by else None)
        locked.save(update_fields=['delivery_choices', 'updated_at'])
        who = 'the farmer' if mode == DeliveryBooking.Mode.OWN_VEHICLE else 'the delivery coordinator'
        log(locked, 'delivery_booked',
            f'{seller.shop_name}: delivery {_peso(c.get("fee"))} waiting for {who} to accept'
            + (f' (by {_when(booking.confirm_by)})' if booking.confirm_by else ''),
            label=DELIVERY_LABEL, seller=seller, delivery_id=booking.delivery_id)
        if mode == DeliveryBooking.Mode.OWN_VEHICLE:
            _notify(seller.user, 'A delivery to accept',
                    f'Order {locked.order_number}: open My deliveries, accept it and set the time, '
                    'or say not available.',
                    locked, f'cf-{booking.delivery_id}-ask')
    return booking


# ---------------------------------------------------------------------------
# Accept, not available, pick up instead
# ---------------------------------------------------------------------------

def accept(booking, window_from, window_to, rider_id=None, by=None, label='', reason=''):
    """The farmer (own vehicle) or a super admin accepts on BagsakAni's side."""
    from . import services

    if booking.hold != 'coordinator':
        raise services.BookingError('This delivery is not waiting to be accepted.')
    if window_from is None or window_to is None or window_to <= window_from:
        raise services.BookingError('Choose when the delivery will come (from and to).', status=400)
    if window_from < timezone.now() - timezone.timedelta(minutes=5):
        raise services.BookingError('Choose a time from now on.', status=400)
    rider = rider_id or booking.own_rider_id
    if not rider:
        raise services.BookingError('Choose the rider (their number in BagsakAni Delivery).', status=400)
    body = {'requested_by': services.requester_id(booking.seller),
            'scheduled_for': window_from.isoformat(), 'deliver_by': window_to.isoformat(), 'rider_id': rider}
    try:
        data = client.confirm(booking.delivery_id, body)
    except client.DeliveryUnavailable as exc:
        raise services.BookingError(exc.message, status=503)
    except client.DeliveryError as exc:
        raise services.BookingError(exc.message, status=exc.status if exc.status < 500 else 409)
    data.setdefault('hold', 'payment')
    data.setdefault('confirmed', {'window_from': window_from.isoformat(), 'window_to': window_to.isoformat()})
    return on_confirmed(booking.pk, data, by=by, label=label, reason=reason)


def not_available(booking, reason='', by=None, label=''):
    from . import services

    if booking.hold != 'coordinator':
        raise services.BookingError('Only a delivery waiting to be accepted can be marked not available.')
    reason = (reason or '').strip() or 'No rider is free for this delivery.'
    try:
        client.not_available(booking.delivery_id, services.requester_id(booking.seller), reason)
    except client.DeliveryUnavailable as exc:
        raise services.BookingError(exc.message, status=503)
    except client.DeliveryError as exc:
        if exc.status != 409:
            raise services.BookingError(exc.message, status=exc.status if exc.status < 500 else 409)
    return on_ended(booking.pk, 'unavailable', reason, by=by, label=label)


def on_confirmed(booking_id, data, by=None, label=DELIVERY_LABEL, reason=''):
    """hold: coordinator -> payment (webhook or our own Accept)."""
    from orders.models import Order

    with transaction.atomic():
        booking = DeliveryBooking.objects.select_for_update().get(pk=booking_id)
        if booking.hold != 'coordinator':
            return booking
        order = Order.objects.select_for_update().get(pk=booking.order_id)
        conf = data.get('confirmed') or {}
        booking.hold = 'payment'
        booking.confirmed_at = parse_datetime(conf.get('at') or '') or timezone.now()
        booking.window_from = parse_datetime(conf.get('window_from') or data.get('scheduled_for') or '') \
            or booking.window_from
        booking.window_to = parse_datetime(conf.get('window_to') or data.get('deliver_by') or '') or booking.window_to
        rider = conf.get('rider') or data.get('rider') or None
        if rider:
            booking.rider = rider
        quoted, delivery_fare, service_fee = client.parse_fare_split(data)
        c = entry(order, booking.seller_id) or {}
        price_note = ''
        if quoted is not None and data.get('price_changed') and quoted > 0:
            booking.quoted_fare, booking.delivery_fare, booking.service_fee = quoted, delivery_fare, service_fee
            if Decimal(str(c.get('fee') or '0')) != quoted:
                price_note = f' New price {_peso(quoted)} (was {_peso(c.get("fee"))}): a bigger vehicle is needed.'
                c = _update_entry(order, booking.seller_id, fee=quoted)
        booking.save()
        rider_name = (booking.rider or {}).get('name') or ''
        if data.get('handled_by'):
            from .services import delivered_by

            _update_entry(order, booking.seller_id, delivered_by=delivered_by(data))
        c = _update_entry(order, booking.seller_id, state=CONFIRMED,
                          window_from=booking.window_from.isoformat() if booking.window_from else None,
                          window_to=booking.window_to.isoformat() if booking.window_to else None,
                          rider_name=rider_name)
        recompute_totals(order)
        order.save(update_fields=['delivery_choices', 'shipping_fee', 'total_amount', 'transaction_method',
                                  'updated_at'])
        who = by_words(by, label)
        if by is None and conf.get('by'):
            who = f'{label}: {conf["by"]}'[:80]
        log(order, 'delivery_accepted',
            f'{booking.seller.shop_name}: delivery accepted for {_when(booking.window_from)} to '
            f'{_when(booking.window_to)}' + (f', rider {rider_name}' if rider_name else '') + '.' + price_note,
            by=by, label=who, reason=reason, seller=booking.seller_id, delivery_id=booking.delivery_id)
        if order.payment_method == Order.PaymentMethod.COD or order.status != Order.Status.TO_PAY:
            # Cash at the door, or already paid: nothing to wait for.
            transaction.on_commit(lambda: release(booking.pk))
        check_decided(order)
        return booking


def on_ended(booking_id, status, reason, by=None, label=DELIVERY_LABEL):
    """
    unavailable / cancelled / failed for a confirm-first job: that farm becomes
    pick up. If the buyer already paid the delivery (released, then the rider
    failed for a reason that is not hers) the fee goes back to her.
    """
    from orders.models import Order

    with transaction.atomic():
        booking = DeliveryBooking.objects.select_for_update().get(pk=booking_id)
        booking.hold = ''
        if booking.status not in DeliveryBooking.FINAL:
            booking.status = status
        booking.failure_reason = (reason or booking.failure_reason or '')[:255]
        booking.save(update_fields=['hold', 'status', 'failure_reason', 'updated_at'])
        order = Order.objects.get(pk=booking.order_id)
        if order.status == Order.Status.CANCELLED:
            return booking
    text = {'unavailable': 'Delivery not available', 'cancelled': 'Delivery cancelled',
            'failed': 'Delivery did not go through'}.get(status, 'Delivery ended')
    farm_to_pickup(order.pk, booking.seller_id, f'{text}. {reason}'.strip(' .') + '.', by=by, label=label,
                   cancel_job=False, refund_if_paid=True)
    return booking


def on_released(booking_id, by_label=DELIVERY_LABEL):
    """hold went to null (we released it, or Delivery staff did)."""
    from orders.models import Order

    with transaction.atomic():
        b = DeliveryBooking.objects.select_for_update(of=('self',)).select_related('seller').get(pk=booking_id)
        if b.hold != 'payment':
            return False
        b.hold, b.released_at = '', timezone.now()
        b.save(update_fields=['hold', 'released_at', 'updated_at'])
        order = Order.objects.select_for_update().get(pk=b.order_id)
        _update_entry(order, b.seller_id, state=RELEASED)
        order.save(update_fields=['delivery_choices', 'updated_at'])
        log(order, 'released', f'{b.seller.shop_name}: sent to the rider.', label=by_label,
            seller=b.seller_id, delivery_id=b.delivery_id)
    return True


def cancel_order_jobs(order_id, reason='The order was cancelled.'):
    """The order is cancelled (not paid in time, the buyer, staff): its waiting jobs end too."""
    for b in DeliveryBooking.objects.filter(order_id=order_id, confirm_first=True).exclude(
            status__in=DeliveryBooking.FINAL):
        if b.status == 'picked_up':
            continue
        try:
            client.cancel(b.delivery_id, reason[:200])
        except Exception as exc:  # noqa: BLE001 -- the Delivery sweep ends a held job anyway
            logger.warning('could not cancel delivery %s: %s', b.delivery_id, exc)
            continue
        DeliveryBooking.objects.filter(pk=b.pk).update(status='cancelled', hold='', failure_reason=reason[:255],
                                                       updated_at=timezone.now())


def farm_to_pickup(order_id, seller_id, reason, by=None, label='', cancel_job=True, refund_if_paid=True):
    """
    This farm's goods are picked up at the farm instead: the delivery fee comes
    off the order. If it was already paid (a released delivery that failed for
    a reason not the buyer's), that fee is refunded. Returns the order.
    """
    from escrow.services import refund_from_order
    from orders.models import Order

    job_to_cancel = None
    with transaction.atomic():
        order = Order.objects.select_for_update().get(pk=order_id)
        c = entry(order, seller_id)
        if c is None or c.get('state') == PICKUP or c.get('method') not in DELIVER_METHODS \
                or order.status == Order.Status.CANCELLED:
            return order
        fee = Decimal(str(c.get('fee') or '0'))
        paid_online = order.payment_method == Order.PaymentMethod.ONLINE and order.status not in (
            Order.Status.TO_PAY, Order.Status.CANCELLED)
        booking = (DeliveryBooking.objects.select_for_update()
                   .filter(order=order, seller_id=seller_id).exclude(status__in=DeliveryBooking.FINAL).first())
        if booking is not None and booking.status in ('picked_up',):
            from . import services

            raise services.BookingError('The rider already has the goods.')
        if booking is not None and cancel_job:
            job_to_cancel = booking.delivery_id
            booking.status, booking.hold = 'cancelled', ''
            booking.failure_reason = reason[:255]
            booking.save(update_fields=['status', 'hold', 'failure_reason', 'updated_at'])
        _update_entry(order, seller_id, method='pickup', state=PICKUP, fee='0.00', was_method=c.get('method'),
                      was_fee=str(fee), note=reason[:200])
        recompute_totals(order)
        order.save(update_fields=['delivery_choices', 'shipping_fee', 'total_amount', 'transaction_method',
                                  'updated_at'])
        from sellers.models import SellerProfile

        shop = SellerProfile.objects.filter(pk=seller_id).values_list('shop_name', flat=True).first() or 'The farm'
        log(order, 'farm_to_pickup', f'{shop}: pick up at the farm instead. Delivery fee {_peso(fee)} removed.',
            by=by, label=by_words(by, label), reason=reason, seller=seller_id)
        if paid_online and refund_if_paid and fee > 0:
            refund_from_order(order, fee, f'Delivery fee back: {reason}'[:255], key=f'cf-fee:{order.pk}:{seller_id}')
            log(order, 'delivery_fee_refunded', f'{shop}: delivery fee {_peso(fee)} refunded.',
                by=by, label=by_words(by, label), reason=reason, seller=seller_id)
        _notify(order.user, 'Pick up at the farm',
                f'{shop} (order {order.order_number}): {reason}. Your goods wait for pick up at the farm'
                + ('; the delivery fee comes back to you.' if paid_online and fee > 0 else '.'),
                order, f'cf-pickup-{order.pk}-{seller_id}')
        check_decided(order)
    if job_to_cancel:
        try:
            client.cancel(job_to_cancel, reason[:200])
        except Exception:  # noqa: BLE001 -- the job is already off our books; staff see it in Delivery
            logger.exception('could not cancel delivery %s', job_to_cancel)
    return order


def pickup_instead(order, seller_id, buyer):
    """The buyer: "I'll pick it up instead" (before she pays)."""
    from orders.models import Order

    from . import services

    if order.user_id != buyer.pk:
        raise services.BookingError('Not found.', status=404)
    c = entry(order, seller_id)
    if c is None or c.get('method') not in DELIVER_METHODS or c.get('state') not in (BOOKING, WAITING, CONFIRMED):
        raise services.BookingError('This farm is not waiting for delivery.')
    if order.payment_method == Order.PaymentMethod.ONLINE and order.status != Order.Status.TO_PAY:
        raise services.BookingError('You already paid. Ask the farmer or BagsakAni to change it.')
    return farm_to_pickup(order.pk, seller_id, 'You chose to pick it up at the farm.', by=buyer)


# ---------------------------------------------------------------------------
# Decided -> payable; paid -> release
# ---------------------------------------------------------------------------

def check_decided(order):
    """Call with the order row locked. Opens payment once no farm is undecided."""
    from orders.models import Order

    if not order.awaiting_delivery:
        return False
    if any(c.get('state') in UNDECIDED for c in (order.delivery_choices or [])):
        return False
    now = timezone.now()
    order.awaiting_delivery = False
    order.payable_since = now
    order.save(update_fields=['awaiting_delivery', 'payable_since', 'updated_at'])
    if order.status == Order.Status.TO_PAY:
        from market.models import MarketSettings

        minutes = MarketSettings.get().transfer_payment_minutes
        until = now + timezone.timedelta(minutes=minutes)
        log(order, 'pay_open', f'Every delivery is decided. The buyer may pay {_peso(order.total_amount)} '
            f'until {_when(until)}.')
        _notify(order.user, 'Your order is ready to pay',
                f'Order {order.order_number}: pay {_peso(order.total_amount)} (goods and delivery) by '
                f'{_when(until)}, or it is cancelled. You can still choose to pick it up at the farm.',
                order, f'cf-pay-{order.pk}')
    return True


def release(booking_id):
    """The buyer paid (or pays cash at the door): the job goes to its rider. Never raises."""
    booking = DeliveryBooking.objects.filter(pk=booking_id).first()
    if booking is None or booking.hold != 'payment':
        return False
    try:
        client.release(booking.delivery_id)
    except client.DeliveryError as exc:
        if exc.status != 409:
            logger.warning('release of delivery %s failed: %s', booking.delivery_id, exc)
            return False
        # 409: already released (a retry, or Delivery staff did it) -- fall through.
    except Exception as exc:  # noqa: BLE001 -- the Stuck page shows it; staff press Release again
        logger.warning('release of delivery %s failed: %s', booking.delivery_id, exc)
        return False
    return on_released(booking.pk)


def release_paid(order_id):
    """After payment: release every accepted job of the order."""
    for pk in DeliveryBooking.objects.filter(order_id=order_id, hold='payment').values_list('pk', flat=True):
        release(pk)


def after_paid(order_id):
    """
    Payment confirmed. Release the accepted deliveries, and if she paid more
    than the order now costs (a farm became pick up after she sent her
    payment), the difference goes back to her.
    """
    from escrow.models import OrderEscrow
    from escrow.services import refund_from_order
    from orders.models import Order

    release_paid(order_id)
    with transaction.atomic():
        order = Order.objects.select_for_update().get(pk=order_id)
        escrow = OrderEscrow.objects.filter(order=order).first()
        if escrow is None or not is_confirm_first_order(order):
            return
        extra = (escrow.amount_paid - order.total_amount).quantize(Decimal('0.01'))
        if extra > 0:
            refund_from_order(order, extra, 'Delivery fee back: a farm became pick up.', key=f'cf-extra:{order.pk}')
            log(order, 'delivery_fee_refunded', f'Paid {_peso(extra)} more than the order now costs: sent back.')


def sweep(now=None):
    """
    Every few minutes (cron release-holds). A lost webhook never leaves an
    order stuck:
    - a job still waiting past its deadline, or accepted and paid but not yet
      released: ask Delivery and apply what it says / release again;
    - an order still not decided a day after it was placed: undecided farms
      become pick up (the buyer is told).
    """
    from orders.models import Order

    now = now or timezone.now()
    n = 0
    late = DeliveryBooking.objects.filter(confirm_first=True, hold='coordinator',
                                          confirm_by__lt=now - timezone.timedelta(minutes=10))
    for b in late[:200]:
        try:
            data = client.get(b.delivery_id)
        except Exception:  # noqa: BLE001
            continue
        if data.get('status') in DeliveryBooking.FINAL:
            on_ended(b.pk, data['status'], data.get('unavailable_reason') or data.get('cancellation_reason')
                     or 'The coordinator did not answer in time.')
            n += 1
        elif data.get('hold') == 'payment':
            on_confirmed(b.pk, data)
            n += 1
    for b in DeliveryBooking.objects.filter(confirm_first=True, hold='payment').exclude(
            order__status__in=[Order.Status.TO_PAY, Order.Status.CANCELLED])[:200]:
        # Paid (or cash at the door) but the release did not get through.
        n += 1 if release(b.pk) else 0
    stale = Order.objects.filter(awaiting_delivery=True, created_at__lt=now - timezone.timedelta(hours=24))
    for order in stale[:200]:
        for c in list(order.delivery_choices or []):
            if c.get('state') in UNDECIDED:
                farm_to_pickup(order.pk, c['seller_id'], 'The delivery was not confirmed in time.')
                n += 1
    return n


def by_words(by, label=''):
    if getattr(by, 'is_authenticated', False):
        if by.is_superuser:
            return 'Super admin'
        return ''
    return label or 'System'
