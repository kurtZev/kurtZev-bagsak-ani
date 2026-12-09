"""Storing fetched prices and answering "what is the price of X?"."""
from datetime import timedelta
from decimal import ROUND_HALF_UP, Decimal

from django.conf import settings
from django.db import transaction
from django.db.models import Q
from django.utils import timezone

from .matching import alias_index, alias_rank, match
from .models import PriceCeiling, PriceObservation, Source

CENT = Decimal('0.01')


@transaction.atomic
def store_rows(source, report_date, rows, source_url=''):
    """
    Upserts one observation per report line. Rows may carry their own 'date'
    (PSA tables span months); otherwise report_date is used.
    Returns (stored, matched).
    """
    index = alias_index()
    stored = matched = 0
    for row in rows:
        commodity_id, _ = match(source, row['raw_name'], index)
        PriceObservation.objects.update_or_create(
            source=source,
            date=row.get('date') or report_date,
            market=row['market'][:120],
            raw_name=row['raw_name'][:300],
            defaults={
                'commodity_id': commodity_id,
                'region': row.get('region', '')[:60],
                'price_low': row.get('price_low'),
                'price_high': row.get('price_high'),
                'prevailing': row.get('prevailing'),
                'unit': row.get('unit', 'kg'),
                'source_url': source_url[:500],
            },
        )
        stored += 1
        matched += commodity_id is not None
    return stored, matched


def relink_observations():
    """Re-runs matching on every stored row, e.g. after editing price_aliases."""
    index = alias_index()
    changed = 0
    for obs in PriceObservation.objects.exclude(source=Source.MARKETPLACE).iterator():
        commodity_id, _ = match(obs.source, obs.raw_name, index)
        if commodity_id != obs.commodity_id:
            PriceObservation.objects.filter(pk=obs.pk).update(commodity_id=commodity_id)
            changed += 1
    return changed


# ── Reading prices ─────────────────────────────────────────────────────────

def _latest_block(commodity, source):
    """Every observation of `source` for `commodity` on its most recent date."""
    latest = (PriceObservation.objects.filter(commodity=commodity, source=source, prevailing__isnull=False)
              .order_by('-date').values_list('date', flat=True).first())
    if latest is None:
        return []
    return list(PriceObservation.objects.filter(
        commodity=commodity, source=source, date=latest, prevailing__isnull=False))


def _summarise(commodity, source, block, prefer_market=None):
    """
    {low, high, prevailing, unit, date, source, market} from one report date.
    low/high are the lowest/highest prices published that day; prevailing is
    the published price of the preferred line, never an average we made up.
    """
    if not block:
        return None
    unit = block[0].unit
    block = [o for o in block if o.unit == unit]
    lows = [o.price_low if o.price_low is not None else o.prevailing for o in block]
    highs = [o.price_high if o.price_high is not None else o.prevailing for o in block]

    def preference(o):
        market_first = 0 if (prefer_market and o.market == prefer_market) else 1
        return (market_first, alias_rank(commodity, source, o.raw_name), o.raw_name)

    primary = sorted(block, key=preference)[0]
    return {
        'low': min(lows),
        'high': max(highs),
        'prevailing': primary.prevailing,
        'unit': unit,
        'date': primary.date,
        'source': source,
        'market': primary.market if len({o.market for o in block}) == 1 else f'{primary.market} and nearby',
    }


def da_retail(commodity):
    """
    Western Visayas DA prices when they are as recent as the national ones
    (within PRICES_STALE_DAYS); otherwise the national (NCR) Daily Price Index.
    """
    r6 = _summarise(commodity, Source.DA_R6, _latest_block(commodity, Source.DA_R6))
    national = _summarise(commodity, Source.DA_NATIONAL, _latest_block(commodity, Source.DA_NATIONAL))
    if r6 and (national is None or (national['date'] - r6['date']).days <= settings.PRICES_STALE_DAYS):
        return r6
    return national or r6


def farmgate(commodity):
    return _summarise(commodity, Source.PSA_FARMGATE, _latest_block(commodity, Source.PSA_FARMGATE),
                      prefer_market='Western Visayas')


def active_ceiling(commodity, areas=(), on=None):
    on = on or timezone.localdate()
    wanted = {a.strip().lower() for a in areas if a and a.strip()}
    best = None
    for ceiling in PriceCeiling.objects.filter(
            Q(valid_to__isnull=True) | Q(valid_to__gte=on), commodity=commodity, valid_from__lte=on):
        # An area-specific ceiling applies only where the listing is.
        if ceiling.area and ceiling.area.strip().lower() not in wanted:
            continue
        if best is None or ceiling.max_price < best.max_price:
            best = ceiling
    return best


def suggested_farm_price(commodity, retail, gate):
    today = timezone.localdate()
    if gate and (today - gate['date']).days <= settings.PRICES_FARMGATE_MAX_AGE_DAYS:
        return {'low': gate['low'], 'high': gate['high'], 'unit': gate['unit'],
                'basis': f"psa_farmgate:{gate['date']:%Y-%m}"}
    share = settings.PRICES_FARMGATE_SHARE_OF_RETAIL.get(commodity.group)
    if retail and share:
        share = Decimal(str(share))
        return {
            'low': (retail['low'] * share).quantize(CENT, ROUND_HALF_UP),
            'high': (retail['high'] * share).quantize(CENT, ROUND_HALF_UP),
            'unit': retail['unit'],
            'basis': f"da_retail_share:{share}",
        }
    return None


def _money(d):
    if d is None:
        return None
    out = dict(d)
    for key in ('low', 'high', 'prevailing'):
        if key in out and out[key] is not None:
            out[key] = str(out[key])
    if 'date' in out and out['date'] is not None:
        out['date'] = out['date'].isoformat()
    return out


def price_summary(commodity, areas=()):
    retail = da_retail(commodity)
    gate = farmgate(commodity)
    ceiling = active_ceiling(commodity, areas)
    stale = retail is None or (timezone.localdate() - retail['date']).days > settings.PRICES_STALE_DAYS
    return {
        'commodity': commodity.code,
        'da_retail': _money(retail),
        'farmgate': _money(gate),
        'suggested_farm_price': _money(suggested_farm_price(commodity, retail, gate)),
        'ceiling': None if ceiling is None else {
            'kind': ceiling.kind,
            'max': str(ceiling.max_price),
            'unit': ceiling.unit,
            'valid_to': ceiling.valid_to.isoformat() if ceiling.valid_to else None,
        },
        'stale': stale,
    }


# ── Checking a listing's price ─────────────────────────────────────────────

PIECES_PER_UNIT = {'tray': 30, 'dozen': 12, 'piece': 1}


def per_reference_unit(commodity, price, listing_unit, ref_unit):
    """The listing price restated per ref_unit, or None when the units don't convert."""
    if listing_unit == ref_unit:
        return Decimal(price)
    if ref_unit == 'kg':
        per = (commodity.unit_kg or {}).get(listing_unit)
        return None if not per else Decimal(price) / Decimal(str(per))
    if ref_unit == 'piece' and listing_unit in PIECES_PER_UNIT:
        return Decimal(price) / PIECES_PER_UNIT[listing_unit]
    return None


def check_listing_price(commodity, price, unit, areas=()):
    """
    {'ceiling_exceeded', 'ceiling_message', 'warning', 'da_high', 'da_unit',
     'da_date', 'suggested_farm_price'} for a listing price.
    Only a ceiling / price freeze refuses a price; the DA comparison warns.
    """
    result = {'ceiling_exceeded': False, 'ceiling_message': '', 'warning': None,
              'da_high': None, 'da_unit': None, 'da_date': None, 'suggested_farm_price': None}
    ceiling = active_ceiling(commodity, areas)
    if ceiling is not None:
        restated = per_reference_unit(commodity, price, unit, ceiling.unit)
        if restated is not None and restated > ceiling.max_price:
            label = 'price freeze' if ceiling.kind == PriceCeiling.Kind.PRICE_FREEZE else 'maximum price'
            result['ceiling_exceeded'] = True
            result['ceiling_message'] = (
                f'The {label} for {commodity.name_en} is ₱{ceiling.max_price}/{ceiling.unit} '
                f'({ceiling.source_note}). Lower your price.'
            )
            return result

    retail = da_retail(commodity)
    gate = farmgate(commodity)
    suggestion = suggested_farm_price(commodity, retail, gate)
    result['suggested_farm_price'] = _money(suggestion)
    if retail is None:
        return result
    result.update({'da_high': str(retail['high']), 'da_unit': retail['unit'], 'da_date': retail['date'].isoformat()})
    restated = per_reference_unit(commodity, price, unit, retail['unit'])
    if restated is None:
        return result
    limit = retail['high'] * (1 + Decimal(settings.PRICE_WARNING_ABOVE_DA_PERCENT) / 100)
    if restated > limit:
        over = ((restated / retail['high'] - 1) * 100).quantize(Decimal('1'))
        result['warning'] = (
            f"Your price is {over}% above the highest DA market price "
            f"(₱{retail['high']}/{retail['unit']} on {retail['date']:%b %d}). Buyers may skip it."
        )
    return result
