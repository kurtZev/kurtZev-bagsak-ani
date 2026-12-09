"""
Monthly summary for an agriculture office (MAO town, PAO province, DA region)
and a ranking of towns. Aggregates only: never a farmer's name, a buyer, or
one farm's sales.

Recognition only. No cash, gift or commission ever goes to a public official
(RA 6713, RA 3019): the office gets numbers, a certificate-style summary and
less paperwork.

A farmer belongs to a town through their producer verification there
(verified or provisional). "Onboarded" counts every farmer who applied in the
town; "active store" means at least one order completed in the app that month.
"""
from datetime import date, datetime, time, timedelta
from decimal import ROUND_HALF_UP, Decimal
from zoneinfo import ZoneInfo

from django.db.models import Q
from django.utils import timezone

from .models import Municipality, ProducerVerification as PV

MANILA = ZoneInfo('Asia/Manila')
ZERO = Decimal('0.00')
CENT = Decimal('0.01')
TOP_PRODUCTS = 10


def month_start(value=None):
    """'2026-11' -> date(2026, 11, 1); default: the month before this one (the last full month)."""
    if value:
        try:
            year, month = (int(x) for x in str(value).split('-')[:2])
            return date(year, month, 1)
        except (TypeError, ValueError):
            pass
    today = timezone.localdate()
    first = today.replace(day=1)
    return (first - timedelta(days=1)).replace(day=1)


def month_bounds(start):
    end = date(start.year + start.month // 12, start.month % 12 + 1, 1)
    return (datetime.combine(start, time.min, tzinfo=MANILA), datetime.combine(end, time.min, tzinfo=MANILA))


def _sellers(towns, *, cleared, before=None):
    qs = PV.objects.filter(municipality__in=towns)
    if cleared:
        qs = qs.filter(status__in=PV.CLEARED_STATUSES)
        if before is not None:
            qs = qs.filter(Q(decided_at__lt=before) | Q(decided_at__isnull=True, submitted_at__lt=before))
    elif before is not None:
        qs = qs.filter(submitted_at__lt=before)
    return set(qs.values_list('seller_id', flat=True))


def _area_for(towns):
    from prices.areas import resolve_code

    towns = list(towns[:2])
    if len(towns) == 1 and towns[0].psgc_code:
        return resolve_code(towns[0].psgc_code)
    return None


def _price_vs_da(commodity, avg_price, unit, area):
    """{'da_high', 'da_unit', 'label', 'diff_percent'} or None when there is no recent DA price here."""
    if commodity is None or area is None or not avg_price:
        return None
    from prices.models import PriceType
    from prices.services import local_price, per_reference_unit

    retail = local_price(commodity, PriceType.RETAIL, area)
    if retail is None or retail['stale'] or not retail['high']:
        return None
    restated = per_reference_unit(commodity, avg_price, unit, retail['unit'])
    if restated is None:
        return None
    diff = ((restated / retail['high'] - 1) * 100).quantize(Decimal('1'), rounding=ROUND_HALF_UP)
    return {'da_high': str(retail['high']), 'da_unit': retail['unit'], 'label': retail['label'],
            'diff_percent': int(diff)}


def summary(towns, start):
    """Numbers for the towns in ``towns`` (a queryset) for the month starting ``start``."""
    from orders.models import Order, OrderItem

    start_at, end_at = month_bounds(start)
    verified = _sellers(towns, cleared=True, before=end_at)
    verified_before = _sellers(towns, cleared=True, before=start_at)
    onboarded = _sellers(towns, cleared=False, before=end_at)
    items = (OrderItem.objects.filter(seller_id__in=verified, order__status=Order.Status.COMPLETED,
                                      order__completed_at__gte=start_at, order__completed_at__lt=end_at)
             .select_related('product__commodity'))
    orders, stores, pesos = set(), set(), ZERO
    products = {}
    for item in items:
        amount = (item.quantity * item.price).quantize(CENT, rounding=ROUND_HALF_UP)
        orders.add(item.order_id)
        stores.add(item.seller_id)
        pesos += amount
        key = (item.product_name.strip().lower(), item.unit or '')
        row = products.setdefault(key, {'product': item.product_name.strip(), 'unit': item.unit or '',
                                        'quantity': Decimal('0'), 'amount': ZERO, 'farms': set(),
                                        'commodity': None})
        row['quantity'] += Decimal(str(item.quantity))
        row['amount'] += amount
        row['farms'].add(item.seller_id)
        if row['commodity'] is None and item.product_id and item.product.commodity_id:
            row['commodity'] = item.product.commodity
    area = _area_for(towns)
    top = []
    for row in sorted(products.values(), key=lambda r: (-r['amount'], r['product']))[:TOP_PRODUCTS]:
        avg = (row['amount'] / row['quantity']).quantize(CENT) if row['quantity'] else None
        top.append({
            'product': row['product'], 'unit': row['unit'], 'quantity': f"{row['quantity'].normalize():f}",
            'amount': str(row['amount']), 'average_price': str(avg) if avg is not None else '',
            # Fewer than 3 farms: no per-product peso total could point to one farm.
            'farms': len(row['farms']) if len(row['farms']) >= 3 else '1-2',
            'da': _price_vs_da(row['commodity'], avg, row['unit'], area),
        })
    return {
        'month': start.strftime('%B %Y'),
        'month_value': start.strftime('%Y-%m'),
        'farmers_onboarded': len(onboarded),
        'farmers_verified': len(verified),
        'farmers_verified_new': len(verified - verified_before),
        'active_stores': len(stores),
        'completed_orders': len(orders),
        'sales_pesos': str(pesos),
        'top_products': top,
    }


def ranking(towns, start):
    """Towns ranked by farmers verified, then active stores. Counts only."""
    rows = []
    for town in towns:
        s = summary(Municipality.objects.filter(pk=town.pk), start)
        rows.append({'town': town.name, 'province': town.province, 'farmers_verified': s['farmers_verified'],
                     'farmers_onboarded': s['farmers_onboarded'], 'active_stores': s['active_stores']})
    rows.sort(key=lambda r: (-r['farmers_verified'], -r['active_stores'], r['town']))
    for rank, row in enumerate(rows, start=1):
        row['rank'] = rank
    return rows


def ranking_towns(membership=None, province_code=''):
    """The towns to rank: the office's province (MAO/PAO), its region (DA), or a chosen province (staff)."""
    from .models import OfficeStaff

    qs = Municipality.objects.filter(is_active=True)
    if membership is None:
        return qs.filter(psgc_province__code=province_code) if province_code else qs
    if membership.level == OfficeStaff.Level.MAO:
        town = membership.municipality
        if town.psgc_province_id:
            return qs.filter(psgc_province_id=town.psgc_province_id)
        return qs.filter(province=town.province) if town.province else qs.filter(pk=town.pk)
    if membership.level == OfficeStaff.Level.PAO:
        return qs.filter(psgc_province_id=membership.province_id)
    return qs.filter(psgc_region_id=membership.region_id)


def csv_sections(scope_name, s):
    return [
        {'title': f'BagsakAni summary: {scope_name}, {s["month"]}', 'columns': ['Measure', 'Value'], 'rows': [
            ['Farmers onboarded (applied)', s['farmers_onboarded']],
            ['Farmers verified (to month end)', s['farmers_verified']],
            ['Newly verified this month', s['farmers_verified_new']],
            ['Active stores (sold in the app this month)', s['active_stores']],
            ['Completed orders', s['completed_orders']],
            ['Sales in the app (PHP)', s['sales_pesos']],
        ]},
        {'title': 'Top products', 'columns': ['Product', 'Unit', 'Quantity', 'Sales (PHP)', 'Average price',
                                              'Farms', 'DA price', 'Compared with DA'],
         'rows': [[p['product'], p['unit'], p['quantity'], p['amount'], p['average_price'], p['farms'],
                   (f"{p['da']['da_high']}/{p['da']['da_unit']}" if p['da'] else ''),
                   (f"{p['da']['diff_percent']:+d}%" if p['da'] else '')] for p in s['top_products']]},
    ]


def summary_pdf(scope_name, office_label, s):
    """Certificate-style 'Municipality summary' for the month. Aggregates only."""
    from statements.pdf import GREEN, GREY, MARGIN, PAGE_H, PAGE_W, _Doc, _peso

    doc = _Doc()
    right = PAGE_W - MARGIN
    doc.rect(0, PAGE_H - 90, PAGE_W, 90, GREEN)
    doc.text(MARGIN, PAGE_H - 40, 'BagsakAni', size=20, bold=True, rgb=(1, 1, 1))
    doc.text(MARGIN, PAGE_H - 62, f'{office_label} summary', size=13, rgb=(1, 1, 1))
    doc.text(right, PAGE_H - 40, s['month'], size=13, bold=True, rgb=(1, 1, 1), right=True)
    doc.y = PAGE_H - 130
    doc.text(MARGIN, doc.y, 'In recognition of', size=11, rgb=GREY)
    doc.y -= 24
    doc.text(MARGIN, doc.y, scope_name, size=18, bold=True, rgb=GREEN, width=right - MARGIN)
    doc.y -= 22
    doc.text(MARGIN, doc.y, f'for helping local farmers sell through BagsakAni in {s["month"]}.', size=11)
    doc.y -= 34
    rows = [
        ('Farmers onboarded', str(s['farmers_onboarded'])),
        ('Farmers verified (newly verified this month)', f"{s['farmers_verified']} ({s['farmers_verified_new']})"),
        ('Active stores this month', str(s['active_stores'])),
        ('Orders completed in the app', str(s['completed_orders'])),
        ('Sales in the app', _peso(Decimal(s['sales_pesos']))),
    ]
    top = doc.y
    doc.rect(MARGIN, top - 20 * len(rows) - 12, right - MARGIN, 20 * len(rows) + 16)
    doc.y = top - 4
    for label, value in rows:
        doc.text(MARGIN + 12, doc.y - 10, label, size=11)
        doc.text(right - 12, doc.y - 10, value, size=11, bold=True, right=True)
        doc.y -= 20
    doc.y -= 30
    doc.text(MARGIN, doc.y, 'Top products', size=11, bold=True)
    doc.y -= 16
    for p in s['top_products'][:8]:
        compare = ''
        if p['da']:
            compare = f"  (DA {p['da']['da_high']}/{p['da']['da_unit']}: {p['da']['diff_percent']:+d}%)"
        doc.text(MARGIN + 8, doc.y, f"{p['product']}: {p['quantity']} {p['unit']}{compare}", size=9,
                 width=right - MARGIN - 120)
        doc.text(right, doc.y, _peso(Decimal(p['amount'])), size=9, right=True)
        doc.y -= 13
    if not s['top_products']:
        doc.text(MARGIN + 8, doc.y, 'No orders completed in the app this month.', size=9, rgb=GREY)
    for i, note in enumerate([
        'Totals only. No farmer, buyer or single farm can be identified from this summary.',
        'Counts orders completed in the BagsakAni app. Issued for recognition; no payment or gift is attached.',
    ]):
        doc.text(MARGIN, 50 - i * 11, note, size=7.5, rgb=GREY)
    return doc.render(title=f'{office_label} summary')
