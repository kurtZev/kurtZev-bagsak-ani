"""
Marketplace-wide sales analytics for the BagsakAni AI assistant.

These are plain, read-only query functions. They take explicit filters and
return JSON-friendly dicts; they do NOT decide who may see what -- that is the
job of analytics.ai_tools, which wraps them with permissions and privacy rules.

Definitions (shared by every function)
--------------------------------------
* Completed sale   An OrderItem whose Order.status == COMPLETED. COMPLETED is
                   set when the buyer confirms receipt (OrderReceiveView) or the
                   seller marks the order completed (SellerOrderStatusUpdateView).
* Pending          PREORDER, TO_PAY, TO_SHIP, TO_RECEIVE. Never counted as sales.
* Cancelled        CANCELLED. Always excluded.
* Returns/refunds  BagsakAni has no return or refund status or model, and the
                   app offers no in-app refunds. A completed order therefore
                   stays a sale; refunds settled off-platform are invisible here.
* Payment          Orders have no payment-status field (only payment_method,
                   e.g. COD). "Completed" is the only sales signal; it is not a
                   payment confirmation.
* Sale date        Order.created_at (when the order was placed). There is no
                   completion timestamp. Dates are calendar days in TIME_ZONE.
* Quantity         Sum of OrderItem.quantity, ALWAYS per unit. Units are the
                   unit snapshot on the order line, normalized only for spelling
                   ("Kg", "kilo" -> "kg"; "sako" -> "sack"; "pcs" -> "piece";
                   "tali" -> "bundle"). Different units are never added or
                   converted (not even gram -> kg).
* Revenue          Sum(OrderItem.price * OrderItem.quantity): what buyers were
                   charged for the goods, after Bagsak Presyo / scheduled sale /
                   bulk pricing; shipping fees excluded.
* Transaction      Quantity-weighted average of OrderItem.price
  price            (revenue / quantity) per unit.
* Listed price     Product.price (the standard price) of products buyers can
                   currently see (publicly_listed + approved seller). Bagsak,
                   scheduled-sale, bulk-tier and variant prices are excluded.
* Category         The product's CURRENT category (order lines do not snapshot
                   it). Lines whose product was deleted have no category.
* Product identity The product row; lines of a deleted product are grouped by
                   their name snapshot within the seller.

All aggregation happens in the database. Functions never write; on PostgreSQL
they run inside a READ ONLY transaction when not already inside one.
"""
from __future__ import annotations

import functools
from collections import OrderedDict
from datetime import date, datetime, time, timedelta
from decimal import ROUND_HALF_UP, Decimal
from typing import Dict, Iterable, List, Optional

from django.db import connection, transaction
from django.db.models import (
    CharField, Count, DecimalField, ExpressionWrapper, F, Max, Min, Q, Sum, Value, When, Case, Avg,
)
from django.db.models.functions import Cast, Coalesce, Concat, Lower, Trim, TruncDay, TruncMonth, TruncWeek
from django.utils import timezone

CENT = Decimal('0.01')
MAX_LIMIT = 100
MAX_RANGE_DAYS = 366 * 3

# Spelling variants of the same unit. Nothing here converts between units.
UNIT_SYNONYMS = {
    'kg': ['kg', 'kgs', 'kilo', 'kilos', 'kilogram', 'kilograms', 'kl'],
    'gram': ['g', 'gm', 'gms', 'gram', 'grams', 'gramo'],
    'sack': ['sack', 'sacks', 'sako'],
    'bundle': ['bundle', 'bundles', 'tali', 'bugkos'],
    'piece': ['piece', 'pieces', 'pc', 'pcs', 'piraso', 'pirasos'],
    'liter': ['l', 'liter', 'liters', 'litre', 'litres', 'litro'],
    'dozen': ['dozen', 'dozens', 'doz'],
    'tray': ['tray', 'trays'],
    'crate': ['crate', 'crates', 'kaing'],
    'pack': ['pack', 'packs', 'pk'],
    'box': ['box', 'boxes'],
    'bottle': ['bottle', 'bottles'],
    'set': ['set', 'sets'],
    'pair': ['pair', 'pairs'],
}

METRICS = ('quantity', 'orders', 'revenue')
GRANULARITIES = ('day', 'week', 'month')


class AnalyticsInputError(ValueError):
    """Bad filter values. The message is safe to show."""


# ── Helpers ───────────────────────────────────────────────────────────────


def read_only(func):
    """Runs the function in a READ ONLY transaction on PostgreSQL (defence in depth)."""
    @functools.wraps(func)
    def wrapper(*args, **kwargs):
        if connection.vendor != 'postgresql' or connection.in_atomic_block:
            return func(*args, **kwargs)
        with transaction.atomic():
            with connection.cursor() as cursor:
                cursor.execute('SET TRANSACTION READ ONLY')
            return func(*args, **kwargs)
    return wrapper


def normalized_unit(field: str = 'unit'):
    """DB expression: lower/trimmed unit with spelling variants folded together."""
    base = Lower(Trim(field))
    whens = [When(**{f'{field}__iregex': r'^\s*(' + '|'.join(variants) + r')\s*$'}, then=Value(canonical))
             for canonical, variants in UNIT_SYNONYMS.items()]
    return Case(*whens, default=base, output_field=CharField())


def normalize_unit_text(unit: str) -> str:
    cleaned = (unit or '').strip().lower()
    for canonical, variants in UNIT_SYNONYMS.items():
        if cleaned in variants:
            return canonical
    return cleaned


def _line_total():
    return ExpressionWrapper(F('price') * F('quantity'), output_field=DecimalField(max_digits=16, decimal_places=2))


def _product_key():
    """Product id, or a per-seller name key for lines of a deleted product."""
    return Case(
        When(product_id__isnull=True,
             then=Concat(Value('deleted:'), Cast('seller_id', CharField()), Value(':'), Lower(Trim('product_name')))),
        default=Cast('product_id', CharField()),
        output_field=CharField(),
    )


def _money(value) -> str:
    return str(Decimal(str(value or 0)).quantize(CENT, rounding=ROUND_HALF_UP))


def _qty(value) -> str:
    return str(Decimal(str(value or 0)).quantize(CENT, rounding=ROUND_HALF_UP))


def _limit(value, default=10) -> int:
    try:
        value = int(value if value is not None else default)
    except (TypeError, ValueError):
        raise AnalyticsInputError('limit must be a whole number.')
    return max(1, min(value, MAX_LIMIT))


def _as_date(value, name) -> Optional[date]:
    if value in (None, ''):
        return None
    if isinstance(value, datetime):
        return value.date()
    if isinstance(value, date):
        return value
    try:
        return date.fromisoformat(str(value))
    except ValueError:
        raise AnalyticsInputError(f'{name} must be a date like 2026-01-31.')


def date_window(start_date=None, end_date=None):
    """Inclusive calendar dates -> aware [start, end) datetimes in the project time zone."""
    start_date, end_date = _as_date(start_date, 'start_date'), _as_date(end_date, 'end_date')
    if start_date and end_date and start_date > end_date:
        raise AnalyticsInputError('start_date must be on or before end_date.')
    if start_date and end_date and (end_date - start_date).days > MAX_RANGE_DAYS:
        raise AnalyticsInputError(f'The date range is limited to {MAX_RANGE_DAYS} days.')
    tz = timezone.get_current_timezone()
    start = timezone.make_aware(datetime.combine(start_date, time.min), tz) if start_date else None
    end = timezone.make_aware(datetime.combine(end_date + timedelta(days=1), time.min), tz) if end_date else None
    return start, end, start_date, end_date


def resolve_categories(category) -> Optional[List]:
    """
    None -> no filter. An id, or a name matched exactly (case-insensitive),
    else by substring ("vegetable" matches "Vegetables" and "Highland
    Vegetables"). Returns [(id, name), ...]; empty list = nothing matched.
    """
    from products.models import Category

    if category in (None, ''):
        return None
    if isinstance(category, int) or (isinstance(category, str) and category.strip().isdigit()):
        return list(Category.objects.filter(id=int(category)).values_list('id', 'name'))
    term = str(category).strip()
    exact = list(Category.objects.filter(name__iexact=term).values_list('id', 'name'))
    if exact:
        return exact
    term = term[:-1] if term.lower().endswith('s') and len(term) > 3 else term
    return list(Category.objects.filter(name__icontains=term).order_by('name').values_list('id', 'name'))


def _scope(start_date, end_date, categories, **extra) -> Dict:
    scope = {
        'statuses_counted': ['COMPLETED'],
        'date_basis': 'order placed (Order.created_at)',
        'start_date': start_date.isoformat() if start_date else None,
        'end_date': end_date.isoformat() if end_date else None,
        'period': 'all time' if not (start_date or end_date) else 'date range',
    }
    if categories is not None:
        scope['categories'] = [name for _, name in categories]
    if categories == []:
        # The requested category does not exist: say so, and which ones do (public names).
        from products.models import Category

        scope['category_not_found'] = True
        scope['available_categories'] = list(Category.objects.filter(is_active=True)
                                             .order_by('name').values_list('name', flat=True)[:30])
    scope.update({k: v for k, v in extra.items() if v is not None})
    return scope


def completed_items(start=None, end=None, category_ids=None, seller_id=None, buyer_id=None, product_term=None,
                    product_id=None):
    """OrderItems of COMPLETED orders, filtered. Every sales figure starts here."""
    from orders.models import Order, OrderItem

    qs = OrderItem.objects.filter(order__status=Order.Status.COMPLETED)
    if start is not None:
        qs = qs.filter(order__created_at__gte=start)
    if end is not None:
        qs = qs.filter(order__created_at__lt=end)
    if category_ids is not None:
        qs = qs.filter(product__category_id__in=category_ids)
    if seller_id is not None:
        qs = qs.filter(seller_id=seller_id)
    if buyer_id is not None:
        qs = qs.filter(order__user_id=buyer_id)
    if product_id is not None:
        qs = qs.filter(product_id=product_id)
    if product_term:
        term = str(product_term).strip()[:100]
        qs = qs.filter(Q(product_name__icontains=term) | Q(product__name__icontains=term))
    return qs


def _filters(start_date, end_date, category, seller_id=None, buyer_id=None, product_term=None, product_id=None):
    start, end, sd, ed = date_window(start_date, end_date)
    categories = resolve_categories(category)
    item_filters = dict(start=start, end=end, seller_id=seller_id, buyer_id=buyer_id,
                        product_term=product_term, product_id=product_id,
                        category_ids=[cid for cid, _ in categories] if categories is not None else None)
    return item_filters, sd, ed, categories


def _grouped_product_rows(items, extra_group: Iterable[str] = (), by_unit: bool = True):
    """
    One row per (product, unit[, extra]) -- or per product when by_unit is
    False, in which case `quantity` mixes units and must not be shown; use
    _quantities_by_unit for the per-unit split. Pure DB aggregation.
    """
    group = ('product_key', 'norm_unit') if by_unit else ('product_key',)
    return (items
            .annotate(product_key=_product_key(), norm_unit=normalized_unit())
            .values(*group, *extra_group)
            .annotate(qty_total=Sum('quantity'),
                      orders=Count('order', distinct=True),
                      revenue=Sum(_line_total()),
                      product_id_value=Max('product_id'),
                      name_snapshot=Max('product_name'),
                      seller_id_value=Max('seller_id'))
            .order_by())


def _quantities_by_unit(items, keys) -> Dict[str, Dict[str, str]]:
    """{product_key: {unit: quantity}} for the given product keys (one grouped query)."""
    out: Dict[str, Dict[str, str]] = {}
    for r in (items.annotate(product_key=_product_key(), norm_unit=normalized_unit())
              .values('product_key', 'norm_unit').annotate(qty_total=Sum('quantity')).order_by()):
        if r['product_key'] in keys:
            out.setdefault(r['product_key'], {})[r['norm_unit']] = _qty(r['qty_total'])
    return out


def _hydrate(rows: List[Dict]) -> List[Dict]:
    """Adds current product name, category and shop name in two queries."""
    from products.models import Product
    from sellers.models import SellerProfile

    product_ids = {r['product_id_value'] for r in rows if r['product_id_value']}
    products = {p['id']: p for p in Product.objects.filter(id__in=product_ids)
                .values('id', 'name', 'category__name', 'seller_id')}
    seller_ids = {r['seller_id_value'] for r in rows if r['seller_id_value']}
    shops = dict(SellerProfile.objects.filter(id__in=seller_ids).values_list('id', 'shop_name'))

    out = []
    for r in rows:
        product = products.get(r['product_id_value'])
        quantity = r['qty_total'] or Decimal('0')
        revenue = r['revenue'] or Decimal('0')
        item = {
            'product_id': r['product_id_value'],
            'product_name': product['name'] if product else r['name_snapshot'],
            'listing_deleted': product is None,
            'category': product['category__name'] if product else None,
            'seller_id': r['seller_id_value'],
            'shop_name': shops.get(r['seller_id_value']),
        }
        if 'norm_unit' in r:
            item.update({
                'unit': r['norm_unit'],
                'quantity_sold': _qty(quantity),
                'avg_transaction_price': _money(revenue / quantity) if quantity else None,
            })
        else:
            item['quantity_by_unit'] = r.get('quantity_by_unit', {})
        item['completed_orders'] = r['orders'] or 0
        item['revenue'] = _money(revenue)
        out.append(item)
    return out


_SORT = {
    'quantity': lambda r: (-(r['qty_total'] or 0), -(r['orders'] or 0), str(r['product_key'])),
    'orders': lambda r: (-(r['orders'] or 0), -(r['revenue'] or 0), str(r['product_key'])),
    'revenue': lambda r: (-(r['revenue'] or 0), -(r['orders'] or 0), str(r['product_key'])),
}


def _check_metric(metric):
    if metric not in METRICS:
        raise AnalyticsInputError(f'metric must be one of: {", ".join(METRICS)}.')


# ── 1-5, 11: top products ────────────────────────────────────────────────


@read_only
def top_products(limit=10, metric='quantity', start_date=None, end_date=None, category=None,
                 seller_id=None, buyer_id=None, product_term=None) -> Dict:
    """
    Best-selling products among completed sales.

    metric="quantity" ranks WITHIN each unit (kg products against kg products)
    and returns {"by_unit": [{"unit": "kg", "items": [...]}, ...]}, units
    ordered by how many completed orders they cover.
    metric="orders" (completed orders containing the product) and
    metric="revenue" are unit-independent and return one ranked "items" list.
    """
    _check_metric(metric)
    limit = _limit(limit)
    filters, sd, ed, categories = _filters(start_date, end_date, category, seller_id, buyer_id, product_term)
    scope = _scope(sd, ed, categories, metric=metric, product_term=product_term)
    if categories == []:
        return {'scope': scope, 'by_unit' if metric == 'quantity' else 'items': [], 'matched_categories': []}

    if metric == 'quantity':
        rows = list(_grouped_product_rows(completed_items(**filters)))
        units: Dict[str, List] = OrderedDict()
        for row in sorted(rows, key=_SORT['quantity']):
            units.setdefault(row['norm_unit'], []).append(row)
        unit_orders = {u: sum(r['orders'] or 0 for r in rs) for u, rs in units.items()}
        ordered_units = sorted(units, key=lambda u: (-unit_orders[u], u))
        selected = {u: units[u][:limit] for u in ordered_units}
        hydrated = _hydrate([r for u in ordered_units for r in selected[u]])
        by_unit, index = [], 0
        for unit in ordered_units:
            count = len(selected[unit])
            items = hydrated[index:index + count]
            index += count
            for rank, item in enumerate(items, start=1):
                item['rank'] = rank
            by_unit.append({'unit': unit, 'items': items})
        return {'scope': scope, 'by_unit': by_unit}

    items_qs = completed_items(**filters)
    ranked = sorted(_grouped_product_rows(items_qs, by_unit=False), key=_SORT[metric])[:limit]
    per_unit = _quantities_by_unit(items_qs, {r['product_key'] for r in ranked})
    for row in ranked:
        row['quantity_by_unit'] = per_unit.get(row['product_key'], {})
    items = _hydrate(ranked)
    for rank, item in enumerate(items, start=1):
        item['rank'] = rank
    return {'scope': scope, 'items': items}


@read_only
def top_products_by_category(limit_per_category=3, metric='quantity', start_date=None, end_date=None,
                             seller_id=None) -> Dict:
    """
    Best sellers inside each current category. With metric="quantity" each
    category is further split by unit. Lines of deleted products (no current
    category) are reported under category None.
    """
    _check_metric(metric)
    limit = _limit(limit_per_category, default=3)
    filters, sd, ed, _ = _filters(start_date, end_date, None, seller_id)
    items_qs = completed_items(**filters)
    rows = list(_grouped_product_rows(items_qs, extra_group=('product__category_id', 'product__category__name'),
                                      by_unit=metric == 'quantity'))
    if metric != 'quantity':
        per_unit = _quantities_by_unit(items_qs, {r['product_key'] for r in rows})
        for row in rows:
            row['quantity_by_unit'] = per_unit.get(row['product_key'], {})
    buckets: Dict = OrderedDict()
    for row in sorted(rows, key=_SORT[metric]):
        key = (row['product__category__name'],) + ((row['norm_unit'],) if metric == 'quantity' else ())
        buckets.setdefault(key, []).append(row)
    chosen = [(key, rs[:limit]) for key, rs in sorted(buckets.items(), key=lambda kv: (kv[0][0] is None, str(kv[0])))]
    hydrated = _hydrate([r for _, rs in chosen for r in rs])
    out, index = [], 0
    for key, rs in chosen:
        items = hydrated[index:index + len(rs)]
        index += len(rs)
        for rank, item in enumerate(items, start=1):
            item['rank'] = rank
        group = {'category': key[0], 'items': items}
        if metric == 'quantity':
            group['unit'] = key[1]
        out.append(group)
    return {'scope': _scope(sd, ed, None, metric=metric), 'categories': out}


@read_only
def quantity_sold_per_product(start_date=None, end_date=None, category=None, seller_id=None,
                              product_term=None, limit=MAX_LIMIT) -> Dict:
    """Total completed quantity per product and unit, largest first within each unit."""
    result = top_products(limit=limit, metric='quantity', start_date=start_date, end_date=end_date,
                          category=category, seller_id=seller_id, product_term=product_term)
    return result


# ── 6: completed orders ───────────────────────────────────────────────────


@read_only
def order_counts(start_date=None, end_date=None, seller_id=None, buyer_id=None, category=None) -> Dict:
    """
    Orders by status. `completed_orders` is the sales figure; pending and
    cancelled are reported separately and never added to it. With seller_id
    or category, an order counts if at least one of its lines matches.
    """
    from orders.models import Order

    start, end, sd, ed = date_window(start_date, end_date)
    categories = resolve_categories(category)
    orders = Order.objects.all()
    if start is not None:
        orders = orders.filter(created_at__gte=start)
    if end is not None:
        orders = orders.filter(created_at__lt=end)
    if buyer_id is not None:
        orders = orders.filter(user_id=buyer_id)
    if seller_id is not None:
        orders = orders.filter(items__seller_id=seller_id)
    if categories is not None:
        orders = orders.filter(items__product__category_id__in=[cid for cid, _ in categories])

    by_status = {row['status']: row['n'] for row in
                 orders.values('status').annotate(n=Count('id', distinct=True)).order_by()}
    seller_count = (orders.filter(status=Order.Status.COMPLETED)
                    .aggregate(n=Count('items__seller', distinct=True))['n'] or 0)
    pending_statuses = [Order.Status.PREORDER, Order.Status.TO_PAY, Order.Status.TO_SHIP, Order.Status.TO_RECEIVE]
    return {
        'scope': _scope(sd, ed, categories),
        'completed_orders': by_status.get(Order.Status.COMPLETED, 0),
        'pending_orders': {s: by_status.get(s, 0) for s in pending_statuses},
        'cancelled_orders': by_status.get(Order.Status.CANCELLED, 0),
        'sellers_with_completed_orders': seller_count,
    }


# ── 7: listed prices ──────────────────────────────────────────────────────


@read_only
def average_listed_prices(product_term=None, category=None, group_by='category') -> Dict:
    """
    Average standard price of products buyers can see now, per (group, unit).
    group_by: "category" or "product_name" (lower-cased name).
    """
    from products.models import Product
    from products.services.visibility import publicly_listed
    from sellers.models import SellerProfile

    if group_by not in ('category', 'product_name'):
        raise AnalyticsInputError('group_by must be "category" or "product_name".')
    categories = resolve_categories(category)
    listed = publicly_listed(Product.objects.filter(seller__status=SellerProfile.Status.APPROVED))
    if categories is not None:
        listed = listed.filter(category_id__in=[cid for cid, _ in categories])
    if product_term:
        listed = listed.filter(name__icontains=str(product_term).strip()[:100])

    # Re-select by id so the plan-limit window function is not mixed into GROUP BY.
    base = Product.objects.filter(id__in=listed.values('id'))
    group_field = 'category__name' if group_by == 'category' else 'name_key'
    if group_by == 'product_name':
        base = base.annotate(name_key=Lower(Trim('name')))
    rows = (base.annotate(norm_unit=normalized_unit())
            .values(group_field, 'norm_unit')
            .annotate(listings=Count('id'), sellers=Count('seller', distinct=True),
                      avg_price=Avg('price'), min_price=Min('price'), max_price=Max('price'))
            .order_by(group_field, 'norm_unit'))
    groups = [{
        group_by: r[group_field],
        'unit': r['norm_unit'],
        'listings': r['listings'],
        'sellers': r['sellers'],
        'average_listed_price': _money(Decimal(str(r['avg_price']))),
        'min_listed_price': _money(r['min_price']),
        'max_listed_price': _money(r['max_price']),
    } for r in rows]
    return {
        'scope': {'source': 'current public listings (standard price)', 'as_of': timezone.localtime().isoformat(),
                  'product_term': product_term,
                  'categories': [n for _, n in categories] if categories is not None else None},
        'groups': groups,
    }


# ── 8: transaction prices ─────────────────────────────────────────────────


@read_only
def average_transaction_prices(product_term=None, category=None, start_date=None, end_date=None,
                               seller_id=None, group_by='product') -> Dict:
    """
    Prices actually charged on completed sales, per (group, unit):
    quantity-weighted average, min and max unit price.
    group_by: "product" (one row per product) or "category".
    """
    if group_by not in ('product', 'category'):
        raise AnalyticsInputError('group_by must be "product" or "category".')
    filters, sd, ed, categories = _filters(start_date, end_date, category, seller_id, product_term=product_term)
    scope = _scope(sd, ed, categories, product_term=product_term, group_by=group_by)
    if categories == []:
        return {'scope': scope, 'groups': []}
    items = completed_items(**filters)

    if group_by == 'product':
        price_rows = {(r['product_key'], r['norm_unit']): r for r in
                      items.annotate(product_key=_product_key(), norm_unit=normalized_unit())
                      .values('product_key', 'norm_unit')
                      .annotate(min_price=Min('price'), max_price=Max('price')).order_by()}
        rows = sorted(_grouped_product_rows(items), key=_SORT['orders'])
        hydrated = _hydrate(rows)
        for row, item in zip(rows, hydrated):
            extra = price_rows[(row['product_key'], row['norm_unit'])]
            item['min_transaction_price'] = _money(extra['min_price'])
            item['max_transaction_price'] = _money(extra['max_price'])
            item['sellers'] = 1
        return {'scope': scope, 'groups': hydrated}

    rows = (items.annotate(norm_unit=normalized_unit())
            .values('product__category__name', 'norm_unit')
            .annotate(qty_total=Sum('quantity'), revenue=Sum(_line_total()), orders=Count('order', distinct=True),
                      sellers=Count('seller', distinct=True), min_price=Min('price'), max_price=Max('price'))
            .order_by('product__category__name', 'norm_unit'))
    groups = [{
        'category': r['product__category__name'],
        'unit': r['norm_unit'],
        'quantity_sold': _qty(r['qty_total']),
        'completed_orders': r['orders'],
        'sellers': r['sellers'],
        'avg_transaction_price': _money(r['revenue'] / r['qty_total']) if r['qty_total'] else None,
        'min_transaction_price': _money(r['min_price']),
        'max_transaction_price': _money(r['max_price']),
    } for r in rows]
    return {'scope': scope, 'groups': groups}


# ── 9-10: sales activity ──────────────────────────────────────────────────


@read_only
def sales_activity(direction='highest', limit=10, start_date=None, end_date=None, category=None,
                   seller_id=None, min_listing_age_days=7) -> Dict:
    """
    Currently listed products ranked by completed orders in the window,
    including products with zero sales. "lowest" skips listings younger than
    `min_listing_age_days` (at the end of the window) so brand-new products
    are not reported as poor sellers. Activity = completed orders containing
    the product (unit-independent); quantity is shown per the product's unit.
    """
    from orders.models import Order
    from products.models import Product
    from products.services.visibility import publicly_listed
    from sellers.models import SellerProfile

    if direction not in ('highest', 'lowest'):
        raise AnalyticsInputError('direction must be "highest" or "lowest".')
    limit = _limit(limit)
    start, end, sd, ed = date_window(start_date, end_date)
    categories = resolve_categories(category)

    listed = publicly_listed(Product.objects.filter(seller__status=SellerProfile.Status.APPROVED))
    if seller_id is not None:
        listed = listed.filter(seller_id=seller_id)
    if categories is not None:
        listed = listed.filter(category_id__in=[cid for cid, _ in categories])
    products = Product.objects.filter(id__in=listed.values('id'))
    if direction == 'lowest':
        cutoff = (end or timezone.now()) - timedelta(days=max(0, int(min_listing_age_days)))
        products = products.filter(created_at__lte=cutoff)

    sale = Q(order_items__order__status=Order.Status.COMPLETED)
    if start is not None:
        sale &= Q(order_items__order__created_at__gte=start)
    if end is not None:
        sale &= Q(order_items__order__created_at__lt=end)

    # Quantity is deliberately not summed here: a product's past order lines
    # may use other units than its current one. Orders and pesos are unit-free.
    line_total = ExpressionWrapper(F('order_items__price') * F('order_items__quantity'),
                                   output_field=DecimalField(max_digits=16, decimal_places=2))
    annotated = products.annotate(
        completed_orders=Count('order_items__order', filter=sale, distinct=True),
        revenue=Coalesce(Sum(line_total, filter=sale), Value(Decimal('0')),
                         output_field=DecimalField(max_digits=16, decimal_places=2)),
    )
    ordering = (['-completed_orders', '-revenue', 'id'] if direction == 'highest'
                else ['completed_orders', 'revenue', 'created_at', 'id'])
    rows = annotated.order_by(*ordering).values(
        'id', 'name', 'category__name', 'seller_id', 'seller__shop_name',
        'completed_orders', 'revenue', 'created_at')[:limit]
    items = [{
        'rank': rank,
        'product_id': r['id'],
        'product_name': r['name'],
        'category': r['category__name'],
        'seller_id': r['seller_id'],
        'shop_name': r['seller__shop_name'],
        'completed_orders': r['completed_orders'],
        'revenue': _money(r['revenue']),
        'listed_since': timezone.localtime(r['created_at']).date().isoformat(),
    } for rank, r in enumerate(rows, start=1)]
    return {'scope': _scope(sd, ed, categories, direction=direction,
                            ranking='completed orders containing the product',
                            min_listing_age_days=min_listing_age_days if direction == 'lowest' else None),
            'items': items}


# ── 12: trends ────────────────────────────────────────────────────────────


def _period_starts(first: date, last: date, granularity: str) -> List[date]:
    if granularity == 'day':
        current = first
    elif granularity == 'week':
        current = first - timedelta(days=first.weekday())
    else:
        current = first.replace(day=1)
    out = []
    while current <= last:
        out.append(current)
        if granularity == 'day':
            current += timedelta(days=1)
        elif granularity == 'week':
            current += timedelta(days=7)
        else:
            current = (current.replace(day=28) + timedelta(days=4)).replace(day=1)
    return out


@read_only
def sales_trend(granularity='week', start_date=None, end_date=None, category=None, seller_id=None,
                product_term=None) -> Dict:
    """
    Completed orders, revenue and quantity-per-unit for each day/week/month in
    the window (default: the last 12 weeks / 30 days / 12 months), zero-filled,
    plus the same totals for the preceding period of equal length.
    """
    if granularity not in GRANULARITIES:
        raise AnalyticsInputError(f'granularity must be one of: {", ".join(GRANULARITIES)}.')
    today = timezone.localdate()
    end_d = _as_date(end_date, 'end_date') or today
    default_days = {'day': 29, 'week': 7 * 12 - 1, 'month': 365}[granularity]
    start_d = _as_date(start_date, 'start_date') or (end_d - timedelta(days=default_days))

    filters, sd, ed, categories = _filters(start_d, end_d, category, seller_id, product_term=product_term)
    scope = _scope(sd, ed, categories, granularity=granularity, product_term=product_term)
    if categories == []:
        return {'scope': scope, 'series': [], 'totals': None, 'previous_period': None}

    trunc = {'day': TruncDay, 'week': TruncWeek, 'month': TruncMonth}[granularity]
    tz = timezone.get_current_timezone()
    items = completed_items(**filters).annotate(period=trunc('order__created_at', tzinfo=tz))

    def local_day(value):
        # PostgreSQL returns the bucket in UTC; the label must be the local calendar day.
        return timezone.localtime(value, tz).date() if isinstance(value, datetime) else value

    per_period = {local_day(r['period']): r for r in
                  items.values('period').annotate(orders=Count('order', distinct=True),
                                                   sellers=Count('seller', distinct=True),
                                                   revenue=Sum(_line_total())).order_by()}
    quantities: Dict = {}
    for r in (items.annotate(norm_unit=normalized_unit()).values('period', 'norm_unit')
              .annotate(qty_total=Sum('quantity')).order_by()):
        key = local_day(r['period'])
        quantities.setdefault(key, {})[r['norm_unit']] = _qty(r['qty_total'])

    series = []
    for period in _period_starts(sd, ed, granularity):
        row = per_period.get(period, {})
        series.append({
            'period_start': period.isoformat(),
            'completed_orders': row.get('orders', 0) or 0,
            'sellers': row.get('sellers', 0) or 0,
            'revenue': _money(row.get('revenue')),
            'quantity_by_unit': quantities.get(period, {}),
        })

    def totals(qs):
        agg = qs.aggregate(orders=Count('order', distinct=True), revenue=Sum(_line_total()),
                           sellers=Count('seller', distinct=True))
        return {'completed_orders': agg['orders'] or 0, 'revenue': _money(agg['revenue']),
                'sellers': agg['sellers'] or 0}

    span = (ed - sd).days + 1
    prev_start, prev_end = sd - timedelta(days=span), sd - timedelta(days=1)
    prev_filters, _, _, _ = _filters(prev_start, prev_end, category, seller_id, product_term=product_term)
    return {
        'scope': scope,
        'series': series,
        'totals': totals(completed_items(**filters)),
        'previous_period': dict(totals(completed_items(**prev_filters)),
                                start_date=prev_start.isoformat(), end_date=prev_end.isoformat()),
    }
