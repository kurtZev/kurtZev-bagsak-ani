"""
How each farm in a cart can reach the buyer (owner 2026-12-09).

A cart can hold goods from several farms. Each farm gets its own choice:

- pickup   at the farm (or the agreed meet-up): always, free.
- farmer   the farmer's own vehicle: only if the farmer has an active
           BagsakAni Delivery subscription (or the free trial), the buyer is
           within his max km (cap 40), the load fits his vehicle and his day
           is not full. Fee: market.farmer_delivery.
- group    SmartPath Women members only: the farmer brings the goods to the
           member's group pickup place (only farms within his
           bring_to_group_km of it), and the group's rider brings everything
           home in ONE trip on the group's delivery day. PHP 30 per drop, free
           when the goods sent this way reach PHP 2,000; to 7 km from the
           pickup place, P10 a started km after, none over 20 km; P300 minimum
           of goods sent this way; the group's biggest vehicle limits the kg.

Why per farm: one farm may be next door (group), another two towns away with
its own truck (farmer), a third only by pickup. Consolidating the near farms
at the group's pickup place is what keeps many orders from piling up: many
farms -> one hub -> one rider route per delivery day.
"""
from decimal import Decimal

from . import farmer_delivery, women_link
from .women_membership import seller_has_active_delivery_seat

PICKUP, FARMER, GROUP = 'pickup', 'farmer', 'group'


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


def drop_fee_terms(cfg=None):
    """What a member pays for one group delivery, in pesos (owner 2026-12-09)."""
    from .models import MarketSettings

    cfg = cfg or MarketSettings.get()
    return {'drop_fee': cfg.women_group_drop_fee, 'free_from': cfg.women_group_free_from}


def drop_fee(goods, cfg=None):
    """PHP 30 per group drop; free when the goods sent through the group reach PHP 2,000."""
    t = drop_fee_terms(cfg)
    if t['free_from'] and Decimal(goods) >= t['free_from']:
        return Decimal('0.00')
    return Decimal(t['drop_fee']).quantize(Decimal('0.01'))


def plan(user, lines, lat, lng, with_group=True):
    """Every farm's options for this buyer and pin.

    Returns {'farms': [{seller_id, shop_name, goods, kg, options: {pickup, farmer, group}}],
             'group': {...} | None, 'member': {...}}
    """
    from orders.serializers import _delivery_capacity_reached

    from .models import MarketSettings

    group_on = MarketSettings.get().women_group_delivery_enabled
    with_group = with_group and group_on
    farms = _farms(lines)
    member = women_link.status(user) if user is not None and user.is_authenticated else {'active': False}
    area = member.get('area') or {}
    hub = (area.get('lat'), area.get('lng'))
    out = []
    group_ok = []
    for f in farms.values():
        s = f['seller']
        km = farmer_delivery.road_km(s.latitude, s.longitude, lat, lng)
        opts = {PICKUP: {'available': True, 'fee': Decimal('0.00')}}
        seat = _seat(s)
        if seat is None:
            opts[FARMER] = {'available': False, 'reason': 'no_subscription'}
        elif not s.delivery_enabled:
            opts[FARMER] = {'available': False, 'reason': 'not_offered'}
        elif _delivery_capacity_reached(s):
            opts[FARMER] = {'available': False, 'reason': 'full'}
        else:
            opts[FARMER] = farmer_delivery.quote(s, seat.vehicle, km, f['kg'])
        if not group_on:
            opts[GROUP] = {'available': False, 'reason': 'group_off'}
        elif not member.get('active'):
            opts[GROUP] = {'available': False, 'reason': 'not_member'}
        else:
            hub_km = farmer_delivery.road_km(s.latitude, s.longitude, hub[0], hub[1])
            if hub_km is None or Decimal(str(hub_km)) > Decimal(str(s.bring_to_group_km or 0)):
                opts[GROUP] = {'available': False, 'reason': 'farm_far_from_group', 'farm_to_group_km': hub_km}
            else:
                opts[GROUP] = {'available': True, 'fee': Decimal('0.00'), 'farm_to_group_km': hub_km}
                group_ok.append(f)
        out.append({'seller_id': s.pk, 'shop_name': s.shop_name, 'goods': f['goods'], 'kg': round(f['kg'], 2),
                    'kg_unknown': f['kg_unknown'], 'km': km, 'options': opts})
    group = None
    if with_group and group_ok and lat is not None and lng is not None:
        kg = sum(f['kg'] for f in group_ok)
        g = women_link.group_delivery(user, lat, lng, kg)
        group = {k: g.get(k) for k in ('available', 'reason', 'distance_km', 'extra_fee', 'manual', 'max_kg',
                                       'free_km', 'km_rate', 'max_km', 'min_order', 'days')}
        group['hub'] = {'name': (g.get('area') or {}).get('pickup_place') or (g.get('area') or {}).get('name'),
                        'lat': hub[0], 'lng': hub[1]}
        group.update(drop_fee_terms())
        if not g.get('available'):
            for row in out:
                if row['options'][GROUP].get('available'):
                    row['options'][GROUP] = {'available': False, 'reason': g.get('reason') or 'group_unavailable'}
    return {'farms': out, 'group': group, 'member': member}
