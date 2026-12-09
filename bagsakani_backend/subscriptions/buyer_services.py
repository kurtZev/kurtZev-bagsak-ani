"""
Buyer subscriptions: the same rule as sellers, on separate rows.

    SUBMIT (plan + GCash receipt) -> PENDING -> ADMIN APPROVES -> ACTIVE -> EXPIRED
                                             -> ADMIN REJECTS  -> REJECTED

Submitting a request never grants anything. :func:`approve_buyer_request`,
reachable only by administrators, is the one code path that activates a paid
buyer plan, and the term is computed here from the request's own snapshot.

Buyer plans live in :class:`BuyerSubscription`, never in
:class:`SellerSubscription`, so switching between buyer and seller mode on the
same account cannot touch the other side's plan.
"""

import logging
from datetime import timedelta

from django.db import IntegrityError, transaction
from django.utils import timezone

from .models import (
    BuyerPlan,
    BuyerSubscription,
    BuyerSubscriptionRequest,
    SubscriptionPaymentAccount,
)

logger = logging.getLogger(__name__)

# Machine-readable refusal codes (the app switches on these).
INVALID_PLAN = 'INVALID_PLAN'
FREE_PLAN_NOT_SUBSCRIBABLE = 'FREE_PLAN_NOT_SUBSCRIBABLE'
ALREADY_SUBSCRIBED = 'ALREADY_SUBSCRIBED'
DOWNGRADE_NOT_ALLOWED = 'DOWNGRADE_NOT_ALLOWED'
SUBSCRIPTION_PENDING_APPROVAL = 'SUBSCRIPTION_PENDING_APPROVAL'
PAYMENT_ACCOUNT_UNAVAILABLE = 'PAYMENT_ACCOUNT_UNAVAILABLE'
NOT_PENDING = 'NOT_PENDING'
REFERENCE_ALREADY_USED = 'REFERENCE_ALREADY_USED'

# Per-plan action the app renders on each plan card.
ACTION_CURRENT = 'CURRENT'
ACTION_PENDING = 'PENDING'
ACTION_SUBSCRIBE = 'SUBSCRIBE'
ACTION_UPGRADE = 'UPGRADE'
ACTION_UNAVAILABLE = 'UNAVAILABLE'


class BuyerSubscriptionError(Exception):
    """A buyer request or review action refused by the server."""

    def __init__(self, code, message, status_code=409):
        super().__init__(message)
        self.code = code
        self.message = message
        self.status_code = status_code

    def payload(self):
        return {'error_code': self.code, 'detail': self.message, 'message': self.message}


# ---------------------------------------------------------------------------
# Reads
# ---------------------------------------------------------------------------

def get_buyer_subscription(user):
    """The user's buyer subscription row (lapsed terms persisted as EXPIRED), or ``None``."""
    if not user or not getattr(user, 'is_authenticated', False):
        return None
    try:
        sub = BuyerSubscription.objects.select_related('plan').get(user=user)
    except BuyerSubscription.DoesNotExist:
        return None
    sub.check_and_update_lifecycle()
    return sub


def active_buyer_subscription(user):
    """The approved, ACTIVE, unexpired buyer subscription, or ``None``."""
    sub = get_buyer_subscription(user)
    return sub if sub is not None and sub.is_active else None


def user_has_active_buyer_plan(user) -> bool:
    return active_buyer_subscription(user) is not None


def offered_plans():
    return BuyerPlan.objects.filter(is_active=True)


def free_plan():
    """The default plan every buyer is on without a paid subscription (if configured)."""
    return next((p for p in offered_plans() if p.is_free), None)


# ---------------------------------------------------------------------------
# Request workflow
# ---------------------------------------------------------------------------

def submit_buyer_request(user, plan_id, receipt, payment_reference=''):
    """
    Records a PENDING request for a paid buyer plan. Grants nothing.

    Refuses (with :class:`BuyerSubscriptionError`) an unknown, inactive or free
    plan, a second request while one is pending, the plan already active, a
    cheaper plan while a paid one is active, and any request when no payment
    account is configured.
    """
    plan = BuyerPlan.objects.filter(pk=plan_id, is_active=True).first() if str(plan_id).isdigit() else None
    if plan is None:
        raise BuyerSubscriptionError(INVALID_PLAN, 'That plan is not available.', status_code=400)
    if plan.is_free:
        raise BuyerSubscriptionError(
            FREE_PLAN_NOT_SUBSCRIBABLE,
            f'{plan.name} is free and needs no subscription.',
            status_code=400,
        )

    account = SubscriptionPaymentAccount.current()
    if account is None:
        raise BuyerSubscriptionError(
            PAYMENT_ACCOUNT_UNAVAILABLE,
            'Subscription payments are not being accepted right now. Please try again later.',
            status_code=503,
        )

    try:
        with transaction.atomic():
            if BuyerSubscriptionRequest.objects.select_for_update().filter(
                user=user, status=BuyerSubscriptionRequest.Status.PENDING,
            ).exists():
                raise BuyerSubscriptionError(
                    SUBSCRIPTION_PENDING_APPROVAL,
                    'You already have a subscription request awaiting admin approval.',
                )

            # One GCash payment backs one subscription: a reference already
            # pending or approved (buyer or seller plan, any account) is
            # refused, as for seller plans (services._reference_in_use).
            reference = (payment_reference or '').strip()
            if reference:
                from .services import _reference_in_use, normalize_reference
                if _reference_in_use(reference) or _reference_in_use(normalize_reference(reference)):
                    raise BuyerSubscriptionError(
                        REFERENCE_ALREADY_USED,
                        'This GCash reference number was already used for another payment.',
                    )

            active = active_buyer_subscription(user)
            if active is not None:
                if active.plan_id == plan.id:
                    raise BuyerSubscriptionError(
                        ALREADY_SUBSCRIBED,
                        f'Your {plan.name} plan is already active.',
                    )
                if plan.price <= active.plan.price:
                    raise BuyerSubscriptionError(
                        DOWNGRADE_NOT_ALLOWED,
                        f'You can switch to {plan.name} after your current plan ends.',
                    )

            return BuyerSubscriptionRequest.objects.create(
                user=user,
                plan=plan,
                plan_name=plan.name,
                price=plan.price,
                duration_days=plan.duration_days,
                payment_method='GCASH',
                payment_reference=(payment_reference or '').strip()[:100],
                receipt=receipt,
                paid_to_account_name=account.account_name,
                paid_to_account_number=account.account_number,
            )
    except IntegrityError:
        # A concurrent double-submit lost the race on the unique constraint.
        raise BuyerSubscriptionError(
            SUBSCRIPTION_PENDING_APPROVAL,
            'You already have a subscription request awaiting admin approval.',
        )


def cancel_buyer_request(user) -> int:
    """Withdraws the user's pending request. Returns how many were cancelled."""
    return BuyerSubscriptionRequest.objects.filter(
        user=user, status=BuyerSubscriptionRequest.Status.PENDING,
    ).update(status=BuyerSubscriptionRequest.Status.CANCELLED, updated_at=timezone.now())


def approve_buyer_request(buyer_request, admin_user):
    """
    Activates the requested buyer plan. The only code path that grants it.

    Approving the plan already active renews it on top of the remaining term;
    any other plan starts a fresh term now. Approving twice is a no-op.
    """
    with transaction.atomic():
        req = BuyerSubscriptionRequest.objects.select_for_update(of=('self',)).select_related('plan').get(pk=buyer_request.pk)

        if req.status == BuyerSubscriptionRequest.Status.APPROVED:
            return req
        if req.status != BuyerSubscriptionRequest.Status.PENDING:
            raise BuyerSubscriptionError(
                NOT_PENDING, f'Only pending requests can be approved (this one is {req.status}).',
            )

        now = timezone.now()
        days = req.duration_days or req.plan.duration_days or 30
        sub = BuyerSubscription.objects.select_for_update().filter(user=req.user).first()

        if sub is not None and sub.is_active and sub.plan_id == req.plan_id:
            sub.end_date = max(sub.end_date, now) + timedelta(days=days)
        else:
            if sub is None:
                sub = BuyerSubscription(user=req.user, plan=req.plan, end_date=now)
            sub.plan = req.plan
            sub.start_date = now
            sub.end_date = now + timedelta(days=days)
        sub.price = req.price
        sub.status = BuyerSubscription.Status.ACTIVE
        sub.save()

        req.status = BuyerSubscriptionRequest.Status.APPROVED
        req.reviewed_at = now
        req.reviewed_by = admin_user
        req.rejection_reason = ''
        req.activated_at = now
        req.expires_at = sub.end_date
        req.save()

    _notify(
        req,
        title=f'{req.plan_name} Subscription Approved',
        message=f'Your BagSakAni {req.plan_name} plan is now active.',
        event=f'buyer_sub_request_approved_{req.id}',
    )
    return req


def reject_buyer_request(buyer_request, admin_user, reason=''):
    """Marks a pending request REJECTED. The buyer's current plan is untouched."""
    with transaction.atomic():
        req = BuyerSubscriptionRequest.objects.select_for_update().get(pk=buyer_request.pk)

        if req.status == BuyerSubscriptionRequest.Status.REJECTED:
            return req
        if req.status != BuyerSubscriptionRequest.Status.PENDING:
            raise BuyerSubscriptionError(
                NOT_PENDING, f'Only pending requests can be rejected (this one is {req.status}).',
            )

        req.status = BuyerSubscriptionRequest.Status.REJECTED
        req.reviewed_at = timezone.now()
        req.reviewed_by = admin_user
        req.rejection_reason = (reason or '').strip()
        req.save()

    message = f'Your BagSakAni {req.plan_name} subscription request was not approved.'
    if req.rejection_reason:
        message += f' Reason: {req.rejection_reason}'
    _notify(
        req,
        title='Subscription Request Rejected',
        message=message,
        event=f'buyer_sub_request_rejected_{req.id}',
    )
    return req


def cancel_buyer_subscription(subscription):
    """Admin-side: ends an active buyer subscription now."""
    subscription.status = BuyerSubscription.Status.CANCELLED
    subscription.save(update_fields=['status', 'updated_at'])
    return subscription


def expire_lapsed_buyer_subscriptions() -> int:
    """Persists EXPIRED on every lapsed term (the periodic sweep)."""
    return BuyerSubscription.objects.filter(
        status=BuyerSubscription.Status.ACTIVE, end_date__lte=timezone.now(),
    ).update(status=BuyerSubscription.Status.EXPIRED, updated_at=timezone.now())


def _notify(req, title, message, event):
    # A notification failure must never undo or block an admin decision.
    try:
        from notifications.services import NotificationService

        NotificationService.send_notification(
            recipient=req.user,
            title=title,
            message=message,
            data={
                'screen': 'buyer_subscription',
                'plan_id': req.plan_id,
                'request_status': req.status,
            },
            event_id=event,
        )
    except Exception:  # pragma: no cover - defensive
        logger.exception('Failed to send buyer subscription notification for request %s', req.id)


# ---------------------------------------------------------------------------
# Client-facing state
# ---------------------------------------------------------------------------

def plan_payload(plan):
    if plan is None:
        return None
    return {
        'id': plan.id,
        'code': plan.code,
        'name': plan.name,
        'description': plan.description,
        'price': str(plan.price),
        'duration_days': None if plan.is_free else plan.duration_days,
        'is_free': plan.is_free,
        'benefits': plan.benefit_list,
        'badge': plan.badge or None,
    }


def request_payload(req):
    if req is None:
        return None
    return {
        'id': req.id,
        'plan_id': req.plan_id,
        'plan_name': req.plan_name,
        'price': str(req.price),
        'duration_days': req.duration_days,
        'status': req.status,
        'payment_method': req.payment_method,
        'payment_reference': req.payment_reference,
        'has_receipt': bool(req.receipt),
        'submitted_at': req.submitted_at,
        'reviewed_at': req.reviewed_at,
        'rejection_reason': req.rejection_reason or None,
        'activated_at': req.activated_at,
        'expires_at': req.expires_at,
    }


def payment_qr_url(account, request=None):
    """Public URL of the account's GCash QR image, or ``None`` when none is uploaded."""
    if account is None or not account.qr_code:
        return None
    try:
        url = account.qr_code.url
    except Exception:
        return None
    if request is not None and url.startswith('/'):
        return request.build_absolute_uri(url)
    return url


def payment_account_payload(account=None, request=None):
    account = account if account is not None else SubscriptionPaymentAccount.current()
    if account is None:
        return None
    return {
        'provider': account.provider,
        'account_name': account.account_name,
        'account_number': account.account_number,
        'instructions': account.instructions or None,
        'qr_url': payment_qr_url(account, request),
    }


def buyer_subscription_state(user) -> dict:
    """
    Everything the buyer subscription page shows, computed on the server.

    ``status`` is one of NONE, PENDING, ACTIVE, REJECTED, EXPIRED, CANCELLED.
    ``is_active`` is only ever true for an approved, ACTIVE, unexpired plan.
    Each entry of ``plans`` carries the ``action`` its card should offer.
    """
    sub = get_buyer_subscription(user)
    active = sub if sub is not None and sub.is_active else None

    requests = BuyerSubscriptionRequest.objects.filter(user=user).select_related('plan')
    latest = requests.first()
    pending = requests.filter(status=BuyerSubscriptionRequest.Status.PENDING).first()

    status = 'NONE'
    if active is not None:
        status = 'ACTIVE'
    elif pending is not None:
        status = 'PENDING'
    elif latest is not None and latest.status == BuyerSubscriptionRequest.Status.REJECTED:
        status = 'REJECTED'
    elif sub is not None and sub.status in (BuyerSubscription.Status.EXPIRED, BuyerSubscription.Status.CANCELLED):
        status = str(sub.status)
    elif latest is not None and latest.status == BuyerSubscriptionRequest.Status.CANCELLED:
        status = 'CANCELLED'

    default_plan = free_plan()
    current_plan = active.plan if active is not None else default_plan

    plans = []
    for plan in offered_plans():
        if active is not None and plan.id == active.plan_id:
            action = ACTION_CURRENT
        elif pending is not None and plan.id == pending.plan_id:
            action = ACTION_PENDING
        elif plan.is_free:
            action = ACTION_CURRENT if active is None else ACTION_UNAVAILABLE
        elif pending is not None:
            action = ACTION_UNAVAILABLE
        elif active is not None:
            action = ACTION_UPGRADE if plan.price > active.plan.price else ACTION_UNAVAILABLE
        else:
            action = ACTION_SUBSCRIBE
        plans.append({**plan_payload(plan), 'action': action})

    return {
        'status': status,
        'is_active': active is not None,
        'current_plan': plan_payload(current_plan),
        'subscription': None if sub is None else {
            'plan': plan_payload(sub.plan),
            'status': sub.status,
            'is_active': sub.is_active,
            'price': str(sub.price),
            'start_date': sub.start_date,
            'end_date': sub.end_date,
        },
        'expires_at': active.end_date if active is not None else None,
        'badge': (active.plan.badge or None) if active is not None else None,
        'pending_request': request_payload(pending),
        'latest_request': request_payload(latest),
        'rejection_reason': (latest.rejection_reason or None) if status == 'REJECTED' else None,
        'plans': plans,
        'payment_account': payment_account_payload(),
    }
