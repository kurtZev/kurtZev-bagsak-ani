"""
Partner settlement between BagsakAni (marketplace) and BagsakAni Delivery.

Two different companies: the marketplace collects delivery fares and service
fees on behalf of BagsakAni Delivery at checkout, and remits them weekly or
monthly minus:
- referral fees (MarketSettings.delivery_referral_fee_fixed / _percent, default 0)
- Delivery's payment processing share (MarketSettings.delivery_payment_share_percent, default 2.5%)

Field names and math match BagsakAni Delivery's GET settlement partner endpoint
(see ~/bagsakani-delivery/docs/partner-api.md).
"""
import csv
import io
from datetime import date, datetime, time, timedelta
from decimal import ROUND_HALF_UP, Decimal
from zoneinfo import ZoneInfo

from django.db.models import Q
from django.utils import timezone

from market.models import MarketSettings

from . import client
from .models import DeliveryBooking, PartnerSettlement

MANILA = ZoneInfo('Asia/Manila')
CENT = Decimal('0.01')
ZERO = Decimal('0.00')


def _q(val):
    return Decimal(str(val)).quantize(CENT, rounding=ROUND_HALF_UP)


def period_bounds(kind='WEEK', ref_date=None):
    """Returns inclusive (period_start, period_end) dates in Asia/Manila."""
    today = ref_date or timezone.now().astimezone(MANILA).date()
    kind = (kind or 'WEEK').upper()
    if kind == 'MONTH':
        start = today.replace(day=1)
        next_month = (start.replace(day=28) + timedelta(days=4)).replace(day=1)
        end = next_month - timedelta(days=1)
        return 'MONTH', start, end
    # Monday..Sunday week
    start = today - timedelta(days=today.weekday())
    end = start + timedelta(days=6)
    return 'WEEK', start, end


def parse_period(from_str=None, to_str=None, kind='WEEK'):
    kind = (kind or 'WEEK').upper()
    if kind not in ('WEEK', 'MONTH'):
        kind = 'WEEK'
    if from_str and to_str:
        start = date.fromisoformat(from_str)
        end = date.fromisoformat(to_str)
        if end < start:
            raise ValueError('End date must be on or after start date.')
        if (end - start).days > 366:
            raise ValueError('Period cannot be longer than one year.')
        return kind, start, end
    return period_bounds(kind)


def compute_settlement(period_start, period_end, fetch_remote=False):
    """
    Computes the marketplace-side settlement for [period_start, period_end]
    inclusive (Manila time), matching Delivery's GET settlement structure.
    """
    cfg = MarketSettings.get()
    start_dt = datetime.combine(period_start, time.min, tzinfo=MANILA)
    end_dt = datetime.combine(period_end + timedelta(days=1), time.min, tzinfo=MANILA)

    bookings = (
        DeliveryBooking.objects.filter(status__in=['delivered', 'failed'])
        .filter(
            Q(finished_at__gte=start_dt, finished_at__lt=end_dt)
            | Q(finished_at__isnull=True, last_event_at__gte=start_dt, last_event_at__lt=end_dt)
            | Q(finished_at__isnull=True, last_event_at__isnull=True, updated_at__gte=start_dt, updated_at__lt=end_dt)
        )
        .select_related('order', 'seller')
        .order_by('finished_at', 'id')
    )

    delivery_fares_collected = ZERO
    service_fees_collected = ZERO
    referral_fees = ZERO
    delivered = 0
    failed = 0
    jobs_list = []

    ref_fixed = _q(cfg.delivery_referral_fee_fixed or ZERO)
    ref_pct = Decimal(str(cfg.delivery_referral_fee_percent or ZERO))
    share_pct = Decimal(str(cfg.delivery_payment_share_percent or ZERO))

    for b in bookings:
        partner_collected = b.fee_payment == 'online'
        if b.delivery_fare is not None:
            d_fare = _q(b.delivery_fare)
        else:
            d_fare = _q(b.fare_amount if b.fare_amount is not None else (b.quoted_fare or ZERO))
        s_fee = _q(b.service_fee) if b.service_fee is not None else ZERO
        total = d_fare + s_fee

        if b.status == 'delivered':
            delivered += 1
            ref_fee = _q(ref_fixed + (s_fee * ref_pct / Decimal('100')))
        else:
            failed += 1
            ref_fee = ZERO

        if partner_collected:
            delivery_fares_collected += d_fare
            service_fees_collected += s_fee
        referral_fees += ref_fee

        fin = b.finished_at or b.last_event_at or b.updated_at
        jobs_list.append({
            'delivery_id': b.delivery_id,
            'external_reference': f'{b.order.order_number}:{b.seller_id}',
            'order_number': b.order.order_number,
            'status': b.status,
            'finished_at': fin.isoformat() if fin else None,
            'delivery_fare': str(d_fare),
            'service_fee': str(s_fee),
            'total': str(total),
            'partner_collected': partner_collected,
            'referral_fee': str(ref_fee),
        })

    collected_total = delivery_fares_collected + service_fees_collected
    processing_share = _q(collected_total * share_pct / Decimal('100'))
    to_remit = collected_total - referral_fees - processing_share

    report = {
        'from': period_start.isoformat(),
        'to': period_end.isoformat(),
        'jobs': delivered + failed,
        'delivered': delivered,
        'failed': failed,
        'delivery_fares_collected': str(delivery_fares_collected),
        'service_fees_collected': str(service_fees_collected),
        'collected_total': str(collected_total),
        'referral_fees': str(referral_fees),
        'processing_share_percent': str(_q(share_pct)),
        'processing_share': str(processing_share),
        'to_remit': str(to_remit),
        'jobs_list': jobs_list,
        'notice': 'Delivery money is collected on behalf of BagsakAni Delivery.',
    }

    if fetch_remote and client.is_configured():
        try:
            remote = client.settlement(period_start.isoformat(), period_end.isoformat())
            report['remote'] = remote
            remote_to_remit = _q(remote.get('to_remit', ZERO))
            report['remote_to_remit'] = str(remote_to_remit)
            report['matches_remote'] = remote_to_remit == to_remit
        except (client.DeliveryUnavailable, client.DeliveryError) as exc:
            report['remote_error'] = exc.message

    return report


def mark_remitted(period_kind, period_start, period_end, reference, staff_label='', fetch_remote=False):
    reference = (reference or '').strip()
    if not reference:
        raise ValueError('Remittance reference number is required.')
    report = compute_settlement(period_start, period_end, fetch_remote=fetch_remote)
    defaults = {
        'jobs': report['jobs'],
        'delivered': report['delivered'],
        'failed': report['failed'],
        'delivery_fares_collected': Decimal(report['delivery_fares_collected']),
        'service_fees_collected': Decimal(report['service_fees_collected']),
        'collected_total': Decimal(report['collected_total']),
        'referral_fees': Decimal(report['referral_fees']),
        'processing_share_percent': Decimal(report['processing_share_percent']),
        'processing_share': Decimal(report['processing_share']),
        'to_remit': Decimal(report['to_remit']),
        'remote_to_remit': Decimal(report['remote_to_remit']) if report.get('remote_to_remit') is not None else None,
        'status': PartnerSettlement.Status.REMITTED,
        'remittance_reference': reference,
        'remitted_at': timezone.now(),
        'remitted_by': (staff_label or '')[:150],
    }
    obj, _ = PartnerSettlement.objects.update_or_create(
        period_kind=period_kind,
        period_start=period_start,
        period_end=period_end,
        defaults=defaults,
    )
    return obj, report


def settlement_csv(report, record=None):
    buf = io.StringIO()
    w = csv.writer(buf)
    w.writerow(['BagsakAni -> BagsakAni Delivery Partner Settlement'])
    w.writerow(['Notice', report['notice']])
    w.writerow(['Period', f"{report['from']} to {report['to']}"])
    if record is not None:
        w.writerow(['Status', record.status])
        w.writerow(['Remittance reference', record.remittance_reference])
    w.writerow(['Jobs', report['jobs'], 'Delivered', report['delivered'], 'Failed', report['failed']])
    w.writerow(['Delivery fares collected (PHP)', report['delivery_fares_collected']])
    w.writerow(['Service fees collected (PHP)', report['service_fees_collected']])
    w.writerow(['Collected total (PHP)', report['collected_total']])
    w.writerow(['Less: Referral fees (PHP)', report['referral_fees']])
    w.writerow([f"Less: Payment share {report['processing_share_percent']}% (PHP)", report['processing_share']])
    w.writerow(['Amount to remit to BagsakAni Delivery (PHP)', report['to_remit']])
    w.writerow([])
    w.writerow([
        'Delivery ID', 'Reference', 'Status', 'Finished at',
        'Delivery fare', 'Service fee', 'Total', 'Collected online', 'Referral fee',
    ])
    for j in report['jobs_list']:
        w.writerow([
            j['delivery_id'] or '',
            j['external_reference'],
            j['status'],
            j['finished_at'] or '',
            j['delivery_fare'],
            j['service_fee'],
            j['total'],
            'Yes' if j['partner_collected'] else 'No',
            j['referral_fee'],
        ])
    return buf.getvalue()


def settlement_pdf(report, record=None):
    from statements.pdf import GREEN, GREY, LIGHT, MARGIN, PAGE_W, _Doc

    doc = _Doc()
    doc.rect(MARGIN, 760, PAGE_W - 2 * MARGIN, 46, rgb=GREEN)
    doc.text(MARGIN + 12, 785, 'BagsakAni -> BagsakAni Delivery', size=15, bold=True, rgb=(1, 1, 1))
    doc.text(MARGIN + 12, 769, f"Partner Settlement ({report['from']} to {report['to']})", size=10, rgb=(0.92, 0.97, 0.92))

    y = 738
    doc.text(MARGIN, y, report['notice'], size=9, rgb=GREY)
    y -= 20
    if record is not None and record.status == PartnerSettlement.Status.REMITTED:
        doc.rect(MARGIN, y - 6, PAGE_W - 2 * MARGIN, 22, rgb=LIGHT)
        doc.text(MARGIN + 8, y, f'REMITTED  |  Reference: {record.remittance_reference}', size=10, bold=True, rgb=GREEN)
        y -= 28

    rows = [
        ('Settled jobs', f"{report['jobs']} ({report['delivered']} delivered, {report['failed']} failed)"),
        ('Delivery fares collected (BagsakAni Delivery)', f"PHP {report['delivery_fares_collected']}"),
        ('Service fees collected (BagsakAni Delivery)', f"PHP {report['service_fees_collected']}"),
        ('Collected total', f"PHP {report['collected_total']}"),
        ('Less: Referral fees', f"- PHP {report['referral_fees']}"),
        (f"Less: Delivery payment share ({report['processing_share_percent']}%)", f"- PHP {report['processing_share']}"),
        ('AMOUNT TO REMIT TO BAGSAKANI DELIVERY', f"PHP {report['to_remit']}"),
    ]
    for idx, (label, value) in enumerate(rows):
        bold = idx in (3, 6)
        if idx == 6:
            doc.rect(MARGIN, y - 5, PAGE_W - 2 * MARGIN, 22, rgb=LIGHT)
        doc.text(MARGIN + 6, y, label, size=10, bold=bold, rgb=GREEN if idx == 6 else (0.1, 0.1, 0.1))
        doc.text(PAGE_W - MARGIN - 6, y, value, size=10, bold=bold, right=True, rgb=GREEN if idx == 6 else (0.1, 0.1, 0.1))
        y -= 22

    y -= 10
    doc.line(MARGIN, y, PAGE_W - MARGIN, y)
    y -= 16
    doc.text(MARGIN, y, 'Jobs in this period', size=11, bold=True, rgb=GREEN)
    y -= 16
    for j in report['jobs_list'][:35]:
        line = (
            f"#{j['delivery_id'] or '-'}  {j['external_reference']}  [{j['status']}]  "
            f"Fare PHP {j['delivery_fare']} + Fee PHP {j['service_fee']} = PHP {j['total']}"
        )
        doc.text(MARGIN, y, line, size=8.5, width=PAGE_W - 2 * MARGIN)
        y -= 13
        if y < 60:
            doc.new_page()
            y = 780

    return doc.render(title=f"Partner Settlement {report['from']} to {report['to']}")
