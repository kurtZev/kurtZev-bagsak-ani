"""
Stock history: every change to a post's stock goes through here.

log() records a change that the caller already made (orders, cancellations,
reservations, the product form). adjust() is the farmer's own buttons:
Add stock, Record spoiled or damaged, Correct the count (with a note).
Stock never goes below 0.
"""
from decimal import Decimal, InvalidOperation

from django.db import transaction
from django.utils import timezone

from .models import StockChange

ZERO = Decimal('0')
Reason = StockChange.Reason


class FarmToolError(Exception):
    def __init__(self, message, status=400, field=None):
        super().__init__(message)
        self.message = message
        self.status = status
        self.field = field


def qty_text(value):
    value = Decimal(value or 0)
    text = f'{value.normalize():f}'
    return text


def to_quantity(value, field='quantity', allow_zero=False):
    try:
        q = Decimal(str(value)).quantize(Decimal('0.01'))
    except (InvalidOperation, TypeError, ValueError):
        raise FarmToolError('Type a number.', field=field)
    if q < 0 or (q == 0 and not allow_zero):
        raise FarmToolError('Type a number more than 0.', field=field)
    if q > Decimal('99999999'):
        raise FarmToolError('That number is too big.', field=field)
    return q


def current(product, variant=None):
    if variant is not None:
        return variant.stock or ZERO
    return product.quantity or ZERO


def _user(by):
    return by if getattr(by, 'is_authenticated', False) else None


def log(product, variant, change, reason, *, by=None, order=None, walk_in=None, note='', after=None, at=None):
    """Writes one history row. ``change`` is signed (+ in, - out)."""
    change = Decimal(change or 0)
    if change == 0 and reason != Reason.CORRECTED:
        return None
    return StockChange.objects.create(
        seller_id=product.seller_id, product=product, product_name=(product.name or '')[:200],
        variant=variant, variant_label=(variant.label if variant is not None else '')[:120],
        unit=(product.unit or '')[:50], change=change,
        after=current(product, variant) if after is None else after,
        reason=reason, note=(note or '')[:300], order=order, walk_in=walk_in, by_user=_user(by),
        at=at or timezone.now(),
    )


def locked(seller, product_id, variant_id=None):
    """The farmer's own post (and option), row-locked. Call inside a transaction."""
    from products.models import Product, ProductVariant

    product = Product.objects.select_for_update().filter(pk=product_id, seller=seller).first()
    if product is None:
        raise FarmToolError('Product not found.', status=404)
    variant = None
    if variant_id:
        variant = ProductVariant.objects.select_for_update().filter(pk=variant_id, product=product).first()
        if variant is None:
            raise FarmToolError('That option is not on this product.', field='variant_id')
    elif product.variants.filter(is_active=True).exists():
        raise FarmToolError('Choose which option (size or kind) first.', field='variant_id')
    if variant is None and product.is_preorder:
        raise FarmToolError('This is a pre-order, not harvested yet. Change it when the harvest is in.')
    return product, variant


def set_stock(product, variant, value):
    if variant is not None:
        variant.stock = value
        variant.save(update_fields=['stock', 'updated_at'])
    else:
        product.quantity = value
        product.save(update_fields=['quantity', 'updated_at'])


ACTIONS = ('add', 'spoiled', 'correct')


def adjust(user, seller, product_id, action, quantity, variant_id=None, note=''):
    """The farmer's buttons. Returns the history row."""
    if action not in ACTIONS:
        raise FarmToolError('Choose Add stock, Spoiled or Correct the count.', field='action')
    note = (note or '').strip()
    q = to_quantity(quantity, allow_zero=(action == 'correct'))
    if action == 'correct' and len(note) < 3:
        raise FarmToolError('Write why the count changed (for example "counted again").', field='note')
    with transaction.atomic():
        product, variant = locked(seller, product_id, variant_id)
        have = current(product, variant)
        if action == 'add':
            new, reason = have + q, Reason.ADDED
        elif action == 'spoiled':
            if q > have:
                raise FarmToolError(f'Only {qty_text(have)} {product.unit} in stock.', field='quantity')
            new, reason = have - q, Reason.SPOILED
        else:
            new, reason = q, Reason.CORRECTED
        set_stock(product, variant, new)
        row = log(product, variant, new - have, reason, by=user, note=note, after=new)
    return row


def row_json(row):
    return {
        'id': row.id,
        'at': row.at,
        'product_id': row.product_id,
        'product_name': row.product_name,
        'variant_id': row.variant_id,
        'variant_label': row.variant_label,
        'unit': row.unit,
        'change': str(row.change),
        'after': str(row.after),
        'reason': row.reason,
        'reason_label': row.get_reason_display(),
        'note': row.note,
        'order_number': getattr(row.order, 'order_number', '') if row.order_id else '',
        'walk_in_number': getattr(row.walk_in, 'number', '') if row.walk_in_id else '',
        'by': _who(row),
    }


def _who(row):
    """farmer / staff / buyer / bagsakani (the app says it in the farmer's language)."""
    u = row.by_user
    if u is None:
        return 'bagsakani'
    if row.seller.user_id == u.pk:
        return 'farmer'
    if u.is_staff or u.is_superuser:
        return 'staff'
    return 'buyer'


def history(product, variant_id=None, limit=100):
    qs = (StockChange.objects.filter(product=product)
          .select_related('order', 'walk_in', 'by_user', 'seller'))
    if variant_id:
        qs = qs.filter(variant_id=variant_id)
    return [row_json(r) for r in qs[:limit]]
