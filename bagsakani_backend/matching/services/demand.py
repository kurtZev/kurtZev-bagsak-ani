"""What buyers near a farmer need: the demand signal and where-to-sell suggestions."""
from collections import OrderedDict
from datetime import timedelta
from decimal import Decimal

from django.utils import timezone

from market import geo
from market.models import BuyerProfile, MarketSettings

from ..models import Need
from .matcher import _distance_km, _fmt_qty, convert, need_code, need_location


def _seller_point(seller):
    return seller.latitude, seller.longitude


def _buyer_types(user_ids):
    return dict(BuyerProfile.objects.filter(user_id__in=user_ids).values_list('user_id', 'buyer_type'))


def open_demand_near(seller, radius_km=None, days=7, now=None, scope='near'):
    """
    Open needs for the next ``days``, grouped by commodity, largest first.
    Buyers are counted, never named. ``scope``:
        near          within ``radius_km`` of the farmer (default)
        municipality  in the farmer's town (PSGC)
        province      in the farmer's province (PSGC)
    """
    now = now or timezone.now()
    cfg = MarketSettings.get()
    radius = Decimal(str(radius_km)) if radius_km else cfg.demand_radius_km
    until = timezone.localdate(now) + timedelta(days=days)
    slat, slon = _seller_point(seller)
    scode = geo.seller_code(seller)
    level = scope if scope in ('municipality', 'province') else None
    if level and not scode:
        return []
    needs = (
        Need.objects.filter(status__in=Need.LIVE_STATUSES, needed_by__lte=until)
        .exclude(buyer=seller.user).select_related('commodity')
    )
    types = _buyer_types({n.buyer_id for n in needs})
    groups = OrderedDict()
    geo_cache = {}
    for need in needs:
        if level:
            if not geo.same_area(need_code(need), scode, level, cache=geo_cache):
                continue
        else:
            blat, blon = need_location(need)
            distance = _distance_km(slat, slon, blat, blon)
            if distance is None or distance > radius:
                continue
        c = need.commodity
        remaining = max(Decimal('0'), need.quantity - need.filled_qty)
        if remaining <= 0:
            continue
        g = groups.setdefault(c.pk, {
            'commodity': {'code': c.code, 'name_en': c.name_en, 'name_fil': c.name_fil,
                          'name_hil': c.name_hil, 'picture': c.picture, 'sector': c.sector},
            'unit': c.default_unit, 'quantity': Decimal('0'), 'other_units': {},
            'buyers': set(), 'bulk_buyers': set(), 'earliest_needed_by': need.needed_by,
        })
        qty = convert(c, remaining, need.unit, c.default_unit)
        if qty is None:
            g['other_units'][need.unit] = g['other_units'].get(need.unit, Decimal('0')) + remaining
        else:
            g['quantity'] += qty
        g['buyers'].add(need.buyer_id)
        if types.get(need.buyer_id) not in (None, BuyerProfile.BuyerType.HOUSEHOLD):
            g['bulk_buyers'].add(need.buyer_id)
        g['earliest_needed_by'] = min(g['earliest_needed_by'], need.needed_by)
    where = {'municipality': 'in your town', 'province': 'in your province'}.get(
        level, f'within {_fmt_qty(radius)} km of you')
    out = []
    for g in groups.values():
        n = len(g['buyers'])
        qty_text = f"{_fmt_qty(g['quantity'])} {g['unit']}" if g['quantity'] else ''
        for unit, q in g['other_units'].items():
            qty_text = (qty_text + ' + ' if qty_text else '') + f'{_fmt_qty(q)} {unit}'
        out.append({
            'commodity': g['commodity'],
            'buyers': n,
            'bulk_buyers': len(g['bulk_buyers']),
            'quantity': str(g['quantity']),
            'unit': g['unit'],
            'other_units': {u: str(q) for u, q in g['other_units'].items()},
            'earliest_needed_by': g['earliest_needed_by'].isoformat(),
            'text': (f"{n} buyer{'s' if n != 1 else ''} {where} want{'s' if n == 1 else ''} {qty_text} "
                     f"{g['commodity']['name_en']} in the next {days} days"),
        })
    out.sort(key=lambda r: (-r['buyers'], -Decimal(r['quantity'])))
    return out


def where_to_sell(product, now=None):
    """Open needs this listing could fill: bulk buyers first, then nearest."""
    now = now or timezone.now()
    cfg = MarketSettings.get()
    seller = product.seller
    commodity = product.commodity
    if commodity is None:
        return []
    from catalog.models import Commodity

    accepts_as_sub = Commodity.objects.filter(substitutes=commodity).values_list('id', flat=True)
    from django.db.models import Q

    needs = (
        Need.objects.filter(status__in=Need.LIVE_STATUSES, needed_by__gte=timezone.localdate(now))
        .filter(Q(commodity=commodity) | Q(commodity_id__in=list(accepts_as_sub), allow_substitutes=True))
        .exclude(buyer=seller.user)
    )
    types = _buyer_types({n.buyer_id for n in needs})
    plat = product.latitude if product.latitude is not None else seller.latitude
    plon = product.longitude if product.longitude is not None else seller.longitude
    rows = []
    for need in needs:
        blat, blon = need_location(need)
        distance = _distance_km(plat, plon, blat, blon)
        if distance is not None and distance > max(cfg.seller_reach_km, cfg.open_rider_reach_km):
            continue
        remaining = need.quantity - need.filled_qty
        if remaining <= 0:
            continue
        buyer_type = types.get(need.buyer_id, BuyerProfile.BuyerType.HOUSEHOLD)
        rows.append({
            'need_id': need.pk,
            'buyer_type': buyer_type,
            'is_bulk': buyer_type != BuyerProfile.BuyerType.HOUSEHOLD,
            'quantity': str(remaining),
            'unit': need.unit,
            'needed_by': need.needed_by.isoformat(),
            'max_price': None if need.max_price is None else str(need.max_price),
            'delivery': need.delivery,
            'distance_km': None if distance is None else str(distance),
            'is_substitute': need.commodity_id != commodity.pk,
        })
    rows.sort(key=lambda r: (not r['is_bulk'], Decimal(r['distance_km']) if r['distance_km'] else Decimal('9999')))
    return rows
