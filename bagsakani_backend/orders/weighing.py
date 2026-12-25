"""
Weigh at packing for lines priced by weight.

Before pickup (status TO_SHIP), the farmer enters the actual scale weight and
uploads a scale photo:
- Lower or equal weight: applied right away. If paid ONLINE, the difference is
  refunded automatically from the held payment; on COD the buyer pays less cash.
- Higher weight: NEVER charged silently. Within MarketSettings.weight_over_tolerance_percent
  (default 10%), the buyer is asked to approve the extra; above it, the farmer
  sends the ordered amount or the buyer approves.
- Commission and suki are recalculated on the final amount.
"""
from decimal import ROUND_HALF_UP, Decimal, InvalidOperation

from django.db import transaction
from django.utils import timezone

CENT = Decimal('0.01')
ZERO = Decimal('0.00')

WEIGHT_UNITS = frozenset({
    'kg', 'kilo', 'kilos', 'kilogram', 'kilograms', 'kl', 'kls',
    'g', 'gm', 'gms', 'gram', 'grams',
    'lb', 'lbs', 'pound', 'pounds',
})


class WeighingError(Exception):
    def __init__(self, message, status=400, code='invalid'):
        super().__init__(message)
        self.message = message
        self.status = status
        self.code = code


def is_weight_unit(unit):
    cleaned = (unit or '').strip().lower()
    if cleaned.startswith('per '):
        cleaned = cleaned[4:].strip()
    return cleaned in WEIGHT_UNITS


def _q(val):
    return Decimal(str(val)).quantize(CENT, rounding=ROUND_HALF_UP)


def recalculate_order_totals(order):
    """Recomputes subtotal, total_amount, and commission/suki on the final quantities."""
    from market.commission import apply_to_order

    subtotal = ZERO
    for it in order.items.all():
        subtotal += (it.price * it.quantity).quantize(CENT, rounding=ROUND_HALF_UP)
    order.subtotal = subtotal
    order.total_amount = (subtotal + (order.shipping_fee or ZERO) + (order.buyer_platform_fee or ZERO)).quantize(CENT, rounding=ROUND_HALF_UP)
    order.save(update_fields=['subtotal', 'total_amount', 'updated_at'])
    apply_to_order(order)
    return order


@transaction.atomic
def record_scale_weight(order, item, seller_profile, actual_weight, scale_photo):
    """
    Farmer enters actual scale weight + scale photo before pickup.
    Returns (item, refunds_list).
    """
    from market.models import MarketSettings
    from orders.models import Order, OrderEvent, OrderItem

    order = Order.objects.select_for_update().get(pk=order.pk)
    item = OrderItem.objects.select_for_update().get(pk=item.pk, order=order)

    if item.seller_id != seller_profile.pk:
        raise WeighingError('You do not own this order item.', status=403, code='forbidden')
    if order.status != Order.Status.TO_SHIP:
        raise WeighingError(
            'Weight can only be recorded while preparing the order before pickup.',
            status=409,
            code='wrong_status',
        )
    if not is_weight_unit(item.unit):
        raise WeighingError('This item is not priced by weight.', status=400, code='not_weighted')
    if scale_photo is None:
        raise WeighingError('A photo of the item on the scale is required.', status=400, code='photo_required')

    try:
        weight = _q(actual_weight)
    except (InvalidOperation, TypeError, ValueError):
        raise WeighingError('Enter a valid weight.', status=400, code='invalid_weight')
    if weight <= ZERO:
        raise WeighingError('Actual weight must be greater than zero.', status=400, code='invalid_weight')

    ordered_qty = item.ordered_quantity if item.ordered_quantity is not None else item.quantity
    ordered_total = (ordered_qty * item.price).quantize(CENT, rounding=ROUND_HALF_UP)
    actual_total = (weight * item.price).quantize(CENT, rounding=ROUND_HALF_UP)
    diff = actual_total - ordered_total

    item.ordered_quantity = ordered_qty
    item.actual_weight = weight
    item.scale_photo = scale_photo
    item.weighed_at = timezone.now()
    item.weight_adjustment_amount = diff

    refunds = []
    if weight <= ordered_qty:
        item.quantity = weight
        item.weight_status = OrderItem.WeightStatus.CONFIRMED
        item.weight_over_tolerance = False
        item.save()
        recalculate_order_totals(order)

        if diff < ZERO and order.payment_method == Order.PaymentMethod.ONLINE:
            from escrow.services import refund_from_order

            refunds = refund_from_order(
                order,
                -diff,
                reason=f'Lower scale weight for {item.product_name} ({ordered_qty} -> {weight} {item.unit})',
                key=f'weigh-refund:order:{order.pk}:item:{item.pk}',
            )
    else:
        cfg = MarketSettings.get()
        tolerance_pct = cfg.weight_over_tolerance_percent or ZERO
        max_within = ordered_qty * (Decimal('1') + tolerance_pct / Decimal('100'))
        item.weight_over_tolerance = weight > max_within
        item.weight_status = OrderItem.WeightStatus.AWAITING_BUYER
        # Never charge silently: quantity and order total stay at ordered amount until buyer approves.
        item.save()

    OrderEvent.objects.create(
        order=order,
        kind='scale_weighed',
        text=f'Weighed {item.product_name}: {weight} {item.unit} (ordered {ordered_qty} {item.unit}).',
        by_user=seller_profile.user,
        by_label=seller_profile.shop_name,
        seller=seller_profile,
    )

    return item, refunds


@transaction.atomic
def buyer_respond_weight(order, item, buyer_user, approve):
    """
    Buyer approves or declines a higher actual scale weight.
    If approved: updates quantity, totals, and recalculates commission/suki.
    If declined: keeps ordered quantity (farmer sends the ordered amount).
    """
    from orders.models import Order, OrderEvent, OrderItem

    order = Order.objects.select_for_update().get(pk=order.pk)
    item = OrderItem.objects.select_for_update().get(pk=item.pk, order=order)

    if order.user_id != buyer_user.pk:
        raise WeighingError('Only the buyer can respond to this weight change.', status=403, code='forbidden')
    if order.status != Order.Status.TO_SHIP:
        raise WeighingError('This order can no longer be adjusted.', status=409, code='wrong_status')
    if item.weight_status != OrderItem.WeightStatus.AWAITING_BUYER:
        raise WeighingError('No pending weight approval for this item.', status=409, code='not_pending')

    if approve:
        item.quantity = item.actual_weight
        item.weight_status = OrderItem.WeightStatus.CONFIRMED
        item.save(update_fields=['quantity', 'weight_status'])
        recalculate_order_totals(order)
    else:
        if item.ordered_quantity is not None:
            item.quantity = item.ordered_quantity
        item.weight_status = OrderItem.WeightStatus.BUYER_DECLINED
        item.weight_adjustment_amount = ZERO
        item.save(update_fields=['quantity', 'weight_status', 'weight_adjustment_amount'])

    OrderEvent.objects.create(
        order=order,
        kind='weight_approved' if approve else 'weight_declined',
        text=(
            f'Buyer approved final weight {item.actual_weight} {item.unit} for {item.product_name}.'
            if approve else
            f'Buyer kept ordered quantity {item.quantity} {item.unit} for {item.product_name}.'
        ),
        by_user=buyer_user,
        by_label=getattr(buyer_user, 'name', '') or 'Buyer',
        seller=item.seller,
    )

    return item
