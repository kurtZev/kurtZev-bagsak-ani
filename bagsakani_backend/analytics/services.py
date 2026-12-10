"""
Seller analytics computed from stored marketplace data only.

Sources:
    product views     products.ProductInteraction (VIEW), logged on product detail
    add to cart       products.ProductInteraction (CART), logged by the cart API
    orders / revenue  orders.OrderItem rows of the seller, excluding cancelled
    completed orders  orders in COMPLETED state

Nothing here is estimated or generated: an empty store reports zeros.
"""

import csv
import io
from datetime import datetime, time, timedelta
from decimal import Decimal

from django.db.models import Count, DecimalField, ExpressionWrapper, F, Sum
from django.db.models.functions import ExtractHour, TruncDate
from django.utils import timezone

CENT = Decimal('0.01')


def _line_total():
    return ExpressionWrapper(F('price') * F('quantity'), output_field=DecimalField(max_digits=14, decimal_places=2))


def _items(seller, start=None, end=None):
    from orders.models import Order, OrderItem

    qs = OrderItem.objects.filter(seller=seller).exclude(order__status=Order.Status.CANCELLED)
    if start is not None:
        qs = qs.filter(order__created_at__gte=start)
    if end is not None:
        qs = qs.filter(order__created_at__lt=end)
    return qs


def _qty(value):
    return str(Decimal(str(value or 0)).quantize(CENT))


def _money(value):
    return str((value or Decimal('0')).quantize(CENT))


def basic_sales_summary(seller):
    """The intentionally limited summary every seller gets."""
    from orders.models import Order

    now = timezone.now()
    items = _items(seller)
    totals = items.aggregate(revenue=Sum(_line_total()), orders=Count('order', distinct=True))
    last_30 = _items(seller, start=now - timedelta(days=30)).aggregate(
        revenue=Sum(_line_total()), orders=Count('order', distinct=True),
    )
    completed = items.filter(order__status=Order.Status.COMPLETED).aggregate(
        revenue=Sum(_line_total()), orders=Count('order', distinct=True),
    )
    return {
        'total_sales': _money(totals['revenue']),
        'total_orders': totals['orders'] or 0,
        'completed_orders': completed['orders'] or 0,
        'completed_revenue': _money(completed['revenue']),
        'last_30_days': {
            'revenue': _money(last_30['revenue']),
            'orders': last_30['orders'] or 0,
        },
    }


def advanced_store_analytics(seller, days=30):
    """Pro / Premium store analytics for the last ``days`` days."""
    from orders.models import Order
    from products.models import ProductInteraction

    now = timezone.now()
    start = now - timedelta(days=days)
    interactions = ProductInteraction.objects.filter(seller=seller, created_at__gte=start)
    views = interactions.filter(interaction_type=ProductInteraction.InteractionType.VIEW).count()
    carts = interactions.filter(interaction_type=ProductInteraction.InteractionType.CART).count()

    items = _items(seller, start=start)
    orders = items.values('order').distinct().count()
    completed = items.filter(order__status=Order.Status.COMPLETED).values('order').distinct().count()
    revenue = items.aggregate(total=Sum(_line_total()))['total']

    best_sellers = [
        {
            'product_id': row['product_id'],
            'product_name': row['product_name'],
            'quantity_sold': _qty(row['qty']),
            'revenue': _money(row['revenue']),
            'orders': row['orders'],
        }
        for row in items.values('product_id', 'product_name')
        .annotate(qty=Sum('quantity'), revenue=Sum(_line_total()), orders=Count('order', distinct=True))
        .order_by('-qty', '-revenue')[:5]
    ]

    tz = timezone.get_current_timezone()
    hour_counts = {
        row['hour']: row['orders']
        for row in items.annotate(hour=ExtractHour('order__created_at', tzinfo=tz))
        .values('hour').annotate(orders=Count('order', distinct=True))
    }
    peak_hours = [{'hour': hour, 'orders': hour_counts.get(hour, 0)} for hour in range(24)]
    busiest = sorted((h for h in peak_hours if h['orders']), key=lambda h: (-h['orders'], h['hour']))[:3]

    daily = [
        {'date': row['day'].isoformat(), 'orders': row['orders'], 'revenue': _money(row['revenue'])}
        for row in items.annotate(day=TruncDate('order__created_at', tzinfo=tz))
        .values('day').annotate(orders=Count('order', distinct=True), revenue=Sum(_line_total()))
        .order_by('day')
    ]

    return {
        'period_days': days,
        'period_start': start,
        'period_end': now,
        'product_views': views,
        'add_to_cart': carts,
        'orders': orders,
        'completed_orders': completed,
        'revenue': _money(revenue),
        # Share of add-to-cart events that became an order, 0-100.
        'cart_to_order_rate': round(orders / carts * 100, 1) if carts else None,
        'view_to_cart_rate': round(carts / views * 100, 1) if views else None,
        'best_selling_products': best_sellers,
        'peak_buying_hours': busiest,
        'orders_by_hour': peak_hours,
        'daily': daily,
    }


def parse_report_range(start_raw, end_raw, max_days=366):
    """``(start_datetime, end_datetime_exclusive, start_date, end_date)``; defaults to the last 30 days."""
    today = timezone.localdate()
    try:
        end_date = datetime.strptime(end_raw, '%Y-%m-%d').date() if end_raw else today
        start_date = datetime.strptime(start_raw, '%Y-%m-%d').date() if start_raw else end_date - timedelta(days=29)
    except ValueError:
        raise ValueError('Dates must look like 2026-09-01.')
    if start_date > end_date:
        raise ValueError('The start date must be on or before the end date.')
    if (end_date - start_date).days >= max_days:
        raise ValueError(f'A report can cover at most {max_days} days.')
    tz = timezone.get_current_timezone()
    start = timezone.make_aware(datetime.combine(start_date, time.min), tz)
    end = timezone.make_aware(datetime.combine(end_date + timedelta(days=1), time.min), tz)
    return start, end, start_date, end_date


def sales_report(seller, start, end, start_date, end_date):
    items = _items(seller, start=start, end=end).select_related('order').order_by('order__created_at', 'id')
    lines = []
    for item in items:
        lines.append({
            'date': timezone.localtime(item.order.created_at).strftime('%Y-%m-%d %H:%M'),
            'order_number': item.order.order_number,
            'status': item.order.status,
            'product': item.product_name + (f' ({item.variant_label})' if item.variant_label else ''),
            'quantity': str(item.quantity),
            'unit': item.unit,
            'unit_price': _money(item.price),
            'line_total': _money(item.price * item.quantity),
        })

    per_product = [
        {
            'product_name': row['product_name'],
            'quantity_sold': _qty(row['qty']),
            'revenue': _money(row['revenue']),
        }
        for row in items.order_by().values('product_name')
        .annotate(qty=Sum('quantity'), revenue=Sum(_line_total()))
        .order_by('-revenue')
    ]
    totals = items.order_by().aggregate(revenue=Sum(_line_total()), orders=Count('order', distinct=True), qty=Sum('quantity'))

    # Walk-in sales (farm tools): their own line, no BagsakAni fee, never in statements.
    from farmtools.models import WalkInLine

    walk_in = WalkInLine.objects.filter(sale__seller=seller).select_related('sale').order_by('sale__sold_at', 'id')
    if start is not None:
        walk_in = walk_in.filter(sale__sold_at__gte=start)
    if end is not None:
        walk_in = walk_in.filter(sale__sold_at__lt=end)
    walk_in_total = Decimal('0')
    walk_in_sales = set()
    for line in walk_in:
        walk_in_total += line.line_total
        walk_in_sales.add(line.sale_id)
        lines.append({
            'date': timezone.localtime(line.sale.sold_at).strftime('%Y-%m-%d %H:%M'),
            'order_number': line.sale.number,
            'status': 'WALK-IN',
            'product': line.product_name + (f' ({line.variant_label})' if line.variant_label else ''),
            'quantity': str(line.quantity),
            'unit': line.unit,
            'unit_price': _money(line.unit_price),
            'line_total': _money(line.line_total),
        })
    return {
        'walk_in_sales': _money(walk_in_total),
        'walk_in_count': len(walk_in_sales),
        'shop_name': seller.shop_name,
        'start_date': start_date.isoformat(),
        'end_date': end_date.isoformat(),
        'total_orders': totals['orders'] or 0,
        'total_quantity_sold': _qty(totals['qty']),
        'total_sales': _money(totals['revenue']),
        'best_selling_products': per_product[:5],
        'products': per_product,
        'lines': lines,
    }


def sales_report_csv(report):
    out = io.StringIO()
    writer = csv.writer(out)
    writer.writerow(['BagSakAni Sales Report'])
    writer.writerow(['Shop', report['shop_name']])
    writer.writerow(['Date range', f"{report['start_date']} to {report['end_date']}"])
    writer.writerow(['Total orders', report['total_orders']])
    writer.writerow(['Total quantity sold', report['total_quantity_sold']])
    writer.writerow(['Total sales (PHP)', report['total_sales']])
    writer.writerow(['Walk-in sales at the farm (PHP, no BagsakAni fee)', report.get('walk_in_sales', '0.00')])
    writer.writerow([])
    writer.writerow(['Products sold'])
    writer.writerow(['Product', 'Quantity sold', 'Revenue (PHP)'])
    for row in report['products']:
        writer.writerow([row['product_name'], row['quantity_sold'], row['revenue']])
    writer.writerow([])
    writer.writerow(['Orders'])
    writer.writerow(['Date', 'Order #', 'Status', 'Product', 'Quantity', 'Unit', 'Unit price (PHP)', 'Line total (PHP)'])
    for line in report['lines']:
        writer.writerow([
            line['date'], line['order_number'], line['status'], line['product'],
            line['quantity'], line['unit'], line['unit_price'], line['line_total'],
        ])
    # Excel opens a UTF-8 CSV with a BOM correctly (₱, ñ).
    return '\ufeff' + out.getvalue()
