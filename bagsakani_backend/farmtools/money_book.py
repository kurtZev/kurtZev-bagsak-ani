"""
The farmer's money book for one month (Philippine time):

  online sales + walk-in sales - BagsakAni fees - delivery seat - expenses = profit

Online sales are order lines completed in the month, less refunds recorded in
the month (the same rule as the Sales record). BagsakAni fees are the fee on
those lines as stored on the order (so a refund also gives its fee back).
Delivery seat is what he paid for his own-vehicle seat in the month (trials
are free). Walk-in sales carry no fee.
"""
from datetime import timedelta
from decimal import Decimal

from django.db.models import Sum
from django.utils import timezone

from statements.sales_record import SalesRecordError, _aware, period_bounds

from .models import Expense, WalkInSale
from .stock import FarmToolError

ZERO = Decimal('0.00')


def month_bounds(value=None):
    value = value or timezone.localdate().strftime('%Y-%m')
    try:
        _, start, end = period_bounds('MONTH', value)
    except SalesRecordError as exc:
        raise FarmToolError(str(exc), field='month')
    return start, end


def book(seller, month=None):
    from market.models import DeliverySeatSubscription
    from orders.models import Order, OrderItem
    from statements.models import FinancialAdjustment

    start, end = month_bounds(month)
    start_at, end_at = _aware(start), _aware(end + timedelta(days=1))

    online, fees, orders = ZERO, ZERO, set()
    for item in OrderItem.objects.filter(seller=seller, order__status=Order.Status.COMPLETED,
                                         order__completed_at__gte=start_at, order__completed_at__lt=end_at):
        online += (item.quantity * item.price).quantize(Decimal('0.01'))
        fees += Decimal(item.commission_amount or 0)
        orders.add(item.order_id)
    adjustments = FinancialAdjustment.objects.filter(
        seller=seller, kind__in=[FinancialAdjustment.Kind.REFUND, FinancialAdjustment.Kind.DISPUTE],
        effective_at__gte=start_at, effective_at__lt=end_at).aggregate(g=Sum('gross_amount'), f=Sum('fee_amount'))
    online += adjustments['g'] or ZERO
    fees += adjustments['f'] or ZERO

    walk_ins = WalkInSale.objects.filter(seller=seller, sold_at__gte=start_at, sold_at__lt=end_at)
    walk_in = walk_ins.aggregate(t=Sum('total'))['t'] or ZERO

    seat = DeliverySeatSubscription.objects.filter(
        seller=seller, is_trial=False, created_at__gte=start_at, created_at__lt=end_at,
    ).aggregate(t=Sum('monthly_fee'))['t'] or ZERO

    by_category = {key: ZERO for key, _ in Expense.Category.choices}
    for row in (Expense.objects.filter(seller=seller, spent_on__gte=start, spent_on__lte=end)
                .values('category').annotate(t=Sum('amount'))):
        by_category[row['category']] = row['t'] or ZERO
    expenses = sum(by_category.values(), ZERO)

    profit = online + walk_in - fees - seat - expenses
    money = lambda v: str(Decimal(v).quantize(Decimal('0.01')))  # noqa: E731
    return {
        'month': start.strftime('%Y-%m'),
        'online_sales': money(online),
        'online_orders': len(orders),
        'walk_in_sales': money(walk_in),
        'walk_in_count': walk_ins.count(),
        'bagsakani_fees': money(fees),
        'delivery_seat': money(seat),
        'expenses': money(expenses),
        'expenses_by_category': [{'category': k, 'label': dict(Expense.Category.choices)[k], 'amount': money(v)}
                                 for k, v in by_category.items()],
        'profit': money(profit),
    }
