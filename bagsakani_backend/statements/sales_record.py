"""
The farm's "Sales record": totals of orders completed in the BagsakAni app for
one month or one year, by product, as a PDF with a check code.

A lender (for example Landbank or ACPC loan programs) or the municipal
agriculture office can type the code on the public /verify/ page, which shows
only the farm name, the period and the totals; never the buyers, orders or
products.

Counts: order lines of this farm whose order is COMPLETED and finished inside
the period (Philippine time), less refunds and dispute settlements recorded
for the farm in the period. Sales made outside the app are simply not in the
app, so they are not counted.
"""
import secrets
from datetime import date, datetime, time, timedelta
from decimal import Decimal
from zoneinfo import ZoneInfo

from django.utils import timezone

from .models import FinancialAdjustment, SalesRecord

MANILA = ZoneInfo('Asia/Manila')
ZERO = Decimal('0.00')
# No 0/O, 1/I/L: easy to read out over the phone.
ALPHABET = 'ABCDEFGHJKMNPQRSTUVWXYZ23456789'
LOAN_NOTE = ('You can show this record when you apply for a farm loan (for example Landbank or ACPC loan '
             'programs) or for a government farm program.')


class SalesRecordError(Exception):
    pass


def new_code():
    raw = ''.join(secrets.choice(ALPHABET) for _ in range(12))
    return f'BA-{raw[:4]}-{raw[4:8]}-{raw[8:]}'


def normalize_code(value):
    """'ba 7kq2-...' -> 'BA-7KQ2-....'; '' when it cannot be a code."""
    raw = ''.join(ch for ch in str(value or '').upper() if ch.isalnum())
    if raw.startswith('BA'):
        raw = raw[2:]
    if len(raw) != 12 or any(ch not in ALPHABET for ch in raw):
        return ''
    return f'BA-{raw[:4]}-{raw[4:8]}-{raw[8:]}'


def period_bounds(kind, value):
    """('MONTH', '2026-11') or ('YEAR', '2026') -> (first day, last day)."""
    kind = (kind or '').upper()
    try:
        if kind == SalesRecord.Period.MONTH:
            year, month = (int(x) for x in str(value).split('-')[:2])
            start = date(year, month, 1)
            end = (date(year + month // 12, month % 12 + 1, 1)) - timedelta(days=1)
        elif kind == SalesRecord.Period.YEAR:
            start = date(int(value), 1, 1)
            end = date(int(value), 12, 31)
        else:
            raise SalesRecordError('Choose a month or a year.')
    except (TypeError, ValueError):
        raise SalesRecordError('Choose a month like 2026-11 or a year like 2026.')
    if start > timezone.localdate():
        raise SalesRecordError('That period has not started yet.')
    if start.year < 2020:
        raise SalesRecordError('Choose a month or a year from 2020.')
    return kind, start, end


def _aware(day):
    return datetime.combine(day, time.min, tzinfo=MANILA)


def totals(seller, start, end, now=None):
    from orders.models import Order, OrderItem

    now = now or timezone.now()
    start_at, end_at = _aware(start), min(_aware(end + timedelta(days=1)), now)
    items = (OrderItem.objects.filter(seller=seller, order__status=Order.Status.COMPLETED,
                                      order__completed_at__gte=start_at, order__completed_at__lt=end_at)
             .select_related('order').order_by('product_name', 'id'))
    products = {}
    orders = set()
    gross = ZERO
    for item in items:
        amount = (item.quantity * item.price).quantize(Decimal('0.01'))
        key = (item.product_name, item.unit or '')
        row = products.setdefault(key, {'product': item.product_name, 'unit': item.unit or '',
                                        'quantity': Decimal('0'), 'amount': ZERO, 'orders': set()})
        row['quantity'] += Decimal(str(item.quantity))
        row['amount'] += amount
        row['orders'].add(item.order_id)
        orders.add(item.order_id)
        gross += amount
    refunds = sum((a.gross_amount for a in FinancialAdjustment.objects.filter(
        seller=seller, kind__in=[FinancialAdjustment.Kind.REFUND, FinancialAdjustment.Kind.DISPUTE],
        effective_at__gte=start_at, effective_at__lt=end_at)), ZERO)
    rows = sorted(products.values(), key=lambda r: (-r['amount'], r['product']))
    return {
        'orders_count': len(orders),
        'gross_sales': gross,
        'refunds': refunds,
        'total_sales': gross + refunds,
        'products': [{'product': r['product'], 'unit': r['unit'], 'quantity': str(r['quantity'].normalize()),
                      'orders': len(r['orders']), 'amount': str(r['amount'])} for r in rows],
        'as_of': end_at,
    }


def _place(seller):
    """Town of the farm's latest producer verification (verified or provisional), else ''."""
    from producers.models import ProducerVerification

    pv = (ProducerVerification.objects.filter(seller=seller, status__in=ProducerVerification.CLEARED_STATUSES)
          .select_related('municipality').order_by('-decided_at', '-id').first())
    return str(pv.municipality) if pv else ''


def issue(seller, kind, value, user=None, now=None):
    """The record for that period. Same numbers as the last one issued: the same code is reused."""
    kind, start, end = period_bounds(kind, value)
    t = totals(seller, start, end, now=now)
    last = SalesRecord.objects.filter(seller=seller, period_kind=kind, period_start=start).order_by('-created_at').first()
    if last and (last.orders_count, last.gross_sales, last.refunds, last.products) == (
            t['orders_count'], t['gross_sales'], t['refunds'], t['products']):
        return last
    place = _place(seller)
    for _ in range(5):
        code = new_code()
        if not SalesRecord.objects.filter(code=code).exists():
            break
    return SalesRecord.objects.create(
        code=code, seller=seller, period_kind=kind, period_start=start, period_end=end, as_of=t['as_of'],
        farm_name=seller.shop_name or '', owner_name=(getattr(seller, 'owner_name', '') or getattr(seller.user, 'name', '') or '')[:200], place=place[:200],
        orders_count=t['orders_count'], gross_sales=t['gross_sales'], refunds=t['refunds'],
        total_sales=t['total_sales'], products=t['products'], created_by=user,
    )


def is_partial(record):
    return record.as_of < _aware(record.period_end + timedelta(days=1))


def public_view(record):
    """What the verify page may show: farm name, period, totals. Nothing about buyers or products."""
    return {
        'code': record.code,
        'farm_name': record.farm_name,
        'period': record.period_label,
        'period_start': record.period_start.isoformat(),
        'period_end': record.period_end.isoformat(),
        'so_far': is_partial(record),
        'as_of': record.as_of.astimezone(MANILA).strftime('%b %d, %Y'),
        'completed_orders': record.orders_count,
        'total_sales': str(record.total_sales),
        'issued': record.created_at.astimezone(MANILA).strftime('%b %d, %Y'),
    }
