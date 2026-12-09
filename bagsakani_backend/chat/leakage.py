"""
Staff overview of deals that may be moving outside the app. Plain counts, no
accusations: a pair that stopped ordering may simply have stopped needing
each other.

* Contact attempts: who typed contact details most in the last 30 days.
* Pairs whose orders stopped: one or more finished orders, none in the last
  45 days, both accounts still signing in.
* Pairs that chatted a lot without any order: 10 or more messages, no order.
"""
from datetime import timedelta

from django.db.models import Count, Max
from django.utils import timezone

STOPPED_DAYS = 45
CHATTY_MESSAGES = 10


def top_attempts(days=30, limit=100, now=None):
    from .models import ContactShareAttempt

    since = (now or timezone.now()) - timedelta(days=days)
    rows = (ContactShareAttempt.objects.filter(created_at__gte=since)
            .values('user_id', 'user__name', 'user__email')
            .annotate(total=Count('id'), chats=Count('conversation', distinct=True), last=Max('created_at'))
            .order_by('-total')[:limit])
    out = []
    for r in rows:
        kinds = (ContactShareAttempt.objects.filter(user_id=r['user_id'], created_at__gte=since)
                 .values_list('kind', flat=True))
        out.append([r['user_id'], r['user__name'], r['user__email'], r['total'], r['chats'],
                    ', '.join(sorted(set(kinds))), timezone.localtime(r['last']).strftime('%Y-%m-%d %H:%M')])
    return out


def pairs(now=None, stopped_days=STOPPED_DAYS, chatty=CHATTY_MESSAGES):
    """(stopped, chatty_no_order) rows for every conversation pair."""
    from orders.models import Order

    from .contact_mask import paid_order_between
    from .models import Conversation

    now = now or timezone.now()
    cutoff = now - timedelta(days=stopped_days)
    stopped, no_order = [], []
    convs = (Conversation.objects.select_related('buyer', 'farmer', 'farmer__seller_profile')
             .annotate(n=Count('messages'), last_msg=Max('messages__created_at')))
    for c in convs:
        seller = getattr(c.farmer, 'seller_profile', None)
        if seller is None:
            continue
        orders = Order.objects.filter(user=c.buyer, items__seller=seller).distinct()
        done = orders.filter(status=Order.Status.COMPLETED)
        last_done = done.aggregate(last=Max('completed_at'))['last']
        unmasked = 'yes' if paid_order_between(c.buyer_id, c.farmer_id) else 'no'
        both_active = all(u.is_active and u.last_login and u.last_login >= cutoff for u in (c.buyer, c.farmer))
        last_msg = timezone.localtime(c.last_msg).strftime('%Y-%m-%d') if c.last_msg else ''
        if last_done and last_done < cutoff and both_active and not orders.filter(created_at__gte=cutoff).exists():
            stopped.append([c.buyer.name, c.farmer.name, seller.shop_name, done.count(),
                            timezone.localtime(last_done).strftime('%Y-%m-%d'), c.n, last_msg, unmasked])
        elif c.n >= chatty and not orders.exclude(status=Order.Status.CANCELLED).exists() \
                and c.created_at < now - timedelta(days=7):
            no_order.append([c.buyer.name, c.farmer.name, seller.shop_name, c.n, last_msg])
    return stopped, no_order
