"""
Price history for a listing (ProductPriceChange) and the staff flags on it.

Recorded by comparing a snapshot of every price before and after a change, so
options and bulk tiers that are re-created on save do not look like changes.
"""
from datetime import timedelta
from decimal import Decimal

from django.utils import timezone

RISE_FLAG_PERCENT = Decimal('30')
CHANGES_FLAG_PER_DAY = 5


def snapshot(product):
    from .models import ProductPriceChange as C

    snap = {(C.Kind.PRICE, ''): product.price}
    if product.is_bagsak_presyo and product.bagsak_price is not None:
        snap[(C.Kind.BAGSAK, '')] = product.bagsak_price
    for v in product.variants.all():
        if v.price is not None:
            snap[(C.Kind.VARIANT, v.label[:120])] = v.price
    for t in product.bulk_prices.all():
        snap[(C.Kind.BULK, f'{t.min_quantity.normalize():f}+ {product.unit}'[:120])] = t.unit_price
    return snap


def record(product, before, after, user=None, kind_label=None):
    """Rows for every price that differs; returns them. ``kind_label``: one explicit change (kind, label, old, new)."""
    from .models import Product, ProductPriceChange as C

    changes = []
    if kind_label is not None:
        changes.append(kind_label)
    else:
        for key in sorted(set(before) | set(after), key=lambda k: (k[0], k[1])):
            old, new = before.get(key), after.get(key)
            if old != new:
                changes.append((key[0], key[1], old, new))
    rows = []
    now = timezone.now()
    for kind, label, old, new in changes:
        row = C(product=product, kind=kind, label=label, old_price=old, new_price=new,
                changed_by=user if getattr(user, 'is_authenticated', False) else None)
        _flag(row, now)
        row.save()
        rows.append(row)
    if rows:
        Product.objects.filter(pk=product.pk).update(price_changed_at=now)
    return rows


def _flag(row, now):
    """Staff look at: a rise of more than 30% within 24 h, or more than 5 changes in a day."""
    from .models import ProductPriceChange as C

    day = now - timedelta(hours=24)
    recent = C.objects.filter(product=row.product, changed_at__gte=day)
    if row.new_price is not None:
        first = (recent.filter(kind=row.kind, label=row.label).order_by('changed_at', 'id')
                 .values_list('old_price', flat=True).first())
        base = first if first is not None else row.old_price
        if base and row.new_price > base * (1 + RISE_FLAG_PERCENT / 100):
            pct = ((row.new_price / base - 1) * 100).quantize(Decimal('1'))
            row.flagged, row.flag_reason = True, f'Up {pct}% within 24 hours (₱{base} -> ₱{row.new_price})'
    if recent.count() + 1 > CHANGES_FLAG_PER_DAY:
        row.flagged = True
        row.flag_reason = (row.flag_reason + '; ' if row.flag_reason else '') + \
            f'{recent.count() + 1} price changes within 24 hours'


def rows_json(product, limit=100):
    return [{'kind': r.kind, 'kind_label': r.get_kind_display(), 'label': r.label,
             'old_price': None if r.old_price is None else str(r.old_price),
             'new_price': None if r.new_price is None else str(r.new_price),
             'changed_at': r.changed_at.isoformat(),
             'changed_by': getattr(r.changed_by, 'name', '') or ''} for r in product.price_changes.all()[:limit]]
