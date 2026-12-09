"""
Market-wide rules that staff can change without a deploy (one row,
MarketSettings), the buyer's type, and the farmer's money ledger.
"""
from decimal import Decimal

from django.conf import settings
from django.core.validators import MaxValueValidator, MinValueValidator
from django.db import models


def _pct(default):
    return models.DecimalField(
        max_digits=5, decimal_places=2, default=Decimal(default),
        validators=[MinValueValidator(Decimal('0')), MaxValueValidator(Decimal('50'))],
    )


class MarketSettings(models.Model):
    """The single row of market rules. Use MarketSettings.get()."""

    # Money
    seller_commission_percent = _pct('5.00')
    # Informational: the delivery system takes this from open riders' fares.
    rider_commission_percent = _pct('10.00')

    # Reservations
    hold_default_minutes = models.PositiveIntegerField(default=120)
    hold_max_hours = models.PositiveIntegerField(default=24)
    no_show_limit = models.PositiveSmallIntegerField(
        default=3, help_text='After this many no-shows a buyer must pay to reserve.')
    preorder_deposit_percent = _pct('20.00')
    buyer_cancel_forfeit_hours = models.PositiveIntegerField(
        default=48, help_text='A pre-order cancelled this close to the harvest date gives the deposit to the farmer.')

    # Matching
    offer_response_minutes = models.PositiveIntegerField(
        default=60, help_text='How long a farmer has to answer a match before it goes to the next farmer.')
    max_sellers_per_need = models.PositiveSmallIntegerField(default=3)
    seller_reach_km = models.DecimalField(
        max_digits=6, decimal_places=1, default=Decimal('15.0'),
        help_text='How far a farmer who delivers or meets buyers is matched.')
    open_rider_reach_km = models.DecimalField(
        max_digits=6, decimal_places=1, default=Decimal('15.0'),
        help_text='How far an open-rider delivery may go (the delivery system refuses over 15 km).')
    demand_radius_km = models.DecimalField(max_digits=6, decimal_places=1, default=Decimal('15.0'))
    # Matching looks outward: barangay -> town -> province -> region. Beyond the
    # region only for bulk needs or produce that keeps (and only within reach).
    long_haul_min_shelf_life_hours = models.PositiveIntegerField(
        default=168, help_text='Produce that keeps at least this long may come from outside the region.')
    bulk_min_kg = models.DecimalField(
        max_digits=8, decimal_places=1, default=Decimal('100.0'),
        help_text='A need this big (or from a business buyer) counts as bulk.')
    # Score weights (points out of their sum).
    weight_distance = models.PositiveSmallIntegerField(default=30)
    weight_fills_all = models.PositiveSmallIntegerField(default=20)
    weight_reliability = models.PositiveSmallIntegerField(default=20)
    weight_freshness = models.PositiveSmallIntegerField(default=15)
    weight_price = models.PositiveSmallIntegerField(default=10)
    weight_fair_share = models.PositiveSmallIntegerField(default=5)

    updated_at = models.DateTimeField(auto_now=True)

    class Meta:
        verbose_name = 'Market settings'
        verbose_name_plural = 'Market settings'

    def __str__(self):
        return 'Market settings'

    def save(self, *args, **kwargs):
        self.pk = 1
        super().save(*args, **kwargs)

    @classmethod
    def get(cls):
        obj, _ = cls.objects.get_or_create(pk=1)
        return obj


class BuyerProfile(models.Model):

    class BuyerType(models.TextChoices):
        HOUSEHOLD = 'HOUSEHOLD', 'Household'
        CARINDERIA = 'CARINDERIA', 'Carinderia / eatery'
        RESTAURANT = 'RESTAURANT', 'Restaurant'
        HOTEL = 'HOTEL', 'Hotel / resort'
        RESELLER = 'RESELLER', 'Sari-sari / reseller'
        SCHOOL_FEEDING = 'SCHOOL_FEEDING', 'School / feeding program'
        INSTITUTION = 'INSTITUTION', 'Institution'
        PROCESSOR = 'PROCESSOR', 'Processor'

    class DeliveryPreference(models.TextChoices):
        DELIVERY = 'DELIVERY', 'Delivery'
        PICKUP = 'PICKUP', 'Pickup'
        EITHER = 'EITHER', 'Either'

    user = models.OneToOneField(settings.AUTH_USER_MODEL, on_delete=models.CASCADE, related_name='buyer_profile')
    buyer_type = models.CharField(max_length=16, choices=BuyerType.choices, default=BuyerType.HOUSEHOLD)
    business_name = models.CharField(max_length=255, blank=True, default='')
    latitude = models.DecimalField(max_digits=10, decimal_places=6, null=True, blank=True)
    longitude = models.DecimalField(max_digits=10, decimal_places=6, null=True, blank=True)
    barangay = models.CharField(max_length=255, blank=True, default='')
    municipality = models.CharField(max_length=100, blank=True, default='')
    # PSGC code of the barangay (or of the town, ending in 000). National.
    psgc_code = models.CharField(max_length=10, blank=True, default='', db_index=True)
    address = models.CharField(max_length=500, blank=True, default='')
    delivery_preference = models.CharField(
        max_length=10, choices=DeliveryPreference.choices, default=DeliveryPreference.EITHER)
    # Reservations not picked up / paid in time. After MarketSettings.no_show_limit
    # the buyer must pay to reserve.
    no_show_count = models.PositiveSmallIntegerField(default=0)
    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)

    def __str__(self):
        return f'{self.user} ({self.buyer_type})'

    @classmethod
    def for_user(cls, user):
        obj, _ = cls.objects.get_or_create(user=user)
        return obj

    @property
    def is_bulk_buyer(self):
        return self.buyer_type in (
            self.BuyerType.HOTEL, self.BuyerType.RESTAURANT, self.BuyerType.RESELLER,
            self.BuyerType.PROCESSOR, self.BuyerType.INSTITUTION, self.BuyerType.SCHOOL_FEEDING,
        )


class StarterItem(models.Model):
    """One line of a ready-made needs list for a buyer type. Staff edit these in admin."""

    class Frequency(models.TextChoices):
        ONCE = 'ONCE', 'Once'
        DAILY = 'DAILY', 'Every day'
        WEEKLY = 'WEEKLY', 'Every week'

    buyer_type = models.CharField(max_length=16, choices=BuyerProfile.BuyerType.choices, db_index=True)
    commodity = models.ForeignKey('catalog.Commodity', on_delete=models.CASCADE, related_name='starter_items')
    quantity = models.DecimalField(max_digits=10, decimal_places=2)
    unit = models.CharField(max_length=10, default='kg')
    frequency = models.CharField(max_length=8, choices=Frequency.choices, default=Frequency.WEEKLY)
    sort_order = models.PositiveIntegerField(default=0)

    class Meta:
        ordering = ['buyer_type', 'sort_order', 'id']


class ReliabilityEvent(models.Model):
    """Something a farmer did that should lower (or raise) how often they are matched first."""

    class Kind(models.TextChoices):
        PREORDER_FAILED = 'PREORDER_FAILED', 'Could not deliver a pre-order'
        OFFER_DECLINED = 'OFFER_DECLINED', 'Declined a match'
        OFFER_IGNORED = 'OFFER_IGNORED', 'Did not answer a match'
        ORDER_CANCELLED = 'ORDER_CANCELLED', 'Cancelled an order'

    seller = models.ForeignKey('sellers.SellerProfile', on_delete=models.CASCADE, related_name='reliability_events')
    kind = models.CharField(max_length=20, choices=Kind.choices)
    note = models.CharField(max_length=255, blank=True, default='')
    created_at = models.DateTimeField(auto_now_add=True, db_index=True)


class SellerBalanceEntry(models.Model):
    """
    The farmer's ledger with BagsakAni. Negative = the farmer owes BagsakAni
    (commission on a cash sale); positive = BagsakAni owes the farmer
    (a forfeited deposit). Settled from the next payout. Each row has a unique
    idempotency key so a retried job never charges twice.
    """

    class Kind(models.TextChoices):
        COMMISSION_DEBIT = 'COMMISSION_DEBIT', 'Commission on a cash sale'
        DEPOSIT_CREDIT = 'DEPOSIT_CREDIT', 'Pre-order deposit kept for the farmer'
        SETTLEMENT = 'SETTLEMENT', 'Settled'
        ADJUSTMENT = 'ADJUSTMENT', 'Adjustment by staff'

    seller = models.ForeignKey('sellers.SellerProfile', on_delete=models.CASCADE, related_name='balance_entries')
    kind = models.CharField(max_length=20, choices=Kind.choices)
    amount = models.DecimalField(max_digits=12, decimal_places=2)
    order = models.ForeignKey('orders.Order', on_delete=models.SET_NULL, null=True, blank=True, related_name='+')
    note = models.CharField(max_length=255, blank=True, default='')
    idempotency_key = models.CharField(max_length=120, unique=True)
    created_by = models.ForeignKey(
        settings.AUTH_USER_MODEL, on_delete=models.SET_NULL, null=True, blank=True, related_name='+')
    created_at = models.DateTimeField(auto_now_add=True, db_index=True)

    class Meta:
        ordering = ['-created_at', '-id']
        verbose_name_plural = 'Seller balance entries'
