"""
Buyer needs and the offers the matcher makes to farmers.

A Need is "50 kg tomato by Friday". The matcher turns it into at most
MarketSettings.max_sellers_per_need MatchOffers, one per farmer. A farmer
says yes or no; an unanswered offer expires and goes to the next farmer.
The buyer then takes what was found (an Order), waits, or allows a
substitute. A need nobody can fill stays open until its deadline and then
expires with nothing charged.
"""
from datetime import datetime, time, timedelta
from decimal import Decimal

from django.conf import settings
from django.db import models
from django.utils import timezone


class Need(models.Model):

    class Frequency(models.TextChoices):
        ONCE = 'ONCE', 'Once'
        DAILY = 'DAILY', 'Every day'
        WEEKLY = 'WEEKLY', 'Every week'

    class Delivery(models.TextChoices):
        DELIVERY = 'DELIVERY', 'Delivered to me'
        PICKUP = 'PICKUP', 'I will pick it up'

    class Status(models.TextChoices):
        OPEN = 'OPEN', 'Looking'
        PARTIAL = 'PARTIAL', 'Found part'
        MATCHED = 'MATCHED', 'Found all'
        CLOSED = 'CLOSED', 'Done'
        EXPIRED = 'EXPIRED', 'Nobody had it'
        CANCELLED = 'CANCELLED', 'Cancelled'

    class Choice(models.TextChoices):
        TAKE_PARTIAL = 'TAKE_PARTIAL', 'Take what was found and stop'
        TAKE_AND_KEEP_LOOKING = 'TAKE_AND_KEEP_LOOKING', 'Take what was found, keep looking for the rest'
        WAIT = 'WAIT', 'Wait until all is found'
        ALLOW_SUBSTITUTE = 'ALLOW_SUBSTITUTE', 'A similar product is fine'

    LIVE_STATUSES = (Status.OPEN, Status.PARTIAL, Status.MATCHED)

    buyer = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.CASCADE, related_name='needs')
    commodity = models.ForeignKey('catalog.Commodity', on_delete=models.PROTECT, related_name='needs')
    quantity = models.DecimalField(max_digits=10, decimal_places=2)
    unit = models.CharField(max_length=10, default='kg')
    frequency = models.CharField(max_length=8, choices=Frequency.choices, default=Frequency.ONCE)
    # 0 = Monday … 6 = Sunday, for WEEKLY.
    weekday = models.PositiveSmallIntegerField(null=True, blank=True)
    needed_by = models.DateField()
    window_start = models.TimeField(null=True, blank=True)
    window_end = models.TimeField(null=True, blank=True)
    max_price = models.DecimalField(
        max_digits=10, decimal_places=2, null=True, blank=True, help_text='Highest price per unit, optional.')
    allow_substitutes = models.BooleanField(default=False)
    delivery = models.CharField(max_length=10, choices=Delivery.choices, default=Delivery.DELIVERY)
    latitude = models.DecimalField(max_digits=10, decimal_places=6, null=True, blank=True)
    longitude = models.DecimalField(max_digits=10, decimal_places=6, null=True, blank=True)
    address = models.CharField(max_length=500, blank=True, default='')
    # PSGC code of where it is needed (barangay, or town ending in 000).
    psgc_code = models.CharField(max_length=10, blank=True, default='', db_index=True)
    notes = models.CharField(max_length=255, blank=True, default='')

    status = models.CharField(max_length=10, choices=Status.choices, default=Status.OPEN, db_index=True)
    choice = models.CharField(max_length=24, choices=Choice.choices, blank=True, default='')
    # Quantity already turned into orders (need units).
    filled_qty = models.DecimalField(max_digits=10, decimal_places=2, default=Decimal('0'))

    # A recurring need is a series of occurrences; all share series_root.
    series_root = models.ForeignKey(
        'self', on_delete=models.CASCADE, null=True, blank=True, related_name='occurrences')
    series_stopped = models.BooleanField(default=False)

    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)
    closed_at = models.DateTimeField(null=True, blank=True)

    class Meta:
        ordering = ['needed_by', 'id']
        constraints = [
            models.UniqueConstraint(fields=['series_root', 'needed_by'], name='one_need_occurrence_per_day'),
        ]

    def __str__(self):
        return f'Need #{self.pk}: {self.quantity} {self.unit} {self.commodity} by {self.needed_by}'

    @property
    def is_live(self):
        return self.status in self.LIVE_STATUSES

    def deadline(self):
        """The last moment this need can still be filled (Manila time)."""
        end = self.window_end or time(23, 59, 59)
        return timezone.make_aware(datetime.combine(self.needed_by, end))

    def remaining_qty(self):
        """Quantity still to be found: not ordered and not promised by a live offer."""
        promised = sum(
            (o.need_qty for o in self.offers.filter(status__in=MatchOffer.LIVE_STATUSES)),
            Decimal('0'),
        )
        return max(Decimal('0'), self.quantity - self.filled_qty - promised)

    def next_needed_by(self):
        if self.frequency == self.Frequency.DAILY:
            return self.needed_by + timedelta(days=1)
        if self.frequency == self.Frequency.WEEKLY:
            return self.needed_by + timedelta(days=7)
        return None


class MatchOffer(models.Model):

    class Status(models.TextChoices):
        OFFERED = 'OFFERED', 'Waiting for the farmer'
        ACCEPTED = 'ACCEPTED', 'Farmer said yes'
        DECLINED = 'DECLINED', 'Farmer said no'
        EXPIRED = 'EXPIRED', 'Farmer did not answer'
        ORDERED = 'ORDERED', 'Ordered'
        WITHDRAWN = 'WITHDRAWN', 'No longer needed'
        LAPSED = 'LAPSED', 'Buyer did not confirm in time'

    LIVE_STATUSES = (Status.OFFERED, Status.ACCEPTED)

    need = models.ForeignKey(Need, on_delete=models.CASCADE, related_name='offers')
    product = models.ForeignKey('products.Product', on_delete=models.CASCADE, related_name='match_offers')
    seller = models.ForeignKey('sellers.SellerProfile', on_delete=models.CASCADE, related_name='match_offers')
    # In the product's unit (what the farmer sells) and in the need's unit.
    quantity = models.DecimalField(max_digits=10, decimal_places=2)
    need_qty = models.DecimalField(max_digits=10, decimal_places=2)
    unit_price = models.DecimalField(max_digits=10, decimal_places=2)
    score = models.DecimalField(max_digits=6, decimal_places=2)
    reasons = models.JSONField(default=list, blank=True)
    is_substitute = models.BooleanField(default=False)
    distance_km = models.DecimalField(max_digits=7, decimal_places=2, null=True, blank=True)
    # barangay / municipality / province / region / beyond, or '' when unknown.
    scope = models.CharField(max_length=12, blank=True, default='')
    status = models.CharField(max_length=10, choices=Status.choices, default=Status.OFFERED, db_index=True)
    # OFFERED: the farmer answers by then. ACCEPTED: the buyer confirms by then.
    respond_by = models.DateTimeField(db_index=True)
    decline_reason = models.CharField(max_length=255, blank=True, default='')
    order = models.ForeignKey('orders.Order', on_delete=models.SET_NULL, null=True, blank=True, related_name='match_offers')
    created_at = models.DateTimeField(auto_now_add=True)
    answered_at = models.DateTimeField(null=True, blank=True)

    class Meta:
        ordering = ['-score', 'id']

    def __str__(self):
        return f'Offer #{self.pk} need {self.need_id} -> {self.seller} [{self.status}]'
