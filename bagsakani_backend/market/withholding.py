"""
BIR RR 16-2023 creditable withholding tax for marketplace seller payouts.

- OFF by default (MarketSettings.withholding_enabled = False) until the owner's
  accountant confirms.
- When ON: withholds 1% of half (50%) of seller payouts (goods only — never
  delivery fares), unless the seller uploaded a Sworn Declaration of gross
  remittances <= PHP 500,000 for that calendar year.
- Quarterly per-seller summary and CSV export for BIR Form 2307 preparation.
"""
import csv
import io
from datetime import date, datetime, time, timedelta
from decimal import ROUND_HALF_UP, Decimal
from zoneinfo import ZoneInfo

from django.utils import timezone

from .models import MarketSettings, SellerBalanceEntry, SellerTaxProfile

MANILA = ZoneInfo('Asia/Manila')
CENT = Decimal('0.01')
ZERO = Decimal('0.00')


def _q(val):
    return Decimal(str(val)).quantize(CENT, rounding=ROUND_HALF_UP)


def compute_withholding(seller, gross_goods_amount, at=None, cfg=None):
    """
    Returns the BIR RR 16-2023 withholding tax for a seller's goods payout,
    or 0.00 when withholding_enabled is False or the seller is exempt for the year.
    """
    cfg = cfg or MarketSettings.get()
    if not cfg.withholding_enabled:
        return ZERO
    gross = _q(gross_goods_amount)
    if gross <= ZERO:
        return ZERO

    now = (at or timezone.now()).astimezone(MANILA)
    profile = SellerTaxProfile.objects.filter(seller=seller).first()
    if profile is not None and profile.is_exempt_for_year(now.year):
        return ZERO

    half_pct = Decimal(str(cfg.withholding_half_base_percent or Decimal('50.00')))
    rate_pct = Decimal(str(cfg.withholding_rate_percent or Decimal('1.00')))
    taxable_half = gross * half_pct / Decimal('100')
    return _q(taxable_half * rate_pct / Decimal('100'))


def apply_order_withholding(order, seller, gross_goods_amount, now=None):
    """
    Records a WITHHOLDING_TAX debit entry on the seller's ledger when
    MarketSettings.withholding_enabled is True and the seller is not exempt.
    Idempotent per (order, seller). Goods only — never delivery fares.
    """
    tax = compute_withholding(seller, gross_goods_amount, at=now)
    if tax <= ZERO:
        return ZERO
    SellerBalanceEntry.objects.get_or_create(
        idempotency_key=f'withholding:order:{order.pk}:seller:{seller.pk}',
        defaults={
            'seller': seller,
            'kind': SellerBalanceEntry.Kind.WITHHOLDING_TAX,
            'amount': -tax,
            'order': order,
            'note': f'BIR RR 16-2023 withholding on {order.order_number} (goods PHP {_q(gross_goods_amount)})',
        },
    )
    return tax


def quarter_bounds(year, quarter):
    year = int(year)
    quarter = int(quarter)
    if quarter not in (1, 2, 3, 4):
        raise ValueError('Quarter must be 1, 2, 3, or 4.')
    start_month = (quarter - 1) * 3 + 1
    start = date(year, start_month, 1)
    if quarter == 4:
        end = date(year, 12, 31)
    else:
        end = date(year, start_month + 3, 1) - timedelta(days=1)
    return start, end


def quarterly_summary(year, quarter):
    """
    Per-seller quarterly summary for BIR Form 2307 preparation.
    Aggregates ONLINE goods payouts (SALE_CREDIT) and WITHHOLDING_TAX entries.
    """
    start, end = quarter_bounds(year, quarter)
    start_dt = datetime.combine(start, time.min, tzinfo=MANILA)
    end_dt = datetime.combine(end + timedelta(days=1), time.min, tzinfo=MANILA)

    entries = (
        SellerBalanceEntry.objects.filter(
            kind__in=[SellerBalanceEntry.Kind.SALE_CREDIT, SellerBalanceEntry.Kind.WITHHOLDING_TAX],
            created_at__gte=start_dt,
            created_at__lt=end_dt,
        )
        .select_related('seller', 'order')
        .order_by('seller_id', 'created_at')
    )

    by_seller = {}
    for e in entries:
        row = by_seller.get(e.seller_id)
        if row is None:
            row = {
                'seller': e.seller,
                'goods_payout': ZERO,
                'tax_withheld': ZERO,
                'orders': set(),
            }
            by_seller[e.seller_id] = row
        if e.kind == SellerBalanceEntry.Kind.SALE_CREDIT:
            row['goods_payout'] += _q(e.amount)
            if e.order_id:
                row['orders'].add(e.order_id)
        elif e.kind == SellerBalanceEntry.Kind.WITHHOLDING_TAX:
            row['tax_withheld'] += _q(-e.amount)
            if e.order_id:
                row['orders'].add(e.order_id)

    profiles = {
        p.seller_id: p
        for p in SellerTaxProfile.objects.filter(seller_id__in=by_seller.keys())
    }
    cfg = MarketSettings.get()
    half_pct = Decimal(str(cfg.withholding_half_base_percent or Decimal('50.00')))

    rows = []
    total_payout = ZERO
    total_withheld = ZERO
    for seller_id, data in by_seller.items():
        seller = data['seller']
        profile = profiles.get(seller_id)
        payout = data['goods_payout']
        withheld = data['tax_withheld']
        half_base = _q(payout * half_pct / Decimal('100'))
        total_payout += payout
        total_withheld += withheld
        rows.append({
            'seller_id': seller_id,
            'shop_name': seller.shop_name,
            'owner_name': seller.owner_name or '',
            'tin': profile.tin if profile else '',
            'has_bir_2303': bool(profile and profile.bir_2303),
            'exempt_declaration_year': profile.sworn_declaration_year if (profile and profile.sworn_declaration) else None,
            'exempt_this_year': profile.is_exempt_for_year(year) if profile else False,
            'orders_count': len(data['orders']),
            'goods_payout': str(payout),
            'taxable_half_base': str(half_base),
            'tax_withheld': str(withheld),
        })

    return {
        'year': int(year),
        'quarter': int(quarter),
        'from': start.isoformat(),
        'to': end.isoformat(),
        'withholding_enabled': cfg.withholding_enabled,
        'sellers_count': len(rows),
        'total_goods_payout': str(total_payout),
        'total_tax_withheld': str(total_withheld),
        'sellers': rows,
    }


def quarterly_csv(summary):
    buf = io.StringIO()
    w = csv.writer(buf)
    w.writerow([f"BIR RR 16-2023 Quarterly Withholding Summary (BIR 2307) - Q{summary['quarter']} {summary['year']}"])
    w.writerow(['Period', f"{summary['from']} to {summary['to']}", 'Withholding enabled', 'Yes' if summary['withholding_enabled'] else 'No'])
    w.writerow([])
    w.writerow([
        'Seller ID', 'Shop Name', 'Owner Name', 'TIN', 'BIR 2303 Uploaded',
        'Sworn Declaration Year', 'Exempt', 'Orders',
        'Goods Payout (PHP)', 'Taxable Half Base (PHP)', 'Tax Withheld (PHP)',
    ])
    for r in summary['sellers']:
        w.writerow([
            r['seller_id'], r['shop_name'], r['owner_name'], r['tin'],
            'Yes' if r['has_bir_2303'] else 'No',
            r['exempt_declaration_year'] or '',
            'Yes' if r['exempt_this_year'] else 'No',
            r['orders_count'], r['goods_payout'], r['taxable_half_base'], r['tax_withheld'],
        ])
    return buf.getvalue()
