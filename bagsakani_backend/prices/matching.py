"""
Links report lines to catalogue commodities through Commodity.price_aliases.

  DA:<text>   DA national: <text> appears in "<SECTION> > <row>" (case-insensitive)
  R6:<text>   DA Western Visayas: the row starts with <text>
  PSA:<text>  PSA farmgate: the label equals <text> (leading dots stripped)

A line naming "Imported" never matches unless the alias says "Imported": a
local farmer is compared with local produce.
"""
from catalog.models import Commodity

from .models import Source

PREFIX_TO_SOURCE = {'DA': Source.DA_NATIONAL, 'R6': Source.DA_R6, 'PSA': Source.PSA_FARMGATE}


def alias_index():
    """{source: [(commodity_id, rank, alias_lower)]}; rank = alias order (0 = preferred)."""
    index = {s: [] for s in PREFIX_TO_SOURCE.values()}
    for commodity_id, aliases in Commodity.objects.values_list('id', 'price_aliases'):
        for rank, alias in enumerate(aliases or []):
            prefix, _, text = alias.partition(':')
            source = PREFIX_TO_SOURCE.get(prefix.strip().upper())
            if source and text.strip():
                index[source].append((commodity_id, rank, text.strip().lower()))
    return index


def _hits(source, name, alias):
    if source == Source.DA_NATIONAL:
        return alias in name
    if source == Source.DA_R6:
        return name.startswith(alias)
    return name == alias


def match(source, raw_name, index):
    """(commodity_id, rank) for a report line, or (None, None)."""
    name = ' '.join(raw_name.lower().split())
    imported = 'imported' in name
    best = (None, None)
    best_len = -1
    for commodity_id, rank, alias in index.get(source, ()):
        if imported and 'imported' not in alias:
            continue
        # The longest matching alias wins ("> eggplant" vs a longer, more specific one).
        if _hits(source, name, alias) and len(alias) > best_len:
            best, best_len = (commodity_id, rank), len(alias)
    return best


def alias_rank(commodity, source, raw_name):
    """Position of the alias that matched this line for this commodity (lower = preferred)."""
    name = ' '.join(raw_name.lower().split())
    for rank, alias in enumerate(commodity.price_aliases or []):
        prefix, _, text = alias.partition(':')
        if PREFIX_TO_SOURCE.get(prefix.strip().upper()) == source and _hits(source, name, text.strip().lower()):
            return rank
    return 999
