"""
The farmer's fee (normally 5%, lower for a suki buyer, see market.suki):
computed once when an order is created, stored on each line, and shown in
pesos ("You receive ₱950"). Old orders keep NULL.
"""
from decimal import ROUND_HALF_UP, Decimal

CENT = Decimal('0.01')


def seller_rate():
    from .models import MarketSettings

    return MarketSettings.get().seller_commission_percent


def split(amount, rate=None):
    """(rate, commission, you_receive) for a sale of ``amount`` pesos."""
    amount = Decimal(str(amount)).quantize(CENT, rounding=ROUND_HALF_UP)
    rate = seller_rate() if rate is None else Decimal(str(rate))
    commission = (amount * rate / Decimal('100')).quantize(CENT, rounding=ROUND_HALF_UP)
    return rate, commission, amount - commission


def apply_to_order(order):
    """
    Stores the commission on every line of a new order and the totals on the
    order. Each farm's lines use the suki rate when the buyer is already that
    farm's suki (counted before this order).
    """
    from .models import MarketSettings
    from .suki import rate_for

    cfg = MarketSettings.get()
    rates = {}
    total_commission = Decimal('0.00')
    total_net = Decimal('0.00')
    items = list(order.items.select_related('seller'))
    for item in items:
        if item.seller_id not in rates:
            rates[item.seller_id] = (rate_for(order.user, item.seller, cfg) if item.seller_id
                                     else (cfg.seller_commission_percent, False))
        rate, suki = rates[item.seller_id]
        line = (item.price * item.quantity).quantize(CENT, rounding=ROUND_HALF_UP)
        _, commission, net = split(line, rate)
        item.commission_rate = rate
        item.commission_amount = commission
        item.seller_net = net
        item.is_suki = suki
        item.save(update_fields=['commission_rate', 'commission_amount', 'seller_net', 'is_suki'])
        total_commission += commission
        total_net += net

    # Optional minimum commission per order (MarketSettings.min_commission_per_order, default 0).
    min_comm = Decimal(str(cfg.min_commission_per_order or Decimal('0.00'))).quantize(CENT, rounding=ROUND_HALF_UP)
    order_subtotal = total_commission + total_net
    if min_comm > Decimal('0.00') and items and order_subtotal > Decimal('0.00') and total_commission < min_comm:
        target = min(min_comm, order_subtotal)
        extra = target - total_commission
        biggest = max(items, key=lambda it: (it.price * it.quantity))
        biggest.commission_amount = (biggest.commission_amount + extra).quantize(CENT, rounding=ROUND_HALF_UP)
        biggest.seller_net = max(Decimal('0.00'), (biggest.seller_net - extra).quantize(CENT, rounding=ROUND_HALF_UP))
        biggest.save(update_fields=['commission_amount', 'seller_net'])
        total_commission = target
        total_net = order_subtotal - target

    order.commission_amount = total_commission
    order.seller_net = total_net
    order.save(update_fields=['commission_amount', 'seller_net', 'updated_at'])
    return order


def record_cash_commission(order):
    """
    A cash sale paid the farmer in full, so the fee becomes a debit on the
    farmer's ledger, one row per seller in the order. Safe to call twice.
    """
    from orders.models import Order

    from .models import SellerBalanceEntry

    if order.payment_method != Order.PaymentMethod.COD:
        return
    per_seller = {}
    rates = {}
    for item in order.items.select_related('seller'):
        if item.commission_amount is None or item.seller_id is None:
            continue
        per_seller.setdefault(item.seller, Decimal('0.00'))
        per_seller[item.seller] += item.commission_amount
        if item.commission_rate is not None:
            rates.setdefault(item.seller, set()).add(item.commission_rate)
    for seller, amount in per_seller.items():
        if amount <= 0:
            continue
        SellerBalanceEntry.objects.get_or_create(
            idempotency_key=f'commission:order:{order.pk}:seller:{seller.pk}',
            defaults={
                'seller': seller,
                'kind': SellerBalanceEntry.Kind.COMMISSION_DEBIT,
                'amount': -amount,
                'order': order,
                'note': f'{rate_label(rates.get(seller))} of cash sale {order.order_number}',
            },
        )


def rate_label(rates):
    """{Decimal('3.00')} -> 'Fee 3%'; several or none -> 'Fee'."""
    from .suki import fmt_rate

    rates = set(rates or ())
    if len(rates) == 1:
        return f'Fee {fmt_rate(next(iter(rates)))}%'
    return 'Fee'


def line_rate(order, seller):
    """The rate stored on ``seller``'s lines of ``order`` (the current normal rate for old orders)."""
    for item in order.items.all():
        if item.seller_id == getattr(seller, 'pk', seller) and item.commission_rate is not None:
            return item.commission_rate
    return seller_rate()


def announce_order(order):
    """The same 'new order' push the cart checkout sends, for orders made by matching or reservations."""
    import logging

    from orders.models import Order

    if order.status == Order.Status.TO_PAY:
        return  # told once PayMongo confirms the payment
    try:
        from notifications.services import NotificationService

        NotificationService.notify_order_placed(order)
    except Exception:  # never affects the order
        logging.getLogger(__name__).exception('new order notification failed')
