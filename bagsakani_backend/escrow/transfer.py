"""
Pay to account: no PayMongo yet (owner 2026-12-09), so "pay online" means the
payer sends money to the GCash / bank account in Subscription Payment
Settings and sends the reference number and a photo of the receipt. Staff
check it against the account history and confirm it in Django admin
(escrow.services.confirm_manually), or reject it, which frees the reference.

Used for orders, reservation and pre-order deposits and a farmer paying what
he owes on cash sales (REMIT). The farmer's SmartPath Delivery subscription
(SEAT) goes to SmartPath's own account instead (owner 2026-12-10), and
SmartPath support confirms it.

Nothing the phone sends confirms a payment: the reference and the photo only
put it in the staff queue.
"""
import re

from django.db import IntegrityError, transaction
from django.db.models import Q
from django.utils import timezone

from market.models import MarketSettings

from .models import Payment

REFERENCE_RE = re.compile(r'^[A-Za-z0-9]{6,30}$')
# A payment that was confirmed or is waiting for staff keeps its reference.
_HOLDING = (Payment.Status.PENDING, Payment.Status.PAID)


class ProofError(Exception):
    def __init__(self, message, status=400, code='invalid'):
        super().__init__(message)
        self.message = message
        self.status = status
        self.code = code


def account():
    from subscriptions.models import SubscriptionPaymentAccount

    return SubscriptionPaymentAccount.current()


def available():
    return account() is not None


def normalize(reference):
    return re.sub(r'[\s\-]', '', str(reference or ''))


def reference_in_use(reference, exclude_pk=None):
    """Whether this reference already backs a payment here or a subscription payment."""
    from subscriptions.services import _reference_in_use

    used = Payment.objects.filter(status__in=_HOLDING).filter(
        Q(proof_reference__iexact=reference) | Q(manual_reference__iexact=reference))
    if exclude_pk is not None:
        used = used.exclude(pk=exclude_pk)
    return used.exists() or _reference_in_use(reference)


def pay_to(request=None):
    """Where to send the money. None when payments to an account are off."""
    from subscriptions.buyer_services import payment_qr_url

    acct = account()
    if acct is None:
        return None
    return {
        'provider': acct.provider,
        'account_name': acct.account_name,
        'account_number': acct.account_number,
        'qr_url': payment_qr_url(acct, request),
        'instructions': acct.instructions or '',
        'collected_by': MarketSettings.get().collection_note,
    }


def smartpath_account():
    from smartpath_income.models import SmartPathPaymentAccount

    return SmartPathPaymentAccount.current()


def smartpath_pay_to(request=None):
    """SmartPath's own account, for the farmer's SmartPath Delivery subscription. None when not set."""
    from subscriptions.buyer_services import payment_qr_url

    acct = smartpath_account()
    if acct is None:
        return None
    return {
        'provider': acct.provider,
        'account_name': acct.account_name,
        'account_number': acct.account_number,
        'qr_url': payment_qr_url(acct, request),
        'instructions': acct.instructions or '',
        'collected_by': 'Paid directly to SmartPath for your SmartPath Delivery subscription. SmartPath checks it.',
    }


def pay_to_for(payment, request=None):
    """Where this payment goes: SmartPath's account for a SmartPath Delivery subscription, else BagsakAni's."""
    from accounts.roles import is_smartpath_seat_payment

    if is_smartpath_seat_payment(payment):
        return smartpath_pay_to(request)
    return pay_to(request)


def submit_proof(payment, user, reference, receipt, now=None):
    """
    The payer says he sent the money. Only the payer, only while the payment
    waits, and one reference is never used twice.
    """
    from config.upload_validation import validate_image_upload

    now = now or timezone.now()
    reference = normalize(reference)
    if not REFERENCE_RE.match(reference):
        raise ProofError('Enter the reference number from your GCash or bank receipt (6 to 30 letters or digits).')
    if receipt is None:
        raise ProofError('Add a photo or screenshot of the receipt.')
    from rest_framework.exceptions import ValidationError

    try:
        receipt = validate_image_upload(receipt, max_mb=5, field_label='Payment receipt')
    except ValidationError as exc:
        detail = exc.detail[0] if isinstance(exc.detail, list) and exc.detail else exc.detail
        raise ProofError(str(detail))
    with transaction.atomic():
        p = Payment.objects.select_for_update().get(pk=payment.pk)
        if p.buyer_id != user.pk:
            raise ProofError('This is not your payment.', status=404, code='not_found')
        if p.status != Payment.Status.PENDING or p.provider != Payment.Provider.MANUAL:
            raise ProofError('This payment is not waiting for a receipt.', status=409, code='not_pending')
        if p.proof_submitted_at is not None:
            raise ProofError('Your receipt is already with BagsakAni staff. Please wait for them to check it.',
                             status=409, code='already_sent')
        if reference_in_use(reference, exclude_pk=p.pk):
            raise ProofError('This reference number was already used for another payment.', status=409,
                             code='reference_used')
        p.proof_reference = reference
        p.receipt = receipt
        p.proof_submitted_at = now
        try:
            with transaction.atomic():
                p.save(update_fields=['proof_reference', 'receipt', 'proof_submitted_at', 'updated_at'])
        except IntegrityError:
            raise ProofError('This reference number was already used for another payment.', status=409,
                             code='reference_used')
    return p


def _not_yours(payment):
    from accounts.roles import is_smartpath_seat_payment

    if is_smartpath_seat_payment(payment):
        return 'SmartPath checks SmartPath Delivery subscription payments (they go to SmartPath\'s account).'
    return 'SmartPath support can look but not move money. Ask a BagsakAni admin.'


def reject_proof(payment, staff_user, reason):
    """Staff could not find the money. The payer may send a correct receipt again."""
    from accounts.roles import can_confirm_payment

    reason = (reason or '').strip()
    if not reason:
        raise ProofError('Say why, so the payer knows what to fix.')
    with transaction.atomic():
        p = Payment.objects.select_for_update().get(pk=payment.pk)
        if staff_user is not None and not can_confirm_payment(staff_user, p):
            raise ProofError(_not_yours(p), status=403, code='not_allowed')
        if p.status != Payment.Status.PENDING or p.proof_submitted_at is None:
            raise ProofError('There is no receipt waiting on this payment.', status=409)
        old = p.proof_reference
        p.proof_reference = ''
        p.proof_submitted_at = None
        p.note = f'Receipt {old} not accepted: {reason}'[:255]
        p.confirmed_by = staff_user
        p.save(update_fields=['proof_reference', 'proof_submitted_at', 'note', 'confirmed_by', 'updated_at'])
    return p
