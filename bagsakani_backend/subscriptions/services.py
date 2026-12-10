"""
The single source of truth for "is this user on an active paid plan?".

Every Pro/Premium-gated API asks these helpers rather than reading plan fields
itself, so there is exactly one definition of paid access in the backend.

Paid access is granted by one rule only:

    ADMIN APPROVAL + ACTIVE + NOT EXPIRED = PAID BENEFITS

A seller's request for a plan is a :class:`SubscriptionRequest`, carrying the
GCash payment made for it. Submitting it (and paying) never touches
:class:`SellerSubscription`; only :func:`approve_subscription_request`,
reachable solely by administrators, activates a paid plan:

    SUBMIT (reference + amount + receipt) -> payment PENDING, request PENDING
    ADMIN APPROVES -> payment VERIFIED, request APPROVED -> plan ACTIVE
    ADMIN APPROVES WITHOUT RECEIPT (permission + reason, receipt missing)
                   -> the same, with the override recorded
    ADMIN REJECTS  -> payment REJECTED, request REJECTED -> plan unchanged
"""

import logging
import re
from decimal import Decimal

from django.db import IntegrityError, transaction
from django.db.models import Q
from django.utils import timezone

from .models import (
    BuyerSubscriptionRequest,
    SellerSubscription,
    SubscriptionPaymentAccount,
    SubscriptionRequest,
)

logger = logging.getLogger(__name__)

PlanId = SellerSubscription.PlanId

# Plans that unlock the Pro features. Premium is a superset of Pro, so it
# grants everything Pro does.
PRO_PLAN_IDS = (PlanId.PRO, PlanId.PREMIUM)
PREMIUM_PLAN_IDS = (PlanId.PREMIUM,)
PAID_PLAN_IDS = PRO_PLAN_IDS

# Higher rank inherits every benefit of the lower ranks.
PLAN_RANK = {PlanId.FREE: 0, PlanId.PRO: 1, PlanId.PREMIUM: 2}

# Shown to a free user who calls a Pro-only endpoint directly.
PRO_REQUIRED_MESSAGE = (
    'This feature is available to BagSakAni Pro subscribers. '
    'Upgrade your plan to unlock it.'
)
PREMIUM_REQUIRED_MESSAGE = (
    'This feature is available to BagSakAni Premium subscribers. '
    'Upgrade your plan to unlock it.'
)


PAYMENT_METHOD_GCASH = 'GCASH'

# Machine-readable refusal codes (the app switches on these).
INVALID_PLAN = 'INVALID_PLAN'
PAYMENT_ACCOUNT_UNAVAILABLE = 'PAYMENT_ACCOUNT_UNAVAILABLE'
REFERENCE_REQUIRED = 'REFERENCE_REQUIRED'
INVALID_REFERENCE = 'INVALID_REFERENCE'
REFERENCE_ALREADY_USED = 'REFERENCE_ALREADY_USED'
AMOUNT_REQUIRED = 'AMOUNT_REQUIRED'
AMOUNT_MISMATCH = 'AMOUNT_MISMATCH'
SUBSCRIPTION_PENDING_APPROVAL = 'SUBSCRIPTION_PENDING_APPROVAL'
NOT_PENDING = 'NOT_PENDING'
PAYMENT_INCOMPLETE = 'PAYMENT_INCOMPLETE'
RECEIPT_REQUIRED = 'RECEIPT_REQUIRED'
RECEIPT_MISSING = 'RECEIPT_MISSING'
RECEIPT_PRESENT = 'RECEIPT_PRESENT'
OVERRIDE_REASON_REQUIRED = 'OVERRIDE_REASON_REQUIRED'
OVERRIDE_NOT_ALLOWED = 'OVERRIDE_NOT_ALLOWED'

# Django permission that allows approving a payment that has no receipt.
APPROVE_WITHOUT_RECEIPT_PERMISSION = 'subscriptions.approve_without_receipt'
REJECTION_REASON_REQUIRED = 'REJECTION_REASON_REQUIRED'

# GCash reference numbers are 13 digits; allow some slack in length, but
# never letters or free text.
_REFERENCE_RE = re.compile(r'^[0-9]{8,20}$')


class SubscriptionRequestError(Exception):
    """A submission or review action the server refuses."""

    def __init__(self, message, code=NOT_PENDING, status_code=409):
        super().__init__(message)
        self.code = code
        self.message = message
        self.status_code = status_code

    def payload(self):
        return {'error_code': self.code, 'detail': self.message, 'message': self.message}


def normalize_reference(value) -> str:
    """The reference number as GCash prints it, without spaces or dashes."""
    return re.sub(r'[\s\-]', '', str(value or ''))


def expected_price(plan_id) -> Decimal:
    """What the plan costs, from the server's plan table — never from the client."""
    return Decimal(str(SellerSubscription.PLAN_CONFIGS[plan_id]['price'])).quantize(Decimal('0.01'))


# ---------------------------------------------------------------------------
# Access checks
# ---------------------------------------------------------------------------

def get_or_create_subscription(user):
    """The user's entitlement row, with lapsed plans rolled over and the trial granted."""
    from .entitlements import get_subscription

    return get_subscription(user)


def has_active_subscription(user, plan=None):
    """
    The user's approved, ACTIVE, unexpired paid :class:`SellerSubscription`,
    or ``None``.

    ``plan`` is the minimum plan required: ``'pro'`` is satisfied by Pro or
    Premium, ``'premium'`` only by Premium. Omit it for "any paid plan".

    A paid plan whose ``end_date`` has passed counts as expired even if the
    stored status has not been rewritten yet, so access ends the moment the
    subscription lapses rather than at the next lifecycle sweep.
    """
    if not user or not getattr(user, 'is_authenticated', False):
        return None

    try:
        subscription = user.subscription
    except SellerSubscription.DoesNotExist:
        return None

    # Rewrites a lapsed paid plan back to Free and resets monthly usage.
    subscription.check_and_update_lifecycle()

    if not subscription.is_paid_plan_active:
        return None
    if plan is not None and PLAN_RANK.get(subscription.plan_id, 0) < PLAN_RANK[plan]:
        return None
    return subscription


def user_has_active_pro_subscription(user) -> bool:
    """True when ``user`` currently holds an approved, active Pro (or Premium) plan."""
    return has_active_subscription(user, PlanId.PRO) is not None


def user_has_active_premium_subscription(user) -> bool:
    """True when ``user`` currently holds an approved, active Premium plan."""
    return has_active_subscription(user, PlanId.PREMIUM) is not None


def active_pro_subscription_filter(prefix: str = '') -> Q:
    """
    A ``Q`` object selecting rows whose related user holds active Pro.

    Used to keep store queries to a single database round trip instead of
    checking each seller's subscription in Python. Mirrors
    :attr:`SellerSubscription.is_paid_plan_active`.

    ``prefix`` is the lookup path from the queried model to the user, e.g.
    ``'user'`` when filtering ``SellerProfile``.
    """
    path = f'{prefix}__subscription' if prefix else 'subscription'

    return (
        Q(**{f'{path}__plan_id__in': PRO_PLAN_IDS})
        & Q(**{f'{path}__status': SellerSubscription.Status.ACTIVE})
        & Q(**{f'{path}__end_date__gt': timezone.now()})
    )


# ---------------------------------------------------------------------------
# Request workflow
# ---------------------------------------------------------------------------

def _pending_error():
    return SubscriptionRequestError(
        'You already have a subscription payment waiting for admin verification.',
        code=SUBSCRIPTION_PENDING_APPROVAL,
    )


def _reference_in_use(reference) -> bool:
    """
    Whether a GCash reference already backs a payment that is awaiting review
    or was accepted, for any user or plan type. A rejected or withdrawn
    payment frees its reference so the owner can resubmit it.
    """
    seller = SubscriptionRequest.objects.filter(
        payment_reference=reference,
        status__in=(SubscriptionRequest.Status.PENDING, SubscriptionRequest.Status.APPROVED),
    )
    buyer = BuyerSubscriptionRequest.objects.filter(
        payment_reference__iexact=reference,
        status__in=(BuyerSubscriptionRequest.Status.PENDING, BuyerSubscriptionRequest.Status.APPROVED),
    )
    return seller.exists() or buyer.exists()


def submit_subscription_request(
    user,
    plan_id,
    *,
    receipt=None,
    payment_reference='',
    amount_paid=None,
    payment_date=None,
    payment_method=PAYMENT_METHOD_GCASH,
):
    """
    Records a GCash payment for a paid plan as a PENDING request. Grants nothing.

    The GCash reference number and the receipt GCash issued are both required.
    (Only an authorized admin can approve a payment without a receipt; see
    :func:`approve_without_receipt`.) The price, term and receiving account
    come from the server; the amount the seller reports is stored as given and
    compared on review, so a mismatched amount is recorded (and flagged) but
    can never be approved.

    Returns ``(request, created)``. Re-sending the same payment while it is
    pending (a double tap) returns the existing request; any other payment
    while one is pending is refused.
    """
    plan_id = str(plan_id).lower()
    if plan_id not in PAID_PLAN_IDS:
        raise SubscriptionRequestError(
            'Only Pro or Premium need a subscription payment.', code=INVALID_PLAN, status_code=400,
        )

    account = SubscriptionPaymentAccount.current()
    if account is None:
        raise SubscriptionRequestError(
            'GCash subscription payments are not available right now. Please try again later.',
            code=PAYMENT_ACCOUNT_UNAVAILABLE,
            status_code=503,
        )
    if not receipt:
        raise SubscriptionRequestError(
            'Please upload your GCash payment receipt before submitting.',
            code=RECEIPT_REQUIRED,
            status_code=400,
        )
    reference = normalize_reference(payment_reference)
    if not reference:
        raise SubscriptionRequestError(
            'Please enter the GCash reference number.', code=REFERENCE_REQUIRED, status_code=400,
        )
    if not _REFERENCE_RE.match(reference):
        raise SubscriptionRequestError(
            'Enter the reference number exactly as shown on your GCash receipt.',
            code=INVALID_REFERENCE,
            status_code=400,
        )
    if amount_paid is None:
        raise SubscriptionRequestError(
            'Please enter the amount you paid.', code=AMOUNT_REQUIRED, status_code=400,
        )

    cfg = SellerSubscription.PLAN_CONFIGS[plan_id]
    try:
        with transaction.atomic():
            pending = list(
                SubscriptionRequest.objects.select_for_update().filter(
                    user=user, status=SubscriptionRequest.Status.PENDING,
                )
            )
            for existing in pending:
                if existing.plan_id == plan_id and existing.payment_reference == reference:
                    return existing, False
            if pending:
                raise _pending_error()

            if _reference_in_use(reference):
                raise SubscriptionRequestError(
                    'This GCash reference number was already used for another payment.',
                    code=REFERENCE_ALREADY_USED,
                )

            request = SubscriptionRequest.objects.create(
                user=user,
                plan_id=plan_id,
                price=expected_price(plan_id),
                # Pro runs 1 month, Premium 3 months.
                duration_days=cfg['duration_days'],
                payment_method=(payment_method or PAYMENT_METHOD_GCASH)[:30],
                payment_reference=reference[:100],
                payment_status=SubscriptionRequest.PaymentStatus.PENDING,
                amount_paid=Decimal(str(amount_paid)).quantize(Decimal('0.01')),
                payment_date=payment_date or timezone.localdate(),
                receipt=receipt,
                paid_to_account_name=account.account_name,
                paid_to_account_number=account.account_number,
            )
    except IntegrityError:
        # A concurrent double-submit lost the race on the unique constraint.
        raise _pending_error()

    _notify(
        request,
        title='Subscription Payment Submitted',
        message=(
            'Your subscription payment has been submitted and is waiting for admin verification.'
        ),
        event=f'sub_request_submitted_{request.id}',
    )
    return request, True


def cancel_pending_requests(user) -> int:
    """Withdraws the user's pending request(s). Returns how many were cancelled."""
    return SubscriptionRequest.objects.filter(
        user=user, status=SubscriptionRequest.Status.PENDING,
    ).update(
        status=SubscriptionRequest.Status.CANCELLED,
        payment_status=SubscriptionRequest.PaymentStatus.CANCELLED,
        updated_at=timezone.now(),
    )


def approve_subscription_request(subscription_request, admin_user, *, without_receipt_reason=None):
    """
    Verifies the payment and activates the requested plan. The only code path
    that grants paid access.

    Refuses a request that is not pending, lacks its GCash reference number or
    amount, has no receipt, or whose amount differs from the plan price.
    Passing ``without_receipt_reason`` is the admin receipt override (see
    :func:`approve_without_receipt`). Approving the plan the user already
    holds renews it on top of the remaining term; approving any other plan
    starts a fresh term now. Approving an already-approved request is a no-op,
    so a double-clicked approval activates nothing twice.
    """
    override = without_receipt_reason is not None
    reason = (without_receipt_reason or '').strip()
    if override:
        if not (admin_user and admin_user.is_staff and admin_user.has_perm(APPROVE_WITHOUT_RECEIPT_PERMISSION)):
            raise SubscriptionRequestError(
                'You are not allowed to approve payments without a receipt.',
                code=OVERRIDE_NOT_ALLOWED,
                status_code=403,
            )
        if not reason:
            raise SubscriptionRequestError(
                'Enter how you verified this payment in GCash before approving it without a receipt.',
                code=OVERRIDE_REASON_REQUIRED,
                status_code=400,
            )

    with transaction.atomic():
        req = SubscriptionRequest.objects.select_for_update().get(pk=subscription_request.pk)

        if req.status == SubscriptionRequest.Status.APPROVED:
            return req
        if (
            req.status != SubscriptionRequest.Status.PENDING
            or req.payment_status != SubscriptionRequest.PaymentStatus.PENDING
        ):
            raise SubscriptionRequestError(
                f'Only pending requests can be approved (this one is {req.status}).'
            )
        if not req.has_payment_details:
            raise SubscriptionRequestError(
                'This request has no GCash reference number or amount, so the payment '
                'cannot be verified. Reject it and ask the user to submit their payment.',
                code=PAYMENT_INCOMPLETE,
            )
        if override and req.receipt:
            raise SubscriptionRequestError(
                'This payment has a receipt. Use Approve instead.',
                code=RECEIPT_PRESENT,
            )
        if not override and not req.receipt:
            raise SubscriptionRequestError(
                'This payment has no receipt. If you verified it in GCash, use '
                '"Approve without receipt" and record how you verified it.',
                code=RECEIPT_MISSING,
            )
        # ``price`` was set by the server from the plan table at submission.
        if not req.amount_matches:
            raise SubscriptionRequestError(
                f'The amount paid (PHP {req.amount_paid}) does not match the {req.plan_name} '
                f'price (PHP {req.price}). Reject it with a reason instead.',
                code=AMOUNT_MISMATCH,
            )

        sub, _ = SellerSubscription.objects.select_for_update().get_or_create(
            user=req.user,
            defaults={'plan_id': PlanId.FREE, 'plan_name': 'Free', 'price': 0.00},
        )
        sub.check_and_update_lifecycle()

        if sub.is_paid_plan_active and sub.plan_id == req.plan_id:
            sub.extend_by(req.duration_days)
        else:
            sub.upgrade_to(req.plan_id, days=req.duration_days)
        if sub.price != req.price:
            # What this seller actually agreed to pay, e.g. an older Premium
            # request submitted before a price change — never re-priced.
            sub.price = req.price
            sub.save(update_fields=['price', 'updated_at'])

        now = timezone.now()
        req.status = SubscriptionRequest.Status.APPROVED
        req.payment_status = SubscriptionRequest.PaymentStatus.VERIFIED
        req.reviewed_at = now
        req.reviewed_by = admin_user
        req.rejection_reason = ''
        req.activated_at = now
        req.expires_at = sub.end_date
        req.receipt_override = override
        req.receipt_override_reason = reason if override else ''
        req.save()

    _drop_cached_subscription(req.user)
    _notify(
        req,
        title=f'{req.plan_name} Subscription Approved',
        message=f'Your {req.plan_name} subscription has been approved and is now active.',
        event=f'sub_request_approved_{req.id}',
    )
    return req


def approve_without_receipt(subscription_request, admin_user, reason):
    """
    The admin receipt override: activates a pending payment that has no
    receipt, after the admin verified the reference and amount directly in
    GCash. Needs the ``approve_without_receipt`` permission and a reason, both
    recorded on the payment. The user gets the normal approval notification.
    """
    return approve_subscription_request(subscription_request, admin_user, without_receipt_reason=reason or '')


def reject_subscription_request(subscription_request, admin_user, reason=''):
    """
    Marks a pending request and its payment REJECTED, with the reason shown to
    the user. The user's current plan is untouched, and the record is kept so
    the user can submit a new payment without losing this one.
    """
    reason = (reason or '').strip()
    with transaction.atomic():
        req = SubscriptionRequest.objects.select_for_update().get(pk=subscription_request.pk)

        if req.status == SubscriptionRequest.Status.REJECTED:
            return req
        if req.status != SubscriptionRequest.Status.PENDING:
            raise SubscriptionRequestError(
                f'Only pending requests can be rejected (this one is {req.status}).'
            )
        if not reason:
            raise SubscriptionRequestError(
                'Enter the reason for rejecting this payment. The user will see it.',
                code=REJECTION_REASON_REQUIRED,
                status_code=400,
            )

        req.status = SubscriptionRequest.Status.REJECTED
        req.payment_status = SubscriptionRequest.PaymentStatus.REJECTED
        req.reviewed_at = timezone.now()
        req.reviewed_by = admin_user
        req.rejection_reason = reason
        req.save()

    _notify(
        req,
        title='Subscription Payment Rejected',
        message=f'Your subscription payment was rejected.\nReason: {req.rejection_reason}',
        event=f'sub_request_rejected_{req.id}',
    )
    return req


def _drop_cached_subscription(user):
    """Forgets a cached ``user.subscription`` so the next read sees the new plan."""
    user._state.fields_cache.pop('subscription', None)


def _notify(req, title, message, event):
    # A notification failure must never undo or block an admin decision.
    try:
        from notifications.services import NotificationService

        NotificationService.send_notification(
            recipient=req.user,
            title=title,
            message=message,
            data={
                'screen': 'subscription',
                'plan_id': req.plan_id,
                'request_status': req.status,
            },
            event_id=event,
        )
    except Exception:  # pragma: no cover - defensive
        logger.exception('Failed to send subscription review notification for request %s', req.id)


# ---------------------------------------------------------------------------
# Client-facing state
# ---------------------------------------------------------------------------

def _request_payload(req):
    if req is None:
        return None
    return {
        'id': req.id,
        'plan': req.plan_id,
        'plan_name': req.plan_name,
        'status': req.status,
        'payment_status': req.payment_status,
        'price': str(req.price),
        'amount_paid': None if req.amount_paid is None else str(req.amount_paid),
        'amount_matches': req.amount_matches,
        'payment_date': req.payment_date,
        'payment_method': req.payment_method,
        'payment_reference': req.payment_reference,
        'has_receipt': bool(req.receipt),
        'paid_to_account_name': req.paid_to_account_name or None,
        'paid_to_account_number': req.paid_to_account_number or None,
        'submitted_at': req.submitted_at,
        'reviewed_at': req.reviewed_at,
        'rejection_reason': req.rejection_reason or None,
        'expires_at': req.expires_at,
    }


def subscription_state(user) -> dict:
    """
    What the app should display, computed entirely on the server.

    ``status`` is one of FREE, TRIAL, PENDING, ACTIVE, REJECTED, EXPIRED,
    CANCELLED. ``is_active`` is only ever true for an approved, active,
    unexpired paid plan — never for a pending request or the trial.
    ``active_plan`` is the stored plan whose paid benefits apply right now;
    ``effective_plan`` (trial / free / pro / premium) is the plan whose limits
    apply, and ``limits`` / ``usage`` / ``features`` spell those out.
    """
    from . import plans as plan_matrix
    from .entitlements import usage_summary

    state = {
        'plan': PlanId.FREE.value,
        'plan_name': 'Free',
        'status': 'FREE',
        'is_active': False,
        'is_pro': False,
        'is_premium': False,
        'active_plan': PlanId.FREE.value,
        'expires_at': None,
        'end_date': None,
        'approved_at': None,
        'submitted_at': None,
        'rejection_reason': None,
        'pending_request': None,
        'latest_request': None,
    }
    if not user or not getattr(user, 'is_authenticated', False):
        return state

    # Grants the trial when due, so every field below reflects it.
    summary = usage_summary(user)
    state.update(summary)

    active = has_active_subscription(user)
    try:
        sub = user.subscription
    except SellerSubscription.DoesNotExist:
        sub = None

    # One query for all three (newest first, the model's ordering); a user
    # has a handful of requests, and each lookup used to be a round trip.
    requests = list(SubscriptionRequest.objects.filter(user=user))
    latest = requests[0] if requests else None
    pending = next((r for r in requests if r.status == SubscriptionRequest.Status.PENDING), None)
    last_approved = next((r for r in requests if r.status == SubscriptionRequest.Status.APPROVED), None)

    state['pending_request'] = _request_payload(pending)
    state['latest_request'] = _request_payload(latest)

    def use_plan(plan_id):
        plan_id = str(plan_id)
        state['plan'] = plan_id
        state['plan_name'] = SellerSubscription.PLAN_CONFIGS[plan_id]['name']

    if active is not None:
        use_plan(active.plan_id)
        state.update({
            'status': 'ACTIVE',
            'is_active': True,
            'is_pro': active.plan_id in PRO_PLAN_IDS,
            'is_premium': active.plan_id in PREMIUM_PLAN_IDS,
            'active_plan': str(active.plan_id),
            'expires_at': active.end_date,
            'end_date': active.end_date,
            'approved_at': last_approved.reviewed_at if last_approved else active.start_date,
        })
    elif pending is not None:
        use_plan(pending.plan_id)
        state.update({'status': 'PENDING', 'submitted_at': pending.submitted_at})
    elif latest is not None and latest.status == SubscriptionRequest.Status.REJECTED:
        use_plan(latest.plan_id)
        state.update({
            'status': 'REJECTED',
            'submitted_at': latest.submitted_at,
            'rejection_reason': latest.rejection_reason or None,
        })
    elif sub is not None and sub.status in (
        SellerSubscription.Status.EXPIRED, SellerSubscription.Status.CANCELLED,
    ):
        if last_approved is not None:
            use_plan(last_approved.plan_id)
            state['approved_at'] = last_approved.reviewed_at
        state['status'] = str(sub.status)
    elif summary['trial']['status'] == 'ACTIVE':
        state.update({
            'plan': plan_matrix.TRIAL,
            'plan_name': plan_matrix.PLANS[plan_matrix.TRIAL]['name'],
            'status': 'TRIAL',
            'expires_at': summary['trial']['ends_at'],
        })
    elif summary['trial']['status'] == 'EXPIRED':
        # The trial ended and no paid plan followed: the seller is on Free.
        state.update({
            'plan': plan_matrix.TRIAL,
            'plan_name': plan_matrix.PLANS[plan_matrix.TRIAL]['name'],
            'status': 'EXPIRED',
        })

    return state


def payment_settings_payload(request=None) -> dict:
    """
    What the app needs to take a GCash subscription payment — only fields
    meant for subscribers. When payments are switched off (or no account is
    configured) the account details are withheld, not just flagged.
    """
    from .buyer_services import payment_qr_url

    account = SubscriptionPaymentAccount.current()
    enabled = account is not None
    return {
        'gcash_enabled': enabled,
        'payment_method': PAYMENT_METHOD_GCASH,
        'gcash_account_name': account.account_name if enabled else None,
        'gcash_number': account.account_number if enabled else None,
        'gcash_qr_url': payment_qr_url(account, request) if enabled else None,
        'payment_instructions': (account.instructions or None) if enabled else None,
        'pro_price': str(expected_price(PlanId.PRO)),
        'premium_price': str(expected_price(PlanId.PREMIUM)),
        'pro_duration_days': SellerSubscription.PLAN_CONFIGS[PlanId.PRO]['duration_days'],
        'premium_duration_days': SellerSubscription.PLAN_CONFIGS[PlanId.PREMIUM]['duration_days'],
        'updated_at': account.updated_at if enabled else None,
    }


def subscription_summary(user) -> dict:
    """
    Subscription block for the user profile payload, so the app can render
    the plan state without a second request. The backend stays the
    authority — this is a convenience, never the access check itself.
    """
    return subscription_state(user)
