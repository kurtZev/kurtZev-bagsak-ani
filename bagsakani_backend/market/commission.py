"""
The farmer's 5%: computed once when an order is created, stored on each line,
and shown in pesos ("You receive ₱950"). Old orders keep NULL.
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
    """Stores the commission on every line of a new order and the totals on the order."""
    rate = seller_rate()
    total_commission = Decimal('0.00')
    total_net = Decimal('0.00')
    for item in order.items.all():
        line = (item.price * item.quantity).quantize(CENT, rounding=ROUND_HALF_UP)
        _, commission, net = split(line, rate)
        item.commission_rate = rate
        item.commission_amount = commission
        item.seller_net = net
        item.save(update_fields=['commission_rate', 'commission_amount', 'seller_net'])
        total_commission += commission
        total_net += net
    order.commission_amount = total_commission
    order.seller_net = total_net
    order.save(update_fields=['commission_amount', 'seller_net', 'updated_at'])
    return order


def record_cash_commission(order):
    """
    A cash sale paid the farmer in full, so the 5% becomes a debit on the
    farmer's ledger, one row per seller in the order. Safe to call twice.
    """
    from orders.models import Order

    from .models import SellerBalanceEntry

    if order.payment_method != Order.PaymentMethod.COD:
        return
    per_seller = {}
    for item in order.items.select_related('seller'):
        if item.commission_amount is None or item.seller_id is None:
            continue
        per_seller.setdefault(item.seller, Decimal('0.00'))
        per_seller[item.seller] += item.commission_amount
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
                'note': f'5% of cash sale {order.order_number}',
            },
        )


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
