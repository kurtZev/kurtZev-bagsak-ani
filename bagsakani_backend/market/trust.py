"""
Buyer trust levels: what a buyer may do without paying first.

    NEW         cash on delivery up to ₱500, 2 open orders, holds need a
                deposit, anything delivered to someone else is paid first
    REGULAR     3 completed orders and no no-show lately: COD up to ₱2,000
    TRUSTED     10 completed and no no-show in 90 days: higher limits, free holds
    RESTRICTED  2 no-shows in 90 days: pay first, always
    BLOCKED     3 no-shows or a confirmed prank: staff review to unblock

Numbers are rows (TrustLevelRule) and MarketSettings, not code. Staff can
give a verified business a set level (BuyerProfile.trust_override).
"""
from dataclasses import dataclass, field
from datetime import timedelta
from decimal import Decimal

from django.utils import timezone
from rest_framework.exceptions import APIException

from .models import BuyerProfile, MarketSettings, NoShowEvent, TrustLevel, TrustLevelRule

DEFAULT_RULES = {
    TrustLevel.NEW: dict(may_order=True, cod_allowed=True, cod_limit=Decimal('500'), open_order_limit=2,
                         hold_needs_deposit=True, others_need_prepay=True),
    TrustLevel.REGULAR: dict(may_order=True, cod_allowed=True, cod_limit=Decimal('2000'), open_order_limit=5,
                             hold_needs_deposit=True, others_need_prepay=False),
    TrustLevel.TRUSTED: dict(may_order=True, cod_allowed=True, cod_limit=Decimal('5000'), open_order_limit=10,
                             hold_needs_deposit=False, others_need_prepay=False),
    TrustLevel.RESTRICTED: dict(may_order=True, cod_allowed=False, cod_limit=Decimal('0'), open_order_limit=2,
                                hold_needs_deposit=True, others_need_prepay=True),
    TrustLevel.BLOCKED: dict(may_order=False, cod_allowed=False, cod_limit=Decimal('0'), open_order_limit=0,
                             hold_needs_deposit=True, others_need_prepay=True),
}


class PaymentFirst(APIException):
    """402: allowed, but only when paid online first."""
    status_code = 402
    default_code = 'payment_required'

    def __init__(self, detail, reason):
        super().__init__({'detail': detail, 'code': 'PAY_FIRST', 'reason': reason})


class NotAllowedNow(APIException):
    """409: not allowed at this trust level right now."""
    status_code = 409
    default_code = 'not_allowed'

    def __init__(self, detail, reason):
        super().__init__({'detail': detail, 'code': 'NOT_ALLOWED', 'reason': reason})


def rule(level):
    obj = TrustLevelRule.objects.filter(level=level).first()
    if obj is None:
        obj = TrustLevelRule(level=level, **DEFAULT_RULES[level])
    return obj


@dataclass
class Trust:
    level: str
    rule: TrustLevelRule
    completed: int
    no_shows: int
    reasons: list = field(default_factory=list)

    @property
    def label(self):
        return TrustLevel(self.level).label


def _counts(user, cfg, now):
    from orders.models import Order

    profile = BuyerProfile.for_user(user)
    since = now - timedelta(days=cfg.no_show_window_days)
    if profile.trust_reset_at and profile.trust_reset_at > since:
        since = profile.trust_reset_at
    no_shows = NoShowEvent.objects.filter(buyer=user, created_at__gte=since).count()
    completed = Order.objects.filter(user=user, status=Order.Status.COMPLETED).count()
    return profile, completed, no_shows


def trust_for(user, now=None):
    now = now or timezone.now()
    cfg = MarketSettings.get()
    profile, completed, no_shows = _counts(user, cfg, now)
    if profile.blocked:
        level = TrustLevel.BLOCKED
    elif no_shows >= cfg.blocked_no_shows:
        level = TrustLevel.BLOCKED
    elif profile.trust_override in TrustLevel.values:
        level = profile.trust_override
    elif no_shows >= cfg.restricted_no_shows:
        level = TrustLevel.RESTRICTED
    elif completed >= cfg.trusted_min_completed and no_shows == 0:
        level = TrustLevel.TRUSTED
    elif completed >= cfg.regular_min_completed and no_shows == 0:
        level = TrustLevel.REGULAR
    else:
        level = TrustLevel.NEW
    return Trust(level=level, rule=rule(level), completed=completed, no_shows=no_shows)


def open_order_count(user):
    from orders.models import Order

    return Order.objects.filter(user=user).exclude(
        status__in=[Order.Status.COMPLETED, Order.Status.CANCELLED]).count()


def _peso(amount):
    return f'₱{Decimal(amount):,.0f}'


def summary(user):
    """The plain-words answer for GET /api/market/trust/."""
    cfg = MarketSettings.get()
    t = trust_for(user)
    r = t.rule
    pay_first = []
    if not r.may_order:
        pay_first.append('Your account is paused after missed orders. Contact BagsakAni to review it.')
    else:
        if not r.cod_allowed:
            pay_first.append('Pay online first for every order.')
        else:
            pay_first.append(f'Pay online first for orders above {_peso(r.cod_limit)}.')
        if r.hold_needs_deposit:
            pay_first.append('Reserving needs a small deposit.')
        if r.others_need_prepay:
            pay_first.append('Orders delivered to another person must be paid online first.')
    if t.level == TrustLevel.NEW:
        left = max(0, cfg.regular_min_completed - t.completed)
        hint = f'Finish {left} more order{"s" if left != 1 else ""} to pay cash for bigger orders.'
    elif t.level == TrustLevel.REGULAR:
        left = max(0, cfg.trusted_min_completed - t.completed)
        hint = f'Finish {left} more order{"s" if left != 1 else ""} with no missed delivery to reserve without a deposit.'
    elif t.level == TrustLevel.RESTRICTED:
        hint = f'Missed orders count for {cfg.no_show_window_days} days. Be there for your next orders.'
    elif t.level == TrustLevel.BLOCKED:
        hint = 'BagsakAni staff will review your account.'
    else:
        hint = ''
    return {
        'level': t.level,
        'label': t.label,
        'cod_allowed': r.cod_allowed,
        'cod_limit': str(r.cod_limit),
        'open_order_limit': r.open_order_limit,
        'open_orders': open_order_count(user),
        'hold_needs_deposit': r.hold_needs_deposit,
        'completed_orders': t.completed,
        'missed_orders': t.no_shows,
        'needs_prepay_reasons': pay_first,
        'next_level_hint': hint,
    }


def check_order(user, total, is_cod, for_someone_else):
    """Raises PaymentFirst (402) or NotAllowedNow (409) when this order is not allowed as asked."""
    t = trust_for(user)
    r = t.rule
    if not r.may_order:
        raise NotAllowedNow('Your account is paused after missed orders. Contact BagsakAni to review it.', 'blocked')
    if open_order_count(user) >= r.open_order_limit:
        raise NotAllowedNow(
            f'You can have {r.open_order_limit} orders in progress at a time. '
            'Receive or cancel one first.', 'open_order_limit')
    if not is_cod:
        return t
    if not r.cod_allowed:
        raise PaymentFirst('Please pay online for this order (QR Ph, GCash or Maya).', 'cod_not_allowed')
    if for_someone_else and r.others_need_prepay:
        raise PaymentFirst('An order delivered to another person must be paid online first.', 'for_someone_else')
    if Decimal(total) > r.cod_limit:
        raise PaymentFirst(
            f'Cash on delivery is up to {_peso(r.cod_limit)} for now. Pay online for this order, '
            'or make it smaller.', 'cod_limit')
    return t


def check_can_order(user):
    t = trust_for(user)
    if not t.rule.may_order:
        raise NotAllowedNow('Your account is paused after missed orders. Contact BagsakAni to review it.', 'blocked')
    return t


def hold_needs_deposit(user):
    return trust_for(user).rule.hold_needs_deposit


def record_no_show(buyer, kind, key, order=None, note=''):
    """Counts one no-show (once per key) and blocks at the limit. Returns the event or None if already counted."""
    event, created = NoShowEvent.objects.get_or_create(
        key=key[:120], defaults={'buyer': buyer, 'kind': kind, 'order': order, 'note': note[:255]})
    if not created:
        return None
    profile = BuyerProfile.for_user(buyer)
    BuyerProfile.objects.filter(pk=profile.pk).update(no_show_count=profile.no_show_count + 1)
    t = trust_for(buyer)
    if kind == NoShowEvent.Kind.PRANK_CONFIRMED and not profile.blocked:
        BuyerProfile.objects.filter(pk=profile.pk).update(blocked=True, blocked_reason='Prank order confirmed')
    elif t.level == TrustLevel.BLOCKED and not profile.blocked:
        BuyerProfile.objects.filter(pk=profile.pk).update(
            blocked=True, blocked_reason=('Prank order confirmed' if kind == NoShowEvent.Kind.PRANK_CONFIRMED
                                          else f'{t.no_shows} missed orders'))
    from .abuse import signal

    signal('NO_SHOW', buyer, f'noshow:{event.pk}', {'kind': kind, 'order_id': order.pk if order else None,
                                                    'note': note[:200]})
    return event


def unblock(profile, staff_user, note=''):
    """Staff review: unblock and start counting missed orders from now."""
    profile.blocked = False
    profile.blocked_reason = ''
    profile.trust_reset_at = timezone.now()
    profile.save(update_fields=['blocked', 'blocked_reason', 'trust_reset_at', 'updated_at'])
    return profile
