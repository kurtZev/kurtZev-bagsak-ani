"""
Price-change guard at checkout.

The buyer agrees to the price they saw. Each cart row keeps the unit price
last shown to the buyer (refreshed whenever the cart is fetched). At checkout,
if any line now costs MORE than that, nothing is created: the answer is 409
PRICE_CHANGED with the old and new price per line, the app asks "The farmer
changed the price: ₱80 → ₱95 per kilo. Continue?", and re-sends with
``seen_unit_price`` set to the new price. A price that went DOWN goes through
and is reported as savings.
"""
from decimal import Decimal

from rest_framework.exceptions import APIException

MESSAGE = 'The farmer changed the price. Please check the new price before you continue.'


class PriceChanged(APIException):
    status_code = 409
    default_code = 'PRICE_CHANGED'

    def __init__(self, lines):
        self.lines = lines
        super().__init__(detail=MESSAGE, code='PRICE_CHANGED')

    def payload(self):
        return {'error_code': 'PRICE_CHANGED', 'detail': MESSAGE, 'lines': self.lines}


def _line(product, variant, old, new, extra=None):
    return {'product_id': product.pk, 'variant_id': getattr(variant, 'pk', None),
            'product': product.name + (f' ({variant.label})' if variant is not None else ''),
            'unit': product.unit, 'old_unit_price': str(old), 'new_unit_price': str(new), **(extra or {})}


def seen_price(user, product, variant, sent=None):
    """What the buyer saw: the price the app sends back, else the cart row's snapshot, else None (no guard)."""
    if sent is not None:
        return Decimal(str(sent))
    from cart.models import CartItem

    return (CartItem.objects.filter(cart__user=user, product=product, variant=variant)
            .values_list('seen_unit_price', flat=True).first())


def check(user, lines):
    """
    lines: [(product, variant, quote, sent_seen_price, extra)] -> savings list.
    Raises PriceChanged when any line went up.
    """
    rises, drops = [], []
    for product, variant, quote, sent, extra in lines:
        seen = seen_price(user, product, variant, sent)
        if seen is None:
            continue
        if quote.unit_price > seen:
            rises.append(_line(product, variant, seen, quote.unit_price, extra))
        elif quote.unit_price < seen:
            drops.append(_line(product, variant, seen, quote.unit_price, extra))
    if rises:
        raise PriceChanged(rises)
    return drops


def refresh_cart_snapshot(items):
    """Cart fetched: what the buyer now sees becomes the agreed price."""
    from cart.models import CartItem

    for item in items:
        try:
            price = item.unit_price
        except Exception:
            continue
        if item.seen_unit_price != price:
            CartItem.objects.filter(pk=item.pk).update(seen_unit_price=price)
            item.seen_unit_price = price
