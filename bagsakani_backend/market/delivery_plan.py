"""
How each farm in a cart can reach the buyer.

Owner 2026-12-10: every delivery has its computed price; only "I'll pick it
up at the farm" is free. Per farm:

- pickup   at the farm (or the agreed meet-up): always, free.
- deliver  BagsakAni Delivery prices the trip from the farmer's pickup pin to
           the buyer's pin: "As soon as possible" (quoted_fare) and, where the
           area has delivery days, "Delivery day" (cheaper, one rider, many
           stops). Delivery decides who goes: the farmer himself when he has
           an own-vehicle seat, else the nearest SmartPath Women group that
           covers the farm. When nobody can, the farm is pick up only.
- farmer   (only when BagsakAni Delivery is not connected) the farmer's own
           vehicle at market.farmer_delivery's price; he books after payment.
- group    the old Women group delivery: off for good (no free delivery).
"""
from decimal import Decimal

from . import farmer_delivery, women_link

PICKUP, DELIVER, FARMER, GROUP = 'pickup', 'deliver', 'farmer', 'group'


def line_kg(product, quantity):
    """kg of a cart line, or None when the unit has no known weight."""
    commodity = getattr(product, 'commodity', None) if getattr(product, 'commodity_id', None) else None
    if commodity is None:
        unit = (product.unit or '').strip().lower()
        return float(quantity) if unit in ('kg', 'kilo', 'kilos') else None
    kg = commodity.to_kg(quantity, (product.unit or '').strip().lower())
    return None if kg is None else float(kg)


def _seat(seller):
    from .models import DeliverySeatSubscription
    from django.utils import timezone

    now = timezone.now()
    return (DeliverySeatSubscription.objects
            .filter(kind=DeliverySeatSubscription.SeatKind.FARMER_OWN_VEHICLE, seller=seller,
                    is_active=True, starts_at__lte=now, ends_at__gte=now)
            .order_by('-ends_at').first())


def _farms(lines):
    """lines: [(product, quantity, line_total)] -> per seller totals."""
    farms = {}
    for product, quantity, total in lines:
        s = product.seller
        f = farms.setdefault(s.pk, {'seller': s, 'goods': Decimal('0'), 'kg': 0.0, 'kg_unknown': False})
        f['goods'] += Decimal(str(total))
        kg = line_kg(product, quantity)
        if kg is None:
            f['kg_unknown'] = True
        else:
            f['kg'] += kg
    return farms


def _deliver_option(seller, lat, lng, kg):
    """The BagsakAni Delivery choice for one farm (never a fee of 0)."""
    from delivery_link import services as spd

    q = spd.trip_quote(seller, lat, lng, kg)
    if not q['available'] or q['fee'] is None or q['fee'] <= 0:
        return {'available': False, 'reason': q.get('reason') or 'no_price', 'message': q.get('message') or ''}
    opt = {'available': True, 'fee': q['fee'], 'km': q.get('km'), 'delivered_by': q.get('delivered_by'),
           'own_rider_id': q.get('own_rider_id'), 'day': None, 'urgent': q.get('urgent_roundtrip')}
    day = q.get('day')
    if day and day.get('fee') and day['fee'] > 0 and day.get('slots'):
        opt['day'] = {'fee': day['fee'],
                      'slots': [{k: sl.get(k) for k in ('from', 'to', 'label', 'cutoff_at')} for sl in day['slots']]}
    return opt


def plan(user, lines, lat, lng, with_group=False):
    """Every farm's options for this buyer and pin.

    Returns {'farms': [{seller_id, shop_name, goods, kg, options: {pickup, deliver, farmer, group}}],
             'group': None, 'member': {...}, 'delivery_connected': bool}
    """
    from delivery_link import client as spd_client
    from orders.serializers import _delivery_capacity_reached

    connected = spd_client.is_configured()
    farms = _farms(lines)
    member = women_link.status(user) if user is not None and user.is_authenticated else {'active': False}
    out = []
    for f in farms.values():
        s = f['seller']
        km = farmer_delivery.road_km(s.latitude, s.longitude, lat, lng)
        opts = {PICKUP: {'available': True, 'fee': Decimal('0.00')},
                GROUP: {'available': False, 'reason': 'group_off'}}
        if connected:
            opts[DELIVER] = _deliver_option(s, lat, lng, f['kg'])
            opts[FARMER] = {'available': False, 'reason': 'use_deliver'}
        else:
            opts[DELIVER] = {'available': False, 'reason': 'delivery_off'}
            seat = _seat(s)
            if seat is None:
                opts[FARMER] = {'available': False, 'reason': 'no_subscription'}
            elif not s.delivery_enabled:
                opts[FARMER] = {'available': False, 'reason': 'not_offered'}
            elif _delivery_capacity_reached(s):
                opts[FARMER] = {'available': False, 'reason': 'full'}
            else:
                opts[FARMER] = farmer_delivery.quote(s, seat.vehicle, km, f['kg'])
                fee = opts[FARMER].get('fee')
                if opts[FARMER].get('available') and (fee is None or Decimal(str(fee)) <= 0):
                    opts[FARMER] = {'available': False, 'reason': 'no_price'}
        out.append({'seller_id': s.pk, 'shop_name': s.shop_name, 'goods': f['goods'], 'kg': round(f['kg'], 2),
                    'kg_unknown': f['kg_unknown'], 'km': km, 'options': opts})
    return {'farms': out, 'group': None, 'member': member, 'delivery_connected': connected}
