"""The seller's map pin is a PICKUP POINT (owner 2026-12-10).

Buyers and riders collect goods there: a market stall, a store, a barangay
hall or the farm gate, never the farmer's house. The pin and the area
(barangay, town) are public; the full text address is only for the seller,
staff, buyers with an order from the store (order serializers) and the
delivery rider's job (delivery_link).
"""
import re
import time

_BARANGAY = re.compile(r'\b(?:brgy\.?|bgy\.?|barangay)\s+([^,]+)', re.IGNORECASE)

# Active rollout towns, cached for a few minutes (a handful of rows).
_towns_cache = {'at': 0.0, 'names': ()}


def _active_towns():
    now = time.monotonic()
    if now - _towns_cache['at'] > 300:
        from producers.models import Municipality

        names = Municipality.objects.filter(is_active=True).values_list('name', flat=True)
        _towns_cache['names'] = tuple(sorted(set(names), key=len, reverse=True))
        _towns_cache['at'] = now
    return _towns_cache['names']


def pickup_area(seller) -> str:
    """'Brgy. Cau-ayan, Pototan': the barangay and town only, never the street,
    purok or house details that a full address can carry."""
    parts = []
    barangay = (getattr(seller, 'barangay', '') or '').strip()
    address = (getattr(seller, 'address', '') or '').strip()
    if barangay:
        parts.append(barangay)
    else:
        match = _BARANGAY.search(address)
        if match:
            parts.append('Brgy. ' + match.group(1).strip())
    lowered = address.lower()
    for town in _active_towns():
        if town.lower() in lowered and not any(town.lower() in p.lower() for p in parts):
            parts.append(town)
            break
    return ', '.join(parts)


def can_see_full_address(user, seller) -> bool:
    """The seller, staff, or a buyer with an order from this store."""
    if user is None or not getattr(user, 'is_authenticated', False):
        return False
    if seller.user_id == user.id or getattr(user, 'is_admin_user', False) or user.is_staff:
        return True
    from orders.models import OrderItem

    return OrderItem.objects.filter(seller=seller, order__user=user).exists()
