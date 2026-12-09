import logging
from datetime import datetime, time, timedelta
from decimal import ROUND_HALF_UP, Decimal
from types import SimpleNamespace

from django.db import IntegrityError, transaction
from django.db.models import F, Sum
from django.utils import timezone

from market.models import BuyerProfile, MarketSettings, ReliabilityEvent, SellerBalanceEntry

from .models import HarvestOutcome, Hold, PreOrder

logger = logging.getLogger(__name__)
CENT = Decimal('0.01')


class ReservationError(Exception):
    def __init__(self, message, field=None, code='invalid'):
        super().__init__(message)
        self.message = message
        self.field = field
        self.code = code


def _locked_product(product_id):
    from products.models import Product

    return Product.objects.select_for_update().select_related('seller__user').get(pk=product_id)


def _check_buyable(product, buyer):
    from products.services.visibility import is_publicly_listed

    if not product.is_available or not is_publicly_listed(product):
        raise ReservationError('This product is no longer for sale.')
    if product.seller.user_id == buyer.pk:
        raise ReservationError('You cannot reserve your own product.')


# ---------------------------------------------------------------------------
# Holds
# ---------------------------------------------------------------------------

def _give_back(product_id, quantity):
    product = _locked_product(product_id)
    product.quantity = product.quantity + quantity
    product.save(update_fields=['quantity', 'updated_at'])
    return product


def _release(hold, status, now):
    _give_back(hold.product_id, hold.quantity)
    hold.status = status
    hold.released_at = now
    hold.save(update_fields=['status', 'released_at'])
    if status in (Hold.Status.EXPIRED, Hold.Status.NO_SHOW):
        profile = BuyerProfile.for_user(hold.buyer)
        BuyerProfile.objects.filter(pk=profile.pk).update(no_show_count=F('no_show_count') + 1)
    return hold


def release_expired_holds(now=None, product_id=None, buyer=None):
    """Releases every ACTIVE hold whose time ran out. Returns how many."""
    now = now or timezone.now()
    qs = Hold.objects.filter(status=Hold.Status.ACTIVE, hold_until__lte=now)
    if product_id is not None:
        qs = qs.filter(product_id=product_id)
    if buyer is not None:
        qs = qs.filter(buyer=buyer)
    n = 0
    for hold_id in list(qs.values_list('id', flat=True)):
        with transaction.atomic():
            hold = Hold.objects.select_for_update().get(pk=hold_id)
            if hold.status != Hold.Status.ACTIVE or hold.hold_until > now:
                continue
            _release(hold, Hold.Status.EXPIRED, now)
            n += 1
    return n


def create_hold(buyer, product_id, quantity, pickup_at=None, payment_reference='', now=None):
    now = now or timezone.now()
    cfg = MarketSettings.get()
    quantity = Decimal(str(quantity))
    if quantity <= 0:
        raise ReservationError('Enter how much to reserve.', field='quantity')
    latest = now + timedelta(hours=cfg.hold_max_hours)
    if pickup_at is not None:
        if pickup_at <= now:
            raise ReservationError('Choose a time later than now.', field='pickup_at')
        if pickup_at > latest:
            raise ReservationError(f'Choose a time within {cfg.hold_max_hours} hours.', field='pickup_at')
    profile = BuyerProfile.for_user(buyer)
    requires_payment = profile.no_show_count >= cfg.no_show_limit
    if requires_payment and not (payment_reference or '').strip():
        raise ReservationError(
            'You missed reservations before, so this one must be paid first. Enter your GCash reference number.',
            field='payment_reference', code='payment_required')
    release_expired_holds(now, product_id=product_id)
    with transaction.atomic():
        product = _locked_product(product_id)
        _check_buyable(product, buyer)
        if product.is_preorder:
            raise ReservationError('This is not harvested yet. Use pre-order instead.')
        if product.variants.filter(is_active=True).exists():
            raise ReservationError('Choose an option for this product in the cart instead.')
        if quantity > product.quantity:
            raise ReservationError(f'Only {product.quantity} {product.unit} left.', field='quantity')
        product.quantity = product.quantity - quantity
        product.save(update_fields=['quantity', 'updated_at'])
        until = min(pickup_at or now + timedelta(minutes=cfg.hold_default_minutes), latest)
        return Hold.objects.create(
            buyer=buyer, product=product, quantity=quantity, hold_until=until, pickup_at=pickup_at,
            requires_payment=requires_payment, payment_reference=(payment_reference or '').strip()[:64],
        )


def cancel_hold(hold, now=None):
    now = now or timezone.now()
    with transaction.atomic():
        hold = Hold.objects.select_for_update().get(pk=hold.pk)
        if hold.status != Hold.Status.ACTIVE:
            raise ReservationError('This reservation is already finished.')
        return _release(hold, Hold.Status.CANCELLED, now)


def mark_no_show(hold, now=None):
    now = now or timezone.now()
    with transaction.atomic():
        hold = Hold.objects.select_for_update().get(pk=hold.pk)
        if hold.status != Hold.Status.ACTIVE:
            raise ReservationError('This reservation is already finished.')
        return _release(hold, Hold.Status.NO_SHOW, now)


def _create_order(buyer, product_id, quantity, checkout):
    from orders.serializers import OrderCreateSerializer

    payload = dict(checkout or {})
    payload.setdefault('transaction_method', 'PICKUP')
    payload.setdefault('payment_method', 'COD')
    payload['items'] = [{'product_id': product_id, 'quantity': str(quantity)}]
    s = OrderCreateSerializer(data=payload, context={'request': SimpleNamespace(user=buyer, data=payload)})
    if not s.is_valid():
        first_key = next(iter(s.errors))
        first = s.errors[first_key]
        raise ReservationError(str(first[0] if isinstance(first, list) else first), field=first_key)
    order = s.save()
    from market.commission import announce_order
    transaction.on_commit(lambda: announce_order(order))
    return order


def checkout_hold(hold, checkout=None, now=None):
    """Turns an ACTIVE hold into a normal order (the held stock is used, not taken twice)."""
    now = now or timezone.now()
    with transaction.atomic():
        hold = Hold.objects.select_for_update().get(pk=hold.pk)
        if hold.status != Hold.Status.ACTIVE:
            raise ReservationError('This reservation is already finished.')
        if hold.hold_until <= now:
            _release(hold, Hold.Status.EXPIRED, now)
            raise ReservationError('The reservation time ran out.', code='expired')
        _give_back(hold.product_id, hold.quantity)
        order = _create_order(hold.buyer, hold.product_id, hold.quantity, checkout)
        hold.status = Hold.Status.CONVERTED
        hold.order = order
        hold.released_at = now
        hold.save(update_fields=['status', 'order', 'released_at'])
        return hold


def seller_picked_up(hold, now=None):
    """The farmer says the buyer came and paid: record the sale as a completed cash pickup."""
    from orders.models import Order

    hold = checkout_hold(hold, {'transaction_method': 'PICKUP', 'payment_method': 'COD'}, now)
    order = hold.order
    order.status = Order.Status.COMPLETED
    order.save(update_fields=['status', 'updated_at'])
    return hold


# ---------------------------------------------------------------------------
# Pre-orders with a deposit
# ---------------------------------------------------------------------------

def _deposit(total, percent):
    return (total * percent / Decimal('100')).quantize(CENT, rounding=ROUND_HALF_UP)


def create_preorder(buyer, product_id, quantity, checkout=None, payment_reference='', now=None):
    from products.services.pricing import quote

    now = now or timezone.now()
    cfg = MarketSettings.get()
    quantity = Decimal(str(quantity))
    if quantity <= 0:
        raise ReservationError('Enter how much to reserve.', field='quantity')
    with transaction.atomic():
        product = _locked_product(product_id)
        _check_buyable(product, buyer)
        if not product.is_preorder or not product.expected_harvest_date:
            raise ReservationError('This product is not taking pre-orders.')
        if product.expected_harvest_date < timezone.localdate(now):
            raise ReservationError('The harvest date has passed. Ask the farmer.')
        left = product.preorder_quantity or Decimal('0')
        if quantity > left:
            raise ReservationError(f'Only {left} {product.unit} can still be reserved.', field='quantity')
        product.preorder_quantity = left - quantity
        product.save(update_fields=['preorder_quantity', 'updated_at'])
        unit_price = quote(product, None, quantity, now=now).unit_price
        total = (unit_price * quantity).quantize(CENT, rounding=ROUND_HALF_UP)
        ref = (payment_reference or '').strip()[:64]
        return PreOrder.objects.create(
            buyer=buyer, product=product, quantity=quantity, unit_price=unit_price, total=total,
            deposit_percent=cfg.preorder_deposit_percent,
            deposit_amount=_deposit(total, cfg.preorder_deposit_percent),
            expected_harvest_date=product.expected_harvest_date,
            checkout=checkout or {}, payment_reference=ref, paid_at=now if ref else None,
        )


def submit_deposit_payment(preorder, payment_reference, now=None):
    now = now or timezone.now()
    ref = (payment_reference or '').strip()
    if len(ref) < 6:
        raise ReservationError('Enter the GCash reference number.', field='payment_reference')
    with transaction.atomic():
        p = PreOrder.objects.select_for_update().get(pk=preorder.pk)
        if p.status != PreOrder.Status.DEPOSIT_PENDING:
            raise ReservationError('This deposit is already recorded.')
        p.payment_reference = ref[:64]
        p.paid_at = now
        p.save(update_fields=['payment_reference', 'paid_at', 'updated_at'])
        return p


def verify_deposit(preorder, staff_user, now=None):
    """Staff checked the GCash payment: BagsakAni now holds the deposit."""
    now = now or timezone.now()
    with transaction.atomic():
        p = PreOrder.objects.select_for_update().get(pk=preorder.pk)
        if p.status != PreOrder.Status.DEPOSIT_PENDING:
            raise ReservationError('This deposit is not waiting for a check.')
        if not p.payment_reference:
            raise ReservationError('The buyer has not sent a payment reference yet.')
        p.status = PreOrder.Status.HELD
        p.deposit_verified_by = staff_user
        p.deposit_verified_at = now
        p.save(update_fields=['status', 'deposit_verified_by', 'deposit_verified_at', 'updated_at'])
        return p


def _return_preorder_stock(p):
    product = _locked_product(p.product_id)
    if product.is_preorder:
        product.preorder_quantity = (product.preorder_quantity or Decimal('0')) + p.quantity
        product.save(update_fields=['preorder_quantity', 'updated_at'])


def _refund_all(p, note):
    """Paid -> REFUNDED with the whole deposit; nothing paid -> CANCELLED."""
    if p.status == PreOrder.Status.HELD or p.payment_reference:
        p.status = PreOrder.Status.REFUNDED
        p.refund_amount = p.deposit_amount
    else:
        p.status = PreOrder.Status.CANCELLED
    p.note = note[:255]
    p.save(update_fields=['status', 'refund_amount', 'note', 'updated_at'])


def buyer_cancel_preorder(preorder, now=None):
    """
    Cancelled more than buyer_cancel_forfeit_hours before the harvest date:
    refund. Closer than that, the farmer already harvested for this buyer, so
    a held deposit goes to the farmer.
    """
    now = now or timezone.now()
    cfg = MarketSettings.get()
    with transaction.atomic():
        p = PreOrder.objects.select_for_update().select_related('product__seller').get(pk=preorder.pk)
        if p.status not in PreOrder.LIVE:
            raise ReservationError('This pre-order is already finished.')
        harvest_start = timezone.make_aware(datetime.combine(p.expected_harvest_date, time(0, 0)))
        late = now >= harvest_start - timedelta(hours=cfg.buyer_cancel_forfeit_hours)
        _return_preorder_stock(p)
        if late and p.status == PreOrder.Status.HELD:
            p.status = PreOrder.Status.FORFEITED
            p.forfeited_amount = p.deposit_amount
            p.note = 'Cancelled close to the harvest; deposit goes to the farmer.'
            p.save(update_fields=['status', 'forfeited_amount', 'note', 'updated_at'])
            SellerBalanceEntry.objects.get_or_create(
                idempotency_key=f'preorder:{p.pk}:forfeit',
                defaults={'seller': p.product.seller, 'kind': SellerBalanceEntry.Kind.DEPOSIT_CREDIT,
                          'amount': p.deposit_amount, 'note': f'Deposit kept from cancelled pre-order #{p.pk}'},
            )
        else:
            _refund_all(p, 'Cancelled by the buyer.')
        return p


def confirm_harvest(product, actual_quantity, now=None):
    """
    The farmer harvested ``actual_quantity``. Old-style PREORDER orders for
    this product are served first (they already exist as orders), then held
    deposits first come, first served. A partly filled buyer gets the unused
    part of the deposit back. Unpaid reservations are cancelled. Whatever is
    left goes on sale. Returns the HarvestOutcome.
    """
    from orders.models import Order, OrderItem

    now = now or timezone.now()
    actual = Decimal(str(actual_quantity))
    if actual < 0:
        raise ReservationError('Enter how much you harvested.', field='actual_quantity')
    with transaction.atomic():
        product = _locked_product(product.pk)
        if not product.is_preorder or not product.expected_harvest_date:
            raise ReservationError('This product has no pre-order harvest waiting.')
        cycle = product.expected_harvest_date
        try:
            outcome = HarvestOutcome.objects.create(
                product=product, expected_harvest_date=cycle, result=HarvestOutcome.Result.HARVESTED,
                actual_quantity=actual)
        except IntegrityError:
            raise ReservationError('This harvest was already confirmed.')
        old_orders = OrderItem.objects.filter(
            product=product, is_preorder=True, order__status=Order.Status.PREORDER,
        ).aggregate(q=Sum('quantity'))['q'] or Decimal('0')
        available = max(Decimal('0'), actual - old_orders)

        live = list(PreOrder.objects.select_for_update().filter(
            product=product, expected_harvest_date=cycle, status__in=PreOrder.LIVE).order_by('created_at', 'id'))
        # The harvest is in: the product is now sold from stock.
        product.is_preorder = False
        product.preorder_quantity = Decimal('0')
        product.quantity = available
        product.harvest_date = timezone.localdate(now)
        product.save(update_fields=['is_preorder', 'preorder_quantity', 'quantity', 'harvest_date', 'updated_at'])

        for p in live:
            if p.status == PreOrder.Status.DEPOSIT_PENDING:
                _refund_all(p, 'Deposit was not confirmed before the harvest.')
                continue
            fill = min(p.quantity, available)
            if fill <= 0:
                _refund_all(p, 'Not enough was harvested.')
                continue
            try:
                order = _create_order(p.buyer, product.pk, fill, p.checkout)
            except ReservationError:
                # e.g. the farmer turned delivery off: fall back to pickup.
                order = _create_order(p.buyer, product.pk, fill, {'transaction_method': 'PICKUP'})
            product.refresh_from_db()
            available = product.quantity
            applied = (p.deposit_amount * fill / p.quantity).quantize(CENT, rounding=ROUND_HALF_UP)
            p.status = PreOrder.Status.APPLIED
            p.filled_qty = fill
            p.applied_amount = applied
            p.refund_amount = p.deposit_amount - applied
            p.order = order
            p.note = '' if fill == p.quantity else f'Only {fill} of {p.quantity} was harvested for you.'
            p.save(update_fields=['status', 'filled_qty', 'applied_amount', 'refund_amount', 'order', 'note',
                                  'updated_at'])
        return outcome


def farmer_cannot_deliver(product, note='', now=None):
    """The harvest failed: every reservation gets the full deposit back; reliability drops once."""
    with transaction.atomic():
        product = _locked_product(product.pk)
        if not product.is_preorder or not product.expected_harvest_date:
            raise ReservationError('This product has no pre-order harvest waiting.')
        cycle = product.expected_harvest_date
        try:
            outcome = HarvestOutcome.objects.create(
                product=product, expected_harvest_date=cycle, result=HarvestOutcome.Result.FAILED,
                note=(note or '')[:255])
        except IntegrityError:
            raise ReservationError('This harvest was already answered.')
        affected = 0
        for p in PreOrder.objects.select_for_update().filter(
                product=product, expected_harvest_date=cycle, status__in=PreOrder.LIVE):
            _refund_all(p, 'The farmer could not deliver this harvest.')
            affected += 1
        product.preorder_quantity = Decimal('0')
        product.save(update_fields=['preorder_quantity', 'updated_at'])
        if affected:
            ReliabilityEvent.objects.create(seller=product.seller, kind=ReliabilityEvent.Kind.PREORDER_FAILED,
                                            note=f'product {product.pk} harvest {cycle}')
        return outcome
