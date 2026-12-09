"""
Suki: a buyer who keeps coming back to the same farm.

After MarketSettings.suki_min_completed_orders finished orders between a
buyer and a farmer, the pair is "suki" and the farmer pays the lower
MarketSettings.suki_commission_percent on that buyer's next orders. The
rate is fixed on each order line when the order is made (market.commission),
so changing the settings or the count later never changes an old order.

A finished order is one the buyer received (status COMPLETED). For a cash
order that also means it was paid at hand-over; an online order was paid
before it shipped. An order fully refunded after a problem report does not
count.
"""
from decimal import Decimal


def completed_orders(buyer, seller):
    """How many finished orders ``buyer`` has with the farm ``seller`` (a SellerProfile)."""
    from orders.models import Order

    if buyer is None or seller is None or not getattr(buyer, 'pk', None):
        return 0
    return (
        Order.objects.filter(user=buyer, status=Order.Status.COMPLETED, items__seller=seller)
        .exclude(escrow__state='REFUNDED')
        .distinct()
        .count()
    )


def _cfg():
    from .models import MarketSettings

    return MarketSettings.get()


def is_suki(buyer, seller, cfg=None):
    cfg = cfg or _cfg()
    need = cfg.suki_min_completed_orders
    if not need:
        return False
    if seller is not None and getattr(seller, 'user_id', None) == getattr(buyer, 'pk', None):
        return False  # a farmer buying from their own farm
    return completed_orders(buyer, seller) >= need


def rate_for(buyer, seller, cfg=None):
    """(rate, suki) the farmer pays on a sale to this buyer. Suki never pays more than the normal rate."""
    cfg = cfg or _cfg()
    normal = cfg.seller_commission_percent
    if is_suki(buyer, seller, cfg):
        return min(normal, cfg.suki_commission_percent), True
    return normal, False


def status(buyer, seller, cfg=None):
    """What the app shows a buyer on a farm's page or in the cart."""
    cfg = cfg or _cfg()
    done = completed_orders(buyer, seller)
    need = cfg.suki_min_completed_orders
    suki = bool(need) and done >= need and getattr(seller, 'user_id', None) != getattr(buyer, 'pk', None)
    return {
        'is_suki': suki,
        'completed_orders': done,
        'orders_needed': need,
        'orders_to_go': max(0, need - done) if need else None,
        'suki_rate': str(cfg.suki_commission_percent),
        'normal_rate': str(cfg.seller_commission_percent),
    }


def fmt_rate(rate):
    """Decimal('3.00') -> '3', Decimal('2.50') -> '2.5'."""
    rate = Decimal(str(rate))
    text = f'{rate.normalize():f}'
    return text
