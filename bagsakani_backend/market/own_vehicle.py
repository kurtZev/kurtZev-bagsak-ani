"""
BagsakAni's fee on the delivery FARE when the farmer delivers with their own
vehicle (Market settings own_vehicle_delivery_commission_percent, default 0).
This is separate from, and never replaces, the fee on the SALE.
"""
from decimal import ROUND_HALF_UP, Decimal

CENT = Decimal('0.01')
ZERO = Decimal('0.00')


def rate(cfg=None):
    from .models import MarketSettings

    cfg = cfg or MarketSettings.get()
    return cfg.own_vehicle_delivery_commission_percent or ZERO


def fee(fare, fee_rate):
    if fare is None or not fee_rate:
        return ZERO
    return (Decimal(str(fare)) * Decimal(str(fee_rate)) / Decimal('100')).quantize(CENT, rounding=ROUND_HALF_UP)


def charge(booking):
    """Ledger debit once an own-vehicle delivery is delivered. Safe to call twice."""
    from .models import SellerBalanceEntry
    from .suki import fmt_rate

    if booking.mode != 'OWN_VEHICLE' or not booking.own_vehicle_fee_amount:
        return None
    entry, _ = SellerBalanceEntry.objects.get_or_create(
        idempotency_key=f'own-vehicle-fee:booking:{booking.pk}',
        defaults={
            'seller_id': booking.seller_id, 'kind': SellerBalanceEntry.Kind.OWN_VEHICLE_FEE,
            'amount': -booking.own_vehicle_fee_amount, 'order_id': booking.order_id,
            'note': (f'Fee {fmt_rate(booking.own_vehicle_fee_rate)}% of the delivery fare '
                     f'(own vehicle), order {booking.order.order_number}')[:255],
        })
    return entry
