import os
import uuid
from datetime import timedelta
from decimal import Decimal
from django.conf import settings
from django.db import models
from django.utils import timezone
from django.utils.translation import gettext_lazy as _
from sellers.models import SellerProfile


class Category(models.Model):
    """
    Product Category model (e.g. Vegetables, Fruits, Grains, Root Crops).
    """
    name = models.CharField(max_length=255, unique=True)
    description = models.TextField(blank=True, default='')
    image = models.ImageField(upload_to='categories/', blank=True, null=True)
    is_active = models.BooleanField(default=True, db_index=True)
    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)

    class Meta:
        verbose_name = _('Category')
        verbose_name_plural = _('Categories')
        ordering = ['name']

    def __str__(self):
        return self.name


class Product(models.Model):
    """
    Marketplace Product model owned by an approved seller.
    """
    seller = models.ForeignKey(
        SellerProfile,
        on_delete=models.CASCADE,
        related_name='products',
        db_index=True
    )
    category = models.ForeignKey(
        Category,
        on_delete=models.SET_NULL,
        null=True,
        blank=True,
        related_name='products',
        db_index=True
    )
    # The standard catalogue entry this listing sells. Matching, DA prices and
    # shelf life all use it. NULL only for listings made before the catalogue.
    commodity = models.ForeignKey(
        'catalog.Commodity',
        on_delete=models.PROTECT,
        null=True,
        blank=True,
        related_name='products',
    )
    name = models.CharField(max_length=255, db_index=True)
    description = models.TextField(blank=True, default='')
    price = models.DecimalField(max_digits=10, decimal_places=2)
    quantity = models.DecimalField(max_digits=10, decimal_places=2, default=0)
    unit = models.CharField(max_length=50, default='kg')
    image = models.ImageField(upload_to='products/', blank=True, null=True)
    harvest_date = models.DateField(blank=True, null=True)
    available_for_delivery = models.BooleanField(default=True)
    is_available = models.BooleanField(default=True, db_index=True)

    # Product Location (where the product is available / harvested)
    latitude = models.DecimalField(
        max_digits=10,
        decimal_places=6,
        null=True,
        blank=True,
        db_index=True,
        help_text=_('Product harvest / dispatch latitude')
    )
    longitude = models.DecimalField(
        max_digits=10,
        decimal_places=6,
        null=True,
        blank=True,
        db_index=True,
        help_text=_('Product harvest / dispatch longitude')
    )
    barangay = models.CharField(max_length=255, blank=True, default='')
    city = models.CharField(max_length=255, blank=True, default='')
    # Blank until the seller's location says otherwise — never a stand-in town.
    municipality = models.CharField(max_length=100, blank=True, default='', db_index=True)
    district = models.CharField(max_length=100, blank=True, default='', db_index=True)
    province = models.CharField(max_length=255, blank=True, default='Iloilo')
    location_name = models.CharField(max_length=255, blank=True, default='')

    # Engagement and Quality metrics
    view_count = models.PositiveIntegerField(default=0)
    order_count = models.PositiveIntegerField(default=0)

    # Bagsak Presyo (Overflowing Supply Alert & Discount)
    is_bagsak_presyo = models.BooleanField(
        default=False,
        db_index=True,
        help_text=_('Whether Bagsak Presyo is enabled for this product')
    )
    bagsak_is_active = models.BooleanField(
        default=False,
        db_index=True,
        help_text=_('Whether Bagsak Presyo is currently running actively')
    )
    original_price = models.DecimalField(
        max_digits=10,
        decimal_places=2,
        null=True,
        blank=True,
        help_text=_('Original normal price before Bagsak Presyo discount')
    )
    bagsak_price = models.DecimalField(
        max_digits=10,
        decimal_places=2,
        null=True,
        blank=True,
        help_text=_('Discounted surplus price')
    )
    bagsak_discount_percentage = models.DecimalField(
        max_digits=5,
        decimal_places=2,
        null=True,
        blank=True,
        help_text=_('Calculated discount percentage')
    )
    bagsak_reason = models.CharField(
        max_length=255,
        default='Overflowing Supply',
        blank=True,
        help_text=_('Reason for Bagsak Presyo (e.g. Overflowing Supply, Excess Harvest)')
    )
    bagsak_quantity = models.DecimalField(
        max_digits=10,
        decimal_places=2,
        null=True,
        blank=True,
        help_text=_('Quantity allocated for Bagsak Presyo')
    )
    bagsak_started_at = models.DateTimeField(
        null=True,
        blank=True,
        help_text=_('Timestamp when Bagsak Presyo was activated')
    )
    bagsak_expires_at = models.DateTimeField(
        null=True,
        blank=True,
        help_text=_('Timestamp when Bagsak Presyo offer expires')
    )

    # AI Visual Freshness Assessment. Only Django writes these (see
    # products.services.freshness_verification); the serializer exposes them
    # read-only. It assesses visible appearance, never food safety.
    class FreshnessStatus(models.TextChoices):
        PENDING = 'PENDING', _('Pending')
        FRESH = 'FRESH', _('Fresh')
        REVIEW = 'REVIEW', _('Review')
        NOT_FRESH = 'NOT_FRESH', _('Not Fresh')
        EXPIRED = 'EXPIRED', _('Expired')
        INVALID_IMAGE = 'INVALID_IMAGE', _('Invalid Image')

    # db_default keeps inserts from an older deployment working once the
    # migration has run, since it does not know these columns exist.
    freshness_status = models.CharField(
        max_length=20,
        choices=FreshnessStatus.choices,
        default=FreshnessStatus.PENDING,
        db_default=FreshnessStatus.PENDING,
        db_index=True,
    )
    ai_verified = models.BooleanField(default=False, db_default=False, db_index=True)
    freshness_score = models.PositiveSmallIntegerField(null=True, blank=True)
    ai_confidence = models.FloatField(null=True, blank=True)
    ai_verified_at = models.DateTimeField(null=True, blank=True)
    ai_verification_expires_at = models.DateTimeField(null=True, blank=True, db_index=True)
    ai_model_version = models.CharField(max_length=100, blank=True, default='', db_default='')
    ai_image_reference = models.CharField(
        max_length=500,
        blank=True,
        default='',
        db_default='',
        help_text=_('Storage path of the exact photo that was assessed'),
    )
    # When the photo was assessed with a result buyers may see as a
    # percentage (fresh / moderately fresh / not fresh). Null for a product
    # never scanned, an uncertain or unusable-photo scan, and after an edit
    # that invalidates the scan. See `has_current_freshness_scan`.
    freshness_scanned_at = models.DateTimeField(null=True, blank=True)

    # New Harvest Alert: the seller marks a freshly harvested listing, and
    # nearby buyers are notified when it is published.
    is_new_harvest = models.BooleanField(default=False, db_default=False, db_index=True)

    # Pre-order for an upcoming harvest. While set, buyers order against
    # `preorder_quantity` instead of the on-hand `quantity`, and the order is
    # created in the PREORDER state rather than as an immediate purchase.
    is_preorder = models.BooleanField(default=False, db_default=False, db_index=True)
    expected_harvest_date = models.DateField(null=True, blank=True)
    preorder_quantity = models.DecimalField(max_digits=10, decimal_places=2, null=True, blank=True)

    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)

    class Meta:
        verbose_name = _('Product')
        verbose_name_plural = _('Products')
        ordering = ['-created_at']

    # ── AI freshness verification state ─────────────────────────────────────

    def current_ai_image_reference(self) -> str:
        """Storage path of the photo a freshness check would assess right now."""
        if self.image:
            return self.image.name
        if not self.pk:
            return ''
        # Listings prefetch the gallery (products.services.listing); reuse it
        # instead of one query per product. Same ordering as Meta.ordering.
        prefetched = getattr(self, '_prefetched_objects_cache', {}).get('images')
        if prefetched is not None:
            primary = next((img for img in prefetched if img.is_primary), None)
        else:
            primary = self.images.filter(is_primary=True).only('image').first()
        return primary.image.name if primary and primary.image else ''

    @property
    def is_ai_verification_active(self) -> bool:
        """
        True only while a FRESH verification is in force: flagged verified,
        not yet at its expiry instant (no grace period), and still for the
        photo that was actually assessed.
        """
        if not (self.ai_verified and self.freshness_status == self.FreshnessStatus.FRESH):
            return False
        if self.ai_verification_expires_at is None or timezone.now() >= self.ai_verification_expires_at:
            return False
        return bool(self.ai_image_reference) and self.ai_image_reference == self.current_ai_image_reference()

    @property
    def has_current_freshness_scan(self) -> bool:
        """
        True while the freshness percentage may be shown: a displayable scan
        result exists, it is for the current cover photo, and it is still
        inside the same AI_VERIFICATION_DURATION_HOURS window as the
        "Fresh & Verified" badge. A product never scanned is False -- never 0%.
        """
        if self.freshness_scanned_at is None or self.freshness_score is None:
            return False
        window = timedelta(hours=settings.AI_VERIFICATION_DURATION_HOURS)
        if timezone.now() >= self.freshness_scanned_at + window:
            return False
        return bool(self.ai_image_reference) and self.ai_image_reference == self.current_ai_image_reference()

    @property
    def freshness_scan_expires_at(self):
        if self.freshness_scanned_at is None:
            return None
        return self.freshness_scanned_at + timedelta(hours=settings.AI_VERIFICATION_DURATION_HOURS)

    @property
    def effective_freshness_status(self) -> str:
        """The status a client should see, even if the row has not been expired yet."""
        if self.freshness_status != self.FreshnessStatus.FRESH:
            return self.freshness_status
        if self.is_ai_verification_active:
            return self.FreshnessStatus.FRESH
        expires = self.ai_verification_expires_at
        if self.ai_verified and expires is not None and timezone.now() >= expires:
            return self.FreshnessStatus.EXPIRED
        # FRESH row whose photo changed through a path that did not invalidate it.
        return self.FreshnessStatus.PENDING

    def expire_ai_verification_if_due(self, save=True) -> bool:
        """Persists EXPIRED once the verification window has passed. Returns True if changed."""
        if self.freshness_status != self.FreshnessStatus.FRESH and not self.ai_verified:
            return False
        expires = self.ai_verification_expires_at
        if expires is not None and timezone.now() < expires:
            return False
        self.freshness_status = self.FreshnessStatus.EXPIRED
        self.ai_verified = False
        if save and self.pk:
            Product.objects.filter(pk=self.pk).update(
                freshness_status=self.FreshnessStatus.EXPIRED,
                ai_verified=False,
            )
        return True

    @classmethod
    def expire_due_ai_verifications(cls) -> int:
        """Bulk-expires every verification whose window has passed."""
        return cls.objects.filter(
            freshness_status=cls.FreshnessStatus.FRESH,
        ).filter(
            models.Q(ai_verification_expires_at__isnull=True) |
            models.Q(ai_verification_expires_at__lte=timezone.now())
        ).update(freshness_status=cls.FreshnessStatus.EXPIRED, ai_verified=False)

    def invalidate_ai_verification(self, save=True) -> bool:
        """
        Drops any verification and freshness percentage after an edit that
        changes what was assessed (photo, name, category). Score, confidence, model and image reference
        are kept as history. Returns True if anything changed.
        """
        if (self.freshness_status == self.FreshnessStatus.PENDING and not self.ai_verified
                and self.ai_verified_at is None and self.ai_verification_expires_at is None
                and self.freshness_scanned_at is None):
            return False
        self.freshness_status = self.FreshnessStatus.PENDING
        self.ai_verified = False
        self.ai_verified_at = None
        self.ai_verification_expires_at = None
        self.freshness_scanned_at = None
        if save and self.pk:
            self.save(update_fields=[
                'freshness_status', 'ai_verified', 'ai_verified_at',
                'ai_verification_expires_at', 'freshness_scanned_at', 'updated_at',
            ])
        return True

    @property
    def is_bagsak_currently_active(self) -> bool:
        if not (self.is_bagsak_presyo and self.bagsak_is_active):
            return False
        if self.bagsak_expires_at and timezone.now() >= self.bagsak_expires_at:
            return False
        if self.bagsak_quantity is not None and self.bagsak_quantity <= 0:
            return False
        if self.quantity <= 0:
            return False
        return True

    @property
    def effective_price(self):
        if self.is_bagsak_currently_active and self.bagsak_price is not None:
            return self.bagsak_price
        return self.price

    def check_and_update_bagsak_status(self, save_if_changed=True) -> bool:
        """
        Deactivates bagsak presyo if expired or inventory reaches zero.
        Returns True if status changed.
        """
        if self.bagsak_is_active and not self.is_bagsak_currently_active:
            self.bagsak_is_active = False
            if save_if_changed and self.pk:
                Product.objects.filter(pk=self.pk).update(bagsak_is_active=False)
            return True
        return False

    def __str__(self):
        loc = f" [{self.location_name or self.barangay or self.city}]" if (self.location_name or self.barangay or self.city) else ""
        bagsak = " [🔥 BAGSAK PRESYO]" if self.is_bagsak_currently_active else ""
        return f"{self.name} - ₱{self.effective_price}/{self.unit} ({self.seller.shop_name}){loc}{bagsak}"

    def sync_primary_image(self, product_image=None, uploaded_file=None):
        """
        Keeps the legacy single `image` field mirroring the current primary
        `ProductImage`, so existing consumers (order snapshots, push
        notifications, the old single-image API clients) keep working
        unchanged even though `ProductImage` is now the source of truth.

        Pass `uploaded_file` when the primary photo was just uploaded in this
        same request (avoids re-reading it back from storage); otherwise the
        primary's stored bytes are copied over.
        """
        if product_image is None:
            product_image = self.images.filter(is_primary=True).first()

        if product_image is None:
            return

        if uploaded_file is not None:
            uploaded_file.seek(0)
            self.image.save(os.path.basename(product_image.image.name), uploaded_file, save=False)
        else:
            product_image.image.open('rb')
            try:
                from django.core.files.base import ContentFile
                content = product_image.image.read()
            finally:
                product_image.image.close()
            self.image.save(os.path.basename(product_image.image.name), ContentFile(content), save=False)

        self.save(update_fields=['image'])


def product_image_upload_path(instance, filename):
    ext = os.path.splitext(filename)[1].lower()
    return f'products/{instance.product_id}/{uuid.uuid4().hex}{ext}'


class ProductImage(models.Model):
    """
    One photo belonging to a Product's gallery. A product may have several;
    exactly one is flagged `is_primary` (the cover photo shown in listings).
    """
    product = models.ForeignKey(
        Product,
        on_delete=models.CASCADE,
        related_name='images',
        db_index=True
    )
    image = models.ImageField(upload_to=product_image_upload_path)
    is_primary = models.BooleanField(default=False, db_index=True)
    display_order = models.PositiveIntegerField(default=0)
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        verbose_name = _('Product Image')
        verbose_name_plural = _('Product Images')
        ordering = ['display_order', 'id']

    def __str__(self):
        return f"{self.product.name} — image {self.display_order}{' (primary)' if self.is_primary else ''}"


class ProductVariant(models.Model):
    """
    Optional selectable option of a Product (e.g. colour, size, packaging).

    A product without variants is sold directly using Product.price / Product.quantity.
    When variants exist the buyer must pick one, and stock is tracked per variant.
    """
    product = models.ForeignKey(
        Product,
        on_delete=models.CASCADE,
        related_name='variants',
        db_index=True
    )
    color = models.CharField(max_length=100, blank=True, default='')
    size = models.CharField(max_length=100, blank=True, default='')
    stock = models.DecimalField(max_digits=10, decimal_places=2, default=0)
    price = models.DecimalField(
        max_digits=10,
        decimal_places=2,
        null=True,
        blank=True,
        help_text=_('Optional price override. Falls back to the product price when empty.')
    )
    is_active = models.BooleanField(default=True, db_index=True)
    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)

    class Meta:
        verbose_name = _('Product Variant')
        verbose_name_plural = _('Product Variants')
        ordering = ['id']
        unique_together = ('product', 'color', 'size')

    @property
    def label(self):
        parts = [p for p in (self.color, self.size) if p]
        return ' / '.join(parts) if parts else 'Default'

    @property
    def effective_price(self):
        return self.price if self.price is not None else self.product.price

    def __str__(self):
        return f"{self.product.name} — {self.label}"


class ProductBulkPrice(models.Model):
    """
    One wholesale tier: buying at least ``min_quantity`` costs ``unit_price``
    per unit. Below the lowest tier the standard price applies. The server
    always picks the tier from the ordered quantity (products.services.pricing).
    """
    product = models.ForeignKey(Product, on_delete=models.CASCADE, related_name='bulk_prices')
    min_quantity = models.DecimalField(max_digits=10, decimal_places=2)
    unit_price = models.DecimalField(max_digits=10, decimal_places=2)
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        verbose_name = _('Bulk Price Tier')
        verbose_name_plural = _('Bulk Price Tiers')
        ordering = ['min_quantity']
        constraints = [
            models.UniqueConstraint(fields=['product', 'min_quantity'], name='uniq_bulk_tier_per_quantity'),
        ]

    def __str__(self):
        return f"{self.product.name}: {self.min_quantity}+ @ ₱{self.unit_price}"


class ProductPromotion(models.Model):
    """
    A paid-plan placement: PROMOTED (boosted in feeds) or FEATURED (the home
    Featured section). Placement only counts while the window is open *and*
    the seller still holds an active Pro/Premium plan, so it stops the moment
    a subscription lapses. Rows are the credit ledger and are never deleted.
    """
    class Kind(models.TextChoices):
        PROMOTED = 'PROMOTED', _('Promoted')
        FEATURED = 'FEATURED', _('Featured')

    product = models.ForeignKey(Product, on_delete=models.CASCADE, related_name='promotions')
    seller = models.ForeignKey(SellerProfile, on_delete=models.CASCADE, related_name='promotions')
    kind = models.CharField(max_length=20, choices=Kind.choices, db_index=True)
    starts_at = models.DateTimeField(db_index=True)
    ends_at = models.DateTimeField(db_index=True)
    cancelled_at = models.DateTimeField(null=True, blank=True)
    created_at = models.DateTimeField(default=timezone.now, db_index=True)

    class Meta:
        verbose_name = _('Product Promotion')
        verbose_name_plural = _('Product Promotions')
        ordering = ['-created_at']

    def __str__(self):
        return f"{self.get_kind_display()}: {self.product.name} until {self.ends_at:%Y-%m-%d}"

    @property
    def is_running(self):
        now = timezone.now()
        return self.cancelled_at is None and self.starts_at <= now < self.ends_at


class ScheduledSale(models.Model):
    """
    A Pro "Bagsak Presyo" sale that starts and ends on its own schedule.

    Whether it applies is decided from the clock at the moment a price is
    read or an order is placed, so it activates and expires without the
    seller opening the app. The notification sweep
    (``manage.py run_subscription_jobs``) only announces it.
    """
    class Status(models.TextChoices):
        SCHEDULED = 'SCHEDULED', _('Scheduled')
        CANCELLED = 'CANCELLED', _('Cancelled')

    product = models.ForeignKey(Product, on_delete=models.CASCADE, related_name='scheduled_sales')
    seller = models.ForeignKey(SellerProfile, on_delete=models.CASCADE, related_name='scheduled_sales')
    sale_price = models.DecimalField(max_digits=10, decimal_places=2)
    starts_at = models.DateTimeField(db_index=True)
    ends_at = models.DateTimeField(db_index=True)
    status = models.CharField(max_length=20, choices=Status.choices, default=Status.SCHEDULED, db_index=True)
    seller_notified_at = models.DateTimeField(null=True, blank=True)
    buyers_notified_at = models.DateTimeField(null=True, blank=True)
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        verbose_name = _('Scheduled Sale')
        verbose_name_plural = _('Scheduled Sales')
        ordering = ['starts_at']

    def __str__(self):
        return f"{self.product.name} ₱{self.sale_price} {self.starts_at:%Y-%m-%d %H:%M} → {self.ends_at:%Y-%m-%d %H:%M}"

    @property
    def phase(self):
        """SCHEDULED (upcoming), ACTIVE, ENDED or CANCELLED — from the clock."""
        if self.status == self.Status.CANCELLED:
            return 'CANCELLED'
        now = timezone.now()
        if now < self.starts_at:
            return 'SCHEDULED'
        if now < self.ends_at:
            return 'ACTIVE'
        return 'ENDED'


class ProductInteraction(models.Model):
    """
    Tracks buyer interactions with products, categories, searches, and favorites
    to compute personalized interest scores for recommendation & notifications.
    """
    class InteractionType(models.TextChoices):
        VIEW = 'VIEW', _('Product View')
        SEARCH = 'SEARCH', _('Search Query')
        FAVORITE = 'FAVORITE', _('Product Favorite')
        CART = 'CART', _('Added to Cart')

    user = models.ForeignKey(
        'accounts.User',
        on_delete=models.CASCADE,
        related_name='product_interactions',
        db_index=True
    )
    product = models.ForeignKey(
        Product,
        on_delete=models.CASCADE,
        null=True,
        blank=True,
        related_name='interactions'
    )
    category = models.ForeignKey(
        Category,
        on_delete=models.SET_NULL,
        null=True,
        blank=True,
        related_name='interactions'
    )
    seller = models.ForeignKey(
        SellerProfile,
        on_delete=models.SET_NULL,
        null=True,
        blank=True,
        related_name='interactions'
    )
    interaction_type = models.CharField(
        max_length=20,
        choices=InteractionType.choices,
        db_index=True
    )
    search_query = models.CharField(max_length=255, blank=True, default='')
    created_at = models.DateTimeField(auto_now_add=True, db_index=True)

    class Meta:
        verbose_name = _('Product Interaction')
        verbose_name_plural = _('Product Interactions')
        ordering = ['-created_at']
        indexes = [
            models.Index(fields=['user', 'interaction_type', '-created_at']),
        ]

    def __str__(self):
        return f"{self.user.email} - {self.interaction_type} ({self.created_at})"
