"""
Farmer own-vehicle delivery fee (owner 2026-12-09).

The farmer drives his own vehicle and keeps 100% of the fare (0% commission;
he pays the BagsakAni Delivery subscription instead). The buyer sees one
"Delivery" line per farm, made of:

1. the distance fare: BagsakAni Delivery's own rates (base for the first km,
   then a mid and a long per-km rate);
2. the empty trip home: past `farmer_return_free_km` (5 km) the farmer comes
   back with nothing to carry, so that part is charged at
   `farmer_return_percent` (50%) of the long per-km rate;
3. weight: kg over the vehicle's free weight (motorcycle 10, tricycle 50,
   multicab 200, truck 500) at `farmer_weight_fee_per_kg` (P1);
4. the farmer's own handling fee for heavy loads: up to P2 a kg and at most
   P200 an order (capped by MarketSettings), shown before the buyer orders.

Limits: no farther than the farmer's max_delivery_km (and never past
farmer_max_km_cap, 40 km); no heavier than the vehicle carries.
"""
import math
from decimal import ROUND_HALF_UP, Decimal

ZERO = Decimal('0.00')

# BagsakAni Delivery's fare table (deploy/settings), per vehicle.
FARES = {
    'motorcycle': {'base': 75, 'base_km': 2, 'mid': 15, 'mid_cap_km': 7, 'long': 20, 'free_kg': 10, 'max_kg': 25},
    'tricycle': {'base': 100, 'base_km': 2, 'mid': 18, 'mid_cap_km': 7, 'long': 22, 'free_kg': 50, 'max_kg': 150},
    'multicab': {'base': 250, 'base_km': 3, 'mid': 25, 'mid_cap_km': 10, 'long': 30, 'free_kg': 200, 'max_kg': 600},
    'truck': {'base': 500, 'base_km': 3, 'mid': 35, 'mid_cap_km': 10, 'long': 40, 'free_kg': 500, 'max_kg': 3000},
}
ROAD_FACTOR = 1.3  # straight line x 1.3 when there is no road distance


def _q(v):
    return Decimal(str(v)).quantize(Decimal('0.01'), rounding=ROUND_HALF_UP)


def road_km(lat1, lng1, lat2, lng2):
    """Straight-line km x road factor (the same fallback BagsakAni Delivery uses)."""
    if None in (lat1, lng1, lat2, lng2):
        return None
    p1, p2 = math.radians(float(lat1)), math.radians(float(lat2))
    dp = p2 - p1
    dl = math.radians(float(lng2) - float(lng1))
    a = math.sin(dp / 2) ** 2 + math.cos(p1) * math.cos(p2) * math.sin(dl / 2) ** 2
    km = 6371 * 2 * math.asin(math.sqrt(a))
    return round(km * ROAD_FACTOR, 2)


def distance_fare(vehicle, km):
    f = FARES.get(vehicle) or FARES['motorcycle']
    km = max(0.0, float(km))
    fare = f['base']
    if km > f['base_km']:
        fare += (min(km, f['mid_cap_km']) - f['base_km']) * f['mid']
    if km > f['mid_cap_km']:
        fare += (km - f['mid_cap_km']) * f['long']
    return _q(fare)


def quote(seller, vehicle, km, kg, cfg=None):
    """The fee for one farm's goods to one buyer, or a reason it cannot go.

    Returns {'available', 'reason', 'fee', 'breakdown': {...}, 'km', 'kg'}.
    """
    from .models import MarketSettings

    cfg = cfg or MarketSettings.get()
    f = FARES.get(vehicle) or FARES['motorcycle']
    out = {'available': False, 'km': km, 'kg': float(kg or 0), 'vehicle': vehicle, 'fee': None, 'breakdown': {}}
    if km is None:
        out['reason'] = 'no_pin'
        return out
    max_km = min(Decimal(str(seller.max_delivery_km or 0)), Decimal(str(cfg.farmer_max_km_cap)))
    if Decimal(str(km)) > max_km:
        out['reason'] = 'too_far'
        out['max_km'] = float(max_km)
        return out
    kg = Decimal(str(kg or 0))
    if kg > f['max_kg']:
        out['reason'] = 'too_heavy'
        out['max_kg'] = f['max_kg']
        return out
    fare = distance_fare(vehicle, km)
    free_km = Decimal(str(cfg.farmer_return_free_km))
    ret = ZERO
    if Decimal(str(km)) > free_km:
        ret = _q((Decimal(str(km)) - free_km) * Decimal(f['long']) * Decimal(str(cfg.farmer_return_percent)) / 100)
    weight = _q(max(ZERO, kg - f['free_kg']) * Decimal(str(cfg.farmer_weight_fee_per_kg)))
    per_kg = min(Decimal(str(seller.handling_fee_per_kg or 0)), Decimal(str(cfg.farmer_handling_max_per_kg)))
    cap = min(Decimal(str(seller.handling_fee_max or 0)), Decimal(str(cfg.farmer_handling_max)))
    handling = _q(min(kg * per_kg, cap)) if per_kg > 0 and cap > 0 else ZERO
    fee = fare + ret + weight + handling
    out.update(available=True, reason=None, fee=fee,
               breakdown={'distance': fare, 'return_trip': ret, 'weight': weight, 'handling': handling})
    return out
