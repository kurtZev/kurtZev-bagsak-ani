"""
Weekly Statement of Account generation and every financial calculation.

Reporting week: Monday 00:00:00 to Sunday 23:59:59.999999, Asia/Manila.

What counts as a sale
    An order line (``OrderItem``) of the seller whose order is COMPLETED,
    attributed to the week of ``Order.completed_at``. Pre-orders, To Pay,
    To Ship, To Receive and Cancelled orders are never sales. Gross sales are
    product sales (quantity x unit price); delivery fees are not included,
    because one order's delivery fee is not split between its sellers.

Fees and deductions
    The BagsakAni fee on a sale is the amount stored on the order line when
    the order was made (market.commission: 5%, or the lower suki rate), so a
    statement always agrees with the order and the farmer's ledger. Lines of
    orders made before fees existed carry none. The statement says the rate(s)
    in words, e.g. "5% (3% on suki orders)". No other deduction exists in
    BagsakAni today; ``other_deductions`` stays 0 until one is introduced.

Corrections after finalization
    A finalized statement is never rewritten. When a counted sale's order
    later stops being COMPLETED, a CANCELLATION adjustment is recorded
    automatically; admins record refunds, disputes and corrections. Every
    adjustment is carried into the seller's next generated statement.

All money is ``Decimal``, rounded half-up to centavos per line.
"""
import logging
from datetime import date, datetime, time, timedelta
from decimal import ROUND_HALF_UP, Decimal
from zoneinfo import ZoneInfo

from django.core.cache import caches
from django.db import IntegrityError, transaction
from django.db.models import Q, Sum
from django.utils import timezone

from .models import (
    FinancialAdjustment,
    FinancialAuditLog,
    FinancialSettings,
    SellerStatement,
    SellerStatementItem,
    StatementGenerationRun,
)

logger = logging.getLogger(__name__)

MANILA = ZoneInfo('Asia/Manila')
CENT = Decimal('0.01')
ZERO = Decimal('0.00')
CATCH_UP_CACHE_KEY = 'statements:catch-up'
CATCH_UP_INTERVAL_SECONDS = 15 * 60


class StatementError(Exception):
    """A refused financial action, with a message safe to show the user."""


def money(value):
    return Decimal(value or 0).quantize(CENT, rounding=ROUND_HALF_UP)


# ---------------------------------------------------------------------------
# Reporting periods
# ---------------------------------------------------------------------------

def week_start_for(value):
    """The Monday (a date) of the Manila week containing ``value`` (date or aware datetime)."""
    if isinstance(value, datetime):
        value = value.astimezone(MANILA).date()
    return value - timedelta(days=value.weekday())


def week_bounds(period_start):
    """(monday, sunday, start_at, end_at) -- end_at is the next Monday 00:00 Manila (exclusive)."""
    monday = week_start_for(period_start)
    sunday = monday + timedelta(days=6)
    start_at = datetime.combine(monday, time.min, tzinfo=MANILA)
    end_at = datetime.combine(monday + timedelta(days=7), time.min, tzinfo=MANILA)
    return monday, sunday, start_at, end_at


def last_completed_week_start(now=None):
    """Monday of the most recent week that has fully ended."""
    return week_start_for(now or timezone.now()) - timedelta(days=7)


def statement_number(seller, monday):
    iso_year, iso_week, _ = monday.isocalendar()
    return f'SOA-{iso_year}W{iso_week:02d}-{seller.pk:06d}'


# ---------------------------------------------------------------------------
# Line calculations
# ---------------------------------------------------------------------------

def _eligible_sale_items(seller, end_at):
    """Completed, not-yet-counted order lines of ``seller`` finished before ``end_at``."""
    from orders.models import Order, OrderItem

    return (
        OrderItem.objects.filter(
            seller=seller,
            order__status=Order.Status.COMPLETED,
            order__completed_at__isnull=False,
            order__completed_at__lt=end_at,
        )
        .exclude(statement_lines__item_type=SellerStatementItem.ItemType.SALE)
        .select_related('order')
        .order_by('order__completed_at', 'id')
    )


def _pending_adjustments(seller, end_at, period_start=None):
    qs = FinancialAdjustment.objects.filter(seller=seller, applied_statement__isnull=True, effective_at__lt=end_at)

    if period_start is not None:
        # Never carry an adjustment into the statement it corrects, or an earlier one.
        qs = qs.filter(Q(source_statement__isnull=True) | Q(source_statement__period_start__lt=period_start))
    return qs.order_by('effective_at', 'id')


def sale_line(item, start_at):
    """One sale, with the fee exactly as stored on the order line."""
    gross = money(item.quantity * item.price)
    fee = money(item.commission_amount) if item.commission_amount is not None else ZERO
    return {
        'item_type': SellerStatementItem.ItemType.SALE,
        'order': item.order,
        'order_item': item,
        'adjustment': None,
        'order_number': item.order.order_number,
        'description': item.product_name[:300],
        'variant_label': item.variant_label,
        'quantity': item.quantity,
        'unit': item.unit,
        'unit_price': item.price,
        'payment_method': item.order.payment_method,
        'transaction_method': item.order.transaction_method,
        'order_status': item.order.status,
        'transaction_at': item.order.completed_at,
        'is_late': item.order.completed_at < start_at,
        'gross_amount': gross,
        'fee_amount': fee,
        'net_amount': gross - fee,
        'fee_rate_percent': item.commission_rate,
        'is_suki': bool(getattr(item, 'is_suki', False)),
    }


def fmt_pct(rate):
    text = f'{Decimal(rate).normalize():f}'
    return f'{text}%'


def rate_summary(lines):
    """
    (normal rate, label) from the week's sale lines.
    Only 5%: "5%". 5% and suki 3%: "5% (3% on suki orders)". Only suki: "3% (suki orders)".
    No fee on any line: (0, "No fee").
    """
    normal, suki = set(), set()
    for line in lines:
        rate = line.get('fee_rate_percent')
        if line['item_type'] != SellerStatementItem.ItemType.SALE or rate is None or not line['fee_amount']:
            continue
        (suki if line.get('is_suki') else normal).add(Decimal(rate))
    if not normal and not suki:
        return ZERO, 'No fee'
    parts = []
    if normal:
        parts.append(' / '.join(fmt_pct(r) for r in sorted(normal, reverse=True)))
    suki_text = ' / '.join(fmt_pct(r) for r in sorted(suki, reverse=True))
    if normal and suki:
        label = f'{parts[0]} ({suki_text} on suki orders)'
    elif suki:
        label = f'{suki_text} (suki orders)'
    else:
        label = parts[0]
    return money(max(normal | suki)), label[:80]


def adjustment_line(adjustment):
    label = adjustment.get_kind_display()
    if adjustment.order_number:
        label = f'{label} - order {adjustment.order_number}'
    return {
        'item_type': SellerStatementItem.ItemType.ADJUSTMENT,
        'order': adjustment.order,
        'order_item': adjustment.order_item,
        'adjustment': adjustment,
        'order_number': adjustment.order_number,
        'description': f'{label}: {adjustment.reason}'[:300],
        'variant_label': '',
        'quantity': None,
        'unit': '',
        'unit_price': None,
        'payment_method': adjustment.order.payment_method if adjustment.order else '',
        'transaction_method': adjustment.order.transaction_method if adjustment.order else '',
        'order_status': adjustment.order.status if adjustment.order else '',
        'transaction_at': adjustment.effective_at,
        'is_late': False,
        'gross_amount': money(adjustment.gross_amount),
        'fee_amount': money(adjustment.fee_amount),
        'net_amount': money(adjustment.gross_amount) - money(adjustment.fee_amount),
        'fee_rate_percent': None,
        'is_suki': False,
    }


def summarize(lines):
    """Statement totals from its lines. The only place totals are computed."""
    sales = [l for l in lines if l['item_type'] == SellerStatementItem.ItemType.SALE]
    adjustments = [l for l in lines if l['item_type'] == SellerStatementItem.ItemType.ADJUSTMENT]
    gross_sales = sum((l['gross_amount'] for l in sales), ZERO)
    sale_fees = sum((l['fee_amount'] for l in sales), ZERO)
    adjustment_gross = sum((l['gross_amount'] for l in adjustments), ZERO)
    adjustment_fees = sum((l['fee_amount'] for l in adjustments), ZERO)
    platform_fees = sale_fees + adjustment_fees
    other_deductions = ZERO  # BagsakAni has no other deductions today
    rate, rate_label = rate_summary(lines)
    breakdown = [{
        'code': 'PLATFORM_COMMISSION',
        'label': f'BagsakAni fee on sales ({rate_label})',
        'amount': str(sale_fees),
    }]
    if adjustment_fees:
        breakdown.append({
            'code': 'COMMISSION_ADJUSTMENTS',
            'label': 'Commission returned or charged on adjustments',
            'amount': str(adjustment_fees),
        })
    breakdown.append({'code': 'OTHER_DEDUCTIONS', 'label': 'Other deductions', 'amount': str(other_deductions)})
    return {
        'completed_sales_count': len({l['order'].pk for l in sales if l['order'] is not None}),
        'transaction_count': len(lines),
        'gross_sales': gross_sales,
        'platform_fees': platform_fees,
        'refunds_adjustments': adjustment_gross,
        'other_deductions': other_deductions,
        'net_earnings': gross_sales + adjustment_gross - platform_fees - other_deductions,
        'deductions_breakdown': breakdown,
        'commission_rate_percent': rate,
        'commission_rate_label': rate_label,
    }


# ---------------------------------------------------------------------------
# Automatic adjustments
# ---------------------------------------------------------------------------

def record_reversals(seller=None):
    """
    A sale already counted in a statement whose order is no longer COMPLETED
    (e.g. the seller moved it back or cancelled it) gets one CANCELLATION
    adjustment reversing its amounts. Returns how many were recorded.
    """
    from orders.models import Order

    lines = (
        SellerStatementItem.objects.filter(item_type=SellerStatementItem.ItemType.SALE, order_item__isnull=False)
        .exclude(order_item__order__status=Order.Status.COMPLETED)
        .exclude(order_item__financial_adjustments__kind=FinancialAdjustment.Kind.CANCELLATION)
        .select_related('statement', 'order_item__order')
    )
    if seller is not None:
        lines = lines.filter(statement__seller=seller)
    created = 0
    for line in lines:
        order = line.order_item.order
        # Lands after every statement the seller already has, so it is
        # carried into the next one rather than a week already finalized.
        latest_end = SellerStatement.objects.filter(seller_id=line.statement.seller_id).order_by(
            '-period_end_at').values_list('period_end_at', flat=True).first()
        try:
            with transaction.atomic():
                adjustment = FinancialAdjustment.objects.create(
                    seller_id=line.statement.seller_id,
                    kind=FinancialAdjustment.Kind.CANCELLATION,
                    order=order,
                    order_item=line.order_item,
                    order_number=line.order_number,
                    source_statement=line.statement,
                    gross_amount=-line.gross_amount,
                    fee_amount=-line.fee_amount,
                    reason=(f'Order is now {order.get_status_display()}; reverses the sale counted in '
                            f'{line.statement.statement_number}.'),
                    effective_at=max(order.updated_at, latest_end or line.statement.period_end_at),
                )
                _audit(FinancialAuditLog.Action.ADJUSTMENT_CREATED, None, seller_id=line.statement.seller_id,
                       adjustment=adjustment, details={'automatic': True, 'gross_amount': str(adjustment.gross_amount)})
            created += 1
        except IntegrityError:
            continue  # recorded concurrently
    return created


# ---------------------------------------------------------------------------
# Generation
# ---------------------------------------------------------------------------

def _audit(action, user, *, seller_id=None, statement=None, adjustment=None, details=None, request=None):
    ip = None
    if request is not None:
        try:
            from config.throttling import get_client_ip
            ip = get_client_ip(request)
        except Exception:
            ip = request.META.get('REMOTE_ADDR')
    return FinancialAuditLog.objects.create(
        action=action,
        actor=user if (user is not None and user.is_authenticated) else None,
        actor_email=getattr(user, 'email', '') if user is not None else '',
        seller_id=seller_id or (statement.seller_id if statement else None),
        statement=statement,
        adjustment=adjustment,
        details=details or {},
        ip_address=ip,
    )


def _candidate_seller_ids(end_at, period_start):
    from orders.models import Order, OrderItem

    sale_sellers = (
        OrderItem.objects.filter(
            seller__isnull=False, order__status=Order.Status.COMPLETED,
            order__completed_at__isnull=False, order__completed_at__lt=end_at,
        )
        .exclude(statement_lines__item_type=SellerStatementItem.ItemType.SALE)
        .values_list('seller_id', flat=True)
    )
    adjustment_sellers = FinancialAdjustment.objects.filter(
        applied_statement__isnull=True, effective_at__lt=end_at,
    ).filter(
        Q(source_statement__isnull=True) | Q(source_statement__period_start__lt=period_start)
    ).values_list('seller_id', flat=True)
    return sorted(set(sale_sellers) | set(adjustment_sellers))


def generate_statement(seller, period_start, *, user=None, now=None):
    """
    Create and finalize ``seller``'s statement for the week of ``period_start``.

    Returns the new statement, or None when one already exists (it is never
    overwritten) or the seller has nothing to report that week. Runs in one
    transaction: either the statement and all its lines are saved, or nothing.
    """
    from sellers.models import SellerProfile

    monday, sunday, start_at, end_at = week_bounds(period_start)
    now = now or timezone.now()
    if end_at > now:
        raise StatementError('A week can only be finalized after it ends (Sunday 11:59:59 PM, Philippine time).')

    try:
        with transaction.atomic():
            # Serializes concurrent runs for the same seller.
            seller = SellerProfile.objects.select_for_update().get(pk=seller.pk)
            if SellerStatement.objects.filter(seller=seller, period_start=monday).exists():
                return None
            settings_row = FinancialSettings.load()
            lines = [sale_line(item, start_at) for item in _eligible_sale_items(seller, end_at)]
            adjustments = list(_pending_adjustments(seller, end_at, monday).select_related('order'))
            lines += [adjustment_line(a) for a in adjustments]
            if not lines:
                return None
            totals = summarize(lines)
            statement = SellerStatement.objects.create(
                statement_number=statement_number(seller, monday),
                seller=seller,
                seller_name=seller.shop_name,
                seller_owner_name=seller.owner_name,
                seller_account_id=seller.user_id,
                period_start=monday,
                period_end=sunday,
                period_start_at=start_at,
                period_end_at=end_at,
                generated_at=now,
                finalized_at=now,
                status=SellerStatement.Status.FINALIZED,
                payout_note=settings_row.payout_note,
                **totals,
            )
            SellerStatementItem.objects.bulk_create([SellerStatementItem(statement=statement, **l) for l in lines])
            FinancialAdjustment.objects.filter(pk__in=[a.pk for a in adjustments]).update(applied_statement=statement)
            _audit(FinancialAuditLog.Action.STATEMENT_GENERATED, user, statement=statement, details={
                'period_start': str(monday), 'net_earnings': str(statement.net_earnings),
                'transactions': statement.transaction_count,
            })
            return statement
    except IntegrityError:
        # Another run created it (or counted one of its sales) first.
        logger.info('Statement for seller %s week %s already generated concurrently', seller.pk, monday)
        return None


def generate_for_week(period_start, *, trigger=StatementGenerationRun.Trigger.AUTO, user=None, seller=None, now=None):
    """Generate every missing statement for one week. Idempotent; returns the run record."""
    from sellers.models import SellerProfile

    monday, _sunday, _start_at, end_at = week_bounds(period_start)
    if end_at > (now or timezone.now()):
        raise StatementError('A week can only be finalized after it ends (Sunday 11:59:59 PM, Philippine time).')
    run = StatementGenerationRun.objects.create(
        period_start=monday, trigger=trigger, seller=seller,
        triggered_by=user if (user is not None and user.is_authenticated) else None,
    )
    errors = []
    try:
        record_reversals(seller)
        seller_ids = [seller.pk] if seller is not None else _candidate_seller_ids(end_at, monday)
        for seller_obj in SellerProfile.objects.filter(pk__in=seller_ids):
            try:
                if generate_statement(seller_obj, monday, user=user, now=now) is None:
                    run.skipped_count += 1
                else:
                    run.created_count += 1
            except Exception as exc:  # one seller failing must not stop the others
                run.failed_count += 1
                errors.append(f'Seller {seller_obj.pk}: {exc}')
                logger.exception('Statement generation failed for seller %s week %s', seller_obj.pk, monday)
                _audit(FinancialAuditLog.Action.GENERATION_FAILED, user, seller_id=seller_obj.pk,
                       details={'period_start': str(monday), 'error': str(exc)[:500]})
        run.status = (StatementGenerationRun.Status.SUCCESS if not run.failed_count
                      else StatementGenerationRun.Status.PARTIAL if run.created_count or run.skipped_count
                      else StatementGenerationRun.Status.FAILED)
    except Exception as exc:
        run.status = StatementGenerationRun.Status.FAILED
        errors.append(str(exc))
        logger.exception('Statement generation run failed for week %s', monday)
    run.error = '\n'.join(errors)[:5000]
    run.finished_at = timezone.now()
    run.save()
    return run


def weeks_needing_statements(now=None):
    """Ended weeks that still have uncounted sales or uncarried adjustments, oldest first."""
    from orders.models import Order, OrderItem

    last_monday = last_completed_week_start(now)
    _m, _s, _st, last_end = week_bounds(last_monday)
    completions = (
        OrderItem.objects.filter(
            seller__isnull=False, order__status=Order.Status.COMPLETED,
            order__completed_at__isnull=False, order__completed_at__lt=last_end,
        )
        .exclude(statement_lines__item_type=SellerStatementItem.ItemType.SALE)
        .values_list('order__completed_at', flat=True)
        .distinct()
    )
    weeks = {week_start_for(ts) for ts in completions}
    for ts in FinancialAdjustment.objects.filter(
        applied_statement__isnull=True, effective_at__lt=last_end,
    ).values_list('effective_at', flat=True):
        weeks.add(week_start_for(ts))
    return sorted(w for w in weeks if w <= last_monday)


def catch_up(*, trigger=StatementGenerationRun.Trigger.AUTO, user=None, now=None, force=False):
    """
    Generate every statement that is due. Called by the weekly command and,
    so statements appear on time even without a cron service, by the
    statement screens themselves -- at most once per 15 minutes unless
    ``force`` is set. Returns the runs performed.
    """
    if not force:
        if not FinancialSettings.load().auto_generate:
            return []
        if not caches['shared'].add(CATCH_UP_CACHE_KEY, 1, CATCH_UP_INTERVAL_SECONDS):
            return []
    runs = []
    record_reversals()
    for monday in weeks_needing_statements(now):
        runs.append(generate_for_week(monday, trigger=trigger, user=user, now=now))
    return runs


def safe_catch_up():
    """``catch_up`` that never breaks the request that triggered it."""
    try:
        return catch_up()
    except Exception:
        logger.exception('Automatic statement catch-up failed')
        return []


# ---------------------------------------------------------------------------
# Current week (not yet finalized)
# ---------------------------------------------------------------------------

def current_week_preview(seller, now=None):
    """The running week's figures, computed live and never stored. Status: PENDING."""
    now = now or timezone.now()
    monday, sunday, start_at, end_at = week_bounds(week_start_for(now))
    lines = [sale_line(item, start_at) for item in _eligible_sale_items(seller, end_at)]
    lines += [adjustment_line(a) for a in _pending_adjustments(seller, end_at, monday).select_related('order')]
    totals = summarize(lines)
    return {
        'status': SellerStatement.Status.PENDING,
        'period_start': monday,
        'period_end': sunday,
        'lines': lines,
        **totals,
    }


# ---------------------------------------------------------------------------
# Admin actions
# ---------------------------------------------------------------------------

def mark_paid(statement_id, user, *, reference='', note='', request=None):
    with transaction.atomic():
        statement = SellerStatement.objects.select_for_update().get(pk=statement_id)
        if statement.status == SellerStatement.Status.PAID:
            raise StatementError('This statement is already marked as paid.')
        if statement.status != SellerStatement.Status.FINALIZED:
            raise StatementError('Only a finalized statement can be marked as paid.')
        statement.status = SellerStatement.Status.PAID
        statement.paid_at = timezone.now()
        statement.paid_by = user
        statement.payout_reference = (reference or '').strip()[:120]
        if note:
            statement.payout_note = f'{statement.payout_note}\n{note.strip()}'.strip()
        statement.save()
        _audit(FinancialAuditLog.Action.MARKED_PAID, user, statement=statement, request=request, details={
            'from': SellerStatement.Status.FINALIZED, 'to': SellerStatement.Status.PAID,
            'reference': statement.payout_reference, 'note': (note or '')[:500],
            'net_earnings': str(statement.net_earnings),
        })
    return statement


def revert_payment(statement_id, user, *, reason, request=None):
    reason = (reason or '').strip()
    if not reason:
        raise StatementError('Please give a reason for reverting the payment.')
    with transaction.atomic():
        statement = SellerStatement.objects.select_for_update().get(pk=statement_id)
        if statement.status != SellerStatement.Status.PAID:
            raise StatementError('Only a paid statement can be reverted to unpaid.')
        previous = {'paid_at': statement.paid_at.isoformat() if statement.paid_at else None,
                    'reference': statement.payout_reference}
        statement.status = SellerStatement.Status.FINALIZED
        statement.paid_at = None
        statement.paid_by = None
        statement.payout_reference = ''
        statement.save()
        _audit(FinancialAuditLog.Action.PAYMENT_REVERTED, user, statement=statement, request=request, details={
            'from': SellerStatement.Status.PAID, 'to': SellerStatement.Status.FINALIZED,
            'reason': reason[:500], 'previous': previous,
        })
    return statement


def prepare_adjustment(*, seller, kind, gross_amount, reason, order_item=None):
    """
    Validate an adjustment and work out its signed amounts without saving.
    Returns (gross_amount, fee_amount, source_statement, order).

    A refund tied to an order line may not exceed what is left of that sale,
    and returns the matching share of any commission charged on it.
    """
    reason = (reason or '').strip()
    if not reason:
        raise StatementError('Please describe the reason for this adjustment.')
    if kind not in (FinancialAdjustment.Kind.REFUND, FinancialAdjustment.Kind.DISPUTE,
                    FinancialAdjustment.Kind.CORRECTION):
        raise StatementError('Choose refund, dispute settlement or correction.')
    if gross_amount is None:
        raise StatementError('Enter the amount.')
    gross_amount = money(gross_amount)
    if gross_amount == ZERO:
        raise StatementError('The adjustment amount cannot be zero.')
    if kind == FinancialAdjustment.Kind.REFUND and gross_amount > ZERO:
        gross_amount = -gross_amount  # a refund always lowers earnings

    fee_amount, source_statement, order = ZERO, None, None
    if order_item is not None:
        if order_item.seller_id != seller.pk:
            raise StatementError('That order line belongs to another seller.')
        order = order_item.order
        counted = SellerStatementItem.objects.filter(
            order_item=order_item, item_type=SellerStatementItem.ItemType.SALE,
        ).select_related('statement').first()
        if counted is None and kind == FinancialAdjustment.Kind.REFUND:
            raise StatementError(
                'This sale is not on a finalized statement yet. If the order did not go through, set the order '
                'to Cancelled instead; it will then not be counted.'
            )
        if counted is not None:
            source_statement = counted.statement
            if gross_amount < ZERO:
                already = FinancialAdjustment.objects.filter(order_item=order_item).aggregate(
                    total=Sum('gross_amount'))['total'] or ZERO
                remaining = counted.gross_amount + already
                if remaining + gross_amount < ZERO:
                    raise StatementError(f'The refund is more than what is left of this sale (PHP {remaining}).')
                if counted.gross_amount:
                    fee_amount = money(counted.fee_amount * gross_amount / counted.gross_amount)
    return gross_amount, fee_amount, source_statement, order


def create_adjustment(*, seller, kind, gross_amount, reason, user, order_item=None, request=None):
    """Record a refund, dispute settlement or correction, carried into the seller's next statement."""
    from sellers.models import SellerProfile

    with transaction.atomic():
        # One adjustment at a time per seller, so two refunds cannot both pass the cap.
        SellerProfile.objects.select_for_update().filter(pk=seller.pk).first()
        gross_amount, fee_amount, source_statement, order = prepare_adjustment(
            seller=seller, kind=kind, gross_amount=gross_amount, reason=reason, order_item=order_item,
        )
        reason = reason.strip()
        adjustment = FinancialAdjustment.objects.create(
            seller=seller, kind=kind, order=order, order_item=order_item,
            order_number=order.order_number if order else '', source_statement=source_statement,
            gross_amount=gross_amount, fee_amount=fee_amount, reason=reason[:2000],
            effective_at=timezone.now(), created_by=user,
        )
        _audit(FinancialAuditLog.Action.ADJUSTMENT_CREATED, user, seller_id=seller.pk, adjustment=adjustment,
               request=request, details={'kind': kind, 'gross_amount': str(gross_amount),
                                         'fee_amount': str(fee_amount), 'reason': reason[:500]})
    return adjustment


# ---------------------------------------------------------------------------
# Platform summary
# ---------------------------------------------------------------------------

def platform_summary(queryset):
    totals = queryset.aggregate(
        gross=Sum('gross_sales'), fees=Sum('platform_fees'), adjustments=Sum('refunds_adjustments'),
        deductions=Sum('other_deductions'), net=Sum('net_earnings'), transactions=Sum('completed_sales_count'),
    )
    paid = queryset.filter(status=SellerStatement.Status.PAID).aggregate(net=Sum('net_earnings'))['net']
    unpaid_qs = queryset.exclude(status=SellerStatement.Status.PAID)
    unpaid = unpaid_qs.aggregate(net=Sum('net_earnings'))['net']
    return {
        'statement_count': queryset.count(),
        'seller_count': queryset.values('seller').distinct().count(),
        'total_gross_sales': money(totals['gross']),
        'total_completed_transactions': totals['transactions'] or 0,
        'total_platform_fees': money(totals['fees']),
        'total_refunds_adjustments': money(totals['adjustments']),
        'total_other_deductions': money(totals['deductions']),
        'total_net_payable': money(totals['net']),
        'total_paid': money(paid),
        'total_unpaid': money(unpaid),
        'unpaid_statement_count': unpaid_qs.count(),
    }


def parse_week(value):
    """'2026-11-23' (any day of the week) -> that week's Monday, or None."""
    if not value:
        return None
    if isinstance(value, date):
        return week_start_for(value)
    try:
        return week_start_for(date.fromisoformat(str(value)))
    except ValueError:
        raise StatementError('Use a date like 2026-11-23.')
