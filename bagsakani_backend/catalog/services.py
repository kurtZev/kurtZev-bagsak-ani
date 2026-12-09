"""Seeding the standard catalogue and tagging old listings with it."""
import re

from django.db import transaction

from .models import Commodity
from .seed_data import CATEGORY_NAME_TO_COMMODITY, COMMODITIES, NAME_KEYWORDS

SEEDED_FIELDS = (
    'sector', 'group', 'name_en', 'name_fil', 'default_unit', 'allowed_units', 'unit_kg',
    'shelf_life_hours', 'freshness_fact', 'sale_rule', 'needs_cold_chain', 'price_aliases',
    'picture', 'sort_order',
)


@transaction.atomic
def seed_commodities(rows=COMMODITIES):
    """
    Creates or updates every commodity by code. Idempotent. Never touches
    name_hil / name_krj (filled in by staff once a native speaker confirms
    them) or is_active (staff may switch an item off).
    Returns (created, updated).
    """
    created = updated = 0
    by_code = {}
    for row in rows:
        defaults = {field: row[field] for field in SEEDED_FIELDS}
        obj, was_created = Commodity.objects.get_or_create(code=row['code'], defaults=defaults)
        if was_created:
            created += 1
        else:
            changed = [f for f in SEEDED_FIELDS if getattr(obj, f) != defaults[f]]
            if changed:
                for f in changed:
                    setattr(obj, f, defaults[f])
                obj.save(update_fields=changed)
                updated += 1
        by_code[obj.code] = obj
    for row in rows:
        subs = [by_code[s] for s in row.get('substitutes', ()) if s in by_code]
        by_code[row['code']].substitutes.set(subs)
    return created, updated


_WORD = re.compile(r"[a-zA-ZñÑ]+")


def guess_commodity_code(name, category_name=''):
    """Commodity code for an old listing, or None when it is not obvious."""
    hits = {NAME_KEYWORDS[w] for w in (m.lower() for m in _WORD.findall(name or '')) if w in NAME_KEYWORDS}
    if len(hits) == 1:
        return hits.pop()
    if not hits:
        return CATEGORY_NAME_TO_COMMODITY.get((category_name or '').strip().lower())
    return None


def tag_legacy_products(dry_run=False):
    """Sets Product.commodity on untagged listings whose name makes it obvious."""
    from products.models import Product

    codes = dict(Commodity.objects.values_list('code', 'id'))
    tagged = []
    for product in Product.objects.filter(commodity__isnull=True).select_related('category'):
        code = guess_commodity_code(product.name, product.category.name if product.category else '')
        if code and code in codes:
            tagged.append((product.pk, code))
            if not dry_run:
                Product.objects.filter(pk=product.pk, commodity__isnull=True).update(commodity_id=codes[code])
    return tagged
