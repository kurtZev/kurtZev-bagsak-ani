from django.db import models


class DeliveryBooking(models.Model):
    """One delivery for one seller's part of an order."""

    class Mode(models.TextChoices):
        OWN_VEHICLE = 'OWN_VEHICLE', "Farmer's own vehicle"
        OPEN_RIDER = 'OPEN_RIDER', 'BagsakAni rider'

    # Delivery-system statuses, in the order they happen.
    RANK = {'requested': 1, 'accepted': 2, 'at_pickup': 3, 'picked_up': 4,
            'delivered': 9, 'failed': 9, 'cancelled': 9, 'unavailable': 9}
    FINAL = ('delivered', 'failed', 'cancelled', 'unavailable')

    order = models.ForeignKey('orders.Order', on_delete=models.CASCADE, related_name='delivery_bookings')
    seller = models.ForeignKey('sellers.SellerProfile', on_delete=models.CASCADE, related_name='delivery_bookings')
    mode = models.CharField(max_length=12, choices=Mode.choices)
    delivery_id = models.BigIntegerField(null=True, blank=True, unique=True)
    status = models.CharField(max_length=16, default='requested', db_index=True)
    tracking_url = models.URLField(max_length=500, blank=True, default='')
    quoted_fare = models.DecimalField(max_digits=10, decimal_places=2, null=True, blank=True)
    fare_amount = models.DecimalField(max_digits=10, decimal_places=2, null=True, blank=True)
    # Split from BagsakAni Delivery (migration 33): delivery_fare (rider) +
    # service_fee (BagsakAni Delivery) = quoted_fare. NULL on older jobs.
    delivery_fare = models.DecimalField(max_digits=10, decimal_places=2, null=True, blank=True)
    service_fee = models.DecimalField(max_digits=10, decimal_places=2, null=True, blank=True)
    # How the buyer paid the delivery money: 'online' or 'cash'.
    fee_payment = models.CharField(max_length=10, default='cash', db_default='cash')
    finished_at = models.DateTimeField(null=True, blank=True, db_index=True)
    rider = models.JSONField(null=True, blank=True)
    # Own vehicle only: BagsakAni's share of the delivery fare, the rate frozen
    # when booked (Market settings own_vehicle_delivery_commission_percent).
    # Charged to the farmer's ledger once delivered. The sale fee is separate.
    own_vehicle_fee_rate = models.DecimalField(max_digits=5, decimal_places=2, null=True, blank=True)
    own_vehicle_fee_amount = models.DecimalField(max_digits=10, decimal_places=2, default=0)
    failure_reason = models.CharField(max_length=255, blank=True, default='')
    # The 4-digit code the rider must type at hand-over. Only the person
    # receiving it should know it (the buyer, or the recipient when ordered
    # for someone else); riders and farmers never see it.
    delivery_pin = models.CharField(max_length=8, blank=True, default='')
    last_event_at = models.DateTimeField(null=True, blank=True)
    # Confirm first (owner 2026-12-10, smartpath-delivery docs/CONFIRM_FIRST.md):
    # booked when the order is placed, but no rider sees it until a
    # coordinator (or the farmer, own vehicle) accepts and the buyer pays.
    confirm_first = models.BooleanField(default=False, db_default=False)
    # 'coordinator' (waiting for Accept) / 'payment' (accepted, waiting for
    # the buyer's payment) / '' (released, or an older booking).
    hold = models.CharField(max_length=12, blank=True, default='', db_default='', db_index=True)
    confirm_by = models.DateTimeField(null=True, blank=True)
    confirmed_at = models.DateTimeField(null=True, blank=True)
    window_from = models.DateTimeField(null=True, blank=True)
    window_to = models.DateTimeField(null=True, blank=True)
    released_at = models.DateTimeField(null=True, blank=True)
    # 'express' (as soon as possible) or 'run' (the area's delivery day).
    service = models.CharField(max_length=10, blank=True, default='express', db_default='express')
    # Own vehicle: the farmer's own rider in BagsakAni Delivery (he accepts himself).
    own_rider_id = models.BigIntegerField(null=True, blank=True)
    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)

    class Meta:
        ordering = ['-created_at']

    def __str__(self):
        return f'Delivery for {self.order_id}/{self.seller_id} [{self.status}]'

    @property
    def is_live(self):
        return self.status not in self.FINAL


class WebhookReceipt(models.Model):
    """De-duplicates webhook pushes (they can arrive twice)."""
    notification_id = models.CharField(max_length=80, unique=True)
    event = models.CharField(max_length=40)
    delivery_id = models.BigIntegerField(null=True, blank=True)
    received_at = models.DateTimeField(auto_now_add=True)


class PartnerSettlement(models.Model):
    """
    Weekly or monthly remittance record from BagsakAni (marketplace) to
    BagsakAni Delivery for delivery fares + service fees collected on
    Delivery's behalf.
    """

    class PeriodKind(models.TextChoices):
        WEEK = 'WEEK', 'Weekly'
        MONTH = 'MONTH', 'Monthly'

    class Status(models.TextChoices):
        DRAFT = 'DRAFT', 'Open'
        REMITTED = 'REMITTED', 'Remitted'

    period_kind = models.CharField(max_length=10, choices=PeriodKind.choices, default=PeriodKind.WEEK)
    period_start = models.DateField(db_index=True)
    period_end = models.DateField(db_index=True)
    jobs = models.PositiveIntegerField(default=0)
    delivered = models.PositiveIntegerField(default=0)
    failed = models.PositiveIntegerField(default=0)
    delivery_fares_collected = models.DecimalField(max_digits=12, decimal_places=2, default=0)
    service_fees_collected = models.DecimalField(max_digits=12, decimal_places=2, default=0)
    collected_total = models.DecimalField(max_digits=12, decimal_places=2, default=0)
    referral_fees = models.DecimalField(max_digits=12, decimal_places=2, default=0)
    processing_share_percent = models.DecimalField(max_digits=5, decimal_places=2, default=0)
    processing_share = models.DecimalField(max_digits=12, decimal_places=2, default=0)
    to_remit = models.DecimalField(max_digits=12, decimal_places=2, default=0)
    remote_to_remit = models.DecimalField(max_digits=12, decimal_places=2, null=True, blank=True)
    status = models.CharField(max_length=12, choices=Status.choices, default=Status.DRAFT, db_index=True)
    remittance_reference = models.CharField(max_length=120, blank=True, default='')
    remitted_at = models.DateTimeField(null=True, blank=True)
    remitted_by = models.CharField(max_length=150, blank=True, default='')
    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)

    class Meta:
        ordering = ['-period_start']
        unique_together = [('period_kind', 'period_start', 'period_end')]

    def __str__(self):
        return f'{self.get_period_kind_display()} {self.period_start}..{self.period_end} ({self.status})'
