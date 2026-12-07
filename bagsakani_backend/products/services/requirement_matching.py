"""
Buyer requirement matching for the location-first newsfeed.

A buyer may state what they need on a feed request:

    ?feed=true&need=tomato&need_quantity=50&need_unit=kg
              &need_max_price=60&need_by=2026-12-10&need_min_freshness=70

``recommendation_engine.rank_newsfeed_products`` evaluates every product that
the existing location and filter logic already selected, and uses the result
*inside* each distance tier. It never adds a product to the feed and never
moves one across a distance tier.

Each product gets one of three results:

    CONFIRMED  every stated requirement is met by data the product carries
    PARTIAL    it is the wanted item, but another requirement is unmet
    ''         not the wanted item (general discovery)

Missing product data is never read as a match: an unscanned product does not
meet a freshness requirement, and a pre-order without a harvest date does not
meet a deadline.

Quality grade is NOT supported: listings carry no grade. ``need_min_freshness``
is the AI visual freshness score of the listing photo and nothing more -- it
is never used as a stand-in for a grade. A request that asks for a quality
grade (``need_quality`` / ``need_grade``) is refused, so no product can be
reported as a confirmed match for a grade nobody recorded.

Requirements are read from the request only. Nothing is stored, and nothing
about them is shown to sellers.
"""

from dataclasses import dataclass
from datetime import date
from decimal import Decimal, InvalidOperation

from django.utils import timezone
from django.utils.dateparse import parse_date
from rest_framework.exceptions import ValidationError

from products.services.pricing import quote

CONFIRMED = 'CONFIRMED'
PARTIAL = 'PARTIAL'
NO_MATCH = ''

# Sort position inside a distance tier. Lower sorts first.
MATCH_SORT = {CONFIRMED: 0, PARTIAL: 1, NO_MATCH: 2}

ITEM = 'ITEM'
AVAILABILITY = 'AVAILABILITY'
QUANTITY = 'QUANTITY'
UNIT = 'UNIT'
PRICE = 'PRICE'
DATE = 'DATE'
FRESHNESS = 'FRESHNESS'

# Spellings of the same unit. Different units are never converted.
_UNIT_ALIASES = {
    'kilo': 'kg', 'kilos': 'kg', 'kilogram': 'kg', 'kilograms': 'kg', 'kgs': 'kg',
    'gram': 'g', 'grams': 'g',
    'piece': 'pc', 'pieces': 'pc', 'pcs': 'pc',
    'sacks': 'sack', 'bundles': 'bundle', 'boxes': 'box', 'trays': 'tray',
}


def _normalize_unit(unit) -> str:
    unit = (unit or '').strip().lower().rstrip('.')
    return _UNIT_ALIASES.get(unit, unit)


@dataclass(frozen=True)
class BuyerRequirements:
    item: str = ''
    quantity: Decimal | None = None
    unit: str = ''
    max_price: Decimal | None = None
    needed_by: date | None = None
    min_freshness: int | None = None
    confirmed_only: bool = False

    @property
    def has_any(self) -> bool:
        return bool(
            self.item or self.unit or self.quantity is not None or self.max_price is not None
            or self.needed_by is not None or self.min_freshness is not None
        )

    @classmethod
    def from_query_params(cls, params) -> 'BuyerRequirements | None':
        """
        Reads the ``need_*`` parameters. Returns None when the buyer stated no
        requirement. A value that cannot be read is refused rather than
        ignored, so a typo never produces a match against fewer requirements
        than the buyer asked for.
        """
        def positive_decimal(name):
            raw = (params.get(name) or '').strip()
            if not raw:
                return None
            try:
                value = Decimal(raw)
            except InvalidOperation:
                raise ValidationError({name: 'Must be a number.'})
            if not value.is_finite() or value <= 0:
                raise ValidationError({name: 'Must be greater than zero.'})
            return value

        for name in ('need_quality', 'need_grade'):
            if (params.get(name) or '').strip():
                raise ValidationError({
                    name: 'Quality grade matching is not supported: listings do not record a grade.',
                })

        needed_by = None
        raw_date = (params.get('need_by') or '').strip()
        if raw_date:
            try:
                needed_by = parse_date(raw_date)
            except ValueError:
                needed_by = None
            if needed_by is None:
                raise ValidationError({'need_by': 'Use the date format YYYY-MM-DD.'})
            if needed_by < timezone.localdate():
                raise ValidationError({'need_by': 'Must be today or a later date.'})

        min_freshness = None
        raw_freshness = (params.get('need_min_freshness') or '').strip()
        if raw_freshness:
            try:
                min_freshness = int(raw_freshness)
            except ValueError:
                raise ValidationError({'need_min_freshness': 'Must be a whole number from 1 to 100.'})
            if not 1 <= min_freshness <= 100:
                raise ValidationError({'need_min_freshness': 'Must be a whole number from 1 to 100.'})

        quantity = positive_decimal('need_quantity')
        unit = _normalize_unit(params.get('need_unit'))
        if quantity is not None and not unit:
            # "50" alone could be kilos or pieces; never guess.
            raise ValidationError({'need_unit': 'A unit is required with a quantity.'})

        requirements = cls(
            item=(params.get('need') or '').strip().lower(),
            quantity=quantity,
            unit=unit,
            max_price=positive_decimal('need_max_price'),
            needed_by=needed_by,
            min_freshness=min_freshness,
            confirmed_only=(params.get('need_only') or '').lower() in ('true', '1'),
        )
        return requirements if requirements.has_any else None


def _item_terms(item: str) -> list[str]:
    """The wanted item plus its singular forms, so "tomatoes" finds "Tomato"."""
    terms = [item]
    if len(item) > 3 and item.endswith('s'):
        terms.append(item[:-1])
    if len(item) > 4 and item.endswith('es'):
        terms.append(item[:-2])
    return terms


def _is_wanted_item(product, item: str) -> bool:
    haystack = (product.name or '').lower()
    if product.category_id and product.category:
        haystack += ' ' + product.category.name.lower()
    return any(term in haystack for term in _item_terms(item))


def _purchase_options(product, quantity, now):
    """
    ``(available stock, unit price)`` for each way one order line can be
    bought, mirroring orders.serializers: a product with active variants is
    bought per variant from that variant's stock; otherwise from the pre-order
    allocation or the on-hand quantity. Prices come from pricing.quote, the
    same function the cart and checkout charge with.
    """
    variants = [v for v in product.variants.all() if v.is_active]
    if variants:
        return [(v.stock, quote(product, v, quantity, now=now).unit_price) for v in variants]
    stock = (product.preorder_quantity or Decimal('0')) if product.is_preorder else product.quantity
    return [(stock, quote(product, None, quantity, now=now).unit_price)]


def evaluate(product, requirements: BuyerRequirements, now=None) -> tuple[str, list[str]]:
    """
    Returns ``(match, unmet)`` for one product: the match level and the codes
    of the requirements it does not meet.

    Reads only relations the feed already loads (category, variants, bulk
    prices, scheduled sales, images), so it runs no query per product.
    """
    now = now or timezone.now()
    unmet = []

    if requirements.item and not _is_wanted_item(product, requirements.item):
        return NO_MATCH, [ITEM]

    wanted_quantity = requirements.quantity or Decimal('1')
    options = _purchase_options(product, wanted_quantity, now)
    in_stock = [o for o in options if o[0] is not None and o[0] > 0]
    if not product.is_available or not in_stock:
        unmet.append(AVAILABILITY)

    if requirements.unit and _normalize_unit(product.unit) != requirements.unit:
        unmet.append(UNIT)

    # One order line draws from one stock pool, so quantity and budget must be
    # met by the same option.
    enough = [o for o in in_stock if o[0] >= wanted_quantity]
    if requirements.quantity is not None and not enough:
        unmet.append(QUANTITY)

    if requirements.max_price is not None:
        priced = enough or in_stock or options
        if not any(price <= requirements.max_price for _, price in priced):
            unmet.append(PRICE)

    if requirements.needed_by is not None and product.is_preorder:
        harvest = product.expected_harvest_date
        if harvest is None or harvest > requirements.needed_by:
            unmet.append(DATE)

    if requirements.min_freshness is not None:
        score = product.freshness_score if product.has_current_freshness_scan else None
        if score is None or score < requirements.min_freshness:
            unmet.append(FRESHNESS)

    if not unmet:
        return CONFIRMED, []
    # Without a wanted item there is nothing a product can partly be.
    return (PARTIAL if requirements.item else NO_MATCH), unmet
