"""
Staff side of confirm-first delivery (owner 2026-12-10).

- History: staff and SmartPath support open any order and read every step
  (order, payment, each Delivery status and hold change, who and when).
- Stuck: orders whose step has not moved for MarketSettings.stuck_minutes,
  with Call / Text links (tel:/sms: from the staff member's own phone; no
  paid SMS) for the buyer, the farmer and the rider.
- Override: a super admin can do every delivery and payment step of any
  order. A reason is required and goes in the history with who did it.
  SmartPath support (and other staff) can look and contact, never override.
"""
from datetime import timedelta
from decimal import Decimal
from urllib.parse import quote

from django.db import transaction
from django.utils import timezone
from django.utils.dateparse import parse_datetime

from . import flow
from .models import DeliveryBooking


class OverrideError(Exception):
    def __init__(self, message, status=400):
        super().__init__(message)
        self.message = message
        self.status = status


# ---------------------------------------------------------------------------
# History
# ---------------------------------------------------------------------------

def history(order):
    from escrow.models import Payment

    events = [{'at': e.at, 'kind': e.kind, 'text': e.text, 'reason': e.reason, 'who': e.who,
               'seller_id': e.seller_id, 'delivery_id': e.delivery_id} for e in order.events.select_related('by_user')]
    for p in Payment.objects.filter(order=order).order_by('created_at'):
        events.append({'at': p.created_at, 'kind': 'payment_opened', 'text': f'Payment {p.reference} opened: '
                       f'P{p.amount:,.2f}', 'reason': '', 'who': 'System', 'seller_id': None, 'delivery_id': None})
        if p.proof_submitted_at:
            events.append({'at': p.proof_submitted_at, 'kind': 'proof_sent',
                           'text': f'Buyer sent payment reference {p.proof_reference}.', 'reason': '',
                           'who': 'Buyer', 'seller_id': None, 'delivery_id': None})
        if p.paid_at:
            events.append({'at': p.paid_at, 'kind': 'payment_paid', 'text': f'Payment {p.reference} confirmed.',
                           'reason': '', 'who': 'Staff' if p.manual_reference else 'System', 'seller_id': None,
                           'delivery_id': None})
    events.sort(key=lambda e: e['at'])
    bookings = [{'id': b.pk, 'seller_id': b.seller_id, 'shop_name': b.seller.shop_name, 'delivery_id': b.delivery_id,
                 'status': b.status, 'hold': b.hold, 'confirm_by': b.confirm_by, 'window_from': b.window_from,
                 'window_to': b.window_to, 'released_at': b.released_at, 'rider': b.rider,
                 'quoted_fare': b.quoted_fare, 'failure_reason': b.failure_reason, 'tracking_url': b.tracking_url}
                for b in DeliveryBooking.objects.filter(order=order).select_related('seller')]
    return {'order_id': order.pk, 'order_number': order.order_number, 'status': order.status,
            'awaiting_delivery': order.awaiting_delivery, 'total_amount': order.total_amount,
            'delivery_choices': order.delivery_choices, 'bookings': bookings, 'events': events}


# ---------------------------------------------------------------------------
# Stuck
# ---------------------------------------------------------------------------

STEPS = {
    'waiting_accept': 'Waiting for the delivery to be accepted',
    'waiting_payment': 'Accepted, waiting for the buyer to pay',
    'proof_not_confirmed': 'Payment reference sent, not confirmed',
    'released_no_rider': 'Sent to the rider, no rider took it',
    'rider_late': 'Rider late',
}


def _phone_links(phone, text):
    phone = ''.join(ch for ch in (phone or '') if ch.isdigit() or ch == '+')
    if not phone:
        return {'phone': '', 'call': '', 'text': ''}
    return {'phone': phone, 'call': f'tel:{phone}', 'text': f'sms:{phone}?body={quote(text)}'}


def _contacts(order, booking=None, seller=None):
    seller = seller or (booking.seller if booking is not None else None)
    no = order.order_number
    rider = (booking.rider or {}) if booking is not None else {}
    return {
        'buyer': dict(_phone_links(order.recipient_phone or getattr(order.user, 'phone', ''),
                                   f'BagsakAni: about your order {no}.'), name=order.recipient_name or order.user.name),
        'farmer': dict(_phone_links(getattr(seller, 'phone', '') if seller else '', f'BagsakAni: about order {no}.'),
                       name=getattr(seller, 'shop_name', '') if seller else ''),
        'rider': dict(_phone_links(rider.get('phone') or '', f'BagsakAni Delivery: about order {no}.'),
                      name=rider.get('name') or ''),
    }


def stuck_minutes():
    from market.models import MarketSettings

    return int(getattr(MarketSettings.get(), 'stuck_minutes', 10) or 10)


def stuck(now=None, minutes=None, limit=300):
    """Rows {step, step_text, order_id, order_number, since, minutes, seller, contacts}, longest first."""
    from escrow.models import Payment
    from orders.models import Order

    now = now or timezone.now()
    minutes = minutes or stuck_minutes()
    edge = now - timedelta(minutes=minutes)
    rows = []

    def add(step, order, since, booking=None, seller=None):
        rows.append({'step': step, 'step_text': STEPS[step], 'order_id': order.pk, 'order_number': order.order_number,
                     'since': since, 'minutes': int((now - since).total_seconds() // 60),
                     'seller_id': (booking.seller_id if booking else getattr(seller, 'pk', None)),
                     'shop_name': (booking.seller.shop_name if booking else getattr(seller, 'shop_name', '')),
                     'delivery_id': booking.delivery_id if booking else None,
                     'contacts': _contacts(order, booking, seller)})

    base = DeliveryBooking.objects.filter(confirm_first=True).select_related('order__user', 'seller')
    for b in base.filter(hold='coordinator', created_at__lte=edge).exclude(order__status=Order.Status.CANCELLED)[:limit]:
        add('waiting_accept', b.order, b.created_at, b)
    proof_orders = set(Payment.objects.filter(status=Payment.Status.PENDING, proof_submitted_at__isnull=False)
                       .values_list('order_id', flat=True))
    waiting_pay = (Order.objects.filter(status=Order.Status.TO_PAY, payment_method=Order.PaymentMethod.ONLINE,
                                        awaiting_delivery=False, payable_since__lte=edge,
                                        delivery_bookings__hold='payment')
                   .exclude(pk__in=proof_orders).select_related('user').distinct())
    for o in waiting_pay[:limit]:
        add('waiting_payment', o, o.payable_since)
    for p in (Payment.objects.filter(status=Payment.Status.PENDING, proof_submitted_at__lte=edge,
                                     order__isnull=False).select_related('order__user')[:limit]):
        add('proof_not_confirmed', p.order, p.proof_submitted_at)
    for b in base.filter(hold='', released_at__lte=edge, status='requested')[:limit]:
        add('released_no_rider', b.order, b.released_at, b)
    for b in (base.filter(window_to__lte=edge, released_at__isnull=False)
              .exclude(status__in=DeliveryBooking.FINAL)[:limit]):
        add('rider_late', b.order, b.window_to, b)
    rows.sort(key=lambda r: r['since'])
    return rows


# ---------------------------------------------------------------------------
# Super admin overrides
# ---------------------------------------------------------------------------

ACTIONS = {
    'accept': 'Accept the delivery (time window and rider)',
    'not_available': 'Delivery not available (the farm becomes pick up)',
    'confirm_payment': 'Confirm the payment (the deliveries are sent to the riders)',
    'release': 'Send to the rider again',
    'to_pickup': 'Switch the farm to pick up',
    'cancel': 'Cancel the order (everything paid goes back)',
    'refund_delivery_fee': "Refund the farm's delivery fee",
}


def _aware(value):
    dt = value if hasattr(value, 'tzinfo') else parse_datetime(str(value or ''))
    if dt is not None and timezone.is_naive(dt):
        dt = timezone.make_aware(dt)
    return dt


def _booking(order, seller_id, holds=None):
    qs = DeliveryBooking.objects.filter(order=order, seller_id=seller_id).exclude(status__in=DeliveryBooking.FINAL)
    if holds is not None:
        qs = qs.filter(hold__in=holds)
    b = qs.first()
    if b is None:
        raise OverrideError('This farm has no delivery at that step.', status=409)
    return b


def override(user, order, action, reason, seller_id=None, window_from=None, window_to=None, rider_id=None,
             reference=''):
    """Super admin only. Every step is logged with the reason and who did it."""
    from escrow import services as escrow
    from escrow.models import Payment
    from orders.models import Order
    from orders.stock import cancel

    from . import services

    if not getattr(user, 'is_superuser', False):
        raise OverrideError('Only a super admin can do this.', status=403)
    reason = (reason or '').strip()
    if len(reason) < 5:
        raise OverrideError('Write the reason (at least a few words).')
    if action not in ACTIONS:
        raise OverrideError('Unknown step.')
    seller_id = int(seller_id) if seller_id not in (None, '') else None
    if action in ('accept', 'not_available', 'release', 'to_pickup', 'refund_delivery_fee') and seller_id is None:
        raise OverrideError('Choose the farm.')
    flow.log(order, 'override', f'Super admin: {ACTIONS[action]}.', by=user, label='Super admin', reason=reason,
             seller=seller_id)
    try:
        if action == 'accept':
            wf, wt = _aware(window_from), _aware(window_to)
            flow.accept(_booking(order, seller_id, ['coordinator']), wf, wt, rider_id=rider_id, by=user,
                        label='Super admin', reason=reason)
        elif action == 'not_available':
            flow.not_available(_booking(order, seller_id, ['coordinator']), reason, by=user, label='Super admin')
        elif action == 'release':
            b = _booking(order, seller_id, ['payment'])
            if order.status == Order.Status.TO_PAY:
                raise OverrideError('The buyer has not paid yet. Confirm the payment first.', status=409)
            if not flow.release(b.pk):
                raise OverrideError('BagsakAni Delivery did not take it. Try again in a minute.', status=502)
        elif action == 'to_pickup':
            flow.farm_to_pickup(order.pk, seller_id, reason, by=user, label='Super admin')
        elif action == 'confirm_payment':
            if order.awaiting_delivery:
                raise OverrideError('A delivery is still waiting to be accepted. Accept it or mark it not '
                                    'available first.', status=409)
            p = Payment.objects.filter(order=order, status=Payment.Status.PENDING).order_by('-created_at').first()
            if p is None:
                p = escrow.ensure_order_checkout(order)
            if p is None:
                return
            escrow.confirm_manually(p, user, reference)
        elif action == 'cancel':
            with transaction.atomic():
                locked = Order.objects.select_for_update().get(pk=order.pk)
                if locked.status in (Order.Status.CANCELLED, Order.Status.COMPLETED):
                    raise OverrideError('This order is already finished.', status=409)
                cancel(locked, Order.CancelledBy.STAFF)
                Payment.objects.filter(order=locked, status=Payment.Status.PENDING).update(
                    status=Payment.Status.CANCELLED)
                escrow.refund_cancelled_order(locked, f'Cancelled by BagsakAni: {reason}'[:255])
        elif action == 'refund_delivery_fee':
            c = flow.entry(order, seller_id) or {}
            fee = Decimal(str(c.get('fee') or c.get('was_fee') or '0'))
            if fee <= 0:
                raise OverrideError('This farm has no delivery fee to refund.', status=409)
            refunds = escrow.refund_from_order(order, fee, f'Delivery fee back: {reason}'[:255],
                                               key=f'cf-fee:{order.pk}:{seller_id}')
            if not refunds:
                raise OverrideError('Nothing was paid for this delivery yet (or it was already refunded).',
                                    status=409)
            flow.log(order, 'delivery_fee_refunded', f'Delivery fee P{fee:,.2f} refunded.', by=user,
                     label='Super admin', reason=reason, seller=seller_id)
    except services.BookingError as exc:
        raise OverrideError(exc.message, status=exc.status)
    except escrow.EscrowError as exc:
        raise OverrideError(str(exc), status=409)
