"""
Two kinds of reservation (plan §6):

Hold      "Ireserba": stock that is for sale now is set aside for one buyer
          for a short time (default 2 h, at most 24 h). Not picked up or
          paid in time -> released automatically, and it counts as a
          no-show. Buyers whose trust level asks for it (market.trust) pay
          a small deposit online first (AWAITING_DEPOSIT); a no-show keeps
          the no-show fee from it for the farmer, the rest goes back.

PreOrder  a future harvest. The buyer pays a deposit (20%) that BagsakAni
          holds. When the farmer confirms the real harvest, reservations are
          filled first come, first served; the rest get the deposit back.
          Farmer cannot deliver -> full refund. Buyer cancels close to the
          harvest -> the deposit goes to the farmer.

Deposits are paid online through PayMongo and refunded through it (escrow
app). A deposit staff confirmed by hand from a GCash receipt is refunded by
hand, and staff record the reference.
"""
from decimal import Decimal

from django.conf import settings
from django.db import models


class Hold(models.Model):

    class Status(models.TextChoices):
        AWAITING_DEPOSIT = 'AWAITING_DEPOSIT', 'Waiting for the deposit'
        ACTIVE = 'ACTIVE', 'Reserved'
        CONVERTED = 'CONVERTED', 'Bought'
        CANCELLED = 'CANCELLED', 'Cancelled by the buyer'
        EXPIRED = 'EXPIRED', 'Time ran out'
        NO_SHOW = 'NO_SHOW', 'Buyer did not come'

    buyer = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.CASCADE, related_name='holds')
    product = models.ForeignKey('products.Product', on_delete=models.CASCADE, related_name='holds')
    quantity = models.DecimalField(max_digits=10, decimal_places=2)
    status = models.CharField(max_length=16, choices=Status.choices, default=Status.ACTIVE, db_index=True)
    hold_until = models.DateTimeField(db_index=True)
    pickup_at = models.DateTimeField(null=True, blank=True)
    # The buyer's trust level asks for a deposit (paid online before the hold starts).
    requires_payment = models.BooleanField(default=False)
    deposit_amount = models.DecimalField(max_digits=10, decimal_places=2, default=Decimal('0'))
    payment_reference = models.CharField(max_length=64, blank=True, default='')
    payment_verified = models.BooleanField(default=False)
    order = models.ForeignKey('orders.Order', on_delete=models.SET_NULL, null=True, blank=True, related_name='holds')
    created_at = models.DateTimeField(auto_now_add=True)
    released_at = models.DateTimeField(null=True, blank=True)

    class Meta:
        ordering = ['-created_at']

    def __str__(self):
        return f'Hold #{self.pk} {self.quantity} of {self.product_id} [{self.status}]'


class PreOrder(models.Model):

    class Status(models.TextChoices):
        DEPOSIT_PENDING = 'DEPOSIT_PENDING', 'Waiting for the deposit'
        HELD = 'HELD', 'Deposit held by BagsakAni'
        APPLIED = 'APPLIED', 'Filled; deposit counted toward the order'
        REFUNDED = 'REFUNDED', 'Deposit to be returned to the buyer'
        FORFEITED = 'FORFEITED', 'Deposit given to the farmer'
        CANCELLED = 'CANCELLED', 'Cancelled (nothing was paid)'

    LIVE = (Status.DEPOSIT_PENDING, Status.HELD)

    buyer = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.CASCADE, related_name='deposit_preorders')
    product = models.ForeignKey('products.Product', on_delete=models.CASCADE, related_name='deposit_preorders')
    quantity = models.DecimalField(max_digits=10, decimal_places=2)
    unit_price = models.DecimalField(max_digits=10, decimal_places=2)
    total = models.DecimalField(max_digits=12, decimal_places=2)
    deposit_percent = models.DecimalField(max_digits=5, decimal_places=2)
    deposit_amount = models.DecimalField(max_digits=12, decimal_places=2)
    expected_harvest_date = models.DateField()
    status = models.CharField(max_length=16, choices=Status.choices, default=Status.DEPOSIT_PENDING, db_index=True)

    # How the buyer wants it once harvested (order checkout fields).
    checkout = models.JSONField(default=dict, blank=True)

    payment_reference = models.CharField(max_length=64, blank=True, default='')
    paid_at = models.DateTimeField(null=True, blank=True)
    deposit_verified_by = models.ForeignKey(
        settings.AUTH_USER_MODEL, on_delete=models.SET_NULL, null=True, blank=True, related_name='+')
    deposit_verified_at = models.DateTimeField(null=True, blank=True)

    filled_qty = models.DecimalField(max_digits=10, decimal_places=2, default=Decimal('0'))
    applied_amount = models.DecimalField(max_digits=12, decimal_places=2, default=Decimal('0'))
    refund_amount = models.DecimalField(max_digits=12, decimal_places=2, default=Decimal('0'))
    refund_reference = models.CharField(max_length=64, blank=True, default='')
    refund_paid_at = models.DateTimeField(null=True, blank=True)
    forfeited_amount = models.DecimalField(max_digits=12, decimal_places=2, default=Decimal('0'))
    order = models.ForeignKey('orders.Order', on_delete=models.SET_NULL, null=True, blank=True,
                              related_name='deposit_preorders')
    note = models.CharField(max_length=255, blank=True, default='')
    created_at = models.DateTimeField(auto_now_add=True, db_index=True)
    updated_at = models.DateTimeField(auto_now=True)

    class Meta:
        ordering = ['created_at', 'id']

    def __str__(self):
        return f'Pre-order #{self.pk} {self.quantity} of {self.product_id} [{self.status}]'

    @property
    def balance_due(self):
        """What the buyer still pays at hand-over after the deposit."""
        if self.order_id is None:
            return None
        return max(Decimal('0'), self.order.total_amount - self.applied_amount)


class HarvestOutcome(models.Model):
    """The farmer's answer for one pre-order harvest. One per product and harvest date."""

    class Result(models.TextChoices):
        HARVESTED = 'HARVESTED', 'Harvested'
        FAILED = 'FAILED', 'Could not harvest / deliver'

    product = models.ForeignKey('products.Product', on_delete=models.CASCADE, related_name='harvest_outcomes')
    expected_harvest_date = models.DateField()
    result = models.CharField(max_length=10, choices=Result.choices)
    actual_quantity = models.DecimalField(max_digits=10, decimal_places=2, default=Decimal('0'))
    note = models.CharField(max_length=255, blank=True, default='')
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        constraints = [
            models.UniqueConstraint(fields=['product', 'expected_harvest_date'], name='one_harvest_outcome_per_cycle'),
        ]
