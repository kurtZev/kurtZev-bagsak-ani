"""
Held money: online checkout, confirmation, release to the farmer, refunds,
no-show fees and disputes. See models.py for the states.

Who confirms a payment:
    PayMongo's signed webhook                         mark_paid()
    the server asking PayMongo (buyer back from pay)  refresh_from_provider()
    staff who checked a GCash receipt by hand         confirm_manually()
Nothing the phone sends can confirm a payment.

Without PayMongo (owner 2026-12-09) a payment is opened as pay-to-account
(provider MANUAL, see transfer.py): the payer sends money to the account
staff manage and sends the reference + receipt; staff confirm.
"""
import logging
import secrets
from datetime import timedelta
from decimal import ROUND_HALF_UP, Decimal

from django.conf import settings
from django.db import IntegrityError, transaction
from django.utils import timezone

from market.models import MarketSettings, SellerBalanceEntry

from . import client
from .models import Dispute, OrderEscrow, Payment, Refund

logger = logging.getLogger(__name__)
CENT = Decimal('0.01')
ZERO = Decimal('0.00')


class EscrowError(Exception):
    def __init__(self, message, status=409, code='invalid'):
        super().__init__(message)
        self.message = message
        self.status = status
        self.code = code


def _q(value):
    return Decimal(value).quantize(CENT, rounding=ROUND_HALF_UP)


def online_available():
    """Paying in the app is possible: PayMongo, or pay-to-account when PayMongo is off."""
    from . import transfer

    return client.is_configured() or transfer.available()


def _provider():
    """How a new payment is taken. Raises PaymentUnavailable when neither way is on."""
    from . import transfer

    if client.is_configured():
        return Payment.Provider.PAYMONGO
    if transfer.available():
        return Payment.Provider.MANUAL
    raise client.PaymentUnavailable()


# ---------------------------------------------------------------------------
# Starting a payment
# ---------------------------------------------------------------------------

def _urls(kind, obj_id, reference):
    base = (getattr(settings, 'PAYMONGO_RETURN_URL', '') or '').rstrip('/')
    if not base:
        return {}
    sep = '&' if '?' in base else '?'
    return {
        'success_url': f'{base}{sep}kind={kind}&id={obj_id}&ref={reference}&result=paid',
        'cancel_url': f'{base}{sep}kind={kind}&id={obj_id}&ref={reference}&result=cancelled',
    }


def _start(payment, name, description, kind, obj_id):
    """Opens the PayMongo checkout page for a PENDING payment. Fills checkout_url.
    A pay-to-account payment has no page: the app shows the account (payment_json)."""
    if payment.provider == Payment.Provider.MANUAL:
        return payment
    urls = _urls(kind, obj_id, payment.reference)
    session = client.create_checkout(
        amount=payment.amount, name=name, description=description, reference=payment.reference,
        success_url=urls.get('success_url'), cancel_url=urls.get('cancel_url'),
        metadata={'payment_ref': payment.reference, 'purpose': payment.purpose, kind: obj_id},
    )
    payment.checkout_id = session['id']
    payment.checkout_url = session['checkout_url']
    payment.save(update_fields=['checkout_id', 'checkout_url', 'updated_at'])
    return payment


def _pending_payment(**filters):
    from django.db.models import Q

    return (Payment.objects.filter(status=Payment.Status.PENDING, **filters)
            .filter(Q(provider=Payment.Provider.MANUAL)
                    | (Q(provider=Payment.Provider.PAYMONGO) & ~Q(checkout_url='')))
            .first())


def _new_payment(**fields):
    fields.setdefault('provider', _provider())
    return Payment.objects.create(reference=f'BA-{secrets.token_hex(8).upper()}', **fields)


def ensure_order_escrow(order):
    escrow, _ = OrderEscrow.objects.get_or_create(order=order)
    return escrow


def amount_due(order):
    escrow = getattr(order, 'escrow', None)
    paid = escrow.pool if escrow else ZERO
    return max(ZERO, order.total_amount - paid)


def ensure_order_checkout(order, now=None):
    """
    The checkout page for an ONLINE order waiting to be paid (TO_PAY). Reuses
    the open one. Raises PaymentUnavailable / PaymentError / EscrowError.
    """
    from orders.models import Order

    now = now or timezone.now()
    if order.payment_method != Order.PaymentMethod.ONLINE:
        raise EscrowError('This order is paid in cash.')
    if order.status != Order.Status.TO_PAY:
        raise EscrowError('This order is not waiting for payment.')
    if order.awaiting_delivery:
        # Confirm first (owner 2026-12-10): she pays once she sees the
        # delivery time and price; nothing to refund if it is not available.
        raise EscrowError('Waiting for the delivery to be confirmed. You can pay once it is accepted.')
    due = amount_due(order)
    existing = _pending_payment(order=order, purpose=Payment.Purpose.ORDER)
    if existing is not None:
        if existing.amount == due or existing.proof_submitted_at or existing.proof_reference:
            return existing
        # The total changed (a farm became pick up): open a new one for the right amount.
        existing.status = Payment.Status.CANCELLED
        existing.note = 'The total changed; a new payment was opened.'
        existing.save(update_fields=['status', 'note', 'updated_at'])
    if not online_available():
        raise client.PaymentUnavailable()
    ensure_order_escrow(order)
    if due <= 0:
        mark_order_paid_from_deposits(order)
        return None
    cfg = MarketSettings.get()
    provider = _provider()
    minutes = cfg.online_payment_minutes if provider == Payment.Provider.PAYMONGO else cfg.transfer_payment_minutes
    payment = _new_payment(purpose=Payment.Purpose.ORDER, buyer=order.user, order=order, amount=due,
                           provider=provider, expires_at=order.pay_clock_start + timedelta(minutes=minutes))
    try:
        return _start(payment, f'BagsakAni order {order.order_number}',
                      f'Order {order.order_number}. BagsakAni keeps the money until you receive it.',
                      'order', order.pk)
    except Exception:
        payment.status = Payment.Status.CANCELLED
        payment.note = 'Could not open the payment page.'
        payment.save(update_fields=['status', 'note', 'updated_at'])
        raise


def hold_deposit_amount(product, quantity, cfg=None):
    cfg = cfg or MarketSettings.get()
    value = (product.price or ZERO) * Decimal(str(quantity))
    return _q(max(cfg.hold_deposit_min, value * cfg.hold_deposit_percent / Decimal('100')))


def ensure_hold_checkout(hold):
    from reservations.models import Hold

    if hold.status != Hold.Status.AWAITING_DEPOSIT:
        raise EscrowError('This reservation is not waiting for a deposit.')
    existing = _pending_payment(hold=hold, purpose=Payment.Purpose.HOLD_DEPOSIT)
    if existing is not None:
        return existing
    if not online_available():
        raise client.PaymentUnavailable()
    payment = _new_payment(purpose=Payment.Purpose.HOLD_DEPOSIT, buyer=hold.buyer, hold=hold,
                           amount=hold.deposit_amount, expires_at=hold.hold_until)
    return _start(payment, f'Reservation deposit: {hold.product.name}',
                  'Deposit to reserve. It counts toward your order; it is returned if the farmer cannot sell.',
                  'hold', hold.pk)


def ensure_preorder_checkout(preorder):
    from reservations.models import PreOrder

    if preorder.status != PreOrder.Status.DEPOSIT_PENDING:
        raise EscrowError('This pre-order is not waiting for a deposit.')
    existing = _pending_payment(preorder=preorder, purpose=Payment.Purpose.PREORDER_DEPOSIT)
    if existing is not None:
        return existing
    if not online_available():
        raise client.PaymentUnavailable()
    payment = _new_payment(purpose=Payment.Purpose.PREORDER_DEPOSIT, buyer=preorder.buyer, preorder=preorder,
                           amount=preorder.deposit_amount)
    return _start(payment, f'Pre-order deposit: {preorder.product.name}',
                  'BagsakAni holds this deposit until the harvest. Not filled = money back.',
                  'preorder', preorder.pk)


# ---------------------------------------------------------------------------
# Confirming a payment
# ---------------------------------------------------------------------------

def mark_paid(payment, provider_payment_id='', method='', amount_centavos=None, now=None,
              provider=Payment.Provider.PAYMONGO, staff=None, manual_reference=''):
    """
    The money arrived (once; repeated calls do nothing). Moves what was paid
    for forward, or refunds when it was already cancelled / expired.
    Returns 'paid', 'already' or 'amount_mismatch'.
    """
    now = now or timezone.now()
    with transaction.atomic():
        p = Payment.objects.select_for_update().get(pk=payment.pk)
        if p.status == Payment.Status.PAID:
            return 'already'
        if amount_centavos is not None and int(amount_centavos) != client.centavos(p.amount):
            p.note = f'PayMongo amount {amount_centavos} != expected; staff to check.'[:255]
            p.save(update_fields=['note', 'updated_at'])
            logger.error('payment %s amount mismatch: %s', p.reference, amount_centavos)
            return 'amount_mismatch'
        p.status = Payment.Status.PAID
        p.provider = provider
        p.provider_payment_id = (provider_payment_id or p.provider_payment_id)[:80]
        p.method_used = (method or p.method_used)[:20]
        p.paid_at = now
        p.confirmed_by = staff
        p.manual_reference = (manual_reference or p.manual_reference)[:64]
        p.save()
        if p.purpose == Payment.Purpose.ORDER:
            _order_paid(p, now)
        elif p.purpose == Payment.Purpose.HOLD_DEPOSIT:
            _hold_paid(p, now)
        elif p.purpose == Payment.Purpose.PREORDER_DEPOSIT:
            _preorder_paid(p, now)
        elif p.purpose == Payment.Purpose.SEAT:
            _seat_paid(p, now)
        elif p.purpose == Payment.Purpose.REMIT:
            _remit_paid(p, now)
        elif p.purpose == Payment.Purpose.MANAGED:
            _managed_paid(p, now)
        else:  # pragma: no cover - a new purpose must get its own branch
            raise EscrowError(f'Unknown payment purpose {p.purpose}.')
    return 'paid'


def _order_paid(p, now):
    from orders.models import Order

    order = Order.objects.select_for_update().get(pk=p.order_id)
    escrow = OrderEscrow.objects.select_for_update().get_or_create(order=order)[0]
    escrow.amount_paid = escrow.amount_paid + p.amount
    if order.status != Order.Status.TO_PAY:
        # Paid after it was cancelled (not paid in time): give it all back.
        escrow.save(update_fields=['amount_paid', 'updated_at'])
        refund_payment(p, p.amount, 'Paid after the order was cancelled.', key=f'late:{p.pk}')
        return
    escrow.state = OrderEscrow.State.PAID_HELD
    escrow.save(update_fields=['amount_paid', 'state', 'updated_at'])
    _order_now_paid(order)


def _order_now_paid(order):
    from market.commission import announce_order
    from orders.models import Order

    order.status = Order.Status.PREORDER if order.is_preorder else Order.Status.TO_SHIP
    order.save(update_fields=['status', 'updated_at'])
    transaction.on_commit(lambda: announce_order(order))
    # Confirm first: the accepted deliveries go to their riders now.
    from delivery_link import flow

    flow.log(order, 'paid', f'Payment confirmed: P{order.total_amount:,.2f}.')
    order_pk = order.pk
    transaction.on_commit(lambda: flow.after_paid(order_pk))


def mark_order_paid_from_deposits(order):
    """A deposit already covers the whole order."""
    from orders.models import Order

    with transaction.atomic():
        order = Order.objects.select_for_update().get(pk=order.pk)
        if order.status != Order.Status.TO_PAY:
            return
        escrow = OrderEscrow.objects.select_for_update().get_or_create(order=order)[0]
        escrow.state = OrderEscrow.State.PAID_HELD
        escrow.save(update_fields=['state', 'updated_at'])
        _order_now_paid(order)


def _hold_paid(p, now):
    from reservations.models import Hold

    hold = Hold.objects.select_for_update().get(pk=p.hold_id)
    if hold.status != Hold.Status.AWAITING_DEPOSIT:
        refund_payment(p, p.amount, 'Paid after the reservation ended.', key=f'late:{p.pk}')
        return
    cfg = MarketSettings.get()
    hold.status = Hold.Status.ACTIVE
    hold.payment_verified = True
    hold.payment_reference = (p.provider_payment_id or p.manual_reference or p.reference)[:64]
    latest = now + timedelta(hours=cfg.hold_max_hours)
    hold.hold_until = min(hold.pickup_at or now + timedelta(minutes=cfg.hold_default_minutes), latest)
    hold.save(update_fields=['status', 'payment_verified', 'payment_reference', 'hold_until'])


def _preorder_paid(p, now):
    from reservations.models import PreOrder

    pre = PreOrder.objects.select_for_update().get(pk=p.preorder_id)
    if pre.status != PreOrder.Status.DEPOSIT_PENDING:
        refund_payment(p, p.amount, 'Paid after the pre-order ended.', key=f'late:{p.pk}')
        return
    pre.status = PreOrder.Status.HELD
    pre.payment_reference = (p.provider_payment_id or p.manual_reference or p.reference)[:64]
    pre.paid_at = now
    pre.deposit_verified_at = now
    pre.deposit_verified_by = p.confirmed_by
    pre.save(update_fields=['status', 'payment_reference', 'paid_at', 'deposit_verified_at',
                            'deposit_verified_by', 'updated_at'])


# ---------------------------------------------------------------------------
# Farmer payments: the delivery seat and what he owes on cash sales
# ---------------------------------------------------------------------------

class SeatPaymentUnavailable(client.PaymentUnavailable):
    message = 'Paying the SmartPath Delivery subscription in the app is not available yet.'


def start_seat_payment(seller, vehicle):
    """
    One month of the SmartPath Delivery subscription for one vehicle. Paid to
    SmartPath's own account (owner 2026-12-10), never to BagsakAni's or
    through BagsakAni's PayMongo; SmartPath support confirms it. Reuses the
    open payment.
    """
    from market.models import DeliverySeatSubscription

    from . import transfer

    if vehicle not in DeliverySeatSubscription.Vehicle.values:
        raise EscrowError('Choose motorcycle, tricycle, multicab or truck.', status=400)
    existing = _pending_payment(seller=seller, purpose=Payment.Purpose.SEAT)
    if existing is not None:
        if existing.proof_submitted_at is None and existing.details.get('vehicle') != vehicle:
            existing.details = {**existing.details, 'vehicle': vehicle}
            existing.save(update_fields=['details', 'updated_at'])
        return existing
    acct = transfer.smartpath_account()
    if acct is None:
        raise SeatPaymentUnavailable()
    cfg = MarketSettings.get()
    # The payment keeps its own copy of the account it was sent to.
    return _new_payment(purpose=Payment.Purpose.SEAT, buyer=seller.user, seller=seller,
                        provider=Payment.Provider.MANUAL, amount=_q(cfg.delivery_seat_monthly_fee),
                        details={'vehicle': vehicle, 'paid_to': 'smartpath',
                                 'pay_to_account': {'provider': acct.provider, 'account_name': acct.account_name,
                                                    'account_number': acct.account_number}})


def _seat_paid(p, now):
    """A paid month starts when the current one ends (never loses days)."""
    from market.models import DeliverySeatSubscription
    from sellers.models import SellerProfile

    seller = SellerProfile.objects.select_for_update().get(pk=p.seller_id)
    vehicle = p.details.get('vehicle') or DeliverySeatSubscription.Vehicle.MOTORCYCLE
    last = (DeliverySeatSubscription.objects
            .filter(seller=seller, kind=DeliverySeatSubscription.SeatKind.FARMER_OWN_VEHICLE,
                    is_active=True, vehicle=vehicle, ends_at__gte=now)
            .order_by('-ends_at').first())
    start = max(now, last.ends_at) if last else now
    seat = DeliverySeatSubscription.objects.create(
        kind=DeliverySeatSubscription.SeatKind.FARMER_OWN_VEHICLE, seller=seller, vehicle=vehicle,
        is_trial=False, monthly_fee=p.amount, starts_at=start, ends_at=start + timedelta(days=30),
        payment_reference=(p.manual_reference or p.provider_payment_id or p.reference)[:120],
        # Paid before 2026-12-10 = to BagsakAni's account; since then to SmartPath's.
        paid_to=(DeliverySeatSubscription.PaidTo.SMARTPATH if (p.details or {}).get('paid_to') == 'smartpath'
                 else DeliverySeatSubscription.PaidTo.BAGSAKANI),
        municipality=getattr(seller, 'municipality', '') or '')
    p.seat = seat
    p.save(update_fields=['seat', 'updated_at'])
    if not seller.delivery_enabled:
        seller.delivery_enabled = True
        seller.save(update_fields=['delivery_enabled'])
    from delivery_link.services import sync_seat

    seller_pk = seller.pk
    transaction.on_commit(lambda: sync_seat(seller_pk))


def start_remit_payment(seller):
    """The farmer pays what he owes from cash sales. The amount is the server's, never the phone's."""
    from market.farmer_cod import owed

    if not online_available():
        raise client.PaymentUnavailable()
    amount = owed(seller)
    existing = _pending_payment(seller=seller, purpose=Payment.Purpose.REMIT)
    if existing is not None:
        if existing.proof_submitted_at is None and amount > 0 and existing.amount != amount:
            existing.amount = amount
            existing.save(update_fields=['amount', 'updated_at'])
        return existing
    if amount <= 0:
        raise EscrowError('You owe BagsakAni nothing right now.')
    payment = _new_payment(purpose=Payment.Purpose.REMIT, buyer=seller.user, seller=seller, amount=amount)
    return _start(payment, 'BagsakAni fees from cash sales', 'What you owe BagsakAni from cash sales.',
                  'remit', seller.pk)


def _remit_paid(p, now):
    SellerBalanceEntry.objects.get_or_create(
        idempotency_key=f'remit:{p.pk}',
        defaults={'seller_id': p.seller_id, 'kind': SellerBalanceEntry.Kind.SETTLEMENT, 'amount': p.amount,
                  'created_by': p.confirmed_by,
                  'note': f'Paid to BagsakAni, ref {p.manual_reference or p.provider_payment_id or p.reference}'[:255]})


def start_managed_payment(seller):
    """Managed by SmartPath: pays this month's fee (the amount is the server's charge row)."""
    from managed.models import ManagedStoreCharge
    from managed.services import current_charge

    if not online_available():
        raise client.PaymentUnavailable()
    charge = current_charge(seller)
    if charge is None or charge.status != ManagedStoreCharge.Status.OWED:
        raise EscrowError('Nothing to pay for Managed by SmartPath this month.')
    existing = _pending_payment(seller=seller, purpose=Payment.Purpose.MANAGED)
    if existing is not None:
        if existing.details.get('charge_id') == charge.pk:
            return existing
        if existing.proof_submitted_at is None:
            existing.status = Payment.Status.CANCELLED
            existing.save(update_fields=['status', 'updated_at'])
    payment = _new_payment(purpose=Payment.Purpose.MANAGED, buyer=seller.user, seller=seller,
                           amount=_q(charge.amount), details={'charge_id': charge.pk, 'month': str(charge.month)})
    return _start(payment, 'Managed by SmartPath - 1 month',
                  f'{charge.get_plan_display()} for {charge.month:%B %Y}.', 'managed', seller.pk)


def _managed_paid(p, now):
    """The month's charge is paid: SmartPath staff may work on the store."""
    from managed.models import ManagedStoreCharge

    charge = ManagedStoreCharge.objects.select_for_update().filter(pk=p.details.get('charge_id')).first()
    if charge is None or charge.status == ManagedStoreCharge.Status.PAID:
        return
    charge.status = ManagedStoreCharge.Status.PAID
    charge.paid_at = now
    charge.payment = p
    charge.save(update_fields=['status', 'paid_at', 'payment'])


def refresh_from_provider(payment):
    """Asks PayMongo whether a PENDING checkout was paid (the buyer came back from the page)."""
    if payment.status != Payment.Status.PENDING or not payment.checkout_id or not client.is_configured():
        return payment
    try:
        session = client.get_checkout(payment.checkout_id)
    except (client.PaymentError, client.PaymentUnavailable):
        return payment
    paid = client.paid_payment(session)
    if paid is not None:
        attrs = paid.get('attributes') or {}
        mark_paid(payment, paid.get('id', ''), (attrs.get('source') or {}).get('type', '')
                  or session.get('attributes', {}).get('payment_method_used', ''), attrs.get('amount'))
    payment.refresh_from_db()
    return payment


def confirm_manually(payment, staff_user, manual_reference=''):
    """Staff checked the GCash / bank history themselves. Defaults to the reference the payer sent."""
    from accounts.roles import can_confirm_payment

    if staff_user is not None and not can_confirm_payment(staff_user, payment):
        from . import transfer

        raise EscrowError(transfer._not_yours(payment), status=403)
    manual_reference = (manual_reference or '').strip() or (
        Payment.objects.filter(pk=payment.pk).values_list('proof_reference', flat=True).first() or '')
    if not (manual_reference or '').strip():
        raise EscrowError('Enter the GCash reference you checked.')
    return mark_paid(payment, provider=Payment.Provider.MANUAL, staff=staff_user,
                     manual_reference=manual_reference.strip())


# ---------------------------------------------------------------------------
# Refunds
# ---------------------------------------------------------------------------

def refund_payment(payment, amount, reason, key, buyer=None, order=None):
    """
    Gives ``amount`` of one payment back: through PayMongo when it was paid
    there, otherwise staff send it by hand. Once per key.
    """
    amount = _q(amount)
    if amount <= 0:
        return None
    buyer = buyer or (payment.buyer if payment else None)
    try:
        with transaction.atomic():
            r = Refund.objects.create(buyer=buyer, payment=payment, order=order or (payment.order if payment else None),
                                      amount=amount, reason=reason[:255], key=key[:120],
                                      status=Refund.Status.PENDING_STAFF)
    except IntegrityError:
        return None
    if payment is not None:
        Payment.objects.filter(pk=payment.pk).update(refunded_amount=payment.refunded_amount + amount)
        payment.refunded_amount += amount
    if payment is not None and payment.provider == Payment.Provider.PAYMONGO and payment.provider_payment_id \
            and client.is_configured():
        refund_id = r.pk

        def send():
            row = Refund.objects.get(pk=refund_id)
            try:
                data = client.refund(payment_id=payment.provider_payment_id, amount=row.amount,
                                     notes=row.reason)
            except (client.PaymentError, client.PaymentUnavailable) as e:
                Refund.objects.filter(pk=refund_id).update(status=Refund.Status.FAILED)
                logger.warning('refund %s failed: %s', refund_id, getattr(e, 'message', e))
                return
            status = ((data.get('attributes') or {}).get('status') or '').lower()
            Refund.objects.filter(pk=refund_id).update(
                provider_refund_id=data.get('id', '')[:80],
                status=Refund.Status.SUCCEEDED if status == 'succeeded' else Refund.Status.REQUESTED,
                done_at=timezone.now() if status == 'succeeded' else None)

        transaction.on_commit(send)
    return r


def refund_from_order(order, amount, reason, key):
    """Refunds ``amount`` of what was paid toward an order, newest payment first."""
    left = _q(amount)
    refunds = []
    for p in Payment.objects.filter(order=order, status=Payment.Status.PAID).order_by('-paid_at', '-id'):
        if left <= 0:
            break
        part = min(left, p.refundable)
        if part <= 0:
            continue
        r = refund_payment(p, part, reason, key=f'{key}:p{p.pk}', order=order)
        if r is not None:
            refunds.append(r)
        left -= part
    if left > 0:
        # Deposits staff confirmed by hand without a payment row: sent by hand.
        r = refund_payment(None, left, reason, key=f'{key}:staff', buyer=order.user, order=order)
        if r is not None:
            refunds.append(r)
    return refunds


def staff_mark_refund_sent(refund, staff_user, reference):
    if refund.status == Refund.Status.SUCCEEDED:
        raise EscrowError('This refund is already done.')
    if not (reference or '').strip():
        raise EscrowError('Enter the GCash / bank reference of the refund you sent.')
    refund.status = Refund.Status.SUCCEEDED
    refund.staff_reference = reference.strip()[:64]
    refund.done_by = staff_user
    refund.done_at = timezone.now()
    refund.save(update_fields=['status', 'staff_reference', 'done_by', 'done_at'])
    return refund


def apply_refund_event(resource):
    """refund.updated / refund.succeeded / refund.failed from the webhook."""
    rid = resource.get('id', '')
    status = ((resource.get('attributes') or {}).get('status') or '').lower()
    r = Refund.objects.filter(provider_refund_id=rid).first()
    if r is None:
        return 'unknown refund'
    if status == 'succeeded':
        Refund.objects.filter(pk=r.pk).update(status=Refund.Status.SUCCEEDED, done_at=timezone.now())
    elif status == 'failed':
        Refund.objects.filter(pk=r.pk).update(status=Refund.Status.FAILED)
    return f'refund {status}'


# ---------------------------------------------------------------------------
# Deposits counted toward an order
# ---------------------------------------------------------------------------

def apply_deposit(order, amount, payment=None, now=None):
    """A reservation / pre-order deposit now counts toward ``order``."""
    amount = _q(amount)
    if amount <= 0:
        return None
    escrow = OrderEscrow.objects.select_for_update().get_or_create(order=order)[0]
    escrow.deposit_applied = escrow.deposit_applied + amount
    if escrow.state == OrderEscrow.State.PENDING and order.payment_method != 'ONLINE':
        escrow.state = OrderEscrow.State.PAID_HELD
    escrow.save(update_fields=['deposit_applied', 'state', 'updated_at'])
    if payment is not None and payment.order_id is None:
        Payment.objects.filter(pk=payment.pk).update(order=order)
    return escrow


# ---------------------------------------------------------------------------
# Release to the farmer
# ---------------------------------------------------------------------------

def has_open_dispute(order):
    return Dispute.objects.filter(order=order, status=Dispute.Status.OPEN).exists()


def _seller_lines(order):
    """{seller: (gross, commission, net)} for the order's items."""
    out = {}
    for item in order.items.select_related('seller'):
        if item.seller_id is None:
            continue
        gross = _q(item.price * item.quantity)
        commission = _q(item.commission_amount or ZERO)
        net = _q(item.seller_net if item.seller_net is not None else gross - commission)
        g, c, n = out.get(item.seller, (ZERO, ZERO, ZERO))
        out[item.seller] = (g + gross, c + commission, n + net)
    return out


def _credit(seller, kind, amount, order, key, note):
    if amount == 0:
        return None
    entry, _ = SellerBalanceEntry.objects.get_or_create(
        idempotency_key=key[:120],
        defaults={'seller': seller, 'kind': kind, 'amount': _q(amount), 'order': order, 'note': note[:255]})
    return entry


def release_order(order, now=None, reason='received'):
    """
    The buyer has the goods (or the complaint time passed, or staff decided):
    the farmer's share goes to their ledger. Online order: each farmer gets
    their lines after the fee stored on each line (5%, less for a suki); the
    delivery fee is the rider's. Cash order with a deposit: the deposit is the
    farmer's (the fee was already charged on the
    cash sale). Nothing happens while a complaint is open. Returns the escrow
    or None.
    """
    from orders.models import Order

    now = now or timezone.now()
    with transaction.atomic():
        escrow = OrderEscrow.objects.select_for_update().filter(order_id=order.pk).first()
        if escrow is None or escrow.state != OrderEscrow.State.PAID_HELD:
            return None
        if has_open_dispute(order):
            return None
        order = Order.objects.get(pk=order.pk)
        lines = _seller_lines(order)
        released = commission = ZERO
        if order.payment_method == Order.PaymentMethod.ONLINE:
            from market.commission import line_rate
            from market.suki import fmt_rate
            from market.withholding import apply_order_withholding

            for seller, (g, c, n) in lines.items():
                _credit(seller, SellerBalanceEntry.Kind.SALE_CREDIT, n, order,
                        f'escrow:{order.pk}:sale:{seller.pk}',
                        f'Online sale {order.order_number} (after {fmt_rate(line_rate(order, seller))}% fee)')
                apply_order_withholding(order, seller, g, now=now)
                released += n
                commission += c
            escrow.rider_amount = _q(order.shipping_fee or ZERO) if order.transaction_method == 'DELIVERY' else ZERO
        else:
            total_gross = sum((g for g, _c, _n in lines.values()), ZERO) or Decimal('1')
            for seller, (g, _c, _n) in lines.items():
                share = _q(escrow.deposit_applied * g / total_gross)
                _credit(seller, SellerBalanceEntry.Kind.DEPOSIT_CREDIT, share, order,
                        f'escrow:{order.pk}:deposit:{seller.pk}', f'Deposit for {order.order_number}')
                released += share
        escrow.state = OrderEscrow.State.RELEASED
        escrow.released_amount = released
        escrow.commission_amount = commission
        escrow.released_at = now
        escrow.note = reason[:255]
        escrow.save()
        return escrow


def goods_arrived(order, at=None):
    """Starts the complaint window (delivered / handed over)."""
    at = at or timezone.now()
    cfg = MarketSettings.get()
    OrderEscrow.objects.filter(order_id=order.pk, state=OrderEscrow.State.PAID_HELD).update(
        arrived_at=at, release_after=at + timedelta(hours=cfg.complaint_window_hours))


def release_due(now=None):
    """
    Complaint time passed with no complaint: the order completes by itself
    and the farmer is paid. Returns how many orders were released.
    """
    from orders.models import Order

    now = now or timezone.now()
    n = 0
    due = OrderEscrow.objects.filter(state=OrderEscrow.State.PAID_HELD, release_after__lte=now)
    for escrow in due.select_related('order'):
        order = escrow.order
        if has_open_dispute(order):
            continue
        with transaction.atomic():
            locked = Order.objects.select_for_update().get(pk=order.pk)
            if locked.status == Order.Status.TO_RECEIVE:
                locked.status = Order.Status.COMPLETED
                locked.completed_at = locked.completed_at or now
                locked.save(update_fields=['status', 'completed_at', 'updated_at'])  # signal releases
            elif locked.status == Order.Status.COMPLETED:
                release_order(locked, now, 'complaint time passed')
            else:
                continue
        escrow.refresh_from_db()
        if escrow.state == OrderEscrow.State.RELEASED:
            n += 1
    return n


# ---------------------------------------------------------------------------
# Cancelled before hand-over / not paid in time
# ---------------------------------------------------------------------------

def refund_cancelled_order(order, reason):
    """Everything paid toward an order that will not happen goes back."""
    with transaction.atomic():
        escrow = OrderEscrow.objects.select_for_update().filter(order_id=order.pk).first()
        if escrow is None or escrow.state in OrderEscrow.FINAL:
            return escrow
        pool = escrow.pool
        if pool <= 0:
            escrow.state = OrderEscrow.State.CANCELLED
        else:
            refund_from_order(order, pool, reason, key=f'cancel:{order.pk}')
            escrow.refunded_amount = pool
            escrow.state = OrderEscrow.State.REFUNDED
        escrow.note = reason[:255]
        escrow.save()
        return escrow


def expire_unpaid_orders(now=None):
    """
    ONLINE orders not paid within MarketSettings.online_payment_minutes are
    cancelled and the stock comes back. PayMongo is asked first, so a late
    webhook never cancels a paid order.
    """
    from orders.models import Order
    from orders.stock import cancel

    now = now or timezone.now()
    cfg = MarketSettings.get()
    shortest = min(cfg.online_payment_minutes, cfg.transfer_payment_minutes)
    cutoff = now - timedelta(minutes=shortest)
    n = 0
    from django.db.models import Q

    # The clock starts when she can pay (confirm first: when every delivery is
    # decided), not when the order was placed.
    for order in Order.objects.filter(
            Q(payable_since__lte=cutoff) | Q(payable_since__isnull=True, created_at__lte=cutoff),
            status=Order.Status.TO_PAY, payment_method=Order.PaymentMethod.ONLINE, awaiting_delivery=False):
        pending = list(Payment.objects.filter(order=order, status=Payment.Status.PENDING))
        if any(p.proof_submitted_at for p in pending):
            continue  # a receipt is with staff: they confirm or reject it, never the clock
        manual = any(p.provider == Payment.Provider.MANUAL for p in pending) or (
            not pending and not client.is_configured())
        limit = cfg.transfer_payment_minutes if manual else cfg.online_payment_minutes
        if order.pay_clock_start > now - timedelta(minutes=limit):
            continue
        for p in pending:
            refresh_from_provider(p)
        with transaction.atomic():
            locked = Order.objects.select_for_update().get(pk=order.pk)
            if locked.status != Order.Status.TO_PAY:
                continue
            cancel(locked, Order.CancelledBy.SYSTEM)
            Payment.objects.filter(order=locked, status=Payment.Status.PENDING).update(
                status=Payment.Status.EXPIRED)
            refund_cancelled_order(locked, 'Not paid in time.')
            n += 1
    return n


# ---------------------------------------------------------------------------
# No-shows
# ---------------------------------------------------------------------------

def settle_no_show(order, rider_trip=False):
    """
    The buyer was not there. From what they paid: the no-show fee to the
    farmer(s) for goods that came back, the delivery fee to the rider for a
    wasted trip; the rest goes back to the buyer.
    """
    cfg = MarketSettings.get()
    with transaction.atomic():
        escrow = OrderEscrow.objects.select_for_update().filter(order_id=order.pk).first()
        if escrow is None or escrow.state in OrderEscrow.FINAL:
            return escrow
        pool = escrow.pool
        if pool <= 0:
            escrow.state = OrderEscrow.State.CANCELLED
            escrow.save(update_fields=['state', 'updated_at'])
            return escrow
        farmer_fee = min(pool, _q(order.subtotal * cfg.no_show_fee_percent / Decimal('100')))
        rider_fee = min(pool - farmer_fee, _q(order.shipping_fee or ZERO)) if rider_trip else ZERO
        lines = _seller_lines(order)
        total_gross = sum((g for g, _c, _n in lines.values()), ZERO) or Decimal('1')
        for seller, (g, _c, _n) in lines.items():
            _credit(seller, SellerBalanceEntry.Kind.NO_SHOW_FEE, _q(farmer_fee * g / total_gross), order,
                    f'escrow:{order.pk}:noshow:{seller.pk}', f'No-show fee, order {order.order_number}')
        back = pool - farmer_fee - rider_fee
        if back > 0:
            refund_from_order(order, back, 'Order not received; no-show fee kept.', key=f'noshow:{order.pk}')
        escrow.farmer_fee_amount = farmer_fee
        escrow.rider_amount = rider_fee
        escrow.refunded_amount = back
        escrow.released_amount = farmer_fee
        escrow.released_at = timezone.now()
        escrow.state = OrderEscrow.State.PARTLY_REFUNDED if back > 0 else OrderEscrow.State.RELEASED
        escrow.note = 'Buyer no-show'
        escrow.save()
        return escrow


# ---------------------------------------------------------------------------
# Disputes
# ---------------------------------------------------------------------------

def open_dispute(order, buyer, reason, photo, details='', now=None):
    from orders.models import Order

    now = now or timezone.now()
    cfg = MarketSettings.get()
    if order.user_id != buyer.pk:
        raise EscrowError('Not found.', status=404)
    if order.status not in (Order.Status.TO_RECEIVE, Order.Status.COMPLETED):
        raise EscrowError('You can report a problem once the order has reached you.')
    escrow = getattr(order, 'escrow', None)
    if escrow is not None and escrow.state in OrderEscrow.FINAL:
        raise EscrowError('The farmer was already paid for this order. Contact BagsakAni for help.')
    arrived = (escrow.arrived_at if escrow else None) or order.completed_at or order.updated_at
    if arrived and now > arrived + timedelta(hours=cfg.complaint_window_hours):
        raise EscrowError(f'Problems can be reported within {cfg.complaint_window_hours} hours of receiving the order.')
    if not photo:
        raise EscrowError('Add a photo of the problem.', status=400)
    try:
        with transaction.atomic():
            return Dispute.objects.create(order=order, buyer=buyer, reason=reason, photo=photo,
                                          details=(details or '')[:500])
    except IntegrityError:
        raise EscrowError('You already reported a problem with this order. BagsakAni is checking it.')


def resolve_dispute(dispute, staff_user, upheld, refund_amount=None, note='', now=None):
    """
    Staff decide. Upheld: the refund (default: everything paid for the goods)
    goes back to the buyer, the rest is released, and the farmer's
    reliability drops. Not upheld: the farmer is paid.
    """
    from market.models import ReliabilityEvent
    from orders.models import Order

    now = now or timezone.now()
    with transaction.atomic():
        d = Dispute.objects.select_for_update().get(pk=dispute.pk)
        if d.status != Dispute.Status.OPEN:
            raise EscrowError('This report was already decided.')
        order = Order.objects.select_for_update().get(pk=d.order_id)
        escrow = OrderEscrow.objects.select_for_update().filter(order_id=order.pk).first()
        d.status = Dispute.Status.UPHELD if upheld else Dispute.Status.REJECTED
        d.resolved_by = staff_user
        d.resolved_at = now
        d.resolution_note = (note or '')[:255]
        refund = ZERO
        if upheld and escrow is not None and escrow.state == OrderEscrow.State.PAID_HELD:
            pool = escrow.pool
            goods = min(pool, order.subtotal)
            refund = min(pool, _q(refund_amount)) if refund_amount is not None else goods
            if refund > 0:
                refund_from_order(order, refund, f'Problem report upheld ({d.get_reason_display()}).',
                                  key=f'dispute:{d.pk}')
        d.refund_amount = refund
        d.save()
        if upheld:
            for seller in {i.seller for i in order.items.select_related('seller') if i.seller_id}:
                ReliabilityEvent.objects.create(seller=seller, kind=ReliabilityEvent.Kind.COMPLAINT_UPHELD,
                                                note=f'order {order.order_number}: {d.get_reason_display()}')
        if order.status == Order.Status.TO_RECEIVE:
            order.status = Order.Status.COMPLETED
            order.completed_at = order.completed_at or now
            order.save(update_fields=['status', 'completed_at', 'updated_at'])
        if escrow is not None and escrow.state == OrderEscrow.State.PAID_HELD:
            if refund >= escrow.pool:
                escrow.state = OrderEscrow.State.REFUNDED
                escrow.refunded_amount = refund
                escrow.note = 'Problem report upheld'
                escrow.save()
            else:
                _release_rest(order, escrow, refund, now)
        return d


def _release_rest(order, escrow, refunded, now):
    """After a partial refund the farmer gets the rest, shared by their lines (their order's fee on what they keep)."""
    from market.commission import line_rate, split

    rest = escrow.pool - refunded
    if refunded <= 0:
        release_order(order, now, 'problem report not upheld')
        return
    lines = _seller_lines(order)
    total_gross = sum((g for g, _c, _n in lines.values()), ZERO) or Decimal('1')
    goods_rest = max(ZERO, rest - (_q(order.shipping_fee or ZERO) if order.transaction_method == 'DELIVERY' else ZERO))
    released = commission = ZERO
    for seller, (g, _c, _n) in lines.items():
        share = _q(goods_rest * g / total_gross)
        if order.payment_method == 'ONLINE':
            _rate, cut, net = split(share, line_rate(order, seller))
            kind, amount = SellerBalanceEntry.Kind.SALE_CREDIT, net
            commission += cut
        else:
            kind, amount = SellerBalanceEntry.Kind.DEPOSIT_CREDIT, share
        _credit(seller, kind, amount, order, f'escrow:{order.pk}:rest:{seller.pk}',
                f'Order {order.order_number} after a partial refund')
        released += amount
    escrow.state = OrderEscrow.State.PARTLY_REFUNDED
    escrow.refunded_amount = refunded
    escrow.released_amount = released
    escrow.commission_amount = commission
    escrow.rider_amount = rest - goods_rest
    escrow.released_at = now
    escrow.note = 'Partly refunded after a problem report'
    escrow.save()


# ---------------------------------------------------------------------------
# Staff: payouts
# ---------------------------------------------------------------------------

def record_payout(seller, amount, staff_user, reference, note=''):
    """Staff sent money to the farmer (GCash / bank). Lowers what BagsakAni owes them."""
    amount = _q(amount)
    if amount <= 0:
        raise EscrowError('Enter the amount you sent.')
    if not (reference or '').strip():
        raise EscrowError('Enter the GCash / bank reference.')
    return SellerBalanceEntry.objects.create(
        seller=seller, kind=SellerBalanceEntry.Kind.PAYOUT, amount=-amount, created_by=staff_user,
        idempotency_key=f'payout:{seller.pk}:{reference.strip()[:60]}',
        note=(f'Paid out, ref {reference.strip()} {note}').strip()[:255])


# ---------------------------------------------------------------------------
# What the app shows
# ---------------------------------------------------------------------------

def payment_json(p, request=None):
    if p is None:
        return None
    from accounts.roles import is_smartpath_seat_payment

    from . import transfer

    manual_pending = p.status == Payment.Status.PENDING and p.provider == Payment.Provider.MANUAL
    if not manual_pending:
        step = ''
    elif p.proof_submitted_at:
        step = 'checking'  # staff are checking the receipt
    else:
        step = 'send_receipt'
    return {
        'id': p.pk, 'purpose': p.purpose, 'status': p.status, 'amount': str(p.amount),
        'reference': p.reference,
        'provider': p.provider,
        'checkout_url': p.checkout_url if p.status == Payment.Status.PENDING else '',
        'method_used': p.method_used, 'paid_at': p.paid_at.isoformat() if p.paid_at else None,
        'refunded_amount': str(p.refunded_amount),
        # Pay to account: where to send it, then the receipt; staff confirm.
        'pay_to': transfer.pay_to_for(p, request) if manual_pending else None,
        # Who checks the receipt: SmartPath for a SmartPath Delivery subscription, else BagsakAni.
        'checked_by': 'smartpath' if is_smartpath_seat_payment(p) else 'bagsakani',
        'transfer_step': step,
        'proof_reference': p.proof_reference,
        'proof_url': f'/api/payments/{p.pk}/proof/' if manual_pending and not p.proof_submitted_at else '',
        'expires_at': p.expires_at.isoformat() if p.expires_at else None,
        'note': p.note if manual_pending else '',
    }


def order_money(order):
    """The `money` block on an order for the buyer and the farmer."""
    # A list view select_related('escrow') hands the row over already loaded
    # (or cached as missing), so a page of orders costs no query per order.
    if 'escrow' in getattr(order, '_state').fields_cache:
        escrow = order._state.fields_cache['escrow']
    else:
        escrow = OrderEscrow.objects.filter(order_id=order.pk).first()
    if escrow is None:
        return None
    dispute = Dispute.objects.filter(order_id=order.pk).order_by('-created_at').first()
    # Only an unpaid order can have a checkout still open.
    pending = None
    if escrow.state == OrderEscrow.State.PENDING:
        pending = Payment.objects.filter(order_id=order.pk, purpose=Payment.Purpose.ORDER,
                                         status=Payment.Status.PENDING).exclude(checkout_url='').first()
    return {
        'state': escrow.state,
        'state_label': escrow.get_state_display(),
        'paid': str(escrow.amount_paid),
        'deposit_applied': str(escrow.deposit_applied),
        'amount_due': str(amount_due(order)),
        'refunded': str(escrow.refunded_amount),
        'release_after': escrow.release_after.isoformat() if escrow.release_after else None,
        'released_at': escrow.released_at.isoformat() if escrow.released_at else None,
        'checkout_url': pending.checkout_url if pending else '',
        'dispute': {'id': dispute.pk, 'status': dispute.status, 'status_label': dispute.get_status_display(),
                    'reason': dispute.reason} if dispute else None,
    }


# ---------------------------------------------------------------------------
# Reservation and pre-order deposits
# ---------------------------------------------------------------------------

def settle_hold_deposit(hold, no_show):
    """
    A reservation ended without becoming an order. No-show: the no-show fee
    (of the reserved value) goes to the farmer, the rest back. Otherwise the
    whole deposit goes back. A deposit never paid is just closed.
    """
    cfg = MarketSettings.get()
    Payment.objects.filter(hold=hold, status=Payment.Status.PENDING).update(status=Payment.Status.CANCELLED)
    for p in Payment.objects.filter(hold=hold, status=Payment.Status.PAID):
        left = p.refundable
        fee = ZERO
        if no_show:
            value = (hold.product.price or ZERO) * hold.quantity
            fee = min(left, _q(value * cfg.no_show_fee_percent / Decimal('100')))
            _credit(hold.product.seller, SellerBalanceEntry.Kind.NO_SHOW_FEE, fee, None,
                    f'hold:{hold.pk}:noshow', f'No-show fee, reservation #{hold.pk}')
        refund_payment(p, left - fee, 'Reservation ended.' if not no_show else 'Reservation not picked up; '
                       'no-show fee kept.', key=f'hold:{hold.pk}:refund')


def apply_hold_deposit(hold, order):
    """The reservation became an order: its deposit counts toward the order."""
    for p in Payment.objects.filter(hold=hold, status=Payment.Status.PAID):
        apply_deposit(order, p.refundable, payment=p)


def preorder_payment(preorder):
    return Payment.objects.filter(preorder=preorder, status=Payment.Status.PAID).first()


def refund_preorder(preorder, amount, reason, tag):
    """Refunds part of an online-paid pre-order deposit. Manual deposits stay with staff (refund_reference)."""
    p = preorder_payment(preorder)
    if p is None:
        return None
    return refund_payment(p, amount, reason, key=f'preorder:{preorder.pk}:{tag}')
