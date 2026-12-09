"""
SmartPath Women membership tiers, WoWFund per-order share, and Delivery Seat Subscriptions.

- Active Women's members (Basic / Bastante / Galante + Senior/PWD, taking the
  higher rate, never stacked) get their tier discount on BagsakAni and free
  local delivery routed to the unified Women's Delivery rider fleet.
- Non-members use Pickup / Meet-up, unless the farmer has an active
  FARMER_OWN_VEHICLE DeliverySeatSubscription (PHP 500/month) for BagsakAni
  Farmer Delivery.
- No referral fees in BagsakAni.
"""
from decimal import ROUND_HALF_UP, Decimal

from django.utils import timezone

from .models import BuyerProfile, DeliverySeatSubscription, MarketSettings, WoWFundEntry

CENT = Decimal('0.01')
ZERO = Decimal('0.00')


def _q(val):
    return Decimal(str(val)).quantize(CENT, rounding=ROUND_HALF_UP)


def _buyer_profile(user):
    if user is None or not getattr(user, 'pk', None):
        return None
    return BuyerProfile.objects.filter(user=user).first()


def is_active_women_member(user):
    bp = _buyer_profile(user)
    return bool(bp and bp.women_member_active and bp.women_link_id)


def member_discount_percent(user, cfg=None):
    """Returns the buyer's Women's membership discount % (0 for non-members)."""
    bp = _buyer_profile(user)
    if bp is None or not (bp.women_member_active and bp.women_link_id):
        return ZERO
    cfg = cfg or MarketSettings.get()
    tier_map = {
        'BASIC': Decimal(str(cfg.women_discount_basic_percent or ZERO)),
        'BASTANTE': Decimal(str(cfg.women_discount_bastante_percent or ZERO)),
        'GALANTE': Decimal(str(cfg.women_discount_galante_percent or ZERO)),
    }
    tier_rate = tier_map.get((bp.women_package or 'NONE').upper(), ZERO)
    if bp.women_is_senior:
        senior_rate = Decimal(str(cfg.women_discount_senior_percent or ZERO))
        return max(tier_rate, senior_rate)
    return tier_rate


def seller_has_active_delivery_seat(seller, now=None):
    if seller is None:
        return False
    now = now or timezone.now()
    return DeliverySeatSubscription.objects.filter(
        kind=DeliverySeatSubscription.SeatKind.FARMER_OWN_VEHICLE,
        seller=seller,
        is_active=True,
        starts_at__lte=now,
        ends_at__gte=now,
    ).exists()


def check_delivery_access(user, sellers, cfg=None):
    """
    Returns (allowed: bool, route_kind: str, reason: str).
    route_kind is 'women_group' | 'farmer_seat' | 'standard' | 'blocked'.
    """
    cfg = cfg or MarketSettings.get()
    # Group delivery for members goes through the per-farm checkout
    # (market.delivery_plan), which books the SmartPath Women leg; an order
    # without it is an ordinary delivery.
    if sellers and all(seller_has_active_delivery_seat(s) for s in sellers):
        return True, 'farmer_seat', ''
    if not cfg.enforce_member_or_subscribed_delivery:
        return True, 'standard', ''
    return (
        False,
        'blocked',
        'Delivery is for Women members or farmers with an active delivery subscription. Choose Pickup or Meet-up.',
    )


def compute_member_pricing(user, subtotal, cfg=None):
    """Returns (discount_amount, wowfund_amount, is_women_member)."""
    cfg = cfg or MarketSettings.get()
    bp = _buyer_profile(user)
    if bp is None or not (bp.women_member_active and bp.women_link_id):
        return ZERO, ZERO, False
    pct = member_discount_percent(user, cfg)
    discount = _q(Decimal(str(subtotal)) * pct / Decimal('100'))
    wf_pct = Decimal(str(cfg.women_wowfund_share_percent or ZERO))
    wowfund = _q(Decimal(str(subtotal)) * wf_pct / Decimal('100'))
    return discount, wowfund, True


def record_wowfund_for_order(order, goods_amount, cfg=None):
    """Idempotently records the per-transaction WoWFund share for an active Women's member."""
    cfg = cfg or MarketSettings.get()
    bp = _buyer_profile(order.user)
    if bp is None or not (bp.women_member_active and bp.women_link_id):
        return None
    wf_pct = Decimal(str(cfg.women_wowfund_share_percent or ZERO))
    amt = _q(Decimal(str(goods_amount)) * wf_pct / Decimal('100'))
    if amt <= ZERO:
        return None
    entry, _ = WoWFundEntry.objects.get_or_create(
        idempotency_key=f'wowfund:order:{order.pk}',
        defaults={
            'area_name': bp.women_area_name or bp.municipality or 'General',
            'order': order,
            'buyer': order.user,
            'goods_amount': _q(goods_amount),
            'share_percent': wf_pct,
            'amount': amt,
        },
    )
    return entry
