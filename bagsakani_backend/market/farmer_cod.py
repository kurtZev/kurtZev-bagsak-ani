"""
Cash the farmer collects himself (own-vehicle delivery, meet-up) - owner
2026-12-09: cash is allowed, with limits.

On a cash sale the farmer keeps all the cash, so he owes BagsakAni the fee
(SellerBalanceEntry COMMISSION_DEBIT, negative). It is taken from his next
online payout, or he pays it in the app (escrow Payment REMIT, to the
account staff check). While he owes more than farmer_cod_max_owed, or has
owed for longer than farmer_cod_max_days, his farm takes pay-to-account
orders only. Paying (or online sales covering it) lifts the block at once.
"""
from datetime import timedelta
from decimal import Decimal

from django.db.models import Sum
from django.utils import timezone

from .models import MarketSettings, SellerBalanceEntry

ZERO = Decimal('0.00')


def owed(seller):
    """What the farmer owes BagsakAni now (0 when BagsakAni owes him or they are even)."""
    total = SellerBalanceEntry.objects.filter(seller=seller).aggregate(s=Sum('amount'))['s'] or ZERO
    return max(ZERO, -Decimal(total)).quantize(Decimal('0.01'))


def owed_since(seller):
    """When the balance last went below zero and stayed there, or None."""
    running = ZERO
    since = None
    for amount, at in (SellerBalanceEntry.objects.filter(seller=seller)
                       .order_by('created_at', 'id').values_list('amount', 'created_at')):
        before = running
        running += amount
        if running < 0 and before >= 0:
            since = at
        elif running >= 0:
            since = None
    return since


def status(seller, now=None, cfg=None):
    """{'owed', 'since', 'blocked', 'reason', 'max_owed', 'max_days'} for the app and the checkout."""
    now = now or timezone.now()
    cfg = cfg or MarketSettings.get()
    amount = owed(seller)
    since = owed_since(seller) if amount > 0 else None
    reason = ''
    if amount > 0:
        if cfg.farmer_cod_max_owed and amount > cfg.farmer_cod_max_owed:
            reason = (f'owes BagsakAni PHP {amount} from cash sales (limit PHP {cfg.farmer_cod_max_owed})')
        elif cfg.farmer_cod_max_days and since and since <= now - timedelta(days=cfg.farmer_cod_max_days):
            reason = f'has owed BagsakAni for more than {cfg.farmer_cod_max_days} days'
    return {
        'owed': str(amount),
        'since': since.isoformat() if since else None,
        'blocked': bool(reason),
        'reason': reason,
        'max_owed': str(cfg.farmer_cod_max_owed),
        'max_days': cfg.farmer_cod_max_days,
    }


def blocked(seller, now=None, cfg=None):
    return status(seller, now, cfg)['blocked']


def check_cash_order(sellers, cfg=None):
    """The checkout's message when a farm in the cart takes no cash now, else ''."""
    cfg = cfg or MarketSettings.get()
    for seller in sellers:
        if blocked(seller, cfg=cfg):
            name = getattr(seller, 'shop_name', '') or 'A farm in your cart'
            return (f'{name} takes pay-to-account orders only right now. '
                    'Choose "Pay to account" for this order.')
    return ''
