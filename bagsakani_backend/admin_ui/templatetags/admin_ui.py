"""
``{% admin_dashboard %}`` -- the BagsakAni super admin home page.

Four groups, every number a live COUNT or SUM (no row loads):
  * Needs you      queues where staff must act (amber when something waits)
  * Marketplace    who is here and what sold, in pesos and the BagsakAni fee
  * Coverage       open towns, agriculture offices, DA/PSA price freshness
  * Quick links    the /ops/producers/ backup portal pages (superusers)

A card only appears when the signed-in admin may view that model, and it links
to the matching list. Plan (subscription) cards appear only while
SELLER_PLANS_ENABLED is on; BagsakAni is commission-only by default.
Plain ORM only: the same queries run on SQLite (tests) and Postgres.
"""
from datetime import timedelta
from decimal import Decimal

from django import template
from django.conf import settings
from django.db.models import Q, Sum
from django.urls import NoReverseMatch, reverse
from django.utils import timezone

register = template.Library()

ATTENTION, OK, INFO = 'attention', 'ok', 'info'


def _url(name, query='', args=None):
    try:
        url = reverse(name, args=args)
    except NoReverseMatch:
        return None
    return f'{url}?{query}' if query else url


def _changelist(app_label, model_name, query=''):
    return _url(f'admin:{app_label}_{model_name}_changelist', query)


def _num(n):
    return f'{n:,}'


def _pesos(amount):
    amount = amount or Decimal('0')
    return f'₱{amount:,.0f}' if amount >= 1000 else f'₱{amount:,.2f}'


def _card(user, perm, label, count_fn, url, todo='', clear='', queue=False, value=None):
    """
    queue=True: a work queue; amber with the `todo` line when count > 0,
    green with the `clear` line when empty. Otherwise an information card.
    """
    if perm and not user.has_perm(perm):
        return None
    count = count_fn()
    if queue:
        tone = ATTENTION if count else OK
        hint = todo if count else (clear or 'Nothing waiting')
    else:
        tone, hint = INFO, todo
    return {
        'label': label,
        'count': count,
        'value': value(count) if callable(value) else (value if value is not None else _num(count)),
        'url': url,
        'hint': hint,
        'tone': tone,
        # Kept for templates/tests written against the old dashboard.
        'attention': tone == ATTENTION,
    }


def _needs_you(user, now):
    from escrow.models import Dispute, OrderEscrow, Refund
    from market.models import AbuseSignal, SellerPause
    from producers.models import ProducerVerification as PV
    from seller_verification.models import SellerVerification
    from sellers.models import SellerProfile
    from statements.models import SellerStatement

    open_pv = PV.objects.filter(status__in=PV.OPEN_STATUSES)
    ops = _url('producers_ops:queue')

    cards = [
        _card(
            user, 'producers.view_producerverification', 'Farmers waiting for you',
            lambda: open_pv.filter(route=PV.Route.ADMIN).count(),
            ops,
            todo='No MAO in their town, or the office did not act in time. Check the papers and decide.',
            clear='No farmer is waiting on the backup desk', queue=True,
        ),
        _card(
            user, 'producers.view_producerverification', 'Farmers with their town office',
            lambda: open_pv.filter(route__in=(PV.Route.MAO, PV.Route.PAO)).count(),
            ops,
            todo='The MAO or PAO is checking these. They come to you if nobody acts in time.',
        ),
        _card(
            user, 'sellers.view_sellerprofile', 'Seller applications',
            lambda: SellerProfile.objects.filter(status=SellerProfile.Status.PENDING).count(),
            _changelist('sellers', 'sellerprofile', 'status__exact=PENDING'),
            todo='New shops waiting for approval.', queue=True,
        ),
        _card(
            user, 'seller_verification.view_sellerverification', 'Seller ID checks',
            lambda: SellerVerification.objects.filter(
                status=SellerVerification.Status.PENDING_ADMIN_REVIEW).count(),
            _changelist('seller_verification', 'sellerverification', 'status__exact=PENDING_ADMIN_REVIEW'),
            todo='IDs and permits waiting for a person to check.', queue=True,
        ),
        _card(
            user, 'escrow.view_dispute', 'Open disputes',
            lambda: Dispute.objects.filter(status=Dispute.Status.OPEN).count(),
            _changelist('escrow', 'dispute', 'status__exact=OPEN'),
            todo='A buyer says the goods were not fresh, short or wrong. Decide who is right.',
            clear='No complaints waiting', queue=True,
        ),
        _card(
            user, 'escrow.view_refund', 'Refunds to send by hand',
            lambda: Refund.objects.filter(
                status__in=(Refund.Status.PENDING_STAFF, Refund.Status.FAILED)).count(),
            _changelist('escrow', 'refund'),
            todo='PayMongo could not return the money. Send it by GCash and record the reference.',
            clear='Every refund went through', queue=True,
        ),
        _card(
            user, 'market.view_abusesignal', 'Possible scams to check',
            lambda: AbuseSignal.objects.filter(reviewed=False).count(),
            _changelist('market', 'abusesignal', 'reviewed__exact=0'),
            todo='Shared phones, many cancellations, no-shows. Look, then mark as checked.',
            clear='No warning signs', queue=True,
        ),
        _card(
            user, 'market.view_sellerpause', 'Paused sellers',
            lambda: SellerPause.objects.filter(active=True).count(),
            _changelist('market', 'sellerpause', 'active__exact=1'),
            todo='Their products are hidden. Review and lift the pause when it is fixed.',
            clear='No seller is paused', queue=True,
        ),
        _card(
            user, 'statements.view_sellerstatement', 'Seller payouts to record',
            lambda: SellerStatement.objects.filter(status=SellerStatement.Status.FINALIZED).count(),
            _changelist('statements', 'sellerstatement', 'payout=unpaid'),
            todo='Statements are final; record the payout once the farmer is paid.', queue=True,
        ),
        _card(
            user, 'escrow.view_orderescrow', 'Money held for buyers',
            lambda: OrderEscrow.objects.filter(state=OrderEscrow.State.PAID_HELD).count(),
            _changelist('escrow', 'orderescrow', 'state__exact=PAID_HELD'),
            todo='Paid orders. The farmer is paid when the buyer receives the goods.',
        ),
    ]

    if _plans_on():
        from subscriptions.models import BuyerSubscriptionRequest, SubscriptionRequest
        cards += [
            _card(
                user, 'subscriptions.view_subscriptionrequest', 'Seller plan payments',
                lambda: SubscriptionRequest.objects.filter(status=SubscriptionRequest.Status.PENDING).count(),
                _changelist('subscriptions', 'subscriptionrequest', 'status__exact=PENDING'),
                todo='GCash payments to check.', queue=True,
            ),
            _card(
                user, 'subscriptions.view_buyersubscriptionrequest', 'Buyer plan payments',
                lambda: BuyerSubscriptionRequest.objects.filter(
                    status=BuyerSubscriptionRequest.Status.PENDING).count(),
                _changelist('subscriptions', 'buyersubscriptionrequest', 'status__exact=PENDING'),
                todo='GCash payments to check.', queue=True,
            ),
        ]
    return cards


def _marketplace(user, now):
    from accounts.models import User
    from market.models import NoShowEvent
    from matching.models import MatchOffer
    from orders.models import Order
    from products.models import Product
    from reservations.models import Hold, PreOrder
    from sellers.models import SellerProfile

    local = timezone.localtime(now)
    today = local.replace(hour=0, minute=0, second=0, microsecond=0)
    week = today - timedelta(days=today.weekday())
    month = today.replace(day=1)
    sold = Order.objects.exclude(status=Order.Status.CANCELLED).filter(created_at__gte=month)
    month_name = local.strftime('%B')

    def month_totals():
        return sold.aggregate(sales=Sum('total_amount'), commission=Sum('commission_amount'))

    totals = {}

    def sales():
        totals.update(month_totals())
        return sold.count()

    cards = [
        _card(user, 'accounts.view_user', 'Accounts', lambda: User.objects.count(),
              _changelist('accounts', 'user'), todo='Every account can buy; farmers also sell.'),
        _card(user, 'sellers.view_sellerprofile', 'Farmers selling',
              lambda: SellerProfile.objects.filter(status=SellerProfile.Status.APPROVED).count(),
              _changelist('sellers', 'sellerprofile', 'status__exact=APPROVED'),
              todo='Approved shops.'),
        _card(user, 'products.view_product', 'Products on sale',
              lambda: Product.objects.filter(is_available=True).count(),
              _changelist('products', 'product'), todo='Listings buyers can see now.'),
        _card(user, 'orders.view_order', 'Orders today',
              lambda: Order.objects.filter(created_at__gte=today).count(),
              _changelist('orders', 'order'),
              todo=f'This week: {_num(Order.objects.filter(created_at__gte=week).count())}'
              if user.has_perm('orders.view_order') else ''),
    ]
    if user.has_perm('orders.view_order'):
        count = sales()
        cards += [
            {
                'label': f'Sales in {month_name}', 'count': count,
                'value': _pesos(totals.get('sales')), 'url': _changelist('orders', 'order'),
                'hint': f'{_num(count)} order{"" if count == 1 else "s"}, cancelled ones left out.', 'tone': INFO, 'attention': False,
            },
            {
                'label': f'BagsakAni fees in {month_name}', 'count': count,
                'value': _pesos(totals.get('commission')), 'url': _changelist('orders', 'order'),
                'hint': 'Commission on those orders. Farmers keep the rest.', 'tone': INFO, 'attention': False,
            },
        ]
    cards += [
        _card(user, 'reservations.view_hold', 'Reservations',
              lambda: Hold.objects.filter(status=Hold.Status.ACTIVE).count(),
              _changelist('reservations', 'hold', 'status__exact=ACTIVE'),
              todo=f'Pre-orders waiting for harvest: {_num(PreOrder.objects.filter(status__in=PreOrder.LIVE).count())}'
              if user.has_perm('reservations.view_preorder') else 'Reserved and waiting for pickup.'),
        _card(user, 'matching.view_matchoffer', 'Matches waiting for farmers',
              lambda: MatchOffer.objects.filter(status=MatchOffer.Status.OFFERED).count(),
              _changelist('matching', 'matchoffer', 'status__exact=OFFERED'),
              todo='Buyer needs offered to a farmer who has not answered yet.'),
        _card(user, 'market.view_noshowevent', 'No-shows this week',
              lambda: NoShowEvent.objects.filter(created_at__gte=week).count(),
              _changelist('market', 'noshowevent'),
              todo='Buyers who were not there. Repeat ones move to pay-first.'),
    ]
    return cards


def _coverage(user, now):
    from prices.models import FetchRun
    from producers.models import Municipality, OfficeStaff

    cards = []
    if user.has_perm('producers.view_municipality'):
        towns = Municipality.objects.exclude(psgc_code='')
        open_towns = towns.filter(is_active=True)
        open_count = open_towns.count()
        # A subquery, so "an active MAO" means one staff row that is both.
        with_mao = OfficeStaff.objects.filter(
            level=OfficeStaff.Level.MAO, is_active=True).values('municipality_id')
        no_mao = open_towns.exclude(pk__in=with_mao).count()
        cards.append({
            'label': 'Towns open', 'count': open_count,
            'value': f'{_num(open_count)} of {_num(towns.count())}',
            'url': _url('producers_ops:municipalities') or _changelist('producers', 'municipality', 'is_active__exact=1'),
            'hint': 'Farmers can apply and sell only in open towns.', 'tone': INFO, 'attention': False,
        })
        cards.append(_card(
            None, '', 'Open towns with no MAO', lambda: no_mao,
            _url('producers_ops:staff') or _changelist('producers', 'officestaff'),
            todo='You are the backup checker there. Invite the town MAO to take over.',
            clear='Every open town has its MAO', queue=True,
        ) if user.has_perm('producers.view_officestaff') else None)
    cards.append(_card(
        user, 'producers.view_officestaff', 'Agriculture office staff',
        lambda: OfficeStaff.objects.filter(is_active=True).count(),
        _url('producers_ops:staff') or _changelist('producers', 'officestaff', 'is_active__exact=1'),
        todo='MAO, PAO and DA people who can verify farmers.',
    ))
    if user.has_perm('prices.view_fetchrun'):
        for label, feeds, max_age in (
            ('DA prices', Q(feed__startswith='da_'), timedelta(hours=48)),
            ('PSA farmgate prices', Q(feed='psa'), timedelta(days=10)),
        ):
            last = FetchRun.objects.filter(feeds, ok=True).order_by('-started_at').values_list(
                'started_at', flat=True).first()
            stale = last is None or now - last > max_age
            cards.append({
                'label': label, 'count': 0 if stale else 1,
                'value': timezone.localtime(last).strftime('%b %d, %I:%M %p') if last else 'Not yet',
                'url': _changelist('prices', 'fetchrun'),
                'hint': ('No price fetch has finished yet. Prices come in on the next scheduled run.'
                         if last is None else
                         'Prices are out of date. Open the fetch log to see what failed.' if stale
                         else 'Up to date.'),
                'tone': ATTENTION if stale else OK, 'attention': stale,
            })
    return cards


def _quick_links(user):
    if not user.is_superuser:
        return []
    links = [
        ('Verify farmers (backup desk)', 'producers_ops:queue'),
        ('Official lists (RSBSA, FishR)', 'producers_ops:registry'),
        ('Farmers', 'producers_ops:producers'),
        ('Town market prices', 'producers_ops:prices'),
        ('Towns', 'producers_ops:municipalities'),
        ('Office staff', 'producers_ops:staff'),
        ('Verification settings', 'producers_ops:settings'),
        ('Contact details typed before paying (30 days)', 'admin:chat_contactshareattempt_top'),
        ('Deals that may have left the app', 'admin:chat_contactshareattempt_leakage'),
        ('Price changes flagged for a look', 'admin:products_productpricechange_changelist'),
        ('SmartPath bill', 'admin:smartpath_income_smartpathpayment_bill'),
    ]
    return [{'label': label, 'url': url} for label, name in links if (url := _url(name))]


def _plans_on():
    return bool(getattr(settings, 'SELLER_PLANS_ENABLED', False))


@register.inclusion_tag('admin_ui/dashboard.html', takes_context=True)
def admin_dashboard(context):
    user = context['request'].user
    now = timezone.now()
    queue = [c for c in _needs_you(user, now) if c]
    return {
        'today': timezone.localtime(now),
        'waiting': sum(c['count'] for c in queue if c['tone'] == ATTENTION),
        'queue': queue,
        'overview': [c for c in _marketplace(user, now) if c],
        'coverage': [c for c in _coverage(user, now) if c],
        'links': _quick_links(user),
    }
