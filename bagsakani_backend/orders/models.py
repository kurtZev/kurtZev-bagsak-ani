import uuid
from decimal import Decimal
from django.db import models
from django.conf import settings
from django.utils import timezone
from django.utils.translation import gettext_lazy as _
from products.models import Product
from sellers.models import SellerProfile


class Order(models.Model):
    """
    Order model representing a customer order placed on BagSakAni.
    """
    class Status(models.TextChoices):
        # A pre-order for an upcoming harvest: accepted, but nothing to ship
        # until the seller moves it on to TO_SHIP once the harvest is in.
        PREORDER = 'PREORDER', _('Pre-order (awaiting harvest)')
        TO_PAY = 'TO_PAY', _('To Pay')
        TO_SHIP = 'TO_SHIP', _('To Ship')
        TO_RECEIVE = 'TO_RECEIVE', _('To Receive')
        COMPLETED = 'COMPLETED', _('Completed')
        CANCELLED = 'CANCELLED', _('Cancelled')

    class PaymentMethod(models.TextChoices):
        COD = 'COD', _('Cash on Delivery')
        GCASH = 'GCASH', _('GCash')
        MAYA = 'MAYA', _('Maya')
        BANK = 'BANK', _('Bank Transfer')
        # Paid to BagsakAni's account (GCash; PayMongo when it is on). BagsakAni holds the
        # money until the buyer has the goods (escrow app).
        ONLINE = 'ONLINE', _('Pay to account (GCash)')

    class CancelledBy(models.TextChoices):
        BUYER = 'BUYER', _('Buyer')
        SELLER = 'SELLER', _('Seller')
        SYSTEM = 'SYSTEM', _('Not paid in time')
        NO_SHOW = 'NO_SHOW', _('Buyer did not receive it')
        STAFF = 'STAFF', _('BagsakAni staff')

    class TransactionMethod(models.TextChoices):
        """How the buyer physically receives the goods — independent of payment."""
        MEET_UP = 'MEET_UP', _('Meet Up with Seller')
        PICKUP = 'PICKUP', _('Store Pickup')
        DELIVERY = 'DELIVERY', _('Delivery')

    user = models.ForeignKey(
        settings.AUTH_USER_MODEL,
        on_delete=models.CASCADE,
        related_name='orders',
        db_index=True
    )
    order_number = models.CharField(max_length=50, unique=True, db_index=True)
    status = models.CharField(
        max_length=20,
        choices=Status.choices,
        default=Status.TO_SHIP,
        db_index=True
    )
    payment_method = models.CharField(
        max_length=20,
        choices=PaymentMethod.choices,
        default=PaymentMethod.COD
    )
    # Kept deliberately separate from payment_method: a COD order can be met up,
    # picked up at the store, or delivered.
    transaction_method = models.CharField(
        max_length=20,
        choices=TransactionMethod.choices,
        default=TransactionMethod.DELIVERY,
        db_index=True
    )
    meetup_details = models.TextField(
        blank=True,
        default='',
        help_text=_('Preferred meet-up place / time agreed with the seller')
    )
    subtotal = models.DecimalField(max_digits=10, decimal_places=2, default=0.00)
    shipping_fee = models.DecimalField(max_digits=10, decimal_places=2, default=50.00)
    buyer_platform_fee = models.DecimalField(max_digits=8, decimal_places=2, default=Decimal('0.00'), db_default=Decimal('0.00'))
    # The buyer ticked "I checked my order" at checkout (fewer refunds).
    reviewed_at = models.DateTimeField(null=True, blank=True)
    member_discount_amount = models.DecimalField(max_digits=10, decimal_places=2, default=Decimal('0.00'), db_default=Decimal('0.00'))
    wowfund_amount = models.DecimalField(max_digits=10, decimal_places=2, default=Decimal('0.00'), db_default=Decimal('0.00'))
    # Per farm: [{seller_id, method: pickup|farmer|group, fee, km, kg, ...}] (owner 2026-12-09).
    delivery_choices = models.JSONField(default=list, blank=True)
    # The SmartPath Women group-delivery leg (members only).
    group_slot = models.DateTimeField(null=True, blank=True)
    group_slot_label = models.CharField(max_length=80, blank=True, default='')
    group_extra_fee = models.DecimalField(max_digits=10, decimal_places=2, default=Decimal('0.00'), db_default=Decimal('0.00'))
    women_status = models.CharField(max_length=20, blank=True, default='')
    women_delivery_status = models.CharField(max_length=30, blank=True, default='')
    total_amount = models.DecimalField(max_digits=10, decimal_places=2, default=0.00)
    # Confirm first (owner 2026-12-10): True while a farm's delivery waits for
    # a coordinator (or the farmer) to accept it. Nothing can be paid then, so
    # nothing needs refunding if delivery turns out not to be available.
    awaiting_delivery = models.BooleanField(default=False, db_default=False, db_index=True)
    # When paying became possible; the pay-in-time clock runs from here, not
    # from created_at. Set by save() for every order not awaiting delivery.
    payable_since = models.DateTimeField(null=True, blank=True)

    # Delivery & Contact
    recipient_name = models.CharField(max_length=255, blank=True, default='')
    recipient_phone = models.CharField(max_length=50, blank=True, default='')
    delivery_address = models.TextField(blank=True, default='')

    # Exact drop-off point the buyer pinned on the map. Nullable: orders placed
    # before this feature, and meet-up / pickup orders, carry no coordinates.
    # `delivery_notes` doubles as the buyer's delivery instructions and is
    # exposed under both names by the order serializers.
    delivery_latitude = models.DecimalField(
        max_digits=10,
        decimal_places=6,
        null=True,
        blank=True,
        help_text=_('Exact drop-off latitude selected by the buyer')
    )
    delivery_longitude = models.DecimalField(
        max_digits=10,
        decimal_places=6,
        null=True,
        blank=True,
        help_text=_('Exact drop-off longitude selected by the buyer')
    )
    delivery_notes = models.TextField(
        blank=True,
        default='',
        help_text=_('Buyer delivery instructions, e.g. landmarks near the drop-off point')
    )
    tracking_number = models.CharField(max_length=100, blank=True, default='')
    # Delivered to another person: the delivery PIN is for the recipient,
    # and new buyers pay online first.
    for_someone_else = models.BooleanField(default=False)
    cancelled_by = models.CharField(max_length=10, choices=CancelledBy.choices, blank=True, default='')
    # Set once the stock of a cancelled order was given back, so it never comes back twice.
    stock_returned = models.BooleanField(default=False)
    is_preorder = models.BooleanField(default=False, db_default=False, db_index=True)

    # BagsakAni's commission on the whole order and what the sellers receive,
    # set once at creation (market.commission). NULL on orders made before it.
    commission_amount = models.DecimalField(max_digits=10, decimal_places=2, null=True, blank=True)
    seller_net = models.DecimalField(max_digits=10, decimal_places=2, null=True, blank=True)

    # When the order last became COMPLETED; cleared if it leaves that status.
    # The weekly Statement of Account attributes a sale to the week of this
    # timestamp (Asia/Manila), so it is set by save() on every status path.
    completed_at = models.DateTimeField(null=True, blank=True, db_index=True)

    created_at = models.DateTimeField(auto_now_add=True, db_index=True)
    updated_at = models.DateTimeField(auto_now=True)

    class Meta:
        verbose_name = _('Order')
        verbose_name_plural = _('Orders')
        ordering = ['-created_at']

    def __str__(self):
        return f"Order #{self.order_number} ({self.get_status_display()}) - ₱{self.total_amount}"

    @property
    def has_delivery_location(self):
        """True once the buyer has pinned an exact drop-off point."""
        return self.delivery_latitude is not None and self.delivery_longitude is not None

    def save(self, *args, **kwargs):
        if not self.order_number:
            short_id = uuid.uuid4().hex[:8].upper()
            self.order_number = f"BSA-{short_id}"
        if self.status == self.Status.COMPLETED:
            if self.completed_at is None:
                from django.utils import timezone
                self.completed_at = timezone.now()
        else:
            self.completed_at = None
        update_fields = kwargs.get('update_fields')
        if update_fields is not None and 'status' in update_fields and 'completed_at' not in update_fields:
            kwargs['update_fields'] = list(update_fields) + ['completed_at']
        if not self.awaiting_delivery and self.payable_since is None:
            from django.utils import timezone
            self.payable_since = self.created_at or timezone.now()
            update_fields = kwargs.get('update_fields')
            if update_fields is not None and 'payable_since' not in update_fields:
                kwargs['update_fields'] = list(update_fields) + ['payable_since']
        super().save(*args, **kwargs)

    @property
    def pay_clock_start(self):
        """When the pay-in-time clock started (orders before confirm-first: created_at)."""
        return self.payable_since or self.created_at


class OrderItem(models.Model):
    """
    Individual product line item in an Order.
    """
    class WeightStatus(models.TextChoices):
        NONE = 'NONE', _('Not weighed yet')
        CONFIRMED = 'CONFIRMED', _('Weighed and confirmed')
        AWAITING_BUYER = 'AWAITING_BUYER', _('Waiting for buyer approval')
        BUYER_DECLINED = 'BUYER_DECLINED', _('Buyer declined extra weight')

    order = models.ForeignKey(
        Order,
        on_delete=models.CASCADE,
        related_name='items'
    )
    product = models.ForeignKey(
        Product,
        on_delete=models.SET_NULL,
        null=True,
        blank=True,
        related_name='order_items'
    )
    seller = models.ForeignKey(
        SellerProfile,
        on_delete=models.SET_NULL,
        null=True,
        blank=True,
        related_name='received_order_items'
    )
    variant = models.ForeignKey(
        'products.ProductVariant',
        on_delete=models.SET_NULL,
        null=True,
        blank=True,
        related_name='order_items'
    )
    product_name = models.CharField(max_length=255)
    # Snapshot of the chosen option so the order stays readable even if the
    # seller later edits or removes the variant.
    variant_label = models.CharField(max_length=200, blank=True, default='')
    quantity = models.DecimalField(max_digits=10, decimal_places=2, default=1.0)
    price = models.DecimalField(max_digits=10, decimal_places=2)
    # Standard unit price at checkout, so a bulk / sale discount stays visible.
    standard_price = models.DecimalField(max_digits=10, decimal_places=2, null=True, blank=True)
    pricing_rule = models.CharField(max_length=20, blank=True, default='')
    is_preorder = models.BooleanField(default=False, db_default=False)
    expected_harvest_date = models.DateField(null=True, blank=True)
    unit = models.CharField(max_length=50, default='kg')
    image_url = models.CharField(max_length=500, blank=True, default='')
    # The farmer's commission on this line ("Sale ₱1,000 · 5% ₱50 · You receive ₱950").
    commission_rate = models.DecimalField(max_digits=5, decimal_places=2, null=True, blank=True)
    commission_amount = models.DecimalField(max_digits=10, decimal_places=2, null=True, blank=True)
    seller_net = models.DecimalField(max_digits=10, decimal_places=2, null=True, blank=True)
    # The buyer was this farm's suki when the order was made, so commission_rate
    # is the lower suki rate (market.suki).
    is_suki = models.BooleanField(default=False, db_default=False)

    # Weigh at packing: for lines priced by weight, the farmer enters the
    # actual scale weight and a scale photo before pickup (orders.weighing).
    ordered_quantity = models.DecimalField(max_digits=10, decimal_places=2, null=True, blank=True)
    actual_weight = models.DecimalField(max_digits=10, decimal_places=2, null=True, blank=True)
    scale_photo = models.ImageField(upload_to='orders/scale_photos/', null=True, blank=True)
    weighed_at = models.DateTimeField(null=True, blank=True)
    weight_status = models.CharField(
        max_length=20,
        choices=WeightStatus.choices,
        default=WeightStatus.NONE,
        db_default='NONE',
    )
    weight_adjustment_amount = models.DecimalField(
        max_digits=10, decimal_places=2, default=Decimal('0.00'), db_default=Decimal('0.00')
    )
    weight_over_tolerance = models.BooleanField(default=False, db_default=False)

    class Meta:
        verbose_name = _('Order Item')
        verbose_name_plural = _('Order Items')

    def __str__(self):
        return f"{self.quantity} {self.unit} x {self.product_name} (₱{self.price}) [Order #{self.order.order_number}]"

    @property
    def total_price(self):
        # None on a blank line (Admin's empty "add another" row), never a crash.
        if self.quantity is None or self.price is None:
            return None
        return self.quantity * self.price


class MeetupLocation(models.Model):
    """
    The buyer's location for one meet-up order.

    Two locations live here and are kept apart on purpose:

    * the *meet-up point* — a pin the buyer confirmed when tapping "Ready for
      Meet-Up". It is the agreed place, like the delivery pin of a delivery
      order, and stays until the order ends.
    * the *live location* — where the buyer is right now, sent only while
      ``location_sharing_enabled`` is on. Only the latest fix is stored (no
      history), and it is wiped as soon as sharing stops, expires, or the
      order is completed or cancelled.

    Order statuses are unchanged: being ready for meet-up is a buyer-side flag
    alongside the seller's TO_SHIP / TO_RECEIVE workflow.
    """
    # A live session ends on its own after this long; the buyer can start a
    # new one. The app must never track a buyer indefinitely.
    MAX_SHARING_DURATION_SECONDS = 3 * 60 * 60
    # A live fix older than this is shown to the seller as out of date.
    STALE_AFTER_SECONDS = 5 * 60

    order = models.OneToOneField(
        Order,
        on_delete=models.CASCADE,
        related_name='meetup_location',
    )
    buyer = models.ForeignKey(
        settings.AUTH_USER_MODEL,
        on_delete=models.CASCADE,
        related_name='meetup_locations',
    )

    # Confirmed meet-up point.
    meetup_location_confirmed = models.BooleanField(default=False)
    meetup_latitude = models.DecimalField(max_digits=10, decimal_places=6, null=True, blank=True)
    meetup_longitude = models.DecimalField(max_digits=10, decimal_places=6, null=True, blank=True)
    meetup_accuracy = models.FloatField(null=True, blank=True, help_text=_('GPS accuracy in metres'))
    meetup_confirmed_at = models.DateTimeField(null=True, blank=True)

    # Live location (latest fix only).
    location_sharing_enabled = models.BooleanField(default=False)
    sharing_started_at = models.DateTimeField(null=True, blank=True)
    latitude = models.DecimalField(max_digits=10, decimal_places=6, null=True, blank=True)
    longitude = models.DecimalField(max_digits=10, decimal_places=6, null=True, blank=True)
    accuracy = models.FloatField(null=True, blank=True, help_text=_('GPS accuracy in metres'))
    location_updated_at = models.DateTimeField(null=True, blank=True)

    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)

    class Meta:
        verbose_name = _('Meet-up Location')
        verbose_name_plural = _('Meet-up Locations')

    def __str__(self):
        return f"Meet-up location for Order #{self.order.order_number}"

    @property
    def has_live_location(self):
        return self.latitude is not None and self.longitude is not None

    def sharing_expires_at(self):
        if not self.location_sharing_enabled or self.sharing_started_at is None:
            return None
        from datetime import timedelta
        return self.sharing_started_at + timedelta(seconds=self.MAX_SHARING_DURATION_SECONDS)

    def stop_sharing(self, save=True):
        """Turns live sharing off and forgets the live fix."""
        self.location_sharing_enabled = False
        self.sharing_started_at = None
        self.latitude = None
        self.longitude = None
        self.accuracy = None
        self.location_updated_at = None
        if save:
            self.save(update_fields=[
                'location_sharing_enabled', 'sharing_started_at', 'latitude',
                'longitude', 'accuracy', 'location_updated_at', 'updated_at',
            ])

    def expire_if_due(self, now=None, save=True):
        """Ends a live session that has outlived MAX_SHARING_DURATION_SECONDS."""
        from django.utils import timezone
        expires_at = self.sharing_expires_at()
        if expires_at is not None and (now or timezone.now()) >= expires_at:
            self.stop_sharing(save=save and self.pk is not None)
            return True
        return False


class OrderEvent(models.Model):
    """
    One step in an order's life, for the history staff and SmartPath support
    read (owner 2026-12-10): order steps, payment, every delivery hold and
    status change, with the time and who did it. Write-only from code; never
    edited or deleted.
    """

    order = models.ForeignKey(Order, on_delete=models.CASCADE, related_name='events')
    at = models.DateTimeField(default=timezone.now, db_index=True)
    # Short machine word: placed, delivery_booked, delivery_accepted,
    # delivery_not_available, farm_to_pickup, pay_open, proof_sent, paid,
    # released, rider_<status>, cancelled, delivery_fee_refunded, override.
    kind = models.CharField(max_length=40, db_index=True)
    text = models.CharField(max_length=300)
    reason = models.CharField(max_length=300, blank=True, default='')
    by_user = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.SET_NULL, null=True, blank=True,
                                related_name='+')
    # Who, in words, when there is no user: "BagsakAni Delivery", "System".
    by_label = models.CharField(max_length=80, blank=True, default='')
    seller = models.ForeignKey('sellers.SellerProfile', on_delete=models.SET_NULL, null=True, blank=True,
                               related_name='+')
    delivery_id = models.BigIntegerField(null=True, blank=True)

    class Meta:
        ordering = ['at', 'id']
        indexes = [models.Index(fields=['order', 'at'])]

    def __str__(self):
        return f'{self.order_id} {self.kind} @ {self.at:%Y-%m-%d %H:%M}'

    @property
    def who(self):
        if self.by_user_id:
            u = self.by_user
            return (getattr(u, 'name', '') or getattr(u, 'email', '') or f'user {self.by_user_id}')
        return self.by_label or 'System'
