"""
Storing fetched prices and answering "what is the price of X where I am?".

The answer is always the most local price that was actually published:
city/municipality -> province -> region -> Philippines. It names the level,
the publisher and the date, so a regional price is never shown as a town
price. Nothing is averaged across areas, interpolated or estimated, except
the clearly-labelled suggested farm price when PSA has no recent farmgate.
"""
from datetime import timedelta
from decimal import ROUND_HALF_UP, Decimal
from statistics import median

from django.conf import settings
from django.db import transaction
from django.utils import timezone

from .areas import Area, find_place, find_province, normalise
from .matching import alias_index, alias_rank, match
from .models import Level, PriceCeiling, PriceObservation, PriceType, Source
from .regions import REGION_LABELS, da_label_for_region

CENT = Decimal('0.01')
LEVELS = (Level.MUNICIPALITY, Level.PROVINCE, Level.REGION, Level.NATIONAL)
LEVEL_WORDS = {Level.MUNICIPALITY: 'town', Level.PROVINCE: 'provincial', Level.REGION: 'regional',
               Level.NATIONAL: 'national'}
PRICE_TYPE_OF = {Source.DA: PriceType.RETAIL, Source.PSA_FARMGATE: PriceType.FARMGATE}


# ── Storing ────────────────────────────────────────────────────────────────

def _codes(row, region_code):
    """(level, region, province, municipality) for a parsed row, or None if its place can't be coded."""
    if 'region_code' in row:  # PSA rows arrive coded
        return row['level'], row['region_code'], row['province_code'], row['municipality_code']
    level = row.get('level') or Level.REGION
    if level == Level.REGION:
        return level, region_code, '', ''
    if level == Level.PROVINCE:
        province = find_province(row.get('area', ''), region_code)
        return (level, region_code, province, '') if province else None
    if level == Level.MUNICIPALITY:
        town = find_place(row.get('area', ''), region_code=region_code)
        return (level, region_code, town.province_code, town.municipality_code) if town else None
    return None


_UPDATED = ('source', 'price_type', 'commodity', 'level', 'region_code', 'province_code', 'municipality_code',
            'price_low', 'price_high', 'prevailing', 'unit', 'source_url', 'fetched_at')


@transaction.atomic
def store_rows(feed, source, report_date, rows, source_url='', region_code=''):
    """
    Upserts one observation per report line (a re-run updates, never
    duplicates). Rows may carry their own 'date' (PSA tables span months);
    otherwise report_date is used. Returns (stored, matched, skipped).
    """
    index = alias_index()
    price_type = PRICE_TYPE_OF.get(source, PriceType.RETAIL)
    objects, skipped = {}, 0
    for row in rows:
        codes = _codes(row, region_code)
        if codes is None:
            skipped += 1
            continue
        level, region, province, municipality = codes
        commodity_id, _ = match(source, row['raw_name'], index)
        obs = PriceObservation(
            feed=feed, date=row.get('date') or report_date, market=row['market'][:120],
            raw_name=row['raw_name'][:300], source=source, price_type=price_type, commodity_id=commodity_id,
            level=level, region_code=region, province_code=province, municipality_code=municipality,
            price_low=row.get('price_low'), price_high=row.get('price_high'), prevailing=row.get('prevailing'),
            unit=row.get('unit', 'kg'), source_url=source_url[:500],
        )
        objects[(obs.feed, obs.date, obs.market, obs.raw_name)] = obs
    PriceObservation.objects.bulk_create(
        list(objects.values()), batch_size=500, update_conflicts=True,
        unique_fields=('feed', 'date', 'market', 'raw_name'), update_fields=_UPDATED,
    )
    matched = sum(o.commodity_id is not None for o in objects.values())
    return len(objects), matched, skipped


def record_local_report(commodity, area, report_date, unit, officer, prevailing=None, low=None, high=None,
                        price_type=PriceType.RETAIL, market=''):
    """
    Hook for the MAO/PAO portal: one municipal (or provincial) market report
    line typed in by an agriculture officer. `area` is an Area for a town or,
    without municipality_code, a province. The portal owns who may call this.
    """
    if prevailing is None and low is None and high is None:
        raise ValueError('A report needs at least one price.')
    if not (area.municipality_code or area.province_code):
        raise ValueError('A local report is for a town or a province.')
    level = Level.MUNICIPALITY if area.municipality_code else Level.PROVINCE
    place = area.municipality_name if area.municipality_code else area.province_name
    obs, _ = PriceObservation.objects.update_or_create(
        feed=f'mao:{area.municipality_code or area.province_code}',
        date=report_date,
        market=(market or place)[:120],
        raw_name=f'{commodity.code} ({price_type.lower()})',
        defaults={
            'source': Source.LOCAL_MAO, 'price_type': price_type, 'commodity': commodity, 'level': level,
            'region_code': area.region_code, 'province_code': area.province_code,
            'municipality_code': area.municipality_code, 'prevailing': prevailing,
            'price_low': low, 'price_high': high, 'unit': unit, 'entered_by': officer,
        },
    )
    return obs


def relink_observations():
    """Re-runs matching on every fetched row, e.g. after editing price_aliases."""
    index = alias_index()
    changed = 0
    for obs in PriceObservation.objects.filter(source__in=(Source.DA, Source.PSA_FARMGATE)).iterator():
        commodity_id, _ = match(obs.source, obs.raw_name, index)
        if commodity_id != obs.commodity_id:
            PriceObservation.objects.filter(pk=obs.pk).update(commodity_id=commodity_id)
            changed += 1
    return changed


# ── Reading prices ─────────────────────────────────────────────────────────

def _max_age(price_type):
    if price_type == PriceType.FARMGATE:
        return settings.PRICES_FARMGATE_MAX_AGE_DAYS
    return settings.PRICES_RETAIL_MAX_AGE_DAYS


_LEVEL_FIELD = {Level.MUNICIPALITY: 'municipality_code', Level.PROVINCE: 'province_code',
                Level.REGION: 'region_code'}


def _level_filter(level, area):
    """Filter kwargs for this level and place; None when the place has no code at that level."""
    if level == Level.NATIONAL:
        return {}
    code = getattr(area, _LEVEL_FIELD[level], '') if area else ''
    return {_LEVEL_FIELD[level]: code} if code else None


_SOURCE_ORDER = {Source.LOCAL_MAO: 0, Source.DA: 1, Source.PSA_FARMGATE: 2}


def _latest_block(commodity, price_type, level, area):
    """Rows of one report (feed + date) at one level for this place; [] if none."""
    where = _level_filter(level, area)
    if where is None:
        return []
    qs = (PriceObservation.objects.filter(commodity=commodity, price_type=price_type, level=level, **where)
          .exclude(prevailing=0).exclude(price_high=0))  # PSA writes 0.00 for "no data"
    newest = qs.order_by('-date').values_list('date', flat=True).first()
    if newest is None:
        return []
    block = list(qs.filter(date=newest))
    feed = sorted(block, key=lambda o: (_SOURCE_ORDER.get(o.source, 9), o.feed))[0].feed
    # One area per answer: a province block may hold several provinces only if the place had no code.
    first = sorted(block, key=lambda o: (o.feed != feed, o.market))[0]
    return [o for o in block if o.feed == feed and o.market == first.market]


def _publisher(obs):
    if obs.source == Source.LOCAL_MAO:
        office = 'MAO' if obs.level == Level.MUNICIPALITY else 'PAO'
        return f'{obs.market} {office}'
    if obs.source == Source.PSA_FARMGATE:
        return 'PSA farmgate'
    return da_label_for_region(obs.region_code)


def _area_code(obs):
    field = _LEVEL_FIELD.get(obs.level)
    return (getattr(obs, field) or None) if field else None


def _area_name(obs):
    if obs.level == Level.NATIONAL:
        return 'Philippines'
    if obs.level == Level.REGION:
        return REGION_LABELS.get(obs.region_code, obs.market)
    return obs.market


def _label(publisher, area_name, level, when, monthly):
    when_text = f'{when:%b %Y}' if monthly else f'{when:%b} {when.day}'
    if area_name and area_name.lower() not in publisher.lower():
        return f'{publisher}, {area_name} ({LEVEL_WORDS[level]}), {when_text}'
    return f'{publisher}, {LEVEL_WORDS[level]}, {when_text}'


def _summarise(commodity, block):
    """
    {low, high, prevailing, unit, date, level, label, ...} from one report.
    low/high are the lowest/highest prices published that day; prevailing is
    the published price of the preferred line, never an average we made up.
    """
    if not block:
        return None
    primary = sorted(block, key=lambda o: (alias_rank(commodity, o.source, o.raw_name), o.raw_name))[0]
    block = [o for o in block if o.unit == primary.unit]
    lows = [v for o in block for v in (o.price_low, o.prevailing) if v is not None]
    highs = [v for o in block for v in (o.price_high, o.prevailing) if v is not None]
    publisher = _publisher(primary)
    area_name = _area_name(primary)
    monthly = primary.source == Source.PSA_FARMGATE
    return {
        'level': primary.level,
        'area_code': _area_code(primary),
        'area': area_name,
        'source': primary.source,
        'feed': primary.feed,
        'publisher': publisher,
        'label': _label(publisher, area_name, primary.level, primary.date, monthly),
        'low': min(lows) if lows else None,
        'high': max(highs) if highs else None,
        'prevailing': primary.prevailing,
        'unit': primary.unit,
        'date': primary.date,
        'market': primary.market,
        'source_url': primary.source_url or None,
        'stale': (timezone.localdate() - primary.date).days > _max_age(primary.price_type),
    }


def local_price(commodity, price_type, area):
    """
    The most local published price of this type for `area` (an Area or None):
    the most local level with a recent report, else the most local level with
    any report (marked stale). None when nothing was published.
    """
    found = []
    for level in LEVELS:
        if price_type == PriceType.RETAIL and level == Level.NATIONAL:
            continue  # no source publishes a national retail price; NCR is a region
        summary = _summarise(commodity, _latest_block(commodity, price_type, level, area))
        if summary is None:
            continue
        if not summary['stale']:
            return summary
        found.append(summary)
    return found[0] if found else None


def regional_retail(commodity):
    """The latest DA price of every region that has one (for a caller with no location)."""
    codes = (PriceObservation.objects
             .filter(commodity=commodity, price_type=PriceType.RETAIL, level=Level.REGION)
             .values_list('region_code', flat=True).distinct())
    out = []
    for code in sorted(set(codes)):
        summary = _summarise(commodity, _latest_block(commodity, PriceType.RETAIL, Level.REGION,
                                                      Area(region_code=code)))
        if summary:
            out.append(summary)
    return out


def marketplace_price(commodity, area):
    """
    Median price of this commodity in BagsakAni orders completed in the last
    PRICES_MARKETPLACE_DAYS days in the buyer's town, in the commodity's
    default unit. None below PRICES_MARKETPLACE_MIN_ORDERS orders.
    """
    if area is None or not area.municipality_code:
        return None
    from orders.models import Order, OrderItem

    since = timezone.now() - timedelta(days=settings.PRICES_MARKETPLACE_DAYS)
    items = (OrderItem.objects
             .filter(order__status=Order.Status.COMPLETED, order__completed_at__gte=since,
                     product__commodity=commodity, unit=commodity.default_unit)
             .values_list('order_id', 'price', 'product__municipality', 'product__city', 'product__province'))
    town = normalise(area.municipality_name)
    province = normalise(area.province_name)
    prices, orders = [], set()
    for order_id, price, municipality, city, product_province in items:
        if normalise(municipality or city) != town:
            continue
        if province and product_province and normalise(product_province) != province:
            continue
        prices.append(price)
        orders.add(order_id)
    if len(orders) < settings.PRICES_MARKETPLACE_MIN_ORDERS:
        return None
    days = settings.PRICES_MARKETPLACE_DAYS
    return {
        'level': Level.MUNICIPALITY,
        'area_code': area.municipality_code,
        'area': area.municipality_name,
        'source': Source.MARKETPLACE,
        'feed': 'marketplace',
        'publisher': 'BagsakAni sales',
        'label': f'BagsakAni sales in {area.municipality_name}, last {days} days ({len(orders)} orders)',
        'low': min(prices),
        'high': max(prices),
        'prevailing': Decimal(median(prices)).quantize(CENT, ROUND_HALF_UP),
        'unit': commodity.default_unit,
        'date': timezone.localdate(),
        'market': area.municipality_name,
        'source_url': None,
        'stale': False,
        'orders': len(orders),
    }


def active_ceiling(commodity, area=None, on=None):
    """
    The strictest SRP / price freeze in force for this place: a national one
    or one declared for its region, province or town.
    """
    on = on or timezone.localdate()
    codes = {''}
    if area is not None:
        codes |= {c for c in (area.region_code, area.province_code, area.municipality_code) if c}
    best = None
    for ceiling in PriceCeiling.objects.filter(commodity=commodity, valid_from__lte=on, area_code__in=codes):
        if ceiling.valid_to and ceiling.valid_to < on:
            continue
        if best is None or ceiling.max_price < best.max_price:
            best = ceiling
    return best


def _mid(d):
    """The published prevailing price, else the middle of low-high."""
    if not d:
        return None
    if d.get('prevailing') is not None:
        return Decimal(d['prevailing'])
    if d.get('low') is not None and d.get('high') is not None:
        return (Decimal(d['low']) + Decimal(d['high'])) / 2
    return None


def suggested_farm_price(commodity, retail, gate, ceiling=None, cfg=None):
    """
    The price guide for a farmer (owner 2026-12-09):

        suggested = farmgate + 40% of (market price - farmgate)

    Traders pay the farmer the farmgate price; the market sells at the retail
    price. Selling direct, the farmer and the buyer split the gap: the farmer
    earns much more than from a trader, the buyer still pays less than the
    market. Never above an SRP / price freeze. All in pesos for the app:
    farmgate, market, price, you_keep (after the BagsakAni fee), buyer_saves.
    """
    from market.models import MarketSettings

    cfg = cfg or MarketSettings.get()
    market = _mid(retail) if retail and not retail['stale'] else None
    farmgate = _mid(gate) if gate and not gate['stale'] else None
    unit = (gate or {}).get('unit') or (retail or {}).get('unit')
    basis = 'psa_farmgate'
    if farmgate is None and market is not None:
        share = settings.PRICES_FARMGATE_SHARE_OF_RETAIL.get(commodity.group)
        if share:
            farmgate = market * Decimal(str(share))
            basis = f'da_retail_share:{share}'
    if farmgate is None:
        return None
    if market is not None and gate and retail and gate.get('unit') != retail.get('unit'):
        market = None  # different units: no gap to split
    if market is not None:
        unit = retail['unit']
        gap = max(Decimal('0'), market - farmgate)
        price = farmgate + gap * Decimal(cfg.price_guide_gap_percent) / 100
        basis = f'{basis}+gap:{cfg.price_guide_gap_percent.normalize():f}'
    else:
        price = farmgate
    capped = False
    if ceiling is not None and ceiling.unit == unit and price > ceiling.max_price:
        price, capped = Decimal(ceiling.max_price), True
    price = price.quantize(CENT, ROUND_HALF_UP)
    farmgate = farmgate.quantize(CENT, ROUND_HALF_UP)
    fee = (price * Decimal(cfg.seller_commission_percent) / 100).quantize(CENT, ROUND_HALF_UP)
    keep = price - fee
    out = {
        # low/high kept for older apps that show a range.
        'low': price, 'high': price, 'price': price, 'unit': unit, 'basis': basis,
        'farmgate': farmgate,
        'market': market.quantize(CENT, ROUND_HALF_UP) if market is not None else None,
        'fee': fee, 'you_keep': keep,
        'more_than_trader': (keep - farmgate).quantize(CENT, ROUND_HALF_UP),
        'buyer_saves': (market - price).quantize(CENT, ROUND_HALF_UP) if market is not None else None,
        'capped_by_srp': capped,
    }
    words = [f'Traders pay about ₱{farmgate}/{unit}']
    if market is not None:
        words.append(f'the market sells at ₱{out["market"]}')
    words.append(f'Suggested: ₱{price}/{unit}. You keep ₱{keep} after the {cfg.seller_commission_percent.normalize():f}% fee')
    if out['buyer_saves'] is not None and out['buyer_saves'] > 0:
        words.append(f'buyers save ₱{out["buyer_saves"]}')
    head, tail = (words[:2], words[2:]) if market is not None else (words[:1], words[1:])
    out['label'] = '; '.join(head) + '. ' + ', '.join(tail) + '.'
    return out


def _money(d):
    if d is None:
        return None
    out = dict(d)
    for key in ('low', 'high', 'prevailing', 'price', 'farmgate', 'market', 'fee', 'you_keep',
                'more_than_trader', 'buyer_saves'):
        if out.get(key) is not None:
            out[key] = str(out[key])
    if out.get('date') is not None:
        out['date'] = out['date'].isoformat()
    return out


def _ceiling_dict(ceiling):
    if ceiling is None:
        return None
    return {
        'kind': ceiling.kind,
        'max': str(ceiling.max_price),
        'unit': ceiling.unit,
        'area_code': ceiling.area_code or None,
        'area': ceiling.area_name or ('Philippines' if not ceiling.area_code else None),
        'valid_to': ceiling.valid_to.isoformat() if ceiling.valid_to else None,
        'source_note': ceiling.source_note,
    }


_MISS = object()


def _area_key(area):
    if area is None:
        return '-'
    return f"{getattr(area, 'municipality_code', '') or ''}.{getattr(area, 'province_code', '') or ''}." \
           f"{getattr(area, 'region_code', '') or ''}"


def cached_local_price(commodity, price_type, area):
    """local_price() shared across requests for PRICES_CACHE_SECONDS: product
    lists call it for every card (≈2 queries each), and DA/PSA publish at most
    twice a day. 0 seconds = no cache (tests)."""
    from django.core.cache import cache

    ttl = getattr(settings, 'PRICES_CACHE_SECONDS', 0)
    if not ttl:
        return local_price(commodity, price_type, area)
    key = f'price:{commodity.pk}:{price_type}:{_area_key(area)}'
    hit = cache.get(key, _MISS)
    if hit is not _MISS:
        return hit
    value = local_price(commodity, price_type, area)
    cache.set(key, value, ttl)
    return value


def price_summary(commodity, area=None):
    retail = local_price(commodity, PriceType.RETAIL, area)
    gate = local_price(commodity, PriceType.FARMGATE, area)
    ceiling = active_ceiling(commodity, area)
    out = {
        'commodity': commodity.code,
        'area': area.as_dict() if area else None,
        'retail': _money(retail),
        'farmgate': _money(gate),
        'marketplace': _money(marketplace_price(commodity, area)),
        'suggested_farm_price': _money(suggested_farm_price(commodity, retail, gate, ceiling)),
        'ceiling': _ceiling_dict(ceiling),
        'stale': retail is None or retail['stale'],
    }
    if area is None:
        out['regional_retail'] = [_money(r) for r in regional_retail(commodity)]
    return out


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


def check_listing_price(commodity, price, unit, area=None):
    """
    {'ceiling_exceeded', 'ceiling_message', 'warning', 'da_high', 'da_unit',
     'da_date', 'reference', 'suggested_farm_price'} for a listing in `area`.
    Only a ceiling / price freeze refuses a price; the market comparison warns,
    and only against a recent price published for the listing's own area.
    """
    result = {'ceiling_exceeded': False, 'ceiling_message': '', 'warning': None, 'da_high': None,
              'da_unit': None, 'da_date': None, 'reference': None, 'suggested_farm_price': None}
    ceiling = active_ceiling(commodity, area)
    if ceiling is not None:
        restated = per_reference_unit(commodity, price, unit, ceiling.unit)
        if restated is not None and restated > ceiling.max_price:
            label = 'price freeze' if ceiling.kind == PriceCeiling.Kind.PRICE_FREEZE else 'maximum price'
            where = f' in {ceiling.area_name}' if ceiling.area_name else ''
            result['ceiling_exceeded'] = True
            result['ceiling_message'] = (
                f'The {label} for {commodity.name_en}{where} is ₱{ceiling.max_price}/{ceiling.unit} '
                f'({ceiling.source_note}). Lower your price.'
            )
            return result

    retail = local_price(commodity, PriceType.RETAIL, area) if area else None
    gate = local_price(commodity, PriceType.FARMGATE, area)
    result['suggested_farm_price'] = _money(suggested_farm_price(commodity, retail, gate, ceiling))
    if retail is None or retail['stale'] or retail['high'] is None:
        return result
    result.update({'da_high': str(retail['high']), 'da_unit': retail['unit'],
                   'da_date': retail['date'].isoformat(), 'reference': retail['label']})
    restated = per_reference_unit(commodity, price, unit, retail['unit'])
    if restated is None:
        return result
    limit = retail['high'] * (1 + Decimal(settings.PRICE_WARNING_ABOVE_DA_PERCENT) / 100)
    if restated > limit:
        over = ((restated / retail['high'] - 1) * 100).quantize(Decimal('1'))
        result['warning'] = (
            f"Your price is {over}% above the highest market price "
            f"(₱{retail['high']}/{retail['unit']}, {retail['label']}). Buyers may skip it."
        )
    return result


def check_category_median_price(category, price, unit, municipality='', province='', exclude_id=None):
    """Compare a listing's price against active peer listings in the same Category + Town/Province.

    Used when a product is custom/unlisted or has no DA/PSA PriceObservation.
    Requires at least 3 peer listings so thin categories never false-trigger.
    Flags >30% above the local category median.
    """
    from statistics import median as calc_median
    from products.models import Product

    if category is None or price is None or not unit:
        return None
    price = Decimal(str(price))
    base = Product.objects.filter(is_available=True, category=category, unit=unit)
    if exclude_id is not None:
        base = base.exclude(pk=exclude_id)

    scope = ''
    prices = []
    if municipality:
        m_prices = list(base.filter(municipality__iexact=municipality).values_list('price', flat=True))
        if len(m_prices) >= 3:
            prices, scope = m_prices, municipality
    if not prices and province:
        p_prices = list(base.filter(province__iexact=province).values_list('price', flat=True))
        if len(p_prices) >= 3:
            prices, scope = p_prices, province
    if len(prices) < 3:
        return None

    med = Decimal(str(calc_median(prices))).quantize(CENT, ROUND_HALF_UP)
    if med <= 0:
        return None
    outlier = price > (med * Decimal('1.30'))
    out = {'outlier': outlier, 'median': str(med), 'peer_count': len(prices), 'scope': scope}
    if outlier:
        over = ((price / med - 1) * 100).quantize(Decimal('1'))
        out['pct_above'] = int(over)
        out['warning'] = (
            f"Your price is {over}% above the {scope} {category.name} median "
            f"(₱{med}/{unit} across {len(prices)} listings)."
        )
    return out
