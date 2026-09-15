import uuid
from django.db import models
from django.conf import settings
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
    total_amount = models.DecimalField(max_digits=10, decimal_places=2, default=0.00)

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
    is_preorder = models.BooleanField(default=False, db_default=False, db_index=True)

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
        super().save(*args, **kwargs)


class OrderItem(models.Model):
    """
    Individual product line item in an Order.
    """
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

    class Meta:
        verbose_name = _('Order Item')
        verbose_name_plural = _('Order Items')

    def __str__(self):
        return f"{self.quantity} {self.unit} x {self.product_name} (₱{self.price}) [Order #{self.order.order_number}]"

    @property
    def total_price(self):
        return self.quantity * self.price
