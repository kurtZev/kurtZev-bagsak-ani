"""
Walk-in sales (the farmer's own cash register).

Taken from the same stock as online orders, all in one transaction with the
rows locked, so the count can never go below 0 and an online order and a
walk-in sale can never both take the last kilo. No BagsakAni fee; never in
escrow or statements.
"""
import secrets
from decimal import Decimal

from django.db import transaction
from django.utils import timezone

from . import stock
from .models import StockChange, WalkInLine, WalkInSale

MAX_LINES = 30


def _number(now):
    day = timezone.localtime(now).strftime('%y%m%d')
    for _ in range(8):
        number = f'W{day}-{secrets.token_hex(3).upper()}'
        if not WalkInSale.objects.filter(number=number).exists():
            return number
    return f'W{day}-{secrets.token_hex(6).upper()}'


def _price(value, product, variant):
    if value in (None, ''):
        price = (variant.price if variant is not None and variant.price is not None else product.price)
        return Decimal(price or 0).quantize(Decimal('0.01'))
    return stock.to_quantity(value, field='unit_price')


def sell(user, seller, lines, buyer_name='', note='', now=None):
    now = now or timezone.now()
    if not isinstance(lines, list) or not lines:
        raise stock.FarmToolError('Add at least one product.', field='lines')
    if len(lines) > MAX_LINES:
        raise stock.FarmToolError(f'At most {MAX_LINES} products in one sale.', field='lines')

    merged = {}
    for raw in lines:
        if not isinstance(raw, dict):
            raise stock.FarmToolError('Each line needs a product and a quantity.', field='lines')
        try:
            key = (int(raw.get('product_id')), int(raw['variant_id']) if raw.get('variant_id') else None)
        except (TypeError, ValueError):
            raise stock.FarmToolError('Each line needs a product.', field='lines')
        q = stock.to_quantity(raw.get('quantity'))
        entry = merged.setdefault(key, {'quantity': Decimal('0'), 'unit_price': raw.get('unit_price')})
        entry['quantity'] += q

    with transaction.atomic():
        prepared = []
        # A fixed lock order: two sales at once never wait on each other.
        for (product_id, variant_id) in sorted(merged, key=lambda k: (k[0], k[1] or 0)):
            entry = merged[(product_id, variant_id)]
            product, variant = stock.locked(seller, product_id, variant_id)
            have = stock.current(product, variant)
            q = entry['quantity']
            if q > have:
                name = product.name + (f' ({variant.label})' if variant is not None else '')
                raise stock.FarmToolError(
                    f'Only {stock.qty_text(have)} {product.unit} of {name} left.', field='lines')
            price = _price(entry['unit_price'], product, variant)
            prepared.append((product, variant, have, q, price))

        sale = WalkInSale.objects.create(
            seller=seller, number=_number(now), buyer_name=(buyer_name or '').strip()[:120],
            note=(note or '').strip()[:300], by_user=stock._user(user), sold_at=now)
        total = Decimal('0.00')
        for product, variant, have, q, price in prepared:
            line_total = (q * price).quantize(Decimal('0.01'))
            WalkInLine.objects.create(
                sale=sale, product=product, variant=variant, product_name=product.name[:200],
                variant_label=(variant.label if variant is not None else '')[:120], unit=(product.unit or '')[:50],
                quantity=q, unit_price=price, line_total=line_total)
            stock.set_stock(product, variant, have - q)
            stock.log(product, variant, -q, StockChange.Reason.WALK_IN, by=user, walk_in=sale,
                      after=have - q, at=now)
            total += line_total
        sale.total = total
        sale.save(update_fields=['total'])

    low = [p.pk for p, *_ in prepared]

    def remind():
        from products.models import Product
        from products.services.alerts import notify_low_stock

        for product in Product.objects.filter(pk__in=low):
            try:
                notify_low_stock(product)
            except Exception:  # pragma: no cover - never affects the sale
                pass

    transaction.on_commit(remind)
    return sale


def _peso(value):
    value = Decimal(value or 0)
    return f'P{value:,.2f}'.replace('.00', '')


def receipt_text(sale):
    when = timezone.localtime(sale.sold_at).strftime('%d %b %Y, %I:%M %p').lstrip('0')
    rows = [
        'BagsakAni walk-in receipt',
        sale.seller.shop_name or '',
        f'{sale.number}  {when}',
    ]
    if sale.buyer_name:
        rows.append(f'For: {sale.buyer_name}')
    rows.append('')
    for line in sale.lines.all():
        label = line.product_name + (f' ({line.variant_label})' if line.variant_label else '')
        rows.append(f'{label}: {stock.qty_text(line.quantity)} {line.unit} x {_peso(line.unit_price)}'
                    f' = {_peso(line.line_total)}')
    rows += ['', f'Total: {_peso(sale.total)}', 'Thank you!']
    return '\n'.join(r for r in rows if r is not None)


def sale_json(sale, with_text=True):
    out = {
        'id': sale.id,
        'number': sale.number,
        'kind': 'walk_in',
        'sold_at': sale.sold_at,
        'buyer_name': sale.buyer_name,
        'note': sale.note,
        'total': str(sale.total),
        'farm_name': sale.seller.shop_name or '',
        'lines': [{
            'product_id': line.product_id, 'variant_id': line.variant_id, 'product_name': line.product_name,
            'variant_label': line.variant_label, 'unit': line.unit, 'quantity': str(line.quantity),
            'unit_price': str(line.unit_price), 'line_total': str(line.line_total),
        } for line in sale.lines.all()],
    }
    if with_text:
        out['receipt_text'] = receipt_text(sale)
    return out
