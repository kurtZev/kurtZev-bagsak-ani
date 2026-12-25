"""
What BagsakAni owes SmartPath for a month (owner 2026-12-10).

    share = goods sold x share percent / 100, rounded half-up to centavos,
            but at least the monthly minimum; only from the month in
            MarketSettings.smartpath_share_from (0 before it)
    seats = the farmers' own-vehicle seat fees BagsakAni COLLECTED for SmartPath
            (seats paid before 2026-12-10, paid_to 'bagsakani'); on top of the
            share, not part of the minimum. Seats paid to SmartPath directly
            are shown for information only: BagsakAni never held that money.
    due   = share + seats

Owner 2026-12-10: 2%, at least PHP 5,000 a month, from January 2027.

The same numbers SmartPath Ops works out from the keyed report
(report.build): goods sold and seats come from report.figures, the terms
from MarketSettings. Managed by SmartPath plan fees are shown apart and are
not in `due`. `paid` is only what BagsakAni recorded; SmartPath confirms each
payment in its own system.
"""
from datetime import date
from decimal import ROUND_HALF_UP, Decimal

from . import report

ZERO = Decimal('0.00')
CENT = Decimal('0.01')
MONTH_NAMES = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September',
               'October', 'November', 'December']


def month_label(text):
    y, m = int(text[:4]), int(text[5:7])
    return f'{MONTH_NAMES[m - 1]} {y}'


def terms():
    from market.models import MarketSettings

    s = MarketSettings.get()
    return (Decimal(s.smartpath_share_percent).quantize(CENT), Decimal(s.smartpath_monthly_minimum).quantize(CENT),
            s.smartpath_share_from, s.smartpath_pay_to_note)


def terms_json():
    pct, minimum, start, _ = terms()
    return {'share_percent': str(pct), 'monthly_minimum': str(minimum), 'share_from': start}


def _payments(month):
    from .models import SmartPathPayment

    return SmartPathPayment.objects.filter(month=month, voided_at__isnull=True).order_by('paid_on', 'id')


def payments_reported(month):
    return [{'amount': str(p.amount), 'paid_on': p.paid_on.isoformat(), 'reference': p.reference}
            for p in _payments(month)]


def share_of(goods, pct, minimum, month, start):
    """(share, percent part, minimum applied?) for the month."""
    if month < start:
        return ZERO, ZERO, False
    part = (Decimal(goods) * pct / Decimal('100')).quantize(CENT, rounding=ROUND_HALF_UP)
    if part < minimum:
        return minimum, part, True
    return part, part, False


def bill_for(first: date, figures=None):
    data = figures or report.figures(first)
    month = data['month']
    pct, minimum, start, pay_to = terms()
    goods = Decimal(data['goods_sold'])
    share, share_part, minimum_applies = share_of(goods, pct, minimum, month, start)
    seats = data['farmer_delivery_seats']
    seat_fees = Decimal(seats['collected_fees'])
    due = share + seat_fees
    payments = list(_payments(month))
    paid = sum((p.amount for p in payments), ZERO)

    # Internal Super Admin remittance split (never itemized on buyer/seller receipts;
    # buyers & sellers see one unified "Service fee").
    service_fee_total = (Decimal(data.get('buyer_platform_fees') or ZERO)
                         + Decimal(data.get('bagsakani_commission') or ZERO)).quantize(CENT, rounding=ROUND_HALF_UP)
    founders_pct = Decimal('5.00')
    tax_reserve_pct = Decimal('15.00')  # 12% VAT + 3% withholding/tax buffer
    founders_share = (service_fee_total * founders_pct / Decimal('100')).quantize(CENT, rounding=ROUND_HALF_UP)
    wowfund_share = Decimal(data.get('wowfund') or ZERO).quantize(CENT, rounding=ROUND_HALF_UP)
    tax_reserve = (service_fee_total * tax_reserve_pct / Decimal('100')).quantize(CENT, rounding=ROUND_HALF_UP)
    smartpath_net = max(ZERO, (service_fee_total - founders_share - wowfund_share - tax_reserve).quantize(CENT, rounding=ROUND_HALF_UP))

    return {
        'month': month,
        'month_label': month_label(month),
        'orders_completed': data['orders_completed'],
        'goods_sold': goods,
        'share_percent': pct,
        'monthly_minimum': minimum,
        'share_part': share_part,
        'minimum_applies': minimum_applies,
        'share_from': start,
        'share_from_label': month_label(start),
        'share_applies': month >= start,
        'share': share,
        'seats': seats['seats'],
        'seat_free_trials': seats['free_trials'],
        'seat_fees': seat_fees,
        'seat_fees_direct': Decimal(seats['direct_fees']),
        'due': due,
        'paid': paid,
        'balance': due - paid,
        'payments': payments,
        'managed_stores': data.get('managed_stores'),
        'pay_to_note': pay_to,
        'service_fee_total': service_fee_total,
        'founders_pct': founders_pct,
        'founders_share': founders_share,
        'wowfund_share': wowfund_share,
        'tax_reserve_pct': tax_reserve_pct,
        'tax_reserve': tax_reserve,
        'smartpath_net': smartpath_net,
    }


def recent_months(today: date, count=13):
    """The current month and the 12 before it, newest first."""
    y, m = today.year, today.month
    out = []
    for _ in range(count):
        out.append(date(y, m, 1))
        y, m = (y - 1, 12) if m == 1 else (y, m - 1)
    return out
