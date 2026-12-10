"""
Money BagsakAni holds for a buyer until the goods arrive (escrow).

Per order (OrderEscrow.state):
    PENDING          waiting for the online payment
    PAID_HELD        paid; BagsakAni holds it
    RELEASED         the farmer's share went to their ledger (after the fee)
    REFUNDED         all of it went back to the buyer
    PARTLY_REFUNDED  some back to the buyer, the rest to the farmer / rider
    CANCELLED        never paid; nothing to move

Money is only ever confirmed from PayMongo (signed webhook, or the server
asking PayMongo itself) or by staff checking a GCash receipt by hand. A
phone saying "I paid" or an uploaded screenshot never confirms anything.
Payouts to farmers are recorded by staff (SellerBalanceEntry PAYOUT); there
is no automatic disbursement.
"""
import os
import uuid
from decimal import Decimal

from django.conf import settings
from django.db import models
from django.db.models import Q

from config.storage_backends import get_verification_storage

ZERO = Decimal('0.00')


def dispute_photo_path(instance, filename):
    ext = os.path.splitext(filename or '')[1].lower()[:8] or '.jpg'
    return f'disputes/{uuid.uuid4().hex}{ext}'


def _proof_upload_to(instance, filename):
    # Random name in the private bucket: a receipt's path can't be guessed.
    ext = os.path.splitext(filename or '')[1].lower()[:8]
    return f'payment_proofs/{uuid.uuid4().hex}{ext}'


class Payment(models.Model):
    class Purpose(models.TextChoices):
        ORDER = 'ORDER', 'Order'
        HOLD_DEPOSIT = 'HOLD_DEPOSIT', 'Reservation deposit'
        PREORDER_DEPOSIT = 'PREORDER_DEPOSIT', 'Pre-order deposit'
        SEAT = 'SEAT', 'SmartPath Delivery subscription (monthly)'
        REMIT = 'REMIT', 'Farmer pays what he owes'
        MANAGED = 'MANAGED', 'Managed by SmartPath (monthly)'

    class Status(models.TextChoices):
        PENDING = 'PENDING', 'Waiting for payment'
        PAID = 'PAID', 'Paid'
        EXPIRED = 'EXPIRED', 'Not paid in time'
        CANCELLED = 'CANCELLED', 'Cancelled'

    class Provider(models.TextChoices):
        PAYMONGO = 'PAYMONGO', 'PayMongo (QR Ph, GCash, Maya)'
        MANUAL = 'MANUAL', 'Checked by staff (GCash receipt)'

    purpose = models.CharField(max_length=16, choices=Purpose.choices)
    buyer = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.PROTECT, related_name='escrow_payments')
    order = models.ForeignKey('orders.Order', on_delete=models.PROTECT, null=True, blank=True,
                              related_name='escrow_payments')
    hold = models.ForeignKey('reservations.Hold', on_delete=models.PROTECT, null=True, blank=True,
                             related_name='payments')
    preorder = models.ForeignKey('reservations.PreOrder', on_delete=models.PROTECT, null=True, blank=True,
                                 related_name='payments')
    # SEAT / REMIT: the farmer who pays (buyer is his user).
    seller = models.ForeignKey('sellers.SellerProfile', on_delete=models.PROTECT, null=True, blank=True,
                               related_name='escrow_payments')
    seat = models.ForeignKey('market.DeliverySeatSubscription', on_delete=models.SET_NULL, null=True, blank=True,
                             related_name='payments')
    details = models.JSONField(default=dict, blank=True)
    amount = models.DecimalField(max_digits=12, decimal_places=2)
    status = models.CharField(max_length=10, choices=Status.choices, default=Status.PENDING, db_index=True)
    provider = models.CharField(max_length=10, choices=Provider.choices, default=Provider.PAYMONGO)
    # Ours, sent to PayMongo as reference_number and metadata.
    reference = models.CharField(max_length=40, unique=True)
    checkout_id = models.CharField(max_length=80, blank=True, default='', db_index=True)
    checkout_url = models.URLField(max_length=1000, blank=True, default='')
    provider_payment_id = models.CharField(max_length=80, blank=True, default='', db_index=True)
    method_used = models.CharField(max_length=20, blank=True, default='')
    # Staff fallback: the GCash reference they checked against the receipt.
    manual_reference = models.CharField(max_length=64, blank=True, default='')
    # Pay-to-account: what the payer says he sent. Staff check it against
    # the GCash / bank history, then confirm (or reject, which frees it).
    proof_reference = models.CharField(max_length=64, blank=True, default='')
    receipt = models.FileField(upload_to=_proof_upload_to, storage=get_verification_storage, blank=True)
    proof_submitted_at = models.DateTimeField(null=True, blank=True, db_index=True)
    confirmed_by = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.SET_NULL, null=True, blank=True,
                                     related_name='+')
    refunded_amount = models.DecimalField(max_digits=12, decimal_places=2, default=ZERO)
    note = models.CharField(max_length=255, blank=True, default='')
    paid_at = models.DateTimeField(null=True, blank=True)
    expires_at = models.DateTimeField(null=True, blank=True)
    created_at = models.DateTimeField(auto_now_add=True, db_index=True)
    updated_at = models.DateTimeField(auto_now=True)

    class Meta:
        ordering = ['-created_at']
        constraints = [
            # One GCash / bank reference backs one payment.
            models.UniqueConstraint(fields=['proof_reference'], condition=~models.Q(proof_reference=''),
                                    name='escrow_payment_proof_reference_once'),
        ]

    def __str__(self):
        return f'{self.get_purpose_display()} ₱{self.amount} [{self.status}]'

    @property
    def refundable(self):
        return max(ZERO, self.amount - self.refunded_amount) if self.status == self.Status.PAID else ZERO


class OrderEscrow(models.Model):
    class State(models.TextChoices):
        PENDING = 'PENDING', 'Waiting for payment'
        PAID_HELD = 'PAID_HELD', 'Paid, held by BagsakAni'
        RELEASED = 'RELEASED', 'Released to the farmer'
        REFUNDED = 'REFUNDED', 'Refunded to the buyer'
        PARTLY_REFUNDED = 'PARTLY_REFUNDED', 'Partly refunded'
        CANCELLED = 'CANCELLED', 'Never paid'

    FINAL = (State.RELEASED, State.REFUNDED, State.PARTLY_REFUNDED, State.CANCELLED)

    order = models.OneToOneField('orders.Order', on_delete=models.CASCADE, related_name='escrow')
    state = models.CharField(max_length=16, choices=State.choices, default=State.PENDING, db_index=True)
    # Paid online for this order, plus reservation / pre-order deposits counted toward it.
    amount_paid = models.DecimalField(max_digits=12, decimal_places=2, default=ZERO)
    deposit_applied = models.DecimalField(max_digits=12, decimal_places=2, default=ZERO)
    released_amount = models.DecimalField(max_digits=12, decimal_places=2, default=ZERO)
    commission_amount = models.DecimalField(max_digits=12, decimal_places=2, default=ZERO)
    rider_amount = models.DecimalField(max_digits=12, decimal_places=2, default=ZERO)
    farmer_fee_amount = models.DecimalField(max_digits=12, decimal_places=2, default=ZERO)
    refunded_amount = models.DecimalField(max_digits=12, decimal_places=2, default=ZERO)
    # When the goods reached the buyer (delivered / handed over).
    arrived_at = models.DateTimeField(null=True, blank=True)
    # Released by itself after this, unless the buyer reports a problem.
    release_after = models.DateTimeField(null=True, blank=True, db_index=True)
    released_at = models.DateTimeField(null=True, blank=True)
    note = models.CharField(max_length=255, blank=True, default='')
    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)

    def __str__(self):
        return f'Escrow for order {self.order_id} [{self.state}]'

    @property
    def pool(self):
        return self.amount_paid + self.deposit_applied


class Refund(models.Model):
    class Status(models.TextChoices):
        REQUESTED = 'REQUESTED', 'Sent to PayMongo'
        SUCCEEDED = 'SUCCEEDED', 'Refunded'
        PENDING_STAFF = 'PENDING_STAFF', 'Staff to send by hand'
        FAILED = 'FAILED', 'Failed (staff to send by hand)'

    buyer = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.PROTECT, related_name='escrow_refunds')
    payment = models.ForeignKey(Payment, on_delete=models.PROTECT, null=True, blank=True, related_name='refunds')
    order = models.ForeignKey('orders.Order', on_delete=models.SET_NULL, null=True, blank=True, related_name='+')
    amount = models.DecimalField(max_digits=12, decimal_places=2)
    reason = models.CharField(max_length=255)
    status = models.CharField(max_length=14, choices=Status.choices, db_index=True)
    provider_refund_id = models.CharField(max_length=80, blank=True, default='', db_index=True)
    staff_reference = models.CharField(max_length=64, blank=True, default='')
    done_by = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.SET_NULL, null=True, blank=True,
                                related_name='+')
    # One refund per cause (retried jobs and repeated webhooks never refund twice).
    key = models.CharField(max_length=120, unique=True)
    created_at = models.DateTimeField(auto_now_add=True, db_index=True)
    done_at = models.DateTimeField(null=True, blank=True)

    class Meta:
        ordering = ['-created_at']

    def __str__(self):
        return f'Refund ₱{self.amount} [{self.status}]'


class WebhookEvent(models.Model):
    """Each PayMongo event once (they can arrive more than once)."""
    event_id = models.CharField(max_length=80, unique=True)
    event_type = models.CharField(max_length=60)
    payload = models.JSONField(default=dict)
    result = models.CharField(max_length=120, blank=True, default='')
    received_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        ordering = ['-received_at']


class Dispute(models.Model):
    """The buyer reports bad / wrong produce, with a photo. Freezes the farmer's payout until staff decide."""

    class Reason(models.TextChoices):
        NOT_FRESH = 'NOT_FRESH', 'Not fresh / spoiled'
        WRONG_ITEM = 'WRONG_ITEM', 'Wrong item'
        SHORT = 'SHORT', 'Less than ordered'
        DAMAGED = 'DAMAGED', 'Damaged'
        OTHER = 'OTHER', 'Other'

    class Status(models.TextChoices):
        OPEN = 'OPEN', 'Waiting for BagsakAni'
        UPHELD = 'UPHELD', 'Buyer was right'
        REJECTED = 'REJECTED', 'Not upheld'

    order = models.ForeignKey('orders.Order', on_delete=models.CASCADE, related_name='disputes')
    buyer = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.CASCADE, related_name='escrow_disputes')
    reason = models.CharField(max_length=12, choices=Reason.choices)
    details = models.CharField(max_length=500, blank=True, default='')
    photo = models.ImageField(upload_to=dispute_photo_path)
    status = models.CharField(max_length=10, choices=Status.choices, default=Status.OPEN, db_index=True)
    refund_amount = models.DecimalField(max_digits=12, decimal_places=2, null=True, blank=True)
    resolved_by = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.SET_NULL, null=True, blank=True,
                                    related_name='+')
    resolved_at = models.DateTimeField(null=True, blank=True)
    resolution_note = models.CharField(max_length=255, blank=True, default='')
    created_at = models.DateTimeField(auto_now_add=True, db_index=True)

    class Meta:
        ordering = ['-created_at']
        constraints = [models.UniqueConstraint(fields=['order'], condition=Q(status='OPEN'),
                                               name='one_open_dispute_per_order')]

    def __str__(self):
        return f'Dispute on order {self.order_id} [{self.status}]'
