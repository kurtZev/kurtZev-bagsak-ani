"""
SmartPath income report (owner 2026-12-10, "SmartPath income board").

Read only. What SmartPath Ops needs each month to work out SmartPath's income
from BagsakAni. Agreed 2026-12-10: SmartPath's share of goods sold (2%, at
least PHP 5,000 a month, from January 2027) plus the farmers' own-vehicle seat fees BagsakAni collects. The
report gives the figures, the terms (smartpath_terms) and what BagsakAni
recorded as paid (payments_reported); smartpath_income/bill.py works out the
same bill for BagsakAni Admin:

- goods sold: completed orders (by completed time, Philippine month)
- Women towns: towns with a WoWFund entry that month (the Women link)
- farmer delivery seats: own-vehicle seats started that month (SmartPath
  Delivery subscriptions; free trial months counted apart). Since 2026-12-10
  the farmer pays SmartPath directly (direct_fees); earlier ones were
  collected by BagsakAni (collected_fees), which owes them to SmartPath
- Managed by SmartPath plan fees, only when the `managed` app is installed

Nothing here changes any record.
"""
from datetime import date, datetime, time
from decimal import Decimal
from zoneinfo import ZoneInfo

from django.apps import apps
from django.db import connection
from django.db.models import Count, Q, Sum
from django.utils import timezone

MANILA = ZoneInfo('Asia/Manila')
ZERO = Decimal('0.00')


def month_bounds(first: date):
    """Aware datetimes for [first day 00:00, next month 00:00) in Manila."""
    start = datetime.combine(first, time.min, tzinfo=MANILA)
    nxt = date(first.year + (first.month == 12), first.month % 12 + 1, 1)
    return start, datetime.combine(nxt, time.min, tzinfo=MANILA)


def parse_month(text):
    """'2026-12' or '2026-12-15' -> date(2026, 12, 1). Raises ValueError."""
    text = (text or '').strip()
    if len(text) == 7:
        text += '-01'
    d = date.fromisoformat(text)
    if d.year < 2020 or d.year > 2100:
        raise ValueError('month out of range')
    return d.replace(day=1)


def _money(v):
    return str((v or ZERO).quantize(Decimal('0.01')))


def figures(first: date):
    """The month's figures from BagsakAni's own records (no terms, no payments)."""
    from market.models import DeliverySeatSubscription, WoWFundEntry
    from orders.models import Order

    start, end = month_bounds(first)
    done = Order.objects.filter(status=Order.Status.COMPLETED, completed_at__gte=start, completed_at__lt=end)
    g = done.aggregate(n=Count('id'), goods=Sum('subtotal'), discounts=Sum('member_discount_amount'),
                       commission=Sum('commission_amount'), buyer_fees=Sum('buyer_platform_fee'),
                       wowfund=Sum('wowfund_amount'))

    towns = sorted({t for t in WoWFundEntry.objects.filter(created_at__gte=start, created_at__lt=end)
                    .values_list('area_name', flat=True) if t})

    seats = DeliverySeatSubscription.objects.filter(starts_at__gte=start, starts_at__lt=end)
    def seat_part(kind, split=False):
        q = seats.filter(kind=kind)
        paid = Q(is_trial=False)
        s = q.aggregate(paid=Count('id', filter=paid), trial=Count('id', filter=Q(is_trial=True)),
                        fees=Sum('monthly_fee', filter=paid),
                        with_ref=Count('id', filter=paid & ~Q(payment_reference='')),
                        direct=Sum('monthly_fee', filter=paid & Q(paid_to=DeliverySeatSubscription.PaidTo.SMARTPATH)),
                        collected=Sum('monthly_fee', filter=paid & Q(paid_to=DeliverySeatSubscription.PaidTo.BAGSAKANI)))
        out = {'seats': s['paid'] or 0, 'free_trials': s['trial'] or 0, 'fees': _money(s['fees']),
               'with_payment_reference': s['with_ref'] or 0}
        if split:
            # Since 2026-12-10 the farmer pays SmartPath directly (direct_fees, confirmed by SmartPath);
            # seats paid before that went to BagsakAni's account (collected_fees, on BagsakAni's bill).
            out['direct_fees'] = _money(s['direct'])
            out['collected_fees'] = _money(s['collected'])
        return out

    managed = None
    Charge = apps.get_model('managed', 'ManagedStoreCharge') if apps.is_installed('managed') else None
    if Charge is not None and Charge._meta.db_table in connection.introspection.table_names():
        m = Charge.objects.filter(month=first).aggregate(
            total=Sum('amount'), paid=Sum('amount', filter=Q(status='paid')),
            owed=Sum('amount', filter=Q(status='owed')), waived=Sum('amount', filter=Q(status='waived')),
            stores=Count('seller_id', distinct=True))
        managed = {'total': _money(m['total']), 'paid': _money(m['paid']), 'owed': _money(m['owed']),
                   'waived': _money(m['waived']), 'stores': m['stores'] or 0}

    return {
        'source': 'bagsakani',
        'month': first.strftime('%Y-%m'),
        'generated_at': timezone.now().isoformat(),
        'orders_completed': g['n'] or 0,
        'goods_sold': _money(g['goods']),
        'member_discounts': _money(g['discounts']),
        # BagsakAni's own money (shown for context, never counted as SmartPath's).
        'bagsakani_commission': _money(g['commission']),
        'buyer_platform_fees': _money(g['buyer_fees']),
        'wowfund': _money(g['wowfund']),
        'women_towns': len(towns),
        'women_town_names': towns,
        'farmer_delivery_seats': seat_part(DeliverySeatSubscription.SeatKind.FARMER_OWN_VEHICLE, split=True),
        'group_rider_seats': seat_part(DeliverySeatSubscription.SeatKind.WOMEN_GROUP),
        'managed_stores': managed,
    }


def build(first: date):
    """The keyed report SmartPath Ops reads: the figures, the agreed terms and
    what BagsakAni recorded as paid to SmartPath for that month."""
    from . import bill

    data = figures(first)
    data['smartpath_terms'] = bill.terms_json()
    data['payments_reported'] = bill.payments_reported(data['month'])
    return data
