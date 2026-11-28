"""
``{% admin_dashboard %}`` -- the summary cards on the admin home page.

Every number is a live COUNT from the database; a card only appears when the
signed-in admin may view that model, and it links to the matching list.
"""
from django import template
from django.urls import NoReverseMatch, reverse
from django.utils import timezone

register = template.Library()


def _changelist(app_label, model_name, query=''):
    try:
        url = reverse(f'admin:{app_label}_{model_name}_changelist')
    except NoReverseMatch:
        return None
    return f'{url}?{query}' if query else url


def _card(user, perm, label, count_fn, url, hint='', attention=False):
    if not user.has_perm(perm):
        return None
    count = count_fn()
    return {
        'label': label,
        'count': count,
        'url': url,
        'hint': hint,
        # A pending queue with work in it gets the "needs attention" style.
        'attention': attention and count > 0,
    }


@register.inclusion_tag('admin_ui/dashboard.html', takes_context=True)
def admin_dashboard(context):
    from accounts.models import User
    from orders.models import Order
    from products.models import Product
    from seller_verification.models import SellerVerification
    from sellers.models import SellerProfile
    from statements.models import SellerStatement
    from subscriptions.models import (
        BuyerSubscription,
        BuyerSubscriptionRequest,
        SellerSubscription,
        SubscriptionRequest,
    )

    user = context['request'].user
    now = timezone.now()

    queue = [
        _card(
            user, 'sellers.view_sellerprofile', 'Seller applications',
            lambda: SellerProfile.objects.filter(status=SellerProfile.Status.PENDING).count(),
            _changelist('sellers', 'sellerprofile', 'status__exact=PENDING'),
            'Waiting for approval', attention=True,
        ),
        _card(
            user, 'seller_verification.view_sellerverification', 'Seller verifications',
            lambda: SellerVerification.objects.filter(
                status=SellerVerification.Status.PENDING_ADMIN_REVIEW).count(),
            _changelist('seller_verification', 'sellerverification', 'status__exact=PENDING_ADMIN_REVIEW'),
            'Pending admin review', attention=True,
        ),
        _card(
            user, 'subscriptions.view_subscriptionrequest', 'Seller plan payments',
            lambda: SubscriptionRequest.objects.filter(status=SubscriptionRequest.Status.PENDING).count(),
            _changelist('subscriptions', 'subscriptionrequest', 'status__exact=PENDING'),
            'GCash payments to check', attention=True,
        ),
        _card(
            user, 'subscriptions.view_buyersubscriptionrequest', 'Buyer plan payments',
            lambda: BuyerSubscriptionRequest.objects.filter(
                status=BuyerSubscriptionRequest.Status.PENDING).count(),
            _changelist('subscriptions', 'buyersubscriptionrequest', 'status__exact=PENDING'),
            'GCash payments to check', attention=True,
        ),
    ]

    queue.append(_card(
        user, 'statements.view_sellerstatement', 'Unpaid seller statements',
        lambda: SellerStatement.objects.filter(status=SellerStatement.Status.FINALIZED).count(),
        _changelist('statements', 'sellerstatement', 'payout=unpaid'),
        'Finalized, payout not yet recorded', attention=True,
    ))

    overview = [
        _card(
            user, 'accounts.view_user', 'Total users',
            lambda: User.objects.count(),
            _changelist('accounts', 'user'),
        ),
        _card(
            user, 'accounts.view_user', 'Buyers',
            lambda: User.objects.filter(role=User.Role.BUYER).count(),
            _changelist('accounts', 'user', 'role__exact=BUYER'),
            'Accounts with the buyer role',
        ),
        _card(
            user, 'accounts.view_user', 'Sellers',
            lambda: User.objects.filter(role=User.Role.SELLER).count(),
            _changelist('accounts', 'user', 'role__exact=SELLER'),
            'Accounts with the seller role',
        ),
        _card(
            user, 'subscriptions.view_sellersubscription', 'Active seller plans',
            lambda: SellerSubscription.objects.filter(
                status=SellerSubscription.Status.ACTIVE, end_date__gt=now,
            ).exclude(plan_id=SellerSubscription.PlanId.FREE).count(),
            _changelist('subscriptions', 'sellersubscription', 'status__exact=ACTIVE'),
            'Pro or Premium, within their term',
        ),
        _card(
            user, 'subscriptions.view_buyersubscription', 'Active buyer plans',
            lambda: BuyerSubscription.objects.filter(
                status=BuyerSubscription.Status.ACTIVE, end_date__gt=now,
            ).count(),
            _changelist('subscriptions', 'buyersubscription', 'status__exact=ACTIVE'),
            'Within their term',
        ),
        _card(
            user, 'orders.view_order', 'Orders',
            lambda: Order.objects.count(),
            _changelist('orders', 'order'),
            'All time',
        ),
        _card(
            user, 'products.view_product', 'Products',
            lambda: Product.objects.count(),
            _changelist('products', 'product'),
            'All listings',
        ),
    ]

    return {
        'queue': [c for c in queue if c],
        'overview': [c for c in overview if c],
    }
