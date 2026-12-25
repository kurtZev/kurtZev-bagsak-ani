"""
Market-wide rules that staff can change without a deploy (one row,
MarketSettings), the buyer's type, and the farmer's money ledger.
"""
from decimal import Decimal

from django.conf import settings
from django.core.validators import MaxValueValidator, MinValueValidator, RegexValidator
from django.db import models


def _pct(default):
    return models.DecimalField(
        max_digits=5, decimal_places=2, default=Decimal(default),
        validators=[MinValueValidator(Decimal('0')), MaxValueValidator(Decimal('50'))],
    )


class MarketSettings(models.Model):
    """The single row of market rules. Use MarketSettings.get()."""

    # Money
    seller_commission_percent = _pct('10.00')  # owner 2026-12-09: one fee on every sale (was 5)
    # Informational: the delivery system takes this from open riders' fares.
    rider_commission_percent = _pct('10.00')
    # When the farmer delivers with their own vehicle, BagsakAni may take this
    # share of the delivery fare (0 = none). The fee on the SALE (above)
    # applies either way. Changing it makes a new Seller Agreement draft.
    own_vehicle_delivery_commission_percent = models.DecimalField(
        max_digits=5, decimal_places=2, default=Decimal('0.00'),
        validators=[MinValueValidator(Decimal('0')), MaxValueValidator(Decimal('50'))],
        help_text='BagsakAni fee on the delivery fare when the farmer delivers with their own vehicle. '
                  'The sale fee still applies. 0 = no fee on the fare.')
    # Suki: after this many finished orders between a buyer and a farm, the
    # farm pays the lower suki rate on that buyer's orders (0 = off).
    suki_min_completed_orders = models.PositiveSmallIntegerField(
        default=0, help_text='Finished orders between a buyer and a farm before the farm pays the suki rate. '
                             '0 turns suki off (owner 2026-12-09: one fee on every sale).')
    suki_commission_percent = _pct('10.00')  # owner 2026-12-09: same as the sale fee (was 3)
    # Weigh at packing: extra weight (%) within which the buyer is asked to approve
    # the extra; above this, the farmer sends the ordered amount or asks the buyer.
    weight_over_tolerance_percent = _pct('10.00')
    # Partner settlement with BagsakAni Delivery (two different companies):
    # referral fee Delivery pays the marketplace per delivered job, and
    # Delivery's share of payment processing costs (default 2.5%).
    delivery_referral_fee_fixed = models.DecimalField(
        max_digits=8, decimal_places=2, default=Decimal('0.00'),
        validators=[MinValueValidator(Decimal('0'))],
        help_text='Fixed peso referral fee BagsakAni Delivery pays BagsakAni per delivered job (0 = none).')
    delivery_referral_fee_percent = _pct('0.00')
    delivery_payment_share_percent = _pct('2.50')
    # BIR RR 16-2023 withholding tax (1% of half of seller payouts, goods only).
    # Switched OFF by default until the owner's accountant confirms.
    withholding_enabled = models.BooleanField(
        default=False, db_default=False,
        help_text='BIR RR 16-2023: withhold 1% of half of seller payouts (goods only). Keep OFF until accountant confirms.')
    withholding_rate_percent = _pct('1.00')
    withholding_half_base_percent = _pct('50.00')
    withholding_exempt_annual_limit = models.DecimalField(
        max_digits=12, decimal_places=2, default=Decimal('500000.00'),
        help_text='Sworn declaration annual gross remittance threshold (PHP 500,000).')
    # Profit levers (all admin settings, never hard-coded):
    buyer_platform_fee = models.DecimalField(
        max_digits=8, decimal_places=2, default=Decimal('0.00'),
        validators=[MinValueValidator(Decimal('0'))],
        help_text='Flat buyer platform fee per order (e.g. PHP 10.00; 0 = off).')
    min_commission_per_order = models.DecimalField(
        max_digits=8, decimal_places=2, default=Decimal('0.00'),
        validators=[MinValueValidator(Decimal('0'))],
        help_text='Minimum commission per order (e.g. PHP 15.00; 0 = no floor, capped at order subtotal).')
    # SmartPath Women membership integration (read-only tier sync + WoWFund share):
    # Tiers mirror Basic / Bastante / Galante + Senior/PWD (takes higher, never stacked).
    # Owner 2026-12-09, "keep the money simple": every member 3% off; Senior
    # / PWD 5% (the usual discount on basic goods). Never stacked.
    women_discount_basic_percent = _pct('3.00')
    women_discount_bastante_percent = _pct('3.00')
    women_discount_galante_percent = _pct('3.00')
    women_discount_senior_percent = _pct('5.00')
    women_wowfund_share_percent = _pct('2.00')
    # Owner 2026-12-09: "remove group delivery, keep it straightforward".
    # Off: members get the discount (and the group its 2%), and every farm
    # is pickup or the farmer's own delivery. On brings back the group rider.
    women_group_delivery_enabled = models.BooleanField(
        default=False, db_default=False,
        help_text='Not used any more: BagsakAni Delivery decides who delivers (the farmer, or the nearest Women '
                  'group covering the farm), always at its computed price.')
    # Group delivery for members (owner 2026-12-09): a small fee per group
    # drop, free when the goods going to the group's pickup place reach
    # women_group_free_from. 0 = always free.
    women_group_drop_fee = models.DecimalField(
        max_digits=8, decimal_places=2, default=Decimal('30.00'),
        validators=[MinValueValidator(Decimal('0'))],
        help_text='Not used any more (owner 2026-12-10: no group delivery, no free delivery).')
    women_group_free_from = models.DecimalField(
        max_digits=10, decimal_places=2, default=Decimal('2000.00'),
        validators=[MinValueValidator(Decimal('0'))],
        help_text='Not used any more (owner 2026-12-10: no free delivery; every trip has its computed price).')
    delivery_seat_monthly_fee = models.DecimalField(
        max_digits=8, decimal_places=2, default=Decimal('300.00'),
        validators=[MinValueValidator(Decimal('0'))],
        help_text='SmartPath Delivery subscription: monthly, per farmer vehicle (PHP 300/month, owner 2026-12-09). '
                  'The farmer pays SmartPath directly.')
    # Managed by SmartPath (owner 2026-12-10): SmartPath staff run a farm's
    # store for a monthly fee. BagsakAni's owners decide whether to offer it.
    managed_service_enabled = models.BooleanField(
        default=False, help_text='Offer "Managed by SmartPath" to farmers. Off until BagsakAni\'s owners agree.')
    managed_post_fee = models.DecimalField(
        max_digits=8, decimal_places=2, default=Decimal('299.00'), validators=[MinValueValidator(Decimal('0'))],
        help_text='Post for me: SmartPath posts and updates his products and stock (PHP 299/month).')
    managed_run_fee = models.DecimalField(
        max_digits=8, decimal_places=2, default=Decimal('799.00'), validators=[MinValueValidator(Decimal('0'))],
        help_text='Run my store: also orders, buyer messages and deliveries (PHP 799/month).')
    managed_post_monthly_changes = models.PositiveIntegerField(
        default=30, help_text='Post for me covers this many product and stock changes a month.')
    # What BagsakAni pays SmartPath (owner 2026-12-10): 2% of goods sold with a
    # PHP 5,000 monthly minimum, no retainer and no Women-town fee, from
    # January 2027. The farmers' own-vehicle delivery seat fees BagsakAni
    # collects are SmartPath's too, on top (counted from the start, not part
    # of the minimum). Only a BagsakAni super admin changes these.
    smartpath_share_percent = models.DecimalField(
        max_digits=5, decimal_places=2, default=Decimal('2.00'),
        validators=[MinValueValidator(Decimal('0')), MaxValueValidator(Decimal('100'))],
        help_text='SmartPath\'s share of goods sold (completed orders), in percent. Owner 2026-12-10: 2%.')
    smartpath_monthly_minimum = models.DecimalField(
        max_digits=10, decimal_places=2, default=Decimal('5000.00'), validators=[MinValueValidator(Decimal('0'))],
        help_text='The share is at least this much each month (PHP 5,000, owner 2026-12-10). '
                  'Seat fees are on top, not part of it.')
    smartpath_share_from = models.CharField(
        max_length=7, default='2027-01',
        validators=[RegexValidator(r'^\d{4}-(0[1-9]|1[0-2])$', 'Write the month as YYYY-MM, e.g. 2027-01.')],
        help_text='First month the share is counted (YYYY-MM). Months before it owe no share.')
    smartpath_pay_to_note = models.TextField(
        blank=True, default='',
        help_text='Where BagsakAni pays SmartPath (account name and number), as SmartPath gave it. '
                  'Shown on the SmartPath bill.')
    delivery_seat_trial_days = models.PositiveIntegerField(
        default=30, help_text='Free trial, once per farmer (owner 2026-12-09).')
    # Farmer own-vehicle delivery fee (owner 2026-12-09): the empty trip home
    # past farmer_return_free_km is charged at farmer_return_percent of the
    # per-km rate; kg over the vehicle's free weight at farmer_weight_fee_per_kg;
    # the farmer may add a handling fee up to the caps below.
    farmer_return_percent = _pct('50.00')
    farmer_return_free_km = models.DecimalField(max_digits=6, decimal_places=2, default=Decimal('5.00'))
    farmer_weight_fee_per_kg = models.DecimalField(max_digits=6, decimal_places=2, default=Decimal('1.00'))
    farmer_handling_max_per_kg = models.DecimalField(max_digits=6, decimal_places=2, default=Decimal('2.00'))
    farmer_handling_max = models.DecimalField(max_digits=8, decimal_places=2, default=Decimal('200.00'))
    farmer_max_km_cap = models.DecimalField(
        max_digits=6, decimal_places=2, default=Decimal('40.00'),
        help_text='No farmer delivers farther than this, whatever the farmer sets.')
    # Cash the farmer collects himself (own-vehicle delivery, meet-up): he
    # owes BagsakAni the fee on it. Above either limit his farm takes
    # payment-to-account orders only until he pays (owner 2026-12-09).
    farmer_cod_max_owed = models.DecimalField(
        max_digits=10, decimal_places=2, default=Decimal('1000.00'),
        validators=[MinValueValidator(Decimal('0'))],
        help_text='A farmer who owes more than this cannot take cash orders until he pays. 0 = no limit.')
    farmer_cod_max_days = models.PositiveSmallIntegerField(
        default=7, help_text='A farmer who has owed for longer than this cannot take cash orders until he pays. 0 = no limit.')
    # Price guide (owner 2026-12-09): suggested farm price = farmgate +
    # this share of the gap between farmgate and the market price.
    price_guide_gap_percent = models.DecimalField(
        max_digits=5, decimal_places=2, default=Decimal('40.00'),
        validators=[MinValueValidator(Decimal('0')), MaxValueValidator(Decimal('100'))],
        help_text='Suggested price = farmgate + this % of (market price - farmgate).')
    enforce_member_or_subscribed_delivery = models.BooleanField(
        default=False, db_default=False,
        help_text='When ON: delivery is unlocked only for active Women members (free local delivery) or farmers with an active own-vehicle seat subscription.')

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

    # Payments and protection
    online_payment_minutes = models.PositiveIntegerField(
        default=30, help_text='An online order not paid in this time is cancelled and the stock comes back.')
    # No PayMongo (owner 2026-12-09): buyers send money to the account in
    # Subscription Payment Settings and upload the receipt; staff confirm.
    # Product cards say "Only 3 kg left" at or under this many units.
    low_stock_units = models.PositiveIntegerField(
        default=3, db_default=3, help_text='Buyers see "Only N left" when a post has this many units or fewer.')
    # Admin "Stuck" page (owner 2026-12-10): an order whose step has not moved
    # for this long is listed with Call / Text links.
    stuck_minutes = models.PositiveIntegerField(
        default=10, db_default=10,
        help_text='Admin Stuck page: list an order when its step has not moved for this many minutes.')
    transfer_payment_minutes = models.PositiveIntegerField(
        default=180, help_text='Pay-to-account: an order with no receipt sent in this time is cancelled. '
                               'Once a receipt is sent the order waits for staff.')
    collection_note = models.CharField(
        max_length=255, blank=True,
        default='SmartPath Tech receives this payment for BagsakAni. BagsakAni holds it until you receive your order.',
        help_text='Shown under the account to pay into, so the buyer knows who receives the money and for whom.')
    complaint_window_hours = models.PositiveIntegerField(
        default=24, help_text='The buyer may report bad produce this long after it arrives; the farmer is paid after.')
    # Fewer refunds (owner 2026-12-09): fresh goods are picked for the order,
    # so a paid order can be cancelled only shortly after it was placed; after
    # that the buyer talks to the farmer, and only real problems are refunded.
    buyer_cancel_minutes = models.PositiveIntegerField(
        default=60, help_text='A buyer may cancel a paid order only this long after placing it (0 = until it is sent).')
    require_order_review = models.BooleanField(
        default=False, db_default=False,
        help_text='Checkout needs reviewed=true (the buyer ticked "I checked my order"). Turn on once the app sends it.')
    hold_deposit_percent = _pct('20.00')
    hold_deposit_min = models.DecimalField(max_digits=8, decimal_places=2, default=Decimal('20.00'))
    no_show_fee_percent = _pct('20.00')
    # Trust levels
    no_show_window_days = models.PositiveIntegerField(default=90)
    regular_min_completed = models.PositiveSmallIntegerField(default=3)
    trusted_min_completed = models.PositiveSmallIntegerField(default=10)
    restricted_no_shows = models.PositiveSmallIntegerField(default=2)
    blocked_no_shows = models.PositiveSmallIntegerField(default=3)
    # Farmers
    seller_pause_failures = models.PositiveSmallIntegerField(
        default=3, help_text='This many upheld complaints / failed or cancelled orders pauses the listings for review.')
    seller_pause_days = models.PositiveSmallIntegerField(default=30)
    # Abuse signals (shown to staff, never block by themselves)
    abuse_accounts_per_device = models.PositiveSmallIntegerField(default=3)
    abuse_far_first_order_km = models.DecimalField(max_digits=6, decimal_places=1, default=Decimal('30.0'))
    abuse_cancels_per_day = models.PositiveSmallIntegerField(default=3)

    updated_at = models.DateTimeField(auto_now=True)

    class Meta:
        verbose_name = 'Market settings'
        verbose_name_plural = 'Market settings'

    def __str__(self):
        return 'Market settings'

    def save(self, *args, **kwargs):
        from config.request_memo import forget

        self.pk = 1
        super().save(*args, **kwargs)
        forget('market_settings')

    @classmethod
    def get(cls):
        from config.request_memo import get_or_load

        return get_or_load('market_settings', lambda: cls.objects.get_or_create(pk=1)[0])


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

    class BuyingStyle(models.TextChoices):
        RETAIL = 'RETAIL', 'Per kilo / piece'
        BULK = 'BULK', 'Bulk / sako / crate'
        BOTH = 'BOTH', 'Both retail & bulk'

    user = models.OneToOneField(settings.AUTH_USER_MODEL, on_delete=models.CASCADE, related_name='buyer_profile')
    buyer_type = models.CharField(max_length=16, choices=BuyerType.choices, default=BuyerType.HOUSEHOLD)
    preferred_categories = models.JSONField(default=list, blank=True)
    buying_style = models.CharField(
        max_length=16, choices=BuyingStyle.choices, default=BuyingStyle.RETAIL, db_default='RETAIL',
    )
    onboarding_completed = models.BooleanField(default=False, db_default=False)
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
    # Staff: a verified business (hotel, school...) may get a set trust level.
    business_verified = models.BooleanField(default=False)
    trust_override = models.CharField(max_length=10, blank=True, default='',
                                      help_text='Staff-set trust level; blank = computed.')
    blocked = models.BooleanField(default=False, db_index=True)
    blocked_reason = models.CharField(max_length=255, blank=True, default='')
    # No-shows before this moment no longer count (set when staff unblock).
    trust_reset_at = models.DateTimeField(null=True, blank=True)
    # SmartPath Women membership (synced by email/member ID; same account, no confusion).
    women_member_active = models.BooleanField(default=False, db_default=False, db_index=True)
    women_package = models.CharField(
        max_length=16,
        choices=[('NONE', 'None'), ('BASIC', 'Basic'), ('BASTANTE', 'Bastante'), ('GALANTE', 'Galante')],
        default='NONE',
        db_default='NONE',
    )
    women_is_senior = models.BooleanField(default=False, db_default=False)
    women_area_name = models.CharField(max_length=120, blank=True, default='', db_default='')
    women_synced_at = models.DateTimeField(null=True, blank=True)
    # Set only by redeeming a code from the SmartPath Women app (never by email).
    women_link_id = models.CharField(max_length=64, blank=True, default='', db_default='', db_index=True)
    women_area_id = models.CharField(max_length=64, blank=True, default='', db_default='')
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
        COMPLAINT_UPHELD = 'COMPLAINT_UPHELD', 'Buyer complaint upheld (bad produce)'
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
        SALE_CREDIT = 'SALE_CREDIT', 'Online sale released to the farmer (after the BagsakAni fee)'
        NO_SHOW_FEE = 'NO_SHOW_FEE', 'No-show fee for goods that came back'
        PAYOUT = 'PAYOUT', 'Paid out to the farmer'
        SETTLEMENT = 'SETTLEMENT', 'Settled'
        ADJUSTMENT = 'ADJUSTMENT', 'Adjustment by staff'
        OWN_VEHICLE_FEE = 'OWN_VEHICLE_FEE', 'Fee on an own-vehicle delivery fare'
        WITHHOLDING_TAX = 'WITHHOLDING_TAX', 'BIR RR 16-2023 withholding tax'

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


class TrustLevel(models.TextChoices):
    NEW = 'NEW', 'New buyer'
    REGULAR = 'REGULAR', 'Regular buyer'
    TRUSTED = 'TRUSTED', 'Trusted buyer'
    RESTRICTED = 'RESTRICTED', 'Pay first'
    BLOCKED = 'BLOCKED', 'Paused'


class TrustLevelRule(models.Model):
    """What each trust level may do. One row per level; staff edit them in admin."""
    level = models.CharField(max_length=10, choices=TrustLevel.choices, unique=True)
    may_order = models.BooleanField(default=True)
    cod_allowed = models.BooleanField(default=True)
    cod_limit = models.DecimalField(max_digits=10, decimal_places=2, default=Decimal('500.00'),
                                    help_text='Largest cash-on-delivery order.')
    open_order_limit = models.PositiveSmallIntegerField(default=2)
    hold_needs_deposit = models.BooleanField(default=True)
    others_need_prepay = models.BooleanField(
        default=True, help_text='Orders delivered to someone else must be paid online first.')

    class Meta:
        ordering = ['level']

    def __str__(self):
        return self.get_level_display()


class NoShowEvent(models.Model):
    """A buyer who was not there, refused the goods, or a confirmed prank."""

    class Kind(models.TextChoices):
        DELIVERY_FAILED = 'DELIVERY_FAILED', 'Not there / refused at delivery'
        PICKUP_NO_SHOW = 'PICKUP_NO_SHOW', 'Did not come to pick up'
        HOLD_NO_SHOW = 'HOLD_NO_SHOW', 'Reserved and did not come'
        PRANK_CONFIRMED = 'PRANK_CONFIRMED', 'Prank order confirmed by staff'

    buyer = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.CASCADE, related_name='no_show_events')
    kind = models.CharField(max_length=16, choices=Kind.choices)
    order = models.ForeignKey('orders.Order', on_delete=models.SET_NULL, null=True, blank=True, related_name='+')
    note = models.CharField(max_length=255, blank=True, default='')
    # One event per order / hold / delivery, so a repeated webhook never counts twice.
    key = models.CharField(max_length=120, unique=True)
    created_at = models.DateTimeField(auto_now_add=True, db_index=True)

    class Meta:
        ordering = ['-created_at']


class SellerPause(models.Model):
    """A farmer whose listings are hidden until staff review (too many failures)."""
    seller = models.OneToOneField('sellers.SellerProfile', on_delete=models.CASCADE, related_name='market_pause')
    active = models.BooleanField(default=True, db_index=True)
    reason = models.CharField(max_length=255)
    created_at = models.DateTimeField(auto_now_add=True)
    reviewed_by = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.SET_NULL, null=True, blank=True,
                                    related_name='+')
    reviewed_at = models.DateTimeField(null=True, blank=True)
    review_note = models.CharField(max_length=255, blank=True, default='')


class DeviceSighting(models.Model):
    """Which accounts used which phone (hashed X-Device-Id). For abuse signals only."""
    device_hash = models.CharField(max_length=64, db_index=True)
    user = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.CASCADE, related_name='device_sightings')
    first_seen = models.DateTimeField(auto_now_add=True)
    last_seen = models.DateTimeField(auto_now=True)

    class Meta:
        constraints = [models.UniqueConstraint(fields=['device_hash', 'user'], name='one_sighting_per_device_user')]


class AbuseSignal(models.Model):
    """Something staff should look at. Never blocks anyone by itself."""

    class Kind(models.TextChoices):
        SHARED_DEVICE = 'SHARED_DEVICE', 'Many accounts on one phone'
        FAR_FIRST_ORDER = 'FAR_FIRST_ORDER', 'First order delivered far from the usual place'
        MANY_CANCELS = 'MANY_CANCELS', 'Many cancellations in one day'
        NO_SHOW = 'NO_SHOW', 'Buyer no-show'

    kind = models.CharField(max_length=16, choices=Kind.choices, db_index=True)
    user = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.CASCADE, related_name='abuse_signals')
    detail = models.JSONField(default=dict, blank=True)
    key = models.CharField(max_length=120, unique=True)
    reviewed = models.BooleanField(default=False, db_index=True)
    reviewed_by = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.SET_NULL, null=True, blank=True,
                                    related_name='+')
    review_note = models.CharField(max_length=255, blank=True, default='')
    created_at = models.DateTimeField(auto_now_add=True, db_index=True)

    class Meta:
        ordering = ['reviewed', '-created_at']


class SellerTaxProfile(models.Model):
    """
    BIR RR 16-2023 tax details for a seller: TIN, BIR Form 2303 upload, and
    Sworn Declaration of gross remittances <= PHP 500,000/year.
    """
    seller = models.OneToOneField(
        'sellers.SellerProfile', on_delete=models.CASCADE, related_name='tax_profile'
    )
    tin = models.CharField(max_length=32, blank=True, default='', help_text='Taxpayer Identification Number (TIN)')
    bir_2303 = models.FileField(upload_to='sellers/tax/bir2303/', null=True, blank=True)
    sworn_declaration = models.FileField(upload_to='sellers/tax/declarations/', null=True, blank=True)
    sworn_declaration_year = models.PositiveSmallIntegerField(null=True, blank=True)
    updated_at = models.DateTimeField(auto_now=True)

    class Meta:
        verbose_name = 'Seller tax profile'
        verbose_name_plural = 'Seller tax profiles'

    def __str__(self):
        return f'Tax profile: {self.seller.shop_name} (TIN {self.tin or "none"})'

    def is_exempt_for_year(self, year):
        """True when the seller uploaded a sworn declaration (<= PHP 500,000/yr) for this year."""
        return bool(self.sworn_declaration) and self.sworn_declaration_year == int(year)


class PickupPoint(models.Model):
    """Sari-sari store, barangay hall, or co-op that holds parcels for PHP 5/parcel."""

    class Kind(models.TextChoices):
        SARI_SARI = 'SARI_SARI', 'Sari-sari store'
        BARANGAY_HALL = 'BARANGAY_HALL', 'Barangay hall'
        COOP = 'COOP', 'Farmers co-op'
        OTHER = 'OTHER', 'Other'

    name = models.CharField(max_length=150)
    kind = models.CharField(max_length=20, choices=Kind.choices, default=Kind.SARI_SARI)
    address = models.CharField(max_length=300)
    barangay = models.CharField(max_length=120, blank=True, default='')
    municipality = models.CharField(max_length=120, blank=True, default='')
    psgc_code = models.CharField(max_length=10, blank=True, default='', db_index=True)
    latitude = models.DecimalField(max_digits=10, decimal_places=6, null=True, blank=True)
    longitude = models.DecimalField(max_digits=10, decimal_places=6, null=True, blank=True)
    contact_name = models.CharField(max_length=120, blank=True, default='')
    contact_phone = models.CharField(max_length=40, blank=True, default='')
    fee_per_parcel = models.DecimalField(
        max_digits=8, decimal_places=2, default=Decimal('5.00'),
        validators=[MinValueValidator(Decimal('0'))],
        help_text='Amount paid to the pickup point per handed-over parcel (default PHP 5).',
    )
    schedule_label = models.CharField(max_length=160, blank=True, default='', help_text='e.g. Mon/Wed/Fri 9AM-5PM')
    is_active = models.BooleanField(default=True, db_index=True)
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        ordering = ['municipality', 'name']

    def __str__(self):
        return f'{self.name} ({self.municipality or self.barangay})'


class PickupPointParcel(models.Model):
    """One order dropped off at a PickupPoint for buyer collection."""

    class Status(models.TextChoices):
        EXPECTED = 'EXPECTED', 'Expected'
        RECEIVED = 'RECEIVED', 'At pickup point'
        RELEASED = 'RELEASED', 'Picked up by buyer'

    pickup_point = models.ForeignKey(PickupPoint, on_delete=models.CASCADE, related_name='parcels')
    order = models.OneToOneField('orders.Order', on_delete=models.CASCADE, related_name='pickup_parcel')
    status = models.CharField(max_length=16, choices=Status.choices, default=Status.EXPECTED, db_index=True)
    fee_earned = models.DecimalField(max_digits=8, decimal_places=2, default=Decimal('5.00'))
    received_at = models.DateTimeField(null=True, blank=True)
    released_at = models.DateTimeField(null=True, blank=True)
    created_at = models.DateTimeField(auto_now_add=True)


class OnboardingAgent(models.Model):
    """Pay-per-result field agent: PHP 50 on a farmer's first sale + 1% of sales for 3 months."""

    name = models.CharField(max_length=150)
    phone = models.CharField(max_length=40, blank=True, default='')
    code = models.CharField(max_length=32, unique=True, db_index=True)
    first_sale_bonus = models.DecimalField(
        max_digits=8, decimal_places=2, default=Decimal('50.00'),
        validators=[MinValueValidator(Decimal('0'))],
    )
    sales_share_percent = _pct('1.00')
    share_months = models.PositiveSmallIntegerField(default=3)
    is_active = models.BooleanField(default=True, db_index=True)
    created_at = models.DateTimeField(auto_now_add=True)

    def __str__(self):
        return f'{self.name} ({self.code})'


class AgentFarmerLink(models.Model):
    """Links a farmer to the onboarding agent who brought them in."""

    agent = models.ForeignKey(OnboardingAgent, on_delete=models.CASCADE, related_name='farmer_links')
    seller = models.OneToOneField('sellers.SellerProfile', on_delete=models.CASCADE, related_name='onboarding_link')
    linked_at = models.DateTimeField(auto_now_add=True)
    expires_at = models.DateTimeField(db_index=True)
    first_sale_paid = models.BooleanField(default=False)

    def __str__(self):
        return f'{self.agent.code} -> {self.seller.shop_name}'


class AgentEarning(models.Model):
    """Idempotent earning row for an OnboardingAgent."""

    class Kind(models.TextChoices):
        FIRST_SALE = 'FIRST_SALE', 'First sale bonus'
        SALES_SHARE = 'SALES_SHARE', '3-month sales share'

    agent = models.ForeignKey(OnboardingAgent, on_delete=models.CASCADE, related_name='earnings')
    seller = models.ForeignKey('sellers.SellerProfile', on_delete=models.CASCADE, related_name='+')
    order = models.ForeignKey('orders.Order', on_delete=models.SET_NULL, null=True, blank=True, related_name='+')
    kind = models.CharField(max_length=16, choices=Kind.choices)
    amount = models.DecimalField(max_digits=10, decimal_places=2)
    idempotency_key = models.CharField(max_length=120, unique=True)
    created_at = models.DateTimeField(auto_now_add=True)


class StoreBoost(models.Model):
    """Paid featured store boost (puts a verified farm at the top of browse/featured)."""

    seller = models.ForeignKey('sellers.SellerProfile', on_delete=models.CASCADE, related_name='boosts')
    starts_at = models.DateTimeField(db_index=True)
    ends_at = models.DateTimeField(db_index=True)
    amount_paid = models.DecimalField(max_digits=10, decimal_places=2, default=Decimal('0.00'))
    payment_reference = models.CharField(max_length=120, blank=True, default='')
    priority = models.PositiveSmallIntegerField(default=10)
    is_active = models.BooleanField(default=True, db_index=True)
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        ordering = ['-priority', '-starts_at']

    def __str__(self):
        return f'Boost: {self.seller.shop_name} ({self.starts_at.date()}..{self.ends_at.date()})'


class DeliverySeatSubscription(models.Model):
    """
    A monthly SmartPath Delivery subscription (a "seat"):
    - Women's group rider seat (paid from their WoWFund)
    - Farmer own-vehicle seat: the farmer delivers his own goods with SmartPath
      Delivery. It is SmartPath's subscription (owner 2026-12-10): the farmer
      pays SmartPath directly (SmartPath's own account) and SmartPath confirms
      it. Seats paid before that went to BagsakAni's account (paid_to
      'bagsakani'); those fees stay on BagsakAni's bill to SmartPath.
    """

    class PaidTo(models.TextChoices):
        SMARTPATH = 'smartpath', 'Paid directly to SmartPath'
        BAGSAKANI = 'bagsakani', 'Collected by BagsakAni for SmartPath'

    class SeatKind(models.TextChoices):
        WOMEN_GROUP = 'WOMEN_GROUP', "Women's group rider seat"
        FARMER_OWN_VEHICLE = 'FARMER_OWN_VEHICLE', 'Farmer own-vehicle seat'

    kind = models.CharField(max_length=24, choices=SeatKind.choices, db_index=True)
    seller = models.ForeignKey(
        'sellers.SellerProfile', on_delete=models.CASCADE, null=True, blank=True, related_name='delivery_seats'
    )
    group_name = models.CharField(max_length=150, blank=True, default='')
    municipality = models.CharField(max_length=120, blank=True, default='')
    monthly_fee = models.DecimalField(max_digits=8, decimal_places=2, default=Decimal('300.00'))
    class Vehicle(models.TextChoices):
        MOTORCYCLE = 'motorcycle', 'Motorcycle'
        TRICYCLE = 'tricycle', 'Tricycle'
        MULTICAB = 'multicab', 'Multicab / pickup'
        TRUCK = 'truck', 'Truck'
    vehicle = models.CharField(max_length=12, choices=Vehicle.choices, default=Vehicle.MOTORCYCLE)
    is_trial = models.BooleanField(default=False)
    starts_at = models.DateTimeField(db_index=True)
    ends_at = models.DateTimeField(db_index=True)
    payment_reference = models.CharField(max_length=120, blank=True, default='')
    paid_to = models.CharField(max_length=10, choices=PaidTo.choices, default=PaidTo.SMARTPATH, db_index=True,
                               help_text='Who received the money for this month.')
    is_active = models.BooleanField(default=True, db_index=True)
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        ordering = ['-ends_at']
        verbose_name = 'SmartPath Delivery subscription (seat)'
        verbose_name_plural = 'SmartPath Delivery subscriptions (seats)'

    def __str__(self):
        who = self.seller.shop_name if self.seller_id else (self.group_name or self.municipality)
        return f'{self.get_kind_display()}: {who} (until {self.ends_at.date()})'


class WoWFundEntry(models.Model):
    """
    Per-transaction WoWFund share credited to a municipality's Women's group
    from BagsakAni orders placed by active Women's members.
    """
    area_name = models.CharField(max_length=120, db_index=True)
    order = models.ForeignKey('orders.Order', on_delete=models.CASCADE, related_name='wowfund_entries')
    buyer = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.SET_NULL, null=True, blank=True, related_name='+')
    goods_amount = models.DecimalField(max_digits=12, decimal_places=2)
    share_percent = models.DecimalField(max_digits=5, decimal_places=2)
    amount = models.DecimalField(max_digits=10, decimal_places=2)
    idempotency_key = models.CharField(max_length=120, unique=True)
    # Outbox to SmartPath Women: completed purchases are reported, refunds voided.
    class Report(models.TextChoices):
        PENDING = 'pending', 'To report'
        REPORTED = 'reported', 'Reported'
        VOID_PENDING = 'void_pending', 'Refund to report'
        VOIDED = 'voided', 'Refund reported'
    report_status = models.CharField(max_length=14, choices=Report.choices, default=Report.PENDING, db_index=True)
    reported_at = models.DateTimeField(null=True, blank=True)
    women_amount = models.DecimalField(max_digits=10, decimal_places=2, null=True, blank=True)
    last_error = models.CharField(max_length=255, blank=True, default='')
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        ordering = ['-created_at']
        verbose_name = 'WoWFund entry'
        verbose_name_plural = 'WoWFund entries'
