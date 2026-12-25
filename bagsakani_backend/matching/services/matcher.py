"""
The matcher: explainable, no black box.

    1. Hard filters: same commodity (or an allowed substitute), ready by the
       buyer's date, within reach, never the buyer's own listing, a seller
       who may be matched, within the buyer's price, a unit that converts.
    2. Score each candidate 0-100 with the weights in MarketSettings.
    3. Offer the best farmers, at most max_sellers_per_need at once, one
       offer per farmer, until the quantity is covered.

Every offer carries short plain reasons ("3.2 km away", "Harvested
yesterday") that the buyer and farmer see.
"""
import logging
from dataclasses import dataclass, field
from datetime import timedelta
from decimal import ROUND_HALF_UP, Decimal

from django.db import transaction
from django.db.models import Count, Q
from django.utils import timezone

from market import geo
from market.eligibility import seller_can_be_matched
from market.models import BuyerProfile, MarketSettings, ReliabilityEvent

from ..models import MatchOffer, Need

logger = logging.getLogger(__name__)

TWO = Decimal('0.01')


# ---------------------------------------------------------------------------
# helpers
# ---------------------------------------------------------------------------

def _d(value):
    return None if value is None else Decimal(str(value))


def _norm_unit(unit):
    return (unit or '').strip().lower()


def convert(commodity, quantity, from_unit, to_unit):
    """quantity in from_unit expressed in to_unit, or None when the units do not convert."""
    from_unit, to_unit = _norm_unit(from_unit), _norm_unit(to_unit)
    quantity = Decimal(str(quantity))
    if from_unit == to_unit:
        return quantity
    kg = commodity.to_kg(quantity, from_unit)
    per = commodity.to_kg(Decimal('1'), to_unit)
    if kg is None or not per:
        return None
    return Decimal(str(kg)) / Decimal(str(per))


def _distance_km(lat1, lon1, lat2, lon2):
    from config.geo import straight_line_distance_km

    try:
        d = straight_line_distance_km(_d(lat1), _d(lon1), _d(lat2), _d(lon2))
    except Exception:  # invalid coordinates
        return None
    return None if d is None else Decimal(str(d)).quantize(TWO)


def need_location(need):
    if need.latitude is not None and need.longitude is not None:
        return need.latitude, need.longitude
    profile = BuyerProfile.objects.filter(user=need.buyer).first()
    if profile and profile.latitude is not None and profile.longitude is not None:
        return profile.latitude, profile.longitude
    return None, None


def need_code(need):
    """The need's PSGC code, falling back to the buyer profile's."""
    code = geo.clean(need.psgc_code)
    if code:
        return code
    profile = BuyerProfile.objects.filter(user=need.buyer).only('psgc_code').first()
    return geo.clean(profile.psgc_code) if profile else ''


def is_bulk_need(need, cfg):
    profile = BuyerProfile.objects.filter(user=need.buyer).first()
    if profile is not None and profile.is_bulk_buyer:
        return True
    kg = need.commodity.to_kg(need.quantity, need.unit)
    return kg is not None and Decimal(str(kg)) >= cfg.bulk_min_kg


def scope_rank(scope):
    # Unknown places sit between "same province" and "same region".
    return geo.SCOPES.index(scope) if scope else Decimal('2.5')


def product_location(product):
    if product.latitude is not None and product.longitude is not None:
        return product.latitude, product.longitude
    return product.seller.latitude, product.seller.longitude


def delivery_system_configured():
    try:
        from delivery_link.client import is_configured
    except Exception:  # pragma: no cover
        return False
    return is_configured()


def reach_km(need, seller, cfg):
    """How far this farmer may be from this buyer, or 0 when they cannot meet at all."""
    if need.delivery == Need.Delivery.PICKUP or seller.delivery_enabled:
        reach = cfg.seller_reach_km
        if need.delivery == Need.Delivery.DELIVERY and delivery_system_configured():
            reach = max(reach, cfg.open_rider_reach_km)
        return reach
    return cfg.open_rider_reach_km if delivery_system_configured() else Decimal('0')


def reference_price(commodity):
    """
    The DA reference price per the commodity's default unit, if the prices app
    offers one. Returns a Decimal or None.
    """
    try:
        from prices.services import reference_price as lookup
    except Exception:
        return None
    try:
        ref = lookup(commodity)
    except Exception:
        logger.exception('reference price lookup failed for %s', commodity.pk)
        return None
    if ref is None:
        return None
    if isinstance(ref, (int, float, Decimal, str)):
        return _d(ref)
    get = ref.get if isinstance(ref, dict) else (lambda k, default=None: getattr(ref, k, default))
    for key in ('prevailing', 'average', 'avg', 'max', 'retail_max'):
        value = get(key, None)
        if value is not None:
            return _d(value)
    return None


def seller_reliability(seller, now=None):
    """(0..1, short reason) from the last 90 days of orders and reliability events."""
    from orders.models import Order

    now = now or timezone.now()
    since = now - timedelta(days=90)
    rows = (
        Order.objects.filter(items__seller=seller, created_at__gte=since)
        .values('status').annotate(n=Count('id', distinct=True))
    )
    counts = {r['status']: r['n'] for r in rows}
    done = counts.get(Order.Status.COMPLETED, 0)
    # Only orders the farmer cancelled (or older ones with no reason) count:
    # a buyer cancelling, not paying or not showing up is not the farmer's fault.
    cancelled = (
        Order.objects.filter(items__seller=seller, created_at__gte=since, status=Order.Status.CANCELLED,
                             cancelled_by__in=['', Order.CancelledBy.SELLER])
        .distinct().count()
    )
    # Saying no is allowed (the harvest may be promised elsewhere); not
    # answering, failing a pre-order or a complaint is what counts against.
    # (A cancelled order is already counted above.)
    events = ReliabilityEvent.objects.filter(seller=seller, created_at__gte=since).exclude(
        kind__in=[ReliabilityEvent.Kind.OFFER_DECLINED, ReliabilityEvent.Kind.ORDER_CANCELLED]).count()
    total = done + cancelled + events
    if total == 0:
        return Decimal('0.80'), 'New farmer'
    ratio = Decimal(done) / Decimal(total)
    return ratio.quantize(TWO), f'{int(ratio * 100)}% of orders done'


def seller_is_small_and_quiet(seller, now=None):
    """Fair share: no sale today and fewer than 10 completed orders in 30 days."""
    from orders.models import Order

    now = now or timezone.now()
    today = timezone.localdate(now)
    start = timezone.make_aware(timezone.datetime(today.year, today.month, today.day))
    base = Order.objects.filter(items__seller=seller).exclude(status=Order.Status.CANCELLED)
    if base.filter(created_at__gte=start).exists():
        return False
    recent = base.filter(status=Order.Status.COMPLETED, created_at__gte=now - timedelta(days=30)).distinct().count()
    return recent < 10


def _freshness(product, commodity, now):
    """(0..1, reason)."""
    today = timezone.localdate(now)
    if product.is_preorder:
        when = product.expected_harvest_date
        return Decimal('1'), (f'Harvest expected {when:%b %d}' if when else 'To be harvested for you')
    harvested = getattr(product, 'harvested_at', None) or product.harvest_date
    if harvested is None:
        return Decimal('0.30'), 'Harvest date not given'
    if hasattr(harvested, 'date'):
        harvested = timezone.localdate(harvested) if timezone.is_aware(harvested) else harvested.date()
    days = max(0, (today - harvested).days)
    life_days = max(Decimal('1'), Decimal(commodity.shelf_life_hours) / Decimal('24'))
    score = max(Decimal('0'), Decimal('1') - Decimal(days) / life_days)
    if days == 0:
        text = 'Harvested today'
    elif days == 1:
        text = 'Harvested yesterday'
    else:
        text = f'Harvested {days} days ago'
    return score.quantize(TWO), text


def _expired(product, now):
    expires = getattr(product, 'expires_at', None)
    return expires is not None and expires <= now


def _fmt_qty(q):
    q = Decimal(q).normalize()
    return f'{q:f}'.rstrip('0').rstrip('.') if '.' in f'{q:f}' else f'{q:f}'


# ---------------------------------------------------------------------------
# candidates
# ---------------------------------------------------------------------------

@dataclass
class Candidate:
    product: object
    seller: object
    quantity: Decimal          # product unit
    need_qty: Decimal          # need unit
    unit_price: Decimal
    score: Decimal
    reasons: list = field(default_factory=list)
    is_substitute: bool = False
    distance_km: Decimal | None = None
    scope: str = ''


def _commodity_ids(need):
    ids = [need.commodity_id]
    if need.allow_substitutes:
        ids += list(need.commodity.substitutes.values_list('id', flat=True))
    return ids


def candidate_products(need):
    from products.models import Product
    from products.services.visibility import browsable as publicly_listed

    qs = (
        Product.objects.filter(commodity_id__in=_commodity_ids(need), is_available=True)
        .exclude(seller__user=need.buyer)
        .filter(Q(quantity__gt=0) | Q(is_preorder=True, preorder_quantity__gt=0))
        .select_related('seller', 'seller__user', 'commodity')
    )
    return publicly_listed(qs)


def find_candidates(need, remaining, now=None, cfg=None):
    """Every product that passes the hard filters, scored, best first."""
    now = now or timezone.now()
    cfg = cfg or MarketSettings.get()
    blat, blon = need_location(need)
    bcode = need_code(need)
    bulk = is_bulk_need(need, cfg)
    ref = reference_price(need.commodity)
    weights = {
        'distance': cfg.weight_distance, 'fills_all': cfg.weight_fills_all,
        'reliability': cfg.weight_reliability, 'freshness': cfg.weight_freshness,
        'price': cfg.weight_price, 'fair_share': cfg.weight_fair_share,
    }
    total_weight = Decimal(sum(weights.values()) or 1)
    out = []
    reliability_cache = {}
    geo_cache = {}
    for product in candidate_products(need):
        seller = product.seller
        if not seller_can_be_matched(seller) or _expired(product, now):
            continue
        scode = geo.seller_code(seller, cache=geo_cache)
        if not geo.is_open_municipality(scode, cache=geo_cache):
            continue
        scope = geo.scope_between(bcode, scode, cache=geo_cache) or ''
        # Outside the region only for bulk needs or produce that keeps.
        if scope == 'beyond' and not (
                bulk or product.commodity.shelf_life_hours >= cfg.long_haul_min_shelf_life_hours):
            continue
        if product.variants.filter(is_active=True).exists():
            continue  # options (size/colour) need the buyer to choose; not matched automatically
        commodity = product.commodity
        if product.is_preorder:
            if not product.expected_harvest_date or product.expected_harvest_date > need.needed_by:
                continue
            stock = product.preorder_quantity or Decimal('0')
        else:
            stock = product.quantity
        if stock <= 0:
            continue
        # Align with farm delivery_days when delivery is requested and days are configured.
        days = getattr(seller, 'delivery_days', None) or []
        if need.delivery == Need.Delivery.DELIVERY and days and need.needed_by:
            start_d = max(timezone.localdate(now), product.expected_harvest_date or timezone.localdate(now))
            day_names = {str(d).strip().lower()[:3] for d in days}
            has_day = any(
                (start_d + timedelta(days=off)).strftime('%a').lower()[:3] in day_names
                for off in range((need.needed_by - start_d).days + 1)
            )
            if not has_day:
                continue
        # Quantities in both units.
        remaining_in_product = convert(commodity, remaining, need.unit, product.unit)
        if remaining_in_product is None:
            continue
        offer_qty = min(stock, remaining_in_product).quantize(TWO, rounding=ROUND_HALF_UP)
        if offer_qty <= 0:
            continue
        offer_need_qty = convert(commodity, offer_qty, product.unit, need.unit)
        if offer_need_qty is None:
            continue
        offer_need_qty = min(remaining, offer_need_qty.quantize(TWO, rounding=ROUND_HALF_UP))

        from products.services.pricing import quote
        unit_price = quote(product, None, offer_qty, now=now).unit_price
        if need.max_price is not None:
            # price per need unit = price per product unit * (product units per need unit)
            per_need_unit = convert(commodity, Decimal('1'), need.unit, product.unit)
            price_in_need_unit = None if per_need_unit is None else unit_price * per_need_unit
            if price_in_need_unit is None or price_in_need_unit > need.max_price:
                continue

        plat, plon = product_location(product)
        distance = _distance_km(blat, blon, plat, plon)
        reach = reach_km(need, seller, cfg)
        if reach <= 0:
            continue
        if distance is not None and distance > reach:
            continue

        reasons = [geo.LABELS[scope]] if scope else []
        parts = {}
        if distance is None:
            parts['distance'] = Decimal('0.50')
            reasons.append('Distance not known')
        else:
            parts['distance'] = max(Decimal('0'), Decimal('1') - distance / Decimal(reach))
            reasons.append(f'{distance} km away')
        fill_ratio = min(Decimal('1'), offer_need_qty / remaining) if remaining else Decimal('0')
        parts['fills_all'] = fill_ratio
        if fill_ratio >= 1:
            reasons.append(f'Has all {_fmt_qty(remaining)} {need.unit}')
        else:
            reasons.append(f'Has {_fmt_qty(offer_need_qty)} of {_fmt_qty(remaining)} {need.unit}')
        if seller.pk not in reliability_cache:
            reliability_cache[seller.pk] = seller_reliability(seller, now)
        rel, rel_text = reliability_cache[seller.pk]
        parts['reliability'] = rel
        reasons.append(rel_text)
        fresh, fresh_text = _freshness(product, commodity, now)
        parts['freshness'] = fresh
        reasons.append(fresh_text)
        unit_label = product.unit
        if ref is not None and ref > 0 and _norm_unit(product.unit) == _norm_unit(commodity.default_unit):
            ratio = unit_price / ref
            parts['price'] = Decimal('1') if ratio <= 1 else max(Decimal('0'), Decimal('2') - ratio)
            reasons.append(f'₱{unit_price}/{unit_label} (DA price ₱{ref})')
        else:
            parts['price'] = Decimal('0.50')
            reasons.append(f'₱{unit_price}/{unit_label}')
        small = seller_is_small_and_quiet(seller, now)
        parts['fair_share'] = Decimal('1') if small else Decimal('0')
        if small:
            reasons.append('Small farmer, no sale yet today')
        is_sub = commodity.pk != need.commodity_id
        if is_sub:
            reasons.append(f'Similar product: {commodity.name_en}')

        score = sum(Decimal(weights[k]) * parts[k] for k in weights) * Decimal('100') / total_weight
        out.append(Candidate(
            product=product, seller=seller, quantity=offer_qty, need_qty=offer_need_qty,
            unit_price=unit_price, score=score.quantize(TWO), reasons=reasons,
            is_substitute=is_sub, distance_km=distance, scope=scope,
        ))
    # Look outward: same barangay first, then town, province, region, beyond.
    # Within a ring: best score, the exact product before a substitute, nearest.
    out.sort(key=lambda c: (scope_rank(c.scope), -c.score, c.is_substitute,
                            c.distance_km if c.distance_km is not None else Decimal('9999')))
    return out


# ---------------------------------------------------------------------------
# running a need
# ---------------------------------------------------------------------------

def _notify(user, title, message, event_id, data=None):
    try:
        from notifications.services import NotificationService

        NotificationService.send_notification(
            recipient=user, title=title, message=message, data=data or {}, event_id=event_id,
        )
    except Exception:  # a notification must never break matching
        logger.exception('match notification failed')


def refresh_status(need):
    """Recomputes OPEN / PARTIAL / MATCHED from the offers. Leaves final states alone."""
    if not need.is_live:
        return need
    accepted = sum(
        (o.need_qty for o in need.offers.filter(status=MatchOffer.Status.ACCEPTED)), Decimal('0'))
    covered = need.filled_qty + accepted
    if covered >= need.quantity:
        status = Need.Status.MATCHED
    elif covered > 0:
        status = Need.Status.PARTIAL
    else:
        status = Need.Status.OPEN
    if status != need.status:
        need.status = status
        need.save(update_fields=['status', 'updated_at'])
        if status == Need.Status.MATCHED:
            _notify(need.buyer, 'Found all you need',
                    f'Found all {_fmt_qty(need.quantity)} {need.unit} {need.commodity.name_en}. Tap to order.',
                    f'need-{need.pk}-matched-{need.filled_qty}', {'kind': 'need_matched', 'need_id': str(need.pk)})
    return need


def _expire_offers(need, now):
    for offer in need.offers.filter(status=MatchOffer.Status.OFFERED, respond_by__lte=now):
        offer.status = MatchOffer.Status.EXPIRED
        offer.answered_at = now
        offer.save(update_fields=['status', 'answered_at'])
        ReliabilityEvent.objects.create(seller=offer.seller, kind=ReliabilityEvent.Kind.OFFER_IGNORED,
                                        note=f'offer {offer.pk}')
    for offer in need.offers.filter(status=MatchOffer.Status.ACCEPTED, respond_by__lte=now):
        offer.status = MatchOffer.Status.LAPSED
        offer.save(update_fields=['status'])


def run_for_need(need, now=None):
    """
    Expires stale offers, then offers the remaining quantity to the next best
    farmers. Returns the new offers. Safe to call any time; a need that is not
    live is left alone.
    """
    now = now or timezone.now()
    cfg = MarketSettings.get()
    with transaction.atomic():
        need = Need.objects.select_for_update().get(pk=need.pk)
        if not need.is_live:
            return []
        _expire_offers(need, now)
        if not geo.is_open_municipality(need_code(need)):
            refresh_status(need)
            return []
        if need.choice == Need.Choice.TAKE_PARTIAL:
            return []
        if now >= need.deadline():
            return []
        remaining = need.remaining_qty()
        live_sellers = set(need.offers.filter(status__in=MatchOffer.LIVE_STATUSES).values_list('seller_id', flat=True))
        tried_products = set(need.offers.values_list('product_id', flat=True))
        slots = max(0, cfg.max_sellers_per_need - len(live_sellers))
        created = []
        if remaining > 0 and slots > 0:
            for cand in find_candidates(need, remaining, now, cfg):
                if slots <= 0 or remaining <= 0:
                    break
                if cand.seller.pk in live_sellers or cand.product.pk in tried_products:
                    continue
                need_qty = min(cand.need_qty, remaining)
                offer = MatchOffer.objects.create(
                    need=need, product=cand.product, seller=cand.seller,
                    quantity=cand.quantity, need_qty=need_qty, unit_price=cand.unit_price,
                    score=cand.score, reasons=cand.reasons, is_substitute=cand.is_substitute,
                    distance_km=cand.distance_km, scope=cand.scope,
                    respond_by=now + timedelta(minutes=cfg.offer_response_minutes),
                )
                created.append(offer)
                live_sellers.add(cand.seller.pk)
                remaining -= need_qty
                slots -= 1
        refresh_status(need)

    for offer in created:
        _notify(
            offer.seller.user, 'A buyer needs your harvest',
            f'{_fmt_qty(offer.quantity)} {offer.product.unit} {offer.product.commodity.name_en} '
            f'by {need.needed_by:%b %d}. Tap Yes or No.',
            f'match-offer-{offer.pk}', {'kind': 'match_offer', 'offer_id': str(offer.pk)},
        )
    return created


def run_for_commodity(commodity_id, now=None):
    """A listing changed: try every live need for this commodity, or that allows it as a substitute."""
    from catalog.models import Commodity

    via_sub = Commodity.objects.filter(substitutes__id=commodity_id).values_list('id', flat=True)
    needs = Need.objects.filter(status__in=Need.LIVE_STATUSES).filter(
        Q(commodity_id=commodity_id) | Q(commodity_id__in=list(via_sub), allow_substitutes=True)
    )
    made = []
    for need in needs:
        made += run_for_need(need, now)
    return made


# ---------------------------------------------------------------------------
# farmer answers
# ---------------------------------------------------------------------------

class OfferStateError(Exception):
    pass


def accept_offer(offer, now=None):
    now = now or timezone.now()
    cfg = MarketSettings.get()
    with transaction.atomic():
        offer = MatchOffer.objects.select_for_update(of=('self',)).select_related('need').get(pk=offer.pk)
        if offer.status != MatchOffer.Status.OFFERED:
            raise OfferStateError('This request is no longer waiting for your answer.')
        if offer.respond_by <= now:
            raise OfferStateError('The time to answer has passed.')
        offer.status = MatchOffer.Status.ACCEPTED
        offer.answered_at = now
        # The buyer now has this long to confirm.
        offer.respond_by = now + timedelta(hours=cfg.hold_max_hours)
        offer.save(update_fields=['status', 'answered_at', 'respond_by'])
        refresh_status(offer.need)
    _notify(offer.need.buyer, 'A farmer said yes',
            f'{offer.seller.shop_name} has {_fmt_qty(offer.need_qty)} {offer.need.unit} '
            f'{offer.product.commodity.name_en} for you.',
            f'match-accepted-{offer.pk}', {'kind': 'offer_accepted', 'need_id': str(offer.need_id)})
    return offer


def decline_offer(offer, reason='', now=None):
    now = now or timezone.now()
    with transaction.atomic():
        offer = MatchOffer.objects.select_for_update().get(pk=offer.pk)
        if offer.status != MatchOffer.Status.OFFERED:
            raise OfferStateError('This request is no longer waiting for your answer.')
        offer.status = MatchOffer.Status.DECLINED
        offer.answered_at = now
        offer.decline_reason = (reason or '')[:255]
        offer.save(update_fields=['status', 'answered_at', 'decline_reason'])
        ReliabilityEvent.objects.create(seller=offer.seller, kind=ReliabilityEvent.Kind.OFFER_DECLINED,
                                        note=f'offer {offer.pk}')
    run_for_need(offer.need, now)
    return offer
