"""
Links report lines to catalogue commodities through Commodity.price_aliases.

  DA:<text>   any DA index: <text> appears in "<SECTION> > <row>" (case-insensitive)
  R6:<text>   any DA index: the row (the part after the section) starts with <text>
  PSA:<text>  PSA farmgate: the label equals <text> (leading dots stripped)

The R6 aliases were written against the Western Visayas index, whose rows
have no section; they fit the other regions' short names too ("Tomato").

A line naming "Imported" never matches unless the alias says "Imported": a
local farmer is compared with local produce. The longest matching alias wins.
"""
from catalog.models import Commodity

from .models import Source

KIND_TO_SOURCE = {'DA': Source.DA, 'R6': Source.DA, 'PSA': Source.PSA_FARMGATE}


def _aliases(aliases):
    for rank, alias in enumerate(aliases or []):
        prefix, _, text = alias.partition(':')
        kind = prefix.strip().upper()
        if kind in KIND_TO_SOURCE and text.strip():
            yield rank, kind, text.strip().lower()


def alias_index():
    """{source: [(commodity_id, rank, kind, alias_lower)]}; rank = alias order (0 = preferred)."""
    index = {s: [] for s in set(KIND_TO_SOURCE.values())}
    for commodity_id, aliases in Commodity.objects.values_list('id', 'price_aliases'):
        for rank, kind, text in _aliases(aliases):
            index[KIND_TO_SOURCE[kind]].append((commodity_id, rank, kind, text))
    return index


def _normal(raw_name):
    return ' '.join(raw_name.lower().split())


def _hits(kind, name, alias):
    if kind == 'DA':
        return alias in name
    if kind == 'R6':
        return name.rsplit(' > ', 1)[-1].startswith(alias)
    return name == alias


def match(source, raw_name, index):
    """(commodity_id, rank) for a report line, or (None, None)."""
    name = _normal(raw_name)
    imported = 'imported' in name
    best, best_len = (None, None), -1
    for commodity_id, rank, kind, alias in index.get(source, ()):
        if imported and 'imported' not in alias:
            continue
        if _hits(kind, name, alias) and len(alias) > best_len:
            best, best_len = (commodity_id, rank), len(alias)
    return best


def alias_rank(commodity, source, raw_name):
    """Position of the alias that matched this line for this commodity (lower = preferred)."""
    name = _normal(raw_name)
    for rank, kind, text in _aliases(commodity.price_aliases):
        if KIND_TO_SOURCE[kind] == source and _hits(kind, name, text):
            return rank
    return 999
